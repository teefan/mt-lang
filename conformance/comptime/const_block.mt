# Spec: docs/language-manual.md §3.2 Constants and variables

const DOUBLE -> int:
    var value: int = 2
    while value < 8:
        value = value * 2
    return value

function main() -> int:
    if DOUBLE != 8:
        return 1
    return 0
