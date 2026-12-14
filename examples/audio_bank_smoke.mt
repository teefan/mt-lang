## Runtime smoke for the raylib sound bank. Run under Xvfb.

import std.raylib as rl
import std.raylib.audio as rl_audio

const SOUND_PATH: str = "projects/tetris/assets/line_clear.wav"


function main() -> int:
    rl.init_window(160, 120, "audio bank smoke")
    defer: rl.close_window()
    rl.init_audio_device()
    defer: rl.close_audio_device()

    let sound = rl.load_sound(SOUND_PATH)
    if not rl.is_sound_valid(sound):
        return 1

    var bank = rl_audio.SoundBank.create()
    defer: bank.release()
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
    return 0
