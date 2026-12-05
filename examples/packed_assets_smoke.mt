## Runtime smoke for packed fonts and shaders. Run under Xvfb.

import std.asset_pack as pack
import std.fs as fs
import std.path as path_ops
import std.raylib as rl
import std.raylib.packed_assets as rl_assets
import std.string as string
import std.vec as vec

const FONT_SOURCE: str = "third_party/imgui-upstream/misc/fonts/DroidSans.ttf"
const VERTEX_SOURCE: str = "examples/raylib/resources/shaders/glsl330/base.vs"
const FRAGMENT_SOURCE: str = "examples/raylib/resources/shaders/glsl330/base.fs"


function cleanup_dir(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    dir.release()


function add_source(sources: ref[vec.Vec[string.String]], path: str) -> void:
    sources.push(string.String.from_str(path))


function main() -> int:
    var root = fs.create_temporary_directory_in_system_temp("mtc_pack_smoke_") else:
        return 1
    defer: cleanup_dir(ref_of(root))

    var pack_path = path_ops.join(root.as_str(), "assets.mtpack")
    defer: pack_path.release()

    var sources = vec.Vec[string.String].create()
    defer:
        var i: ptr_uint = 0
        while i < sources.len():
            let source = sources.get(i) else:
                break
            unsafe: read(source).release()
            i += 1
        sources.release()
    add_source(ref_of(sources), FONT_SOURCE)
    add_source(ref_of(sources), VERTEX_SOURCE)
    add_source(ref_of(sources), FRAGMENT_SOURCE)

    match pack.write(pack_path.as_str(), sources.as_span()):
        Result.success as written:
            let _ = written.value
        Result.failure as write_failure:
            var write_error = write_failure.error
            write_error.release()
            return 2

    var reader: pack.Reader
    match pack.open(pack_path.as_str()):
        Result.success as opened:
            reader = opened.value
        Result.failure:
            return 3
    defer: reader.close()

    rl.init_window(320, 240, "packed assets smoke")
    defer: rl.close_window()

    let font = rl_assets.load_font(reader, "DroidSans.ttf", 24) else as error:
        return 4
    defer: rl.unload_font(font)

    let shader = rl_assets.load_shader(reader, "base.vs", "base.fs") else as error:
        return 5
    defer: rl.unload_shader(shader)

    rl.draw_text_ex(font, "packed font", rl.Vector2(x = 10.0, y = 10.0), 24.0, 1.0, rl.RAYWHITE)
    rl.begin_shader_mode(shader)
    rl.end_shader_mode()
    rl.end_drawing()
    return 0
