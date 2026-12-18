# hljolt

[Jolt Physics](https://github.com/jrouwe/JoltPhysics) for [HashLink](https://hashlink.haxe.org/): a thin Haxe API (`jolt.*`) over a native module `jolt.hdll`, which statically links Jolt Physics 5.7.0.

Features:

- worlds with a configurable thread pool, gravity (Z-up by default, Y-up or any direction via gravity), solver settings and up to 32 object layers with a collision matrix
- shapes: box, sphere, capsule, convex hull, static triangle mesh (from `hl.Bytes`, `haxe.io.Bytes` or arrays), offset/rotated shapes
- static, kinematic and dynamic bodies, sensors, CCD; position/rotation/velocity get/set, impulses, forces, bulk transform reads
- raycasts with layer masks and an ignored body
- `CharacterVirtual` capsule controller: slopes, stairs, stick-to-floor, jumping, pushing bodies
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

On Windows use a 64-bit MSVC toolchain (`-A x64`). The module links `libhl.lib` and uses the dynamic CRT (`/MD`), like HashLink.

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
| `World` | `new World(settings)`, `step(dt, collisionSteps)`, `destroy()`, `setGravity`, `setLayerCollision`, `setSolverSettings`, `optimizeBroadPhase`, `createBody`, `removeBody`, `getBody(id)`, `raycast`, `readTransforms`, `bodyCount`, `activeBodyCount`, `threadCount`, `World.nativeMemory()` |
| `WorldSettings` | `maxBodies`, `threads` (-1 = cores - 1, 0 = calling thread only), `numLayers`, `gravityX/Y/Z`, `tempAllocatorBytes` |
| `Shape` | `box`, `sphere`, `capsule`, `convexHull`, `convexHullFromArray`, `mesh`, `meshFromBytes`, `meshFromArrays`, `offset`, `dispose`, `getBounds`, `volume` |
| `Body` | `getPosition`, `getRotation`, `getTransform`, `getLinearVelocity`, `getAngularVelocity`, `setPosition`, `setRotation`, `setTransform`, `setLinearVelocity`, `setAngularVelocity`, `addImpulse`, `addForce`, `moveKinematic`, `activate`, `deactivate`, `active`, `setFriction`, `setRestitution`, `setGravityFactor`, `remove`, `userData` |
| `BodySettings` | `motion`, `layer`, `x/y/z`, `qx/qy/qz/qw`, `friction`, `restitution`, `sensor`, `allowSleeping`, `activate`, `ccd`, `userData` |
| `Character` | `new Character(world, settings)`, `update(dt, vx, vy, vz, jumpSpeed)`, `x/y/z`, `vx/vy/vz`, `groundState`, `supported`, `getGroundNormal`, `getGroundVelocity`, `getGroundBodyId`, `setPosition`, `setVelocity`, `setStepSettings`, `destroy` |
| `CharacterSettings` | `x/y/z`, `radius`, `height`, `maxSlopeAngle`, `maxStrength`, `padding`, `predictiveContactDistance`, `layer`, `stepUp`, `stickToFloor` |
| `RayHit` | `fraction`, `x/y/z`, `nx/ny/nz`, `bodyId` |
| `Layers`, `MotionType`, `GroundState`, `UpdateError`, `Vec3`, `Quat` | constants and small value types |
| `Native` | the raw `@:hlNative("jolt", ...)` bindings (no native takes more than 6 float arguments; HashLink 1.16's x86-64 JIT passes only 6 floats in registers, so larger parameter sets are Float32 blocks in `hl.Bytes`) |

Conventions:

- Up is wherever gravity is not: the default gravity `(0, 0, -9.81)` gives a Z-up world; pass `gravityY: -9.81, gravityZ: 0` for Y-up. A `Character` takes its up direction from the gravity when it is created; its position is the bottom of the capsule.
- `Shape.capsule` defaults to the Z axis (`axis` 0/1/2 = X/Y/Z).
- Layer 0 (`Layers.STATIC`) is for static geometry and does not collide with itself; other layers are moving layers. All layers collide with each other by default; use `world.setLayerCollision(a, b, false)` to change that.
- Mesh shapes are static only. Mesh triangles are one-sided: wind them counter-clockwise when seen from the side bodies should collide with.
- Getters take an optional `out` object to avoid allocations; `RayHit` is reusable.
- Errors (invalid arguments, a destroyed world) throw Haxe exceptions. Running out of the per-world temporary memory aborts the process inside Jolt: raise `maxBodies` or `tempAllocatorBytes` if that happens.

## Threading and GC rules

- Use a world from one HashLink thread. Never call `World`, `Body` or `Character` methods while `step` is running on another thread.
- `step` runs Jolt's worker threads. These threads never call into HashLink and never touch GC memory: no callbacks into Haxe are installed, and results are copied into Haxe-provided buffers on the calling thread.
- Call `world.destroy()` when you are done with a world: it frees the native world with all its bodies and characters right away. Methods called on a destroyed world throw.
- Native handles (`World`, `Shape`, `Character`) have GC finalizers as a safety net. Finalizers only free native memory and never call into HashLink. Do not rely on them for timing: a world that is only finalized keeps its threads and memory until the GC runs.
- Shapes are reference counted. Bodies keep their own reference, so `shape.dispose()` right after creating the bodies is safe.

## HL/C

The Haxe compiler emits direct calls such as `jolt_world_create(...)` and declares the handle types as `jolt_world`, `jolt_shape` and `jolt_char`. These names match `native/jolt.cpp`, so the module can be linked statically into an HL/C executable instead of being loaded as an `.hdll`:

1. Build the static library: `cmake -S native -B build -DHASHLINK_DIR=... -DHLJOLT_BUILD_STATIC=ON && cmake --build build`. This produces `libjolt_static.a` (`jolt_static.lib`) and `libJolt.a` (`Jolt.lib`) in the build tree.
2. Compile your program with `haxe ... -hl out/main.c`.
3. Compile the generated C code as usual and link `jolt_static` and `Jolt` too, together with the C++ standard library (`-lstdc++`, or use `g++`/`clang++` as the linker; MSVC links it automatically), plus `libhl` and the other HashLink libraries your program uses.

Alternatively, add `native/jolt.cpp` to your own C/C++ build. It needs C++17, the Jolt include path and Jolt's compile definitions. When libhl is linked statically (`LIBHL_STATIC`), the `hlp_*` lookup stubs are left out automatically.

## Test

```sh
haxelib dev hljolt .
cd test
haxe build.hxml
LD_LIBRARY_PATH=/path/to/hashlink:../build /path/to/hashlink/hl bin/test.hl
```

The test drops 500 boxes on a ~100k-triangle mesh, casts rays, walks a character up stairs and a ramp, checks body/shape/layer behavior and determinism (two runs and different thread counts give identical checksums), and prints timings. It exits with code 1 if a check fails.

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

## License

MIT, see [LICENSE](LICENSE). `jolt.hdll` contains Jolt Physics (MIT, Copyright 2021 Jorrit Rouwe), see [THIRDPARTY.md](THIRDPARTY.md).
