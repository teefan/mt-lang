# expect-error: cannot assign const_span[Pair] to view: expected span[Pair]
## A `const` array's `as_span()` is read-only; storing it in a writable
## `span[T]` binding is rejected.
struct Pair:
    a: int
    b: int

const T: array[Pair, 2] = array[Pair, 2](Pair(a = 1, b = 2), Pair(a = 3, b = 4))


function main() -> int:
    var view: span[Pair] = T.as_span()
    return int<-view.len
