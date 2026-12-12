## Menus: keyboard/gamepad navigation, with the focus state kept out of the OS.
##
## A pause menu is the one screen every game needs and none of the four shipped
## games has: `showcase` sets `state.paused` but draws nothing, and the other
## three have a single `over_requested: bool` polled in `main`.
##
## **Why this is not raygui.** raygui's widgets read the mouse directly through
## raylib, which means a menu built on them cannot be driven by a replay, cannot
## be exercised by a headless gate, and cannot be navigated by a gamepad without
## a second input path.  The focus state here is driven by `InputSnapshot`, so it
## is replayable and testable; `raygui_button` is offered for a caller that wants
## the themed look and accepts the OS dependency.
##
## **Auto-repeat is part of the menu, not the input layer.** Holding down should
## scroll, but only after a delay — otherwise the menu skips three items on the
## first press. The hold timers live here because they are focus state, and a
## snapshot cannot carry them (it is immutable and replayed verbatim).
##
##   var menu = menu.create(3)
##   ...
##   match menu.update(input, RL_UP, RL_DOWN, RL_ENTER):
##       Option.some as choice:
##           activate(choice.value)
##       Option.none:
##           pass
##   menu.draw(box, items, input, font_size)
import std.input as inp
import std.raylib as rl
import std.raygui as raygui
import std.render.text as text
import std.render.ui as ui
import std.timer as timer

## Default delay before a held direction repeats, in seconds.
public const DEFAULT_REPEAT_DELAY: float = 0.35
## Default interval between repeats once the delay has elapsed.
public const DEFAULT_REPEAT_PERIOD: float = 0.08

## Navigation state for a vertical menu.
##
## `selected` is always a valid index in `[0, count)` for a non-empty menu, so a
## caller never has to guard it; a zero-item menu reports `-1` and confirms
## nothing.
public struct Menu:
    selected: int
    count: int
    wrap: bool
    repeat_delay: float
    repeat_period: float
    up_timer: timer.Timer
    down_timer: timer.Timer


## The focused row.  `-1` when the menu is empty.
## How many rows exist.  Set from the item list before use.
## Whether moving past the first/last row wraps to the other end.
public function create(count: int) -> Menu:
    if count < 0:
        fatal(c"menu.create: count must not be negative")
    return Menu(
        selected = if count > 0: 0 else: -1,
        count = count,
        wrap = true,
        repeat_delay = DEFAULT_REPEAT_DELAY,
        repeat_period = DEFAULT_REPEAT_PERIOD,
        up_timer = timer.Timer.create(DEFAULT_REPEAT_DELAY, false),
        down_timer = timer.Timer.create(DEFAULT_REPEAT_DELAY, false),
    )


