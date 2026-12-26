## Clay's SDL3 simple demo (examples/SDL3-simple-demo at the vendored pin) in
## std.clay: a document browser -- a header with a hover dropdown, a sidebar
## of selectable documents, scrolling content -- that key Space swaps for an
## image that keeps its aspect ratio.
##
##     mtc build examples/sdl3/demo/clay_simple_demo.mt -o tmp/clay_demo
##     tmp/clay_demo          # interactive: hover File, click the sidebar, scroll, Space
##
## Run it from the repository root (CLAY_RESOURCES overrides the font
## directory).  CLAY_FRAMES=N drives the input from a script -- open the
## dropdown, select a document, scroll, swap the layout -- checking as it
## goes and exiting at frame N (37 covers everything; a shorter run stops
## mid-script); CLAY_SCREENSHOT=path saves the last frame.  The script flips
## the same flag the Space key does; SDL key events themselves are only
## exercised by running the program.
##
## Differences from the upstream C: text comes from std.clay.sdl3's
## stb_truetype atlases instead of SDL3_ttf (not vendored), with the Noto
## Sans subsets in examples/resources/clay baked at each of the three sizes
## drawn instead of Roboto at 24 px; the image is drawn in code instead of
## loaded from sample.png, whose licence the upstream repository does not
## state; hover reactions read the previous frame's layout, so a click
## registers one frame after the pointer arrives; and the anonymous header
## buttons and dropdown items carry indexed ids.

import std.clay as ui
import std.clay.sdl3 as clay_sdl3
import std.env as env
import std.parse as parse
import std.sdl3 as sdl
import std.stdio as stdio
import std.string as string

const WINDOW_WIDTH: int = 640
const WINDOW_HEIGHT: int = 480

## Each size the layout draws gets a font baked at that size.
const FONT_16: int = 0
const FONT_20: int = 1
const FONT_24: int = 2
const FONT_COUNT: int = 3
const KEY_SAMPLE: uint = 1

## The left button's bit in SDL_GetMouseState's mask: SDL_BUTTON_MASK(SDL_BUTTON_LEFT).
const LEFT_BUTTON: uint = 1
const DOCUMENT_COUNT: int = 5

## The scripted run's phases, in frames: idle, the File menu (over the button,
## then over its items), a click on the third document, a wheel over the
## content, then the image and the browser again.
const FRAMES_IDLE: int = 5
const FRAMES_MENU: int = 10
const FRAMES_CLICK: int = 5
const FRAMES_WHEEL: int = 5
const FRAMES_IMAGE: int = 6
const SELECTED_DOCUMENT: int = 2

var g_target: sdl.Renderer = zero[sdl.Renderer]
var g_frame: ptr[sdl.Surface] = zero[ptr[sdl.Surface]]
var g_running: bool = true

## True for the document browser, false for the image sample; key Space flips it.
var g_show_demo: bool = true
var g_selected: int = 0
var g_pointer: ui.Vec2 = ui.Vec2(x = -1.0, y = -1.0)
var g_down: bool = false
var g_wheel: float = 0.0
var g_failures: int = 0


function fail(message: str) -> void:
    g_failures += 1
    stdio.print_format(f"clay demo: FAIL #{message}\n")


function near(actual: float, expected: float) -> bool:
    let delta = actual - expected
    return delta < 0.01 and delta > -0.01


function title_at(index: int) -> str:
    if index == 1:
        return "Lorem Ipsum"
    if index == 2:
        return "Vacuum Instructions"
    if index == 3:
        return "Article 4"
    if index == 4:
        return "Article 5"
    return "Squirrels"


function content_at(index: int) -> str:
    if index == 1:
        return LOREM_TEXT
    if index == 2:
        return VACUUM_TEXT
    if index == 3:
        return ARTICLE4_TEXT
    if index == 4:
        return ARTICLE5_TEXT
    return SQUIRRELS_TEXT


function text_16() -> ui.TextStyle:
    var style = ui.text_style()
    style.font_id = FONT_16
    style.font_size = 16
    return style


function text_20() -> ui.TextStyle:
    var style = ui.text_style()
    style.font_id = FONT_20
    style.font_size = 20
    return style


function text_24() -> ui.TextStyle:
    var style = ui.text_style()
    style.font_id = FONT_24
    style.font_size = 24
    return style


