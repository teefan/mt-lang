# Spec: docs/language-manual.md §7.1 Current standard collection modules

import std.map as map

function main() -> int:
    var values = map.Map[int, int].create()
    defer: values.release()
    values.set(1, 10)
    values.set(2, 20)
    let first = values.get(1) else:
        return 1
    if unsafe: read(first) != 10:
        return 2
    let removed = values.remove_entry(2) else:
        return 3
    if removed.value != 20:
        return 4
    if values.contains(2):
        return 5
    return 0
