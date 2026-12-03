# expect-error: affine values require an editable receiver method

@[affine]
struct Inner:
    value: int


extending Inner:
    function read() -> int:
        return this.value

    public editable function drop() -> void:
        this.value = 0
