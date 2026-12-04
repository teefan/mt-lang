import std.async as aio
import std.binary_heap as bh
import std.blackboard as blackboard
import std.counter as counter
import std.box as box
import std.deque as deque
import std.linked_map as lmap
import std.linked_set as lset
import std.multiset as multiset
import std.lru_cache as lru
import std.map as map
import std.mem.heap as heap
import std.ownership as ownership
import std.ordered_map as omap
import std.ordered_set as oset
import std.priority_queue as pq
import std.queue as queue
import std.result as result
import std.set as set
import std.sparse_set as sparse_set
import std.ring_buffer as ring
import std.stack as stack
import std.vec as vec

# In-language tests for opt-in affine value locals.

var affine_drop_count: int = 0


@[affine]
struct AffineValue:
    value: int


extending AffineValue:
    public editable function drop() -> void:
        affine_drop_count += 1


    public static function hash(value: const_ptr[AffineValue]) -> uint:
        unsafe:
            return uint<-read(ptr[AffineValue]<-value).value


    public static function equal(left: const_ptr[AffineValue], right: const_ptr[AffineValue]) -> bool:
        unsafe:
            return read(ptr[AffineValue]<-left).value == read(ptr[AffineValue]<-right).value


    public static function order(left: const_ptr[AffineValue], right: const_ptr[AffineValue]) -> int:
        unsafe:
            let l = read(ptr[AffineValue]<-left).value
            let r = read(ptr[AffineValue]<-right).value
            if l < r: return -1
            if l > r: return 1
            return 0


function make_affine(value: int) -> AffineValue:
    return AffineValue(value = value)


function make_owned_affine(value: int) -> own[AffineValue]:
    let owned = heap.must_alloc[AffineValue](1)
    unsafe:
        read(owned) = AffineValue(value = value)
    return owned


@[affine]
struct AffineHolder:
    inner: AffineValue

extending AffineHolder:
    public editable function drop() -> void:
        ownership.drop_fields(this)


function consume_affine(value: AffineValue) -> int:
    return value.value


function return_affine(value: int) -> AffineValue:
    let owned = make_affine(value)
    return owned


function inspect_affine(value: ref[AffineValue]) -> int:
    return value.value


@[test]
function test_affine_attribute_is_reflected() -> void:
    expect(has_attribute(AffineValue, affine))


@[test]
function test_affine_local_auto_drop() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = make_affine(1)
        expect_eq(value.value, 1)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_move_drops_once() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let source = make_affine(2)
        let destination = source
        expect_eq(destination.value, 2)
        expect_eq(affine_drop_count, 0)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_return_transfers_ownership() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = return_affine(3)
        expect_eq(value.value, 3)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_parameter_is_consumed() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = make_affine(4)
        expect_eq(consume_affine(value), 4)
        expect_eq(affine_drop_count, 1)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_borrow_does_not_move() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let value = make_affine(5)
        expect_eq(inspect_affine(ref_of(value)), 5)
        expect_eq(affine_drop_count, 0)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_assignment_replaces_owner() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var value = make_affine(6)
        value = make_affine(7)
        expect_eq(value.value, 7)
        expect_eq(affine_drop_count, 1)

        let next = make_affine(8)
        value = next
        expect_eq(value.value, 8)
        expect_eq(affine_drop_count, 2)
    expect_eq(affine_drop_count, 3)

@[test]
function test_affine_field_is_dropped_by_owner() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let holder = AffineHolder(inner = make_affine(9))
        expect_eq(affine_drop_count, 0)
    expect_eq(affine_drop_count, 1)

@[test]
function test_affine_owned_vector_drops_elements() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = vec.Vec[own[AffineValue]].create()
        values.push(make_owned_affine(10))
        values.release()
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_owned_vector_moves_local() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = vec.Vec[own[AffineValue]].create()
        let slot = heap.must_alloc[AffineValue](1)
        unsafe:
            read(slot) = AffineValue(value = 11)
        values.push(slot)
        values.release()
    expect_eq(affine_drop_count, 1)

@[test]
function test_affine_box_consumes_local() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let slot = heap.must_alloc[AffineValue](1)
        unsafe:
            read(slot) = AffineValue(value = 12)
        var boxed = box.alloc(slot)
        boxed.release()
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_option_and_result_own_elements() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var opt = Option[own[AffineValue]].some(value = make_owned_affine(13))
        opt.drop()
        var res = Result[own[AffineValue], int].success(value = make_owned_affine(14))
        res.drop()
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_option_take_moves_payload() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var opt = Option[own[AffineValue]].some(value = make_owned_affine(15))
        let value = opt.take()
        opt.drop()
        unsafe:
            read(value).value = 16
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_option_direct_take() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let seed = make_affine(21)
        var opt = Option[AffineValue].some(value = seed)
        expect(opt.is_some())
        let taken = opt.take()
        unsafe:
            read(ptr_of(taken)).value = 22
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_option_direct_auto_drop() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let opt = Option[AffineValue].some(value = make_affine(23))
        expect(opt.is_some())
    expect_eq(affine_drop_count, 1)


