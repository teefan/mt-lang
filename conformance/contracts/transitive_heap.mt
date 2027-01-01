# Spec: docs/language-manual.md §3.4c Behavioral contracts

import std.mem.heap as heap

function allocate() -> int:
    let memory = heap.must_alloc[int](1)
    defer: heap.release(memory)
    return read(memory)

@[no_heap]
function transitive() -> int:
    return allocate()

function main() -> int:
    return transitive()
