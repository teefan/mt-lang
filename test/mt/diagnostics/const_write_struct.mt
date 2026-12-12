# expect-error: cannot assign through constant P
struct Pair:
    a: int
    b: int
const P: Pair = Pair(a = 1, b = 2)
function main() -> int:
    P.a = 5
    return P.a
