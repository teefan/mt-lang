## Runtime smoke for the raylib sound bank. Run under Xvfb.
import std.raylib as rl
import std.raylib.audio as rl_audio

const SOUND_PATH: str = "projects/tetris/assets/line_clear.wav"


function main() -> int:
    rl.init_window(160, 120, "audio bank smoke")
    defer:
        rl.close_window()
    rl.init_audio_device()
    defer:
        rl.close_audio_device()
    let sound = rl.load_sound(SOUND_PATH)
    if not rl.is_sound_valid(sound):
        return 1
    var bank = rl_audio.SoundBank.create()
    defer:
        bank.release()
    let id = bank.add(sound)
    let voice = bank.play(id, 5, 0)
    if voice >= 32:
        return 2
    if bank.active_count() != 1:
        return 3
    bank.set_bus_volume(0, 0.5)
    bank.apply_volumes()
    bank.stop(voice)
    if bank.active_count() != 0:
        return 4
    # Overlapping copies of one sound.  A raylib Sound is one playback slot, so
    # before the alias pool these plays all restarted the same handle: the mixer
    # said "three voices" while the output said one.  The observable difference is
    # the alias pool -- so count how many of this sound's aliases are actually
    # playing.  The mixer's voice ids are useless here: they are distinct whether
    # or not the handles are.
    let v1 = bank.play(id, 5, 0)
    let v2 = bank.play(id, 5, 0)
    let v3 = bank.play(id, 5, 0)
    if v1 >= 32 or v2 >= 32 or v3 >= 32:
        return 5
    var playing_aliases: int = 0
    var slot: ptr_uint = 0
    while slot < rl_audio.ALIASES_PER_SOUND:
        let alias_ptr = bank.aliases.get(slot) else:
            break
        if rl.is_sound_playing(unsafe: read(alias_ptr)):
            playing_aliases += 1
        slot += 1
    if playing_aliases < 2:
        return 6
    # `stop` must silence the *playing* handle, not the owning sound.  They are
    # distinct raylib handles sharing one buffer, so stopping the owner left the
    # alias audible while the mixer reported silence — the smoke used to check
    # only `active_count()`, which `stop` clears either way.
    let v4 = bank.play(id, 5, 0)
    if v4 >= 32:
        return 7
    var before_stop: int = 0
    var s2: ptr_uint = 0
    while s2 < rl_audio.ALIASES_PER_SOUND:
        let ap = bank.aliases.get(s2) else:
            break
        if rl.is_sound_playing(unsafe: read(ap)):
            before_stop += 1
        s2 += 1
    if before_stop == 0:
        return 8
    bank.stop(v4)
    var after_stop: int = 0
    var s3: ptr_uint = 0
    while s3 < rl_audio.ALIASES_PER_SOUND:
        let ap = bank.aliases.get(s3) else:
            break
        if rl.is_sound_playing(unsafe: read(ap)):
            after_stop += 1
        s3 += 1
    if after_stop >= before_stop:
        return 9
    return 0
