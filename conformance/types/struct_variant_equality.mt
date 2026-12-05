# Spec: docs/language-manual.md §3.4b Struct and variant equality

struct Vec2:
    x: int
    y: int

variant Shape:
    circle(radius: int)
    square(side: int)

function main() -> int:
    if Vec2(x = 1, y = 2) != Vec2(x = 1, y = 2):
        return 1
    if Vec2(x = 1, y = 2) == Vec2(x = 2, y = 1):
        return 2
    if Shape.circle(radius = 3) != Shape.circle(radius = 3):
        return 3
    if Shape.circle(radius = 3) == Shape.square(side = 3):
        return 4
    return 0
