import std.mem.heap as heap
import std.async as aio
import std.vec as vec
import std.deque as deque
import std.ring_buffer as ring
import std.box as box_mod
import std.option as option
import std.ownership as ownership
import std.string as string

var drop_count: int = 0

struct DropCounter:
    value: int

extending DropCounter:
    public editable function release() -> void:
        drop_count += 1

struct GenericDrop[T]:
    value: T

extending GenericDrop[T]:
    public editable function release() -> void:
        drop_count += 1


var drop_hook_count: int = 0

struct DropHook:
    value: int

extending DropHook:
    public editable function drop() -> void:
        drop_hook_count += 1

struct PointerDrop:
    value: int

extending PointerDrop:
    public editable function drop() -> void:
        drop_hook_count += 1


struct OwnedFields:
    first: own[DropHook]?
    second: own[DropHook]?

extending OwnedFields:
    public editable function drop() -> void:
        ownership.drop_fields(this)


variant OwnBox:
    some(value: own[DropCounter])
    none


variant GuardBox:
    some(value: own[DropCounter], mode: int)
    none


variant Chain:
    link(next: own[Chain])
    end

extending Chain:
    public editable function release() -> void:
        drop_count += 1


function drop_one() -> void:
    let value = heap.must_alloc[DropCounter](1)
    unsafe:
        read(value).value = 1


function move_drop_once() -> void:
    let source = heap.must_alloc[DropCounter](1)
    let moved = source
    unsafe:
        read(moved).value = 2


function consume_drop(value: own[DropCounter]) -> void:
    unsafe:
        read(value).value = 3


function pass_drop_once() -> void:
    let value = heap.must_alloc[DropCounter](1)
    consume_drop(value)


function make_drop() -> own[DropCounter]:
    let value = heap.must_alloc[DropCounter](1)
    unsafe:
        read(value).value = 4
    return value


function return_drop_once() -> void:
    let value = make_drop()
    unsafe:
        read(value).value = 5


function assign_drop_old() -> void:
    var value = heap.must_alloc[DropCounter](1)
    value = heap.must_alloc[DropCounter](1)
    unsafe:
        read(value).value = 6


function destructure_drop_twice() -> void:
    let (a, b) = (make_drop(), make_drop())
    unsafe:
        read(a).value = 10
        read(b).value = 11


function match_drop_once() -> void:
    let value = match 1:
        1: make_drop()
        _: make_drop()
    unsafe:
        read(value).value = 12


function conditional_drop_once() -> void:
    let value = if true: make_drop() else: make_drop()
    unsafe:
        read(value).value = 16


function match_arm_fresh_drop_once() -> void:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(value):
            unsafe:
                read(value).value = 17
        OwnBox.none:
            pass


function match_arm_local_drop_once() -> void:
    let boxed = OwnBox.some(value = make_drop())
    match boxed:
        OwnBox.some(value):
            unsafe:
                read(value).value = 18
        OwnBox.none:
            pass


function match_arm_move_drop_once() -> void:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(value):
            let moved = value
            unsafe:
                read(moved).value = 19
        OwnBox.none:
            pass


function match_arm_return_drop_once() -> int:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(value):
            unsafe:
                read(value).value = 20
            return 1
        OwnBox.none:
            return 0


function match_arm_guard_drop_once() -> void:
    match GuardBox.some(value = make_drop(), mode = 0):
        GuardBox.some(value, mode > 0):
            unsafe:
                read(value).value = 21
        GuardBox.some(value, mode = 0):
            unsafe:
                read(value).value = 22
        GuardBox.none:
            pass


function match_arm_alias_drop_once() -> void:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(value) as payload:
            unsafe:
                read(value).value = 23
        OwnBox.none:
            pass


function match_arm_discard_drop_once() -> void:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(_):
            pass
        OwnBox.none:
            pass


function match_arm_alias_only_drop_once() -> void:
    match OwnBox.some(value = make_drop()):
        OwnBox.some as payload:
            unsafe:
                read(payload.value).value = 24
        OwnBox.none:
            pass


function recursive_own_drop_once() -> void:
    match Chain.link(next = heap.must_alloc[Chain](1)):
        Chain.link(next):
            pass
        Chain.end:
            pass


function drop_hook_local() -> void:
    let owned = heap.must_alloc[DropHook](1)
    unsafe:
        read(owned).value = 1


function drop_hook_containers() -> void:
    var v = vec.Vec[DropHook].create()
    v.push(DropHook(value = 1))
    v.release()

    var b = box_mod.alloc(DropHook(value = 2))
    b.release()


