import std.fmt as fmt
import std.raylib as rl
import std.mem.scratch as scratch

const SCREEN_WIDTH: int = 800
const SCREEN_HEIGHT: int = 450
const SPEED: float = 10.0
const CIRCLE_RADIUS: float = 32.0


function main() -> int:
    rl.init_window(SCREEN_WIDTH, SCREEN_HEIGHT, "raylib [core] example - delta time")
    defer: rl.close_window()

    var current_fps = 60
    var delta_circle = rl.Vector2(x = 0.0, y = (SCREEN_HEIGHT) / 3.0)
    var frame_circle = rl.Vector2(x = 0.0, y = (SCREEN_HEIGHT) * (2.0 / 3.0))

    rl.set_target_fps(current_fps)

    while not rl.window_should_close():
        let scratch_mark_20 = scratch.mark()
        defer: scratch.reset(scratch_mark_20)
        let mouse_wheel = rl.get_mouse_wheel_move()
        if mouse_wheel != 0.0:
            current_fps += int<-mouse_wheel
            if current_fps < 0:
                current_fps = 0

            rl.set_target_fps(current_fps)

        delta_circle.x += rl.get_frame_time() * 6.0 * SPEED
        frame_circle.x += 0.1 * SPEED

        if delta_circle.x > SCREEN_WIDTH:
            delta_circle.x = 0.0
        if frame_circle.x > SCREEN_WIDTH:
            frame_circle.x = 0.0

        if rl.is_key_pressed(rl.KeyboardKey.KEY_R):
            delta_circle.x = 0.0
            frame_circle.x = 0.0

        rl.begin_drawing()
        rl.clear_background(rl.RAYWHITE)

        rl.draw_circle_v(delta_circle, CIRCLE_RADIUS, rl.RED)
        rl.draw_circle_v(frame_circle, CIRCLE_RADIUS, rl.BLUE)

        if current_fps <= 0:
            let fps_text = fmt.format(f"FPS: unlimited (#{rl.get_fps()})")
            rl.draw_text(fps_text.as_str(), 10, 10, 20, rl.DARKGRAY)
        else:
            let fps_text = fmt.format(f"FPS: #{rl.get_fps()} (target: #{current_fps})")
            rl.draw_text(fps_text.as_str(), 10, 10, 20, rl.DARKGRAY)

        rl.draw_text(f"Frame time: #{rl.get_frame_time() * 1000.0} ms", 10, 30, 20, rl.DARKGRAY)
        rl.draw_text("Use the scroll wheel to change the fps limit, r to reset", 10, 50, 20, rl.DARKGRAY)

        rl.draw_text("FUNC: x += GetFrameTime()*speed", 10, 90, 20, rl.RED)
        rl.draw_text("FUNC: x += speed", 10, 240, 20, rl.BLUE)

        rl.end_drawing()

    return 0
