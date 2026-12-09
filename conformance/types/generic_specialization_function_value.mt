# Spec: docs/language-manual.md §3.7 Functions -- a specialized generic used as
# a value (`bad[str]`) is the same instantiation and is checked too.
struct Handler:
    run: fn(a: str) -> int

function bad[T](a: T) -> int:
    return a

function main() -> int:
    let h = Handler(run = bad[str])
    return 0