## A 96x96 portrait drawn in code: a head and shoulders over a pale gradient.
## Packed ABGR8888 pixels are R, G, B, A bytes in memory.
function create_sample() -> ptr[sdl.Texture]:
    let surface = sdl.create_surface(96, 96, sdl.PixelFormat.SDL_PIXELFORMAT_ABGR8888) else:
        return zero[ptr[sdl.Texture]]
    let pixels = unsafe: ptr[ubyte]<-read(surface).pixels
    var y: int = 0
    while y < 96:
        var x: int = 0
        while x < 96:
            var red: int = 235 - y / 4
            var green: int = 240 - y / 6
            var blue: int = 255
            # The shoulders: an ellipse that the bottom edge crops.
            let shoulder_x = float<-(x - 48) / 34.0
            let shoulder_y = float<-(y - 104) / 40.0
            if shoulder_x * shoulder_x + shoulder_y * shoulder_y <= 1.0:
                red = 70
                green = 120
                blue = 210
            let head_x = float<-(x - 48) / 17.0
            let head_y = float<-(y - 38) / 20.0
            if head_x * head_x + head_y * head_y <= 1.0:
                red = 240
                green = 200
                blue = 160
            let at = unsafe: pixels + ptr_uint<-(y * 96 + x) * 4
            unsafe:
                read(at) = ubyte<-red
                read(at + 1) = ubyte<-green
                read(at + 2) = ubyte<-blue
                read(at + 3) = 255
            x += 1
        y += 1
    let texture = sdl.create_texture_from_surface(g_target, surface) else:
        sdl.destroy_surface(surface)
        return zero[ptr[sdl.Texture]]
    sdl.destroy_surface(surface)
    sdl.set_texture_blend_mode(texture, sdl.BLENDMODE_BLEND)
    return texture


function render_header_button(ctx: ui.Context, index: int, label: str) -> void:
    var button = ui.style()
    button.padding = ui.padding_sides(16, 16, 8, 8)
    button.background = ui.rgba(140.0, 140.0, 140.0)
    button.corner_radius = 5.0
    ui.open(ctx, ui.indexed("HeaderButton", uint<-index), button)
    ui.text(ctx, label, text_16())
    ui.close(ctx)


function render_dropdown_item(ctx: ui.Context, index: int, label: str) -> void:
    var item = ui.style()
    item.padding = ui.padding(16)
    ui.open(ctx, ui.indexed("DropdownItem", uint<-index), item)
    ui.text(ctx, label, text_16())
    ui.close(ctx)


