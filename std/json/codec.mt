## Typed JSON encode/decode with explicit composable codecs and reflection.
##
## Built on `std.json.strict` with policy/error-path controls.
##
## Contract summary:
## - `Codec[T]` is an explicit, composable codec.  Primitives, owned
##   `string.String`, `Option[T]`, `vec.Vec[T]` and struct codecs compose;
##   enum and tagged-variant helpers use `members_of` reflection, and custom
##   codecs plug in through the same callback contract.
## - Struct codecs reflect over `fields_of(T)` in declaration order and use
##   `offset_of` for field access.  Field specs configure JSON rename, skipped
##   encode/decode fields, defaults for missing fields, and unknown/missing
##   policies.
## - Decoded values own fresh copies of all text and collections independent of
##   the parsed JSON input.  Call `codec.release_value(ref_of(value))` when done.
##   Codec contexts are reference counted; builders retain inner codecs, so
##   callers release the codecs and field specs they created.
## - Decode errors carry a deterministic path (`$`, `.name`, `[index]`,
##   bracket-quoted non-identifier keys) and an `ErrorKind`.  Decoding cleans up
##   every value allocated before a failure and leaves the destination storage
##   zeroed; encoding releases partially built values on failure.
## - Numeric decoding is strict about JSON kinds and checks target ranges.
##   Floats must be finite; doubles accept JSON floats and exact-safe JSON
##   integers (|n| <= 2^53), and re-encoding preserves float kind and -0.0 via
##   `std.json.strict`.
## - Tagged variants use the fixed adjacent JSON shape
##   `{"payload": <arm payload>, "tag": "<arm tag>"}`.  Unknown top-level keys,
##   missing tag/payload and unknown tags are rejected by the dispatcher.
##
## Compiler reflection note: compile-time `when` type comparisons resolve
## primitive, named/imported, and constructed generic type identities; this
## module still composes explicit codecs and uses reflection for struct layout
## and enum members rather than runtime type dispatch.  See
## `docs/typed-json.md`.

import std.cstring as cstring
import std.fmt as fmt
import std.json.strict as strict
import std.mem.heap as heap
import std.string as string
import std.vec as vec

public enum ErrorKind: int
    type_mismatch = 0
    missing_field = 1
    unknown_field = 2
    unknown_enum_member = 3
    unknown_variant_tag = 4
    out_of_range = 5
    invalid_value = 6
    invalid_config = 7
    json_syntax = 8
    json_invalid_utf8 = 9
    json_duplicate_key = 10
    json_number_out_of_range = 11
    json_limit = 12
    json_quota = 13
    non_finite = 14

public struct Error:
    kind: ErrorKind
    path: string.String
    message: string.String
    line: ptr_uint
    column: ptr_uint
    offset: ptr_uint


extending Error:
    public editable function release() -> void:
        this.path.release()
        this.message.release()


public function error_at(kind: ErrorKind, path: str, message: str) -> Error:
    return Error(
        kind = kind,
        path = string.String.from_str(path),
        message = string.String.from_str(message),
        line = 0,
        column = 0,
        offset = 0,
    )


function owned_error_at(kind: ErrorKind, path: str, message: string.String) -> Error:
    return Error(
        kind = kind,
        path = string.String.from_str(path),
        message = move_value(message),
        line = 0,
        column = 0,
        offset = 0,
    )


function error_with_name(kind: ErrorKind, path: str, prefix: str, name: str) -> Error:
    var message = string.String.from_str(prefix)
    message.append(name)
    return owned_error_at(kind, path, move_value(message))


function map_strict_kind(kind: strict.ErrorKind) -> ErrorKind:
    match kind:
        strict.ErrorKind.syntax:
            return ErrorKind.json_syntax
        strict.ErrorKind.invalid_utf8:
            return ErrorKind.json_invalid_utf8
        strict.ErrorKind.duplicate_key:
            return ErrorKind.json_duplicate_key
        strict.ErrorKind.number_out_of_range:
            return ErrorKind.json_number_out_of_range
        strict.ErrorKind.limit:
            return ErrorKind.json_limit
        strict.ErrorKind.quota:
            return ErrorKind.json_quota
        strict.ErrorKind.non_finite:
            return ErrorKind.non_finite
        _:
            return ErrorKind.json_syntax


function map_strict_error(raw_error: strict.Error, path: str) -> Error:
    let kind = map_strict_kind(raw_error.kind)
    let line = raw_error.line
    let column = raw_error.column
    let offset = raw_error.offset
    var text = string.String.from_str(raw_error.message.as_str())
    var released = raw_error
    released.release()
    return Error(
        kind = kind,
        path = string.String.from_str(path),
        message = move_value(text),
        line = line,
        column = column,
        offset = offset,
    )

# ── Paths ───────────────────────────────────────────────────────────────────

function is_identifier_key(key: str) -> bool:
    if key.len == 0:
        return false
    let first = key.byte_at(0)
    let first_ok = (
        (first >= 65 and first <= 90)
        or (first >= 97 and first <= 122)
        or first == 95
    )
    if not first_ok:
        return false
    var index: ptr_uint = 1
    while index < key.len:
        let byte_value = key.byte_at(index)
        let ok = (
            (byte_value >= 65 and byte_value <= 90)
            or (byte_value >= 97 and byte_value <= 122)
            or (byte_value >= 48 and byte_value <= 57)
            or byte_value == 95
        )
        if not ok:
            return false
        index += 1
    return true


function hex_digit_byte(value: ubyte) -> ubyte:
    if value < 10:
        return ubyte<-(48 + value)
    return ubyte<-(87 + value)


