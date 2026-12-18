# Worlds

A `World` is one Jolt `PhysicsSystem` together with its job system (worker threads) and its temporary allocator. Bodies and characters belong to exactly one world. Shapes do not belong to a world and can be shared across worlds.

## Creating a world

```haxe
var world = new World({
	maxBodies: 20000,
	threads: -1,
	numLayers: 4,
	gravityZ: -9.81,
});
```

All `WorldSettings` fields are optional:

| Field | Default | Meaning |
| --- | --- | --- |
| `maxBodies` | 10240 | Maximum number of bodies, including characters' inner bodies. It also sizes Jolt's body pair and contact constraint buffers (8 and 4 per body, at least 4096 and 2048) and the default temporary memory. Values below 16 are raised to 16. |
| `threads` | -1 | Worker threads for `step`: -1 = hardware threads minus one, 0 = run everything on the calling thread, n = n workers. |
| `numLayers` | 2 | Number of object layers, 1 to 32. See [object layers](#object-layers). |
| `gravityX/Y/Z` | (0, 0, -9.81) | Gravity in m/s². It also defines the up axis. |
| `tempAllocatorBytes` | 0 | Size of the temporary memory block used during `step` and character updates. 0 derives it from `maxBodies`. If a step needs more, Jolt's allocations fall back to the heap (slower) and a warning is printed once per world. |

Creating a world allocates its buffers up front, so the memory use is driven by `maxBodies`. Keep the number of worlds small; most games need one.

## Stepping

```haxe
var errors = world.step(1 / 60);       // one collision step
var errors = world.step(1 / 30, 2);    // two collision steps of 1/60 s each
if (errors != UpdateError.None)
	trace('contacts were dropped: $errors');
```

- `dt` is in seconds. Use a fixed value (see [the frame loop](getting-started.md#the-frame-loop)).
- `collisionSteps` splits the step for collision detection. Use one per 1/60 s of `dt`.
- The result is a set of `UpdateError` flags (`ManifoldCacheFull`, `BodyPairCacheFull`, `ContactConstraintsFull`); test one with `errors.has(UpdateError.BodyPairCacheFull)`. Any of them means some contacts were ignored during the step, so objects may sink into each other. Raise `maxBodies`.
- During `step` Jolt's worker threads run and the HashLink GC is released (other HashLink threads may allocate and collect). Do not call into the world from another thread meanwhile.
- After `step`, poll the events it produced with `drainContacts` (see [Contact events](contacts.md)).

Simulation results are deterministic: repeated runs with the same inputs, and runs with different thread counts, give identical results on the same build. Build with `JOLT_CROSS_PLATFORM_DETERMINISTIC` for identical results across platforms (see [Installation](installation.md#cmake-options)).

## Gravity and the up axis

```haxe
world.setGravity(0, -9.81, 0);   // switch to Y-up
var g = world.getGravity();
```

hljolt has no separate "up" setting: up is the opposite of gravity. This matters for characters, which read the gravity once when they are created (so create them after setting the gravity), and for GPU hair, which uses the gravity when it is created.

## Object layers

Every body has an object layer, an integer from 0 to `numLayers - 1`. Layers decide what can collide:

- **Layer 0, `Layers.STATIC`,** holds non-moving geometry. It is stored in Jolt's static broad phase tree and never collides with itself.
- **Every other layer is a moving layer.** `Layers.MOVING` (1) is the default for kinematic and dynamic bodies and for characters.
- **By default every layer collides with every other**, except static with static.

Change the matrix with `setLayerCollision`, which is symmetric:

```haxe
// layers: 0 static, 1 moving, 2 debris, 3 player
var world = new World({numLayers: 4});
world.setLayerCollision(2, 2, false);   // debris does not collide with debris
world.setLayerCollision(2, 3, false);   // the player walks through debris
trace(world.getLayerCollision(2, 3));   // false
```

Pick the layer per body with `BodySettings.layer` (or leave it at -1 for the default), per character with `CharacterSettings.layer`, and for a character's inner body with `CharacterSettings.innerBodyLayer`.

Queries take a **layer mask**, one bit per layer: `Layers.ALL` (-1) selects every layer, `Layers.mask(3)` only layer 3, and `Layers.mask(1) | Layers.mask(2)` layers 1 and 2.

Change the matrix between steps only.

## Solver settings

```haxe
world.setSolverSettings(12, 3, true);  // velocity iterations, position iterations, allow sleeping
world.setSolverSettings(0, 0, false);  // keep the iteration counts, disable sleeping everywhere
```

Jolt's defaults are 10 velocity and 2 position iterations. More iterations make stacks and joints stiffer at a higher cost. Passing 0 keeps the current value.

## Broad phase optimization

Bodies are inserted into Jolt's broad phase one at a time. After adding many bodies at once (loading a level), call:

```haxe
world.optimizeBroadPhase();
```

once before the first step. It rebuilds the broad phase trees for faster queries and collision detection. Calling it every frame is wasteful.

## Raycasts

```haxe
var hit = new RayHit();   // reuse it
if (world.raycast(eyeX, eyeY, eyeZ, dirX * 50, dirY * 50, dirZ * 50, hit, Layers.ALL, player.body)) {
	trace('hit body ${hit.bodyId} at (${hit.x}, ${hit.y}, ${hit.z}), normal (${hit.nx}, ${hit.ny}, ${hit.nz})');
	var body = world.getBody(hit.bodyId);   // null for a character's inner body
}
```

- The ray starts at `(ox, oy, oz)` and goes along `(dx, dy, dz)`. The direction's length is the ray length, so scale it to the distance you want.
- `hit.fraction` is the hit distance as a fraction of the direction (0..1). The hit point and the surface normal are in world space.
- `layerMask` limits the layers that are tested; `ignore` excludes one body (typically the player's own inner body).
- Returns false on a miss. `hit.fraction` and `hit.bodyId` are then -1 and the point and normal fields keep their previous values.

A raycast costs about 0.1–0.6 µs (see [Benchmarks](benchmarks.md)).

## Statistics

| Member | Meaning |
| --- | --- |
| `bodyCount` | Bodies in the world, including characters' inner bodies |
| `activeBodyCount` | Awake (simulated) bodies |
| `threadCount` | Jobs that run in parallel during `step` (workers plus the calling thread) |
| `numLayers` | Number of object layers |
| `World.nativeMemory()` | Bytes currently allocated by Jolt, all worlds and shapes together |
| `World.nativeMemoryPeak()` | Peak of the above since startup |

`nativeMemory` counts what Jolt allocates through hljolt's allocator. It is the memory the HashLink GC does not see.

## Destroying a world

```haxe
world.destroy();
trace(world.alive); // false
```

`destroy` frees the native world with every body and character in it immediately. Further calls on the world, its bodies or its characters throw. A world that is only dropped is freed by its GC finalizer eventually, but until then it keeps its worker threads and its memory; always call `destroy`.
