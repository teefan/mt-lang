## std.clay — Clay layout for Milk Tea, headless.
##
## Clay (https://github.com/nicbarker/clay, pinned in
## config/upstream_versions.yml) computes a frame's layout.  Drawing is left to
## a renderer: std.clay.raylib or std.clay.sdl3.  One frame is
##
##     ui.begin_frame(ctx, input)
##     ui.open(ctx, ui.id("sidebar"), column_style)
##     ui.text(ctx, "Heading", heading)
##     ui.hovered(ctx)
##     ui.close(ctx)
##     ui.end_frame(ctx)
##     renderer.draw(ctx, resources)
##
## One context is live per process; `create` rejects a second owner.  Every
## building call returns a Status, and one failure discards the whole frame:
## the first error sticks, the later calls report MT_CLAY_ERROR_FRAME_FAILED,
## and no partial command can be read, so checking `end_frame` alone is sound.
## `error` returns that first error with its diagnostic.
##
## Hit testing answers from the previous completed layout.  On a context's
## first frame nothing has been laid out yet, so `hovered` and `pointer_over`
## are false and the bounds/scroll queries find nothing; from the second frame
## on they describe where the elements were last frame.  Positions are layout
## pixels from the viewport's top-left corner.
##
## Colours are four 0..255 floats in Clay's convention.  Sizes are floats in
## layout pixels; paddings, gaps, border widths and font metrics are whole
## pixels.  Nothing here retains a borrowed `str`: element names and text are
## copied when the call is made.

import std.c.clay as c
import std.mem.scratch as scratch
import std.str as strlib

## Measures one text slice for Clay.  `bytes` holds exactly `length` bytes and
## is not NUL-terminated.  Write the slice's size to `out_size`; its width is
## the pen advance *including* one trailing `letter_spacing`, because Clay
## subtracts one per line.  `user` is the pointer given to `set_measure`.  A
## free function of this type; it must not call back into std.clay.
public type Measure = c.MtClayMeasure

public type Status = c.MtClayStatus
public type ErrorKind = c.MtClayErrorKind
public type CommandKind = c.MtClayCommandKind
public type State = c.MtClayState
public type AbiRecord = c.MtClayAbiRecord
public type FieldType = c.MtClayFieldType
public type AbiLayout = c.MtClayAbiLayout

public type Vec2 = c.MtClayVec2
public type Size = c.MtClaySize
public type Rect = c.MtClayRect
public type Color = c.MtClayColor

public enum SizingMode: ubyte
    fit = 0
    grow = 1
    percent = 2
    fixed = 3

public enum Direction: ubyte
    left_to_right = 0
    top_to_bottom = 1

public enum Alignment: ubyte
    start = 0
    center = 1
    end = 2

public enum Wrap: ubyte
    words = 0
    newlines = 1
    none = 2

## The pointer's state for this frame.  `pressed_this_frame` and
## `released_this_frame` are edges Clay derives by comparing this frame's held
## state with the previous frame's; `Input.pointer_down` is only the held state.
public enum Pointer: ubyte
    released = 0
    pressed_this_frame = 1
    pressed = 2
    released_this_frame = 3

## What a floating element is anchored to.
public enum AttachTo: ubyte
    none = 0
    parent = 1
    element = 2
    root = 3

## One of nine anchor points, on a floating element and on its anchor.
public enum AttachPoint: ubyte
    left_top = 0
    left_center = 1
    left_bottom = 2
    center_top = 3
    center_center = 4
    center_bottom = 5
    right_top = 6
    right_center = 7
    right_bottom = 8

## One axis of an element's size.  `min` 0 means no lower bound and `max` 0
## means unbounded, as in Clay.
public struct Sizing:
    mode: SizingMode
    min: float
    max: float
    ## Fraction of the parent's content box, 0..1; only for SizingMode.percent.
    percent: float

public struct Padding:
    left: int
    right: int
    top: int
    bottom: int

