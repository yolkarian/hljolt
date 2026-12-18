package jolt.heaps;

#if (heaps && hlvk)
import jolt.gpu.Hair;

/**
	Draws the strands of a GPU `Hair` as camera-facing ribbons, reading the simulated positions straight
	from Jolt's buffer: nothing is copied to or from the CPU per frame.

	The static geometry only holds, per segment, the index of its first vertex and the corner of the
	ribbon; `StrandShader` fetches both segment ends from the position buffer in the vertex shader.
	Call `onSimulated()` after `GpuContext.execute()` every frame; the object follows the hair transform.
	Once the hair is destroyed the object draws nothing (remove it from the scene).
**/
class HairStrands extends h3d.scene.Mesh {
	/** The hair whose strands are drawn. **/
	public var hair(default, null):Hair;

	/** Jolt's render position buffer seen as an `h3d.Buffer` (owned by the hair, disposed with it). **/
	public var positions(default, null):GpuBufferView;

	/** The shader that expands each segment into a camera-facing ribbon. **/
	public var strandShader(default, null):StrandShader;

	/** Ribbon half width in meters. **/
	public var width(get, set):Float;

	/**
		Creates a mesh drawing `hair`'s strands as ribbons.
		@param hair Hair whose render positions are read.
		@param width Ribbon half width in meters (default 0.003).
		@param bounds Optional bounds of the object; without them the strands are never culled.
		@param parent Optional parent object.
		@throws String when `hair.renderPositions` was already released.
	**/
	public function new(hair:Hair, width = 0.003, ?bounds:h3d.col.Bounds, ?parent:h3d.scene.Object) {
		this.hair = hair;
		super(new StrandPrimitive(hair.strandCounts, bounds), null, parent);
		positions = GpuInterop.wrap(hair.renderPositions, hxd.BufferFormat.make([{name: "value", type: DFloat}]));
		strandShader = new StrandShader();
		strandShader.positions = positions;
		strandShader.width = width;
		material.mainPass.addShader(strandShader);
		material.mainPass.culling = None;
		syncTransform();
	}

	inline function get_width():Float {
		return strandShader.width;
	}

	inline function set_width(v:Float):Float {
		return strandShader.width = v;
	}

	/**
		Call after the `GpuContext.execute()` that ran this hair's `update`.
		@throws String when the hair's render positions were released (the hair was destroyed).
		@see `GpuInterop.markWritten`
	**/
	public function onSimulated():Void {
		GpuInterop.markWritten(positions);
		syncTransform();
	}

	function syncTransform():Void {
		setPosition(hair.x, hair.y, hair.z);
		var q = getRotationQuat();
		q.set(hair.rotation.x, hair.rotation.y, hair.rotation.z, hair.rotation.w);
		setRotationQuat(q);
	}

	// a destroyed hair's buffer is freed: never draw with it (the storage slot would keep the dead binding)
	/** Draws the ribbons unless the hair was destroyed (a destroyed hair draws nothing). **/
	override function emit(ctx:h3d.scene.RenderContext):Void {
		if (hair.alive)
			super.emit(ctx);
	}
}

/**
	Segment quads: position = (index of the segment's first vertex, end 0/1, side -1/+1).
**/
class StrandPrimitive extends h3d.prim.Primitive {
	var counts:Array<Int>;
	var segments:Int;
	var bounds:h3d.col.Bounds;

	/**
		Builds the static segment-quad geometry for the given strands.
		@param strandCounts Vertex count of each strand (each strand contributes `count - 1` segments).
		@param bounds Optional bounds of the primitive; without them the bounds span [-1e6, 1e6] on every axis so the strands are never culled.
	**/
	public function new(strandCounts:Array<Int>, ?bounds:h3d.col.Bounds) {
		counts = strandCounts;
		segments = 0;
		for (c in counts)
			segments += c - 1;
		this.bounds = bounds;
	}