## The document browser.
function create_demo_layout(ctx: ui.Context) -> ui.Status:
    var content_background = ui.rgba(90.0, 90.0, 90.0)

    var outer = ui.column()
    outer.width = ui.grow()
    outer.height = ui.grow()
    outer.background = ui.rgba(43.0, 41.0, 51.0)
    outer.padding = ui.padding(16)
    outer.gap = 16
    ui.open(ctx, ui.id("OuterContainer"), outer)

    var header = ui.style()
    header.height = ui.fixed(60.0)
    header.width = ui.grow()
    header.padding = ui.padding_sides(16, 16, 0, 0)
    header.gap = 16
    header.align_y = ui.Alignment.center
    header.background = content_background
    header.corner_radius = 8.0
    ui.open(ctx, ui.id("HeaderBar"), header)

    var file_button = ui.style()
    file_button.padding = ui.padding_sides(16, 16, 8, 8)
    file_button.background = ui.rgba(140.0, 140.0, 140.0)
    file_button.corner_radius = 5.0
    ui.open(ctx, ui.id("FileButton"), file_button)
    ui.text(ctx, "File", text_16())
    # The menu hangs below the button, so hovering the menu alone keeps it
    # open: the pointer has left the button for it.
    if ui.pointer_over(ctx, ui.id("FileButton")) or ui.pointer_over(ctx, ui.id("FileMenu")):
        var menu_anchor = ui.style()
        menu_anchor.padding = ui.padding_sides(0, 0, 8, 8)
        menu_anchor.floating.attach_to = ui.AttachTo.parent
        menu_anchor.floating.parent_point = ui.AttachPoint.left_bottom
        ui.open(ctx, ui.id("FileMenu"), menu_anchor)
        var menu = ui.column()
        menu.width = ui.fixed(200.0)
        menu.background = ui.rgba(40.0, 40.0, 40.0)
        menu.corner_radius = 8.0
        ui.open_anonymous(ctx, menu)
        render_dropdown_item(ctx, 0, "New")
        render_dropdown_item(ctx, 1, "Open")
        render_dropdown_item(ctx, 2, "Close")
        ui.close(ctx)
        ui.close(ctx)
    ui.close(ctx)

    render_header_button(ctx, 1, "Edit")
    var spacer = ui.style()
    spacer.width = ui.grow()
    ui.open_anonymous(ctx, spacer)
    ui.close(ctx)
    render_header_button(ctx, 2, "Upload")
    render_header_button(ctx, 3, "Media")
    render_header_button(ctx, 4, "Support")
    ui.close(ctx)

    var lower = ui.style()
    lower.width = ui.grow()
    lower.height = ui.grow()
    lower.gap = 16
    ui.open(ctx, ui.id("LowerContent"), lower)

    var sidebar = ui.column()
    sidebar.background = content_background
    sidebar.padding = ui.padding(16)
    sidebar.gap = 8
    sidebar.width = ui.fixed(250.0)
    sidebar.height = ui.grow()
    ui.open(ctx, ui.id("Sidebar"), sidebar)
    var index: int = 0
    while index < DOCUMENT_COUNT:
        var document = ui.style()
        document.width = ui.grow()
        document.padding = ui.padding(16)
        document.corner_radius = 8.0
        if index == g_selected:
            document.background = ui.rgba(120.0, 120.0, 120.0)
        else:
            document.background = ui.rgba(
                120.0, 120.0, 120.0, (if ui.pointer_over(ctx, ui.indexed("Document", uint<-index)): 120.0 else: 0.0)
            )
        ui.open(ctx, ui.indexed("Document", uint<-index), document)
        if index != g_selected:
            # Upstream registers an on-hover handler; a press over the open
            # document selects it.
            if ui.hovered(ctx) and ui.pointer_state(ctx) == ui.Pointer.pressed_this_frame:
                g_selected = index
        ui.text(ctx, title_at(index), text_20())
        ui.close(ctx)
        index += 1
    ui.close(ctx)

    var main = ui.column()
    main.background = content_background
    main.clip_vertical = true
    main.gap = 16
    main.padding = ui.padding(16)
    main.width = ui.grow()
    main.height = ui.grow()
    ui.open(ctx, ui.id("MainContent"), main)
    ui.text(ctx, title_at(g_selected), text_24())
    ui.text(ctx, content_at(g_selected), text_24())
    ui.close(ctx)
    ui.close(ctx)
    ui.close(ctx)
    return ui.end_frame(ctx)


## An image that keeps the proportions of the upstream sample.
function create_image_layout(ctx: ui.Context) -> ui.Status:
    var outer = ui.column()
    outer.width = ui.grow()
    outer.height = ui.grow()
    outer.padding = ui.padding(16)
    outer.gap = 16
    ui.open(ctx, ui.id("OuterContainer"), outer)
    var sample = ui.style()
    sample.width = ui.grow()
    sample.height = ui.grow()
    sample.aspect_ratio = 23.0 / 42.0
    sample.image_key = KEY_SAMPLE
    ui.open(ctx, ui.id("SampleImage"), sample)
    ui.close(ctx)
    ui.close(ctx)
    return ui.end_frame(ctx)


## One frame: input against the previous layout, then the visible layout.
function frame(ctx: ui.Context, renderer: ref[clay_sdl3.Renderer], resources: clay_sdl3.Resources) -> bool:
    var width: int = 0
    var height: int = 0
    sdl.get_render_output_size(g_target, width, height)
    var input = ui.input(float<-width, float<-height)
    input.dt = 0.01
    input.pointer = g_pointer
    input.pointer_down = g_down
    input.wheel = ui.point(0.0, g_wheel)
    input.drag_scrolling = true
    g_wheel = 0.0
    let begun = ui.begin_frame(ctx, input)
    var status = begun
    if status == ui.Status.MT_CLAY_OK:
        status = (if g_show_demo: create_demo_layout(ctx) else: create_image_layout(ctx))
    if status != ui.Status.MT_CLAY_OK:
        fail(f"the layout failed (#{int<-status}): #{ui.error(ctx).text}")
        return false
    sdl.set_render_draw_color(g_target, 0, 0, 0, sdl.ALPHA_OPAQUE)
    sdl.render_clear(g_target)
    let problems = renderer.draw(ctx, resources)
    if problems != 0:
        fail(f"the renderer reported: #{renderer.diagnostics()}")
        return false
    return true


