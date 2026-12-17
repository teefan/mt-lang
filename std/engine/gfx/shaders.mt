## Shader compilation through `std.shadercross`, reflection metadata helpers,
## and the built-in 2D instanced shader source.
##
## HLSL is compiled to SPIR-V with SDL_shadercross and then to the active GPU
## backend's `SDL_GPUShader` via `compile_graphics_shader_from_spirv`. Compiled
## shader handles are cached by key in `ShaderCache`.

import std.engine.gfx.device as device_mod
import std.sdl3 as sdl
import std.shadercross as sc
import std.vec as vec

public const SPRITE2D_SHADER_KEY: ulong = 0x5350524954453244

public const SPRITE2D_VERTEX_ENTRY: cstr = c"main"
public const SPRITE2D_FRAGMENT_ENTRY: cstr = c"main"

public const SPRITE2D_VERTEX_HLSL: cstr = (
    c"cbuffer Frame : register(b0, space1)\n"
    c"{\n"
    c"    float4x4 view_proj;\n"
    c"};\n"
    c"struct VSInput\n"
    c"{\n"
    c"    float2 position : TEXCOORD0;\n"
    c"    float2 size : TEXCOORD1;\n"
    c"    float rotation : TEXCOORD2;\n"
    c"    float4 uv_rect : TEXCOORD3;\n"
    c"    float4 color : TEXCOORD4;\n"
    c"    float2 pivot : TEXCOORD5;\n"
    c"};\n"
    c"struct VSOutput\n"
    c"{\n"
    c"    float4 color : TEXCOORD0;\n"
    c"    float2 uv : TEXCOORD1;\n"
    c"    float4 position : SV_Position;\n"
    c"};\n"
    c"VSOutput main(VSInput input, uint vertex_id : SV_VertexID)\n"
    c"{\n"
    c"    static const float2 corners[6] = {\n"
    c"        float2(0.0, 0.0), float2(1.0, 0.0), float2(1.0, 1.0),\n"
    c"        float2(0.0, 0.0), float2(1.0, 1.0), float2(0.0, 1.0)\n"
    c"    };\n"
    c"    float2 corner = corners[vertex_id];\n"
    c"    float2 local = (corner - input.pivot) * input.size;\n"
    c"    float c = cos(input.rotation);\n"
    c"    float s = sin(input.rotation);\n"
    c"    float2 rotated = float2(local.x * c - local.y * s, local.x * s + local.y * c);\n"
    c"    float2 world = input.position + rotated;\n"
    c"    VSOutput output;\n"
    c"    output.position = mul(view_proj, float4(world, 0.0, 1.0));\n"
    c"    output.uv = float2(\n"
    c"        lerp(input.uv_rect.x, input.uv_rect.z, corner.x),\n"
    c"        lerp(input.uv_rect.y, input.uv_rect.w, corner.y)\n"
    c"    );\n"
    c"    output.color = input.color;\n"
    c"    return output;\n"
    c"}\n"
)

public const SPRITE2D_FRAGMENT_HLSL: cstr = (
    c"Texture2D<float4> tex : register(t0, space2);\n"
    c"SamplerState samp : register(s0, space2);\n"
    c"struct PSInput\n"
    c"{\n"
    c"    float4 color : TEXCOORD0;\n"
    c"    float2 uv : TEXCOORD1;\n"
    c"};\n"
    c"float4 main(PSInput input) : SV_Target0\n"
    c"{\n"
    c"    return tex.Sample(samp, input.uv) * input.color;\n"
    c"}\n"
)

public struct ShaderPair:
    vertex: ptr[sdl.GPUShader]?
    fragment: ptr[sdl.GPUShader]?

public const MESH3D_LIT_SHADER_KEY: ulong = 0x4D45534833444C54
public const MESH3D_UNLIT_SHADER_KEY: ulong = 0x4D4553483344554E