function append_quoted_path_key(output: ref[string.String], key: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < key.len:
        let byte_value = key.byte_at(index)
        if byte_value == 34:
            output.append("\\\"")
        else if byte_value == 92:
            output.append("\\\\")
        else if byte_value == 10:
            output.append("\\n")
        else if byte_value == 13:
            output.append("\\r")
        else if byte_value == 9:
            output.append("\\t")
        else if byte_value < 0x20:
            output.append("\\u00")
            output.push_byte(hex_digit_byte(byte_value >> 4))
            output.push_byte(hex_digit_byte(byte_value & 0x0F))
        else:
            output.push_byte(byte_value)
        index += 1
    output.push_byte(34)


public function field_path(base: str, key: str) -> string.String:
    var result = string.String.from_str(base)
    if is_identifier_key(key):
        result.push_byte(46)
        result.append(key)
    else:
        result.push_byte(91)
        append_quoted_path_key(ref_of(result), key)
        result.push_byte(93)
    return result


public function index_path(base: str, index: ptr_uint) -> string.String:
    var result = string.String.from_str(base)
    result.push_byte(91)
    fmt.append_ptr_uint(ref_of(result), index)
    result.push_byte(93)
    return result

# ── Callback contract and codec value ───────────────────────────────────────

public type EncodeFn = fn(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]

public type DecodeFn = fn(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]

public type ReleaseValueFn = fn(value: ptr[void], context: ptr[void]?) -> void
public type RetainContextFn = fn(context: ptr[void]) -> void
public type ReleaseContextFn = fn(context: ptr[void]) -> void


## Per-type identity token: each specialization has its own C address, which
## struct-codec building compares against reflected `field.type` specializations.
function codec_type_tag[T]() -> int:
    return 0


function noop_retain_context(context: ptr[void]) -> void:
    let _ = context


function noop_release_context(context: ptr[void]) -> void:
    let _ = context


function noop_release_value(value: ptr[void], context: ptr[void]?) -> void:
    let _ = value
    let _ = context


struct DynCodec:
    encode_fn: EncodeFn
    decode_fn: DecodeFn
    release_fn: ReleaseValueFn
    context: ptr[void]?
    retain_fn: RetainContextFn
    release_context_fn: ReleaseContextFn
    type_tag: fn() -> int


function dyn_retain(codec: DynCodec) -> void:
    let context = codec.context else:
        return
    codec.retain_fn(context)


function dyn_release(codec: DynCodec) -> void:
    let context = codec.context else:
        return
    codec.release_context_fn(context)


function stateless_dyn(
    encode_fn: EncodeFn,
    decode_fn: DecodeFn,
    release_fn: ReleaseValueFn,
    type_tag: fn() -> int,
) -> DynCodec:
    return DynCodec(
        encode_fn = encode_fn,
        decode_fn = decode_fn,
        release_fn = release_fn,
        context = null,
        retain_fn = noop_retain_context,
        release_context_fn = noop_release_context,
        type_tag = type_tag,
    )

public struct Codec[T]:
    private dyn: DynCodec


extending Codec[T]:
    public function encode(value: const_ptr[T]) -> Result[strict.Value, Error]:
        return this.encode_at(value, "$")

    public function encode_at(value: const_ptr[T], path: str) -> Result[strict.Value, Error]:
        return this.dyn.encode_fn(unsafe: const_ptr[void]<-value, path, this.dyn.context)

    public function decode(value: const_ptr[strict.Value]) -> Result[T, Error]:
        return this.decode_at(value, "$")

    public function decode_at(value: const_ptr[strict.Value], path: str) -> Result[T, Error]:
        var result = zero[T]
        match this.dyn.decode_fn(value, path, unsafe: ptr[void]<-ptr_of(result), this.dyn.context):
            Option.none:
                return Result[T, Error].success(value = move_value(result))
            Option.some as failure:
                return Result[T, Error].failure(error = failure.value)

    public function encode_text(value: const_ptr[T]) -> Result[string.String, Error]:
        return this.encode_text_with_limits(value, strict.default_limits())

    public function encode_text_with_limits(
        value: const_ptr[T],
        limits: strict.Limits,
    ) -> Result[string.String, Error]:
        match this.encode(value):
            Result.failure as failure:
                return Result[string.String, Error].failure(error = failure.error)
            Result.success as payload:
                var json_value = payload.value
                defer: json_value.release()
                match strict.render_with_limits(json_value, limits):
                    Result.failure as failure:
                        return Result[string.String, Error].failure(
                            error = map_strict_error(failure.error, "$"),
                        )
                    Result.success as rendered:
                        return Result[string.String, Error].success(value = rendered.value)

    public function decode_text(text_value: str) -> Result[T, Error]:
        return this.decode_text_with_limits(text_value, strict.default_limits())

    public function decode_text_with_limits(
        text_value: str,
        limits: strict.Limits,
    ) -> Result[T, Error]:
        match strict.parse_with_limits(text_value, limits):
            Result.failure as failure:
                return Result[T, Error].failure(
                    error = map_strict_error(failure.error, "$"),
                )
            Result.success as payload:
                var json_value = payload.value
                defer: json_value.release()
                return this.decode(const_ptr_of(json_value))

    public editable function release_value(value: ref[T]) -> void:
        this.dyn.release_fn(unsafe: ptr[void]<-ptr_of(value), this.dyn.context)

    public editable function retain() -> void:
        dyn_retain(this.dyn)

    public editable function release() -> void:
        let context = this.dyn.context else:
            return
        this.dyn.release_context_fn(context)
        this.dyn.context = null


public function make_codec[T](
    encode_fn: EncodeFn,
    decode_fn: DecodeFn,
    release_fn: ReleaseValueFn,
    context: ptr[void]?,
    retain_fn: RetainContextFn,
    release_context_fn: ReleaseContextFn,
) -> Codec[T]:
    return Codec[T](dyn = DynCodec(
        encode_fn = encode_fn,
        decode_fn = decode_fn,
        release_fn = release_fn,
        context = context,
        retain_fn = retain_fn,
        release_context_fn = release_context_fn,
        type_tag = codec_type_tag[T],
    ))


public function stateless_codec[T](
    encode_fn: EncodeFn,
    decode_fn: DecodeFn,
    release_fn: ReleaseValueFn,
) -> Codec[T]:
    return Codec[T](dyn = stateless_dyn(encode_fn, decode_fn, release_fn, codec_type_tag[T]))

# ── Common value helpers ────────────────────────────────────────────────────

function raw_string_view(value: string.String) -> str:
    let data = value.data
    if data == null or value.len == 0:
        return ""
    return unsafe: str(data = ptr[char]<-data, len = value.len)


function double_bits(value: double) -> ulong:
    return unsafe: reinterpret[ulong](value)


function double_is_finite(value: double) -> bool:
    let bits = double_bits(value)
    return (bits & 0x7FF0000000000000ul) != 0x7FF0000000000000ul

# ── Booleans and strings ────────────────────────────────────────────────────

function encode_bool_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let _ = path
    let _ = context
    let decoded = unsafe: read(const_ptr[bool]<-value)
    return Result[strict.Value, Error].success(value = strict.make_bool(decoded))


function decode_bool_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.bool_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON boolean",
        ))
    unsafe: read(ptr[bool]<-dest) = json_value.bool_value
    return Option[Error].none()


public function bool_codec() -> Codec[bool]:
    return stateless_codec[bool](encode_bool_value, decode_bool_value, noop_release_value)


function encode_string_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let _ = context
    let text = unsafe: read(const_ptr[string.String]<-value)
    let raw = raw_string_view(text)
    if not raw.is_valid_utf8():
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.json_invalid_utf8,
            path,
            "cannot encode invalid UTF-8 string",
        ))
    return Result[strict.Value, Error].success(value = strict.make_string_copy(raw))


function decode_string_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.string_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON string",
        ))
    let raw = raw_string_view(json_value.string_value)
    if not raw.is_valid_utf8():
        return Option[Error].some(value = error_at(
            ErrorKind.json_invalid_utf8,
            path,
            "input JSON string is not valid UTF-8",
        ))
    unsafe: read(ptr[string.String]<-dest) = string.String.from_str(raw)
    return Option[Error].none()


function release_string_value(value: ptr[void], context: ptr[void]?) -> void:
    let _ = context
    let text = unsafe: ptr[string.String]<-value
    unsafe: read(text).release()
    cstring.set_bytes(value, 0, size_of (string.String))


public function string_codec() -> Codec[string.String]:
    return stateless_codec[string.String](
        encode_string_value,
        decode_string_value,
        release_string_value,
    )

# ── Integers and doubles ────────────────────────────────────────────────────

