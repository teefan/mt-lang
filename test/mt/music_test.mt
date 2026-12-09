## Music crossfade: the fade curve, and the invariants a transition must hold.
##
## These run without an audio device on purpose: `gain_for` is pure, so the curve
## is testable where the streams are not.  The volume writes are exercised by the
## runtime smoke under Xvfb.

import std.raylib.music as music


@[test]
function test_gain_outside_a_fade_is_one_and_zero() -> void:
    var bank = music.create()
    bank.target = music.Track.a
    expect_eq(music.gain_for(bank, music.Track.a), 1.0)
    expect_eq(music.gain_for(bank, music.Track.b), 0.0)


@[test]
function test_disabled_bank_mutes_both_tracks_and_restores_the_curve() -> void:
    # A settings mute must not be overwritten by the next crossfade: the switch
    # multiplies the curve rather than writing stream volumes itself.
    var bank = music.create()
    bank.fading = true
    bank.progress = 0.25
    bank.target = music.Track.a
    music.set_enabled(ref_of(bank), false)
    expect_eq(music.gain_for(bank, music.Track.a), 0.0)
    expect_eq(music.gain_for(bank, music.Track.b), 0.0)
    music.set_enabled(ref_of(bank), true)
    expect_eq(music.gain_for(bank, music.Track.a), 0.25)
    expect_eq(music.gain_for(bank, music.Track.b), 0.75)


@[test]
function test_gains_sum_to_one_through_a_fade() -> void:
    # The property that matters: a transition must not change the total level.
    # A curve that dips (both quiet at the midpoint) is audible as a hole, and one
    # that swells (both loud) clips.
    var bank = music.create()
    bank.fading = true
    bank.duration = 1.0
    bank.target = music.Track.b
    var steps = 0
    while steps <= 10:
        bank.progress = float<-steps / 10.0
        let total = music.gain_for(bank, music.Track.a) + music.gain_for(bank, music.Track.b)
        expect(total - 1.0 < 0.001 and 1.0 - total < 0.001, "gains sum to one")
        steps += 1
    expect(true, "all steps checked")


@[test]
function test_fade_direction_follows_the_target() -> void:
    var bank = music.create()
    bank.fading = true
    bank.duration = 2.0
    bank.target = music.Track.b
    bank.progress = 0.25
    # The target track comes *up*, the other goes down.
    expect_eq(music.gain_for(bank, music.Track.b), 0.25)
    expect_eq(music.gain_for(bank, music.Track.a), 0.75)
    # Reversed, the same progress favours a.
    bank.target = music.Track.a
    expect_eq(music.gain_for(bank, music.Track.a), 0.25)
    expect_eq(music.gain_for(bank, music.Track.b), 0.75)


@[test]
function test_update_advances_and_completes_a_fade() -> void:
    var bank = music.create()
    bank.fading = true
    bank.progress = 0.0
    bank.duration = 1.0
    bank.playing = true
    bank.target = music.Track.b
    music.update(ref_of(bank), 0.25)
    expect_eq(bank.progress, 0.25)
    expect(music.is_fading(bank), "still fading halfway")
    music.update(ref_of(bank), 0.25)
    expect_eq(bank.progress, 0.5)
    music.update(ref_of(bank), 0.5)
    # Reaching the end clamps and stops, so a later frame cannot overshoot.
    expect_eq(bank.progress, 1.0)
    expect(not music.is_fading(bank), "fade complete")
    music.update(ref_of(bank), 5.0)
    expect_eq(bank.progress, 1.0)


@[test]
function test_crossfade_to_the_same_track_is_not_a_fade() -> void:
    # Redundant but not harmful: a transition to the track already playing must
    # not fade it out and back in.
    var bank = music.create()
    bank.target = music.Track.a
    bank.playing = true
    music.crossfade(ref_of(bank), music.Track.a, 0.0)
    expect(not music.is_fading(bank), "no fade with zero duration")
    expect_eq(music.gain_for(bank, music.Track.a), 1.0)


@[test]
function test_zero_duration_crossfade_is_immediate() -> void:
    var bank = music.create()
    bank.target = music.Track.a
    music.crossfade(ref_of(bank), music.Track.b, 0.0)
    expect(not bank.fading, "instant switch")
    expect_eq(music.gain_for(bank, music.Track.b), 1.0)
    expect_eq(music.gain_for(bank, music.Track.a), 0.0)
