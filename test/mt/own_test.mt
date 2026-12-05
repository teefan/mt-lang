import std.mem.heap as heap
import std.vec as vec


function make_owned(value: int) -> own[int]:
    let owned = heap.must_alloc[int](1)
    unsafe: read(owned) = value
    return owned


function consume_owned(value: own[int]) -> int:
    let result = unsafe: read(value)
    heap.release(value)
    return result


@[test]
function test_own_move_transfers_explicit_owner() -> void:
    let source = make_owned(2)
    let destination = source
    expect_eq(unsafe: read(destination), 2)
    heap.release(destination)


@[test]
function test_own_parameter_transfers_and_releases_explicitly() -> void:
    let value = make_owned(4)
    let consumed = consume_owned(value)
    expect_eq(consumed, 4)


@[test]
function test_own_assignment_requires_manual_release() -> void:
    var value = make_owned(6)
    heap.release(value)
    value = make_owned(7)
    expect_eq(unsafe: read(value), 7)
    heap.release(value)


@[test]
function test_own_container_elements_are_manual() -> void:
    var values = vec.Vec[own[int]].create()
    values.push(make_owned(10))
    let owned = values.pop() else:
        expect(false, "owned element")
        values.release()
        return
    expect_eq(unsafe: read(owned), 10)
    heap.release(owned)
    values.release()


@[test]
function test_nullable_own_release_pattern() -> void:
    var owned: own[int]? = heap.must_alloc[int](1)
    if owned != null:
        heap.release(owned)
        owned = null
    expect(owned == null)


@[test]
function test_own_to_ptr_explicit_transfer() -> void:
    let owner = make_owned(11)
    let raw = heap.own_to_ptr(owner)
    expect(raw != zero[ptr[void]])
    heap.release(unsafe: ptr[int]<-raw)
