# expect-error: affine Option values cannot be unwrapped with else; use take()

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad(opt: Option[Inner]) -> int:
    let value = opt else:
        return 0
    return value.value
