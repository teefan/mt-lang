# expect-error: for loop has 2 iterables for 1 binding
## The lockstep form takes one iterable per binding; the extra iterable used to
## be silently dropped (the loop ran over `xs` only and returned 6).
function main() -> int:
    var total = 0
    let xs: array[int, 3] = (1, 2, 3)
    let ys: array[int, 3] = (10, 20, 30)
    for a in xs, ys:
        total += a
    return total
