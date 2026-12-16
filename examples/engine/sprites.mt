import std.engine as engine
import std.engine.gfx.resources as resources_mod
import std.math as math
import std.stdio as stdio

const KEY_ESCAPE: int = 27
const GRID_COLUMNS: int = 250
const GRID_ROWS: int = 200
const SPRITE_COUNT: int = GRID_COLUMNS * GRID_ROWS


function main() -> int:
    engine.init(title = "examples/engine/sprites", width = 1280, height = 720)
    defer: engine.shutdown()

    var elapsed: double = 0.0
    var frames: uint = 0u
    var log_elapsed: double = 0.0
    while engine.begin_frame():
        if engine.key_pressed(KEY_ESCAPE):
            engine.request_quit()

        let dt = engine.dt()
        elapsed += dt
        log_elapsed += dt
        frames += 1u
        let rotation = float<-elapsed * 0.2

        engine.clear(engine.rgba(10ub, 13ub, 20ub, 255ub))

        var row: int = 0
        while row < GRID_ROWS:
            let row_wave = float<-math.sin(double<-(elapsed * 1.5 + double<-row * 0.03)) * 3.0
            let base_y = float<-row * 3.2 + 56.0 + row_wave
            let green = ubyte<-(40 + row * 200 / (GRID_ROWS - 1))
            var column: int = 0
            while column < GRID_COLUMNS:
                let red = ubyte<-(30 + column * 220 / (GRID_COLUMNS - 1))
                let blue = ubyte<-(128 + (column % 17) * 7)
                engine.draw_sprite_colored(
                    resources_mod.TEX_CHECKER,
                    engine.rgba(red, green, blue, 210ub),
                    x = float<-column * 5.0 + 10.0,
                    y = base_y,
                    scale = 0.5,
                    rotation = rotation,
                    layer = 0u,
                    order = 0u,
                )
                column += 1
            row += 1

        let fps = if dt > 0.0: 1.0 / dt else: 0.0
        let hud = f"sprites=#{SPRITE_COUNT} fps=#{fps:.1}"
        engine.draw_text(hud, 16.0, 16.0, 20.0, engine.WHITE, layer = 1u)
        engine.end_frame()

        if log_elapsed >= 2.0:
            stdio.print_line(
                f"frames=#{frames} sprites=#{SPRITE_COUNT} fps=#{render_fps(frames, log_elapsed):.1}"
            )
            frames = 0u
            log_elapsed = 0.0

    return 0


function render_fps(frames: uint, elapsed: double) -> double:
    if elapsed <= 0.0:
        return 0.0
    return double<-frames / elapsed
