# expect-error: cannot assign (u: int, v: int) to (x: int, y: int)
function main() -> int:
    var a = (x = 1, y = 2)
    a = (u = 3, v = 4)
    return a.x
