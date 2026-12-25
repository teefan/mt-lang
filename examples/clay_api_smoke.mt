## Headless Clay layout smoke test.
##
## Lays out frames with std.clay and checks the command list without any
## renderer: the box model at two viewport sizes, command order, ids and
## fills, hover and pointer edges across frames, a scrolling clip container,
## and the frame-error path.  The clay_smoke gate builds and runs this in CI;
## test/mt/clay_test.mt covers the rest of the surface.

import std.clay as ui
import std.stdio as stdio

var g_failures: int = 0


## Headless stand-in for a renderer's measure: one byte is half the font size
## wide plus the letter spacing, and a line is one font size tall.
function measure(
    user: ptr[void],
    bytes: const_ptr[ubyte],
    length: int,
    font_id: ushort,
    font_size: ushort,
    letter_spacing: ushort,
    out_size: ptr[ui.Size],
) -> void:
    unsafe:
        read(out_size).width = float<-length * (float<-font_size * 0.5 + float<-letter_spacing)
        read(out_size).height = float<-font_size


function fail(message: str) -> void:
    g_failures += 1
    stdio.print_format("clay smoke: FAIL %s\n", message)


function near(actual: float, expected: float) -> bool:
    let delta = actual - expected
    return delta < 0.001 and delta > -0.001


## The frame under test: a root with padding 10 and gap 8 around a fixed-width
## child and a growing child, both growing vertically.
function build(ctx: ui.Context, width: float) -> ui.Status:
    var frame = ui.input(width, 180.0)
    frame.dt = 0.016
    let begun = ui.begin_frame(ctx, frame)
    if begun != ui.Status.MT_CLAY_OK:
        return begun
    var outer = ui.root_style()
    outer.padding = ui.padding(10)
    outer.gap = 8
    outer.background = ui.rgba(51.0, 102.0, 153.0)
    ui.open(ctx, ui.id("root"), outer)
    var child = ui.style()
    child.height = ui.grow()
    child.background = ui.rgba(255.0, 0.0, 0.0)
    child.width = ui.fixed(80.0)
    ui.open(ctx, ui.id("fixed"), child)
    ui.close(ctx)
    child.width = ui.grow()
    child.background = ui.rgba(0.0, 255.0, 0.0)
    ui.open(ctx, ui.id("grows"), child)
    ui.close(ctx)
    ui.close(ctx)
    return ui.end_frame(ctx)


function expect_rect(ctx: ui.Context, index: int, label: str, x: float, y: float, width: float, height: float) -> void:
    match ui.command_at(ctx, index):
        Option.some as command:
            let box = command.value.bounds
            if not (near(box.x, x) and near(box.y, y) and near(box.width, width) and near(box.height, height)):
                fail(f"#{label}: expected (#{x}, #{y}, #{width}, #{height}), got (#{box.x}, #{box.y}, #{box.width}, #{box.height})")
        Option.none:
            fail(f"#{label}: no command #{index}")


function check_layout(ctx: ui.Context, width: float, second_width: float) -> void:
    let status = build(ctx, width)
    if status != ui.Status.MT_CLAY_OK:
        fail(f"layout at width #{width}: end_frame reported #{int<-status}: #{ui.error(ctx).text}")
        return
    let count = ui.command_count(ctx)
    if count != 3:
        fail(f"layout at width #{width}: expected 3 commands, got #{count}")
        return
    expect_rect(ctx, 0, f"root at #{width}", 0.0, 0.0, width, 180.0)
    expect_rect(ctx, 1, "fixed child", 10.0, 10.0, 80.0, 160.0)
    expect_rect(ctx, 2, "growing child", 98.0, 10.0, second_width, 160.0)
    var index: int = 0
    var seen_fixed: bool = false
    var seen_grows: bool = false
    while index < count:
        match ui.command_at(ctx, index):
            Option.some as command:
                if command.value.kind != ui.CommandKind.MT_CLAY_COMMAND_RECTANGLE:
                    fail(f"command #{index}: expected a rectangle")
                if index == 1:
                    seen_fixed = command.value.color.r == 255.0 and command.value.color.g == 0.0
                if index == 2:
                    seen_grows = command.value.color.r == 0.0 and command.value.color.g == 255.0
            Option.none:
                pass
        index += 1
    if not (seen_fixed and seen_grows):
        fail("the two children do not carry their own fills")
    match ui.command_at(ctx, 1):
        Option.some as first:
            match ui.command_at(ctx, 2):
                Option.some as second:
                    if first.value.id == second.value.id:
                        fail("the two children share an element id")
                Option.none:
                    pass
        Option.none:
            pass


