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
