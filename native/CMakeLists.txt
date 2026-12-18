# Builds jolt.hdll: the HashLink native module for hljolt, statically linked with Jolt Physics.
#
#   cmake -S native -B build -DCMAKE_BUILD_TYPE=Release -DHASHLINK_DIR=<hashlink dir>
#   cmake --build build --config Release
#
# Options:
#   HASHLINK_DIR                       HashLink checkout or release (hl.h in src/ or include/, libhl next to it
#                                      or in lib/). Defaults to the HASHLINK_DIR environment variable.
#   JOLT_SOURCE_DIR                    Use a local JoltPhysics checkout instead of fetching JOLT_GIT_TAG.
#   JOLT_GIT_TAG                       Jolt version to fetch (default v5.7.0).
#   JOLT_CROSS_PLATFORM_DETERMINISTIC  Build Jolt with CROSS_PLATFORM_DETERMINISTIC (identical results across
#                                      platforms/compilers, ~8% slower).
#   HLJOLT_INSTALL_DIR                 Where `cmake --install` puts jolt.hdll (default: <prefix>/lib).
#   HLJOLT_BUILD_STATIC                Also build jolt_static (jolt.cpp as a static library) for HL/C executables.
#   HLJOLT_GPU                         GPU compute (Vulkan): Jolt's compute system and GPU hair, sharing the renderer's
#                                      VkDevice. Needs the Vulkan headers and DXC (shaders are compiled to SPIR-V and
#                                      embedded in jolt.hdll; no Vulkan library is linked, the loader is found at runtime).
#   HLJOLT_VULKAN_INCLUDE_DIR          Directory containing vulkan/vulkan.h (default: HashLink's include/, $VULKAN_SDK/include, system).
#   HLJOLT_DXC                         DXC executable (default: dxc in $VULKAN_SDK/bin, $DXC_DIR/bin, PATH).
cmake_minimum_required(VERSION 3.20)
project(hljolt VERSION 0.1.0 LANGUAGES C CXX)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
	set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
# HashLink is built against the dynamic CRT on Windows: use /MD everywhere.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")

set(HASHLINK_DIR "$ENV{HASHLINK_DIR}" CACHE PATH "HashLink checkout or release directory")
set(JOLT_SOURCE_DIR "" CACHE PATH "Local JoltPhysics checkout (empty: fetch JOLT_GIT_TAG)")
set(JOLT_GIT_TAG "v5.7.0" CACHE STRING "JoltPhysics git tag to fetch")
option(JOLT_CROSS_PLATFORM_DETERMINISTIC "Build Jolt with CROSS_PLATFORM_DETERMINISTIC" OFF)
set(HLJOLT_INSTALL_DIR "lib" CACHE PATH "Install directory for jolt.hdll (relative to CMAKE_INSTALL_PREFIX or absolute)")
option(HLJOLT_BUILD_STATIC "Also build jolt_static (static library) for HL/C executables" OFF)
option(HLJOLT_GPU "GPU compute (Vulkan): Jolt compute system + GPU hair with renderer interop" OFF)

# ---------------------------------------------------------------- HashLink
find_path(HL_INCLUDE_DIR hl.h
	HINTS "${HASHLINK_DIR}/src" "${HASHLINK_DIR}/include"
	PATHS /usr/local/include /usr/include)
find_library(HL_LIBRARY NAMES hl libhl
	HINTS "${HASHLINK_DIR}" "${HASHLINK_DIR}/lib" "${HASHLINK_DIR}/build/bin" "${HASHLINK_DIR}/build/lib"
		"${HASHLINK_DIR}/x64/Release"
	PATHS /usr/local/lib /usr/lib)
if(NOT HL_INCLUDE_DIR OR NOT HL_LIBRARY)
	message(FATAL_ERROR "HashLink not found: pass -DHASHLINK_DIR=<dir> (or set the HASHLINK_DIR environment variable) "
		"pointing to a HashLink checkout/release containing src/hl.h or include/hl.h and libhl.")
endif()
message(STATUS "HashLink include: ${HL_INCLUDE_DIR}")
message(STATUS "HashLink library: ${HL_LIBRARY}")

