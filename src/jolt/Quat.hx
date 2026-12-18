package jolt;

/** Mutable rotation quaternion (x, y, z, w). **/
class Quat {
	/** X component. **/
	public var x:Float;
	/** Y component. **/
	public var y:Float;
	/** Z component. **/
	public var z:Float;
	/** W (scalar) component. **/
	public var w:Float;

	/**
		Creates a quaternion (identity by default).
		@param x X component.
		@param y Y component.
		@param z Z component.
		@param w W component.
	**/
	public inline function new(x = 0., y = 0., z = 0., w = 1.) {
		this.x = x;
		this.y = y;
		this.z = z;
		this.w = w;
	}

	/**
		Sets the components in place.
		@param x X component.
		@param y Y component.
		@param z Z component.
		@param w W component.
		@return `this`.
	**/
	public inline function set(x:Float, y:Float, z:Float, w:Float):Quat {
		this.x = x;
		this.y = y;
		this.z = z;
		this.w = w;
		return this;
	}

	/**
		Rotation of `angle` radians around the axis (ax, ay, az) (normalized here).
		@param ax X component of the rotation axis.
		@param ay Y component of the rotation axis.
		@param az Z component of the rotation axis.
		@param angle Rotation angle (rad).
		@param out Optional quaternion to fill instead of allocating a new one.
		@return The resulting rotation quaternion (identity for a zero axis).
	**/
	public static function fromAxisAngle(ax:Float, ay:Float, az:Float, angle:Float, ?out:Quat):Quat {
		if (out == null)
			out = new Quat();
		var len = Math.sqrt(ax * ax + ay * ay + az * az);
		if (len == 0)
			return out.set(0, 0, 0, 1);
		var s = Math.sin(angle * 0.5) / len;
		return out.set(ax * s, ay * s, az * s, Math.cos(angle * 0.5));
	}

	/** Returns a human-readable `(x, y, z, w)` string. **/
	public function toString():String {
		return '($x, $y, $z, $w)';
	}
}
