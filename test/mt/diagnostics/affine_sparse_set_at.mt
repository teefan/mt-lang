# expect-error: affine SparseSet values are move-only; use insert_owned/remove/get

import std.sparse_set as sparse_set

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = sparse_set.SparseSet[Inner].create()
    let copy = values.at(1)
