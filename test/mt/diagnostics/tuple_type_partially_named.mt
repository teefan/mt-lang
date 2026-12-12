# expect-error: tuple type must name every field or none
function main() -> int:
    let p: (x = int, int) = (1, 2)
    return p.x
