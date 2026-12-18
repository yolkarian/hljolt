package jolt;

#if !hl
#error "hljolt requires the HashLink target (-hl)"
#end

/** Opaque native world handle (`jolt_world` in `jolt.hdll`). **/
typedef WorldHandle = hl.Abstract<"jolt_world">;

/** Opaque native shape handle (`jolt_shape` in `jolt.hdll`). **/
typedef ShapeHandle = hl.Abstract<"jolt_shape">;

/** Opaque native CharacterVirtual handle (`jolt_char` in `jolt.hdll`). **/
typedef CharacterHandle = hl.Abstract<"jolt_char">;

/** Opaque native GPU compute context (`jolt_gpu` in `jolt.hdll`). **/
typedef GpuHandle = hl.Abstract<"jolt_gpu">;

/** Opaque native GPU hair (`jolt_hair` in `jolt.hdll`). **/
typedef HairHandle = hl.Abstract<"jolt_hair">;

/** Opaque `VkInstance`; the same HashLink type as hlvk's `vk.Vk.Instance`, so values pass between both libraries unchanged. **/
typedef VkInstance = hl.Abstract<"vk_instance">;

/** Opaque `VkPhysicalDevice`; the same HashLink type as hlvk's `vk.Vk.PhysicalDevice`. **/
typedef VkPhysicalDevice = hl.Abstract<"vk_physical_device">;
/** Opaque `VkDevice`; the same HashLink type as hlvk's `vk.Vk.Device`. **/
typedef VkDevice = hl.Abstract<"vk_device">;
/** Opaque Vulkan loader function pointer; the same HashLink type as hlvk's `vk.Vk.Proc`. **/
typedef VkProc = hl.Abstract<"vk_proc">;
/** Opaque raw `VkBuffer`; the same HashLink type as hlvk's `vk.Vk.NativeBuffer`. **/
typedef VkNativeBuffer = hl.Abstract<"vk_native_buffer">;

/**
	Raw bindings to `jolt.hdll`. Prefer the typed wrappers (`World`, `Shape`, `Body`, `Character`);
	these are public for bulk/low-level use. Vectors are passed as separate floats, results are
	written into caller-provided `hl.Bytes` buffers (Float32/Int32 slots, see each function).
	No native takes more than 6 float arguments (the x86-64 System V JIT of HashLink <= 1.16 passes
	only 6 floats in registers): larger parameter sets are Float32 blocks in an `hl.Bytes`.
**/
class Native {
	// ---------------------------------------------------------------- world
	@:hlNative("jolt", "world_create") public static function worldCreate(maxBodies:Int, threads:Int, numLayers:Int, tempBytes:Int):WorldHandle return null;
	@:hlNative("jolt", "world_destroy") public static function worldDestroy(w:WorldHandle):Void {}
	@:hlNative("jolt", "world_is_alive") public static function worldIsAlive(w:WorldHandle):Bool return false;
	@:hlNative("jolt", "world_step") public static function worldStep(w:WorldHandle, dt:Float, collisionSteps:Int):Int return 0;
	@:hlNative("jolt", "world_set_gravity") public static function worldSetGravity(w:WorldHandle, x:Float, y:Float, z:Float):Void {}
	/** out: Float32[3]. **/
	@:hlNative("jolt", "world_get_gravity") public static function worldGetGravity(w:WorldHandle, out:hl.Bytes):Void {}
	@:hlNative("jolt", "world_set_layer_collision") public static function worldSetLayerCollision(w:WorldHandle, a:Int, b:Int, enable:Bool):Void {}
	@:hlNative("jolt", "world_get_layer_collision") public static function worldGetLayerCollision(w:WorldHandle, a:Int, b:Int):Bool return false;
	@:hlNative("jolt", "world_set_solver") public static function worldSetSolver(w:WorldHandle, velocitySteps:Int, positionSteps:Int, allowSleeping:Bool):Void {}
	@:hlNative("jolt", "world_optimize_broadphase") public static function worldOptimizeBroadPhase(w:WorldHandle):Void {}
	@:hlNative("jolt", "world_body_count") public static function worldBodyCount(w:WorldHandle):Int return 0;
	@:hlNative("jolt", "world_active_count") public static function worldActiveCount(w:WorldHandle):Int return 0;
	@:hlNative("jolt", "world_thread_count") public static function worldThreadCount(w:WorldHandle):Int return 0;
	/** out: Float32[8] = fraction, px, py, pz, nx, ny, nz, bodyId (Int32). **/
	@:hlNative("jolt", "world_raycast") public static function worldRaycast(w:WorldHandle, ox:Float, oy:Float, oz:Float, dx:Float, dy:Float, dz:Float, layerMask:Int, ignoreBody:Int, out:hl.Bytes):Bool return false;
	/** ids: Int32[n]; out: Float32[7 * n] = x, y, z, qx, qy, qz, qw per body. **/
	@:hlNative("jolt", "world_read_transforms") public static function worldReadTransforms(w:WorldHandle, ids:hl.Bytes, n:Int, out:hl.Bytes):Void {}
	/** ids: Int32[n]; out: Float32[12 * n] = 3x4 matrix [R | t] row by row per body (hxsl `Mat3x4` packing). **/
	@:hlNative("jolt", "world_read_matrices") public static function worldReadMatrices(w:WorldHandle, ids:hl.Bytes, n:Int, out:hl.Bytes):Void {}
	/** out: 40 bytes per event (see `ContactEvent`); copies and removes up to `max` pending events, returns the count. **/
	@:hlNative("jolt", "world_read_contacts") public static function worldReadContacts(w:WorldHandle, out:hl.Bytes, max:Int):Int return 0;
	@:hlNative("jolt", "world_take_dropped_contacts") public static function worldTakeDroppedContacts(w:WorldHandle):Int return 0;
	@:hlNative("jolt", "mem_now") public static function memNow():Float return 0;
	@:hlNative("jolt", "mem_peak") public static function memPeak():Float return 0;

