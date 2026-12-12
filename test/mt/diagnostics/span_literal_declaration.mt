# expect-error: cannot assign (int, int, int) to s: expected span[int]
function main() -> int:
    let s: span[int] = (1, 2, 3)
    return s[0]
