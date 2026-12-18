package jolt;

/**
	Bit flags returned by `World.step` (values match `JPH::EPhysicsUpdateError`).
	0 means success; otherwise some contacts were dropped: raise `WorldSettings.maxBodies`.
**/
enum abstract UpdateError(Int) from Int to Int {
	/** No errors. **/
	var None = 0;
	/** The manifold cache is full: too many contacts between bodies, some were ignored. **/
	var ManifoldCacheFull = 1;
	/** The body pair cache is full: too many bodies contacted, some contacts were ignored. **/
	var BodyPairCacheFull = 2;
	/** The contact constraints buffer is full: some contacts were ignored. **/
	var ContactConstraintsFull = 4;

	/**
		True when any bit of `flag` is set in this value.
		@param flag Flag or combination of flags to test.
		@return True when any of the flag's bits is set.
	**/
	public inline function has(flag:UpdateError):Bool {
		return (this & (flag : Int)) != 0;
	}
}
