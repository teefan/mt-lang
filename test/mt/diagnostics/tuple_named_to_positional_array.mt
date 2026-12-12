# expect-error: expected array[(int, int), 1]
function main() -> int:
    let a: array[(int, int), 1] = ((x = 1, y = 2))
    return a[0]._0