## Pointer over the fixed child: held for three frames, then released.
function pointer_frame(ctx: ui.Context, x: float, down: bool) -> void:
    var frame = ui.input(320.0, 180.0)
    frame.dt = 0.016
    frame.pointer = ui.point(x, 50.0)
    frame.pointer_down = down
    if ui.begin_frame(ctx, frame) != ui.Status.MT_CLAY_OK:
        fail("begin_frame failed in the pointer sequence")
        return
    var outer = ui.root_style()
    ui.open(ctx, ui.id("fixed"), outer)
    g_hovered = ui.hovered(ctx)
    ui.close(ctx)
    if ui.end_frame(ctx) != ui.Status.MT_CLAY_OK:
        fail("end_frame failed in the pointer sequence")


var g_hovered: bool = false


function check_pointer(ctx: ui.Context) -> void:
    let inside = ui.id("fixed")
    let other = ui.id("elsewhere")
    var presses: int = 0
    var holds: int = 0
    var releases: int = 0
    var over_when_outside: bool = false
    var step: int = 0
    # 0: pointer outside, 1: inside and up, 2-4: inside and held, 5: inside and up.
    while step <= 5:
        let x = (if step == 0: 400.0 else: 50.0)
        let down = step >= 2 and step <= 4
        pointer_frame(ctx, x, down)
        let over = ui.pointer_over(ctx, inside)
        if step == 0:
            # Nothing has been laid out for this pointer yet on the first frame.
            over_when_outside = over
        if step >= 1 and not over:
            fail(f"pointer over the fixed child reads false at step #{step}")
        if ui.pointer_over(ctx, other):
            fail(f"pointer over an element that was never opened reads true at step #{step}")
        if step >= 2:
            let state = ui.pointer_state(ctx)
            if state == ui.Pointer.pressed_this_frame:
                presses += 1
            else if state == ui.Pointer.pressed:
                holds += 1
            else if state == ui.Pointer.released_this_frame:
                releases += 1
        step += 1
    if over_when_outside:
        fail("pointer outside the viewport reports a hover")
    if presses != 1:
        fail(f"holding for three frames produced #{presses} press edges, expected 1")
    if holds != 2:
        fail(f"holding for three frames produced #{holds} held frames, expected 2")
    if releases != 1:
        fail(f"releasing produced #{releases} release edges, expected 1")
    if not g_hovered:
        fail("hovered() read false while the pointer was over the open element")


## A vertical clip container 60 px tall around ten 20 px rows.
function build_list(ctx: ui.Context, wheel_y: float) -> ui.Status:
    var frame = ui.input(320.0, 180.0)
    frame.dt = 0.016
    frame.pointer = ui.point(40.0, 40.0)
    frame.wheel = ui.point(0.0, wheel_y)
    let begun = ui.begin_frame(ctx, frame)
    if begun != ui.Status.MT_CLAY_OK:
        return begun
    var outer = ui.root_style()
    ui.open(ctx, ui.id("screen"), outer)
    var list = ui.column()
    list.width = ui.fixed(100.0)
    list.height = ui.fixed(60.0)
    list.clip_vertical = true
    list.background = ui.rgba(90.0, 90.0, 90.0)
    ui.open(ctx, ui.id("list"), list)
    var row: int = 0
    while row < 10:
        var item = ui.style()
        item.height = ui.fixed(20.0)
        item.background = ui.rgba(200.0, 200.0, 200.0)
        ui.open(ctx, ui.indexed("item", uint<-row), item)
        ui.close(ctx)
        row += 1
    ui.close(ctx)
    ui.close(ctx)
    return ui.end_frame(ctx)


function check_scroll(ctx: ui.Context) -> void:
    if build_list(ctx, 0.0) != ui.Status.MT_CLAY_OK:
        fail(f"list layout failed: #{ui.error(ctx).text}")
        return
    match ui.scroll(ctx, ui.id("list")):
        Option.some as data:
            if not (data.value.content.height > data.value.container.height and data.value.vertical):
                fail("the list does not report a taller content box on a vertical axis")
            if data.value.position.y != 0.0:
                fail("the list starts scrolled")
        Option.none:
            fail("scroll state of the list is missing")
    match ui.bounds(ctx, ui.indexed("item", 0)):
        Option.some as first:
            if not near(first.value.y, 0.0):
                fail("the first row does not start at the top")
        Option.none:
            fail("indexed id item[0] has no bounds")
    match ui.bounds(ctx, ui.indexed("item", 3)):
        Option.some as fourth:
            if not near(fourth.value.y, 60.0):
                fail("indexed ids do not address separate rows")
        Option.none:
            fail("indexed id item[3] has no bounds")
    # One wheel notch down over the list moves the content up 10 px.
    if build_list(ctx, -1.0) != ui.Status.MT_CLAY_OK:
        fail(f"scrolled list layout failed: #{ui.error(ctx).text}")
        return
    match ui.scroll(ctx, ui.id("list")):
        Option.some as data:
            if not near(data.value.position.y, -10.0):
                fail(f"one wheel notch scrolled to #{data.value.position.y}, expected -10")
        Option.none:
            fail("scroll state disappeared after the wheel")
    match ui.bounds(ctx, ui.indexed("item", 0)):
        Option.some as first:
            if not near(first.value.y, -10.0):
                fail(f"the first row is at y #{first.value.y} after scrolling, expected -10")
        Option.none:
            fail("indexed id item[0] lost its bounds")
    # The list's children are bracketed by scissor commands.
    let count = ui.command_count(ctx)
    var start: int = -1
    var end: int = -1
    var index: int = 0
    while index < count:
        match ui.command_at(ctx, index):
            Option.some as command:
                if command.value.kind == ui.CommandKind.MT_CLAY_COMMAND_SCISSOR_START:
                    if start != -1:
                        fail("more than one scissor start")
                    start = index
                    if not command.value.clip_vertical or command.value.clip_horizontal:
                        fail("the scissor does not clip on the vertical axis alone")
                if command.value.kind == ui.CommandKind.MT_CLAY_COMMAND_SCISSOR_END:
                    end = index
            Option.none:
                pass
        index += 1
    if start == -1 or end == -1 or end < start:
        fail("the clip container's scissor commands are missing or out of order")


