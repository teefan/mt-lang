## Text layout, metrics, and font atlases: embedded 8x8 bitmap font and
## runtime TTF rasterization through `std.stb_truetype`. The renderer draws
## glyphs through the regular 2D sprite batch using the font's atlas texture.

import std.encoding as encoding
import std.engine.gfx.device as device_mod
import std.engine.gfx.font8x8 as font8x8
import std.engine.gfx.resources as resources_mod
import std.engine.handle as handle_mod
import std.engine.types as types
import std.mem.heap as heap
import std.stb_truetype as stb
import std.vec as vec

public const DEFAULT_TEXT_SIZE: float = 8.0
public const ATLAS_PIXEL_BYTES: ptr_uint = 24576
public const TTF_ATLAS_WIDTH: int = 512
public const TTF_ATLAS_HEIGHT: int = 512
public const TTF_ATLAS_PADDING: int = 2

public struct TextMetrics:
    width: float
    height: float
    line_count: uint

public struct FontRange:
    first: int
    count: int

public struct Glyph:
    codepoint: uint
    uv: types.Rect
    width: float
    height: float
    offset_x: float
    offset_y: float
    advance: float

public enum FontKind: ubyte
    bitmap8x8 = 0
    ttf = 1

public enum TextAlign: ubyte
    left = 0
    center = 1
    right = 2

public struct TextLine:
    start: ptr_uint
    end: ptr_uint
    next_start: ptr_uint
    width: float
    had_newline: bool

public struct Font:
    texture: handle_mod.Handle[resources_mod.Texture]
    cell_width: uint
    cell_height: uint
    atlas_width: uint
    atlas_height: uint
    kind: FontKind
    base_size: float
    ascent: float
    descent: float
    line_gap: float
    line_height_px: float
    glyphs: ptr[Glyph]?
    glyph_count: ptr_uint

public struct TtfAtlas:
    width: int
    height: int
    rgba: vec.Vec[ubyte]
    glyphs: ptr[Glyph]?
    glyph_count: ptr_uint
    ascent: float
    descent: float
    line_gap: float
    line_height: float


public function default_ranges() -> array[FontRange, 3]:
    var ranges: array[FontRange, 3]
    ranges[0] = FontRange(first = 32, count = 95)
    ranges[1] = FontRange(first = 160, count = 96)
    ranges[2] = FontRange(first = 256, count = 128)
    return ranges


function sort_glyphs_by_codepoint(base: ptr[Glyph], count: ptr_uint) -> void:
    var index: ptr_uint = 1
    while index < count:
        let value = unsafe: read(base + index)
        var cursor = index
        while cursor > 0:
            let previous = unsafe: read(base + cursor - 1)
            if previous.codepoint <= value.codepoint:
                break
            unsafe: read(base + cursor) = previous
            cursor -= 1
        unsafe: read(base + cursor) = value
        index += 1


function find_glyph_by_codepoint(
    base: ptr[Glyph],
    count: ptr_uint,
    codepoint: uint,
) -> Option[Glyph]:
    var low: ptr_uint = 0
    var high = count
    while low < high:
        let mid = low + (high - low) / 2
        let entry = unsafe: read(base + mid)
        if entry.codepoint == codepoint:
            return Option[Glyph].some(value = entry)
        if entry.codepoint < codepoint:
            low = mid + 1
        else:
            high = mid
    return Option[Glyph].none


