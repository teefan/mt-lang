## 3D mesh/material pipelines, offscreen `RenderTarget` passes, fullscreen
## shader blits, and the compute dispatch API.

import std.engine.gfx.camera as camera_mod
import std.engine.gfx.device as device_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.handle as handle_mod
import std.engine.types as types_mod
import std.sdl3 as sdl
import std.vec as vec

public const COMPUTE_TAG: ubyte = 5ub

public const SWAPCHAIN: handle_mod.Handle[resources_mod.RenderTarget] = handle_mod.Handle[
    resources_mod.RenderTarget
](raw = 0)

public const MESH_VERTEX_BYTES: uint = 32u
public const MAX_COMPUTE_BINDINGS: ptr_uint = 8

public struct MeshVertex:
    position: vec3
    normal: vec3
    uv: vec2

public struct Mesh:
    vertex_buffer: handle_mod.Handle[resources_mod.Buffer]
    index_buffer: handle_mod.Handle[resources_mod.Buffer]
    index_count: uint
    vertex_count: uint

public struct Material:
    color: types_mod.Color
    lit: bool
    light_direction: vec3
    light_intensity: float
    texture: handle_mod.Handle[resources_mod.Texture]
    sampler: handle_mod.Handle[resources_mod.Sampler]


extending Material:
    public static function create() -> Material:
        return Material(
            color = types_mod.WHITE,
            lit = true,
            light_direction = vec3(x = 0.45, y = 0.8, z = 0.35),
            light_intensity = 1.0,
            texture = resources_mod.TEX_WHITE,
            sampler = resources_mod.SAMPLER_LINEAR,
        )


struct MeshUniforms:
    model: mat4
    view_proj: mat4


struct MaterialUniforms:
    base_color: vec4
    light: vec4


struct MeshPipelineSet:
    color_format: sdl.GPUTextureFormat
    depth_format: sdl.GPUTextureFormat
    has_depth: bool
    lit_pipeline: ptr[sdl.GPUGraphicsPipeline]?
    unlit_pipeline: ptr[sdl.GPUGraphicsPipeline]?


struct FullscreenPipelineEntry:
    shader_key: ulong
    color_format: sdl.GPUTextureFormat
    depth_format: sdl.GPUTextureFormat
    has_depth: bool
    pipeline: ptr[sdl.GPUGraphicsPipeline]?

public struct ComputePipelineResource:
    raw: ptr[sdl.GPUComputePipeline]?

public struct Renderer3D:
    mesh_pipelines: vec.Vec[MeshPipelineSet]
    fullscreen_pipelines: vec.Vec[FullscreenPipelineEntry]
    compute_pipelines: handle_mod.SlotMap[ComputePipelineResource]
    active_pass: ptr[sdl.GPURenderPass]?
    active_color_texture: ptr[sdl.GPUTexture]?
    active_depth_texture: ptr[sdl.GPUTexture]?
    active_command_buffer: ptr[sdl.GPUCommandBuffer]?
    active_color_format: sdl.GPUTextureFormat
    active_depth_format: sdl.GPUTextureFormat
    active_has_depth: bool
    active_width: uint
    active_height: uint
    active_compute_pass: ptr[sdl.GPUComputePass]?
    ready: bool


function cube_vertex(
    x: float,
    y: float,
    z: float,
    nx: float,
    ny: float,
    nz: float,
    u: float,
    v: float,
) -> MeshVertex:
    return MeshVertex(
        position = vec3(x = x, y = y, z = z),
        normal = vec3(x = nx, y = ny, z = nz),
        uv = vec2(x = u, y = v),
    )


