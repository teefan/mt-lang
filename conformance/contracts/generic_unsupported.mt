# Spec: docs/language-manual.md §3.4c Behavioral contracts

@[no_heap]
function identity[T](value: T) -> T:
    return value

function main() -> int:
    return identity[int](1) - 1
