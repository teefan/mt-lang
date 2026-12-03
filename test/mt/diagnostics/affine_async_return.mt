# expect-error: affine values cannot cross async boundaries yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


async function bad() -> Inner:
    return Inner(value = 1)
