## Memory / Pointer / Unsafe / Nullable / Ownership Stress Test
##
## Exercises the current memory, pointer, unsafe, nullable, and explicit
## ownership surface documented in README.md and docs/language-manual.md.
## Every scenario is invoked from main and checked with runtime assertions.

import std.mem.endian as endian
import std.mem.heap as heap

# ---------------------------------------------------------------------------
# 1  Nullable pointer basic flow
# ---------------------------------------------------------------------------

function nullable_guard_clause(handle: ptr[int]?) -> int:
    if handle == null:
        return 0
    unsafe:
        return read(handle)


function nullable_not_equal_guard(handle: ptr[int]?) -> int:
    if handle != null:
        unsafe:
            return read(handle)
    return 0


function short_circuit_and_nullable(handle: ptr[int]?) -> int:
    unsafe:
        if handle != null and read(handle) > 0:
            return read(handle)
    return 0

# ---------------------------------------------------------------------------
# 2  let ... else: guards (nullable / Result / Option)
# ---------------------------------------------------------------------------

function let_else_nullable(maybe: ptr[int]?) -> int:
    let handle = maybe else:
        return -1
    unsafe:
        return read(handle)


function let_else_result_void(ok: Result[void, int]) -> int:
    let _ = ok else:
        return -1
    return 0

# ---------------------------------------------------------------------------
# 3  Typed null
# ---------------------------------------------------------------------------

function typed_null_demo() -> int:
    let p: ptr[int]?= null [ptr[int]]
    let q: ptr[int]?= null
    if p == null and q == null:
        return 1
    return 0

# ---------------------------------------------------------------------------
# 4  Unsafe: statement and expression forms
# ---------------------------------------------------------------------------

function unsafe_statement_form(p: ptr[int], value: int) -> void:
    unsafe:
        p[0] = value


function unsafe_expression_form(p: ptr[int]) -> int:
    return unsafe: read(p)

# ---------------------------------------------------------------------------
# 5  Nested unsafe blocks
# ---------------------------------------------------------------------------

function nested_unsafe_blocks(outer: ptr[int], inner: ptr[int]) -> int:
    unsafe:
        let a = read(outer)
        unsafe:
            let b = read(inner)
            return a + b

# ---------------------------------------------------------------------------
# 6  Pointer arithmetic and indexing
# ---------------------------------------------------------------------------

function pointer_arithmetic_stress(base: ptr[int]) -> int:
    unsafe:
        return read(base + 1)


function pointer_indexing(base: ptr[int], idx: ptr_uint) -> int:
    unsafe:
        return base[idx]

# ---------------------------------------------------------------------------
# 7  Pointer casts
# ---------------------------------------------------------------------------

function pointer_cast_demo() -> int:
    var value: int = 42
    let p = ptr_of(value)
    let bytes_p: ptr[ubyte] = unsafe: ptr[ubyte]<-p
    let back: ptr[int] = unsafe: ptr[int]<-bytes_p
    unsafe:
        return read(back)

# ---------------------------------------------------------------------------
# 8  reinterpret (same-size types)
# ---------------------------------------------------------------------------

function reinterpret_int_as_uint(value: int) -> uint:
    unsafe:
        return reinterpret[uint](value)


function reinterpret_float_as_uint(value: float) -> uint:
    unsafe:
        return reinterpret[uint](value)


function reinterpret_pointer_as_uint(p: ptr[int]) -> ptr_uint:
    unsafe:
        return reinterpret[ptr_uint](p)

# ---------------------------------------------------------------------------
# 9  ref types — creation, auto-deref, read
# ---------------------------------------------------------------------------

function ref_creation_and_deref() -> int:
    var counter: int = 0
    let r = ref_of(counter)
    read(r) = 41
    return read(r)


function ref_auto_deref_member_access() -> float:
    var p = vec3(x = 1.0, y = 2.0, z = 3.0)
    let r = ref_of(p)
    return r.x + r.y + r.z

# ---------------------------------------------------------------------------
# 10  const_ptr operations
# ---------------------------------------------------------------------------

function const_ptr_read_only(source: ptr[int]) -> int:
    let cp: const_ptr[int] = unsafe: const_ptr[int]<-source
    unsafe:
        return read(cp)

# ---------------------------------------------------------------------------
# 11  ptr_of on a ref value
# ---------------------------------------------------------------------------