function check_errors(ctx: ui.Context) -> void:
    var frame = ui.input(320.0, 180.0)
    frame.dt = 0.016
    # end_frame with an element still open.
    ui.begin_frame(ctx, frame)
    ui.open(ctx, ui.id("outer"), ui.root_style())
    if ui.end_frame(ctx) != ui.Status.MT_CLAY_ERROR_UNCLOSED_END:
        fail("end_frame accepted an unclosed element")
    if ui.command_count(ctx) != 0:
        fail("a discarded frame still exposes commands")
    # close without an open element.
    ui.begin_frame(ctx, frame)
    if ui.close(ctx) != ui.Status.MT_CLAY_ERROR_CLOSE_UNDERFLOW:
        fail("close without an open element was accepted")
    # begin_frame while a frame is being built.
    ui.begin_frame(ctx, frame)
    if ui.begin_frame(ctx, frame) != ui.Status.MT_CLAY_ERROR_NESTED_BEGIN:
        fail("a nested begin_frame was accepted")
    # text with no element open to hold it.
    ui.begin_frame(ctx, frame)
    if ui.text(ctx, "loose", ui.text_style()) != ui.Status.MT_CLAY_ERROR_TEXT_OUTSIDE_LAYOUT:
        fail("text outside a layout was accepted")
    # A style the renderer cannot draw is rejected before it reaches Clay.
    ui.begin_frame(ctx, frame)
    var rounded = ui.style()
    rounded.corner_radius = 6.0
    rounded.border = ui.border_sides(1, 2, 1, 2)
    if ui.open(ctx, ui.id("rounded"), rounded) != ui.Status.MT_CLAY_ERROR_HOST:
        fail("an uneven rounded border was accepted")
    if ui.error(ctx).text.len == 0:
        fail("a host rejection carries no diagnostic")
    if ui.end_frame(ctx) != ui.Status.MT_CLAY_ERROR_HOST:
        fail("end_frame did not report the frame's first error")
    # The same name twice in one frame is Clay's own diagnostic.
    ui.begin_frame(ctx, frame)
    ui.open(ctx, ui.id("twin"), ui.root_style())
    ui.close(ctx)
    ui.open(ctx, ui.id("twin"), ui.root_style())
    ui.close(ctx)
    if ui.end_frame(ctx) != ui.Status.MT_CLAY_ERROR_CLAY:
        fail("a duplicate id did not fail the frame")
    let duplicate = ui.error(ctx)
    if duplicate.clay_kind != ui.ErrorKind.MT_CLAY_CLAY_ERROR_DUPLICATE_ID or duplicate.text.len == 0:
        fail("a duplicate id did not report its Clay error kind and text")
    # A NUL inside text is rejected instead of being drawn short.
    ui.begin_frame(ctx, frame)
    ui.open(ctx, ui.id("outer"), ui.root_style())
    if ui.text(ctx, "a\0b", ui.text_style()) != ui.Status.MT_CLAY_ERROR_TEXT_HAS_NUL:
        fail("text with an embedded NUL was accepted")
    # The next frame starts clean.
    if build(ctx, 320.0) != ui.Status.MT_CLAY_OK:
        fail(f"the frame after a failure did not recover: #{ui.error(ctx).text}")


function main() -> int:
    match ui.create(ui.config(320.0, 180.0)):
        Result.failure as failed:
            stdio.print_format("clay smoke: FAIL create reported %d\n", int<-failed.error)
            return 1
        Result.success as made:
            let ctx = made.value
            defer: ui.destroy(ctx)
            if ui.set_measure(ctx, measure, null) != ui.Status.MT_CLAY_OK:
                fail("set_measure failed")
            check_layout(ctx, 320.0, 212.0)
            check_layout(ctx, 400.0, 292.0)
            check_pointer(ctx)
            check_scroll(ctx)
            check_errors(ctx)
    if g_failures == 0:
        stdio.print_line("clay smoke: OK")
        return 0
    stdio.print_format("clay smoke: %d failure(s)\n", g_failures)
    return 1
