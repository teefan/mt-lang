## std.clay with the SDL3 renderer: a HUD with Vietnamese text, a tinted
## image, a hover/click counter and nested scroll containers.
##
##     mtc build examples/clay_sdl3.mt -o tmp/clay_sdl3
##     tmp/clay_sdl3                                 # interactive, resizable
##     CLAY_FRAMES=90 CLAY_SCREENSHOT=tmp/clay.png tmp/clay_sdl3
##
## With CLAY_FRAMES set the input is scripted, the window is 640x360, the
## frame's pixels are checked (text, a rounded border, clipping and its
## restoration, an image tint) and the program exits with 1 on any mismatch.
## Run it from the repository root: the fonts are loaded from
## examples/resources/clay (override with CLAY_RESOURCES).
##
## The caller owns the window and the frame loop: poll input, feed one
## std.clay.Input per frame, build, end, then draw between render_clear and
## render_present.  Each font is baked at the one pixel size it is drawn at.

import std.bytes as bytes
import std.clay as ui
import std.clay.sdl3 as clay_sdl3
import std.encoding as encoding
import std.env as env
import std.fs as fs
import std.parse as parse
import std.sdl3 as sdl
import std.stb_truetype as stbtt
import std.stdio as stdio
import std.string as string

const WIDTH: int = 640
const HEIGHT: int = 360
const KEY_CHECKER: uint = 1

## The left button's bit in SDL_GetMouseState's mask: SDL_BUTTON_MASK(SDL_BUTTON_LEFT).
const LEFT_BUTTON: uint = 1
const FONT_BODY: int = 0
const FONT_HEADING: int = 1
const FONT_CARD: int = 2
const LOREM: str = "Hà Nội, Đà Nẵng, Sài Gòn. Trời nắng đẹp, gió nhẹ thổi qua hàng cây. Đây là một đoạn văn đủ dài để xuống dòng trong khung hẹp."

var g_clicks: int = 0
var g_pointer: ui.Vec2 = ui.Vec2(x = -1.0, y = -1.0)
var g_down: bool = false
var g_wheel: float = 0.0
var g_failures: int = 0

var g_target: sdl.Renderer = zero[sdl.Renderer]
var g_frame: ptr[sdl.Surface] = zero[ptr[sdl.Surface]]
var g_pixels: ptr[ubyte] = zero[ptr[ubyte]]
var g_pitch: int = 0

## The font files, kept loaded as an independent oracle for advances.
var g_regular: bytes.Bytes
var g_bold: bytes.Bytes
var g_regular_info: stbtt.fontinfo
var g_bold_info: stbtt.fontinfo


function fail(message: str) -> void:
    g_failures += 1
    stdio.print_format(f"clay sdl3: FAIL #{message}\n")


function load_oracle(data: ref[bytes.Bytes], info: ptr[stbtt.fontinfo], path: str) -> bool:
    match fs.read_bytes(path):
        Result.failure:
            return false
        Result.success as payload:
            read(data) = payload.value
            return stbtt.init_font(info, data.as_span().data, 0) != 0
    return false


## The font must hold a glyph of its own for every codepoint; a missing one
## would bake as the font's empty box.  Returns the number of missing ones.
function missing_glyphs(info: ptr[stbtt.fontinfo]) -> int:
    var missing: int = 0
    var text: str = "Tiếng Việt Đặng Sài Gòn ế ệ ặ ơ ư"
    var offset: ptr_uint = 0
    while offset < text.len:
        match encoding.decode_utf8_codepoint(text, offset):
            Option.some as decoded:
                if stbtt.find_glyph_index(info, int<-decoded.value) == 0:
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
    heading.font_id = ushort<-FONT_HEADING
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
    body.font_id = ushort<-FONT_CARD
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