function ptr_of_ref_value() -> int:
    var counter: int = 12
    let r = ref_of(counter)
    let p = ptr_of(r)
    unsafe:
        return read(p)

# ---------------------------------------------------------------------------
# 12  get() — recoverable indexing returning ptr[T]?
# ---------------------------------------------------------------------------

function recoverable_indexing(arr: array[int, 4], idx: int) -> int:
    let item = get(arr, idx) else:
        return -1
    unsafe:
        return read(item)


function recoverable_indexing_span(s: span[int], idx: int) -> int:
    let item = get(s, idx) else:
        return -1
    unsafe:
        return read(item)

# ---------------------------------------------------------------------------
# 13  Safe array indexing (addressable)
# ---------------------------------------------------------------------------

function safe_array_indexing(arr: array[int, 4]) -> int:
    return arr[0] + arr[3]

# ---------------------------------------------------------------------------
# 14  try Result propagation
# ---------------------------------------------------------------------------

function try_result_propagation(input: Result[int, bool]) -> Result[int, bool]:
    let value = try input
    return Result[int, bool].success(value = value)


function try_void_result(input: Result[void, bool]) -> Result[int, bool]:
    try input
    return Result[int, bool].success(value = 0)

# ---------------------------------------------------------------------------
# 15  Nullable flow through assignments
# ---------------------------------------------------------------------------

function nullable_assignment_flow(backing: ptr[int]) -> int:
    var handle: ptr[int]?= null
    if handle == null:
        handle = backing
    if handle != null:
        unsafe:
            return read(handle)
    return -1


function open_handle() -> ptr[int]?:
    return null [ptr[int]]

# ---------------------------------------------------------------------------
# 16  Non-owning struct with ref fields
# ---------------------------------------------------------------------------


struct Cursor:
    data: ref[ubyte]
    len: ptr_uint


function non_owning_local() -> ubyte:
    var buf: array[ubyte, 16]
    buf[0] = 7
    let c = Cursor(data = ref_of(buf[0]), len = 16)
    return read(c.data)

# ---------------------------------------------------------------------------
# 17  Raw pointer member access (inside unsafe)
# ---------------------------------------------------------------------------

function raw_pointer_field_access(p: ptr[int]) -> void:
    unsafe:
        p[0] = 0

# ---------------------------------------------------------------------------
# 18  Typed null literals
# ---------------------------------------------------------------------------

function typed_null_literal() -> cstr?:
    return null [cstr]


function bare_null_for_typed_context() -> ptr[int]?:
    let p: ptr[int]?= null
    return p

# ---------------------------------------------------------------------------
# 19  Mixed pointer and numeric operations
# ---------------------------------------------------------------------------

function size_of_for_ptr() -> ptr_uint:
    return size_of (ptr[int])


function align_of_for_ptr() -> ptr_uint:
    return align_of (ptr[int])

# ---------------------------------------------------------------------------
# 21  own[T] — explicit allocation, release, and transfer
# ---------------------------------------------------------------------------

function own_basic_alloc() -> int:
    let owner = heap.must_alloc[int](1)
    read(owner) = 7
    let value = read(owner)
    heap.release(owner)
    return value


function own_nullable_flow() -> int:
    var owner: own[int]?= heap.must_alloc[int](1)
    if owner == null:
        return -1
    heap.release(owner)
    owner = null
    if owner == null:
        return 1
    return 0


function own_transfer_demo() -> int:
    let owner = heap.must_alloc[int](1)
    read(owner) = 11
    let raw = heap.own_to_ptr(owner)
    let value = unsafe: read(ptr[int]<-raw)
    heap.release(unsafe: ptr[int]<-raw)
    return value

# ---------------------------------------------------------------------------
# 22  heap.move_bytes — overlapping-safe memory copy
# ---------------------------------------------------------------------------

function move_bytes_demo() -> int:
    var buf: array[ubyte, 16] = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16)
    heap.move_bytes(ptr_of(buf[8]), ptr_of(buf[4]), 4)
    return int<-buf[8] + int<-buf[11]

# ---------------------------------------------------------------------------
# 23  std.mem.endian — byte-swap and network byte-order helpers
# ---------------------------------------------------------------------------

