# Spec: docs/language-manual.md §4.3 Loops

function main() -> int:
    var left = array[int, 3](1, 2, 3)
    var right = array[int, 3](4, 5, 6)
    var total = 0
    for a, b in left, right:
        total += a * b
    if total != 32:
        return 1
    return 0
