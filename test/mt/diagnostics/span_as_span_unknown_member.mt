# expect-error: unknown field span.bogus
struct S:
    a: int

function main() -> int:
    let arr: array[S, 2] = array[S, 2](S(a = 1), S(a = 2))
    let s = arr.as_span()
    return int<-s.bogus
