## std.clay.sdl3 — draw std.clay frames with SDL3's render API.
##
## The caller owns the window and the `sdl.Renderer`: input polling,
## `render_clear`/`render_present`, the viewport and the image textures.  `draw`
## runs after `render_clear` and before `render_present`, leaves alpha blending
## on and clipping off.  SDL3 keeps one clip rectangle and no stack, so the
## renderer keeps its own: each scissor command is intersected with its
## parent, and the parent is restored on the matching end.
##
## Positions are the renderer's output pixels.  Create the renderer without a
## logical presentation, pass `get_render_output_size` to
## `std.clay.begin_frame` and scale the mouse by `get_window_pixel_density`,
## and layout, pointer and drawing share one space on high-DPI displays too.
##
## SDL3 has no text API (SDL3_ttf is not vendored), so the renderer bakes
## glyph atlases with `std.stb_truetype`: `load_font` rasterises the
## codepoints of a few ranges at one pixel size, and text at another size
## scales the quads.  Bake a font at the size you draw it; scaling down thins
## strokes.  Text is measured and drawn from the same atlas records, so a line
## is exactly as wide as it was laid out: per codepoint the glyph's advance
## scaled to the font size, plus one letter spacing (Clay subtracts the
## trailing one).  A codepoint outside every range draws as '?', one inside a
## range that the font lacks as the font's missing-glyph box, and both advance
## alike.  There is no shaping: each codepoint maps to one glyph, so text must
## be precomposed (NFC) — "Tiếng Việt" with its tone marks as single
## codepoints, not a base letter plus a combining mark.

import std.bytes as bytes
import std.clay as ui
import std.encoding as encoding
import std.fs as fs
import std.math as math
import std.mem.heap as heap
import std.sdl3 as sdl
import std.stb_truetype as stbtt
import std.string as string

const ATLAS_WIDTH: int = 1024
const ATLAS_HEIGHT: int = 1024

## Steps along each 90-degree arc of a rounded corner.
const CORNER_SEGMENTS: int = 16

## Glyphs drawn per SDL_RenderGeometry call.
const GLYPH_BATCH: int = 128

## A run of codepoints to bake: `count` codepoints from `first`.
public struct GlyphRange:
    first: int
    count: int


## The ranges `latin_ranges` bakes: printable ASCII, Latin-1, the 12 Latin
## Extended-A letters of Vietnamese, the precomposed Vietnamese block
## U+1EA0..U+1EF9, the dashes, quotes and ellipsis of U+2013..U+2027, and the
## đồng sign.  315 codepoints.
public function latin_ranges() -> array[GlyphRange, 11]:
    return (
        GlyphRange(first = 32, count = 95),
        GlyphRange(first = 160, count = 96),
        GlyphRange(first = 0x102, count = 2),
        GlyphRange(first = 0x110, count = 2),
        GlyphRange(first = 0x128, count = 2),
        GlyphRange(first = 0x168, count = 2),
        GlyphRange(first = 0x1A0, count = 2),
        GlyphRange(first = 0x1AF, count = 2),
        GlyphRange(first = 0x1EA0, count = 90),
        GlyphRange(first = 0x2013, count = 21),
        GlyphRange(first = 0x20AB, count = 1),
    )

## One font file baked into a texture atlas at `size` pixels.  Create with
## `load_font`; release with `release_font`.
public struct Font:
    path: str
    size: int
    ## The ascent in atlas pixels: the baseline's distance below a line's top.
    ascent: float
    texture: ptr[sdl.Texture]
    glyphs: ptr[stbtt.packedchar]
    ranges: ptr[GlyphRange]
    range_count: int


function unloaded_font() -> Font:
    return Font(
        path = "",
        size = 0,
        ascent = 0.0,
        texture = zero[ptr[sdl.Texture]],
        glyphs = zero[ptr[stbtt.packedchar]],
        ranges = zero[ptr[GlyphRange]],
        range_count = 0,
    )

## One texture an element can draw, found by the element's `image_key`.
public struct Image:
    key: uint
    texture: ptr[sdl.Texture]

## The fonts and textures a frame refers to.  `fonts` is indexed by a text
## style's `font_id`; `images` is searched by `image_key`.
public struct Resources:
    fonts: span[Font]
    images: span[Image]

