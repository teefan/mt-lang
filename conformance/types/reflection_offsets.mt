# Spec: docs/language-manual.md §5.1 Primary

struct Pair:
    first: ubyte
    second: int

function main() -> int:
    if size_of(int) != 4:
        return 1
    if size_of(Pair) < 8:
        return 2
    if offset_of(Pair, second) <= 0:
        return 3
    if align_of(int) != 4:
        return 4
    return 0
