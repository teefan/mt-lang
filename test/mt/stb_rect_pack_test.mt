## `std.stb_rect_pack` is header-only and must provide its own implementation
## unit (`STB_RECT_PACK_IMPLEMENTATION`) when raylib does not embed one.

import std.stb_rect_pack as rp


@[test]
function test_stb_rect_pack_links_standalone() -> void:
    var context: rp.context
    var nodes: array[rp.node, 64]
    var rects: array[rp.rect, 2]
    rects[0] = rp.rect(id = 0, w = 16, h = 16, x = 0, y = 0, was_packed = 0)
    rects[1] = rp.rect(id = 1, w = 16, h = 16, x = 0, y = 0, was_packed = 0)
    rp.init_target(ptr_of(context), 64, 64, ptr_of(nodes[0]), 64)
    expect_eq(rp.pack_rects(ptr_of(context), ptr_of(rects[0]), 2), 1)