## Renderer state between frames.  Create with `renderer`; its diagnostics
## describe the last `draw`.
public struct Renderer:
    renderer: sdl.Renderer
    log: string.String
    depth: int
    empty: bool
    width: int
    height: int
    stack: array[ui.Rect, 32]
    ## Pending glyphs of the text being drawn: 4 * GLYPH_BATCH vertices
    ## and 6 * GLYPH_BATCH indices.
    batch: array[sdl.Vertex, 512]
    order: array[int, 768]
    batched: int


public function renderer(target: sdl.Renderer) -> Renderer:
    return Renderer(renderer = target, log = string.String.create(), depth = 0, empty = false, batched = 0)

public enum LoadError:
    INVALID_ARGUMENT
    READ_FAILED
    NOT_A_FONT
    ATLAS_FULL
    TEXTURE_FAILED


## Bakes `ranges` of the font file at `path` into an atlas of `size`-pixel
## glyphs and uploads it to `target`.  A range that does not fit the atlas
## reports ATLAS_FULL: bake fewer codepoints or a smaller size.
public function load_font(
    target: sdl.Renderer,
    path: str,
    size: int,
    ranges: span[GlyphRange],
) -> Result[Font, LoadError]:
    if size <= 0 or ranges.len == 0:
        return Result[Font, LoadError].failure(error = LoadError.INVALID_ARGUMENT)
    var font = unloaded_font()
    font.path = path
    font.size = size
    match fs.read_bytes(path):
        Result.failure:
            return Result[Font, LoadError].failure(error = LoadError.READ_FAILED)
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            var info: stbtt.fontinfo
            if stbtt.init_font(ptr_of(info), data.as_span().data, 0) == 0:
                return Result[Font, LoadError].failure(error = LoadError.NOT_A_FONT)
            var glyph_count: int = 0
            var index: int = 0
            while index < ranges.len:
                glyph_count += unsafe: read(ranges.data + ptr_uint<-index).count
                index += 1
            let glyph_bytes = heap.must_alloc_bytes_aligned(
                ptr_uint<-glyph_count * size_of (stbtt.packedchar),
                align_of (stbtt.packedchar),
            )
            font.glyphs = unsafe: ptr[stbtt.packedchar]<-glyph_bytes
            let alpha_memory = heap.must_alloc_bytes_aligned(ptr_uint<-ATLAS_WIDTH * ATLAS_HEIGHT, 1)
            let alpha_bytes = unsafe: ptr[ubyte]<-alpha_memory
            var context: stbtt.pack_context
            if stbtt.pack_begin(
                ptr_of(context),
                alpha_bytes,
                ATLAS_WIDTH,
                ATLAS_HEIGHT,
                0,
                1,
                zero[ptr[void]],
            ) == 0:
                heap.release_bytes(alpha_memory)
                heap.release_bytes(glyph_bytes)
                return Result[Font, LoadError].failure(error = LoadError.ATLAS_FULL)
            var fitted = true
            var slot: int = 0
            index = 0
            while fitted and index < ranges.len:
                let range = unsafe: read(ranges.data + ptr_uint<-index)
                fitted = stbtt.pack_font_range(
                    ptr_of(context),
                    data.as_span().data,
                    0,
                    float<-size,
                    range.first,
                    range.count,
                    unsafe: font.glyphs + ptr_uint<-slot,
                ) != 0
                slot += range.count
                index += 1
            stbtt.pack_end(ptr_of(context))
            if not fitted:
                heap.release_bytes(alpha_memory)
                heap.release_bytes(glyph_bytes)
                return Result[Font, LoadError].failure(error = LoadError.ATLAS_FULL)
            let ascent: int = 0
            var descent: int = 0
            var line_gap: int = 0
            stbtt.get_font_v_metrics(ptr_of(info), ptr_of(ascent), ptr_of(descent), ptr_of(line_gap))
            font.ascent = float<-ascent * stbtt.scale_for_pixel_height(ptr_of(info), float<-size)
            font.ranges = unsafe: ptr[GlyphRange]<-heap.must_alloc_bytes_aligned(
                ptr_uint<-ranges.len * size_of (GlyphRange),
                align_of (GlyphRange),
            )
            font.range_count = int<-ranges.len
            index = 0
            while index < ranges.len:
                unsafe: read(font.ranges + ptr_uint<-index) = read(ranges.data + ptr_uint<-index)
                index += 1
            # The atlas is white with the baked coverage in alpha.
            let rgba = heap.must_alloc_zeroed_bytes(ptr_uint<-ATLAS_WIDTH * ATLAS_HEIGHT, 4)
            let rgba_bytes = unsafe: ptr[ubyte]<-rgba
            var pixel: ptr_uint = 0
            while pixel < ptr_uint<-(ATLAS_WIDTH * ATLAS_HEIGHT):
                let coverage = unsafe: read(alpha_bytes + pixel)
                if coverage != 0:
                    let at = unsafe: rgba_bytes + pixel * 4
                    unsafe:
                        read(at) = 255
                        read(at + 1) = 255
                        read(at + 2) = 255
                        read(at + 3) = coverage
                pixel += 1
            heap.release_bytes(alpha_memory)
            let texture = sdl.create_texture(
                target,
                sdl.PixelFormat.SDL_PIXELFORMAT_ABGR8888,
                sdl.TextureAccess.SDL_TEXTUREACCESS_STATIC,
                ATLAS_WIDTH,
                ATLAS_HEIGHT,
            ) else:
                heap.release_bytes(rgba)
                release_font(ref_of(font))
                return Result[Font, LoadError].failure(error = LoadError.TEXTURE_FAILED)
            font.texture = texture
            let uploaded = sdl.update_texture(texture, null, rgba, ATLAS_WIDTH * 4)
            heap.release_bytes(rgba)
            sdl.set_texture_blend_mode(texture, sdl.BLENDMODE_BLEND)
            sdl.set_texture_scale_mode(texture, sdl.ScaleMode.SDL_SCALEMODE_LINEAR)
            if not uploaded:
                release_font(ref_of(font))
                return Result[Font, LoadError].failure(error = LoadError.TEXTURE_FAILED)
            return Result[Font, LoadError].success(value = font)
    return Result[Font, LoadError].failure(error = LoadError.READ_FAILED)