function encode_long_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let _ = path
    let _ = context
    return Result[strict.Value, Error].success(value = strict.make_int(
        unsafe: read(const_ptr[long]<-value),
    ))


function decode_long_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.int_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON integer",
        ))
    unsafe: read(ptr[long]<-dest) = json_value.int_value
    return Option[Error].none()


function encode_int_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let _ = path
    let _ = context
    let decoded = unsafe: read(const_ptr[int]<-value)
    return Result[strict.Value, Error].success(value = strict.make_int(long<-decoded))


function decode_int_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.int_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON integer",
        ))
    let raw = json_value.int_value
    if raw < -2147483648l or raw > 2147483647l:
        return Option[Error].some(value = error_at(
            ErrorKind.out_of_range,
            path,
            "integer is outside the 32-bit signed range",
        ))
    unsafe: read(ptr[int]<-dest) = int<-raw
    return Option[Error].none()


function encode_uint_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let _ = path
    let _ = context
    let decoded = unsafe: read(const_ptr[uint]<-value)
    return Result[strict.Value, Error].success(value = strict.make_int(long<-decoded))


function decode_uint_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.int_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON integer",
        ))
    let raw = json_value.int_value
    if raw < 0l or raw > 4294967295l:
        return Option[Error].some(value = error_at(
            ErrorKind.out_of_range,
            path,
            "integer is outside the 32-bit unsigned range",
        ))
    unsafe: read(ptr[uint]<-dest) = uint<-raw
    return Option[Error].none()


struct RangeContext:
    references: ptr_uint
    min_value: long
    max_value: long


function range_retain_context(context: ptr[void]) -> void:
    let ctx = unsafe: ptr[RangeContext]<-context
    unsafe: read(ctx).references += 1


function range_release_context(context: ptr[void]) -> void:
    let ctx = unsafe: ptr[RangeContext]<-context
    unsafe: read(ctx).references -= 1
    if unsafe: read(ctx).references == 0:
        heap.release[RangeContext](ctx)


function encode_bounded_long_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let raw_context = context else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "bounded codec context is missing",
        ))
    let ctx = unsafe: ptr[RangeContext]<-raw_context
    let decoded = unsafe: read(const_ptr[long]<-value)
    let min_value = unsafe: read(ctx).min_value
    let max_value = unsafe: read(ctx).max_value
    if decoded < min_value or decoded > max_value:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.out_of_range,
            path,
            "integer is outside the configured range",
        ))
    return Result[strict.Value, Error].success(value = strict.make_int(decoded))


function decode_bounded_long_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let raw_context = context else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "bounded codec context is missing",
        ))
    let ctx = unsafe: ptr[RangeContext]<-raw_context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.int_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON integer",
        ))
    let raw = json_value.int_value
    let min_value = unsafe: read(ctx).min_value
    let max_value = unsafe: read(ctx).max_value
    if raw < min_value or raw > max_value:
        return Option[Error].some(value = error_at(
            ErrorKind.out_of_range,
            path,
            "integer is outside the configured range",
        ))
    unsafe: read(ptr[long]<-dest) = raw
    return Option[Error].none()


function encode_double_value(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let _ = context
    let decoded = unsafe: read(const_ptr[double]<-value)
    if not double_is_finite(decoded):
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.non_finite,
            path,
            "non-finite double cannot be encoded",
        ))
    return Result[strict.Value, Error].success(value = strict.make_float(decoded))


function decode_double_value(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind == strict.Kind.float_:
        let raw = json_value.float_value
        if not double_is_finite(raw):
            return Option[Error].some(value = error_at(
                ErrorKind.non_finite,
                path,
                "input double is not finite",
            ))
        unsafe: read(ptr[double]<-dest) = raw
        return Option[Error].none()
    if json_value.kind == strict.Kind.int_:
        let integer = json_value.int_value
        let limit: long = 9007199254740992l
        if integer < -limit or integer > limit:
            return Option[Error].some(value = error_at(
                ErrorKind.out_of_range,
                path,
                "integer magnitude exceeds exact double range",
            ))
        unsafe: read(ptr[double]<-dest) = double<-integer
        return Option[Error].none()
    return Option[Error].some(value = error_at(
        ErrorKind.type_mismatch,
        path,
        "expected JSON number",
    ))


public function long_codec() -> Codec[long]:
    return stateless_codec[long](encode_long_value, decode_long_value, noop_release_value)


public function int_codec() -> Codec[int]:
    return stateless_codec[int](encode_int_value, decode_int_value, noop_release_value)


public function uint_codec() -> Codec[uint]:
    return stateless_codec[uint](encode_uint_value, decode_uint_value, noop_release_value)


public function double_codec() -> Codec[double]:
    return stateless_codec[double](encode_double_value, decode_double_value, noop_release_value)


public function bounded_long_codec(min_value: long, max_value: long) -> Result[Codec[long], Error]:
    if min_value > max_value:
        return Result[Codec[long], Error].failure(error = error_at(
            ErrorKind.invalid_config,
            "$",
            "bounded_long_codec minimum exceeds maximum",
        ))
    let ctx = heap.must_alloc[RangeContext](1)
    read(ctx).references = 1
    read(ctx).min_value = min_value
    read(ctx).max_value = max_value
    return Result[Codec[long], Error].success(value = Codec[long](dyn = DynCodec(
        encode_fn = encode_bounded_long_value,
        decode_fn = decode_bounded_long_value,
        release_fn = noop_release_value,
        context = heap.own_to_ptr(ctx),
        retain_fn = range_retain_context,
        release_context_fn = range_release_context,
        type_tag = codec_type_tag[long],
    )))

# ── Option[T] ───────────────────────────────────────────────────────────────


struct OptionContext[T]:
    references: ptr_uint
    inner: DynCodec


function option_retain_context[T](context: ptr[void]) -> void:
    let ctx = unsafe: ptr[OptionContext[T]]<-context
    unsafe: read(ctx).references += 1


function option_release_context[T](context: ptr[void]) -> void:
    let ctx = unsafe: ptr[OptionContext[T]]<-context
    unsafe: read(ctx).references -= 1
    if unsafe: read(ctx).references == 0:
        let inner = unsafe: read(ctx).inner
        dyn_release(inner)
        heap.release[OptionContext[T]](ctx)


function option_encode[T](
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let raw_context = context else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "option codec context is missing",
        ))
    let ctx = unsafe: ptr[OptionContext[T]]<-raw_context
    let inner = unsafe: read(ctx).inner
    match unsafe: read(const_ptr[Option[T]]<-value):
        Option.some as payload:
            return inner.encode_fn(
                unsafe: const_ptr[void]<-const_ptr_of(payload.value),
                path,
                inner.context,
            )
        Option.none:
            return Result[strict.Value, Error].success(value = strict.make_null())


