## Text layout and screen anchoring.
## Run via `mtc test test/mt/`.
##
## The three shipped games hard-coded HUD coordinates and printed a raw float as
## a timer.  These tests pin the layout arithmetic and the formatters that
## replace that.
import std.raylib as rl
import std.render.text as text
import std.raylib.debug_console as debug
import std.render.ui as ui
import std.string as string
import std.vec as vec

@[test]
function test_anchor_top_left_insets() -> void:
    let box = ui.anchor(ui.Edge.top_left, 800.0, 600.0, 16.0, 12.0, 320.0, 40.0)
    expect(box.x == 16.0, "x inset")
    expect(box.y == 12.0, "y inset")
    expect(box.width == 320.0)
    expect(box.height == 40.0)

@[test]
function test_anchor_top_right_and_bottom() -> void:
    let tr = ui.anchor(ui.Edge.top_right, 800.0, 600.0, 16.0, 12.0, 100.0, 30.0)
    expect(tr.x == 800.0 - 100.0 - 16.0, "right aligned")
    expect(tr.y == 12.0)
    let br = ui.anchor(ui.Edge.bottom_right, 800.0, 600.0, 16.0, 12.0, 100.0, 30.0)
    expect(br.x == 800.0 - 100.0 - 16.0)
    expect(br.y == 600.0 - 30.0 - 12.0, "bottom aligned")

@[test]
function test_centered_rect_is_centred() -> void:
    let box = ui.centered(800.0, 600.0, 320.0, 120.0)
    expect(box.x == (800.0 - 320.0) / 2.0)
    expect(box.y == (600.0 - 120.0) / 2.0)
    expect(box.width == 320.0)

@[test]
function test_anchor_is_stable_across_screen_sizes() -> void:
    # The property that matters: the same anchor on two window sizes keeps its
    # inset and stays inside the smaller one.
    let small = ui.anchor(ui.Edge.top_left, 640.0, 480.0, 8.0, 8.0, 200.0, 24.0)
    let large = ui.anchor(ui.Edge.top_left, 1920.0, 1080.0, 8.0, 8.0, 200.0, 24.0)
    expect(small.x == large.x, "left inset is size-independent")
    expect(small.x + small.width <= 640.0, "fits the small screen")

@[test]
function test_below_stacks() -> void:
    let first = ui.anchor(ui.Edge.top_left, 800.0, 600.0, 10.0, 10.0, 200.0, 20.0)
    let second = ui.below(first, 4.0, 20.0)
    expect(second.x == first.x)
    expect(second.y == first.y + first.height + 4.0, "stacked with a gap")
    expect(second.width == first.width)

@[test]
function test_inset_and_split() -> void:
    let base = ui.screen(800.0, 600.0)
    let inner = ui.inset(base, 10.0)
    expect(inner.x == 10.0)
    expect(inner.width == 780.0)
    let left = ui.column(inner, 0, 2)
    let right = ui.column(inner, 1, 2)
    expect(left.width == right.width, "equal columns")
    expect(right.x == left.x + left.width, "adjacent")
    let top = ui.row(inner, 0, 3)
    let mid = ui.row(inner, 1, 3)
    expect(mid.y == top.y + top.height, "rows stack")

@[test]
function test_time_format() -> void:
    expect_time(0.0, "0:00")
    expect_time(5.0, "0:05")
    expect_time(65.0, "1:05")
    expect_time(600.0, "10:00")
    expect_time(3665.0, "1:01:05")
    # Negative clamps rather than printing a negative clock.
    expect_time(-5.0, "0:00")

function expect_time(seconds: float, want: str) -> void:
    var formatted = text.format_time(seconds)
    defer:
        formatted.release()
    expect(formatted.as_str().equal(want), want)

@[test]
function test_count_format_matches_a_hand_shifted_transcript() -> void:
    # Compared as strings rather than typed out: these are the documented values.
    var zero = text.format_count(0)
    defer:
        zero.release()
    expect(zero.as_str().equal("0"), "zero")
    var small = text.format_count(42)
    defer:
        small.release()
    expect(small.as_str().equal("42"), "no separator below 1000")
    var thousand = text.format_count(1000)
    defer:
        thousand.release()
    expect(thousand.as_str().equal("1,000"), "one thousand")
    var big = text.format_count(1234567)
    defer:
        big.release()
    expect(big.as_str().equal("1,234,567"), "millions")
    var negative = text.format_count(-4500)
    defer:
        negative.release()
    expect(negative.as_str().equal("-4,500"), "negative keeps its sign")