## Frees a loaded font's atlas and glyph table.  An unloaded font is no-op.
public function release_font(font: ref[Font]) -> void:
    if font.texture != zero[ptr[sdl.Texture]]:
        sdl.destroy_texture(font.texture)
        font.texture = zero[ptr[sdl.Texture]]
    heap.release_bytes(unsafe: ptr[void]<-font.glyphs)
    heap.release_bytes(unsafe: ptr[void]<-font.ranges)
    font.glyphs = zero[ptr[stbtt.packedchar]]
    font.ranges = zero[ptr[GlyphRange]]
    font.range_count = 0


## Loads a PNG as the image `key` elements refer to, with alpha blending on.
public function load_image(target: sdl.Renderer, path: str, key: uint) -> Result[Image, LoadError]:
    let surface = sdl.load_png(path) else:
        return Result[Image, LoadError].failure(error = LoadError.READ_FAILED)
    let texture = sdl.create_texture_from_surface(target, surface) else:
        sdl.destroy_surface(surface)
        return Result[Image, LoadError].failure(error = LoadError.TEXTURE_FAILED)
    sdl.destroy_surface(surface)
    sdl.set_texture_blend_mode(texture, sdl.BLENDMODE_BLEND)
    return Result[Image, LoadError].success(value = Image(key = key, texture = texture))


public function release_image(image: ref[Image]) -> void:
    if image.texture != zero[ptr[sdl.Texture]]:
        sdl.destroy_texture(image.texture)
        image.texture = zero[ptr[sdl.Texture]]


## Installs text measurement for `resources.fonts` and drops every cached
## measurement.  Call before the first frame and again after replacing a font:
## Clay caches a word's size until then.
public function set_fonts(ctx: ui.Context, resources: ref[Resources]) -> ui.Status:
    return ui.set_measure(ctx, measure, unsafe: ptr[void]<-resources)


## Measures one slice the way `draw_text` advances it: see the module note.
## `user` is the `Resources` given to `set_fonts`.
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
    let scale = scale_of(font, int<-font_size)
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
        else if loaded(font):
            # An unloaded font measures 0 wide; draw_text reports it.
            let record = unsafe: read(record_at(font, int<-codepoint))
            width += record.xadvance * scale + spacing
        offset += used
    widest = (if width > widest: width else: widest)
    unsafe:
        read(out_size).width = widest
        read(out_size).height = float<-font_size