## Border widths in pixels.  `between_children` draws dividers between an
## element's children along its layout direction.
public struct Border:
    left: int
    right: int
    top: int
    bottom: int
    between_children: int

## Takes an element out of the normal flow.  `element_point` on the element is
## placed on `parent_point` on the anchor, moved by `offset`; the element then
## no longer affects its siblings' position or size.  `z_index` orders
## floating elements and everything inside them.  `pointer_passthrough` lets
## hover and clicks reach the elements behind; `clip_to_parent` clips to the
## anchor's clip rectangle instead of the hierarchical parent's.
public struct Floating:
    attach_to: AttachTo
    element_point: AttachPoint
    parent_point: AttachPoint
    offset: Vec2
    z_index: int
    ## The anchor, read only when attach_to is AttachTo.element.
    parent: Id
    pointer_passthrough: bool
    clip_to_parent: bool

## An element declaration.  Start from `style`, `column` or `root_style` and
## change what you need.  `background` fills the element while its alpha is
## above 0; on an image element with alpha 0 it is the image's tint.
## `image_key` is a number the renderer maps to a texture (0 for none);
## `user_data` is carried to the element's commands untouched.
## `clip_horizontal`/`clip_vertical` make the element a scroll container on
## those axes.  `aspect_ratio` 0 keeps Clay's sizing, otherwise it is the
## element's width divided by its height.
public struct Style:
    width: Sizing
    height: Sizing
    direction: Direction
    ## Gap between children, in pixels.
    gap: int
    padding: Padding
    align_x: Alignment
    align_y: Alignment
    background: Color
    border_color: Color
    border: Border
    ## One radius for all four corners.
    corner_radius: float
    image_key: uint
    user_data: uint
    clip_horizontal: bool
    clip_vertical: bool
    aspect_ratio: float
    floating: Floating

## Start from `text_style`.  `font_id` selects a renderer font.  `line_height`
## 0 uses the measured height.  `align` places each line inside the text
## element's bounds.
public struct TextStyle:
    color: Color
    font_id: int
    font_size: int
    letter_spacing: int
    line_height: int
    align: Alignment
    wrap: Wrap
    user_data: uint

## Names an element.  `indexed` selects the repeated-row hash used for lists,
## so `indexed("row", i)` is a different element for every `i`.
public struct Id:
    name: str
    index: uint
    indexed: bool

## One frame's input.  `viewport` is the layout's size; `pointer` is in the
## same pixels (outside the viewport means no hover).  `wheel` is this frame's
## scroll delta and `dt` the seconds since the previous frame.
public struct Input:
    viewport: Size
    pointer: Vec2
    pointer_down: bool
    wheel: Vec2
    dt: float
    ## Lets a press-and-drag scroll the container under the pointer.
    drag_scrolling: bool

## Context limits.  Zero selects each default: 8192 elements, 16384 measured
## words, a 1 MiB frame store and exactly Clay's minimum arena.
public struct Config:
    width: float
    height: float
    max_elements: int
    max_words: int
    frame_bytes: uint
    arena_bytes: uint

## The process's single Clay context.  A copy is safe: every call is checked
## against the live owner, so a stale copy reports MT_CLAY_ERROR_NOT_OWNER
## instead of touching freed memory.
public struct Context:
    raw: ptr[c.MtClayContext]

## Scroll state of a container, from the last completed layout.
public struct Scroll:
    ## Offset of the content inside the container; 0 or negative on each axis.
    position: Vec2
    container: Size
    content: Size
    horizontal: bool
    vertical: bool

