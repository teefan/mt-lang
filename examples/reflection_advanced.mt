## Milk Tea Advanced Compile-Time & Reflection Baseline
##
## Exercises the current compile-time and reflection surface: when, size_of/
## offset_of/align_of, fields_of, attributes_of/attribute_of, generic struct
## hashing via std.hash, field.type dispatch, and serialize pack/unpack. Each
## section returns a unique exit code.

import std.binary as bin
import std.bytes as bytes
import std.serialize as ser
import std.hash as hash_ops
import std.fmt as fmt
import std.string as string

# ---------------------------------------------------------------------------
# 1  Consts
# ---------------------------------------------------------------------------

attribute [struct] reflect_tag(tag: str)
attribute [field] reflect_field(tag: str)
attribute [callable] reflect_callable(tag: str)

const DEBUG_ON: bool = true
const DEBUG_OFF: bool = false
const SELECTOR: int = 2

# ---------------------------------------------------------------------------
# 2  Structs
# ---------------------------------------------------------------------------

@[reflect_tag("vec3")]
@[ser.serializable]
struct Vec3:
    @[reflect_field("x")]
    x: float
    y: float
    z: float

static_assert (has_attribute (Vec3, reflect_tag), "struct attribute missing")

const FIELD_TAG: str = attribute_arg [str](attribute_of (field_of (Vec3, x), reflect_field), tag)

@[packed]
@[ser.serializable]
struct CompactHeader:
    tag: ubyte
    version: ushort
    extra: ubyte

@[ser.serializable]
struct Entity:
    pos: Vec3
    health: uint
    speed: float
    alive: byte

@[ser.serializable]
struct NestedContainer:
    entity: Entity
    id: uint
    priority: ushort

# ---------------------------------------------------------------------------
# 3  when
# ---------------------------------------------------------------------------

function test_when_true() -> int:
    var count: int = 0
    when DEBUG_ON:
        true:
            count = count + 1
    if count != 1:  # lint: ignore(constant-condition)
        return 100
    return 0


function test_when_false() -> int:
    var count: int = 0
    when DEBUG_OFF:
        true:
            count = 1
    if count != 0:  # lint: ignore(constant-condition)
        return 101
    return 0


function test_when_chain() -> int:
    var count: int = 0
    when SELECTOR == 1:
        true:
            count = 1
    when SELECTOR == 2:
        true:
            count = 2
    if count != 2:  # lint: ignore(constant-condition)
        return 102
    return 0


function test_when_and_or() -> int:
    var count: int = 0
    when (SELECTOR == 2) and (SELECTOR != 1):
        true:
            count = 1
    when (SELECTOR == 1) or (SELECTOR == 2):
        true:
            count = count * 10
    if count != 10:  # lint: ignore(constant-condition)
        return 103
    return 0


function test_when_not() -> int:
    var count: int = 0
    when not DEBUG_OFF:
        true:
            count = 7
    if count != 7:  # lint: ignore(constant-condition)
        return 104
    return 0

# ---------------------------------------------------------------------------
# 4  size_of
# ---------------------------------------------------------------------------

function test_sizeof_literal() -> int:
    let s = size_of (uint)
    if s != 4z:
        return 200
    return 0


function test_sizeof_field_type[T]() -> int:
    var total: ptr_uint = 0
    inline for field in fields_of (T):
        total = total + size_of (field.type)
    return int<-total


function test_sizeof_ptr_void() -> int:
    let s = size_of (ptr[void])
    if s != 8z:
        return 201
    return 0


function test_sizeof_generic[T]() -> int:
    let s = size_of (T)
    return int<-s


function test_sizeof_nullable() -> int:
    let s = size_of (ptr[void]?)
    if s != size_of (ptr[void]):
        return 202
    return 0

# ---------------------------------------------------------------------------
# 5  offset_of
# ---------------------------------------------------------------------------

function test_offsetof_literal() -> int:
    let o = offset_of (Vec3, x)
    if o != 0z:
        return 300
    return 0


