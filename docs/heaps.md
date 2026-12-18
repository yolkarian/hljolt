# Using hljolt with Heaps

hljolt does not depend on a renderer, but it ships helpers for [Heaps](https://heaps.io/) in `jolt.heaps`. They compile only when Heaps is in the build (`-lib heaps`); the GPU interop additionally needs Heaps' Vulkan driver (`-lib hlvk -D hlvk`), see [GPU strands](gpu.md).

## Coordinate conventions

Heaps' default 3D world is Z-up, like hljolt's default gravity. Positions and quaternions can be copied between the two as they are, with no axis swap.

If your game uses a Y-up world (`gravityY: -9.81`), keep that in mind on the Heaps side (camera up vector, imported models).

## Syncing bodies to scene objects: `BodySync`

`BodySync` copies body transforms to `h3d.scene.Object`s, reading every body in one native call (`World.readTransforms`):

```haxe
var sync = new jolt.heaps.BodySync(world);

var crateShape = Shape.box(0.25, 0.25, 0.25);
for (i in 0...100) {
	var body = world.createBody(crateShape, {x: i % 10 * 0.6, y: Std.int(i / 10) * 0.6, z: 2});
	var mesh = new h3d.scene.Mesh(cubePrim, s3d);
	sync.add(body, mesh);
}

// every frame, after world.step
sync.sync();
```

- `add(body, obj)` makes `obj` follow `body`; the body must belong to the sync's world.
- `remove(obj)` stops syncing an object (returns false if it was not synced).
- `sync()` reads all transforms and applies them with `setPosition` and the object's own rotation quaternion.
- The objects should not have a parent with its own transform; otherwise express the body transforms in that parent's space.
- If the visual mesh is offset or scaled relative to the body (for example a unit sphere scaled to the body radius), add the mesh as a child of a synced, untransformed `h3d.scene.Object` and put the scale on the child.

## GPU instancing with `readMatrices`

For thousands of identical props, skip scene objects and draw instances. `World.readMatrices` writes one 3x4 matrix `[R | t]` per body, row by row, which is how hxsl packs a `Mat3x4` (the same layout Heaps uses for an object's absolute position). The block can be uploaded as instance data without conversion:

```haxe
var ids = new hl.Bytes(count * 4);            // body ids, Int32
for (i in 0...count)
	ids.setI32(i * 4, bodies[i].id);
var matrices = haxe.io.Bytes.alloc(count * 48); // 12 Float32 per body (passes as hl.Bytes on HashLink)

// every frame: one native call, one upload, no copy in between
world.readMatrices(ids, count, matrices);
instanceBuffer.uploadBytes(matrices, 0, count); // an h3d.Buffer with a 48-byte instance format
```

Each matrix is `r00 r01 r02 tx, r10 r11 r12 ty, r20 r21 r22 tz` with the rotation in the 3x3 part and the body position in the last column. Read it in a shader as a per-instance `Mat3x4`.

## GPU strands

Jolt 5.7 simulates hair, cords and bead curtains on the GPU. With a GPU build of `jolt.hdll` and Heaps' Vulkan driver, `jolt.heaps.GpuInterop` puts Jolt on Heaps' own Vulkan device and `jolt.heaps.HairStrands` draws the strands straight from Jolt's buffer. That is covered in its own guide: [GPU strands and Heaps interop](gpu.md).

## Frame structure

```haxe
override function update(dt:Float) {
	stepPhysics(dt);       // character updates + world.step, fixed time step
	world.drainContacts(onContact);
	sync.sync();           // bodies -> scene objects
	// GPU strands, if any: hair.update(dt); gpu.execute(); strands.onSimulated();
}
```

All physics calls stay on Heaps' main thread. Heaps may run other HashLink threads (for example shader compilation); `World.step` releases the GC while Jolt runs, so those threads are not blocked by long steps.
