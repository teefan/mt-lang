# expect-error: argument t to first expects (int, int), got (x: int, y: int)
function first[T, U](t: (T, U)) -> T:
    return t._0

function main() -> int:
    return first((x = 1, y = 2))