public const MESH3D_VERTEX_ENTRY: cstr = c"main"
public const MESH3D_LIT_FRAGMENT_ENTRY: cstr = c"main"
public const MESH3D_UNLIT_FRAGMENT_ENTRY: cstr = c"main"

public const MESH3D_VERTEX_HLSL: cstr = (
    c"cbuffer Object : register(b0, space1)\n"
    c"{\n"
    c"    float4x4 model;\n"
    c"    float4x4 view_proj;\n"
    c"};\n"
    c"struct VSInput\n"
    c"{\n"
    c"    float3 position : TEXCOORD0;\n"
    c"    float3 normal : TEXCOORD1;\n"
    c"    float2 uv : TEXCOORD2;\n"
    c"};\n"
    c"struct VSOutput\n"
    c"{\n"
    c"    float3 normal : TEXCOORD0;\n"
    c"    float2 uv : TEXCOORD1;\n"
    c"    float3 world_pos : TEXCOORD2;\n"
    c"    float4 position : SV_Position;\n"
    c"};\n"
    c"VSOutput main(VSInput input)\n"
    c"{\n"
    c"    float4 world = mul(model, float4(input.position, 1.0));\n"
    c"    VSOutput output;\n"
    c"    output.position = mul(view_proj, world);\n"
    c"    output.normal = mul((float3x3)model, input.normal);\n"
    c"    output.uv = input.uv;\n"
    c"    output.world_pos = world.xyz;\n"
    c"    return output;\n"
    c"}\n"
)

public const MESH3D_LIT_FRAGMENT_HLSL: cstr = (
    c"Texture2D<float4> base_tex : register(t0, space2);\n"
    c"SamplerState base_sampler : register(s0, space2);\n"
    c"cbuffer Material : register(b0, space3)\n"
    c"{\n"
    c"    float4 base_color;\n"
    c"    float4 light;\n"
    c"};\n"
    c"struct PSInput\n"
    c"{\n"
    c"    float3 normal : TEXCOORD0;\n"
    c"    float2 uv : TEXCOORD1;\n"
    c"    float3 world_pos : TEXCOORD2;\n"
    c"};\n"
    c"float4 main(PSInput input) : SV_Target0\n"
    c"{\n"
    c"    float3 n = normalize(input.normal);\n"
    c"    float diffuse = saturate(dot(n, normalize(light.xyz)));\n"
    c"    float shade = 0.25 + 0.75 * diffuse * light.w;\n"
    c"    float4 texel = base_tex.Sample(base_sampler, input.uv);\n"
    c"    return float4(base_color.rgb * shade, base_color.a) * texel;\n"
    c"}\n"
)

public const MESH3D_UNLIT_FRAGMENT_HLSL: cstr = (
    c"Texture2D<float4> base_tex : register(t0, space2);\n"
    c"SamplerState base_sampler : register(s0, space2);\n"
    c"cbuffer Material : register(b0, space3)\n"
    c"{\n"
    c"    float4 base_color;\n"
    c"    float4 light;\n"
    c"};\n"
    c"struct PSInput\n"
    c"{\n"
    c"    float3 normal : TEXCOORD0;\n"
    c"    float2 uv : TEXCOORD1;\n"
    c"    float3 world_pos : TEXCOORD2;\n"
    c"};\n"
    c"float4 main(PSInput input) : SV_Target0\n"
    c"{\n"
    c"    float4 texel = base_tex.Sample(base_sampler, input.uv);\n"
    c"    return base_color * texel;\n"
    c"}\n"
)

public const FULLSCREEN_VERTEX_ENTRY: cstr = c"main"

