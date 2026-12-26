## std.clay.raylib — draw std.clay frames with raylib.
##
## The caller owns the window: input polling, `begin_drawing`/`end_drawing`,
## the clear colour, the fonts and the textures.  `draw` runs between
## `begin_drawing` and `end_drawing` with the default 2D camera and no blend
## mode, shader or scissor active, and leaves scissor mode off.  raylib keeps
## one scissor rectangle and no stack, so the renderer keeps its own: each
## scissor command is intersected with its parent, and the parent is restored
## on the matching end.
##
## Positions are the viewport's pixels.  Pass `get_screen_width()` and
## `get_screen_height()` to `std.clay.begin_frame` and the layout, the mouse
## and the drawing share one space on high-DPI displays too.
##
## Text is measured by `measure` and drawn with `draw_text_ex` from the same
## font, so a line is exactly as wide as it was laid out: per codepoint the
## glyph's advance scaled to the font size, plus one letter spacing (Clay
## subtracts the trailing one).  A codepoint the font lacks advances like
## raylib's '?' fallback and is drawn as '?'.  There is no shaping: each
## codepoint maps to one glyph, so text must be precomposed (NFC) — "Tiếng
## Việt" with its tone marks as single codepoints, not a base letter plus a
## combining mark.

import std.clay as ui
import std.encoding as encoding
import std.mem.heap as heap
import std.mem.scratch as scratch
import std.raylib as rl
import std.string as string
import std.str as strlib

## One texture an element can draw, found by the element's `image_key`.
public struct Image:
    key: uint
    texture: rl.Texture2D

## The fonts and textures a frame refers to.  `fonts` is indexed by a text
## style's `font_id`; `images` is searched by `image_key`.  The caller owns
## both and must keep them alive while the context uses them.
public struct Resources:
    fonts: span[rl.Font]
    images: span[Image]

## Renderer state between frames.  Create with `renderer`; its diagnostics
## describe the last `draw`.
public struct Renderer:
    log: string.String
    depth: int
    empty: bool
    stack: array[ui.Rect, 32]


public function renderer() -> Renderer:
    return Renderer(log = string.String.create(), depth = 0, empty = false)


## Installs text measurement for `resources.fonts` and drops every cached
## measurement.  Call before the first frame and again after replacing a font:
## Clay caches a word's size until then.
public function set_fonts(ctx: ui.Context, resources: ref[Resources]) -> ui.Status:
    return ui.set_measure(ctx, measure, unsafe: ptr[void]<-resources)


## Measures one slice the way raylib advances it (`DrawTextEx`): see the
## module note.  `user` is the `Resources` given to `set_fonts`.
function measure(
    user: ptr[void],
    bytes: const_ptr[ubyte],
    length: int,
    font_id: ushort,
    font_size: ushort,
    letter_spacing: ushort,
    out_size: ptr[ui.Size],
) -> void:
    let resources = unsafe: read(ptr[Resources]<-user)
    let font = font_at(resources, int<-font_id)
    let view = unsafe: str(data = ptr[char]<-bytes, len = ptr_uint<-length)
    let scale = float<-font_size / float<-font.baseSize
    let spacing = float<-letter_spacing
    var width: float = 0.0
    var widest: float = 0.0
    var offset: ptr_uint = 0
    while offset < view.len:
        var codepoint: uint = 63
        var used: ptr_uint = 1
        match encoding.decode_utf8_codepoint(view, offset):
            Option.some as decoded:
                codepoint = decoded.value
                used = encoding.utf8_codepoint_length(view.byte_at(offset))
            Option.none:
                pass
        if codepoint == 10:
            widest = (if width > widest: width else: widest)
            width = 0.0
        else:
            width += advance(font, int<-codepoint) * scale + spacing
        offset += used
    widest = (if width > widest: width else: widest)
    unsafe:
        read(out_size).width = widest
        read(out_size).height = float<-font_size


## One codepoint's unscaled advance: raylib falls back to the glyph rectangle's
## width when the font reports none.
function advance(font: rl.Font, codepoint: int) -> float:
    let index = rl.get_glyph_index(font, codepoint)
    if index < 0 or index >= font.glyphCount:
        return 0.0
    unsafe:
        let glyph = read(font.glyphs + ptr_uint<-index)
        if glyph.advanceX != 0:
            return float<-glyph.advanceX
        return float<-read(font.recs + ptr_uint<-index).width


