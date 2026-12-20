# Normal-shutdown teardown tests for thread-owned scratch.
#
# The probe is registered with C atexit so it runs after the generated main
# wrapper's teardown but before process exit; a reachable TLS pointer would
# still show nonzero reserved bytes even when a leak checker calls the process
# clean. Expected traps/teardown run in isolated child processes.

import std.env as env
import std.mem.scratch as scratch
import std.process as process
import test.mt.fixtures.scratch_teardown_fixture as teardown_fixture


function consume_text(line: str) -> ptr_uint:
    return line.len


function child_body_format() -> ptr_uint:
    return consume_text(f"frame #{42}")


function child_defer_scenario() -> void:
    teardown_fixture.mt_scratch_register_teardown_probe()
    defer: consume_text(f"defer #{99}")
    let total = child_body_format()
    let _ = scratch.must_alloc_bytes(2048, 16)
    expect(total > 0, "body formatting produced text")


function child_manual_release_scenario() -> void:
    teardown_fixture.mt_scratch_register_teardown_probe()
    scratch.release()
    let first = scratch.must_alloc_bytes(128, 8)
    unsafe:
        read(ptr[ubyte]<-first) = ubyte<-0x5a
    scratch.release()
    let _ = consume_text(f"after release #{7}")
    scratch.release()
    scratch.release()


function child_run_teardown_scenario(mode: str) -> void:
    if mode == "defer_format":
        child_defer_scenario()
    else if mode == "manual_release_reuse":
        child_manual_release_scenario()
    else:
        fatal(c"unknown scratch teardown scenario")

var g_parallel_block_a: ptr_uint = 0
var g_parallel_block_b: ptr_uint = 0
var g_detach_result: ptr_uint = 0


function worker_format_checksum(n: int) -> ptr_uint:
    let _ = scratch.must_alloc_bytes(1024, 16)
    return consume_text(f"worker #{n}")


function parallel_block_worker_a() -> void:
    let _ = scratch.must_alloc_bytes(1024, 16)
    g_parallel_block_a = consume_text(f"block a #{17}")


function parallel_block_worker_b() -> void:
    let _ = scratch.must_alloc_bytes(1024, 16)
    g_parallel_block_b = consume_text(f"block b #{23}")


function detached_scratch_worker() -> void:
    let _ = scratch.must_alloc_bytes(2048, 16)
    g_detach_result = consume_text(f"detached #{31}")


@[test]
function test_parallel_workers_release_thread_scratch() -> void:
    scratch.release()
    var results = array[ptr_uint, 4](0, 0, 0, 0)
    var round = 0
    while round < 24:
        let round_mark = scratch.mark()
        parallel for i in 0..4:
            results[i] = worker_format_checksum(round * 10 + i)
        scratch.reset(round_mark)
        expect_eq(scratch.used_bytes(), 0)
        var i = 0
        while i < 4:
            expect_eq(results[i], consume_text(f"worker #{round * 10 + i}"))
            i += 1
        round += 1

    var block_round = 0
    while block_round < 8:
        parallel:
            parallel_block_worker_a()
            parallel_block_worker_b()
        expect_eq(g_parallel_block_a, consume_text("block a 17"))
        expect_eq(g_parallel_block_b, consume_text("block b 23"))
        scratch.release()
        block_round += 1

    var detach_round = 0
    while detach_round < 8:
        let handle = detach detached_scratch_worker()
        gather handle
        expect_eq(g_detach_result, consume_text("detached 31"))
        scratch.release()
        detach_round += 1

    scratch.release()
    expect_eq(scratch.used_bytes(), 0)
    expect_eq(scratch.reserved_bytes(), 0)


@[test]
function test_scratch_teardown_observable_at_exit() -> void:
    match env.get("MT_SCRATCH_SHUTDOWN_CHILD"):
        Option.some as mode:
            child_run_teardown_scenario(mode.value)
        Option.none:
            let scenarios = array[str, 2]("defer_format", "manual_release_reuse")
            var i: ptr_uint = 0
            while i < 2:
                let argv = array[str, 2]("/proc/self/exe", "test_scratch_teardown_observable_at_exit")
                let environment = array[process.EnvironmentEntry, 1](
                    process.EnvironmentEntry(
                        name = "MT_SCRATCH_SHUTDOWN_CHILD",
                        value = scenarios[i],
                    ),
                )
                match process.capture_with_env(argv.as_span(), Option[str].none, environment.as_span()):
                    Result.success as payload:
                        var captured = payload.value
                        defer: captured.release()
                        expect(captured.success(), "scratch teardown child must exit normally")
                        match captured.stdout_text():
                            Option.some as stdout_view:
                                expect(
                                    stdout_view.value.contains_substring("SCRATCH_TEARDOWN used=0 reserved=0"),
                                    "scratch teardown must release thread blocks before process exit",
                                )
                            Option.none:
                                expect(false, "scratch teardown child produced no stdout")
                    Result.failure as failure:
                        var error = failure.error
                        defer: error.release()
                        expect(false, "could not spawn scratch teardown child")
                i += 1
