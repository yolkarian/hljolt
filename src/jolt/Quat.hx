package jolt;

/** Mutable rotation quaternion (x, y, z, w). **/
class Quat {
	public var x:Float;
	public var y:Float;
	public var z:Float;
	public var w:Float;

	public inline function new(x = 0., y = 0., z = 0., w = 1.) {
		this.x = x;
		this.y = y;
		this.z = z;
		this.w = w;
	}

	public inline function set(x:Float, y:Float, z:Float, w:Float):Quat {
		this.x = x;
		this.y = y;
		this.z = z;
		this.w = w;
		return this;
	}

	/** Rotation of `angle` radians around the axis (ax, ay, az) (normalized here). **/
	public static function fromAxisAngle(ax:Float, ay:Float, az:Float, angle:Float, ?out:Quat):Quat {
		if (out == null)
			out = new Quat();
		var len = Math.sqrt(ax * ax + ay * ay + az * az);
		if (len == 0)
			return out.set(0, 0, 0, 1);
		var s = Math.sin(angle * 0.5) / len;
		return out.set(ax * s, ay * s, az * s, Math.cos(angle * 0.5));
	}

	public function toString():String {
		return '($x, $y, $z, $w)';
	}
}
