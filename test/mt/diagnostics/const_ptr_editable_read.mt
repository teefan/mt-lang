# expect-error: cannot call editable method reset through a const_ptr read; cast to ptr[T] in unsafe code to take ownership
struct Cell:
    value: int

extending Cell:
    public editable function reset() -> void:
        this.value = 0

function main() -> int:
    var cell = Cell(value = 1)
    let view = const_ptr_of(cell)
    unsafe:
        read(view).reset()
    return cell.value
