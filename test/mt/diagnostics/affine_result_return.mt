# expect-error: affine values cannot be stored in containers yet

@[affine]
struct Inner:
    value: int


extending Inner:
    public editable function drop() -> void:
        this.value = 0


function bad() -> Result[Inner, int]:
    return Result[Inner, int].success(value = Inner(value = 1))
