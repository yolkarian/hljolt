package jolt;

import jolt.Native;

/**
	A rigid body in a `World`. Created with `World.createBody`, removed with `remove` (or with the
	world). Getters accept an optional `out` object to avoid allocations; they read the current
	state, so call them between `World.step` calls, never during one.
	Native calls throw once the body's world was destroyed.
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

	/**
		True while the body is in the world (false once removed or the world destroyed).
	**/
	public var valid(get, never):Bool;

	function get_valid():Bool {
		return world.alive && Native.bodyIsValid(world.handle, id);
	}

	/**
		Removes and destroys the body.
		@throws String when the body is a character's inner body (see `CharacterSettings.innerBodyLayer`); use `Character.destroy` instead.
	**/
	public function remove():Void {
		world.removeBody(this);
	}

	/**
		Reads the body position in world space.
		@param out Optional vector to fill instead of allocating a new one.
		@return Position (m).
		@throws String when the world was destroyed.
	**/
	public function getPosition(?out:Vec3):Vec3 {
		var b = world.scratch;
		Native.bodyGetTransform(world.handle, id, b);
		return (out == null ? new Vec3() : out).set(b.getF32(0), b.getF32(4), b.getF32(8));
	}

	/**
		Reads the body rotation.
		@param out Optional quaternion to fill instead of allocating a new one.
		@return Rotation quaternion.
		@throws String when the world was destroyed.
	**/
	public function getRotation(?out:Quat):Quat {
		var b = world.scratch;
		Native.bodyGetTransform(world.handle, id, b);
		return (out == null ? new Quat() : out).set(b.getF32(12), b.getF32(16), b.getF32(20), b.getF32(24));
	}

	/**
		Reads position and rotation with a single native call.
		@param pos Receives the position (m).
		@param rot Receives the rotation quaternion.
		@throws String when the world was destroyed.
	**/
	public function getTransform(pos:Vec3, rot:Quat):Void {
		var b = world.scratch;
		Native.bodyGetTransform(world.handle, id, b);
		pos.set(b.getF32(0), b.getF32(4), b.getF32(8));
		rot.set(b.getF32(12), b.getF32(16), b.getF32(20), b.getF32(24));
	}

	/**
		Reads the linear velocity.
		@param out Optional vector to fill instead of allocating a new one.
		@return Linear velocity (m/s).
		@throws String when the world was destroyed.
	**/
	public function getLinearVelocity(?out:Vec3):Vec3 {
		var b = world.scratch;
		Native.bodyGetVelocity(world.handle, id, b);
		return (out == null ? new Vec3() : out).set(b.getF32(0), b.getF32(4), b.getF32(8));
	}

	/**
		Reads the angular velocity.
		@param out Optional vector to fill instead of allocating a new one.
		@return Angular velocity (rad/s).
		@throws String when the world was destroyed.
	**/
	public function getAngularVelocity(?out:Vec3):Vec3 {
		var b = world.scratch;
		Native.bodyGetVelocity(world.handle, id, b);
		return (out == null ? new Vec3() : out).set(b.getF32(12), b.getF32(16), b.getF32(20));
	}

	/**
		Teleports the body.
		@param x X coordinate (m).
		@param y Y coordinate (m).
		@param z Z coordinate (m).
		@param activate Wake the body if true (default; ignored for static bodies).
		@throws String when the world was destroyed.
	**/
	public inline function setPosition(x:Float, y:Float, z:Float, activate = true):Void {
		Native.bodySetPosition(world.handle, id, x, y, z, activate);
	}

	/**
		Teleports the body to rotation `q`.
		@param q New rotation quaternion (normalized natively).
		@param activate Wake the body if true (default; ignored for static bodies).
		@throws String when the world was destroyed.
	**/
	public inline function setRotation(q:Quat, activate = true):Void {
		Native.bodySetRotation(world.handle, id, q.x, q.y, q.z, q.w, activate);
	}

	/**
		Teleports the body to position (x, y, z) and rotation `q` in one call.
		@param x X coordinate (m).
		@param y Y coordinate (m).
		@param z Z coordinate (m).
		@param q New rotation quaternion (normalized natively).
		@param activate Wake the body if true (default; ignored for static bodies).
		@throws String when the world was destroyed.
	**/
	public function setTransform(x:Float, y:Float, z:Float, q:Quat, activate = true):Void {
		Native.bodySetTransform(world.handle, id, world.packTransform(x, y, z, q), activate);
	}

	/**
		Sets the linear velocity (m/s) and wakes the body up if needed.
		@param x X component (m/s).
		@param y Y component (m/s).
		@param z Z component (m/s).
		@throws String when the world was destroyed.
	**/
	public inline function setLinearVelocity(x:Float, y:Float, z:Float):Void {
		Native.bodySetLinearVelocity(world.handle, id, x, y, z);
	}

	/**
		Sets the angular velocity (rad/s) and wakes the body up if needed.
		@param x X component (rad/s).
		@param y Y component (rad/s).
		@param z Z component (rad/s).
		@throws String when the world was destroyed.
	**/
	public inline function setAngularVelocity(x:Float, y:Float, z:Float):Void {
		Native.bodySetAngularVelocity(world.handle, id, x, y, z);
	}

	/**
		Applies an impulse (kg m/s) at the center of mass; dynamic bodies only, wakes the body.
		@param x X component (kg m/s).
		@param y Y component (kg m/s).
		@param z Z component (kg m/s).
		@throws String when the world was destroyed.
	**/
	public inline function addImpulse(x:Float, y:Float, z:Float):Void {
		Native.bodyAddImpulse(world.handle, id, x, y, z);
	}

	/**
		Applies a force (N) at the center of mass during the next step; dynamic bodies only, wakes the body.
		@param x X component (N).
		@param y Y component (N).
		@param z Z component (N).
		@throws String when the world was destroyed.
	**/
	public inline function addForce(x:Float, y:Float, z:Float):Void {
		Native.bodyAddForce(world.handle, id, x, y, z);
	}

	/**
		Kinematic bodies: sets velocities so the body reaches the target transform after `dt` seconds.
		@param x Target X coordinate (m).
		@param y Target Y coordinate (m).
		@param z Target Z coordinate (m).
		@param q Target rotation quaternion (normalized natively).
		@param dt Time to reach the target (s).
		@throws String when the world was destroyed.
	**/
	public function moveKinematic(x:Float, y:Float, z:Float, q:Quat, dt:Float):Void {
		Native.bodyMoveKinematic(world.handle, id, world.packTransform(x, y, z, q), dt);
	}

	/**
		Wakes the body (resets its sleep timer).
		@throws String when the world was destroyed.
	**/
	public inline function activate():Void {
		Native.bodyActivate(world.handle, id);
	}

	/**
		Deactivates the body (puts it to sleep).
		@throws String when the world was destroyed.
	**/
	public inline function deactivate():Void {
		Native.bodyDeactivate(world.handle, id);
	}

	/**
		False when the body is static or sleeping.
		@throws String when the world was destroyed.
	**/
	public var active(get, never):Bool;

	inline function get_active():Bool {
		return Native.bodyIsActive(world.handle, id);
	}

	/**
		Sets the friction coefficient (dimensionless, usually 0..1).
		@param v Friction coefficient.
		@throws String when the world was destroyed.
	**/
	public inline function setFriction(v:Float):Void {
		Native.bodySetFriction(world.handle, id, v);
	}

	/**
		Sets the restitution (bounciness: 0 = inelastic, 1 = fully elastic).
		@param v Restitution.
		@throws String when the world was destroyed.
	**/
	public inline function setRestitution(v:Float):Void {
		Native.bodySetRestitution(world.handle, id, v);
	}

	/**
		Multiplier for the world gravity on this body (1 = normal, 0 = floats).
		@param v Gravity multiplier.
		@throws String when the world was destroyed.
	**/
	public inline function setGravityFactor(v:Float):Void {
		Native.bodySetGravityFactor(world.handle, id, v);
	}

	/**
		Current motion type.
		@throws String when the world was destroyed.
	**/
	public var motionType(get, never):MotionType;

	inline function get_motionType():MotionType {
		return cast Native.bodyGetMotionType(world.handle, id);
	}

	/**
		Switches between `Dynamic` and `Kinematic` (e.g. while the player carries the body). Bodies
		created `Static` cannot become kinematic or dynamic (throws).
		@param m New motion type.
		@param activate Wake the body if true (default; ignored for `Static`).
		@throws String when the world was destroyed, the body was removed or was created `Static` (a mesh
		shape is static-only), or `m` is invalid.
	**/
	public inline function setMotionType(m:MotionType, activate = true):Void {
		Native.bodySetMotionType(world.handle, id, m, activate);
	}

	/**
		Enables/disables contact events for this body, see `World.drainContacts`. Contacts that already
		exist when reporting is enabled give no events: the pair begins with its next new contact point.
		@param report True to report contact begin/end events of this body.
		@throws String when the world was destroyed.
		@see `World.drainContacts`
	**/
	public inline function setReportContacts(report:Bool):Void {
		Native.bodySetReportContacts(world.handle, id, report);
	}
}
