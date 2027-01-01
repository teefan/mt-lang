# Spec: docs/language-manual.md §3.4c Behavioral contracts

import std.sync as sync

@[no_heap]
function make_atomic() -> uint:
    var atomic = sync.create_atomic_uint(1)
    let value = atomic.load()
    atomic.release()
    return value

function main() -> int:
    return 0
