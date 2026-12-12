# expect-error: cannot assign (x: int, y: int) to p: expected (int, int)
function main() -> int:
    let p: (int, int) = (x = 1, y = 2)
    return p._0
