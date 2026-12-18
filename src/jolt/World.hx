package jolt;

import jolt.Native;

/**
	A Jolt `PhysicsSystem` with its job system and temp allocator.

	Threading: call every method from one HashLink thread, never concurrently with `step`.
	Lifetime: call `destroy` when done; it frees all native memory, bodies and characters at once.
	The GC finalizer only does the same as a safety net. Most methods throw once the world was destroyed.
**/
class World {
	/** Native handle. **/
	public var handle(default, null):WorldHandle;

	/** Number of object layers. **/
	public var numLayers(default, null):Int;

	@:allow(jolt) var scratch:hl.Bytes;

	var bodies:Map<Int, Body> = new Map();
	var contactBuf:hl.Bytes;
	var contactEvent:ContactEvent;

	/**
		Creates a world with the given settings.
		@param settings Creation settings (defaults used when omitted).
		@throws String when `settings.numLayers` is not in 1..32.
	**/
	public function new(?settings:WorldSettings) {
		var s:WorldSettings = settings == null ? {} : settings;
		handle = Native.worldCreate(s.maxBodies, s.threads, s.numLayers, s.tempAllocatorBytes);
		numLayers = s.numLayers;
		scratch = new hl.Bytes(64);
		Native.worldSetGravity(handle, s.gravityX, s.gravityY, s.gravityZ);
	}

	/** False after `destroy`. **/
	public var alive(get, never):Bool;

	inline function get_alive():Bool {
		return Native.worldIsAlive(handle);
	}

	/** Frees the native world, its bodies and characters. Further calls on it throw. **/
	public function destroy():Void {
		Native.worldDestroy(handle);
		bodies.clear();
	}

	/**
		Advances the simulation by `dt` seconds, split in `collisionSteps` sub-steps (use more when
		`dt` > 1/60 s). Returns `UpdateError` flags (0 = ok).
		@param dt Time step (s).
		@param collisionSteps Number of collision sub-steps (at least 1).
		@return `UpdateError` bit flags; 0 = ok.
		@throws String when the world was destroyed.
	**/
	public inline function step(dt:Float, collisionSteps = 1):UpdateError {
		return Native.worldStep(handle, dt, collisionSteps);
	}

	/**
		Sets the world gravity.
		@param x X component (m/s^2).
		@param y Y component (m/s^2).
		@param z Z component (m/s^2).
		@throws String when the world was destroyed.
	**/
	public inline function setGravity(x:Float, y:Float, z:Float):Void {
		Native.worldSetGravity(handle, x, y, z);
	}

	/**
		Reads the world gravity.
		@param out Optional vector to fill instead of allocating a new one.
		@return Gravity (m/s^2).
		@throws String when the world was destroyed.
	**/
	public function getGravity(?out:Vec3):Vec3 {
		Native.worldGetGravity(handle, scratch);
		return (out == null ? new Vec3() : out).set(scratch.getF32(0), scratch.getF32(4), scratch.getF32(8));
	}

	/**
		Enables/disables collisions between two object layers (symmetric). Call between steps.
		@param a First object layer.
		@param b Second object layer.
		@param enabled True to make the layers collide.
		@throws String when the world was destroyed or either layer is out of range.
	**/
	public inline function setLayerCollision(a:Int, b:Int, enabled:Bool):Void {
		Native.worldSetLayerCollision(handle, a, b, enabled);
	}

	/**
		Whether bodies on layers `a` and `b` collide.
		@param a First object layer.
		@param b Second object layer.
		@return True when the two layers collide.
		@throws String when the world was destroyed.
	**/
	public inline function getLayerCollision(a:Int, b:Int):Bool {
		return Native.worldGetLayerCollision(handle, a, b);
	}

	/**
		Solver settings: velocity/position iterations (Jolt defaults 10 / 2; pass 0 to keep the
		current value) and whether bodies may go to sleep.
		@param velocitySteps Velocity solver iterations (0 = keep current).
		@param positionSteps Position solver iterations (0 = keep current).
		@param allowSleeping Whether bodies may go to sleep.
		@throws String when the world was destroyed.
	**/
	public inline function setSolverSettings(velocitySteps:Int, positionSteps:Int, allowSleeping:Bool):Void {
		Native.worldSetSolver(handle, velocitySteps, positionSteps, allowSleeping);
	}

