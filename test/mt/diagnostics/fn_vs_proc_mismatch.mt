# expect-error: return type mismatch: expected fn

function bad(p: proc(x: int) -> int) -> fn(x: int) -> int:
    return p
