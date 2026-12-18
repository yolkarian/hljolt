# GPU strands and Heaps interop

Jolt 5.7's GPU simulation is its strand solver (`JPH::Hair`): compute shaders that simulate many thin strands, each a chain of vertices hanging from a pinned root. Besides hair, it suits strings, cords, tassels, cables and bead curtains. hljolt runs it on Vulkan (`jolt.gpu`) and lets Heaps draw the result straight from Jolt's buffer (`jolt.heaps`), with nothing copied through the CPU.

Rigid bodies always stay on the CPU: Jolt has no GPU rigid body solver.

## Requirements

- `jolt.hdll` built with `-DHLJOLT_GPU=ON` (see [Installation](installation.md#gpu-build)). Check `GpuContext.supported` at run time.
- A Vulkan 1.2 GPU and driver with the `scalarBlockLayout` feature.
- For the Heaps interop: Heaps' Vulkan driver (`-lib hlvk -D hlvk`), which currently needs a Haxe 5 nightly and HashLink 2.0 (see [Installation](installation.md#requirements)).

## Frame loop

```haxe
import jolt.gpu.Hair;
import jolt.heaps.GpuInterop;
import jolt.heaps.HairStrands;

// setup
var gpu = GpuInterop.createContext();                         // Jolt on Heaps' VkDevice and queue
var hair = new Hair(gpu, world, vertices, strandCounts, {z: 2.0, radius: 0.004});
var strands = new HairStrands(hair, 0.004, s3d);              // ribbons read from Jolt's buffer

// every frame, on the main thread
world.step(dt);
hair.update(dt);        // records one GPU step (collides with the bodies as they are now)
gpu.execute();          // submits it, no CPU wait
strands.onSimulated();  // the next Heaps draw waits for Jolt's writes on the GPU
// Heaps renders the frame after this, on the same queue

// shutdown, outside of rendering
hair.destroy();
gpu.dispose();
```

## Creating strands

```haxe
// vertices: Float32 x, y, z per vertex in hair space, strand after strand
// strandCounts: vertices per strand (at least 2; the first vertex is the root)
var hair = new Hair(gpu, world, vertices, strandCounts, settings);

// or from a flat array
var hair = Hair.fromArray(gpu, world, [0, 0, 0, 0, 0, -0.5, 0, 0, -1, /* ... */], [3, /* ... */], settings);
```

The vertices are in **hair space**, which is placed in the world by the hair transform (`HairSettings.x/y/z/qx/qy/qz/qw`, later `setTransform`). The roots (first vertex of every strand) are pinned to the hair transform; the other vertices are simulated. The same space is used for the output positions.

`HairSettings` fields, all optional (defaults are tuned for hanging cords; Jolt's own values for real hair are given where they differ):

| Field | Default | Meaning |
| --- | --- | --- |
| `layer` | `Layers.MOVING` | Object layer used to find the bodies the strands collide with. |
| `x`, `y`, `z`, `qx`..`qw` | identity | Placement of hair space in the world. |
| `simulatedFraction` | 1 | Fraction of the strands that is simulated; the others follow their simulated neighbours. |
| `radius` | 0.005 | Strand radius for collisions (m). Jolt hair: 0.001. |
| `linearDamping`, `angularDamping` | 2 | Damping of the simulated rods. |
| `friction` | 0.2 | Friction against bodies. |
| `bendCompliance` | 1e-7 | Inverse stiffness against bending. |
| `stretchCompliance` | 1e-8 | Inverse stiffness against stretching. |
| `gravityFactor` | 1 | Gravity multiplier along the strand. Jolt hair: 0.1 at the root to 1 at 80% of the length. |
| `globalPose` | 0 | Fraction of the modeled pose restored per iteration near the root (fading to 0 at 30% of the length); keeps styled hair in shape. Jolt hair: 0.01. |
| `collision` | true | Collide with the world's bodies. |
| `iterationsPerSecond` | 0 | Solver iterations per second; 0 uses Jolt's default, 360. |

Other `Hair` members:

- `setTransform(x, y, z, rotation)` moves hair space; the roots follow and the strands swing towards the new place. `teleport()` restarts the strands in their modeled pose at the current transform on the next update.
- `renderPositions` is a `GpuBuffer` with the simulated positions: Float32 x, y, z per vertex, hair space, strands in input order.
- `readRenderPositions(out)` copies them to the CPU. It runs the recorded work and waits, so it is slow: use it for tests and debugging only.
- `vertexCount`, `strandCounts`, `alive`.

## How the interop works

### One device, one queue

`GpuInterop.createContext()` calls `GpuContext.createShared` with Heaps' Vulkan instance, device and queue family. Jolt builds its compute system on that device and submits to queue 0 of that family, which is Heaps' own queue. Because both submit to the same queue, the order of submissions orders Jolt's work against Heaps' frames: work that Jolt submits in `execute` runs before the frame Heaps submits afterwards.

### Buffers usable by both

Every buffer Jolt creates for its shaders also gets vertex and index buffer usage. A `GpuBuffer` is a raw `VkBuffer` with the same HashLink type as hlvk's `NativeBuffer`. `GpuInterop.wrap(buffer, format)` turns it into an `h3d.Buffer` (a `GpuBufferView`) without allocating or copying:

```haxe
// as a storage buffer for a custom shader (e.g. particles that sit on the strands)
var view = GpuInterop.wrap(hair.renderPositions, hxd.BufferFormat.make([{name: "value", type: DFloat}]));
myShader.positions = view;  // @param var positions : StorageBuffer<Float>;

// as a vertex buffer: a format of 12 bytes per vertex
var view = GpuInterop.wrap(hair.renderPositions, hxd.BufferFormat.make([{name: "position", type: DVec3}]));
```

The format's stride must divide the buffer size. Disposing a view never frees Jolt's memory.

### Synchronization

Two directions have to be ordered on the GPU:

- **Jolt writes, then Heaps reads.** `GpuInterop.markWritten(view)` (or `HairStrands.onSimulated()`) marks the buffer as last written by a compute shader. Heaps' own resource tracking then records a compute-write to read barrier before the next draw that reads it. Call it after every `execute`.
- **Heaps reads, then Jolt writes again.** Before Jolt records new work (the next `update`), it submits a full memory barrier. That orders the reads of frames Heaps already submitted before Jolt overwrites the buffers, and it makes data Heaps wrote visible to Jolt.

Heaps keeps two frames in flight. Jolt waits for its own previous submission before recording the next one, which does not add a stall beyond Heaps' own pacing.

> This ordering is established by code analysis. The Vulkan validation layer reports no errors, but its synchronization checks did not detect deliberately removed barriers either, so they do not prove it. See [verification status](testing.md#verification-status).

### One step per hair per execute

`Hair.update` fills constant and upload buffers that the next `execute` reads. A hair therefore records one step per `execute`. Updating the same hair twice before `execute` first submits the pending step and waits for it on the CPU, so the result is correct but the frame stalls. With a fixed-step loop that runs several steps per frame, call `execute` after each round of updates. Updating several different hairs before one `execute` is fine and is the intended use.

## Ownership and lifetime

GPU objects are freed explicitly, never by the garbage collector, because Vulkan objects must be destroyed on the rendering thread:

- The context keeps every hair it created until `hair.destroy()` or `gpu.dispose()`. A dropped `Hair` is not collected.
- A `GpuContext` that is collected without `dispose()` prints a warning and leaks its GPU resources.

References keep the owner alive:

- A `GpuBuffer` references its owning `Hair` (`buffer.owner`).
- A `GpuBufferView` (from `wrap`) references its `GpuBuffer`. A wrapper that is still in use keeps its hair reachable.

`hair.destroy()`:

1. releases `hair.renderPositions` at once: its `alive` turns false and its handle becomes null;
2. tells every user of the buffer (`GpuBufferUser`); `GpuBufferView`s dispose themselves, so Heaps skips them as vertex buffers, and `markWritten` and `wrap` throw;
3. makes `HairStrands` stop drawing;
4. frees the GPU memory at the next `update` of any hair of the context, after Heaps has submitted the frame that may still read it. `destroy` is therefore safe even in the middle of rendering.

One case is not protected: a raw `GpuBufferView` bound as a `StorageBuffer` shader parameter. Heaps keeps the last buffer bound in a shader slot, so stop drawing with it before destroying its hair.

`gpu.dispose()` releases every hair and frees all GPU resources at once, after waiting for the device. Call it outside of rendering (typically at shutdown): a draw Heaps has recorded but not yet submitted must not read freed buffers.

Your own renderer-side views can join the same mechanism by implementing `GpuBufferUser` and registering with `buffer.addUser(view)`.

## Drawing strands: `HairStrands`

`HairStrands` is an `h3d.scene.Mesh` that draws every strand segment as a camera-facing ribbon:

```haxe
var bounds = new h3d.col.Bounds();
bounds.addPos(-1.5, -1.5, -1.5);
bounds.addPos(1.5, 1.5, 0.1);
var strands = new HairStrands(hair, 0.004, bounds, s3d);
strands.material.color.setColor(0xe0b060);
strands.width = 0.006;       // ribbon half width (m)
```

- The static geometry only stores, per segment, the index of its first vertex and the ribbon corner. The vertex shader (`StrandShader`) fetches both segment ends from Jolt's position buffer (`positions`, a `GpuBufferView`) and builds the ribbon facing the camera.
- The object follows the hair transform; call `onSimulated()` after every `execute`.
- `bounds` (in hair space) enables frustum culling. Without bounds the strands are never culled.
- Large hairs use 32-bit indices automatically (more than 16384 segments).
- After the hair is destroyed the object draws nothing; remove it from the scene.

## Standalone context

`GpuContext.createStandalone()` creates a private Vulkan instance and device. Use it for tests, tools, or renderers that do not use Vulkan. Its buffers cannot be bound by another device; read results back with `Hair.readRenderPositions`.

## Limits

These come from Jolt 5.7:

- **Strands only collide with convex hull shapes**, also as parts of compounds. Boxes, spheres and capsules are ignored. Give bodies that push strands hull shapes: `Shape.convexSphere`, `Shape.convexHull`.
- **Collision planes are computed once per `update`.** Fast bodies need more solver iterations: at 1.2 m/s a 15 cm ball pushes vertices 6 cm deep at the default 360 iterations per second, and none at 1440 (`iterationsPerSecond`).
- **Rendering thread only.** Every GPU call (`update`, `execute`, `destroy`, `dispose`, `readRenderPositions`) must come from the thread that renders, because Vulkan queues need external synchronization.

## Cost

The 32-strand, 640-vertex curtain of the GPU test takes 0.13 ms per frame (update, execute and wait) at 360 iterations per second and 0.42 ms at 1440, on an RTX 5070 Ti Laptop GPU. See [Benchmarks](benchmarks.md).
