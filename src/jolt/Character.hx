package jolt;

import jolt.Native;

/**
	Kinematic capsule character controller (`JPH::CharacterVirtual`): walks on slopes up to a max
	angle, climbs stairs, sticks to the floor, rides moving platforms and pushes dynamic bodies.

	The position is the bottom of the capsule. Up is the opposite of the world gravity when the
	character is created (+Z by default). State fields are refreshed by `update` and `refresh`.
	Call from the world's thread, between `World.step` calls. Native calls throw once the world or the
	character was destroyed.
**/
class Character {
	/** Owning world. **/
	public var world(default, null):World;

	/** Native handle. **/
	public var handle(default, null):CharacterHandle;

	/** The settings used to create the character (the `stepUp` and `stickToFloor` fields are updated by `setStepSettings`). **/
	public var settings(default, null):CharacterSettings;

	/** X coordinate of the feet position (m). **/
	public var x(default, null):Float = 0;
	/** Y coordinate of the feet position (m). **/
	public var y(default, null):Float = 0;
	/** Z coordinate of the feet position (m). **/
	public var z(default, null):Float = 0;

	/** X component of the linear velocity (m/s). **/
	public var vx(default, null):Float = 0;
	/** Y component of the linear velocity (m/s). **/
	public var vy(default, null):Float = 0;
	/** Z component of the linear velocity (m/s). **/
	public var vz(default, null):Float = 0;

	/** Ground contact state from the last `update` or `refresh`. **/
	public var groundState(default, null):GroundState = InAir;

	/**
		The kinematic inner body (see `CharacterSettings.innerBodyLayer`), null if none. It follows the
		capsule on every `update`: only read from it. It is not registered in the world (`World.getBody`
		returns null for its id, so that the world does not keep dropped characters alive): compare ids,
		e.g. `event.other(door.id) == player.body.id`.
	**/
	public var body(default, null):Null<Body>;

	/** True when standing on something that supports the character (`OnGround` or `OnSteepGround`). **/
	public var supported(default, null):Bool = false;

	var buf:hl.Bytes;

	/**
		Creates a character in `world`. Up is the opposite of the world gravity at creation time.
		@param world World the character lives in.
		@param settings Creation settings (defaults used when omitted).
		@throws String when `world` was destroyed, `settings.layer` or `settings.innerBodyLayer` is out of range, `settings.radius` is not positive, or an inner body is requested (`innerBodyLayer >= 0`) and the world is out of bodies (`WorldSettings.maxBodies` reached).
	**/
	public function new(world:World, ?settings:CharacterSettings) {
		var s:CharacterSettings = settings == null ? {} : settings;
		this.world = world;
		this.settings = s;
		var p = new hl.Bytes(44);
		var values = [
			s.x, s.y, s.z, s.radius, s.height, s.maxSlopeAngle, s.maxStrength, s.padding, s.predictiveContactDistance, s.stepUp, s.stickToFloor
		];
		for (i in 0...values.length)
			p.setF32(i * 4, values[i]);
		handle = Native.charCreate(world.handle, s.layer, s.innerBodyLayer, p);
		var id = Native.charGetInnerBody(handle);
		if (id != -1)
			body = @:privateAccess new Body(world, id, null, true);
		buf = new hl.Bytes(32);
		refresh();
	}

	/**
		Changes the stair height and stick-to-floor distance used by `update` (0 disables either).
		@param stepUp Maximum stair height climbed automatically (m).
		@param stickToFloor Maximum distance the character snaps down to stay on the floor (m).
		@throws String when the world or the character was destroyed.
	**/
	public function setStepSettings(stepUp:Float, stickToFloor:Float):Void {
		settings.stepUp = stepUp;
		settings.stickToFloor = stickToFloor;
		Native.charSetSteps(handle, stepUp, stickToFloor);
	}

	/**
		Moves the character for `dt` seconds. (vx, vy, vz) is the desired velocity, usually
		horizontal (the vertical part is driven by gravity / ground). `jumpSpeed` > 0 jumps when
		on the ground. Returns the new ground state and refreshes the state fields.
		@param dt Time step (s).
		@param vx Desired X velocity (m/s).
		@param vy Desired Y velocity (m/s).
		@param vz Desired Z velocity (m/s).
		@param jumpSpeed Upward jump speed (m/s); 0 = no jump.
		@return New ground state.
		@throws String when the world or the character was destroyed.
	**/
	public function update(dt:Float, vx:Float, vy:Float, vz:Float, jumpSpeed = 0.):GroundState {
		Native.charUpdate(handle, dt, vx, vy, vz, jumpSpeed);
		refresh();
		return groundState;
	}

	/**
		Re-reads position, velocity and ground state from the native character.
		@throws String when the world or the character was destroyed.
	**/
	public function refresh():Void {
		Native.charGet(handle, buf);
		x = buf.getF32(0);
		y = buf.getF32(4);
		z = buf.getF32(8);
		vx = buf.getF32(12);
		vy = buf.getF32(16);
		vz = buf.getF32(20);
		groundState = buf.getI32(24);
		supported = buf.getI32(28) != 0;
	}

	/**
		Teleports the character (velocity is kept, use `setVelocity` to reset it).
		@param x X coordinate of the feet (m).
		@param y Y coordinate of the feet (m).
		@param z Z coordinate of the feet (m).
		@throws String when the world or the character was destroyed.
	**/
	public function setPosition(x:Float, y:Float, z:Float):Void {
		Native.charSetPosition(handle, x, y, z);
		refresh();
	}

	/**
		Sets the character velocity and refreshes the state fields.
		@param vx X velocity (m/s).
		@param vy Y velocity (m/s).
		@param vz Z velocity (m/s).
		@throws String when the world or the character was destroyed.
	**/
	public function setVelocity(vx:Float, vy:Float, vz:Float):Void {
		Native.charSetVelocity(handle, vx, vy, vz);
		refresh();
	}

	/**
		Ground normal (zero when in the air).
		@param out Optional vector to fill instead of allocating a new one.
		@return Unit ground normal.
		@throws String when the world or the character was destroyed.
	**/
	public function getGroundNormal(?out:Vec3):Vec3 {
		Native.charGetGround(handle, buf);
		return (out == null ? new Vec3() : out).set(buf.getF32(0), buf.getF32(4), buf.getF32(8));
	}

	/**
		Velocity of the ground the character stands on (moving platforms).
		@param out Optional vector to fill instead of allocating a new one.
		@return Ground velocity (m/s).
		@throws String when the world or the character was destroyed.
	**/
	public function getGroundVelocity(?out:Vec3):Vec3 {
		Native.charGetGround(handle, buf);
		return (out == null ? new Vec3() : out).set(buf.getF32(12), buf.getF32(16), buf.getF32(20));
	}

	/**
		Native id of the body the character stands on (-1 if none), see `World.getBody`.
		@return Native body id, or -1.
		@throws String when the world or the character was destroyed.
	**/
	public function getGroundBodyId():Int {
		Native.charGetGround(handle, buf);
		return buf.getI32(24);
	}

	/** Frees the native character and its inner body (also done by `World.destroy` and the GC). **/
	public function destroy():Void {
		Native.charDestroy(handle);
		body = null;
	}
}
