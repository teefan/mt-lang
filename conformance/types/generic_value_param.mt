# Spec: docs/language-manual.md §6.4 Generics

function bytes_for[N: int]() -> int:
    return N / 8

function main() -> int:
    if bytes_for[32]() != 4:
        return 1
    if bytes_for[64]() != 8:
        return 2
    return 0