function create_mesh_pipeline(
    raw_device: ptr[sdl.GPUDevice],
    vertex_shader: ptr[sdl.GPUShader],
    fragment_shader: ptr[sdl.GPUShader],
    color_format: sdl.GPUTextureFormat,
    depth_format: sdl.GPUTextureFormat,
    has_depth: bool,
) -> ptr[sdl.GPUGraphicsPipeline]:
    var vertex_buffer_desc = zero[sdl.GPUVertexBufferDescription]
    vertex_buffer_desc.slot = 0u
    vertex_buffer_desc.pitch = MESH_VERTEX_BYTES
    vertex_buffer_desc.input_rate = sdl.GPUVertexInputRate.SDL_GPU_VERTEXINPUTRATE_VERTEX
    vertex_buffer_desc.instance_step_rate = 0u

    var attributes: array[sdl.GPUVertexAttribute, 3]
    attributes[0].location = 0u
    attributes[0].buffer_slot = 0u
    attributes[0].format = sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3
    attributes[0].offset = 0u
    attributes[1].location = 1u
    attributes[1].buffer_slot = 0u
    attributes[1].format = sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3
    attributes[1].offset = 12u
    attributes[2].location = 2u
    attributes[2].buffer_slot = 0u
    attributes[2].format = sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2
    attributes[2].offset = 24u

    var vertex_input = zero[sdl.GPUVertexInputState]
    vertex_input.vertex_buffer_descriptions = const_ptr_of(vertex_buffer_desc)
    vertex_input.num_vertex_buffers = 1u
    vertex_input.vertex_attributes = const_ptr_of(attributes[0])
    vertex_input.num_vertex_attributes = 3u

    var rasterizer = zero[sdl.GPURasterizerState]
    rasterizer.fill_mode = sdl.GPUFillMode.SDL_GPU_FILLMODE_FILL
    rasterizer.cull_mode = sdl.GPUCullMode.SDL_GPU_CULLMODE_NONE

    var multisample = zero[sdl.GPUMultisampleState]
    multisample.sample_count = sdl.GPUSampleCount.SDL_GPU_SAMPLECOUNT_1

    var depth_stencil = zero[sdl.GPUDepthStencilState]
    if has_depth:
        depth_stencil.compare_op = sdl.GPUCompareOp.SDL_GPU_COMPAREOP_LESS_OR_EQUAL
        depth_stencil.enable_depth_test = true
        depth_stencil.enable_depth_write = true

    var color_target = zero[sdl.GPUColorTargetDescription]
    color_target.format = color_format

    var target_info = zero[sdl.GPUGraphicsPipelineTargetInfo]
    target_info.color_target_descriptions = const_ptr_of(color_target)
    target_info.num_color_targets = 1u
    target_info.depth_stencil_format = if has_depth: depth_format else: sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
    target_info.has_depth_stencil_target = has_depth

    var info = zero[sdl.GPUGraphicsPipelineCreateInfo]
    info.vertex_shader = vertex_shader
    info.fragment_shader = fragment_shader
    info.vertex_input_state = vertex_input
    info.primitive_type = sdl.GPUPrimitiveType.SDL_GPU_PRIMITIVETYPE_TRIANGLELIST
    info.rasterizer_state = rasterizer
    info.multisample_state = multisample
    info.depth_stencil_state = depth_stencil
    info.target_info = target_info
    info.props = 0u

    let pipeline = sdl.create_gpu_graphics_pipeline(raw_device, const_ptr_of(info)) else:
        fatal(f"3d graphics pipeline creation failed: #{sdl.get_error()}")
    return pipeline


function create_fullscreen_pipeline(
    raw_device: ptr[sdl.GPUDevice],
    vertex_shader: ptr[sdl.GPUShader],
    fragment_shader: ptr[sdl.GPUShader],
    color_format: sdl.GPUTextureFormat,
    depth_format: sdl.GPUTextureFormat,
    has_depth: bool,
) -> ptr[sdl.GPUGraphicsPipeline]:
    var vertex_input = zero[sdl.GPUVertexInputState]

    var rasterizer = zero[sdl.GPURasterizerState]
    rasterizer.fill_mode = sdl.GPUFillMode.SDL_GPU_FILLMODE_FILL
    rasterizer.cull_mode = sdl.GPUCullMode.SDL_GPU_CULLMODE_NONE

    var multisample = zero[sdl.GPUMultisampleState]
    multisample.sample_count = sdl.GPUSampleCount.SDL_GPU_SAMPLECOUNT_1

    var depth_stencil = zero[sdl.GPUDepthStencilState]

    var color_target = zero[sdl.GPUColorTargetDescription]
    color_target.format = color_format

    var target_info = zero[sdl.GPUGraphicsPipelineTargetInfo]
    target_info.color_target_descriptions = const_ptr_of(color_target)
    target_info.num_color_targets = 1u
    target_info.depth_stencil_format = if has_depth: depth_format else: sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
    target_info.has_depth_stencil_target = has_depth

    var info = zero[sdl.GPUGraphicsPipelineCreateInfo]
    info.vertex_shader = vertex_shader
    info.fragment_shader = fragment_shader
    info.vertex_input_state = vertex_input
    info.primitive_type = sdl.GPUPrimitiveType.SDL_GPU_PRIMITIVETYPE_TRIANGLELIST
    info.rasterizer_state = rasterizer
    info.multisample_state = multisample
    info.depth_stencil_state = depth_stencil
    info.target_info = target_info
    info.props = 0u

    let pipeline = sdl.create_gpu_graphics_pipeline(raw_device, const_ptr_of(info)) else:
        fatal(f"fullscreen graphics pipeline creation failed: #{sdl.get_error()}")
    return pipeline


function make_material_uniforms(material: Material) -> MaterialUniforms:
    let inv = 1.0 / 255.0
    let base_color = types_mod.resolve_tint(material.color)
    var light_direction = material.light_direction
    var light_intensity = material.light_intensity
    if light_direction.length_squared() <= 0.0000001:
        light_direction = vec3(x = 0.45, y = 0.8, z = 0.35)
        if light_intensity == 0.0:
            light_intensity = 1.0
    return MaterialUniforms(
        base_color = vec4(
            x = float<-base_color.r * inv,
            y = float<-base_color.g * inv,
            z = float<-base_color.b * inv,
            w = float<-base_color.a * inv,
        ),
        light = vec4(
            x = light_direction.x,
            y = light_direction.y,
            z = light_direction.z,
            w = light_intensity,
        ),
    )


