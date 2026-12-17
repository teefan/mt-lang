import std.audio as audio_mod
import std.engine.audio as engine_audio

const FOUR_FRAMES: array[float, 8] = array[float, 8](
    0.0, 0.0,
    0.5, 0.5,
    -0.5, -0.5,
    0.0, 0.0,
)


function near(left: float, right: float) -> bool:
    let delta = left - right
    return delta > -0.001 and delta < 0.001


@[test]
function test_audio_backend_headless_voices_and_controls() -> void:
    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()

    expect(backend.is_ready())
    expect(not backend.has_device())
    expect(not backend.is_attempted())
    expect_eq(backend.active_voice_count(), 0)
    expect(backend.voices.items.capacity() >= audio_mod.VOICE_CAPACITY)

    let clip = backend.create_clip_from_pcm(FOUR_FRAMES.as_span(), 48000)
    expect(clip.is_valid())

    let voice = backend.play_clip(
        clip,
        audio_mod.BUS_SFX,
        volume = 0.8,
        pitch = 1.5,
        pan = -0.25,
        priority = 5,
        looping = true,
    )
    expect(voice.is_valid())
    expect_eq(backend.active_voice_count(), 1)
    expect(backend.is_voice_active(voice))

    let slot = backend.voices.at(voice).unwrap().mixer_slot
    expect(near(backend.mixer.voices[slot].gain, 0.8))
    expect(near(backend.mixer.voices[slot].pitch, 1.5))
    expect(near(backend.mixer.voices[slot].pan, -0.25))

    backend.set_voice_volume(voice, 0.5)
    backend.set_voice_pitch(voice, 2.0)
    backend.set_voice_pan(voice, 0.5)
    expect(near(backend.mixer.voices[slot].gain, 0.5))
    expect(near(backend.mixer.voices[slot].pitch, 2.0))
    expect(near(backend.mixer.voices[slot].pan, 0.5))

    backend.set_voice_position_2d(
        voice,
        vec2(x = 100.0, y = 0.0),
        vec2(x = 0.0, y = 0.0),
        100.0,
    )
    expect(near(backend.mixer.voices[slot].pan, 1.0))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.0))
    backend.set_voice_position_2d(
        voice,
        vec2(x = 50.0, y = 0.0),
        vec2(x = 0.0, y = 0.0),
        100.0,
    )
    expect(near(backend.mixer.voices[slot].pan, 0.5))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.5))
    backend.set_voice_position_2d(
        voice,
        vec2(x = 0.0, y = 50.0),
        vec2(x = 0.0, y = 0.0),
        100.0,
    )
    expect(near(backend.mixer.voices[slot].pan, 0.0))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.5))
    backend.set_voice_position_3d(
        voice,
        vec3(x = -50.0, y = 0.0, z = 0.0),
        vec3(x = 0.0, y = 0.0, z = 0.0),
        100.0,
    )
    expect(near(backend.mixer.voices[slot].pan, -0.5))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.5))
    backend.set_voice_position_3d(
        voice,
        vec3(x = 0.0, y = 0.0, z = -50.0),
        vec3(x = 0.0, y = 0.0, z = 0.0),
        100.0,
    )
    expect(near(backend.mixer.voices[slot].pan, 0.0))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.5))

    backend.fade_voice_out(voice, 0.2)
    expect(backend.mixer.voices[slot].fading)
    backend.update(0.1)
    expect(backend.is_voice_active(voice))
    expect(near(backend.mixer.voices[slot].fade_gain, 0.5))
    backend.update(0.1)
    expect(not backend.is_voice_active(voice))
    expect_eq(backend.active_voice_count(), 0)

    let finished = backend.play_sound(clip, 1.0, 1.0, 0.0, 1)
    expect(finished.is_valid())
    backend.update(0.01)
    expect_eq(backend.active_voice_count(), 0)
    expect(not backend.is_voice_active(finished))


@[test]
function test_audio_backend_music_buses_and_stop() -> void:
    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()

    let stream = backend.create_stream_from_pcm(FOUR_FRAMES.as_span(), 48000)
    expect(stream.is_valid())
    let music = backend.play_music(stream, volume = 0.5, looping = true)
    expect(music.is_valid())
    expect_eq(backend.active_voice_count(), 1)
    expect(backend.is_voice_active(music))

    backend.set_bus_volume(audio_mod.BUS_MUSIC, 0.5)
    expect(near(backend.bus_volume(audio_mod.BUS_MUSIC), 0.5))
    expect(near(backend.effective_bus_gain(audio_mod.BUS_MUSIC), 0.5))
    backend.set_master_volume(0.5)
    expect(near(backend.effective_bus_gain(audio_mod.BUS_MUSIC), 0.25))

    backend.set_bus_muted(audio_mod.BUS_MUSIC, true)
    expect(backend.bus_muted(audio_mod.BUS_MUSIC))
    expect(near(backend.effective_bus_gain(audio_mod.BUS_MUSIC), 0.0))
    backend.set_bus_muted(audio_mod.BUS_MUSIC, false)
    expect(near(backend.effective_bus_gain(audio_mod.BUS_MUSIC), 0.25))

    backend.set_master_muted(true)
    expect(near(backend.effective_bus_gain(audio_mod.BUS_MUSIC), 0.0))
    backend.set_master_muted(false)
    expect(near(backend.effective_bus_gain(audio_mod.BUS_MUSIC), 0.25))

    backend.update(0.5)
    expect(backend.is_voice_active(music))
    expect_eq(backend.active_voice_count(), 1)

    backend.stop_voice(music)
    expect(not backend.is_voice_active(music))
    expect_eq(backend.active_voice_count(), 0)
    expect(backend.play_music(stream).is_valid())


