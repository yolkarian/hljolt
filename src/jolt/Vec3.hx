package jolt;

/** Mutable 3D vector used for results. Getters accept an optional `out` to avoid allocations. **/
class Vec3 {
	public var x:Float;
	public var y:Float;
	public var z:Float;

	public inline function new(x = 0., y = 0., z = 0.) {
		this.x = x;
		this.y = y;
		this.z = z;
	}

	public inline function set(x:Float, y:Float, z:Float):Vec3 {
		this.x = x;
		this.y = y;
		this.z = z;
		return this;
	}

	public inline function length():Float {
		return Math.sqrt(x * x + y * y + z * z);
	}

	public function toString():String {
		return '($x, $y, $z)';
	}
}
