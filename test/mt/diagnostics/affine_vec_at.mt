# expect-error: affine Vec values are move-only; use get/pop/remove/take

import std.vec as vec

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = vec.Vec[Inner].create()
    let copy = values.at(0)
