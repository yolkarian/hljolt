package jolt;

import jolt.Native;

/**
	Collision shape. Shapes are immutable, reference counted natively and can be shared by any
	number of bodies (also across worlds). Bodies keep their own reference, so a shape may be
	`dispose`d (or garbage collected) right after the bodies using it were created.

	Densities are in kg/m^3 (default 1000, water) and determine the mass of dynamic bodies.
**/
class Shape {
	/** Native handle, null after `dispose`. **/
	public var handle(default, null):ShapeHandle;

	function new(h:ShapeHandle) {
		handle = h;
	}

	/** Box with half extents (hx, hy, hz). `convexRadius` rounds the edges (clamped to the smallest half extent). **/
	public static function box(hx:Float, hy:Float, hz:Float, density = 1000., convexRadius = 0.05):Shape {
		return new Shape(Native.shapeBox(hx, hy, hz, convexRadius, density));
	}

	public static function sphere(radius:Float, density = 1000.):Shape {
		return new Shape(Native.shapeSphere(radius, density));
	}

	/**
		Capsule: a cylinder of half height `halfHeight` (excluding the caps) with hemispherical caps
		of `radius`, centered on the origin. `axis` is the capsule axis: 0 = X, 1 = Y, 2 = Z (default).
	**/
	public static function capsule(halfHeight:Float, radius:Float, density = 1000., axis = 2):Shape {
		return new Shape(Native.shapeCapsule(halfHeight, radius, density, axis));
	}

	/** Convex hull of `count` points stored as Float32 x, y, z triplets. **/
	public static function convexHull(points:hl.Bytes, count:Int, density = 1000., convexRadius = 0.05):Shape {
		return new Shape(Native.shapeConvexHull(points, count, convexRadius, density));
	}

	/** Convex hull of points given as a flat `[x0, y0, z0, x1, ...]` array. **/
	public static function convexHullFromArray(points:Array<Float>, density = 1000., convexRadius = 0.05):Shape {
		return convexHull(floatsToBytes(points), Std.int(points.length / 3), density, convexRadius);
	}

	/**
		A sphere approximated by a convex hull (`segments` around, `segments / 2` rings). GPU hair
		(`jolt.gpu.Hair`) only collides with convex hulls, so bodies that should push strands need hull
		shapes (or compounds of them) instead of `sphere`, `box` or `capsule`.
	**/
	public static function convexSphere(radius:Float, segments = 16, density = 1000.):Shape {
		var rings = segments >> 1;
		var n = (rings - 1) * segments + 2;
		var b = new hl.Bytes(n * 12);
		var k = 0;
		inline function add(x:Float, y:Float, z:Float) {
			b.setF32(k, x);
			b.setF32(k + 4, y);
			b.setF32(k + 8, z);
			k += 12;
		}
		add(0, 0, radius);
		add(0, 0, -radius);
		for (r in 1...rings) {
			var t = Math.PI * r / rings;
			var z = Math.cos(t) * radius, rr = Math.sin(t) * radius;
			for (s in 0...segments) {
				var a = Math.PI * 2 * s / segments;
				add(Math.cos(a) * rr, Math.sin(a) * rr, z);
			}
		}
		return convexHull(b, n, density, Math.min(0.05, radius * 0.25));
	}

	/**
		Static triangle mesh. `vertices` holds `vertexCount` Float32 x, y, z triplets, `indices` holds
		`triangleCount` Int32 i0, i1, i2 triplets, counter-clockwise when seen from the front side.
		The data is copied; degenerate and duplicate triangles are removed. Mesh shapes can only be
		used by `MotionType.Static` bodies.
	**/
	public static function mesh(vertices:hl.Bytes, vertexCount:Int, indices:hl.Bytes, triangleCount:Int):Shape {
		return new Shape(Native.shapeMesh(vertices, vertexCount, indices, triangleCount));
	}

