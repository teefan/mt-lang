## UI scrolling, the focus chain, and text entry: the arithmetic of each.
## Run via `mtc test test/mt/`.
##
## All three are pure state machines over a fixed-capacity snapshot, so the tests
## need no window.  The properties that matter are the clamps: an offset past the
## end, a focus that does not wrap, a buffer past its capacity.
import std.app as app
import std.input as inp
import std.raylib as rl
import std.render.menu as menu
import std.render.text_field as text_field
import std.render.ui as ui

function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps

# ── scrolling ──
@[test]
function test_scroll_clamps_at_both_ends() -> void:
    var scroll = ui.create_scroll(500.0, 200.0)
    expect(near(float<-scroll.max_offset(), 300.0, 0.001), "the content can move by the overflow")
    scroll.scroll_by(-50.0)
    expect(near(scroll.offset, 0.0, 0.001), "cannot scroll above the top")
    scroll.scroll_by(1000.0)
    expect(near(scroll.offset, 300.0, 0.001), "cannot scroll past the bottom")
    scroll.scroll_by(-100.0)
    expect(near(scroll.offset, 200.0, 0.001), "and back up")

@[test]
function test_content_shorter_than_the_viewport_does_not_scroll() -> void:
    ## A short page in a tall panel is normal, so the maximum is zero rather than
    ## a negative number the caller would have to special-case.
    var scroll = ui.create_scroll(80.0, 200.0)
    expect(near(scroll.max_offset(), 0.0, 0.001), "nothing to scroll")
    scroll.scroll_by(100.0)
    expect(near(scroll.offset, 0.0, 0.001), "stays at the top")

@[test]
function test_ensure_visible_scrolls_the_least_amount() -> void:
    ## Keyboard navigation: focusing an off-screen row must move the list by the
    ## smallest amount that shows it, not centre it under the player.
    var scroll = ui.create_scroll(1000.0, 200.0)
    scroll.ensure_visible(0.0, 30.0)
    expect(near(scroll.offset, 0.0, 0.001), "already visible")
    scroll.ensure_visible(400.0, 30.0)
    expect(near(scroll.offset, 230.0, 0.001), "the row's bottom meets the viewport's bottom")
    scroll.ensure_visible(100.0, 30.0)
    expect(near(scroll.offset, 100.0, 0.001), "a row above scrolls up to its top")

@[test]
function test_visible_rows_covers_partial_rows() -> void:
    ## A scrolled list must not pop a row in and out at the boundary, so a partial
    ## row at either edge is included.
    let scroll = ui.create_scroll(1000.0, 200.0)
    let (first, last) = ui.visible_rows(scroll, 40.0)
    expect_eq(first, 0, "starts at the top")
    expect_eq(last, 6, "five full rows plus the partial one")
    var moved = ui.create_scroll(1000.0, 200.0)
    moved.scroll_to(100.0)
    let (f2, l2) = ui.visible_rows(moved, 40.0)
    expect_eq(f2, 2, "offset 100 skips two 40px rows")
    expect_eq(l2, 8, "and reaches index 7 plus the partial")

@[test]
function test_a_zero_row_height_does_not_divide_by_zero() -> void:
    let scroll = ui.create_scroll(100.0, 50.0)
    let (first, last) = ui.visible_rows(scroll, 0.0)
    expect_eq(first, 0)
    expect_eq(last, 0)

# ── focus chain ──
@[test]
function test_focus_wraps_in_both_directions() -> void:
    ## The property a gamepad player depends on: next on the last widget reaches the
    ## first, otherwise the bottom of the page is a dead end.
    var focus = menu.create_focus(3)
    expect_eq(focus.focused, 0, "starts at the first widget")
    focus.focus_next()
    focus.focus_next()
    expect_eq(focus.focused, 2, "at the last widget")
    focus.focus_next()
    expect_eq(focus.focused, 0, "next wraps to the first")
    focus.focus_previous()
    expect_eq(focus.focused, 2, "previous wraps to the last")

@[test]
function test_focus_without_wrap_stops_at_the_ends() -> void:
    ## The sabotage the gate reproduces: turning wrap off must make the wrap
    ## assertion fail, which means this behaviour has to be reachable.
    var focus = menu.create_focus(3)
    focus.wrap = false
    focus.focus_next()
    focus.focus_next()
    focus.focus_next()
    expect_eq(focus.focused, 2, "clamped at the end")
    focus.focused = 0
    focus.focus_previous()
    expect_eq(focus.focused, 0, "clamped at the start")

@[test]
function test_focus_by_wraps_repeatedly() -> void:
    ## A delta larger than the chain must wrap, not clamp: `focus_by(-1)` from the
    ## first widget has to land on the last.
    var focus = menu.create_focus(3)
    focus.focus_by(-1)
    expect_eq(focus.focused, 2, "one back from the first")
    focus.focus_by(7)
    expect_eq(focus.focused, 0, "seven forward from index 2 wraps twice")
    focus.focus_by(-7)
    expect_eq(focus.focused, 2, "and back")

@[test]
function test_an_empty_chain_focuses_nothing() -> void:
    var focus = menu.create_focus(0)
    expect_eq(focus.focused, -1, "no widget to focus")
    focus.focus_next()
    expect_eq(focus.focused, -1, "and none appears")