function make_affine_option(value: int) -> Option[AffineValue]:
    return Option[AffineValue].some(value = make_affine(value))


@[test]
function test_affine_option_return_take() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var opt = make_affine_option(24)
        let taken = opt.take()
        unsafe:
            read(ptr_of(taken)).value = 25
    expect_eq(affine_drop_count, 1)


@[affine]
struct AffineOptionHolder:
    opt: Option[AffineValue]

extending AffineOptionHolder:
    public editable function drop() -> void:
        ownership.drop_fields(this)


@[test]
function test_affine_option_field_is_dropped() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        let holder = AffineOptionHolder(opt = Option[AffineValue].some(value = make_affine(26)))
        expect(holder.opt.is_some())
    expect_eq(affine_drop_count, 1)


function consume_affine_option(opt: Option[AffineValue]) -> void:
    expect(opt.is_some())


@[test]
function test_affine_option_parameter_is_consumed() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        consume_affine_option(make_affine_option(27))
    expect_eq(affine_drop_count, 1)

@[test]
function test_affine_result_take_success() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var held = result.affine_success[AffineValue, int](make_affine(30))
        expect(held.is_success())
        let value = held.take_success()
        expect(held.is_taken())
        unsafe:
            read(ptr_of(value)).value = 31
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_result_take_error() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var held = result.affine_failure[int, AffineValue](make_affine(32))
        expect(held.is_failure())
        let error = held.take_error()
        expect(held.is_taken())
        unsafe:
            read(ptr_of(error)).value = 33
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_result_plain_values() -> void:
    var held = result.affine_success[int, int](7)
    expect_eq(held.take_success(), 7)
    expect(held.is_taken())


@[test]
function test_affine_vector_direct_pop() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = vec.Vec[AffineValue].create()
        let item = make_affine(40)
        values.push(item)
        var popped = values.pop()
        expect(popped.is_some())
        let value = popped.take()
        unsafe:
            read(ptr_of(value)).value = 41
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_vector_direct_auto_release() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = vec.Vec[AffineValue].create()
        values.push(make_affine(42))
        expect_eq(int<-(values.len()), 1)
    expect_eq(affine_drop_count, 1)

@[test]
function test_affine_deque_rotate_and_pop() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = deque.Deque[AffineValue].create()
        values.push_back(make_affine(50))
        values.push_back(make_affine(51))
        values.rotate_left(1)
        var front = values.pop_front()
        let value = front.take()
        unsafe:
            read(ptr_of(value)).value = 52
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_ring_buffer_overwrite_drops_old() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = ring.RingBuffer[AffineValue].with_capacity(1)
        values.push(make_affine(60))
        values.push(make_affine(61))
        var popped = values.pop()
        let value = popped.take()
        unsafe:
            read(ptr_of(value)).value = 62
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_queue_direct() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = queue.Queue[AffineValue].create()
        values.enqueue(make_affine(70))
        values.enqueue(make_affine(71))
        var front = values.dequeue()
        let value = front.take()
        unsafe:
            read(ptr_of(value)).value = 72
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_stack_direct() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = stack.Stack[AffineValue].create()
        values.push(make_affine(73))
        values.push(make_affine(74))
        var top = values.pop()
        let value = top.take()
        unsafe:
            read(ptr_of(value)).value = 75
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_binary_heap_direct() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = bh.BinaryHeap[AffineValue].create()
        values.push(make_affine(80))
        values.push(make_affine(81))
        var top = values.pop()
        let value = top.take()
        unsafe:
            read(ptr_of(value)).value = 82
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_priority_queue_direct() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = pq.PriorityQueue[AffineValue].create()
        values.enqueue(make_affine(83))
        values.enqueue(make_affine(84))
        var first = values.dequeue()
        let value = first.take()
        unsafe:
            read(ptr_of(value)).value = 85
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_map_set_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = map.Map[int, AffineValue].create()
        values.set(1, make_affine(90))
        var removed = values.remove(1)
        expect(removed.is_some())
        let value = removed.take()
        unsafe:
            read(ptr_of(value)).value = 91
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_map_auto_release() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = map.Map[int, AffineValue].create()
        values.set(2, make_affine(92))
        expect_eq(int<-(values.len()), 1)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_linked_map_set_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = lmap.LinkedMap[int, AffineValue].create()
        values.set(1, make_affine(100))
        var removed = values.remove(1)
        let value = removed.take()
        unsafe:
            read(ptr_of(value)).value = 101
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_ordered_map_set_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = omap.OrderedMap[int, AffineValue].create()
        values.set(1, make_affine(102))
        var removed = values.remove(1)
        let value = removed.take()
        unsafe:
            read(ptr_of(value)).value = 103
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_sparse_set_insert_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = sparse_set.SparseSet[AffineValue].create()
        values.insert_owned(1, make_affine(110))
        values.insert_owned(1, make_affine(111))
        expect(values.remove(1))
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_sparse_set_auto_release() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = sparse_set.SparseSet[AffineValue].create()
        values.insert_owned(2, make_affine(112))
        expect_eq(int<-(values.len()), 1)
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_set_duplicate_insert() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = set.Set[AffineValue].create()
        values.insert_owned(make_affine(120))
        values.insert_owned(make_affine(120))
        expect_eq(int<-(values.len()), 1)
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_set_borrowed_lookup_and_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = set.Set[AffineValue].create()
        values.insert_owned(make_affine(121))
        let probe = make_affine(121)
        expect(values.contains_ref(ref_of(probe)))
        expect(values.remove_ref(ref_of(probe)))
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_linked_set_duplicate_insert() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = lset.LinkedSet[AffineValue].create()
        values.insert_owned(make_affine(130))
        values.insert_owned(make_affine(130))
        expect_eq(int<-(values.len()), 1)
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_linked_set_borrowed_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = lset.LinkedSet[AffineValue].create()
        values.insert_owned(make_affine(131))
        let probe = make_affine(131)
        expect(values.contains_ref(ref_of(probe)))
        expect(values.remove_ref(ref_of(probe)))
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_ordered_set_duplicate_insert() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = oset.OrderedSet[AffineValue].create()
        values.insert_owned(make_affine(140))
        values.insert_owned(make_affine(140))
        expect_eq(int<-(values.len()), 1)
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_ordered_set_borrowed_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = oset.OrderedSet[AffineValue].create()
        values.insert_owned(make_affine(141))
        let probe = make_affine(141)
        expect(values.contains_ref(ref_of(probe)))
        expect(values.remove_ref(ref_of(probe)))
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_counter_owned_add_and_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var counts = counter.Counter[AffineValue].create()
        counts.add_owned(make_affine(150), 2)
        counts.add_owned(make_affine(150), 1)
        expect_eq(int<-(counts.total_count()), 3)
        let probe = make_affine(150)
        expect(counts.remove_one_ref(ref_of(probe)))
    expect_eq(affine_drop_count, 3)


