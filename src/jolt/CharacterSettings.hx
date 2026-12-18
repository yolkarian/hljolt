package jolt;

/** Creation settings for `new Character(world, settings)`; every field is optional. **/
@:structInit
class CharacterSettings {
	/** Initial position of the capsule bottom (feet). **/
	public var x:Float = 0;
	public var y:Float = 0;
	public var z:Float = 0;

	public var radius:Float = 0.3;

	/** Total capsule height including both caps. **/
	public var height:Float = 1.7;

	/** Steepest walkable slope in degrees. **/
	public var maxSlopeAngle:Float = 45;

	/** Maximum force (N) the character applies when pushing dynamic bodies. **/
	public var maxStrength:Float = 100;

	/** Distance kept between the capsule and the world. **/
	public var padding:Float = 0.02;

	/** Contacts closer than this are detected ahead of time. **/
	public var predictiveContactDistance:Float = 0.1;

	/** Object layer used to filter what the character collides with. **/
	public var layer:Int = Layers.MOVING;

	/**
		Layer of an optional kinematic inner body that follows the capsule (-1 = none). With it,
		raycasts hit the character (pass `Character.body` as `ignore` for the player's own camera rays)
		and sensors report it. It also pushes dynamic bodies on layers it collides with, so give it a
		layer that does not collide with props if the character's own pushing is enough.
	**/
	public var innerBodyLayer:Int = -1;

	/** Maximum stair height climbed automatically (0 disables stair walking). **/
	public var stepUp:Float = 0.3;

	/** Maximum distance the character snaps down to stay on the floor (0 disables). **/
	public var stickToFloor:Float = 0.3;
}