function endian_demo() -> int:
    let host32: uint = 0x01020304
    let net32 = endian.hton_uint(host32)
    let back32 = endian.ntoh_uint(net32)
    let swapped = endian.swap_ushort(ushort<-0x1234)
    if back32 != host32:
        return 0
    if swapped != ushort<-0x3412:
        return 0
    return 1

# ---------------------------------------------------------------------------
# 24  heap.bytes_of — safe byte-view of any value (kept in scope)
# ---------------------------------------------------------------------------


struct TestPoint:
    x: float
    y: float
    flag: bool


struct ByteProbe:
    first: ubyte
    second: ubyte


function bytes_of_demo() -> ubyte:
    var probe = ByteProbe(first = 7, second = 9)
    let view = heap.bytes_of[ByteProbe](ref_of(probe))
    unsafe:
        return read(view.data)

# ---------------------------------------------------------------------------
# 25  heap.release_and_null — safe double-release prevention
# ---------------------------------------------------------------------------

function safe_double_release_prevention() -> int:
    var memory: ptr[int]?= unsafe: ptr[int]<-heap.must_alloc_bytes(4)
    let p = memory else:
        return 0
    unsafe:
        read(p) = 42
    heap.release_and_null(ref_of(memory))
    heap.release_and_null(ref_of(memory))
    if memory == null:
        return 1
    return 0

# ---------------------------------------------------------------------------
# 26  Span edge cases — empty, mutable, const_span, enumerate
# ---------------------------------------------------------------------------

const CONST_BACKING: array[int, 3] = (10, 20, 30)


function span_edge_demo() -> int:
    var backing: array[int, 3] = (1, 2, 3)
    let empty = span[int](data = ptr_of(backing[0]), len = 0)
    let full = backing.as_span()
    let const_view = CONST_BACKING.as_span()
    var total = int<-empty.len + int<-full.len + int<-const_view.len
    for index, value in full:
        total += int<-index + value
    return total

# ---------------------------------------------------------------------------
# 27  Stack addressability — ptr_of on locals (used locally, no escape)
# ---------------------------------------------------------------------------


struct AddrTarget:
    x: int
    y: int


function ptr_of_local_demo() -> int:
    var value: int = 7
    let p = ptr_of(value)
    unsafe:
        return read(p)


function ptr_of_array_demo(index: ptr_uint) -> int:
    var data: array[int, 5] = (1, 2, 3, 4, 5)
    let p = ptr_of(data[index])
    unsafe:
        return read(p)


function ptr_of_struct_field_demo() -> int:
    var target = AddrTarget(x = 10, y = 20)
    let p = ptr_of(target.x)
    unsafe:
        return read(p)

# ---------------------------------------------------------------------------
# 28  own[T] nullable lifecycle — guard, release, clear
# ---------------------------------------------------------------------------

function nullable_own_guard() -> int:
    var owned: own[int]?= heap.must_alloc[int](1)
    if owned == null:
        return -1
    read(owned) = 21
    let value = read(owned)
    heap.release(owned)
    owned = null
    if owned != null:
        return -1
    return value


function nullable_own_flow_control() -> int:
    let a: own[int]?= null
    var b: own[int]?= heap.must_alloc[int](1)
    if a == null and b != null:
        read(b) = 5
        let value = read(b)
        heap.release(b)
        b = null
        if b == null:
            return value
        return -1
    return -1

# ---------------------------------------------------------------------------
# 29  Reinterpret through unsafe — float bits as uint
# ---------------------------------------------------------------------------

function reinterpret_struct_as_bytes() -> uint:
    let point = TestPoint(x = 1.0, y = 2.0, flag = true)
    unsafe:
        return reinterpret[uint](point.x)

# ---------------------------------------------------------------------------
# 30  get() on empty and in-bounds containers
# ---------------------------------------------------------------------------

function get_on_empty_span() -> bool:
    var backing: array[int, 1] = (0,)
    let empty = span[int](data = ptr_of(backing[0]), len = 0)
    let item = get(empty, 0) else:
        return true
    return false


function get_on_in_bounds() -> int:
    let arr: array[int, 2] = (42, 99)
    let item = get(arr, 1) else:
        return -1
    unsafe:
        return read(item)

# ---------------------------------------------------------------------------
# 31  Explicit own-to-raw transfer and release
# ---------------------------------------------------------------------------

