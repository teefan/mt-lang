# Spec: docs/language-manual.md §3.4 Struct, union, enum, flags, opaque
struct A:
    xs: array[int, 4]

struct B:
    ys: array[int, 4]

function copy(a: A) -> B:
    return B(ys = a.xs)

function main() -> int:
    var a = A(xs = zero[array[int, 4]])
    a.xs[0] = 7
    let b = copy(a)
    a.xs[0] = 9
    let c = B(ys = a.xs)
    a.xs[0] = 11
    if b.ys[0] != 7:
        return 1
    if c.ys[0] != 9:
        return 2
    return 0
