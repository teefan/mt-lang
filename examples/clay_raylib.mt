## std.clay with the raylib renderer: a HUD with Vietnamese text, a tinted
## image, a hover/click counter and nested scroll containers.
##
##     mtc build examples/clay_raylib.mt -o tmp/clay_raylib
##     tmp/clay_raylib                               # interactive, resizable
##     CLAY_FRAMES=90 CLAY_SCREENSHOT=tmp/clay.png tmp/clay_raylib
##
## With CLAY_FRAMES set the input is scripted, the window is 640x360, the
## frame's pixels are checked (text, a rounded border, clipping and its
## restoration, an image tint) and the program exits with 1 on any mismatch.
## Run it from the repository root: the fonts are loaded from
## examples/resources/clay (override with CLAY_RESOURCES).
##
## The caller owns the window and the frame loop: poll input, feed one
## std.clay.Input per frame, build, end, then draw between begin_drawing and
## end_drawing.

import std.clay as ui
import std.clay.raylib as clay_raylib
import std.encoding as encoding
import std.env as env
import std.mem.heap as heap
import std.parse as parse
import std.raylib as rl
import std.stdio as stdio

const WIDTH: int = 640
const HEIGHT: int = 360
const KEY_CHECKER: uint = 1

## Printable ASCII and Latin-1 (191), 12 Vietnamese base letters outside Latin-1, 90 precomposed
## syllable letters, 21 dashes, quotes and ellipsis, and the đồng sign: the codepoints
## std.clay.sdl3's `latin_ranges` bakes.
const CODEPOINT_COUNT: int = 315
const LOREM: str = "Hà Nội, Đà Nẵng, Sài Gòn. Trời nắng đẹp, gió nhẹ thổi qua hàng cây. Đây là một đoạn văn đủ dài để xuống dòng trong khung hẹp."

var g_clicks: int = 0
var g_pointer: ui.Vec2 = ui.Vec2(x = -1.0, y = -1.0)
var g_down: bool = false
var g_wheel: float = 0.0
var g_failures: int = 0

var g_fonts: array[rl.Font, 2]
var g_images: array[clay_raylib.Image, 1]


function fail(message: str) -> void:
    g_failures += 1
    stdio.print_format(f"clay raylib: FAIL #{message}")


## Printable ASCII, Latin-1 and every codepoint a precomposed Vietnamese
## word uses (the control codepoints U+007F..U+009F have no glyphs).
function load_codepoints() -> ptr[int]:
    let memory = heap.must_alloc_bytes_aligned(ptr_uint<-(4 * CODEPOINT_COUNT), 4)
    let codepoints = unsafe: ptr[int]<-memory
    var count: int = 0
    var codepoint: int = 32
    while codepoint <= 255:
        if codepoint <= 126 or codepoint >= 160:
            unsafe: read(codepoints + ptr_uint<-count) = codepoint
            count += 1
        codepoint += 1
    var extra = array[int, 12](
        0x0102, 0x0103, 0x0110, 0x0111, 0x0128, 0x0129, 0x0168, 0x0169, 0x01A0, 0x01A1, 0x01AF, 0x01B0
    )
    var index: int = 0
    while index < 12:
        unsafe: read(codepoints + ptr_uint<-count) = extra[index]
        count += 1
        index += 1
    codepoint = 0x1EA0
    while codepoint <= 0x1EF9:
        unsafe: read(codepoints + ptr_uint<-count) = codepoint
        count += 1
        codepoint += 1
    codepoint = 0x2013
    while codepoint <= 0x2027:
        unsafe: read(codepoints + ptr_uint<-count) = codepoint
        count += 1
        codepoint += 1
    unsafe: read(codepoints + ptr_uint<-count) = 0x20AB
    count += 1
    if count != CODEPOINT_COUNT:
        fail(f"built #{count} codepoints, expected #{CODEPOINT_COUNT}")
    return codepoints


## The font must hold a glyph of its own for every codepoint, not raylib's
## '?' fallback.  Returns the number of missing ones.
function missing_glyphs(font: rl.Font) -> int:
    var missing: int = 0
    var text: str = "Tiếng Việt Đặng Sài Gòn ế ệ ặ ơ ư"
    var offset: ptr_uint = 0
    while offset < text.len:
        match encoding.decode_utf8_codepoint(text, offset):
            Option.some as decoded:
                let index = rl.get_glyph_index(font, int<-decoded.value)
                let glyph = unsafe: read(font.glyphs + ptr_uint<-index)
                if glyph.value != int<-decoded.value:
                    missing += 1
                offset += encoding.utf8_codepoint_length(text.byte_at(offset))
            Option.none:
                offset += 1
    return missing


