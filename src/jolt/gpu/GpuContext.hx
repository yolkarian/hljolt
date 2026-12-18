package jolt.gpu;

import jolt.Native;

/**
	Jolt's GPU compute system (Vulkan). GPU simulations (`Hair`) record their work on it; `execute`
	submits that work without waiting, so the results can be rendered by the same GPU in the same frame.

	Create it on the renderer's device (`createShared`, or `jolt.heaps.GpuInterop.createContext` with
	Heaps' Vulkan driver) to render Jolt's output buffers without copies. `createStandalone` makes a
	private Vulkan device (tests, or renderers that do not use Vulkan); its buffers can then only be read
	back to the CPU.

	Per frame, on the rendering thread: `world.step(dt)`, `hair.update(dt)` for every hair, `execute()`,
	then render. Call `dispose()` when done: GPU resources are not freed by the garbage collector (the
	context keeps its hairs until they are destroyed).
	Needs `jolt.hdll` built with `-DHLJOLT_GPU=ON` (see `supported`).
**/
class GpuContext {
	/** Native handle; native calls throw once the context is disposed. **/
	public var handle(default, null):GpuHandle;

	var hairs:Array<Hair> = [];

	/** True when `jolt.hdll` was built with GPU support. **/
	public static var supported(get, never):Bool;

	static inline function get_supported():Bool {
		return Native.gpuSupported();
	}

	function new(h:GpuHandle) {
		handle = h;
	}

	/**
		Compute system on an existing Vulkan device. Jolt submits to queue 0 of `queueFamily`, which must
		be the renderer's queue, and needs the `scalarBlockLayout` device feature (Vulkan 1.2).
		@param instance The renderer's `VkInstance`.
		@param physicalDevice The renderer's `VkPhysicalDevice`.
		@param getInstanceProcAddr The Vulkan loader's `vkGetInstanceProcAddr`.
		@param getDeviceProcAddr The Vulkan loader's `vkGetDeviceProcAddr`.
		@param device The renderer's `VkDevice`.
		@param queueFamily Queue family index whose queue 0 Jolt submits to.
		@return The new compute context.
		@throws String when `jolt.hdll` was built without GPU support, a Vulkan handle is null, `queueFamily` is negative, or the Vulkan compute system or its queue cannot be initialized.
	**/
	public static function createShared(instance:VkInstance, physicalDevice:VkPhysicalDevice, getInstanceProcAddr:VkProc, getDeviceProcAddr:VkProc, device:VkDevice,
			queueFamily:Int):GpuContext {
		return new GpuContext(Native.gpuCreateShared(instance, physicalDevice, getInstanceProcAddr, getDeviceProcAddr, device, queueFamily));
	}

	/**
		Compute system with its own Vulkan instance and device.
		@return The new compute context.
		@throws String when `jolt.hdll` was built without GPU support or the Vulkan compute system cannot be initialized.
	**/
	public static function createStandalone():GpuContext {
		return new GpuContext(Native.gpuCreateStandalone());
	}

	/**
		Submits the work recorded since the last call (e.g. `Hair.update`) without waiting for it. Results
		are ready for commands the renderer submits afterwards to the same queue.
		@throws String when the context was disposed or `jolt.hdll` was built without GPU support.
	**/
	public inline function execute():Void {
		Native.gpuExecute(handle);
	}

	/**
		Blocks until the submitted work finished on the GPU.
		@throws String when the context was disposed or `jolt.hdll` was built without GPU support.
	**/
	public inline function wait():Void {
		Native.gpuWait(handle);
	}

	/**
		Waits for the GPU and frees the context and all its hairs (their buffers are released). Call it
		outside of rendering: a draw that Heaps recorded but not yet submitted must not read freed buffers.
	**/
	public function dispose():Void {
		var list = hairs;
		hairs = [];
		for (h in list)
			h.released();
		Native.gpuDispose(handle);
	}
}
