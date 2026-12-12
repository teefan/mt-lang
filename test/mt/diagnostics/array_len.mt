# expect-error: array has no member 'len'
## A fixed array's length is its compile-time `N`; `.len` is not a field.
## The lowering has no `len` to emit, so this must be rejected at `check`
## rather than reaching the C compiler as `a.len`.
##
## The supported spelling is `N` directly, or `as_span().len` on mutable
## storage.

function main() -> int:
    let values = array[int, 3](1, 2, 3)
    return values.len
