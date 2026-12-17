# expect-error: field V.a.x expects int, got str
## Variant arm constructors reuse the struct-construction field checks.
variant V:
    a(x: int)
    b


function main() -> int:
    let value = V.a(x = "wrong")
    let _ = value
    return 0
