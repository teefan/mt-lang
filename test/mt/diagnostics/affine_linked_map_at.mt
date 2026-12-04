# expect-error: affine LinkedMap values are move-only; use get/set/remove

import std.linked_map as lmap

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = lmap.LinkedMap[int, Inner].create()
    let copy = values.at(1)