function release_graphics_pipeline_if_present(
    raw_device: ptr[sdl.GPUDevice],
    pipeline: ptr[sdl.GPUGraphicsPipeline]?,
) -> void:
    let resolved = pipeline else:
        return
    sdl.release_gpu_graphics_pipeline(raw_device, resolved)


extending Mesh:
    public static function create(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        vertices: const_span[MeshVertex],
        indices: const_span[uint],
    ) -> Mesh:
        if vertices.len == 0:
            fatal(c"mesh requires at least one vertex")
        if indices.len == 0:
            fatal(c"mesh requires at least one index")
        let vertex_bytes = unsafe: const_span[ubyte](
            data = const_ptr[ubyte]<-vertices.data,
            len = vertices.len * ptr_uint<-size_of (MeshVertex),
        )
        let vertex_buffer = resources.create_buffer_with_data(
            device,
            resources_mod.BUFFER_USAGE_VERTEX,
            vertex_bytes,
        )
        let index_bytes = unsafe: const_span[ubyte](
            data = const_ptr[ubyte]<-indices.data,
            len = indices.len * ptr_uint<-size_of (uint),
        )
        let index_buffer = resources.create_buffer_with_data(
            device,
            resources_mod.BUFFER_USAGE_INDEX,
            index_bytes,
        )
        return Mesh(
            vertex_buffer = vertex_buffer,
            index_buffer = index_buffer,
            index_count = uint<-indices.len,
            vertex_count = uint<-vertices.len,
        )

    public editable function release(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
    ) -> void:
        let _ = resources.destroy_buffer(device, this.vertex_buffer)
        let _ = resources.destroy_buffer(device, this.index_buffer)
        this.vertex_buffer = handle_mod.Handle[resources_mod.Buffer].invalid()
        this.index_buffer = handle_mod.Handle[resources_mod.Buffer].invalid()
        this.index_count = 0u
        this.vertex_count = 0u

    public static function create_cube(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
    ) -> Mesh:
        let h = 0.5
        var vertices: array[MeshVertex, 24]
        vertices[0] = cube_vertex(-h, -h, h, 0.0, 0.0, 1.0, 0.0, 1.0)
        vertices[1] = cube_vertex(h, -h, h, 0.0, 0.0, 1.0, 1.0, 1.0)
        vertices[2] = cube_vertex(h, h, h, 0.0, 0.0, 1.0, 1.0, 0.0)
        vertices[3] = cube_vertex(-h, h, h, 0.0, 0.0, 1.0, 0.0, 0.0)
        vertices[4] = cube_vertex(h, -h, -h, 0.0, 0.0, -1.0, 0.0, 1.0)
        vertices[5] = cube_vertex(-h, -h, -h, 0.0, 0.0, -1.0, 1.0, 1.0)
        vertices[6] = cube_vertex(-h, h, -h, 0.0, 0.0, -1.0, 1.0, 0.0)
        vertices[7] = cube_vertex(h, h, -h, 0.0, 0.0, -1.0, 0.0, 0.0)
        vertices[8] = cube_vertex(h, -h, h, 1.0, 0.0, 0.0, 0.0, 1.0)
        vertices[9] = cube_vertex(h, -h, -h, 1.0, 0.0, 0.0, 1.0, 1.0)
        vertices[10] = cube_vertex(h, h, -h, 1.0, 0.0, 0.0, 1.0, 0.0)
        vertices[11] = cube_vertex(h, h, h, 1.0, 0.0, 0.0, 0.0, 0.0)
        vertices[12] = cube_vertex(-h, -h, -h, -1.0, 0.0, 0.0, 0.0, 1.0)
        vertices[13] = cube_vertex(-h, -h, h, -1.0, 0.0, 0.0, 1.0, 1.0)
        vertices[14] = cube_vertex(-h, h, h, -1.0, 0.0, 0.0, 1.0, 0.0)
        vertices[15] = cube_vertex(-h, h, -h, -1.0, 0.0, 0.0, 0.0, 0.0)
        vertices[16] = cube_vertex(-h, h, h, 0.0, 1.0, 0.0, 0.0, 1.0)
        vertices[17] = cube_vertex(h, h, h, 0.0, 1.0, 0.0, 1.0, 1.0)
        vertices[18] = cube_vertex(h, h, -h, 0.0, 1.0, 0.0, 1.0, 0.0)
        vertices[19] = cube_vertex(-h, h, -h, 0.0, 1.0, 0.0, 0.0, 0.0)
        vertices[20] = cube_vertex(-h, -h, -h, 0.0, -1.0, 0.0, 0.0, 1.0)
        vertices[21] = cube_vertex(h, -h, -h, 0.0, -1.0, 0.0, 1.0, 1.0)
        vertices[22] = cube_vertex(h, -h, h, 0.0, -1.0, 0.0, 1.0, 0.0)
        vertices[23] = cube_vertex(-h, -h, h, 0.0, -1.0, 0.0, 0.0, 0.0)

        var indices: array[uint, 36]
        var face: uint = 0u
        while face < 6u:
            let base = face * 4u
            let index_base = face * 6u
            indices[index_base] = base + 0u
            indices[index_base + 1u] = base + 1u
            indices[index_base + 2u] = base + 2u
            indices[index_base + 3u] = base + 0u
            indices[index_base + 4u] = base + 2u
            indices[index_base + 5u] = base + 3u
            face += 1u

        return Mesh.create(device, resources, vertices.as_span(), indices.as_span())