public const FULLSCREEN_VERTEX_HLSL: cstr = (
    c"struct VSOutput\n"
    c"{\n"
    c"    float2 uv : TEXCOORD0;\n"
    c"    float4 position : SV_Position;\n"
    c"};\n"
    c"VSOutput main(uint vertex_id : SV_VertexID)\n"
    c"{\n"
    c"    float2 pos;\n"
    c"    if (vertex_id == 1)\n"
    c"    {\n"
    c"        pos = float2(3.0, -1.0);\n"
    c"    }\n"
    c"    else if (vertex_id == 2)\n"
    c"    {\n"
    c"        pos = float2(-1.0, 3.0);\n"
    c"    }\n"
    c"    else\n"
    c"    {\n"
    c"        pos = float2(-1.0, -1.0);\n"
    c"    }\n"
    c"    VSOutput output;\n"
    c"    output.position = float4(pos, 0.0, 1.0);\n"
    c"    output.uv = float2((pos.x + 1.0) * 0.5, (1.0 - pos.y) * 0.5);\n"
    c"    return output;\n"
    c"}\n"
)

public struct ShaderResourceCounts:
    samplers: uint
    storage_textures: uint
    storage_buffers: uint
    uniform_buffers: uint

public const MAX_SHADER_IO_VARS: ptr_uint = 16
public const SHADER_IO_NAME_BYTES: ptr_uint = 64

public struct ShaderIOVar:
    name: array[char, 64]
    name_len: ptr_uint
    location: uint
    vector_type: int
    vector_size: uint


extending ShaderIOVar:
    public function name_str() -> str:
        let data = this.name.as_span()
        unsafe:
            return str(data = data.data, len = this.name_len)

public struct ShaderReflection:
    resources: ShaderResourceCounts
    num_inputs: uint
    num_outputs: uint
    inputs: array[ShaderIOVar, 16]
    outputs: array[ShaderIOVar, 16]

public struct ComputeShaderReflection:
    samplers: uint
    readonly_storage_textures: uint
    readonly_storage_buffers: uint
    readwrite_storage_textures: uint
    readwrite_storage_buffers: uint
    uniform_buffers: uint
    threadcount_x: uint
    threadcount_y: uint
    threadcount_z: uint

public struct ShaderCacheEntry:
    key: ulong
    pair: ShaderPair

public struct ShaderCache:
    entries: vec.Vec[ShaderCacheEntry]


function release_single_shader(raw_device: ptr[sdl.GPUDevice], shader: ptr[sdl.GPUShader]?) -> void:
    let resolved = shader else:
        return
    sdl.release_gpu_shader(raw_device, resolved)


function release_shader_pair(raw_device: ptr[sdl.GPUDevice], pair: ShaderPair) -> void:
    release_single_shader(raw_device, pair.vertex)
    release_single_shader(raw_device, pair.fragment)


function compile_stage(
    raw_device: ptr[sdl.GPUDevice],
    source: cstr,
    entrypoint: cstr,
    stage: sc.ShaderStage,
    resource_info: sc.GraphicsShaderResourceInfo,
) -> ptr[sdl.GPUShader]?:
    var hlsl = zero[sc.HLSL_Info]
    hlsl.source = source
    hlsl.entrypoint = entrypoint
    hlsl.include_dir = c""
    hlsl.defines = zero[ptr[sc.HLSL_Define]]
    hlsl.shader_stage = stage
    hlsl.props = 0u

    var bytecode_size: ptr_uint = 0
    let compiled = sc.compile_spirv_from_hlsl(const_ptr_of(hlsl), ptr_of(bytecode_size)) else:
        return null
    if bytecode_size == 0:
        sdl.free(compiled)
        return null

    var spirv = zero[sc.SPIRV_Info]
    spirv.bytecode = unsafe: const_ptr[ubyte]<-compiled
    spirv.bytecode_size = bytecode_size
    spirv.entrypoint = entrypoint
    spirv.shader_stage = stage
    spirv.props = 0u

    let shader = sc.compile_graphics_shader_from_spirv(
        raw_device,
        const_ptr_of(spirv),
        const_ptr_of(resource_info),
        0u,
    ) else:
        sdl.free(compiled)
        return null
    sdl.free(compiled)
    return shader


