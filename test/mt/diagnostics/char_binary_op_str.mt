# expect-error: cannot assign str to c: expected char

function bad() -> char:
    let c: char = "a" + "b"
    return c
