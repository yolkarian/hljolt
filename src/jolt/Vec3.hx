package jolt;

/** Mutable 3D vector used for results. Getters accept an optional `out` to avoid allocations. **/
class Vec3 {
	/** X component. **/
	public var x:Float;
	/** Y component. **/
	public var y:Float;
	/** Z component. **/
	public var z:Float;

	/**
		Creates a vector (zero by default).
		@param x X component.
		@param y Y component.
		@param z Z component.
	**/
	public inline function new(x = 0., y = 0., z = 0.) {
		this.x = x;
		this.y = y;
		this.z = z;
	}

	/**
		Sets the components in place.
		@param x X component.
		@param y Y component.
		@param z Z component.
		@return `this`.
	**/
	public inline function set(x:Float, y:Float, z:Float):Vec3 {
		this.x = x;
		this.y = y;
		this.z = z;
		return this;
	}

	/**
		Vector length.
		@return Length in the vector's units (m for positions, m/s for velocities).
	**/
	public inline function length():Float {
		return Math.sqrt(x * x + y * y + z * z);
	}

	/** Returns a human-readable `(x, y, z)` string. **/
	public function toString():String {
		return '($x, $y, $z)';
	}
}
