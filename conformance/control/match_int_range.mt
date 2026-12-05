# Spec: docs/language-manual.md §4.2 Match

function bucket(value: int) -> int:
    return match value:
        0..10: 1
        11..100: 2
        _: 3

function main() -> int:
    if bucket(5) != 1:
        return 1
    if bucket(50) != 2:
        return 2
    if bucket(500) != 3:
        return 3
    return 0
