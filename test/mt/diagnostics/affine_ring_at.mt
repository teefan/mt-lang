# expect-error: affine RingBuffer values are move-only; use get/pop/take

import std.ring_buffer as ring

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = ring.RingBuffer[Inner].with_capacity(1)
    let copy = values.at(0)
