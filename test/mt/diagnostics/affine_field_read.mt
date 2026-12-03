# expect-error: affine fields cannot be read as values yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


@[affine]
struct Holder:
    inner: Inner


extending Holder:
    public editable function drop() -> void:
        pass


function bad() -> int:
    let holder = Holder(inner = Inner(value = 1))
    let copy = holder.inner
    return copy.value
