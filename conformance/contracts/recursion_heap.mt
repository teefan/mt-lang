# Spec: docs/language-manual.md §3.4c Behavioral contracts

import std.mem.heap as heap

@[no_heap]
function recurse(n: int) -> int:
    if n <= 0:
        return 0
    let memory = heap.must_alloc[int](1)
    defer: heap.release(memory)
    return recurse(n - 1) + 1

function main() -> int:
    return recurse(4)
