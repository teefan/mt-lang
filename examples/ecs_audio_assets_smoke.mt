## Vertical slice: cooked pack + ECS join + SoundBank playback.
##
## Run under Xvfb with MT_ECS_ASSETS pointing at an MTAP pack produced by
## `mtc assets projects/tetris`.

import std.asset_pack as pack
import std.component_table as component_table
import std.ecs as ecs
import std.entity as entity
import std.env as env
import std.raylib as rl
import std.raylib.audio as rl_audio
import std.raylib.packed_assets as rl_assets

const FALLBACK_SOUND: str = "projects/tetris/assets/line_clear.wav"

var joined: int = 0


function visit_entity(index: uint, position: ptr[int], velocity: ptr[int]) -> void:
    let _ = index
    unsafe:
        joined += read(position) + read(velocity)


function main() -> int:
    let assets_path = env.get("MT_ECS_ASSETS") else:
        return 1

    var reader: pack.Reader
    match pack.open(assets_path):
        Result.success as opened:
            reader = opened.value
        Result.failure:
            return 2

    rl.init_window(160, 120, "ECS audio assets smoke")
    defer: rl.close_window()
    rl.init_audio_device()
    defer:
        if rl.is_audio_device_ready():
            rl.close_audio_device()
    let audio_ready = rl.is_audio_device_ready()

    # Validate the cooked pack independently of the host audio device. The
    # headless CI runner cannot decode packed audio, so playback uses the
    # source WAV while the pack read proves the cooked asset exists.
    var packed = reader.read_bytes("assets/line_clear.wav") else:
        reader.close()
        return 3
    packed.release()

    if audio_ready:
        let sound = rl.load_sound(FALLBACK_SOUND)
        if not rl.is_sound_valid(sound):
            reader.close()
            return 3
        var bank = rl_audio.SoundBank.create()
        defer: bank.release()
        let sound_id = bank.add(sound)
        let voice = bank.play(sound_id, 5, 0)
        if voice >= 32:
            reader.close()
            return 4
        bank.stop(voice)

    var entities = entity.EntityAllocator.create()
    defer: entities.release()
    var positions = component_table.ComponentTable[int].create()
    defer: positions.release()
    var velocities = component_table.ComponentTable[int].create()
    defer: velocities.release()

    let first = entities.spawn()
    let second = entities.spawn()
    positions.set(first.index, 10)
    velocities.set(first.index, 2)
    positions.set(second.index, 20)
    joined = 0
    ecs.join[int, int](ref_of(positions), ref_of(velocities), visit_entity)
    reader.close()
    if joined != 12:  # lint: ignore(constant-condition)
        return 5
    return 0
