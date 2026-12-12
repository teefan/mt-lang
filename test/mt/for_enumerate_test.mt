# Enumerate form: `for index, value in array_or_span`; index is `ptr_uint`.
# Run via `mtc test test/mt/`.


struct Item:
    value: int


@[test]
function test_enumerate_array() -> void:
    let xs: array[int, 3] = (10, 20, 30)
    var total = 0
    for i, v in xs:
        expect(i < 3, "index is in range")
        total += int<-i * v
    expect_eq(total, 80)


@[test]
function test_enumerate_span() -> void:
    let xs: span[int] = (4, 5, 6)
    var total = 0
    for i, v in xs:
        total += int<-i + v
    expect_eq(total, 18)


@[test]
function test_enumerate_struct_elements() -> void:
    let items: array[Item, 3] = (Item(value = 1), Item(value = 2), Item(value = 3))
    var total = 0
    for i, item in items:
        total += item.value + int<-i
    expect_eq(total, 9)


@[test]
function test_enumerate_index_is_usable_as_an_index() -> void:
    let xs: array[int, 2] = (7, 8)
    var total = 0
    for i, _ in xs:
        total += xs[i]
    expect_eq(total, 15)
