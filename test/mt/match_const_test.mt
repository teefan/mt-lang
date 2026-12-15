## Named integer constants as match patterns must fold to C case labels
## (module constants are emitted as `static const` C variables, which are not
## C integer constant expressions).

import test.mt.fixtures.match_consts as consts

const LOCAL_A: ubyte = 1
const LOCAL_B: ubyte = 2
const LOCAL_NEG: int = -7


function local_label(kind: ubyte) -> int:
    match kind:
        LOCAL_A:
            return 11
        LOCAL_B:
            return 22
        _:
            return 0


function imported_label(kind: ubyte) -> int:
    match kind:
        consts.KIND_ZERO:
            return 1
        consts.KIND_TEN:
            return 2
        _:
            return 3


function expr_label(value: uint) -> int:
    return match value:
        consts.CODE_READY: 7
        _: 0


function signed_label(value: int) -> int:
    return match value:
        LOCAL_NEG: 5
        consts.LEVEL_HIGH: 6
        _: 0


@[test]
function test_match_named_ubyte_constants() -> void:
    expect_eq(local_label(LOCAL_A), 11)
    expect_eq(local_label(LOCAL_B), 22)
    expect_eq(local_label(9), 0)
    expect_eq(imported_label(consts.KIND_ZERO), 1)
    expect_eq(imported_label(consts.KIND_TEN), 2)
    expect_eq(imported_label(3), 3)


@[test]
function test_match_named_uint_and_int_constants() -> void:
    expect_eq(expr_label(consts.CODE_READY), 7)
    expect_eq(expr_label(1), 0)
    expect_eq(signed_label(LOCAL_NEG), 5)
    expect_eq(signed_label(consts.LEVEL_HIGH), 6)
    expect_eq(signed_label(0), 0)