## One frame of the HUD.  `hovered` reads the previous layout, as Clay does.
function build(ctx: ui.Context, width: float, height: float, dt: float) -> ui.Status:
    var frame = ui.input(width, height)
    frame.dt = dt
    frame.pointer = g_pointer
    frame.pointer_down = g_down
    frame.wheel = ui.point(0.0, g_wheel)
    frame.drag_scrolling = true
    let begun = ui.begin_frame(ctx, frame)
    if begun != ui.Status.MT_CLAY_OK:
        return begun

    var root = ui.root_style()
    root.background = ui.rgba(30.0, 30.0, 30.0)
    ui.open(ctx, ui.id("root"), root)

    var info = ui.column()
    info.width = ui.fixed(320.0)
    info.height = ui.grow()
    info.padding = ui.padding(16)
    info.gap = 12
    ui.open(ctx, ui.id("info"), info)
    var heading = ui.text_style()
    heading.font_id = 1
    heading.font_size = 32
    heading.color = ui.rgba(255.0, 220.0, 0.0)
    ui.text(ctx, "Tiếng Việt", heading)

    var card = ui.style()
    card.width = ui.fixed(200.0)
    card.padding = ui.padding(12)
    card.background = ui.rgba(60.0, 60.0, 80.0)
    card.border_color = ui.rgba(200.0, 40.0, 40.0)
    card.border = ui.border(4)
    card.corner_radius = 8.0
    ui.open(ctx, ui.id("card"), card)
    var body = ui.text_style()
    body.font_size = 20
    ui.text(ctx, LOREM, body)
    ui.close(ctx)

    var button = ui.style()
    button.padding = ui.padding_sides(16, 16, 8, 8)
    button.background = (if ui.pointer_over(
        ctx, ui.id("button")
    ): ui.rgba(225.0, 138.0, 50.0) else: ui.rgba(111.0, 173.0, 162.0))
    if ui.pointer_over(ctx, ui.id("button")) and ui.pointer_state(ctx) == ui.Pointer.pressed_this_frame:
        g_clicks += 1
    ui.open(ctx, ui.id("button"), button)
    ui.text(ctx, f"Bấm: #{g_clicks}", ui.text_style())
    ui.close(ctx)

    var pictures = ui.style()
    pictures.gap = 16
    ui.open(ctx, ui.id("pictures"), pictures)
    var picture = ui.style()
    picture.width = ui.fixed(64.0)
    picture.height = ui.fixed(64.0)
    picture.image_key = KEY_CHECKER
    picture.background = ui.tint(255.0, 0.0, 0.0)
    ui.open(ctx, ui.id("tinted"), picture)
    ui.close(ctx)
    picture.background = ui.transparent()
    ui.open(ctx, ui.id("plain"), picture)
    ui.close(ctx)
    ui.close(ctx)
    ui.close(ctx)

    var right = ui.column()
    right.width = ui.grow()
    right.height = ui.grow()
    right.padding = ui.padding(16)
    right.gap = 8
    ui.open(ctx, ui.id("right"), right)
    var outer = ui.column()
    outer.width = ui.grow()
    outer.height = ui.grow()
    outer.gap = 2
    outer.clip_vertical = true
    outer.background = ui.rgba(90.0, 90.0, 90.0)
    ui.open(ctx, ui.id("outer"), outer)
    var row: int = 0
    while row < 30:
        if row == 2:
            var inner = ui.column()
            inner.width = ui.grow()
            inner.height = ui.fixed(64.0)
            inner.clip_vertical = true
            inner.background = ui.rgba(40.0, 80.0, 120.0)
            ui.open(ctx, ui.id("inner"), inner)
            var line: int = 0
            var note = ui.text_style()
            note.color = ui.rgba(0.0, 0.0, 0.0)
            while line < 8:
                var strip = ui.style()
                strip.height = ui.fixed(16.0)
                let shade = 220.0 - float<-(line * 8)
                strip.background = ui.rgba(shade, shade, shade + 20.0)
                ui.open(ctx, ui.indexed("strip", uint<-line), strip)
                ui.text(ctx, f"dòng #{line} — Sài Gòn", note)
                ui.close(ctx)
                line += 1
            ui.close(ctx)
        var item = ui.style()
        item.width = ui.grow()
        item.height = ui.fixed(28.0)
        item.background = ui.rgba(160.0, 160.0, 160.0)
        ui.open(ctx, ui.indexed("row", uint<-row), item)
        var label = ui.text_style()
        label.color = ui.rgba(0.0, 0.0, 0.0)
        ui.text(ctx, f"hàng #{row}", label)
        ui.close(ctx)
        row += 1
    ui.close(ctx)
    var footer = ui.style()
    footer.width = ui.grow()
    footer.height = ui.fixed(32.0)
    footer.background = ui.rgba(80.0, 200.0, 120.0)
    ui.open(ctx, ui.id("footer"), footer)
    ui.close(ctx)
    ui.close(ctx)
    ui.close(ctx)
    return ui.end_frame(ctx)