@[test]
function test_wrap_breaks_on_width() -> void:
    # `measure_text` needs a GL context, which a unit test has no guarantee of
    # (it returns 0 before `init_window`).  So the box is derived from the
    # measured width and the assertion guards on a real measurement rather than
    # assuming one: with no font, every word fits and one line is correct.
    let word = "alpha"
    let measured = rl.measure_text(word, 20)
    var lines = vec.Vec[string.String].create()
    defer:
        text.release_lines(ref_of(lines))
    text.wrap_into("alpha alpha alpha", 20, float<-measured, ref_of(lines))
    if measured > 0:
        expect(lines.len() >= 3, "one word per line when the box fits one")
    else:
        expect_eq(int<-lines.len(), 1, "no font metrics: the text is emitted unbroken")

@[test]
function test_wrap_honours_explicit_newlines() -> void:
    var lines = vec.Vec[string.String].create()
    defer:
        text.release_lines(ref_of(lines))
    text.wrap_into("one\ntwo", 20, 10000.0, ref_of(lines))
    expect_eq(int<-lines.len(), 2, "explicit newline breaks")

@[test]
function test_wrap_keeps_an_overlong_word() -> void:
    # A single word wider than the box must still be emitted: dropping text
    # silently is worse than overflowing.
    var lines = vec.Vec[string.String].create()
    defer:
        text.release_lines(ref_of(lines))
    text.wrap_into("supercalifragilistic", 20, 1.0, ref_of(lines))
    expect_eq(int<-lines.len(), 1, "the word survives")

# ── the debug overlay's pause contract ──
#
# `ticks_this_frame` is where pause lives: a paused frame runs no fixed ticks, and
# a step request runs exactly one.  Testing it here keeps the contract out of the
# game loop, where it was duplicated per game.
@[test]
function test_debug_runs_ticks_when_playing() -> void:
    var state = debug.debug_init()
    expect_eq(debug.ticks_this_frame(ref_of(state), 3), 3, "playing passes the count through")

@[test]
function test_debug_pause_runs_no_ticks() -> void:
    var state = debug.debug_init()
    state.paused = true
    expect_eq(debug.ticks_this_frame(ref_of(state), 3), 0, "paused runs nothing")

@[test]
function test_debug_step_runs_exactly_one_tick() -> void:
    var state = debug.debug_init()
    state.paused = true
    state.step_requested = true
    expect_eq(debug.ticks_this_frame(ref_of(state), 3), 1, "one step")
    # The request is consumed, so the next frame is paused again.
    expect_eq(debug.ticks_this_frame(ref_of(state), 3), 0, "request consumed")

@[test]
function test_debug_time_scale_zero_when_paused() -> void:
    var state = debug.debug_init()
    expect(debug.time_scale(ref_of(state)) == 1.0, "normal speed")
    state.paused = true
    expect(debug.time_scale(ref_of(state)) == 0.0, "paused stops time")

@[test]
function test_debug_set_lines_records_the_count() -> void:
    var state = debug.debug_init()
    var lines = array[str, 2]("alpha", "beta")
    debug.debug_set_lines(ref_of(state), lines.as_span())
    expect_eq(int<-state.line_count, 2)
    expect(state.lines[0].equal("alpha"), "first line")
    expect(state.lines[1].equal("beta"), "second line")

# ── the same layout at two screen sizes ──
#
# An anchored layout that is only checked at one resolution is not checked: the
# bugs are the edges (a right-anchored box at a narrow width, a centred panel at
# an odd width), and they only appear when the screen changes.  Each case below
# asserts the invariant that must hold at *any* size.
@[test]
function test_anchor_margins_hold_at_two_sizes() -> void:
    let sizes = array[float, 4](800.0, 600.0, 1280.0, 720.0)
    var i = 0
    while i < 2:
        let w = sizes[i * 2]
        let h = sizes[i * 2 + 1]
        let box = ui.anchor(ui.Edge.top_right, w, h, 16.0, 12.0, 200.0, 30.0)
        # The right edge keeps its margin and the box keeps its width, at both
        # sizes -- the width must not grow with the screen.
        expect_eq(box.x + box.width, w - 16.0)
        expect_eq(box.width, 200.0)
        expect_eq(box.y, 12.0)
        i += 1

