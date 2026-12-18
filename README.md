# hljolt

[![build](https://github.com/yolkarian/hljolt/actions/workflows/build.yml/badge.svg)](https://github.com/yolkarian/hljolt/actions/workflows/build.yml)
[![docs](https://github.com/yolkarian/hljolt/actions/workflows/pages.yml/badge.svg)](https://yolkarian.github.io/hljolt/)

[Jolt Physics](https://github.com/jrouwe/JoltPhysics) 5.7 for [HashLink](https://hashlink.haxe.org/): a thin Haxe API (`jolt.*`) over a native module, `jolt.hdll`, that links Jolt statically. Optional helpers connect it to [Heaps](https://heaps.io/).

- Rigid bodies: boxes, spheres, capsules, convex hulls, static triangle meshes, compound shapes; sensors, CCD, kinematic bodies, mass and damping overrides
- Raycasts with layer masks, a configurable collision matrix of up to 32 object layers, bulk transform and matrix reads
- Contact begin/end events with impact speed, in deterministic order
- `CharacterVirtual` capsule controller: slopes, stairs, moving platforms, pushing, an optional inner body for sensors and raycasts
- Multithreaded and deterministic: identical results across runs and thread counts
- Optional GPU strand simulation (hair, cords, curtains) on Vulkan, drawn by Heaps straight from Jolt's buffers

HashLink only (JIT and HL/C). CI runs the tests with HashLink 1.16 and Haxe 4.3.7 on Linux and Windows.

## Quick start

Build the native module and install the library:

```sh
cmake -S native -B build -DCMAKE_BUILD_TYPE=Release -DHASHLINK_DIR=/path/to/hashlink
cmake --build build --config Release              # -> build/jolt.hdll, put it where hl finds it
haxelib git hljolt https://github.com/yolkarian/hljolt.git
```

Use it with `-lib hljolt`:

```haxe
import jolt.*;

class Main {
	static function main() {
		var world = new World();                                       // Z-up, gravity (0, 0, -9.81)
		world.createBody(Shape.box(10, 10, 0.5), {motion: Static, z: -0.5});
		var crate = world.createBody(Shape.box(0.5, 0.5, 0.5), {z: 5});
		var player = new Character(world, {x: 2});

		for (frame in 0...120) {
			player.update(1 / 60, 1.5, 0, 0);                          // walk along +X
			world.step(1 / 60);
		}
		trace(crate.getPosition(), player.groundState);
		world.destroy();
	}
}
```

## Documentation

- **[Guides](docs/README.md)** ([website](https://yolkarian.github.io/hljolt/)): [installation](docs/installation.md), [getting started](docs/getting-started.md), [worlds](docs/worlds.md), [shapes](docs/shapes.md), [bodies](docs/bodies.md), [characters](docs/characters.md), [contact events](docs/contacts.md), [Heaps](docs/heaps.md), [GPU strands](docs/gpu.md), [memory and threading](docs/memory-and-threading.md), [HL/C](docs/hlc.md), [testing](docs/testing.md), [benchmarks](docs/benchmarks.md)
- **[API reference](https://yolkarian.github.io/hljolt/api/)**, generated with dox from the doc comments

## License

MIT, see [LICENSE](LICENSE). `jolt.hdll` contains Jolt Physics (MIT, Copyright 2021 Jorrit Rouwe), see [THIRDPARTY.md](THIRDPARTY.md).
