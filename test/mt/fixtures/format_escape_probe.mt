external

compiler_flag "-Itest/mt/fixtures"
include "format_escape_probe.h"


external function mt_format_probe_live_bytes() -> ptr_uint
external function mt_format_probe_print(label: cstr) -> void
external function mt_format_probe_print_arena(label: cstr, scratch_used: ptr_uint, scratch_reserved: ptr_uint) -> void
external function mt_format_probe_register_shutdown() -> void
