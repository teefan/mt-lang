## Menu navigation, auto-repeat, and the snapshot-driven widgets.
## Run via `mtc test test/mt/`.
##
## The point of this module is that focus is *snapshot* state, so a menu can be
## driven by a recorded input stream and exercised headless. These tests drive the
## snapshot exactly as the app shell's latch would, with no window.
import std.input as inp
import std.render.menu as menu
import std.render.ui as ui

const UP: int = 1
const DOWN: int = 2
const ACCEPT: int = 3


## Advance `s` by one displayed frame, holding `code` (0 for nothing).
##
## `begin_frame` rotates held state into `previous`, so calling this repeatedly is
## what a real latch does: the first call on a key is an edge, later calls are
## held state. A test that reused one snapshot without rotating would see
## `just_pressed` fire on every call and prove nothing.
function advance(s: ref[inp.InputSnapshot], code: int) -> void:
    s.begin_frame()
    if code != 0:
        s.set_key(code, true)


# ── movement and wrap ──
@[test]
function test_a_new_menu_focuses_the_first_row() -> void:
    let m = menu.create(3)
    expect_eq(m.selected, 0)
    expect_eq(m.count, 3)


@[test]
function test_an_empty_menu_has_no_focus() -> void:
    let m = menu.create(0)
    expect_eq(m.selected, -1)


@[test]
function test_move_down_and_up() -> void:
    var m = menu.create(3)
    m.move_down()
    expect_eq(m.selected, 1)
    m.move_down()
    expect_eq(m.selected, 2)
    m.move_up()
    expect_eq(m.selected, 1)


@[test]
function test_wrapping_is_on_by_default() -> void:
    var m = menu.create(3)
    m.move_up()
    expect_eq(m.selected, 2, "up from the first wraps to the last")
    m.move_down()
    expect_eq(m.selected, 0, "down from the last wraps to the first")


@[test]
function test_wrapping_can_be_disabled() -> void:
    var m = menu.create(3)
    m.wrap = false
    m.move_up()
    expect_eq(m.selected, 0, "up at the top stays put")
    m.move_down()
    m.move_down()
    expect_eq(m.selected, 2)
    m.move_down()
    expect_eq(m.selected, 2, "down at the bottom stays put")


@[test]
function test_reset_clamps_the_selection() -> void:
    var m = menu.create(5)
    m.move_down()
    m.move_down()
    m.move_down()
    m.move_down()
    expect_eq(m.selected, 4)
    m.reset(2)
    expect_eq(m.selected, 1, "clamped into the new range")
    m.reset(0)
    expect_eq(m.selected, -1, "no focus when empty")


# ── the frame update: edges, not held state ──
@[test]
function test_accept_fires_once_on_the_press() -> void:
    var m = menu.create(3)
    m.move_down()
    var snap = inp.InputSnapshot.create()
    advance(ref_of(snap), ACCEPT)
    let first = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
    match first:
        Option.some as chosen:
            expect_eq(chosen.value, 1, "the focused row")
        Option.none:
            expect(false, "the press must confirm")
    # A second frame with the key still held is not a new edge.
    advance(ref_of(snap), ACCEPT)
    let second = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
    match second:
        Option.some:
            expect(false, "a held accept must not re-fire")
        Option.none:
            pass


@[test]
function test_a_direction_press_moves_one_row() -> void:
    var m = menu.create(3)
    var snap = inp.InputSnapshot.create()
    advance(ref_of(snap), DOWN)
    let _ = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
    expect_eq(m.selected, 1, "one row per press")
    # Held frames inside the repeat delay must not move further.
    var tick = 0
    while tick < 10:
        advance(ref_of(snap), DOWN)
        let _ = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
        tick += 1
    expect_eq(m.selected, 1, "no repeat before the delay elapses")


@[test]
function test_a_held_direction_repeats_after_the_delay() -> void:
    var m = menu.create(5)
    m.repeat_delay = 0.1
    m.repeat_period = 0.05
    var snap = inp.InputSnapshot.create()
    advance(ref_of(snap), DOWN)
    # The press frame consumes the edge and restarts the delay timer.
    let _ = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
    expect_eq(m.selected, 1)
    # Elapse past the delay in small steps; the timer fires on the crossing.
    var t: float = 0.0
    while t < 0.2:
        advance(ref_of(snap), DOWN)
        let _ = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
        t += 0.016
    expect(m.selected > 1, "the held key repeated")


@[test]
function test_no_input_leaves_the_selection_alone() -> void:
    var m = menu.create(4)
    m.select(2)
    var snap = inp.InputSnapshot.create()
    advance(ref_of(snap), 0)
    let _ = m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016)
    expect_eq(m.selected, 2)


@[test]
function test_an_empty_menu_confirms_nothing() -> void:
    var m = menu.create(0)
    var snap = inp.InputSnapshot.create()
    advance(ref_of(snap), ACCEPT)
    match m.update(ref_of(snap), UP, DOWN, ACCEPT, 0.016):
        Option.some:
            expect(false, "nothing to confirm")
        Option.none:
            pass


# ── mouse path ──
@[test]
function test_hover_maps_a_point_to_a_row() -> void:
    let m = menu.create(3)
    let box = ui.anchor(ui.Edge.top_left, 800.0, 600.0, 20.0, 20.0, 300.0, 100.0)
    # Row height is font_size * 1.6, so at 20 the rows are 32 px tall.
    expect_eq(m.hover(box, 30.0, 30.0, 20), 0, "first row")
    expect_eq(m.hover(box, 30.0, 70.0, 20), 1, "second row")
    expect_eq(m.hover(box, 30.0, 110.0, 20), 2, "third row")
    expect_eq(m.hover(box, 30.0, 200.0, 20), -1, "below the last row")
    expect_eq(m.hover(box, 500.0, 30.0, 20), -1, "outside the box horizontally")


