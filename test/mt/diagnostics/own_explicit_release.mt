# expect-error: own value value is released automatically; use a ptr[T] borrow for manual ownership escape
import std.mem.heap as heap

function main() -> int:
    let value = heap.must_alloc[int](1)
    heap.release(value)
    return 0
