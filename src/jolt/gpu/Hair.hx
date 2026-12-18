package jolt.gpu;

import jolt.Native;

/**
	Strands simulated on the GPU by Jolt (`JPH::Hair`): hair, but also strings, cords and bead curtains.
	The first vertex of every strand is its root, pinned to the hair transform; the others hang from it,
	collide with the world's bodies (convex hull shapes only, see `HairSettings.collision`) and are
	pushed around by them.

	The simulated positions stay on the GPU: `renderPositions` is the buffer the renderer draws from
	(Float32 xyz per vertex in hair space, strands in input order). `readRenderPositions` copies them to
	the CPU for tests and debugging only.

	A hair is not freed by the garbage collector: its context keeps it until `destroy()` or
	`GpuContext.dispose()`. Native calls throw once the hair or its context was destroyed.
**/
class Hair {
	/** The GPU compute context the hair runs on. **/
	public var gpu(default, null):GpuContext;
	/** The world whose bodies the strands collide with. **/
	public var world(default, null):World;
	/** Native handle. **/
	public var handle(default, null):HairHandle;

	/** Vertices per strand, as given at creation. **/
	public var strandCounts(default, null):Array<Int>;

	/** Total number of vertices (= renderPositions.count). **/
	public var vertexCount(default, null):Int;

	/** Render positions: Float32 xyz per vertex, hair space. Released by `destroy`. **/
	public var renderPositions(default, null):GpuBuffer;

	/** False after `destroy()` or the context's `dispose()`. **/
	public var alive(default, null) = true;

	/** X coordinate of the hair's world-space position (m), see `setTransform`. **/
	public var x(default, null):Float;
	/** Y coordinate of the hair's world-space position (m), see `setTransform`. **/
	public var y(default, null):Float;
	/** Z coordinate of the hair's world-space position (m), see `setTransform`. **/
	public var z(default, null):Float;
	/** Rotation of the hair space, see `setTransform`. **/
	public var rotation(default, null):Quat;

	var transformBuf:hl.Bytes;

	/**
		`vertices` holds Float32 x, y, z per vertex in hair space, strand after strand; `strandCounts` the
		number of vertices of each strand (at least 2, the first one is the root).
		@param gpu GPU compute context to simulate the hair on.
		@param world World whose bodies the strands collide with.
		@param vertices Float32 x, y, z per vertex in hair space, strand after strand.
		@param strandCounts Vertex count of each strand (at least 2 each; the first vertex is the root).
		@param settings Simulation settings (defaults used when omitted).
		@throws String when `jolt.hdll` was built without GPU support, `gpu` was disposed, `world` was destroyed, `settings.layer` is out of range, `strandCounts` is empty, a strand has fewer than 2 vertices, or the hair compute shaders cannot be created.
	**/
	public function new(gpu:GpuContext, world:World, vertices:hl.Bytes, strandCounts:Array<Int>, ?settings:HairSettings) {
		var s:HairSettings = settings == null ? {} : settings;
		this.gpu = gpu;
		this.world = world;
		this.strandCounts = strandCounts.copy();
		var counts = new hl.Bytes(strandCounts.length * 4 + 4);
		var total = 0;
		for (i in 0...strandCounts.length) {
			counts.setI32(i * 4, strandCounts[i]);
			total += strandCounts[i];
		}
		var p = new hl.Bytes(18 * 4);
		var values:Array<Float> = [
			s.x, s.y, s.z, s.qx, s.qy, s.qz, s.qw, s.simulatedFraction, s.radius, s.linearDamping, s.angularDamping, s.friction, s.bendCompliance,
			s.stretchCompliance, s.gravityFactor, s.globalPose, s.collision ? 1 : 0, s.iterationsPerSecond
		];
		for (i in 0...values.length)
			p.setF32(i * 4, values[i]);
		handle = Native.hairCreate(gpu.handle, world.handle, s.layer, vertices, total, counts, strandCounts.length, p);
		vertexCount = Native.hairRenderVertexCount(handle);
		renderPositions = new GpuBuffer(this, Native.hairRenderBuffer(handle), vertexCount, 12);
		@:privateAccess gpu.hairs.push(this);
		x = s.x;
		y = s.y;
		z = s.z;
		rotation = normalized(s.qx, s.qy, s.qz, s.qw); // the native side normalizes too
		transformBuf = new hl.Bytes(28);
	}

	static function normalized(x:Float, y:Float, z:Float, w:Float):Quat {
		var len = Math.sqrt(x * x + y * y + z * z + w * w);
		return len > 0 ? new Quat(x / len, y / len, z / len, w / len) : new Quat();
	}

