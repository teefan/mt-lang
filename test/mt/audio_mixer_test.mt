import std.audio as audio


@[test]
function test_mixer_buses_and_voice_gain() -> void:
    var mixer = audio.Mixer.create()
    mixer.set_master_volume(0.5)
    mixer.set_bus_volume(1, 0.25)
    let voice = mixer.play(7, 3, 1)
    mixer.set_voice_gain(voice, 0.8)
    expect_eq(mixer.active_count(), 1)
    let gain = mixer.effective_gain(voice)
    expect(gain > 0.0999 and gain < 0.1001)
    mixer.stop(voice)
    expect_eq(mixer.active_count(), 0)


@[test]
function test_mixer_steals_lowest_priority_voice() -> void:
    var mixer = audio.Mixer.create()
    let low = mixer.play(1, 1, 0)
    let high = mixer.play(2, 9, 0)
    var i: ptr_uint = 2
    while i < audio.VOICE_CAPACITY:
        let voice = mixer.play(int<-i, 5, 0)
        let _ = voice
        i += 1
    expect_eq(mixer.active_count(), audio.VOICE_CAPACITY)
    let replacement = mixer.play(99, 10, 0)
    expect_eq(replacement, low)
    expect_eq(mixer.active_count(), audio.VOICE_CAPACITY)
    expect(high < audio.VOICE_CAPACITY)


@[test]
function test_mixer_rejects_lower_priority_when_full() -> void:
    var mixer = audio.Mixer.create()
    let first = mixer.play(1, 5, 0)
    var i: ptr_uint = 1
    while i < audio.VOICE_CAPACITY:
        let voice = mixer.play(int<-i, 5, 0)
        let _ = voice
        i += 1
    let rejected = mixer.play(99, 1, 0)
    expect_eq(rejected, audio.VOICE_CAPACITY)
    expect_eq(mixer.active_count(), audio.VOICE_CAPACITY)
    expect(mixer.voices[first].active)
    expect_eq(mixer.voices[first].sound_id, 1)


function near(left: float, right: float) -> bool:
    let delta = left - right
    return delta > -0.0001 and delta < 0.0001


@[test]
function test_mixer_bus_hierarchy_gain_and_mute() -> void:
    var mixer = audio.Mixer.create()
    expect_eq(audio.BUS_MASTER, 0)
    expect_eq(audio.BUS_SFX, 1)
    expect_eq(audio.BUS_MUSIC, 2)
    expect_eq(audio.BUS_UI, 3)
    expect_eq(audio.BUS_VOICE, 4)
    expect(near(mixer.master_volume(), 1.0))
    expect(near(mixer.bus_volume(audio.BUS_SFX), 1.0))
    expect(not mixer.is_master_muted())
    expect(not mixer.bus_muted(audio.BUS_MUSIC))

    mixer.set_master_volume(0.5)
    mixer.set_bus_volume(audio.BUS_SFX, 0.25)
    mixer.set_bus_volume(audio.BUS_MUSIC, 0.8)
    expect(near(mixer.master_volume(), 0.5))
    expect(near(mixer.bus_volume(audio.BUS_MASTER), 0.5))
    expect(near(mixer.effective_bus_gain(audio.BUS_MASTER), 0.5))
    expect(near(mixer.effective_bus_gain(audio.BUS_SFX), 0.125))
    expect(near(mixer.effective_bus_gain(audio.BUS_MUSIC), 0.4))

    let sfx_voice = mixer.play(10, 5, audio.BUS_SFX)
    let music_voice = mixer.play(11, 5, audio.BUS_MUSIC)
    expect(near(mixer.effective_gain(sfx_voice), 0.125))
    expect(near(mixer.effective_gain(music_voice), 0.4))

    mixer.set_bus_muted(audio.BUS_SFX, true)
    expect(mixer.bus_muted(audio.BUS_SFX))
    expect(near(mixer.effective_bus_gain(audio.BUS_SFX), 0.0))
    expect(near(mixer.effective_gain(sfx_voice), 0.0))
    expect(near(mixer.effective_gain(music_voice), 0.4))
    mixer.set_bus_muted(audio.BUS_SFX, false)
    expect(near(mixer.effective_gain(sfx_voice), 0.125))

    mixer.set_master_muted(true)
    expect(mixer.is_master_muted())
    expect(mixer.bus_muted(audio.BUS_MASTER))
    expect(near(mixer.effective_bus_gain(audio.BUS_MASTER), 0.0))
    expect(near(mixer.effective_bus_gain(audio.BUS_SFX), 0.0))
    expect(near(mixer.effective_gain(music_voice), 0.0))
    mixer.set_master_muted(false)
    expect(near(mixer.effective_gain(music_voice), 0.4))

    mixer.set_bus_volume(audio.BUS_MASTER, 0.25)
    expect(near(mixer.master_volume(), 0.25))
    expect(near(mixer.bus_volume(audio.BUS_MASTER), 0.25))
    mixer.set_bus_muted(audio.BUS_MASTER, true)
    expect(mixer.is_master_muted())
    mixer.set_bus_muted(audio.BUS_MASTER, false)

    mixer.set_bus_volume(audio.BUS_UI, -2.0)
    expect(near(mixer.bus_volume(audio.BUS_UI), 0.0))
    expect(near(mixer.effective_bus_gain(99), 0.0))


