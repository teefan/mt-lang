# expect-error: affine Set values are move-only; use insert_owned/remove_ref/get_ref

import std.set as set

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = set.Set[Inner].create()
    let copy = values.at(Inner(value = 1))