## An 8-pixel checkerboard, white in its first cell.
function create_checker() -> ptr[sdl.Texture]:
    let surface = sdl.create_surface(64, 64, sdl.PixelFormat.SDL_PIXELFORMAT_ABGR8888) else:
        return zero[ptr[sdl.Texture]]
    var y: int = 0
    while y < 64:
        var x: int = 0
        while x < 64:
            # Packed ABGR8888 pixels are R, G, B, A bytes in memory.
            var packed: uint = 0xFF000000
            if (x / 8 + y / 8) % 2 == 0:
                packed = 0xFFFFFFFF
            var cell = sdl.Rect(x = x, y = y, w = 1, h = 1)
            sdl.fill_surface_rect(surface, const_ptr_of(cell), packed)
            x += 1
        y += 1
    let texture = sdl.create_texture_from_surface(g_target, surface) else:
        sdl.destroy_surface(surface)
        return zero[ptr[sdl.Texture]]
    sdl.destroy_surface(surface)
    sdl.set_texture_scale_mode(texture, sdl.ScaleMode.SDL_SCALEMODE_NEAREST)
    return texture


## Reads the rendered frame back as RGBA bytes.  SDL3 reads the main target
## after rendering and before the present.
function capture() -> void:
    let shot = sdl.render_read_pixels(g_target, null) else:
        fail(f"could not read the frame back: #{sdl.get_error()}")
        return
    let converted = sdl.convert_surface(shot, sdl.PixelFormat.SDL_PIXELFORMAT_ABGR8888) else:
        fail(f"could not convert the frame to RGBA bytes: #{sdl.get_error()}")
        sdl.destroy_surface(shot)
        return
    sdl.destroy_surface(shot)
    g_frame = converted
    g_pitch = unsafe: read(g_frame).pitch
    g_pixels = unsafe: ptr[ubyte]<-read(g_frame).pixels
    match env.get("CLAY_SCREENSHOT"):
        Option.some as path:
            if not sdl.save_png(g_frame, path.value):
                fail(f"could not save the screenshot: #{sdl.get_error()}")
        Option.none:
            pass


## One channel (0 R, 1 G, 2 B) of a pixel of the captured frame.
function channel_at(x: int, y: int, channel: int) -> ubyte:
    return unsafe: read(g_pixels + ptr_uint<-(y * g_pitch + x * 4 + channel))


function expect_pixel(label: str, x: int, y: int, r: int, g: int, b: int) -> void:
    var near = true
    var channel: int = 0
    while channel < 3:
        let expected = (if channel == 0: r else: (if channel == 1: g else: b))
        let delta = int<-channel_at(x, y, channel) - expected
        if delta > 4 or delta < -4:
            near = false
        channel += 1
    if not near:
        fail(f"#{label}: pixel (#{x}, #{y}) is (#{channel_at(x, y, 0)}, #{channel_at(x, y, 1)}, #{channel_at(x, y, 2)}), expected (#{r}, #{g}, #{b})")


function center(box: ui.Rect) -> ui.Vec2:
    return ui.point(box.x + box.width / 2.0, box.y + box.height / 2.0)