function poll_events() -> void:
    var polled: sdl.Event = zero[sdl.Event]
    while sdl.poll_event(polled):
        if polled.type == int<-sdl.EventType.SDL_EVENT_QUIT:
            g_running = false
        if polled.type == int<-sdl.EventType.SDL_EVENT_KEY_UP:
            if polled.key.scancode == sdl.Scancode.SDL_SCANCODE_SPACE:
                g_show_demo = not g_show_demo
        if polled.type == int<-sdl.EventType.SDL_EVENT_MOUSE_WHEEL:
            # SDL reports a scroll down as positive; Clay's wheel moves the
            # content up for a negative value.
            g_wheel -= polled.wheel.y


function poll_mouse(window: sdl.Window) -> void:
    var mouse_x: float = 0.0
    var mouse_y: float = 0.0
    let buttons = sdl.get_mouse_state(ptr_of(mouse_x), ptr_of(mouse_y))
    # The mouse is in window points; the layout is in output pixels.
    let density = sdl.get_window_pixel_density(window)
    g_pointer = ui.point(mouse_x * density, mouse_y * density)
    g_down = (buttons & LEFT_BUTTON) != 0


function center_of(ctx: ui.Context, id: ui.Id) -> ui.Vec2:
    match ui.bounds(ctx, id):
        Option.some as box:
            return ui.point(box.value.x + box.value.width / 2.0, box.value.y + box.value.height / 2.0)
        Option.none:
            fail(f"#{id.name} has no bounds yet")
            return ui.point(-1.0, -1.0)


## The scripted run: open the File menu, click one of its items, click the
## third document, wheel over the content, then swap to the image and back.
function script_input(ctx: ui.Context, index: int) -> void:
    g_wheel = 0.0
    g_down = false
    g_pointer = ui.point(-1.0, -1.0)
    let item_from = FRAMES_IDLE + FRAMES_MENU / 2
    let click_from = FRAMES_IDLE + FRAMES_MENU
    let wheel_from = click_from + FRAMES_CLICK
    let image_from = wheel_from + FRAMES_WHEEL
    if index >= FRAMES_IDLE and index < item_from:
        g_pointer = center_of(ctx, ui.id("FileButton"))
    if index >= item_from and index < click_from:
        g_pointer = center_of(ctx, ui.indexed("DropdownItem", 1))
        g_down = index == item_from + 2 or index == item_from + 3
    if index >= click_from and index < wheel_from:
        g_pointer = center_of(ctx, ui.indexed("Document", uint<-SELECTED_DOCUMENT))
        g_down = index == click_from + 1 or index == click_from + 2
    if index >= wheel_from and index < image_from:
        g_pointer = center_of(ctx, ui.id("MainContent"))
        g_wheel = -1.0
    if index >= image_from:
        if index == image_from or index == image_from + FRAMES_IMAGE:
            g_show_demo = not g_show_demo
        g_pointer = center_of(ctx, ui.id("OuterContainer"))


## True when a text command of the last layout starts with `prefix`.
function has_text(ctx: ui.Context, prefix: str) -> bool:
    var index: int = 0
    let count = ui.command_count(ctx)
    while index < count:
        match ui.command_at(ctx, index):
            Option.some as command:
                if command.value.kind == ui.CommandKind.MT_CLAY_COMMAND_TEXT:
                    let text = ui.command_text(ctx, command.value)
                    if text.len >= prefix.len and text.slice(0, prefix.len) == prefix:
                        return true
            Option.none:
                pass
        index += 1
    return false


## Reads the rendered frame back as RGBA bytes, for the checks and the
## screenshot.  SDL3 reads the main target after rendering and before the
## present.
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


