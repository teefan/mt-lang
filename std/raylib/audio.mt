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
    ## Which handle each voice is playing through, indexed by voice.  A voice
    ## either owns an alias slot (`>= 0`) or, when the pool was exhausted, played
    ## through its owning sound (`-1`).
    ##
    ## **Without this the bank cannot stop or re-gain what it started.**  A
    ## raylib `Sound` is a value, and `SetSoundVolume`/`StopSound` act on the
    ## handle passed to them: the owning sound and its aliases are different
    ## handles sharing one buffer.  `stop` used to pass the *owner*, so the mixer
    ## said "stopped" while the alias kept playing — reproduced under Xvfb with
    ## the alias still reporting `is_sound_playing` after the call.
    voice_alias: array[int, 32]

## The owning sounds, as handed to `add`.
## `ALIASES_PER_SOUND` aliases per sound, flattened: sound i owns
## `i * ALIASES_PER_SOUND .. i * ALIASES_PER_SOUND + ALIASES_PER_SOUND`.
## The alias slot each voice plays through, or -1 for the owning sound.
extending SoundBank:
    public static function create() -> SoundBank:
        var bank = SoundBank(sounds = vec.Vec[rl.Sound].create(), aliases = vec.Vec[rl.Sound].create(), mixer = audio.Mixer.create(), voice_alias = zero[array[int, 32]])
        var i: ptr_uint = 0
        while i < audio.VOICE_CAPACITY:
            # -1 means "not the alias pool": a free voice and an owner-played voice
            # both look like that, which is correct — neither has an alias to act on.
            bank.voice_alias[i] = -1
            i += 1
        return bank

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
        match this.next_free_alias_slot(sound_id):
            Option.some as payload:
                let alias_ptr = this.aliases.get(ptr_uint<-payload.value) else:
                    return voice
                let alias = unsafe: read(alias_ptr)
                rl.set_sound_volume(alias, this.mixer.effective_gain(voice))
                rl.set_sound_pitch(alias, settings.pitch)
                rl.set_sound_pan(alias, settings.pan)
                rl.play_sound(alias)
                this.voice_alias[voice] = payload.value
            Option.none:
                # Every alias is busy: fall back to the owning handle, which
                # restarts the sound.  Losing the layering is better than dropping
                # the cue.  -1 records that this voice owns no alias, so `stop` and
                # `apply_volumes` act on the owner.
                let sound = unsafe: read(sound_ptr)
                rl.set_sound_volume(sound, this.mixer.effective_gain(voice))
                rl.set_sound_pitch(sound, settings.pitch)
                rl.set_sound_pan(sound, settings.pan)
                rl.play_sound(sound)
                this.voice_alias[voice] = -1
        return voice

    public function next_free_alias(sound_id: ptr_uint) -> Option[ptr[rl.Sound]]:
        ## The first alias of `sound_id` that is not currently playing, or none when
        ## the whole pool is in use.
        let slot = this.next_free_alias_slot(sound_id) else:
            return Option[ptr[rl.Sound]].none
        let alias_ptr = this.aliases.get(ptr_uint<-slot) else:
            return Option[ptr[rl.Sound]].none
        return Option[ptr[rl.Sound]].some(value = alias_ptr)

    public function next_free_alias_slot(sound_id: ptr_uint) -> Option[int]:
        ## The flattened alias index `next_free_alias` would return, so a caller can
        ## remember which handle a voice is playing through.
        var i: ptr_uint = 0
        let base = sound_id * ALIASES_PER_SOUND
        while i < ALIASES_PER_SOUND:
            let slot = base + i
            let alias_ptr = this.aliases.get(slot) else:
                return Option[int].none
            if not rl.is_sound_playing(unsafe: read(alias_ptr)):
                return Option[int].some(value = int<-slot)
            i += 1
        return Option[int].none

    public editable function apply_volumes() -> void:
        ## Re-push every active voice's gain after a bus or master change.
        ##
        ## Every voice is re-levelled through **the handle it is actually playing
        ## through**, recorded at `play_with` time.  The owning sound and its
        ## aliases are distinct raylib handles sharing one buffer, so setting gain
        ## on the owner while the alias is playing changes nothing audible — and a
        ## bus change that misses is the kind of bug nobody hears as a bug.
        var voice: ptr_uint = 0
        while voice < audio.VOICE_CAPACITY:
            if this.mixer.voices[voice].active:
                let gain = this.mixer.effective_gain(voice)
                match this.handle_for_voice(voice):
                    Option.some as payload:
                        rl.set_sound_volume(unsafe: read(payload.value), gain)
                    Option.none:
                        pass
            voice += 1

    public function handle_for_voice(voice: ptr_uint) -> Option[ptr[rl.Sound]]:
        ## The handle a voice is playing through: its alias, or its owning sound
        ## when the alias pool was exhausted.
        ##
        ## One lookup so `stop` and `apply_volumes` cannot disagree about which
        ## handle they mean — they did, and it made `stop` report success while the
        ## alias kept playing.
        if voice >= audio.VOICE_CAPACITY or not this.mixer.voices[voice].active:
            return Option[ptr[rl.Sound]].none
        let slot = this.voice_alias[voice]
        if slot >= 0:
            let alias_ptr = this.aliases.get(ptr_uint<-slot) else:
                return Option[ptr[rl.Sound]].none
            return Option[ptr[rl.Sound]].some(value = alias_ptr)
        let sound_id = ptr_uint<-this.mixer.voices[voice].sound_id
        let sound_ptr = this.sounds.get(sound_id) else:
            return Option[ptr[rl.Sound]].none
        return Option[ptr[rl.Sound]].some(value = sound_ptr)

    public editable function stop(voice: ptr_uint) -> void:
        ## Stop a voice and release its alias.
        ##
        ## The handle is the *playing* one, not the owning sound: stopping the owner
        ## while an alias is audible left the sound playing and the mixer reporting
        ## silence — reproduced under Xvfb before this was fixed.
        if voice >= audio.VOICE_CAPACITY:
            return
        if this.mixer.voices[voice].active:
            match this.handle_for_voice(voice):
                Option.some as payload:
                    rl.stop_sound(unsafe: read(payload.value))
                Option.none:
                    pass
            this.voice_alias[voice] = -1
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
