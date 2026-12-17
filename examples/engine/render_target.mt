import std.engine.context as context_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.camera as camera_mod
import std.engine.gfx.renderer3d as renderer3d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.input as input_mod
import std.engine.types as types_mod
import std.engine.window as window_mod

const POST_SHADER_KEY: ulong = 0x504F535450524F43
const POST_FRAGMENT_ENTRY: cstr = c"main"

const POST_FRAGMENT_HLSL: cstr = (
    c"Texture2D<float4> scene_tex : register(t0, space2);\n"
    c"SamplerState scene_sampler : register(s0, space2);\n"
    c"struct PSInput\n"
    c"{\n"
    c"    float2 uv : TEXCOORD0;\n"
    c"};\n"
    c"float4 main(PSInput input) : SV_Target0\n"
    c"{\n"
    c"    float3 hdr = scene_tex.Sample(scene_sampler, input.uv).rgb;\n"
    c"    float3 mapped = hdr / (hdr + float3(1.0, 1.0, 1.0));\n"
    c"    float3 color = pow(mapped, float3(1.0 / 2.2, 1.0 / 2.2, 1.0 / 2.2));\n"
    c"    float2 centered = input.uv * 2.0 - float2(1.0, 1.0);\n"
    c"    float vignette = saturate(1.0 - dot(centered, centered) * 0.35);\n"
    c"    return float4(color * vignette, 1.0);\n"
    c"}\n"
)


function main() -> int:
    var config = context_mod.EngineConfig.create()
    config.title = "examples/engine/render_target"
    config.width = 960
    config.height = 540
    var ctx = context_mod.EngineContext.create_windowed(config)
    defer: ctx.release()

    let hdr = ctx.render_target_create_hdr(640u, 360u)
    let hdr_color = ctx.render_target_color_texture(hdr)
    let cube = ctx.mesh_create_cube()
    var material = renderer3d_mod.Material.create()
    material.color = types_mod.rgba(242ub, 132ub, 64ub, 255ub)

    var marker = batch2d_mod.RectDesc.create()
    marker.position = vec2(x = 16.0, y = 16.0)
    marker.size = vec2(x = 96.0, y = 24.0)
    marker.color = types_mod.rgba(48ub, 220ub, 120ub, 255ub)

    var camera = camera_mod.Camera3D.create()
    camera.position = vec3(x = 0.0, y = 0.9, z = 2.6)
    camera.target = vec3(x = 0.0, y = 0.0, z = 0.0)
    camera.up = vec3(x = 0.0, y = 1.0, z = 0.0)

    var angle: float = 0.4
    while ctx.begin_frame(window_mod.ticks_ns()):
        if ctx.input.key_pressed(input_mod.KEY_ESCAPE):
            ctx.request_quit()

        angle += float<-ctx.dt() * 0.9
        let model = camera_mod.mat4_mul(
            camera_mod.mat4_rotation_y(angle),
            camera_mod.mat4_rotation_x(0.55),
        )

        ctx.pass_begin(hdr, types_mod.ColorF.from_rgba(0.04, 0.05, 0.09, 1.0))
        ctx.draw_mesh(cube, material, camera, model)
        ctx.draw_rect(marker)
        ctx.pass_end()

        ctx.pass_begin(renderer3d_mod.SWAPCHAIN, types_mod.ColorF.from_rgba(0.0, 0.0, 0.0, 1.0))
        ctx.draw_fullscreen_shader(
            POST_SHADER_KEY,
            shaders_mod.FULLSCREEN_VERTEX_HLSL,
            shaders_mod.FULLSCREEN_VERTEX_ENTRY,
            POST_FRAGMENT_HLSL,
            POST_FRAGMENT_ENTRY,
            hdr_color,
            resources_mod.SAMPLER_LINEAR,
        )
        ctx.pass_end()
        ctx.end_frame()

    return 0