## The font for `font_id`, or font 0 when the id is out of range.
function font_at(resources: Resources, font_id: int) -> Font:
    var index = (if ptr_uint<-font_id < resources.fonts.len: font_id else: 0)
    if ptr_uint<-index >= resources.fonts.len:
        return unloaded_font()
    return unsafe: read(resources.fonts.data + ptr_uint<-index)


function loaded(font: Font) -> bool:
    return font.size > 0 and font.texture != zero[ptr[sdl.Texture]] and font.glyphs != zero[ptr[stbtt.packedchar]]


function font_is_loaded(resources: Resources, font_id: int) -> bool:
    return ptr_uint<-font_id < resources.fonts.len and loaded(unsafe: read(resources.fonts.data + ptr_uint<-font_id))


## Pixels of a `font_size`-pixel glyph per atlas pixel.
function scale_of(font: Font, font_size: int) -> float:
    if font.size <= 0:
        return 0.0
    return float<-font_size / float<-font.size


## The atlas record of `codepoint`: of '?' when it is outside every range,
## and of the first glyph when not even '?' is baked.
function record_at(font: Font, codepoint: int) -> ptr[stbtt.packedchar]:
    var slot = slot_of(font, codepoint)
    if slot < 0:
        slot = slot_of(font, 63)
    return unsafe: font.glyphs + ptr_uint<-(if slot < 0: 0 else: slot)


