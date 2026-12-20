import std.option as opt
import std.result as res


struct Resource:
    value: int
    releases: ptr[int]


extending Resource:
    editable function release() -> void:
        unsafe:
            let p = this.releases
            read(p) = read(p) + 1


function use_resource_result(r: Resource, ok: bool) -> res.Result[res.Result[int, str], str]:
    if ok:
        return res.Result[res.Result[int, str], str].success(
            value = res.Result[int, str].success(value = r.value + 10)
        )
    return res.Result[res.Result[int, str], str].failure(error = "boom")


function return_try_with_defer(releases: ptr[int], ok: bool) -> res.Result[int, str]:
    var r = Resource(value = 32, releases = releases)
    defer: r.release()
    return try use_resource_result(r, ok)


@[test]
function test_return_try_runs_defer_once_on_success() -> void:
    var releases = 0
    let result = return_try_with_defer(ref_of(releases), true)
    expect_eq(releases, 1)
    match result:
        res.Result.success as s:
            expect_eq(s.value, 42)
        res.Result.failure:
            expect(false, "expected success")


@[test]
function test_return_try_runs_defer_once_on_failure() -> void:
    var releases = 0
    let result = return_try_with_defer(ref_of(releases), false)
    expect_eq(releases, 1)
    match result:
        res.Result.success:
            expect(false, "expected failure")
        res.Result.failure as f:
            expect_eq(f.error, "boom")


function fail_if_negative(x: int) -> res.Result[int, str]:
    if x < 0:
        return res.Result[int, str].failure(error = "neg")
    return res.Result[int, str].success(value = x)


@[test]
function test_else_as_err_does_not_leak_scope() -> void:
    let err = 77
    let v = fail_if_negative(5) else as err:
        expect(false, "should succeed")
        return
    expect_eq(v, 5)
    expect_eq(err, 77)


function sibling_block_guard_shadow(cond: bool) -> int:
    let x = 10
    if cond:
        let x = opt.Option[str].some(value = "hi") else:
            return -1
        expect_eq(x, "hi")
    return x


@[test]
function test_sibling_block_shadowing_restores_locals() -> void:
    expect_eq(sibling_block_guard_shadow(true), 10)
    expect_eq(sibling_block_guard_shadow(false), 10)


function inc_and_str(counter: ptr[int], value: str) -> str:
    unsafe:
        read(counter) = read(counter) + 1
    return value


function inc_and_int(counter: ptr[int], value: int) -> int:
    unsafe:
        read(counter) = read(counter) + 1
    return value


@[test]
function test_match_scrutinee_evaluated_once() -> void:
    var c1 = 0
    var r1 = 0
    match inc_and_str(ref_of(c1), "c"):
        "a":
            r1 = 1
        "b":
            r1 = 2
        "c":
            r1 = 3
        _:
            r1 = 4
    expect_eq(c1, 1)
    expect_eq(r1, 3)

    var c2 = 0
    let r2 = match inc_and_int(ref_of(c2), 15):
        0..9: 1
        10..19: 2
        _: 3
    expect_eq(c2, 1)
    expect_eq(r2, 2)


function parse_pos(s: str) -> res.Result[int, str]:
    if s == "bad":
        return res.Result[int, str].failure(error = "bad")
    return res.Result[int, str].success(value = 9)


function match_expr_arm_try_isolated(o: opt.Option[str]) -> res.Result[int, str]:
    let y = match o:
        opt.Option.some as s: try parse_pos(s.value)
        opt.Option.none: 0
    return res.Result[int, str].success(value = y + 1)


@[test]
function test_match_expr_arm_hoist_isolated() -> void:
    let a = match_expr_arm_try_isolated(opt.Option[str].none)
    match a:
        res.Result.success as s:
            expect_eq(s.value, 1)
        res.Result.failure:
            expect(false, "expected success for none")
    let b = match_expr_arm_try_isolated(opt.Option[str].some(value = "ok"))
    match b:
        res.Result.success as s:
            expect_eq(s.value, 10)
        res.Result.failure:
            expect(false, "expected success for some")


@[test]
function test_proc_try_uses_proc_return_type() -> void:
    let f = proc(x: int) -> res.Result[int, str]:
        let y = try fail_if_negative(x)
        return res.Result[int, str].success(value = y + 1)
    match f(4):
        res.Result.success as s:
            expect_eq(s.value, 5)
        res.Result.failure:
            expect(false, "expected success")
    match f(-2):
        res.Result.success:
            expect(false, "expected failure")
        res.Result.failure as err:
            expect_eq(err.error, "neg")


variant Shape:
    circle(r: int)
    rect(w: int, h: int)


@[test]
function test_variant_is_with_field_guard_in_while() -> void:
    var s = Shape.circle(r = 3)
    var count = 0
    while s is Shape.circle(r = 5):  # lint: ignore(loop-single-iteration)
        count += 1
        break
    expect_eq(count, 0)


function nullable_return(flag: bool) -> int?:
    if flag:
        return 42
    return null


@[test]
function test_value_nullable_return_wrapping() -> void:
    let a = nullable_return(true) else:
        expect(false, "expected 42")
        return
    expect_eq(a, 42)
    expect(nullable_return(false) == null)


function try_nullable_assign() -> res.Result[int, str]:
    var x: int?= null
    x = try fail_if_negative(7)
    let v = x else:
        return res.Result[int, str].failure(error = "null")
    return res.Result[int, str].success(value = v)


@[test]
function test_value_nullable_try_assign_wrapping() -> void:
    match try_nullable_assign():
        res.Result.success as s:
            expect_eq(s.value, 7)
        res.Result.failure:
            expect(false, "expected 7")
