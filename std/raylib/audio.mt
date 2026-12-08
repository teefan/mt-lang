## Raylib sound bank backed by the fixed-capacity std.audio mixer.
##
## A raylib `Sound` is one playback slot: calling `PlaySound` twice on the same
## handle restarts it rather than layering a second copy, so a game that fires two
## shots in the same frame only hears one.  This bank keeps a small pool of
## *aliases* per sound (`LoadSoundAlias` shares the sample data, so an alias costs
## no memory) and plays through the next free one.  Bus gains, priority stealing
## and explicit unload stay with `std.audio`.
import std.audio as audio
import std.raylib as rl
import std.vec as vec

## How many overlapping copies of one sound the bank can play at once.
public const ALIASES_PER_SOUND: ptr_uint = 4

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
            rl.play_sound(sound)
            return voice
        let alias = unsafe: read(alias_ptr)
        rl.set_sound_volume(alias, this.mixer.effective_gain(voice))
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
        var voice: ptr_uint = 0
        while voice < audio.VOICE_CAPACITY:
            if this.mixer.voices[voice].active:
                let sound_id = ptr_uint<-this.mixer.voices[voice].sound_id
                let sound_ptr = this.sounds.get(sound_id) else:
                    voice += 1
                    continue
                rl.set_sound_volume(unsafe: read(sound_ptr), this.mixer.effective_gain(voice))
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
