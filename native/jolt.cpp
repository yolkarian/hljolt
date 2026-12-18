// jolt.cpp - HashLink native module (jolt.hdll) wrapping Jolt Physics 5.7.
//
// Rules this file follows (see README "Threading and GC"):
//  * GC finalizers only delete native objects; they never call back into HL.
//  * world_destroy() is the explicit, deterministic way to free a world; the
//    finalizer is a safety net.
//  * Jolt worker threads never touch HL objects or the HL GC: no callbacks into
//    HL are installed, all results are copied into caller-provided buffers on
//    the calling (HL) thread.
//  * hl_error() is only raised from frames that hold no live C++ objects with
//    destructors (hl_throw longjmps over C++ frames).
//  * No primitive takes more than 6 float arguments: the x86-64 System V JIT of
//    HashLink <= 1.16 only passes 6 floats in registers (the C ABI uses 8), so
//    larger parameter sets are passed as Float32 blocks in an hl.Bytes buffer.
#define HL_NAME(n) jolt_##n
#include <hl.h>

#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Body/BodyFilter.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/NarrowPhaseQuery.h>
#include <Jolt/Physics/Collision/ObjectLayer.h>
#include <Jolt/Physics/Collision/BroadPhase/BroadPhaseLayer.h>
#include <Jolt/Physics/Character/CharacterVirtual.h>

#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <vector>

using namespace JPH;

// ---------------------------------------------------------------- errors
static thread_local char g_err[512];

// Raise an HL exception with the message in g_err. Only call from frames with no live C++ destructors.
[[noreturn]] static void raise_error() {
	hl_throw(hl_alloc_strbytes(USTR("jolt: %s"), hl_to_utf16(g_err)));
}

static void set_error( const char *fmt, ... ) {
	va_list l;
	va_start(l, fmt);
	vsnprintf(g_err, sizeof(g_err), fmt, l);
	va_end(l);
}

// ---------------------------------------------------------------- tracked allocator
// Counts bytes handed out by Jolt (header per block, alignment preserved).
struct mem_hdr { size_t size; void *raw; };
static std::atomic<int64_t> g_mem_now{0};
static std::atomic<int64_t> g_mem_peak{0};

static void *alloc_tracked( size_t size, size_t align ) {
	if( size == 0 ) return nullptr;
	if( align < 16 ) align = 16;
	void *raw = malloc(size + align + sizeof(mem_hdr));
	if( raw == nullptr ) return nullptr;
	uintptr_t p = ((uintptr_t)raw + sizeof(mem_hdr) + align - 1) & ~(uintptr_t)(align - 1);
	mem_hdr *h = (mem_hdr*)(p - sizeof(mem_hdr));
	h->size = size;
	h->raw = raw;
	int64_t now = g_mem_now.fetch_add((int64_t)size) + (int64_t)size;
	int64_t peak = g_mem_peak.load();
	while( now > peak && !g_mem_peak.compare_exchange_weak(peak, now) ) {}
	return (void*)p;
}
static void free_tracked( void *p ) {
	if( p == nullptr ) return;
	mem_hdr *h = (mem_hdr*)((char*)p - sizeof(mem_hdr));
	g_mem_now.fetch_sub((int64_t)h->size);
	free(h->raw);
}
static void *jolt_alloc( size_t s ) { return alloc_tracked(s, 16); }
static void jolt_free( void *p ) { free_tracked(p); }
static void *jolt_realloc( void *p, size_t oldSize, size_t newSize ) {
	void *n = jolt_alloc(newSize);
	if( n && p ) memcpy(n, p, oldSize < newSize ? oldSize : newSize);
	jolt_free(p);
	return n;
}
static void *jolt_aligned_alloc( size_t s, size_t a ) { return alloc_tracked(s, a); }
static void jolt_aligned_free( void *p ) { free_tracked(p); }

static void jolt_trace( const char *fmt, ... ) {
	va_list l;
	va_start(l, fmt);
	vfprintf(stderr, fmt, l);
	va_end(l);
	fputc('\n', stderr);
}

static bool g_inited = false;
static void ensure_init() {
	if( g_inited ) return;
	g_inited = true;
	Allocate = &jolt_alloc;
	Reallocate = &jolt_realloc;
	Free = &jolt_free;
	AlignedAllocate = &jolt_aligned_alloc;
	AlignedFree = &jolt_aligned_free;
	Trace = &jolt_trace;
	Factory::sInstance = new Factory();
	RegisterTypes();
}

// ---------------------------------------------------------------- layers
// Object layers 0..numLayers-1 (max 32). Layer 0 is the static layer and lives in
// broad phase layer 0; every other layer lives in broad phase layer 1 ("moving").
// The collision matrix is a per-layer bit mask that can be changed between steps.
static constexpr uint MAX_LAYERS = 32;

class LayerPairFilter final : public ObjectLayerPairFilter {
public:
	uint32 mask[MAX_LAYERS];
	virtual bool ShouldCollide( ObjectLayer a, ObjectLayer b ) const override {
		return a < MAX_LAYERS && b < MAX_LAYERS && ((mask[a] >> b) & 1u) != 0;
	}
};

class BroadPhaseLayers final : public BroadPhaseLayerInterface {
public:
	uint num;
	virtual uint GetNumBroadPhaseLayers() const override { return 2; }
	virtual BroadPhaseLayer GetBroadPhaseLayer( ObjectLayer l ) const override { return BroadPhaseLayer(l == 0 ? 0 : 1); }
#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
	virtual const char *GetBroadPhaseLayerName( BroadPhaseLayer l ) const override { return (BroadPhaseLayer::Type)l == 0 ? "STATIC" : "MOVING"; }
#endif
};

