# Spec: docs/language-manual.md §6.4 Generics -- an explicit specialization is
# checked against its body exactly like an inferred one.
function bad[T](a: T) -> int:
    return a

function main() -> int:
    let _ = bad[str]("x")
    return 0
