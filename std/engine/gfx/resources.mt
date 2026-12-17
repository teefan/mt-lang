## GPU resource handles and slot maps: textures, buffers, and samplers, plus
## the built-in white/checker textures and default nearest/linear samplers.

import std.engine.gfx.device as device_mod
import std.engine.handle as handle_mod
import std.sdl3 as sdl

public const TEXTURE_USAGE_SAMPLER: uint = 1u << 0
public const TEXTURE_USAGE_COLOR_TARGET: uint = 1u << 1
public const TEXTURE_USAGE_DEPTH_STENCIL_TARGET: uint = 1u << 2
public const TEXTURE_USAGE_GRAPHICS_STORAGE_READ: uint = 1u << 3
public const TEXTURE_USAGE_COMPUTE_STORAGE_READ: uint = 1u << 4
public const TEXTURE_USAGE_COMPUTE_STORAGE_WRITE: uint = 1u << 5
public const TEXTURE_USAGE_COMPUTE_STORAGE_SIMULTANEOUS_READ_WRITE: uint = 1u << 6

public const BUFFER_USAGE_VERTEX: uint = 1u << 0
public const BUFFER_USAGE_INDEX: uint = 1u << 1
public const BUFFER_USAGE_INDIRECT: uint = 1u << 2
public const BUFFER_USAGE_GRAPHICS_STORAGE_READ: uint = 1u << 3
public const BUFFER_USAGE_COMPUTE_STORAGE_READ: uint = 1u << 4
public const BUFFER_USAGE_COMPUTE_STORAGE_WRITE: uint = 1u << 5

public const TEXTURE_TAG: ubyte = 1ub
public const BUFFER_TAG: ubyte = 2ub
public const SAMPLER_TAG: ubyte = 3ub
public const RENDER_TARGET_TAG: ubyte = 4ub

public const TEXTURE_FORMAT_RGBA8: int = 4
public const TEXTURE_FORMAT_RGBA16F: int = 29
public const TEXTURE_FORMAT_DEPTH32F: int = 60

public const TEX_WHITE: handle_mod.Handle[Texture] = handle_mod.Handle[Texture](
    raw = 0x0100000100000000
)
public const TEX_CHECKER: handle_mod.Handle[Texture] = handle_mod.Handle[Texture](
    raw = 0x0100000100000001
)
public const SAMPLER_NEAREST: handle_mod.Handle[Sampler] = handle_mod.Handle[Sampler](
    raw = 0x0300000100000000
)
public const SAMPLER_LINEAR: handle_mod.Handle[Sampler] = handle_mod.Handle[Sampler](
    raw = 0x0300000100000001
)

public const CHECKER_SIZE: uint = 8u

public struct Texture:
    raw: ptr[sdl.GPUTexture]?
    width: uint
    height: uint
    format: sdl.GPUTextureFormat
    usage: uint

public struct Buffer:
    raw: ptr[sdl.GPUBuffer]?
    size: uint
    usage: uint

public struct Sampler:
    raw: ptr[sdl.GPUSampler]?

public struct RenderTarget:
    color_texture: handle_mod.Handle[Texture]
    depth_texture: handle_mod.Handle[Texture]
    has_depth: bool
    width: uint
    height: uint
    color_format: sdl.GPUTextureFormat
    depth_format: sdl.GPUTextureFormat

public struct Resources:
    textures: handle_mod.SlotMap[Texture]
    buffers: handle_mod.SlotMap[Buffer]
    samplers: handle_mod.SlotMap[Sampler]
    render_targets: handle_mod.SlotMap[RenderTarget]


function require_raw_device(device: ref[device_mod.GpuDevice]) -> ptr[sdl.GPUDevice]:
    if not device.is_open():
        fatal(c"gpu device is not open")
    let raw_device = device.raw_device() else:
        fatal(c"gpu device is not open")
    return raw_device


function release_texture_slot(device: ptr[sdl.GPUDevice], raw: ptr[sdl.GPUTexture]?) -> void:
    let resolved = raw else:
        return
    sdl.release_gpu_texture(device, resolved)


function release_buffer_slot(device: ptr[sdl.GPUDevice], raw: ptr[sdl.GPUBuffer]?) -> void:
    let resolved = raw else:
        return
    sdl.release_gpu_buffer(device, resolved)