## One render command.  Only the fields named for the kind are meaningful.
##
##   rectangle   bounds, color, corner_radius
##   border      bounds, color, corner_radius, border
##   text        bounds, color, text_length (+ command_text), font_id,
##               font_size, letter_spacing, line_height
##   image       bounds, color (tint; all zero means untinted), corner_radius,
##               image_key
##   scissor_start / scissor_end   bounds, clip_horizontal, clip_vertical
##   custom      bounds, color, corner_radius, image_key (the custom key)
##
## `z_index` is the floating element's z order (0 outside one), `user_data`
## the element's, and `index` the command's position in the frame.
public struct Command:
    index: int
    kind: CommandKind
    ## Clay's own command number when kind is MT_CLAY_COMMAND_UNKNOWN.
    raw_kind: int
    id: uint
    z_index: int
    user_data: uint
    generation: uint
    bounds: Rect
    color: Color
    border: Border
    corner_radius: float
    image_key: uint
    text_length: int
    font_id: int
    font_size: int
    letter_spacing: int
    line_height: int
    clip_horizontal: bool
    clip_vertical: bool

## The first error of a failed frame.  `clay_kind` is set when `code` is
## MT_CLAY_ERROR_CLAY.  `text` is scratch-backed: read it before the thread's
## scratch is reset.
public struct Error:
    code: Status
    clay_kind: ErrorKind
    text: str

## ── values ──────────────────────────────────────────────────────────────────

public function point(x: float, y: float) -> Vec2:
    return c.MtClayVec2(x = x, y = y)


public function size(width: float, height: float) -> Size:
    return c.MtClaySize(width = width, height = height)


public function rect(x: float, y: float, width: float, height: float) -> Rect:
    return c.MtClayRect(x = x, y = y, width = width, height = height)


## A colour with 0..255 channels.
public function rgba(r: float, g: float, b: float, a: float = 255.0) -> Color:
    return c.MtClayColor(r = r, g = g, b = b, a = a)


public function transparent() -> Color:
    return c.MtClayColor(r = 0.0, g = 0.0, b = 0.0, a = 0.0)


## An image's tint.  Clay hands an image element's background colour to the
## renderer as the tint, and only while its alpha is 0; with an alpha above 0
## it also draws the rectangle over the image, which `open` rejects.
public function tint(r: float, g: float, b: float) -> Color:
    return c.MtClayColor(r = r, g = g, b = b, a = 0.0)


## Size to the content, within `min` and `max` (0 leaves Clay's bound open).
public function fit(min: float = 0.0, max: float = 0.0) -> Sizing:
    return Sizing(mode = SizingMode.fit, min = min, max = max, percent = 0.0)


## Take the parent's remaining space, within `min` and `max` (0 leaves Clay's
## bound open).
public function grow(min: float = 0.0, max: float = 0.0) -> Sizing:
    return Sizing(mode = SizingMode.grow, min = min, max = max, percent = 0.0)


## Exactly `pixels`.
public function fixed(pixels: float) -> Sizing:
    return Sizing(mode = SizingMode.fixed, min = pixels, max = 0.0, percent = 0.0)


## A fraction (0..1) of the parent's content box.
public function percent(fraction: float) -> Sizing:
    return Sizing(mode = SizingMode.percent, min = 0.0, max = 0.0, percent = fraction)


public function padding(all: int) -> Padding:
    return Padding(left = all, right = all, top = all, bottom = all)


public function padding_sides(left: int, right: int, top: int, bottom: int) -> Padding:
    return Padding(left = left, right = right, top = top, bottom = bottom)


public function border(all: int) -> Border:
    return Border(left = all, right = all, top = all, bottom = all, between_children = 0)


public function border_sides(left: int, right: int, top: int, bottom: int, between_children: int = 0) -> Border:
    return Border(left = left, right = right, top = top, bottom = bottom, between_children = between_children)


## A left-to-right row sized to its content.
public function style() -> Style:
    return base_style(Direction.left_to_right, fit(), fit())


## A top-to-bottom column sized to its content.
public function column() -> Style:
    return base_style(Direction.top_to_bottom, fit(), fit())


## Fills the viewport: the style for a frame's outermost element.
public function root_style() -> Style:
    return base_style(Direction.left_to_right, grow(), grow())