function option_decode[T](
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let raw_context = context else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "option codec context is missing",
        ))
    let ctx = unsafe: ptr[OptionContext[T]]<-raw_context
    let inner = unsafe: read(ctx).inner
    let json_value = unsafe: read(value)
    if json_value.kind == strict.Kind.null_:
        unsafe: read(ptr[Option[T]]<-dest) = Option[T].none
        return Option[Error].none()
    var inner_value = zero[T]
    match inner.decode_fn(
        value,
        path,
        unsafe: ptr[void]<-ptr_of(inner_value),
        inner.context,
    ):
        Option.some as failure:
            return Option[Error].some(value = failure.value)
        Option.none:
            unsafe: read(ptr[Option[T]]<-dest) = Option[T].some(value = move_value(inner_value))
            return Option[Error].none()


function option_release[T](value: ptr[void], context: ptr[void]?) -> void:
    let raw_context = context else:
        return
    let ctx = unsafe: ptr[OptionContext[T]]<-raw_context
    let inner = unsafe: read(ctx).inner
    match unsafe: read(ptr[Option[T]]<-value):
        Option.some as payload:
            inner.release_fn(
                unsafe: ptr[void]<-ptr_of(payload.value),
                inner.context,
            )
        Option.none:
            pass
    cstring.set_bytes(value, 0, size_of (Option[T]))


public function option_codec[T](inner: Codec[T]) -> Codec[Option[T]]:
    let ctx = heap.must_alloc[OptionContext[T]](1)
    read(ctx).references = 1
    read(ctx).inner = inner.dyn
    dyn_retain(inner.dyn)
    return Codec[Option[T]](dyn = DynCodec(
        encode_fn = option_encode[T],
        decode_fn = option_decode[T],
        release_fn = option_release[T],
        context = heap.own_to_ptr(ctx),
        retain_fn = option_retain_context[T],
        release_context_fn = option_release_context[T],
        type_tag = codec_type_tag[Option[T]],
    ))

# ── vec.Vec[T] ──────────────────────────────────────────────────────────────


struct VecContext[T]:
    references: ptr_uint
    inner: DynCodec


function vec_retain_context[T](context: ptr[void]) -> void:
    let ctx = unsafe: ptr[VecContext[T]]<-context
    unsafe: read(ctx).references += 1


function vec_release_context[T](context: ptr[void]) -> void:
    let ctx = unsafe: ptr[VecContext[T]]<-context
    unsafe: read(ctx).references -= 1
    if unsafe: read(ctx).references == 0:
        let inner = unsafe: read(ctx).inner
        dyn_release(inner)
        heap.release[VecContext[T]](ctx)


function vec_encode[T](
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let raw_context = context else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "collection codec context is missing",
        ))
    let ctx = unsafe: ptr[VecContext[T]]<-raw_context
    let inner = unsafe: read(ctx).inner
    let values = unsafe: read(const_ptr[vec.Vec[T]]<-value)
    var result = strict.make_array()
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        var child_path = index_path(path, index)
        match inner.encode_fn(
            unsafe: const_ptr[void]<-item,
            child_path.as_str(),
            inner.context,
        ):
            Result.success as encoded:
                child_path.release()
                result.push(encoded.value)
            Result.failure as failure:
                child_path.release()
                result.release()
                return Result[strict.Value, Error].failure(error = failure.error)
        index += 1
    return Result[strict.Value, Error].success(value = move_value(result))


function decode_vec_cleanup[T](values: ref[vec.Vec[T]], inner: DynCodec) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        inner.release_fn(unsafe: ptr[void]<-item, inner.context)
        index += 1
    values.release()


function vec_decode[T](
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let raw_context = context else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "collection codec context is missing",
        ))
    let ctx = unsafe: ptr[VecContext[T]]<-raw_context
    let inner = unsafe: read(ctx).inner
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.array_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON array",
        ))
    var result = vec.Vec[T].create()
    var index: ptr_uint = 0
    while index < json_value.array_values.len():
        let item = json_value.array_values.get(index) else:
            break
        var child_path = index_path(path, index)
        var element = zero[T]
        match inner.decode_fn(
            item,
            child_path.as_str(),
            unsafe: ptr[void]<-ptr_of(element),
            inner.context,
        ):
            Option.some as failure:
                child_path.release()
                decode_vec_cleanup[T](ref_of(result), inner)
                return Option[Error].some(value = failure.value)
            Option.none:
                child_path.release()
                result.push(move_value(element))
        index += 1
    unsafe: read(ptr[vec.Vec[T]]<-dest) = move_value(result)
    return Option[Error].none()


function vec_release[T](value: ptr[void], context: ptr[void]?) -> void:
    let raw_context = context else:
        return
    let ctx = unsafe: ptr[VecContext[T]]<-raw_context
    let inner = unsafe: read(ctx).inner
    let vec_ptr = unsafe: ptr[vec.Vec[T]]<-value
    var stored = unsafe: read(vec_ptr)
    decode_vec_cleanup[T](ref_of(stored), inner)
    cstring.set_bytes(value, 0, size_of (vec.Vec[T]))


public function vec_codec[T](inner: Codec[T]) -> Codec[vec.Vec[T]]:
    let ctx = heap.must_alloc[VecContext[T]](1)
    read(ctx).references = 1
    read(ctx).inner = inner.dyn
    dyn_retain(inner.dyn)
    return Codec[vec.Vec[T]](dyn = DynCodec(
        encode_fn = vec_encode[T],
        decode_fn = vec_decode[T],
        release_fn = vec_release[T],
        context = heap.own_to_ptr(ctx),
        retain_fn = vec_retain_context[T],
        release_context_fn = vec_release_context[T],
        type_tag = codec_type_tag[vec.Vec[T]],
    ))

# ── Struct codecs using compile-time field reflection ───────────────────────

public enum UnknownFieldsPolicy: int
    reject = 0
    ignore = 1

public enum MissingFieldsPolicy: int
    error = 0
    zero = 1

public struct StructOptions:
    unknown_fields: UnknownFieldsPolicy
    missing_fields: MissingFieldsPolicy


public function default_struct_options() -> StructOptions:
    return StructOptions(
        unknown_fields = UnknownFieldsPolicy.reject,
        missing_fields = MissingFieldsPolicy.error,
    )

public struct FieldSpec:
    private name: string.String
    private json_name: string.String
    private skip_encode: bool
    private skip_decode: bool
    private has_default: bool
    private default_json: strict.Value
    private codec: DynCodec


extending FieldSpec:
    public editable function renamed(json_name: str) -> void:
        this.json_name.clear()
        this.json_name.append(json_name)

    public editable function skipped() -> void:
        this.skip_encode = true
        this.skip_decode = true

    public editable function skip_encoding() -> void:
        this.skip_encode = true

    public editable function skip_decoding() -> void:
        this.skip_decode = true

    public editable function with_default(value: const_ptr[strict.Value]) -> void:
        this.default_json.release()
        this.default_json = unsafe: read(value).clone()
        this.has_default = true

    public editable function release() -> void:
        this.name.release()
        this.json_name.release()
        this.default_json.release()
        dyn_release(this.codec)


public function field[T](name: str, codec: Codec[T]) -> FieldSpec:
    var spec = FieldSpec(
        name = string.String.from_str(name),
        json_name = string.String.from_str(name),
        skip_encode = false,
        skip_decode = false,
        has_default = false,
        default_json = strict.make_null(),
        codec = codec.dyn,
    )
    dyn_retain(codec.dyn)
    return move_value(spec)


