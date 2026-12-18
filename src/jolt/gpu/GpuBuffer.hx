package jolt.gpu;

import jolt.Native;

/**
	A buffer that a GPU simulation writes and the renderer reads in place: a raw `VkBuffer` with storage,
	vertex and index buffer usage, owned by Jolt. Holding it keeps its owner (and so the memory) from
	being garbage collected; the memory is released when the owner is destroyed (`Hair.destroy`,
	`GpuContext.dispose`), after which `alive` is false and every registered `GpuBufferUser` is told.
	`jolt.heaps.GpuInterop.wrap` turns it into an `h3d.Buffer` without copying it.
**/
class GpuBuffer {
	/** The `VkBuffer`; null once released. **/
	public var handle(default, null):VkNativeBuffer;

	/** Number of elements. **/
	public var count(default, null):Int;

	/** Bytes per element. **/
	public var stride(default, null):Int;

	/** The simulation object that owns the memory. **/
	public var owner(default, null):Hair;

	/** False once the owner was destroyed: the handle must not be used anymore. **/
	public var alive(get, never):Bool;

	var users:Array<GpuBufferUser> = [];

	@:allow(jolt.gpu)
	function new(owner:Hair, handle:VkNativeBuffer, count:Int, stride:Int) {
		this.owner = owner;
		this.handle = handle;
		this.count = count;
		this.stride = stride;
	}

	inline function get_alive():Bool {
		return handle != null;
	}

	/**
		Registers a renderer-side view of this buffer, told when the buffer is released. Throws once released.
		@param u View to notify with `onGpuBufferReleased` when the buffer is released.
		@throws String when the buffer was already released (its owner was destroyed).
	**/
	public function addUser(u:GpuBufferUser):Void {
		if (handle == null)
			throw "jolt: the GPU buffer was released (its owner was destroyed)";
		users.push(u);
	}

	/**
		Unregisters a view, so it is no longer told when the buffer is released.
		@param u View previously registered with `addUser`.
	**/
	public function removeUser(u:GpuBufferUser):Void {
		users.remove(u);
	}

	@:allow(jolt.gpu)
	function release():Void {
		if (handle == null)
			return;
		handle = null;
		var list = users;
		users = [];
		for (u in list)
			u.onGpuBufferReleased();
	}
}

/** A renderer-side view of a `GpuBuffer` (e.g. `jolt.heaps.GpuInterop.wrap`'s buffers). **/
interface GpuBufferUser {
	/** The buffer's memory is about to be freed: stop using it (the view disposes itself). **/
	function onGpuBufferReleased():Void;
}