function container_own_drops() -> void:
    var v = vec.Vec[own[DropCounter]].create()
    v.push(heap.must_alloc[DropCounter](1))
    v.push(heap.must_alloc[DropCounter](1))
    v.release()

    var cleared = vec.Vec[own[DropCounter]].create()
    cleared.push(heap.must_alloc[DropCounter](1))
    cleared.clear()
    cleared.release()

    var q = deque.Deque[own[DropCounter]].create()
    q.push_back(heap.must_alloc[DropCounter](1))
    q.release()

    var r = ring.RingBuffer[own[DropCounter]].with_capacity(2)
    r.push(heap.must_alloc[DropCounter](1))
    r.release()

    var b = box_mod.alloc(heap.must_alloc[DropCounter](1))
    b.release()


async function async_match_arm_drop_once() -> int:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(value):
            unsafe:
                read(value).value = 25
            return 1
        OwnBox.none:
            return 0


async function async_match_arm_await_drop_once() -> int:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(value):
            let _ = await aio.sleep(1z)
            unsafe:
                read(value).value = 26
            return 1
        OwnBox.none:
            return 0


async function async_match_arm_discard_await_drop_once() -> int:
    match OwnBox.some(value = make_drop()):
        OwnBox.some(_):
            let _ = await aio.sleep(1z)
            return 1
        OwnBox.none:
            return 0


async function async_match_arm_alias_await_drop_once() -> int:
    match OwnBox.some(value = make_drop()):
        OwnBox.some as payload:
            let _ = await aio.sleep(1z)
            unsafe:
                read(payload.value).value = 27
            return 1
        OwnBox.none:
            return 0


function destructure_discard_drop_once() -> void:
    let (kept, _) = (make_drop(), make_drop())
    unsafe:
        read(kept).value = 13


function destructure_move_once() -> void:
    let (a, b) = (make_drop(), make_drop())
    let c = a
    unsafe:
        read(c).value = 14
        read(b).value = 15


function guard_drop_once() -> void:
    let value = heap.alloc[DropCounter](1) else:
        return
    unsafe:
        read(value).value = 7


function try_drop_result() -> Result[own[DropCounter], int]:
    let value = heap.must_alloc[DropCounter](1)
    return Result[own[DropCounter], int].success(value = value)


function try_drop_once() -> Result[bool, int]:
    let value = try try_drop_result()
    unsafe:
        read(value).value = 8
    return Result[bool, int].success(value = true)


function generic_drop_once() -> void:
    let value = heap.must_alloc[GenericDrop[int]](1)
    unsafe:
        read(value).value = 9


@[test]
function test_own_drop_hook_runs_once() -> void:
    drop_count = 0
    drop_one()
    expect_eq(drop_count, 1)


@[test]
function test_own_move_releases_once() -> void:
    drop_count = 0
    move_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_call_transfer_releases_once() -> void:
    drop_count = 0
    pass_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_return_transfer_releases_once() -> void:
    drop_count = 0
    return_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_assignment_releases_old_and_new() -> void:
    drop_count = 0
    assign_drop_old()
    expect_eq(drop_count, 2)


@[test]
function test_own_destructure_releases_each_binding() -> void:
    drop_count = 0
    destructure_drop_twice()
    expect_eq(drop_count, 2)


@[test]
function test_own_match_expression_releases_once() -> void:
    drop_count = 0
    match_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_conditional_expression_releases_once() -> void:
    drop_count = 0
    conditional_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_fresh_releases_once() -> void:
    drop_count = 0
    match_arm_fresh_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_local_releases_once() -> void:
    drop_count = 0
    match_arm_local_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_move_releases_once() -> void:
    drop_count = 0
    match_arm_move_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_return_releases_once() -> void:
    drop_count = 0
    let code = match_arm_return_drop_once()
    expect_eq(code, 1)
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_guard_releases_once() -> void:
    drop_count = 0
    match_arm_guard_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_alias_releases_once() -> void:
    drop_count = 0
    match_arm_alias_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_discard_releases_once() -> void:
    drop_count = 0
    match_arm_discard_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_alias_only_releases_once() -> void:
    drop_count = 0
    match_arm_alias_only_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_recursive_field_releases_once() -> void:
    drop_count = 0
    recursive_own_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_container_elements_release() -> void:
    drop_count = 0
    container_own_drops()
    expect_eq(drop_count, 6)


@[test]
function test_drop_hook_containers() -> void:
    drop_hook_count = 0
    drop_hook_containers()
    expect_eq(drop_hook_count, 2)


@[test]
function test_drop_hook_owned_scope() -> void:
    drop_hook_count = 0
    drop_hook_local()
    expect_eq(drop_hook_count, 1)


function owned_fields_scope() -> void:
    let fields = heap.must_alloc[OwnedFields](1)
    unsafe:
        read(fields).first = heap.must_alloc[DropHook](1)
        read(fields).second = heap.must_alloc[DropHook](1)


@[test]
function test_owned_fields_drop_through_helper() -> void:
    drop_hook_count = 0
    owned_fields_scope()
    expect_eq(drop_hook_count, 2)


