## Embedded 8x8 bitmap font data for the zero-asset boot default font.
##
## Glyphs cover printable ASCII 32..126 (95 glyphs, 8 row bytes each, MSB-first
## leftmost pixel). The atlas is 16 columns x 6 rows of 8x8 cells (128x48 RGBA8).
## Pure module: no SDL3 dependency.

import std.engine.types as types

public const FIRST_CHAR: int = 32
public const LAST_CHAR: int = 126
public const GLYPH_COUNT: ptr_uint = 95
public const GLYPH_WIDTH: uint = 8u
public const GLYPH_HEIGHT: uint = 8u
public const ATLAS_COLUMNS: uint = 16u
public const ATLAS_ROWS: uint = 6u
public const ATLAS_WIDTH: uint = 128u
public const ATLAS_HEIGHT: uint = 48u
public const ATLAS_RGBA_BYTES: ptr_uint = 24576

const GLYPH_ROWS: array[ubyte, 760] = array[ubyte, 760](
    0, 0, 0, 0, 0, 0, 0, 0, 48, 120, 120, 48, 48, 0, 48, 0,
    108, 108, 108, 0, 0, 0, 0, 0, 108, 108, 254, 108, 254, 108, 108, 0,
    48, 124, 192, 120, 12, 248, 48, 0, 0, 198, 204, 24, 48, 102, 198, 0,
    56, 108, 56, 118, 220, 204, 118, 0, 96, 96, 192, 0, 0, 0, 0, 0,
    24, 48, 96, 96, 96, 48, 24, 0, 96, 48, 24, 24, 24, 48, 96, 0,
    0, 102, 60, 255, 60, 102, 0, 0, 0, 48, 48, 252, 48, 48, 0, 0,
    0, 0, 0, 0, 0, 48, 48, 96, 0, 0, 0, 252, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 48, 48, 0, 6, 12, 24, 48, 96, 192, 128, 0,
    124, 198, 206, 222, 246, 230, 124, 0, 48, 112, 48, 48, 48, 48, 252, 0,
    120, 204, 12, 56, 96, 204, 252, 0, 120, 204, 12, 56, 12, 204, 120, 0,
    28, 60, 108, 204, 254, 12, 30, 0, 252, 192, 248, 12, 12, 204, 120, 0,
    56, 96, 192, 248, 204, 204, 120, 0, 252, 204, 12, 24, 48, 48, 48, 0,
    120, 204, 204, 120, 204, 204, 120, 0, 120, 204, 204, 124, 12, 24, 112, 0,
    0, 48, 48, 0, 0, 48, 48, 0, 0, 48, 48, 0, 0, 48, 48, 96,
    24, 48, 96, 192, 96, 48, 24, 0, 0, 0, 252, 0, 0, 252, 0, 0,
    96, 48, 24, 12, 24, 48, 96, 0, 120, 204, 12, 24, 48, 0, 48, 0,
    124, 198, 222, 222, 222, 192, 120, 0, 48, 120, 204, 204, 252, 204, 204, 0,
    252, 102, 102, 124, 102, 102, 252, 0, 60, 102, 192, 192, 192, 102, 60, 0,
    248, 108, 102, 102, 102, 108, 248, 0, 254, 98, 104, 120, 104, 98, 254, 0,
    254, 98, 104, 120, 104, 96, 240, 0, 60, 102, 192, 192, 206, 102, 62, 0,
    204, 204, 204, 252, 204, 204, 204, 0, 120, 48, 48, 48, 48, 48, 120, 0,
    30, 12, 12, 12, 204, 204, 120, 0, 230, 102, 108, 120, 108, 102, 230, 0,
    240, 96, 96, 96, 98, 102, 254, 0, 198, 238, 254, 254, 214, 198, 198, 0,
    198, 230, 246, 222, 206, 198, 198, 0, 56, 108, 198, 198, 198, 108, 56, 0,
    252, 102, 102, 124, 96, 96, 240, 0, 120, 204, 204, 204, 220, 120, 28, 0,
    252, 102, 102, 124, 108, 102, 230, 0, 120, 204, 224, 112, 28, 204, 120, 0,
    252, 180, 48, 48, 48, 48, 120, 0, 204, 204, 204, 204, 204, 204, 252, 0,
    204, 204, 204, 204, 204, 120, 48, 0, 198, 198, 198, 214, 254, 238, 198, 0,
    198, 68, 108, 56, 56, 108, 198, 0, 204, 204, 204, 120, 48, 48, 120, 0,
    254, 198, 140, 24, 50, 102, 254, 0, 120, 96, 96, 96, 96, 96, 120, 0,
    192, 96, 48, 24, 12, 6, 2, 0, 120, 24, 24, 24, 24, 24, 120, 0,
    16, 56, 108, 198, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255,
    48, 48, 24, 0, 0, 0, 0, 0, 0, 0, 120, 12, 124, 204, 124, 0,
    96, 96, 96, 124, 102, 102, 124, 0, 0, 0, 120, 204, 192, 204, 120, 0,
    12, 12, 12, 124, 204, 204, 124, 0, 0, 0, 120, 204, 252, 192, 120, 0,
    56, 108, 96, 240, 96, 96, 240, 0, 0, 0, 124, 204, 204, 124, 12, 248,
    96, 96, 124, 102, 102, 102, 102, 0, 48, 0, 112, 48, 48, 48, 120, 0,
    12, 0, 12, 12, 12, 12, 108, 56, 96, 96, 102, 108, 120, 108, 102, 0,
    112, 48, 48, 48, 48, 48, 120, 0, 0, 0, 204, 254, 254, 214, 198, 0,
    0, 0, 248, 204, 204, 204, 204, 0, 0, 0, 120, 204, 204, 204, 120, 0,
    0, 0, 124, 102, 102, 124, 96, 96, 0, 0, 124, 204, 204, 124, 12, 12,
    0, 0, 220, 118, 102, 96, 240, 0, 0, 0, 124, 192, 120, 12, 248, 0,
    16, 48, 124, 48, 48, 52, 24, 0, 0, 0, 204, 204, 204, 204, 124, 0,
    0, 0, 204, 204, 204, 120, 48, 0, 0, 0, 198, 214, 254, 254, 108, 0,
    0, 0, 198, 108, 56, 108, 198, 0, 0, 0, 204, 204, 204, 124, 12, 248,
    0, 0, 252, 152, 48, 100, 252, 0, 28, 48, 48, 224, 48, 48, 28, 0,
    24, 24, 24, 0, 24, 24, 24, 0, 224, 48, 48, 28, 48, 48, 224, 0,
    118, 220, 0, 0, 0, 0, 0, 0,
)


