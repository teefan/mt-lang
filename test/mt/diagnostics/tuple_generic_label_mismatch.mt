# expect-error: cannot assign (x: T, y: int) to q: expected (T, int)
function bad[T](p: (x = T, y = int)) -> int:
    let q: (T, int) = p
    return q._0

function main() -> int:
    return 0
