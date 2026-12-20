# expect-error: compound assignment '+=' is not supported for int and str

function main() -> int:
    var x = 1
    x += "a"
    return x
