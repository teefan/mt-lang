# expect-error: unknown name x
import std.option as opt


function bad(o: opt.Option[int]) -> int:
    let x = o else:
        return x
    return x
