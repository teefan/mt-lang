# expect-error: cannot assign to constant N
const N: int = 5
function main() -> int:
    N = 6
    return N
