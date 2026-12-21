# Async format-local ownership regressions.
#
# A dynamic format local owns a heap allocation distinct from its borrowed
# `str` view.  Reassigning the binding to a literal, another formatted value or
# a borrowed input must release the old allocation exactly once when no alias,
# slice, capture, deferred read or outstanding task needs it, while keeping
# every escaping/aliased view alive.

import std.async as aio
import std.fmt as fmt
import std.mem.scratch as scratch
import std.result as res
import std.string as string
import test.mt.fixtures.format_escape_probe as probe

var g_eval_count: int = 0
var g_defer_len: int = 0


async function async_no_await_reassign(n: int) -> str:
    var s = f"noawait-#{n}"
    s = "plain-async-literal"
    return s


async function owned_async_return_format(n: int) -> string.String:
    let _ = await aio.sleep(0)
    var owner = string.String.create()
    owner.append("owned-async-")
    fmt.append_int(ref_of(owner), n)
    return owner


async function owned_async_fmt_format(n: int) -> string.String:
    let _ = await aio.sleep(0)
    let frame = scratch.mark()
    defer: scratch.reset(frame)
    return fmt.format(f"owned-fmt-#{n}")


async function async_defer_current_case(n: int) -> bool:
    var s = f"defer-#{n}"
    defer: g_defer_len = int<-s.len
    s = "changed"
    return s == "changed"


function tick_value(n: int) -> int:
    g_eval_count += 1
    return n


async function async_reassign_format_to_literal(n: int) -> str:
    let _ = await aio.sleep(0)
    var s = f"owned-#{n}"
    s = "static-literal"
    return s


async function async_overwrite_kinds(n: int, borrowed: str, expected_fmt: str) -> bool:
    let _ = await aio.sleep(0)
    var s = f"first-#{n}"
    if s.len == 0:
        return false
    s = "literal-value"
    let literal_ok = s == "literal-value"
    s = f"second-#{n}"
    let fmt_ok = s == expected_fmt
    s = borrowed
    return literal_ok and fmt_ok and s == "borrowed-input"


async function async_overwrite_loop(count: int) -> int:
    let _ = await aio.sleep(0)
    var s = f"start-#{count}"
    s = "borrowed"
    var total = int<-s.len
    var i = 0
    while i < count:
        s = f"loop-#{i}"
        total += int<-s.len
        s = f"again-#{i}"
        total += int<-s.len
        s = "lit"
        total += int<-s.len
        i += 1
    return total


async function async_frame_loop(count: int) -> int:
    let _ = await aio.sleep(0)
    var total = 0
    var i = 0
    while i < count:
        let _ = await aio.sleep(0)
        var local = f"frame-#{i}"
        total += int<-local.len
        local = "done"
        total += int<-local.len
        i += 1
    return total


async function async_plain_block_loop(count: int) -> int:
    let _ = await aio.sleep(0)
    var total = 0
    var i = 0
    while i < count:
        if i >= 0:
            var local = f"plain-#{i}"
            total += int<-local.len
            local = "done"
            total += int<-local.len
        i += 1
    return total


async function async_early_branch(flag: bool, early: bool, n: int) -> int:
    let _ = await aio.sleep(0)
    var s = f"branch-#{n}"
    if flag:
        let _ = await aio.sleep(0)
        s = f"then-#{n}"
        if early:
            return 100 + int<-s.len
    else:
        s = "else-literal"
        let _ = s
    s = "joined"
    return int<-s.len


async function async_may_fail(ok: bool) -> res.Result[int, str]:
    let _ = await aio.sleep(0)
    if ok:
        return res.Result[int, str].success(value = 7)
    return res.Result[int, str].failure(error = "nope")


async function async_error_path(ok: bool, n: int) -> res.Result[int, str]:
    let _ = await aio.sleep(0)
    var s = f"error-#{n}"
    let inner = await async_may_fail(ok)
    let value = try inner
    s = f"after-#{n}"
    let after_len = int<-s.len
    s = "done"
    let done_len = int<-s.len
    return res.Result[int, str].success(value = value + after_len + done_len)


async function async_repeated_reassignment(n: int) -> int:
    let _ = await aio.sleep(0)
    var s = f"repeat-#{n}"
    s = "x"
    return int<-s.len


async function async_side_effect_overwrite(n: int) -> int:
    let _ = await aio.sleep(0)
    var s = f"value=#{tick_value(n)}"
    s = "done"
    return int<-s.len


async function async_cancel_holder(n: int) -> int:
    var s = f"cancel-#{n}"
    let _ = await aio.sleep(60000)
    return int<-s.len


function expected_frame_loop_total(count: int) -> int:
    var total = 0
    var i = 0
    while i < count:
        var v = i
        var digits = 1
        while v >= 10:
            v /= 10
            digits += 1
        total += 6 + digits
        total += 4
        i += 1
    return total


function expected_overwrite_total(count: int) -> int:
    var total = 8
    var i = 0
    while i < count:
        var v = i
        var digits = 1
        while v >= 10:
            v /= 10
            digits += 1
        total += 5 + digits
        total += 6 + digits
        total += 3
        i += 1
    return total


@[test]
function test_async_reassign_to_literal_owns_old_buffer() -> void:
    let r = aio.wait[str](async_reassign_format_to_literal(42))
    expect_eq(r, "static-literal")


@[test]
function test_async_overwrite_literal_format_borrowed() -> void:
    expect(aio.wait[bool](async_overwrite_kinds(7, "borrowed-input", "second-7")))


