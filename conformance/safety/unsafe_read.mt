# Spec: docs/language-manual.md §4.5 Unsafe

function main() -> int:
    let value = 7
    let pointer = ptr_of(value)
    let read_value = read(pointer)
    return read_value - 7