## Where `codepoint` sits in the font's glyph table, or -1 outside every range.
function slot_of(font: Font, codepoint: int) -> int:
    var slot: int = 0
    var index: int = 0
    while index < font.range_count:
        let range = unsafe: read(font.ranges + ptr_uint<-index)
        if codepoint >= range.first and codepoint < range.first + range.count:
            return slot + codepoint - range.first
        slot += range.count
        index += 1
    return -1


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
        this.batched = 0
        var problems: int = 0
        this.width = 0
        this.height = 0
        sdl.set_render_draw_blend_mode(this.renderer, sdl.BLENDMODE_BLEND)
        if not sdl.get_render_output_size(this.renderer, this.width, this.height):
            this.report("could not read the render output size; an unclipped axis clips nothing")
            this.width = 0
            this.height = 0
            problems += 1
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
            sdl.set_render_clip_rect(this.renderer, null)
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

    function fill(box: ui.Rect, radius: float, color: sdl.FColor) -> void:
        let corner = clamp_radius(radius, box)
        if corner > 0.0:
            this.fill_rounded(box, corner, color)
            return
        sdl.set_render_draw_color_float(this.renderer, color.r, color.g, color.b, color.a)
        sdl.render_fill_rect(this.renderer, sdl.FRect(x = box.x, y = box.y, w = box.width, h = box.height))

    ## A rounded box as one triangle fan over its outline: each corner
    ## contributes CORNER_SEGMENTS + 1 points.  SDL3 does not anti-alias
    ## geometry, so the arcs are polygonal.
    function fill_rounded(box: ui.Rect, corner: float, color: sdl.FColor) -> void:
        # 4 * (CORNER_SEGMENTS + 1) outline points and the centre.
        var vertices: array[sdl.Vertex, 69]
        var indices: array[int, 204]
        var point_count: int = 0
        var corner_index: int = 0
        while corner_index < 4:
            var center_x = box.x + corner
            var center_y = box.y + corner
            var start = math.PI
            if corner_index == 0:
                center_x = box.x + box.width - corner
                start = -math.HALF_PI
            if corner_index == 1:
                center_x = box.x + box.width - corner
                center_y = box.y + box.height - corner
                start = 0.0
            if corner_index == 2:
                center_y = box.y + box.height - corner
                start = math.HALF_PI
            var step: int = 0
            while step <= CORNER_SEGMENTS:
                let angle = start + math.HALF_PI * double<-step / double<-CORNER_SEGMENTS
                let along = float<-math.cos(angle) * corner
                let down = float<-math.sin(angle) * corner
                vertices[point_count] = sdl.Vertex(
                    position = sdl.FPoint(x = along + center_x, y = down + center_y),
                    color = color,
                    tex_coord = sdl.FPoint(x = 0.0, y = 0.0),
                )
                point_count += 1
                step += 1
            corner_index += 1
        vertices[point_count] = sdl.Vertex(
            position = sdl.FPoint(x = box.x + box.width / 2.0, y = box.y + box.height / 2.0),
            color = color,
            tex_coord = sdl.FPoint(x = 0.0, y = 0.0),
        )
        var triangle: int = 0
        while triangle < point_count:
            indices[triangle * 3] = point_count
            indices[triangle * 3 + 1] = triangle
            indices[triangle * 3 + 2] = (triangle + 1) % point_count
            triangle += 1
        sdl.render_geometry(
            this.renderer, null, const_ptr_of(vertices[0]), point_count + 1, const_ptr_of(indices[0]), 3 * point_count
        )

    ## Four side bars, and the band between the outer and inner arc in each
    ## rounded corner.  std.clay only lets a rounded border through with four
    ## equal widths, so one width serves every corner.
    function stroke(command: ui.Command) -> void:
        let box = command.bounds
        let color = to_color(command.color)
        let corner = clamp_radius(command.corner_radius, box)
        let left = float<-command.border.left
        let right = float<-command.border.right
        let top = float<-command.border.top
        let bottom = float<-command.border.bottom
        if left > 0.0:
            this.fill(ui.rect(box.x, box.y + corner, left, box.height - corner * 2.0), 0.0, color)
        if right > 0.0:
            this.fill(ui.rect(box.x + box.width - right, box.y + corner, right, box.height - corner * 2.0), 0.0, color)
        if top > 0.0:
            this.fill(ui.rect(box.x + corner, box.y, box.width - corner * 2.0, top), 0.0, color)
        if bottom > 0.0:
            this.fill(
                ui.rect(box.x + corner, box.y + box.height - bottom, box.width - corner * 2.0, bottom), 0.0, color
            )
        # A divider between children is its own border command over the gap.
        if command.border.between_children > 0:
            this.fill(box, 0.0, color)
        if corner > top and top > 0.0:
            this.stroke_corner(box.x + corner, box.y + corner, corner - top, corner, math.PI, color)
            this.stroke_corner(box.x + box.width - corner, box.y + corner, corner - top, corner, -math.HALF_PI, color)
            this.stroke_corner(
                box.x + box.width - corner, box.y + box.height - corner, corner - top, corner, 0.0, color
            )
            this.stroke_corner(box.x + corner, box.y + box.height - corner, corner - top, corner, math.HALF_PI, color)

    ## A quarter ring between `inner` and `outer`, from `start` over 90
    ## degrees clockwise (screen angles: y grows downwards).
    function stroke_corner(
        center_x: float,
        center_y: float,
        inner: float,
        outer: float,
        start: double,
        color: sdl.FColor,
    ) -> void:
        # Outer and inner points for each of CORNER_SEGMENTS + 1 steps.
        var vertices: array[sdl.Vertex, 34]
        var indices: array[int, 96]
        var step: int = 0
        while step <= CORNER_SEGMENTS:
            let angle = start + math.HALF_PI * double<-step / double<-CORNER_SEGMENTS
            let along = float<-math.cos(angle)
            let down = float<-math.sin(angle)
            vertices[step * 2] = sdl.Vertex(
                position = sdl.FPoint(x = along * outer + center_x, y = down * outer + center_y),
                color = color,
                tex_coord = sdl.FPoint(x = 0.0, y = 0.0),
            )
            vertices[step * 2 + 1] = sdl.Vertex(
                position = sdl.FPoint(x = along * inner + center_x, y = down * inner + center_y),
                color = color,
                tex_coord = sdl.FPoint(x = 0.0, y = 0.0),
            )
            if step < CORNER_SEGMENTS:
                let quad = step * 6
                indices[quad] = step * 2
                indices[quad + 1] = step * 2 + 2
                indices[quad + 2] = step * 2 + 1
                indices[quad + 3] = step * 2 + 1
                indices[quad + 4] = step * 2 + 2
                indices[quad + 5] = step * 2 + 3
            step += 1
        sdl.render_geometry(
            this.renderer,
            null,
            const_ptr_of(vertices[0]),
            2 * CORNER_SEGMENTS + 2,
            const_ptr_of(indices[0]),
            6 * CORNER_SEGMENTS,
        )

    ## Draws the command's bytes from the font's atlas, one geometry call per
    ## GLYPH_BATCH glyphs, each line starting on a whole pixel.  Nothing
    ## measures the Clay slice itself: the advances come from the same atlas
    ## records `measure` reads.
    editable function draw_text(ctx: ui.Context, command: ui.Command, resources: Resources) -> bool:
        var problem = false
        let font = font_at(resources, command.font_id)
        if not loaded(font):
            this.report(f"command #{command.index}: font #{command.font_id} is not loaded; text not drawn")
            return true
        if not font_is_loaded(resources, command.font_id):
            this.report(f"command #{command.index}: font #{command.font_id} is not in resources; drawn with font 0")
            problem = true
        let value = ui.command_text(ctx, command)
        if value.len == 0:
            return problem
        let color = to_color(command.color)
        let font_size = float<-command.font_size
        let scale = scale_of(font, command.font_size)
        let spacing = float<-command.letter_spacing
        let line_height = (if command.line_height > 0: float<-command.line_height else: font_size)
        let left = command.bounds.x
        var pen_x: float = 0.0
        var baseline: float = float<-floor_to_int(command.bounds.y) + font.ascent * scale
        var offset: ptr_uint = 0
        while offset <= value.len:
            var used: ptr_uint = 1
            if offset == value.len or value.byte_at(offset) == 10:
                # Newlines never reach a command (Clay wraps per line); a
                # line still ends here for a caller that builds its own.
                pen_x = 0.0
                baseline += line_height
            else:
                var codepoint: uint = 63
                match encoding.decode_utf8_codepoint(value, offset):
                    Option.some as decoded:
                        codepoint = decoded.value
                        used = encoding.utf8_codepoint_length(value.byte_at(offset))
                    Option.none:
                        pass
                let record = unsafe: read(record_at(font, int<-codepoint))
                if record.x1 > record.x0 and record.y1 > record.y0:
                    let quad = this.batched * 4
                    let x0 = left + pen_x + record.xoff * scale
                    let y0 = baseline + record.yoff * scale
                    let x1 = left + pen_x + record.xoff2 * scale
                    let y1 = baseline + record.yoff2 * scale
                    let s0 = float<-record.x0 / float<-ATLAS_WIDTH
                    let t0 = float<-record.y0 / float<-ATLAS_HEIGHT
                    let s1 = float<-record.x1 / float<-ATLAS_WIDTH
                    let t1 = float<-record.y1 / float<-ATLAS_HEIGHT
                    this.batch[quad] = sdl.Vertex(
                        position = sdl.FPoint(x = x0, y = y0), color = color, tex_coord = sdl.FPoint(x = s0, y = t0)
                    )
                    this.batch[quad + 1] = sdl.Vertex(
                        position = sdl.FPoint(x = x1, y = y0), color = color, tex_coord = sdl.FPoint(x = s1, y = t0)
                    )
                    this.batch[quad + 2] = sdl.Vertex(
                        position = sdl.FPoint(x = x1, y = y1), color = color, tex_coord = sdl.FPoint(x = s1, y = t1)
                    )
                    this.batch[quad + 3] = sdl.Vertex(
                        position = sdl.FPoint(x = x0, y = y1), color = color, tex_coord = sdl.FPoint(x = s0, y = t1)
                    )
                    let order = this.batched * 6
                    this.order[order] = quad
                    this.order[order + 1] = quad + 1
                    this.order[order + 2] = quad + 2
                    this.order[order + 3] = quad
                    this.order[order + 4] = quad + 2
                    this.order[order + 5] = quad + 3
                    this.batched += 1
                    if this.batched == GLYPH_BATCH:
                        this.flush_text(font.texture)
                pen_x += record.xadvance * scale + spacing
            offset += used
        this.flush_text(font.texture)
        return problem

    editable function flush_text(texture: ptr[sdl.Texture]) -> void:
        if this.batched == 0:
            return
        sdl.render_geometry(
            this.renderer,
            texture,
            const_ptr_of(this.batch[0]),
            4 * this.batched,
            const_ptr_of(this.order[0]),
            6 * this.batched,
        )
        this.batched = 0

    ## An image is stretched to its box and tinted through the texture's
    ## colour modulation.  The mod is set for every draw, tinted or not:
    ## SDL3's software renderer leaves a geometry call's vertex colour on the
    ## texture it drew with.
    editable function draw_image(command: ui.Command, resources: Resources) -> bool:
        match texture_at(resources, command.image_key):
            Option.some as texture:
                let box = command.bounds
                let destination = sdl.FRect(x = box.x, y = box.y, w = box.width, h = box.height)
                # All zero means untinted.  Clay reports a tint with alpha 0 (an
                # alpha above 0 comes with a rectangle over the image, which
                # std.clay rejects), so the image itself is always opaque.
                var tint = sdl.FColor(r = 1.0, g = 1.0, b = 1.0, a = 1.0)
                if command.color.r != 0.0 or command.color.g != 0.0 or command.color.b != 0.0 or command.color.a != 0.0:
                    tint = to_color(command.color)
                    tint.a = 1.0
                sdl.set_texture_color_mod_float(texture.value, tint.r, tint.g, tint.b)
                sdl.set_texture_alpha_mod_float(texture.value, 1.0)
                sdl.render_texture(this.renderer, texture.value, null, const_ptr_of(destination))
                return false
            Option.none:
                this.report(f"command #{command.index}: no texture has image key #{command.image_key}")
                return true

    ## Intersects the command's box with the current clip.  An axis the
    ## container does not clip keeps the parent's range (the whole target at
    ## the top level).  An empty result clips everything until the matching end.
    editable function push_scissor(command: ui.Command) -> void:
        let parent = (if this.depth > 0: this.stack[this.depth - 1] else: ui.rect(
            0.0, 0.0, float<-this.width, float<-this.height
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
        this.apply_clip(left, top, width, height)

    ## Restores the parent clip, or ends clipping at the top level.
    editable function pop_scissor() -> void:
        if this.depth <= 0:
            this.report("scissor end without a matching start")
            return
        this.depth -= 1
        this.empty = false
        if this.depth == 0:
            sdl.set_render_clip_rect(this.renderer, null)
            return
        if this.depth == 32:
            # The overflowed level drew nothing; its parent is still active.
            return
        let parent = this.stack[this.depth - 1]
        if parent.width <= 0.0 or parent.height <= 0.0:
            this.empty = true
            return
        this.apply_clip(int<-parent.x, int<-parent.y, int<-parent.width, int<-parent.height)

    function apply_clip(left: int, top: int, width: int, height: int) -> void:
        var clip = sdl.Rect(x = left, y = top, w = width, h = height)
        sdl.set_render_clip_rect(this.renderer, const_ptr_of(clip))


## The texture registered under `key`, when it has one that loaded.
function texture_at(resources: Resources, key: uint) -> Option[ptr[sdl.Texture]]:
    var index: ptr_uint = 0
    while index < resources.images.len:
        let image = unsafe: read(resources.images.data + index)
        if image.key == key and image.texture != zero[ptr[sdl.Texture]]:
            return Option[ptr[sdl.Texture]].some(value = image.texture)
        index += 1
    return Option[ptr[sdl.Texture]].none


## A colour as SDL3's 0..1 floats.  Channels outside 0..255, or NaN, become 0 or 1.
function to_color(color: ui.Color) -> sdl.FColor:
    return sdl.FColor(
        r = unit(color.r),
        g = unit(color.g),
        b = unit(color.b),
        a = unit(color.a),
    )


function unit(value: float) -> float:
    var v = value
    # NaN guard: v != v is the canonical float NaN test.
    # lint: ignore(self-comparison)
    if v != v or v < 0.0:
        v = 0.0
    if v > 255.0:
        v = 255.0
    return v / 255.0


## The corner radius kept inside the box: at most half the shorter side.
function clamp_radius(radius: float, box: ui.Rect) -> float:
    let half = (if box.width < box.height: box.width else: box.height) / 2.0
    if radius <= 0.0 or half <= 0.0:
        return 0.0
    return (if radius < half: radius else: half)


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
        return "colour overlay start (a renderer-specific blend mode; not supported)"
    if kind == ui.CommandKind.MT_CLAY_COMMAND_OVERLAY_END:
        return "colour overlay end"
    return "unknown command"
