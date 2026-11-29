# expect-error: use of moved value source; own values are move-only
import std.mem.heap as heap

function main() -> int:
    let source = heap.must_alloc[int](1)
    let moved = source
    let value = read(source)
    return value
