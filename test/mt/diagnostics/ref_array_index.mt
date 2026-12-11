# expect-error: ref cannot be indexed directly; use read(ref)[index]
function fill(values: ref[array[int, 4]]) -> void:
    values[0] = 7


function main() -> int:
    var values: array[int, 4]
    fill(ref_of(values))
    return 0
