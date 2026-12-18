# hljolt documentation

hljolt brings [Jolt Physics](https://github.com/jrouwe/JoltPhysics) 5.7 to [HashLink](https://hashlink.haxe.org/). A thin Haxe API (`jolt.*`) drives a native module, `jolt.hdll`, which links Jolt statically. Optional helpers connect it to the [Heaps](https://heaps.io/) engine, including GPU strand simulation that Heaps draws straight from Jolt's Vulkan buffers.

These guides explain how the pieces work and how to use them. The [API reference](https://yolkarian.github.io/hljolt/api/) lists every type and member, generated from the doc comments with [dox](https://github.com/HaxeFoundation/dox).

## Guides

| Guide | Contents |
| --- | --- |
| [Installation](installation.md) | Building `jolt.hdll` (CPU and GPU), CMake options, where HashLink finds the module, installing the Haxe library |
| [Getting started](getting-started.md) | A first program, units and axes, the frame loop, cleanup and errors |
| [Worlds](worlds.md) | `World` and `WorldSettings`, stepping, gravity and the up axis, object layers, solver settings, raycasts, statistics |
| [Shapes](shapes.md) | Primitives, convex hulls, triangle meshes, offset and compound shapes, density, center of mass, shape lifetime |
| [Bodies](bodies.md) | Motion types, `BodySettings`, reading and moving bodies, kinematic bodies, sleeping, materials, CCD, bulk transform reads |
| [Characters](characters.md) | The `CharacterVirtual` capsule controller: settings, movement, ground state, stairs, slopes, inner body |
| [Contact events and sensors](contacts.md) | Begin/end events, sensors, impact speed, ordering guarantees, limits and cost |
| [Using hljolt with Heaps](heaps.md) | Coordinate conventions, `BodySync`, GPU instancing with `readMatrices` |
| [GPU strands and Heaps interop](gpu.md) | Jolt's GPU hair solver on Heaps' Vulkan device, zero-copy buffers, synchronization, ownership, `HairStrands` |
| [Memory, threading and the GC](memory-and-threading.md) | Who owns what, finalizers, `step` and the GC, temporary memory, capacity limits |
| [HL/C](hlc.md) | Linking hljolt statically into HL/C executables |
| [Testing and verification status](testing.md) | The test programs, CI, and what has and has not been verified |
| [Benchmarks](benchmarks.md) | Measured step, raycast, character and GPU strand costs |
| [API reference](api-reference.md) | The generated API site and how to build it locally |

## At a glance

```haxe
import jolt.*;

var world = new World();                                  // Z-up, gravity (0, 0, -9.81)
world.createBody(Shape.box(10, 10, 0.5), {motion: Static, z: -0.5});
var crate = world.createBody(Shape.box(0.5, 0.5, 0.5), {z: 5});
for (frame in 0...120)
	world.step(1 / 60);
trace(crate.getPosition());                              // resting on the ground, z ~ 0.5
world.destroy();
```

hljolt runs on the HashLink target only, both the JIT (`hl`) and HL/C.
