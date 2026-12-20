# expect-error: cannot assign to immutable a

function bad() -> int:
    let (a, b) = (1, 2)
    a = 3
    return a + b