	// ---------------------------------------------------------------- shapes
	@:hlNative("jolt", "shape_box") public static function shapeBox(hx:Float, hy:Float, hz:Float, convexRadius:Float, density:Float):ShapeHandle return null;
	@:hlNative("jolt", "shape_sphere") public static function shapeSphere(radius:Float, density:Float):ShapeHandle return null;
	@:hlNative("jolt", "shape_capsule") public static function shapeCapsule(halfHeight:Float, radius:Float, density:Float, axis:Int):ShapeHandle return null;
	/** points: Float32 x, y, z per point. **/
	@:hlNative("jolt", "shape_convex_hull") public static function shapeConvexHull(points:hl.Bytes, n:Int, convexRadius:Float, density:Float):ShapeHandle return null;
	/** verts: Float32 x, y, z per vertex; idx: Int32 i0, i1, i2 per triangle. **/
	@:hlNative("jolt", "shape_mesh") public static function shapeMesh(verts:hl.Bytes, nverts:Int, idx:hl.Bytes, ntris:Int):ShapeHandle return null;
	/** transform: Float32[7] = x, y, z, qx, qy, qz, qw. **/
	@:hlNative("jolt", "shape_offset") public static function shapeOffset(inner:ShapeHandle, transform:hl.Bytes):ShapeHandle return null;
	/** transforms: Float32[7] per part = x, y, z, qx, qy, qz, qw. **/
	@:hlNative("jolt", "shape_compound") public static function shapeCompound(parts:hl.NativeArray<ShapeHandle>, transforms:hl.Bytes):ShapeHandle return null;
	@:hlNative("jolt", "shape_release") public static function shapeRelease(s:ShapeHandle):Void {}
	/** out: Float32[6] = min xyz, max xyz. **/
	@:hlNative("jolt", "shape_get_bounds") public static function shapeGetBounds(s:ShapeHandle, out:hl.Bytes):Void {}
	/** out: Float32[3] = center of mass in shape space. **/
	@:hlNative("jolt", "shape_get_center_of_mass") public static function shapeGetCenterOfMass(s:ShapeHandle, out:hl.Bytes):Void {}
	@:hlNative("jolt", "shape_get_volume") public static function shapeGetVolume(s:ShapeHandle):Float return 0;

