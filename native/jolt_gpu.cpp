// jolt_gpu.cpp - GPU compute for jolt.hdll: a Jolt ComputeSystem (Vulkan) that can share the renderer's
// VkDevice/queue, and GPU hair/strand simulation whose output buffers the renderer binds directly.
//
// Built with -DHLJOLT_GPU=ON. Without it every primitive still exists (HashLink resolves all natives a
// program references when it loads) and raises an error, gpu_supported() returns false.
//
// Interop model (shared device, see README "GPU interop"):
//  * Jolt records its compute work on its own command buffer and submits it to queue 0 of the queue
//    family the renderer uses, i.e. the renderer's own VkQueue. Submission order on that queue orders
//    Jolt's work against the renderer's frames.
//  * Every buffer Jolt creates with storage usage also gets vertex/index buffer usage, so the renderer
//    can bind it as a vertex buffer or read it as a storage buffer without a copy.
//  * Before Jolt records new work (after the previous frame was rendered) a reusable command buffer with
//    a full memory barrier (all commands -> compute/transfer) is submitted. It orders the renderer's
//    reads of last frame's results before Jolt overwrites them (write-after-read) and makes data the
//    renderer wrote visible to Jolt. The renderer is responsible for the other direction: before it
//    reads a Jolt buffer it needs a compute-write -> read barrier in its own command buffer (the Heaps
//    adapter marks the imported buffer as last written by a compute shader, see jolt.heaps.GpuInterop).
//    UNVERIFIED: this ordering rests on code analysis. Vulkan synchronization validation did not flag
//    deliberately removed barriers either; tested only on NVIDIA (Linux).
//  * Everything runs on the thread that renders: Vulkan queues need external synchronization. GC
//    finalizers never touch Vulkan. Hairs are freed explicitly (the Haxe GpuContext keeps its hairs
//    alive until Hair.destroy or GpuContext.dispose). hair_destroy only retires the hair: the renderer
//    may already have recorded a draw that reads its buffers in a command buffer it has not submitted
//    yet, so the GPU objects are freed by the next update (after the renderer submitted that frame).
//  * Hair::Update writes its constant and upload buffers in place for the next submit, so a hair is
//    recorded at most once per submit: a second update first submits the pending work.
#include "hljolt.h"

typedef struct _jolt_gpu jolt_gpu;
typedef struct _jolt_hair jolt_hair;

#define set_error hljolt_set_error
#define raise_error hljolt_raise

#ifdef HLJOLT_GPU

#include <Jolt/Compute/VK/ComputeSystemVKWithAllocator.h>
#include <Jolt/Compute/VK/ComputeSystemVKImpl.h>
#include <Jolt/Compute/VK/ComputeBufferVK.h>
#include <Jolt/Physics/Hair/Hair.h>
#include <Jolt/Physics/Hair/HairSettings.h>
#include <Jolt/Physics/Hair/HairShaders.h>

#include <cstring>
#include <algorithm>

#include "hljolt_shaders.h" // generated: SPIR-V of Jolt's compute shaders (hljolt_shaders[], hljolt_shader_count)

using namespace JPH;

// Jolt buffers with storage usage also become vertex/index buffers for the renderer.
template <class Base>
class InteropVK final : public Base {
public:
	virtual bool CreateBuffer( VkDeviceSize size, VkBufferUsageFlags usage, VkMemoryPropertyFlags props, BufferVK &out ) override {
		if( usage & VK_BUFFER_USAGE_STORAGE_BUFFER_BIT )
			usage |= VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | VK_BUFFER_USAGE_INDEX_BUFFER_BIT;
		return Base::CreateBuffer(size, usage, props, out);
	}

	/// Queue family Jolt submits to (queue 0 of it)
	uint32 GetQueueFamily() const { return this->mComputeQueueIndex; }
};

struct _jolt_gpu {
	void (*finalize)( jolt_gpu * ); // must stay first
	ComputeSystemVK *system;        // one reference held, nullptr once disposed
	ComputeQueue *queue;            // one reference held
	HairShaders *hair_shaders;      // one reference held, loaded with the first hair
	bool shared;                    // device owned by the renderer (Shutdown needed before release)
	uint32 queue_family;
	VkQueue vk_queue;
	VkCommandPool pool;
	VkCommandBuffer barrier;        // reusable renderer -> compute barrier
	bool executing;                 // Jolt work submitted and not waited for yet
	bool barrier_pending;           // the barrier must be submitted before Jolt records new work
	uint64_t epoch;                 // number of submits of the recorded work, starts at 1
	std::vector<jolt_hair*> *hairs; // live hairs, freed by gpu_dispose
	std::vector<std::pair<Hair*, HairSettings*>> *retired; // destroyed hairs, freed by the next update
};