	/**
		Triangle count of the segment quads.
		@return Two triangles per strand segment (`segments * 2`).
	**/
	override function triCount():Int {
		return segments * 2;
	}

	/**
		Vertex count of the segment quads.
		@return Four vertices (one quad) per strand segment (`segments * 4`).
	**/
	override function vertexCount():Int {
		return segments * 4;
	}

	/**
		Returns the explicit bounds, or a huge box when none were given (the strands move on the GPU).
		@return Bounds of the primitive.
	**/
	override function getBounds():h3d.col.Bounds {
		if (bounds == null) {
			// the strands move on the GPU: without explicit bounds never cull them
			bounds = new h3d.col.Bounds();
			bounds.addPos(-1e6, -1e6, -1e6);
			bounds.addPos(1e6, 1e6, 1e6);
		}
		return bounds;
	}

	/**
		Uploads the segment-quad vertex and index buffers to Heaps (32-bit indices when there are more than 65536 vertices).
		@param engine Heaps engine to allocate the buffers on.
	**/
	override function alloc(engine:h3d.Engine):Void {
		dispose();
		var v = new hxd.FloatBuffer(segments * 4 * 6);
		var is32 = segments * 4 > 65536; // 16-bit indices address 65536 vertices
		var idx = haxe.io.Bytes.alloc(segments * 6 * (is32 ? 4 : 2));
		var ii = 0;
		inline function push(i:Int) {
			if (is32)
				idx.setInt32(ii * 4, i);
			else
				idx.setUInt16(ii * 2, i);
			ii++;
		}
		var first = 0, vi = 0, quad = 0;
		for (c in counts) {
			for (s in 0...c - 1) {
				var index = first + s;
				for (corner in 0...4) {
					v[vi++] = index;
					v[vi++] = corner >> 1; // end: 0 = first vertex, 1 = second
					v[vi++] = (corner & 1) == 0 ? -1 : 1; // side
					v[vi++] = 0; // normal (unused, set by StrandShader)
					v[vi++] = 0;
					v[vi++] = 1;
				}
				var b = quad * 4;
				push(b);
				push(b + 1);
				push(b + 2);
				push(b + 2);
				push(b + 1);
				push(b + 3);
				quad++;
			}
			first += c;
		}
		buffer = h3d.Buffer.ofFloats(v, hxd.BufferFormat.POS3D_NORMAL);
		indexes = new h3d.Indexes(segments * 6, is32);
		indexes.uploadBytes(idx, 0, segments * 6);
	}
}

/**
	Builds each ribbon vertex from two positions of a `StorageBuffer<Float>` (xyz per vertex).

	Shader parameters: `positions` is the `StorageBuffer<Float>` holding the render positions (xyz per
	vertex, assigned from `HairStrands.positions`), `width` is the ribbon half width in meters.
**/
class StrandShader extends hxsl.Shader {
	static var SRC = {
		@input var input:{
			var position:Vec3;
			var normal:Vec3;
		};
		@global var camera:{
			var position:Vec3;
		};
		@global var global:{
			@perObject var modelView:Mat4;
			@perObject var modelViewInverse:Mat4;
		};
		var relativePosition:Vec3;
		var transformedNormal:Vec3;
		@param @doc("Render positions as a StorageBuffer<Float> (xyz per vertex, hair space).") var positions:StorageBuffer<Float>;
		@param @doc("Ribbon half width in meters.") var width:Float;
		function vertex() {
			var i = int(input.position.x) * 3;
			var a = vec3(positions[i], positions[i + 1], positions[i + 2]);
			var b = vec3(positions[i + 3], positions[i + 4], positions[i + 5]);
			var p = mix(a, b, input.position.y);
			var eye = (vec4(camera.position, 1) * global.modelViewInverse).xyz;
			var toEye = normalize(eye - p);
			var side = normalize(cross(b - a, toEye));
			relativePosition = p + side * (input.position.z * width);
			transformedNormal = normalize(toEye * global.modelView.mat3());
		}
	};
}
#end