## Scripted input for the finite run: hover and click the button, scroll the
## outer list, then scroll the inner list under the pointer.
function script_input(ctx: ui.Context, index: int) -> void:
    g_wheel = 0.0
    g_down = false
    g_pointer = ui.point(-1.0, -1.0)
    if index >= 6 and index <= 9:
        match ui.bounds(ctx, ui.id("button")):
            Option.some as box:
                g_pointer = ui.point(box.value.x + box.value.width / 2.0, box.value.y + box.value.height / 2.0)
                g_down = index == 7 or index == 8
            Option.none:
                fail("the button has no bounds to click")
    if index >= 12 and index <= 17:
        match ui.bounds(ctx, ui.id("outer")):
            Option.some as box:
                g_pointer = ui.point(box.value.x + box.value.width / 2.0, box.value.y + box.value.height - 4.0)
                g_wheel = -1.0
            Option.none:
                fail("the outer list has no bounds to scroll")
    if index >= 24 and index <= 29:
        match ui.bounds(ctx, ui.id("inner")):
            Option.some as box:
                g_pointer = ui.point(box.value.x + box.value.width / 2.0, box.value.y + box.value.height / 2.0)
                g_wheel = -1.0
            Option.none:
                fail("the inner list has no bounds to scroll")


function pixel(pixels: ptr[rl.Color], width: int, x: int, y: int) -> rl.Color:
    return unsafe: read(pixels + ptr_uint<-y * width + x)


function near_channel(actual: ubyte, expected: ubyte) -> bool:
    let delta = int<-actual - int<-expected
    return delta <= 4 and delta >= -4


function expect_pixel(pixels: ptr[rl.Color], width: int, label: str, x: int, y: int, expected: rl.Color) -> void:
    let actual = pixel(pixels, width, x, y)
    if not (near_channel(
        actual.r, expected.r
    ) and near_channel(actual.g, expected.g) and near_channel(actual.b, expected.b)):
        fail(f"#{label}: pixel (#{x}, #{y}) is (#{actual.r}, #{actual.g}, #{actual.b}), expected (#{expected.r}, #{expected.g}, #{expected.b})")


function center(box: ui.Rect) -> ui.Vec2:
    return ui.point(box.x + box.width / 2.0, box.y + box.height / 2.0)


