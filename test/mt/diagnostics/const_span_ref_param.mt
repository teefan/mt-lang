# expect-error: cannot borrow through a read-only const_span view
struct Pair:
    a: int

const PAIRS: array[Pair, 2] = (
    Pair(a = 1),
    Pair(a = 2),
)

function bump(value: ref[Pair]) -> void:
    read(value).a = 9


function main() -> int:
    var view = PAIRS.as_span()
    bump(view[0])
    return view[0].a
