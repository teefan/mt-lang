## Arena-backed, sort-keyed auto-batching 2D renderer (`DrawCmd2D`,
## `SortKey64`), instance packing through the transfer ring, and contiguous
## draw-run submission.

import std.engine.gfx.camera as camera_mod
import std.engine.gfx.device as device_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.types as types_mod
import std.encoding as encoding
import std.math as math
import std.mem.arena as arena_mod
import std.sdl3 as sdl
import std.vec as vec

public type SortKey64 = ulong

public const SORTKEY_PASS_SHIFT: uint = 60u
public const SORTKEY_LAYER_SHIFT: uint = 52u
public const SORTKEY_BLEND_SHIFT: uint = 49u
public const SORTKEY_TEXTURE_SHIFT: uint = 33u
public const SORTKEY_MATERIAL_SHIFT: uint = 20u
public const SORTKEY_ORDER_SHIFT: uint = 0u

public const SORTKEY_PASS_MASK: ulong = 0xF
public const SORTKEY_LAYER_MASK: ulong = 0xFF
public const SORTKEY_BLEND_MASK: ulong = 0x7
public const SORTKEY_TEXTURE_MASK: ulong = 0xFFFF
public const SORTKEY_MATERIAL_MASK: ulong = 0x1FFF
public const SORTKEY_ORDER_MASK: ulong = 0xFFFFF

public const BLEND_ALPHA: uint = 0u
public const BLEND_ADDITIVE: uint = 1u
public const BLEND_MULTIPLY: uint = 2u
public const BLEND_NONE: uint = 3u

public const SPRITE_INSTANCE_BYTES: uint = 48u
public const DEFAULT_MAX_COMMANDS: ptr_uint = 65536
public const CIRCLE_TEXTURE_SIZE: uint = 64u
public const CIRCLE_PIXEL_BYTES: ptr_uint = 16384


public function pack_sort_key(
    pass_id: uint,
    layer: uint,
    blend_mode: uint,
    texture_slot: uint,
    material_id: uint,
    order: uint,
) -> SortKey64:
    return (
        ((ulong<-pass_id & SORTKEY_PASS_MASK) << SORTKEY_PASS_SHIFT)
        | ((ulong<-layer & SORTKEY_LAYER_MASK) << SORTKEY_LAYER_SHIFT)
        | ((ulong<-blend_mode & SORTKEY_BLEND_MASK) << SORTKEY_BLEND_SHIFT)
        | ((ulong<-texture_slot & SORTKEY_TEXTURE_MASK) << SORTKEY_TEXTURE_SHIFT)
        | ((ulong<-material_id & SORTKEY_MATERIAL_MASK) << SORTKEY_MATERIAL_SHIFT)
        | (ulong<-order & SORTKEY_ORDER_MASK)
    )


public function sort_key_pass(key: SortKey64) -> uint:
    return uint<-((key >> SORTKEY_PASS_SHIFT) & SORTKEY_PASS_MASK)


public function sort_key_layer(key: SortKey64) -> uint:
    return uint<-((key >> SORTKEY_LAYER_SHIFT) & SORTKEY_LAYER_MASK)


public function sort_key_blend(key: SortKey64) -> uint:
    return uint<-((key >> SORTKEY_BLEND_SHIFT) & SORTKEY_BLEND_MASK)


public function sort_key_texture(key: SortKey64) -> uint:
    return uint<-((key >> SORTKEY_TEXTURE_SHIFT) & SORTKEY_TEXTURE_MASK)


public function sort_key_material(key: SortKey64) -> uint:
    return uint<-((key >> SORTKEY_MATERIAL_SHIFT) & SORTKEY_MATERIAL_MASK)


public function sort_key_order(key: SortKey64) -> uint:
    return uint<-((key >> SORTKEY_ORDER_SHIFT) & SORTKEY_ORDER_MASK)


public function pack_color(color: types_mod.Color) -> uint:
    return (
        uint<-color.r
        | (uint<-color.g << 8)
        | (uint<-color.b << 16)
        | (uint<-color.a << 24)
    )

public struct SpriteInstance:
    position: vec2
    size: vec2
    rotation: float
    uv_rect: vec4
    color: uint
    pivot: vec2

public struct DrawCmd2D:
    sort_key: SortKey64
    instance: SpriteInstance
    scissor: types_mod.Rect

public struct SpriteDesc:
    position: vec2
    size: vec2
    rotation: float
    uv: vec4
    color: types_mod.Color
    pivot: vec2
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint


extending SpriteDesc:
    public static function create() -> SpriteDesc:
        return SpriteDesc(
            position = vec2(x = 0.0, y = 0.0),
            size = vec2(x = 0.0, y = 0.0),
            rotation = 0.0,
            uv = vec4(x = 0.0, y = 0.0, z = 0.0, w = 0.0),
            color = types_mod.WHITE,
            pivot = vec2(x = 0.0, y = 0.0),
            layer = 0u,
            order = 0u,
            blend = BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
        )

public struct RectDesc:
    position: vec2
    size: vec2
    rotation: float
    pivot: vec2
    color: types_mod.Color
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint


extending RectDesc:
    public static function create() -> RectDesc:
        return RectDesc(
            position = vec2(x = 0.0, y = 0.0),
            size = vec2(x = 0.0, y = 0.0),
            rotation = 0.0,
            pivot = vec2(x = 0.0, y = 0.0),
            color = types_mod.WHITE,
            layer = 0u,
            order = 0u,
            blend = BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
        )

public struct RoundedRectDesc:
    position: vec2
    size: vec2
    radius: float
    color: types_mod.Color
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint


extending RoundedRectDesc:
    public static function create() -> RoundedRectDesc:
        return RoundedRectDesc(
            position = vec2(x = 0.0, y = 0.0),
            size = vec2(x = 0.0, y = 0.0),
            radius = 0.0,
            color = types_mod.WHITE,
            layer = 0u,
            order = 0u,
            blend = BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
        )

