# expect-error: affine values cannot be stored in containers yet

import std.vec as vec

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let values = vec.Vec[Inner].create()
    values.release()