## A floating element kept in the normal flow's place: change `attach_to`
## to anchor it.
public function floating() -> Floating:
    return Floating(
        attach_to = AttachTo.none,
        element_point = AttachPoint.left_top,
        parent_point = AttachPoint.left_top,
        offset = point(0.0, 0.0),
        z_index = 0,
        parent = Id(name = "", index = 0, indexed = false),
        pointer_passthrough = false,
        clip_to_parent = false,
    )


## White text at 16 px in the renderer's first font, wrapped at words.
public function text_style() -> TextStyle:
    return TextStyle(
        color = rgba(255.0, 255.0, 255.0),
        font_id = 0,
        font_size = 16,
        letter_spacing = 0,
        line_height = 0,
        align = Alignment.start,
        wrap = Wrap.words,
        user_data = 0,
    )


public function id(name: str) -> Id:
    return Id(name = name, index = 0, indexed = false)


public function indexed(name: str, index: uint) -> Id:
    return Id(name = name, index = index, indexed = true)


## A frame's input for a `width` x `height` viewport, with the pointer outside
## it and nothing held.
public function input(width: float, height: float) -> Input:
    return Input(
        viewport = size(width, height),
        pointer = point(-1.0, -1.0),
        pointer_down = false,
        wheel = point(0.0, 0.0),
        dt = 0.0,
        drag_scrolling = false,
    )


public function config(width: float, height: float) -> Config:
    return Config(width = width, height = height, max_elements = 0, max_words = 0, frame_bytes = 0, arena_bytes = 0)


function base_style(direction: Direction, width: Sizing, height: Sizing) -> Style:
    return Style(
        width = width,
        height = height,
        direction = direction,
        gap = 0,
        padding = padding(0),
        align_x = Alignment.start,
        align_y = Alignment.start,
        background = transparent(),
        border_color = rgba(0.0, 0.0, 0.0),
        border = border(0),
        corner_radius = 0.0,
        image_key = 0,
        user_data = 0,
        clip_horizontal = false,
        clip_vertical = false,
        aspect_ratio = 0.0,
        floating = floating(),
    )

## ── lifecycle ───────────────────────────────────────────────────────────────

## Bytes Clay needs for limits of `max_elements` elements and `max_words`
## measured words (0 selects each default).  Fails with
## MT_CLAY_ERROR_ALREADY_OWNED while a context is live.
public function min_arena_bytes(max_elements: int = 0, max_words: int = 0) -> Result[uint, Status]:
    var bytes: uint = 0
    let status = c.mt_clay_min_arena_bytes(max_elements, max_words, ptr_of(bytes))
    if status != c.MtClayStatus.MT_CLAY_OK:
        return Result[uint, Status].failure(error = c.MtClayStatus<-status)
    return Result[uint, Status].success(value = bytes)


## Creates the process's single Clay context.
public function create(config: Config) -> Result[Context, Status]:
    var raw_config = c.MtClayConfig(
        width = config.width,
        height = config.height,
        max_elements = config.max_elements,
        max_words = config.max_words,
        frame_bytes = config.frame_bytes,
        arena_bytes = config.arena_bytes,
    )
    var raw: ptr[c.MtClayContext] = zero[ptr[c.MtClayContext]]
    let status = c.mt_clay_create(ptr_of(raw_config), ptr_of(raw))
    if status != c.MtClayStatus.MT_CLAY_OK:
        return Result[Context, Status].failure(error = c.MtClayStatus<-status)
    return Result[Context, Status].success(value = Context(raw = raw))


## Releases the context.  Valid from any state, and harmless on a stale copy.
public function destroy(ctx: Context) -> Status:
    return status_of(c.mt_clay_destroy(ctx.raw))


## The context's lifecycle state: ready, building, commands, or failed.
public function state(ctx: Context) -> Option[State]:
    var current: int = 0
    if c.mt_clay_state(ctx.raw, ptr_of(current)) != c.MtClayStatus.MT_CLAY_OK:
        return Option[State].none
    return Option[State].some(value = c.MtClayState<-current)


