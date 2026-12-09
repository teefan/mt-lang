# Spec: docs/language-manual.md §6.4 Generics -- a generic wrapper instantiated
# at `void` returns a void-typed expression; `return <void expr>` in a void
# function is legal (std.async.wait[void] relies on it).
function forward[T](body: fn() -> T) -> T:
    return body()

function sink() -> void:
    pass

function main() -> int:
    forward[void](sink)
    return 0
