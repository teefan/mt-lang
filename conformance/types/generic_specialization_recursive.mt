# Spec: docs/language-manual.md §6.4 Generics -- a recursive instantiation is
# checked once; the re-check terminates instead of following its own worklist.
function rec[T](a: T, n: int) -> T:
    if n <= 0:
        return a
    return rec(a, n - 1)

function main() -> int:
    let _ = rec(1, 3)
    return 0
