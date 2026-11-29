# expect-error: propagation is not allowed inside a defer block
function fallible() -> Result[int, int]:
    return Result[int, int].success(value = 1)

function consume() -> Result[int, int]:
    defer:
        let value = fallible()?
    return Result[int, int].success(value = 0)

function main() -> int:
    return 0
