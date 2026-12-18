package jolt;

/**
	Creation settings for `World.createBody`; every field is optional:
	`world.createBody(shape, {motion: Dynamic, z: 5, friction: 0.5})`.
**/
@:structInit
class BodySettings {
	public var motion:MotionType = Dynamic;

	/** Object layer; -1 picks `Layers.STATIC` for static bodies and `Layers.MOVING` otherwise. **/
	public var layer:Int = -1;

	public var x:Float = 0;
	public var y:Float = 0;
	public var z:Float = 0;

	/** Rotation quaternion (normalized natively). **/
	public var qx:Float = 0;
	public var qy:Float = 0;
	public var qz:Float = 0;
	public var qw:Float = 1;

	public var friction:Float = 0.2;
	public var restitution:Float = 0;

	/** Mass in kg; 0 = computed from the shape density. Inertia is scaled to match. **/
	public var mass:Float = 0;

	/** Velocity damping (dv/dt = -c v), Jolt default 0.05. **/
	public var linearDamping:Float = 0.05;
	public var angularDamping:Float = 0.05;

	/** Multiplier for the world gravity (0 = floats). **/
	public var gravityFactor:Float = 1;

	/**
		Sensor (trigger) bodies detect overlaps but produce no collision response; their overlaps are
		reported by `World.drainContacts`. Static sensors see awake dynamic bodies and kinematic bodies
		(e.g. a character's inner body).
	**/
	public var sensor:Bool = false;

	/** Report contact begin/end events of this body through `World.drainContacts`. **/
	public var reportContacts:Bool = false;

	public var allowSleeping:Bool = true;

	/** Activate the body when it is added (ignored for static bodies). **/
	public var activate:Bool = true;

	/** Continuous collision detection (linear cast) for fast-moving bodies. **/
	public var ccd:Bool = false;

	/** Arbitrary Haxe value stored on the `Body`. **/
	public var userData:Dynamic = null;
}
