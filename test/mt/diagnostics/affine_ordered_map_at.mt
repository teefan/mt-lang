# expect-error: affine OrderedMap values are move-only; use get/set/remove

import std.ordered_map as omap

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = omap.OrderedMap[int, Inner].create()
    let copy = values.at(1)
