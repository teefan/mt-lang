# In-language tests for the freestanding C runtime symbols in std.rt.

import std.rt as rt


@[test]
function test_rt_memcpy_memset_memmove_memcmp_strlen() -> void:
    var src: array[ubyte, 4] = (1, 2, 3, 4)
    var dst: array[ubyte, 4] = (0, 0, 0, 0)
    let dst_void = unsafe: reinterpret[ptr[void]](ptr_of(dst))
    let src_void = unsafe: reinterpret[const_ptr[void]](ptr_of(src))
    let copied = rt.memcpy(dst_void, src_void, 4)
    expect(copied != zero[ptr[void]], "memcpy returns destination")
    expect_eq(dst[2], 3)
    expect(rt.memcmp(src_void, dst_void, 4) == 0, "memcmp equal")
    let _ = rt.memset(dst_void, 7, 4)
    expect_eq(dst[0], 7)
    expect_eq(dst[3], 7)
    expect(rt.memcmp(src_void, dst_void, 4) != 0, "memcmp differs")

    var overlap: array[ubyte, 8] = (1, 2, 3, 4, 5, 6, 7, 8)
    let base = unsafe: reinterpret[ptr[ubyte]](ptr_of(overlap))
    let _ = rt.memmove(
        unsafe: reinterpret[ptr[void]](base + 2),
        unsafe: reinterpret[const_ptr[void]](base),
        4,
    )
    expect_eq(overlap[0], 1)
    expect_eq(overlap[1], 2)
    expect_eq(overlap[2], 1)
    expect_eq(overlap[5], 4)
    let _ = rt.memmove(
        unsafe: reinterpret[ptr[void]](base),
        unsafe: reinterpret[const_ptr[void]](base + 2),
        4,
    )
    expect_eq(overlap[0], 1)
    expect_eq(overlap[3], 4)
    expect(rt.strlen(unsafe: reinterpret[const_ptr[char]](c"hello")) == 5, "strlen")
