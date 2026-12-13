# expect-error: cannot borrow through a read-only const_span view
const VALUES: array[int, 3] = (1, 2, 3)


function main() -> int:
    var view = VALUES.as_span()
    let item = ref_of(view[0])
    return read(item)
