## Two music streams with a crossfade between them.
##
## raylib gives one volume per stream and no notion of a transition, so the two
## mistakes a game makes on its own are: cutting the old track dead (audible) and
## leaving both playing at full volume (a single blaring track).  This holds the
## fade curve in one place and makes the invariant explicit — while the bank is
## enabled, the two tracks' gains sum to one, so a transition never changes the
## total level.  The master switch multiplies the curve, so muting during a fade
## does not disturb its progress.
##
## The caller owns the streams: `MusicBank` stores them as values and unloads only
## what it was told to own.

import std.raylib as rl


## Which track is currently audible.
public enum Track: ubyte
    a = 0
    b = 1


## A two-slot crossfader.  `progress` runs 0 -> 1 over `duration` seconds while a
## fade is active; outside a fade the audible track sits at 1.0 and the other at 0.
public struct MusicBank:
    streams: array[rl.Music, 2]
    playing: bool
    fading: bool
    progress: float
    duration: float
    ## The track being faded *to* while `fading`; the one being faded from is the
    ## other slot.
    target: Track
    ## A master switch.  A settings page needs "music off" to survive a
    ## crossfade, so the fade curve is multiplied by this.  Writing stream
    ## volumes directly would be undone by the next `play`/`crossfade`/`update`.
    enabled: bool


## A bank with no streams.  `set_track` loads them later, once the audio device
## exists.
public function create() -> MusicBank:
    return MusicBank(
        streams = zero[array[rl.Music, 2]],
        playing = false,
        fading = false,
        progress = 0.0,
        duration = 0.0,
        target = Track.a,
        enabled = true
    )


## The gain of `track` for a fade that is `progress` of the way to `target`.
##
## Outside a fade this is 1 for the audible track and 0 for the other (both 0
## while disabled); during one it is the linear ramp.  Linear is deliberate: an
## equal-power curve sounds better for *correlated* material, but game tracks are
## uncorrelated, and a linear ramp keeps the sum at exactly one, which is the
## property the test pins.
public function gain_for(bank: MusicBank, track: Track) -> float:
    if not bank.enabled:
        return 0.0
    if not bank.fading:
        return if track == bank.target: 1.0 else: 0.0
    if track == bank.target:
        return bank.progress
    return 1.0 - bank.progress


## Turn the whole bank on or off without disturbing the fade state.  Disabling
## silences both streams; enabling restores the current curve, so a mute during a
## transition does not restart or jump the fade.
public function set_enabled(bank: ref[MusicBank], enabled: bool) -> void:
    bank.enabled = enabled
    var i = 0
    while i < 2:
        let stream = bank.streams[i]
        if rl.is_music_valid(stream):
            rl.set_music_volume(stream, gain_for(unsafe: read(ptr_of(bank)), track_of(i)))
        i += 1


## Install a stream into a slot.  The previous occupant is unloaded.
public function set_track(bank: ref[MusicBank], track: Track, music: rl.Music) -> void:
    let slot = int<-track
    if rl.is_music_valid(bank.streams[slot]):
        rl.unload_music_stream(bank.streams[slot])
    bank.streams[slot] = music


## Start the audible track with no fade.  Both streams are set to their gains and
## the target is played; the other is stopped, so a track that was mid-fade does
## not keep bleeding.
public function play(bank: ref[MusicBank], track: Track) -> void:
    bank.target = track
    bank.fading = false
    bank.progress = 1.0
    bank.playing = true
    var i = 0
    while i < 2:
        let slot_track = track_of(i)
        let stream = bank.streams[i]
        if rl.is_music_valid(stream):
            rl.set_music_volume(stream, gain_for(unsafe: read(ptr_of(bank)), slot_track))
            if slot_track == track:
                if not rl.is_music_stream_playing(stream):
                    rl.play_music_stream(stream)
            else:
                rl.stop_music_stream(stream)
        i += 1


## Begin a crossfade to `track` over `seconds`.  Both tracks play during the fade;
## at the end the old one is stopped, so two streams are never left running.
public function crossfade(bank: ref[MusicBank], track: Track, seconds: float) -> void:
    if seconds <= 0.0:
        play(bank, track)
        return
    let other = other_track(track)
    bank.target = track
    bank.fading = true
    bank.progress = 0.0
    bank.duration = seconds
    bank.playing = true
    # Both must be running for the ramp to be audible.
    var i = 0
    while i < 2:
        let stream = bank.streams[i]
        if rl.is_music_valid(stream):
            rl.set_music_volume(stream, gain_for(unsafe: read(ptr_of(bank)), track_of(i)))
            if not rl.is_music_stream_playing(stream):
                rl.play_music_stream(stream)
        i += 1
    # The outgoing track starts at full volume; make sure it is not paused.
    rl.resume_music_stream(bank.streams[int<-other])


## Advance the fade by `dt` and rewrite both volumes.  Call once per frame; raylib
## also needs `update_music_stream` per frame, which the caller does.
public function update(bank: ref[MusicBank], dt: float) -> void:
    if not bank.playing:
        return
    if bank.fading:
        bank.progress += dt / bank.duration
        if bank.progress >= 1.0:
            bank.progress = 1.0
            bank.fading = false
            # The fade is over: silence the outgoing track outright rather than
            # leaving it at gain 0 and still streaming.
            rl.stop_music_stream(bank.streams[int<-other_track(bank.target)])
    var i = 0
    while i < 2:
        let stream = bank.streams[i]
        if rl.is_music_valid(stream):
            rl.set_music_volume(stream, gain_for(unsafe: read(ptr_of(bank)), track_of(i)))
        i += 1


## True while a fade is in progress.
public function is_fading(bank: MusicBank) -> bool:
    return bank.fading


public function stop(bank: ref[MusicBank]) -> void:
    bank.playing = false
    bank.fading = false
    var i = 0
    while i < 2:
        let stream = bank.streams[i]
        if rl.is_music_valid(stream):
            rl.stop_music_stream(stream)
        i += 1


public function release(bank: ref[MusicBank]) -> void:
    var i = 0
    while i < 2:
        let stream = bank.streams[i]
        if rl.is_music_valid(stream):
            rl.unload_music_stream(stream)
            bank.streams[i] = zero[rl.Music]
        i += 1
    bank.playing = false
    bank.fading = false


function track_of(slot: int) -> Track:
    return if slot == 0: Track.a else: Track.b


function other_track(track: Track) -> Track:
    return if track == Track.a: Track.b else: Track.a
