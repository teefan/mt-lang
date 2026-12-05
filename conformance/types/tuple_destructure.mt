# Spec: docs/language-manual.md §3.2 Constants and variables

struct Point:
    x: int
    y: int

function pair() -> (int, int):
    return (4, 5)

function main() -> int:
    let (a, b) = pair()
    if a != 4 or b != 5:
        return 1
    let Point(x, y) = Point(x = 7, y = 8)
    if x != 7 or y != 8:
        return 2
    return 0