@[test]
function test_focus_update_reads_snapshot_edges() -> void:
    ## Tab is an edge, so holding it must not race through the page.
    var focus = menu.create_focus(3)
    var input = inp.InputSnapshot.create()
    input.begin_frame()
    input.set_key(rl.KeyboardKey.KEY_TAB, true)
    focus.update(ref_of(input), rl.KeyboardKey.KEY_TAB, rl.KeyboardKey.KEY_LEFT)
    expect_eq(focus.focused, 1, "one step on the press")
    input.begin_frame()
    focus.update(ref_of(input), rl.KeyboardKey.KEY_TAB, rl.KeyboardKey.KEY_LEFT)
    expect_eq(focus.focused, 1, "holding it does not step again")

# ── text entry ──
@[test]
function test_a_field_appends_typed_bytes() -> void:
    var field = text_field.create("name", 16)
    defer: field.release()
    field.active = true
    var input = inp.InputSnapshot.create()
    input.begin_frame()
    input.push_text('A')
    input.push_text('n')
    input.push_text('n')
    field.update(ref_of(input))
    expect(field.value() == "Ann", "the typed bytes")

@[test]
function test_a_field_respects_its_capacity() -> void:
    ## The buffer is fixed-capacity by contract, so the limit is enforced on insert
    ## rather than left to the caller.
    var field = text_field.create("name", 3)
    defer: field.release()
    field.active = true
    var input = inp.InputSnapshot.create()
    input.begin_frame()
    input.push_text('a')
    input.push_text('b')
    input.push_text('c')
    input.push_text('d')
    field.update(ref_of(input))
    expect(field.value() == "abc", "the fourth byte is dropped")
    expect_eq(field.value().len, 3)

@[test]
function test_backspace_removes_one_byte_and_stops_when_empty() -> void:
    var field = text_field.create("name", 16)
    defer: field.release()
    field.active = true
    field.set_value("abc")
    var input = inp.InputSnapshot.create()
    input.begin_frame()
    input.set_backspace(true)
    field.update(ref_of(input))
    expect(field.value() == "ab", "one byte removed")
    input.begin_frame()
    input.set_backspace(true)
    field.update(ref_of(input))
    input.begin_frame()
    input.set_backspace(true)
    field.update(ref_of(input))
    expect(field.value() == "", "emptied")
    input.begin_frame()
    input.set_backspace(true)
    field.update(ref_of(input))
    expect(field.value() == "", "and does not underflow")

@[test]
function test_an_inactive_field_consumes_nothing() -> void:
    ## Only the focused field in a chain takes input; typing must not reach the
    ## other fields on the page.
    var field = text_field.create("name", 16)
    defer: field.release()
    var input = inp.InputSnapshot.create()
    input.begin_frame()
    input.push_text('x')
    field.update(ref_of(input))
    expect(field.value() == "", "inactive fields ignore input")

@[test]
function test_set_value_truncates_to_capacity() -> void:
    var field = text_field.create("name", 4)
    defer: field.release()
    field.set_value("abcdefgh")
    expect(field.value() == "abcd", "truncated to the field's capacity")

@[test]
function test_a_frame_clears_the_typed_text() -> void:
    ## Typed text is an event stream, not held state: a second frame must not
    ## replay the first frame's characters.
    var input = inp.InputSnapshot.create()
    input.begin_frame()
    input.push_text('x')
    expect_eq(input.text_bytes().len, 1, "one byte this frame")
    input.begin_frame()
    expect_eq(input.text_bytes().len, 0, "and none in the next")
    expect(not input.backspace_pressed, "the backspace edge is cleared too")

# ── UTF-8 encoding ──
@[test]
function test_ascii_codepoints_encode_to_one_byte() -> void:
    var input = inp.InputSnapshot.create()
    app.push_utf8(ref_of(input), 65)
    let bytes = input.text_bytes()
    expect_eq(bytes.len, 1, "ascii is one byte")
    expect_eq(int<-unsafe: bytes.data[0], 65)

@[test]
function test_multibyte_codepoints_encode_to_utf8() -> void:
    ## A text field that pushed the low byte would show `?` for every accented
    ## character -- which in a Vietnamese locale is most of the text.
    var input = inp.InputSnapshot.create()
    app.push_utf8(ref_of(input), 0x0111)   # đ
    let bytes = input.text_bytes()
    expect_eq(bytes.len, 2, "two bytes for U+0111")
    expect_eq(int<-unsafe: bytes.data[0], 0xC4)
    expect_eq(int<-unsafe: bytes.data[1], 0x91)

@[test]
function test_astral_codepoints_encode_to_four_bytes() -> void:
    var input = inp.InputSnapshot.create()
    app.push_utf8(ref_of(input), 0x1F600)   # an emoji
    let bytes = input.text_bytes()
    expect_eq(bytes.len, 4, "four bytes above the BMP")
    expect_eq(int<-unsafe: bytes.data[0], 0xF0)

@[test]
function test_invalid_codepoints_are_dropped() -> void:
    ## Surrogates and out-of-range values cannot be encoded; writing them anyway
    ## would put invalid UTF-8 in a buffer that later has to be a `str`.
    var input = inp.InputSnapshot.create()
    app.push_utf8(ref_of(input), 0xD800)
    app.push_utf8(ref_of(input), -1)
    app.push_utf8(ref_of(input), 0x110000)
    expect_eq(input.text_bytes().len, 0, "none of them encoded")
