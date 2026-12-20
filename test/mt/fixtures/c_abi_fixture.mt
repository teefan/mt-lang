external

compiler_flag "-Itest/mt/fixtures"
include "c_abi_fixture.h"


external function mt_abi_plain_size() -> ptr_uint
external function mt_abi_plain_align() -> ptr_uint
external function mt_abi_plain_offset_value() -> ptr_uint
external function mt_abi_plain_offset_weight() -> ptr_uint
external function mt_abi_packed_size() -> ptr_uint
external function mt_abi_packed_offset_value() -> ptr_uint
external function mt_abi_packed_offset_flags() -> ptr_uint
external function mt_abi_aligned16_size() -> ptr_uint
external function mt_abi_aligned16_align() -> ptr_uint
external function mt_abi_call_cb(cb: fn(x: int) -> int, x: int) -> int
external function mt_abi_cstr_len(s: cstr) -> ptr_uint
