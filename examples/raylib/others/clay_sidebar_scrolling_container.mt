## Clay's raylib sidebar example (examples/raylib-sidebar-scrolling-container at
## the vendored pin) in std.clay: a profile page with hoverable header buttons,
## a floating container, a scrollbar alongside the main content, pictures that
## keep an aspect ratio, and a scroll list attached to a sidebar blob.
##
##     mtc build examples/raylib/others/clay_sidebar_scrolling_container.mt -o tmp/clay_sidebar
##     tmp/clay_sidebar       # interactive: scroll, drag the scrollbar, hover
##
## Run it from the repository root (CLAY_RESOURCES overrides the font directory).
## CLAY_FRAMES=N drives the input from a script for N frames -- hover a header
## button, scroll the main content, drag the scrollbar -- checks the layout
## and exits; CLAY_SCREENSHOT=path also saves the last frame.
##
## Differences from the upstream C: the fonts are the Noto Sans subsets in
## examples/resources/clay instead of Roboto; the portrait is drawn in code
## instead of loaded from profile-picture.png, whose licence the upstream
## repository does not state; the header buttons and list items carry indexed
## ids instead of automatic ones, so a button can ask whether it is hovered;
## and key D's debug view has no counterpart in std.clay.  Upstream's second
## translation unit (multi-compilation-unit.c) needs no port: every Milk Tea
## module that imports std.clay shares one adapter.

import std.clay as ui
import std.clay.raylib as clay_raylib
import std.env as env
import std.mem.heap as heap
import std.parse as parse
import std.raylib as rl
import std.stdio as stdio

const WINDOW_WIDTH: int = 1024
const WINDOW_HEIGHT: int = 768
const FONT_ID_BODY_24: int = 0
const FONT_ID_BODY_16: int = 1
const KEY_PORTRAIT: uint = 1

## The scripted run hovers this header button.
const HOVERED_BUTTON: uint = 1

## The codepoints std.clay.sdl3's `latin_ranges` bakes: printable ASCII and
## Latin-1 (191), 12 Vietnamese base letters outside Latin-1, 90 precomposed
## syllable letters, 21 dashes, quotes and ellipsis, and the đồng sign.
const CODEPOINT_COUNT: int = 315
const FRAMES_IDLE: int = 5
const FRAMES_HOVER: int = 5
const FRAMES_WHEEL: int = 5
const FRAMES_DRAG: int = 8

var g_fonts: array[rl.Font, 2]
var g_images: array[clay_raylib.Image, 1]
var g_portrait: rl.Texture2D
var g_pointer: ui.Vec2 = ui.Vec2(x = -1.0, y = -1.0)
var g_down: bool = false
var g_wheel: ui.Vec2 = ui.Vec2(x = 0.0, y = 0.0)
var g_scrollbar_down: bool = false
var g_click_origin: ui.Vec2 = ui.Vec2(x = 0.0, y = 0.0)
var g_position_origin: ui.Vec2 = ui.Vec2(x = 0.0, y = 0.0)
var g_drag_origin: ui.Vec2 = ui.Vec2(x = 0.0, y = 0.0)
var g_failures: int = 0


function fail(message: str) -> void:
    g_failures += 1
    stdio.print_format(f"clay sidebar: FAIL #{message}\n")


function near(actual: float, expected: float) -> bool:
    let delta = actual - expected
    return delta < 0.01 and delta > -0.01


function same_box(actual: ui.Rect, expected: ui.Rect) -> bool:
    return near(actual.x, expected.x) and near(actual.y, expected.y) and near(actual.width, expected.width) and near(
        actual.height, expected.height
    )


## Printable ASCII, Latin-1 and every codepoint a precomposed Vietnamese word
## uses, plus the punctuation and currency sign the subset fonts carry.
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


## A 96x96 portrait drawn in code: a head and shoulders over a pale gradient.
function create_portrait() -> rl.Texture2D:
    var image = rl.gen_image_color(96, 96, rl.BLANK)
    var y: int = 0
    while y < 96:
        var x: int = 0
        while x < 96:
            var color = rl.Color(r = ubyte<-(235 - y / 4), g = ubyte<-(240 - y / 6), b = 255, a = 255)
            # The shoulders: an ellipse that the bottom edge crops.
            let shoulder_x = float<-(x - 48) / 34.0
            let shoulder_y = float<-(y - 104) / 40.0
            if shoulder_x * shoulder_x + shoulder_y * shoulder_y <= 1.0:
                color = rl.Color(r = 70, g = 120, b = 210, a = 255)
            let head_x = float<-(x - 48) / 17.0
            let head_y = float<-(y - 38) / 20.0
            if head_x * head_x + head_y * head_y <= 1.0:
                color = rl.Color(r = 240, g = 200, b = 160, a = 255)
            rl.image_draw_pixel(image, x, y, color)
            x += 1
        y += 1
    let texture = rl.load_texture_from_image(image)
    rl.unload_image(image)
    rl.set_texture_filter(texture, rl.TextureFilter.TEXTURE_FILTER_BILINEAR)
    return texture


## The header buttons' label: the second font (baked at 32 px) at 16 px with
## wide tracking.
function header_text() -> ui.TextStyle:
    var style = ui.text_style()
    style.font_id = FONT_ID_BODY_16
    style.letter_spacing = 5
    style.font_size = 16
    style.color = ui.rgba(0.0, 0.0, 0.0)
    return style


## White 24 px text in the first font.
function text_24(color: ui.Color = ui.rgba(255.0, 255.0, 255.0)) -> ui.TextStyle:
    var style = ui.text_style()
    style.font_size = 24
    style.color = color
    return style


## Examples of re-usable components.
function render_header_button(ctx: ui.Context, index: int, label: str) -> void:
    var button = ui.style()
    button.padding = ui.padding_sides(16, 16, 8, 8)
    button.background = (if ui.pointer_over(
        ctx, ui.indexed("HeaderButton", uint<-index)
    ): ui.rgba(225.0, 138.0, 50.0) else: ui.rgba(111.0, 173.0, 162.0))
    ui.open(ctx, ui.indexed("HeaderButton", uint<-index), button)
    ui.text(ctx, label, header_text())
    ui.close(ctx)


