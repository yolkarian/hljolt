package jolt;

/**
	A contact begin/end event between two bodies, see `World.drainContacts`.

	A pair begins touching when its first contact point appears and ends when its last one is gone.
	Contacts also end when one of the bodies falls asleep or is removed (the end event then arrives
	during the next `World.step`). Static sensors only detect awake (active) bodies; use a kinematic
	sensor with `allowSleeping: false` to keep detecting sleeping ones.
**/
class ContactEvent {
	/** Size of one event in the native buffer (bytes). **/
	public static inline var SIZE = 40;

	/** True when the bodies started touching, false when they stopped. **/
	public var begin:Bool = false;

	/** Native body id of the first body; `body1 < body2` (unsigned). See `World.getBody`. **/
	public var body1:Int = -1;
	/** Native body id of the second body; `body1 < body2` (unsigned). See `World.getBody`. **/
	public var body2:Int = -1;

	/** Begin only: X coordinate of a world-space contact point (m). **/
	public var x:Float = 0;
	/** Begin only: Y coordinate of a world-space contact point (m). **/
	public var y:Float = 0;
	/** Begin only: Z coordinate of a world-space contact point (m). **/
	public var z:Float = 0;

	/** Begin only: X component of the contact normal pointing from body1 towards body2. **/
	public var nx:Float = 0;
	/** Begin only: Y component of the contact normal pointing from body1 towards body2. **/
	public var ny:Float = 0;
	/** Begin only: Z component of the contact normal pointing from body1 towards body2. **/
	public var nz:Float = 0;

	/** Begin only: speed (m/s) at which the bodies approached along the normal, e.g. for impact sounds. **/
	public var speed:Float = 0;

	/** Creates an empty event (filled by `World.drainContacts`). **/
	public function new() {}

	/**
		True when `id` is one of the two bodies.
		@param id Native body id to test.
		@return True when `id` is `body1` or `body2`.
	**/
	public inline function involves(id:Int):Bool {
		return body1 == id || body2 == id;
	}

	/**
		The body paired with `id` (which must be one of the two).
		@param id Native body id; must be `body1` or `body2`.
		@return The other body's native id.
		@see `World.getBody`
	**/
	public inline function other(id:Int):Int {
		return body1 == id ? body2 : body1;
	}

	@:allow(jolt.World)
	function read(b:hl.Bytes, pos:Int):Void {
		begin = b.getI32(pos) == 1;
		body1 = b.getI32(pos + 4);
		body2 = b.getI32(pos + 8);
		x = b.getF32(pos + 12);
		y = b.getF32(pos + 16);
		z = b.getF32(pos + 20);
		nx = b.getF32(pos + 24);
		ny = b.getF32(pos + 28);
		nz = b.getF32(pos + 32);
		speed = b.getF32(pos + 36);
	}

	/** Returns a human-readable summary of the event. **/
	public function toString():String {
		return begin ? 'ContactEvent(begin $body1-$body2 at ($x, $y, $z) n=($nx, $ny, $nz) speed=$speed)' : 'ContactEvent(end $body1-$body2)';
	}
}
