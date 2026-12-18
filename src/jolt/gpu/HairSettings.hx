package jolt.gpu;

/**
	Creation settings for `new Hair(...)`; every field is optional. The defaults suit hanging strings and
	cords (curtains, tassels, pull cords); Jolt's values for real hair are noted per field.
**/
@:structInit
class HairSettings {
	/** Object layer used to find the bodies the strands collide with. **/
	public var layer:Int = Layers.MOVING;

	/** World-space X coordinate of the hair (m). **/
	public var x:Float = 0;
	/** World-space Y coordinate of the hair (m). **/
	public var y:Float = 0;
	/** World-space Z coordinate of the hair (m). **/
	public var z:Float = 0;
	/** X component of the initial hair rotation quaternion (normalized natively). **/
	public var qx:Float = 0;
	/** Y component of the initial hair rotation quaternion (normalized natively). **/
	public var qy:Float = 0;
	/** Z component of the initial hair rotation quaternion (normalized natively). **/
	public var qz:Float = 0;
	/** W component of the initial hair rotation quaternion (normalized natively). **/
	public var qw:Float = 1;

	/** Fraction of the strands that is simulated; the others follow their simulated neighbours. **/
	public var simulatedFraction:Float = 1;

	/** Strand radius (m) used for collisions. Jolt hair: 0.001. **/
	public var radius:Float = 0.005;

	/** Linear damping coefficient of the simulated rods. **/
	public var linearDamping:Float = 2;
	/** Angular damping coefficient of the simulated rods. **/
	public var angularDamping:Float = 2;

	/** Collision friction coefficient (usually 0..1; 0 = no friction). **/
	public var friction:Float = 0.2;

	/** Compliance against bending (1 / stiffness). **/
	public var bendCompliance:Float = 1e-7;
	/** Compliance against stretching (1 / stiffness). **/
	public var stretchCompliance:Float = 1e-8;

	/** Gravity multiplier along the whole strand. Jolt hair: 0.1 at the root to 1 at 80% of the length. **/
	public var gravityFactor:Float = 1;

	/**
		Fraction of the modeled pose restored per iteration near the root (fading to 0 at 30% of the
		strand): keeps strands in shape. Jolt hair: 0.01.
	**/
	public var globalPose:Float = 0;

	/**
		Collide with the world's bodies. Jolt 5.7 only collides strands with convex hull shapes (also as
		parts of compounds): use `Shape.convexSphere` / `Shape.convexHull` for bodies that push strands.
	**/
	public var collision:Bool = true;

	/**
		Solver iterations per second, 0 = Jolt's default (360). Collision planes are computed once per
		`update`: raise this when bodies cross the strands fast (at 1.2 m/s a 15 cm ball lets vertices
		6 cm deep at 360, none at 1440).
	**/
	public var iterationsPerSecond:Int = 0;
}