function release_sampler_slot(device: ptr[sdl.GPUDevice], raw: ptr[sdl.GPUSampler]?) -> void:
    let resolved = raw else:
        return
    sdl.release_gpu_sampler(device, resolved)


function write_checker_pixels(pixels: span[ubyte]) -> void:
    var y: ptr_uint = 0
    while y < CHECKER_SIZE:
        var x: ptr_uint = 0
        while x < CHECKER_SIZE:
            let base = (y * CHECKER_SIZE + x) * 4
            let value: ubyte = if ((int<-x + int<-y) % 2) == 0: 230ub else: 60ub
            pixels[base] = value
            pixels[base + 1] = value
            pixels[base + 2] = value
            pixels[base + 3] = 255ub
            x += 1
        y += 1


function upload_raw_texture_pixels(
    device: ref[device_mod.GpuDevice],
    raw_texture: ptr[sdl.GPUTexture],
    width: uint,
    height: uint,
    format: sdl.GPUTextureFormat,
    pixels: const_span[ubyte],
) -> bool:
    let expected_size = sdl.calculate_gpu_texture_format_size(
        format,
        width,
        height,
        1u,
    )
    if expected_size == 0u or pixels.len < ptr_uint<-expected_size:
        return false

    let slice = device.write_transfer(pixels) else:
        return false
    let transfer_buffer = device.current_transfer_buffer() else:
        return false
    if not device.begin_upload():
        return false
    let copy_pass = device.begin_copy_pass() else:
        let _ = device.end_upload()
        return false

    var source = zero[sdl.GPUTextureTransferInfo]
    source.transfer_buffer = transfer_buffer
    source.offset = slice.offset
    source.pixels_per_row = width
    source.rows_per_layer = height
    var destination = zero[sdl.GPUTextureRegion]
    destination.texture = raw_texture
    destination.mip_level = 0
    destination.layer = 0
    destination.x = 0
    destination.y = 0
    destination.z = 0
    destination.w = width
    destination.h = height
    destination.d = 1u
    sdl.upload_to_gpu_texture(copy_pass, const_ptr_of(source), const_ptr_of(destination), false)
    device.end_copy_pass(copy_pass)
    return device.end_upload()


