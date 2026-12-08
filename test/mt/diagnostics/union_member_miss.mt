# expect-error: unknown field U.nope
union U:
    x: int
    y: float

function main() -> int:
    var u: U
    u.x = 1
    let _ = u.nope
    return 0
