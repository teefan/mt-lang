# expect-error: affine Deque values are move-only; use get/pop/remove/take

import std.deque as deque

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = deque.Deque[Inner].create()
    let copy = values.at(0)
