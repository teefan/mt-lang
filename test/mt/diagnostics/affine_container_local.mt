# expect-error: affine values cannot be stored in containers yet

import std.set as set

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let values = set.Set[Inner].create()
    values.release()
