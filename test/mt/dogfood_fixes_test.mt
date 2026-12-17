import std.async as aio
import std.crypto as crypto
import std.stdio as io
import std.vec as vec


const function square(x: int) -> int:
    return x * x

const S5: int = square(5)
static_assert (S5 == 25, "square(5) must be 25")


function int_of_bits[N: int]() -> type:
    if N == 16:
        return short
    return int

const NARROW: type = int_of_bits[16]
const NARROW_PTR: type = ptr[NARROW]


struct Particle:
    x: float
    y: float


struct Pos:
    x: int
    y: int


variant Entity:
    positioned(loc: Pos)
    empty


function entity_sum_stmt(e: Entity) -> int:
    match e:
        Entity.positioned(x, y):
            return x + y
        Entity.empty:
            return 0


function entity_sum_expr(e: Entity) -> int:
    return match e:
        Entity.positioned(x, y): x + y
        Entity.empty: 0


async function async_res(x: int) -> Result[int, str]:
    return Result[int, str].success(value = x)


async function async_opt(x: int) -> Option[int]:
    return Option[int].some(value = x)


@[test]
function test_vec_of_proc_values() -> void:
    let delta = 5
    let add_delta: proc(v: int) -> int = proc(x: int) -> int: x + delta
    var procs = vec.Vec[proc(v: int) -> int].create()
    defer: procs.release()
    procs.push(add_delta)
    let f = procs.at(0) else:
        expect(false, "missing proc")
        return
    expect_eq(f(3), 8)


@[test]
function test_async_wait_result_and_option() -> void:
    let direct = aio.wait(async_res(41))
    match direct:
        Result.success as ok:
            expect_eq(ok.value, 41)
        Result.failure:
            expect(false, "direct wait failed")

    let explicit = aio.wait[Result[int, str]](async_res(41))
    match explicit:
        Result.success as ok:
            expect_eq(ok.value, 41)
        Result.failure:
            expect(false, "explicit wait failed")

    let f: proc() -> Task[Result[int, str]] = proc() -> Task[Result[int, str]]: async_res(41)
    let wrapped = aio.wait(f)
    match wrapped:
        Result.success as ok:
            expect_eq(ok.value, 41)
        Result.failure:
            expect(false, "proc wait failed")

    let g: proc() -> Task[Option[int]] = proc() -> Task[Option[int]]: async_opt(41)
    let opt = aio.wait(g)
    match opt:
        Option.some as some:
            expect_eq(some.value, 41)
        Option.none:
            expect(false, "option wait failed")


@[test]
function test_inline_for_field_type_static_assert_and_expect() -> void:
    inline for field in fields_of (Particle):
        static_assert (field.type == float, "Particle fields must be float")
        expect(field.type == float)


@[test]
function test_transparent_single_field_match() -> void:
    let e = Entity.positioned(loc = Pos(x = 3, y = 4))
    expect_eq(entity_sum_stmt(e), 7)
    expect_eq(entity_sum_expr(e), 7)


@[test]
function test_const_type_annotation_and_sizeof() -> void:
    let x: NARROW = 100
    expect_eq(x, 100)
    expect_eq(int<-size_of (NARROW), 2)
    let _p: NARROW_PTR = ptr_of(x)
    expect((int<-size_of (NARROW_PTR)) > 0)


@[test]
function test_crypto_sha256_and_random_bytes() -> void:
    let abc: array[ubyte, 3] = ('a', 'b', 'c')
    var hex = crypto.sha256_to_str(abc.as_span())
    defer: hex.release()
    expect_eq(hex.as_str(), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    match crypto.random_bytes(16):
        Result.success as ok:
            var data = ok.value
            defer: data.release()
            expect_eq(int<-data.len, 16)
        Result.failure:
            expect(false, "random_bytes failed")


@[test]
function test_safe_print_helpers_accept_percent_text() -> void:
    let text = "progress: 100% %x %x"
    io.print(f"#{text}\n")
    io.print_err_line(f"err=#{text}")
    expect_eq(1 + 1, 2)


@[test]
function test_parenthesized_adjacent_string_literals() -> void:
    let s = (
        "hello "
        "world"
    )
    expect_eq(s, "hello world")


function add_five(value: int) -> int:
    return value + 5


function pick_adder() -> fn(value: int) -> int:
    return add_five


function nested_try_value(flag: bool) -> Result[int, str]:
    if flag:
        return Result[int, str].success(value = 3)
    return Result[int, str].failure(error = "no")


function nested_try_condition(flag: bool) -> Result[bool, str]:
    if (try nested_try_value(flag)) != 0:
        return Result[bool, str].success(value = true)
    return Result[bool, str].success(value = false)


function nested_try_lazy(flag: bool) -> Result[int, str]:
    let chosen = if flag: (try nested_try_value(false)) else: (try nested_try_value(true))
    return Result[int, str].success(value = chosen)


@[test]
function test_function_returning_function_pointer() -> void:
    let adder = pick_adder()
    expect_eq(adder(37), 42)


@[test]
function test_nested_try_in_expression_and_lazy_branch() -> void:
    match nested_try_condition(true):
        Result.success as payload:
            expect(payload.value)
        Result.failure:
            expect(false, "nested try condition failed on success")
    match nested_try_condition(false):
        Result.success:
            expect(false, "nested try condition unexpectedly succeeded")
        Result.failure as payload:
            expect_eq(payload.error, "no")

    match nested_try_lazy(false):
        Result.success as payload:
            expect_eq(payload.value, 3)
        Result.failure:
            expect(false, "nested try lazy branch failed on taken success")
    match nested_try_lazy(true):
        Result.success:
            expect(false, "nested try lazy branch unexpectedly succeeded")
        Result.failure as payload:
            expect_eq(payload.error, "no")


function reinterpret_dummy_cb(p: ptr[void]) -> void:
    let _ = p


@[test]
function test_reinterpret_with_function_pointers() -> void:
    let f = unsafe: reinterpret[fn(p: ptr[void]) -> void](ptr_int<-(-1))
    let _ = f
    let cb: fn(p: ptr[void]) -> void = reinterpret_dummy_cb
    let bits = unsafe: reinterpret[ptr_int](cb)
    expect(bits != 0)