function check_layout(ctx: ui.Context, index: int) -> void:
    let item_from = FRAMES_IDLE + FRAMES_MENU / 2
    let click_from = FRAMES_IDLE + FRAMES_MENU
    let wheel_from = click_from + FRAMES_CLICK
    let image_from = wheel_from + FRAMES_WHEEL
    # Hovering File opens the menu right under the button, its items a column.
    if index == item_from - 1:
        match ui.bounds(ctx, ui.id("FileButton")):
            Option.some as button:
                match ui.bounds(ctx, ui.id("FileMenu")):
                    Option.some as menu:
                        if not (near(menu.value.x, button.value.x) and near(
                            menu.value.y, button.value.y + button.value.height
                        )):
                            fail(f"the File menu is at (#{menu.value.x}, #{menu.value.y}); the button's bottom-left is (#{button.value.x}, #{button.value.y + button.value.height})")
                    Option.none:
                        fail("hovering File does not open the menu")
                match ui.bounds(ctx, ui.indexed("DropdownItem", 0)):
                    Option.some as first:
                        match ui.bounds(ctx, ui.indexed("DropdownItem", 2)):
                            Option.some as last:
                                if not (last.value.y > first.value.y and near(last.value.x, first.value.x)):
                                    fail(f"the dropdown items are not a column: first (#{first.value.x}, #{first.value.y}), last (#{last.value.x}, #{last.value.y})")
                            Option.none:
                                fail("the last dropdown item has no bounds")
                    Option.none:
                        fail("the first dropdown item has no bounds")
            Option.none:
                fail("the File button has no bounds")
    # Hovering the menu's items keeps it open.
    if index == click_from - 1:
        match ui.bounds(ctx, ui.id("FileMenu")):
            Option.none:
                fail("the File menu closed while the pointer was over its items")
            Option.some:
                pass
    # The click selected the third document.
    if index == wheel_from - 1:
        if g_selected != SELECTED_DOCUMENT:
            fail(f"clicking the third document left document #{g_selected} selected")
        if not has_text(ctx, "Chapter 3: Getting Started"):
            fail("the main content does not show the selected document")
    # The wheel scrolled the content.
    if index == image_from - 1:
        match ui.scroll(ctx, ui.id("MainContent")):
            Option.some as data:
                if data.value.position.y >= 0.0:
                    fail(f"the wheel did not scroll the main content (#{data.value.position.y})")
            Option.none:
                fail("the main content has no scroll state")
    # The image keeps the sample's proportions inside the outer container.
    if index == image_from + FRAMES_IMAGE - 1:
        match ui.bounds(ctx, ui.id("OuterContainer")):
            Option.some as outer:
                match ui.bounds(ctx, ui.id("SampleImage")):
                    Option.some as image:
                        if not near(image.value.width / image.value.height, 23.0 / 42.0):
                            fail(f"the image is #{image.value.width}x#{image.value.height}, not in the proportion 23:42")
                        if (
                            image.value.width > outer.value.width - 32.0 + 0.01
                            or image.value.height > outer.value.height - 32.0 + 0.01
                        ):
                            fail(f"the image #{image.value.width}x#{image.value.height} does not fit the #{outer.value.width}x#{outer.value.height} container's padding")
                    Option.none:
                        fail("the image has no bounds")
            Option.none:
                fail("the outer container has no bounds")
    # Back on the browser, the selection survived.
    if index == image_from + FRAMES_IMAGE * 2 - 1:
        match ui.bounds(ctx, ui.id("MainContent")):
            Option.none:
                fail("the document browser did not come back")
            Option.some:
                pass
        if g_selected != SELECTED_DOCUMENT or not g_show_demo:
            fail("swapping the layout lost the selected document")


