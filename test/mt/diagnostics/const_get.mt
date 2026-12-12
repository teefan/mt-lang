# expect-error: cannot borrow constant T mutably
struct Pair:
    a: int
    b: int
const T: array[Pair, 2] = array[Pair, 2](Pair(a = 1, b = 2), Pair(a = 3, b = 4))
function main() -> int:
    let first = get(T, 0) else:
        return 1
    return first.a
