## `aio.wait`/`aio.run` with a direct `Task[void]` expression must compile and
## run; generic `T = void` used to emit a `void __mt_return_value_N` local.

import std.async as aio

var wait_void_count: int = 0


async function touch_counter() -> void:
    let _ = await aio.sleep(1z)
    wait_void_count += 1


@[test]
function test_wait_direct_void_task() -> void:
    wait_void_count = 0
    aio.wait(touch_counter())
    expect_eq(wait_void_count, 1)


@[test]
function test_wait_explicit_void_task() -> void:
    wait_void_count = 0
    aio.wait[void](touch_counter())
    expect_eq(wait_void_count, 1)


@[test]
function test_run_direct_void_task() -> void:
    wait_void_count = 0
    aio.run(touch_counter())
    expect_eq(wait_void_count, 1)
