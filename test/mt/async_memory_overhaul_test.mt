# Async completion/captured-task-root ownership regression tests.
#
# Direct `Task[T]` expressions passed to aio.wait/run are wrapped in a
# compiler-generated capturing proc; its env must be released after the
# synchronous wait completes (verified under `mtc test --sanitize`).

import std.async as aio
import std.mem.scratch as scratch


function consume_line(line: str) -> ptr_uint:
    var total: ptr_uint = 0
    var i: ptr_uint = 0
    while i < line.len:
        total = total * 31 + ptr_uint<-line[i]
        i += 1
    return total


async function delayed_value(n: int) -> int:
    let _ = await aio.sleep(0)
    return n * 3 + 1


async function delayed_format_checksum(n: int) -> ptr_uint:
    let _ = await aio.sleep(0)
    return consume_line(f"async value #{n}")

var g_void_sink: ptr_uint = 0


async function delayed_void(n: int) -> void:
    let _ = await aio.sleep(0)
    g_void_sink += consume_line(f"void value #{n}")


@[test]
function test_direct_task_root_capture_repeated_completions() -> void:
    scratch.release()
    var total: int = 0
    var i: int = 0
    while i < 64:
        total += aio.wait[int](delayed_value(i))
        i += 1
    expect_eq(total, 6112)
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_async_sleep_and_formatting_combination() -> void:
    scratch.release()
    var checksum: ptr_uint = 0
    var i: int = 0
    while i < 32:
        checksum += aio.wait[ptr_uint](delayed_format_checksum(i))
        i += 1
    expect(checksum > 0, "formatted async checksum is nonzero")
    # Async direct formatting stays on the public scratch arena and the normal
    # wrapper cleanup releases it at shutdown.
    scratch.release()
    expect_eq(scratch.used_bytes(), 0)


@[test]
function test_direct_void_task_root_capture() -> void:
    g_void_sink = 0
    aio.wait[void](delayed_void(7))
    expect(g_void_sink > 0, "void task ran")
    scratch.release()
    expect_eq(scratch.reserved_bytes(), 0)