@[test]
function test_mixer_voice_pitch_pan_and_fade() -> void:
    var mixer = audio.Mixer.create()
    let voice = mixer.play(5, 1, audio.BUS_SFX)
    expect(near(mixer.voices[voice].pitch, 1.0))
    expect(near(mixer.voices[voice].pan, 0.0))
    expect(near(mixer.voices[voice].fade_gain, 1.0))
    expect(not mixer.voices[voice].fading)

    mixer.set_voice_pitch(voice, 2.0)
    expect(near(mixer.voices[voice].pitch, 2.0))
    mixer.set_voice_pitch(voice, -3.0)
    expect(near(mixer.voices[voice].pitch, audio.MIN_PITCH))
    mixer.set_voice_pitch(voice, 100.0)
    expect(near(mixer.voices[voice].pitch, audio.MAX_PITCH))

    mixer.set_voice_pan(voice, 2.0)
    expect(near(mixer.voices[voice].pan, 1.0))
    mixer.set_voice_pan(voice, -2.0)
    expect(near(mixer.voices[voice].pan, -1.0))
    mixer.set_voice_pan(voice, 0.25)
    expect(near(mixer.voices[voice].pan, 0.25))

    mixer.set_voice_gain(voice, 0.8)
    mixer.fade_out(voice, 1.0)
    expect(mixer.voices[voice].fading)
    mixer.update(0.25)
    expect(mixer.voices[voice].active)
    expect(near(mixer.voices[voice].fade_gain, 0.75))
    expect(near(mixer.effective_gain(voice), 0.6))
    mixer.update(0.25)
    expect(near(mixer.voices[voice].fade_gain, 0.5))
    expect(near(mixer.effective_gain(voice), 0.4))

    mixer.fade_out(voice, 0.5)
    expect(near(mixer.voices[voice].fade_start, 0.5))
    mixer.update(0.25)
    expect(near(mixer.voices[voice].fade_gain, 0.25))
    mixer.update(0.25)
    expect(not mixer.voices[voice].active)
    expect(not mixer.voices[voice].fading)
    expect(near(mixer.voices[voice].fade_gain, 0.0))
    expect_eq(mixer.active_count(), 0)
    expect(near(mixer.effective_gain(voice), 0.0))

    let immediate = mixer.play(6, 1, audio.BUS_MUSIC)
    mixer.fade_out(immediate, 0.0)
    expect(not mixer.voices[immediate].active)
    expect_eq(mixer.active_count(), 0)

    let stopped = mixer.play(7, 1, audio.BUS_UI)
    mixer.fade_out(stopped, 1.0)
    mixer.stop(stopped)
    expect(not mixer.voices[stopped].active)
    expect(not mixer.voices[stopped].fading)
    expect(near(mixer.effective_gain(stopped), 0.0))