function compile_graphics_hlsl(
    device: ref[device_mod.GpuDevice],
    vertex_source: cstr,
    vertex_entrypoint: cstr,
    fragment_source: cstr,
    fragment_entrypoint: cstr,
    vertex_resources: sc.GraphicsShaderResourceInfo,
    fragment_resources: sc.GraphicsShaderResourceInfo,
) -> Option[ShaderPair]:
    if not device.is_open():
        return Option[ShaderPair].none
    let raw_device = device.raw_device() else:
        return Option[ShaderPair].none
    if not sc.init():
        return Option[ShaderPair].none
    let vertex_shader = compile_stage(
        raw_device,
        vertex_source,
        vertex_entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_VERTEX,
        vertex_resources,
    ) else:
        sc.quit()
        return Option[ShaderPair].none
    let fragment_shader = compile_stage(
        raw_device,
        fragment_source,
        fragment_entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_FRAGMENT,
        fragment_resources,
    ) else:
        release_single_shader(raw_device, vertex_shader)
        sc.quit()
        return Option[ShaderPair].none
    sc.quit()
    return Option[ShaderPair].some(value = ShaderPair(
        vertex = vertex_shader,
        fragment = fragment_shader,
    ))


struct SpirvCompiled:
    data: ptr[void]
    size: ptr_uint


function compile_hlsl_spirv(source: cstr, entrypoint: cstr, stage: sc.ShaderStage) -> Option[SpirvCompiled]:
    var hlsl = zero[sc.HLSL_Info]
    hlsl.source = source
    hlsl.entrypoint = entrypoint
    hlsl.include_dir = c""
    hlsl.defines = zero[ptr[sc.HLSL_Define]]
    hlsl.shader_stage = stage
    hlsl.props = 0u
    var bytecode_size: ptr_uint = 0
    let compiled = sc.compile_spirv_from_hlsl(const_ptr_of(hlsl), ptr_of(bytecode_size)) else:
        return Option[SpirvCompiled].none
    if bytecode_size == 0:
        sdl.free(compiled)
        return Option[SpirvCompiled].none
    return Option[SpirvCompiled].some(value = SpirvCompiled(data = compiled, size = bytecode_size))


function copy_io_name(source: ptr[char], destination: ptr[char], capacity: ptr_uint) -> ptr_uint:
    var length: ptr_uint = 0
    while length + 1 < capacity:
        let value = unsafe: read(source + length)
        if value == zero[char]:
            break
        unsafe: read(destination + length) = value
        length += 1
    unsafe: read(destination + length) = zero[char]
    return length


function reflect_graphics_spirv_raw(
    bytecode: const_ptr[ubyte],
    bytecode_size: ptr_uint,
) -> Option[ShaderReflection]:
    let metadata = sc.reflect_graphics_spirv(bytecode, bytecode_size, 0u) else:
        return Option[ShaderReflection].none
    let reflected = unsafe: read(metadata)
    var result = zero[ShaderReflection]
    result.resources = ShaderResourceCounts(
        samplers = reflected.resource_info.num_samplers,
        storage_textures = reflected.resource_info.num_storage_textures,
        storage_buffers = reflected.resource_info.num_storage_buffers,
        uniform_buffers = reflected.resource_info.num_uniform_buffers,
    )
    result.num_inputs = reflected.num_inputs
    result.num_outputs = reflected.num_outputs
    let input_count = if reflected.num_inputs < MAX_SHADER_IO_VARS:
        reflected.num_inputs
    else:
        MAX_SHADER_IO_VARS
    var index: ptr_uint = 0
    while index < input_count:
        let source = unsafe: read(reflected.inputs + index)
        var info = zero[ShaderIOVar]
        info.location = source.location
        info.vector_type = int<-source.vector_type
        info.vector_size = source.vector_size
        info.name_len = copy_io_name(
            source.name,
            ptr_of(info.name[0]),
            SHADER_IO_NAME_BYTES,
        )
        result.inputs[index] = info
        index += 1
    let output_count = if reflected.num_outputs < MAX_SHADER_IO_VARS:
        reflected.num_outputs
    else:
        MAX_SHADER_IO_VARS
    index = 0
    while index < output_count:
        let source = unsafe: read(reflected.outputs + index)
        var info = zero[ShaderIOVar]
        info.location = source.location
        info.vector_type = int<-source.vector_type
        info.vector_size = source.vector_size
        info.name_len = copy_io_name(
            source.name,
            ptr_of(info.name[0]),
            SHADER_IO_NAME_BYTES,
        )
        result.outputs[index] = info
        index += 1
    sdl.free(unsafe: ptr[void]<-metadata)
    return Option[ShaderReflection].some(value = result)