# ---------------------------------------------------------------- Jolt Physics
# Static library, no debug renderer/profiler, no samples/tests/tools. Jolt's own GPU backends stay off: with
# HLJOLT_GPU the Vulkan backend sources are compiled into jolt.hdll (below), which avoids Jolt's requirement of
# a full Vulkan SDK (glslc + loader library) at build time.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(USE_STATIC_MSVC_RUNTIME_LIBRARY OFF CACHE BOOL "" FORCE)
set(CROSS_PLATFORM_DETERMINISTIC ${JOLT_CROSS_PLATFORM_DETERMINISTIC} CACHE BOOL "" FORCE)
set(INTERPROCEDURAL_OPTIMIZATION OFF CACHE BOOL "" FORCE)
set(GENERATE_DEBUG_SYMBOLS OFF CACHE BOOL "" FORCE)
set(CPP_RTTI_ENABLED OFF CACHE BOOL "" FORCE)
set(CPP_EXCEPTIONS_ENABLED OFF CACHE BOOL "" FORCE)
set(ENABLE_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
set(DEBUG_RENDERER_IN_DEBUG_AND_RELEASE OFF CACHE BOOL "" FORCE)
set(PROFILER_IN_DEBUG_AND_RELEASE OFF CACHE BOOL "" FORCE)
foreach(opt JPH_USE_DX12 JPH_USE_VK JPH_USE_MTL JPH_USE_CPU_COMPUTE
		TARGET_UNIT_TESTS TARGET_HELLO_WORLD TARGET_PERFORMANCE_TEST TARGET_SAMPLES TARGET_VIEWER)
	set(${opt} OFF CACHE BOOL "" FORCE)
endforeach()

if(JOLT_SOURCE_DIR)
	if(NOT EXISTS "${JOLT_SOURCE_DIR}/Build/CMakeLists.txt")
		message(FATAL_ERROR "JOLT_SOURCE_DIR does not contain Build/CMakeLists.txt: ${JOLT_SOURCE_DIR}")
	endif()
	add_subdirectory("${JOLT_SOURCE_DIR}/Build" "${CMAKE_BINARY_DIR}/jolt" EXCLUDE_FROM_ALL)
else()
	include(FetchContent)
	FetchContent_Declare(JoltPhysics
		GIT_REPOSITORY https://github.com/jrouwe/JoltPhysics.git
		GIT_TAG ${JOLT_GIT_TAG}
		GIT_SHALLOW TRUE
		SOURCE_SUBDIR Build)
	FetchContent_MakeAvailable(JoltPhysics)
	set(JOLT_SOURCE_DIR "${joltphysics_SOURCE_DIR}")
endif()

# ---------------------------------------------------------------- GPU compute (optional)
set(HLJOLT_GPU_SOURCES "")
if(HLJOLT_GPU)
	find_path(HLJOLT_VULKAN_INCLUDE_DIR vulkan/vulkan.h
		HINTS "${HASHLINK_DIR}/include" "$ENV{VULKAN_SDK}/include"
		PATHS /usr/local/include /usr/include)
	# UNVERIFIED: the Windows layouts ($VULKAN_SDK/Bin, DXC release bin/x64) and the GPU build with MSVC were never built
	find_program(HLJOLT_DXC NAMES dxc HINTS "$ENV{VULKAN_SDK}/bin" "$ENV{VULKAN_SDK}/Bin" "$ENV{DXC_DIR}/bin" "$ENV{DXC_DIR}/bin/x64")
	if(NOT HLJOLT_VULKAN_INCLUDE_DIR)
		message(FATAL_ERROR "HLJOLT_GPU: vulkan/vulkan.h not found, set HLJOLT_VULKAN_INCLUDE_DIR")
	endif()
	if(NOT HLJOLT_DXC)
		message(FATAL_ERROR "HLJOLT_GPU: dxc not found, set HLJOLT_DXC (DXC releases: https://github.com/microsoft/DirectXShaderCompiler/releases)")
	endif()
	message(STATUS "Vulkan include: ${HLJOLT_VULKAN_INCLUDE_DIR}")
	message(STATUS "DXC: ${HLJOLT_DXC}")

	set(JOLT_SHADER_DIR "${JOLT_SOURCE_DIR}/Jolt/Shaders")
	set(HLJOLT_SHADERS
		HairApplyDeltaTransform HairApplyGlobalPose HairCalculateCollisionPlanes HairCalculateRenderPositions
		HairGridAccumulate HairGridClear HairGridNormalize HairIntegrate HairSkinRoots HairSkinVertices HairTeleport
		HairUpdateRoots HairUpdateStrands HairUpdateVelocity HairUpdateVelocityIntegrate)
	file(GLOB JOLT_SHADER_HEADERS "${JOLT_SHADER_DIR}/*.h")
	set(spv_files "")
	foreach(shader ${HLJOLT_SHADERS})
		set(spv "${CMAKE_BINARY_DIR}/spv/${shader}.spv")
		# same flags as Jolt's own Vulkan build (Jolt/Jolt.cmake)
		add_custom_command(OUTPUT "${spv}"
			COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_BINARY_DIR}/spv"
			COMMAND "${HLJOLT_DXC}" -E main -T cs_6_0 -I "${JOLT_SHADER_DIR}" -WX -all_resources_bound -spirv -fvk-use-dx-layout -O3
				"${JOLT_SHADER_DIR}/${shader}.hlsl" -Fo "${spv}"
			DEPENDS "${JOLT_SHADER_DIR}/${shader}.hlsl" ${JOLT_SHADER_HEADERS}
			COMMENT "Compiling ${shader}.hlsl to SPIR-V")
		list(APPEND spv_files "${spv}")
	endforeach()
	set(HLJOLT_SHADER_HEADER "${CMAKE_BINARY_DIR}/generated/hljolt_shaders.h")
	string(REPLACE ";" "," shader_names "${HLJOLT_SHADERS}") # custom command arguments would split a list
	add_custom_command(OUTPUT "${HLJOLT_SHADER_HEADER}"
		COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_BINARY_DIR}/generated"
		COMMAND "${CMAKE_COMMAND}" "-DOUT=${HLJOLT_SHADER_HEADER}" "-DSPV_DIR=${CMAKE_BINARY_DIR}/spv" "-DNAMES=${shader_names}"
			-P "${CMAKE_CURRENT_SOURCE_DIR}/embed_spv.cmake"
		DEPENDS ${spv_files} "${CMAKE_CURRENT_SOURCE_DIR}/embed_spv.cmake"
		COMMENT "Embedding SPIR-V shaders")
	# One target owns the generation: listing the outputs in both libraries' sources would make parallel
	# Makefile builds run the commands twice at once.
	add_custom_target(hljolt_shaders DEPENDS "${HLJOLT_SHADER_HEADER}")

	set(JOLT_VK_DIR "${JOLT_SOURCE_DIR}/Jolt/Compute/VK")
	set(HLJOLT_GPU_SOURCES
		"${JOLT_VK_DIR}/ComputeBufferVK.cpp" "${JOLT_VK_DIR}/ComputeQueueVK.cpp" "${JOLT_VK_DIR}/ComputeShaderVK.cpp"
		"${JOLT_VK_DIR}/ComputeSystemVK.cpp" "${JOLT_VK_DIR}/ComputeSystemVKImpl.cpp" "${JOLT_VK_DIR}/ComputeSystemVKWithAllocator.cpp")
