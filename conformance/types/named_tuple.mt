# Spec: docs/language-manual.md §5.1 Primary

function main() -> int:
    let point = (x = 3, y = 4)
    if point.x != 3:
        return 1
    if point.y != 4:
        return 2
    return 0