extending Menu:
    public editable function reset(count: int) -> void:
        ## Re-target the menu at a different item count (a settings page with a
        ## varying number of rows).  Clamps the selection rather than leaving it
        ## pointing past the end.
        this.count = count
        if count <= 0:
            this.selected = -1
            return
        if this.selected < 0:
            this.selected = 0
        if this.selected >= count:
            this.selected = count - 1

    public editable function move_up() -> void:
        if this.count <= 0:
            return
        this.selected = step_index(this.selected, this.count, -1, this.wrap)

    public editable function move_down() -> void:
        if this.count <= 0:
            return
        this.selected = step_index(this.selected, this.count, 1, this.wrap)

    public editable function update(
        input: ref[inp.InputSnapshot],
        up_key: int,
        down_key: int,
        accept_key: int,
        dt: float,
    ) -> Option[int]:
        ## Advance the menu by one frame.
        ##
        ## Returns `Some(index)` on the frame the accept key is *pressed* (not
        ## held), and `None` otherwise.  A held direction fires once on the press
        ## and then repeats after `repeat_delay`, every `repeat_period` seconds —
        ## the shape a player expects from a list.
        ##
        ## Edges come from the snapshot (`just_pressed`), which is what makes this
        ## replayable: a recorded input stream drives the menu exactly as a
        ## keyboard would.
        if this.count <= 0:
            return Option[int].none
        # Up.
        if input.just_pressed(up_key):
            this.move_up()
            this.up_timer.restart(this.repeat_delay)
        else if input.key_down(up_key) and this.up_timer.active:
            let _ = this.up_timer.step(dt)
            if this.up_timer.progress() >= 1.0:
                this.move_up()
                this.up_timer.restart(this.repeat_period)
        # Down.
        if input.just_pressed(down_key):
            this.move_down()
            this.down_timer.restart(this.repeat_delay)
        else if input.key_down(down_key) and this.down_timer.active:
            let _ = this.down_timer.step(dt)
            if this.down_timer.progress() >= 1.0:
                this.move_down()
                this.down_timer.restart(this.repeat_period)
        if input.just_pressed(accept_key):
            return Option[int].some(value = this.selected)
        return Option[int].none

    public function draw(box: ui.Rect, items: span[str], font_size: int) -> void:
        ## Draw the rows and the focus bar.
        ##
        ## The rows are read from the caller's span, so the menu owns no strings
        ## and nothing is allocated per frame.  Drawing takes no input: the mouse
        ## path is `hover`/`clicked_item`, kept separate so the keyboard state
        ## owner is unambiguous.
        let row_h = float<-font_size * 1.6
        var i: int = 0
        while i < this.count and ptr_uint<-i < items.len:
            let row = rl.Rectangle(x = box.x, y = box.y + float<-i * row_h, width = box.width, height = row_h)
            let focused = i == this.selected
            if focused:
                rl.draw_rectangle_rec(row, rl.Color(r = 60, g = 90, b = 150, a = 200))
                rl.draw_rectangle_lines_ex(row, 1.0, rl.Color(r = 140, g = 190, b = 255, a = 255))
            let tint = if focused: rl.Color(
                r = 255, g = 255, b = 255, a = 255
            ) else: rl.Color(r = 180, g = 188, b = 200, a = 255)
            text.draw_aligned(
                items[i],
                row.x + 10.0,
                row.y + (row_h - float<-font_size) / 2.0,
                row.width - 20.0,
                font_size,
                text.Align.start,
                tint,
            )
            i += 1

    public function hover(box: ui.Rect, mouse_x: float, mouse_y: float, font_size: int) -> int:
        ## The row under a point, or -1.  A caller that wants mouse selection maps
        ## this through `menu.select` on a click; the menu does not read the mouse
        ## itself, so the keyboard path stays the only state owner.
        if this.count <= 0:
            return -1
        let row_h = float<-font_size * 1.6
        if mouse_x < box.x or mouse_x > box.x + box.width:
            return -1
        if mouse_y < box.y or mouse_y > box.y + row_h * float<-this.count:
            return -1
        let index = int<-((mouse_y - box.y) / row_h)
        if index < 0 or index >= this.count:
            return -1
        return index

    public editable function select(index: int) -> void:
        if index >= 0 and index < this.count:
            this.selected = index


## Move a selection by `delta` within `[0, count)`, wrapping or clamping.
##
## The one implementation of "which index is next", shared by `Menu` and `Focus`:
## they differ in what a selection *means* (a choice, a control), not in how it
## moves, and a second copy of this arithmetic is a second place for an off-by-one.
##
## Wrapping is a modulo rather than a loop, so a `delta` larger than the list is
## free; clamping follows the language's usual "stay at the end" rule.
public function step_index(current: int, count: int, delta: int, wrap: bool) -> int:
    if count <= 0:
        return -1
    var next = current + delta
    if wrap:
        next = next % count
        if next < 0:
            next += count
        return next
    if next < 0:
        return 0
    if next >= count:
        return count - 1
    return next


## Draw an immediate-mode button.  Hover and press both come from the snapshot,
## so the button is replayable and works headless.
##
## Returns true on the frame the button is clicked (pressed inside its box), which
## is the one thing a caller acts on.
## Pure hit test: is the pointer inside `box`?
##
## Split out from the drawing because a raylib draw call needs a live window, so
## a widget that decided and drew in one function could not be unit tested at
## all. `button_clicked` is the decision; `button` is the presentation.
public function pointer_inside(box: ui.Rect, input: ref[inp.InputSnapshot]) -> bool:
    let pointer = input.pointer_position()
    return pointer.x >= box.x and pointer.x <= box.x + box.width and pointer.y >= box.y and pointer.y <= box.y + box.height


