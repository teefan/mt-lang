## A ref[array] is a single-object alias; reads and writes index the pointee
## through the explicit `read(ref)` spelling.

function fill(values: ref[array[int, 4]]) -> void:
    read(values)[0] = 7
    read(values)[1] = 9


function first(values: ref[array[int, 4]]) -> int:
    return read(values)[0]


function span_length(values: ref[array[int, 4]]) -> ptr_uint:
    return values.as_span().len


@[test]
function test_read_ref_array_index() -> void:
    var values: array[int, 4]
    values[2] = 5
    fill(ref_of(values))
    expect_eq(first(ref_of(values)), 7)
    expect_eq(values[1], 9)
    expect_eq(values[2], 5)
    expect_eq(int<-span_length(ref_of(values)), 4)
