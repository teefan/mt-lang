# expect-error: affine values cannot be stored in containers yet

import std.spatial as spatial

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let grid = spatial.SpatialGrid[Inner].create(1.0, 1.0, 1.0)
