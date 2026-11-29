import std.mem.heap as heap

@[test]
function test_own_move_and_borrow() -> void:
    let source = heap.must_alloc[int](1)
    let moved = source
    let raw = unsafe: ptr[int]<-moved
    unsafe:
        read(raw) = 7
        expect(read(raw) == 7, "own borrow remains writable")
    heap.release(moved)


@[test]
function test_own_move_through_return() -> void:
    let value = make_owned()
    unsafe:
        read(value) = 9
        expect(read(value) == 9, "returned own value is usable")
    heap.release(value)


function make_owned() -> own[int]:
    return heap.must_alloc[int](1)
