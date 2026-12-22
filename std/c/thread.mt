external

link "uv"
include "thread_support.h"


opaque mt_thread_handle = c"mt_thread_handle"


external function mt_thread_handle_size() -> ptr_uint
external function mt_thread_create(handle: ptr[mt_thread_handle], entry: fn(arg: ptr[void]) -> void, arg: ptr[void]) -> int
external function mt_thread_join(handle: ptr[mt_thread_handle]) -> int
external function mt_thread_detach(handle: ptr[mt_thread_handle]) -> int
external function mt_thread_sleep_ms(milliseconds: uint) -> void
external function mt_thread_error_text(code: int) -> cstr