@[test]
function test_affine_multiset_owned_add() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var values = multiset.MultiSet[AffineValue].create()
        values.add_owned(make_affine(151), 2)
        let probe = make_affine(151)
        values.remove_all_ref(ref_of(probe))
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_lru_eviction_and_get() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var cache = lru.LruCache[int, AffineValue].with_capacity(1)
        cache.set(1, make_affine(160))
        let p = cache.get(1) else:
            expect(false, "missing cache value")
            return
        unsafe:
            read(p).value = 161
        cache.set(2, make_affine(162))
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_lru_remove() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var cache = lru.LruCache[int, AffineValue].with_capacity(2)
        cache.set(1, make_affine(163))
        expect(cache.remove(1))
    expect_eq(affine_drop_count, 1)


@[test]
function test_affine_blackboard_overwrite_and_take() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var board = blackboard.Blackboard[AffineValue].create()
        board.set_owned("a", make_affine(170))
        board.set_owned("a", make_affine(171))
        var taken = board.take("a")
        expect(taken.is_some())
        let value = taken.take()
        unsafe:
            read(ptr_of(value)).value = 172
    expect_eq(affine_drop_count, 2)


@[test]
function test_affine_blackboard_auto_release() -> void:
    affine_drop_count = 0
    if affine_drop_count == 0:
        var board = blackboard.Blackboard[AffineValue].create()
        board.set_owned("b", make_affine(173))
        expect(board.has("b"))
    expect_eq(affine_drop_count, 1)

async function async_affine_local(value: int) -> int:
    let local = make_affine(value)
    let _ = await aio.sleep(1z)
    unsafe:
        read(ptr_of(local)).value = value + 1
    return 1


@[test]
function test_affine_async_local() -> void:
    affine_drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_affine_local(180)
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(affine_drop_count, 1)


async function async_affine_move(value: int) -> int:
    let first = make_affine(value)
    let second = first
    let _ = await aio.sleep(1z)
    unsafe:
        read(ptr_of(second)).value = value + 2
    return 1


@[test]
function test_affine_async_local_move() -> void:
    affine_drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_affine_move(181)
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(affine_drop_count, 1)


async function async_affine_param(value: AffineValue) -> int:
    let _ = await aio.sleep(1z)
    unsafe:
        read(ptr_of(value)).value = 191
    return 1


function start_async_affine_param(value: int) -> Task[int]:
    let argument = make_affine(value)
    return async_affine_param(argument)


@[test]
function test_affine_async_parameter() -> void:
    affine_drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = start_async_affine_param(190)
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(affine_drop_count, 1)


async function async_affine_return(value: int) -> AffineValue:
    return make_affine(value)


async function async_affine_return_consumer(value: int) -> int:
    let result = await async_affine_return(value)
    unsafe:
        read(ptr_of(result)).value = value + 1
    return 1


@[test]
function test_affine_async_return() -> void:
    affine_drop_count = 0
    let body = proc(runtime: aio.Runtime) -> void:
        let task = async_affine_return_consumer(200)
        let _ = aio.wait_on(runtime, task)
    aio.run_with_runtime(body)
    expect_eq(affine_drop_count, 1)
