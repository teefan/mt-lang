# expect-error: argument xs to sum expects array[int, 3], got (int, int, int)
function sum(xs: array[int, 3]) -> int:
    return xs[0] + xs[1] + xs[2]

function main() -> int:
    return sum((10, 20, 30))
