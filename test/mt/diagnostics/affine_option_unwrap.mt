# expect-error: affine Option payloads are move-only; use take()

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad(opt: Option[Inner]) -> int:
    return opt.unwrap().value
