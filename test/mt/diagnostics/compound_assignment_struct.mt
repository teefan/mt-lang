# expect-error: compound assignment '+=' is not supported for Pair and Pair
struct Pair:
    left: int
    right: int


function main() -> int:
    var pair = Pair(left = 1, right = 2)
    pair += Pair(left = 3, right = 4)
    return 0