function render_dropdown_text_item(ctx: ui.Context, index: int) -> void:
    var item = ui.style()
    item.padding = ui.padding_sides(8, 8, 4, 4)
    item.background = ui.rgba(180.0, 180.0, 180.0)
    ui.open(ctx, ui.indexed("DropdownTextItem", uint<-index), item)
    ui.text(ctx, "I'm a text field in a scroll container.", text_24())
    ui.close(ctx)


## An element that shows the portrait: `aspect_ratio` 0 keeps `height`, else
## it sets the height from the width (width / height).
function open_picture(
    ctx: ui.Context,
    id: ui.Id,
    width: ui.Sizing,
    height: ui.Sizing,
    aspect_ratio: float = 0.0,
) -> void:
    var picture = ui.style()
    picture.width = width
    picture.height = height
    picture.aspect_ratio = aspect_ratio
    picture.image_key = KEY_PORTRAIT
    ui.open(ctx, id, picture)
    ui.close(ctx)


function open_blob(ctx: ui.Context, index: int) -> void:
    var blob = ui.style()
    blob.width = ui.grow()
    blob.height = ui.fixed(50.0)
    blob.background = ui.rgba(110.0, 110.0, 255.0)
    ui.open(ctx, ui.indexed("SidebarBlob", uint<-index), blob)
    ui.close(ctx)


function create_layout(ctx: ui.Context) -> ui.Status:
    var frame = ui.input(float<-rl.get_screen_width(), float<-rl.get_screen_height())
    frame.dt = rl.get_frame_time()
    frame.pointer = g_pointer
    frame.pointer_down = g_down and not g_scrollbar_down
    frame.wheel = g_wheel
    frame.drag_scrolling = true
    let begun = ui.begin_frame(ctx, frame)
    if begun != ui.Status.MT_CLAY_OK:
        return begun

    var outer = ui.root_style()
    outer.padding = ui.padding(16)
    outer.gap = 16
    outer.background = ui.rgba(200.0, 200.0, 200.0)
    ui.open(ctx, ui.id("OuterContainer"), outer)

    var sidebar = ui.column()
    sidebar.width = ui.fixed(300.0)
    sidebar.height = ui.grow()
    sidebar.padding = ui.padding(16)
    sidebar.gap = 16
    sidebar.background = ui.rgba(150.0, 150.0, 255.0)
    ui.open(ctx, ui.id("SideBar"), sidebar)

    var profile = ui.style()
    profile.width = ui.grow()
    profile.padding = ui.padding(8)
    profile.gap = 8
    profile.align_y = ui.Alignment.center
    profile.background = ui.rgba(130.0, 130.0, 255.0)
    ui.open(ctx, ui.id("ProfilePictureOuter"), profile)
    open_picture(ctx, ui.id("ProfilePicture"), ui.fixed(60.0), ui.fixed(60.0))
    var profile_text = text_24(ui.rgba(0.0, 0.0, 0.0))
    profile_text.align = ui.Alignment.end
    ui.text(ctx, PROFILE_TEXT, profile_text)
    ui.close(ctx)

    var blob: int = 1
    while blob <= 4:
        open_blob(ctx, blob)
        blob += 1
    ui.close(ctx)

    var right = ui.column()
    right.width = ui.grow()
    right.height = ui.grow()
    right.gap = 16
    ui.open(ctx, ui.id("RightPanel"), right)

    var header = ui.style()
    header.width = ui.grow()
    header.align_x = ui.Alignment.end
    header.padding = ui.padding(8)
    header.gap = 8
    header.background = ui.rgba(180.0, 180.0, 180.0)
    ui.open_anonymous(ctx, header)
    render_header_button(ctx, 0, "Header Item 1")
    render_header_button(ctx, 1, "Header Item 2")
    render_header_button(ctx, 2, "Header Item 3")
    ui.close(ctx)

    var main = ui.column()
    main.width = ui.grow()
    main.padding = ui.padding(16)
    main.gap = 16
    main.background = ui.rgba(200.0, 200.0, 255.0)
    main.clip_vertical = true
    ui.open(ctx, ui.id("MainContent"), main)

    var floating = ui.style()
    floating.width = ui.percent(0.5)
    floating.height = ui.fixed(300.0)
    floating.padding = ui.padding(16)
    floating.background = ui.rgba(140.0, 80.0, 200.0, 200.0)
    floating.border_color = ui.rgba(80.0, 80.0, 80.0)
    floating.border = ui.border(2)
    floating.floating.attach_to = ui.AttachTo.parent
    floating.floating.element_point = ui.AttachPoint.center_top
    floating.floating.parent_point = ui.AttachPoint.center_top
    floating.floating.z_index = 1
    ui.open(ctx, ui.id("FloatingContainer"), floating)
    ui.text(ctx, "I'm an inline floating container.", text_24())
    ui.close(ctx)

    ui.text(
        ctx,
        "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt.",
        text_24(ui.rgba(0.0, 0.0, 0.0)),
    )

    var photos = ui.style()
    photos.gap = 16
    photos.padding = ui.padding(16)
    photos.background = ui.rgba(180.0, 180.0, 220.0, (if ui.pointer_over(ctx, ui.id("Photos2")): 120.0 else: 255.0))
    ui.open(ctx, ui.id("Photos2"), photos)
    open_picture(ctx, ui.id("Picture4"), ui.fixed(120.0), ui.fixed(120.0))
    open_picture(ctx, ui.id("Picture5"), ui.fixed(120.0), ui.fixed(120.0))
    open_picture(ctx, ui.id("Picture6"), ui.fixed(120.0), ui.fixed(120.0))
    ui.close(ctx)

    var centred = text_24(ui.rgba(0.0, 0.0, 0.0))
    centred.line_height = 60
    centred.align = ui.Alignment.center
    ui.text(ctx, FAUCIBUS_TEXT, centred)
    ui.text(ctx, SUSPENDISSE_TEXT, text_24(ui.rgba(0.0, 0.0, 0.0)))

    var row = ui.style()
    row.width = ui.grow()
    row.align_x = ui.Alignment.center
    row.align_y = ui.Alignment.center
    row.gap = 16
    row.padding = ui.padding(16)
    row.background = ui.rgba(180.0, 180.0, 220.0)
    ui.open(ctx, ui.id("Photos"), row)
    open_picture(ctx, ui.id("Picture2"), ui.fixed(120.0), ui.fit(), 0.5)
    var caption = ui.column()
    caption.align_x = ui.Alignment.center
    caption.padding = ui.padding(8)
    caption.background = ui.rgba(170.0, 170.0, 220.0)
    ui.open(ctx, ui.id("Picture1"), caption)
    open_picture(ctx, ui.id("ProfilePicture2"), ui.fixed(60.0), ui.fixed(60.0))
    ui.text(ctx, "Image caption below", text_24(ui.rgba(0.0, 0.0, 0.0)))
    ui.close(ctx)
    open_picture(ctx, ui.id("Picture3"), ui.fixed(120.0), ui.fit(), 2.0)
    ui.close(ctx)

    ui.text(ctx, AMET_TEXT, text_24(ui.rgba(0.0, 0.0, 0.0)))
    ui.close(ctx)
    ui.close(ctx)

    # A scroll list whose top-left corner sits on the fourth blob's, drawn
    # over whatever lies below it.
    var anchor = ui.style()
    anchor.floating.attach_to = ui.AttachTo.element
    anchor.floating.parent = ui.indexed("SidebarBlob", 4)
    anchor.floating.z_index = 1
    ui.open(ctx, ui.id("Blob4Floating2"), anchor)
    var scroll_container = ui.style()
    scroll_container.height = ui.fixed(200.0)
    scroll_container.gap = 2
    scroll_container.clip_vertical = true
    ui.open(ctx, ui.id("ScrollContainer"), scroll_container)
    var overlay_anchor = ui.style()
    overlay_anchor.height = ui.grow()
    overlay_anchor.floating.attach_to = ui.AttachTo.parent
    overlay_anchor.floating.z_index = 1
    ui.open(ctx, ui.id("FloatingContainer2"), overlay_anchor)
    var overlay = ui.style()
    overlay.width = ui.fixed(300.0)
    overlay.height = ui.grow()
    overlay.padding = ui.padding(16)
    overlay.background = ui.rgba(140.0, 80.0, 200.0, 200.0)
    ui.open(ctx, ui.id("FloatingContainerInner"), overlay)
    ui.text(ctx, "I'm an inline floating container.", text_24())
    ui.close(ctx)
    ui.close(ctx)
    var list = ui.column()
    list.background = ui.rgba(160.0, 160.0, 160.0)
    ui.open(ctx, ui.id("ScrollContainerInner"), list)
    var item: int = 0
    while item < 100:
        render_dropdown_text_item(ctx, item)
        item += 1
    ui.close(ctx)
    ui.close(ctx)
    ui.close(ctx)

    # The scrollbar: a thumb at the main content's top-right, moved down by
    # the scrolled share of the content.  Clay answers for the container as
    # soon as it is configured, so on the first frame its sizes are still 0;
    # upstream then declares a NaN-sized thumb, which std.clay rejects.
    match ui.scroll(ctx, ui.id("MainContent")):
        Option.some as data:
            if data.value.content.height > 0.0 and data.value.container.height > 0.0:
                open_scrollbar(ctx, data.value)
        Option.none:
            pass
    ui.close(ctx)
    return ui.end_frame(ctx)


