# expect-error: field V.a.values expects span[int], got const_span[int]
## Generic variant arm payload fields reject a read-only const_span where a
## mutable span is expected.
variant V:
    a(values: span[int])

const VALUES: array[int, 3] = (1, 2, 3)


function main() -> int:
    let view = VALUES.as_span()
    let value = V.a(values = view)
    let _ = value
    return 0