function test_offsetof_packed() -> int:
    let o0 = offset_of (CompactHeader, tag)
    let o2 = offset_of (CompactHeader, extra)
    if o0 != 0z:
        return 301
    return 0


function test_offsetof_inline_for[T]() -> int:
    var acc: ptr_uint = 0
    inline for field in fields_of (T):
        acc = acc + offset_of (T, field)
    return int<-acc


function test_offsetof_generic[T]() -> int:
    var count: int = 0
    inline for field in fields_of (T):
        let o = offset_of (T, field)
        count = count + 1
    return count

# ---------------------------------------------------------------------------
# 6  fields_of
# ---------------------------------------------------------------------------

function count_fields[T]() -> int:
    var n: int = 0
    inline for field in fields_of (T):
        n = n + 1
    return n


function first_field_name[T]() -> str:
    inline for field in fields_of (T):  # lint: ignore(loop-single-iteration)
        return field.name
    return ""

# ---------------------------------------------------------------------------
# 7  Generic struct hash/equal/order (same-module inline helpers)
# ---------------------------------------------------------------------------

extending Vec3:
    static function hash(value: const_ptr[Vec3]) -> uint:
        return hash_ops.hash_struct[Vec3](value)

    static function equal(a: const_ptr[Vec3], b: const_ptr[Vec3]) -> bool:
        return hash_ops.equal_struct[Vec3](a, b)

    static function order(a: const_ptr[Vec3], b: const_ptr[Vec3]) -> int:
        return hash_ops.order_struct[Vec3](a, b)


function test_hash_equal() -> int:
    let a = Vec3(x = 1.0, y = 2.0, z = 3.0)
    let b = Vec3(x = 1.0, y = 2.0, z = 3.0)
    let c = Vec3(x = 3.0, y = 4.0, z = 5.0)
    if not equal[Vec3](a, b):
        return 401
    if equal[Vec3](a, c):
        return 402
    if hash[Vec3](a) != hash[Vec3](b):
        return 403
    if order[Vec3](a, b) != 0:
        return 404
    if order[Vec3](a, c) >= 0:
        return 405
    return 0

# ---------------------------------------------------------------------------
# 8  serialize — pack / unpack
# ---------------------------------------------------------------------------

function test_serialize_pod() -> int:
    var original = Vec3(x = 1.0, y = 2.0, z = 3.0)
    var packet = ser.pack[Vec3](ref_of(original))
    defer: packet.release()
    let result = ser.unpack[Vec3](packet.as_span())
    match result:
        Result.failure:
            return 501
        Result.success as p:
            return 0


function test_serialize_nested() -> int:
    var original = NestedContainer(
        entity = Entity(pos = Vec3(x = 1.0, y = 2.0, z = 3.0), health = 100u, speed = 5.0, alive = 1b),
        id = 42u,
        priority = 7us,
    )
    var packet = ser.pack[NestedContainer](ref_of(original))
    defer: packet.release()
    let result = ser.unpack[NestedContainer](packet.as_span())
    match result:
        Result.failure:
            return 502
        Result.success as p:
            return 0


function test_serialize_writer_reader() -> int:
    var original = CompactHeader(tag = 0xAAub, version = 1us, extra = 0x55ub)
    var w = bin.Writer.with_capacity(128)
    w.pack[CompactHeader](ref_of(original))
    var data = w.finish()
    defer: data.release()
    let r = bin.reader(data.as_span())
    let result = r.unpack[CompactHeader]()
    match result:
        Result.failure:
            return 503
        Result.success as p:
            return 0


function test_serialize_too_short() -> int:
    let empty = bytes.Bytes.empty()
    let result = ser.unpack[Vec3](empty.as_span())
    match result:
        Result.failure:
            return 0
        Result.success:
            return 504

# ---------------------------------------------------------------------------
# 9  inline for + when combined
# ---------------------------------------------------------------------------

function test_inline_for_if[T]() -> int:
    var acc: ptr_uint = 0
    inline for field in fields_of (T):
        let o = offset_of (T, field)
        let s = size_of (field.type)
        acc = acc + o + s
    return 0


