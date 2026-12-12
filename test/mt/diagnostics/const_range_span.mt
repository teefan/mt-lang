# expect-error: cannot take a mutable span over constant T
struct Pair:
    a: int
    b: int
const T: array[Pair, 2] = array[Pair, 2](Pair(a = 1, b = 2), Pair(a = 3, b = 4))
function main() -> int:
    var view: span[Pair] = T[0..1]
    return int<-view.len
