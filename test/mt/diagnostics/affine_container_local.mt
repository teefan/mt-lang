# expect-error: affine values cannot be stored in containers yet

import std.blackboard as blackboard

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let values = blackboard.Blackboard[Inner].create()
    values.release()