function test_double_inline_for() -> int:
    var n: int = 0
    inline for a in fields_of (Vec3):
        inline for b in fields_of (CompactHeader):
            n = n + 1
    if n != 9:
        return 601
    return 0

# ---------------------------------------------------------------------------
# 10  align_of
# ---------------------------------------------------------------------------

function test_alignof_literal() -> int:
    let a = align_of (uint)
    if a != 4z:
        return 700
    return 0


function test_alignof_field[T]() -> int:
    var first: ptr_uint = 0
    var seen: bool = false
    inline for field in fields_of (T):
        if not seen:
            first = align_of (field.type)
            seen = true
    return 0

# ---------------------------------------------------------------------------
# 11  Edge-case combinations
# ---------------------------------------------------------------------------

interface Measurable:
    function tag() -> str


struct TaggedStruct implements Measurable:
    data: uint


extending TaggedStruct:
    function tag() -> str:
        return "tagged"


function reflect_constrained[T implements Measurable](value: ref[T]) -> int:
    var count: int = 0
    inline for field in fields_of (T):
        let s = size_of (field.type)
        count = count + 1
    return count


function test_nullable_ptr() -> int:
    let e = Entity(pos = Vec3(x = 0.0, y = 0.0, z = 0.0), health = 0u, speed = 0.0, alive = 0b)
    var ptr: const_ptr[Entity]?= const_ptr_of(e)
    return 0


function test_zero_and_reflect[T]() -> int:
    var v = unsafe: zero[T]
    var count: int = 0
    inline for field in fields_of (T):
        let o = offset_of (T, field)
        count = count + 1
    return count


function first_field_offset[T]() -> ptr_uint:
    inline for field in fields_of (T):  # lint: ignore(loop-single-iteration)
        return offset_of (T, field)
    return 0z

# ---------------------------------------------------------------------------
# 12  const function — compile-time-evaluable functions
# ---------------------------------------------------------------------------


@[reflect_callable("square")]
const function square(x: int) -> int:
    return x * x

static_assert (has_attribute (square, reflect_callable), "callable attribute missing")


const function cube(x: int) -> int:
    let sq = square(x)
    return sq * x

const SQUARE_5: int = square(5)
const CUBE_3: int = cube(3)


function test_const_function() -> int:
    if SQUARE_5 != 25:
        return 701
    if CUBE_3 != 27:
        return 702
    return 0

# ---------------------------------------------------------------------------
# 13  Type-level dispatch — when with field.type comparison
# ---------------------------------------------------------------------------

function typed_sizes[T]() -> ptr_uint:
    var total: ptr_uint = 0
    inline for field in fields_of (T):
        when field.type == float:
            true:
                total = total + 4z
        when field.type == uint:
            true:
                total = total + 4z
        when field.type == ushort:
            true:
                total = total + 2z
        when field.type == ubyte:
            true:
                total = total + 1z
        when field.type == byte:
            true:
                total = total + 1z
    return total


function test_type_dispatch() -> int:
    let cs = typed_sizes[CompactHeader]()
    if cs != 4z:
        return 801
    return 0

# ---------------------------------------------------------------------------
# 14  field.type in type position — per-field hook dispatch + reflective format
# ---------------------------------------------------------------------------

# Reads each field through its own `field.type` *in type position*
# (`const_ptr[field.type]`) and dispatches the canonical `equal` hook per field
# (`equal[field.type]`) — content-correct, unlike the raw byte compare in
# section 7. `import std.hash` supplies the primitive hooks. This is the same
# upgrade std.hash.equal_struct / hash_struct / order_struct now use.
function reflective_equal[T](a: const_ptr[T], b: const_ptr[T]) -> bool:
    inline for field in fields_of (T):
        let offset = offset_of (T, field)
        unsafe:
            let pa = const_ptr[field.type]<-(ptr[ubyte]<-a + offset)
            let pb = const_ptr[field.type]<-(ptr[ubyte]<-b + offset)
            if not equal[field.type](pa, pb):
                return false
    return true


