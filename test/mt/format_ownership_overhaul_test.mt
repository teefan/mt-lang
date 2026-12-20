import std.async as aio
import std.fmt as fmt
import std.mem.scratch as scratch
import std.str as text_ops
import std.string as string

var g_saved_view: str = ""


function save_view(v: str) -> void:
    g_saved_view = v


function make_and_save_slice(n: int) -> void:
    let s = f"hello-#{n}-world"
    save_view(s.slice(0, 5))


@[test]
function test_slice_of_format_local_does_not_uaf() -> void:
    g_saved_view = ""
    make_and_save_slice(42)
    expect_eq(g_saved_view, "hello")


@[test]
function test_fmt_format_direct_sink_uses_zero_scratch() -> void:
    scratch.release()
    expect_eq(scratch.used_bytes(), 0)
    var owned = fmt.format(f"score=#{123} ok=#{true}")
    defer: owned.release()
    expect_eq(owned.as_str(), "score=123 ok=true")
    expect_eq(scratch.used_bytes(), 0)
    expect_eq(scratch.reserved_bytes(), 0)


@[test]
function test_hm_off_fstring_uses_scratch_not_heap() -> void:
    scratch.release()
    let m = scratch.mark()
    defer: scratch.reset(m)

    let cond = true
    let a = if cond: f"branch-#{7}" else: "other"
    expect_eq(a, "branch-7")
    expect(scratch.used_bytes() > 0)

    let pair = (f"tuple-#{9}", 1)
    expect_eq(pair._0, "tuple-9")

    let flag = true and f"len-#{123}".len > 0
    expect(flag)


async function async_return_format(n: int) -> str:
    let _ = await aio.sleep(0)
    let s = f"async-#{n}"
    return s


async function async_reassign_format_to_literal(n: int) -> str:
    let _ = await aio.sleep(0)
    var s = f"async-#{n}"
    s = "static-literal"
    return s


@[test]
function test_async_cps_format_local_no_uaf_or_invalid_free() -> void:
    let r1 = aio.wait[str](async_return_format(99))
    expect_eq(r1, "async-99")
    let r2 = aio.wait[str](async_reassign_format_to_literal(99))
    expect_eq(r2, "static-literal")
