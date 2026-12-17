import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.camera as camera_mod
import std.engine.gfx.device as device_mod
import std.engine.gfx.font8x8 as font8x8
import std.engine.gfx.renderer3d as renderer3d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.types as types_mod
import std.shadercross as sc

const TWO_BYTES: array[ubyte, 2] = array[ubyte, 2](1ub, 2ub)


@[test]
function test_shader_format_and_usage_constants() -> void:
    expect_eq(device_mod.SHADER_FORMAT_SPIRV, 2u)
    expect_eq(device_mod.SHADER_FORMAT_DXIL, 8u)
    expect_eq(device_mod.SHADER_FORMAT_MSL, 16u)
    expect_eq(device_mod.REQUESTED_SHADER_FORMATS, 26u)
    expect_eq(device_mod.TRANSFER_RING_FRAMES, 3)
    expect_eq(device_mod.TRANSFER_ALIGNMENT, 512u)
    expect(device_mod.DEFAULT_TRANSFER_BUFFER_BYTES > 0u)

    expect_eq(resources_mod.TEXTURE_USAGE_SAMPLER, 1u)
    expect_eq(resources_mod.TEXTURE_USAGE_COLOR_TARGET, 2u)
    expect_eq(resources_mod.TEXTURE_USAGE_DEPTH_STENCIL_TARGET, 4u)
    expect_eq(resources_mod.BUFFER_USAGE_VERTEX, 1u)
    expect_eq(resources_mod.BUFFER_USAGE_INDEX, 2u)
    expect_eq(resources_mod.CHECKER_SIZE, 8u)


@[test]
function test_builtin_resource_handles() -> void:
    expect(resources_mod.TEX_WHITE.is_valid())
    expect_eq(resources_mod.TEX_WHITE.index(), 0u)
    expect_eq(resources_mod.TEX_WHITE.generation(), 1u)
    expect_eq(resources_mod.TEX_WHITE.tag(), resources_mod.TEXTURE_TAG)

    expect(resources_mod.TEX_CHECKER.is_valid())
    expect_eq(resources_mod.TEX_CHECKER.index(), 1u)
    expect_eq(resources_mod.TEX_CHECKER.generation(), 1u)
    expect_eq(resources_mod.TEX_CHECKER.tag(), resources_mod.TEXTURE_TAG)
    expect(resources_mod.TEX_WHITE.raw_id() != resources_mod.TEX_CHECKER.raw_id())

    expect(resources_mod.SAMPLER_NEAREST.is_valid())
    expect_eq(resources_mod.SAMPLER_NEAREST.index(), 0u)
    expect_eq(resources_mod.SAMPLER_NEAREST.generation(), 1u)
    expect_eq(resources_mod.SAMPLER_NEAREST.tag(), resources_mod.SAMPLER_TAG)

    expect(resources_mod.SAMPLER_LINEAR.is_valid())
    expect_eq(resources_mod.SAMPLER_LINEAR.index(), 1u)
    expect_eq(resources_mod.SAMPLER_LINEAR.tag(), resources_mod.SAMPLER_TAG)
    expect(resources_mod.TEXTURE_TAG != resources_mod.BUFFER_TAG)
    expect(resources_mod.BUFFER_TAG != resources_mod.SAMPLER_TAG)