## Installs the text measure callback.  Replaces any earlier one and drops
## every cached measurement.
public function set_measure(ctx: Context, measure: Measure, user: ptr[void]?= null) -> Status:
    return status_of(c.mt_clay_set_measure(ctx.raw, measure, user))


## Drops every cached measurement.  Call after replacing a font.
public function reset_measure_cache(ctx: Context) -> Status:
    return status_of(c.mt_clay_reset_measure_cache(ctx.raw))

## ── frames ──────────────────────────────────────────────────────────────────

## Starts a frame.  Pointer state and scrolling are applied against the
## previous layout before the new one begins.
public function begin_frame(ctx: Context, input: Input) -> Status:
    var raw = c.MtClayInput(
        viewport = input.viewport,
        pointer = input.pointer,
        wheel = input.wheel,
        dt = input.dt,
        pointer_down = (if input.pointer_down: 1 else: 0),
        drag_scrolling = (if input.drag_scrolling: 1 else: 0),
    )
    return status_of(c.mt_clay_begin(ctx.raw, ptr_of(raw)))


## Opens the element named `id`.  Every open needs one `close`.
public function open(ctx: Context, id: Id, style: Style) -> Status:
    var element: c.MtClayElement
    c.mt_clay_element_init(ptr_of(element))
    let problem = style_problem(style)
    if problem.len > 0:
        return reject(ctx, problem)
    fill_element(ptr_of(element), style)
    var raw_id = raw_id_of(id)
    return status_of(c.mt_clay_open_id(ctx.raw, ptr_of(element), ptr_of(raw_id)))


## Opens an element without a name.  It cannot be queried later.
public function open_anonymous(ctx: Context, style: Style) -> Status:
    var element: c.MtClayElement
    c.mt_clay_element_init(ptr_of(element))
    let problem = style_problem(style)
    if problem.len > 0:
        return reject(ctx, problem)
    fill_element(ptr_of(element), style)
    return status_of(c.mt_clay_open(ctx.raw, ptr_of(element)))


## Closes the innermost open element.
public function close(ctx: Context) -> Status:
    return status_of(c.mt_clay_close(ctx.raw))


## Declares a line of text as a child of the open element.  An embedded NUL is
## rejected; empty text declares nothing.
public function text(ctx: Context, value: str, style: TextStyle) -> Status:
    var raw: c.MtClayTextStyle
    c.mt_clay_text_style_init(ptr_of(raw))
    if (
        not fits_u16(style.font_id)
        or style.font_size < 1
        or not fits_u16(style.font_size)
        or not fits_u16(style.letter_spacing)
        or not fits_u16(style.line_height)
    ):
        return reject(
            ctx, "font_id, font_size (1..65535), letter_spacing and line_height must be whole pixels in 0..65535"
        )
    raw.color = style.color
    raw.font_id = ushort<-style.font_id
    raw.font_size = ushort<-style.font_size
    raw.letter_spacing = ushort<-style.letter_spacing
    raw.line_height = ushort<-style.line_height
    raw.wrap = ubyte<-style.wrap
    raw.align = ubyte<-style.align
    raw.user_data = style.user_data
    let bytes = strlib.as_byte_span(value)
    return status_of(c.mt_clay_text(ctx.raw, bytes.data, int<-bytes.len, ptr_of(raw)))


## True while the pointer is over the innermost open element, judged against
## the previous layout.
public function hovered(ctx: Context) -> bool:
    var over: int = 0
    if c.mt_clay_hovered(ctx.raw, ptr_of(over)) != c.MtClayStatus.MT_CLAY_OK:
        return false
    return over != 0


