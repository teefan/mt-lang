# expect-error: unknown field int.bogus_field
struct S:
    a: int

function main() -> int:
    let s = S(a = 1)
    let _ = s.a.bogus_field
    return 0