// Not scanned by the GC and without finalizer: hairs are freed explicitly (see above).
struct _jolt_hair {
	jolt_gpu *gpu;
	jolt_world *world;
	Hair *hair;                       // nullptr once destroyed
	HairSettings *settings;           // one reference held
	int render_vertices;
	uint64_t recorded_epoch;          // gpu->epoch of its last update, 0 = never updated
};

static bool load_shader( const char *name, Array<uint8> &out, String &error ) {
	for( int i = 0; i < hljolt_shader_count; i++ )
		if( strcmp(hljolt_shaders[i].name, name) == 0 ) {
			out.resize(hljolt_shaders[i].size);
			memcpy(out.data(), hljolt_shaders[i].data, hljolt_shaders[i].size);
			return true;
		}
	error = String("shader not embedded in jolt.hdll: ") + name;
	return false;
}

static void gpu_wait_idle( jolt_gpu *g ) {
	if( g->executing ) {
		g->queue->Wait();
		g->executing = false;
	}
	g->system->mVkDeviceWaitIdle(g->system->GetDevice());
}

static void free_hair_objects( Hair *h, HairSettings *s ) {
	delete h;
	if( s ) s->Release();
}

// Frees the retired hairs; the renderer may still read their buffers in frames in flight.
static void gpu_free_retired( jolt_gpu *g ) {
	if( g->retired->empty() ) return;
	gpu_wait_idle(g);
	for( auto &r : *g->retired )
		free_hair_objects(r.first, r.second);
	g->retired->clear();
}

// Submits the recorded Jolt work without waiting for it.
static void gpu_submit( jolt_gpu *g ) {
	g->queue->Execute();
	g->executing = true;
	g->barrier_pending = true;
	g->epoch++;
}

// Makes Jolt's queue ready to record: waits for its previous work and submits the renderer -> compute barrier.
static void gpu_prepare( jolt_gpu *g ) {
	if( g->executing ) {
		g->queue->Wait();
		g->executing = false;
	}
	gpu_free_retired(g);
	if( g->barrier_pending ) {
		VkSubmitInfo si = {};
		si.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
		si.commandBufferCount = 1;
		si.pCommandBuffers = &g->barrier;
		g->system->mVkQueueSubmit(g->vk_queue, 1, &si, VK_NULL_HANDLE);
		g->barrier_pending = false;
	}
}

static void gpu_release( jolt_gpu *g ) {
	if( g->system == nullptr ) return;
	gpu_wait_idle(g);
	for( jolt_hair *h : *g->hairs ) {
		free_hair_objects(h->hair, h->settings);
		h->hair = nullptr;
		h->settings = nullptr;
	}
	g->hairs->clear();
	gpu_free_retired(g);
	if( g->hair_shaders ) g->hair_shaders->Release();
	g->hair_shaders = nullptr;
	g->queue->Release();
	g->queue = nullptr;
	VkDevice dev = g->system->GetDevice();
	g->system->mVkFreeCommandBuffers(dev, g->pool, 1, &g->barrier);
	g->system->mVkDestroyCommandPool(dev, g->pool, nullptr);
	if( g->shared ) g->system->Shutdown(); // the standalone system shuts down (and destroys its device) in its destructor
	g->system->Release();
	g->system = nullptr;
	delete g->hairs;
	delete g->retired;
}

// Vulkan objects may only be touched from the rendering thread: a context that is garbage collected
// without dispose() leaks its GPU resources instead of tearing them down from a GC thread.
static void gpu_finalize( jolt_gpu *g ) {
	if( g->system == nullptr ) return;
	fprintf(stderr, "jolt: GpuContext was garbage collected without dispose(); its GPU resources are leaked\n");
	g->system = nullptr;
}

#define CHECK_GPU(g) if( (g) == nullptr || (g)->system == nullptr ) { set_error("GPU context was disposed"); raise_error(); }
#define CHECK_HAIR(h) if( (h) == nullptr || (h)->hair == nullptr ) { set_error("hair was destroyed"); raise_error(); }

