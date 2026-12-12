# expect-error: duplicate tuple type field
function main() -> int:
    let p: (x = int, x = int) = (1, 2)
    return p.x
