# Spec: docs/language-manual.md §6.4 Generics -- a generic body is checked with
# its concrete type arguments at each instantiation. `%` is integer-only, so
# `mod[float]` must be rejected by `check`, not by the C compiler.
function mod[T](a: T, b: T) -> T:
    return a % b

function main() -> int:
    let f = mod(7.0, 2.0)
    return 0
