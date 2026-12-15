## Mutable `str_buffer[N] as ptr[char]` foreign arguments must write through to
## struct fields reached via `ref[T]`, not into a temporary copy.

import std.c.string as cstring
import std.libc as libc


public foreign function fill_a[N](buffer: str_buffer[N] as ptr[char]) -> ptr[void] = cstring.mt_string_memset(buffer, 65, buffer_public.capacity() - 1)
public foreign function fill_simple[N](buffer: str_buffer[N] as ptr[char], value: int, size: ptr_uint) -> ptr[void] = cstring.mt_string_memset


struct Box:
    buf: str_buffer[16]
    flag: bool


function fill_inline(box: ref[Box]) -> void:
    box.buf.clear()
    let _ = fill_a(box.buf)


function fill_direct(box: ref[Box]) -> void:
    box.buf.clear()
    let _ = fill_simple(box.buf, 66, 15)


@[test]
function test_inline_mapping_writes_through_ref_field() -> void:
    var box = zero[Box]
    fill_inline(ref_of(box))
    expect_eq(box.buf.as_str(), "AAAAAAAAAAAAAAA")


@[test]
function test_simple_mapping_writes_through_ref_field() -> void:
    var box = zero[Box]
    fill_direct(ref_of(box))
    expect_eq(box.buf.as_str(), "BBBBBBBBBBBBBBB")


@[test]
function test_libc_resolve_path_writes_through_ref_field() -> void:
    var box = zero[Box]
    box.buf.assign("x")
    let _ = libc.resolve_path("/tmp", box.buf)
    expect_eq(box.buf.as_str(), "/tmp")


@[test]
function test_local_str_buffer_still_writes_in_place() -> void:
    var local: str_buffer[16]
    local.clear()
    let _ = fill_a(local)
    expect_eq(local.as_str(), "AAAAAAAAAAAAAAA")
