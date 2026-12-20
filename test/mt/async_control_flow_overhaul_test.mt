import std.async as aio
import std.result as res

var g_flag: int = 0


async function bump_and_true() -> bool:
    g_flag += 1
    let _ = await aio.sleep(0)
    return true


async function check_short_circuit_and(p: ptr[int]?) -> bool:
    return p != null and (await bump_and_true())


async function check_short_circuit_or(flag: bool) -> bool:
    return flag or (await bump_and_true())


@[test]
function test_async_short_circuit_and_or() -> void:
    g_flag = 0
    expect(not aio.wait[bool](check_short_circuit_and(null)))
    expect_eq(g_flag, 0)
    expect(aio.wait[bool](check_short_circuit_or(true)))
    expect_eq(g_flag, 0)
    var x = 1
    let xp = ptr_of(x)
    expect(aio.wait[bool](check_short_circuit_and(xp)))
    expect_eq(g_flag, 1)


async function async_cleanup(counter: ptr[int]) -> void:
    let _ = await aio.sleep(0)
    unsafe:
        read(counter) = read(counter) + 1


async function async_defer_two_returns(counter: ptr[int], early: bool) -> int:
    defer: await async_cleanup(counter)
    if early:
        return 10
    let _ = await aio.sleep(0)
    return 20


@[test]
function test_async_defer_await_multiple_exits() -> void:
    var count = 0
    let count_ptr = ptr_of(count)
    expect_eq(aio.wait[int](async_defer_two_returns(count_ptr, true)), 10)
    expect_eq(count, 1)
    expect_eq(aio.wait[int](async_defer_two_returns(count_ptr, false)), 20)
    expect_eq(count, 2)


async function sum_array_async(xs: array[int, 3]) -> int:
    var total = 0
    for x in xs:
        let _ = await aio.sleep(0)
        total += x
    return total


@[test]
function test_async_for_over_array() -> void:
    let arr: array[int, 3] = (10, 20, 30)
    expect_eq(aio.wait[int](sum_array_async(arr)), 60)


async function async_fallible(ok: bool) -> res.Result[int, str]:
    let _ = await aio.sleep(0)
    if ok:
        return res.Result[int, str].success(value = 5)
    return res.Result[int, str].failure(error = "oops")


async function async_let_else_err(ok: bool) -> res.Result[int, str]:
    let v = await async_fallible(ok) else as err:
        return res.Result[int, str].failure(error = err)
    return res.Result[int, str].success(value = v + 1)


@[test]
function test_async_let_else_as_err() -> void:
    match aio.wait[res.Result[int, str]](async_let_else_err(true)):
        res.Result.success as s:
            expect_eq(s.value, 6)
        res.Result.failure:
            expect(false, "expected success")
    match aio.wait[res.Result[int, str]](async_let_else_err(false)):
        res.Result.success:
            expect(false, "expected failure")
        res.Result.failure as f:
            expect_eq(f.error, "oops")