class ObjectVsBroadPhase final : public ObjectVsBroadPhaseLayerFilter {
public:
	const LayerPairFilter *pairs;
	virtual bool ShouldCollide( ObjectLayer l, BroadPhaseLayer bp ) const override {
		if( l >= MAX_LAYERS ) return false;
		uint32 m = pairs->mask[l];
		return (BroadPhaseLayer::Type)bp == 0 ? (m & 1u) != 0 : (m & ~1u) != 0;
	}
};

class LayerMaskFilter final : public ObjectLayerFilter {
public:
	uint32 mask;
	explicit LayerMaskFilter( uint32 m ) : mask(m) {}
	virtual bool ShouldCollide( ObjectLayer l ) const override { return l < MAX_LAYERS && ((mask >> l) & 1u) != 0; }
};

// ---------------------------------------------------------------- handles
typedef struct _jolt_world jolt_world;
typedef struct _jolt_shape jolt_shape;
typedef struct _jolt_char jolt_char;

struct _jolt_world {
	void (*finalize)( jolt_world * ); // must stay first (called by the HL GC)
	PhysicsSystem *system;
	TempAllocatorImpl *temp;
	JobSystemThreadPool *jobs;
	BroadPhaseLayers *bp_layers;
	LayerPairFilter *pairs;
	ObjectVsBroadPhase *obp;
	std::vector<jolt_char*> *chars;
	int num_layers;
};

struct _jolt_shape {
	void (*finalize)( jolt_shape * ); // must stay first
	const Shape *shape;               // holds one reference
};

struct _jolt_char {
	void (*finalize)( jolt_char * );  // must stay first
	jolt_world *world;
	CharacterVirtual *character;
	ObjectLayer layer;
	float up[3];
	float step_up;    // ExtendedUpdate walk-stairs height (0 disables)
	float stick_down; // ExtendedUpdate stick-to-floor distance (0 disables)
};

static void world_free( jolt_world *w ) {
	if( w->system == nullptr ) return;
	if( w->chars ) {
		for( jolt_char *c : *w->chars ) {
			delete c->character;
			c->character = nullptr;
			c->world = nullptr;
		}
		delete w->chars;
		w->chars = nullptr;
	}
	delete w->system; w->system = nullptr;
	delete w->jobs; w->jobs = nullptr;
	delete w->temp; w->temp = nullptr;
	delete w->obp; w->obp = nullptr;
	delete w->pairs; w->pairs = nullptr;
	delete w->bp_layers; w->bp_layers = nullptr;
}

static void world_finalize( jolt_world *w ) { world_free(w); }

static void shape_finalize( jolt_shape *s ) {
	if( s->shape ) {
		s->shape->Release();
		s->shape = nullptr;
	}
}

static void char_free( jolt_char *c ) {
	if( c->character == nullptr ) return;
	delete c->character;
	c->character = nullptr;
	if( c->world && c->world->chars ) {
		std::vector<jolt_char*> &v = *c->world->chars;
		v.erase(std::remove(v.begin(), v.end(), c), v.end());
	}
	c->world = nullptr;
}

static void char_finalize( jolt_char *c ) { char_free(c); }

#define CHECK_WORLD(w) if( (w)->system == nullptr ) { set_error("world was destroyed"); raise_error(); }

static inline BodyID body_id( int id ) { return BodyID((uint32)id); }
static inline int body_int( const BodyID &id ) { return (int)id.GetIndexAndSequenceNumber(); }
static inline Quat make_quat( double x, double y, double z, double w ) {
	Quat q((float)x, (float)y, (float)z, (float)w);
	float len = q.Length();
	return len > 0.0f ? q / len : Quat::sIdentity();
}

// Float32[7] transform block: x, y, z, qx, qy, qz, qw
static inline RVec3 block_pos( const vbyte *b ) { const float *t = (const float*)b; return RVec3((Real)t[0], (Real)t[1], (Real)t[2]); }
static inline Quat block_rot( const vbyte *b ) { const float *t = (const float*)b; return make_quat(t[3], t[4], t[5], t[6]); }

// ---------------------------------------------------------------- world
// world_create(maxBodies, numThreads, numLayers, tempBytes)
// tempBytes <= 0 sizes the temp allocator from maxBodies.
// numThreads: < 0 -> hardware concurrency - 1 worker threads, 0 -> single threaded.
HL_PRIM jolt_world *HL_NAME(world_create)( int maxBodies, int numThreads, int numLayers, int tempBytes ) {
	ensure_init();
	if( numLayers < 1 || numLayers > (int)MAX_LAYERS ) {
		set_error("numLayers must be in 1..%d (got %d)", (int)MAX_LAYERS, numLayers);
		raise_error();
	}
	if( maxBodies < 16 ) maxBodies = 16;
	uint maxBodyPairs = std::max((uint)maxBodies * 8u, 4096u);
	uint maxContacts = std::max((uint)maxBodies * 4u, 2048u);
	// The step needs ~500 bytes per potential contact constraint plus working space.
	size_t tempSize = tempBytes > 0 ? (size_t)tempBytes : (size_t)maxContacts * 512u + 8u * 1024u * 1024u;

	jolt_world *w = (jolt_world*)hl_gc_alloc_finalizer(sizeof(jolt_world));
	memset(w, 0, sizeof(jolt_world));
	w->finalize = world_finalize;
	w->num_layers = numLayers;
	w->chars = new std::vector<jolt_char*>();

	w->pairs = new LayerPairFilter();
	uint32 all = numLayers >= 32 ? 0xffffffffu : ((1u << numLayers) - 1u);
	for( uint i = 0; i < MAX_LAYERS; i++ )
		w->pairs->mask[i] = (int)i < numLayers ? all : 0u;
	w->pairs->mask[0] &= ~1u; // static vs static never collides
	w->bp_layers = new BroadPhaseLayers();
	w->bp_layers->num = (uint)numLayers;
	w->obp = new ObjectVsBroadPhase();
	w->obp->pairs = w->pairs;

	w->system = new PhysicsSystem();
	w->system->Init((uint)maxBodies, 0, maxBodyPairs, maxContacts, *w->bp_layers, *w->obp, *w->pairs);
	w->system->SetGravity(Vec3(0.0f, 0.0f, -9.81f));
	w->temp = new TempAllocatorImpl((uint)tempSize);
	w->jobs = new JobSystemThreadPool(cMaxPhysicsJobs, cMaxPhysicsBarriers, numThreads);
	return w;
}