extending Resources:
    public static function empty() -> Resources:
        return Resources(
            textures = handle_mod.SlotMap[Texture].create(TEXTURE_TAG),
            buffers = handle_mod.SlotMap[Buffer].create(BUFFER_TAG),
            samplers = handle_mod.SlotMap[Sampler].create(SAMPLER_TAG),
            render_targets = handle_mod.SlotMap[RenderTarget].create(RENDER_TARGET_TAG),
        )

    public static function create(device: ref[device_mod.GpuDevice]) -> Resources:
        if not device.is_open():
            fatal(c"resources.create requires an open gpu device")
        var resources = Resources.empty()

        let nearest = resources.create_sampler(
            device,
            sdl.GPUFilter.SDL_GPU_FILTER_NEAREST,
            sdl.GPUSamplerAddressMode.SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE,
        )
        let linear = resources.create_sampler(
            device,
            sdl.GPUFilter.SDL_GPU_FILTER_LINEAR,
            sdl.GPUSamplerAddressMode.SDL_GPU_SAMPLERADDRESSMODE_CLAMP_TO_EDGE,
        )

        let white = resources.create_texture(
            device,
            1u,
            1u,
            sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
            TEXTURE_USAGE_SAMPLER,
            1u,
        )
        let white_pixels = array[ubyte, 4](255ub, 255ub, 255ub, 255ub)
        if not resources.upload_texture(device, white, white_pixels.as_span()):
            fatal(c"built-in white texture upload failed")

        let checker = resources.create_texture(
            device,
            CHECKER_SIZE,
            CHECKER_SIZE,
            sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
            TEXTURE_USAGE_SAMPLER,
            1u,
        )
        var checker_pixels: array[ubyte, 256]
        var y: int = 0
        while y < int<-CHECKER_SIZE:
            var x: int = 0
            while x < int<-CHECKER_SIZE:
                let base = (y * int<-CHECKER_SIZE + x) * 4
                let value: ubyte = if ((x + y) % 2) == 0:
                    230ub
                else:
                    60ub
                checker_pixels[base] = value
                checker_pixels[base + 1] = value
                checker_pixels[base + 2] = value
                checker_pixels[base + 3] = 255ub
                x += 1
            y += 1
        if not resources.upload_texture(device, checker, checker_pixels.as_span()):
            fatal(c"built-in checker texture upload failed")

        if (
            nearest.raw_id() != SAMPLER_NEAREST.raw_id()
            or linear.raw_id() != SAMPLER_LINEAR.raw_id()
            or white.raw_id() != TEX_WHITE.raw_id()
            or checker.raw_id() != TEX_CHECKER.raw_id()
        ):
            fatal(c"gpu resource built-in handle mismatch")
        return resources

    public editable function create_texture(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
        format: sdl.GPUTextureFormat,
        usage: uint,
        num_levels: uint = 1u,
    ) -> handle_mod.Handle[Texture]:
        if width == 0u or height == 0u or num_levels == 0u:
            fatal(c"texture dimensions and mip levels must be greater than zero")
        let raw_device = require_raw_device(device)
        var info = zero[sdl.GPUTextureCreateInfo]
        info.type = sdl.GPUTextureType.SDL_GPU_TEXTURETYPE_2D
        info.format = format
        info.usage = usage
        info.width = width
        info.height = height
        info.layer_count_or_depth = 1u
        info.num_levels = num_levels
        info.sample_count = sdl.GPUSampleCount.SDL_GPU_SAMPLECOUNT_1
        let created = sdl.create_gpu_texture(raw_device, const_ptr_of(info)) else:
            fatal(f"gpu texture creation failed: #{sdl.get_error()}")
        var texture = zero[Texture]
        texture.raw = created
        texture.width = width
        texture.height = height
        texture.format = format
        texture.usage = usage
        return this.textures.insert(texture)

    public editable function create_rgba_texture(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
    ) -> handle_mod.Handle[Texture]:
        return this.create_texture(
            device,
            width,
            height,
            sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
            TEXTURE_USAGE_SAMPLER,
            1u,
        )

    public editable function create_texture_with_data(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
        format: sdl.GPUTextureFormat,
        usage: uint,
        pixels: const_span[ubyte],
    ) -> handle_mod.Handle[Texture]:
        let texture_handle = this.create_texture(device, width, height, format, usage, 1u)
        if not this.upload_texture(device, texture_handle, pixels):
            fatal(c"gpu texture upload failed")
        return texture_handle

    public editable function create_rgba_texture_with_data(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
        pixels: const_span[ubyte],
    ) -> handle_mod.Handle[Texture]:
        return this.create_texture_with_data(
            device,
            width,
            height,
            sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM,
            TEXTURE_USAGE_SAMPLER,
            pixels,
        )

    public editable function upload_texture(
        device: ref[device_mod.GpuDevice],
        texture_handle: handle_mod.Handle[Texture],
        pixels: const_span[ubyte],
    ) -> bool:
        let texture_ptr = this.textures.get(texture_handle) else:
            return false
        let texture = unsafe: read(texture_ptr)
        let raw_texture = texture.raw else:
            return false
        return upload_raw_texture_pixels(
            device,
            raw_texture,
            texture.width,
            texture.height,
            texture.format,
            pixels,
        )

    public editable function create_checker_texture(
        device: ref[device_mod.GpuDevice],
    ) -> handle_mod.Handle[Texture]:
        var pixels: array[ubyte, 256]
        write_checker_pixels(pixels.as_span())
        return this.create_rgba_texture_with_data(
            device,
            CHECKER_SIZE,
            CHECKER_SIZE,
            pixels.as_span(),
        )

    public editable function replace_rgba_texture(
        device: ref[device_mod.GpuDevice],
        texture_handle: handle_mod.Handle[Texture],
        pixels: const_span[ubyte],
        width: uint,
        height: uint,
    ) -> bool:
        if width == 0u or height == 0u:
            return false
        let raw_device = require_raw_device(device)
        let texture_ptr = this.textures.get(texture_handle) else:
            return false
        let old = unsafe: read(texture_ptr)
        var info = zero[sdl.GPUTextureCreateInfo]
        info.type = sdl.GPUTextureType.SDL_GPU_TEXTURETYPE_2D
        info.format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM
        info.usage = TEXTURE_USAGE_SAMPLER
        info.width = width
        info.height = height
        info.layer_count_or_depth = 1u
        info.num_levels = 1u
        info.sample_count = sdl.GPUSampleCount.SDL_GPU_SAMPLECOUNT_1
        let created = sdl.create_gpu_texture(raw_device, const_ptr_of(info)) else:
            return false
        let format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM
        if not upload_raw_texture_pixels(device, created, width, height, format, pixels):
            sdl.release_gpu_texture(raw_device, created)
            return false
        unsafe:
            read(texture_ptr) = Texture(
                raw = created,
                width = width,
                height = height,
                format = format,
                usage = TEXTURE_USAGE_SAMPLER,
            )
        release_texture_slot(raw_device, old.raw)
        return true

    public editable function create_buffer(
        device: ref[device_mod.GpuDevice],
        size: uint,
        usage: uint,
    ) -> handle_mod.Handle[Buffer]:
        if size == 0u:
            fatal(c"gpu buffer size must be greater than zero")
        let raw_device = require_raw_device(device)
        var info = zero[sdl.GPUBufferCreateInfo]
        info.usage = usage
        info.size = size
        let created = sdl.create_gpu_buffer(raw_device, const_ptr_of(info)) else:
            fatal(f"gpu buffer creation failed: #{sdl.get_error()}")
        var buffer = zero[Buffer]
        buffer.raw = created
        buffer.size = size
        buffer.usage = usage
        return this.buffers.insert(buffer)

    public editable function upload_buffer(
        device: ref[device_mod.GpuDevice],
        buffer_handle: handle_mod.Handle[Buffer],
        offset: uint,
        data: const_span[ubyte],
        cycle: bool = false,
    ) -> bool:
        if data.len == 0:
            return false
        let buffer_ptr = this.buffers.get(buffer_handle) else:
            return false
        let buffer = unsafe: read(buffer_ptr)
        let raw_buffer = buffer.raw else:
            return false
        if offset > buffer.size or data.len > ptr_uint<-buffer.size - ptr_uint<-offset:
            return false

        let slice = device.write_transfer(data) else:
            return false
        let transfer_buffer = device.current_transfer_buffer() else:
            return false
        if not device.begin_upload():
            return false
        let copy_pass = device.begin_copy_pass() else:
            let _ = device.end_upload()
            return false

        var source = zero[sdl.GPUTransferBufferLocation]
        source.transfer_buffer = transfer_buffer
        source.offset = slice.offset
        var destination = zero[sdl.GPUBufferRegion]
        destination.buffer = raw_buffer
        destination.offset = offset
        destination.size = slice.size
        sdl.upload_to_gpu_buffer(copy_pass, const_ptr_of(source), const_ptr_of(destination), cycle)
        device.end_copy_pass(copy_pass)
        return device.end_upload()

    public editable function create_buffer_with_data(
        device: ref[device_mod.GpuDevice],
        usage: uint,
        data: const_span[ubyte],
    ) -> handle_mod.Handle[Buffer]:
        if data.len == 0:
            fatal(c"gpu buffer data must not be empty")
        let buffer_handle = this.create_buffer(device, uint<-data.len, usage)
        if not this.upload_buffer(device, buffer_handle, 0u, data):
            fatal(c"gpu buffer upload failed")
        return buffer_handle

    public editable function create_sampler(
        device: ref[device_mod.GpuDevice],
        filter: sdl.GPUFilter,
        address_mode: sdl.GPUSamplerAddressMode,
    ) -> handle_mod.Handle[Sampler]:
        let raw_device = require_raw_device(device)
        var info = zero[sdl.GPUSamplerCreateInfo]
        info.min_filter = filter
        info.mag_filter = filter
        if filter == sdl.GPUFilter.SDL_GPU_FILTER_LINEAR:
            info.mipmap_mode = sdl.GPUSamplerMipmapMode.SDL_GPU_SAMPLERMIPMAPMODE_LINEAR
        else:
            info.mipmap_mode = sdl.GPUSamplerMipmapMode.SDL_GPU_SAMPLERMIPMAPMODE_NEAREST
        info.address_mode_u = address_mode
        info.address_mode_v = address_mode
        info.address_mode_w = address_mode
        let created = sdl.create_gpu_sampler(raw_device, const_ptr_of(info)) else:
            fatal(f"gpu sampler creation failed: #{sdl.get_error()}")
        var sampler = zero[Sampler]
        sampler.raw = created
        return this.samplers.insert(sampler)

    public function raw_texture(texture_handle: handle_mod.Handle[Texture]) -> ptr[sdl.GPUTexture]?:
        let entry = this.textures.get(texture_handle) else:
            return null
        return unsafe: read(entry).raw

    public function raw_texture_at_slot(slot: uint) -> ptr[sdl.GPUTexture]?:
        let slot_index = ptr_uint<-slot
        let occupied = this.textures.occupied.get(slot_index) else:
            return null
        if not unsafe: read(occupied):
            return null
        let item = this.textures.items.get(slot_index) else:
            return null
        return unsafe: read(item).raw

    public function raw_buffer(buffer_handle: handle_mod.Handle[Buffer]) -> ptr[sdl.GPUBuffer]?:
        let entry = this.buffers.get(buffer_handle) else:
            return null
        return unsafe: read(entry).raw

    public function raw_sampler(sampler_handle: handle_mod.Handle[Sampler]) -> ptr[sdl.GPUSampler]?:
        let entry = this.samplers.get(sampler_handle) else:
            return null
        return unsafe: read(entry).raw

    public function texture_info(texture_handle: handle_mod.Handle[Texture]) -> Option[Texture]:
        return this.textures.at(texture_handle)

    public function buffer_info(buffer_handle: handle_mod.Handle[Buffer]) -> Option[Buffer]:
        return this.buffers.at(buffer_handle)

    public function sampler_info(sampler_handle: handle_mod.Handle[Sampler]) -> Option[Sampler]:
        return this.samplers.at(sampler_handle)

    public editable function create_render_target(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
        color_format: int,
        with_depth: bool,
        depth_format: int,
    ) -> handle_mod.Handle[RenderTarget]:
        if width == 0u or height == 0u:
            fatal(c"render target dimensions must be greater than zero")
        let color_enum = sdl.GPUTextureFormat<-color_format
        let color_texture = this.create_texture(
            device,
            width,
            height,
            color_enum,
            TEXTURE_USAGE_COLOR_TARGET | TEXTURE_USAGE_SAMPLER,
            1u,
        )
        var depth_texture = handle_mod.Handle[Texture].invalid()
        var depth_enum = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        if with_depth:
            depth_enum = sdl.GPUTextureFormat<-depth_format
            depth_texture = this.create_texture(
                device,
                width,
                height,
                depth_enum,
                TEXTURE_USAGE_DEPTH_STENCIL_TARGET,
                1u,
            )
        let target = RenderTarget(
            color_texture = color_texture,
            depth_texture = depth_texture,
            has_depth = with_depth,
            width = width,
            height = height,
            color_format = color_enum,
            depth_format = depth_enum,
        )
        return this.render_targets.insert(target)

    public editable function create_render_target_hdr(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
    ) -> handle_mod.Handle[RenderTarget]:
        return this.create_render_target(
            device,
            width,
            height,
            TEXTURE_FORMAT_RGBA16F,
            true,
            TEXTURE_FORMAT_DEPTH32F,
        )

    public editable function create_render_target_rgba8(
        device: ref[device_mod.GpuDevice],
        width: uint,
        height: uint,
        with_depth: bool = false,
    ) -> handle_mod.Handle[RenderTarget]:
        return this.create_render_target(
            device,
            width,
            height,
            TEXTURE_FORMAT_RGBA8,
            with_depth,
            TEXTURE_FORMAT_DEPTH32F,
        )

    public function render_target_info(target_handle: handle_mod.Handle[RenderTarget]) -> Option[RenderTarget]:
        return this.render_targets.at(target_handle)

    public function render_target_color_texture(
        target_handle: handle_mod.Handle[RenderTarget],
    ) -> handle_mod.Handle[Texture]:
        let entry = this.render_targets.get(target_handle) else:
            return handle_mod.Handle[Texture].invalid()
        return unsafe: read(entry).color_texture

    public function render_target_depth_texture(
        target_handle: handle_mod.Handle[RenderTarget],
    ) -> handle_mod.Handle[Texture]:
        let entry = this.render_targets.get(target_handle) else:
            return handle_mod.Handle[Texture].invalid()
        let target = unsafe: read(entry)
        if not target.has_depth:
            return handle_mod.Handle[Texture].invalid()
        return target.depth_texture

    public function raw_render_target_color(
        target_handle: handle_mod.Handle[RenderTarget],
    ) -> ptr[sdl.GPUTexture]?:
        let color_handle = this.render_target_color_texture(target_handle)
        if color_handle.raw_id() == 0:
            return null
        return this.raw_texture(color_handle)

    public function raw_render_target_depth(
        target_handle: handle_mod.Handle[RenderTarget],
    ) -> ptr[sdl.GPUTexture]?:
        let depth_handle = this.render_target_depth_texture(target_handle)
        if depth_handle.raw_id() == 0:
            return null
        return this.raw_texture(depth_handle)

    public editable function destroy_texture(
        device: ref[device_mod.GpuDevice],
        texture_handle: handle_mod.Handle[Texture],
    ) -> bool:
        let removed = this.textures.remove(texture_handle) else:
            return false
        let texture = removed
        if device.is_open():
            let raw_device = require_raw_device(device)
            release_texture_slot(raw_device, texture.raw)
        return true

    public editable function destroy_buffer(
        device: ref[device_mod.GpuDevice],
        buffer_handle: handle_mod.Handle[Buffer],
    ) -> bool:
        let removed = this.buffers.remove(buffer_handle) else:
            return false
        let buffer = removed
        if device.is_open():
            let raw_device = require_raw_device(device)
            release_buffer_slot(raw_device, buffer.raw)
        return true

    public editable function destroy_sampler(
        device: ref[device_mod.GpuDevice],
        sampler_handle: handle_mod.Handle[Sampler],
    ) -> bool:
        let removed = this.samplers.remove(sampler_handle) else:
            return false
        let sampler = removed
        if device.is_open():
            let raw_device = require_raw_device(device)
            release_sampler_slot(raw_device, sampler.raw)
        return true

    public editable function destroy_render_target(
        device: ref[device_mod.GpuDevice],
        target_handle: handle_mod.Handle[RenderTarget],
    ) -> bool:
        let removed = this.render_targets.remove(target_handle) else:
            return false
        let target = removed
        if target.color_texture.raw_id() != 0ul:
            let _ = this.destroy_texture(device, target.color_texture)
        if target.has_depth and target.depth_texture.raw_id() != 0ul:
            let _ = this.destroy_texture(device, target.depth_texture)
        return true

    editable function release_raw_resources(device: ptr[sdl.GPUDevice]) -> void:
        let texture_slots = this.textures.slot_count()
        var slot: ptr_uint = 0
        while slot < texture_slots:
            let occupied = this.textures.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let item = this.textures.items.get(slot) else:
                    break
                let texture = unsafe: read(item)
                release_texture_slot(device, texture.raw)
                unsafe: read(item) = zero[Texture]
            slot += 1

        let buffer_slots = this.buffers.slot_count()
        slot = 0
        while slot < buffer_slots:
            let occupied = this.buffers.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let item = this.buffers.items.get(slot) else:
                    break
                let buffer = unsafe: read(item)
                release_buffer_slot(device, buffer.raw)
                unsafe: read(item) = zero[Buffer]
            slot += 1

        let sampler_slots = this.samplers.slot_count()
        slot = 0
        while slot < sampler_slots:
            let occupied = this.samplers.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let item = this.samplers.items.get(slot) else:
                    break
                let sampler = unsafe: read(item)
                release_sampler_slot(device, sampler.raw)
                unsafe: read(item) = zero[Sampler]
            slot += 1

    public editable function release(device: ref[device_mod.GpuDevice]) -> void:
        if device.is_open():
            let raw_device = require_raw_device(device)
            this.release_raw_resources(raw_device)
        this.textures.release()
        this.buffers.release()
        this.samplers.release()
        this.render_targets.release()