	// ---------------------------------------------------------------- bodies
	/**
		flags: 1 sensor, 2 no sleeping, 4 don't activate, 8 CCD, 16 report contacts; params: Float32[13] = x, y, z, qx, qy, qz, qw,
		friction, restitution, mass (<= 0: from density), linearDamping, angularDamping, gravityFactor.
	**/
	@:hlNative("jolt", "body_create") public static function bodyCreate(w:WorldHandle, shape:ShapeHandle, motion:Int, layer:Int, flags:Int, params:hl.Bytes):Int return 0;
	@:hlNative("jolt", "body_remove") public static function bodyRemove(w:WorldHandle, id:Int):Void {}
	@:hlNative("jolt", "body_is_valid") public static function bodyIsValid(w:WorldHandle, id:Int):Bool return false;
	/** out: Float32[7] = x, y, z, qx, qy, qz, qw. **/
	@:hlNative("jolt", "body_get_transform") public static function bodyGetTransform(w:WorldHandle, id:Int, out:hl.Bytes):Void {}
	/** out: Float32[6] = linear xyz, angular xyz. **/
	@:hlNative("jolt", "body_get_velocity") public static function bodyGetVelocity(w:WorldHandle, id:Int, out:hl.Bytes):Void {}
	@:hlNative("jolt", "body_set_position") public static function bodySetPosition(w:WorldHandle, id:Int, x:Float, y:Float, z:Float, activate:Bool):Void {}
	@:hlNative("jolt", "body_set_rotation") public static function bodySetRotation(w:WorldHandle, id:Int, qx:Float, qy:Float, qz:Float, qw:Float, activate:Bool):Void {}
	/** transform: Float32[7] = x, y, z, qx, qy, qz, qw. **/
	@:hlNative("jolt", "body_set_transform") public static function bodySetTransform(w:WorldHandle, id:Int, transform:hl.Bytes, activate:Bool):Void {}
	@:hlNative("jolt", "body_set_linear_velocity") public static function bodySetLinearVelocity(w:WorldHandle, id:Int, x:Float, y:Float, z:Float):Void {}
	@:hlNative("jolt", "body_set_angular_velocity") public static function bodySetAngularVelocity(w:WorldHandle, id:Int, x:Float, y:Float, z:Float):Void {}
	@:hlNative("jolt", "body_add_impulse") public static function bodyAddImpulse(w:WorldHandle, id:Int, x:Float, y:Float, z:Float):Void {}
	@:hlNative("jolt", "body_add_force") public static function bodyAddForce(w:WorldHandle, id:Int, x:Float, y:Float, z:Float):Void {}
	/** transform: Float32[7] = x, y, z, qx, qy, qz, qw. **/
	@:hlNative("jolt", "body_move_kinematic") public static function bodyMoveKinematic(w:WorldHandle, id:Int, transform:hl.Bytes, dt:Float):Void {}
	@:hlNative("jolt", "body_activate") public static function bodyActivate(w:WorldHandle, id:Int):Void {}
	@:hlNative("jolt", "body_deactivate") public static function bodyDeactivate(w:WorldHandle, id:Int):Void {}
	@:hlNative("jolt", "body_is_active") public static function bodyIsActive(w:WorldHandle, id:Int):Bool return false;
	@:hlNative("jolt", "body_set_friction") public static function bodySetFriction(w:WorldHandle, id:Int, v:Float):Void {}
	@:hlNative("jolt", "body_set_restitution") public static function bodySetRestitution(w:WorldHandle, id:Int, v:Float):Void {}
	@:hlNative("jolt", "body_set_gravity_factor") public static function bodySetGravityFactor(w:WorldHandle, id:Int, v:Float):Void {}
	@:hlNative("jolt", "body_get_motion_type") public static function bodyGetMotionType(w:WorldHandle, id:Int):Int return 0;
	@:hlNative("jolt", "body_set_motion_type") public static function bodySetMotionType(w:WorldHandle, id:Int, motion:Int, activate:Bool):Void {}
	@:hlNative("jolt", "body_set_report_contacts") public static function bodySetReportContacts(w:WorldHandle, id:Int, report:Bool):Void {}