HL_PRIM void HL_NAME(world_destroy)( jolt_world *w ) {
	world_free(w);
}

HL_PRIM bool HL_NAME(world_is_alive)( jolt_world *w ) {
	return w->system != nullptr;
}

// world_step(w, dt, collisionSteps) -> EPhysicsUpdateError bit flags (0 = ok)
HL_PRIM int HL_NAME(world_step)( jolt_world *w, double dt, int collisionSteps ) {
	CHECK_WORLD(w);
	if( collisionSteps < 1 ) collisionSteps = 1;
	return (int)w->system->Update((float)dt, collisionSteps, w->temp, w->jobs);
}

HL_PRIM void HL_NAME(world_set_gravity)( jolt_world *w, double x, double y, double z ) {
	CHECK_WORLD(w);
	w->system->SetGravity(Vec3((float)x, (float)y, (float)z));
}

// out: Float32[3]
HL_PRIM void HL_NAME(world_get_gravity)( jolt_world *w, vbyte *out ) {
	CHECK_WORLD(w);
	Vec3 g = w->system->GetGravity();
	float *o = (float*)out;
	o[0] = g.GetX(); o[1] = g.GetY(); o[2] = g.GetZ();
}

HL_PRIM void HL_NAME(world_set_layer_collision)( jolt_world *w, int a, int b, bool enable ) {
	CHECK_WORLD(w);
	if( a < 0 || b < 0 || a >= w->num_layers || b >= w->num_layers ) {
		set_error("layer out of range (%d, %d), world has %d layers", a, b, w->num_layers);
		raise_error();
	}
	if( enable ) {
		w->pairs->mask[a] |= 1u << b;
		w->pairs->mask[b] |= 1u << a;
	} else {
		w->pairs->mask[a] &= ~(1u << b);
		w->pairs->mask[b] &= ~(1u << a);
	}
}

HL_PRIM bool HL_NAME(world_get_layer_collision)( jolt_world *w, int a, int b ) {
	CHECK_WORLD(w);
	return w->pairs->ShouldCollide((ObjectLayer)a, (ObjectLayer)b);
}

// Solver settings (see JPH::PhysicsSettings).
HL_PRIM void HL_NAME(world_set_solver)( jolt_world *w, int velocitySteps, int positionSteps, bool allowSleeping ) {
	CHECK_WORLD(w);
	PhysicsSettings s = w->system->GetPhysicsSettings();
	if( velocitySteps > 0 ) s.mNumVelocitySteps = (uint)velocitySteps;
	if( positionSteps > 0 ) s.mNumPositionSteps = (uint)positionSteps;
	s.mAllowSleeping = allowSleeping;
	w->system->SetPhysicsSettings(s);
}

HL_PRIM void HL_NAME(world_optimize_broadphase)( jolt_world *w ) {
	CHECK_WORLD(w);
	w->system->OptimizeBroadPhase();
}

HL_PRIM int HL_NAME(world_body_count)( jolt_world *w ) {
	CHECK_WORLD(w);
	return (int)w->system->GetNumBodies();
}

HL_PRIM int HL_NAME(world_active_count)( jolt_world *w ) {
	CHECK_WORLD(w);
	return (int)w->system->GetNumActiveBodies(EBodyType::RigidBody);
}

HL_PRIM int HL_NAME(world_thread_count)( jolt_world *w ) {
	CHECK_WORLD(w);
	return w->jobs->GetMaxConcurrency();
}

// world_raycast(w, origin, direction*length, layerMask, ignoreBody, out: Float32[8])
// out = fraction, px,py,pz, nx,ny,nz, bodyId (int bits). Returns false on miss.
HL_PRIM bool HL_NAME(world_raycast)( jolt_world *w, double ox, double oy, double oz, double dx, double dy, double dz, int layerMask, int ignoreBody, vbyte *out ) {
	CHECK_WORLD(w);
	float *o = (float*)out;
	RRayCast ray(RVec3((Real)ox, (Real)oy, (Real)oz), Vec3((float)dx, (float)dy, (float)dz));
	RayCastResult hit;
	LayerMaskFilter layers((uint32)layerMask);
	IgnoreSingleBodyFilter bodies(body_id(ignoreBody)); // -1 is the invalid body id: ignores nothing
	if( !w->system->GetNarrowPhaseQuery().CastRay(ray, hit, BroadPhaseLayerFilter(), layers, bodies) ) {
		o[0] = -1.0f;
		((int*)o)[7] = -1;
		return false;
	}
	RVec3 point = ray.GetPointOnRay(hit.mFraction);
	Vec3 normal = Vec3::sZero();
	{
		BodyLockRead lock(w->system->GetBodyLockInterface(), hit.mBodyID);
		if( lock.Succeeded() ) normal = lock.GetBody().GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, point);
	}
	o[0] = hit.mFraction;
	o[1] = (float)point.GetX(); o[2] = (float)point.GetY(); o[3] = (float)point.GetZ();
	o[4] = normal.GetX(); o[5] = normal.GetY(); o[6] = normal.GetZ();
	((int*)o)[7] = body_int(hit.mBodyID);
	return true;
}

