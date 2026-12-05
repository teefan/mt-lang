## Raylib sound bank backed by the fixed-capacity std.audio mixer.
##
## Raylib's Sound handle exposes one playback slot per loaded sound; the bank
## still provides bus gains, priority stealing, and explicit unload.

import std.audio as audio
import std.raylib as rl
import std.vec as vec


public struct SoundBank:
    sounds: vec.Vec[rl.Sound]
    mixer: audio.Mixer


extending SoundBank:
    public static function create() -> SoundBank:
        return SoundBank(
            sounds = vec.Vec[rl.Sound].create(),
            mixer = audio.Mixer.create()
        )


    public editable function add(sound: rl.Sound) -> ptr_uint:
        let id = this.sounds.len()
        this.sounds.push(sound)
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
        let sound = unsafe: read(sound_ptr)
        rl.set_sound_volume(sound, this.mixer.effective_gain(voice))
        rl.play_sound(sound)
        return voice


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
        var i: ptr_uint = 0
        while i < this.sounds.len():
            let sound_ptr = this.sounds.get(i) else:
                break
            let sound = unsafe: read(sound_ptr)
            if rl.is_sound_valid(sound):
                rl.unload_sound(sound)
            i += 1
        this.sounds.release()
