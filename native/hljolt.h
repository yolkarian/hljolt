// hljolt.h - declarations shared by jolt.cpp (physics) and jolt_gpu.cpp (GPU compute) in jolt.hdll.
#pragma once

#define HL_NAME(n) jolt_##n
#include <hl.h>

#include <Jolt/Jolt.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Physics/PhysicsSystem.h>

#include <mutex>
#include <vector>

namespace JPH { class CharacterVirtual; }

// ---------------------------------------------------------------- errors
// hl_throw longjmps over C++ frames: only raise from frames that hold no live C++ objects with destructors.
void hljolt_set_error( const char *fmt, ... );
[[noreturn]] void hljolt_raise();

// Registers Jolt's allocator, factory and types once.
void hljolt_init();

// ---------------------------------------------------------------- handles
// Every handle is GC memory allocated with hl_gc_alloc_finalizer. That memory is NOT scanned by the GC,
// so a GC pointer stored in a handle (e.g. jolt_char::world) does not keep its target alive: the Haxe
// wrapper objects hold the references that do (Character.world, Hair.world, Hair.gpu).
typedef struct _jolt_world jolt_world;
typedef struct _jolt_shape jolt_shape;
typedef struct _jolt_char jolt_char;

class LayerPairFilter;
class BroadPhaseLayers;
class ObjectVsBroadPhase;
class ContactCollector;

struct _jolt_world {
	void (*finalize)( jolt_world * ); // must stay first (called by the HL GC)
	JPH::PhysicsSystem *system;       // nullptr once destroyed
	JPH::TempAllocator *temp;         // WorldTempAllocator: preallocated block, heap fallback
	JPH::JobSystemThreadPool *jobs;
	BroadPhaseLayers *bp_layers;
	LayerPairFilter *pairs;
	ObjectVsBroadPhase *obp;
	ContactCollector *contacts;
	std::vector<jolt_char*> *chars;
	// Characters whose handle was finalized by the GC (possibly on another thread, possibly while `step`
	// runs): deleted on the world's thread by the next step, body_create or char_create.
	std::mutex *graveyard_lock;
	std::vector<JPH::CharacterVirtual*> *graveyard;
	int num_layers;
};

// Throws when the world handle is null or destroyed.
void hljolt_check_world( jolt_world *w );

// Deletes the characters queued by finalizers. Call on the world's thread, outside of `step`.
void hljolt_flush_graveyard( jolt_world *w );
