# Spec: docs/language-manual.md §5.2 Postfix

struct Point:
    x: int
    y: int

function main() -> int:
    let p = Point(x = 1, y = 2)
    let q = p.with(x = 10)
    if q.x != 10 or q.y != 2:
        return 1
    if p.x != 1:
        return 2
    return 0
