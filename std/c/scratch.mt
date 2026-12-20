external

include "scratch_support.h"


external function mt_scratch_alloc(size: ptr_uint, alignment: ptr_uint) -> ptr[void]?
external function mt_scratch_mark_state_v2(block_index: ptr[ptr_uint], offset: ptr[ptr_uint], token: ptr[ptr_uint]) -> void
external function mt_scratch_reset_v2(block_index: ptr_uint, offset: ptr_uint, token: ptr_uint) -> void
external function mt_scratch_release_all() -> void
external function mt_scratch_used_bytes() -> ptr_uint
external function mt_scratch_reserved_bytes() -> ptr_uint
