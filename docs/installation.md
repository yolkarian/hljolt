# Installation

hljolt has two parts:

- **`jolt.hdll`**: a native HashLink module that contains Jolt Physics and the C++ glue (`native/`). Build it with CMake.
- **The Haxe library** (`src/jolt`): the typed API your program uses. Install it with haxelib.

## Requirements

| Part | Needs |
| --- | --- |
| `jolt.hdll` | CMake 3.20+, a C++17 compiler (GCC, Clang or MSVC) and HashLink headers plus `libhl` (a HashLink source checkout or a release archive) |
| Haxe API (`jolt`, `jolt.gpu`) | Haxe 4.3+ and HashLink 1.16+ (tested in CI with Haxe 4.3.7 and HashLink 1.16), or Haxe 5 with HashLink 2.0 |
| `jolt.heaps.BodySync` | [Heaps](https://heaps.io/) |
| GPU build (`-DHLJOLT_GPU=ON`) | Vulkan headers and [DXC](https://github.com/microsoft/DirectXShaderCompiler/releases) at build time; a Vulkan 1.2 driver at run time |
| `jolt.heaps.GpuInterop`, `HairStrands` | Heaps with its Vulkan driver (`-lib hlvk -D hlvk`). It currently needs a Haxe 5 nightly (it uses `hl.CArray` and `haxe.EventLoop`) and HashLink 2.0 (master). Tested with the Haxe nightly `2cb61e4` (2026-12-15), Heaps `b49ac8de` and HashLink `3f97e93` |

Jolt itself is downloaded by CMake (tag `v5.7.0`) unless you point the build at a local checkout.

## Build `jolt.hdll`

```sh
cmake -S native -B build -DCMAKE_BUILD_TYPE=Release -DHASHLINK_DIR=/path/to/hashlink
cmake --build build --config Release
```

This fetches Jolt with CMake `FetchContent`, builds it as a static library and produces `build/jolt.hdll`.

`HASHLINK_DIR` must contain `hl.h` (in `src/` or `include/`) and `libhl` (in the directory itself or in `lib/`), which matches both a built HashLink checkout and the official release archives. If the option is not given, the `HASHLINK_DIR` environment variable is used.

### CMake options

| Option | Default | Meaning |
| --- | --- | --- |
| `HASHLINK_DIR` | `$HASHLINK_DIR` | HashLink directory (see above). |
| `JOLT_SOURCE_DIR` | (download) | Use a local JoltPhysics checkout (the directory that contains `Build/`) instead of downloading. |
| `JOLT_GIT_TAG` | `v5.7.0` | Jolt tag to download. hljolt is written against 5.7.0. |
| `JOLT_CROSS_PLATFORM_DETERMINISTIC` | `OFF` | Build Jolt with `CROSS_PLATFORM_DETERMINISTIC`: identical results across operating systems, compilers and CPUs, about 8% slower. Without it, results are still identical across runs and thread counts on one build. |
| `HLJOLT_INSTALL_DIR` | `<prefix>/lib` | Destination of `cmake --install build`, for example your HashLink directory. |
| `HLJOLT_BUILD_STATIC` | `OFF` | Also build `jolt_static`, a static library for HL/C executables (see [HL/C](hlc.md)). |
| `HLJOLT_GPU` | `OFF` | GPU compute with Vulkan (see [GPU strands](gpu.md)). Without it every `jolt.gpu` call throws and `GpuContext.supported` is false. |
| `HLJOLT_VULKAN_INCLUDE_DIR` | auto | With `HLJOLT_GPU`: the directory that contains `vulkan/vulkan.h`. Searched in HashLink's `include/`, `$VULKAN_SDK/include` and the system paths. |
| `HLJOLT_DXC` | auto | With `HLJOLT_GPU`: the DXC executable. Searched in `$VULKAN_SDK/bin`, `$DXC_DIR/bin`, `$DXC_DIR/bin/x64` and `PATH`. |

### Windows

Use a 64-bit MSVC toolchain:

```sh
cmake -S native -B build -A x64 -DHASHLINK_DIR=C:/path/to/hashlink
cmake --build build --config Release
```

The module links `libhl.lib` and uses the dynamic C runtime (`/MD`), like HashLink itself.

### GPU build

```sh
cmake -S native -B build-gpu -DCMAKE_BUILD_TYPE=Release -DHLJOLT_GPU=ON \
      -DHASHLINK_DIR=/path/to/hashlink -DHLJOLT_DXC=/path/to/dxc
cmake --build build-gpu
```

This compiles Jolt's Vulkan backend into `jolt.hdll` and Jolt's hair compute shaders from HLSL to SPIR-V with DXC. The SPIR-V is embedded in the module, so there are no shader files to ship. Only the Vulkan headers and DXC are needed at build time: no Vulkan SDK library is linked, and the Vulkan loader (`libvulkan.so.1` or `vulkan-1.dll`) is opened at run time.

A GPU build still runs every CPU feature normally; it only adds the `jolt.gpu` functions.

> The Windows GPU build has not been built yet; see [verification status](testing.md#verification-status).

## Where to put `jolt.hdll`

HashLink loads `jolt.hdll` by name when the program starts:

- **Linux:** next to the `hl` binary, in a system library directory such as `/usr/local/lib`, or in a directory listed in `LD_LIBRARY_PATH`.
- **Windows:** next to `hl.exe` (or your HL/C executable), or in a directory on `PATH`.

`cmake --install build` copies it to `HLJOLT_INSTALL_DIR`. For development, `LD_LIBRARY_PATH=path/to/build hl main.hl` is enough on Linux.

## Install the Haxe library

```sh
haxelib git hljolt https://github.com/yolkarian/hljolt.git
# or, from a local clone:
haxelib dev hljolt path/to/hljolt
```

Then add `-lib hljolt` to your `.hxml`, next to `-hl`. The library refuses to compile for other targets.

For the Heaps helpers also add the Heaps libraries, for example:

```hxml
-lib hljolt
-lib heaps
-lib hlsdl
-lib hlvk     # only for the GPU interop
-D hlvk       # only for the GPU interop
-main Main
-hl bin/main.hl
```

## Check the installation

Run the test program (see [Testing](testing.md)):

```sh
cd test
haxe build.hxml
LD_LIBRARY_PATH=../build hl bin/test.hl
```

It ends with `N/N checks passed` and exits with code 0.