function own_to_raw_alias() -> int:
    let owned = heap.must_alloc[int](1)
    let raw = heap.own_to_ptr(owned)
    let p = unsafe: ptr[int]<-raw
    unsafe:
        read(p) = 99
    let value = unsafe: read(p)
    heap.release(p)
    return value

# ---------------------------------------------------------------------------
# 32  Entrypoint — invokes every scenario and checks the results
# ---------------------------------------------------------------------------

function main() -> int:
    var counter: int = 5
    let handle = ptr_of(counter)
    expect_eq(nullable_guard_clause(handle), 5)
    expect_eq(nullable_guard_clause(null), 0)
    expect_eq(nullable_not_equal_guard(handle), 5)
    expect_eq(nullable_not_equal_guard(null), 0)
    expect_eq(short_circuit_and_nullable(handle), 5)
    expect_eq(short_circuit_and_nullable(null), 0)
    expect_eq(let_else_nullable(handle), 5)
    expect_eq(let_else_nullable(null), -1)
    expect_eq(let_else_result_void(Result[void, int].success()), 0)
    expect_eq(let_else_result_void(Result[void, int].failure(error = 2)), -1)
    expect_eq(typed_null_demo(), 1)

    var left: int = 3
    var right: int = 4
    unsafe_statement_form(ptr_of(left), 9)
    expect_eq(unsafe_expression_form(ptr_of(left)), 9)
    expect_eq(nested_unsafe_blocks(ptr_of(left), ptr_of(right)), 13)
    var pair: array[int, 2] = (5, 6)
    expect_eq(pointer_arithmetic_stress(ptr_of(pair[0])), 6)
    expect_eq(pointer_indexing(ptr_of(pair[0]), 1), 6)
    expect_eq(pointer_cast_demo(), 42)
    expect_eq(reinterpret_int_as_uint(7), uint<-7)
    expect(reinterpret_float_as_uint(1.0) != 0u)
    expect(reinterpret_pointer_as_uint(ptr_of(counter)) != 0z)
    expect_eq(ref_creation_and_deref(), 41)
    expect_eq(int<-ref_auto_deref_member_access(), 6)
    expect_eq(const_ptr_read_only(handle), 5)
    expect_eq(ptr_of_ref_value(), 12)

    let arr: array[int, 4] = (10, 20, 30, 40)
    let view = arr.as_span()
    expect_eq(recoverable_indexing(arr, 2), 30)
    expect_eq(recoverable_indexing(arr, 9), -1)
    expect_eq(recoverable_indexing_span(view, 2), 30)
    expect_eq(recoverable_indexing_span(view, 9), -1)
    expect_eq(safe_array_indexing(arr), 50)

    expect_eq(try_result_propagation(Result[int, bool].success(value = 8)).unwrap(), 8)
    expect(try_result_propagation(Result[int, bool].failure(error = true)).is_failure())
    expect_eq(try_void_result(Result[void, bool].success()).unwrap(), 0)
    expect(try_void_result(Result[void, bool].failure(error = true)).is_failure())

    expect_eq(nullable_assignment_flow(handle), 5)
    expect(open_handle() == null)
    expect_eq(int<-non_owning_local(), 7)
    var raw_target: int = 1
    raw_pointer_field_access(ptr_of(raw_target))
    expect_eq(raw_target, 0)
    expect(typed_null_literal() == null)
    expect(bare_null_for_typed_context() == null)
    expect(size_of_for_ptr() > 0z)
    expect(align_of_for_ptr() > 0z)

    expect_eq(own_basic_alloc(), 7)
    expect_eq(own_nullable_flow(), 1)
    expect_eq(own_transfer_demo(), 11)
    expect_eq(move_bytes_demo(), 13)
    expect_eq(endian_demo(), 1)
    expect_eq(int<-bytes_of_demo(), 7)
    expect_eq(safe_double_release_prevention(), 1)
    expect_eq(span_edge_demo(), 15)
    expect_eq(ptr_of_local_demo(), 7)
    expect_eq(ptr_of_array_demo(2), 3)
    expect_eq(ptr_of_struct_field_demo(), 10)
    expect_eq(nullable_own_guard(), 21)
    expect_eq(nullable_own_flow_control(), 5)
    expect(reinterpret_struct_as_bytes() != 0u)
    expect(get_on_empty_span())
    expect_eq(get_on_in_bounds(), 99)
    expect_eq(own_to_raw_alias(), 99)
    return 0
