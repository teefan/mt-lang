# expect-error: unknown tuple field (int, int).x; valid fields: _0, _1
function main() -> int:
    let p = (1, 2)
    return p.x
