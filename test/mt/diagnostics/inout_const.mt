# expect-error: cannot pass constant NAMELEN to an `inout` parameter
import std.libuv as uv

const NAMELEN: ptr_uint = 16


function main() -> int:
    var buffer: array[char, 256]
    let status = uv.os_homedir(ptr_of(buffer[0]), NAMELEN)
    let _ = status
    return 0