function open_scrollbar(ctx: ui.Context, data: ui.Scroll) -> void:
    var bar_anchor = ui.style()
    bar_anchor.floating.attach_to = ui.AttachTo.element
    bar_anchor.floating.parent = ui.id("MainContent")
    bar_anchor.floating.element_point = ui.AttachPoint.right_top
    bar_anchor.floating.parent_point = ui.AttachPoint.right_top
    bar_anchor.floating.offset = ui.point(0.0, -(data.position.y / data.content.height) * data.container.height)
    bar_anchor.floating.z_index = 1
    ui.open(ctx, ui.id("ScrollBar"), bar_anchor)
    var thumb = ui.style()
    thumb.width = ui.fixed(12.0)
    thumb.height = ui.fixed(data.container.height / data.content.height * data.container.height)
    thumb.background = (if ui.pointer_over(ctx, ui.id("ScrollBar")): ui.rgba(
        100.0, 100.0, 140.0, 150.0
    ) else: ui.rgba(120.0, 120.0, 160.0, 150.0))
    thumb.corner_radius = 6.0
    ui.open(ctx, ui.id("ScrollBarButton"), thumb)
    ui.close(ctx)
    ui.close(ctx)


## Dragging the scrollbar thumb scrolls the main content with it.
function update_scrollbar(ctx: ui.Context) -> void:
    if not g_down:
        g_scrollbar_down = false
    if g_down and not g_scrollbar_down and ui.pointer_over(ctx, ui.id("ScrollBar")):
        match ui.scroll(ctx, ui.id("MainContent")):
            Option.some as data:
                g_click_origin = g_pointer
                g_position_origin = data.value.position
                g_scrollbar_down = true
            Option.none:
                pass
    # g_scrollbar_down persists across frames and may already be true.
    # lint: ignore(constant-condition)
    else if g_scrollbar_down:
        match ui.scroll(ctx, ui.id("MainContent")):
            Option.some as data:
                if data.value.content.height > 0.0:
                    let ratio = data.value.content.height / data.value.container.height
                    if data.value.vertical:
                        ui.set_scroll(
                            ctx,
                            ui.id("MainContent"),
                            ui.point(
                                data.value.position.x, g_position_origin.y + (g_click_origin.y - g_pointer.y) * ratio
                            ),
                        )
            Option.none:
                pass