public function reflect_graphics_spirv_bytes(bytecode: const_span[ubyte]) -> Option[ShaderReflection]:
    if bytecode.len == 0:
        return Option[ShaderReflection].none
    return reflect_graphics_spirv_raw(bytecode.data, bytecode.len)


public function reflect_hlsl_graphics(
    source: cstr,
    entrypoint: cstr,
    stage: sc.ShaderStage,
) -> Option[ShaderReflection]:
    if not sc.init():
        return Option[ShaderReflection].none
    let compiled = compile_hlsl_spirv(source, entrypoint, stage) else:
        sc.quit()
        return Option[ShaderReflection].none
    let reflection = reflect_graphics_spirv_raw(
        unsafe: const_ptr[ubyte]<-compiled.data,
        compiled.size,
    )
    sdl.free(compiled.data)
    sc.quit()
    return reflection


public function reflect_hlsl_compute(
    source: cstr,
    entrypoint: cstr,
) -> Option[ComputeShaderReflection]:
    if not sc.init():
        return Option[ComputeShaderReflection].none
    let compiled = compile_hlsl_spirv(
        source,
        entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_COMPUTE,
    ) else:
        sc.quit()
        return Option[ComputeShaderReflection].none
    let metadata = sc.reflect_compute_spirv(
        unsafe: const_ptr[ubyte]<-compiled.data,
        compiled.size,
        0u,
    ) else:
        sdl.free(compiled.data)
        sc.quit()
        return Option[ComputeShaderReflection].none
    let reflected = unsafe: read(metadata)
    let result = ComputeShaderReflection(
        samplers = reflected.num_samplers,
        readonly_storage_textures = reflected.num_readonly_storage_textures,
        readonly_storage_buffers = reflected.num_readonly_storage_buffers,
        readwrite_storage_textures = reflected.num_readwrite_storage_textures,
        readwrite_storage_buffers = reflected.num_readwrite_storage_buffers,
        uniform_buffers = reflected.num_uniform_buffers,
        threadcount_x = reflected.threadcount_x,
        threadcount_y = reflected.threadcount_y,
        threadcount_z = reflected.threadcount_z,
    )
    sdl.free(compiled.data)
    sdl.free(unsafe: ptr[void]<-metadata)
    sc.quit()
    return Option[ComputeShaderReflection].some(value = result)


function resource_info_from_counts(counts: ShaderResourceCounts) -> sc.GraphicsShaderResourceInfo:
    var info = zero[sc.GraphicsShaderResourceInfo]
    info.num_samplers = counts.samplers
    info.num_storage_textures = counts.storage_textures
    info.num_storage_buffers = counts.storage_buffers
    info.num_uniform_buffers = counts.uniform_buffers
    return info