extending Renderer3D:
    public static function create() -> Renderer3D:
        var renderer = zero[Renderer3D]
        renderer.mesh_pipelines = vec.Vec[MeshPipelineSet].create()
        renderer.fullscreen_pipelines = vec.Vec[FullscreenPipelineEntry].create()
        renderer.compute_pipelines = handle_mod.SlotMap[ComputePipelineResource].create(COMPUTE_TAG)
        renderer.active_color_format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        renderer.active_depth_format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        renderer.ready = true
        return renderer

    public editable function release(device: ref[device_mod.GpuDevice]) -> void:
        if this.active_pass != null:
            this.pass_end()
        if this.active_compute_pass != null:
            this.compute_end()
        if device.is_open():
            let raw_device = device.raw_device() else:
                fatal(c"renderer3d release requires an open gpu device")
            var index: ptr_uint = 0
            while index < this.mesh_pipelines.len():
                let entry = this.mesh_pipelines.get(index) else:
                    break
                let pipelines = unsafe: read(entry)
                release_graphics_pipeline_if_present(raw_device, pipelines.lit_pipeline)
                release_graphics_pipeline_if_present(raw_device, pipelines.unlit_pipeline)
                index += 1
            index = 0
            while index < this.fullscreen_pipelines.len():
                let entry = this.fullscreen_pipelines.get(index) else:
                    break
                release_graphics_pipeline_if_present(raw_device, unsafe: read(entry).pipeline)
                index += 1
            let slots = this.compute_pipelines.slot_count()
            var slot: ptr_uint = 0
            while slot < slots:
                let occupied = this.compute_pipelines.occupied.get(slot) else:
                    break
                if unsafe: read(occupied):
                    let item = this.compute_pipelines.items.get(slot) else:
                        break
                    let pipeline = unsafe: read(item).raw
                    let resolved = pipeline else:
                        break
                    sdl.release_gpu_compute_pipeline(raw_device, resolved)
                    unsafe: read(item) = zero[ComputePipelineResource]
                slot += 1
        this.mesh_pipelines.release()
        this.fullscreen_pipelines.release()
        this.compute_pipelines.release()
        this.active_pass = null
        this.active_color_texture = null
        this.active_depth_texture = null
        this.active_compute_pass = null
        this.active_command_buffer = null
        this.ready = false

    editable function ensure_mesh_pipelines(
        device: ref[device_mod.GpuDevice],
        cache: ref[shaders_mod.ShaderCache],
        color_format: sdl.GPUTextureFormat,
        depth_format: sdl.GPUTextureFormat,
        has_depth: bool,
    ) -> int:
        if not this.ready or not device.is_open():
            return -1
        var index: ptr_uint = 0
        while index < this.mesh_pipelines.len():
            let entry = this.mesh_pipelines.get(index) else:
                break
            let existing = unsafe: read(entry)
            if (
                existing.color_format == color_format
                and existing.depth_format == depth_format
                and existing.has_depth == has_depth
            ):
                return int<-index
            index += 1
        let raw_device = device.raw_device() else:
            return -1
        let lit = cache.get_mesh3d_lit(device) else:
            return -1
        let unlit = cache.get_mesh3d_unlit(device) else:
            return -1
        let lit_vertex = lit.vertex else:
            return -1
        let lit_fragment = lit.fragment else:
            return -1
        let unlit_vertex = unlit.vertex else:
            return -1
        let unlit_fragment = unlit.fragment else:
            return -1
        let lit_pipeline = create_mesh_pipeline(
            raw_device,
            lit_vertex,
            lit_fragment,
            color_format,
            depth_format,
            has_depth,
        )
        let unlit_pipeline = create_mesh_pipeline(
            raw_device,
            unlit_vertex,
            unlit_fragment,
            color_format,
            depth_format,
            has_depth,
        )
        let inserted = ptr_uint<-this.mesh_pipelines.len()
        this.mesh_pipelines.push(MeshPipelineSet(
            color_format = color_format,
            depth_format = depth_format,
            has_depth = has_depth,
            lit_pipeline = lit_pipeline,
            unlit_pipeline = unlit_pipeline,
        ))
        return int<-inserted

    editable function ensure_fullscreen_pipeline(
        device: ref[device_mod.GpuDevice],
        cache: ref[shaders_mod.ShaderCache],
        shader_key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
        color_format: sdl.GPUTextureFormat,
        depth_format: sdl.GPUTextureFormat,
        has_depth: bool,
    ) -> ptr[sdl.GPUGraphicsPipeline]?:
        if not this.ready or not device.is_open():
            return null
        var index: ptr_uint = 0
        while index < this.fullscreen_pipelines.len():
            let entry = this.fullscreen_pipelines.get(index) else:
                break
            let existing = unsafe: read(entry)
            if (
                existing.shader_key == shader_key
                and existing.color_format == color_format
                and existing.depth_format == depth_format
                and existing.has_depth == has_depth
            ):
                return existing.pipeline
            index += 1
        let raw_device = device.raw_device() else:
            return null
        let pair = cache.get_or_compile_hlsl(
            device,
            shader_key,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
        ) else:
            return null
        let vertex_shader = pair.vertex else:
            return null
        let fragment_shader = pair.fragment else:
            return null
        let pipeline = create_fullscreen_pipeline(
            raw_device,
            vertex_shader,
            fragment_shader,
            color_format,
            depth_format,
            has_depth,
        )
        this.fullscreen_pipelines.push(FullscreenPipelineEntry(
            shader_key = shader_key,
            color_format = color_format,
            depth_format = depth_format,
            has_depth = has_depth,
            pipeline = pipeline,
        ))
        return pipeline

    public editable function drop_shader_pipelines(
        device: ref[device_mod.GpuDevice],
        shader_key: ulong,
    ) -> bool:
        if not this.ready:
            return false
        var dropped = false
        if (
            shader_key == shaders_mod.MESH3D_LIT_SHADER_KEY
            or shader_key == shaders_mod.MESH3D_UNLIT_SHADER_KEY
        ):
            if this.mesh_pipelines.len() > 0:
                if device.is_open():
                    let raw_device = device.raw_device() else:
                        fatal(c"shader pipeline invalidation requires an open gpu device")
                    var index: ptr_uint = 0
                    while index < this.mesh_pipelines.len():
                        let entry = this.mesh_pipelines.get(index) else:
                            break
                        let pipelines = unsafe: read(entry)
                        release_graphics_pipeline_if_present(raw_device, pipelines.lit_pipeline)
                        release_graphics_pipeline_if_present(raw_device, pipelines.unlit_pipeline)
                        index += 1
                this.mesh_pipelines.clear()
                dropped = true
        var fullscreen_index: ptr_uint = 0
        while fullscreen_index < this.fullscreen_pipelines.len():
            let entry = this.fullscreen_pipelines.get(fullscreen_index) else:
                break
            if unsafe: read(entry).shader_key == shader_key:
                if device.is_open():
                    let raw_device = device.raw_device() else:
                        fatal(c"shader pipeline invalidation requires an open gpu device")
                    release_graphics_pipeline_if_present(raw_device, unsafe: read(entry).pipeline)
                let _ = this.fullscreen_pipelines.swap_remove(fullscreen_index)
                dropped = true
            else:
                fullscreen_index += 1
        return dropped

    public editable function invalidate_shader(
        device: ref[device_mod.GpuDevice],
        cache: ref[shaders_mod.ShaderCache],
        shader_key: ulong,
    ) -> bool:
        let dropped = this.drop_shader_pipelines(device, shader_key)
        let invalidated = cache.invalidate(device, shader_key)
        return dropped or invalidated

    public editable function pass_begin(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        cache: ref[shaders_mod.ShaderCache],
        target: handle_mod.Handle[resources_mod.RenderTarget],
        clear_color: types_mod.ColorF,
        clear: bool = true,
    ) -> void:
        if not this.ready:
            return
        if this.active_pass != null:
            this.pass_end()
        if this.active_compute_pass != null:
            this.compute_end()
        if not device.is_open() or not device.has_swapchain():
            return
        let cmd_buffer = device.raw_command_buffer() else:
            return
        var color_texture: ptr[sdl.GPUTexture]?= null
        var depth_texture: ptr[sdl.GPUTexture]?= null
        var width: uint = 0u
        var height: uint = 0u
        var color_format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        var depth_format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        var has_depth = false
        if target.raw_id() == 0:
            color_texture = device.raw_swapchain_texture()
            let (swap_width, swap_height) = device.swapchain_size()
            width = swap_width
            height = swap_height
            color_format = device.swapchain_texture_format()
        else:
            let target_info = resources.render_target_info(target) else:
                fatal(c"pass_begin received an invalid render target handle")
            color_texture = resources.raw_render_target_color(target)
            depth_texture = resources.raw_render_target_depth(target)
            width = target_info.width
            height = target_info.height
            color_format = target_info.color_format
            depth_format = target_info.depth_format
            has_depth = target_info.has_depth
        if width == 0u or height == 0u:
            return
        let resolved_color = color_texture else:
            return

        var color_target = zero[sdl.GPUColorTargetInfo]
        color_target.texture = resolved_color
        color_target.mip_level = 0u
        color_target.layer_or_depth_plane = 0u
        color_target.clear_color = sdl.FColor(
            r = clear_color.r,
            g = clear_color.g,
            b = clear_color.b,
            a = clear_color.a,
        )
        color_target.load_op = if clear: sdl.GPULoadOp.SDL_GPU_LOADOP_CLEAR else: sdl.GPULoadOp.SDL_GPU_LOADOP_LOAD
        color_target.store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_STORE
        color_target.cycle = false
        color_target.cycle_resolve_texture = false

        var depth_target = zero[sdl.GPUDepthStencilTargetInfo]
        var use_depth = false
        var active_depth: ptr[sdl.GPUTexture]?= null
        if has_depth:
            let resolved_depth = depth_texture else:
                fatal(c"depth texture is missing")
            active_depth = resolved_depth
            depth_target.texture = resolved_depth
            depth_target.clear_depth = 1.0
            depth_target.load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_CLEAR
            depth_target.store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_DONT_CARE
            depth_target.stencil_load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_DONT_CARE
            depth_target.stencil_store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_DONT_CARE
            depth_target.cycle = false
            use_depth = true

        var render_pass: ptr[sdl.GPURenderPass]
        if use_depth:
            render_pass = sdl.begin_gpu_render_pass(
                cmd_buffer,
                const_ptr_of(color_target),
                1u,
                const_ptr_of(depth_target),
            )
        else:
            render_pass = sdl.begin_gpu_render_pass(
                cmd_buffer,
                const_ptr_of(color_target),
                1u,
                null,
            )

        this.active_pass = render_pass
        this.active_color_texture = resolved_color
        this.active_depth_texture = active_depth
        this.active_command_buffer = cmd_buffer
        this.active_color_format = color_format
        this.active_depth_format = depth_format
        this.active_has_depth = use_depth
        this.active_width = width
        this.active_height = height

        var viewport = zero[sdl.GPUViewport]
        viewport.x = 0.0
        viewport.y = 0.0
        viewport.w = float<-width
        viewport.h = float<-height
        viewport.min_depth = 0.0
        viewport.max_depth = 1.0
        sdl.set_gpu_viewport(render_pass, const_ptr_of(viewport))

        var scissor = zero[sdl.Rect]
        scissor.x = 0
        scissor.y = 0
        scissor.w = int<-width
        scissor.h = int<-height
        sdl.set_gpu_scissor(render_pass, const_ptr_of(scissor))

        let _ = this.ensure_mesh_pipelines(
            device,
            cache,
            color_format,
            if use_depth: depth_format else: sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID,
            use_depth,
        )

    public editable function pause_pass() -> void:
        let render_pass = this.active_pass else:
            return
        sdl.end_gpu_render_pass(render_pass)
        this.active_pass = null

    public editable function resume_pass() -> bool:
        if not this.ready or this.active_pass != null:
            return false
        let cmd_buffer = this.active_command_buffer else:
            return false
        let color_texture = this.active_color_texture else:
            return false
        if this.active_width == 0u or this.active_height == 0u:
            return false

        var color_target = zero[sdl.GPUColorTargetInfo]
        color_target.texture = color_texture
        color_target.mip_level = 0u
        color_target.layer_or_depth_plane = 0u
        color_target.load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_LOAD
        color_target.store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_STORE
        color_target.cycle = false
        color_target.cycle_resolve_texture = false

        var depth_target = zero[sdl.GPUDepthStencilTargetInfo]
        var use_depth = false
        if this.active_has_depth:
            let depth_texture = this.active_depth_texture else:
                return false
            depth_target.texture = depth_texture
            depth_target.load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_LOAD
            depth_target.store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_DONT_CARE
            depth_target.stencil_load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_DONT_CARE
            depth_target.stencil_store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_DONT_CARE
            depth_target.cycle = false
            use_depth = true

        var render_pass: ptr[sdl.GPURenderPass]
        if use_depth:
            render_pass = sdl.begin_gpu_render_pass(
                cmd_buffer,
                const_ptr_of(color_target),
                1u,
                const_ptr_of(depth_target),
            )
        else:
            render_pass = sdl.begin_gpu_render_pass(
                cmd_buffer,
                const_ptr_of(color_target),
                1u,
                null,
            )
        this.active_pass = render_pass

        var viewport = zero[sdl.GPUViewport]
        viewport.x = 0.0
        viewport.y = 0.0
        viewport.w = float<-this.active_width
        viewport.h = float<-this.active_height
        viewport.min_depth = 0.0
        viewport.max_depth = 1.0
        sdl.set_gpu_viewport(render_pass, const_ptr_of(viewport))

        var scissor = zero[sdl.Rect]
        scissor.x = 0
        scissor.y = 0
        scissor.w = int<-this.active_width
        scissor.h = int<-this.active_height
        sdl.set_gpu_scissor(render_pass, const_ptr_of(scissor))
        return true

    public editable function pass_end() -> void:
        if this.active_pass != null:
            let render_pass = this.active_pass else:
                fatal(c"render pass state is inconsistent")
            sdl.end_gpu_render_pass(render_pass)
        this.active_pass = null
        this.active_color_texture = null
        this.active_depth_texture = null
        this.active_command_buffer = null
        this.active_color_format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        this.active_depth_format = sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID
        this.active_has_depth = false
        this.active_width = 0u
        this.active_height = 0u

    public editable function draw_mesh(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        cache: ref[shaders_mod.ShaderCache],
        mesh: Mesh,
        material: Material,
        camera: camera_mod.Camera3D,
        model: mat4,
    ) -> void:
        if not this.ready:
            return
        let render_pass = this.active_pass else:
            return
        let cmd_buffer = this.active_command_buffer else:
            return
        let set_index = this.ensure_mesh_pipelines(
            device,
            cache,
            this.active_color_format,
            if this.active_has_depth: this.active_depth_format else: sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID,
            this.active_has_depth,
        )
        if set_index < 0:
            return
        let set_entry = this.mesh_pipelines.get(ptr_uint<-set_index) else:
            return
        let pipelines = unsafe: read(set_entry)
        let pipeline = if material.lit: pipelines.lit_pipeline else: pipelines.unlit_pipeline
        let resolved_pipeline = pipeline else:
            return
        let raw_vertex_buffer = resources.raw_buffer(mesh.vertex_buffer) else:
            return
        let raw_index_buffer = resources.raw_buffer(mesh.index_buffer) else:
            return
        let material_texture = if material.texture.raw_id() != 0ul:
            material.texture
        else:
            resources_mod.TEX_WHITE
        let material_sampler = if material.sampler.raw_id() != 0ul:
            material.sampler
        else:
            resources_mod.SAMPLER_LINEAR
        let raw_material_texture = resources.raw_texture(material_texture) else:
            return
        let raw_material_sampler = resources.raw_sampler(material_sampler) else:
            return

        let aspect = if this.active_height > 0u:
            float<-this.active_width / float<-this.active_height
        else:
            1.0
        let view_projection = camera.view_projection(aspect)
        var uniforms = MeshUniforms(model = model, view_proj = view_projection)
        sdl.push_gpu_vertex_uniform_data(
            cmd_buffer,
            0u,
            unsafe: const_ptr[void]<-const_ptr_of(uniforms),
            uint<-size_of (MeshUniforms),
        )
        var material_uniforms = make_material_uniforms(material)
        sdl.push_gpu_fragment_uniform_data(
            cmd_buffer,
            0u,
            unsafe: const_ptr[void]<-const_ptr_of(material_uniforms),
            uint<-size_of (MaterialUniforms),
        )

        sdl.bind_gpu_graphics_pipeline(render_pass, resolved_pipeline)
        var material_binding = zero[sdl.GPUTextureSamplerBinding]
        material_binding.texture = raw_material_texture
        material_binding.sampler = raw_material_sampler
        sdl.bind_gpu_fragment_samplers(render_pass, 0u, const_ptr_of(material_binding), 1u)
        var vertex_binding = zero[sdl.GPUBufferBinding]
        vertex_binding.buffer = raw_vertex_buffer
        vertex_binding.offset = 0u
        sdl.bind_gpu_vertex_buffers(render_pass, 0u, const_ptr_of(vertex_binding), 1u)
        var index_binding = zero[sdl.GPUBufferBinding]
        index_binding.buffer = raw_index_buffer
        index_binding.offset = 0u
        sdl.bind_gpu_index_buffer(
            render_pass,
            const_ptr_of(index_binding),
            sdl.GPUIndexElementSize.SDL_GPU_INDEXELEMENTSIZE_32BIT,
        )
        sdl.draw_gpu_indexed_primitives(render_pass, mesh.index_count, 1u, 0u, 0, 0u)

    public editable function draw_fullscreen_shader(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        cache: ref[shaders_mod.ShaderCache],
        shader_key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
        texture: handle_mod.Handle[resources_mod.Texture],
        sampler: handle_mod.Handle[resources_mod.Sampler],
    ) -> void:
        if not this.ready:
            return
        let render_pass = this.active_pass else:
            return
        let pipeline = this.ensure_fullscreen_pipeline(
            device,
            cache,
            shader_key,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
            this.active_color_format,
            if this.active_has_depth: this.active_depth_format else: sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID,
            this.active_has_depth,
        )
        let resolved_pipeline = pipeline else:
            return
        let raw_texture = resources.raw_texture(texture) else:
            return
        let raw_sampler = resources.raw_sampler(sampler) else:
            return
        var binding = zero[sdl.GPUTextureSamplerBinding]
        binding.texture = raw_texture
        binding.sampler = raw_sampler
        sdl.bind_gpu_graphics_pipeline(render_pass, resolved_pipeline)
        sdl.bind_gpu_fragment_samplers(render_pass, 0u, const_ptr_of(binding), 1u)
        sdl.draw_gpu_primitives(render_pass, 3u, 1u, 0u, 0u)

    public editable function create_compute_pipeline(
        device: ref[device_mod.GpuDevice],
        source: cstr,
        entrypoint: cstr,
    ) -> handle_mod.Handle[ComputePipelineResource]:
        let pipeline = shaders_mod.create_compute_pipeline_hlsl(device, source, entrypoint) else:
            return handle_mod.Handle[ComputePipelineResource].invalid()
        return this.compute_pipelines.insert(ComputePipelineResource(raw = pipeline))

    public editable function compute_begin(device: ref[device_mod.GpuDevice]) -> void:
        if not this.ready:
            return
        if this.active_pass != null:
            this.pass_end()
        if this.active_compute_pass != null:
            this.compute_end()
        if not device.is_open() or not device.has_swapchain():
            return
        let cmd_buffer = device.raw_command_buffer() else:
            return
        var dummy_texture = zero[sdl.GPUStorageTextureReadWriteBinding]
        var dummy_buffer = zero[sdl.GPUStorageBufferReadWriteBinding]
        let compute_pass = sdl.begin_gpu_compute_pass(
            cmd_buffer,
            const_ptr_of(dummy_texture),
            0u,
            const_ptr_of(dummy_buffer),
            0u,
        )
        this.active_compute_pass = compute_pass
        this.active_command_buffer = cmd_buffer

    public editable function compute_begin_with_buffers(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        buffers: const_span[handle_mod.Handle[resources_mod.Buffer]],
    ) -> void:
        if not this.ready:
            return
        if this.active_pass != null:
            this.pass_end()
        if this.active_compute_pass != null:
            this.compute_end()
        if not device.is_open() or not device.has_swapchain():
            return
        if buffers.len > MAX_COMPUTE_BINDINGS:
            fatal(c"compute_begin_with_buffers received too many buffers")
        let cmd_buffer = device.raw_command_buffer() else:
            return
        var bindings: array[sdl.GPUStorageBufferReadWriteBinding, 8]
        var index: ptr_uint = 0
        while index < buffers.len:
            let handle = buffers[index]
            let raw_buffer = resources.raw_buffer(handle) else:
                fatal(c"compute_begin_with_buffers received an invalid buffer handle")
            bindings[index].buffer = raw_buffer
            bindings[index].cycle = false
            index += 1
        var dummy_texture = zero[sdl.GPUStorageTextureReadWriteBinding]
        var dummy_buffer = zero[sdl.GPUStorageBufferReadWriteBinding]
        var binding_pointer = const_ptr_of(dummy_buffer)
        if buffers.len > 0:
            binding_pointer = const_ptr_of(bindings[0])
        let compute_pass = sdl.begin_gpu_compute_pass(
            cmd_buffer,
            const_ptr_of(dummy_texture),
            0u,
            binding_pointer,
            uint<-buffers.len,
        )
        this.active_compute_pass = compute_pass
        this.active_command_buffer = cmd_buffer

    public editable function compute_bind_pipeline(
        pipeline_handle: handle_mod.Handle[ComputePipelineResource],
    ) -> void:
        let compute_pass = this.active_compute_pass else:
            return
        let entry = this.compute_pipelines.get(pipeline_handle) else:
            return
        let raw_pipeline = unsafe: read(entry).raw else:
            return
        sdl.bind_gpu_compute_pipeline(compute_pass, raw_pipeline)

    public editable function compute_bind_storage_buffers(
        resources: ref[resources_mod.Resources],
        first_slot: uint,
        buffers: const_span[handle_mod.Handle[resources_mod.Buffer]],
    ) -> void:
        let compute_pass = this.active_compute_pass else:
            return
        if buffers.len == 0:
            return
        if buffers.len > MAX_COMPUTE_BINDINGS:
            fatal(c"compute_bind_storage_buffers received too many buffers")
        var raw_buffers: array[ptr[sdl.GPUBuffer], 8]
        var index: ptr_uint = 0
        while index < buffers.len:
            let raw_buffer = resources.raw_buffer(buffers[index]) else:
                fatal(c"compute_bind_storage_buffers received an invalid buffer handle")
            raw_buffers[index] = raw_buffer
            index += 1
        sdl.bind_gpu_compute_storage_buffers(
            compute_pass,
            first_slot,
            const_ptr_of(raw_buffers[0]),
            uint<-buffers.len,
        )

    public editable function compute_bind_storage_texture(
        resources: ref[resources_mod.Resources],
        first_slot: uint,
        texture: handle_mod.Handle[resources_mod.Texture],
    ) -> void:
        let compute_pass = this.active_compute_pass else:
            return
        let raw_texture = resources.raw_texture(texture) else:
            return
        var raw_textures: array[ptr[sdl.GPUTexture], 1]
        raw_textures[0] = raw_texture
        sdl.bind_gpu_compute_storage_textures(
            compute_pass,
            first_slot,
            const_ptr_of(raw_textures[0]),
            1u,
        )

    public function compute_push_uniform(slot: uint, data: const_span[ubyte]) -> void:
        if this.active_compute_pass == null:
            return
        let cmd_buffer = this.active_command_buffer else:
            return
        if data.len == 0:
            return
        sdl.push_gpu_compute_uniform_data(
            cmd_buffer,
            slot,
            unsafe: const_ptr[void]<-data.data,
            uint<-data.len,
        )

    public function compute_dispatch(x: uint, y: uint, z: uint) -> void:
        let compute_pass = this.active_compute_pass else:
            return
        sdl.dispatch_gpu_compute(compute_pass, x, y, z)

    public editable function compute_end() -> void:
        let compute_pass = this.active_compute_pass else:
            return
        sdl.end_gpu_compute_pass(compute_pass)
        this.active_compute_pass = null
        if this.active_pass == null:
            this.active_command_buffer = null
