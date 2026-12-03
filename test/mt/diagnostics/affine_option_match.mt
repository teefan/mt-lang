# expect-error: affine Option values cannot be matched; use take()

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad(opt: Option[Inner]) -> int:
    match opt:
        Option.some:
            return 1
        Option.none:
            return 0