@[test]
function test_closed_gpu_device_and_empty_resources() -> void:
    var gpu = device_mod.GpuDevice.closed()
    expect(not gpu.is_open())
    expect(not gpu.is_debug())
    expect(gpu.raw_device() == null)
    expect(gpu.raw_command_buffer() == null)
    expect(gpu.raw_swapchain_texture() == null)
    expect(not gpu.has_swapchain())
    let (width, height) = gpu.swapchain_size()
    expect_eq(width, 0u)
    expect_eq(height, 0u)
    expect(gpu.current_transfer_buffer() == null)
    expect(gpu.copy_command_buffer() == null)
    expect(gpu.begin_copy_pass() == null)
    expect(not gpu.begin_upload())
    expect(gpu.write_transfer(TWO_BYTES.as_span()).is_none())
    expect(not gpu.begin_frame())
    gpu.clear(types_mod.ColorF.from_rgba(0.1, 0.2, 0.3, 1.0))
    gpu.end_frame()
    gpu.frame_active = true
    gpu.cancel_frame()
    expect(not gpu.frame_active)
    expect(gpu.raw_command_buffer() == null)
    expect(gpu.raw_swapchain_texture() == null)
    gpu.destroy()
    expect(not gpu.is_open())

    var resources = resources_mod.Resources.empty()
    defer: resources.release(ref_of(gpu))
    expect(resources.raw_texture(resources_mod.TEX_WHITE) == null)
    expect(resources.raw_buffer(handle_mod.Handle[resources_mod.Buffer].invalid()) == null)
    expect(resources.raw_sampler(handle_mod.Handle[resources_mod.Sampler].invalid()) == null)
    expect(resources.texture_info(resources_mod.TEX_WHITE).is_none())
    expect(not resources.upload_texture(ref_of(gpu), resources_mod.TEX_WHITE, TWO_BYTES.as_span()))


function make_draw_command(
    pass_id: uint,
    layer: uint,
    blend: uint,
    texture_slot: uint,
    material: uint,
    order: uint,
    scissor: types_mod.Rect,
) -> batch2d_mod.DrawCmd2D:
    var command = zero[batch2d_mod.DrawCmd2D]
    command.sort_key = batch2d_mod.pack_sort_key(
        pass_id,
        layer,
        blend,
        texture_slot,
        material,
        order,
    )
    command.scissor = scissor
    return command


function near(left: float, right: float) -> bool:
    let delta = left - right
    return delta > -0.001 and delta < 0.001


@[test]
function test_sort_key_bit_layout_and_ordering() -> void:
    let key = batch2d_mod.pack_sort_key(10u, 0x5Au, 3u, 0x1234u, 0x1ABCu, 0xABCDEu)
    expect_eq(batch2d_mod.sort_key_pass(key), 10u)
    expect_eq(batch2d_mod.sort_key_layer(key), 0x5Au)
    expect_eq(batch2d_mod.sort_key_blend(key), 3u)
    expect_eq(batch2d_mod.sort_key_texture(key), 0x1234u)
    expect_eq(batch2d_mod.sort_key_material(key), 0x1ABCu)
    expect_eq(batch2d_mod.sort_key_order(key), 0xABCDEu)

    let expected = (
        (ulong<-10 << 60)
        | (ulong<-0x5Au << 52)
        | (ulong<-3u << 49)
        | (ulong<-0x1234u << 33)
        | (ulong<-0x1ABCu << 20)
        | ulong<-0xABCDEu
    )
    expect_eq(key, expected)

    let a = batch2d_mod.pack_sort_key(0u, 0u, 0u, 0u, 0u, 1u)
    let b = batch2d_mod.pack_sort_key(0u, 0u, 0u, 0u, 0u, 2u)
    expect(a < b)
    let higher_pass = batch2d_mod.pack_sort_key(1u, 0u, 0u, 0u, 0u, 0u)
    let lower_pass = batch2d_mod.pack_sort_key(0u, 0xFFu, 7u, 0xFFFFu, 0x1FFFu, 0xFFFFFu)
    expect(lower_pass < higher_pass)

    let masked = batch2d_mod.pack_sort_key(0xFFu, 0x1FFu, 0xFFu, 0x1FFFFu, 0x3FFFu, 0xFFFFFFu)
    expect_eq(batch2d_mod.sort_key_pass(masked), 0xFu)
    expect_eq(batch2d_mod.sort_key_layer(masked), 0xFFu)
    expect_eq(batch2d_mod.sort_key_blend(masked), 7u)
    expect_eq(batch2d_mod.sort_key_texture(masked), 0xFFFFu)
    expect_eq(batch2d_mod.sort_key_material(masked), 0x1FFFu)
    expect_eq(batch2d_mod.sort_key_order(masked), 0xFFFFFu)


