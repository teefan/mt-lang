# expect-error: for loop has 1 iterable for 2 bindings
## The enumerate shape is not implemented; it used to pass `check` and abort in
## lowering with "unsupported expression".
function main() -> int:
    var sum = 0
    for index, value in array[int, 3](10, 20, 30):
        sum += index * value
    return sum