	/**
		`new Hair` from a flat `[x0, y0, z0, x1, ...]` array.
		@param gpu GPU compute context to simulate the hair on.
		@param world World whose bodies the strands collide with.
		@param vertices Flat `[x0, y0, z0, x1, ...]` vertex coordinate array in hair space (m); its length must equal 3 times the sum of `strandCounts`.
		@param strandCounts Vertex count of each strand (at least 2 each).
		@param settings Simulation settings (defaults used when omitted).
		@return The new hair.
		@throws String when `vertices.length` does not match the total vertex count in `strandCounts`, or the same conditions as `new Hair` (GPU support missing, disposed context, destroyed world, invalid layer or strand counts, shader creation failure).
	**/
	public static function fromArray(gpu:GpuContext, world:World, vertices:Array<Float>, strandCounts:Array<Int>, ?settings:HairSettings):Hair {
		var total = 0;
		for (c in strandCounts)
			total += c;
		if (vertices.length != total * 3)
			throw 'jolt: ${vertices.length} vertex coordinates given, the strand counts need ${total * 3}';
		var b = new hl.Bytes(vertices.length * 4);
		for (i in 0...vertices.length)
			b.setF32(i * 4, vertices[i]);
		return new Hair(gpu, world, b, strandCounts, settings);
	}

	/**
		Moves the hair space (the roots follow; the strands are simulated towards the new place).
		@param x World-space X coordinate of the hair (m).
		@param y World-space Y coordinate of the hair (m).
		@param z World-space Z coordinate of the hair (m).
		@param rotation Optional new rotation (kept unchanged if null; normalized natively).
		@throws String when the hair was destroyed, its context was disposed, or `jolt.hdll` was built without GPU support.
	**/
	public function setTransform(x:Float, y:Float, z:Float, ?rotation:Quat):Void {
		this.x = x;
		this.y = y;
		this.z = z;
		if (rotation != null) {
			var q = normalized(rotation.x, rotation.y, rotation.z, rotation.w);
			this.rotation.set(q.x, q.y, q.z, q.w);
		}
		var t = transformBuf;
		t.setF32(0, x);
		t.setF32(4, y);
		t.setF32(8, z);
		t.setF32(12, this.rotation.x);
		t.setF32(16, this.rotation.y);
		t.setF32(20, this.rotation.z);
		t.setF32(24, this.rotation.w);
		Native.hairSetTransform(handle, t);
	}

	/**
		Restarts the strands in their modeled pose at the current transform on the next `update`.
		@throws String when the hair was destroyed, its context was disposed, or `jolt.hdll` was built without GPU support.
	**/
	public inline function teleport():Void {
		Native.hairTeleport(handle);
	}

	/**
		Records one simulation step on the GPU (colliding with the world's bodies as they are now); it runs
		when `gpu.execute()` is called. Waits first if the previous `execute` has not finished on the GPU.
		One step per hair per `execute`: updating the same hair again before `execute` submits the
		pending step and waits for it (a CPU stall), so call `execute` after each round of updates.
		@param dt Time step (s).
		@throws String when the hair was destroyed, its context was disposed, the world was destroyed, or `jolt.hdll` was built without GPU support.
	**/
	public inline function update(dt:Float):Void {
		Native.hairUpdate(handle, dt);
	}

	/**
		Copies the render positions to `out` (12 bytes per vertex). Runs the recorded work and waits: slow.
		@param out Receives 3 Float32 per render vertex: x, y, z in hair space (at least `vertexCount * 12` bytes).
		@throws String when the hair was destroyed, its context was disposed, or `jolt.hdll` was built without GPU support.
	**/
	public inline function readRenderPositions(out:hl.Bytes):Void {
		Native.hairReadRenderPositions(handle, out);
	}

	/**
		Frees the hair: `renderPositions` is released at once (its users, e.g. wrapped `h3d.Buffer`s, are
		disposed) and the GPU memory is freed by the next `update` of a hair of the context (after the
		renderer submitted the frame that may still read it) or by `GpuContext.dispose`.
		Calling it again (or after `GpuContext.dispose`) is a no-op.
	**/
	public function destroy():Void {
		if (!alive)
			return;
		@:privateAccess gpu.hairs.remove(this);
		Native.hairDestroy(handle);
		released();
	}

	@:allow(jolt.gpu.GpuContext)
	function released():Void {
		alive = false;
		renderPositions.release();
	}
}