## Pure decision: a click landed inside `box` on this frame.
public function button_clicked(box: ui.Rect, input: ref[inp.InputSnapshot]) -> bool:
    return pointer_inside(box, input) and input.mouse_just_pressed(0)


public function button(box: ui.Rect, label: str, input: ref[inp.InputSnapshot], font_size: int) -> bool:
    let inside = pointer_inside(box, input)
    let held = input.mouse_button_down(0)
    var fill = rl.Color(r = 28, g = 34, b = 46, a = 255)
    if inside and held:
        fill = rl.Color(r = 50, g = 80, b = 140, a = 255)
    else if inside:
        fill = rl.Color(r = 40, g = 58, b = 92, a = 255)
    ui.draw_panel(box, fill, rl.Color(r = 110, g = 130, b = 165, a = 255))
    text.draw_aligned(
        label,
        box.x,
        box.y + (box.height - float<-font_size) / 2.0,
        box.width,
        font_size,
        text.Align.center,
        rl.Color(r = 235, g = 238, b = 245, a = 255),
    )
    return button_clicked(box, input)


## A binary toggle.  Returns the (possibly flipped) value; clicking inside flips
## it.  `active` is passed by value so a caller can write
## `settings.fullscreen = ui.toggle(box, "fullscreen", settings.fullscreen, input, 18)`.
public function toggle_value(box: ui.Rect, active: bool, input: ref[inp.InputSnapshot]) -> bool:
    ## Pure decision for a toggle: the value after this frame's click, if any.
    ## Split from `toggle` for the same reason as `button_clicked`.
    if button_clicked(box, input):
        return not active
    return active


public function toggle(box: ui.Rect, label: str, active: bool, input: ref[inp.InputSnapshot], font_size: int) -> bool:
    var fill = rl.Color(r = 28, g = 34, b = 46, a = 255)
    if active:
        fill = rl.Color(r = 46, g = 92, b = 70, a = 255)
    ui.draw_panel(box, fill, rl.Color(r = 110, g = 130, b = 165, a = 255))
    let state_text = if active: "[x]" else: "[ ]"
    text.draw_aligned(
        f"#{state_text} #{label}",
        box.x + 10.0,
        box.y + (box.height - float<-font_size) / 2.0,
        box.width - 20.0,
        font_size,
        text.Align.start,
        rl.Color(r = 235, g = 238, b = 245, a = 255),
    )
    return toggle_value(box, active, input)


## A labelled progress bar.  `value` is clamped to `[0, max]`; a zero or negative
## `max` renders empty rather than dividing by zero.
public function progress(box: ui.Rect, label: str, value: float, max: float, font_size: int) -> void:
    ui.draw_panel(box, rl.Color(r = 24, g = 28, b = 38, a = 255), rl.Color(r = 90, g = 100, b = 120, a = 255))
    if max > 0.0:
        var fraction = value / max
        if fraction < 0.0:
            fraction = 0.0
        if fraction > 1.0:
            fraction = 1.0
        let filled = rl.Rectangle(x = box.x, y = box.y, width = box.width * fraction, height = box.height)
        rl.draw_rectangle_rec(filled, rl.Color(r = 90, g = 160, b = 120, a = 255))
    if label.len > 0:
        text.draw_aligned(
            label,
            box.x,
            box.y + (box.height - float<-font_size) / 2.0,
            box.width,
            font_size,
            text.Align.center,
            rl.Color(r = 235, g = 238, b = 245, a = 255),
        )


