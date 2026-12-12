# expect-error: cannot assign through constant T
struct Pair:
    a: int
    b: int
const T: array[Pair, 2] = array[Pair, 2](Pair(a = 1, b = 2), Pair(a = 3, b = 4))
function main() -> int:
    T[0].a = 5
    return T[0].b
