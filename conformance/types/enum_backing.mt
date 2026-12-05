# Spec: docs/language-manual.md §3.4a Enum and flags operators

enum Code: ubyte
    first = 1
    second = 2

function main() -> int:
    let value: int = int<-Code.second
    if value != 2:
        return 1
    if Code.second != 2:
        return 2
    return 0
