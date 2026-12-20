import std.vec as vec


struct My_Named_Type:
    value: int

const CYCLE_LIMIT_A: int = 10
const CYCLE_LIMIT_B: int = CYCLE_LIMIT_A + 5


@[test]
function test_underscore_type_name_qualifies() -> void:
    let item = My_Named_Type(value = CYCLE_LIMIT_B)
    expect_eq(item.value, 15)


@[test]
function test_generic_receiver_valid_calls() -> void:
    var v = vec.Vec[int].create()
    defer: v.release()
    v.push(10)
    v.push(20)
    expect_eq(v.len(), 2)
    expect_eq(v.at(1).unwrap(), 20)


variant Pair:
    one(v: int)
    two(a: int, b: int)


@[test]
function test_match_destructure_exhaustive() -> void:
    let p = Pair.two(a = 3, b = 4)
    var total = 0
    match p:
        Pair.one(v):
            total = v
        Pair.two(a, b):
            total = a + b
    expect_eq(total, 7)


union Raw:
    bytes: array[ubyte, 4]
    word: uint


@[test]
function test_union_with_array_field() -> void:
    var r: Raw = zero[Raw]
    r.word = 0x01020304u
    expect(r.word == 0x01020304u)
