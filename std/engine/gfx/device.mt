## SDL_GPU device, swapchain claim, per-frame command buffer/swapchain state,
## clear pass, triple-buffered transfer ring, copy-pass helpers, and Tier-C raw
## pointer escape hatches.
##
## Frame lifecycle:
##   begin_frame() acquires a command buffer and the swapchain texture (a
##   minimized/zero-size window yields no swapchain and cancels the buffer).
##   clear(color) records a clear render pass and end_frame() submits it.
##
## Static uploads can run outside a frame: upload helpers acquire and submit a
## standalone command buffer through `begin_upload()`/`end_upload()`.

import std.engine.types as types
import std.engine.window as window_mod
import std.mem.heap as heap
import std.sdl3 as sdl

public const SHADER_FORMAT_SPIRV: uint = 1u << 1
public const SHADER_FORMAT_DXBC: uint = 1u << 2
public const SHADER_FORMAT_DXIL: uint = 1u << 3
public const SHADER_FORMAT_MSL: uint = 1u << 4
public const SHADER_FORMAT_METALLIB: uint = 1u << 5
public const REQUESTED_SHADER_FORMATS: uint = (
    SHADER_FORMAT_SPIRV
    | SHADER_FORMAT_DXIL
    | SHADER_FORMAT_MSL
)

public const TRANSFER_RING_FRAMES: ptr_uint = 3
public const TRANSFER_ALIGNMENT: uint = 512
public const DEFAULT_TRANSFER_BUFFER_BYTES: uint = 4194304

public struct TransferSlice:
    offset: uint
    size: uint

public struct GpuDevice:
    inner: ptr[sdl.GPUDevice]?
    window_handle: sdl.Window?
    swapchain_format: sdl.GPUTextureFormat
    swapchain_texture: ptr[sdl.GPUTexture]?
    swapchain_width: uint
    swapchain_height: uint
    command_buffer: ptr[sdl.GPUCommandBuffer]?
    standalone_command_buffer: ptr[sdl.GPUCommandBuffer]?
    transfer_buffers: array[ptr[sdl.GPUTransferBuffer]?, 3]
    transfer_capacity: uint
    transfer_slot: ptr_uint
    next_transfer_slot: ptr_uint
    transfer_offset: uint
    debug_mode: bool
    frame_active: bool


function create_upload_transfer_buffer(
    device: ptr[sdl.GPUDevice],
    size: uint,
) -> ptr[sdl.GPUTransferBuffer]:
    var info = zero[sdl.GPUTransferBufferCreateInfo]
    info.usage = sdl.GPUTransferBufferUsage.SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD
    info.size = size
    info.props = 0
    let buffer = sdl.create_gpu_transfer_buffer(device, const_ptr_of(info)) else:
        fatal(f"gpu transfer buffer creation failed: #{sdl.get_error()}")
    return buffer


function align_transfer_offset(offset: uint) -> uint:
    let remainder = offset % TRANSFER_ALIGNMENT
    if remainder == 0u:
        return offset
    return offset + (TRANSFER_ALIGNMENT - remainder)


function submit_if_present(cmdbuf: ptr[sdl.GPUCommandBuffer]?) -> void:
    let resolved = cmdbuf else:
        return
    let _ = sdl.submit_gpu_command_buffer(resolved)


function release_transfer_if_present(
    device: ptr[sdl.GPUDevice],
    buffer: ptr[sdl.GPUTransferBuffer]?,
) -> void:
    let resolved = buffer else:
        return
    sdl.release_gpu_transfer_buffer(device, resolved)


function release_window_if_present(
    device: ptr[sdl.GPUDevice],
    window_handle: sdl.Window?,
) -> void:
    let resolved = window_handle else:
        return
    sdl.release_window_from_gpu_device(device, resolved)


