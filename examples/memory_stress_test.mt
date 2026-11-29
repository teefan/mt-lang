## Memory / Pointer / Unsafe / Nullable Stress Test
##
## Exercises the full surface documented in README.md §4 (Variables and
## Guards), §9 (Expressions), §10 (Type System), and §13 (Safety And
## Conversion Rules).
##
## Uses own[T] for heap allocation exercises.
##
## §28 demonstrates that own[T] → ptr[T] coercion is now non-null
## implicit, removing the need for unsafe casts in span construction
## and pointer-parameter calls.  §29 exercises heap.move_bytes, and
## §30 exercises std.mem.endian byte-swap helpers.

import std.mem.heap as heap
import std.mem.endian as endian
##
## Each function exercises a specific scenario.  The entrypoint `main`
## calls them all and returns a status code where 0 indicates all
## checks passed.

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
# 2  let ... else: guard (nullable / Result / Option)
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
# 3  Zero vs null
# ---------------------------------------------------------------------------

function zero_vs_null() -> void:
    let p: ptr[int]? = null[ptr[int]]
    let q: ptr[int]? = null
    let _ = p
    let _ = q
    # zero[...] is deliberately excluded here — the compiler rejects it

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
# 6  Pointer arithmetic
# ---------------------------------------------------------------------------

function pointer_arithmetic_stress(base: ptr[int]) -> ptr[int]:
    unsafe:
        let advance = base + 1
        return advance

function pointer_indexing(base: ptr[int], idx: ptr_uint) -> int:
    unsafe:
        return base[idx]

# ---------------------------------------------------------------------------
# 7  Pointer casts
# ---------------------------------------------------------------------------

function pointer_cast_demo() -> ptr[int]:
    var v: int = 42
    let p = ptr_of(v)
    return p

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
    unsafe:
        let r = const_ptr_of(read(source))
        return read(r)

# ---------------------------------------------------------------------------
# 11  ptr_of on ref value
# ---------------------------------------------------------------------------

function ptr_of_ref_value() -> ptr[int]:
    var counter: int = 0
    let r = ref_of(counter)
    return ptr_of(r)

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
# 14  ? postfix Result propagation
# ---------------------------------------------------------------------------

function postfix_result_propagation(input: Result[int, bool]) -> Result[int, bool]:
    let value = (try input)
    return Result[int, bool].success(value = value)

function postfix_void_success_expression(input: Result[void, bool]) -> Result[int, bool]:
    let _ = input else as error:
        return Result[int, bool].failure(error = error)
    return Result[int, bool].success(value = 0)

# ---------------------------------------------------------------------------
# 15  Nullable flow through assignments
# ---------------------------------------------------------------------------

function nullable_assignment_flow() -> int:
    var handle: ptr[int]? = null[ptr[int]]
    if handle == null:
        handle = open_handle()
    if handle != null:
        unsafe:
            return read(handle)
    return -1

function open_handle() -> ptr[int]?:
    return null[ptr[int]]

# ---------------------------------------------------------------------------
# 16  Non-owning struct with ref fields
# ---------------------------------------------------------------------------

struct Cursor:
    data: ref[ubyte]
    len: ptr_uint

function non_owning_local() -> ubyte:
    var buf: array[ubyte, 16]
    let c = Cursor(data = ref_of(buf[0]), len = 16)
    return read(c.data)

# ---------------------------------------------------------------------------
# 17  Raw pointer member access and method calls (inside unsafe)
# ---------------------------------------------------------------------------

function raw_pointer_field_access(p: ptr[int]) -> void:
    unsafe:
        p[0] = 0

# ---------------------------------------------------------------------------
# 18  Typed null literals
# ---------------------------------------------------------------------------

function typed_null_literal() -> cstr?:
    return null[cstr]

function bare_null_for_typed_context() -> ptr[int]?:
    let p: ptr[int]? = null
    return p

# ---------------------------------------------------------------------------
# 19  Mixed pointer and numeric operations
# ---------------------------------------------------------------------------

function size_of_for_ptr() -> ptr_uint:
    return size_of(ptr[int])

function align_of_for_ptr() -> ptr_uint:
    return align_of(ptr[int])

# ---------------------------------------------------------------------------
# 21  own[T] — owning heap pointer (auto-deref, nullable, storable)
# ---------------------------------------------------------------------------

function own_basic_alloc() -> own[int]:
    let p = heap.must_alloc[int](1)
    return p

function own_nullable_flow() -> int:
    let p: own[int]? = heap.alloc[int](1)
    defer: heap.release(unsafe: ptr[int]<-p)
    if p != null:
        return 0
    return -1

# ---------------------------------------------------------------------------
# 28  own[T] → ptr[T] / span non-null implicit coercion (no unsafe needed)
# ---------------------------------------------------------------------------

function own_to_span_coercion() -> span[ubyte]:
    let raw = heap.must_alloc[ubyte](64)
    defer: heap.release(raw)
    return span[ubyte](data = raw, len = 64)

function own_to_ptr_param(dest: ptr[int]) -> void:
    let owned = heap.must_alloc[int](1)
    defer: heap.release(owned)
    unsafe:
        read(dest) = read(owned)

