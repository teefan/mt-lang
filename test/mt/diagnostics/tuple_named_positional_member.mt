# expect-error: unknown tuple field (x: int, y: int)._0; valid fields: x, y
function main() -> int:
    let p = (x = 1, y = 2)
    return p._0
