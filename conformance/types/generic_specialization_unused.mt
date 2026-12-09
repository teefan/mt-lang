# Spec: docs/language-manual.md §6.4 Generics -- a generic body that is never
# instantiated is only name-checked; an invalid operation for a hypothetical
# instantiation is not an error.
function never_instantiated[T](a: T) -> int:
    return a

function main() -> int:
    return 0
