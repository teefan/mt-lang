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
external function mt_hud_ffi_cstr_hash(text: cstr) -> int
external function mt_hud_ffi_pair_hash(first: cstr, second: cstr) -> int
external function mt_hud_ffi_echo(text: cstr) -> cstr
external function mt_hud_ffi_remember_text(text: cstr) -> int
external function mt_hud_ffi_remember_check() -> int
