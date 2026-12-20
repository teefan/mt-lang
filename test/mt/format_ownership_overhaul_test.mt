import std.async as aio
import std.fmt as fmt
import std.mem.scratch as scratch
import std.string as string


@[test]
function test_slice_of_owned_format_view_stays_valid_while_owner_alive() -> void:
    var owner = fmt.format(f"hello-#{42}-world")
    defer: owner.release()
    let slice = owner.as_str().slice(0, 5)
    expect_eq(slice, "hello")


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


async function async_return_owned_format(n: int) -> string.String:
    let _ = await aio.sleep(0)
    var owner = string.String.create()
    owner.append("async-")
    fmt.append_int(ref_of(owner), n)
    return owner


async function async_reassign_format_to_literal(n: int) -> str:
    let _ = await aio.sleep(0)
    var s = f"async-#{n}"
    s = "static-literal"
    return s


@[test]
function test_async_cps_format_local_and_owned_return_are_leak_free() -> void:
    var r1 = aio.wait[string.String](async_return_owned_format(99))
    let ok = r1.as_str() == "async-99"
    r1.release()
    expect(ok)
    let r2 = aio.wait[str](async_reassign_format_to_literal(99))
    expect_eq(r2, "static-literal")
