## Raylib sound bank backed by the fixed-capacity std.audio mixer.
##
## A raylib `Sound` is one playback slot: calling `PlaySound` twice on the same
## handle restarts it rather than layering a second copy, so a game that fires two
## shots in the same frame only hears one.  This bank keeps a small pool of
## *aliases* per sound (`LoadSoundAlias` shares the sample data, so an alias costs
## no memory) and plays through the next free one.  Bus gains, priority stealing
## and explicit unload stay with `std.audio`.
import std.audio as audio
import std.random as random
import std.raylib as rl
import std.vec as vec

## How many overlapping copies of one sound the bank can play at once.
public const ALIASES_PER_SOUND: ptr_uint = 4

## No pitch shift: the sample plays at its recorded rate.
public const NEUTRAL_PITCH: float = 1.0

## Centred: equal level in both ears.
public const CENTERED_PAN: float = 0.5

## Per-voice playback settings that are not gain.
##
## **Pitch and pan belong to the *handle*, not to the voice.**  raylib applies
## them to a `Sound`, and a bank reuses aliases, so a pitch left on an alias from
## the last cue would silently detune the next one.  Every play therefore sets
## both, even at their neutral values — that reset is what makes reuse safe, and
## it is why this is a struct with defaults rather than two optional numbers.
##
## `pitch` is a rate multiplier: 1.0 is the recording, 2.0 an octave up.  `pan` is
## raylib's own convention — 0.0 hard left, 0.5 centred, 1.0 hard right.
public struct VoiceParams:
    pitch: float
    pan: float

## The neutral setting: unshifted, centred.
public function neutral() -> VoiceParams:
    return VoiceParams(pitch = NEUTRAL_PITCH, pan = CENTERED_PAN)

## A pitch and pan pair.
public function params(pitch: float, pan: float) -> VoiceParams:
    return VoiceParams(pitch = pitch, pan = pan)

## `neutral()`, nudged by a symmetric random offset.
##
## This is the "retro SFX" fix: three shots fired from one sample sound identical
## and mechanical, and a small pitch spread plus a small pan spread makes them
## read as separate events.  `amount` is the half-range, so `jitter(0.05, ...)`
## produces pitches in `[0.95, 1.05]`.
##
## The generator is the caller's, not a global, so a replay reproduces the same
## sequence — the same reason `std.random` takes its state explicitly.
public function jitter(amount: float, rng: ref[random.Rng]) -> VoiceParams:
    if amount <= 0.0:
        return neutral()
    let pitch_offset = (rng.next_float() * 2.0 - 1.0) * amount
    let pan_offset = (rng.next_float() * 2.0 - 1.0) * (amount * 0.5)
    var pan = CENTERED_PAN + pan_offset
    if pan < 0.0:
        pan = 0.0
    if pan > 1.0:
        pan = 1.0
    return VoiceParams(pitch = 1.0 + pitch_offset, pan = pan)

public struct SoundBank:
    sounds: vec.Vec[rl.Sound]
    aliases: vec.Vec[rl.Sound]
    mixer: audio.Mixer