@[test]
function test_audio_backend_voice_stealing() -> void:
    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()

    let clip = backend.create_clip_from_pcm(FOUR_FRAMES.as_span(), 48000)
    expect(clip.is_valid())
    let low = backend.play_clip(clip, audio_mod.BUS_SFX, 1.0, 1.0, 0.0, 1, true)
    expect(low.is_valid())
    var index: ptr_uint = 1
    while index < audio_mod.VOICE_CAPACITY:
        let voice = backend.play_clip(clip, audio_mod.BUS_SFX, 1.0, 1.0, 0.0, 5, true)
        expect(voice.is_valid())
        index += 1
    expect_eq(backend.active_voice_count(), audio_mod.VOICE_CAPACITY)

    let rejected = backend.play_clip(clip, audio_mod.BUS_SFX, 1.0, 1.0, 0.0, 0, true)
    expect(not rejected.is_valid())
    expect_eq(backend.active_voice_count(), audio_mod.VOICE_CAPACITY)
    expect(backend.is_voice_active(low))

    let replacement = backend.play_clip(clip, audio_mod.BUS_SFX, 1.0, 1.0, 0.0, 10, true)
    expect(replacement.is_valid())
    expect_eq(backend.active_voice_count(), audio_mod.VOICE_CAPACITY)
    expect(not backend.is_voice_active(low))
    expect(backend.is_voice_active(replacement))


@[test]
function test_audio_listener_positioning() -> void:
    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()
    let clip = backend.create_clip_from_pcm(FOUR_FRAMES.as_span(), 48000)
    let voice = backend.play_clip(clip, audio_mod.BUS_SFX, 1.0, 1.0, 0.0, 5, true)
    expect(voice.is_valid())
    let slot = backend.voices.at(voice).unwrap().mixer_slot

    backend.set_listener_2d(vec2(x = 25.0, y = 0.0))
    backend.set_voice_listener_2d(voice, vec2(x = 50.0, y = 0.0), 100.0)
    expect(near(backend.mixer.voices[slot].pan, 0.25))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.75))

    backend.set_listener_3d(
        vec3(x = 0.0, y = 0.0, z = 0.0),
        vec3(x = 0.0, y = 0.0, z = -1.0),
        vec3(x = 0.0, y = 1.0, z = 0.0),
    )
    backend.set_voice_listener_3d(voice, vec3(x = 50.0, y = 0.0, z = 0.0), 100.0)
    expect(near(backend.mixer.voices[slot].pan, 0.5))
    expect(near(backend.voices.at(voice).unwrap().position_gain, 0.5))
    backend.set_voice_listener_3d(voice, vec3(x = -50.0, y = 0.0, z = 0.0), 100.0)
    expect(near(backend.mixer.voices[slot].pan, -0.5))


@[test]
function test_audio_low_pass_controls() -> void:
    let low = engine_audio.low_pass_coefficient(100.0)
    let high = engine_audio.low_pass_coefficient(10000.0)
    expect(low > 0.0 and low < high and high <= 1.0)
    expect(engine_audio.low_pass_coefficient(0.0) == 0.0)

    var backend = engine_audio.AudioBackend.empty()
    defer: backend.release()
    let clip = backend.create_clip_from_pcm(FOUR_FRAMES.as_span(), 48000)
    let voice = backend.play_clip(clip, audio_mod.BUS_SFX, 1.0, 1.0, 0.0, 5, true)
    expect(voice.is_valid())
    backend.set_voice_low_pass(voice, 1000.0)
    let filtered = backend.voices.at(voice).unwrap()
    expect(filtered.low_pass_enabled)
    expect(near(filtered.low_pass_cutoff, 1000.0))
    backend.set_voice_low_pass(voice, 0.0)
    let cleared = backend.voices.at(voice).unwrap()
    expect(not cleared.low_pass_enabled)
    expect(cleared.low_pass_cutoff == 0.0)

    backend.set_bus_low_pass(audio_mod.BUS_SFX, 800.0)
    let sfx_slot = ptr_uint<-audio_mod.BUS_SFX
    expect(backend.bus_low_pass_enabled[sfx_slot])
    expect(near(backend.bus_low_pass_cutoff[sfx_slot], 800.0))
    backend.set_voice_low_pass(voice, 5000.0)
    backend.update(0.03)
    let mixed = backend.voices.at(voice).unwrap()
    expect(mixed.low_pass_left != 0.0 or mixed.low_pass_right != 0.0)
    backend.set_bus_low_pass(audio_mod.BUS_SFX, 0.0)
    expect(not backend.bus_low_pass_enabled[sfx_slot])