function poll_input() -> void:
    let wheel = rl.get_mouse_wheel_move_v()
    g_wheel = ui.point(wheel.x, wheel.y)
    let mouse = rl.get_mouse_position()
    g_pointer = ui.point(mouse.x, mouse.y)
    g_down = rl.is_mouse_button_down(rl.MouseButton.MOUSE_BUTTON_LEFT)


function center_of(ctx: ui.Context, id: ui.Id) -> ui.Vec2:
    match ui.bounds(ctx, id):
        Option.some as box:
            return ui.point(box.value.x + box.value.width / 2.0, box.value.y + box.value.height / 2.0)
        Option.none:
            fail(f"#{id.name} has no bounds yet")
            return ui.point(-1.0, -1.0)


## The scripted run: hover the second header button, wheel over the main
## content, then grab the scrollbar thumb and drag it downwards.
function script_input(ctx: ui.Context, index: int) -> void:
    g_wheel = ui.point(0.0, 0.0)
    g_down = false
    g_pointer = ui.point(-1.0, -1.0)
    if index >= FRAMES_IDLE and index < FRAMES_IDLE + FRAMES_HOVER:
        g_pointer = center_of(ctx, ui.indexed("HeaderButton", HOVERED_BUTTON))
    if index >= FRAMES_IDLE + FRAMES_HOVER and index < FRAMES_IDLE + FRAMES_HOVER + FRAMES_WHEEL:
        g_pointer = center_of(ctx, ui.id("MainContent"))
        g_wheel = ui.point(0.0, -1.0)
    let drag_from = FRAMES_IDLE + FRAMES_HOVER + FRAMES_WHEEL
    if index == drag_from:
        g_drag_origin = center_of(ctx, ui.id("ScrollBarButton"))
        g_pointer = g_drag_origin
        g_down = true
    if index > drag_from:
        g_pointer = ui.point(g_drag_origin.x, g_drag_origin.y + float<-(index - drag_from) * 4.0)
        g_down = true


## The fill drawn for exactly `box`, when the frame has one.
function fill_of(ctx: ui.Context, box: ui.Rect) -> Option[ui.Color]:
    var index: int = 0
    let count = ui.command_count(ctx)
    var found = Option[ui.Color].none
    while index < count:
        match ui.command_at(ctx, index):
            Option.some as command:
                if (
                    command.value.kind == ui.CommandKind.MT_CLAY_COMMAND_RECTANGLE
                    and same_box(command.value.bounds, box)
                ):
                    found = Option[ui.Color].some(value = command.value.color)
            Option.none:
                pass
        index += 1
    return found


function expect_fill(ctx: ui.Context, label: str, id: ui.Id, r: float, g: float, b: float, a: float) -> void:
    match ui.bounds(ctx, id):
        Option.some as box:
            match fill_of(ctx, box.value):
                Option.some as fill:
                    if not (near(
                        fill.value.r, r
                    ) and near(fill.value.g, g) and near(fill.value.b, b) and near(fill.value.a, a)):
                        fail(f"#{label} is filled (#{fill.value.r}, #{fill.value.g}, #{fill.value.b}, #{fill.value.a}), expected (#{r}, #{g}, #{b}, #{a})")
                Option.none:
                    fail(f"#{label} has no fill of its own bounds")
        Option.none:
            fail(f"#{label} has no bounds")

## Holds the main content's scroll position after the wheel, to prove the drag
## moved it further.
var g_after_wheel: float = 0.0
var g_thumb_after_wheel: ui.Vec2 = ui.Vec2(x = 0.0, y = 0.0)


