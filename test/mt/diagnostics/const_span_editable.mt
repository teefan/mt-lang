# expect-error: cannot call editable method bump through a read-only const_span view
struct Pair:
    a: int

const PAIRS: array[Pair, 2] = (
    Pair(a = 1),
    Pair(a = 2),
)

extending Pair:
    public editable function bump() -> void:
        this.a += 1


function main() -> int:
    var view = PAIRS.as_span()
    view[0].bump()
    return view[0].a