public function release_fields(fields: ref[vec.Vec[FieldSpec]]) -> void:
    var index: ptr_uint = 0
    while index < fields.len():
        let item = fields.get(index) else:
            break
        unsafe: read(item).release()
        index += 1
    fields.release()


struct FieldRuntime:
    json_name: string.String
    offset: ptr_uint
    skip_encode: bool
    skip_decode: bool
    has_default: bool
    default_json: strict.Value
    codec: DynCodec


struct StructContext:
    references: ptr_uint
    options: StructOptions
    fields: vec.Vec[FieldRuntime]


function struct_retain_context(context: ptr[void]) -> void:
    let ctx = unsafe: ptr[StructContext]<-context
    unsafe: read(ctx).references += 1


function struct_release_context(context: ptr[void]) -> void:
    let ctx = unsafe: ptr[StructContext]<-context
    unsafe: read(ctx).references -= 1
    if unsafe: read(ctx).references == 0:
        var fields = unsafe: read(ctx).fields
        var index: ptr_uint = 0
        while index < fields.len():
            let item = fields.get(index) else:
                break
            unsafe:
                read(item).json_name.release()
                read(item).default_json.release()
                dyn_release(read(item).codec)
            index += 1
        fields.release()
        heap.release[StructContext](ctx)


function find_field_spec_index(specs: const_span[FieldSpec], name: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < specs.len:
        let spec = unsafe: read(specs.data + index)
        if spec.name.as_str().equal(name):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none()


function struct_has_known_key(fields: vec.Vec[FieldRuntime], key: str) -> bool:
    var index: ptr_uint = 0
    while index < fields.len():
        let item = fields.get(index) else:
            return false
        if unsafe: read(item).json_name.as_str().equal(key):
            return true
        index += 1
    return false


struct FieldDecodeOutcome:
    error: Option[Error]
    initialized: bool


function decode_field_default(
    field: FieldRuntime,
    child_path: str,
    field_ptr: ptr[void],
) -> FieldDecodeOutcome:
    match field.codec.decode_fn(
        const_ptr_of(field.default_json),
        child_path,
        field_ptr,
        field.codec.context,
    ):
        Option.none:
            return FieldDecodeOutcome(error = Option[Error].none(), initialized = true)
        Option.some as failure:
            return FieldDecodeOutcome(error = Option[Error].some(value = failure.value), initialized = false)


function decode_struct_field(
    field: FieldRuntime,
    json_object: strict.Value,
    child_path: str,
    field_ptr: ptr[void],
    missing_policy: MissingFieldsPolicy,
) -> FieldDecodeOutcome:
    let entry = json_object.get(field.json_name.as_str()) else:
        if field.has_default:
            return decode_field_default(field, child_path, field_ptr)
        if missing_policy == MissingFieldsPolicy.zero:
            return FieldDecodeOutcome(error = Option[Error].none(), initialized = false)
        return FieldDecodeOutcome(
            error = Option[Error].some(value = error_at(
                ErrorKind.missing_field,
                child_path,
                "required field is missing",
            )),
            initialized = false,
        )
    match field.codec.decode_fn(
        entry,
        child_path,
        field_ptr,
        field.codec.context,
    ):
        Option.none:
            return FieldDecodeOutcome(error = Option[Error].none(), initialized = true)
        Option.some as failure:
            return FieldDecodeOutcome(error = Option[Error].some(value = failure.value), initialized = false)


function decode_struct_field_with_default(
    field: FieldRuntime,
    child_path: str,
    field_ptr: ptr[void],
) -> FieldDecodeOutcome:
    if field.has_default:
        return decode_field_default(field, child_path, field_ptr)
    return FieldDecodeOutcome(error = Option[Error].none(), initialized = false)


function cleanup_decoded_fields(
    dest: ptr[void],
    fields: vec.Vec[FieldRuntime],
    decoded: vec.Vec[bool],
) -> void:
    var index: ptr_uint = 0
    while index < fields.len():
        let decoded_flag = decoded.get(index) else:
            break
        if unsafe: read(decoded_flag):
            let item = fields.get(index) else:
                break
            let field = unsafe: read(item)
            let field_ptr = unsafe: ptr[void]<-(ptr[ubyte]<-dest + field.offset)
            field.codec.release_fn(field_ptr, field.codec.context)
        index += 1


function struct_encode[T](
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let raw_context = context else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "struct codec context is missing",
        ))
    let ctx = unsafe: ptr[StructContext]<-raw_context
    let fields = unsafe: read(ctx).fields
    var result = strict.make_object()
    var index: ptr_uint = 0
    while index < fields.len():
        let item = fields.get(index) else:
            break
        let field = unsafe: read(item)
        if not field.skip_encode:
            var child_path = field_path(path, field.json_name.as_str())
            let field_ptr = unsafe: const_ptr[void]<-(ptr[ubyte]<-value + field.offset)
            match field.codec.encode_fn(field_ptr, child_path.as_str(), field.codec.context):
                Result.success as encoded:
                    child_path.release()
                    result.set(field.json_name.as_str(), encoded.value)
                Result.failure as failure:
                    child_path.release()
                    result.release()
                    return Result[strict.Value, Error].failure(error = failure.error)
        index += 1
    return Result[strict.Value, Error].success(value = move_value(result))


function struct_decode[T](
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let raw_context = context else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "struct codec context is missing",
        ))
    let ctx = unsafe: ptr[StructContext]<-raw_context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.object_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON object",
        ))
    cstring.set_bytes(dest, 0, size_of (T))
    let fields = unsafe: read(ctx).fields
    let options = unsafe: read(ctx).options
    if options.unknown_fields == UnknownFieldsPolicy.reject:
        var entry_index: ptr_uint = 0
        while entry_index < json_value.object_entries.len():
            let entry = json_value.object_entries.get(entry_index) else:
                break
            let key = unsafe: read(entry).key.as_str()
            if not struct_has_known_key(fields, key):
                var child_path = field_path(path, key)
                let failure = error_at(
                    ErrorKind.unknown_field,
                    child_path.as_str(),
                    "unknown field",
                )
                child_path.release()
                return Option[Error].some(value = failure)
            entry_index += 1

    var decoded = vec.Vec[bool].with_capacity(fields.len())
    var init_index: ptr_uint = 0
    while init_index < fields.len():
        decoded.push(false)
        init_index += 1

    var index: ptr_uint = 0
    while index < fields.len():
        let item = fields.get(index) else:
            break
        let field = unsafe: read(item)
        let force_default = field.skip_decode and field.has_default
        if (not field.skip_decode) or force_default:
            var child_path = field_path(path, field.json_name.as_str())
            let field_ptr = unsafe: ptr[void]<-(ptr[ubyte]<-dest + field.offset)
            var outcome: FieldDecodeOutcome
            if force_default:
                outcome = decode_field_default(field, child_path.as_str(), field_ptr)
            else:
                outcome = decode_struct_field(
                    field,
                    json_value,
                    child_path.as_str(),
                    field_ptr,
                    options.missing_fields,
                )
            child_path.release()
            match outcome.error:
                Option.some as failure:
                    cleanup_decoded_fields(dest, fields, decoded)
                    decoded.release()
                    cstring.set_bytes(dest, 0, size_of (T))
                    return Option[Error].some(value = failure.value)
                Option.none:
                    if outcome.initialized:
                        let flag = decoded.get(index) else:
                            break
                        unsafe: read(flag) = true
        index += 1
    decoded.release()
    return Option[Error].none()


