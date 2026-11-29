# expect-error: propagation error type mismatch: expected int, got str
function fallible() -> Result[int, str]:
    return Result[int, str].success(value = 1)

function consume() -> Result[int, int]:
    let value = (try fallible())
    return Result[int, int].success(value = value)

function main() -> int:
    return 0
