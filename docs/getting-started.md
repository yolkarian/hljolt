# Getting started

This page walks through a small program, then covers the conventions every other guide relies on: units, axes, the frame loop, cleanup and errors. It assumes `jolt.hdll` is built and the Haxe library is installed (see [Installation](installation.md)).

## A first program

```haxe
import jolt.*;

class Main {
	static function main() {
		// 1. A world: Z-up, gravity (0, 0, -9.81), a worker thread pool sized to the CPU
		var world = new World({threads: -1});

		// 2. Static ground from a triangle mesh: Float32 xyz per vertex, Int32 indices,
		//    triangles counter-clockwise when seen from above
		var ground = Shape.meshFromArrays([-10, -10, 0, 10, -10, 0, 10, 10, 0, -10, 10, 0], [0, 1, 2, 0, 2, 3]);
		world.createBody(ground, {motion: Static});

		// 3. A dynamic crate (1 m cube, 1000 kg/m^3 -> 1000 kg) dropped from 5 m
		var crate = world.createBody(Shape.box(0.5, 0.5, 0.5), {z: 5, friction: 0.5});

		// 4. A capsule character standing at (2, 0, 0)
		var player = new Character(world, {x: 2, radius: 0.3, height: 1.7});

		// 5. Simulate 5 seconds at 60 Hz
		var hit = new RayHit();
		for (frame in 0...300) {
			player.update(1 / 60, 1.5, 0, 0); // walk along +X at 1.5 m/s
			world.step(1 / 60);
			if (world.raycast(0, 0, 10, 0, 0, -20, hit))
				trace('ray hit body ${hit.bodyId} at z=${hit.z}');
		}
		trace(crate.getPosition(), player.groundState);

		// 6. Free everything
		world.destroy();
	}
}
```

```hxml
-lib hljolt
-main Main
-hl main.hl
```

What the program uses:

- **`World`** owns everything that is simulated: bodies, characters, the job system and the temporary memory used during a step. See [Worlds](worlds.md).
- **`Shape`** describes geometry. Shapes are immutable and can be shared by many bodies. See [Shapes](shapes.md).
- **`World.createBody`** adds a rigid body with a shape and settings (`BodySettings`). Every setting is optional; the default is a dynamic body at the origin. See [Bodies](bodies.md).
- **`Character`** is a capsule controller for players and NPCs. You give it a desired velocity and it handles gravity, slopes and stairs. See [Characters](characters.md).
- **`World.step`** advances the simulation. Read body state between steps.
- **`World.raycast`** casts a ray and fills a reusable `RayHit`.

## Units and axes

- **SI units:** meters, seconds, kilograms, newtons. Densities are kg/m³ (default 1000, water). Angles are radians, except `CharacterSettings.maxSlopeAngle`, which is in degrees.
- **Up is wherever gravity is not.** The default gravity `(0, 0, -9.81)` gives a Z-up world, which matches Heaps and Blender. For a Y-up world pass `{gravityY: -9.81, gravityZ: 0}` to `new World`. Characters take their up direction from the gravity when they are created.
- **Rotations are quaternions** `(x, y, z, w)`, with `Quat.fromAxisAngle` to build them. The native side normalizes what you pass in.
- **Body positions are the shape origin**, not the center of mass. For an offset or compound shape the two differ; see [Shapes](shapes.md#offset-and-compound-shapes).
- **A character's position is the bottom of its capsule** (its feet).

## The frame loop

Physics is most stable with a fixed time step. A typical game loop accumulates real time and steps in fixed increments:

```haxe
static inline var DT = 1 / 60;
var accumulator = 0.0;

function update(frameTime:Float) {
	accumulator += Math.min(frameTime, 0.25); // avoid a spiral of death after a hitch
	while (accumulator >= DT) {
		player.update(DT, inputX * speed, inputY * speed, 0, jumpPressed ? 5 : 0);
		world.step(DT);
		accumulator -= DT;
	}
	world.drainContacts(onContact);           // events of all steps since the last frame
	sync.sync();                              // copy body transforms to the scene (Heaps)
}
```

For larger steps, split the collision detection: `world.step(1 / 30, 2)` runs two collision sub-steps per call. Jolt recommends one collision step per 1/60 s.

`step` returns `UpdateError` flags. A non-zero value means Jolt ran out of room for contacts that step (some contacts were dropped). Raise `WorldSettings.maxBodies` if you see it.

## Getters and allocations

Getters that return a vector take an optional `out` object, so a game loop does not need to allocate:

```haxe
var pos = new Vec3();
var rot = new Quat();
crate.getTransform(pos, rot);        // one native call, no allocation
crate.getLinearVelocity(pos);        // reuses pos
```

For many bodies at once use `World.readTransforms` or `World.readMatrices`, which read every body in one native call into an `hl.Bytes` buffer (see [Bodies](bodies.md#bulk-reads)).

## Cleanup

- `world.destroy()` frees the world with all its bodies and characters immediately. Calls on a destroyed world throw.
- `shape.dispose()` drops your reference to a shape. Bodies keep their own reference, so disposing right after creating the bodies is safe.
- `character.destroy()` removes a single character.
- `body.remove()` (or `world.removeBody(body)`) removes a single body.

Worlds, shapes and characters also have GC finalizers as a safety net, but the GC does not know how much native memory they hold, so do not rely on it for timing. See [Memory, threading and the GC](memory-and-threading.md).

## Errors

Invalid use throws a Haxe exception (a `String` starting with `jolt:`) instead of crashing:

- using a destroyed world, a disposed shape or a destroyed character;
- a layer index out of range, or more bodies than `maxBodies`;
- a mesh shape on a non-static body, or making a body that was created static dynamic;
- removing a body through another world, or removing a character's inner body directly.

```haxe
try
	world.createBody(meshShape, {motion: Dynamic})
catch (e:Dynamic)
	trace(e); // jolt: this shape (mesh) can only be used by static bodies
```

## Threads

Use a world from one HashLink thread and never call into it while `step` runs on another thread. `step` itself runs Jolt's worker threads and releases the GC while they run, so other HashLink threads keep working. See [Memory, threading and the GC](memory-and-threading.md).

## Next steps

- Build levels from meshes and compounds: [Shapes](shapes.md).
- Triggers and impact sounds: [Contact events and sensors](contacts.md).
- Render with Heaps: [Using hljolt with Heaps](heaps.md).