## Samples the last frame's pixels against the last layout.
function check_pixels(ctx: ui.Context) -> void:
    let shot = rl.load_image_from_screen()
    defer: rl.unload_image(shot)
    let colors = rl.load_image_colors(shot)
    let width = shot.width
    if colors == null or width != WIDTH or shot.height != HEIGHT:
        fail(f"could not read a #{WIDTH}x#{HEIGHT} frame back (#{width}x#{shot.height})")
        return
    let pixels = unsafe: ptr[rl.Color]<-colors
    defer: rl.unload_image_colors(pixels)
    let screenshot = env.get("CLAY_SCREENSHOT")
    match screenshot:
        Option.some as path:
            rl.export_image(shot, path.value)
        Option.none:
            pass

    # The rounded border: a side bar, the fill just inside it, and the clear
    # corner outside the arc.
    match ui.bounds(ctx, ui.id("card")):
        Option.some as box:
            let x = int<-box.value.x
            let y = int<-box.value.y
            let mid = int<-(box.value.y + box.value.height / 2.0)
            expect_pixel(pixels, width, "card border", x + 1, mid, rl.Color(r = 200, g = 40, b = 40, a = 255))
            expect_pixel(pixels, width, "card fill", x + 8, mid, rl.Color(r = 60, g = 60, b = 80, a = 255))
            expect_pixel(pixels, width, "rounded corner", x, y, rl.Color(r = 30, g = 30, b = 30, a = 255))
        Option.none:
            fail("card has no bounds")
    # Yellow heading glyphs inside the heading's own box.
    match ui.bounds(ctx, ui.id("info")):
        Option.some as info_box:
            var lit: int = 0
            var py: int = int<-info_box.value.y
            while py < int<-info_box.value.y + 60:
                var px: int = int<-info_box.value.x
                while px < int<-info_box.value.x + 300:
                    let c = pixel(pixels, width, px, py)
                    if c.r > 200 and c.g > 160 and c.b < 60:
                        lit += 1
                    px += 1
                py += 1
            if lit < 150:
                fail(f"heading text drew only #{lit} yellow pixels in its box")
        Option.none:
            fail("info column has no bounds")
    # The tinted checker's first cell is white, so a red tint makes it red;
    # the untinted one stays white.
    match ui.bounds(ctx, ui.id("tinted")):
        Option.some as box:
            let x = int<-(box.value.x + 8.0)
            let y = int<-(box.value.y + 8.0)
            expect_pixel(pixels, width, "image tint", x, y, rl.Color(r = 255, g = 0, b = 0, a = 255))
        Option.none:
            fail("tinted image has no bounds")
    match ui.bounds(ctx, ui.id("plain")):
        Option.some as box:
            let x = int<-(box.value.x + 8.0)
            let y = int<-(box.value.y + 8.0)
            expect_pixel(pixels, width, "untinted image", x, y, rl.Color(r = 255, g = 255, b = 255, a = 255))
        Option.none:
            fail("untinted image has no bounds")
    # Rows scrolled out of the list are clipped: the padding above the list
    # keeps the root colour.  The footer is drawn after the list's scissor
    # ends, so it must be whole.
    match ui.bounds(ctx, ui.id("outer")):
        Option.some as box:
            let x = int<-(box.value.x + box.value.width / 2.0)
            expect_pixel(
                pixels,
                width,
                "clipped content above the list",
                x,
                int<-box.value.y - 8,
                rl.Color(r = 30, g = 30, b = 30, a = 255),
            )
        Option.none:
            fail("outer list has no bounds")
    # A row the list still shows is whole inside the clip.
    match ui.bounds(ctx, ui.indexed("row", 5)):
        Option.some as row:
            let middle = center(row.value)
            expect_pixel(
                pixels,
                width,
                "list content",
                int<-middle.x,
                int<-middle.y,
                rl.Color(r = 160, g = 160, b = 160, a = 255),
            )
        Option.none:
            fail("row 5 has no bounds")
    match ui.bounds(ctx, ui.id("footer")):
        Option.some as box:
            let middle = center(box.value)
            expect_pixel(
                pixels,
                width,
                "footer after the scissor ends",
                int<-middle.x,
                int<-middle.y,
                rl.Color(r = 80, g = 200, b = 120, a = 255),
            )
        Option.none:
            fail("footer has no bounds")


## What raylib's DrawTextEx advances for one line of `value`: per codepoint
## the glyph's advance (its rectangle's width when the font reports none),
## scaled to the font size, plus one spacing.  The layout is held to this.
function drawn_advance(font: rl.Font, value: str, font_size: float, spacing: float) -> float:
    let scale = font_size / float<-font.baseSize
    var total: float = 0.0
    var offset: ptr_uint = 0
    while offset < value.len:
        var codepoint: uint = 63
        var used: ptr_uint = 1
        match encoding.decode_utf8_codepoint(value, offset):
            Option.some as decoded:
                codepoint = decoded.value
                used = encoding.utf8_codepoint_length(value.byte_at(offset))
            Option.none:
                pass
        let index = rl.get_glyph_index(font, int<-codepoint)
        var step: float = 0.0
        if index >= 0 and index < font.glyphCount:
            let glyph = unsafe: read(font.glyphs + ptr_uint<-index)
            if glyph.advanceX != 0:
                step = float<-glyph.advanceX
            else:
                step = float<-unsafe: read(font.recs + ptr_uint<-index).width
        total += step * scale + spacing
        offset += used
    return total


