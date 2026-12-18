package jolt;

/** Result of `World.raycast`. Reuse one instance across casts to avoid allocations. **/
class RayHit {
	/** Hit distance as a fraction of the ray direction vector (0..1). **/
	public var fraction:Float = -1;

	/** X coordinate of the world-space hit point (m). **/
	public var x:Float = 0;
	/** Y coordinate of the world-space hit point (m). **/
	public var y:Float = 0;
	/** Z coordinate of the world-space hit point (m). **/
	public var z:Float = 0;

	/** X component of the world-space surface normal at the hit point. **/
	public var nx:Float = 0;
	/** Y component of the world-space surface normal at the hit point. **/
	public var ny:Float = 0;
	/** Z component of the world-space surface normal at the hit point. **/
	public var nz:Float = 0;

	/** Native id of the body that was hit (-1 on miss). Use `World.getBody` to get the `Body`. **/
	public var bodyId:Int = -1;

	/** Creates an empty hit result (filled by `World.raycast`). **/
	public function new() {}

	/** Returns a human-readable summary of the hit. **/
	public function toString():String {
		return 'RayHit(fraction=$fraction, point=($x, $y, $z), normal=($nx, $ny, $nz), body=$bodyId)';
	}
}
