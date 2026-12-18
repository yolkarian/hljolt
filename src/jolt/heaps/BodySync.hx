package jolt.heaps;

#if heaps
/**
	Copies body transforms to Heaps objects with one native call per `sync`.

	Heaps and hljolt's default world are both Z-up, so positions and rotations are used as is. The
	objects must not have a parent with its own transform (or the body transforms must be expressed in
	that parent's space). Rotations are written into each object's own quaternion (`getRotationQuat`).
**/
class BodySync {
	/** The world whose bodies are synced. **/
	public var world(default, null):World;
	/** Number of body/object pairs currently synced. **/
	public var count(default, null):Int = 0;

	var ids:hl.Bytes;
	var out:hl.Bytes;
	var capacity:Int = 0;
	var bodies:Array<Body> = [];
	var objects:Array<h3d.scene.Object> = [];

	/**
		Creates a sync for the given world.
		@param world World whose bodies will be followed.
	**/
	public function new(world:World) {
		this.world = world;
	}

	/**
		Makes `obj` follow `body` (an object may only be added once).
		@param body Body of this sync's world.
		@param obj Heaps object to move to the body's transform on `sync`.
		@throws String when `body` belongs to another world.
	**/
	public function add(body:Body, obj:h3d.scene.Object):Void {
		if (body.world != world)
			throw "jolt: body belongs to another world";
		if (count == capacity) {
			var cap = capacity == 0 ? 64 : capacity * 2;
			var nids = new hl.Bytes(cap * 4);
			if (count > 0)
				nids.blit(0, ids, 0, count * 4);
			ids = nids;
			out = new hl.Bytes(cap * 28);
			capacity = cap;
		}
		ids.setI32(count * 4, body.id);
		bodies.push(body);
		objects.push(obj);
		count++;
	}

	/**
		Stops syncing `obj`; returns false if it was not synced.
		@param obj Object passed to `add`.
		@return True when `obj` was removed, false if it was not synced.
	**/
	public function remove(obj:h3d.scene.Object):Bool {
		var i = objects.indexOf(obj);
		if (i < 0)
			return false;
		var last = count - 1;
		if (i != last) {
			ids.setI32(i * 4, ids.getI32(last * 4));
			bodies[i] = bodies[last];
			objects[i] = objects[last];
		}
		bodies.pop();
		objects.pop();
		count--;
		return true;
	}

	/**
		Reads every body transform (one native call) and applies it to its object. Call after `World.step`.
		@throws String when the world was destroyed.
	**/
	public function sync():Void {
		if (count == 0)
			return;
		world.readTransforms(ids, count, out);
		for (i in 0...count) {
			var o = objects[i];
			var p = i * 28;
			o.setPosition(out.getF32(p), out.getF32(p + 4), out.getF32(p + 8));
			var q = o.getRotationQuat();
			q.set(out.getF32(p + 12), out.getF32(p + 16), out.getF32(p + 20), out.getF32(p + 24));
			o.setRotationQuat(q); // marks the transform dirty
		}
	}
}
#end