## Lays out one line alone and returns the width Clay gives it.  An empty line
## declares nothing and measures 0.
function laid_out_width(ctx: ui.Context, value: str, spacing: int) -> float:
    var frame = ui.input(float<-WIDTH, float<-HEIGHT)
    frame.dt = 0.016
    if ui.begin_frame(ctx, frame) != ui.Status.MT_CLAY_OK:
        return -1.0
    ui.open(ctx, ui.id("advance_root"), ui.root_style())
    ui.open(ctx, ui.id("probe"), ui.style())
    var style = ui.text_style()
    style.font_size = 24
    style.letter_spacing = spacing
    style.wrap = ui.Wrap.none
    ui.text(ctx, value, style)
    ui.close(ctx)
    ui.close(ctx)
    if ui.end_frame(ctx) != ui.Status.MT_CLAY_OK:
        return -1.0
    match ui.bounds(ctx, ui.id("probe")):
        Option.some as box:
            return box.value.width
        Option.none:
            return -1.0


## The width Clay gives a line must equal what raylib draws: one glyph, a
## word, a multiword line, with letter spacing 0, 1 and 2, and Vietnamese
## text.  raylib's own MeasureTextEx is compared too, and any drift from it
## is printed as a note.
function check_advances(ctx: ui.Context, font: rl.Font) -> void:
    if laid_out_width(ctx, "", 2) != 0.0:
        fail("an empty line does not measure 0")
    var case_index: int = 0
    while case_index < 5:
        var value: str = "M"
        var spacing: int = 0
        if case_index == 1:
            value = "Tiếng"
        if case_index == 2:
            value = "Hello"
            spacing = 2
        if case_index == 3:
            value = "Sài Gòn"
            spacing = 2
        if case_index == 4:
            value = "Một hai ba"
            spacing = 1
        let width = laid_out_width(ctx, value, spacing)
        # Clay subtracts the one trailing spacing the measure reports.
        let expected = drawn_advance(font, value, 24.0, float<-spacing) - float<-spacing
        let delta = width - expected
        if delta > 0.01 or delta < -0.01:
            fail(f"'#{value}' (spacing #{spacing}) laid out #{width} px, drawn #{expected} px")
        let measured = rl.measure_text_ex(font, value, 24.0, float<-spacing).x
        let drift = measured - expected
        if drift > 0.5 or drift < -0.5:
            stdio.print_format(f"clay raylib: note '#{value}' (spacing #{spacing}) laid out #{expected} px; raylib MeasureTextEx says #{measured} px (+#{drift})\n")
        case_index += 1


## A frame that refers to things the resources do not have: the renderer must
## report both and still draw the rest.
function check_diagnostics() -> void:
    var probe = clay_raylib.renderer()
    defer: probe.release()
    let stale = ui.Command(
        index = 7,
        kind = ui.CommandKind.MT_CLAY_COMMAND_OVERLAY_START,
        raw_kind = 7,
        id = 0,
        z_index = 1,
        user_data = 0,
        generation = 0,
        bounds = ui.rect(0.0, 0.0, 1.0, 1.0),
        color = ui.transparent(),
        border = ui.border(0),
        corner_radius = 0.0,
        image_key = 0,
        text_length = 0,
        font_id = 0,
        font_size = 0,
        letter_spacing = 0,
        line_height = 0,
        clip_horizontal = false,
        clip_vertical = false,
    )
    probe.describe_unsupported(stale)
    let message = probe.diagnostics()
    if (
        not message.contains_substring("command 7")
        or not message.contains_substring("overlay")
        or not message.contains_substring("Clay command 7")
    ):
        fail(f"an unsupported command is not named with its kind and index: '#{message}'")


