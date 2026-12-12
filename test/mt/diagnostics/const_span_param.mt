# expect-error: cannot borrow constant T mutably
struct Pair:
    a: int
    b: int
const T: array[Pair, 2] = array[Pair, 2](Pair(a = 1, b = 2), Pair(a = 3, b = 4))
function takes_span(s: span[Pair]) -> void:
    s[0].a = 0
function main() -> int:
    takes_span(T)
    return 0
