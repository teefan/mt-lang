# expect-error: tuple literal names some fields but not others; name every field or none
function main() -> int:
    let p = (1, y = 2)
    return p.y
