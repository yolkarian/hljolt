package jolt;

/**
	Bit flags returned by `World.step` (values match `JPH::EPhysicsUpdateError`).
	0 means success; otherwise some contacts were dropped: raise `WorldSettings.maxBodies`.
**/
enum abstract UpdateError(Int) from Int to Int {
	var None = 0;
	var ManifoldCacheFull = 1;
	var BodyPairCacheFull = 2;
	var ContactConstraintsFull = 4;

	public inline function has(flag:UpdateError):Bool {
		return (this & (flag : Int)) != 0;
	}
}