function run(
    ctx: ui.Context,
    renderer: ref[clay_raylib.Renderer],
    resources: clay_raylib.Resources,
    frames: int,
) -> int:
    var index: int = 0
    var last: ui.Status = ui.Status.MT_CLAY_OK
    let finite = frames > 0
    while not finite or index < frames:
        if finite:
            script_input(ctx, index)
        else:
            let mouse = rl.get_mouse_position()
            g_pointer = ui.point(mouse.x, mouse.y)
            g_down = rl.is_mouse_button_down(rl.MouseButton.MOUSE_BUTTON_LEFT)
            let wheel = rl.get_mouse_wheel_move_v()
            g_wheel = wheel.y
        let width = float<-rl.get_screen_width()
        let height = float<-rl.get_screen_height()
        last = build(ctx, width, height, rl.get_frame_time())
        if last != ui.Status.MT_CLAY_OK:
            fail(f"frame #{index} failed (#{int<-last}): #{ui.error(ctx).text}")
            break
        rl.begin_drawing()
        let problems = renderer.draw(ctx, resources)
        rl.end_drawing()
        if problems != 0:
            fail(f"frame #{index}: #{renderer.diagnostics()}")
            break
        index += 1
        if not finite and rl.window_should_close():
            break
    if finite and g_failures == 0:
        check_pixels(ctx)
        if g_clicks != 1:
            fail(f"one held click counted #{g_clicks} presses, expected 1")
        match ui.scroll(ctx, ui.id("inner")):
            Option.some as data:
                if data.value.position.y >= 0.0:
                    fail(f"the inner list did not scroll under the pointer (#{data.value.position.y})")
            Option.none:
                fail("the inner list has no scroll state")
        match ui.scroll(ctx, ui.id("outer")):
            Option.some as data:
                if data.value.position.y >= 0.0:
                    fail(f"the outer list did not scroll (#{data.value.position.y})")
            Option.none:
                fail("the outer list has no scroll state")
        check_diagnostics()
        check_advances(ctx, g_fonts[0])
    if g_failures == 0:
        stdio.print_format(f"clay raylib: OK (#{index} frames, #{g_clicks} click)\n")
        return 0
    stdio.print_format(f"clay raylib: #{g_failures} failure(s)\n")
    return 1


function main() -> int:
    var resources_dir: str = "examples/resources/clay"
    match env.get("CLAY_RESOURCES"):
        Option.some as dir:
            resources_dir = dir.value
        Option.none:
            pass
    var frames: int = 0
    match env.get("CLAY_FRAMES"):
        Option.some as count:
            frames = parse.parse_int(count.value, 10)
        Option.none:
            pass
    rl.set_config_flags(rl.ConfigFlags.FLAG_WINDOW_RESIZABLE)
    rl.init_window(WIDTH, HEIGHT, "std.clay + raylib")
    defer: rl.close_window()
    rl.set_target_fps(60)
    let codepoints = load_codepoints()
    defer: heap.release_bytes(unsafe: ptr[void]<-codepoints)
    let regular = rl.load_font_ex(f"#{resources_dir}/NotoSans-Regular-vietnamese.ttf", 48, codepoints, CODEPOINT_COUNT)
    let bold = rl.load_font_ex(f"#{resources_dir}/NotoSans-Bold-vietnamese.ttf", 64, codepoints, CODEPOINT_COUNT)
    if regular.texture.id == 0 or bold.texture.id == 0:
        stdio.print_format(f"clay raylib: FAIL could not load fonts from #{resources_dir}\n")
        return 1
    let missing = missing_glyphs(regular) + missing_glyphs(bold)
    if missing != 0:
        stdio.print_format(f"clay raylib: FAIL #{missing} Vietnamese codepoints fell back to '?'\n")
        return 1
    g_fonts[0] = regular
    g_fonts[1] = bold
    var checker = rl.gen_image_checked(64, 64, 8, 8, rl.WHITE, rl.BLACK)
    let texture = rl.load_texture_from_image(checker)
    rl.unload_image(checker)
    rl.set_texture_filter(texture, rl.TextureFilter.TEXTURE_FILTER_POINT)
    g_images[0] = clay_raylib.Image(key = KEY_CHECKER, texture = texture)
    var resources = clay_raylib.Resources(fonts = g_fonts.as_span(), images = g_images.as_span())
    defer:
        rl.unload_texture(texture)
        rl.unload_font(regular)
        rl.unload_font(bold)
    var renderer = clay_raylib.renderer()
    defer: renderer.release()
    match ui.create(ui.config(float<-WIDTH, float<-HEIGHT)):
        Result.failure as failed:
            stdio.print_format(f"clay raylib: FAIL create reported #{int<-failed.error}\n")
            return 1
        Result.success as made:
            let ctx = made.value
            defer: ui.destroy(ctx)
            let installed = clay_raylib.set_fonts(ctx, ref_of(resources))
            if installed != ui.Status.MT_CLAY_OK:
                stdio.print_format(f"clay raylib: FAIL set_fonts reported #{int<-installed}\n")
                return 1
            return run(ctx, ref_of(renderer), resources, frames)
    return 1
