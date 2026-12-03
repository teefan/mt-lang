# expect-error: use of moved value source

@[affine]
struct AffineValue:
    value: int


extending AffineValue:
    public editable function drop() -> void:
        this.value = 0


function main() -> int:
    let source = AffineValue(value = 1)
    let destination = source
    let bad = source.value
    return destination.value + bad
