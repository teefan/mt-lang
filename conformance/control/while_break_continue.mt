# Spec: docs/language-manual.md §4.3 Loops

function main() -> int:
    var i = 0
    var total = 0
    while i < 10:
        i += 1
        if i % 2 == 0:
            continue
        if i > 7:
            break
        total += i
    if total != 16:
        return 1
    return 0