public struct CircleDesc:
    center: vec2
    radius: float
    color: types_mod.Color
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint


extending CircleDesc:
    public static function create() -> CircleDesc:
        return CircleDesc(
            center = vec2(x = 0.0, y = 0.0),
            radius = 0.0,
            color = types_mod.WHITE,
            layer = 0u,
            order = 0u,
            blend = BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
        )

public struct LineDesc:
    from: vec2
    to: vec2
    thickness: float
    color: types_mod.Color
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint


extending LineDesc:
    public static function create() -> LineDesc:
        return LineDesc(
            from = vec2(x = 0.0, y = 0.0),
            to = vec2(x = 0.0, y = 0.0),
            thickness = 1.0,
            color = types_mod.WHITE,
            layer = 0u,
            order = 0u,
            blend = BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
        )

public struct TextDesc:
    position: vec2
    size: float
    color: types_mod.Color
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint
    align: text_mod.TextAlign
    wrap_width: float


extending TextDesc:
    public static function create() -> TextDesc:
        return TextDesc(
            position = vec2(x = 0.0, y = 0.0),
            size = text_mod.DEFAULT_TEXT_SIZE,
            color = types_mod.WHITE,
            layer = 0u,
            order = 0u,
            blend = BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
            align = text_mod.TextAlign.left,
            wrap_width = 0.0,
        )

public struct SpriteSheet:
    texture: handle_mod.Handle[resources_mod.Texture]
    frame_width: uint
    frame_height: uint
    columns: uint
    rows: uint
    spacing: uint
    margin: uint


extending SpriteSheet:
    public static function create(
        texture: handle_mod.Handle[resources_mod.Texture],
        frame_width: uint,
        frame_height: uint,
        columns: uint,
        rows: uint,
        spacing: uint = 0u,
        margin: uint = 0u,
    ) -> SpriteSheet:
        if frame_width == 0u or frame_height == 0u or columns == 0u or rows == 0u:
            fatal(c"sprite sheet frame size and grid dimensions must be positive")
        return SpriteSheet(
            texture = texture,
            frame_width = frame_width,
            frame_height = frame_height,
            columns = columns,
            rows = rows,
            spacing = spacing,
            margin = margin,
        )

    public function frame_count() -> uint:
        return this.columns * this.rows

    public function frame_size() -> vec2:
        return vec2(x = float<-this.frame_width, y = float<-this.frame_height)

    public function frame_uv(frame_index: uint) -> Option[vec4]:
        if frame_index >= this.frame_count():
            return Option[vec4].none
        let column = frame_index % this.columns
        let row = frame_index / this.columns
        let frame_w = float<-this.frame_width
        let frame_h = float<-this.frame_height
        let spacing_f = float<-this.spacing
        let margin_f = float<-this.margin
        let atlas_w = margin_f * 2.0 + float<-this.columns * (frame_w + spacing_f) - spacing_f
        let atlas_h = margin_f * 2.0 + float<-this.rows * (frame_h + spacing_f) - spacing_f
        if atlas_w <= 0.0 or atlas_h <= 0.0:
            return Option[vec4].none
        let x0 = margin_f + float<-column * (frame_w + spacing_f)
        let y0 = margin_f + float<-row * (frame_h + spacing_f)
        return Option[vec4].some(value = vec4(
            x = x0 / atlas_w,
            y = y0 / atlas_h,
            z = (x0 + frame_w) / atlas_w,
            w = (y0 + frame_h) / atlas_h,
        ))

public struct SpriteAnimation:
    first_frame: uint
    frame_count: uint
    frame_rate: float
    looping: bool


extending SpriteAnimation:
    public static function create(
        first_frame: uint,
        frame_count: uint,
        frame_rate: float,
        looping: bool = true,
    ) -> SpriteAnimation:
        if frame_count == 0u or frame_rate <= 0.0:
            fatal(c"sprite animation requires positive frame count and rate")
        return SpriteAnimation(
            first_frame = first_frame,
            frame_count = frame_count,
            frame_rate = frame_rate,
            looping = looping,
        )

    public function frame_at(elapsed_sec: float) -> Option[uint]:
        if this.frame_count == 0u:
            return Option[uint].none
        var time = elapsed_sec
        if time < 0.0:
            time = 0.0
        let raw = uint<-(time * this.frame_rate)
        if this.looping:
            return Option[uint].some(value = this.first_frame + raw % this.frame_count)
        let last = this.frame_count - 1u
        var index = raw
        if index > last:
            index = last
        return Option[uint].some(value = this.first_frame + index)


struct BatchPipelineSet:
    color_format: sdl.GPUTextureFormat
    depth_format: sdl.GPUTextureFormat
    has_depth: bool
    pipelines: array[ptr[sdl.GPUGraphicsPipeline]?, 4]

public struct Batch2D:
    workspace: arena_mod.Arena
    commands: ptr[DrawCmd2D]?
    scratch: ptr[DrawCmd2D]?
    packed: ptr[SpriteInstance]?
    max_commands: ptr_uint
    command_count: ptr_uint
    pipeline_sets: vec.Vec[BatchPipelineSet]
    vertex_shader: ptr[sdl.GPUShader]?
    fragment_shader: ptr[sdl.GPUShader]?
    vertex_buffer: handle_mod.Handle[resources_mod.Buffer]
    circle_texture: handle_mod.Handle[resources_mod.Texture]
    default_font: text_mod.Font
    clear_requested: bool
    clear_color: types_mod.ColorF
    clip_scissor: types_mod.Rect
    camera: camera_mod.Camera2D
    has_camera: bool
    target_override: ptr[sdl.GPUTexture]?
    target_width: uint
    target_height: uint
    has_target_override: bool
    ready: bool


function make_vertex_attribute(
    location: uint,
    element_format: sdl.GPUVertexElementFormat,
    offset: uint,
) -> sdl.GPUVertexAttribute:
    var attr = zero[sdl.GPUVertexAttribute]
    attr.location = location
    attr.buffer_slot = 0u
    attr.format = element_format
    attr.offset = offset
    return attr


