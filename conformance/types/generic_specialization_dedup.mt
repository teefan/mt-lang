# Spec: docs/language-manual.md §6.4 Generics -- one body position reached by
# two identical instantiations reports once.
function bad[T](a: T) -> int:
    return a

function main() -> int:
    let _ = bad("x")
    let _ = bad("x")
    return 0
