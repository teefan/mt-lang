# expect-error: cannot assign through a read-only const_span view
const VALUES: array[int, 3] = (1, 2, 3)


function main() -> int:
    var view = VALUES.as_span()
    view[0] = 9
    return view[0]