## Samples the last frame's pixels against the last layout.
function check_pixels(ctx: ui.Context) -> void:
    if g_frame == zero[ptr[sdl.Surface]]:
        return
    let shot_width = unsafe: read(g_frame).w
    let shot_height = unsafe: read(g_frame).h
    if shot_width != WIDTH or shot_height != HEIGHT:
        fail(f"could not read a #{WIDTH}x#{HEIGHT} frame back (#{shot_width}x#{shot_height})")
        return

    # The rounded border: a side bar, the fill just inside it, and the clear
    # corner outside the arc.
    match ui.bounds(ctx, ui.id("card")):
        Option.some as box:
            let x = int<-box.value.x
            let y = int<-box.value.y
            let mid = int<-(box.value.y + box.value.height / 2.0)
            expect_pixel("card border", x + 1, mid, 200, 40, 40)
            expect_pixel("card fill", x + 8, mid, 60, 60, 80)
            expect_pixel("rounded corner", x, y, 30, 30, 30)
        Option.none:
            fail("card has no bounds")
    # Yellow heading glyphs inside the heading's own box.  The tone marks make
    # "Tiếng Việt" heavier than the same letters without them.
    match ui.bounds(ctx, ui.id("info")):
        Option.some as info_box:
            var lit: int = 0
            var py: int = int<-info_box.value.y
            while py < int<-info_box.value.y + 44:
                var px: int = int<-info_box.value.x
                while px < int<-info_box.value.x + 300:
                    if channel_at(px, py, 0) > 200 and channel_at(px, py, 1) > 160 and channel_at(px, py, 2) < 60:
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
            expect_pixel("image tint", x, y, 255, 0, 0)
        Option.none:
            fail("tinted image has no bounds")
    match ui.bounds(ctx, ui.id("plain")):
        Option.some as box:
            let x = int<-(box.value.x + 8.0)
            let y = int<-(box.value.y + 8.0)
            expect_pixel("untinted image", x, y, 255, 255, 255)
        Option.none:
            fail("untinted image has no bounds")
    # Rows scrolled out of the list are clipped: the padding above the list
    # keeps the root colour.  The footer is drawn after the list's scissor
    # ends, so it must be whole.
    match ui.bounds(ctx, ui.id("outer")):
        Option.some as box:
            let x = int<-(box.value.x + box.value.width / 2.0)
            expect_pixel("clipped content above the list", x, int<-box.value.y - 8, 30, 30, 30)
        Option.none:
            fail("outer list has no bounds")
    # A row the list still shows is whole inside the clip.
    match ui.bounds(ctx, ui.indexed("row", 5)):
        Option.some as row:
            let middle = center(row.value)
            expect_pixel("list content", int<-middle.x, int<-middle.y, 160, 160, 160)
        Option.none:
            fail("row 5 has no bounds")
    match ui.bounds(ctx, ui.id("footer")):
        Option.some as box:
            let middle = center(box.value)
            expect_pixel("footer after the scissor ends", int<-middle.x, int<-middle.y, 80, 200, 120)
        Option.none:
            fail("footer has no bounds")


## What the renderer draws for one line of `value`, from the font file's own
## advance table: per codepoint the advance scaled to the baked size and then
## to the font size, plus one spacing.  The layout is held to this.
function drawn_advance(info: ptr[stbtt.fontinfo], baked_size: int, value: str, font_size: int, spacing: float) -> float:
    let scale = float<-font_size / float<-baked_size
    let font_scale = stbtt.scale_for_pixel_height(info, float<-baked_size)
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
        var advance: int = 0
        var bearing: int = 0
        stbtt.get_codepoint_h_metrics(info, int<-codepoint, ptr_of(advance), ptr_of(bearing))
        total += float<-advance * font_scale * scale + spacing
        offset += used
    return total


## Lays out one line alone and returns the width Clay gives it.  An empty line
## declares nothing and measures 0.
function laid_out_width(ctx: ui.Context, value: str, font_id: int, font_size: int, spacing: int) -> float:
    var frame = ui.input(float<-WIDTH, float<-HEIGHT)
    frame.dt = 0.016
    if ui.begin_frame(ctx, frame) != ui.Status.MT_CLAY_OK:
        return -1.0
    ui.open(ctx, ui.id("advance_root"), ui.root_style())
    ui.open(ctx, ui.id("probe"), ui.style())
    var style = ui.text_style()
    style.font_id = ushort<-font_id
    style.font_size = ushort<-font_size
    style.letter_spacing = ushort<-spacing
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


