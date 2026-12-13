# `const_span[T]`: the read-only many-element view over `const` and writable
# storage.


struct Pair:
    a: int
    b: int

const VALUES: array[int, 3] = (10, 20, 30)
const PAIRS: array[Pair, 2] = (
    Pair(a = 1, b = 10),
    Pair(a = 2, b = 20),
)


function sum(values: const_span[int]) -> int:
    var total = 0
    for value in values:
        total += value
    return total


function first_a(values: const_span[Pair]) -> int:
    return values[0].a


@[test]
function test_const_array_as_span_reads() -> void:
    let view = VALUES.as_span()
    expect_eq(view.len, 3)
    expect_eq(view[1], 20)
    expect_eq(view[0..2].len, 2)
    expect_eq(sum(VALUES), 60)
    expect_eq(sum(view), 60)


@[test]
function test_writable_storage_widens_to_const_span() -> void:
    var values: array[int, 3] = (1, 2, 3)
    var mutable_view = values.as_span()
    expect_eq(sum(values), 6)
    expect_eq(sum(mutable_view), 6)

    let explicit = const_span[int](data = const_ptr_of(values[0]), len = 3)
    expect_eq(sum(explicit), 6)


@[test]
function test_const_span_for_and_get() -> void:
    let view = VALUES.as_span()
    var total = 0
    for value in view:
        total += value
    expect_eq(total, 60)

    let item = get(view, 1) else:
        fatal(c"const_span get missed")
    unsafe:
        expect_eq(read(item), 20)


@[test]
function test_const_span_enumerate_for() -> void:
    let view = VALUES.as_span()
    var weighted = 0
    for index, value in view:
        weighted += int<-index * value
    expect_eq(weighted, 80)


@[test]
function test_const_struct_span_copies_elements() -> void:
    let view = PAIRS.as_span()
    var total = 0
    for pair in view:
        total += pair.a
    expect_eq(total, 3)
    expect_eq(first_a(view), 1)
    expect_eq(first_a(PAIRS), 1)


@[test]
function test_mutable_slice_stays_writable() -> void:
    var values: array[int, 3] = (1, 2, 3)
    var middle = values[0..2]
    middle[0] = 99
    expect_eq(values[0], 99)
    expect_eq(sum(values.as_span()), 104)