## Finishes the layout: every element opened since `begin_frame` must be
## closed.  The commands can then be read until the next `begin_frame`.  A
## failed frame's end reports the frame's first error (`error` has its text);
## outside a frame it is MT_CLAY_ERROR_WRONG_STATE.
public function end_frame(ctx: Context) -> Status:
    return status_of(c.mt_clay_end(ctx.raw))

## ── queries (from the previous completed layout) ────────────────────────────

## True when the pointer is over the named element.
public function pointer_over(ctx: Context, id: Id) -> bool:
    var raw_id = raw_id_of(id)
    var over: int = 0
    if c.mt_clay_pointer_over(ctx.raw, ptr_of(raw_id), ptr_of(over)) != c.MtClayStatus.MT_CLAY_OK:
        return false
    return over != 0


## Bounds of the named element, or none when it was not in the last layout.
public function bounds(ctx: Context, id: Id) -> Option[Rect]:
    var raw_id = raw_id_of(id)
    var box = rect(0.0, 0.0, 0.0, 0.0)
    var found: int = 0
    let status = c.mt_clay_bounds(ctx.raw, ptr_of(raw_id), ptr_of(box), ptr_of(found))
    if status != c.MtClayStatus.MT_CLAY_OK or found == 0:
        return Option[Rect].none
    return Option[Rect].some(value = box)


## Scroll state of the named container, or none when it was not in the last
## layout.
public function scroll(ctx: Context, id: Id) -> Option[Scroll]:
    var raw_id = raw_id_of(id)
    var raw: c.MtClayScroll
    var found: int = 0
    let status = c.mt_clay_scroll(ctx.raw, ptr_of(raw_id), ptr_of(raw), ptr_of(found))
    if status != c.MtClayStatus.MT_CLAY_OK or found == 0:
        return Option[Scroll].none
    return Option[Scroll].some(value = Scroll(
        position = raw.position,
        container = raw.container,
        content = raw.content,
        horizontal = raw.horizontal != 0,
        vertical = raw.vertical != 0,
    ))


## Sets the scroll position of the named container; Clay clamps it on the next
## `begin_frame`.  Set it before `begin_frame` to move the content in that
## frame.  False when the container was not in the last layout.
public function set_scroll(ctx: Context, id: Id, position: Vec2) -> bool:
    var raw_id = raw_id_of(id)
    var found: int = 0
    let status = c.mt_clay_set_scroll(ctx.raw, ptr_of(raw_id), position, ptr_of(found))
    return status == c.MtClayStatus.MT_CLAY_OK and found != 0


public function pointer_state(ctx: Context) -> Pointer:
    var current: int = 0
    if c.mt_clay_pointer_state(ctx.raw, ptr_of(current)) != c.MtClayStatus.MT_CLAY_OK:
        return Pointer.released
    return Pointer<-current


## The viewport size the previous layout used.
public function layout_size(ctx: Context) -> Size:
    var viewport = size(0.0, 0.0)
    c.mt_clay_layout_size(ctx.raw, ptr_of(viewport))
    return viewport

## ── commands (after end_frame, until the next begin_frame) ──────────────────

public function command_count(ctx: Context) -> int:
    var count: int = 0
    if c.mt_clay_command_count(ctx.raw, ptr_of(count)) != c.MtClayStatus.MT_CLAY_OK:
        return 0
    return count


## The command at `index`, or none when there is no completed frame or the
## index is out of range.
public function command_at(ctx: Context, index: int) -> Option[Command]:
    var raw: c.MtClayCommand
    c.mt_clay_command_init(ptr_of(raw))
    if c.mt_clay_command_at(ctx.raw, index, ptr_of(raw)) != c.MtClayStatus.MT_CLAY_OK:
        return Option[Command].none
    return Option[Command].some(value = Command(
        index = index,
        kind = c.MtClayCommandKind<-raw.kind,
        raw_kind = raw.raw_kind,
        id = raw.id,
        z_index = raw.z_index,
        user_data = raw.user_data,
        generation = raw.generation,
        bounds = raw.bounds,
        color = raw.color,
        border = Border(
            left = int<-raw.border.left,
            right = int<-raw.border.right,
            top = int<-raw.border.top,
            bottom = int<-raw.border.bottom,
            between_children = int<-raw.border.between_children),
        corner_radius = raw.corner_radius,
        image_key = raw.image_key,
        text_length = raw.text_length,
        font_id = int<-raw.font_id,
        font_size = int<-raw.font_size,
        letter_spacing = int<-raw.letter_spacing,
        line_height = int<-raw.line_height,
        clip_horizontal = raw.clip_horizontal != 0,
        clip_vertical = raw.clip_vertical != 0,
    ))