## The font for `font_id`, or raylib's default when the id is out of range or
## the font did not load (no texture or no glyphs).
function font_at(resources: Resources, font_id: int) -> rl.Font:
    if font_id < 0 or ptr_uint<-font_id >= resources.fonts.len:
        return rl.get_font_default()
    let font = unsafe: read(resources.fonts.data + ptr_uint<-font_id)
    if font.texture.id == 0 or font.baseSize <= 0 or font.glyphs == zero[ptr[rl.GlyphInfo]]:
        return rl.get_font_default()
    return font


extending Renderer:
    ## Releases the diagnostics buffer.
    public editable function release() -> void:
        this.log.release()

    ## The last draw's diagnostics, one per line.  Empty when nothing was wrong.
    public function diagnostics() -> str:
        return this.log.as_str()

    ## Draws a completed frame and returns the number of diagnostics it
    ## reported: a missing font or texture, an unsupported command.  Drawing
    ## continues past a problem, so one unknown command does not hide the rest
    ## of the frame.
    public editable function draw(ctx: ui.Context, resources: Resources) -> int:
        this.log.clear()
        this.depth = 0
        this.empty = false
        var problems: int = 0
        let count = ui.command_count(ctx)
        var index: int = 0
        while index < count:
            match ui.command_at(ctx, index):
                Option.some as command:
                    if this.draw_command(ctx, command.value, resources):
                        problems += 1
                Option.none:
                    this.report(f"command #{index}: unreadable (no completed frame)")
                    problems += 1
            index += 1
        if this.depth != 0:
            this.report(f"#{this.depth} scissor command(s) were never closed")
            this.depth = 0
            rl.end_scissor_mode()
        this.empty = false
        return problems

    ## Reports a command this renderer cannot draw, naming its index, its kind
    ## and Clay's own number for it.  Drawing continues with the next command.
    public editable function describe_unsupported(command: ui.Command) -> void:
        this.report(f"command #{command.index}: unsupported #{kind_name(command.kind)} (Clay command #{command.raw_kind})")

    editable function report(message: str) -> void:
        this.log.append(message)
        this.log.push_byte(10)

    ## True when the command reported a problem.
    editable function draw_command(ctx: ui.Context, command: ui.Command, resources: Resources) -> bool:
        let kind = command.kind
        if kind == ui.CommandKind.MT_CLAY_COMMAND_SCISSOR_START:
            this.push_scissor(command)
            return false
        if kind == ui.CommandKind.MT_CLAY_COMMAND_SCISSOR_END:
            this.pop_scissor()
            return false
        if kind == ui.CommandKind.MT_CLAY_COMMAND_NONE:
            return false
        if not this.visible(command):
            return false
        if kind == ui.CommandKind.MT_CLAY_COMMAND_RECTANGLE:
            this.fill(command.bounds, command.corner_radius, to_color(command.color))
            return false
        if kind == ui.CommandKind.MT_CLAY_COMMAND_BORDER:
            this.stroke(command)
            return false
        if kind == ui.CommandKind.MT_CLAY_COMMAND_TEXT:
            return this.draw_text(ctx, command, resources)
        if kind == ui.CommandKind.MT_CLAY_COMMAND_IMAGE:
            return this.draw_image(command, resources)
        this.describe_unsupported(command)
        return true

    ## An empty clip or an empty box draws nothing.
    function visible(command: ui.Command) -> bool:
        return not (this.empty or command.bounds.width <= 0.0 or command.bounds.height <= 0.0)

    function fill(box: ui.Rect, radius: float, color: rl.Color) -> void:
        let corner = clamp_radius(radius, box)
        if corner > 0.0:
            let shorter = (if box.width < box.height: box.width else: box.height)
            let roundness = corner * 2.0 / shorter
            rl.draw_rectangle_rounded(
                rl.Rectangle(x = box.x, y = box.y, width = box.width, height = box.height),
                roundness,
                12,
                color,
            )
        else:
            rl.draw_rectangle_v(rl.Vector2(x = box.x, y = box.y), rl.Vector2(x = box.width, y = box.height), color)

    ## Four side bars, and an arc in each rounded corner.  std.clay only lets
    ## a rounded border through with four equal widths, so one width serves
    ## every corner.
    function stroke(command: ui.Command) -> void:
        let box = command.bounds
        let color = to_color(command.color)
        let corner = clamp_radius(command.corner_radius, box)
        let left = float<-command.border.left
        let right = float<-command.border.right
        let top = float<-command.border.top
        let bottom = float<-command.border.bottom
        if left > 0.0:
            rl.draw_rectangle_v(at(box.x, box.y + corner), dims(left, box.height - corner * 2.0), color)
        if right > 0.0:
            rl.draw_rectangle_v(
                at(box.x + box.width - right, box.y + corner), dims(right, box.height - corner * 2.0), color
            )
        if top > 0.0:
            rl.draw_rectangle_v(at(box.x + corner, box.y), dims(box.width - corner * 2.0, top), color)
        if bottom > 0.0:
            rl.draw_rectangle_v(
                at(box.x + corner, box.y + box.height - bottom), dims(box.width - corner * 2.0, bottom), color
            )
        # A divider between children is its own border command over the gap.
        if command.border.between_children > 0:
            this.fill(box, 0.0, color)
        if corner > 0.0 and top > 0.0:
            let inner = (if corner > top: corner - top else: 0.0)
            rl.draw_ring(at(box.x + corner, box.y + corner), inner, corner, 180.0, 270.0, 16, color)
            rl.draw_ring(at(box.x + box.width - corner, box.y + corner), inner, corner, 270.0, 360.0, 16, color)
            rl.draw_ring(at(box.x + corner, box.y + box.height - corner), inner, corner, 90.0, 180.0, 16, color)
            rl.draw_ring(
                at(box.x + box.width - corner, box.y + box.height - corner), inner, corner, 0.1, 90.0, 16, color
            )

    ## Copies the command's exact bytes into a NUL-terminated scratch buffer
    ## and draws them line by line.  Nothing measures the Clay slice itself.
    editable function draw_text(ctx: ui.Context, command: ui.Command, resources: Resources) -> bool:
        var problem = false
        let font = font_at(resources, command.font_id)
        if font.baseSize <= 0 or font.glyphs == zero[ptr[rl.GlyphInfo]]:
            return false
        if not font_is_loaded(resources, command.font_id):
            this.report(f"command #{command.index}: font #{command.font_id} is not in resources; drawn with raylib's default font")
            problem = true
        let value = ui.command_text(ctx, command)
        if value.len == 0:
            return problem
        let buffer = scratch.alloc_bytes(value.len + 1, 1) else:
            this.report(f"command #{command.index}: out of scratch memory for #{value.len} text bytes")
            return true
        let copy = unsafe: ptr[ubyte]<-buffer
        heap.copy_bytes(copy, strlib.as_byte_span(value).data, value.len)
        unsafe: read(copy + value.len) = 0
        let color = to_color(command.color)
        let font_size = float<-command.font_size
        let spacing = float<-command.letter_spacing
        let line_height = (if command.line_height > 0: float<-command.line_height else: font_size)
        var line: int = 0
        var start: ptr_uint = 0
        var offset: ptr_uint = 0
        while offset <= value.len:
            let at_end = offset == value.len
            if at_end or value.byte_at(offset) == 10:
                if offset > start:
                    # draw_text_ex reads a C string: the copy is NUL-terminated
                    # at `value.len`, and the std.clay core rejects embedded NULs.
                    let line_start = unsafe: ptr[char]<-copy + start
                    rl.draw_text_ex(
                        font,
                        strlib.chars_as_str(line_start),
                        at(command.bounds.x, command.bounds.y + float<-line * line_height),
                        font_size,
                        spacing,
                        color,
                    )
                    line += 1
                start = offset + 1
            offset += 1
        return problem

    editable function draw_image(command: ui.Command, resources: Resources) -> bool:
        match texture_at(resources, command.image_key):
            Option.some as texture:
                let sheet = texture.value
                # All zero means untinted.  Clay reports a tint with alpha 0 (an
                # alpha above 0 comes with a rectangle over the image, which
                # std.clay rejects), so the image itself is always opaque.
                var tint = to_color(command.color)
                if (
                    command.color.r == 0.0
                    and command.color.g == 0.0
                    and command.color.b == 0.0
                    and command.color.a == 0.0
                ):
                    tint = rl.WHITE
                else:
                    tint.a = 255
                let box = command.bounds
                rl.draw_texture_pro(
                    sheet,
                    rl.Rectangle(x = 0.0, y = 0.0, width = float<-sheet.width, height = float<-sheet.height),
                    rl.Rectangle(x = box.x, y = box.y, width = box.width, height = box.height),
                    at(0.0, 0.0),
                    0.0,
                    tint,
                )
                return false
            Option.none:
                this.report(f"command #{command.index}: no texture has image key #{command.image_key}")
                return true

    ## Intersects the command's box with the current clip.  An axis the
    ## container does not clip keeps the parent's range (the whole screen at
    ## the top level).  An empty result clips everything until the matching end.
    editable function push_scissor(command: ui.Command) -> void:
        let parent = (if this.depth > 0: this.stack[this.depth - 1] else: ui.rect(
            0.0, 0.0, float<-rl.get_screen_width(), float<-rl.get_screen_height()
        ))
        var box = command.bounds
        if not command.clip_horizontal:
            box.x = parent.x
            box.width = parent.width
        if not command.clip_vertical:
            box.y = parent.y
            box.height = parent.height
        let x0 = (if box.x > parent.x: box.x else: parent.x)
        let y0 = (if box.y > parent.y: box.y else: parent.y)
        let x1 = (if box.x + box.width < parent.x + parent.width: box.x + box.width else: parent.x + parent.width)
        let y1 = (if box.y + box.height < parent.y + parent.height: box.y + box.height else: parent.y + parent.height)
        let left = floor_to_int(x0)
        let top = floor_to_int(y0)
        let width = ceil_to_int(x1) - left
        let height = ceil_to_int(y1) - top
        if this.depth < 32:
            this.stack[this.depth] = ui.rect(float<-left, float<-top, float<-width, float<-height)
        this.depth += 1
        if width <= 0 or height <= 0 or this.depth > 32:
            this.empty = true
            return
        rl.begin_scissor_mode(left, top, width, height)

    ## Restores the parent clip, or ends clipping at the top level.
    editable function pop_scissor() -> void:
        if this.depth <= 0:
            this.report("scissor end without a matching start")
            return
        this.depth -= 1
        this.empty = false
        if this.depth == 0:
            rl.end_scissor_mode()
            return
        if this.depth == 32:
            # The overflowed level drew nothing; its parent is still active.
            return
        let parent = this.stack[this.depth - 1]
        if parent.width <= 0.0 or parent.height <= 0.0:
            this.empty = true
            return
        rl.begin_scissor_mode(int<-parent.x, int<-parent.y, int<-parent.width, int<-parent.height)