// world_read_transforms(w, ids: Int32[n], n, out: Float32[7*n] = x,y,z, qx,qy,qz,qw per body)
HL_PRIM void HL_NAME(world_read_transforms)( jolt_world *w, vbyte *ids, int n, vbyte *out ) {
	CHECK_WORLD(w);
	const BodyInterface &bi = w->system->GetBodyInterface();
	const int *src = (const int*)ids;
	float *dst = (float*)out;
	for( int i = 0; i < n; i++ ) {
		RVec3 p; Quat q;
		bi.GetPositionAndRotation(body_id(src[i]), p, q);
		float *d = dst + i * 7;
		d[0] = (float)p.GetX(); d[1] = (float)p.GetY(); d[2] = (float)p.GetZ();
		d[3] = q.GetX(); d[4] = q.GetY(); d[5] = q.GetZ(); d[6] = q.GetW();
	}
}

HL_PRIM double HL_NAME(mem_now)() { return (double)g_mem_now.load(); }
HL_PRIM double HL_NAME(mem_peak)() { return (double)g_mem_peak.load(); }

// ---------------------------------------------------------------- shapes
// Returns a new handle, or nullptr with g_err set.
static jolt_shape *make_shape( const ShapeSettings::ShapeResult &r ) {
	if( r.HasError() ) {
		set_error("%s", r.GetError().c_str());
		return nullptr;
	}
	jolt_shape *s = (jolt_shape*)hl_gc_alloc_finalizer(sizeof(jolt_shape));
	s->finalize = shape_finalize;
	s->shape = r.Get().GetPtr();
	s->shape->AddRef();
	return s;
}

static inline float clamp_radius( float r, float hx, float hy, float hz ) {
	float m = std::min(hx, std::min(hy, hz));
	return std::max(0.0f, std::min(r, m));
}

HL_PRIM jolt_shape *HL_NAME(shape_box)( double hx, double hy, double hz, double convexRadius, double density ) {
	ensure_init();
	jolt_shape *s;
	{
		float fx = (float)hx, fy = (float)hy, fz = (float)hz;
		BoxShapeSettings st(Vec3(fx, fy, fz), clamp_radius((float)convexRadius, fx, fy, fz));
		st.SetDensity((float)density);
		s = make_shape(st.Create());
	}
	if( !s ) raise_error();
	return s;
}

HL_PRIM jolt_shape *HL_NAME(shape_sphere)( double radius, double density ) {
	ensure_init();
	jolt_shape *s;
	{
		SphereShapeSettings st((float)radius);
		st.SetDensity((float)density);
		s = make_shape(st.Create());
	}
	if( !s ) raise_error();
	return s;
}

// axis: 0 = X, 1 = Y (Jolt native), 2 = Z
HL_PRIM jolt_shape *HL_NAME(shape_capsule)( double halfHeight, double radius, double density, int axis ) {
	ensure_init();
	jolt_shape *s;
	{
		Ref<CapsuleShapeSettings> cap = new CapsuleShapeSettings((float)halfHeight, (float)radius);
		cap->SetDensity((float)density);
		if( axis == 1 ) {
			s = make_shape(cap->Create());
		} else {
			Quat q = axis == 0 ? Quat::sRotation(Vec3::sAxisZ(), -0.5f * JPH_PI) : Quat::sRotation(Vec3::sAxisX(), 0.5f * JPH_PI);
			RotatedTranslatedShapeSettings rt(Vec3::sZero(), q, cap);
			s = make_shape(rt.Create());
		}
	}
	if( !s ) raise_error();
	return s;
}

// shape_convex_hull(points: Float32 x,y,z per point, n, convexRadius, density)
HL_PRIM jolt_shape *HL_NAME(shape_convex_hull)( vbyte *points, int n, double convexRadius, double density ) {
	ensure_init();
	if( n < 4 ) {
		set_error("convex hull needs at least 4 points (got %d)", n);
		raise_error();
	}
	jolt_shape *s;
	{
		const float *p = (const float*)points;
		Array<Vec3> pts;
		pts.reserve((size_t)n);
		for( int i = 0; i < n; i++ ) pts.push_back(Vec3(p[i * 3], p[i * 3 + 1], p[i * 3 + 2]));
		ConvexHullShapeSettings st(pts, (float)convexRadius);
		st.SetDensity((float)density);
		s = make_shape(st.Create());
	}
	if( !s ) raise_error();
	return s;
}

