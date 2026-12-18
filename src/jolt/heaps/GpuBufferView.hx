package jolt.heaps;

#if (heaps && hlvk)
import h3d.impl.VulkanDriver;
import jolt.gpu.GpuBuffer;

/**
	An `h3d.Buffer` that is a Jolt `GpuBuffer` itself (see `GpuInterop.wrap`). It references its source,
	so the owner of the memory stays reachable while the wrapper is, and it disposes itself when the
	source is released (`Hair.destroy`, `GpuContext.dispose`): Heaps then skips it as a vertex buffer and
	`GpuInterop.markWritten` throws. Disposing it never frees Jolt's memory.
**/
class GpuBufferView extends h3d.Buffer implements GpuBufferUser {
	/** The Jolt buffer this view wraps; null once released or disposed. **/
	public var source(default, null):GpuBuffer;

	/**
		Wraps `source` as an `h3d.Buffer` of the given format without copying.
		@param source Jolt buffer to wrap.
		@param format Heaps buffer format; its stride in bytes must divide the buffer size.
		@throws String when `format.strideBytes` does not divide the buffer size or `source` was already released.
	**/
	public function new(source:GpuBuffer, format:hxd.BufferFormat) {
		var bytes = source.count * source.stride;
		if (bytes % format.strideBytes != 0)
			throw 'jolt: format stride ${format.strideBytes} does not divide the buffer size $bytes';
		super(Std.int(bytes / format.strideBytes), format, [NoAlloc]);
		source.addUser(this); // throws when already released
		this.source = source;
		var d = new BufferData();
		d.handle = source.handle;
		d.size = bytes;
		d.is32 = format.strideBytes == 4;
		vbuf = d;
	}

	/** Detaches from the source and disposes the Heaps buffer (the `GpuBufferUser` callback). **/
	public function onGpuBufferReleased():Void {
		source = null;
		super.dispose();
	}

	/** Unregisters from the source and disposes the Heaps buffer; Jolt's memory is not freed. **/
	override function dispose():Void {
		if (source != null) {
			source.removeUser(this);
			source = null;
		}
		super.dispose();
	}
}
#end
