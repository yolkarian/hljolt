package jolt;

/** Result of `World.raycast`. Reuse one instance across casts to avoid allocations. **/
class RayHit {
	/** Hit distance as a fraction of the ray direction vector (0..1). **/
	public var fraction:Float = -1;

	/** World-space hit point. **/
	public var x:Float = 0;
	public var y:Float = 0;
	public var z:Float = 0;

	/** World-space surface normal at the hit point. **/
	public var nx:Float = 0;
	public var ny:Float = 0;
	public var nz:Float = 0;

	/** Native id of the body that was hit (-1 on miss). Use `World.getBody` to get the `Body`. **/
	public var bodyId:Int = -1;

	public function new() {}

	public function toString():String {
		return 'RayHit(fraction=$fraction, point=($x, $y, $z), normal=($nx, $ny, $nz), body=$bodyId)';
	}
}
