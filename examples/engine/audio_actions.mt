import std.engine as engine
import std.input as inp
import std.stdio as stdio

const KEY_ESCAPE: int = 27
const KEY_SPACE: int = 32
const ACT_FIRE: ptr_uint = 0


function main() -> int:
    engine.init(title = "examples/engine/audio_actions", width = 960, height = 540)
    defer: engine.shutdown()

    var map = inp.InputMap.create()
    defer: map.release()
    let fire_id = map.add_action("fire")
    let _ = fire_id
    map.bind_key(ACT_FIRE, KEY_SPACE)
    map.bind_mouse(ACT_FIRE, 1)
    map.bind_gamepad(ACT_FIRE, 0, 0)

    let music = engine.load_stream("examples/raylib/resources/target.ogg")
    let shot = engine.load_clip("examples/raylib/resources/sound.wav")

    engine.set_bus_volume(engine.BUS_MUSIC, 0.6)
    engine.set_bus_volume(engine.BUS_SFX, 0.9)
    let _ = engine.play_music(music, volume = 0.8, looping = true)
    stdio.print_line("audio_actions: music playing on BUS_MUSIC; press Space/mouse for ACT_FIRE")

    var shots: uint = 0u
    while engine.begin_frame():
        if engine.key_pressed(KEY_ESCAPE):
            engine.request_quit()

        if engine.action_pressed_buffered(ACT_FIRE, ref_of(map), 0.12):
            let _ = engine.consume_action(ACT_FIRE)
            shots += 1u
            let step = shots % 6u
            let pitch = 0.8 + float<-step * 0.12
            let pan = -0.6 + float<-(shots % 3u) * 0.6
            let _ = engine.play_sound(shot, volume = 0.85, pitch = pitch, pan = pan, priority = 10)
            stdio.print_line(
                f"audio_actions: ACT_FIRE shot=#{shots} pitch=#{pitch:.2} pan=#{pan:.2} voices=#{engine.active_voice_count()}"
            )

        engine.clear(engine.rgb(16ub, 20ub, 28ub))
        let pulse_radius: float = float<-(shots % 6u)
        engine.draw_circle(
            480.0,
            300.0,
            12.0 + pulse_radius * 2.0,
            engine.CYAN,
        )
        engine.draw_text(
            f"ACT_FIRE shots=#{shots} voices=#{engine.active_voice_count()}",
            24.0,
            24.0,
            20.0,
            engine.WHITE,
        )
        engine.end_frame()

    return 0
