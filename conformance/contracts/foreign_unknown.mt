# Spec: docs/language-manual.md §3.4c Behavioral contracts

external function raw_ext(value: int) -> int

foreign function projected_ext(value: int) -> int = raw_ext

@[no_heap]
function foreign_call(value: int) -> int:
    return projected_ext(value)

function main() -> int:
    return 0