## The parts of the upstream layout the wrapper has to get right: floating
## attachments, an aspect ratio, percent sizing, a border, hover, and the
## scrollbar drag.
function check_layout(ctx: ui.Context, index: int) -> void:
    let hover_end = FRAMES_IDLE + FRAMES_HOVER
    if index == hover_end - 1:
        expect_fill(
            ctx, "the hovered header button", ui.indexed("HeaderButton", HOVERED_BUTTON), 225.0, 138.0, 50.0, 255.0
        )
        expect_fill(ctx, "the unhovered header button", ui.indexed("HeaderButton", 0), 111.0, 173.0, 162.0, 255.0)
    let wheel_end = hover_end + FRAMES_WHEEL
    if index == wheel_end - 1:
        match ui.scroll(ctx, ui.id("MainContent")):
            Option.some as data:
                g_after_wheel = data.value.position.y
            Option.none:
                fail("the main content has no scroll state")
        g_thumb_after_wheel = center_of(ctx, ui.id("ScrollBarButton"))
    if index != FRAMES_IDLE + FRAMES_HOVER + FRAMES_WHEEL + FRAMES_DRAG - 1:
        return

    # The floating container spans half the main content, centred on its top.
    match ui.bounds(ctx, ui.id("MainContent")):
        Option.some as main_box:
            match ui.bounds(ctx, ui.id("FloatingContainer")):
                Option.some as box:
                    if not near(box.value.width, main_box.value.width * 0.5):
                        fail(f"the floating container is #{box.value.width} px wide, half of #{main_box.value.width}")
                    if not near(box.value.x, main_box.value.x + (main_box.value.width - box.value.width) / 2.0):
                        fail(f"the floating container starts at x #{box.value.x} instead of the main content's centre (#{main_box.value.x})")
                    if not near(box.value.y, main_box.value.y):
                        fail(f"the floating container starts at y #{box.value.y} instead of the main content's top (#{main_box.value.y})")
                    expect_fill(ctx, "the floating container", ui.id("FloatingContainer"), 140.0, 80.0, 200.0, 200.0)
                Option.none:
                    fail("the floating container has no bounds")
        Option.none:
            fail("the main content has no bounds")
    # aspect_ratio is width / height.
    match ui.bounds(ctx, ui.id("Picture2")):
        Option.some as box:
            if not (near(box.value.width, 120.0) and near(box.value.height, 240.0)):
                fail(f"Picture2 (aspect ratio 0.5) is #{box.value.width}x#{box.value.height}, expected 120x240")
        Option.none:
            fail("Picture2 has no bounds")
    match ui.bounds(ctx, ui.id("Picture3")):
        Option.some as box:
            if not (near(box.value.width, 120.0) and near(box.value.height, 60.0)):
                fail(f"Picture3 (aspect ratio 2) is #{box.value.width}x#{box.value.height}, expected 120x60")
        Option.none:
            fail("Picture3 has no bounds")
    # The attached list's corner sits on the fourth blob's.
    match ui.bounds(ctx, ui.indexed("SidebarBlob", 4)):
        Option.some as blob:
            match ui.bounds(ctx, ui.id("Blob4Floating2")):
                Option.some as box:
                    if not (near(box.value.x, blob.value.x) and near(box.value.y, blob.value.y)):
                        fail(f"the attached list is at (#{box.value.x}, #{box.value.y}), the fourth blob at (#{blob.value.x}, #{blob.value.y})")
                Option.none:
                    fail("the attached list has no bounds")
        Option.none:
            fail("the fourth blob has no bounds")
    # The scrollbar thumb hangs off the main content's right edge, and the
    # drag moved both it and the content.
    match ui.bounds(ctx, ui.id("MainContent")):
        Option.some as main_box:
            match ui.bounds(ctx, ui.id("ScrollBarButton")):
                Option.some as thumb:
                    if not (near(
                        thumb.value.x + thumb.value.width, main_box.value.x + main_box.value.width
                    ) and near(thumb.value.width, 12.0)):
                        fail(f"the scrollbar thumb is at x #{thumb.value.x} (width #{thumb.value.width}); the main content ends at #{main_box.value.x + main_box.value.width}")
                    if not g_scrollbar_down or thumb.value.y + thumb.value.height / 2.0 <= g_thumb_after_wheel.y + 0.5:
                        fail(f"dragging the scrollbar moved the thumb from #{g_thumb_after_wheel.y} to #{thumb.value.y + thumb.value.height / 2.0}")
                Option.none:
                    fail("the scrollbar thumb has no bounds")
        Option.none:
            fail("the main content has no bounds")
    expect_fill(ctx, "the hovered scrollbar thumb", ui.id("ScrollBarButton"), 100.0, 100.0, 140.0, 150.0)
    match ui.scroll(ctx, ui.id("MainContent")):
        Option.some as data:
            if not (data.value.position.y < 0.0 and data.value.position.y < g_after_wheel - 1.0):
                fail(f"the scroll position is #{data.value.position.y} after the wheel (#{g_after_wheel}) and the drag; both should move it down")
        Option.none:
            fail("the main content has no scroll state")


function run(
    ctx: ui.Context,
    renderer: ref[clay_raylib.Renderer],
    resources: clay_raylib.Resources,
    frames: int,
) -> int:
    var index: int = 0
    let finite = frames > 0
    while not finite or index < frames:
        if finite:
            script_input(ctx, index)
        update_scrollbar(ctx)
        let status = create_layout(ctx)
        if status != ui.Status.MT_CLAY_OK:
            fail(f"frame #{index}: the layout failed (#{int<-status}): #{ui.error(ctx).text}")
            break
        rl.begin_drawing()
        rl.clear_background(rl.BLACK)
        let problems = renderer.draw(ctx, resources)
        rl.end_drawing()
        if problems != 0:
            fail(f"frame #{index}: #{renderer.diagnostics()}")
            break
        if finite:
            check_layout(ctx, index)
        index += 1
        if not finite:
            if rl.window_should_close():
                break
            poll_input()
    if finite and g_failures == 0:
        stdio.print_format(f"clay sidebar: OK (#{index} frames)\n")
        return 0
    if finite:
        stdio.print_format(f"clay sidebar: #{g_failures} failure(s)\n")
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
    rl.set_config_flags(rl.ConfigFlags.FLAG_WINDOW_RESIZABLE)
    rl.init_window(WINDOW_WIDTH, WINDOW_HEIGHT, "Clay - raylib renderer example")
    defer: rl.close_window()
    rl.set_target_fps(60)
    let codepoints = load_codepoints()
    defer: heap.release_bytes(unsafe: ptr[void]<-codepoints)
    let body_24 = rl.load_font_ex(f"#{resources_dir}/NotoSans-Regular-vietnamese.ttf", 48, codepoints, CODEPOINT_COUNT)
    let body_16 = rl.load_font_ex(f"#{resources_dir}/NotoSans-Regular-vietnamese.ttf", 32, codepoints, CODEPOINT_COUNT)
    if body_24.texture.id == 0 or body_16.texture.id == 0:
        stdio.print_format(f"clay sidebar: FAIL could not load fonts from #{resources_dir}\n")
        return 1
    rl.set_texture_filter(body_24.texture, rl.TextureFilter.TEXTURE_FILTER_BILINEAR)
    rl.set_texture_filter(body_16.texture, rl.TextureFilter.TEXTURE_FILTER_BILINEAR)
    g_fonts[FONT_ID_BODY_24] = body_24
    g_fonts[FONT_ID_BODY_16] = body_16
    let portrait = create_portrait()
    g_images[0] = clay_raylib.Image(key = KEY_PORTRAIT, texture = portrait)
    var resources = clay_raylib.Resources(fonts = g_fonts.as_span(), images = g_images.as_span())
    defer:
        rl.unload_texture(portrait)
        rl.unload_font(body_24)
        rl.unload_font(body_16)
    var renderer = clay_raylib.renderer()
    defer: renderer.release()
    match ui.create(ui.config(float<-rl.get_screen_width(), float<-rl.get_screen_height())):
        Result.failure as failed:
            stdio.print_format(f"clay sidebar: FAIL create reported #{int<-failed.error}\n")
            return 1
        Result.success as made:
            let ctx = made.value
            defer: ui.destroy(ctx)
            let installed = clay_raylib.set_fonts(ctx, ref_of(resources))
            if installed != ui.Status.MT_CLAY_OK:
                stdio.print_format(f"clay sidebar: FAIL set_fonts reported #{int<-installed}\n")
                return 1
            if frames <= 0:
                poll_input()
            let result = run(ctx, ref_of(renderer), resources, frames)
            match env.get("CLAY_SCREENSHOT"):
                Option.some as path:
                    let shot = rl.load_image_from_screen()
                    rl.export_image(shot, path.value)
                    rl.unload_image(shot)
                Option.none:
                    pass
            return result
    return 1

