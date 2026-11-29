# expect-error: use of moved value source; own values are move-only
import std.mem.heap as heap

function consume(value: own[int]) -> void:
    pass

function main() -> int:
    let source = heap.must_alloc[int](1)
    consume(source)
    let value = read(source)
    return value