function create_backend_shader_from_spirv(
    raw_device: ptr[sdl.GPUDevice],
    bytecode: const_ptr[ubyte],
    bytecode_size: ptr_uint,
    entrypoint: cstr,
    stage: sc.ShaderStage,
    resource_info: sc.GraphicsShaderResourceInfo,
) -> ptr[sdl.GPUShader]?:
    var spirv = zero[sc.SPIRV_Info]
    spirv.bytecode = bytecode
    spirv.bytecode_size = bytecode_size
    spirv.entrypoint = entrypoint
    spirv.shader_stage = stage
    spirv.props = 0u
    let shader = sc.compile_graphics_shader_from_spirv(
        raw_device,
        const_ptr_of(spirv),
        const_ptr_of(resource_info),
        0u,
    ) else:
        return null
    return shader


function compile_stage_auto(
    raw_device: ptr[sdl.GPUDevice],
    source: cstr,
    entrypoint: cstr,
    stage: sc.ShaderStage,
) -> ptr[sdl.GPUShader]?:
    let compiled = compile_hlsl_spirv(source, entrypoint, stage) else:
        return null
    let reflection = reflect_graphics_spirv_raw(
        unsafe: const_ptr[ubyte]<-compiled.data,
        compiled.size,
    ) else:
        sdl.free(compiled.data)
        return null
    let resource_info = resource_info_from_counts(reflection.resources)
    let shader = create_backend_shader_from_spirv(
        raw_device,
        unsafe: const_ptr[ubyte]<-compiled.data,
        compiled.size,
        entrypoint,
        stage,
        resource_info,
    )
    sdl.free(compiled.data)
    return shader


public function compile_hlsl_program_auto(
    device: ref[device_mod.GpuDevice],
    vertex_source: cstr,
    vertex_entrypoint: cstr,
    fragment_source: cstr,
    fragment_entrypoint: cstr,
) -> Option[ShaderPair]:
    if not device.is_open():
        return Option[ShaderPair].none
    let raw_device = device.raw_device() else:
        return Option[ShaderPair].none
    if not sc.init():
        return Option[ShaderPair].none
    let vertex_shader = compile_stage_auto(
        raw_device,
        vertex_source,
        vertex_entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_VERTEX,
    ) else:
        sc.quit()
        return Option[ShaderPair].none
    let fragment_shader = compile_stage_auto(
        raw_device,
        fragment_source,
        fragment_entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_FRAGMENT,
    ) else:
        release_single_shader(raw_device, vertex_shader)
        sc.quit()
        return Option[ShaderPair].none
    sc.quit()
    return Option[ShaderPair].some(value = ShaderPair(
        vertex = vertex_shader,
        fragment = fragment_shader,
    ))


public function compile_spirv_graphics_program(
    device: ref[device_mod.GpuDevice],
    vertex_bytecode: const_span[ubyte],
    vertex_entrypoint: cstr,
    fragment_bytecode: const_span[ubyte],
    fragment_entrypoint: cstr,
) -> Option[ShaderPair]:
    if not device.is_open():
        return Option[ShaderPair].none
    let raw_device = device.raw_device() else:
        return Option[ShaderPair].none
    if vertex_bytecode.len == 0 or fragment_bytecode.len == 0:
        return Option[ShaderPair].none
    if not sc.init():
        return Option[ShaderPair].none
    let vertex_reflection = reflect_graphics_spirv_bytes(vertex_bytecode) else:
        sc.quit()
        return Option[ShaderPair].none
    let fragment_reflection = reflect_graphics_spirv_bytes(fragment_bytecode) else:
        sc.quit()
        return Option[ShaderPair].none
    let vertex_shader = create_backend_shader_from_spirv(
        raw_device,
        vertex_bytecode.data,
        vertex_bytecode.len,
        vertex_entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_VERTEX,
        resource_info_from_counts(vertex_reflection.resources),
    ) else:
        sc.quit()
        return Option[ShaderPair].none
    let fragment_shader = create_backend_shader_from_spirv(
        raw_device,
        fragment_bytecode.data,
        fragment_bytecode.len,
        fragment_entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_FRAGMENT,
        resource_info_from_counts(fragment_reflection.resources),
    ) else:
        release_single_shader(raw_device, vertex_shader)
        sc.quit()
        return Option[ShaderPair].none
    sc.quit()
    return Option[ShaderPair].some(value = ShaderPair(
        vertex = vertex_shader,
        fragment = fragment_shader,
    ))