	/**
		Rebuilds the broad phase trees; call once after adding many bodies before the first step.
		@throws String when the world was destroyed.
	**/
	public inline function optimizeBroadPhase():Void {
		Native.worldOptimizeBroadPhase(handle);
	}

	/**
		Creates a body and adds it to the world.
		@param shape Shape of the new body; mesh shapes can only be used by static bodies.
		@param settings Creation settings (defaults used when omitted).
		@return The new body.
		@throws String when the world was destroyed, `shape` was disposed, the layer or motion type is invalid, the world is out of bodies (`WorldSettings.maxBodies` reached), or the shape is a mesh (static-only) and the body is not static.
	**/
	public function createBody(shape:Shape, ?settings:BodySettings):Body {
		var s:BodySettings = settings == null ? {} : settings;
		var layer = s.layer >= 0 ? s.layer : (s.motion == Static ? Layers.STATIC : Layers.MOVING);
		var flags = (s.sensor ? 1 : 0) | (s.allowSleeping ? 0 : 2) | (s.activate ? 0 : 4) | (s.ccd ? 8 : 0) | (s.reportContacts ? 16 : 0);
		var p = scratch;
		p.setF32(0, s.x);
		p.setF32(4, s.y);
		p.setF32(8, s.z);
		p.setF32(12, s.qx);
		p.setF32(16, s.qy);
		p.setF32(20, s.qz);
		p.setF32(24, s.qw);
		p.setF32(28, s.friction);
		p.setF32(32, s.restitution);
		p.setF32(36, s.mass);
		p.setF32(40, s.linearDamping);
		p.setF32(44, s.angularDamping);
		p.setF32(48, s.gravityFactor);
		var id = Native.bodyCreate(handle, shape.handle, s.motion, layer, flags, p);
		var b = new Body(this, id, s.userData, false);
		bodies.set(id, b);
		return b;
	}

	/** Writes a Float32[7] transform block (x, y, z, qx, qy, qz, qw) into the scratch buffer. **/
	@:allow(jolt) function packTransform(x:Float, y:Float, z:Float, q:Quat):hl.Bytes {
		var p = scratch;
		p.setF32(0, x);
		p.setF32(4, y);
		p.setF32(8, z);
		p.setF32(12, q.x);
		p.setF32(16, q.y);
		p.setF32(20, q.z);
		p.setF32(24, q.w);
		return p;
	}

	/**
		Removes and destroys a body of this world.
		@param b Body to remove.
		@throws String when `b` belongs to another world or is a character's inner body (use `Character.destroy`).
	**/
	public function removeBody(b:Body):Void {
		if (b.world != this)
			throw "jolt: body belongs to another world";
		if (b.characterOwned)
			throw "jolt: a character's inner body is removed by Character.destroy";
		if (bodies.remove(b.id) && alive)
			Native.bodyRemove(handle, b.id);
	}

	/**
		The `Body` with the given native id (e.g. `RayHit.bodyId`), or null.
		@param id Native body id.
		@return The body, or null when unknown.
	**/
	public inline function getBody(id:Int):Null<Body> {
		return bodies.get(id);
	}

	/**
		Casts a ray from (ox, oy, oz) along (dx, dy, dz); the direction's length is the ray length.
		Fills `hit` and returns true on a hit. `layerMask` selects object layers (bit per layer),
		`ignore` excludes one body.
		@param ox Ray origin X (m).
		@param oy Ray origin Y (m).
		@param oz Ray origin Z (m).
		@param dx Ray direction X; its length is the ray length (m).
		@param dy Ray direction Y; its length is the ray length (m).
		@param dz Ray direction Z; its length is the ray length (m).
		@param hit Receives the hit details (on a miss `fraction` is -1 and `bodyId` is -1).
		@param layerMask Bit mask of object layers to test (default `Layers.ALL`).
		@param ignore Optional body to exclude from the cast.
		@return True when the ray hit something.
		@throws String when the world was destroyed.
	**/
	public function raycast(ox:Float, oy:Float, oz:Float, dx:Float, dy:Float, dz:Float, hit:RayHit, layerMask = Layers.ALL, ?ignore:Body):Bool {
		var b = scratch;
		var ok = Native.worldRaycast(handle, ox, oy, oz, dx, dy, dz, layerMask, ignore == null ? -1 : ignore.id, b);
		hit.fraction = b.getF32(0);
		hit.bodyId = b.getI32(28);
		if (ok) {
			hit.x = b.getF32(4);
			hit.y = b.getF32(8);
			hit.z = b.getF32(12);
			hit.nx = b.getF32(16);
			hit.ny = b.getF32(20);
			hit.nz = b.getF32(24);
		}
		return ok;
	}

