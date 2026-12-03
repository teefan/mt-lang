# expect-error: structs with affine fields must be @[affine]

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


struct Holder:
    inner: Inner