	/** `mesh` from `haxe.io.Bytes` buffers (counts derived from the byte lengths: 12 bytes per vertex/triangle). **/
	public static function meshFromBytes(vertices:haxe.io.Bytes, indices:haxe.io.Bytes):Shape {
		return mesh(vertices, Std.int(vertices.length / 12), indices, Std.int(indices.length / 12));
	}

	/** `mesh` from flat `[x0, y0, z0, ...]` and `[i0, i1, i2, ...]` arrays. **/
	public static function meshFromArrays(vertices:Array<Float>, indices:Array<Int>):Shape {
		var idx = new hl.Bytes(indices.length * 4);
		for (i in 0...indices.length)
			idx.setI32(i * 4, indices[i]);
		return mesh(floatsToBytes(vertices), Std.int(vertices.length / 3), idx, Std.int(indices.length / 3));
	}

	/** `inner` translated by (x, y, z) and rotated by `rotation` (identity if null) in body space. **/
	public static function offset(inner:Shape, x:Float, y:Float, z:Float, ?rotation:Quat):Shape {
		var q = rotation == null ? new Quat() : rotation;
		var t = new hl.Bytes(28);
		t.setF32(0, x);
		t.setF32(4, y);
		t.setF32(8, z);
		t.setF32(12, q.x);
		t.setF32(16, q.y);
		t.setF32(20, q.z);
		t.setF32(24, q.w);
		return new Shape(Native.shapeOffset(inner.handle, t));
	}

	/**
		Static compound shape: every part is placed by its own offset/rotation in body space, e.g.
		`Shape.compound([{shape: seat, z: 0.45}, {shape: back, y: -0.2, z: 0.8}])` for a chair. The
		parts may be shared with other shapes and disposed afterwards.
	**/
	public static function compound(parts:Array<CompoundPart>):Shape {
		var handles = new hl.NativeArray<ShapeHandle>(parts.length);
		var t = new hl.Bytes(parts.length * 28 + 4);
		for (i in 0...parts.length) {
			var p = parts[i];
			handles[i] = p.shape.handle;
			var o = i * 28;
			t.setF32(o, p.x);
			t.setF32(o + 4, p.y);
			t.setF32(o + 8, p.z);
			t.setF32(o + 12, p.qx);
			t.setF32(o + 16, p.qy);
			t.setF32(o + 20, p.qz);
			t.setF32(o + 24, p.qw);
		}
		return new Shape(Native.shapeCompound(handles, t));
	}

	/** Releases this handle's native reference now instead of waiting for the GC. **/
	public function dispose():Void {
		if (handle != null) {
			Native.shapeRelease(handle);
			handle = null;
		}
	}

	/**
		Bounding box relative to the shape's center of mass (Jolt centers compound and offset shapes on
		it; add `getCenterOfMass` for body space): `min` and `max` are filled in.
	**/
	public function getBounds(min:Vec3, max:Vec3):Void {
		var b = new hl.Bytes(24);
		Native.shapeGetBounds(handle, b);
		min.set(b.getF32(0), b.getF32(4), b.getF32(8));
		max.set(b.getF32(12), b.getF32(16), b.getF32(20));
	}

	/** Center of mass in body space (the origin for centered primitives). **/
	public function getCenterOfMass(?out:Vec3):Vec3 {
		var b = new hl.Bytes(12);
		Native.shapeGetCenterOfMass(handle, b);
		return (out == null ? new Vec3() : out).set(b.getF32(0), b.getF32(4), b.getF32(8));
	}

	/** Volume in m^3 (0 for meshes). **/
	public var volume(get, never):Float;

	inline function get_volume():Float {
		return Native.shapeGetVolume(handle);
	}

	static function floatsToBytes(a:Array<Float>):hl.Bytes {
		var b = new hl.Bytes(a.length * 4);
		for (i in 0...a.length)
			b.setF32(i * 4, a[i]);
		return b;
	}
}
