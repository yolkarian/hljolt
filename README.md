# hljolt

[Jolt Physics](https://github.com/jrouwe/JoltPhysics) for [HashLink](https://hashlink.haxe.org/): a thin Haxe API (`jolt.*`) over a native module `jolt.hdll`, which statically links Jolt Physics 5.7.0.

Features:

- worlds with a configurable thread pool, gravity (Z-up by default, Y-up or any direction via gravity), solver settings and up to 32 object layers with a collision matrix
- shapes: box, sphere, capsule, convex hull, static triangle mesh (from `hl.Bytes`, `haxe.io.Bytes` or arrays), offset/rotated shapes, static compounds
- static, kinematic and dynamic bodies, sensors, CCD, mass/damping/gravity overrides, dynamic <-> kinematic switching; position/rotation/velocity get/set, impulses, forces, bulk transform and matrix reads
- contact begin/end events (sensor overlaps, impacts with approach speed), polled after `step`
- raycasts with layer masks and an ignored body
- `CharacterVirtual` capsule controller: slopes, stairs, stick-to-floor, jumping, pushing bodies, optional inner body seen by sensors and raycasts
- optional GPU compute (Vulkan): Jolt's GPU strand/hair simulation on the renderer's own device, drawn by Heaps straight from Jolt's buffer
- Heaps helpers: body -> object transform sync, GPU buffer import and strand rendering
- deterministic simulation (same results for repeated runs and any thread count)

HashLink only (JIT and HL/C). Tested with HashLink 1.16 + Haxe 4.3.7 (CI, Linux and Windows x64) and HashLink 2.0 + Haxe 5 (Linux).

## Build `jolt.hdll`

Requirements: CMake 3.20+, a C++17 compiler (GCC/Clang or MSVC) and HashLink (a source checkout or a release archive containing `hl.h` and `libhl`).

```sh
cmake -S native -B build -DCMAKE_BUILD_TYPE=Release -DHASHLINK_DIR=/path/to/hashlink
cmake --build build --config Release
```

This downloads Jolt v5.7.0 with CMake `FetchContent` and produces `build/jolt.hdll`.

| CMake option | Meaning |
| --- | --- |
| `HASHLINK_DIR` | HashLink directory: `src/hl.h` or `include/hl.h`, and `libhl` in it or in `lib/`. Defaults to the `HASHLINK_DIR` environment variable. |
| `JOLT_SOURCE_DIR` | Use a local JoltPhysics checkout (the directory containing `Build/`) instead of downloading. |
| `JOLT_GIT_TAG` | Jolt tag to download (default `v5.7.0`). |
| `JOLT_CROSS_PLATFORM_DETERMINISTIC` | Build Jolt with `CROSS_PLATFORM_DETERMINISTIC` (same results across OS/compilers/CPUs, about 8% slower). |
| `HLJOLT_INSTALL_DIR` | Destination of `cmake --install build` (default `<prefix>/lib`; e.g. set it to your HashLink directory). |
| `HLJOLT_BUILD_STATIC` | Also build `jolt_static`, a static library for HL/C executables. |
| `HLJOLT_GPU` | GPU compute (Vulkan), see [GPU compute and Heaps interop](#gpu-compute-and-heaps-interop). Off by default; without it the `jolt.gpu` functions throw. |
| `HLJOLT_VULKAN_INCLUDE_DIR` | With `HLJOLT_GPU`: directory containing `vulkan/vulkan.h` (default: HashLink's `include/`, `$VULKAN_SDK/include`, system). |
| `HLJOLT_DXC` | With `HLJOLT_GPU`: the [DXC](https://github.com/microsoft/DirectXShaderCompiler/releases) executable (default: `dxc` in `$VULKAN_SDK/bin`, `$DXC_DIR/bin`, `$DXC_DIR/bin/x64` or `PATH`). |

On Windows use a 64-bit MSVC toolchain (`-A x64`). The module links `libhl.lib` and uses the dynamic CRT (`/MD`), like HashLink.

GPU build: `cmake -S native -B build-gpu -DHLJOLT_GPU=ON -DHASHLINK_DIR=... -DHLJOLT_DXC=/path/to/dxc`. It compiles Jolt's Vulkan backend into `jolt.hdll` and Jolt's hair compute shaders to SPIR-V (embedded in the module). It needs only the Vulkan headers and DXC at build time; no Vulkan SDK or loader library is linked, the loader (`libvulkan.so.1` / `vulkan-1.dll`) is found at runtime.

### Where to put `jolt.hdll`

HashLink loads `jolt.hdll` by name when the program starts:

- Linux: next to the `hl` binary, in a system library directory (`/usr/local/lib`), or in a directory listed in `LD_LIBRARY_PATH`.
- Windows: next to `hl.exe` (or your HL/C executable), or in a directory on `PATH`.

## Install the Haxe library

```sh
haxelib git hljolt git@github.com:yolkarian/hljolt.git
# or, from a local clone:
haxelib dev hljolt path/to/hljolt
```

Then add `-lib hljolt` to your `.hxml`.

## Usage

```haxe
import jolt.*;

class Demo {
	static function main() {
		var world = new World({threads: -1}); // Z-up, gravity (0, 0, -9.81)

		// static ground from a triangle mesh: Float32 xyz per vertex, Int32 indices, CCW from the front
		var ground = Shape.meshFromArrays([-10, -10, 0, 10, -10, 0, 10, 10, 0, -10, 10, 0], [0, 1, 2, 0, 2, 3]);
		world.createBody(ground, {motion: Static});

		var crate = world.createBody(Shape.box(0.5, 0.5, 0.5), {z: 5, friction: 0.5});
		var player = new Character(world, {x: 2, radius: 0.3, height: 1.7});

		var hit = new RayHit();
		for (frame in 0...300) {
			player.update(1 / 60, 1.5, 0, 0);   // desired velocity (m/s); gravity, stairs and slopes are handled
			world.step(1 / 60);
			if (world.raycast(0, 0, 10, 0, 0, -20, hit))
				trace('ray hit body ${hit.bodyId} at z=${hit.z}');
		}
		trace(crate.getPosition(), player.groundState);
		world.destroy();
	}
}
```

### API overview

| Type | Purpose |
| --- | --- |
| `World` | `new World(settings)`, `step(dt, collisionSteps)`, `destroy()`, `setGravity`, `setLayerCollision`, `setSolverSettings`, `optimizeBroadPhase`, `createBody`, `removeBody`, `getBody(id)`, `raycast`, `readTransforms`, `readMatrices`, `drainContacts`, `takeDroppedContacts`, `bodyCount`, `activeBodyCount`, `threadCount`, `World.nativeMemory()` |
| `WorldSettings` | `maxBodies`, `threads` (-1 = cores - 1, 0 = calling thread only), `numLayers`, `gravityX/Y/Z`, `tempAllocatorBytes` |
| `Shape` | `box`, `sphere`, `capsule`, `convexHull`, `convexHullFromArray`, `convexSphere`, `mesh`, `meshFromBytes`, `meshFromArrays`, `offset`, `compound`, `dispose`, `getBounds`, `getCenterOfMass`, `volume` |
| `CompoundPart` | `shape`, `x/y/z`, `qx/qy/qz/qw` (one part of `Shape.compound`) |
| `Body` | `getPosition`, `getRotation`, `getTransform`, `getLinearVelocity`, `getAngularVelocity`, `setPosition`, `setRotation`, `setTransform`, `setLinearVelocity`, `setAngularVelocity`, `addImpulse`, `addForce`, `moveKinematic`, `activate`, `deactivate`, `active`, `setFriction`, `setRestitution`, `setGravityFactor`, `motionType`, `setMotionType`, `setReportContacts`, `remove`, `userData`, `characterOwned` |
| `BodySettings` | `motion`, `layer`, `x/y/z`, `qx/qy/qz/qw`, `friction`, `restitution`, `mass`, `linearDamping`, `angularDamping`, `gravityFactor`, `sensor`, `reportContacts`, `allowSleeping`, `activate`, `ccd`, `userData` |
| `ContactEvent` | `begin`, `body1`, `body2`, `x/y/z`, `nx/ny/nz`, `speed`, `involves(id)`, `other(id)` |
| `Character` | `new Character(world, settings)`, `update(dt, vx, vy, vz, jumpSpeed)`, `x/y/z`, `vx/vy/vz`, `groundState`, `supported`, `body`, `getGroundNormal`, `getGroundVelocity`, `getGroundBodyId`, `setPosition`, `setVelocity`, `setStepSettings`, `destroy` |
| `CharacterSettings` | `x/y/z`, `radius`, `height`, `maxSlopeAngle`, `maxStrength`, `padding`, `predictiveContactDistance`, `layer`, `innerBodyLayer`, `stepUp`, `stickToFloor` |
| `RayHit` | `fraction`, `x/y/z`, `nx/ny/nz`, `bodyId` |
| `Layers`, `MotionType`, `GroundState`, `UpdateError`, `Vec3`, `Quat` | constants and small value types |
| `jolt.gpu.GpuContext` | `supported`, `createShared`, `createStandalone`, `execute`, `wait`, `dispose` |
| `jolt.gpu.Hair` / `HairSettings` | GPU strands: `new Hair(gpu, world, vertices, strandCounts, settings)`, `fromArray`, `setTransform`, `teleport`, `update`, `renderPositions`, `readRenderPositions`, `destroy`, `alive` |
| `jolt.gpu.GpuBuffer` | `handle` (a `VkBuffer`, null once released), `count`, `stride`, `owner`, `alive`, `addUser`/`removeUser` (`GpuBufferUser`: told when released) |
| `jolt.heaps.BodySync` | copies body transforms to `h3d.scene.Object`s with one native call (`add`, `remove`, `sync`) |
| `jolt.heaps.GpuInterop` | Heaps Vulkan glue: `createContext`, `wrap` (a `GpuBuffer` as an `h3d.Buffer` subclass `GpuBufferView`, no copy), `markWritten` |
| `jolt.heaps.HairStrands` | `h3d.scene.Mesh` drawing a `Hair` as camera-facing ribbons from Jolt's buffer (`onSimulated`, `width`) |
| `Native` | the raw `@:hlNative("jolt", ...)` bindings (no native takes more than 6 float arguments; HashLink 1.16's x86-64 JIT passes only 6 floats in registers, so larger parameter sets are Float32 blocks in `hl.Bytes`) |

Conventions:

- Up is wherever gravity is not: the default gravity `(0, 0, -9.81)` gives a Z-up world; pass `gravityY: -9.81, gravityZ: 0` for Y-up. A `Character` takes its up direction from the gravity when it is created; its position is the bottom of the capsule.
- `Shape.capsule` defaults to the Z axis (`axis` 0/1/2 = X/Y/Z).
- Layer 0 (`Layers.STATIC`) is for static geometry and does not collide with itself; other layers are moving layers. All layers collide with each other by default; use `world.setLayerCollision(a, b, false)` to change that.
- Mesh shapes are static only. Mesh triangles are one-sided: wind them counter-clockwise when seen from the side bodies should collide with.
- Getters take an optional `out` object to avoid allocations; `RayHit` is reusable.
- Errors (invalid arguments, a destroyed world, a disposed shape, a body of another world) throw Haxe exceptions. When a step needs more than the per-world temporary memory, Jolt's temporary allocations fall back to the heap (slower) and a warning is printed once per world: raise `maxBodies` or `tempAllocatorBytes` if you see it.
- Jolt centers compound and offset shapes on their center of mass: `Shape.getBounds` is relative to it (add `getCenterOfMass` for body space). Body positions stay the shape origin.
- `readMatrices` writes the 3x4 matrix `[R | t]` row by row per body, the packing of an hxsl `Mat3x4`, ready for GPU instance buffers. Heaps' default world is Z-up like hljolt's; `jolt.heaps.BodySync` applies positions and quaternions as is.
- A character's inner body (`innerBodyLayer >= 0`) is kinematic and follows the capsule: sensors report it and raycasts hit it (pass `character.body` as `ignore` for the player's own rays). It is not registered in the world (`getBody` returns null for it), compare ids instead. It also pushes dynamic bodies on layers it collides with.

## Contact events and sensors

`World.drainContacts(f)` calls `f` with every contact begin/end event since the previous call, after `step`:

```haxe
var door = world.createBody(Shape.box(0.5, 0.1, 1), {motion: Static, z: 1, sensor: true});
var vase = world.createBody(Shape.convexHullFromArray(points), {z: 1.2, reportContacts: true});
var player = new Character(world, {innerBodyLayer: Layers.MOVING});

world.step(dt);
world.drainContacts(e -> {
	if (e.begin && e.involves(door.id) && e.other(door.id) == player.body.id) enterKitchen();
	if (e.begin && e.involves(vase.id) && e.speed > 2) playClink(e.x, e.y, e.z, e.speed);
});
```

- Events exist for pairs where one body is a sensor or has `reportContacts` (`BodySettings.reportContacts`, `Body.setReportContacts`). For other pairs the listener only checks two flags when a contact is added, and when one is removed it checks one counter (plus a locked set lookup while reporting contacts exist). Contacts that already exist when `setReportContacts(true)` is called give no events; the pair begins with its next new contact point.
- A pair begins touching with its first contact point and ends with its last one, so a box sliding over a triangle mesh gives one begin and one end. `x/y/z`, `nx/ny/nz` (from `body1` towards `body2`) and `speed` (approach speed along the normal, m/s, for impact sounds) are set on begin events.
- Contacts also end when a body falls asleep or is removed (that end event arrives during the next `step`). Static sensors see awake dynamic bodies and kinematic bodies (including characters' inner bodies); a kinematic sensor with `allowSleeping: false` also keeps seeing sleeping ones.
- Jolt reports contacts from its worker threads; hljolt buffers them natively and stable-sorts each `step`'s events by body pair, so their order is deterministic: steps come in order, and with `collisionSteps > 1` a pair that begins and ends within one `step` gets its begin before its end. Up to 65536 events wait for `drainContacts`; beyond that they are dropped and counted (`takeDroppedContacts`).

## GPU compute and Heaps interop

Jolt 5.7's GPU simulation is its strand/hair solver (`JPH::Hair`, compute shaders on Jolt's `ComputeSystem`): hair, and also strings, cords, tassels and bead curtains. With `-DHLJOLT_GPU=ON`, `jolt.gpu` runs it on Vulkan and `jolt.heaps` lets Heaps' Vulkan driver (`-lib hlvk -D hlvk`) draw the results without copying them anywhere:

```haxe
var gpu = jolt.heaps.GpuInterop.createContext();           // Jolt on Heaps' VkDevice and queue
var hair = new jolt.gpu.Hair(gpu, world, vertices, strandCounts, {z: 2.0, radius: 0.004});
var strands = new jolt.heaps.HairStrands(hair, 0.004, s3d); // ribbons read from Jolt's buffer

// every frame, on the main thread
world.step(dt);
hair.update(dt);       // records GPU work (collides with the world's bodies as they are now)
gpu.execute();         // submits it; no CPU wait (one update per hair per execute)
strands.onSimulated(); // the next Heaps draw waits for Jolt's writes on the GPU
// Heaps renders the frame
```

How it fits together:

- **One device, one queue.** `GpuContext.createShared` (wrapped by `GpuInterop.createContext`) builds Jolt's compute system on the renderer's `VkDevice` and submits to queue 0 of the renderer's queue family, i.e. the renderer's own queue. Submission order on that queue orders Jolt's work and the renderer's frames.
- **Buffers usable by both.** Every buffer Jolt creates for shaders also gets vertex/index buffer usage. A `GpuBuffer` (e.g. `hair.renderPositions`: Float32 xyz per vertex in hair space) is a raw `VkBuffer` with the same HashLink type as hlvk's `NativeBuffer`. `GpuInterop.wrap` turns it into an `h3d.Buffer` without allocating or copying: bind it as a vertex buffer or as a `StorageBuffer` shader parameter (GPU particles, effects).
- **Synchronization.** `GpuInterop.markWritten` marks the wrapped buffer as last written by a compute shader, so Heaps' own resource tracking emits the compute-write -> read barrier before it is read. In the other direction Jolt submits a full barrier before it records the next frame's work, so it never overwrites data that a previous Heaps frame still reads, and data Heaps wrote is visible to Jolt.
- **Ownership.** Jolt owns its buffers and GPU objects are freed explicitly, never by the garbage collector: the context keeps its hairs until `hair.destroy()` or `gpu.dispose()`, and a `GpuContext` collected without `dispose()` leaks with a warning. A `GpuBuffer` and every `wrap`ped `h3d.Buffer` (`GpuBufferView`) reference the owning `Hair`, so a wrapper still in use keeps its hair reachable. `hair.destroy()` releases `hair.renderPositions` at once: `alive` turns false, its wrappers are disposed (Heaps skips them as vertex buffers, `markWritten` and `wrap` throw) and `HairStrands` stops drawing. The GPU memory itself is freed by the next `update` of a hair of the context, after Heaps submitted the frame that may have recorded a draw with it, so `destroy` is safe during rendering. Stop drawing a raw wrapper used as a `StorageBuffer` before destroying its hair (Heaps keeps the last buffer bound to a shader slot). `gpu.dispose()` frees everything at once: call it outside of rendering.
- **One step per execute.** `Hair.update` fills buffers that the next `execute` reads, so a hair records one step per `execute`; updating it again first submits the pending step and waits for it on the CPU. With a fixed timestep loop, call `execute` after each round of updates.
- **Rigid bodies stay on the CPU** (Jolt has no GPU rigid body solver). For them the cheap path is one native call per frame into CPU memory that is uploaded once: `BodySync` for scene objects, `readMatrices` for instance buffers.
- `GpuContext.createStandalone` makes a private Vulkan device (tests, or renderers that do not use Vulkan); its buffers can then only be read back (`Hair.readRenderPositions`, slow, for tests/debugging).

Limits (Jolt 5.7):

- Strands only collide with convex hull shapes (also as compound parts). Give bodies that should push strands hull shapes: `Shape.convexSphere`, `Shape.convexHull`.
- Collision planes are computed once per `update`. Fast bodies need more solver iterations: at 1.2 m/s a 15 cm ball pushes vertices 6 cm deep at the default 360 iterations/s, none at 1440 (`HairSettings.iterationsPerSecond`).
- The shared device needs the `scalarBlockLayout` feature (Vulkan 1.2); Heaps' driver enables it when available. All GPU calls must come from the rendering thread (Vulkan queues need external synchronization).

## Threading and GC rules

- Use a world from one HashLink thread. Never call `World`, `Body` or `Character` methods while `step` is running on another thread.
- `step` runs Jolt's worker threads. These threads never call into HashLink and never touch GC memory: no callbacks into Haxe are installed, and results (contact events included) are buffered natively and copied into Haxe-provided buffers on the calling thread.
- `step` releases the GC while Jolt runs (`hl_blocking`), so other HashLink threads (asset loaders, Heaps' shader threads) can allocate and collect meanwhile instead of waiting for the step to end.
- Call `world.destroy()` when you are done with a world: it frees the native world with all its bodies and characters right away. Methods called on a destroyed world throw.
- Native handles (`World`, `Shape`, `Character`) have GC finalizers as a safety net. Finalizers only free native memory and never call into HashLink. A finalized character (it may own an inner body) is queued and deleted by the world's next `step`, since the GC can run on another thread while the world steps. Do not rely on finalizers for timing: a world that is only finalized keeps its threads and memory until the GC runs.
- Shapes are reference counted. Bodies keep their own reference, so `shape.dispose()` right after creating the bodies is safe.

## HL/C

The Haxe compiler emits direct calls such as `jolt_world_create(...)` and declares the handle types as `jolt_world`, `jolt_shape`, `jolt_char`, `jolt_gpu` and `jolt_hair`. These names match `native/jolt.cpp` and `native/jolt_gpu.cpp`, so the module can be linked statically into an HL/C executable instead of being loaded as an `.hdll`:

1. Build the static library: `cmake -S native -B build -DHASHLINK_DIR=... -DHLJOLT_BUILD_STATIC=ON && cmake --build build`. This produces `libjolt_static.a` (`jolt_static.lib`) and `libJolt.a` (`Jolt.lib`) in the build tree.
2. Compile your program with `haxe ... -hl out/main.c`.
3. Compile the generated C code as usual and link `jolt_static` and `Jolt` too, together with the C++ standard library (`-lstdc++`, or use `g++`/`clang++` as the linker; MSVC links it automatically), plus `libhl` and the other HashLink libraries your program uses.

Alternatively, add `native/jolt.cpp` and `native/jolt_gpu.cpp` to your own C/C++ build. They need C++17, the Jolt include path and Jolt's compile definitions (for GPU support also `HLJOLT_GPU`, `JPH_USE_VK`, Jolt's `Compute/VK` sources and the generated shader header, see `native/CMakeLists.txt`). When libhl is linked statically (`LIBHL_STATIC`), the `hlp_*` lookup stubs are left out automatically.

## Test

```sh
haxelib dev hljolt .
cd test
haxe build.hxml
LD_LIBRARY_PATH=/path/to/hashlink:../build /path/to/hashlink/hl bin/test.hl
```

The test drops 500 boxes on a ~100k-triangle mesh, casts rays, walks a character up stairs and a ramp, checks body/shape/layer behavior and determinism (two runs and different thread counts give identical checksums), contact/sensor events, compound shapes, mass/damping/motion type, inner bodies, matrices, disposed handles, and stepping while another thread runs the GC, and prints timings. It exits with code 1 if a check fails.

GPU tests (a `jolt.hdll` built with `-DHLJOLT_GPU=ON` and a Vulkan GPU):

```sh
cd test
haxe gpu.hxml && hl bin/gpu.hl                # standalone Vulkan device, no window
haxe demo.hxml && hl bin/demo.hl --check      # Heaps (hlvk) on the same device
hl bin/demo.hl --shot demo.png --frames 135   # screenshot after 135 frames
```

`gpu.hl` hangs a curtain of 32 strands (640 vertices) from a rod and crosses it with a kinematic ball at 1.2 m/s: the roots stay pinned, the strands hang to their length, the ball pushes them aside without vertices entering it, moving the hair moves the roots, two updates before one `execute` equal two executed steps, and destroy/dispose release the buffers and tell their users. `demo.hl --check` runs the same curtain inside Heaps and compares the bytes Heaps reads from its wrapped `h3d.Buffer` with Jolt's own readback of its GPU buffer (they are identical: Heaps draws Jolt's memory), then removes and re-adds the strands and destroys the hair during rendering.

### Verification status

Verified:

- CPU suite (`test.hl`): Linux x86-64 with HashLink 2.0; CI runs it on Linux and Windows with HashLink 1.16 and Haxe 4.3.7.
- GPU (`gpu.hl`, `demo.hl --check`, also `test.hl` against the GPU build): Linux, NVIDIA RTX 5070 Ti, Wayland, HashLink 2.0, with the Khronos validation layer (1.4.370) reporting no errors. Also checked there: hair kept only through a wrapped buffer across a GC, hair destroyed during rendering or while its `HairStrands` stays in the scene, and a 2000-strand hair drawn with 32-bit indices.
- `HLJOLT_BUILD_STATIC=ON` with `HLJOLT_GPU=ON` builds with parallel Make.

Not verified (look for `UNVERIFIED` in the sources):

- **Jolt compute vs Heaps draw synchronization.** The validation layer's synchronization checks did not flag deliberately removed barriers either, so the barrier and frame-in-flight ordering rests on code analysis.
- **Other GPUs, drivers and systems for the GPU path:** AMD, Intel, software Vulkan, Windows, macOS (MoltenVK).
- **Windows GPU build:** DXC lookup (`$DXC_DIR/bin/x64`, `$VULKAN_SDK/Bin`) and the embedded SPIR-V build with MSVC. CI builds without GPU support.
- **GPU natives under HashLink 1.16.**
- **HL/C:** `jolt_static` builds, but no HL/C executable was linked and run with it.
- **Under heavy multithreaded load:** the contact listener's removal fast path and the temporary memory heap fallback rely on Jolt 5.7 internals (added callbacks of a collision step finish before its removed callbacks; temporary memory is freed in reverse order). These were read from Jolt's source and are covered by the test suite, but not stress-tested at scale.

## Benchmarks

Ryzen 7 7840HS (16 threads), Linux, HashLink JIT.

From the research spike this library grew out of (500 dynamic boxes + 100k-triangle static mesh):

| Measurement | Result |
| --- | --- |
| step, 1 thread | 0.71 ms |
| step, thread pool (15 workers) | 0.15 ms |
| raycast | 0.1-0.4 µs per ray |
| `CharacterVirtual` update | ~2 µs |
| Jolt memory | 14.6 MB (peak 32 MB while building the mesh) |

In the spike the floor triangles were wound clockwise, so 200 of the 500 boxes fell through the floor and the step numbers above are lower than for a full pile. `test/Main.hx` uses a correctly wound floor, so all 500 boxes pile up on the floor and the prisms. On the same machine it measures about 8.5 ms per step single-threaded and 1.2 ms with the thread pool (433 boxes still active after 5.5 s). It also measures 0.4-0.6 µs per ray on the mesh, 0.14 µs per ray in a simple scene, about 2 µs per character update, and 35 ms to build the 100k-triangle mesh shape.

GPU strands on an NVIDIA RTX 5070 Ti Laptop GPU (Linux, standalone context): the 640-vertex curtain of `gpu.hl` takes 0.13 ms per frame for update + execute + wait at 360 iterations/s and 0.42 ms at 1440.

## License

MIT, see [LICENSE](LICENSE). `jolt.hdll` contains Jolt Physics (MIT, Copyright 2021 Jorrit Rouwe), see [THIRDPARTY.md](THIRDPARTY.md).
