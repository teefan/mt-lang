# Spec: docs/language-manual.md §4.1 If

function classify(value: int) -> int:
    if value > 10: return 2 else if value > 5: return 1 else: return 0

function main() -> int:
    if classify(11) != 2:
        return 1
    if classify(6) != 1:
        return 2
    if classify(5) != 0:
        return 3
    return 0
