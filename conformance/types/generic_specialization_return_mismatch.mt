# Spec: docs/language-manual.md §6.4 Generics -- the declared return type is
# checked against the instantiated body's value type.
function bad[T](a: T) -> int:
    return a

function main() -> int:
    let _ = bad("x")
    return 0