## The width Clay gives a line must equal what the atlas advances: one glyph,
## a word, a multiword line, with letter spacing 0, 1 and 2, Vietnamese text,
## and fonts baked at the drawn size or below it.
function check_advances(ctx: ui.Context) -> void:
    if laid_out_width(ctx, "", FONT_BODY, 16, 2) != 0.0:
        fail("an empty line does not measure 0")
    var case_index: int = 0
    while case_index < 5:
        var value: str = "M"
        var spacing: int = 0
        var font_id: int = FONT_BODY
        var font_size: int = 16
        var info = ptr_of(g_regular_info)
        var baked: int = 16
        if case_index == 1:
            value = "Tiếng"
            font_id = FONT_CARD
            font_size = 20
            baked = 20
        if case_index == 2:
            value = "Hello"
            spacing = 2
            font_size = 24
        if case_index == 3:
            value = "Sài Gòn"
            spacing = 2
            font_id = FONT_HEADING
            font_size = 32
            baked = 32
            info = ptr_of(g_bold_info)
        if case_index == 4:
            value = "Một hai ba"
            spacing = 1
            font_id = FONT_CARD
            font_size = 20
            baked = 20
        let width = laid_out_width(ctx, value, font_id, font_size, spacing)
        # Clay subtracts the one trailing spacing the measure reports.
        let expected = drawn_advance(info, baked, value, font_size, float<-spacing) - float<-spacing
        let delta = width - expected
        if delta > 0.01 or delta < -0.01:
            fail(f"'#{value}' (spacing #{spacing}) laid out #{width} px, drawn #{expected} px")
        case_index += 1


## A frame that refers to things the resources do not have: the renderer must
## report both and still draw the rest.
function check_diagnostics() -> void:
    var probe = clay_sdl3.renderer(g_target)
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


function bake(path: str, size: int) -> Option[clay_sdl3.Font]:
    var ranges = clay_sdl3.latin_ranges()
    match clay_sdl3.load_font(g_target, path, size, ranges.as_span()):
        Result.failure as failed:
            stdio.print_format(f"clay sdl3: FAIL could not bake #{path} at #{size} px (#{int<-failed.error}): #{sdl.get_error()}\n")
            return Option[clay_sdl3.Font].none
        Result.success as made:
            return Option[clay_sdl3.Font].some(value = made.value)