	/**
		Bulk transform read: `ids` holds `count` Int32 body ids, `out` receives 7 Float32 per body
		(x, y, z, qx, qy, qz, qw). One native call for all bodies, e.g. to sync render objects.
		@param ids Int32 native body ids (`count` entries).
		@param count Number of bodies.
		@param out Receives 7 Float32 per body: x, y, z (m), qx, qy, qz, qw.
		@throws String when the world was destroyed.
	**/
	public inline function readTransforms(ids:hl.Bytes, count:Int, out:hl.Bytes):Void {
		Native.worldReadTransforms(handle, ids, count, out);
	}

	/**
		Bulk matrix read: `out` receives 12 Float32 per body, the affine matrix [R | t] row by row
		(r00 r01 r02 tx, r10 r11 r12 ty, r20 r21 r22 tz). This is how hxsl packs a `Mat3x4` (the
		absolute position of a Heaps object), so the block can be uploaded as GPU instance data as is.
		@param ids Int32 native body ids (`count` entries).
		@param count Number of bodies.
		@param out Receives 12 Float32 per body: the [R | t] rows (translation in m).
		@throws String when the world was destroyed.
	**/
	public inline function readMatrices(ids:hl.Bytes, count:Int, out:hl.Bytes):Void {
		Native.worldReadMatrices(handle, ids, count, out);
	}

	/**
		Calls `f` for every contact begin/end event since the last call and returns the number of
		events. Steps come in order; within one `step` events are grouped by body pair (ascending ids)
		and each pair's events are in time order. Events are reported for body pairs where one body is a
		sensor or was created with `reportContacts` (see `BodySettings`). `f` receives the same
		`ContactEvent` instance every time: copy what you keep. World methods (e.g. `removeBody`) may be
		called from `f`.
		@param f Called with each event; receives the same `ContactEvent` instance every time.
		@return Number of events delivered.
		@throws String when the world was destroyed.
	**/
	public function drainContacts(f:ContactEvent->Void):Int {
		if (contactBuf == null) {
			contactBuf = new hl.Bytes(ContactEvent.SIZE * 64);
			contactEvent = new ContactEvent();
		}
		var total = 0;
		while (true) {
			var n = Native.worldReadContacts(handle, contactBuf, 64);
			for (i in 0...n) {
				contactEvent.read(contactBuf, i * ContactEvent.SIZE);
				f(contactEvent);
			}
			total += n;
			if (n < 64)
				return total;
		}
	}

	/**
		Number of contact events discarded since the last call because more than 65536 events were
		waiting (`drainContacts` was not called often enough).
		@return Number of dropped events; resets the counter.
		@throws String when the world was destroyed.
	**/
	public inline function takeDroppedContacts():Int {
		return Native.worldTakeDroppedContacts(handle);
	}

	/**
		Bodies in the world (including characters' inner bodies, if any).
		@throws String when the world was destroyed.
	**/
	public var bodyCount(get, never):Int;

	inline function get_bodyCount():Int {
		return Native.worldBodyCount(handle);
	}

	/**
		Awake (simulated) rigid bodies.
		@throws String when the world was destroyed.
	**/
	public var activeBodyCount(get, never):Int;

	inline function get_activeBodyCount():Int {
		return Native.worldActiveCount(handle);
	}

	/**
		Maximum number of jobs running in parallel during `step` (workers + calling thread).
		@throws String when the world was destroyed.
	**/
	public var threadCount(get, never):Int;

	inline function get_threadCount():Int {
		return Native.worldThreadCount(handle);
	}

	/**
		Bytes currently allocated by Jolt (all worlds and shapes).
		@return Bytes currently allocated.
	**/
	public static inline function nativeMemory():Float {
		return Native.memNow();
	}

	/**
		Peak bytes allocated by Jolt since startup.
		@return Peak bytes allocated.
	**/
	public static inline function nativeMemoryPeak():Float {
		return Native.memPeak();
	}
}