## An animated focus ring, for a menu that wants more than a fill. `phase` comes
## from a tween or a clock; the ring pulses between two alphas so it reads as
## live without needing an image.
public function focus_ring(box: ui.Rect, phase: float, thickness: float) -> void:
    var t = phase - float<-int<-phase
    if t < 0.0:
        t += 1.0
    # Triangle wave: 0 -> 1 -> 0, so the pulse is symmetric and loops seamlessly.
    let wave = if t < 0.5: t * 2.0 else: (1.0 - t) * 2.0
    let alpha = ubyte<-int<-(120.0 + wave * 100.0)
    rl.draw_rectangle_lines_ex(box, thickness, rl.Color(r = 140, g = 200, b = 255, a = alpha))


## A short helper for the mouse path: the item a click selected, if any.
##
## Kept as a free function so a caller that never wants a mouse does not pay for
## it, and so the menu itself stays free of pointer state.
public function clicked_item(
    menu: ref[Menu],
    box: ui.Rect,
    input: ref[inp.InputSnapshot],
    font_size: int,
) -> Option[int]:
    if not input.mouse_just_pressed(0):
        return Option[int].none
    let pointer = input.pointer_position()
    let index = menu.hover(box, pointer.x, pointer.y, font_size)
    if index < 0:
        return Option[int].none
    menu.select(index)
    return Option[int].some(value = index)


## Draw a button with raygui's themed look.  This is the module's raygui caller:
## the framework proof that the widget layer is reachable.
##
## raygui reads the mouse through raylib, so unlike `button` this is **not**
## snapshot-driven and cannot be replayed or exercised headless.  It is here for a
## shipping game that wants the themed look; the snapshot path above is the one
## to use for anything a gate must cover.
public function raygui_button(box: ui.Rect, label: str) -> bool:
    return raygui.button(box, label) == 1

# ── focus chain ──
#
# A settings page is not a list: it is a mix of toggles and text fields laid out in
# rows, and "next widget" has to mean something across them.  The chain is the
# order a player visits them, and the one property that matters is that it is
# *closed*: pressing next on the last widget must reach the first, or a gamepad
# player can never leave the bottom of the page without knowing to press up.
#
# Tab moves along the chain; the direction keys move within a widget's value.  That
# split is why this is separate from `Menu`: a menu wraps a list of choices, a chain
# wraps a list of *controls*, each of which may have its own left/right state.

## The focus position within a settings page.
##
## `focused` is always a valid index in `[0, count)` for a non-empty chain, so a
## caller never guards it; an empty chain reports `-1` and consumes nothing.
public struct Focus:
    focused: int
    count: int
    wrap: bool


## A chain over `count` widgets, focused on the first.
public function create_focus(count: int) -> Focus:
    if count < 0:
        fatal(c"create_focus: count must not be negative")
    return Focus(focused = if count > 0: 0 else: -1, count = count, wrap = true)


extending Focus:
    public editable function focus_next() -> void:
        ## Move to the next widget, wrapping past the end.
        if this.count <= 0:
            return
        this.focused = step_index(this.focused, this.count, 1, this.wrap)

    public editable function focus_previous() -> void:
        ## Move to the previous widget, wrapping past the start.
        if this.count <= 0:
            return
        this.focused = step_index(this.focused, this.count, -1, this.wrap)

    public editable function focus_by(delta: int) -> void:
        ## Move `delta` widgets, in either direction, wrapping.
        ##
        ## A `delta` larger than the chain must wrap repeatedly rather than clamp,
        ## which is what makes `focus_by(-1)` from index 0 land on the last widget.
        ## Computed with a modulo rather than a loop so a huge delta is free.
        if this.count <= 0:
            return
        this.focused = step_index(this.focused, this.count, delta, this.wrap)

    public editable function update(input: ref[inp.InputSnapshot], forward_key: int, backward_key: int) -> void:
        ## Advance the chain by one frame: the forward key moves on, the backward key
        ## moves back, and either wraps.
        ##
        ## Edges come from the snapshot, so a recorded input drives the page exactly
        ## as a keyboard does — the same contract as `Menu.update`.
        if input.just_pressed(forward_key):
            this.focus_next()
        if input.just_pressed(backward_key):
            this.focus_previous()

    public function is_focused(index: int) -> bool:
        return index == this.focused