// shape_mesh(vertices: Float32 x,y,z per vertex, nverts, indices: Int32 i0,i1,i2 per triangle, ntris)
// Triangles are counter-clockwise seen from the front. Degenerate and duplicate triangles are removed.
// Mesh shapes can only be used for static bodies.
HL_PRIM jolt_shape *HL_NAME(shape_mesh)( vbyte *verts, int nverts, vbyte *idxs, int ntris ) {
	ensure_init();
	if( nverts < 3 || ntris < 1 ) {
		set_error("mesh needs at least 3 vertices and 1 triangle (got %d, %d)", nverts, ntris);
		raise_error();
	}
	const uint32 *src = (const uint32*)idxs;
	for( int i = 0; i < ntris * 3; i++ )
		if( src[i] >= (uint32)nverts ) {
			set_error("mesh index %u at %d is out of range (%d vertices)", src[i], i, nverts);
			raise_error();
		}
	jolt_shape *s;
	{
		MeshShapeSettings st;
		st.mTriangleVertices.resize((size_t)nverts);
		memcpy(st.mTriangleVertices.data(), verts, (size_t)nverts * sizeof(Float3));
		st.mIndexedTriangles.resize((size_t)ntris);
		for( int i = 0; i < ntris; i++ )
			st.mIndexedTriangles[i] = IndexedTriangle(src[i * 3], src[i * 3 + 1], src[i * 3 + 2], 0, 0);
		st.Sanitize();
		s = make_shape(st.Create());
	}
	if( !s ) raise_error();
	return s;
}

// shape_offset(inner, transform: Float32[7]): inner shape translated + rotated in body space.
HL_PRIM jolt_shape *HL_NAME(shape_offset)( jolt_shape *inner, vbyte *transform ) {
	if( inner->shape == nullptr ) {
		set_error("shape was released");
		raise_error();
	}
	jolt_shape *s;
	{
		const float *t = (const float*)transform;
		RotatedTranslatedShapeSettings st(Vec3(t[0], t[1], t[2]), block_rot(transform), inner->shape);
		s = make_shape(st.Create());
	}
	if( !s ) raise_error();
	return s;
}

// Drop this handle's reference now (bodies keep their own references).
HL_PRIM void HL_NAME(shape_release)( jolt_shape *s ) {
	shape_finalize(s);
}

// out: Float32[6] = local bounds min xyz, max xyz
HL_PRIM void HL_NAME(shape_get_bounds)( jolt_shape *s, vbyte *out ) {
	float *o = (float*)out;
	if( s->shape == nullptr ) { memset(o, 0, 24); return; }
	AABox b = s->shape->GetLocalBounds();
	o[0] = b.mMin.GetX(); o[1] = b.mMin.GetY(); o[2] = b.mMin.GetZ();
	o[3] = b.mMax.GetX(); o[4] = b.mMax.GetY(); o[5] = b.mMax.GetZ();
}

HL_PRIM double HL_NAME(shape_get_volume)( jolt_shape *s ) {
	return s->shape ? (double)s->shape->GetVolume() : 0.0;
}

// ---------------------------------------------------------------- bodies
// Body flags passed to body_create.
enum {
	BODY_SENSOR = 1,
	BODY_NO_SLEEP = 2,
	BODY_DONT_ACTIVATE = 4,
	BODY_CCD = 8,
};

// body_create(w, shape, motionType (0 static, 1 kinematic, 2 dynamic), layer, flags,
//   params: Float32[9] = x, y, z, qx, qy, qz, qw, friction, restitution) -> body id
HL_PRIM int HL_NAME(body_create)( jolt_world *w, jolt_shape *shape, int motion, int layer, int flags, vbyte *params ) {
	CHECK_WORLD(w);
	if( shape->shape == nullptr ) { set_error("shape was released"); raise_error(); }
	if( layer < 0 || layer >= w->num_layers ) { set_error("layer %d out of range (world has %d layers)", layer, w->num_layers); raise_error(); }
	if( motion < 0 || motion > 2 ) { set_error("invalid motion type %d", motion); raise_error(); }
	if( motion != (int)EMotionType::Static && shape->shape->MustBeStatic() ) { set_error("this shape (mesh) can only be used by static bodies"); raise_error(); }
	BodyID id;
	{
		EMotionType mt = (EMotionType)motion;
		const float *p = (const float*)params;
		BodyCreationSettings bcs(shape->shape, block_pos(params), block_rot(params), mt, (ObjectLayer)layer);
		bcs.mFriction = p[7];
		bcs.mRestitution = p[8];
		bcs.mIsSensor = (flags & BODY_SENSOR) != 0;
		bcs.mAllowSleeping = (flags & BODY_NO_SLEEP) == 0;
		if( flags & BODY_CCD ) bcs.mMotionQuality = EMotionQuality::LinearCast;
		if( mt == EMotionType::Static ) bcs.mAllowDynamicOrKinematic = false;
		EActivation act = (mt == EMotionType::Static || (flags & BODY_DONT_ACTIVATE)) ? EActivation::DontActivate : EActivation::Activate;
		id = w->system->GetBodyInterface().CreateAndAddBody(bcs, act);
	}
	if( id.IsInvalid() ) { set_error("out of bodies (maxBodies reached)"); raise_error(); }
	return body_int(id);
}

HL_PRIM void HL_NAME(body_remove)( jolt_world *w, int id ) {
	CHECK_WORLD(w);
	BodyInterface &bi = w->system->GetBodyInterface();
	BodyID bid = body_id(id);
	if( !bi.IsAdded(bid) ) return;
	bi.RemoveBody(bid);
	bi.DestroyBody(bid);
}

HL_PRIM bool HL_NAME(body_is_valid)( jolt_world *w, int id ) {
	CHECK_WORLD(w);
	return w->system->GetBodyInterface().IsAdded(body_id(id));
}

