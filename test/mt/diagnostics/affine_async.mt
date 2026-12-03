# expect-error: affine values cannot cross async boundaries yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


async function bad() -> void:
    let value = Inner(value = 1)
    value.value = 2