function struct_release[T](value: ptr[void], context: ptr[void]?) -> void:
    let raw_context = context else:
        return
    let ctx = unsafe: ptr[StructContext]<-raw_context
    let fields = unsafe: read(ctx).fields
    var index: ptr_uint = 0
    while index < fields.len():
        let item = fields.get(index) else:
            break
        let field = unsafe: read(item)
        if (not field.skip_decode) or field.has_default:
            let field_ptr = unsafe: ptr[void]<-(ptr[ubyte]<-value + field.offset)
            field.codec.release_fn(field_ptr, field.codec.context)
        index += 1
    cstring.set_bytes(value, 0, size_of (T))


public function struct_codec[T](
    fields: const_span[FieldSpec],
    options: StructOptions,
) -> Result[Codec[T], Error]:
    var duplicate_index: ptr_uint = 0
    while duplicate_index < fields.len:
        let left = unsafe: read(fields.data + duplicate_index)
        if left.name.is_empty():
            return Result[Codec[T], Error].failure(error = error_at(
                ErrorKind.invalid_config,
                "$",
                "field spec name cannot be empty",
            ))
        var other_index = duplicate_index + 1
        while other_index < fields.len:
            let right = unsafe: read(fields.data + other_index)
            if left.name.as_str().equal(right.name.as_str()):
                return Result[Codec[T], Error].failure(error = error_with_name(
                    ErrorKind.invalid_config,
                    "$",
                    "duplicate field spec for ",
                    left.name.as_str(),
                ))
            if left.json_name.as_str().equal(right.json_name.as_str()):
                return Result[Codec[T], Error].failure(error = error_with_name(
                    ErrorKind.invalid_config,
                    "$",
                    "duplicate JSON field name ",
                    left.json_name.as_str(),
                ))
            other_index += 1
        duplicate_index += 1

    var matched = vec.Vec[bool].with_capacity(fields.len)
    var spec_order = vec.Vec[ptr_uint].with_capacity(fields.len)
    var mark_index: ptr_uint = 0
    while mark_index < fields.len:
        matched.push(false)
        mark_index += 1

    inline for reflected_field in fields_of (T):
        match find_field_spec_index(fields, reflected_field.name):
            Option.none:
                matched.release()
                spec_order.release()
                return Result[Codec[T], Error].failure(error = error_with_name(
                    ErrorKind.invalid_config,
                    "$",
                    "missing field spec for ",
                    reflected_field.name,
                ))
            Option.some as found:
                let spec_index = found.value
                let spec = unsafe: read(fields.data + spec_index)
                if spec.codec.type_tag != codec_type_tag[reflected_field.type]:
                    matched.release()
                    spec_order.release()
                    return Result[Codec[T], Error].failure(error = error_with_name(
                        ErrorKind.invalid_config,
                        "$",
                        "field codec type does not match reflected field ",
                        reflected_field.name,
                    ))
                let slot = matched.get(spec_index) else:
                    matched.release()
                    spec_order.release()
                    return Result[Codec[T], Error].failure(error = error_at(
                        ErrorKind.invalid_config,
                        "$",
                        "field spec index out of range",
                    ))
                if unsafe: read(slot):
                    matched.release()
                    spec_order.release()
                    return Result[Codec[T], Error].failure(error = error_with_name(
                        ErrorKind.invalid_config,
                        "$",
                        "duplicate reflection match for ",
                        reflected_field.name,
                    ))
                unsafe: read(slot) = true
                spec_order.push(spec_index)

    var check_index: ptr_uint = 0
    while check_index < matched.len():
        let slot = matched.get(check_index) else:
            break
        if not unsafe: read(slot):
            let bad = unsafe: read(fields.data + check_index)
            let failure = error_with_name(
                ErrorKind.invalid_config,
                "$",
                "field spec does not match any reflected field: ",
                bad.name.as_str(),
            )
            matched.release()
            spec_order.release()
            return Result[Codec[T], Error].failure(error = failure)
        check_index += 1
    matched.release()

    let ctx = heap.must_alloc[StructContext](1)
    read(ctx).references = 1
    read(ctx).options = options
    read(ctx).fields = vec.Vec[FieldRuntime].with_capacity(fields.len)
    var reflected_index: ptr_uint = 0
    inline for reflected_field in fields_of (T):
        let order_slot = spec_order.get(reflected_index) else:
            fatal(c"json.codec: reflected field ordering missing")
        let spec_index = unsafe: read(order_slot)
        reflected_index += 1
        let spec = unsafe: read(fields.data + spec_index)
        let offset = offset_of (T, reflected_field)
        var runtime_field = FieldRuntime(
            json_name = string.String.from_str(spec.json_name.as_str()),
            offset = ptr_uint<-offset,
            skip_encode = spec.skip_encode,
            skip_decode = spec.skip_decode,
            has_default = spec.has_default,
            default_json = spec.default_json.clone(),
            codec = spec.codec,
        )
        dyn_retain(runtime_field.codec)
        unsafe: read(ctx).fields.push(move_value(runtime_field))
    spec_order.release()

    return Result[Codec[T], Error].success(value = Codec[T](dyn = DynCodec(
        encode_fn = struct_encode[T],
        decode_fn = struct_decode[T],
        release_fn = struct_release[T],
        context = heap.own_to_ptr(ctx),
        retain_fn = struct_retain_context,
        release_context_fn = struct_release_context,
        type_tag = codec_type_tag[T],
    )))

# ── Enums using compile-time member reflection ──────────────────────────────


struct EnumEntry:
    name: string.String
    value: long


struct EnumContext:
    references: ptr_uint
    entries: vec.Vec[EnumEntry]


function enum_retain_context(context: ptr[void]) -> void:
    let ctx = unsafe: ptr[EnumContext]<-context
    unsafe: read(ctx).references += 1


function enum_release_context(context: ptr[void]) -> void:
    let ctx = unsafe: ptr[EnumContext]<-context
    unsafe: read(ctx).references -= 1
    if unsafe: read(ctx).references == 0:
        var entries = unsafe: read(ctx).entries
        var index: ptr_uint = 0
        while index < entries.len():
            let item = entries.get(index) else:
                break
            unsafe: read(item).name.release()
            index += 1
        entries.release()
        heap.release[EnumContext](ctx)


function write_little_long(raw: long, target: ptr[ubyte], size_bytes: ptr_uint) -> void:
    let bits = ulong<-raw
    var index: ptr_uint = 0
    while index < size_bytes and index < 8:
        unsafe: read(target + index) = ubyte<-((bits >> (long<-(index * 8))) & 0xFFul)
        index += 1


function enum_from_raw[E](raw: long) -> E:
    var result = zero[E]
    let target = unsafe: ptr[ubyte]<-ptr_of(result)
    write_little_long(raw, target, ptr_uint<-size_of (E))
    return result


