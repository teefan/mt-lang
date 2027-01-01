# Spec: docs/language-manual.md §3.4c Behavioral contracts

@[no_heap]
function add(a: int, b: int) -> int:
    return a + b

function main() -> int:
    if add(2, 3) != 5:
        return 1
    return 0