function make_blend_state(mode: uint) -> sdl.GPUColorTargetBlendState:
    var blend = zero[sdl.GPUColorTargetBlendState]
    if mode == BLEND_NONE:
        return blend
    blend.color_write_mask = 0xFu
    blend.enable_blend = true
    blend.color_blend_op = sdl.GPUBlendOp.SDL_GPU_BLENDOP_ADD
    blend.alpha_blend_op = sdl.GPUBlendOp.SDL_GPU_BLENDOP_ADD
    if mode == BLEND_ADDITIVE:
        blend.src_color_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_SRC_ALPHA
        blend.dst_color_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE
        blend.src_alpha_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE
        blend.dst_alpha_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE
    else if mode == BLEND_MULTIPLY:
        blend.src_color_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_DST_COLOR
        blend.dst_color_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ZERO
        blend.src_alpha_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ZERO
        blend.dst_alpha_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE
    else:
        blend.src_color_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_SRC_ALPHA
        blend.dst_color_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA
        blend.src_alpha_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE
        blend.dst_alpha_blendfactor = sdl.GPUBlendFactor.SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA
    return blend


function create_blend_pipeline(
    raw_device: ptr[sdl.GPUDevice],
    vertex_shader: ptr[sdl.GPUShader],
    fragment_shader: ptr[sdl.GPUShader],
    color_format: sdl.GPUTextureFormat,
    depth_format: sdl.GPUTextureFormat,
    has_depth: bool,
    blend_mode: uint,
) -> ptr[sdl.GPUGraphicsPipeline]:
    var vertex_buffer_desc = zero[sdl.GPUVertexBufferDescription]
    vertex_buffer_desc.slot = 0u
    vertex_buffer_desc.pitch = SPRITE_INSTANCE_BYTES
    vertex_buffer_desc.input_rate = sdl.GPUVertexInputRate.SDL_GPU_VERTEXINPUTRATE_INSTANCE
    vertex_buffer_desc.instance_step_rate = 0u

    var attributes: array[sdl.GPUVertexAttribute, 6]
    attributes[0] = make_vertex_attribute(0u, sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2, 0u)
    attributes[1] = make_vertex_attribute(1u, sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2, 8u)
    attributes[2] = make_vertex_attribute(2u, sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT, 16u)
    attributes[3] = make_vertex_attribute(3u, sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT4, 20u)
    attributes[4] = make_vertex_attribute(
        4u,
        sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM,
        36u,
    )
    attributes[5] = make_vertex_attribute(5u, sdl.GPUVertexElementFormat.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2, 40u)

    var vertex_input = zero[sdl.GPUVertexInputState]
    vertex_input.vertex_buffer_descriptions = const_ptr_of(vertex_buffer_desc)
    vertex_input.num_vertex_buffers = 1u
    vertex_input.vertex_attributes = const_ptr_of(attributes[0])
    vertex_input.num_vertex_attributes = 6u

    var rasterizer = zero[sdl.GPURasterizerState]
    rasterizer.fill_mode = sdl.GPUFillMode.SDL_GPU_FILLMODE_FILL
    rasterizer.cull_mode = sdl.GPUCullMode.SDL_GPU_CULLMODE_NONE
    var multisample = zero[sdl.GPUMultisampleState]
    multisample.sample_count = sdl.GPUSampleCount.SDL_GPU_SAMPLECOUNT_1
    var depth_stencil = zero[sdl.GPUDepthStencilState]

    var color_target = zero[sdl.GPUColorTargetDescription]
    color_target.format = color_format
    color_target.blend_state = make_blend_state(blend_mode)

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
        fatal(f"2d graphics pipeline creation failed: #{sdl.get_error()}")
    return pipeline


function make_blend_pipeline_set(
    raw_device: ptr[sdl.GPUDevice],
    vertex_shader: ptr[sdl.GPUShader],
    fragment_shader: ptr[sdl.GPUShader],
    color_format: sdl.GPUTextureFormat,
    depth_format: sdl.GPUTextureFormat,
    has_depth: bool,
) -> BatchPipelineSet:
    var result = zero[BatchPipelineSet]
    result.color_format = color_format
    result.depth_format = depth_format
    result.has_depth = has_depth
    var index: ptr_uint = 0
    while index < 4:
        result.pipelines[index] = create_blend_pipeline(
            raw_device,
            vertex_shader,
            fragment_shader,
            color_format,
            depth_format,
            has_depth,
            uint<-index,
        )
        index += 1
    return result


function write_circle_pixels(pixels: span[ubyte]) -> void:
    let size = ptr_uint<-CIRCLE_TEXTURE_SIZE
    let radius = float<-CIRCLE_TEXTURE_SIZE * 0.5
    var y: ptr_uint = 0
    while y < size:
        var x: ptr_uint = 0
        while x < size:
            let base = (y * size + x) * 4
            let dx = (float<-x + 0.5) - radius
            let dy = (float<-y + 0.5) - radius
            let distance = float<-math.sqrt(double<-(dx * dx + dy * dy)) / radius
            var alpha: ubyte = 0ub
            if distance <= 0.96:
                alpha = 255ub
            else if distance < 1.0:
                alpha = ubyte<-((1.0 - distance) / 0.04 * 255.0)
            pixels[base] = 255ub
            pixels[base + 1] = 255ub
            pixels[base + 2] = 255ub
            pixels[base + 3] = alpha
            x += 1
        y += 1


function sort_keys_small(keys: span[SortKey64]) -> void:
    let count = keys.len
    if count < 2:
        return
    var index: ptr_uint = 1
    while index < count:
        let value = keys[index]
        var cursor = index
        while cursor > 0 and keys[cursor - 1] > value:
            keys[cursor] = keys[cursor - 1]
            cursor -= 1
        keys[cursor] = value
        index += 1