extending TtfAtlas:
    public static function build(
        data: const_span[ubyte],
        pixel_size: float,
        ranges: const_span[FontRange],
    ) -> Option[TtfAtlas]:
        if data.len == 0 or pixel_size <= 0.0 or ranges.len == 0:
            return Option[TtfAtlas].none
        let offset = stb.get_font_offset_for_index(data.data, 0)
        if offset < 0:
            return Option[TtfAtlas].none
        var info = zero[stb.fontinfo]
        if stb.init_font(ptr_of(info), data.data, offset) == 0:
            return Option[TtfAtlas].none
        var ascent_units: int = 0
        var descent_units: int = 0
        var line_gap_units: int = 0
        stb.get_font_v_metrics(
            ptr_of(info),
            ptr_of(ascent_units),
            ptr_of(descent_units),
            ptr_of(line_gap_units),
        )
        let unit_scale = stb.scale_for_pixel_height(const_ptr_of(info), pixel_size)
        let ascent_units_f = float<-ascent_units
        let descent_units_f = float<-descent_units
        let line_gap_units_f = float<-line_gap_units
        let ascent = ascent_units_f * unit_scale
        let descent = descent_units_f * unit_scale
        let line_gap = line_gap_units_f * unit_scale
        let line_height = (ascent_units_f - descent_units_f + line_gap_units_f) * unit_scale
        var total: ptr_uint = 0
        var range_index: ptr_uint = 0
        while range_index < ranges.len:
            let range = ranges[range_index]
            if range.count > 0:
                total += ptr_uint<-range.count
            range_index += 1
        if total == 0:
            return Option[TtfAtlas].none
        let atlas_pixel_count = ptr_uint<-TTF_ATLAS_WIDTH * ptr_uint<-TTF_ATLAS_HEIGHT
        var alpha = vec.Vec[ubyte].with_capacity(atlas_pixel_count)
        defer: alpha.release()
        var index: ptr_uint = 0
        while index < atlas_pixel_count:
            alpha.push(0ub)
            index += 1
        let alpha_ptr = alpha.get(0) else:
            return Option[TtfAtlas].none
        var packed = vec.Vec[stb.packedchar].with_capacity(total)
        defer: packed.release()
        index = 0
        while index < total:
            packed.push(zero[stb.packedchar])
            index += 1
        var pack_context = zero[stb.pack_context]
        if stb.pack_begin(
            ptr_of(pack_context),
            alpha_ptr,
            TTF_ATLAS_WIDTH,
            TTF_ATLAS_HEIGHT,
            TTF_ATLAS_WIDTH,
            TTF_ATLAS_PADDING,
            zero[ptr[void]],
        ) == 0:
            return Option[TtfAtlas].none
        stb.pack_set_skip_missing_codepoints(ptr_of(pack_context), 1)
        var pack_ok = true
        var glyph_offset: ptr_uint = 0
        range_index = 0
        while range_index < ranges.len:
            let range = ranges[range_index]
            if range.count <= 0:
                range_index += 1
                continue
            let slot = packed.get(glyph_offset) else:
                pack_ok = false
                break
            if stb.pack_font_range(
                ptr_of(pack_context),
                data.data,
                0,
                pixel_size,
                range.first,
                range.count,
                slot,
            ) == 0:
                pack_ok = false
                break
            glyph_offset += ptr_uint<-range.count
            range_index += 1
        stb.pack_end(ptr_of(pack_context))
        if not pack_ok:
            return Option[TtfAtlas].none
        var rgba = vec.Vec[ubyte].with_capacity(atlas_pixel_count * 4)
        index = 0
        while index < atlas_pixel_count:
            let alpha_value = unsafe: read(alpha_ptr + index)
            rgba.push(255ub)
            rgba.push(255ub)
            rgba.push(255ub)
            rgba.push(alpha_value)
            index += 1
        let glyphs = heap.must_alloc[Glyph](total)
        let inv_w = 1.0 / float<-TTF_ATLAS_WIDTH
        let inv_h = 1.0 / float<-TTF_ATLAS_HEIGHT
        var out_index: ptr_uint = 0
        range_index = 0
        while range_index < ranges.len:
            let range = ranges[range_index]
            var char_index: int = 0
            while char_index < range.count:
                let entry = packed.get(out_index) else:
                    break
                let packed_char = unsafe: read(entry)
                let x0 = float<-packed_char.x0
                let y0 = float<-packed_char.y0
                let px_w = float<-packed_char.x1 - x0
                let px_h = float<-packed_char.y1 - y0
                let glyph = Glyph(
                    codepoint = uint<-(range.first + char_index),
                    uv = types.Rect(
                        x = x0 * inv_w,
                        y = y0 * inv_h,
                        width = px_w * inv_w,
                        height = px_h * inv_h,
                    ),
                    width = px_w,
                    height = px_h,
                    offset_x = packed_char.xoff,
                    offset_y = ascent + packed_char.yoff,
                    advance = packed_char.xadvance,
                )
                unsafe: read(glyphs + out_index) = glyph
                out_index += 1
                char_index += 1
            range_index += 1
        sort_glyphs_by_codepoint(glyphs, total)
        return Option[TtfAtlas].some(value = TtfAtlas(
            width = TTF_ATLAS_WIDTH,
            height = TTF_ATLAS_HEIGHT,
            rgba = rgba,
            glyphs = glyphs,
            glyph_count = total,
            ascent = ascent,
            descent = descent,
            line_gap = line_gap,
            line_height = line_height,
        ))

    public function find_glyph(codepoint: uint) -> Option[Glyph]:
        let base = this.glyphs else:
            return Option[Glyph].none
        return find_glyph_by_codepoint(base, this.glyph_count, codepoint)

    public editable function release() -> void:
        this.rgba.release()
        if this.glyphs != null:
            heap.release(this.glyphs)
            this.glyphs = null
        this.glyph_count = 0


