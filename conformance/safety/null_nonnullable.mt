# Spec: docs/language-manual.md §6.3 Nullability

function main() -> int:
    let pointer: ptr[int] = zero[ptr[int]]
    if pointer == null:
        return 1
    return 0
