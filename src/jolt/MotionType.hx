package jolt;

/** How a body moves (values match `JPH::EMotionType`). **/
enum abstract MotionType(Int) to Int {
	/** Never moves; cheapest. Use with `Layers.STATIC`. **/
	var Static = 0;

	/** Moved by setting velocities / `Body.moveKinematic`; not affected by forces. **/
	var Kinematic = 1;

	/** Fully simulated: gravity, forces, impulses and collisions. **/
	var Dynamic = 2;
}
