# expect-error: cannot assign (int, int, int) to array[int, 3]
function main() -> int:
    var values: array[int, 3] = array[int, 3](0, 0, 0)
    values = (1, 2, 3)
    return values[0]
