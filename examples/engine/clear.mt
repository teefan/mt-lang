import std.engine as engine
import std.engine.types as types
import std.math as math

const KEY_ESCAPE: int = 27
const COLOR_SPEED: double = 1.5
const TWO_PI_OVER_THREE: double = 2.0943951023931953
const FOUR_PI_OVER_THREE: double = 4.1887902047863905


function main() -> int:
    engine.init(title = "examples/engine/clear", width = 1280, height = 720)
    defer: engine.shutdown()

    var elapsed: double = 0.0
    while engine.begin_frame():
        if engine.key_pressed(KEY_ESCAPE):
            engine.request_quit()

        elapsed += engine.dt()
        let phase = elapsed * COLOR_SPEED
        let red = 0.5 + 0.5 * math.sin(phase)
        let green = 0.5 + 0.5 * math.sin(phase + TWO_PI_OVER_THREE)
        let blue = 0.5 + 0.5 * math.sin(phase + FOUR_PI_OVER_THREE)
        engine.clear_color(types.ColorF.from_rgba(float<-red, float<-green, float<-blue, 1.0))
        engine.end_frame()

    return 0
