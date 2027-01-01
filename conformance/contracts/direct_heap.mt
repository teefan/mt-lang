# Spec: docs/language-manual.md §3.4c Behavioral contracts

import std.mem.heap as heap

@[no_heap]
function allocate(x: int) -> int:
    let memory = heap.must_alloc[int](1)
    defer: heap.release(memory)
    read(memory) = x
    return read(memory)

function main() -> int:
    return allocate(7)