extending Font:
    public static function create_default(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
    ) -> Font:
        var pixels: array[ubyte, 24576]
        if not font8x8.write_atlas_rgba(pixels.as_span()):
            fatal(c"default font atlas buffer size mismatch")
        let texture = resources.create_rgba_texture_with_data(
            device,
            font8x8.ATLAS_WIDTH,
            font8x8.ATLAS_HEIGHT,
            pixels.as_span(),
        )
        return Font(
            texture = texture,
            cell_width = font8x8.GLYPH_WIDTH,
            cell_height = font8x8.GLYPH_HEIGHT,
            atlas_width = font8x8.ATLAS_WIDTH,
            atlas_height = font8x8.ATLAS_HEIGHT,
            kind = FontKind.bitmap8x8,
            base_size = float<-font8x8.GLYPH_HEIGHT,
            ascent = float<-font8x8.GLYPH_HEIGHT,
            descent = 0.0,
            line_gap = 0.0,
            line_height_px = float<-font8x8.GLYPH_HEIGHT,
            glyphs = null,
            glyph_count = 0u,
        )

    public static function load_ttf(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
        data: const_span[ubyte],
        pixel_size: float,
        ranges: const_span[FontRange],
    ) -> Option[Font]:
        if not device.is_open():
            return Option[Font].none
        var atlas = TtfAtlas.build(data, pixel_size, ranges) else:
            return Option[Font].none
        defer: atlas.release()
        let texture = resources.create_rgba_texture_with_data(
            device,
            uint<-atlas.width,
            uint<-atlas.height,
            atlas.rgba.as_span(),
        )
        let glyphs = atlas.glyphs
        let glyph_count = atlas.glyph_count
        atlas.glyphs = null
        atlas.glyph_count = 0
        return Option[Font].some(value = Font(
            texture = texture,
            cell_width = 0u,
            cell_height = 0u,
            atlas_width = uint<-atlas.width,
            atlas_height = uint<-atlas.height,
            kind = FontKind.ttf,
            base_size = pixel_size,
            ascent = atlas.ascent,
            descent = atlas.descent,
            line_gap = atlas.line_gap,
            line_height_px = atlas.line_height,
            glyphs = glyphs,
            glyph_count = glyph_count,
        ))

    public function scale_for(size: float) -> float:
        if this.kind == FontKind.ttf:
            let base = if this.base_size > 0.0: this.base_size else: 16.0
            let target = if size <= 0.0: base else: size
            return target / base
        let glyph_height = if size <= 0.0: float<-this.cell_height else: size
        return glyph_height / float<-this.cell_height

    public function advance(size: float) -> float:
        if this.kind == FontKind.ttf:
            return this.line_height(size)
        return float<-this.cell_width * this.scale_for(size)

    public function line_height(size: float) -> float:
        if this.kind == FontKind.ttf:
            let base = if this.base_size > 0.0: this.base_size else: 16.0
            let px = if this.line_height_px > 0.0: this.line_height_px else: base
            return px * this.scale_for(size)
        return float<-this.cell_height * this.scale_for(size)

    public function glyph_uv(code: int) -> types.Rect:
        return font8x8.glyph_uv(code)

    public function glyph(codepoint: uint) -> Option[Glyph]:
        if this.kind == FontKind.ttf:
            let base = this.glyphs else:
                return Option[Glyph].none
            return find_glyph_by_codepoint(base, this.glyph_count, codepoint)
        if codepoint < 32u or codepoint > 126u:
            return Option[Glyph].none
        let uv = font8x8.glyph_uv(int<-codepoint)
        return Option[Glyph].some(value = Glyph(
            codepoint = codepoint,
            uv = uv,
            width = float<-this.cell_width,
            height = float<-this.cell_height,
            offset_x = 0.0,
            offset_y = 0.0,
            advance = float<-this.cell_width,
        ))

    public function measure(input_text: str, size: float) -> TextMetrics:
        return this.measure_wrapped(input_text, size, 0.0)

    public function measure_wrapped(input_text: str, size: float, wrap_width: float) -> TextMetrics:
        if input_text.len == 0:
            return TextMetrics(width = 0.0, height = 0.0, line_count = 0u)
        var maximum = wrap_width
        if maximum < 0.0:
            maximum = 0.0
        var cursor: ptr_uint = 0
        var lines: uint = 0u
        var widest: float = 0.0
        while cursor < input_text.len:
            let line_opt = this.next_line(input_text, cursor, size, maximum)
            let line = line_opt else:
                break
            lines += 1u
            if line.width > widest:
                widest = line.width
            cursor = line.next_start
            if line.had_newline and cursor >= input_text.len:
                lines += 1u
                break
        return TextMetrics(
            width = widest,
            height = float<-lines * this.line_height(size),
            line_count = lines,
        )

    public function next_line(
        input_text: str,
        line_start: ptr_uint,
        size: float,
        wrap_width: float,
    ) -> Option[TextLine]:
        if input_text.len == 0 or line_start >= input_text.len:
            return Option[TextLine].none
        let scale = this.scale_for(size)
        var maximum = wrap_width
        if maximum < 0.0:
            maximum = 0.0
        var cursor = line_start
        var width: float = 0.0
        var has_break = false
        var break_end: ptr_uint = line_start
        var break_next: ptr_uint = line_start
        var break_width: float = 0.0
        while cursor < input_text.len:
            let decoded = encoding.decode_utf8_codepoint(input_text, cursor)
            match decoded:
                Option.some as payload:
                    let codepoint = payload.value
                    let length = encoding.utf8_codepoint_length(input_text.byte_at(cursor))
                    let step = if length == 0: 1 else: length
                    if codepoint == 10u:
                        return Option[TextLine].some(value = TextLine(
                            start = line_start,
                            end = cursor,
                            next_start = cursor + 1,
                            width = width,
                            had_newline = true,
                        ))
                    if codepoint != 13u:
                        let glyph_opt = this.glyph(codepoint)
                        match glyph_opt:
                            Option.some as glyph_payload:
                                let advance = glyph_payload.value.advance * scale
                                if (
                                    maximum > 0.0
                                    and cursor > line_start
                                    and width + advance > maximum
                                ):
                                    if has_break and break_end > line_start:
                                        return Option[TextLine].some(value = TextLine(
                                            start = line_start,
                                            end = break_end,
                                            next_start = break_next,
                                            width = break_width,
                                            had_newline = false,
                                        ))
                                    return Option[TextLine].some(value = TextLine(
                                        start = line_start,
                                        end = cursor,
                                        next_start = cursor,
                                        width = width,
                                        had_newline = false,
                                    ))
                                width += advance
                                if codepoint == 32u:
                                    has_break = true
                                    break_end = cursor
                                    break_next = cursor + step
                                    break_width = width - advance
                            Option.none:
                                pass
                        cursor += step
                    else:
                        cursor += step
                Option.none:
                    cursor += 1
        return Option[TextLine].some(value = TextLine(
            start = line_start,
            end = cursor,
            next_start = cursor,
            width = width,
            had_newline = false,
        ))

    public editable function release(
        device: ref[device_mod.GpuDevice],
        resources: ref[resources_mod.Resources],
    ) -> void:
        if this.glyphs != null:
            heap.release(this.glyphs)
            this.glyphs = null
        this.glyph_count = 0
        if this.texture.is_valid():
            let _ = resources.destroy_texture(device, this.texture)
            this.texture = handle_mod.Handle[resources_mod.Texture].invalid()
