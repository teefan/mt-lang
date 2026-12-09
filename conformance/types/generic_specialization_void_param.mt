# Spec: docs/language-manual.md §6.4 Generics -- `void` is a return type, not a
# value type. A type parameter substituted to `void` in a parameter position is
# rejected at `check`, where C would reject `void value` in the signature.
function wrap[T](value: T) -> T:
    return value

function sink() -> void:
    pass

function main() -> int:
    wrap[void](sink())
    return 0