// out: Float32[7] = x,y,z, qx,qy,qz,qw
HL_PRIM void HL_NAME(body_get_transform)( jolt_world *w, int id, vbyte *out ) {
	CHECK_WORLD(w);
	RVec3 p; Quat q;
	w->system->GetBodyInterface().GetPositionAndRotation(body_id(id), p, q);
	float *o = (float*)out;
	o[0] = (float)p.GetX(); o[1] = (float)p.GetY(); o[2] = (float)p.GetZ();
	o[3] = q.GetX(); o[4] = q.GetY(); o[5] = q.GetZ(); o[6] = q.GetW();
}

// out: Float32[6] = linear xyz, angular xyz
HL_PRIM void HL_NAME(body_get_velocity)( jolt_world *w, int id, vbyte *out ) {
	CHECK_WORLD(w);
	Vec3 l, a;
	w->system->GetBodyInterface().GetLinearAndAngularVelocity(body_id(id), l, a);
	float *o = (float*)out;
	o[0] = l.GetX(); o[1] = l.GetY(); o[2] = l.GetZ();
	o[3] = a.GetX(); o[4] = a.GetY(); o[5] = a.GetZ();
}

static inline EActivation activation( bool b ) { return b ? EActivation::Activate : EActivation::DontActivate; }

HL_PRIM void HL_NAME(body_set_position)( jolt_world *w, int id, double x, double y, double z, bool activate ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetPosition(body_id(id), RVec3((Real)x, (Real)y, (Real)z), activation(activate));
}

HL_PRIM void HL_NAME(body_set_rotation)( jolt_world *w, int id, double qx, double qy, double qz, double qw, bool activate ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetRotation(body_id(id), make_quat(qx, qy, qz, qw), activation(activate));
}

// transform: Float32[7]
HL_PRIM void HL_NAME(body_set_transform)( jolt_world *w, int id, vbyte *transform, bool activate ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetPositionAndRotation(body_id(id), block_pos(transform), block_rot(transform), activation(activate));
}

HL_PRIM void HL_NAME(body_set_linear_velocity)( jolt_world *w, int id, double x, double y, double z ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetLinearVelocity(body_id(id), Vec3((float)x, (float)y, (float)z));
}

HL_PRIM void HL_NAME(body_set_angular_velocity)( jolt_world *w, int id, double x, double y, double z ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetAngularVelocity(body_id(id), Vec3((float)x, (float)y, (float)z));
}

HL_PRIM void HL_NAME(body_add_impulse)( jolt_world *w, int id, double x, double y, double z ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().AddImpulse(body_id(id), Vec3((float)x, (float)y, (float)z));
}

HL_PRIM void HL_NAME(body_add_force)( jolt_world *w, int id, double x, double y, double z ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().AddForce(body_id(id), Vec3((float)x, (float)y, (float)z));
}

// Kinematic bodies: set velocities so the body reaches the target transform (Float32[7]) in dt seconds.
HL_PRIM void HL_NAME(body_move_kinematic)( jolt_world *w, int id, vbyte *transform, double dt ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().MoveKinematic(body_id(id), block_pos(transform), block_rot(transform), (float)dt);
}

HL_PRIM void HL_NAME(body_activate)( jolt_world *w, int id ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().ActivateBody(body_id(id));
}

HL_PRIM void HL_NAME(body_deactivate)( jolt_world *w, int id ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().DeactivateBody(body_id(id));
}

HL_PRIM bool HL_NAME(body_is_active)( jolt_world *w, int id ) {
	CHECK_WORLD(w);
	return w->system->GetBodyInterface().IsActive(body_id(id));
}

HL_PRIM void HL_NAME(body_set_friction)( jolt_world *w, int id, double v ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetFriction(body_id(id), (float)v);
}

HL_PRIM void HL_NAME(body_set_restitution)( jolt_world *w, int id, double v ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetRestitution(body_id(id), (float)v);
}

HL_PRIM void HL_NAME(body_set_gravity_factor)( jolt_world *w, int id, double v ) {
	CHECK_WORLD(w);
	w->system->GetBodyInterface().SetGravityFactor(body_id(id), (float)v);
}

// ---------------------------------------------------------------- character (CharacterVirtual)
// The capsule stands on its bottom: the character position is the bottom of the capsule.
// "Up" is the opposite of the world gravity at creation time (Z-up with the default gravity).
// char_create(w, layer, params: Float32[11] = x, y, z, radius, height, maxSlopeDeg, maxStrength,
//   padding, predictiveContactDistance, stepUp, stickDown)
HL_PRIM jolt_char *HL_NAME(char_create)( jolt_world *w, int layer, vbyte *params ) {
	CHECK_WORLD(w);
	if( layer < 0 || layer >= w->num_layers ) { set_error("layer %d out of range (world has %d layers)", layer, w->num_layers); raise_error(); }
	const float *p = (const float*)params;
	float r = p[3];
	float halfCyl = std::max(p[4] * 0.5f - r, 0.01f);
	Vec3 g = w->system->GetGravity();
	Vec3 up = g.IsNearZero() ? Vec3::sAxisZ() : -g.Normalized();
	CharacterVirtual *ch = nullptr;
	{
		// Jolt's capsule axis is local Y: rotate it onto `up` and lift it so its bottom is at the origin.
		RotatedTranslatedShapeSettings rt(up * (halfCyl + r), Quat::sFromTo(Vec3::sAxisY(), up), new CapsuleShapeSettings(halfCyl, r));
		ShapeSettings::ShapeResult sr = rt.Create();
		if( sr.HasError() ) {
			set_error("%s", sr.GetError().c_str());
		} else {
			Ref<CharacterVirtualSettings> cs = new CharacterVirtualSettings();
			cs->mShape = sr.Get();
			cs->mUp = up;
			cs->mSupportingVolume = Plane(up, -r);
			cs->mMaxSlopeAngle = DegreesToRadians(p[5]);
			cs->mMaxStrength = p[6];
			cs->mCharacterPadding = p[7];
			cs->mPredictiveContactDistance = p[8];
			cs->mBackFaceMode = EBackFaceMode::CollideWithBackFaces;
			cs->mEnhancedInternalEdgeRemoval = true;
			ch = new CharacterVirtual(cs, RVec3((Real)p[0], (Real)p[1], (Real)p[2]), Quat::sIdentity(), 0, w->system);
		}
	}
	if( ch == nullptr ) raise_error();
	jolt_char *c = (jolt_char*)hl_gc_alloc_finalizer(sizeof(jolt_char));
	c->finalize = char_finalize;
	c->world = w;
	c->character = ch;
	c->layer = (ObjectLayer)layer;
	c->up[0] = up.GetX(); c->up[1] = up.GetY(); c->up[2] = up.GetZ();
	c->step_up = p[9];
	c->stick_down = p[10];
	w->chars->push_back(c);
	return c;
}

