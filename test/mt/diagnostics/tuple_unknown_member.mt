# expect-error: unknown tuple field (x: int, y: int).z; valid fields: x, y
function main() -> int:
    let p = (x = 1, y = 2)
    return p.z
