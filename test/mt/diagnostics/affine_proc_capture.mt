# expect-error: affine values cannot be captured by procs yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let value = Inner(value = 1)
    let read = proc() -> int:
        return value.value
    read()