@[test]
function test_async_overwrite_loop_bounded() -> void:
    scratch.release()
    let warm = aio.wait[int](async_overwrite_loop(8))
    let live_warm = probe.mt_format_probe_live_bytes()
    let total = aio.wait[int](async_overwrite_loop(512))
    let live_after = probe.mt_format_probe_live_bytes()
    expect_eq(warm, expected_overwrite_total(8))
    expect_eq(total, expected_overwrite_total(512))
    expect(live_after <= live_warm + 8192, "loop overwrite allocations stay bounded")
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_async_frame_and_plain_loop_locals() -> void:
    expect_eq(aio.wait[int](async_frame_loop(64)), expected_frame_loop_total(64))
    expect_eq(aio.wait[int](async_plain_block_loop(64)), expected_frame_loop_total(64))
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_async_early_return_and_branch_joins() -> void:
    expect_eq(aio.wait[int](async_early_branch(true, true, 3)), 100 + 6)
    expect_eq(aio.wait[int](async_early_branch(true, false, 3)), 6)
    expect_eq(aio.wait[int](async_early_branch(false, false, 3)), 6)


@[test]
function test_async_error_propagation_paths() -> void:
    match aio.wait[res.Result[int, str]](async_error_path(true, 9)):
        res.Result.success as s:
            expect_eq(s.value, 7 + 7 + 4)
        res.Result.failure:
            expect(false, "expected success result")
    match aio.wait[res.Result[int, str]](async_error_path(false, 9)):
        res.Result.success:
            expect(false, "expected failure result")
        res.Result.failure as f:
            expect_eq(f.error, "nope")


@[test]
function test_async_repeated_coroutine_completions() -> void:
    var total = 0
    var i = 0
    while i < 64:
        total += aio.wait[int](async_repeated_reassignment(i))
        i += 1
    expect_eq(total, 64)


@[test]
function test_async_interpolation_side_effect_once() -> void:
    g_eval_count = 0
    var i = 0
    while i < 8:
        expect_eq(aio.wait[int](async_side_effect_overwrite(i)), 4)
        i += 1
    expect_eq(g_eval_count, 8)


@[test]
function test_async_reassign_loop_no_heap_growth() -> void:
    scratch.release()
    # Warm past allocator cache fill: glibc before 2.41 allocates calloc
    # chunks outside tcache, and mallinfo2 counts the freed tcache entries
    # as live until the per-size bins saturate.
    var warm = 0
    while warm < 16:
        let r = aio.wait[str](async_reassign_format_to_literal(warm))
        expect_eq(r, "static-literal")
        warm += 1
    let live_warm = probe.mt_format_probe_live_bytes()
    var i = 0
    var last: str = ""
    while i < 256:
        last = aio.wait[str](async_reassign_format_to_literal(i))
        i += 1
    let live_after = probe.mt_format_probe_live_bytes()
    expect_eq(last, "static-literal")
    expect(live_after <= live_warm + 2048, "async reassignment does not grow live heap")


@[test]
function test_async_cancel_releases_owned_format() -> void:
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_cancel_holder(5)
        task.cancel(task.frame)
        task.release(task.frame)
    aio.run_with_runtime(body)


@[test]
function test_async_no_await_local_reassignment() -> void:
    var i = 0
    while i < 64:
        let r = aio.wait[str](async_no_await_reassign(i))
        expect_eq(r, "plain-async-literal")
        i += 1


@[test]
function test_async_defer_reads_current_binding() -> void:
    var i = 0
    while i < 16:
        g_defer_len = 0
        expect(aio.wait[bool](async_defer_current_case(i % 10)))
        expect_eq(g_defer_len, 7)
        i += 1


function sync_local_formats(n: int) -> int:
    let a = f"left-#{n}"
    var b = f"right-#{n}"
    let left_len = int<-a.len
    b = "done"
    let done_len = int<-b.len
    return left_len + done_len


@[test]
function test_sync_local_formats_release_without_escape() -> void:
    scratch.release()
    let warm_total = sync_local_formats(0)
    let live_warm = probe.mt_format_probe_live_bytes()
    var total = 0
    var i = 0
    while i < 256:
        total += sync_local_formats(i)
        i += 1
    let live_after = probe.mt_format_probe_live_bytes()
    expect_eq(warm_total, 6 + 4)
    expect_eq(total, 2962)
    expect(live_after <= live_warm + 2048, "sync format locals release at scope exit")
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_owned_string_move_and_release_across_async_boundary() -> void:
    scratch.release()
    var i = 0
    while i < 64:
        var owner = aio.wait[string.String](owned_async_return_format(i))
        let view = owner.as_str()
        var expected = fmt.format(f"owned-async-#{i}")
        let ok = view == expected.as_str()
        expected.release()
        owner.release()
        expect(ok)
        i += 1
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_owned_fmt_format_across_async_boundary() -> void:
    scratch.release()
    var i = 0
    while i < 32:
        var owner = aio.wait[string.String](owned_async_fmt_format(i))
        let view = owner.as_str()
        var expected = fmt.format(f"owned-fmt-#{i}")
        let ok = view == expected.as_str()
        expected.release()
        owner.release()
        expect(ok)
        i += 1
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_owned_older_view_survives_owner_replacement() -> void:
    var i = 0
    while i < 32:
        var old_owner = fmt.format(f"old-#{i}")
        let old_view = old_owner.as_str()
        var expected_old = fmt.format(f"old-#{i}")
        var new_owner = fmt.format(f"new-#{i}")
        var churn = fmt.format(f"churn-#{i}-longer-buffer")
        # Read the older view after allocator churn while its owner is alive.
        let ok = old_view == expected_old.as_str()
        expected_old.release()
        if not ok:
            old_owner.release()
            new_owner.release()
            churn.release()
            expect(false, "older view should remain valid while owner alive")
        churn.release()
        new_owner.release()
        old_owner.release()
        i += 1