public function create_compute_pipeline_hlsl(
    device: ref[device_mod.GpuDevice],
    source: cstr,
    entrypoint: cstr,
) -> ptr[sdl.GPUComputePipeline]?:
    if not device.is_open():
        return null
    let raw_device = device.raw_device() else:
        return null
    if not sc.init():
        return null
    let compiled = compile_hlsl_spirv(
        source,
        entrypoint,
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_COMPUTE,
    ) else:
        sc.quit()
        return null
    let metadata = sc.reflect_compute_spirv(
        unsafe: const_ptr[ubyte]<-compiled.data,
        compiled.size,
        0u,
    ) else:
        sdl.free(compiled.data)
        sc.quit()
        return null
    var spirv = zero[sc.SPIRV_Info]
    spirv.bytecode = unsafe: const_ptr[ubyte]<-compiled.data
    spirv.bytecode_size = compiled.size
    spirv.entrypoint = entrypoint
    spirv.shader_stage = sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_COMPUTE
    spirv.props = 0u
    let pipeline = sc.compile_compute_pipeline_from_spirv(
        raw_device,
        const_ptr_of(spirv),
        metadata,
        0u,
    ) else:
        sdl.free(compiled.data)
        sdl.free(unsafe: ptr[void]<-metadata)
        sc.quit()
        return null
    sdl.free(compiled.data)
    sdl.free(unsafe: ptr[void]<-metadata)
    sc.quit()
    return pipeline


