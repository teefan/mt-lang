# expect-error: cannot assign (int, int, int) to a: expected array[int, 3]
function main() -> int:
    let t = (1, 2, 3)
    let a: array[int, 3] = t
    return a[0]