	// ---------------------------------------------------------------- character
	/**
		innerBodyLayer: layer of the kinematic inner body (< 0: none);
		params: Float32[11] = x, y, z, radius, height, maxSlopeDeg, maxStrength, padding, predictiveContactDistance, stepUp, stickDown.
	**/
	@:hlNative("jolt", "char_create") public static function charCreate(w:WorldHandle, layer:Int, innerBodyLayer:Int, params:hl.Bytes):CharacterHandle return null;
	/** Body id of the inner body, -1 if none. **/
	@:hlNative("jolt", "char_get_inner_body") public static function charGetInnerBody(c:CharacterHandle):Int return 0;
	@:hlNative("jolt", "char_set_steps") public static function charSetSteps(c:CharacterHandle, stepUp:Float, stickDown:Float):Void {}
	@:hlNative("jolt", "char_destroy") public static function charDestroy(c:CharacterHandle):Void {}
	@:hlNative("jolt", "char_update") public static function charUpdate(c:CharacterHandle, dt:Float, vx:Float, vy:Float, vz:Float, jumpSpeed:Float):Int return 0;
	/** out: Float32[8] = x, y, z, vx, vy, vz, groundState (Int32), supported (Int32). **/
	@:hlNative("jolt", "char_get") public static function charGet(c:CharacterHandle, out:hl.Bytes):Void {}
	/** out: Float32[8] = normal xyz, ground velocity xyz, ground body id (Int32), colliding contacts (Int32). **/
	@:hlNative("jolt", "char_get_ground") public static function charGetGround(c:CharacterHandle, out:hl.Bytes):Void {}
	@:hlNative("jolt", "char_set_position") public static function charSetPosition(c:CharacterHandle, x:Float, y:Float, z:Float):Void {}
	@:hlNative("jolt", "char_set_velocity") public static function charSetVelocity(c:CharacterHandle, x:Float, y:Float, z:Float):Void {}

	// ---------------------------------------------------------------- GPU (jolt.hdll built with HLJOLT_GPU=ON, otherwise these throw)
	@:hlNative("jolt", "gpu_supported") public static function gpuSupported():Bool return false;
	@:hlNative("jolt", "gpu_create_shared") public static function gpuCreateShared(instance:VkInstance, physicalDevice:VkPhysicalDevice, getInstanceProcAddr:VkProc,
		getDeviceProcAddr:VkProc, device:VkDevice, queueFamily:Int):GpuHandle return null;
	@:hlNative("jolt", "gpu_create_standalone") public static function gpuCreateStandalone():GpuHandle return null;
	@:hlNative("jolt", "gpu_dispose") public static function gpuDispose(g:GpuHandle):Void {}
	@:hlNative("jolt", "gpu_execute") public static function gpuExecute(g:GpuHandle):Void {}
	@:hlNative("jolt", "gpu_wait") public static function gpuWait(g:GpuHandle):Void {}

	/**
		vertices: Float32 xyz per vertex; counts: Int32 vertices per strand; params: Float32[18] = x, y, z, qx, qy, qz, qw,
		simulatedFraction, radius, linearDamping, angularDamping, friction, bendCompliance, stretchCompliance, gravityFactor,
		globalPose, collision (0/1), iterationsPerSecond (0 = default).
	**/
	@:hlNative("jolt", "hair_create") public static function hairCreate(g:GpuHandle, w:WorldHandle, layer:Int, vertices:hl.Bytes, nverts:Int, counts:hl.Bytes,
		nstrands:Int, params:hl.Bytes):HairHandle return null;
	@:hlNative("jolt", "hair_destroy") public static function hairDestroy(h:HairHandle):Void {}
	/** transform: Float32[7] = x, y, z, qx, qy, qz, qw. **/
	@:hlNative("jolt", "hair_set_transform") public static function hairSetTransform(h:HairHandle, transform:hl.Bytes):Void {}
	@:hlNative("jolt", "hair_teleport") public static function hairTeleport(h:HairHandle):Void {}
	@:hlNative("jolt", "hair_update") public static function hairUpdate(h:HairHandle, dt:Float):Void {}
	@:hlNative("jolt", "hair_render_vertex_count") public static function hairRenderVertexCount(h:HairHandle):Int return 0;
	@:hlNative("jolt", "hair_render_buffer") public static function hairRenderBuffer(h:HairHandle):VkNativeBuffer return null;
	/** out: Float32 xyz per render vertex. **/
	@:hlNative("jolt", "hair_read_render_positions") public static function hairReadRenderPositions(h:HairHandle, out:hl.Bytes):Void {}
}