function enum_equals_raw[E](value: E, raw: long) -> bool:
    var bytes: array[ubyte, 8]
    write_little_long(raw, ptr_of(bytes[0]), ptr_uint<-size_of (E))
    return cstring.compare_bytes(
        const_ptr[void]<-const_ptr_of(value),
        const_ptr[void]<-ptr_of(bytes[0]),
        ptr_uint<-size_of (E),
    ) == 0


function enum_encode[E](
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let raw_context = context else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "enum codec context is missing",
        ))
    let ctx = unsafe: ptr[EnumContext]<-raw_context
    let enum_value = unsafe: read(ptr[E]<-value)
    var entries = unsafe: read(ctx).entries
    var index: ptr_uint = 0
    while index < entries.len():
        let item = entries.get(index) else:
            break
        if enum_equals_raw[E](enum_value, unsafe: read(item).value):
            return Result[strict.Value, Error].success(value = strict.make_string_copy(
                unsafe: read(item).name.as_str(),
            ))
        index += 1
    return Result[strict.Value, Error].failure(error = error_at(
        ErrorKind.invalid_value,
        path,
        "enum value has no serialized member",
    ))


function enum_decode[E](
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let raw_context = context else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "enum codec context is missing",
        ))
    let ctx = unsafe: ptr[EnumContext]<-raw_context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.string_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON string for enum member",
        ))
    let raw = raw_string_view(json_value.string_value)
    if not raw.is_valid_utf8():
        return Option[Error].some(value = error_at(
            ErrorKind.json_invalid_utf8,
            path,
            "enum member name is not valid UTF-8",
        ))
    var entries = unsafe: read(ctx).entries
    var index: ptr_uint = 0
    while index < entries.len():
        let item = entries.get(index) else:
            break
        let entry = unsafe: read(item)
        if entry.name.as_str().equal(raw):
            unsafe: read(ptr[E]<-dest) = enum_from_raw[E](entry.value)
            return Option[Error].none()
        index += 1
    return Option[Error].some(value = error_at(
        ErrorKind.unknown_enum_member,
        path,
        "unknown enum member",
    ))


function enum_release[E](value: ptr[void], context: ptr[void]?) -> void:
    let _ = context
    cstring.set_bytes(value, 0, size_of (E))


public function enum_codec[E]() -> Result[Codec[E], Error]:
    if ptr_uint<-size_of (E) > 8z:
        return Result[Codec[E], Error].failure(error = error_at(
            ErrorKind.invalid_config,
            "$",
            "enum backing type wider than 64 bits is unsupported",
        ))
    var entries = vec.Vec[EnumEntry].create()
    inline for member in members_of (E):
        entries.push(EnumEntry(
            name = string.String.from_str(member.name),
            value = long<-member.value,
        ))
    if entries.len() == 0:
        entries.release()
        return Result[Codec[E], Error].failure(error = error_at(
            ErrorKind.invalid_config,
            "$",
            "enum has no members",
        ))
    var left: ptr_uint = 0
    while left < entries.len():
        let lp = entries.get(left) else:
            break
        let l = unsafe: read(lp)
        var right = left + 1
        while right < entries.len():
            let rp = entries.get(right) else:
                break
            let r = unsafe: read(rp)
            if l.name.as_str().equal(r.name.as_str()):
                release_enum_entries(ref_of(entries))
                return Result[Codec[E], Error].failure(error = error_with_name(
                    ErrorKind.invalid_config,
                    "$",
                    "duplicate enum member name ",
                    l.name.as_str(),
                ))
            if l.value == r.value:
                release_enum_entries(ref_of(entries))
                return Result[Codec[E], Error].failure(error = error_with_name(
                    ErrorKind.invalid_config,
                    "$",
                    "duplicate enum member value for ",
                    l.name.as_str(),
                ))
            right += 1
        left += 1
    let ctx = heap.must_alloc[EnumContext](1)
    read(ctx).references = 1
    read(ctx).entries = move_value(entries)
    return Result[Codec[E], Error].success(value = Codec[E](dyn = DynCodec(
        encode_fn = enum_encode[E],
        decode_fn = enum_decode[E],
        release_fn = enum_release[E],
        context = heap.own_to_ptr(ctx),
        retain_fn = enum_retain_context,
        release_context_fn = enum_release_context,
        type_tag = codec_type_tag[E],
    )))


function release_enum_entries(entries: ref[vec.Vec[EnumEntry]]) -> void:
    var index: ptr_uint = 0
    while index < entries.len():
        let item = entries.get(index) else:
            break
        unsafe: read(item).name.release()
        index += 1
    entries.release()

# ── Tagged variants ─────────────────────────────────────────────────────────

public struct VariantArm[V]:
    private tag: string.String
    private matches: fn(value: const_ptr[V]) -> bool
    private encode_payload: fn(value: const_ptr[V], path: str) -> Result[strict.Value, Error]
    private decode_payload: fn(payload: const_ptr[strict.Value], path: str, dest: ptr[V]) -> Option[Error]
    private release_value: fn(value: ptr[V]) -> void


extending VariantArm[V]:
    public editable function release() -> void:
        this.tag.release()


public function variant_arm[V](
    tag: str,
    matches: fn(value: const_ptr[V]) -> bool,
    encode_payload: fn(value: const_ptr[V], path: str) -> Result[strict.Value, Error],
    decode_payload: fn(payload: const_ptr[strict.Value], path: str, dest: ptr[V]) -> Option[Error],
    release_value: fn(value: ptr[V]) -> void,
) -> VariantArm[V]:
    return VariantArm[V](
        tag = string.String.from_str(tag),
        matches = matches,
        encode_payload = encode_payload,
        decode_payload = decode_payload,
        release_value = release_value,
    )


public function release_variant_arms[V](arms: ref[vec.Vec[VariantArm[V]]]) -> void:
    var index: ptr_uint = 0
    while index < arms.len():
        let item = arms.get(index) else:
            break
        unsafe: read(item).release()
        index += 1
    arms.release()


struct VariantContext[V]:
    references: ptr_uint
    arms: vec.Vec[VariantArm[V]]


function variant_retain_context[V](context: ptr[void]) -> void:
    let ctx = unsafe: ptr[VariantContext[V]]<-context
    unsafe: read(ctx).references += 1


function variant_release_context[V](context: ptr[void]) -> void:
    let ctx = unsafe: ptr[VariantContext[V]]<-context
    unsafe: read(ctx).references -= 1
    if unsafe: read(ctx).references == 0:
        var arms = unsafe: read(ctx).arms
        release_variant_arms[V](ref_of(arms))
        heap.release[VariantContext[V]](ctx)


