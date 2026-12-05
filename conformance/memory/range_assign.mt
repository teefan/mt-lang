# Spec: docs/language-manual.md §4.6 Range indexing

function main() -> int:
    var values = array[int, 4](1, 2, 3, 4)
    values[0..3] = (9, 8, 7)
    if values[0] != 9 or values[1] != 8 or values[2] != 7:
        return 1
    if values[3] != 4:
        return 2
    return 0
