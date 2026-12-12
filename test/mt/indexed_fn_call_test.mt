## A call through an indexed array element holding a raw function pointer.
##
## `fns[i](args)` used to lower to an empty statement, so the callee and its
## arguments vanished and the generated C did not compile.  It now lowers through
## the same callee-expression path as a `let f = fns[i]` local.


struct Tally:
    total: int


function add_one(state: ref[Tally]) -> void:
    state.total += 1


function add_ten(state: ref[Tally]) -> void:
    state.total += 10


function add_amount(state: ref[Tally], amount: int) -> void:
    state.total += amount


function first_value() -> int:
    return 7


@[test]
function test_indexed_fn_call_dispatches() -> void:
    var ops: array[fn(state: ref[Tally]) -> void, 4]
    ops[0] = add_one
    ops[1] = add_ten

    var state = Tally(total = 0)
    ops[0](ref_of(state))
    expect_eq(state.total, 1)
    ops[1](ref_of(state))
    expect_eq(state.total, 11)


@[test]
function test_indexed_fn_call_passes_arguments() -> void:
    var ops: array[fn(state: ref[Tally], amount: int) -> void, 2]
    ops[0] = add_amount

    var state = Tally(total = 5)
    ops[0](ref_of(state), 37)
    expect_eq(state.total, 42)


@[test]
function test_indexed_fn_call_returns_value() -> void:
    var getters: array[fn() -> int, 2]
    getters[0] = first_value
    expect_eq(getters[0](), 7)


@[test]
function test_indexed_fn_call_in_loop() -> void:
    var ops: array[fn(state: ref[Tally]) -> void, 2]
    ops[0] = add_one
    ops[1] = add_ten

    var state = Tally(total = 0)
    var i: ptr_uint = 0
    while i < 2:
        ops[i](ref_of(state))
        i += 1
    expect_eq(state.total, 11)


# An integer inside the brackets is a value type argument for a known generic
# callable, not an index.  The index rule must not swallow this form.
function bytes_for[N: int]() -> int:
    return N / 8


@[test]
function test_generic_value_param_is_not_an_index() -> void:
    expect_eq(bytes_for[32](), 4)
    expect_eq(bytes_for[64](), 8)
