# HL/C

HL/C compiles Haxe to C code that is built into a native executable. hljolt supports it: the generated code calls the natives directly, so `jolt.hdll`'s code can be linked statically into the executable instead of being loaded at run time.

## How the names line up

The Haxe compiler emits direct calls such as `jolt_world_create(...)` for `@:hlNative("jolt", "world_create")` and declares the handle types as `jolt_world`, `jolt_shape`, `jolt_char`, `jolt_gpu` and `jolt_hair`. These are exactly the names defined in `native/jolt.cpp` and `native/jolt_gpu.cpp`, so linking the static library resolves them.

## Steps

1. **Build the static library:**

   ```sh
   cmake -S native -B build -DCMAKE_BUILD_TYPE=Release -DHASHLINK_DIR=/path/to/hashlink -DHLJOLT_BUILD_STATIC=ON
   cmake --build build
   ```

   This produces `libjolt_static.a` (`jolt_static.lib` with MSVC) and Jolt's own `libJolt.a` (`Jolt.lib`) in the build tree. Add `-DHLJOLT_GPU=ON` for GPU support.

2. **Generate C code:**

   ```sh
   haxe -lib hljolt -main Main -hl out/main.c
   ```

3. **Compile and link** the generated C code as usual for HL/C, and add:
   - `jolt_static` and `Jolt`;
   - the C++ standard library: `-lstdc++`, or use `g++`/`clang++` as the linker (MSVC links it automatically);
   - `libhl` and the other HashLink libraries your program uses.

## Using your own build system

Alternatively, add `native/jolt.cpp` and `native/jolt_gpu.cpp` to your own C/C++ build. They need:

- C++17;
- Jolt's include path and Jolt's compile definitions (the ones Jolt's CMake target exports);
- for GPU support also `HLJOLT_GPU` and `JPH_USE_VK`, Jolt's `Compute/VK` sources and the generated shader header (see `native/CMakeLists.txt` for the exact list and the DXC commands).

When libhl is linked statically (`LIBHL_STATIC`), the `hlp_*` lookup stubs that a `.hdll` needs are left out automatically.

## Status

`jolt_static` builds (with and without GPU support, including parallel builds), but no HL/C executable has been linked and run with it yet. See [verification status](testing.md#verification-status).
