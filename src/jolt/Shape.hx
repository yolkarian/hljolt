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

	/**
		Box with half extents (hx, hy, hz). `convexRadius` rounds the edges (clamped to the smallest half extent).
		@param hx Half extent along X (m).
		@param hy Half extent along Y (m).
		@param hz Half extent along Z (m).
		@param density Density in kg/m^3 (default 1000, water).
		@param convexRadius Edge rounding radius in m (default 0.05), clamped to the smallest half extent.
		@return The box shape.
		@throws String when a half extent is negative.
	**/
	public static function box(hx:Float, hy:Float, hz:Float, density = 1000., convexRadius = 0.05):Shape {
		return new Shape(Native.shapeBox(hx, hy, hz, convexRadius, density));
	}

	/**
		Sphere with the given radius.
		@param radius Sphere radius (m).
		@param density Density in kg/m^3 (default 1000, water).
		@return The sphere shape.
		@throws String when `radius` is not positive.
	**/
	public static function sphere(radius:Float, density = 1000.):Shape {
		return new Shape(Native.shapeSphere(radius, density));
	}

	/**
		Capsule: a cylinder of half height `halfHeight` (excluding the caps) with hemispherical caps
		of `radius`, centered on the origin. `axis` is the capsule axis: 0 = X, 1 = Y, 2 = Z (default).
		@param halfHeight Half height of the cylindrical part, excluding the caps (m).
		@param radius Radius of the cylindrical part and the hemispherical caps (m).
		@param density Density in kg/m^3 (default 1000, water).
		@param axis Capsule axis: 0 = X, 1 = Y, 2 = Z.
		@return The capsule shape.
		@throws String when `halfHeight` is negative or `radius` is not positive.
	**/
	public static function capsule(halfHeight:Float, radius:Float, density = 1000., axis = 2):Shape {
		return new Shape(Native.shapeCapsule(halfHeight, radius, density, axis));
	}

	/**
		Convex hull of `count` points stored as Float32 x, y, z triplets.
		@param points Float32 x, y, z triplets.
		@param count Number of points (at least 4).
		@param density Density in kg/m^3 (default 1000, water).
		@param convexRadius Maximum edge rounding radius in m (default 0.05), lowered if the hull requires it.
		@return The convex hull shape.
		@throws String when `count` is less than 4 or Jolt cannot build a hull from the points (e.g. they are coplanar or the hull exceeds Jolt's point limit).
	**/
	public static function convexHull(points:hl.Bytes, count:Int, density = 1000., convexRadius = 0.05):Shape {
		return new Shape(Native.shapeConvexHull(points, count, convexRadius, density));
	}

	/**
		Convex hull of points given as a flat `[x0, y0, z0, x1, ...]` array.
		@param points Flat `[x0, y0, z0, x1, ...]` array (coordinates in m).
		@param density Density in kg/m^3 (default 1000, water).
		@param convexRadius Maximum edge rounding radius in m (default 0.05).
		@return The convex hull shape.
		@throws String when there are fewer than 4 points or Jolt cannot build a hull from them.
	**/
	public static function convexHullFromArray(points:Array<Float>, density = 1000., convexRadius = 0.05):Shape {
		return convexHull(floatsToBytes(points), Std.int(points.length / 3), density, convexRadius);
	}

	/**
		A sphere approximated by a convex hull (`segments` around, `segments / 2` rings). GPU hair
		(`jolt.gpu.Hair`) only collides with convex hulls, so bodies that should push strands need hull
		shapes (or compounds of them) instead of `sphere`, `box` or `capsule`.
		@param radius Sphere radius (m).
		@param segments Number of segments around the sphere (default 16); the hull has `segments / 2` rings.
		@param density Density in kg/m^3 (default 1000, water).
		@return The convex hull approximating the sphere.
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
		@param vertices Float32 x, y, z triplets (coordinates in m; at least 3 vertices).
		@param vertexCount Number of vertices.
		@param indices Int32 i0, i1, i2 triplets of vertex indices (at least 1 triangle).
		@param triangleCount Number of triangles.
		@return The mesh shape.
		@throws String when `vertexCount` < 3, `triangleCount` < 1, an index is out of range, or Jolt rejects the mesh (e.g. no non-degenerate triangles remain or the mesh exceeds Jolt's sub-shape id limit).
	**/
	public static function mesh(vertices:hl.Bytes, vertexCount:Int, indices:hl.Bytes, triangleCount:Int):Shape {
		return new Shape(Native.shapeMesh(vertices, vertexCount, indices, triangleCount));
	}

	/**
		`mesh` from `haxe.io.Bytes` buffers (counts derived from the byte lengths: 12 bytes per vertex/triangle).
		@param vertices Float32 x, y, z triplets as bytes.
		@param indices Int32 i0, i1, i2 triplets as bytes.
		@return The mesh shape.
		@throws String when the buffers hold fewer than 3 vertices or 1 triangle, an index is out of range, or Jolt rejects the mesh.
	**/
	public static function meshFromBytes(vertices:haxe.io.Bytes, indices:haxe.io.Bytes):Shape {
		return mesh(vertices, Std.int(vertices.length / 12), indices, Std.int(indices.length / 12));
	}

	/**
		`mesh` from flat `[x0, y0, z0, ...]` and `[i0, i1, i2, ...]` arrays.
		@param vertices Flat x, y, z coordinate array (m; length divisible by 3).
		@param indices Flat triangle index array.
		@return The mesh shape.
		@throws String when there are fewer than 3 vertices or 1 triangle, an index is out of range, or Jolt rejects the mesh.
	**/
	public static function meshFromArrays(vertices:Array<Float>, indices:Array<Int>):Shape {
		var idx = new hl.Bytes(indices.length * 4);
		for (i in 0...indices.length)
			idx.setI32(i * 4, indices[i]);
		return mesh(floatsToBytes(vertices), Std.int(vertices.length / 3), idx, Std.int(indices.length / 3));
	}

	/**
		`inner` translated by (x, y, z) and rotated by `rotation` (identity if null) in body space.
		@param inner Shape to place.
		@param x X offset in body space (m).
		@param y Y offset in body space (m).
		@param z Z offset in body space (m).
		@param rotation Optional rotation in body space (identity if null).
		@return The offset shape.
		@throws String when `inner` was disposed or Jolt rejects the shape.
	**/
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
		@param parts Parts to combine; each holds its shape and placement in body space.
		@return The compound shape.
		@throws String when `parts` is empty, a part's shape was disposed, or Jolt rejects the compound (e.g. hierarchy too deep or too many nodes).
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
		@param min Receives the minimum corner (m).
		@param max Receives the maximum corner (m).
		@throws String when the shape was disposed.
	**/
	public function getBounds(min:Vec3, max:Vec3):Void {
		var b = new hl.Bytes(24);
		Native.shapeGetBounds(handle, b);
		min.set(b.getF32(0), b.getF32(4), b.getF32(8));
		max.set(b.getF32(12), b.getF32(16), b.getF32(20));
	}

	/**
		Center of mass in body space (the origin for centered primitives).
		@param out Optional vector to fill instead of allocating a new one.
		@return Center of mass (m).
		@throws String when the shape was disposed.
	**/
	public function getCenterOfMass(?out:Vec3):Vec3 {
		var b = new hl.Bytes(12);
		Native.shapeGetCenterOfMass(handle, b);
		return (out == null ? new Vec3() : out).set(b.getF32(0), b.getF32(4), b.getF32(8));
	}

	/**
		Volume in m^3 (0 for meshes; for compounds the sum of the parts' volumes, which may overcount overlapping parts).
		@throws String when the shape was disposed.
	**/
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
