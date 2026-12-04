# expect-error: affine Counter keys are move-only; use add_owned/remove_ref

import std.counter as counter

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


    public static function hash(value: const_ptr[Inner]) -> uint:
        unsafe:
            return uint<-read(ptr[Inner]<-value).value


    public static function equal(left: const_ptr[Inner], right: const_ptr[Inner]) -> bool:
        unsafe:
            return read(ptr[Inner]<-left).value == read(ptr[Inner]<-right).value


function bad() -> void:
    var values = counter.Counter[Inner].create()
    values.increment(Inner(value = 1))
