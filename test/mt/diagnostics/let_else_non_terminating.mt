# expect-error: let/var else block must exit control flow
import std.option as opt


function bad(o: opt.Option[int]) -> int:
    let x = o else:
        let _y = 1
    return x
