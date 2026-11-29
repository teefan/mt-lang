# expect-error: propagation requires an Option or Result return type, got int
function fallible() -> Result[int, int]:
    return Result[int, int].success(value = 1)

function main() -> int:
    let value = (try fallible())
    return value
