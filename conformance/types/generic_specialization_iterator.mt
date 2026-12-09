# Spec: docs/language-manual.md §6.4 Generics -- the for-loop iterator protocol
# instantiates `iter`/`next`/`current` in lowering, so their bodies are checked
# with the loop's concrete element type as well.
struct List[T]:
    value: T

struct ListIter[T]:
    value: T
    first: bool

extending List[T]:
    function iter() -> ListIter[T]:
        return ListIter[T](value = this.value, first = true)

extending ListIter[T]:
    editable function next() -> bool:
        if this.first:
            this.first = false
            return true
        return false

    function current() -> int:
        return this.value

function main() -> int:
    let xs = List[str](value = "x")
    for x in xs:
        let n = x
    return 0