extending ShaderCache:
    public static function create() -> ShaderCache:
        return ShaderCache(entries = vec.Vec[ShaderCacheEntry].create())

    public editable function release(device: ref[device_mod.GpuDevice]) -> void:
        if device.is_open():
            let raw_device = device.raw_device() else:
                fatal(c"shader cache release requires an open gpu device")
            var index: ptr_uint = 0
            while index < this.entries.len():
                let entry = this.entries.get(index) else:
                    break
                let cached = unsafe: read(entry)
                release_shader_pair(raw_device, cached.pair)
                index += 1
        this.entries.release()

    public function find(key: ulong) -> Option[ShaderPair]:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry = this.entries.get(index) else:
                break
            let cached = unsafe: read(entry)
            if cached.key == key:
                return Option[ShaderPair].some(value = cached.pair)
            index += 1
        return Option[ShaderPair].none

    public editable function get_or_compile_graphics(
        device: ref[device_mod.GpuDevice],
        key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
        vertex_resources: sc.GraphicsShaderResourceInfo,
        fragment_resources: sc.GraphicsShaderResourceInfo,
    ) -> Option[ShaderPair]:
        let existing = this.find(key)
        match existing:
            Option.some as payload:
                return Option[ShaderPair].some(value = payload.value)
            Option.none:
                pass
        let pair = compile_graphics_hlsl(
            device,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
            vertex_resources,
            fragment_resources,
        ) else:
            return Option[ShaderPair].none
        this.entries.push(ShaderCacheEntry(key = key, pair = pair))
        return Option[ShaderPair].some(value = pair)

    public editable function get_sprite2d(device: ref[device_mod.GpuDevice]) -> Option[ShaderPair]:
        var vertex_resources = zero[sc.GraphicsShaderResourceInfo]
        vertex_resources.num_uniform_buffers = 1u
        var fragment_resources = zero[sc.GraphicsShaderResourceInfo]
        fragment_resources.num_samplers = 1u
        return this.get_or_compile_graphics(
            device,
            SPRITE2D_SHADER_KEY,
            SPRITE2D_VERTEX_HLSL,
            SPRITE2D_VERTEX_ENTRY,
            SPRITE2D_FRAGMENT_HLSL,
            SPRITE2D_FRAGMENT_ENTRY,
            vertex_resources,
            fragment_resources,
        )

    public editable function get_or_compile_hlsl(
        device: ref[device_mod.GpuDevice],
        key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
    ) -> Option[ShaderPair]:
        let existing = this.find(key)
        match existing:
            Option.some as payload:
                return Option[ShaderPair].some(value = payload.value)
            Option.none:
                pass
        let pair = compile_hlsl_program_auto(
            device,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
        ) else:
            return Option[ShaderPair].none
        this.entries.push(ShaderCacheEntry(key = key, pair = pair))
        return Option[ShaderPair].some(value = pair)

    public editable function replace_pair(
        device: ref[device_mod.GpuDevice],
        key: ulong,
        pair: ShaderPair,
    ) -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry = this.entries.get(index) else:
                break
            if unsafe: read(entry).key == key:
                if device.is_open():
                    let raw_device = device.raw_device() else:
                        break
                    release_shader_pair(raw_device, unsafe: read(entry).pair)
                unsafe: read(entry).pair = pair
                return
            index += 1
        this.entries.push(ShaderCacheEntry(key = key, pair = pair))

    public editable function invalidate(device: ref[device_mod.GpuDevice], key: ulong) -> bool:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry = this.entries.get(index) else:
                break
            let cached = unsafe: read(entry)
            if cached.key == key:
                if device.is_open():
                    let raw_device = device.raw_device() else:
                        fatal(c"shader cache invalidation requires an open gpu device")
                    release_shader_pair(raw_device, cached.pair)
                let _ = this.entries.swap_remove(index)
                return true
            index += 1
        return false

    public editable function reload_hlsl(
        device: ref[device_mod.GpuDevice],
        key: ulong,
        vertex_source: cstr,
        vertex_entrypoint: cstr,
        fragment_source: cstr,
        fragment_entrypoint: cstr,
    ) -> Option[ShaderPair]:
        let pair = compile_hlsl_program_auto(
            device,
            vertex_source,
            vertex_entrypoint,
            fragment_source,
            fragment_entrypoint,
        ) else:
            return Option[ShaderPair].none
        this.replace_pair(device, key, pair)
        return Option[ShaderPair].some(value = pair)

    public editable function get_mesh3d_lit(device: ref[device_mod.GpuDevice]) -> Option[ShaderPair]:
        var vertex_resources = zero[sc.GraphicsShaderResourceInfo]
        vertex_resources.num_uniform_buffers = 1u
        var fragment_resources = zero[sc.GraphicsShaderResourceInfo]
        fragment_resources.num_uniform_buffers = 1u
        fragment_resources.num_samplers = 1u
        return this.get_or_compile_graphics(
            device,
            MESH3D_LIT_SHADER_KEY,
            MESH3D_VERTEX_HLSL,
            MESH3D_VERTEX_ENTRY,
            MESH3D_LIT_FRAGMENT_HLSL,
            MESH3D_LIT_FRAGMENT_ENTRY,
            vertex_resources,
            fragment_resources,
        )

    public editable function get_mesh3d_unlit(device: ref[device_mod.GpuDevice]) -> Option[ShaderPair]:
        var vertex_resources = zero[sc.GraphicsShaderResourceInfo]
        vertex_resources.num_uniform_buffers = 1u
        var fragment_resources = zero[sc.GraphicsShaderResourceInfo]
        fragment_resources.num_uniform_buffers = 1u
        fragment_resources.num_samplers = 1u
        return this.get_or_compile_graphics(
            device,
            MESH3D_UNLIT_SHADER_KEY,
            MESH3D_VERTEX_HLSL,
            MESH3D_VERTEX_ENTRY,
            MESH3D_UNLIT_FRAGMENT_HLSL,
            MESH3D_UNLIT_FRAGMENT_ENTRY,
            vertex_resources,
            fragment_resources,
        )
