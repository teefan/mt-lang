# expect-error: affine parameters cannot cross async boundaries yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


async function bad(value: Inner) -> void:
    pass
