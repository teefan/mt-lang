# Spec: docs/language-manual.md §3.2 Constants and variables -- a const array
# imported from another module is indexed with the ordinary `receiver[index]`
# form; a plain lower-case binding in the brackets is an index, not a type
# argument, and the element type comes from the imported array.
import test.mt.fixtures.imported_const_array as fixture

function sum_nums() -> int:
    var total = 0
    for i in 0..3:
        total += fixture.NUMS[i]
    return total

function sum_dirs() -> int:
    var total = 0
    for i in 0..2:
        let delta = fixture.DIRS[i]
        total += delta.x + delta.y
    return total

function main() -> int:
    if sum_nums() != 60:
        return 1
    if sum_dirs() != 0:
        return 2
    # An explicit type argument in a call must still specialize.
    if fixture.identity[int](7) != 7:
        return 3
    # A struct field whose enum is declared beside it in the imported module
    # still knows its backing type, so the cast is legal.
    let holder = fixture.make_holder()
    if int<-holder.mode != 1:
        return 4
    return 0
