# Const storage stays readable: runtime indexing, `for`, shadowing, and copies.


struct Pair:
    a: int
    b: int

const PAIRS: array[Pair, 3] = (
    Pair(a = 1, b = 10),
    Pair(a = 2, b = 20),
    Pair(a = 3, b = 30),
)
const N: int = 7


@[test]
function test_const_array_reads_at_runtime_index() -> void:
    var i = 1
    expect_eq(PAIRS[i].b, 20)


@[test]
function test_const_array_for_loop_copies_elements() -> void:
    var total = 0
    for p in PAIRS:
        total += p.a
    expect_eq(total, 6)


@[test]
function test_const_scalar_reads_and_shadowing() -> void:
    expect_eq(N, 7)
    var N = 9
    N = 12
    expect_eq(N, 12)
    expect_eq(PAIRS[0].a, 1)


@[test]
function test_mutable_copy_of_const_array() -> void:
    var copy: array[Pair, 3] = PAIRS
    copy[1].a = 99
    expect_eq(copy[1].a, 99)
    expect_eq(PAIRS[1].a, 2)


struct Cell:
    value: int


extending Cell:
    public editable function reset() -> void:
        this.value = 0


@[test]
function test_const_ptr_read_requires_explicit_ownership_cast() -> void:
    var cell = Cell(value = 1)
    let view = const_ptr_of(cell)
    unsafe:
        read(ptr[Cell]<-view).reset()
    expect_eq(cell.value, 0)