@[test]
function test_sort_keys_insertion_and_radix() -> void:
    var small = array[ulong, 8](
        50, 10, 40, 20, 80, 30, 70, 60,
    )
    var small_scratch = zero[array[ulong, 8]]
    batch2d_mod.sort_keys_in_place(small.as_span(), small_scratch.as_span())
    var index = 1
    while index < 8:
        expect(small[index - 1] <= small[index])
        index += 1

    var large: array[ulong, 128]
    index = 0
    while index < 128:
        let texture_slot = uint<-((index * 53) % 128)
        let order = uint<-(127 - index)
        large[index] = batch2d_mod.pack_sort_key(
            0u,
            0u,
            0u,
            texture_slot,
            0u,
            order,
        )
        index += 1
    var large_scratch: array[ulong, 128]
    batch2d_mod.sort_keys_in_place(large.as_span(), large_scratch.as_span())
    index = 1
    while index < 128:
        expect(large[index - 1] <= large[index])
        index += 1
    expect_eq(batch2d_mod.sort_key_texture(large[0]), 0u)
    expect_eq(batch2d_mod.sort_key_texture(large[127]), 127u)


@[test]
function test_sprite_instance_packing_layout() -> void:
    expect_eq(ptr_uint<-size_of (batch2d_mod.SpriteInstance), 48)
    expect_eq(ptr_uint<-align_of (batch2d_mod.SpriteInstance), 4)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.SpriteInstance, position), 0)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.SpriteInstance, size), 8)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.SpriteInstance, rotation), 16)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.SpriteInstance, uv_rect), 20)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.SpriteInstance, color), 36)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.SpriteInstance, pivot), 40)

    expect_eq(ptr_uint<-size_of (batch2d_mod.DrawCmd2D), 72)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.DrawCmd2D, sort_key), 0)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.DrawCmd2D, instance), 8)
    expect_eq(ptr_uint<-offset_of (batch2d_mod.DrawCmd2D, scissor), 56)
    expect_eq(batch2d_mod.SPRITE_INSTANCE_BYTES, 48u)

    expect_eq(batch2d_mod.pack_color(types_mod.rgba(1ub, 2ub, 3ub, 4ub)), 0x04030201u)
    expect_eq(batch2d_mod.pack_color(types_mod.WHITE), 0xFFFFFFFFu)

    let sprite = batch2d_mod.SpriteDesc.create()
    expect_eq(sprite.blend, batch2d_mod.BLEND_ALPHA)
    expect_eq(sprite.color.r, 255ub)
    expect_eq(sprite.color.g, 255ub)
    expect_eq(sprite.color.b, 255ub)
    expect_eq(sprite.color.a, 255ub)
    expect_eq(sprite.layer, 0u)
    expect_eq(sprite.order, 0u)
    expect(sprite.rotation == 0.0)

    let text = batch2d_mod.TextDesc.create()
    expect_eq(text.blend, batch2d_mod.BLEND_ALPHA)
    expect(text.size == 8.0)
    expect_eq(text.color.a, 255ub)
    expect(text.align == text_mod.TextAlign.left)
    expect(text.wrap_width == 0.0)

    let rect = batch2d_mod.RectDesc.create()
    expect_eq(rect.blend, batch2d_mod.BLEND_ALPHA)
    expect_eq(rect.color.r, 255ub)