@[test]
function test_box_take_transfers_value() -> void:
    var source = box_mod.alloc(DropHook(value = 1))
    drop_hook_count = 0
    let moved = source.take() else:
        fatal(c"box take failed")
    expect_eq(drop_hook_count, 0)
    source.release()
    expect_eq(drop_hook_count, 0)
    var destination = box_mod.alloc(moved)
    destination.release()
    expect_eq(drop_hook_count, 1)


@[test]
function test_deque_release_storage_transfers_elements() -> void:
    var source = deque.Deque[DropHook].create()
    source.push_back(DropHook(value = 1))
    source.push_back(DropHook(value = 2))
    var destination = deque.Deque[DropHook].create()
    var i: ptr_uint = 0
    while i < source.len():
        let slot = source.get(i) else:
            break
        unsafe:
            destination.push_back(read(slot))
        i += 1
    drop_hook_count = 0
    source.release_storage()
    expect_eq(drop_hook_count, 0)
    destination.release()
    expect_eq(drop_hook_count, 2)


@[test]
function test_ring_buffer_release_storage_transfers_elements() -> void:
    var source = ring.RingBuffer[DropHook].with_capacity(2)
    source.push(DropHook(value = 1))
    source.push(DropHook(value = 2))
    var destination = ring.RingBuffer[DropHook].with_capacity(2)
    var i: ptr_uint = 0
    while i < source.len():
        let slot = source.get(i) else:
            break
        unsafe:
            destination.push(read(slot))
        i += 1
    drop_hook_count = 0
    source.release_storage()
    expect_eq(drop_hook_count, 0)
    destination.release()
    expect_eq(drop_hook_count, 2)


@[test]
function test_vec_release_storage_transfers_elements() -> void:
    var source = vec.Vec[DropHook].create()
    source.push(DropHook(value = 1))
    var destination = vec.Vec[DropHook].create()
    let slot = source.get(0) else:
        fatal(c"missing source element")
    unsafe:
        destination.push(read(slot))
    drop_hook_count = 0
    source.release_storage()
    expect_eq(drop_hook_count, 0)
    destination.release()
    expect_eq(drop_hook_count, 1)


@[test]
function test_own_match_arm_async_no_await_releases_once() -> void:
    drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_match_arm_drop_once()
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_async_await_releases_once() -> void:
    drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_match_arm_await_drop_once()
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_async_discard_await_releases_once() -> void:
    drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_match_arm_discard_await_drop_once()
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(drop_count, 1)


@[test]
function test_own_match_arm_async_alias_await_releases_once() -> void:
    drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_match_arm_alias_await_drop_once()
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(drop_count, 1)


@[test]
function test_own_destructure_discard_releases_once() -> void:
    drop_count = 0
    destructure_discard_drop_once()
    expect_eq(drop_count, 2)


@[test]
function test_own_destructure_move_releases_once() -> void:
    drop_count = 0
    destructure_move_once()
    expect_eq(drop_count, 2)


@[test]
function test_own_guard_releases_once() -> void:
    drop_count = 0
    guard_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_try_releases_once() -> void:
    drop_count = 0
    let _ = try_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_generic_pointee_hook() -> void:
    drop_count = 0
    generic_drop_once()
    expect_eq(drop_count, 1)


@[test]
function test_own_move_and_borrow() -> void:
    let source = heap.must_alloc[int](1)
    let moved = source
    let raw = unsafe: ptr[int]<-moved
    unsafe:
        read(raw) = 7
        expect(read(raw) == 7, "raw owner remains writable")
    heap.release(raw)


@[test]
function test_own_move_through_return() -> void:
    let value = make_owned()
    unsafe:
        read(value) = 9
        expect(read(value) == 9, "returned own value is usable")


function make_owned() -> own[int]:
    return heap.must_alloc[int](1)

@[test]
function test_vector_of_pointers_does_not_drop_pointees() -> void:
    var pointers = vec.Vec[ptr[PointerDrop]].create()
    pointers.release()

@[test]
function test_box_drop_through_vector() -> void:
    var boxes = vec.Vec[box_mod.Box[string.String]].create()
    boxes.push(box_mod.alloc[string.String](string.String.from_str("boxed")))
    boxes.release()

@[test]
function test_nested_generic_drops() -> void:
    var boxes = vec.Vec[box_mod.Box[option.Option[string.String]]].create()
    boxes.push(box_mod.alloc[option.Option[string.String]](
        option.Option[string.String].some(value = string.String.from_str("nested"))
    ))
    boxes.release()

    var options = vec.Vec[option.Option[box_mod.Box[string.String]]].create()
    options.push(option.Option[box_mod.Box[string.String]].some(
        value = box_mod.alloc[string.String](string.String.from_str("boxed"))
    ))
    options.release()
