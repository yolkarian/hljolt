package jolt.heaps;

#if (heaps && hlvk)
import h3d.impl.VulkanDriver;
import jolt.gpu.GpuBuffer;
import jolt.gpu.GpuContext;

/**
	Glue between Jolt's GPU compute and Heaps' Vulkan driver (`-lib hlvk -D hlvk`): Jolt runs on Heaps'
	device and queue, and Heaps draws Jolt's output buffers in place.

	Frame order, on the main thread:
	```haxe
	world.step(dt);
	hair.update(dt);                       // records GPU work
	gpu.execute();                         // submits it, no CPU wait
	GpuInterop.markWritten(positions);     // the next Heaps use waits for Jolt's writes on the GPU
	// ... Heaps renders the frame (same queue, submitted later)
	```
	Jolt submits a GPU barrier before it records the next frame's work, so it never overwrites a buffer
	that a previous Heaps frame still reads.
**/
class GpuInterop {
	/** Creates a Jolt compute context on the device and queue of the current Heaps engine. **/
	public static function createContext():GpuContext {
		var drv = Std.downcast(h3d.Engine.getCurrent().driver, VulkanDriver);
		if (drv == null)
			throw "jolt: GPU interop needs Heaps' Vulkan driver (-lib hlvk -D hlvk)";
		return GpuContext.createShared(vk.Vk.getInstance(), vk.Vk.getPhysicalDevice(), vk.Vk.getInstanceProcAddr(), vk.Vk.getDeviceProcAddr(),
			vk.Vk.getDevice(), @:privateAccess drv.queueFamily);
	}

	/**
		An `h3d.Buffer` that is `b` itself: no allocation, no copy. Usable as a vertex buffer (with a
		`format` of `b.stride` bytes per vertex) or as a `StorageBuffer` shader parameter (e.g. a Float
		format with `b.count * b.stride / 4` elements). It keeps `b`'s owner reachable and is disposed
		when `b` is released; stop drawing with it before that (Heaps keeps the last storage buffer bound
		to a shader slot, so a draw with a disposed one is not safe). Throws when `b` was already released.
	**/
	public static inline function wrap(b:GpuBuffer, format:hxd.BufferFormat):GpuBufferView {
		return new GpuBufferView(b, format);
	}

	/**
		Records that Jolt's compute shaders wrote `buf` (a `wrap`ped buffer) since Heaps last used it: the
		next Heaps read inserts the compute-write -> read barrier. Call after every `GpuContext.execute`.
		Throws when `buf`'s source was released.
	**/
	public static function markWritten(buf:GpuBufferView):Void {
		if (buf.source == null)
			throw "jolt: markWritten on a released GPU buffer (was its Hair destroyed?)";
		var d:BufferData = @:privateAccess buf.vbuf;
		d.state = UAV;
		d.stages = vk.Vk.PipelineStage.COMPUTE_SHADER;
		d.uavEpoch = 0x3FFFFFFF; // not covered by any Heaps UAV barrier: force a buffer barrier
	}
}
#end
