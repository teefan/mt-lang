# expect-error: affine LruCache values are move-only; use get/set/remove

import std.lru_cache as lru

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    var values = lru.LruCache[int, Inner].with_capacity(1)
    let copy = values.at(1)
