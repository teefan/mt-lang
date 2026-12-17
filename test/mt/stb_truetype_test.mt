## `std.stb_truetype` is header-only and must provide its own implementation
## unit (`STB_TRUETYPE_IMPLEMENTATION`) and link libm.  Raylib's bundled copy is
## compiled with `STBTT_STATIC`, so it cannot satisfy these symbols.

import std.stb_truetype as stb


@[test]
function test_stb_truetype_links_standalone() -> void:
    let header: array[ubyte, 4] = ('t', 'r', 'u', 'e')
    let data = const_ptr_of(header[0])
    expect_eq(stb.get_number_of_fonts(data), 1)
    expect_eq(stb.get_font_offset_for_index(data, 0), 0)
    expect_eq(stb.get_font_offset_for_index(data, 1), -1)
