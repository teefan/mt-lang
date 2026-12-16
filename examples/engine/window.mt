import std.engine as engine
import std.engine.events as events
import std.stdio as stdio

const KEY_ESCAPE: int = 27
const TICK_LOG_INTERVAL: ulong = 60


function main() -> int:
    engine.init(title = "examples/engine/window", width = 1280, height = 720)
    defer: engine.shutdown()

    var ticks: ulong = 0
    while engine.begin_frame():
        if engine.key_pressed(KEY_ESCAPE):
            engine.request_quit()

        while true:
            let ev = engine.poll_event() else:
                break
            match ev:
                events.Event.key as payload:
                    stdio.print_line(
                        f"key key=#{payload.value.key} scancode=#{payload.value.scancode} down=#{payload.value.down} repeat=#{payload.value.repeat}"
                    )
                events.Event.mouse_button as payload:
                    stdio.print_line(
                        f"mouse button=#{payload.value.button} down=#{payload.value.down} x=#{payload.value.x:.1} y=#{payload.value.y:.1}"
                    )
                events.Event.mouse_wheel as payload:
                    stdio.print_line(f"wheel dx=#{payload.value.dx:.2} dy=#{payload.value.dy:.2}")
                events.Event.window_resized as payload:
                    stdio.print_line(f"resize #{payload.value.width}x#{payload.value.height}")
                events.Event.window_focus as payload:
                    stdio.print_line(f"focus gained=#{payload.value.gained}")
                events.Event.gamepad_device as payload:
                    stdio.print_line(
                        f"gamepad device=#{payload.value.device} slot=#{payload.value.slot} added=#{payload.value.added}"
                    )
                events.Event.file_drop as payload:
                    stdio.print_line(f"drop #{payload.value.path}")
                events.Event.quit:
                    stdio.print_line("quit")
                _:
                    pass

        while engine.step_fixed():
            ticks += 1
            if ticks % TICK_LOG_INTERVAL == 0:
                stdio.print_line(
                    f"tick #{ticks} dt=#{engine.dt():.4} fixed=#{engine.fixed_dt():.4} alpha=#{engine.interp_alpha():.2}"
                )

        engine.end_frame()

    return 0
