# expect-error: argument values to takes_mut expects span[int], got const_span[int]
const VALUES: array[int, 3] = (1, 2, 3)


function takes_mut(values: span[int]) -> int:
    return int<-values.len


function main() -> int:
    let view = VALUES.as_span()
    return takes_mut(view)