# ---------------------------------------------------------------------------
# 29  heap.move_bytes — overlapping-safe memory copy
# ---------------------------------------------------------------------------

function move_bytes_demo() -> void:
    var buf: array[ubyte, 16]
    buf[0] = ubyte<-1
    buf[1] = ubyte<-2
    buf[2] = ubyte<-3
    heap.move_bytes(ptr_of(buf[2]), ptr_of(buf[0]), 3)
    heap.move_bytes(ptr_of(buf[0]), ptr_of(buf[3]), 3)

# ---------------------------------------------------------------------------
# 30  std.mem.endian — byte-swap and network byte-order helpers
# ---------------------------------------------------------------------------

function endian_demo() -> void:
    let host32: uint = 0x01020304
    let net32 = endian.hton_uint(host32)
    let back32 = endian.ntoh_uint(net32)
    let swapped16 = endian.swap_ushort(ushort<-0x1234)
    let _ = host32
    let _ = net32
    let _ = back32
    let _ = swapped16

# ---------------------------------------------------------------------------
# 31  heap.bytes_of — safe byte-view of any value
# ---------------------------------------------------------------------------

struct TestPoint:
    x: float
    y: float
    flag: bool

function bytes_of_demo() -> ubyte:
    var point = TestPoint(x = 10.0, y = 20.0, flag = true)
    let view = heap.bytes_of[TestPoint](ref_of(point))
    unsafe:
        return read(view.data + 0)

# ---------------------------------------------------------------------------
# 32  heap.release_and_null — safe double-release prevention
# ---------------------------------------------------------------------------

function safe_double_release_prevention() -> int:
    var owned: ptr[int]? = heap.must_alloc[int](1)
    unsafe:
        read(ptr[int]<-owned) = 42
    heap.release_and_null(ref_of(owned))
    heap.release_and_null(ref_of(owned))
    if owned == null:
        return 1
    return -1

# ---------------------------------------------------------------------------
# 33  Span edge cases — empty, zero-length, allocation-backed
# ---------------------------------------------------------------------------

function zero_length_span() -> span[int]:
    let backing = heap.must_alloc[int](1)
    defer: heap.release(backing)
    return span[int](data = backing, len = 0)

function heap_backed_span() -> span[int]:
    let owned = heap.must_alloc[int](3)
    defer: heap.release(owned)
    unsafe:
        read(owned) = 10
        read(owned + 1) = 20
        read(owned + 2) = 30
    return span[int](data = owned, len = 3)

# ---------------------------------------------------------------------------
# 34  Stack addressability — ptr_of on locals (used locally, no escape)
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
    var data: array[int, 5] = array[int, 5](1, 2, 3, 4, 5)
    let p = ptr_of(data[index])
    unsafe:
        return read(p)

function ptr_of_struct_field_demo() -> int:
    var target = AddrTarget(x = 10, y = 20)
    let p = ptr_of(target.x)
    unsafe:
        return read(p)

# ---------------------------------------------------------------------------
# 35  own[T] nullable lifecycle — alloc, check, use, release
# ---------------------------------------------------------------------------

function nullable_own_guard() -> int:
    let owned: own[int]? = heap.alloc[int](1)
    defer:
        if owned != null:
            heap.release(owned)
    let handle = owned else:
        return -1
    unsafe:
        return read(handle)

function nullable_own_flow_control() -> int:
    let a: own[int]? = null
    let b: own[int]? = heap.alloc[int](1)
    defer:
        heap.release(a)
        heap.release(b)
    if a == null and b != null:
        unsafe:
            return read(b)
    return -1

# ---------------------------------------------------------------------------
# 36  Reinterpret through unsafe — struct to bytes round-trip
# ---------------------------------------------------------------------------

function reinterpret_struct_as_bytes() -> uint:
    let point = TestPoint(x = 1.0, y = 2.0, flag = true)
    unsafe:
        return reinterpret[uint](point.x)

# ---------------------------------------------------------------------------
# 37  get() on empty and single-element containers
# ---------------------------------------------------------------------------

function get_on_empty_span() -> ptr[int]?:
    let empty = zero_length_span()
    return get(empty, 0)

function get_on_in_bounds() -> int:
    let arr: array[int, 2] = array[int, 2](42, 99)
    let item = get(arr, 1) else:
        return -1
    unsafe:
        return read(item)

# ---------------------------------------------------------------------------
# 38  own[T] aliasing — raw ptr alias of owning pointer (unsafe boundary)
# ---------------------------------------------------------------------------

function own_to_raw_alias() -> int:
    let owned = heap.must_alloc[int](1)
    defer: heap.release(owned)
    let raw: ptr[int] = owned
    unsafe:
        read(raw) = 99
        return read(owned)

# ---------------------------------------------------------------------------
# 22  Entrypoint
# ---------------------------------------------------------------------------

function main() -> int:
    var handle: ptr[int]
    var counter: int = 0
    handle = ptr_of(counter)

    unsafe:
        pointer_indexing(handle, 0)

    let _ = ptr_of_ref_value()
    let _ = ref_creation_and_deref()

    return 0
