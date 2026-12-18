package jolt;

/** One part of `Shape.compound`: a shape placed at (x, y, z) with rotation (qx, qy, qz, qw) in body space. **/
@:structInit
class CompoundPart {
	public var shape:Shape;
	public var x:Float = 0;
	public var y:Float = 0;
	public var z:Float = 0;
	public var qx:Float = 0;
	public var qy:Float = 0;
	public var qz:Float = 0;
	public var qw:Float = 1;
}
