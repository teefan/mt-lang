# Spec: docs/language-manual.md §3.3 Type aliases

type Number = int

const BASE: Number = 4

function add(left: Number, right: Number) -> Number:
    return left + right

function main() -> int:
    if add(BASE, 2) != 6:
        return 1
    return 0
