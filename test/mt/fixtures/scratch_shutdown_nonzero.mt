# Standalone normal-shutdown fixture: nonzero main return, a user defer that
# formats text, manual release followed by reuse, and an atexit probe proving
# the generated wrapper released both thread-local arenas before process exit.

import std.mem.scratch as scratch
import test.mt.fixtures.scratch_teardown_fixture as probe


function consume_text(line: str) -> ptr_uint:
    return line.len


function main() -> int:
    probe.mt_scratch_register_teardown_probe()
    defer: consume_text(f"defer #{5}")
    let _ = scratch.must_alloc_bytes(2048, 16)
    let total = consume_text(f"return #{7}")
    if total == 0:
        return 9
    scratch.release()
    let _ = consume_text(f"reuse #{8}")
    return 7