extending GpuDevice:
    public static function closed() -> GpuDevice:
        return zero[GpuDevice]

    public static function create(
        window: ref[window_mod.Window],
        transfer_buffer_bytes: uint = 4194304,
        debug_mode: bool = false,
    ) -> GpuDevice:
        let window_handle = window.inner else:
            fatal(c"gpu device creation requires an open window")
        if transfer_buffer_bytes == 0u:
            fatal(c"gpu transfer buffer size must be greater than zero")

        let device = sdl.create_gpu_device(REQUESTED_SHADER_FORMATS, debug_mode, null) else:
            fatal(f"gpu device creation failed: #{sdl.get_error()}")
        if not sdl.claim_window_for_gpu_device(device, window_handle):
            sdl.destroy_gpu_device(device)
            fatal(f"gpu device could not claim window: #{sdl.get_error()}")

        var result = zero[GpuDevice]
        result.inner = device
        result.window_handle = window_handle
        result.swapchain_format = sdl.get_gpu_swapchain_texture_format(device, window_handle)
        result.transfer_capacity = transfer_buffer_bytes
        result.debug_mode = debug_mode
        var index: ptr_uint = 0
        while index < TRANSFER_RING_FRAMES:
            let buffer = create_upload_transfer_buffer(device, transfer_buffer_bytes)
            result.transfer_buffers[index] = buffer
            index += 1
        return result

    public function is_open() -> bool:
        return this.inner != null

    public function is_debug() -> bool:
        return this.debug_mode

    public function raw_device() -> ptr[sdl.GPUDevice]?:
        return this.inner

    public function raw_command_buffer() -> ptr[sdl.GPUCommandBuffer]?:
        return this.command_buffer

    public function raw_swapchain_texture() -> ptr[sdl.GPUTexture]?:
        return this.swapchain_texture

    public function swapchain_texture_format() -> sdl.GPUTextureFormat:
        return this.swapchain_format

    public function has_swapchain() -> bool:
        return (
            this.frame_active
            and this.swapchain_texture != null
            and this.swapchain_width > 0u
            and this.swapchain_height > 0u
        )

    public function swapchain_size() -> (uint, uint):
        if not this.has_swapchain():
            return (0u, 0u)
        return (this.swapchain_width, this.swapchain_height)

    editable function advance_transfer_slot() -> void:
        this.transfer_slot = this.next_transfer_slot
        this.next_transfer_slot = (this.next_transfer_slot + 1) % TRANSFER_RING_FRAMES
        this.transfer_offset = 0

    public editable function cancel_frame() -> void:
        let cmdbuf = this.command_buffer else:
            this.swapchain_texture = null
            this.swapchain_width = 0u
            this.swapchain_height = 0u
            this.frame_active = false
            return
        let _ = sdl.cancel_gpu_command_buffer(cmdbuf)
        this.command_buffer = null
        this.swapchain_texture = null
        this.swapchain_width = 0u
        this.swapchain_height = 0u
        this.frame_active = false

    public editable function begin_frame() -> bool:
        if not this.is_open():
            return false
        if this.frame_active:
            fatal(c"gpu.begin_frame called while a frame is already active")
        let device = this.inner else:
            return false
        let window_handle = this.window_handle else:
            return false

        this.advance_transfer_slot()
        this.frame_active = true
        this.command_buffer = null
        this.swapchain_texture = null
        this.swapchain_width = 0u
        this.swapchain_height = 0u

        let cmdbuf = sdl.acquire_gpu_command_buffer(device) else:
            this.frame_active = false
            fatal(f"gpu.begin_frame could not acquire command buffer: #{sdl.get_error()}")
        this.command_buffer = cmdbuf

        var raw_texture: ptr[sdl.GPUTexture] = zero[ptr[sdl.GPUTexture]]
        var width: uint = 0u
        var height: uint = 0u
        if not sdl.wait_and_acquire_gpu_swapchain_texture(
            cmdbuf,
            window_handle,
            ptr_of(raw_texture),
            ptr_of(width),
            ptr_of(height),
        ):
            this.cancel_frame()
            fatal(f"gpu.begin_frame could not acquire swapchain texture: #{sdl.get_error()}")

        var texture_option: ptr[sdl.GPUTexture]?= null
        texture_option = raw_texture
        if texture_option == null:
            this.cancel_frame()
            return false

        this.swapchain_texture = texture_option
        this.swapchain_width = width
        this.swapchain_height = height
        return this.has_swapchain()

    public editable function end_frame() -> void:
        if not this.frame_active:
            return
        let cmdbuf = this.command_buffer else:
            this.swapchain_texture = null
            this.swapchain_width = 0u
            this.swapchain_height = 0u
            this.frame_active = false
            return
        if not sdl.submit_gpu_command_buffer(cmdbuf):
            fatal(f"gpu.end_frame could not submit command buffer: #{sdl.get_error()}")
        this.command_buffer = null
        this.swapchain_texture = null
        this.swapchain_width = 0u
        this.swapchain_height = 0u
        this.frame_active = false

    public editable function clear(color: types.ColorF) -> void:
        if not this.has_swapchain():
            return
        let cmdbuf = this.command_buffer else:
            return
        let texture = this.swapchain_texture else:
            return
        var target = zero[sdl.GPUColorTargetInfo]
        target.texture = texture
        target.clear_color = sdl.FColor(r = color.r, g = color.g, b = color.b, a = color.a)
        target.load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_CLEAR
        target.store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_STORE
        let rp = sdl.begin_gpu_render_pass(cmdbuf, const_ptr_of(target), 1u, null)
        sdl.end_gpu_render_pass(rp)

    public function current_transfer_buffer() -> ptr[sdl.GPUTransferBuffer]?:
        if this.transfer_slot >= TRANSFER_RING_FRAMES:
            return null
        return this.transfer_buffers[this.transfer_slot]

    public editable function write_transfer(bytes: const_span[ubyte]) -> Option[TransferSlice]:
        if not this.is_open():
            return Option[TransferSlice].none
        if bytes.len == 0:
            return Option[TransferSlice].some(value = TransferSlice(offset = this.transfer_offset, size = 0u))

        let aligned = align_transfer_offset(this.transfer_offset)
        if aligned > this.transfer_capacity:
            return Option[TransferSlice].none
        let remaining = ptr_uint<-this.transfer_capacity - ptr_uint<-aligned
        if bytes.len > remaining:
            return Option[TransferSlice].none

        let device = this.inner else:
            return Option[TransferSlice].none
        let buffer = this.transfer_buffers[this.transfer_slot] else:
            return Option[TransferSlice].none
        let mapped = sdl.map_gpu_transfer_buffer(device, buffer, true) else:
            return Option[TransferSlice].none
        unsafe:
            let base: ptr[ubyte] = ptr[ubyte]<-mapped
            let offset_bytes: ptr_uint = ptr_uint<-aligned
            let destination = base + offset_bytes
            heap.copy_bytes(destination, bytes.data, bytes.len)
        sdl.unmap_gpu_transfer_buffer(device, buffer)

        let size = uint<-bytes.len
        this.transfer_offset = aligned + size
        return Option[TransferSlice].some(value = TransferSlice(offset = aligned, size = size))

    public editable function begin_upload() -> bool:
        if this.command_buffer != null:
            return true
        if this.standalone_command_buffer != null:
            return true
        let device = this.inner else:
            return false
        let cmdbuf = sdl.acquire_gpu_command_buffer(device) else:
            return false
        this.standalone_command_buffer = cmdbuf
        return true

    public function copy_command_buffer() -> ptr[sdl.GPUCommandBuffer]?:
        if this.command_buffer != null:
            return this.command_buffer
        return this.standalone_command_buffer

    public editable function begin_copy_pass() -> ptr[sdl.GPUCopyPass]?:
        let cmdbuf = this.copy_command_buffer() else:
            return null
        return sdl.begin_gpu_copy_pass(cmdbuf)

    public function end_copy_pass(copy_handle: ptr[sdl.GPUCopyPass]) -> void:
        sdl.end_gpu_copy_pass(copy_handle)

    public editable function end_upload() -> bool:
        let cmdbuf = this.standalone_command_buffer else:
            return true
        let submitted = sdl.submit_gpu_command_buffer(cmdbuf)
        this.standalone_command_buffer = null
        if submitted:
            this.advance_transfer_slot()
        return submitted

    public editable function destroy() -> void:
        if not this.is_open():
            return
        let device = this.inner else:
            return

        submit_if_present(this.standalone_command_buffer)
        this.standalone_command_buffer = null
        submit_if_present(this.command_buffer)
        this.command_buffer = null
        this.frame_active = false
        this.swapchain_texture = null
        this.swapchain_width = 0u
        this.swapchain_height = 0u

        let _ = sdl.wait_for_gpu_idle(device)

        var index: ptr_uint = 0
        while index < TRANSFER_RING_FRAMES:
            release_transfer_if_present(device, this.transfer_buffers[index])
            this.transfer_buffers[index] = null
            index += 1

        release_window_if_present(device, this.window_handle)
        this.window_handle = null

        sdl.destroy_gpu_device(device)
        this.inner = null
        this.debug_mode = false
        this.transfer_capacity = 0u
        this.transfer_offset = 0u