function variant_encode[V](
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, Error]:
    let raw_context = context else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "variant codec context is missing",
        ))
    let ctx = unsafe: ptr[VariantContext[V]]<-raw_context
    var arms = unsafe: read(ctx).arms
    let typed = unsafe: const_ptr[V]<-value
    var matched_index: ptr_uint = 0
    var matched = false
    var index: ptr_uint = 0
    while index < arms.len():
        let item = arms.get(index) else:
            break
        let arm = unsafe: read(item)
        if arm.matches(typed):
            if matched:
                return Result[strict.Value, Error].failure(error = error_at(
                    ErrorKind.invalid_value,
                    path,
                    "variant value matches multiple registered arms",
                ))
            matched = true
            matched_index = index
        index += 1
    if not matched:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_value,
            path,
            "variant value matches no registered arm",
        ))
    let arm_slot = arms.get(matched_index) else:
        return Result[strict.Value, Error].failure(error = error_at(
            ErrorKind.invalid_config,
            path,
            "variant arm index out of range",
        ))
    let arm = unsafe: read(arm_slot)
    var payload_path = field_path(path, "payload")
    match arm.encode_payload(typed, payload_path.as_str()):
        Result.failure as failure:
            payload_path.release()
            return Result[strict.Value, Error].failure(error = failure.error)
        Result.success as payload:
            payload_path.release()
            var result = strict.make_object()
            result.set("tag", strict.make_string_copy(arm.tag.as_str()))
            result.set("payload", payload.value)
            return Result[strict.Value, Error].success(value = move_value(result))


function variant_decode[V](
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[Error]:
    let raw_context = context else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "variant codec context is missing",
        ))
    let ctx = unsafe: ptr[VariantContext[V]]<-raw_context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.object_:
        return Option[Error].some(value = error_at(
            ErrorKind.type_mismatch,
            path,
            "expected JSON object for tagged variant",
        ))
    var entry_index: ptr_uint = 0
    while entry_index < json_value.object_entries.len():
        let entry = json_value.object_entries.get(entry_index) else:
            break
        let key = unsafe: read(entry).key.as_str()
        if not key.equal("tag") and not key.equal("payload"):
            var child_path = field_path(path, key)
            let failure = error_at(
                ErrorKind.unknown_field,
                child_path.as_str(),
                "unknown tagged-variant field",
            )
            child_path.release()
            return Option[Error].some(value = failure)
        entry_index += 1

    let tag_entry = json_value.get("tag") else:
        var missing_path = field_path(path, "tag")
        let failure = error_at(
            ErrorKind.missing_field,
            missing_path.as_str(),
            "tagged variant is missing tag",
        )
        missing_path.release()
        return Option[Error].some(value = failure)
    let tag_json = unsafe: read(tag_entry)
    var tag_path = field_path(path, "tag")
    if tag_json.kind != strict.Kind.string_:
        let failure = error_at(
            ErrorKind.type_mismatch,
            tag_path.as_str(),
            "tagged variant tag must be a string",
        )
        tag_path.release()
        return Option[Error].some(value = failure)
    let tag_text = raw_string_view(tag_json.string_value)
    if not tag_text.is_valid_utf8():
        let failure = error_at(
            ErrorKind.json_invalid_utf8,
            tag_path.as_str(),
            "tagged variant tag is not valid UTF-8",
        )
        tag_path.release()
        return Option[Error].some(value = failure)

    var arms = unsafe: read(ctx).arms
    var matched_index: ptr_uint = 0
    var matched = false
    var arm_index: ptr_uint = 0
    while arm_index < arms.len():
        let item = arms.get(arm_index) else:
            break
        let arm = unsafe: read(item)
        if arm.tag.as_str().equal(tag_text):
            matched = true
            matched_index = arm_index
        arm_index += 1
    if not matched:
        let failure = error_at(
            ErrorKind.unknown_variant_tag,
            tag_path.as_str(),
            "unknown tagged variant",
        )
        tag_path.release()
        return Option[Error].some(value = failure)
    tag_path.release()

    let payload_entry = json_value.get("payload") else:
        var missing_path = field_path(path, "payload")
        let failure = error_at(
            ErrorKind.missing_field,
            missing_path.as_str(),
            "tagged variant is missing payload",
        )
        missing_path.release()
        return Option[Error].some(value = failure)

    let arm_slot = arms.get(matched_index) else:
        return Option[Error].some(value = error_at(
            ErrorKind.invalid_config,
            path,
            "variant arm index out of range",
        ))
    let arm = unsafe: read(arm_slot)
    var payload_path = field_path(path, "payload")
    let typed_dest = unsafe: ptr[V]<-dest
    match arm.decode_payload(payload_entry, payload_path.as_str(), typed_dest):
        Option.some as failure:
            payload_path.release()
            cstring.set_bytes(dest, 0, size_of (V))
            return Option[Error].some(value = failure.value)
        Option.none:
            payload_path.release()
            return Option[Error].none()


function variant_release_value[V](value: ptr[void], context: ptr[void]?) -> void:
    let raw_context = context else:
        return
    let ctx = unsafe: ptr[VariantContext[V]]<-raw_context
    var arms = unsafe: read(ctx).arms
    let typed = unsafe: const_ptr[V]<-value
    var index: ptr_uint = 0
    while index < arms.len():
        let item = arms.get(index) else:
            break
        let arm = unsafe: read(item)
        if arm.matches(typed):
            arm.release_value(unsafe: ptr[V]<-value)
            break
        index += 1
    cstring.set_bytes(value, 0, size_of (V))


public function tagged_variant_codec[V](
    arms: const_span[VariantArm[V]],
) -> Result[Codec[V], Error]:
    if arms.len == 0:
        return Result[Codec[V], Error].failure(error = error_at(
            ErrorKind.invalid_config,
            "$",
            "tagged variant requires at least one arm",
        ))
    var left: ptr_uint = 0
    while left < arms.len:
        let l = unsafe: read(arms.data + left)
        let l_tag = l.tag.as_str()
        if l_tag.len == 0:
            return Result[Codec[V], Error].failure(error = error_at(
                ErrorKind.invalid_config,
                "$",
                "tagged variant arm tag cannot be empty",
            ))
        var right = left + 1
        while right < arms.len:
            let r = unsafe: read(arms.data + right)
            if l_tag.equal(r.tag.as_str()):
                return Result[Codec[V], Error].failure(error = error_with_name(
                    ErrorKind.invalid_config,
                    "$",
                    "duplicate tagged variant arm tag ",
                    l_tag,
                ))
            right += 1
        left += 1
    let ctx = heap.must_alloc[VariantContext[V]](1)
    read(ctx).references = 1
    read(ctx).arms = vec.Vec[VariantArm[V]].with_capacity(arms.len)
    var index: ptr_uint = 0
    while index < arms.len:
        let arm = unsafe: read(arms.data + index)
        var copied = VariantArm[V](
            tag = string.String.from_str(arm.tag.as_str()),
            matches = arm.matches,
            encode_payload = arm.encode_payload,
            decode_payload = arm.decode_payload,
            release_value = arm.release_value,
        )
        unsafe: read(ctx).arms.push(move_value(copied))
        index += 1
    return Result[Codec[V], Error].success(value = Codec[V](dyn = DynCodec(
        encode_fn = variant_encode[V],
        decode_fn = variant_decode[V],
        release_fn = variant_release_value[V],
        context = heap.own_to_ptr(ctx),
        retain_fn = variant_retain_context[V],
        release_context_fn = variant_release_context[V],
        type_tag = codec_type_tag[V],
    )))