// Returns nullptr with the error set on failure; takes ownership of `system` (one reference).
static jolt_gpu *gpu_wrap( ComputeSystemVK *system, bool shared, uint32 family ) {
	system->mShaderLoader = load_shader;
	Ref<ComputeQueue> queue;
	{
		ComputeQueueResult qr = system->CreateComputeQueue();
		if( qr.HasError() )
			set_error("compute queue: %s", qr.GetError().c_str());
		else
			queue = qr.Get();
	}
	if( queue == nullptr ) {
		if( shared ) system->Shutdown();
		system->Release();
		return nullptr;
	}
	VkDevice dev = system->GetDevice();
	VkCommandPoolCreateInfo pi = {};
	pi.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
	pi.queueFamilyIndex = family;
	VkCommandPool pool = VK_NULL_HANDLE;
	VkCommandBuffer cmd = VK_NULL_HANDLE;
	bool ok = system->mVkCreateCommandPool(dev, &pi, nullptr, &pool) == VK_SUCCESS;
	if( ok ) {
		VkCommandBufferAllocateInfo ai = {};
		ai.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
		ai.commandPool = pool;
		ai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
		ai.commandBufferCount = 1;
		ok = system->mVkAllocateCommandBuffers(dev, &ai, &cmd) == VK_SUCCESS;
	}
	if( ok ) {
		VkCommandBufferBeginInfo bi = {};
		bi.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
		bi.flags = VK_COMMAND_BUFFER_USAGE_SIMULTANEOUS_USE_BIT;
		ok = system->mVkBeginCommandBuffer(cmd, &bi) == VK_SUCCESS;
	}
	if( ok ) {
		VkMemoryBarrier mb = {};
		mb.sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER;
		mb.srcAccessMask = VK_ACCESS_MEMORY_WRITE_BIT;
		mb.dstAccessMask = VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT | VK_ACCESS_TRANSFER_READ_BIT | VK_ACCESS_TRANSFER_WRITE_BIT;
		system->mVkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_ALL_COMMANDS_BIT, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT | VK_PIPELINE_STAGE_TRANSFER_BIT,
			0, 1, &mb, 0, nullptr, 0, nullptr);
		ok = system->mVkEndCommandBuffer(cmd) == VK_SUCCESS;
	}
	if( !ok ) {
		set_error("could not record the interop barrier command buffer");
		if( pool != VK_NULL_HANDLE ) system->mVkDestroyCommandPool(dev, pool, nullptr);
		queue = nullptr; // the queue uses the system's functions in its destructor
		if( shared ) system->Shutdown();
		system->Release();
		return nullptr;
	}
	jolt_gpu *g = (jolt_gpu*)hl_gc_alloc_finalizer(sizeof(jolt_gpu));
	memset(g, 0, sizeof(jolt_gpu));
	g->finalize = gpu_finalize;
	g->system = system;
	g->queue = queue.GetPtr();
	g->queue->AddRef();
	g->shared = shared;
	g->queue_family = family;
	system->mVkGetDeviceQueue(dev, family, 0, &g->vk_queue);
	g->pool = pool;
	g->barrier = cmd;
	g->barrier_pending = true;
	g->epoch = 1;
	g->hairs = new std::vector<jolt_hair*>();
	g->retired = new std::vector<std::pair<Hair*, HairSettings*>>();
	return g;
}

HL_PRIM bool HL_NAME(gpu_supported)() {
	return true;
}

// Compute system on the renderer's device: Jolt submits to queue 0 of `queueFamily` (the renderer's queue).
// The device must have the scalarBlockLayout feature enabled (Vulkan 1.2), Heaps' Vulkan driver does.
HL_PRIM jolt_gpu *HL_NAME(gpu_create_shared)( void *instance, void *physicalDevice, void *getInstanceProcAddr, void *getDeviceProcAddr, void *device, int queueFamily ) {
	hljolt_init();
	if( !instance || !physicalDevice || !getInstanceProcAddr || !getDeviceProcAddr || !device || queueFamily < 0 ) {
		set_error("invalid Vulkan handles (is the renderer initialized?)");
		raise_error();
	}
	jolt_gpu *g;
	{
		InteropVK<ComputeSystemVKWithAllocator> *cs = new InteropVK<ComputeSystemVKWithAllocator>();
		cs->AddRef();
		ComputeSystemResult r;
		if( !cs->Initialize((VkInstance)instance, (VkPhysicalDevice)physicalDevice, (PFN_vkGetInstanceProcAddr)getInstanceProcAddr,
				(PFN_vkGetDeviceProcAddr)getDeviceProcAddr, (VkDevice)device, (uint32)queueFamily, r) ) {
			set_error("Vulkan compute system: %s", r.HasError() ? r.GetError().c_str() : "initialization failed");
			cs->Release();
			g = nullptr;
		} else
			g = gpu_wrap(cs, true, cs->GetQueueFamily());
	}
	if( !g ) raise_error();
	return g;
}

