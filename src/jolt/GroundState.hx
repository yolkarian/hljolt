package jolt;

/** Ground contact state of a `Character` (values match `JPH::CharacterBase::EGroundState`). **/
enum abstract GroundState(Int) from Int to Int {
	/** Standing on walkable ground. **/
	var OnGround = 0;

	/** Touching ground steeper than the max slope angle (will slide). **/
	var OnSteepGround = 1;

	/** Touching something, but it does not support the character (falling). **/
	var NotSupported = 2;

	/** Not touching anything. **/
	var InAir = 3;
}