## The texture registered under `key`, when it has one that loaded.
function texture_at(resources: Resources, key: uint) -> Option[rl.Texture2D]:
    var index: ptr_uint = 0
    while index < resources.images.len:
        let image = unsafe: read(resources.images.data + index)
        if image.key == key and image.texture.id != 0:
            return Option[rl.Texture2D].some(value = image.texture)
        index += 1
    return Option[rl.Texture2D].none


function font_is_loaded(resources: Resources, font_id: int) -> bool:
    if font_id < 0 or ptr_uint<-font_id >= resources.fonts.len:
        return false
    let font = unsafe: read(resources.fonts.data + ptr_uint<-font_id)
    return font.texture.id != 0 and font.baseSize > 0 and font.glyphs != zero[ptr[rl.GlyphInfo]]


## A 0..255 channel, rounded; anything outside, or NaN, becomes 0 or 255.
function channel(value: float) -> ubyte:
    var v = value
    # NaN guard: v != v is the canonical float NaN test.
    # lint: ignore(self-comparison)
    if v != v or v < 0.0:
        v = 0.0
    if v > 255.0:
        v = 255.0
    let whole = int<-v
    return ubyte<-(whole + (if v - float<-whole >= 0.5: 1 else: 0))


function to_color(color: ui.Color) -> rl.Color:
    return rl.Color(r = channel(color.r), g = channel(color.g), b = channel(color.b), a = channel(color.a))


## The corner radius kept inside the box: at most half the shorter side.
function clamp_radius(radius: float, box: ui.Rect) -> float:
    let half = (if box.width < box.height: box.width else: box.height) / 2.0
    if radius <= 0.0 or half <= 0.0:
        return 0.0
    return (if radius < half: radius else: half)


function at(x: float, y: float) -> rl.Vector2:
    return rl.Vector2(x = x, y = y)


function dims(width: float, height: float) -> rl.Vector2:
    return rl.Vector2(x = width, y = height)


function floor_to_int(value: float) -> int:
    let whole = int<-value
    return (if value < float<-whole: whole - 1 else: whole)


function ceil_to_int(value: float) -> int:
    let whole = int<-value
    return (if value > float<-whole: whole + 1 else: whole)


function kind_name(kind: ui.CommandKind) -> str:
    if kind == ui.CommandKind.MT_CLAY_COMMAND_CUSTOM:
        return "custom command"
    if kind == ui.CommandKind.MT_CLAY_COMMAND_OVERLAY_START:
        return "colour overlay start (a raylib shader; not supported)"
    if kind == ui.CommandKind.MT_CLAY_COMMAND_OVERLAY_END:
        return "colour overlay end"
    return "unknown command"