function run(
    ctx: ui.Context,
    renderer: ref[clay_sdl3.Renderer],
    resources: clay_sdl3.Resources,
    window: sdl.Window,
    frames: int,
) -> int:
    var index: int = 0
    var running: bool = true
    let finite = frames > 0
    while running and (not finite or index < frames):
        var polled: sdl.Event = zero[sdl.Event]
        while sdl.poll_event(polled):
            if polled.type == int<-sdl.EventType.SDL_EVENT_QUIT:
                running = false
            if polled.type == int<-sdl.EventType.SDL_EVENT_MOUSE_WHEEL and not finite:
                # SDL reports a scroll down as positive; Clay's wheel moves the
                # content up for a negative value.
                g_wheel -= polled.wheel.y
        if finite:
            script_input(ctx, index)
        else:
            var mouse_x: float = 0.0
            var mouse_y: float = 0.0
            let buttons = sdl.get_mouse_state(ptr_of(mouse_x), ptr_of(mouse_y))
            # The mouse is in window points; the layout is in output pixels.
            let density = sdl.get_window_pixel_density(window)
            g_pointer = ui.point(mouse_x * density, mouse_y * density)
            g_down = (buttons & LEFT_BUTTON) != 0
        var width: int = 0
        var height: int = 0
        sdl.get_render_output_size(g_target, width, height)
        let last = build(ctx, float<-width, float<-height, 0.016)
        g_wheel = 0.0
        if last != ui.Status.MT_CLAY_OK:
            fail(f"frame #{index} failed (#{int<-last}): #{ui.error(ctx).text}")
            break
        sdl.set_render_draw_color(g_target, 0, 0, 0, sdl.ALPHA_OPAQUE)
        sdl.render_clear(g_target)
        let problems = renderer.draw(ctx, resources)
        if finite and index == frames - 1 and g_failures == 0:
            capture()
        sdl.render_present(g_target)
        if problems != 0:
            fail(f"frame #{index}: #{renderer.diagnostics()}")
            break
        index += 1
        if not finite:
            sdl.delay(16)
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
        check_advances(ctx)
    if g_failures == 0:
        stdio.print_format(f"clay sdl3: OK (#{index} frames, #{g_clicks} click)\n")
        return 0
    stdio.print_format(f"clay sdl3: #{g_failures} failure(s)\n")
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
    var regular_path = string.String.from_str(f"#{resources_dir}/NotoSans-Regular-vietnamese.ttf")
    defer: regular_path.release()
    var bold_path = string.String.from_str(f"#{resources_dir}/NotoSans-Bold-vietnamese.ttf")
    defer: bold_path.release()
    if not load_oracle(ref_of(g_regular), ptr_of(g_regular_info), regular_path.as_str()):
        stdio.print_format(f"clay sdl3: FAIL could not read #{regular_path.as_str()}\n")
        return 1
    defer: g_regular.release()
    if not load_oracle(ref_of(g_bold), ptr_of(g_bold_info), bold_path.as_str()):
        stdio.print_format(f"clay sdl3: FAIL could not read #{bold_path.as_str()}\n")
        return 1
    defer: g_bold.release()
    let missing = missing_glyphs(ptr_of(g_regular_info)) + missing_glyphs(ptr_of(g_bold_info))
    if missing != 0:
        stdio.print_format(f"clay sdl3: FAIL #{missing} Vietnamese codepoints have no glyph in the fonts\n")
        return 1
    if not sdl.init(sdl.INIT_VIDEO):
        stdio.print_format(f"clay sdl3: FAIL SDL_Init: #{sdl.get_error()}\n")
        return 1
    defer: sdl.quit()
    var window: sdl.Window = zero[sdl.Window]
    var target: sdl.Renderer = zero[sdl.Renderer]
    if not sdl.create_window_and_renderer("std.clay + SDL3", WIDTH, HEIGHT, sdl.WINDOW_RESIZABLE, window, target):
        stdio.print_format(f"clay sdl3: FAIL SDL_CreateWindowAndRenderer: #{sdl.get_error()}\n")
        return 1
    g_target = target
    defer: sdl.destroy_renderer(target)
    defer: sdl.destroy_window(window)
    var fonts: array[clay_sdl3.Font, 3]
    let body_font = bake(regular_path.as_str(), 16) else:
        return 1
    let heading_font = bake(bold_path.as_str(), 32) else:
        return 1
    let card_font = bake(regular_path.as_str(), 20) else:
        return 1
    fonts[FONT_BODY] = body_font
    fonts[FONT_HEADING] = heading_font
    fonts[FONT_CARD] = card_font
    defer:
        var index: int = 0
        while index < 3:
            clay_sdl3.release_font(ref_of(fonts[index]))
            index += 1
    let checker = create_checker()
    if checker == zero[ptr[sdl.Texture]]:
        stdio.print_format(f"clay sdl3: FAIL could not build the checker texture: #{sdl.get_error()}\n")
        return 1
    var images: array[clay_sdl3.Image, 1]
    images[0] = clay_sdl3.Image(key = KEY_CHECKER, texture = checker)
    var resources = clay_sdl3.Resources(fonts = fonts.as_span(), images = images.as_span())
    var renderer = clay_sdl3.renderer(target)
    defer: renderer.release()
    match ui.create(ui.config(float<-WIDTH, float<-HEIGHT)):
        Result.failure as failed:
            stdio.print_format(f"clay sdl3: FAIL create reported #{int<-failed.error}\n")
            return 1
        Result.success as made:
            let ctx = made.value
            defer: ui.destroy(ctx)
            let installed = clay_sdl3.set_fonts(ctx, ref_of(resources))
            if installed != ui.Status.MT_CLAY_OK:
                stdio.print_format(f"clay sdl3: FAIL set_fonts reported #{int<-installed}\n")
                return 1
            let result = run(ctx, ref_of(renderer), resources, window, frames)
            if g_frame != zero[ptr[sdl.Surface]]:
                sdl.destroy_surface(g_frame)
            return result
    return 1