function run(
    ctx: ui.Context,
    renderer: ref[clay_sdl3.Renderer],
    resources: clay_sdl3.Resources,
    window: sdl.Window,
    frames: int,
) -> int:
    var index: int = 0
    let finite = frames > 0
    let last = FRAMES_IDLE + FRAMES_MENU + FRAMES_CLICK + FRAMES_WHEEL + FRAMES_IMAGE * 2
    while g_running and (not finite or index < frames):
        poll_events()
        if finite:
            if index >= last:
                g_running = false
                break
            script_input(ctx, index)
        else:
            poll_mouse(window)
        if not frame(ctx, renderer, resources):
            break
        if finite:
            check_layout(ctx, index)
            if index == frames - 1 or index == last - 1:
                capture()
                match env.get("CLAY_SCREENSHOT"):
                    Option.some as path:
                        if g_frame != zero[ptr[sdl.Surface]] and not sdl.save_png(g_frame, path.value):
                            fail(f"could not save the screenshot: #{sdl.get_error()}")
                    Option.none:
                        pass
        sdl.render_present(g_target)
        index += 1
        if not finite:
            sdl.delay(16)
    if finite:
        if g_failures == 0:
            stdio.print_format(f"clay demo: OK (#{index} frames)\n")
            return 0
        stdio.print_format(f"clay demo: #{g_failures} failure(s)\n")
        return 1
    return 0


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
    if not sdl.init(sdl.INIT_VIDEO):
        stdio.print_format(f"clay demo: FAIL SDL_Init: #{sdl.get_error()}\n")
        return 1
    defer: sdl.quit()
    var window: sdl.Window = zero[sdl.Window]
    var target: sdl.Renderer = zero[sdl.Renderer]
    if not sdl.create_window_and_renderer(
        "Clay Demo", WINDOW_WIDTH, WINDOW_HEIGHT, sdl.WINDOW_RESIZABLE, window, target
    ):
        stdio.print_format(f"clay demo: FAIL SDL_CreateWindowAndRenderer: #{sdl.get_error()}\n")
        return 1
    g_target = target
    defer: sdl.destroy_renderer(target)
    defer: sdl.destroy_window(window)
    var ranges = clay_sdl3.latin_ranges()
    var font_path = string.String.from_str(f"#{resources_dir}/NotoSans-Regular-vietnamese.ttf")
    defer: font_path.release()
    var fonts: array[clay_sdl3.Font, FONT_COUNT]
    var sizes = array[int, 3](16, 20, 24)
    var index: int = 0
    while index < FONT_COUNT:
        match clay_sdl3.load_font(target, font_path.as_str(), sizes[index], ranges.as_span()):
            Result.failure as failed:
                stdio.print_format(f"clay demo: FAIL could not bake the #{sizes[index]} px font (#{int<-failed.error}): #{sdl.get_error()}\n")
                return 1
            Result.success as made:
                fonts[index] = made.value
        index += 1
    defer:
        index = 0
        while index < FONT_COUNT:
            clay_sdl3.release_font(ref_of(fonts[index]))
            index += 1
    let sample = create_sample()
    if sample == zero[ptr[sdl.Texture]]:
        stdio.print_format(f"clay demo: FAIL could not build the sample image: #{sdl.get_error()}\n")
        return 1
    defer: sdl.destroy_texture(sample)
    var images: array[clay_sdl3.Image, 1]
    images[0] = clay_sdl3.Image(key = KEY_SAMPLE, texture = sample)
    var resources = clay_sdl3.Resources(fonts = fonts.as_span(), images = images.as_span())
    var renderer = clay_sdl3.renderer(target)
    defer: renderer.release()
    match ui.create(ui.config(float<-WINDOW_WIDTH, float<-WINDOW_HEIGHT)):
        Result.failure as failed:
            stdio.print_format(f"clay demo: FAIL create reported #{int<-failed.error}\n")
            return 1
        Result.success as made:
            let ctx = made.value
            defer: ui.destroy(ctx)
            let installed = clay_sdl3.set_fonts(ctx, ref_of(resources))
            if installed != ui.Status.MT_CLAY_OK:
                stdio.print_format(f"clay demo: FAIL set_fonts reported #{int<-installed}\n")
                return 1
            let result = run(ctx, ref_of(renderer), resources, window, frames)
            if g_frame != zero[ptr[sdl.Surface]]:
                sdl.destroy_surface(g_frame)
            return result
    return 1

