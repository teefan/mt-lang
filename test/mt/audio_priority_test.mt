## Mixer voice-stealing priority tests.

import std.audio as audio


@[test]
function test_mixer_rejects_lower_priority_when_full() -> void:
    var mixer = audio.Mixer.create()
    let first = mixer.play(1, 5, 0)
    expect(first < audio.VOICE_CAPACITY)
    var i: ptr_uint = 1
    while i < audio.VOICE_CAPACITY:
        let voice = mixer.play(int<-i, 5, 0)
        expect(voice < audio.VOICE_CAPACITY)
        i += 1
    expect_eq(mixer.active_count(), audio.VOICE_CAPACITY)

    let rejected = mixer.play(99, 1, 0)
    expect_eq(rejected, audio.VOICE_CAPACITY)
    expect_eq(mixer.active_count(), audio.VOICE_CAPACITY)

    let replacement = mixer.play(100, 6, 0)
    expect(replacement < audio.VOICE_CAPACITY)
    expect_eq(mixer.active_count(), audio.VOICE_CAPACITY)