## Exactly the bytes of a text command, in the frame's own encoding (UTF-8 in,
## UTF-8 out).  Scratch-backed: copy or draw it before the scratch is reset.
## Empty for anything that is not a text command.
public function command_text(ctx: Context, command: Command) -> str:
    var length: int = 0
    if c.mt_clay_command_text(ctx.raw, command.index, null, 0, ptr_of(length)) != c.MtClayStatus.MT_CLAY_OK:
        return ""
    # The first FFI call writes the required byte count through the out pointer.
    # lint: ignore(constant-condition)
    if length <= 0:
        return ""
    let buffer = scratch.alloc_bytes(ptr_uint<-length, 1) else:
        return ""
    unsafe:
        if c.mt_clay_command_text(
            ctx.raw, command.index, ptr[ubyte]<-buffer, length, ptr_of(length)
        ) != c.MtClayStatus.MT_CLAY_OK:
            return ""
        return str(data = ptr[char]<-buffer, len = ptr_uint<-length)


## The frame the commands belong to; it advances on every `begin_frame`.
public function generation(ctx: Context) -> uint:
    var current: uint = 0
    c.mt_clay_generation(ctx.raw, ptr_of(current))
    return current


## The first error of the failed frame, or MT_CLAY_OK codes when none failed.
public function error(ctx: Context) -> Error:
    var code: int = 0
    var kind: int = 0
    var length: int = 0
    c.mt_clay_error(ctx.raw, ptr_of(code), ptr_of(kind))
    c.mt_clay_error_text(ctx.raw, null, 0, ptr_of(length))
    var message: str = ""
    if length > 0:
        let buffer = scratch.alloc_bytes(ptr_uint<-length, 1)
        if buffer != null:
            unsafe:
                if c.mt_clay_error_text(
                    ctx.raw, ptr[ubyte]<-buffer, length, ptr_of(length)
                ) == c.MtClayStatus.MT_CLAY_OK:
                    message = str(data = ptr[char]<-buffer, len = ptr_uint<-length)
    return Error(code = c.MtClayStatus<-code, clay_kind = c.MtClayErrorKind<-kind, text = message)


## C's size, alignment, field offsets and field types of one record, for
## callers that mirror the ABI.
public function abi_layout(record: AbiRecord) -> Option[AbiLayout]:
    var layout: c.MtClayAbiLayout
    if c.mt_clay_abi_layout(int<-record, ptr_of(layout)) != c.MtClayStatus.MT_CLAY_OK:
        return Option[AbiLayout].none
    return Option[AbiLayout].some(value = layout)

## ── narrowing ───────────────────────────────────────────────────────────────

function status_of(code: int) -> Status:
    return c.MtClayStatus<-code


function fits_u16(value: int) -> bool:
    return value >= 0 and value <= 65535


## Fails the frame with a diagnostic of this module's own.
function reject(ctx: Context, message: str) -> Status:
    let bytes = strlib.as_byte_span(message)
    return status_of(c.mt_clay_fail(ctx.raw, bytes.data, int<-bytes.len))


function raw_id_of(id: Id) -> c.MtClayId:
    let name = strlib.as_byte_span(id.name)
    return c.MtClayId(
        name = name.data,
        name_length = int<-name.len,
        index = id.index,
        indexed = (if id.indexed: 1 else: 0),
    )


