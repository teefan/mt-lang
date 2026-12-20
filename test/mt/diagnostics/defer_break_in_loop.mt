# expect-error: break must be inside a loop

function bad(cond: bool) -> int:
    while cond:
        defer:
            break
        return 1
    return 0