@[test]
function test_a_click_selects_the_hovered_row() -> void:
    var m = menu.create(3)
    let box = ui.anchor(ui.Edge.top_left, 800.0, 600.0, 20.0, 20.0, 300.0, 100.0)
    var snap = inp.InputSnapshot.create()
    snap.begin_frame()
    snap.set_pointer(30.0, 70.0)
    snap.set_mouse_button(0, true)
    match menu.clicked_item(ref_of(m), box, ref_of(snap), 20):
        Option.some as picked:
            expect_eq(picked.value, 1)
        Option.none:
            expect(false, "the click should pick the hovered row")
    expect_eq(m.selected, 1, "selection follows the click")


@[test]
function test_a_click_outside_the_box_picks_nothing() -> void:
    var m = menu.create(3)
    let box = ui.anchor(ui.Edge.top_left, 800.0, 600.0, 20.0, 20.0, 300.0, 100.0)
    var snap = inp.InputSnapshot.create()
    snap.begin_frame()
    snap.set_pointer(10.0, 10.0)
    snap.set_mouse_button(0, true)
    match menu.clicked_item(ref_of(m), box, ref_of(snap), 20):
        Option.some:
            expect(false, "outside the box is not a row")
        Option.none:
            pass
    expect_eq(m.selected, 0, "selection unchanged")


# ── widgets ──
@[test]
function test_button_reports_a_click_inside_and_nothing_outside() -> void:
    # The decision, not the drawing: `button` itself needs a window.
    let box = ui.centered(800.0, 600.0, 200.0, 40.0)
    var inside = inp.InputSnapshot.create()
    inside.begin_frame()
    inside.set_pointer(box.x + box.width / 2.0, box.y + box.height / 2.0)
    inside.set_mouse_button(0, true)
    expect(menu.button_clicked(box, ref_of(inside)), "click inside fires")

    var outside = inp.InputSnapshot.create()
    outside.begin_frame()
    outside.set_pointer(1.0, 1.0)
    outside.set_mouse_button(0, true)
    expect(not menu.button_clicked(box, ref_of(outside)), "click outside does not")


@[test]
function test_button_requires_the_press_edge() -> void:
    # A held button must not re-fire every frame, or a menu activates repeatedly.
    let box = ui.centered(800.0, 600.0, 200.0, 40.0)
    var snap = inp.InputSnapshot.create()
    snap.begin_frame()
    snap.set_pointer(box.x + 10.0, box.y + 10.0)
    snap.set_mouse_button(0, true)
    expect(menu.button_clicked(box, ref_of(snap)), "press frame fires")
    # Rotate the edge: the button is still down, but it is no longer a press.
    snap.begin_frame()
    snap.set_pointer(box.x + 10.0, box.y + 10.0)
    snap.set_mouse_button(0, true)
    expect(not menu.button_clicked(box, ref_of(snap)), "held frame does not")


@[test]
function test_toggle_flips_only_on_a_click() -> void:
    let box = ui.centered(800.0, 600.0, 200.0, 40.0)
    var snap = inp.InputSnapshot.create()
    snap.begin_frame()
    snap.set_pointer(box.x + 10.0, box.y + 10.0)
    snap.set_mouse_button(0, true)
    expect(menu.toggle_value(box, false, ref_of(snap)), "off -> on")
    expect(not menu.toggle_value(box, true, ref_of(snap)), "on -> off")

    var idle_snap = inp.InputSnapshot.create()
    idle_snap.begin_frame()
    idle_snap.set_pointer(box.x + 10.0, box.y + 10.0)
    expect(menu.toggle_value(box, true, ref_of(idle_snap)), "no click keeps the value")


# ── the shared index step ──
@[test]
function test_step_index_wraps_both_ways() -> void:
    ## `Menu` and `Focus` both move a selection through this, so the ends are worth
    ## pinning once rather than through each wrapper.
    expect_eq(menu.step_index(0, 3, 1, true), 1, "forward")
    expect_eq(menu.step_index(2, 3, 1, true), 0, "forward off the end")
    expect_eq(menu.step_index(0, 3, -1, true), 2, "back off the start")
    expect_eq(menu.step_index(1, 3, 0, true), 1, "no move")


@[test]
function test_step_index_clamps_without_wrap() -> void:
    expect_eq(menu.step_index(2, 3, 1, false), 2, "stops at the end")
    expect_eq(menu.step_index(0, 3, -1, false), 0, "stops at the start")
    expect_eq(menu.step_index(1, 3, 5, false), 2, "a big step clamps")
    expect_eq(menu.step_index(1, 3, -5, false), 0)


@[test]
function test_step_index_wraps_a_delta_larger_than_the_list() -> void:
    ## The modulo, not a loop: a delta of 7 over 3 items must land where 7 steps land.
    expect_eq(menu.step_index(2, 3, 7, true), 0, "7 forward from index 2")
    expect_eq(menu.step_index(2, 3, -7, true), 1, "7 back from index 2")
    expect_eq(menu.step_index(0, 3, 6, true), 0, "a whole number of laps is a no-op")


@[test]
function test_step_index_reports_an_empty_list() -> void:
    expect_eq(menu.step_index(0, 0, 1, true), -1, "nothing to select")
    expect_eq(menu.step_index(-1, 0, -1, false), -1)
