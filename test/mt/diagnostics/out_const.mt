# expect-error: cannot pass constant N to an `out` parameter
import std.raylib as rl

const N: int = 0


function main() -> int:
    let data = rl.load_file_data("no-such-file", N)
    let _ = data
    return N
