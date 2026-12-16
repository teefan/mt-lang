import std.sdl3 as sdl
import std.shadercross as sc

const HLSL_SOURCE: cstr = c"struct VSOut { float4 pos : SV_Position; }; VSOut main(uint id : SV_VertexID) { VSOut o; o.pos = float4(0.0, 0.0, 0.0, 1.0); return o; }"


function main() -> int:
    if not sc.init():
        fatal(c"could not initialize SDL_shadercross")
    defer: sc.quit()

    let formats = sc.get_spirv_shader_formats() | sc.get_hlsl_shader_formats()
    if formats == 0u:
        fatal(c"SDL_shadercross reported no shader formats")

    var info = zero[sc.HLSL_Info]
    info.source = HLSL_SOURCE
    info.entrypoint = c"main"
    info.shader_stage = sc.ShaderStage.SDL_SHADERCROSS_SHADERSTAGE_VERTEX

    var bytecode_size: ptr_uint = 0
    let bytecode = sc.compile_spirv_from_hlsl(const_ptr_of(info), ptr_of(bytecode_size))
    if bytecode == null:
        fatal(f"HLSL to SPIR-V compilation failed: #{sdl.get_error()}")
    if bytecode_size == 0:
        fatal(c"HLSL to SPIR-V compilation produced empty bytecode")
    sdl.free(bytecode)
    return 0
