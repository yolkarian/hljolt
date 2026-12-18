# Testing and verification status

## CPU test

```sh
haxelib dev hljolt .
cd test
haxe build.hxml
LD_LIBRARY_PATH=/path/to/hashlink:../build /path/to/hashlink/hl bin/test.hl
```

`test/Main.hx` exercises the whole CPU API and prints timings:

- 500 boxes dropped on a ~100k-triangle mesh, raycasts, a character walking up stairs and a ramp;
- body, shape and layer behavior, including Y-up worlds;
- determinism: two runs and different thread counts give identical checksums;
- contact and sensor events, including the ordering with several collision steps and enabling reports while touching;
- compound shapes, mass, damping and motion type changes, inner bodies, `readMatrices`;
- disposed handles, destroyed worlds, a full world, and the temporary memory heap fallback;
- stepping while another thread runs the GC, and characters freed by finalizers.

It ends with `N/N checks passed` and exits with code 1 if a check fails.

## GPU tests

These need a `jolt.hdll` built with `-DHLJOLT_GPU=ON` and a Vulkan GPU:

```sh
cd test
haxe gpu.hxml && hl bin/gpu.hl                # standalone Vulkan device, no window
haxe demo.hxml && hl bin/demo.hl --check      # Heaps (hlvk) on the same device, opens a window
hl bin/demo.hl --shot demo.png --frames 135   # screenshot after 135 frames
```

- **`gpu.hl`** hangs a curtain of 32 strands (640 vertices) from a rod and moves a kinematic ball through it at 1.2 m/s. It checks that the roots stay pinned, the strands hang to their full length, the ball pushes them aside without vertices entering it, and moving the hair moves the roots. It also checks that two updates before one `execute` equal two executed steps, and that `destroy` and `dispose` release the buffers and notify their users.
- **`demo.hl --check`** runs the same curtain inside Heaps. It compares the bytes Heaps reads from its wrapped `h3d.Buffer` with Jolt's own readback of its GPU buffer: they are identical, so Heaps draws Jolt's memory. Then it removes and re-adds the strands and destroys the hair during rendering.

To run them under the Khronos validation layer, set `VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation` (and `VK_LAYER_PATH` if the layer is not installed system-wide).

## Continuous integration

`.github/workflows/build.yml` builds `jolt.hdll` without GPU support and runs the CPU test on Linux and Windows with HashLink 1.16 and Haxe 4.3.7. `.github/workflows/pages.yml` builds this documentation and the API reference.

## Verification status

### Verified

- **CPU test:** Linux x86-64 with HashLink 2.0, and in CI on Linux and Windows with HashLink 1.16 and Haxe 4.3.7.
- **GPU tests** (`gpu.hl`, `demo.hl --check`, and `test.hl` against the GPU build): Linux, NVIDIA RTX 5070 Ti, Wayland, HashLink 2.0, with the Khronos validation layer (1.4.370) reporting no errors.
- **GPU lifetime cases**, also under the validation layer: a hair kept only through a wrapped buffer across a GC, a hair destroyed during rendering or while its `HairStrands` stays in the scene, and a 2000-strand hair drawn with 32-bit indices.
- **Builds:** `HLJOLT_BUILD_STATIC=ON` together with `HLJOLT_GPU=ON` builds with parallel Make.

### Not verified

The places in the code that rely on these are marked with `UNVERIFIED` comments.

- **Jolt compute vs Heaps draw synchronization.** The validation layer's synchronization checks did not flag deliberately removed barriers either, so the barrier and frame-in-flight ordering rests on code analysis.
- **Other GPUs, drivers and systems for the GPU path:** AMD, Intel, software Vulkan, Windows, macOS (MoltenVK).
- **The Windows GPU build:** DXC lookup (`$DXC_DIR/bin/x64`, `$VULKAN_SDK/Bin`) and building the embedded SPIR-V with MSVC. CI builds without GPU support.
- **GPU natives under HashLink 1.16.**
- **HL/C:** `jolt_static` builds, but no HL/C executable has been linked and run with it.
- **Heavy multithreaded load:** the contact listener's removal fast path and the temporary memory heap fallback rely on Jolt 5.7 internals (the added callbacks of a collision step finish before its removed callbacks; temporary memory is freed in reverse order). These were read from Jolt's source and are covered by the tests, but not stress-tested at scale.
- **Several worlds stepping on different threads at the same time.**
