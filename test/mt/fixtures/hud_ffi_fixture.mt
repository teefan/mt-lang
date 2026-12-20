external

compiler_flag "-Itest/mt/fixtures"
include "hud_ffi_fixture.h"


external function mt_hud_ffi_draw_text(
    text: cstr,
    pos_x: int,
    pos_y: int,
    font_size: int,
    color: int,
) -> int
