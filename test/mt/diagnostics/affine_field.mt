# expect-error: affine values cannot be stored in struct fields yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


struct Holder:
    inner: Inner
