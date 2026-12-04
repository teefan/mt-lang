import std.map as map

# expect-error: affine Map values are move-only; use get/set/remove

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = map.Map[int, Inner].create()
    let copy = values.at(1)
