external

include "durable_support.h"


struct mt_durable_string = c"mt_durable_string":
    data: ptr[char]?
    len: ptr_uint


struct mt_durable_error = c"mt_durable_error":
    code: int
    message_data: ptr[char]?
    message_len: ptr_uint


external function mt_durable_open_temp(
    directory: cstr,
    stem: cstr,
    mode: int,
    out out_fd: int,
    out out_path: mt_durable_string,
    out out_error: mt_durable_error,
) -> int
external function mt_durable_write_all(
    descriptor: int,
    data: const_ptr[ubyte]?,
    len: ptr_uint,
    out out_error: mt_durable_error,
) -> int
external function mt_durable_fsync_fd(descriptor: int, out out_error: mt_durable_error) -> int
external function mt_durable_close_fd(descriptor: int, out out_error: mt_durable_error) -> int
external function mt_durable_sync_directory(path: cstr, out out_error: mt_durable_error) -> int
external function mt_durable_open_target(
    path: cstr,
    mode: int,
    out out_fd: int,
    out out_error: mt_durable_error,
) -> int
external function mt_durable_open_lock(
    path: cstr,
    mode: int,
    out out_fd: int,
    out out_error: mt_durable_error,
) -> int
external function mt_durable_lock_fd(
    descriptor: int,
    exclusive: int,
    nonblocking: int,
    out out_error: mt_durable_error,
) -> int
external function mt_durable_unlock_fd(descriptor: int, out out_error: mt_durable_error) -> int
