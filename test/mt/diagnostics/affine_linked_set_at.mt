# expect-error: affine LinkedSet values are move-only; use insert_owned/remove_ref/get_ref

import std.linked_set as lset

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = lset.LinkedSet[Inner].create()
    let copy = values.at(Inner(value = 1))
