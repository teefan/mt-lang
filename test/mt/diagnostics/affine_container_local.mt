# expect-error: affine values cannot be stored in containers yet

import std.multiset as multiset

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let values = multiset.MultiSet[Inner].create()
    values.release()
