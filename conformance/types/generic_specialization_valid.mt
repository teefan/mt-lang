# Spec: docs/language-manual.md §6.4 Generics -- valid instantiations of the
# same bodies, including a mixed value/type parameter list, stay clean.
function id[T](a: T) -> T:
    return a

function first[T, N: int](a: T) -> T:
    return a

function main() -> int:
    let a = id(3)
    let b = id("x")
    let c = first[int, 4](1)
    if a != 3:
        return 1
    if b.len != 1:
        return 2
    if c != 1:
        return 3
    return 0