@[test]
function test_draw_run_grouping() -> void:
    let no_clip = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
    let clip_a = types_mod.Rect(x = 1.0, y = 2.0, width = 30.0, height = 40.0)
    let clip_b = types_mod.Rect(x = 5.0, y = 2.0, width = 30.0, height = 40.0)

    let first = make_draw_command(0u, 0u, 1u, 7u, 2u, 3u, no_clip)
    let different_order = make_draw_command(0u, 0u, 1u, 7u, 2u, 9u, no_clip)
    let different_layer = make_draw_command(0u, 5u, 1u, 7u, 2u, 3u, no_clip)
    expect(batch2d_mod.same_draw_run(first, different_order))
    expect(batch2d_mod.same_draw_run(first, different_layer))

    let different_texture = make_draw_command(0u, 0u, 1u, 8u, 2u, 3u, no_clip)
    let different_blend = make_draw_command(0u, 0u, 2u, 7u, 2u, 3u, no_clip)
    let different_material = make_draw_command(0u, 0u, 1u, 7u, 3u, 3u, no_clip)
    let different_pass = make_draw_command(1u, 0u, 1u, 7u, 2u, 3u, no_clip)
    let clipped = make_draw_command(0u, 0u, 1u, 7u, 2u, 3u, clip_a)
    let clipped_other = make_draw_command(0u, 0u, 1u, 7u, 2u, 3u, clip_b)
    let clipped_same = make_draw_command(0u, 0u, 1u, 7u, 2u, 9u, clip_a)

    expect(not batch2d_mod.same_draw_run(first, different_texture))
    expect(not batch2d_mod.same_draw_run(first, different_blend))
    expect(not batch2d_mod.same_draw_run(first, different_material))
    expect(not batch2d_mod.same_draw_run(first, different_pass))
    expect(not batch2d_mod.same_draw_run(first, clipped))
    expect(not batch2d_mod.same_draw_run(clipped, clipped_other))
    expect(batch2d_mod.same_draw_run(clipped, clipped_same))


@[test]
function test_font_atlas_and_text_metrics() -> void:
    var pixels: array[ubyte, 24576]
    expect(font8x8.write_atlas_rgba(pixels.as_span()))
    expect_eq(font8x8.glyph_row(65, 0), 0x30ub)
    expect_eq(font8x8.glyph_row(32, 0), 0ub)
    expect_eq(font8x8.glyph_row(200, 0), 0ub)

    let uv = font8x8.glyph_uv(65)
    expect(near(uv.x, 0.0625))
    expect(near(uv.y, 0.3333333))
    expect(near(uv.width, 0.0625))
    expect(near(uv.height, 0.1666667))

    let space_alpha_offset = 3
    expect_eq(pixels[space_alpha_offset], 0ub)
    let glyph_pixel_x = 8 + 2
    let glyph_pixel_y = 16
    let glyph_alpha = (glyph_pixel_y * 128 + glyph_pixel_x) * 4 + 3
    expect_eq(pixels[ptr_uint<-glyph_alpha], 255ub)
    let glyph_empty_x = 8
    let glyph_empty_alpha = (glyph_pixel_y * 128 + glyph_empty_x) * 4 + 3
    expect_eq(pixels[ptr_uint<-glyph_empty_alpha], 0ub)

    var too_small: array[ubyte, 16]
    expect(not font8x8.write_atlas_rgba(too_small.as_span()))

    let font = text_mod.Font(
        texture = handle_mod.Handle[resources_mod.Texture].invalid(),
        cell_width = 8u,
        cell_height = 8u,
        atlas_width = 128u,
        atlas_height = 48u,
        kind = text_mod.FontKind.bitmap8x8,
        base_size = 8.0,
        ascent = 8.0,
        descent = 0.0,
        line_gap = 0.0,
        line_height_px = 8.0,
        glyphs = null,
        glyph_count = 0u,
    )
    let single = font.measure("Hi", 8.0)
    expect(near(single.width, 16.0))
    expect(near(single.height, 8.0))
    expect_eq(single.line_count, 1u)

    let multiline = font.measure("Hi\nA", 16.0)
    expect(near(multiline.width, 32.0))
    expect(near(multiline.height, 32.0))
    expect_eq(multiline.line_count, 2u)

    let trailing = font.measure("A\n", 8.0)
    expect(near(trailing.width, 8.0))
    expect(near(trailing.height, 16.0))
    expect_eq(trailing.line_count, 2u)

    let empty = font.measure("", 8.0)
    expect(empty.width == 0.0)
    expect(empty.height == 0.0)
    expect_eq(empty.line_count, 0u)
    let non_ascii = font.measure("é", 8.0)
    expect(non_ascii.width == 0.0)
    expect(near(non_ascii.height, 8.0))
    expect_eq(non_ascii.line_count, 1u)
    expect(near(font.advance(16.0), 16.0))
    expect(near(font.line_height(16.0), 16.0))
    expect(near(font.advance(0.0), 8.0))

    let wrapped = font.measure_wrapped("AA BB", 8.0, 24.0)
    expect(near(wrapped.width, 16.0))
    expect(near(wrapped.height, 16.0))
    expect_eq(wrapped.line_count, 2u)
    let first_line = font.next_line("AA BB", 0, 8.0, 24.0).unwrap()
    expect_eq(first_line.start, 0)
    expect_eq(first_line.end, 2)
    expect_eq(first_line.next_start, 3)
    expect(near(first_line.width, 16.0))
    expect(not first_line.had_newline)
    let second_line = font.next_line("AA BB", first_line.next_start, 8.0, 24.0).unwrap()
    expect_eq(second_line.start, 3)
    expect_eq(second_line.end, 5)
    expect(near(second_line.width, 16.0))
    let forced = font.next_line("A\nB", 0, 8.0, 0.0).unwrap()
    expect_eq(forced.end, 1)
    expect_eq(forced.next_start, 2)
    expect(forced.had_newline)