# `when T == int` dispatches on a bare type parameter at compile time.
function type_code[T]() -> int:
    when T == int:
        true:
            return 1
    when T == float:
        true:
            return 2
    return 0


function test_reflective_equal() -> int:
    let a = Vec3(x = 1.0, y = 2.0, z = 3.0)
    let b = Vec3(x = 1.0, y = 2.0, z = 3.0)
    let c = Vec3(x = 9.0, y = 2.0, z = 3.0)
    if not reflective_equal[Vec3](const_ptr_of(a), const_ptr_of(b)):
        return 901
    if reflective_equal[Vec3](const_ptr_of(a), const_ptr_of(c)):
        return 902
    return 0


function test_bare_type_dispatch() -> int:
    if type_code[int]() != 1:
        return 903
    if type_code[float]() != 2:
        return 904
    if type_code[bool]() != 0:
        return 905
    return 0


# std.fmt.format_value[T] reflectively renders a struct as `{ field = value, ... }`.
function test_format_value() -> int:
    var s = string.String.create()
    defer: s.release()
    let v = Vec3(x = 1.0, y = 2.0, z = 3.0)
    fmt.format_value[Vec3](ref_of(s), const_ptr_of(v))
    if s.len() == 0z:
        return 906
    return 0

# ---------------------------------------------------------------------------
# 14b  Attribute reflection and filtered attributes_of
# ---------------------------------------------------------------------------

function test_attribute_reflection() -> int:
    var decl_attrs: int = 0
    inline for attr in attributes_of (Vec3):
        decl_attrs += 1
    var tagged: int = 0
    inline for attr in attributes_of (Vec3, reflect_tag):
        tagged += 1
    if decl_attrs < 2:
        return 950
    if tagged != 1:
        return 951
    if FIELD_TAG != "x":
        return 952
    return 0

# ---------------------------------------------------------------------------
# 15  MAIN
# ---------------------------------------------------------------------------

function main() -> int:
    var code: int = 0

    code = test_when_true()
    if code != 0:
        return code
    code = test_when_false()
    if code != 0:
        return code
    code = test_when_chain()
    if code != 0:
        return code
    code = test_when_and_or()
    if code != 0:
        return code
    code = test_when_not()
    if code != 0:
        return code

    code = test_sizeof_literal()
    if code != 0:
        return code
    code = test_sizeof_ptr_void()
    if code != 0:
        return code
    code = test_sizeof_nullable()
    if code != 0:
        return code
    let _ = test_sizeof_field_type[Vec3]()
    let _ = test_sizeof_generic[uint]()
    code = test_alignof_literal()
    if code != 0:
        return code

    code = test_offsetof_literal()
    if code != 0:
        return code
    code = test_offsetof_packed()
    if code != 0:
        return code
    let _ = test_offsetof_inline_for[Vec3]()
    let _ = test_offsetof_generic[Entity]()

    let nf = count_fields[Entity]()
    let nm = first_field_name[Vec3]()

    code = test_hash_equal()
    if code != 0:
        return code

    code = test_serialize_pod()
    if code != 0:
        return code
    code = test_serialize_nested()
    if code != 0:
        return code
    code = test_serialize_writer_reader()
    if code != 0:
        return code
    code = test_serialize_too_short()
    if code != 0:
        return code

    let _ = test_inline_for_if[Entity]()
    code = test_double_inline_for()
    if code != 0:
        return code

    let _ = test_alignof_field[CompactHeader]()

    var ts = TaggedStruct(data = 0u)
    let _ = reflect_constrained[TaggedStruct](ref_of(ts))
    let _ = test_nullable_ptr()
    let _ = test_zero_and_reflect[Vec3]()
    let _ = first_field_offset[CompactHeader]()

    code = test_const_function()
    if code != 0:
        return code

    code = test_type_dispatch()
    if code != 0:
        return code

    code = test_reflective_equal()
    if code != 0:
        return code
    code = test_bare_type_dispatch()
    if code != 0:
        return code
    code = test_format_value()
    if code != 0:
        return code
    code = test_attribute_reflection()
    if code != 0:
        return code

    return 0
