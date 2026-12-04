# expect-error: affine OrderedSet values are move-only; use insert_owned/remove_ref/get_ref

import std.ordered_set as oset

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


    public static function order(left: const_ptr[Inner], right: const_ptr[Inner]) -> int:
        unsafe:
            let l = read(ptr[Inner]<-left).value
            let r = read(ptr[Inner]<-right).value
            if l < r: return -1
            if l > r: return 1
            return 0


function bad() -> void:
    var values = oset.OrderedSet[Inner].create()
    let copy = values.at(Inner(value = 1))
