# Spec: docs/language-manual.md §4.2 Match

function label(value: str) -> int:
    return match value:
        "one": 1
        "two": 2
        _: 0

function main() -> int:
    if label("one") != 1:
        return 1
    if label("two") != 2:
        return 2
    if label("other") != 0:
        return 3
    return 0