// Compute system with its own Vulkan instance and device (headless tests, renderers on another API).
HL_PRIM jolt_gpu *HL_NAME(gpu_create_standalone)() {
	hljolt_init();
	jolt_gpu *g;
	{
		InteropVK<ComputeSystemVKImpl> *cs = new InteropVK<ComputeSystemVKImpl>();
		cs->AddRef();
		ComputeSystemResult r;
		if( !cs->Initialize(r) ) {
			set_error("Vulkan compute system: %s", r.HasError() ? r.GetError().c_str() : "initialization failed");
			cs->Release();
			g = nullptr;
		} else
			g = gpu_wrap(cs, false, cs->GetQueueFamily());
	}
	if( !g ) raise_error();
	return g;
}

HL_PRIM void HL_NAME(gpu_dispose)( jolt_gpu *g ) {
	if( g ) gpu_release(g);
}

// Submits the recorded Jolt work without waiting for it.
HL_PRIM void HL_NAME(gpu_execute)( jolt_gpu *g ) {
	CHECK_GPU(g);
	if( g->executing ) return; // nothing was recorded since the last submit
	gpu_submit(g);
}

// Waits until the submitted Jolt work finished on the GPU.
HL_PRIM void HL_NAME(gpu_wait)( jolt_gpu *g ) {
	CHECK_GPU(g);
	if( !g->executing ) return;
	g->queue->Wait();
	g->executing = false;
}

// ---------------------------------------------------------------- hair
// hair_create(gpu, world, layer, vertices: Float32 xyz per vertex (hair space), nverts,
//   counts: Int32 vertices per strand (>= 2, consecutive, first vertex = pinned root), nstrands,
//   params: Float32[18] = x, y, z, qx, qy, qz, qw, simulatedFraction, radius, linearDamping, angularDamping,
//   friction, bendCompliance, stretchCompliance, gravityFactor, globalPose, collision (0/1), iterationsPerSecond (0 = default))
HL_PRIM jolt_hair *HL_NAME(hair_create)( jolt_gpu *g, jolt_world *w, int layer, vbyte *vertices, int nverts, vbyte *counts, int nstrands, vbyte *params ) {
	CHECK_GPU(g);
	hljolt_check_world(w);
	if( layer < 0 || layer >= w->num_layers ) { set_error("layer %d out of range (world has %d layers)", layer, w->num_layers); raise_error(); }
	if( nstrands < 1 ) { set_error("hair needs at least one strand"); raise_error(); }
	const int *cnt = (const int*)counts;
	int total = 0;
	for( int i = 0; i < nstrands; i++ ) {
		if( cnt[i] < 2 ) { set_error("strand %d has %d vertices (at least 2 needed)", i, cnt[i]); raise_error(); }
		total += cnt[i];
	}
	if( total != nverts ) { set_error("strand vertex counts add up to %d but %d vertices were given", total, nverts); raise_error(); }
	const float *p = (const float*)params;
	if( g->hair_shaders == nullptr ) {
		bool valid;
		{
			Ref<HairShaders> sh = new HairShaders;
			sh->Init(g->system);
			valid = sh->AllValid();
			if( valid ) {
				g->hair_shaders = sh.GetPtr();
				g->hair_shaders->AddRef();
			}
		}
		if( !valid ) { set_error("could not create the hair compute shaders"); raise_error(); }
	}
	jolt_hair *h;
	{
		HairSettings *st = new HairSettings;
		st->AddRef();
		HairSettings::Material m;
		m.mSimulationStrandsFraction = p[7];
		m.mHairRadius = HairSettings::Gradient(p[8]);
		m.mLinearDamping = p[9];
		m.mAngularDamping = p[10];
		m.mFriction = p[11];
		m.mBendCompliance = p[12];
		m.mStretchCompliance = p[13];
		m.mGravityFactor = HairSettings::Gradient(p[14]);
		m.mGlobalPose = HairSettings::Gradient(p[15], 0.0f, 0.0f, 0.3f);
		m.mEnableCollision = p[16] != 0.0f;
		st->mMaterials.push_back(m);
		if( p[17] > 0.0f ) st->mNumIterationsPerSecond = (uint32)p[17];
		Quat rot = Quat(p[3], p[4], p[5], p[6]);
		rot = rot.LengthSq() > 0.0f ? rot.Normalized() : Quat::sIdentity();
		st->mInitialGravity = rot.Conjugated() * w->system->GetGravity();

		const float *v = (const float*)vertices;
		Array<HairSettings::SVertex> sv;
		sv.reserve((size_t)nverts);
		Array<HairSettings::SStrand> ss;
		ss.reserve((size_t)nstrands);
		uint32 start = 0;
		for( int i = 0; i < nstrands; i++ ) {
			for( int k = 0; k < cnt[i]; k++ ) {
				const float *q = v + (start + (uint32)k) * 3;
				sv.push_back(HairSettings::SVertex(Float3(q[0], q[1], q[2]), k == 0 ? 0.0f : 1.0f));
			}
			ss.push_back(HairSettings::SStrand(start, start + (uint32)cnt[i], 0));
			start += (uint32)cnt[i];
		}
		st->InitRenderAndSimulationStrands(sv, ss);
		float maxDistSq = 0.0f;
		st->Init(maxDistSq);
		st->InitCompute(g->system);

		Hair *hair = new Hair(st, RVec3((Real)p[0], (Real)p[1], (Real)p[2]), rot, (ObjectLayer)layer);
		hair->Init(g->system);

		h = (jolt_hair*)hl_gc_alloc_noptr(sizeof(jolt_hair));
		h->gpu = g;
		h->world = w;
		h->hair = hair;
		h->settings = st;
		h->render_vertices = (int)st->mRenderVertices.size();
		h->recorded_epoch = 0;
		g->hairs->push_back(h);
	}
	return h;
}