@[test]
function test_centered_stays_centered_at_two_sizes() -> void:
    let sizes = array[float, 4](800.0, 600.0, 1024.0, 768.0)
    var i = 0
    while i < 2:
        let w = sizes[i * 2]
        let h = sizes[i * 2 + 1]
        let box = ui.centered(w, h, 300.0, 200.0)
        # Centred means the gaps are equal, to within float error.
        let left_gap = box.x
        let right_gap = w - (box.x + box.width)
        expect(left_gap - right_gap < 0.001 and right_gap - left_gap < 0.001, "horizontally centred")
        let top_gap = box.y
        let bottom_gap = h - (box.y + box.height)
        expect(top_gap - bottom_gap < 0.001 and bottom_gap - top_gap < 0.001, "vertically centred")
        i += 1

@[test]
function test_column_stacks_downward_at_two_sizes() -> void:
    # A column is the HUD's shape: rows that must not overlap and must keep
    # their spacing whatever the screen.
    let heights = array[float, 2](240.0, 1080.0)
    var i = 0
    while i < 2:
        var cursor = ui.anchor(ui.Edge.top_left, 800.0, heights[i], 10.0, 10.0, 180.0, 24.0)
        let first = cursor
        let second = ui.below(cursor, 4.0, 24.0)
        expect_eq(second.y, first.y + first.height + 4.0)
        expect_eq(second.x, first.x)
        expect_eq(second.width, first.width)
        i += 1

# ── the convenience wrappers ──
#
# `wrap_into` fills a caller-owned buffer; `wrap` returns one.  The parse of a
# `#rrggbb` markup run is pure and is what these pin -- the draw call itself
# needs a window.

@[test]
function test_wrap_returns_owned_lines_the_caller_releases() -> void:
    var lines = text.wrap("one two three four", 16, 1.0)
    defer:
        text.release_lines(ref_of(lines))
    # A width of 1 px forces one word per line (a word wider than the box gets its
    # own line rather than being dropped).
    expect(lines.len() > 0, "text produced lines")

@[test]
function test_wrap_of_empty_text_is_empty() -> void:
    var lines = text.wrap("", 16, 100.0)
    defer:
        text.release_lines(ref_of(lines))
    expect_eq(int<-lines.len(), 0)

@[test]
function test_parse_hex_color_reads_six_digits() -> void:
    let c = text.parse_hex_color("ff8000")
    match c:
        Option.some as parsed:
            expect_eq(int<-parsed.value.r, 255)
            expect_eq(int<-parsed.value.g, 128)
            expect_eq(int<-parsed.value.b, 0)
            expect_eq(int<-parsed.value.a, 255, "alpha defaults opaque")
        Option.none:
            expect(false, "six hex digits must parse")

@[test]
function test_parse_hex_color_accepts_both_cases() -> void:
    let lower = text.parse_hex_color("abcdef")
    let upper = text.parse_hex_color("ABCDEF")
    match lower:
        Option.some as a:
            match upper:
                Option.some as b:
                    expect_eq(int<-a.value.r, int<-b.value.r, "case-insensitive")
                    expect_eq(int<-a.value.b, int<-b.value.b)
                Option.none:
                    expect(false, "uppercase must parse")
        Option.none:
            expect(false, "lowercase must parse")

@[test]
function test_parse_hex_color_rejects_bad_input() -> void:
    # Wrong length and non-hex characters are both "not a colour", which the
    # markup path then draws literally.
    match text.parse_hex_color("12345"):
        Option.some:
            expect(false, "five digits is not a colour")
        Option.none:
            pass
    match text.parse_hex_color("gggggg"):
        Option.some:
            expect(false, "non-hex is not a colour")
        Option.none:
            pass
    match text.parse_hex_color(""):
        Option.some:
            expect(false, "empty is not a colour")
        Option.none:
            pass
