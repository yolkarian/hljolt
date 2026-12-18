package jolt;

import jolt.Native;

/**
	A rigid body in a `World`. Created with `World.createBody`, removed with `remove` (or with the
	world). Getters accept an optional `out` object to avoid allocations; they read the current
	state, so call them between `World.step` calls, never during one.
**/
class Body {
	/** Owning world. **/
	public var world(default, null):World;

	/** Native body id (index + sequence number); stable for the body's lifetime. **/
	public var id(default, null):Int;

	/** Free slot for user data (not touched by hljolt). **/
	public var userData:Dynamic;

	/** True for a character's inner body (owned by the `Character`, see `CharacterSettings.innerBodyLayer`). **/
	public var characterOwned(default, null):Bool;

	@:allow(jolt.World)
	function new(world:World, id:Int, userData:Dynamic, characterOwned:Bool) {
		this.world = world;
		this.id = id;
		this.userData = userData;
		this.characterOwned = characterOwned;
	}

	/** True until removed (or the world is destroyed). **/
	public var valid(get, never):Bool;

	function get_valid():Bool {
		return world.alive && Native.bodyIsValid(world.handle, id);
	}

	/** Removes and destroys the body. **/
	public function remove():Void {
		world.removeBody(this);
	}

	public function getPosition(?out:Vec3):Vec3 {
		var b = world.scratch;
		Native.bodyGetTransform(world.handle, id, b);
		return (out == null ? new Vec3() : out).set(b.getF32(0), b.getF32(4), b.getF32(8));
	}

	public function getRotation(?out:Quat):Quat {
		var b = world.scratch;
		Native.bodyGetTransform(world.handle, id, b);
		return (out == null ? new Quat() : out).set(b.getF32(12), b.getF32(16), b.getF32(20), b.getF32(24));
	}

	/** Reads position and rotation with a single native call. **/
	public function getTransform(pos:Vec3, rot:Quat):Void {
		var b = world.scratch;
		Native.bodyGetTransform(world.handle, id, b);
		pos.set(b.getF32(0), b.getF32(4), b.getF32(8));
		rot.set(b.getF32(12), b.getF32(16), b.getF32(20), b.getF32(24));
	}

	public function getLinearVelocity(?out:Vec3):Vec3 {
		var b = world.scratch;
		Native.bodyGetVelocity(world.handle, id, b);
		return (out == null ? new Vec3() : out).set(b.getF32(0), b.getF32(4), b.getF32(8));
	}

	public function getAngularVelocity(?out:Vec3):Vec3 {
		var b = world.scratch;
		Native.bodyGetVelocity(world.handle, id, b);
		return (out == null ? new Vec3() : out).set(b.getF32(12), b.getF32(16), b.getF32(20));
	}

	/** Teleports the body. **/
	public inline function setPosition(x:Float, y:Float, z:Float, activate = true):Void {
		Native.bodySetPosition(world.handle, id, x, y, z, activate);
	}

	public inline function setRotation(q:Quat, activate = true):Void {
		Native.bodySetRotation(world.handle, id, q.x, q.y, q.z, q.w, activate);
	}

	public function setTransform(x:Float, y:Float, z:Float, q:Quat, activate = true):Void {
		Native.bodySetTransform(world.handle, id, world.packTransform(x, y, z, q), activate);
	}

	/** Sets the linear velocity (m/s) and wakes the body up if needed. **/
	public inline function setLinearVelocity(x:Float, y:Float, z:Float):Void {
		Native.bodySetLinearVelocity(world.handle, id, x, y, z);
	}

	/** Sets the angular velocity (rad/s) and wakes the body up if needed. **/
	public inline function setAngularVelocity(x:Float, y:Float, z:Float):Void {
		Native.bodySetAngularVelocity(world.handle, id, x, y, z);
	}

	/** Impulse (kg m/s) at the center of mass. **/
	public inline function addImpulse(x:Float, y:Float, z:Float):Void {
		Native.bodyAddImpulse(world.handle, id, x, y, z);
	}

	/** Force (N) at the center of mass, applied during the next step. **/
	public inline function addForce(x:Float, y:Float, z:Float):Void {
		Native.bodyAddForce(world.handle, id, x, y, z);
	}

	/** Kinematic bodies: sets velocities so the body reaches the target transform after `dt` seconds. **/
	public function moveKinematic(x:Float, y:Float, z:Float, q:Quat, dt:Float):Void {
		Native.bodyMoveKinematic(world.handle, id, world.packTransform(x, y, z, q), dt);
	}

	public inline function activate():Void {
		Native.bodyActivate(world.handle, id);
	}

	public inline function deactivate():Void {
		Native.bodyDeactivate(world.handle, id);
	}

	/** False when the body is static or sleeping. **/
	public var active(get, never):Bool;

	inline function get_active():Bool {
		return Native.bodyIsActive(world.handle, id);
	}

	public inline function setFriction(v:Float):Void {
		Native.bodySetFriction(world.handle, id, v);
	}

	public inline function setRestitution(v:Float):Void {
		Native.bodySetRestitution(world.handle, id, v);
	}

	/** Multiplier for the world gravity on this body (1 = normal, 0 = floats). **/
	public inline function setGravityFactor(v:Float):Void {
		Native.bodySetGravityFactor(world.handle, id, v);
	}

	public var motionType(get, never):MotionType;

	inline function get_motionType():MotionType {
		return cast Native.bodyGetMotionType(world.handle, id);
	}

	/**
		Switches between `Dynamic` and `Kinematic` (e.g. while the player carries the body). Bodies
		created `Static` cannot become kinematic or dynamic (throws).
	**/
	public inline function setMotionType(m:MotionType, activate = true):Void {
		Native.bodySetMotionType(world.handle, id, m, activate);
	}

	/**
		Enables/disables contact events for this body, see `World.drainContacts`. Contacts that already
		exist when reporting is enabled give no events: the pair begins with its next new contact point.
	**/
	public inline function setReportContacts(report:Bool):Void {
		Native.bodySetReportContacts(world.handle, id, report);
	}
}