public function sort_keys_in_place(keys: span[SortKey64], scratch: span[SortKey64]) -> void:
    let count = keys.len
    if count < 2:
        return
    if count < 64:
        sort_keys_small(keys)
        return
    if scratch.len < count:
        fatal(c"sort_keys_in_place scratch buffer too small")
    var source = keys
    var destination = scratch
    var pass_index: uint = 0
    while pass_index < 8u:
        var counts: array[int, 256]
        var bucket_index: int = 0
        while bucket_index < 256:
            counts[bucket_index] = 0
            bucket_index += 1
        let shift = pass_index * 8u
        var index: ptr_uint = 0
        while index < count:
            let bucket = int<-((source[index] >> shift) & ulong<-0xFF)
            counts[bucket] += 1
            index += 1
        var offset = 0
        bucket_index = 0
        while bucket_index < 256:
            let amount = counts[bucket_index]
            counts[bucket_index] = offset
            offset += amount
            bucket_index += 1
        index = 0
        while index < count:
            let key = source[index]
            let bucket = int<-((key >> shift) & ulong<-0xFF)
            let position = ptr_uint<-counts[bucket]
            destination[position] = key
            counts[bucket] += 1
            index += 1
        let temporary = source
        source = destination
        destination = temporary
        pass_index += 1


function read_command(base: ptr[DrawCmd2D], index: ptr_uint) -> DrawCmd2D:
    return unsafe: read(base + index)


function write_command(base: ptr[DrawCmd2D], index: ptr_uint, value: DrawCmd2D) -> void:
    unsafe:
        read(base + index) = value


function sort_commands_small(commands: ptr[DrawCmd2D], count: ptr_uint) -> void:
    var index: ptr_uint = 1
    while index < count:
        let value = read_command(commands, index)
        var cursor = index
        while cursor > 0:
            let previous = read_command(commands, cursor - 1)
            if previous.sort_key <= value.sort_key:
                break
            write_command(commands, cursor, previous)
            cursor -= 1
        write_command(commands, cursor, value)
        index += 1


function sort_commands(
    commands: ptr[DrawCmd2D],
    scratch: ptr[DrawCmd2D],
    count: ptr_uint,
) -> void:
    if count < 2:
        return
    var index: ptr_uint = 1
    while index < count:
        let previous = read_command(commands, index - 1)
        let current = read_command(commands, index)
        if previous.sort_key > current.sort_key:
            break
        index += 1
        if index == count:
            return
    if count < 64:
        sort_commands_small(commands, count)
        return
    var source = commands
    var destination = scratch
    var pass_index: uint = 0
    while pass_index < 8u:
        var counts: array[int, 256]
        var bucket: int = 0
        while bucket < 256:
            counts[bucket] = 0
            bucket += 1
        let shift = pass_index * 8u
        var index: ptr_uint = 0
        while index < count:
            let command = read_command(source, index)
            let key_bucket = int<-((command.sort_key >> shift) & ulong<-0xFF)
            counts[key_bucket] += 1
            index += 1
        var offset = 0
        bucket = 0
        while bucket < 256:
            let amount = counts[bucket]
            counts[bucket] = offset
            offset += amount
            bucket += 1
        index = 0
        while index < count:
            let command = read_command(source, index)
            let key_bucket = int<-((command.sort_key >> shift) & ulong<-0xFF)
            let position = ptr_uint<-counts[key_bucket]
            write_command(destination, position, command)
            counts[key_bucket] += 1
            index += 1
        let temporary = source
        source = destination
        destination = temporary
        pass_index += 1


function rects_equal(left: types_mod.Rect, right: types_mod.Rect) -> bool:
    return (
        left.x == right.x
        and left.y == right.y
        and left.width == right.width
        and left.height == right.height
    )


public function same_draw_run(left: DrawCmd2D, right: DrawCmd2D) -> bool:
    return (
        sort_key_pass(left.sort_key) == sort_key_pass(right.sort_key)
        and sort_key_blend(left.sort_key) == sort_key_blend(right.sort_key)
        and sort_key_material(left.sort_key) == sort_key_material(right.sort_key)
        and sort_key_texture(left.sort_key) == sort_key_texture(right.sort_key)
        and rects_equal(left.scissor, right.scissor)
    )


function clamp_unit(value: float, high: float) -> float:
    if value < 0.0:
        return 0.0
    if value > high:
        return high
    return value


function make_scissor(rect: types_mod.Rect, target_width: uint, target_height: uint) -> sdl.Rect:
    var result = zero[sdl.Rect]
    let width_f = float<-target_width
    let height_f = float<-target_height
    if rect.width <= 0.0 or rect.height <= 0.0:
        result.x = 0
        result.y = 0
        result.w = int<-target_width
        result.h = int<-target_height
        return result
    let left = clamp_unit(rect.x, width_f)
    let top = clamp_unit(rect.y, height_f)
    let right = clamp_unit(rect.x + rect.width, width_f)
    let bottom = clamp_unit(rect.y + rect.height, height_f)
    result.x = int<-left
    result.y = int<-top
    result.w = if right > left: int<-(right - left) else: 0
    result.h = if bottom > top: int<-(bottom - top) else: 0
    return result