@[test]
function test_camera2d_roundtrip_and_matrix() -> void:
    let default_camera = camera_mod.Camera2D.create()
    expect(default_camera.zoom == 1.0)
    expect(default_camera.rotation == 0.0)
    expect(default_camera.position.x == 0.0 and default_camera.position.y == 0.0)

    let viewport = types_mod.Rect(x = 10.0, y = 20.0, width = 800.0, height = 600.0)
    var camera = camera_mod.Camera2D.for_viewport(viewport)
    camera.position = vec2(x = 120.0, y = -40.0)
    camera.zoom = 2.5
    camera.rotation = 0.7
    let world = vec2(x = 77.5, y = -12.25)
    let screen = camera.world_to_screen(world)
    let back = camera.screen_to_world(screen)
    expect(near(back.x, world.x))
    expect(near(back.y, world.y))

    let clip = camera_mod.mat4_mul_vec4(
        camera.matrix(),
        vec4(x = world.x, y = world.y, z = 0.0, w = 1.0),
    )
    let expected_ndc_x = (screen.x - viewport.x) / viewport.width * 2.0 - 1.0
    let expected_ndc_y = 1.0 - (screen.y - viewport.y) / viewport.height * 2.0
    expect(near(clip.x, expected_ndc_x))
    expect(near(clip.y, expected_ndc_y))
    expect(near(clip.w, 1.0))

    let moved = camera.screen_to_world(vec2(x = 410.0, y = 320.0))
    expect(near(moved.x, 120.0))
    expect(near(moved.y, -40.0))

    camera.zoom = 0.0
    expect(camera.safe_zoom() == 1.0)
    camera.zoom = 1.0
    camera.zoom_by(2.0)
    expect(near(camera.zoom, 2.0))


