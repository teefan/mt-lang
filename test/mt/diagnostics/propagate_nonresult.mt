# expect-error: propagation expects Result[T, E] or Option[T], got int
function main() -> int:
    let value = (try 1)
    return value
