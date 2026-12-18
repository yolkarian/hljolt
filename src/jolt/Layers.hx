package jolt;

/**
	Default object layers. A world has `WorldSettings.numLayers` layers (1..32):
	layer 0 is the static layer (lives in the static broad-phase tree and never collides with itself),
	every other layer is a moving layer. By default all layers collide with each other except
	static vs static; change it with `World.setLayerCollision`.
**/
class Layers {
	/** Static (non-moving) geometry. **/
	public static inline var STATIC = 0;

	/** Default layer for kinematic/dynamic bodies and characters. **/
	public static inline var MOVING = 1;

	/** Mask selecting every layer (for `World.raycast`). **/
	public static inline var ALL = -1;

	/**
		Mask with only `layer` set.
		@param layer Object layer index (0..31).
		@return Bit mask `1 << layer`.
	**/
	public static inline function mask(layer:Int):Int {
		return 1 << layer;
	}
}