HL_PRIM void HL_NAME(char_destroy)( jolt_char *c ) {
	char_free(c);
}

#define CHECK_CHAR(c) if( (c)->character == nullptr ) { set_error("character was destroyed"); raise_error(); }

// char_set_steps(c, stepUp, stickDown): ExtendedUpdate walk-stairs height and stick-to-floor distance (0 disables).
HL_PRIM void HL_NAME(char_set_steps)( jolt_char *c, double stepUp, double stickDown ) {
	CHECK_CHAR(c);
	c->step_up = (float)stepUp;
	c->stick_down = (float)stickDown;
}

// char_update(c, dt, desired velocity xyz, jumpSpeed) -> ground state
// Applies gravity, keeps the ground velocity while grounded, adds the desired velocity
// (usually horizontal), jumps when grounded and jumpSpeed > 0, then runs ExtendedUpdate
// (stick to floor + walk stairs, see char_set_steps).
HL_PRIM int HL_NAME(char_update)( jolt_char *c, double dt, double vx, double vy, double vz, double jumpSpeed ) {
	CHECK_CHAR(c);
	jolt_world *w = c->world;
	CharacterVirtual *ch = c->character;
	Vec3 up(c->up[0], c->up[1], c->up[2]);
	Vec3 gravity = w->system->GetGravity();
	Vec3 vertical = up * ch->GetLinearVelocity().Dot(up);
	Vec3 groundV = ch->GetGroundVelocity();
	bool grounded = ch->GetGroundState() == CharacterBase::EGroundState::OnGround;
	bool towardsGround = (vertical - groundV).Dot(up) < 0.1f;
	Vec3 nv = (grounded && towardsGround) ? groundV : vertical;
	if( grounded && jumpSpeed > 0.0 ) nv += up * (float)jumpSpeed;
	nv += gravity * (float)dt;
	nv += Vec3((float)vx, (float)vy, (float)vz);
	ch->SetLinearVelocity(nv);

	CharacterVirtual::ExtendedUpdateSettings us;
	us.mStickToFloorStepDown = up * -c->stick_down;
	us.mWalkStairsStepUp = up * c->step_up;
	us.mWalkStairsMinStepForward = 0.05f;
	us.mWalkStairsStepForwardTest = 0.2f;
	ch->ExtendedUpdate((float)dt, gravity, us,
		w->system->GetDefaultBroadPhaseLayerFilter(c->layer),
		w->system->GetDefaultLayerFilter(c->layer),
		BodyFilter(), ShapeFilter(), *w->temp);
	return (int)ch->GetGroundState();
}

// out: Float32[8] = x,y,z, vx,vy,vz, groundState (int), isSupported (int)
HL_PRIM void HL_NAME(char_get)( jolt_char *c, vbyte *out ) {
	CHECK_CHAR(c);
	CharacterVirtual *ch = c->character;
	float *o = (float*)out;
	RVec3 p = ch->GetPosition();
	Vec3 v = ch->GetLinearVelocity();
	o[0] = (float)p.GetX(); o[1] = (float)p.GetY(); o[2] = (float)p.GetZ();
	o[3] = v.GetX(); o[4] = v.GetY(); o[5] = v.GetZ();
	((int*)o)[6] = (int)ch->GetGroundState();
	((int*)o)[7] = ch->IsSupported() ? 1 : 0;
}

// out: Float32[8] = ground normal xyz, ground velocity xyz, ground body id (int), colliding contacts (int)
HL_PRIM void HL_NAME(char_get_ground)( jolt_char *c, vbyte *out ) {
	CHECK_CHAR(c);
	CharacterVirtual *ch = c->character;
	float *o = (float*)out;
	Vec3 n = ch->GetGroundNormal();
	Vec3 v = ch->GetGroundVelocity();
	o[0] = n.GetX(); o[1] = n.GetY(); o[2] = n.GetZ();
	o[3] = v.GetX(); o[4] = v.GetY(); o[5] = v.GetZ();
	((int*)o)[6] = body_int(ch->GetGroundBodyID());
	int contacts = 0;
	for( const CharacterContact &cc : ch->GetActiveContacts() )
		if( cc.mHadCollision ) contacts++;
	((int*)o)[7] = contacts;
}

HL_PRIM void HL_NAME(char_set_position)( jolt_char *c, double x, double y, double z ) {
	CHECK_CHAR(c);
	c->character->SetPosition(RVec3((Real)x, (Real)y, (Real)z));
}