## The owning sounds, as handed to `add`.
## `ALIASES_PER_SOUND` aliases per sound, flattened: sound i owns
## `i * ALIASES_PER_SOUND .. i * ALIASES_PER_SOUND + ALIASES_PER_SOUND`.
extending SoundBank:
    public static function create() -> SoundBank:
        return SoundBank(sounds = vec.Vec[rl.Sound].create(), aliases = vec.Vec[rl.Sound].create(), mixer = audio.Mixer.create())

    public editable function add(sound: rl.Sound) -> ptr_uint:
        let id = this.sounds.len()
        this.sounds.push(sound)
        var i: ptr_uint = 0
        while i < ALIASES_PER_SOUND:
            this.aliases.push(rl.load_sound_alias(sound))
            i += 1
        return id

    public function sound_count() -> ptr_uint:
        return this.sounds.len()

    public function active_count() -> ptr_uint:
        return this.mixer.active_count()

    public editable function set_bus_volume(bus: int, volume: float) -> void:
        this.mixer.set_bus_volume(bus, volume)
        this.apply_volumes()

    public editable function play(sound_id: ptr_uint, priority: int, bus: int) -> ptr_uint:
        ## Play a sound with neutral pitch and pan.
        return this.play_with(sound_id, priority, bus, neutral())

    public editable function play_with(sound_id: ptr_uint, priority: int, bus: int, settings: VoiceParams) -> ptr_uint:
        ## Play a sound with per-voice pitch and pan.
        ##
        ## Both are applied to whichever handle ends up playing, *including* the
        ## busy-pool fallback.  That is the whole contract: an alias is shared
        ## state, so a stale pitch from the previous cue must never survive into
        ## this one — which is why `play` routes through here with the neutral
        ## values rather than skipping the reset.
        let sound_ptr = this.sounds.get(sound_id) else:
            return audio.VOICE_CAPACITY
        let voice = this.mixer.play(int<-sound_id, priority, bus)
        if voice >= audio.VOICE_CAPACITY:
            return voice
        let alias_ptr = this.next_free_alias(sound_id) else:
            # Every alias is busy: fall back to the owning handle, which restarts
            # the sound.  Losing the layering is better than dropping the cue.
            let sound = unsafe: read(sound_ptr)
            rl.set_sound_volume(sound, this.mixer.effective_gain(voice))
            rl.set_sound_pitch(sound, settings.pitch)
            rl.set_sound_pan(sound, settings.pan)
            rl.play_sound(sound)
            return voice
        let alias = unsafe: read(alias_ptr)
        rl.set_sound_volume(alias, this.mixer.effective_gain(voice))
        rl.set_sound_pitch(alias, settings.pitch)
        rl.set_sound_pan(alias, settings.pan)
        rl.play_sound(alias)
        return voice

    public function next_free_alias(sound_id: ptr_uint) -> Option[ptr[rl.Sound]]:
        ## The first alias of `sound_id` that is not currently playing, or none when
        ## the whole pool is in use.
        var i: ptr_uint = 0
        let base = sound_id * ALIASES_PER_SOUND
        while i < ALIASES_PER_SOUND:
            let slot = base + i
            let alias_ptr = this.aliases.get(slot) else:
                return Option[ptr[rl.Sound]].none
            if not rl.is_sound_playing(unsafe: read(alias_ptr)):
                return Option[ptr[rl.Sound]].some(value = alias_ptr)
            i += 1
        return Option[ptr[rl.Sound]].none

    public editable function apply_volumes() -> void:
        ## Re-push every active voice's gain after a bus or master change.
        ##
        ## This walks the *aliases*, not the owning sounds: `play_with` applies
        ## gain to the alias that is actually playing, so a bus change that only
        ## touched the owner would be inaudible — the bug this used to have.  A
        ## voice beyond the alias pool played through the owner, so that handle is
        ## covered too; setting volume on a handle that is not playing is harmless.
        var voice: ptr_uint = 0
        while voice < audio.VOICE_CAPACITY:
            if this.mixer.voices[voice].active:
                let sound_id = ptr_uint<-this.mixer.voices[voice].sound_id
                let gain = this.mixer.effective_gain(voice)
                var slot: ptr_uint = 0
                let base = sound_id * ALIASES_PER_SOUND
                while slot < ALIASES_PER_SOUND:
                    let alias_ptr = this.aliases.get(base + slot) else:
                        break
                    rl.set_sound_volume(unsafe: read(alias_ptr), gain)
                    slot += 1
                let sound_ptr = this.sounds.get(sound_id) else:
                    voice += 1
                    continue
                rl.set_sound_volume(unsafe: read(sound_ptr), gain)
            voice += 1

    public editable function stop(voice: ptr_uint) -> void:
        if voice >= audio.VOICE_CAPACITY:
            return
        if this.mixer.voices[voice].active:
            let sound_id = ptr_uint<-this.mixer.voices[voice].sound_id
            let sound_ptr = this.sounds.get(sound_id) else:
                this.mixer.stop(voice)
                return
            rl.stop_sound(unsafe: read(sound_ptr))
        this.mixer.stop(voice)

    public editable function release() -> void:
        var a: ptr_uint = 0
        while a < this.aliases.len():
            let alias_ptr = this.aliases.get(a) else:
                break
            let alias = unsafe: read(alias_ptr)
            if rl.is_sound_valid(alias):
                rl.unload_sound_alias(alias)
            a += 1
        this.aliases.release()
        var i: ptr_uint = 0
        while i < this.sounds.len():
            let sound_ptr = this.sounds.get(i) else:
                break
            let sound = unsafe: read(sound_ptr)
            if rl.is_sound_valid(sound):
                rl.unload_sound(sound)
            i += 1
        this.sounds.release()
