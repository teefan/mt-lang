# Scratch lifetime/ownership contract tests (run by `mtc test`).
#
# Expected traps run in an isolated child process (the test runner re-executed
# through /proc/self/exe with MT_SCRATCH_CHILD set) so the abort cannot hide
# sibling tests and the test can assert the exact diagnostic text.

import std.env as env
import std.mem.scratch as scratch
import std.process as process
import std.thread as thread

var g_worker_mark: scratch.Mark


function worker_save_mark() -> void:
    let frame = scratch.mark()
    let memory = scratch.must_alloc_bytes(16, 8)
    unsafe:
        read(ptr[ubyte]<-memory) = ubyte<-0x5c
    g_worker_mark = frame


function run_trap_scenario(mode: str) -> void:
    if mode == "stale_release":
        let old_mark = scratch.mark()
        let _first = scratch.must_alloc_bytes(16, 8)
        scratch.release()
        let second = scratch.must_alloc_bytes(64, 8)
        let bytes = unsafe: ptr[ubyte]<-second
        unsafe:
            var i: ptr_uint = 0
            while i < 64:
                read(bytes + i) = ubyte<-0xab
                i += 1
        scratch.reset(old_mark)
    else if mode == "stale_empty":
        scratch.release()
        let old_mark = scratch.mark()
        scratch.release()
        let _live = scratch.must_alloc_bytes(64, 8)
        scratch.reset(old_mark)
    else if mode == "forward_rewind":
        let outer = scratch.mark()
        let _first = scratch.must_alloc_bytes(16, 8)
        let inner = scratch.mark()
        let _second = scratch.must_alloc_bytes(16, 8)
        scratch.reset(outer)
        scratch.reset(inner)
    else if mode == "cross_thread":
        g_worker_mark = scratch.mark()
        var worker = thread.spawn(worker_save_mark).unwrap()
        let joined = worker.join()
        match joined:
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
                fatal(c"scratch lifetime worker join failed")
        let _local = scratch.must_alloc_bytes(16, 8)
        scratch.reset(g_worker_mark)
    else:
        fatal(c"unknown scratch trap scenario")


function expect_child_trap(scenario: str, expected_message: str) -> void:
    let argv = array[str, 2]("/proc/self/exe", "test_scratch_invalid_marks_trap")
    let environment = array[process.EnvironmentEntry, 1](
        process.EnvironmentEntry(name = "MT_SCRATCH_CHILD", value = scenario),
    )
    match process.capture_with_env(argv.as_span(), Option[str].none, environment.as_span()):
        Result.success as payload:
            var captured = payload.value
            defer: captured.release()
            expect(not captured.success(), "scratch trap child must exit abnormally")
            match captured.stderr_text():
                Option.some as stderr_view:
                    expect(
                        stderr_view.value.find_substring(expected_message).is_some(),
                        "scratch trap child must report the intended diagnostic",
                    )
                Option.none:
                    expect(false, "scratch trap child produced no stderr")
        Result.failure as failure:
            var error = failure.error
            defer: error.release()
            expect(false, "could not spawn scratch trap child")


@[test]
function test_scratch_invalid_marks_trap() -> void:
    match env.get("MT_SCRATCH_CHILD"):
        Option.some as mode:
            run_trap_scenario(mode.value)
            fatal(c"expected scratch trap did not fire")
        Option.none:
            expect_child_trap("stale_release", "scratch reset mark is stale")
            expect_child_trap("stale_empty", "scratch reset mark is stale")
            expect_child_trap("forward_rewind", "scratch reset mark would advance the cursor")
            expect_child_trap("cross_thread", "scratch reset mark is stale")


@[test]
function test_scratch_empty_mark_and_repeated_release() -> void:
    scratch.release()
    scratch.release()
    expect_eq(scratch.used_bytes(), 0)
    expect_eq(scratch.reserved_bytes(), 0)
    let empty_mark = scratch.mark()
    let live = scratch.must_alloc_bytes(48, 8)
    unsafe:
        read(ptr[ubyte]<-live) = ubyte<-0x44
    scratch.reset(empty_mark)
    expect_eq(scratch.used_bytes(), 0)
    expect(scratch.reserved_bytes() >= 65536, "reset keeps blocks for reuse")
    let again = scratch.must_alloc_bytes(48, 8)
    expect(
        unsafe: reinterpret[ptr_uint](again) == unsafe: reinterpret[ptr_uint](live),
        "empty mark within its lifetime must rewind the arena",
    )
    scratch.release()
    let fresh_empty = scratch.mark()
    scratch.reset(fresh_empty)
    scratch.release()
    expect_eq(scratch.reserved_bytes(), 0)
