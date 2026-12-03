# expect-error: affine values cannot be stored in containers yet

import std.map as map

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let values = map.Map[int, Inner].create()
    values.release()