// Retires the hair: its GPU objects are freed by the next update (or gpu_dispose), see the file comment.
HL_PRIM void HL_NAME(hair_destroy)( jolt_hair *h ) {
	if( h == nullptr || h->hair == nullptr ) return; // already destroyed, or freed by gpu_dispose
	jolt_gpu *g = h->gpu;
	std::vector<jolt_hair*> &v = *g->hairs;
	v.erase(std::remove(v.begin(), v.end(), h), v.end());
	g->retired->push_back(std::make_pair(h->hair, h->settings));
	h->hair = nullptr;
	h->settings = nullptr;
}

// transform: Float32[7] = x, y, z, qx, qy, qz, qw (root/hair space placement)
HL_PRIM void HL_NAME(hair_set_transform)( jolt_hair *h, vbyte *transform ) {
	CHECK_HAIR(h);
	const float *t = (const float*)transform;
	Quat q(t[3], t[4], t[5], t[6]);
	h->hair->SetPosition(RVec3((Real)t[0], (Real)t[1], (Real)t[2]));
	h->hair->SetRotation(q.LengthSq() > 0.0f ? q.Normalized() : Quat::sIdentity());
}

// The hair restarts in its modeled pose at its current transform on the next update.
HL_PRIM void HL_NAME(hair_teleport)( jolt_hair *h ) {
	CHECK_HAIR(h);
	h->hair->OnTeleported();
}

// Records one simulation step on Jolt's queue (collides with the world's bodies); submit with gpu_execute.
// A hair already recorded since the last submit is submitted first (and waited for by gpu_prepare).
HL_PRIM void HL_NAME(hair_update)( jolt_hair *h, double dt ) {
	CHECK_HAIR(h);
	CHECK_GPU(h->gpu);
	hljolt_check_world(h->world);
	jolt_gpu *g = h->gpu;
	if( h->recorded_epoch == g->epoch ) gpu_submit(g);
	gpu_prepare(g);
	h->hair->Update((float)dt, Mat44::sIdentity(), nullptr, *h->world->system, *g->hair_shaders, g->system, g->queue);
	h->recorded_epoch = g->epoch;
}

HL_PRIM int HL_NAME(hair_render_vertex_count)( jolt_hair *h ) {
	CHECK_HAIR(h);
	return h->render_vertices;
}

