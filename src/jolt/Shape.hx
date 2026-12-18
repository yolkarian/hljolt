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

	/** Releases this handle's native reference now instead of waiting for the GC. **/
	public function dispose():Void {
		if (handle != null) {
			Native.shapeRelease(handle);
			handle = null;
		}
	}

	/** Local-space bounding box: `min` and `max` are filled in. **/
	public function getBounds(min:Vec3, max:Vec3):Void {
		var b = new hl.Bytes(24);
		Native.shapeGetBounds(handle, b);
		min.set(b.getF32(0), b.getF32(4), b.getF32(8));
		max.set(b.getF32(12), b.getF32(16), b.getF32(20));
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
