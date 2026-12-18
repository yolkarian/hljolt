package jolt;

/** One part of `Shape.compound`: a shape placed at (x, y, z) with rotation (qx, qy, qz, qw) in body space. **/
@:structInit
class CompoundPart {
	/** The shape of this part. **/
	public var shape:Shape;
	/** X offset in body space (m). **/
	public var x:Float = 0;
	/** Y offset in body space (m). **/
	public var y:Float = 0;
	/** Z offset in body space (m). **/
	public var z:Float = 0;
	/** X component of the rotation quaternion in body space. **/
	public var qx:Float = 0;
	/** Y component of the rotation quaternion in body space. **/
	public var qy:Float = 0;
	/** Z component of the rotation quaternion in body space. **/
	public var qz:Float = 0;
	/** W component of the rotation quaternion in body space. **/
	public var qw:Float = 1;
}
