package jolt.gpu;

/**
	Creation settings for `new Hair(...)`; every field is optional. The defaults suit hanging strings and
	cords (curtains, tassels, pull cords); Jolt's values for real hair are noted per field.
**/
@:structInit
class HairSettings {
	/** Object layer used to find the bodies the strands collide with. **/
	public var layer:Int = Layers.MOVING;

	/** Placement of the hair space (the space of the vertices and of the render positions). **/
	public var x:Float = 0;
	public var y:Float = 0;
	public var z:Float = 0;
	public var qx:Float = 0;
	public var qy:Float = 0;
	public var qz:Float = 0;
	public var qw:Float = 1;

	/** Fraction of the strands that is simulated; the others follow their simulated neighbours. **/
	public var simulatedFraction:Float = 1;

	/** Strand radius (m) used for collisions. Jolt hair: 0.001. **/
	public var radius:Float = 0.005;

	/** Damping of the simulated rods. **/
	public var linearDamping:Float = 2;
	public var angularDamping:Float = 2;

	public var friction:Float = 0.2;

	/** Inverse stiffness against bending and stretching. **/
	public var bendCompliance:Float = 1e-7;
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
