# Spec: docs/language-manual.md §4.8 Inline for

struct Pair:
    first: int
    second: int

function main() -> int:
    var count: int = 0
    var total: int = 0
    inline for field in fields_of(Pair):
        count += 1
        total += int<-size_of(field.type)
    if count != 2:
        return 1
    if total != 8:
        return 2
    return 0