## The profile page's filler, as upstream.
const PROFILE_TEXT: str = "Profile Page one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen"
const FAUCIBUS_TEXT: str = "Faucibus purus in massa tempor nec. Nec ullamcorper sit amet risus nullam eget felis eget nunc. Diam vulputate ut pharetra sit amet aliquam id diam. Lacus suspendisse faucibus interdum posuere lorem. A diam sollicitudin tempor id. Amet massa vitae tortor condimentum lacinia. Aliquet nibh praesent tristique magna."
const SUSPENDISSE_TEXT: str = "Suspendisse in est ante in nibh. Amet venenatis urna cursus eget nunc scelerisque viverra. Elementum sagittis vitae et leo duis ut diam quam nulla. Enim nulla aliquet porttitor lacus. Pellentesque habitant morbi tristique senectus et. Facilisi nullam vehicula ipsum a arcu cursus vitae.\nSem fringilla ut morbi tincidunt. Euismod quis viverra nibh cras pulvinar mattis nunc sed. Velit sed ullamcorper morbi tincidunt ornare massa. Varius quam quisque id diam vel quam. Nulla pellentesque dignissim enim sit amet venenatis. Enim lobortis scelerisque fermentum dui faucibus in. Pretium viverra suspendisse potenti nullam ac tortor vitae. Lectus vestibulum mattis ullamcorper velit sed. Eget mauris pharetra et ultrices neque ornare aenean euismod elementum. Habitant morbi tristique senectus et. Integer vitae justo eget magna fermentum iaculis eu. Semper quis lectus nulla at volutpat diam. Enim praesent elementum facilisis leo. Massa vitae tortor condimentum lacinia quis vel."
const AMET_TEXT: str = "Amet cursus sit amet dictum sit amet justo donec. Et malesuada fames ac turpis egestas maecenas. A lacus vestibulum sed arcu non odio euismod lacinia. Gravida neque convallis a cras. Dui nunc mattis enim ut tellus elementum sagittis vitae et. Orci sagittis eu volutpat odio facilisis mauris. Neque gravida in fermentum et sollicitudin ac orci. Ultrices dui sapien eget mi proin sed libero. Euismod quis viverra nibh cras pulvinar mattis. Diam volutpat commodo sed egestas egestas. In fermentum posuere urna nec tincidunt praesent semper. Integer eget aliquet nibh praesent tristique magna.\nId cursus metus aliquam eleifend mi in. Sed pulvinar proin gravida hendrerit lectus a. Etiam tempor orci eu lobortis elementum nibh tellus. Nullam vehicula ipsum a arcu cursus vitae. Elit scelerisque mauris pellentesque pulvinar pellentesque habitant morbi tristique senectus. Condimentum lacinia quis vel eros donec ac odio. Mattis pellentesque id nibh tortor id aliquet lectus. Turpis egestas integer eget aliquet nibh praesent tristique. Porttitor massa id neque aliquam vestibulum morbi. Mauris commodo quis imperdiet massa tincidunt nunc pulvinar sapien et. Nunc scelerisque viverra mauris in aliquam sem fringilla. Suspendisse ultrices gravida dictum fusce ut placerat orci nulla.\nLacus laoreet non curabitur gravida arcu ac tortor dignissim. Urna nec tincidunt praesent semper feugiat nibh sed pulvinar. Tristique senectus et netus et malesuada fames ac. Nunc aliquet bibendum enim facilisis gravida. Egestas maecenas pharetra convallis posuere morbi leo urna molestie. Sapien nec sagittis aliquam malesuada bibendum arcu vitae elementum curabitur. Ac turpis egestas maecenas pharetra convallis posuere morbi leo urna. Viverra vitae congue eu consequat. Aliquet enim tortor at auctor urna. Ornare massa eget egestas purus viverra accumsan in nisl nisi. Elit pellentesque habitant morbi tristique senectus et netus et malesuada.\nSuspendisse ultrices gravida dictum fusce ut placerat orci nulla pellentesque. Lobortis feugiat vivamus at augue eget arcu. Vitae justo eget magna fermentum iaculis eu. Gravida rutrum quisque non tellus orci. Ipsum faucibus vitae aliquet nec. Nullam non nisi est sit amet. Nunc consequat interdum varius sit amet mattis vulputate enim. Sem fringilla ut morbi tincidunt augue interdum. Vitae purus faucibus ornare suspendisse. Massa tincidunt nunc pulvinar sapien et. Fringilla ut morbi tincidunt augue interdum velit euismod in. Donec massa sapien faucibus et. Est placerat in egestas erat imperdiet. Gravida rutrum quisque non tellus. Morbi non arcu risus quis varius quam quisque id diam. Habitant morbi tristique senectus et netus et malesuada fames ac. Eget lorem dolor sed viverra.\nOrnare massa eget egestas purus viverra. Varius vel pharetra vel turpis nunc eget lorem. Consectetur purus ut faucibus pulvinar elementum. Placerat in egestas erat imperdiet sed euismod nisi. Interdum velit euismod in pellentesque massa placerat duis ultricies lacus. Aliquam nulla facilisi cras fermentum odio eu. Est pellentesque elit ullamcorper dignissim cras tincidunt. Nunc sed id semper risus in hendrerit gravida rutrum. A pellentesque sit amet porttitor eget dolor morbi. Pellentesque habitant morbi tristique senectus et netus et malesuada fames. Nisl nunc mi ipsum faucibus vitae aliquet nec ullamcorper. Sed id semper risus in hendrerit gravida. Tincidunt praesent semper feugiat nibh. Aliquet lectus proin nibh nisl condimentum id venenatis a. Enim sit amet venenatis urna cursus eget. In egestas erat imperdiet sed euismod nisi porta lorem mollis. Lacinia quis vel eros donec ac odio tempor orci. Donec pretium vulputate sapien nec sagittis aliquam malesuada bibendum arcu. Erat pellentesque adipiscing commodo elit at.\nEgestas sed sed risus pretium quam vulputate. Vitae congue mauris rhoncus aenean vel elit scelerisque mauris pellentesque. Aliquam malesuada bibendum arcu vitae elementum. Congue mauris rhoncus aenean vel elit scelerisque mauris. Pellentesque dignissim enim sit amet venenatis urna cursus. Et malesuada fames ac turpis egestas sed tempus urna. Vel fringilla est ullamcorper eget nulla facilisi etiam dignissim. Nibh cras pulvinar mattis nunc sed blandit libero. Fringilla est ullamcorper eget nulla facilisi etiam dignissim. Aenean euismod elementum nisi quis eleifend quam adipiscing vitae proin. Mauris pharetra et ultrices neque ornare aenean euismod elementum. Ornare quam viverra orci sagittis eu. Odio ut sem nulla pharetra diam sit amet nisl suscipit. Ornare lectus sit amet est. Ullamcorper sit amet risus nullam eget. Tincidunt lobortis feugiat vivamus at augue eget arcu dictum.\nUrna nec tincidunt praesent semper feugiat nibh. Ut venenatis tellus in metus vulputate eu scelerisque felis. Cursus risus at ultrices mi tempus. In pellentesque massa placerat duis ultricies lacus sed turpis. Platea dictumst quisque sagittis purus. Cras adipiscing enim eu turpis egestas. Egestas sed tempus urna et pharetra pharetra. Netus et malesuada fames ac turpis egestas integer eget aliquet. Ac turpis egestas sed tempus. Sed lectus vestibulum mattis ullamcorper velit sed. Ante metus dictum at tempor commodo ullamcorper a. Augue neque gravida in fermentum et sollicitudin ac. Praesent semper feugiat nibh sed pulvinar proin gravida. Metus aliquam eleifend mi in nulla posuere sollicitudin aliquam ultrices. Neque gravida in fermentum et sollicitudin ac orci phasellus egestas.\nRidiculus mus mauris vitae ultricies. Morbi quis commodo odio aenean. Duis ultricies lacus sed turpis. Non pulvinar neque laoreet suspendisse interdum consectetur. Scelerisque eleifend donec pretium vulputate sapien nec sagittis aliquam. Volutpat est velit egestas dui id ornare arcu odio ut. Viverra tellus in hac habitasse platea dictumst vestibulum rhoncus est. Vestibulum lectus mauris ultrices eros. Sed blandit libero volutpat sed cras ornare. Id leo in vitae turpis massa sed elementum tempus. Gravida dictum fusce ut placerat orci nulla pellentesque. Pretium quam vulputate dignissim suspendisse in. Nisl suscipit adipiscing bibendum est ultricies integer quis auctor. Risus viverra adipiscing at in tellus. Turpis nunc eget lorem dolor sed viverra ipsum. Senectus et netus et malesuada fames ac. Habitasse platea dictumst vestibulum rhoncus est. Nunc sed id semper risus in hendrerit gravida. Felis eget velit aliquet sagittis id. Eget felis eget nunc lobortis.\nMaecenas pharetra convallis posuere morbi leo. Maecenas volutpat blandit aliquam etiam. A condimentum vitae sapien pellentesque habitant morbi tristique senectus et. Pulvinar mattis nunc sed blandit libero volutpat sed. Feugiat in ante metus dictum at tempor commodo ullamcorper. Vel pharetra vel turpis nunc eget lorem dolor. Est placerat in egestas erat imperdiet sed euismod. Quisque non tellus orci ac auctor augue mauris augue. Placerat vestibulum lectus mauris ultrices eros in cursus turpis. Enim nunc faucibus a pellentesque sit. Adipiscing vitae proin sagittis nisl. Iaculis at erat pellentesque adipiscing commodo elit at imperdiet. Aliquam sem fringilla ut morbi.\nArcu odio ut sem nulla pharetra diam sit amet nisl. Non diam phasellus vestibulum lorem sed. At erat pellentesque adipiscing commodo elit at. Lacus luctus accumsan tortor posuere ac ut consequat. Et malesuada fames ac turpis egestas integer. Tristique magna sit amet purus. A condimentum vitae sapien pellentesque habitant. Quis varius quam quisque id diam vel quam. Est ullamcorper eget nulla facilisi etiam dignissim diam quis. Augue interdum velit euismod in pellentesque massa. Elit scelerisque mauris pellentesque pulvinar pellentesque habitant. Vulputate eu scelerisque felis imperdiet. Nibh tellus molestie nunc non blandit massa. Velit euismod in pellentesque massa placerat. Sed cras ornare arcu dui. Ut sem viverra aliquet eget sit. Eu lobortis elementum nibh tellus molestie nunc non. Blandit libero volutpat sed cras ornare arcu dui vivamus.\nSit amet aliquam id diam maecenas. Amet risus nullam eget felis eget nunc lobortis mattis aliquam. Magna sit amet purus gravida. Egestas purus viverra accumsan in nisl nisi. Leo duis ut diam quam. Ante metus dictum at tempor commodo ullamcorper. Ac turpis egestas integer eget. Fames ac turpis egestas integer eget aliquet nibh. Sem integer vitae justo eget magna fermentum. Semper auctor neque vitae tempus quam pellentesque nec nam aliquam. Vestibulum mattis ullamcorper velit sed. Consectetur adipiscing elit duis tristique sollicitudin nibh. Massa id neque aliquam vestibulum morbi blandit cursus risus.\nCursus sit amet dictum sit amet justo donec enim diam. Egestas erat imperdiet sed euismod. Nullam vehicula ipsum a arcu cursus vitae congue mauris. Habitasse platea dictumst vestibulum rhoncus est pellentesque elit. Duis ultricies lacus sed turpis tincidunt id aliquet risus feugiat. Faucibus ornare suspendisse sed nisi lacus sed viverra. Pretium fusce id velit ut tortor pretium viverra. Fermentum odio eu feugiat pretium nibh ipsum consequat nisl vel. Senectus et netus et malesuada. Tellus pellentesque eu tincidunt tortor aliquam. Aenean sed adipiscing diam donec adipiscing tristique risus nec feugiat. Quis vel eros donec ac odio. Id interdum velit laoreet id donec ultrices tincidunt.\nMassa id neque aliquam vestibulum morbi blandit cursus risus at. Enim tortor at auctor urna nunc id cursus metus. Lorem ipsum dolor sit amet consectetur. At quis risus sed vulputate odio. Facilisis mauris sit amet massa vitae tortor condimentum lacinia quis. Et malesuada fames ac turpis egestas maecenas. Bibendum arcu vitae elementum curabitur vitae nunc sed velit dignissim. Viverra orci sagittis eu volutpat odio facilisis mauris. Adipiscing bibendum est ultricies integer quis auctor elit sed. Neque viverra justo nec ultrices dui sapien. Elementum nibh tellus molestie nunc non blandit massa enim. Euismod elementum nisi quis eleifend quam adipiscing vitae proin sagittis. Faucibus ornare suspendisse sed nisi. Quis viverra nibh cras pulvinar mattis nunc sed blandit. Tristique senectus et netus et. Magnis dis parturient montes nascetur ridiculus mus.\nDolor magna eget est lorem ipsum dolor. Nibh sit amet commodo nulla. Donec pretium vulputate sapien nec sagittis aliquam malesuada. Cras adipiscing enim eu turpis egestas pretium. Cras ornare arcu dui vivamus arcu felis bibendum ut tristique. Mus mauris vitae ultricies leo integer. In nulla posuere sollicitudin aliquam ultrices sagittis orci. Quis hendrerit dolor magna eget. Nisl tincidunt eget nullam non. Vitae congue eu consequat ac felis donec et odio. Vivamus at augue eget arcu dictum varius duis at. Ornare quam viverra orci sagittis.\nErat nam at lectus urna duis convallis. Massa placerat duis ultricies lacus sed turpis tincidunt id aliquet. Est ullamcorper eget nulla facilisi etiam dignissim diam. Arcu vitae elementum curabitur vitae nunc sed velit dignissim sodales. Tortor vitae purus faucibus ornare suspendisse sed nisi lacus. Neque viverra justo nec ultrices dui sapien eget mi proin. Viverra accumsan in nisl nisi scelerisque eu ultrices. Consequat interdum varius sit amet mattis. In aliquam sem fringilla ut morbi. Eget arcu dictum varius duis at. Nulla aliquet porttitor lacus luctus accumsan tortor posuere. Arcu bibendum at varius vel pharetra vel turpis. Hac habitasse platea dictumst quisque sagittis purus sit amet. Sapien eget mi proin sed libero enim sed. Quam elementum pulvinar etiam non quam lacus suspendisse faucibus interdum. Semper viverra nam libero justo. Fusce ut placerat orci nulla pellentesque dignissim enim sit amet. Et malesuada fames ac turpis egestas maecenas pharetra convallis posuere.\nTurpis egestas sed tempus urna et pharetra pharetra massa. Gravida in fermentum et sollicitudin ac orci phasellus. Ornare suspendisse sed nisi lacus sed viverra tellus in. Fames ac turpis egestas maecenas pharetra convallis posuere. Mi proin sed libero enim sed faucibus turpis. Sit amet mauris commodo quis imperdiet massa tincidunt nunc. Ut etiam sit amet nisl purus in mollis nunc. Habitasse platea dictumst quisque sagittis purus sit amet volutpat consequat. Eget aliquet nibh praesent tristique magna. Sit amet est placerat in egestas erat. Commodo sed egestas egestas fringilla. Enim nulla aliquet porttitor lacus luctus accumsan tortor posuere ac. Et molestie ac feugiat sed lectus vestibulum mattis ullamcorper. Dignissim convallis aenean et tortor at risus viverra. Morbi blandit cursus risus at ultrices mi. Ac turpis egestas integer eget aliquet nibh praesent tristique magna.\nVolutpat sed cras ornare arcu dui. Egestas erat imperdiet sed euismod nisi porta lorem mollis aliquam. Viverra justo nec ultrices dui sapien. Amet risus nullam eget felis eget nunc lobortis. Metus aliquam eleifend mi in. Ut eu sem integer vitae. Auctor elit sed vulputate mi sit amet. Nisl nisi scelerisque eu ultrices. Dictum fusce ut placerat orci nulla. Pellentesque habitant morbi tristique senectus et. Auctor elit sed vulputate mi sit. Tincidunt arcu non sodales neque. Mi in nulla posuere sollicitudin aliquam. Morbi non arcu risus quis varius quam quisque id diam. Cras adipiscing enim eu turpis egestas pretium aenean pharetra magna. At auctor urna nunc id cursus metus aliquam. Mauris a diam maecenas sed enim ut sem viverra. Nunc scelerisque viverra mauris in. In iaculis nunc sed augue lacus viverra vitae congue eu. Volutpat blandit aliquam etiam erat velit scelerisque in dictum non."
