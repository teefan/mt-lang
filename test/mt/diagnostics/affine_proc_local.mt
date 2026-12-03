# expect-error: affine values cannot cross proc boundaries yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> void:
    let read = proc() -> int:
        let value = Inner(value = 1)
        return value.value
    read()
