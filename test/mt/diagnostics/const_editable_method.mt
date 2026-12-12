# expect-error: cannot call editable method bump on constant C
struct Pair:
    a: int
    b: int
extending Pair:
    public editable function bump() -> void:
        this.a += 1
const C: Pair = Pair(a = 1, b = 2)
function main() -> int:
    C.bump()
    return C.a
