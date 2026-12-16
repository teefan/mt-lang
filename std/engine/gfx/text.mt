## Text layout and metrics over the embedded 8x8 bitmap font (`font8x8.mt`).
## The renderer draws glyphs through the regular 2D sprite batch using the
## default font atlas texture created from `font8x8.write_atlas_rgba`.

import std.engine.gfx.device as device_mod
import std.engine.gfx.font8x8 as font8x8
import std.engine.gfx.resources as resources_mod
import std.engine.handle as handle_mod
import std.engine.types as types
import std.str as text_ops

public const DEFAULT_TEXT_SIZE: float = 8.0
public const ATLAS_PIXEL_BYTES: ptr_uint = 24576

public struct TextMetrics:
    width: float
    height: float
    line_count: uint

public struct Font:
    texture: handle_mod.Handle[resources_mod.Texture]
    cell_width: uint
    cell_height: uint
    atlas_width: uint
    atlas_height: uint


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
        )

    public function glyph_uv(code: int) -> types.Rect:
        return font8x8.glyph_uv(code)

    public function scale_for(size: float) -> float:
        let glyph_height = if size <= 0.0: float<-this.cell_height else: size
        return glyph_height / float<-this.cell_height

    public function advance(size: float) -> float:
        return float<-this.cell_width * this.scale_for(size)

    public function line_height(size: float) -> float:
        return float<-this.cell_height * this.scale_for(size)

    public function measure(input_text: str, size: float) -> TextMetrics:
        if input_text.len == 0:
            return TextMetrics(width = 0.0, height = 0.0, line_count = 0u)
        let advance = this.advance(size)
        let line_height = this.line_height(size)
        var line_width: float = 0.0
        var max_width: float = 0.0
        var lines: uint = 1u
        var index: ptr_uint = 0
        while index < input_text.len:
            let value = input_text.byte_at(index)
            if value == 10ub:
                if line_width > max_width:
                    max_width = line_width
                lines += 1u
                line_width = 0.0
            else if value >= 32ub and value <= 126ub:
                line_width += advance
            index += 1
        if line_width > max_width:
            max_width = line_width
        return TextMetrics(
            width = max_width,
            height = float<-lines * line_height,
            line_count = lines,
        )
