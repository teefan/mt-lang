# Spec: docs/language-manual.md §3.4c Behavioral contracts

@[no_heap]
function invoke(callback: proc(x: int) -> int, value: int) -> int:
    return callback(value)

function main() -> int:
    return 0