## The documents, as upstream.
const SQUIRRELS_TEXT: str = "The Secret Life of Squirrels: Nature's Clever Acrobats\nSquirrels are often overlooked creatures, dismissed as mere park inhabitants or backyard nuisances. Yet, beneath their fluffy tails and twitching noses lies an intricate world of cunning, agility, and survival tactics that are nothing short of fascinating. As one of the most common mammals in North America, squirrels have adapted to a wide range of environments from bustling urban centers to tranquil forests and have developed a variety of unique behaviors that continue to intrigue scientists and nature enthusiasts alike.\n\nMaster Tree Climbers\nAt the heart of a squirrel's skill set is its impressive ability to navigate trees with ease. Whether they're darting from branch to branch or leaping across wide gaps, squirrels possess an innate talent for acrobatics. Their powerful hind legs, which are longer than their front legs, give them remarkable jumping power. With a tail that acts as a counterbalance, squirrels can leap distances of up to ten times the length of their body, making them some of the best aerial acrobats in the animal kingdom.\nBut it's not just their agility that makes them exceptional climbers. Squirrels' sharp, curved claws allow them to grip tree bark with precision, while the soft pads on their feet provide traction on slippery surfaces. Their ability to run at high speeds and scale vertical trunks with ease is a testament to the evolutionary adaptations that have made them so successful in their arboreal habitats.\n\nFood Hoarders Extraordinaire\nSquirrels are often seen frantically gathering nuts, seeds, and even fungi in preparation for winter. While this behavior may seem like instinctual hoarding, it is actually a survival strategy that has been honed over millions of years. Known as \"scatter hoarding,\" squirrels store their food in a variety of hidden locations, often burying it deep in the soil or stashing it in hollowed-out tree trunks.\nInterestingly, squirrels have an incredible memory for the locations of their caches. Research has shown that they can remember thousands of hiding spots, often returning to them months later when food is scarce. However, they don't always recover every stash some forgotten caches eventually sprout into new trees, contributing to forest regeneration. This unintentional role as forest gardeners highlights the ecological importance of squirrels in their ecosystems.\n\nThe Great Squirrel Debate: Urban vs. Wild\nWhile squirrels are most commonly associated with rural or wooded areas, their adaptability has allowed them to thrive in urban environments as well. In cities, squirrels have become adept at finding food sources in places like parks, streets, and even garbage cans. However, their urban counterparts face unique challenges, including traffic, predators, and the lack of natural shelters. Despite these obstacles, squirrels in urban areas are often observed using human infrastructure such as buildings, bridges, and power lines as highways for their acrobatic escapades.\nThere is, however, a growing concern regarding the impact of urban life on squirrel populations. Pollution, deforestation, and the loss of natural habitats are making it more difficult for squirrels to find adequate food and shelter. As a result, conservationists are focusing on creating squirrel-friendly spaces within cities, with the goal of ensuring these resourceful creatures continue to thrive in both rural and urban landscapes.\n\nA Symbol of Resilience\nIn many cultures, squirrels are symbols of resourcefulness, adaptability, and preparation. Their ability to thrive in a variety of environments while navigating challenges with agility and grace serves as a reminder of the resilience inherent in nature. Whether you encounter them in a quiet forest, a city park, or your own backyard, squirrels are creatures that never fail to amaze with their endless energy and ingenuity.\nIn the end, squirrels may be small, but they are mighty in their ability to survive and thrive in a world that is constantly changing. So next time you spot one hopping across a branch or darting across your lawn, take a moment to appreciate the remarkable acrobat at work a true marvel of the natural world.\n"
const LOREM_TEXT: str = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum."
const VACUUM_TEXT: str = "Chapter 3: Getting Started - Unpacking and Setup\n\nCongratulations on your new SuperClean Pro 5000 vacuum cleaner! In this section, we will guide you through the simple steps to get your vacuum up and running. Before you begin, please ensure that you have all the components listed in the \"Package Contents\" section on page 2.\n\n1. Unboxing Your Vacuum\nCarefully remove the vacuum cleaner from the box. Avoid using sharp objects that could damage the product. Once removed, place the unit on a flat, stable surface to proceed with the setup. Inside the box, you should find:\n\n    The main vacuum unit\n    A telescoping extension wand\n    A set of specialized cleaning tools (crevice tool, upholstery brush, etc.)\n    A reusable dust bag (if applicable)\n    A power cord with a 3-prong plug\n    A set of quick-start instructions\n\n2. Assembling Your Vacuum\nBegin by attaching the extension wand to the main body of the vacuum cleaner. Line up the connectors and twist the wand into place until you hear a click. Next, select the desired cleaning tool and firmly attach it to the wand's end, ensuring it is securely locked in.\n\nFor models that require a dust bag, slide the bag into the compartment at the back of the vacuum, making sure it is properly aligned with the internal mechanism. If your vacuum uses a bagless system, ensure the dust container is correctly seated and locked in place before use.\n\n3. Powering On\nTo start the vacuum, plug the power cord into a grounded electrical outlet. Once plugged in, locate the power switch, usually positioned on the side of the handle or body of the unit, depending on your model. Press the switch to the \"On\" position, and you should hear the motor begin to hum. If the vacuum does not power on, check that the power cord is securely plugged in, and ensure there are no blockages in the power switch.\n\nNote: Before first use, ensure that the vacuum filter (if your model has one) is properly installed. If unsure, refer to \"Section 5: Maintenance\" for filter installation instructions."
const ARTICLE4_TEXT: str = "Article 4"
const ARTICLE5_TEXT: str = "Article 5"
