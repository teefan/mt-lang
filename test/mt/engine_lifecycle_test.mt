import std.engine.assets as assets_mod
import std.engine.audio as engine_audio
import std.engine.context as context_mod
import std.engine.gfx.device as device_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.shaders as shaders_mod
import std.engine.handle as handle_mod
import std.string as string


const PCM_FRAMES: array[float, 8] = array[float, 8](
    0.0, 0.0,
    0.5, 0.5,
    -0.5, -0.5,
    0.0, 0.0,
)


@[test]
function test_audio_load_failures_are_recoverable() -> void:
    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()
    let missing_wav = backend.load_clip("__mtc_engine_missing_clip.wav")
    expect(not missing_wav.is_valid())
    let missing_ogg = backend.load_stream("__mtc_engine_missing_stream.ogg")
    expect(not missing_ogg.is_valid())


@[test]
function test_audio_unload_invalidates_handle() -> void:
    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()
    let clip = backend.create_clip_from_pcm(PCM_FRAMES.as_span(), 48000)
    expect(clip.is_valid())
    expect(backend.has_clip(clip))
    expect(backend.unload_clip(clip))
    expect(not backend.has_clip(clip))
    expect(not backend.unload_clip(clip))
    let stream = backend.create_stream_from_pcm(PCM_FRAMES.as_span(), 48000)
    expect(stream.is_valid())
    expect(backend.has_stream(stream))
    expect(backend.unload_stream(stream))
    expect(not backend.has_stream(stream))
    expect(not backend.unload_stream(stream))


@[test]
function test_shader_compile_failures_are_recoverable() -> void:
    var device = device_mod.GpuDevice.closed()
    let pair = shaders_mod.compile_hlsl_program_auto(
        ref_of(device),
        c"invalid",
        c"main",
        c"invalid",
        c"main",
    )
    expect(pair.is_none())
    var cache = shaders_mod.ShaderCache.create()
    let cached = cache.get_or_compile_hlsl(
        ref_of(device),
        1ul,
        c"invalid",
        c"main",
        c"invalid",
        c"main",
    )
    expect(cached.is_none())


@[test]
function test_asset_watch_cleanup() -> void:
    var manager = assets_mod.AssetManager.create(false)
    defer: manager.release()
    expect_eq(manager.watch_count(), 0)
    manager.watches.push(assets_mod.WatchEntry(
        kind = assets_mod.WatchKind.texture,
        source_path = string.String.from_str("watched-a.png"),
        target_raw = 42ul,
        modified_seconds = 0,
        modified_nanoseconds = 0,
        has_baseline = false,
    ))
    manager.watches.push(assets_mod.WatchEntry(
        kind = assets_mod.WatchKind.shader,
        source_path = string.String.from_str("watched-b.hlsl"),
        target_raw = 99ul,
        modified_seconds = 0,
        modified_nanoseconds = 0,
        has_baseline = false,
    ))
    expect_eq(manager.watch_count(), 2)
    expect_eq(manager.drop_watches(42ul), 1)
    expect_eq(manager.watch_count(), 1)
    expect_eq(manager.drop_watches(100ul), 0)
    expect_eq(manager.drop_watches(99ul), 1)
    expect_eq(manager.watch_count(), 0)


@[test]
function test_headless_asset_state_and_release() -> void:
    var config = context_mod.EngineConfig.create()
    var context = context_mod.EngineContext.create(config)
    defer: context.release()
    let invalid_texture = handle_mod.Handle[resources_mod.Texture].invalid()
    expect(context.texture_state(invalid_texture) == assets_mod.LoadState.failed)
    expect(not context.texture_release(invalid_texture))

    let clip = context.audio_load_async("__mtc_engine_missing_async_clip.wav")
    expect(clip.is_valid())
    expect(context.audio_clip_state(clip) == assets_mod.LoadState.pending)
    let _ = context.begin_frame(0ul)
    context.end_frame()
    expect(context.audio_clip_state(clip) == assets_mod.LoadState.failed)
    expect(context.audio.has_clip(clip))
    expect(context.audio_clip_release(clip))
    expect(not context.audio.has_clip(clip))
    expect(context.audio_clip_state(clip) == assets_mod.LoadState.failed)
    expect(not context.audio_clip_release(clip))
