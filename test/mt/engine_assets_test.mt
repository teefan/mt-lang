import std.bytes as bytes
import std.engine.assets as assets_mod
import std.engine.context as context_mod
import std.engine.handle as handle_mod
import std.engine.vfs as vfs_mod
import std.fs as fs
import std.path as path_ops
import std.sdl3 as sdl
import std.str as text_ops
import std.string as string
import std.vec as vec


function create_temp_dir(prefix: str) -> string.String:
    match fs.create_temporary_directory_in_system_temp(prefix):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "create temporary directory")
            return string.String.create()
        Result.success as payload:
            return payload.value


function cleanup_dir(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    dir.release()


function write_text_file(path: str, content: str) -> bool:
    match fs.write_text(path, content):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


function push_ascii(dst: ref[vec.Vec[ubyte]], text: str) -> void:
    var index: ptr_uint = 0
    while index < text.len:
        dst.push(text.byte_at(index))
        index += 1


function push_u16(dst: ref[vec.Vec[ubyte]], value: uint) -> void:
    dst.push(ubyte<-(value & 0xFFu))
    dst.push(ubyte<-((value >> 8) & 0xFFu))


function push_u32(dst: ref[vec.Vec[ubyte]], value: uint) -> void:
    dst.push(ubyte<-(value & 0xFFu))
    dst.push(ubyte<-((value >> 8) & 0xFFu))
    dst.push(ubyte<-((value >> 16) & 0xFFu))
    dst.push(ubyte<-((value >> 24) & 0xFFu))


function write_wav_file(path: str, frames: uint, sample_value: uint) -> bool:
    let data_size = frames * 4u
    var data = vec.Vec[ubyte].create()
    defer: data.release()
    push_ascii(ref_of(data), "RIFF")
    push_u32(ref_of(data), 36u + data_size)
    push_ascii(ref_of(data), "WAVE")
    push_ascii(ref_of(data), "fmt ")
    push_u32(ref_of(data), 16u)
    push_u16(ref_of(data), 1u)
    push_u16(ref_of(data), 2u)
    push_u32(ref_of(data), 48000u)
    push_u32(ref_of(data), 192000u)
    push_u16(ref_of(data), 4u)
    push_u16(ref_of(data), 16u)
    push_ascii(ref_of(data), "data")
    push_u32(ref_of(data), data_size)
    var frame: uint = 0u
    while frame < frames:
        push_u16(ref_of(data), sample_value)
        push_u16(ref_of(data), sample_value)
        frame += 1u
    match fs.write_bytes(path, data.as_span()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            return true


function wait_request(
    manager: ref[assets_mod.AssetManager],
    request: handle_mod.Handle[assets_mod.FileRequest],
) -> assets_mod.LoadState:
    var attempts = 0
    while attempts < 5000:
        manager.poll()
        let state = manager.file_state(request)
        if state != assets_mod.LoadState.pending:
            return state
        sdl.delay(1u)
        attempts += 1
    return assets_mod.LoadState.pending


@[test]
function test_asset_manager_async_file_load() -> void:
    var root = create_temp_dir("mtc_assets_async_")
    defer: cleanup_dir(ref_of(root))
    var hello_path = path_ops.join(root.as_str(), "hello.txt")
    defer: hello_path.release()
    expect(write_text_file(hello_path.as_str(), "hello async"))
    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let mount_handle = vfs.mount_directory("assets://", root.as_str()).unwrap()
    var manager = assets_mod.AssetManager.create(false)
    defer: manager.release()

    let request = manager.file_load_async(ref_of(vfs), "assets://hello.txt")
    let state = wait_request(ref_of(manager), request)
    expect(state == assets_mod.LoadState.ready)
    let text_opt = manager.file_text(request)
    let text_value = text_opt else:
        expect(false, "async file text")
        return
    var text = text_value
    expect(text.as_str().equal("hello async"))
    text.release()
    let bytes_opt = manager.file_bytes(request)
    let bytes_value = bytes_opt else:
        expect(false, "async file bytes")
        return
    var copied = bytes_value
    expect_eq(copied.len, 11)
    copied.release()
    expect(manager.release_file(request))
    expect(manager.file_state(request) == assets_mod.LoadState.failed)

    let direct = manager.file_load_async(ref_of(vfs), hello_path.as_str())
    expect(wait_request(ref_of(manager), direct) == assets_mod.LoadState.ready)
    let direct_text_opt = manager.file_text(direct)
    let direct_text_value = direct_text_opt else:
        expect(false, "direct path file text")
        return
    var direct_text = direct_text_value
    expect(direct_text.as_str().equal("hello async"))
    direct_text.release()
    expect(manager.release_file(direct))

    let missing = manager.file_load_async(ref_of(vfs), "assets://missing.txt")
    let missing_state = wait_request(ref_of(manager), missing)
    expect(missing_state == assets_mod.LoadState.failed)
    match manager.file_text(missing):
        Option.some as payload:
            var extra = payload.value
            extra.release()
            expect(false, "missing file should not have text")
        Option.none:
            pass
    expect(manager.release_file(missing))
    expect(vfs.unmount(mount_handle))


@[test]
function test_asset_manager_virtual_sources_and_utf8() -> void:
    var vfs = vfs_mod.Vfs.create()
    defer: vfs.release()
    let content = "memory asset"
    let content_bytes = text_ops.as_byte_span(content)
    let mount_handle = vfs.mount_memory("mem://blob.txt", content_bytes).unwrap()
    var manager = assets_mod.AssetManager.create(false)
    defer: manager.release()
    let request = manager.file_load_async(ref_of(vfs), "mem://blob.txt")
    expect(manager.file_state(request) == assets_mod.LoadState.ready)
    let text_opt = manager.file_text(request)
    let text_value = text_opt else:
        expect(false, "memory file text")
        return
    var text = text_value
    expect(text.as_str().equal(content))
    text.release()
    expect(manager.release_file(request))

    let invalid_data = array[ubyte, 3](0xFFub, 0xFEub, 0x80ub)
    let invalid_handle = vfs.mount_memory("bad://raw.bin", invalid_data.as_span()).unwrap()
    let invalid_request = manager.file_load_async(ref_of(vfs), "bad://raw.bin")
    expect(manager.file_state(invalid_request) == assets_mod.LoadState.ready)
    match manager.file_text(invalid_request):
        Option.some as payload:
            var extra = payload.value
            extra.release()
            expect(false, "invalid UTF-8 should not decode")
        Option.none:
            pass
    expect(manager.release_file(invalid_request))
    expect(vfs.unmount(invalid_handle))
    expect(vfs.unmount(mount_handle))


@[test]
function test_engine_context_headless_asset_polling() -> void:
    var root = create_temp_dir("mtc_context_assets_")
    defer: cleanup_dir(ref_of(root))
    var hello_path = path_ops.join(root.as_str(), "hello.txt")
    defer: hello_path.release()
    expect(write_text_file(hello_path.as_str(), "context asset"))
    var config = context_mod.EngineConfig.create()
    var context = context_mod.EngineContext.create(config)
    defer: context.release()
    let mount_handle = context.vfs.mount_directory("assets://", root.as_str()).unwrap()
    let invalid_texture = context.texture_load("assets://hello.txt")
    expect(not invalid_texture.is_valid())
    let request = context.file_load_async("assets://hello.txt")
    var attempts = 0
    var ready = false
    while attempts < 5000:
        let _ = context.begin_frame(sdl.get_ticks_ns())
        context.end_frame()
        if context.assets.file_state(request) == assets_mod.LoadState.ready:
            ready = true
            break
        sdl.delay(1u)
        attempts += 1
    expect(ready)
    let text_opt = context.assets.file_text(request)
    let text_value = text_opt else:
        expect(false, "context asset text")
        return
    var text = text_value
    expect(text.as_str().equal("context asset"))
    text.release()
    expect(context.assets.release_file(request))
    expect(context.vfs.unmount(mount_handle))


@[test]
function test_asset_manager_audio_async_and_hot_reload() -> void:
    var root = create_temp_dir("mtc_audio_assets_")
    defer: cleanup_dir(ref_of(root))
    var wav_path = path_ops.join(root.as_str(), "clip.wav")
    defer: wav_path.release()
    expect(write_wav_file(wav_path.as_str(), 240u, 1000u))
    var config = context_mod.EngineConfig.create()
    config.hot_reload = true
    var context = context_mod.EngineContext.create(config)
    defer: context.release()
    let mount_handle = context.vfs.mount_directory("assets://", root.as_str()).unwrap()
    let clip = context.audio_load_async("assets://clip.wav")
    expect(clip.is_valid())
    let placeholder_opt = context.audio.clips.at(clip)
    let placeholder = placeholder_opt else:
        expect(false, "audio placeholder clip")
        return
    expect_eq(placeholder.frame_count, 0u)

    var loaded = false
    var attempts = 0
    while attempts < 3000:
        let _ = context.begin_frame(sdl.get_ticks_ns())
        context.end_frame()
        let clip_opt = context.audio.clips.at(clip)
        let current = clip_opt else:
            expect(false, "audio clip slot")
            return
        if current.frame_count == 240u:
            loaded = true
            break
        sdl.delay(1u)
        attempts += 1
    expect(loaded, "async audio clip load")

    sdl.delay(20u)
    expect(write_wav_file(wav_path.as_str(), 480u, 2000u))
    var reloaded = false
    attempts = 0
    while attempts < 3000:
        let _ = context.begin_frame(sdl.get_ticks_ns())
        context.end_frame()
        let clip_opt = context.audio.clips.at(clip)
        let current = clip_opt else:
            expect(false, "audio clip slot after reload")
            return
        if current.frame_count == 480u:
            reloaded = true
            break
        sdl.delay(2u)
        attempts += 1
    expect(reloaded, "audio clip mtime hot reload")
    let final_opt = context.audio.clips.at(clip)
    let final_clip = final_opt else:
        expect(false, "final audio clip")
        return
    expect(final_clip.samples != null)
    expect(context.vfs.unmount(mount_handle))


@[test]
function test_asset_catalog_parsing_and_lookup() -> void:
    var catalog = assets_mod.AssetCatalog.create()
    defer: catalog.release()
    let manifest = (
        "# named assets\n"
        "\n"
        "texture player assets://player.png\n"
        "audio_clip boom assets://boom.wav\n"
        "font ui assets://ui.ttf\n"
    )
    expect(catalog.parse(manifest))
    expect_eq(catalog.count(), 3)
    let player = catalog.find("player") else:
        expect(false, "find player")
        return
    expect(player.kind == assets_mod.AssetType.texture)
    expect(player.path.equal("assets://player.png"))
    let ui = catalog.find("ui") else:
        expect(false, "find ui")
        return
    expect(ui.kind == assets_mod.AssetType.font)
    expect(catalog.find("missing").is_none())
    expect(not catalog.add("player", "assets://other.png", assets_mod.AssetType.texture))
    expect(not catalog.parse("texture onlyname\n"))
    expect_eq(catalog.count(), 0)
    expect(not catalog.parse("texture dup assets://one.png\ntexture dup assets://two.png\n"))
    expect_eq(catalog.count(), 0)


@[test]
function test_engine_context_asset_catalog_load() -> void:
    var config = context_mod.EngineConfig.create()
    var context = context_mod.EngineContext.create(config)
    defer: context.release()
    let manifest = "texture player assets://player.png\nfont ui assets://ui.ttf\n"
    let manifest_bytes = text_ops.as_byte_span(manifest)
    let mount = context.vfs.mount_memory("mem://manifest.txt", manifest_bytes).unwrap()
    expect(context.catalog_load("mem://manifest.txt"))
    let player = context.catalog.find("player") else:
        expect(false, "find player")
        return
    expect(player.kind == assets_mod.AssetType.texture)
    expect(player.path.equal("assets://player.png"))
    let missing_texture = context.catalog_texture("ui")
    expect(not missing_texture.is_valid())
    expect(context.vfs.unmount(mount))
