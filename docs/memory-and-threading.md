# Memory, threading and the GC

hljolt splits responsibility between the HashLink garbage collector and Jolt. The GC manages small handle objects; Jolt manages the physics data itself on the C heap; GPU memory is managed by Jolt's Vulkan backend. The GC is a safety net, not the primary way to free things.

## Who owns what

| Object | Where it lives | Freed by |
| --- | --- | --- |
| Haxe wrappers (`World`, `Shape`, `Body`, `Character`, `ContactEvent`, `Hair`, ...) | HashLink GC heap | the GC |
| Native handles (`jolt_world`, `jolt_shape`, `jolt_char`, `jolt_gpu`) | GC heap, allocated as finalizer blocks; the GC does not scan the pointers inside | their finalizer when the wrapper is collected, or the explicit call (`destroy`, `dispose`) |
| Native hair handles (`jolt_hair`) | GC heap, no finalizer | `Hair.destroy` or `GpuContext.dispose` |
| Jolt objects (`PhysicsSystem`, shapes, bodies, `CharacterVirtual`, contact queues) | C heap, through hljolt's counting allocator | `destroy` / `dispose` / `remove`, or a finalizer |
| Rigid bodies | owned by Jolt's body manager; the Haxe `Body` only stores the world and the id | `Body.remove`, `World.removeBody` or `World.destroy`. Collecting a `Body` object does not remove the body |
| Shapes | Jolt reference counts: one for the `Shape` object, one per body, compound or offset shape using it | when the last reference goes away |
| Per-world temporary memory and worker threads | C heap and OS threads, allocated with the world | `World.destroy` (or the world's finalizer) |
| GPU buffers and pipelines | Vulkan device memory, through Jolt's `ComputeSystemVK` | `Hair.destroy` (memory freed at the next update) and `GpuContext.dispose` |
| `GpuBufferView` (wrapped `h3d.Buffer`) | GC heap; does not own the `VkBuffer` | the GC; disposed automatically when its source is released |

### Why Jolt's memory is not on the GC heap

- Jolt allocates from its worker threads during `step`. These threads are not registered with HashLink, and `step` runs with the GC released, so they cannot use the HashLink allocator.
- Jolt objects are full of native pointers and need 16-byte or larger alignment. The GC cannot interpret them; scanning them would only cost time.

### What that means for you

- **The GC does not feel native memory pressure.** A big world or a large mesh does not trigger a collection, so relying on finalizers can keep a lot of native memory alive for a long time. Call `world.destroy()`, `shape.dispose()`, `character.destroy()`, `hair.destroy()` and `gpu.dispose()` explicitly.
- **Watch the native side** with `World.nativeMemory()` and `World.nativeMemoryPeak()`, which count every byte Jolt allocated through hljolt (all worlds and shapes).

## Finalizers

Worlds, shapes and characters have GC finalizers as a safety net:

- A finalizer only frees native memory. It never calls back into Haxe.
- The GC may run a finalizer on another HashLink thread, possibly while a world is stepping:
  - a **shape** finalizer only drops the shape's reference, which is safe at any time because bodies hold their own references;
  - a **character** finalizer only queues the character; the world deletes it (and its inner body) on its own thread at the next `step`, `createBody` or character creation;
  - a **world** finalizer frees the world like `destroy`.
- GPU objects have no freeing finalizers: Vulkan objects must be destroyed on the rendering thread. A collected `GpuContext` leaks its resources and prints a warning.

## Threading rules

- **One thread per world.** Call `World`, `Body` and `Character` methods from one HashLink thread, and never while `step` is running on another thread.
- **Jolt's worker threads never touch HashLink.** No callbacks into Haxe are installed. Results, including contact events, are buffered natively and copied into Haxe-provided buffers on the calling thread.
- **`step` releases the GC.** While Jolt runs, the calling thread is marked as blocking (`hl_blocking`), so other HashLink threads (asset loaders, Heaps' shader threads) can allocate and collect instead of waiting for the step to finish.
- **Several worlds** are independent: each has its own job system, temporary memory and contact queue, and shapes are immutable with atomic reference counts. Stepping different worlds on different threads (one thread per world) therefore fits Jolt's design, but the tests do not cover it.
- **GPU calls** (`jolt.gpu`) must come from the rendering thread.

## Temporary memory

Each world owns a block of temporary memory that Jolt uses during `step` and character updates. Its size is `WorldSettings.tempAllocatorBytes`, or derived from `maxBodies` when that is 0 (roughly `max(maxBodies * 4, 2048) * 512` bytes plus 8 MB).

When a step needs more than the block, the extra allocations fall back to the C heap (slower) and the world prints one warning:

```text
jolt: the world's 65536 bytes of temporary memory are exhausted, using the heap (slower); raise WorldSettings.tempAllocatorBytes or maxBodies
```

Jolt's own default allocator would abort the process at that point; hljolt does not.

## Capacity limits

| Limit | Set by | When exceeded |
| --- | --- | --- |
| Bodies | `WorldSettings.maxBodies` (minimum 16) | `createBody` and characters with an inner body throw |
| Body pairs, contact constraints | derived from `maxBodies` (8 and 4 per body, at least 4096 and 2048) | `step` returns `UpdateError` flags and ignores the extra contacts |
| Object layers | `WorldSettings.numLayers` (1..32) | out-of-range layers throw |
| Pending contact events | 65536 per world | new events are dropped and counted (`takeDroppedContacts`) |
| Temporary memory | `tempAllocatorBytes` | heap fallback and a warning |

## Native memory accounting

```haxe
trace('Jolt uses ${World.nativeMemory() / 1e6} MB, peak ${World.nativeMemoryPeak() / 1e6} MB');
```

The counters include every allocation Jolt makes through hljolt's allocator: worlds (body storage, broad phase, contact caches, temporary memory), shapes (mesh data) and characters. They exclude the small GC handle blocks and Vulkan device memory.