@[test]
function test_camera3d_view_and_projection() -> void:
    let defaults = camera_mod.Camera3D.create()
    expect(defaults.projection == camera_mod.CameraProjection.PERSPECTIVE)
    expect(defaults.far_plane > defaults.near_plane)

    var camera = camera_mod.Camera3D.create()
    camera.position = vec3(x = 0.0, y = 0.0, z = 5.0)
    camera.target = vec3(x = 0.0, y = 0.0, z = 0.0)
    camera.up = vec3(x = 0.0, y = 1.0, z = 0.0)
    camera.near_plane = 0.1
    camera.far_plane = 100.0

    let view = camera.view_matrix()
    let target_view = camera_mod.mat4_mul_vec4(
        view,
        vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
    )
    expect(near(target_view.x, 0.0))
    expect(near(target_view.y, 0.0))
    expect(near(target_view.z, 5.0))

    let clip = camera_mod.mat4_mul_vec4(
        camera.view_projection(1.0),
        vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
    )
    expect(near(clip.x, 0.0))
    expect(near(clip.y, 0.0))
    expect(clip.w > 0.0)
    let ndc_z = clip.z / clip.w
    expect(ndc_z > 0.9 and ndc_z < 1.0)

    let near_point = camera_mod.mat4_mul_vec4(
        camera.view_projection(1.0),
        vec4(x = 0.0, y = 0.0, z = 5.0 - camera.near_plane, w = 1.0),
    )
    expect(near(near_point.z / near_point.w, 0.0))
    let far_point = camera_mod.mat4_mul_vec4(
        camera.view_projection(1.0),
        vec4(x = 0.0, y = 0.0, z = 5.0 - camera.far_plane, w = 1.0),
    )
    expect(near(far_point.z / far_point.w, 1.0))

    camera.projection = camera_mod.CameraProjection.ORTHOGRAPHIC
    camera.ortho_height = 10.0
    let ortho = camera.projection_matrix(2.0)
    let ortho_x = camera_mod.mat4_mul_vec4(ortho, vec4(x = 10.0, y = 5.0, z = 0.1, w = 1.0))
    expect(near(ortho_x.x, 1.0))
    expect(near(ortho_x.y, 1.0))
    expect(near(ortho_x.z, 0.0))
    let ortho_far = camera_mod.mat4_mul_vec4(ortho, vec4(x = 0.0, y = 0.0, z = 100.0, w = 1.0))
    expect(near(ortho_far.z, 1.0))


@[test]
function test_mat4_transform_helpers() -> void:
    let translated = camera_mod.mat4_mul_vec4(
        camera_mod.mat4_translation(vec3(x = 2.0, y = -3.0, z = 4.5)),
        vec4(x = 1.0, y = 2.0, z = 3.0, w = 1.0),
    )
    expect(near(translated.x, 3.0))
    expect(near(translated.y, -1.0))
    expect(near(translated.z, 7.5))
    expect(near(translated.w, 1.0))

    let scaled = camera_mod.mat4_mul_vec4(
        camera_mod.mat4_scale(vec3(x = 2.0, y = 0.5, z = -1.0)),
        vec4(x = 3.0, y = 4.0, z = 5.0, w = 1.0),
    )
    expect(near(scaled.x, 6.0))
    expect(near(scaled.y, 2.0))
    expect(near(scaled.z, -5.0))

    let source = vec4(x = 1.0, y = 0.0, z = 0.0, w = 1.0)
    let quarter_turn = 1.5707963267948966
    let rotated_z = camera_mod.mat4_mul_vec4(camera_mod.mat4_rotation_z(quarter_turn), source)
    expect(near(rotated_z.x, 0.0))
    expect(near(rotated_z.y, 1.0))
    let rotated_y = camera_mod.mat4_mul_vec4(camera_mod.mat4_rotation_y(quarter_turn), source)
    expect(near(rotated_y.x, 0.0))
    expect(near(rotated_y.z, -1.0))
    let rotated_x = camera_mod.mat4_mul_vec4(
        camera_mod.mat4_rotation_x(quarter_turn),
        vec4(x = 0.0, y = 1.0, z = 0.0, w = 1.0),
    )
    expect(near(rotated_x.y, 0.0))
    expect(near(rotated_x.z, 1.0))


