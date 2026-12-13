# expect-error: cannot assign const_span[Pair] to view: expected span[Pair]
## A range slice of a `const` array is read-only, so it cannot initialize a
## writable `span[T]` binding.
struct Pair:
    a: int
    b: int
const T: array[Pair, 2] = array[Pair, 2](Pair(a = 1, b = 2), Pair(a = 3, b = 4))
function main() -> int:
    var view: span[Pair] = T[0..1]
    return int<-view.len
