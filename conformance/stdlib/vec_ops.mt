# Spec: docs/language-manual.md §7.1 Current standard collection modules

import std.vec as vec

function main() -> int:
    var values = vec.Vec[int].create()
    defer: values.release()
    values.push(1)
    values.push(2)
    values.push(3)
    if values.len() != 3:
        return 1
    let second = values.get(1) else:
        return 2
    if unsafe: read(second) != 2:
        return 3
    let popped = values.pop() else:
        return 4
    if popped != 3:
        return 5
    return 0