## The diagnostic that rejects `style`, or "" when it can be narrowed.  The
## C adapter checks the float fields; what it cannot see is a value that no
## longer fits after narrowing, nor what a renderer is able to draw.
function style_problem(style: Style) -> str:
    if not fits_u16(style.gap) or not padding_fits(style.padding) or not border_fits(style.border):
        return "padding, gap and border widths must be whole pixels in 0..65535"
    if style.floating.attach_to != AttachTo.none and (
        style.floating.z_index < -32768 or style.floating.z_index > 32767
    ):
        return "a floating element's z_index must be in -32768..32767"
    if style.image_key != 0 and style.background.a > 0.0:
        return "an image element cannot also have a background with alpha above 0: Clay would draw it over the image (use tint for a tint)"
    if style.corner_radius > 0.0:
        if style.image_key != 0:
            return "a rounded image is not supported: corner_radius must be 0 on an image element"
        if style.border.left > 0 or style.border.right > 0 or style.border.top > 0 or style.border.bottom > 0:
            if not (style.border.left == style.border.right and style.border.left == style.border.top and style.border.left == style.border.bottom):
                return "a rounded border needs four equal widths"
            if float<-style.border.left > style.corner_radius:
                return "a rounded border needs a corner radius of at least its width"
    return ""


function padding_fits(value: Padding) -> bool:
    return fits_u16(value.left) and fits_u16(value.right) and fits_u16(value.top) and fits_u16(value.bottom)


function border_fits(value: Border) -> bool:
    return (
        fits_u16(value.left)
        and fits_u16(value.right)
        and fits_u16(value.top)
        and fits_u16(value.bottom)
        and fits_u16(value.between_children)
    )


## Narrows a style the checks above accepted.  Clay's zero min/max is kept as
## it is: 0 means no lower bound or unbounded.
function fill_element(element: ptr[c.MtClayElement], style: Style) -> void:
    unsafe:
        read(element).width = c.MtClaySizing(
            mode = int<-style.width.mode, min = style.width.min, max = style.width.max, percent = style.width.percent
        )
        read(element).height = c.MtClaySizing(
            mode = int<-style.height.mode,
            min = style.height.min,
            max = style.height.max,
            percent = style.height.percent,
        )
        read(element).direction = ubyte<-style.direction
        read(element).child_gap = ushort<-style.gap
        read(element).padding = c.MtClayPadding(
            left = ushort<-style.padding.left,
            right = ushort<-style.padding.right,
            top = ushort<-style.padding.top,
            bottom = ushort<-style.padding.bottom,
        )
        read(element).align_x = ubyte<-style.align_x
        read(element).align_y = ubyte<-style.align_y
        read(element).background = style.background
        read(element).border_color = style.border_color
        read(element).border = c.MtClayBorder(
            left = ushort<-style.border.left,
            right = ushort<-style.border.right,
            top = ushort<-style.border.top,
            bottom = ushort<-style.border.bottom,
            between_children = ushort<-style.border.between_children,
        )
        read(element).corner_radius = style.corner_radius
        read(element).image_key = style.image_key
        read(element).user_data = style.user_data
        read(element).clip_horizontal = (if style.clip_horizontal: 1 else: 0)
        read(element).clip_vertical = (if style.clip_vertical: 1 else: 0)
        read(element).aspect_ratio = style.aspect_ratio
        read(element).attach_to = ubyte<-style.floating.attach_to
        read(element).attach_element = ubyte<-style.floating.element_point
        read(element).attach_parent = ubyte<-style.floating.parent_point
        read(element).pointer_passthrough = (if style.floating.pointer_passthrough: 1 else: 0)
        read(element).clip_to_parent = (if style.floating.clip_to_parent: 1 else: 0)
        read(element).z_index = short<-style.floating.z_index
        read(element).attach_offset = style.floating.offset
        read(element).parent = raw_id_of(style.floating.parent)
