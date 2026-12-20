# Automatic compiler-temporary formatting paths and their safety boundaries.

import std.async as aio
import std.mem.scratch as scratch
import test.mt.fixtures.scratch_teardown_fixture as probe

var g_saved_view: str = ""


function consume_line(line: str) -> ptr_uint:
    var total: ptr_uint = 0
    var i: ptr_uint = 0
    while i < line.len:
        total = total * 31 + ptr_uint<-line[i]
        i += 1
    return total


function consume_frame(score: int, lines: int, level: int, early: bool) -> ptr_uint:
    var total: ptr_uint = 0
    total += consume_line(f"Score  #{score}")
    total += consume_line(f"Lines  #{lines}")
    total += consume_line(f"Level  #{level}")
    if early:
        return total
    return total


function save_view(value: str) -> void:
    g_saved_view = value


function identity(value: str) -> str:
    return value


function allocate_and_return_len(line: str) -> ptr[ubyte]:
    let memory = scratch.must_alloc_bytes(64, 8)
    let bytes = unsafe: ptr[ubyte]<-memory
    unsafe:
        read(bytes + 0) = ubyte<-line.len
        read(bytes + 63) = ubyte<-0xa5
    return bytes


function reenter_with_callback(cb: proc() -> ptr_uint, line: str) -> ptr_uint:
    let nested = cb()
    return line.len + nested


function callback_formats() -> ptr_uint:
    return consume_line(f"callback #{77}")


function nested_format_checksum(n: int) -> ptr_uint:
    return consume_line(f"outer #{consume_line(f"inner #{n}")}")


function proc_capture_formats(n: int) -> ptr_uint:
    let callback = proc() -> ptr_uint:
        return consume_line(f"captured #{n}")
    return callback()


async function async_formats(n: int) -> ptr_uint:
    let _ = await aio.sleep(0)
    return consume_line(f"async #{n}")


function loop_with_control_flow(limit: int) -> ptr_uint:
    var total: ptr_uint = 0
    var i: int = 0
    while i < limit:
        if i % 5 == 0:
            i += 1
            continue
        total += consume_line(f"row #{i}:#{i * 3}")
        if i % 17 == 0:
            break
        i += 1
    return total


@[test]
function test_auto_format_checksum_content_and_statement_scope() -> void:
    probe.mt_scratch_probe_release_all()
    let baseline_public = probe.mt_scratch_probe_public_used()
    let baseline_compiler = probe.mt_scratch_probe_compiler_used()
    expect_eq(baseline_public, 0)
    expect_eq(baseline_compiler, 0)
    let expected = consume_line("Score  123")
    let actual = consume_line(f"Score  #{123}")
    expect_eq(actual, expected)
    let expected_pair = consume_line("Lines  7 Level  3")
    let actual_pair = consume_line(f"Lines  #{7} Level  #{3}")
    expect_eq(actual_pair, expected_pair)

    var checksum: ptr_uint = 0
    var i: int = 0
    var stable_reserved: ptr_uint = 0
    var stable_blocks: ptr_uint = 0
    while i < 2000:
        checksum += consume_frame(i * 10, i, i / 10, i % 7 == 0)
        if i == 0:
            stable_reserved = probe.mt_scratch_probe_compiler_reserved()
            stable_blocks = probe.mt_scratch_test_block_allocs()
        else:
            if probe.mt_scratch_probe_compiler_reserved() != stable_reserved:
                expect(false, "compiler temporary reserved capacity grew after warm-up")
            if probe.mt_scratch_test_block_allocs() != stable_blocks:
                expect(false, "compiler temporary heap block allocations grew after warm-up")
        i += 1
    checksum += loop_with_control_flow(60)
    checksum += nested_format_checksum(42)
    expect(checksum > 0, "checksum must be derived from formatted contents")
    expect_eq(probe.mt_scratch_probe_public_used(), 0)
    expect_eq(probe.mt_scratch_probe_public_reserved(), 0)
    expect_eq(probe.mt_scratch_probe_compiler_used(), 0)
    expect_eq(probe.mt_scratch_probe_compiler_reserved(), stable_reserved)


@[test]
function test_auto_format_retained_and_identity_views_stay_valid() -> void:
    probe.mt_scratch_probe_release_all()
    g_saved_view = ""
    save_view(f"saved #{123}")
    let expected_saved = consume_line("saved 123")
    let alias = identity(f"alias #{456}")
    let expected_alias = consume_line("alias 456")
    # Automatic formatting calls must not overwrite the public-scratch views.
    var j: int = 0
    while j < 100:
        let _ = nested_format_checksum(j)
        let _ = consume_line(f"later #{j}")
        j += 1
    expect_eq(consume_line(g_saved_view), expected_saved)
    expect_eq(g_saved_view, "saved 123")
    expect_eq(alias, "alias 456")
    expect_eq(consume_line(alias), expected_alias)
    expect(probe.mt_scratch_probe_public_used() > 0, "retained callee view stays in public scratch")
    scratch.release()


@[test]
function test_auto_format_outer_and_callee_scratch_survive() -> void:
    probe.mt_scratch_probe_release_all()
    let outer_mark = scratch.mark()
    defer: scratch.reset(outer_mark)
    let outer = scratch.must_alloc_bytes(64, 8)
    let outer_bytes = unsafe: ptr[ubyte]<-outer
    unsafe:
        read(outer_bytes + 0) = ubyte<-0x5a
        read(outer_bytes + 63) = ubyte<-0xa5
    let held = allocate_and_return_len(f"held #{7}")
    let _ = consume_line(f"after #{8}")
    let _ = nested_format_checksum(999)
    unsafe:
        expect_eq(read(outer_bytes + 0), ubyte<-0x5a)
        expect_eq(read(outer_bytes + 63), ubyte<-0xa5)
        expect_eq(read(held + 0), ubyte<-6)
        expect_eq(read(held + 63), ubyte<-0xa5)
    expect_eq(probe.mt_scratch_probe_compiler_used(), 0)


@[test]
function test_auto_format_reentrant_proc_and_async_boundaries() -> void:
    probe.mt_scratch_probe_release_all()
    let reentrant = reenter_with_callback(callback_formats, f"outer #{11}")
    let expected = ptr_uint<-8 + consume_line("callback 77")
    expect_eq(reentrant, expected)
    let captured = proc_capture_formats(9)
    expect_eq(captured, consume_line("captured 9"))
    expect_eq(probe.mt_scratch_probe_compiler_used(), 0)

    let async_value = aio.wait[ptr_uint](async_formats(42))
    expect_eq(async_value, consume_line("async 42"))
    # Async suspension keeps the conservative public-scratch path.
    expect(probe.mt_scratch_probe_public_used() > 0, "CPS async formatting stays on public scratch")
    scratch.release()
    expect_eq(probe.mt_scratch_probe_public_used(), 0)