public function glyph_row(code: int, row: int) -> ubyte:
    if code < FIRST_CHAR or code > LAST_CHAR or row < 0 or row >= int<-GLYPH_HEIGHT:
        return 0ub
    let index = ptr_uint<-(code - FIRST_CHAR) * 8 + row
    return GLYPH_ROWS[index]


public function glyph_index(code: int) -> ptr_uint:
    if code < FIRST_CHAR or code > LAST_CHAR:
        return 0
    return ptr_uint<-(code - FIRST_CHAR)


public function glyph_uv(code: int) -> types.Rect:
    let index = glyph_index(code)
    let cell_x = index % ptr_uint<-ATLAS_COLUMNS
    let cell_y = index / ptr_uint<-ATLAS_COLUMNS
    let x = float<-cell_x * float<-GLYPH_WIDTH / float<-ATLAS_WIDTH
    let y = float<-cell_y * float<-GLYPH_HEIGHT / float<-ATLAS_HEIGHT
    let width = float<-GLYPH_WIDTH / float<-ATLAS_WIDTH
    let height = float<-GLYPH_HEIGHT / float<-ATLAS_HEIGHT
    return types.Rect(x = x, y = y, width = width, height = height)


public function write_atlas_rgba(pixels: span[ubyte]) -> bool:
    if pixels.len < ATLAS_RGBA_BYTES:
        return false

    let pixel_count = ptr_uint<-(ATLAS_WIDTH * ATLAS_HEIGHT)
    var pixel: ptr_uint = 0
    while pixel < pixel_count:
        let base = pixel * 4
        pixels[base] = 0ub
        pixels[base + 1] = 0ub
        pixels[base + 2] = 0ub
        pixels[base + 3] = 0ub
        pixel += 1

    var glyph: ptr_uint = 0
    while glyph < GLYPH_COUNT:
        let cell_x = glyph % ptr_uint<-ATLAS_COLUMNS
        let cell_y = glyph / ptr_uint<-ATLAS_COLUMNS
        var row: ptr_uint = 0
        while row < ptr_uint<-GLYPH_HEIGHT:
            let bits = glyph_row(FIRST_CHAR + int<-glyph, int<-row)
            var col: ptr_uint = 0
            while col < ptr_uint<-GLYPH_WIDTH:
                let mask = ubyte<-(0x80u >> uint<-col)
                if (bits & mask) != 0ub:
                    let px = cell_x * ptr_uint<-GLYPH_WIDTH + col
                    let py = cell_y * ptr_uint<-GLYPH_HEIGHT + row
                    let base = (py * ptr_uint<-ATLAS_WIDTH + px) * 4
                    pixels[base] = 255ub
                    pixels[base + 1] = 255ub
                    pixels[base + 2] = 255ub
                    pixels[base + 3] = 255ub
                col += 1
            row += 1
        glyph += 1
    return true
