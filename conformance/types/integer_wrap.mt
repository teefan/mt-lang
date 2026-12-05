# Spec: README.md §13 Safety And Conversion Rules

function main() -> int:
    let max_int: int = 2147483647
    let one: int = 1
    let wrapped = max_int + one
    if wrapped != -2147483648:
        return 1

    let max_uint: uint = 0xFFFFFFFFu
    let uone: uint = 1u
    let uwrapped = max_uint + uone
    if uwrapped != 0u:
        return 2
    return 0
