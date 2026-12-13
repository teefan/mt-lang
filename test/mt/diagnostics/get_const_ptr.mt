# expect-error: get expects an array, span, or const_span, not a const_ptr
const VALUES: array[int, 3] = (1, 2, 3)


function main() -> int:
    let base = const_ptr_of(VALUES)
    let item = get(base, 0) else:
        return -1
    unsafe:
        return read(item)