@[test]
function test_render_target_mesh_material_types() -> void:
    expect_eq(ptr_uint<-size_of (renderer3d_mod.MeshVertex), 32)
    expect(renderer3d_mod.MESH_VERTEX_BYTES == 32u)
    expect_eq(resources_mod.RENDER_TARGET_TAG, 4ub)
    expect_eq(resources_mod.TEXTURE_FORMAT_RGBA8, 4)
    expect_eq(resources_mod.TEXTURE_FORMAT_RGBA16F, 29)
    expect_eq(resources_mod.TEXTURE_FORMAT_DEPTH32F, 60)
    expect_eq(renderer3d_mod.SWAPCHAIN.raw_id(), 0)

    let material = renderer3d_mod.Material.create()
    expect(material.lit)
    expect(material.color == types_mod.WHITE)
    expect(near(material.light_intensity, 1.0))
    expect(material.light_direction.length_squared() > 0.0)
    expect_eq(material.texture.raw_id(), resources_mod.TEX_WHITE.raw_id())
    expect_eq(material.sampler.raw_id(), resources_mod.SAMPLER_LINEAR.raw_id())

    var resources = resources_mod.Resources.empty()
    let closed_device = device_mod.GpuDevice.closed()
    defer: resources.release(ref_of(closed_device))
    expect(resources.render_target_info(renderer3d_mod.SWAPCHAIN).is_none())
    expect_eq(resources.render_target_color_texture(renderer3d_mod.SWAPCHAIN).raw_id(), 0u)
    expect_eq(resources.render_target_depth_texture(renderer3d_mod.SWAPCHAIN).raw_id(), 0u)
    expect(resources.raw_render_target_color(renderer3d_mod.SWAPCHAIN) == null)
    expect(resources.raw_render_target_depth(renderer3d_mod.SWAPCHAIN) == null)

    var renderer = renderer3d_mod.Renderer3D.create()
    expect(renderer.ready)
    expect(renderer.active_pass == null)
    expect(renderer.active_compute_pass == null)
    expect_eq(renderer.compute_pipelines.slot_count(), 0)

    var gpu = device_mod.GpuDevice.closed()
    renderer.release(ref_of(gpu))
    expect(not renderer.ready)
    expect(renderer.active_pass == null)
    expect(renderer.active_compute_pass == null)


@[test]
function test_shader_reflection_and_builtin_sources() -> void:
    expect(shaders_mod.SPRITE2D_SHADER_KEY != ulong<-0)
    expect(shaders_mod.MESH3D_LIT_SHADER_KEY != ulong<-0)
    expect(shaders_mod.MESH3D_UNLIT_SHADER_KEY != ulong<-0)
    expect(shaders_mod.MESH3D_LIT_SHADER_KEY != shaders_mod.MESH3D_UNLIT_SHADER_KEY)

    let source = c"Texture2D<float4> tex : register(t0, space2);\nSamplerState samp : register(s0, space2);\ncbuffer U : register(b0, space3) { float4 tint; };\nfloat4 main(float2 uv : TEXCOORD0) : SV_Target0 { return tex.Sample(samp, uv) * tint; }\n"
    let reflection = shaders_mod.reflect_hlsl_graphics(
        source,
        c"main",
        sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_FRAGMENT,
    )
    match reflection:
        Option.some as payload:
            expect_eq(payload.value.resources.uniform_buffers, 1u)
            expect_eq(payload.value.resources.samplers, 1u)
            expect_eq(payload.value.resources.storage_textures, 0u)
            expect_eq(payload.value.num_inputs, 1u)
            expect_eq(payload.value.num_outputs, 1u)
            expect_eq(payload.value.inputs[0].location, 0u)
            expect_eq(payload.value.inputs[0].vector_size, 2u)
            expect(payload.value.inputs[0].name_len > 0)
            expect_eq(payload.value.inputs[0].name_str().len, payload.value.inputs[0].name_len)
            expect_eq(payload.value.outputs[0].vector_size, 4u)
        Option.none:
            fatal(c"shader reflection test failed")

    let compute_source = c"RWStructuredBuffer<uint> output : register(u0, space1);\n[numthreads(64,1,1)]\nvoid main(uint3 id : SV_DispatchThreadID) { output[id.x] = id.x; }\n"
    let compute_reflection = shaders_mod.reflect_hlsl_compute(compute_source, c"main")
    match compute_reflection:
        Option.some as payload:
            expect_eq(payload.value.readwrite_storage_buffers, 1u)
            expect_eq(payload.value.uniform_buffers, 0u)
            expect_eq(payload.value.threadcount_x, 64u)
            expect_eq(payload.value.threadcount_y, 1u)
            expect_eq(payload.value.threadcount_z, 1u)
        Option.none:
            fatal(c"compute shader reflection test failed")