// VkBuffer with the render positions (Float32 xyz per vertex, hair space, strands in input order).
// Valid until the hair is destroyed.
HL_PRIM void *HL_NAME(hair_render_buffer)( jolt_hair *h ) {
	CHECK_HAIR(h);
	return (void*)static_cast<ComputeBufferVK*>(h->hair->GetRenderPositionsCB())->GetBufferGPU();
}

// Copies the render positions to the CPU (slow, for tests and debugging): runs the recorded work and waits.
HL_PRIM void HL_NAME(hair_read_render_positions)( jolt_hair *h, vbyte *out ) {
	CHECK_HAIR(h);
	CHECK_GPU(h->gpu);
	jolt_gpu *g = h->gpu;
	gpu_prepare(g);
	h->hair->ReadBackGPUState(g->queue); // runs the recorded work too, and waits
	g->barrier_pending = true;
	g->epoch++;
	h->hair->LockReadBackBuffers();
	memcpy(out, h->hair->GetRenderPositions(), (size_t)h->render_vertices * sizeof(Float3));
	h->hair->UnlockReadBackBuffers();
}

#else // !HLJOLT_GPU

[[noreturn]] static void no_gpu() {
	set_error("jolt.hdll was built without GPU support (configure it with -DHLJOLT_GPU=ON)");
	raise_error();
}

HL_PRIM bool HL_NAME(gpu_supported)() { return false; }
HL_PRIM jolt_gpu *HL_NAME(gpu_create_shared)( void *, void *, void *, void *, void *, int ) { no_gpu(); }
HL_PRIM jolt_gpu *HL_NAME(gpu_create_standalone)() { no_gpu(); }
HL_PRIM void HL_NAME(gpu_dispose)( jolt_gpu * ) {}
HL_PRIM void HL_NAME(gpu_execute)( jolt_gpu * ) { no_gpu(); }
HL_PRIM void HL_NAME(gpu_wait)( jolt_gpu * ) { no_gpu(); }
HL_PRIM jolt_hair *HL_NAME(hair_create)( jolt_gpu *, jolt_world *, int, vbyte *, int, vbyte *, int, vbyte * ) { no_gpu(); }
HL_PRIM void HL_NAME(hair_destroy)( jolt_hair * ) {}
HL_PRIM void HL_NAME(hair_set_transform)( jolt_hair *, vbyte * ) { no_gpu(); }
HL_PRIM void HL_NAME(hair_teleport)( jolt_hair * ) { no_gpu(); }
HL_PRIM void HL_NAME(hair_update)( jolt_hair *, double ) { no_gpu(); }
HL_PRIM int HL_NAME(hair_render_vertex_count)( jolt_hair * ) { no_gpu(); }
HL_PRIM void *HL_NAME(hair_render_buffer)( jolt_hair * ) { no_gpu(); }
HL_PRIM void HL_NAME(hair_read_render_positions)( jolt_hair *, vbyte * ) { no_gpu(); }

#endif

// ---------------------------------------------------------------- primitives
#define _GPU _ABSTRACT(jolt_gpu)
#define _HAIR _ABSTRACT(jolt_hair)
#define _WORLD _ABSTRACT(jolt_world)

DEFINE_PRIM(_BOOL, gpu_supported, _NO_ARG);
DEFINE_PRIM(_GPU, gpu_create_shared, _ABSTRACT(vk_instance) _ABSTRACT(vk_physical_device) _ABSTRACT(vk_proc) _ABSTRACT(vk_proc) _ABSTRACT(vk_device) _I32);
DEFINE_PRIM(_GPU, gpu_create_standalone, _NO_ARG);
DEFINE_PRIM(_VOID, gpu_dispose, _GPU);
DEFINE_PRIM(_VOID, gpu_execute, _GPU);
DEFINE_PRIM(_VOID, gpu_wait, _GPU);

DEFINE_PRIM(_HAIR, hair_create, _GPU _WORLD _I32 _BYTES _I32 _BYTES _I32 _BYTES);
DEFINE_PRIM(_VOID, hair_destroy, _HAIR);
DEFINE_PRIM(_VOID, hair_set_transform, _HAIR _BYTES);
DEFINE_PRIM(_VOID, hair_teleport, _HAIR);
DEFINE_PRIM(_VOID, hair_update, _HAIR _F64);
DEFINE_PRIM(_I32, hair_render_vertex_count, _HAIR);
DEFINE_PRIM(_ABSTRACT(vk_native_buffer), hair_render_buffer, _HAIR);
DEFINE_PRIM(_VOID, hair_read_render_positions, _HAIR _BYTES);