endif()

# ---------------------------------------------------------------- jolt.hdll
add_library(jolt MODULE jolt.cpp jolt_gpu.cpp ${HLJOLT_GPU_SOURCES})
target_include_directories(jolt PRIVATE "${HL_INCLUDE_DIR}")
target_link_libraries(jolt PRIVATE Jolt "${HL_LIBRARY}")
function(hljolt_compile_flags target)
	if(MSVC)
		target_compile_options(${target} PRIVATE /GR- /W3)
		target_compile_definitions(${target} PRIVATE _CRT_SECURE_NO_WARNINGS)
	else()
		target_compile_options(${target} PRIVATE -fno-rtti -fno-exceptions -Wall -Wextra)
	endif()
	if(HLJOLT_GPU)
		target_compile_definitions(${target} PRIVATE HLJOLT_GPU JPH_USE_VK)
		target_include_directories(${target} PRIVATE "${HLJOLT_VULKAN_INCLUDE_DIR}" "${CMAKE_BINARY_DIR}/generated")
		target_link_libraries(${target} PRIVATE ${CMAKE_DL_LIBS})
		add_dependencies(${target} hljolt_shaders)
	endif()
endfunction()
hljolt_compile_flags(jolt)
set_target_properties(jolt PROPERTIES
	PREFIX ""
	SUFFIX ".hdll"
	OUTPUT_NAME "jolt"
	# $<1:...> keeps multi-config generators from appending a per-config subdirectory.
	LIBRARY_OUTPUT_DIRECTORY "$<1:${CMAKE_BINARY_DIR}>"
	RUNTIME_OUTPUT_DIRECTORY "$<1:${CMAKE_BINARY_DIR}>")

install(TARGETS jolt LIBRARY DESTINATION "${HLJOLT_INSTALL_DIR}" RUNTIME DESTINATION "${HLJOLT_INSTALL_DIR}")

# HL/C: link jolt_static + Jolt (and the C++ runtime) into the executable built from the generated C code.
if(HLJOLT_BUILD_STATIC)
	add_library(jolt_static STATIC jolt.cpp jolt_gpu.cpp ${HLJOLT_GPU_SOURCES})
	target_include_directories(jolt_static PUBLIC "${HL_INCLUDE_DIR}")
	target_link_libraries(jolt_static PUBLIC Jolt)
	hljolt_compile_flags(jolt_static)
endif()
