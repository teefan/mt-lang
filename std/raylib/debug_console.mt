## An in-game debug overlay: FPS, frame time, and caller-supplied lines.
##
## The previous version drew exactly three hard-coded values in a fixed panel,
## so a game that wanted to show an entity count, a state name or a physics step
## had nowhere to put it.  This version keeps the same F3 toggle and adds the two
## things a debug build actually needs: caller lines the game fills each frame,
## and pause/step/slow-motion for a loop whose values change 60 times a second.
##
## Nothing here allocates: the line buffer is a fixed array of `str` views the
## caller owns.
import std.raylib as rl

## How many caller lines the panel can show.
public const MAX_LINES: ptr_uint = 12
## Displayed length of one caller line, so a long value cannot overdraw the panel.
public const MAX_LINE_LEN: ptr_uint = 72

public struct DebugState:
    enabled: bool
    visible: bool
    paused: bool
    step_requested: bool
    time_scale: float
    lines: array[str, 12]
    line_count: ptr_uint


## Whether the overlay is available at all (a release build may pass false).
## F3 toggles this.
## Frozen when true: the loop runs no fixed ticks.
## One-shot: a fixed tick was requested by F5.  The loop consumes it.
## Multiplier the loop applies to its delta.  1.0 is normal, 0.25 is slow.
## Caller-supplied lines.  `line_count` says how many are live.
public function debug_init() -> DebugState:
    return DebugState(
        enabled = true,
        visible = false,
        paused = false,
        step_requested = false,
        time_scale = 1.0,
        lines = zero[array[str, 12]],
        line_count = 0,
    )


## Replace the caller lines.  The views must outlive the draw, so a game passes
## stable strings (a state name, or a `str` it holds for the frame) rather than
## the view of a temporary format string.
public function debug_set_lines(state: ref[DebugState], lines: span[str]) -> void:
    var count: ptr_uint = 0
    while count < lines.len and count < MAX_LINES:
        unsafe: state.lines[count] = read(lines.data + count)
        count += 1
    state.line_count = count


## Read the toggles.  Call once per frame before stepping.
##
## F3 shows the panel, F4 pauses, F5 advances a single tick while paused, and F6
## cycles 1x / 0.5x / 0.25x.
public function debug_update(state: ref[DebugState]) -> void:
    if not state.enabled:
        return
    if rl.is_key_pressed(rl.KeyboardKey.KEY_F3):
        state.visible = not state.visible
    if rl.is_key_pressed(rl.KeyboardKey.KEY_F4):
        state.paused = not state.paused
    if state.paused and rl.is_key_pressed(rl.KeyboardKey.KEY_F5):
        state.step_requested = true
    if rl.is_key_pressed(rl.KeyboardKey.KEY_F6):
        if state.time_scale >= 1.0:
            state.time_scale = 0.5
        else:
            state.time_scale = if state.time_scale >= 0.5: 0.25 else: 1.0


## How many fixed ticks the loop should run this frame.
##
## `wanted` is what the clock computed.  While paused it is zero, except on the
## frame a step was requested — which yields exactly one tick and consumes the
## request.  This is the whole pause contract, in one place.
public function ticks_this_frame(state: ref[DebugState], wanted: int) -> int:
    if state.step_requested:
        state.step_requested = false
        return 1
    if state.paused:
        return 0
    return wanted


## The delta multiplier the loop applies (0 when paused, 1 when normal).
public function time_scale(state: ref[DebugState]) -> float:
    if state.paused:
        return 0.0
    return state.time_scale


## Draw the overlay.  Call last, outside any camera transform.
public function debug_draw(state: ref[DebugState], font_size: int) -> void:
    if not state.enabled or not state.visible:
        return
    let row = font_size + 4
    let lines = state.line_count
    let panel_width = 320
    let panel_height = row * (3 + lines) + 12
    let screen_width = rl.get_screen_width()
    let panel_x = screen_width - panel_width - 10
    let panel_y = 10
    rl.draw_rectangle(panel_x, panel_y, panel_width, panel_height, rl.Color(r = 0, g = 0, b = 0, a = 205))
    var y = panel_y + 6
    draw_row(f"FPS #{rl.get_fps()}", panel_x, y, font_size, rl.Color(r = 120, g = 255, b = 140, a = 255))
    y += row
    let frame_ms = rl.get_frame_time() * 1000.0
    draw_row(f"frame #{frame_ms} ms", panel_x, y, font_size, rl.Color(r = 235, g = 235, b = 120, a = 255))
    y += row
    let mode = if state.paused: "PAUSED" else: "playing"
    let size_line = f"#{screen_width}x#{rl.get_screen_height()}  #{mode}"
    draw_row(size_line, panel_x, y, font_size, rl.Color(r = 200, g = 200, b = 200, a = 255))
    y += row
    var i: ptr_uint = 0
    while i < lines and i < MAX_LINES:
        let line = state.lines[i]
        if line.len > 0:
            draw_row(line, panel_x, y, font_size, rl.Color(r = 180, g = 210, b = 235, a = 255))
        y += row
        i += 1


## One panel row: clipped to the panel width, so a long value cannot overdraw.
function draw_row(text: str, panel_x: int, y: int, font_size: int, tint: rl.Color) -> void:
    var shown = text
    if shown.len > MAX_LINE_LEN:
        shown = shown[0z..MAX_LINE_LEN]
    rl.draw_text(shown, panel_x + 6, y, font_size, tint)
