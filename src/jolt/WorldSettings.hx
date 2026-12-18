package jolt;

/**
	Creation settings for `new World(settings)`; every field is optional.
	The default gravity (0, 0, -9.81) makes +Z the up axis; use (0, -9.81, 0) for a Y-up world.
	`Character` derives its up direction from the gravity at creation time.
**/
@:structInit
class WorldSettings {
	/** Maximum number of bodies (also sizes the body pair / contact buffers). **/
	public var maxBodies:Int = 10240;

	/**
		Worker threads used by `World.step`: -1 = hardware threads - 1, 0 = run everything on the
		calling thread, n = n worker threads. Workers never call into HashLink.
	**/
	public var threads:Int = -1;

	/** Number of object layers (1..32). Layer 0 is the static layer, see `Layers`. **/
	public var numLayers:Int = 2;

	/** X component of world gravity (m/s^2). **/
	public var gravityX:Float = 0;
	/** Y component of world gravity (m/s^2). **/
	public var gravityY:Float = 0;
	/** Z component of world gravity (m/s^2); default -9.81 for a Z-up world. **/
	public var gravityZ:Float = -9.81;

	/**
		Size of the per-world temporary allocator used during `step` and character updates.
		0 = derived from `maxBodies` (about 2 KB per body + 8 MB). If the block is exhausted, allocations
		fall back to the heap (slower) and one warning is printed per world.
	**/
	public var tempAllocatorBytes:Int = 0;
}
