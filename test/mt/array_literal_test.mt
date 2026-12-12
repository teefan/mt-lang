# Parenthesized array/span literals at call, return, assignment and declaration
# boundaries.  Run via `mtc test test/mt/`.


struct Bag:
    values: array[int, 3]


struct SpanUser:
    base: int


extending SpanUser:
    public function total(values: span[int]) -> int:
        var total = 0
        for value in values:
            total += value
        return total


function free_span_total(values: span[int]) -> int:
    var total = 0
    for value in values:
        total += value
    return total


function generic_array_total[T, N](values: array[T, N]) -> int:
    var total = 0
    for value in values:
        total += int<-value
    return total


function generic_span_len[T](values: span[T]) -> int:
    return int<-values.len


function sum(values: array[int, 3]) -> int:
    return values[0] + values[1] + values[2]


function make_values() -> array[int, 3]:
    return (1, 2, 3)


function span_total(values: span[int]) -> int:
    var total = 0
    for value in values:
        total += value
    return total


function make_bag() -> Bag:
    return Bag(values = (7, 8, 9))


@[test]
function test_array_literal_call_and_return() -> void:
    expect_eq(sum((10, 20, 30)), 60)
    expect_eq(make_values()[1], 2)


@[test]
function test_array_literal_assignment() -> void:
    var values: array[int, 3] = array[int, 3](0, 0, 0)
    values = (4, 5, 6)
    expect_eq(values[0] + values[1] + values[2], 15)


@[test]
function test_span_literal_declaration_assignment_and_call() -> void:
    let values: span[int] = (1, 2, 3)
    var moved: span[int] = (4, 5, 6)
    moved = (7, 8, 9)
    expect_eq(span_total((10, 11, 12)), 33)
    expect_eq(values[2], 3)
    expect_eq(moved[0], 7)
    expect_eq(make_bag().values[1], 8)


@[test]
function test_span_literal_method_and_function_value() -> void:
    let user = SpanUser(base = 0)
    let callback: fn(values: span[int]) -> int = free_span_total
    expect_eq(user.total((1, 2, 3)), 6)
    expect_eq(callback((4, 5)), 9)


@[test]
function test_generic_collection_literal_inference() -> void:
    expect_eq(generic_array_total((1, 2, 3)), 6)
    expect_eq(generic_array_total[int, 3]((4, 5, 6)), 15)
    expect_eq(generic_span_len((7, 8)), 2)
