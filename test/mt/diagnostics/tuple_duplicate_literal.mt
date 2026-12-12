# expect-error: duplicate tuple field 'x'
function main() -> int:
    let p = (x = 1, x = 2)
    return p.x
