# expect-error: automatic own release requires import std.mem.heap

function main() -> int:
    let value = zero[own[int]]
    return 0