@[test]
function test_zero_initialized_descriptor_defaults() -> void:
    expect_eq(batch2d_mod.BLEND_ALPHA, 0u)
    let zero_sprite = zero[batch2d_mod.SpriteDesc]
    expect_eq(zero_sprite.blend, batch2d_mod.BLEND_ALPHA)
    expect(types_mod.resolve_tint(zero_sprite.color) == types_mod.WHITE)
    let zero_text = zero[batch2d_mod.TextDesc]
    expect_eq(zero_text.blend, batch2d_mod.BLEND_ALPHA)
    expect(types_mod.resolve_tint(zero_text.color) == types_mod.WHITE)
    let zero_rect = zero[batch2d_mod.RectDesc]
    expect_eq(zero_rect.blend, batch2d_mod.BLEND_ALPHA)
    expect(types_mod.resolve_tint(zero_rect.color) == types_mod.WHITE)
    let zero_rounded = zero[batch2d_mod.RoundedRectDesc]
    expect_eq(zero_rounded.blend, batch2d_mod.BLEND_ALPHA)
    expect(types_mod.resolve_tint(zero_rounded.color) == types_mod.WHITE)
    let zero_material = zero[renderer3d_mod.Material]
    expect(types_mod.resolve_tint(zero_material.color) == types_mod.WHITE)
    expect(not zero_material.lit)


@[test]
function test_sprite_sheet_and_animation() -> void:
    let sheet = batch2d_mod.SpriteSheet.create(
        handle_mod.Handle[resources_mod.Texture].invalid(),
        16u,
        16u,
        4u,
        2u,
        2u,
        1u,
    )
    expect_eq(sheet.frame_count(), 8u)
    let frame_size = sheet.frame_size()
    expect(frame_size.x == 16.0 and frame_size.y == 16.0)
    let uv0 = sheet.frame_uv(0u) else:
        expect(false, "frame 0 uv")
        return
    expect(near(uv0.x, 1.0 / 72.0))
    expect(near(uv0.y, 1.0 / 36.0))
    expect(near(uv0.z, 17.0 / 72.0))
    expect(near(uv0.w, 17.0 / 36.0))
    let uv5 = sheet.frame_uv(5u) else:
        expect(false, "frame 5 uv")
        return
    expect(near(uv5.x, 19.0 / 72.0))
    expect(near(uv5.y, 19.0 / 36.0))
    expect(near(uv5.z, 35.0 / 72.0))
    expect(near(uv5.w, 35.0 / 36.0))
    expect(sheet.frame_uv(8u).is_none())

    let animation = batch2d_mod.SpriteAnimation.create(2u, 4u, 8.0, true)
    expect_eq(animation.frame_at(0.0).unwrap(), 2u)
    expect_eq(animation.frame_at(0.125).unwrap(), 3u)
    expect_eq(animation.frame_at(0.5).unwrap(), 2u)
    let non_looping = batch2d_mod.SpriteAnimation.create(2u, 4u, 8.0, false)
    expect_eq(non_looping.frame_at(0.0).unwrap(), 2u)
    expect_eq(non_looping.frame_at(1.0).unwrap(), 5u)