extending Batch2D:
    public static function closed() -> Batch2D:
        return zero[Batch2D]

    public function is_ready() -> bool:
        return this.ready

    public static function create(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        cache: ref[shaders_mod.ShaderCache],
        max_commands: ptr_uint = 65536,
    ) -> Batch2D:
        if max_commands == 0:
            fatal(c"batch2d.create requires max_commands > 0")
        if not device.is_open():
            fatal(c"batch2d.create requires an open gpu device")
        let raw_device = device.raw_device() else:
            fatal(c"batch2d.create requires an open gpu device")

        let shader_pair = cache.get_sprite2d(device) else:
            fatal(c"built-in 2d shaders could not be compiled")
        let vertex_shader = shader_pair.vertex else:
            fatal(c"built-in 2d vertex shader is missing")
        let fragment_shader = shader_pair.fragment else:
            fatal(c"built-in 2d fragment shader is missing")

        var result = zero[Batch2D]
        result.pipeline_sets = vec.Vec[BatchPipelineSet].with_capacity(4)
        result.vertex_shader = vertex_shader
        result.fragment_shader = fragment_shader
        result.pipeline_sets.push(make_blend_pipeline_set(
            raw_device,
            vertex_shader,
            fragment_shader,
            device.swapchain_format,
            sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID,
            false,
        ))

        let buffer_bytes = max_commands * ptr_uint<-SPRITE_INSTANCE_BYTES
        if buffer_bytes > ptr_uint<-0xFFFFFFFFu:
            fatal(c"batch2d instance buffer exceeds 32-bit SDL_GPU size")
        let vertex_buffer = resources.create_buffer(
            device,
            uint<-buffer_bytes,
            resources_mod.BUFFER_USAGE_VERTEX,
        )

        var circle_pixels: array[ubyte, 16384]
        write_circle_pixels(circle_pixels.as_span())
        let circle_texture = resources.create_rgba_texture_with_data(
            device,
            CIRCLE_TEXTURE_SIZE,
            CIRCLE_TEXTURE_SIZE,
            circle_pixels.as_span(),
        )
        let default_font = text_mod.Font.create_default(device, resources)

        let command_bytes = max_commands * ptr_uint<-size_of (DrawCmd2D)
        let scratch_bytes = command_bytes
        let packed_bytes = max_commands * ptr_uint<-size_of (SpriteInstance)
        let total_bytes = command_bytes + scratch_bytes + packed_bytes
        result.workspace = arena_mod.create_aligned(total_bytes, 16)
        let commands = result.workspace.alloc[DrawCmd2D](max_commands) else:
            fatal(c"batch2d command arena allocation failed")
        let scratch = result.workspace.alloc[DrawCmd2D](max_commands) else:
            fatal(c"batch2d scratch arena allocation failed")
        let packed = result.workspace.alloc[SpriteInstance](max_commands) else:
            fatal(c"batch2d instance arena allocation failed")

        result.commands = commands
        result.scratch = scratch
        result.packed = packed
        result.max_commands = max_commands
        result.command_count = 0
        result.vertex_buffer = vertex_buffer
        result.circle_texture = circle_texture
        result.default_font = default_font
        result.clear_requested = false
        result.clip_scissor = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
        result.camera = camera_mod.Camera2D.create()
        result.has_camera = false
        result.ready = true
        return result

    public editable function release(device: ref[device_mod.GpuDevice]) -> void:
        if this.ready and device.is_open():
            let raw_device = device.raw_device() else:
                fatal(c"batch2d.release requires an open gpu device")
            var set_index: ptr_uint = 0
            while set_index < this.pipeline_sets.len():
                let entry = this.pipeline_sets.get(set_index) else:
                    break
                let pipeline_set = unsafe: read(entry)
                var index: ptr_uint = 0
                while index < 4:
                    if pipeline_set.pipelines[index] != null:
                        let pipeline = pipeline_set.pipelines[index] else:
                            index += 1
                            continue
                        sdl.release_gpu_graphics_pipeline(raw_device, pipeline)
                    index += 1
                set_index += 1
        this.pipeline_sets.release()
        this.vertex_shader = null
        this.fragment_shader = null
        this.workspace.release()
        this.commands = null
        this.scratch = null
        this.packed = null
        this.max_commands = 0
        this.command_count = 0
        this.clear_requested = false
        this.ready = false

    editable function reset_frame() -> void:
        this.command_count = 0
        this.clear_requested = false
        this.clip_scissor = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
        this.target_override = null
        this.target_width = 0u
        this.target_height = 0u
        this.has_target_override = false

    public editable function set_render_target_raw(
        texture: ptr[sdl.GPUTexture],
        width: uint,
        height: uint,
    ) -> void:
        if not this.ready:
            return
        this.target_override = texture
        this.target_width = width
        this.target_height = height
        this.has_target_override = true

    public editable function begin_frame() -> void:
        if not this.ready:
            return
        this.reset_frame()

    public editable function set_camera(camera: camera_mod.Camera2D) -> void:
        if not this.ready:
            return
        this.camera = camera
        this.has_camera = true

    public editable function use_default_camera() -> void:
        this.has_camera = false

    public editable function set_scissor(rect: types_mod.Rect) -> void:
        this.clip_scissor = rect

    public editable function clear_scissor() -> void:
        this.clip_scissor = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)

    public editable function clear(color: types_mod.ColorF) -> void:
        if not this.ready:
            return
        this.clear_requested = true
        this.clear_color = color

    editable function append_instance(
        texture_handle: handle_mod.Handle[resources_mod.Texture],
        instance: SpriteInstance,
        layer: uint,
        order: uint,
        blend: uint,
        material: uint,
        pass_id: uint,
    ) -> void:
        if not this.ready:
            return
        if this.command_count >= this.max_commands:
            fatal(c"2d batch command capacity exceeded")
        let texture_slot = texture_handle.index() & 0xFFFFu
        let key = pack_sort_key(pass_id, layer, blend, texture_slot, material, order)
        let base = this.commands else:
            return
        var command = zero[DrawCmd2D]
        command.sort_key = key
        command.instance = instance
        command.scissor = this.clip_scissor
        write_command(base, this.command_count, command)
        this.command_count += 1

    public editable function draw_sprite(
        resources: ref[resources_mod.Resources],
        texture_handle: handle_mod.Handle[resources_mod.Texture],
        desc: SpriteDesc,
    ) -> void:
        if not this.ready:
            return
        let info = resources.texture_info(texture_handle) else:
            return
        if info.raw == null:
            return
        var size = desc.size
        if size.x == 0.0 and size.y == 0.0:
            size = vec2(x = float<-info.width, y = float<-info.height)
        var uv = desc.uv
        if uv.x == 0.0 and uv.y == 0.0 and uv.z == 0.0 and uv.w == 0.0:
            uv = vec4(x = 0.0, y = 0.0, z = 1.0, w = 1.0)
        let instance = SpriteInstance(
            position = desc.position,
            size = size,
            rotation = desc.rotation,
            uv_rect = uv,
            color = pack_color(types_mod.resolve_tint(desc.color)),
            pivot = desc.pivot,
        )
        this.append_instance(
            texture_handle,
            instance,
            desc.layer,
            desc.order,
            desc.blend,
            desc.material,
            desc.pass_id,
        )

    public editable function draw_rect(desc: RectDesc) -> void:
        if not this.ready:
            return
        let instance = SpriteInstance(
            position = desc.position,
            size = desc.size,
            rotation = desc.rotation,
            uv_rect = vec4(x = 0.0, y = 0.0, z = 1.0, w = 1.0),
            color = pack_color(types_mod.resolve_tint(desc.color)),
            pivot = desc.pivot,
        )
        this.append_instance(
            resources_mod.TEX_WHITE,
            instance,
            desc.layer,
            desc.order,
            desc.blend,
            desc.material,
            desc.pass_id,
        )

    editable function append_quad_piece(
        texture_handle: handle_mod.Handle[resources_mod.Texture],
        position: vec2,
        size: vec2,
        pivot: vec2,
        color: types_mod.Color,
        layer: uint,
        order: uint,
        blend: uint,
        material: uint,
        pass_id: uint,
    ) -> void:
        if size.x <= 0.0 or size.y <= 0.0:
            return
        let instance = SpriteInstance(
            position = position,
            size = size,
            rotation = 0.0,
            uv_rect = vec4(x = 0.0, y = 0.0, z = 1.0, w = 1.0),
            color = pack_color(types_mod.resolve_tint(color)),
            pivot = pivot,
        )
        this.append_instance(texture_handle, instance, layer, order, blend, material, pass_id)

    public editable function draw_rounded_rect(desc: RoundedRectDesc) -> void:
        if not this.ready or desc.size.x <= 0.0 or desc.size.y <= 0.0:
            return
        var radius = desc.radius
        let max_radius = if desc.size.x < desc.size.y: desc.size.x * 0.5 else: desc.size.y * 0.5
        if radius > max_radius:
            radius = max_radius
        if radius <= 0.0:
            var rect_desc = RectDesc.create()
            rect_desc.position = desc.position
            rect_desc.size = desc.size
            rect_desc.color = desc.color
            rect_desc.layer = desc.layer
            rect_desc.order = desc.order
            rect_desc.blend = desc.blend
            rect_desc.material = desc.material
            rect_desc.pass_id = desc.pass_id
            this.draw_rect(rect_desc)
            return
        let x = desc.position.x
        let y = desc.position.y
        let width = desc.size.x
        let height = desc.size.y
        let inner_width = width - radius * 2.0
        let inner_height = height - radius * 2.0
        let color = desc.color
        let layer = desc.layer
        let order = desc.order
        let blend = desc.blend
        let material = desc.material
        let pass_id = desc.pass_id
        this.append_quad_piece(
            resources_mod.TEX_WHITE,
            vec2(x = x + radius, y = y),
            vec2(x = inner_width, y = radius),
            vec2(x = 0.0, y = 0.0),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            resources_mod.TEX_WHITE,
            vec2(x = x + radius, y = y + height - radius),
            vec2(x = inner_width, y = radius),
            vec2(x = 0.0, y = 0.0),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            resources_mod.TEX_WHITE,
            vec2(x = x, y = y + radius),
            vec2(x = radius, y = inner_height),
            vec2(x = 0.0, y = 0.0),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            resources_mod.TEX_WHITE,
            vec2(x = x + width - radius, y = y + radius),
            vec2(x = radius, y = inner_height),
            vec2(x = 0.0, y = 0.0),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            resources_mod.TEX_WHITE,
            vec2(x = x + radius, y = y + radius),
            vec2(x = inner_width, y = inner_height),
            vec2(x = 0.0, y = 0.0),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            this.circle_texture,
            vec2(x = x + radius, y = y + radius),
            vec2(x = radius * 2.0, y = radius * 2.0),
            vec2(x = 0.5, y = 0.5),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            this.circle_texture,
            vec2(x = x + width - radius, y = y + radius),
            vec2(x = radius * 2.0, y = radius * 2.0),
            vec2(x = 0.5, y = 0.5),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            this.circle_texture,
            vec2(x = x + radius, y = y + height - radius),
            vec2(x = radius * 2.0, y = radius * 2.0),
            vec2(x = 0.5, y = 0.5),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )
        this.append_quad_piece(
            this.circle_texture,
            vec2(x = x + width - radius, y = y + height - radius),
            vec2(x = radius * 2.0, y = radius * 2.0),
            vec2(x = 0.5, y = 0.5),
            color,
            layer,
            order,
            blend,
            material,
            pass_id,
        )

    public editable function draw_circle(desc: CircleDesc) -> void:
        if not this.ready or desc.radius <= 0.0:
            return
        let diameter = desc.radius * 2.0
        let instance = SpriteInstance(
            position = desc.center,
            size = vec2(x = diameter, y = diameter),
            rotation = 0.0,
            uv_rect = vec4(x = 0.0, y = 0.0, z = 1.0, w = 1.0),
            color = pack_color(types_mod.resolve_tint(desc.color)),
            pivot = vec2(x = 0.5, y = 0.5),
        )
        this.append_instance(
            this.circle_texture,
            instance,
            desc.layer,
            desc.order,
            desc.blend,
            desc.material,
            desc.pass_id,
        )

    public editable function draw_line(desc: LineDesc) -> void:
        if not this.ready:
            return
        let dx = desc.to.x - desc.from.x
        let dy = desc.to.y - desc.from.y
        let length = float<-math.sqrt(double<-(dx * dx + dy * dy))
        if length <= 0.0:
            return
        let thickness = if desc.thickness <= 0.0: 1.0 else: desc.thickness
        let instance = SpriteInstance(
            position = vec2(
                x = (desc.from.x + desc.to.x) * 0.5,
                y = (desc.from.y + desc.to.y) * 0.5,
            ),
            size = vec2(x = length, y = thickness),
            rotation = float<-math.atan2(double<-dy, double<-dx),
            uv_rect = vec4(x = 0.0, y = 0.0, z = 1.0, w = 1.0),
            color = pack_color(types_mod.resolve_tint(desc.color)),
            pivot = vec2(x = 0.5, y = 0.5),
        )
        this.append_instance(
            resources_mod.TEX_WHITE,
            instance,
            desc.layer,
            desc.order,
            desc.blend,
            desc.material,
            desc.pass_id,
        )

    public editable function draw_text(font: text_mod.Font, input_text: str, desc: TextDesc) -> void:
        if not this.ready or input_text.len == 0:
            return
        let scale = font.scale_for(desc.size)
        let line_height = font.line_height(desc.size)
        let wrap = if desc.wrap_width > 0.0: desc.wrap_width else: 0.0
        var cursor_y: float = 0.0
        var line_start: ptr_uint = 0
        while line_start < input_text.len:
            let line_opt = font.next_line(input_text, line_start, desc.size, wrap)
            let line = line_opt else:
                break
            var offset_x: float = 0.0
            if wrap > 0.0:
                if desc.align == text_mod.TextAlign.center:
                    offset_x = (wrap - line.width) * 0.5
                else if desc.align == text_mod.TextAlign.right:
                    offset_x = wrap - line.width
            if offset_x < 0.0:
                offset_x = 0.0
            var cursor_x = offset_x
            var index = line.start
            while index < line.end:
                let decoded = encoding.decode_utf8_codepoint(input_text, index)
                match decoded:
                    Option.some as payload:
                        let codepoint = payload.value
                        let length = encoding.utf8_codepoint_length(input_text.byte_at(index))
                        let step = if length == 0: 1 else: length
                        if codepoint != 13u:
                            let glyph_opt = font.glyph(codepoint)
                            match glyph_opt:
                                Option.some as glyph_payload:
                                    let glyph = glyph_payload.value
                                    let width = glyph.width * scale
                                    let height = glyph.height * scale
                                    if codepoint != 32u and width > 0.0 and height > 0.0:
                                        let instance = SpriteInstance(
                                            position = vec2(
                                                x = desc.position.x + cursor_x + glyph.offset_x * scale,
                                                y = desc.position.y + cursor_y + glyph.offset_y * scale,
                                            ),
                                            size = vec2(x = width, y = height),
                                            rotation = 0.0,
                                            uv_rect = vec4(
                                                x = glyph.uv.x,
                                                y = glyph.uv.y,
                                                z = glyph.uv.x + glyph.uv.width,
                                                w = glyph.uv.y + glyph.uv.height,
                                            ),
                                            color = pack_color(types_mod.resolve_tint(desc.color)),
                                            pivot = vec2(x = 0.0, y = 0.0),
                                        )
                                        this.append_instance(
                                            font.texture,
                                            instance,
                                            desc.layer,
                                            desc.order,
                                            desc.blend,
                                            desc.material,
                                            desc.pass_id,
                                        )
                                    cursor_x += glyph.advance * scale
                                Option.none:
                                    pass
                        index += step
                    Option.none:
                        index += 1
            cursor_y += line_height
            line_start = line.next_start
            if line.had_newline and line_start >= input_text.len:
                break

    public editable function has_pending_draws() -> bool:
        return this.ready and this.command_count > 0

    public editable function consume_draws() -> void:
        this.command_count = 0
        this.clear_requested = false

    editable function ensure_pipeline_set(
        device: ref[device_mod.GpuDevice],
        color_format: sdl.GPUTextureFormat,
        depth_format: sdl.GPUTextureFormat,
        has_depth: bool,
    ) -> ptr[BatchPipelineSet]?:
        if not this.ready or not device.is_open():
            return null
        var index: ptr_uint = 0
        while index < this.pipeline_sets.len():
            let entry = this.pipeline_sets.get(index) else:
                break
            let existing = unsafe: read(entry)
            if (
                existing.color_format == color_format
                and existing.depth_format == depth_format
                and existing.has_depth == has_depth
            ):
                return entry
            index += 1
        let raw_device = device.raw_device() else:
            return null
        let vertex_shader = this.vertex_shader else:
            fatal(c"2d vertex shader is missing")
        let fragment_shader = this.fragment_shader else:
            fatal(c"2d fragment shader is missing")
        let created = make_blend_pipeline_set(
            raw_device,
            vertex_shader,
            fragment_shader,
            color_format,
            depth_format,
            has_depth,
        )
        this.pipeline_sets.push(created)
        return this.pipeline_sets.last()

    public editable function upload_instances(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
    ) -> bool:
        if not this.ready or this.command_count == 0:
            return false
        let commands = this.commands else:
            return false
        let count = this.command_count
        let scratch = this.scratch else:
            fatal(c"2d batch scratch buffer is missing")
        sort_commands(commands, scratch, count)
        let packed = this.packed else:
            fatal(c"2d batch instance buffer is missing")
        var index: ptr_uint = 0
        while index < count:
            let command = read_command(commands, index)
            unsafe: read(packed + index) = command.instance
            index += 1
        let packed_bytes = count * ptr_uint<-SPRITE_INSTANCE_BYTES
        let packed_slice = unsafe: const_span[ubyte](
            data = const_ptr[ubyte]<-packed,
            len = packed_bytes,
        )
        if not resources.upload_buffer(device, this.vertex_buffer, 0u, packed_slice, true):
            fatal(c"2d batch instance upload failed")
        return true

    public editable function draw_instances(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        render_pass: ptr[sdl.GPURenderPass],
        color_format: sdl.GPUTextureFormat,
        depth_format: sdl.GPUTextureFormat,
        has_depth: bool,
        target_width: uint,
        target_height: uint,
    ) -> void:
        if not this.ready or this.command_count == 0:
            return
        let commands = this.commands else:
            return
        let count = this.command_count
        let cmdbuf = device.raw_command_buffer() else:
            return
        let pipeline_set_ptr = this.ensure_pipeline_set(
            device,
            color_format,
            depth_format,
            has_depth,
        ) else:
            fatal(c"2d graphics pipeline set is missing")
        let pipeline_set = unsafe: read(pipeline_set_ptr)

        let width_f = float<-target_width
        let height_f = float<-target_height
        var camera = this.camera
        if not this.has_camera:
            camera = camera_mod.Camera2D.create()
            camera.position = vec2(x = width_f * 0.5, y = height_f * 0.5)
            camera.viewport = types_mod.Rect(x = 0.0, y = 0.0, width = width_f, height = height_f)
        else if camera.viewport.width <= 0.0 or camera.viewport.height <= 0.0:
            camera.viewport = types_mod.Rect(x = 0.0, y = 0.0, width = width_f, height = height_f)

        let matrix = camera.matrix()
        let matrix_pointer = unsafe: const_ptr[void]<-const_ptr_of(matrix)
        sdl.push_gpu_vertex_uniform_data(cmdbuf, 0u, matrix_pointer, uint<-size_of (mat4))

        var viewport = zero[sdl.GPUViewport]
        viewport.x = camera.viewport.x
        viewport.y = camera.viewport.y
        viewport.w = camera.viewport.width
        viewport.h = camera.viewport.height
        viewport.min_depth = 0.0
        viewport.max_depth = 1.0
        sdl.set_gpu_viewport(render_pass, const_ptr_of(viewport))

        let raw_vertex_buffer = resources.raw_buffer(this.vertex_buffer) else:
            fatal(c"2d batch vertex buffer is missing")
        var vertex_binding = zero[sdl.GPUBufferBinding]
        vertex_binding.buffer = raw_vertex_buffer
        vertex_binding.offset = 0u
        sdl.bind_gpu_vertex_buffers(render_pass, 0u, const_ptr_of(vertex_binding), 1u)

        let raw_sampler = resources.raw_sampler(resources_mod.SAMPLER_LINEAR) else:
            fatal(c"2d linear sampler is missing")

        var run_start: ptr_uint = 0
        while run_start < count:
            let first = read_command(commands, run_start)
            let run_blend = sort_key_blend(first.sort_key)
            let run_texture = sort_key_texture(first.sort_key)
            var run_end = run_start + 1
            while run_end < count:
                let next = read_command(commands, run_end)
                if not same_draw_run(first, next):
                    break
                run_end += 1

            let pipeline_index = if run_blend <= 3u: int<-run_blend else: int<-BLEND_ALPHA
            let pipeline = pipeline_set.pipelines[ptr_uint<-pipeline_index] else:
                fatal(c"2d graphics pipeline is missing")
            sdl.bind_gpu_graphics_pipeline(render_pass, pipeline)

            let raw_texture = resources.raw_texture_at_slot(run_texture) else:
                run_start = run_end
                continue
            var sampler_binding = zero[sdl.GPUTextureSamplerBinding]
            sampler_binding.texture = raw_texture
            sampler_binding.sampler = raw_sampler
            sdl.bind_gpu_fragment_samplers(render_pass, 0u, const_ptr_of(sampler_binding), 1u)

            let scissor = make_scissor(first.scissor, target_width, target_height)
            sdl.set_gpu_scissor(render_pass, const_ptr_of(scissor))
            let run_count = run_end - run_start
            sdl.draw_gpu_primitives(render_pass, 6u, uint<-run_count, 0u, uint<-run_start)
            run_start = run_end

    public editable function flush(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
    ) -> void:
        if not this.ready:
            return
        if not device.is_open():
            this.reset_frame()
            return
        if this.command_count == 0 and not this.clear_requested:
            this.reset_frame()
            return

        var target_texture_option: ptr[sdl.GPUTexture]?= null
        var target_width: uint = 0u
        var target_height: uint = 0u
        if this.has_target_override:
            if this.target_override == null or this.target_width == 0u or this.target_height == 0u:
                this.reset_frame()
                return
            target_texture_option = this.target_override
            target_width = this.target_width
            target_height = this.target_height
        else:
            if not device.has_swapchain():
                this.reset_frame()
                return
            target_texture_option = device.raw_swapchain_texture()
            let (swap_width, swap_height) = device.swapchain_size()
            target_width = swap_width
            target_height = swap_height

        let cmdbuf = device.raw_command_buffer() else:
            this.reset_frame()
            return
        let render_texture = target_texture_option else:
            this.reset_frame()
            return
        if target_width == 0u or target_height == 0u:
            this.reset_frame()
            return

        let count = this.command_count
        if count > 0 and not this.upload_instances(device, resources):
            this.reset_frame()
            return

        var target = zero[sdl.GPUColorTargetInfo]
        target.texture = render_texture
        if this.clear_requested:
            target.clear_color = sdl.FColor(
                r = this.clear_color.r,
                g = this.clear_color.g,
                b = this.clear_color.b,
                a = this.clear_color.a,
            )
            target.load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_CLEAR
        else:
            target.load_op = sdl.GPULoadOp.SDL_GPU_LOADOP_LOAD
        target.store_op = sdl.GPUStoreOp.SDL_GPU_STOREOP_STORE

        let render_pass = sdl.begin_gpu_render_pass(cmdbuf, const_ptr_of(target), 1u, null)
        if count > 0:
            this.draw_instances(
                device,
                resources,
                render_pass,
                device.swapchain_texture_format(),
                sdl.GPUTextureFormat.SDL_GPU_TEXTUREFORMAT_INVALID,
                false,
                target_width,
                target_height,
            )
        sdl.end_gpu_render_pass(render_pass)
        this.reset_frame()
