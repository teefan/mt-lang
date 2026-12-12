# Named tuple types: labels are type identity; `.x` reads named fields.
# Run via `mtc test test/mt/`.


type Point = (x = int, y = int)


struct Segment:
    start: Point
    end: (x = int, y = int)


function origin() -> (x = int, y = int):
    return (x = 0, y = 0)


function first_value[T, U](t: (x = T, y = U)) -> T:
    return t.x


function swap[T, U](t: (x = T, y = U)) -> (x = U, y = T):
    return (x = t.y, y = t.x)


@[test]
function test_named_tuple_local_reads_by_label() -> void:
    let p: (x = int, y = int) = (x = 3, y = 4)
    expect_eq(p.x, 3)
    expect_eq(p.y, 4)


@[test]
function test_named_tuple_return_reads_by_label() -> void:
    let p = origin()
    expect_eq(p.x, 0)
    expect_eq(p.y, 0)


@[test]
function test_named_tuple_alias_in_array_and_struct() -> void:
    let points: array[Point, 2] = ((x = 1, y = 2), (x = 3, y = 4))
    let s = Segment(start = (x = 5, y = 6), end = (x = 7, y = 8))
    expect_eq(points[0].x, 1)
    expect_eq(points[1].y, 4)
    expect_eq(s.start.y, 6)
    expect_eq(s.end.x, 7)


@[test]
function test_named_tuple_generic_parameter() -> void:
    expect_eq(first_value((x = 7, y = "seven")), 7)


@[test]
function test_named_tuple_generic_return() -> void:
    let swapped = swap((x = 10, y = "ten"))
    expect_eq(swapped.x, "ten")
    expect_eq(swapped.y, 10)