HL_PRIM void HL_NAME(char_set_velocity)( jolt_char *c, double x, double y, double z ) {
	CHECK_CHAR(c);
	c->character->SetLinearVelocity(Vec3((float)x, (float)y, (float)z));
}

// ---------------------------------------------------------------- primitives
#define _WORLD _ABSTRACT(jolt_world)
#define _SHAPE _ABSTRACT(jolt_shape)
#define _CHAR _ABSTRACT(jolt_char)

DEFINE_PRIM(_WORLD, world_create, _I32 _I32 _I32 _I32);
DEFINE_PRIM(_VOID, world_destroy, _WORLD);
DEFINE_PRIM(_BOOL, world_is_alive, _WORLD);
DEFINE_PRIM(_I32, world_step, _WORLD _F64 _I32);
DEFINE_PRIM(_VOID, world_set_gravity, _WORLD _F64 _F64 _F64);
DEFINE_PRIM(_VOID, world_get_gravity, _WORLD _BYTES);
DEFINE_PRIM(_VOID, world_set_layer_collision, _WORLD _I32 _I32 _BOOL);
DEFINE_PRIM(_BOOL, world_get_layer_collision, _WORLD _I32 _I32);
DEFINE_PRIM(_VOID, world_set_solver, _WORLD _I32 _I32 _BOOL);
DEFINE_PRIM(_VOID, world_optimize_broadphase, _WORLD);
DEFINE_PRIM(_I32, world_body_count, _WORLD);
DEFINE_PRIM(_I32, world_active_count, _WORLD);
DEFINE_PRIM(_I32, world_thread_count, _WORLD);
DEFINE_PRIM(_BOOL, world_raycast, _WORLD _F64 _F64 _F64 _F64 _F64 _F64 _I32 _I32 _BYTES);
DEFINE_PRIM(_VOID, world_read_transforms, _WORLD _BYTES _I32 _BYTES);
DEFINE_PRIM(_F64, mem_now, _NO_ARG);
DEFINE_PRIM(_F64, mem_peak, _NO_ARG);

DEFINE_PRIM(_SHAPE, shape_box, _F64 _F64 _F64 _F64 _F64);
DEFINE_PRIM(_SHAPE, shape_sphere, _F64 _F64);
DEFINE_PRIM(_SHAPE, shape_capsule, _F64 _F64 _F64 _I32);
DEFINE_PRIM(_SHAPE, shape_convex_hull, _BYTES _I32 _F64 _F64);
DEFINE_PRIM(_SHAPE, shape_mesh, _BYTES _I32 _BYTES _I32);
DEFINE_PRIM(_SHAPE, shape_offset, _SHAPE _BYTES);
DEFINE_PRIM(_VOID, shape_release, _SHAPE);
DEFINE_PRIM(_VOID, shape_get_bounds, _SHAPE _BYTES);
DEFINE_PRIM(_F64, shape_get_volume, _SHAPE);

DEFINE_PRIM(_I32, body_create, _WORLD _SHAPE _I32 _I32 _I32 _BYTES);
DEFINE_PRIM(_VOID, body_remove, _WORLD _I32);
DEFINE_PRIM(_BOOL, body_is_valid, _WORLD _I32);
DEFINE_PRIM(_VOID, body_get_transform, _WORLD _I32 _BYTES);
DEFINE_PRIM(_VOID, body_get_velocity, _WORLD _I32 _BYTES);
DEFINE_PRIM(_VOID, body_set_position, _WORLD _I32 _F64 _F64 _F64 _BOOL);
DEFINE_PRIM(_VOID, body_set_rotation, _WORLD _I32 _F64 _F64 _F64 _F64 _BOOL);
DEFINE_PRIM(_VOID, body_set_transform, _WORLD _I32 _BYTES _BOOL);
DEFINE_PRIM(_VOID, body_set_linear_velocity, _WORLD _I32 _F64 _F64 _F64);
DEFINE_PRIM(_VOID, body_set_angular_velocity, _WORLD _I32 _F64 _F64 _F64);
DEFINE_PRIM(_VOID, body_add_impulse, _WORLD _I32 _F64 _F64 _F64);
DEFINE_PRIM(_VOID, body_add_force, _WORLD _I32 _F64 _F64 _F64);
DEFINE_PRIM(_VOID, body_move_kinematic, _WORLD _I32 _BYTES _F64);
DEFINE_PRIM(_VOID, body_activate, _WORLD _I32);
DEFINE_PRIM(_VOID, body_deactivate, _WORLD _I32);
DEFINE_PRIM(_BOOL, body_is_active, _WORLD _I32);
DEFINE_PRIM(_VOID, body_set_friction, _WORLD _I32 _F64);
DEFINE_PRIM(_VOID, body_set_restitution, _WORLD _I32 _F64);
DEFINE_PRIM(_VOID, body_set_gravity_factor, _WORLD _I32 _F64);

DEFINE_PRIM(_CHAR, char_create, _WORLD _I32 _BYTES);
DEFINE_PRIM(_VOID, char_set_steps, _CHAR _F64 _F64);
DEFINE_PRIM(_VOID, char_destroy, _CHAR);
DEFINE_PRIM(_I32, char_update, _CHAR _F64 _F64 _F64 _F64 _F64);
DEFINE_PRIM(_VOID, char_get, _CHAR _BYTES);
DEFINE_PRIM(_VOID, char_get_ground, _CHAR _BYTES);
DEFINE_PRIM(_VOID, char_set_position, _CHAR _F64 _F64 _F64);
DEFINE_PRIM(_VOID, char_set_velocity, _CHAR _F64 _F64 _F64);
