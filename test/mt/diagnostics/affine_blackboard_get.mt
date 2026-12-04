# expect-error: affine Blackboard values are move-only; use set_owned/take/get_ref

import std.blackboard as blackboard

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var board = blackboard.Blackboard[Inner].create()
    let copy = board.get("x")
