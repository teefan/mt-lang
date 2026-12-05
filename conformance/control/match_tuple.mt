# Spec: docs/language-manual.md §4.2 Match

function classify(pair: (int, int)) -> int:
    return match pair:
        (0, 0): 0
        (1, _): 1
        _: 2

function main() -> int:
    if classify((0, 0)) != 0:
        return 1
    if classify((1, 9)) != 1:
        return 2
    if classify((2, 9)) != 2:
        return 3
    return 0
