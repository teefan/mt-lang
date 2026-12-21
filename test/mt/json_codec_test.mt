## Typed JSON codec contract tests: primitives and ranges, nested structs with
## owned strings/options/vectors, explicit field policies, enums, tagged
## variants, custom codecs, error paths, ownership and cleanup on failure.

import std.fmt as fmt
import std.fs as fs
import std.fs.durable as durable
import std.json.codec as codec
import std.json.strict as strict
import std.path as path_ops
import std.string as string
import std.vec as vec


type CError = codec.Error

# ── Shared fixtures ─────────────────────────────────────────────────────────


struct Geo:
    lat: double
    lon: double


struct Label:
    text: string.String


struct Profile:
    id: long
    active: bool
    name: string.String
    bio: Option[string.String]
    tags: vec.Vec[string.String]
    geo: Geo
    labels: vec.Vec[Label]
    nickname: Option[string.String]


struct PoliciesRecord:
    name: string.String
    count: int
    secret: string.String
    cache: int
    note: Option[string.String]


enum Offset: int
    neg = -100
    zero = 0
    pos = 42


enum Priority: ubyte
    low = 0
    medium = 7
    high = 255


variant Shape:
    circle(radius: double)
    rectangle(width: double, height: double, label: string.String)
    empty


struct Semver:
    major: int
    minor: int
    patch: int


struct Release:
    name: string.String
    version: Semver

# ── Generic assertion helpers ───────────────────────────────────────────────

function expect_decode_failure[T](
    input_codec: codec.Codec[T],
    text_value: str,
    kind: codec.ErrorKind,
    path: str,
) -> void:
    match input_codec.decode_text(text_value):
        Result.success as payload:
            var value = payload.value
            var local = input_codec
            local.release_value(ref_of(value))
            expect(false, "invalid decode unexpectedly succeeded")
        Result.failure as failure:
            var failure_value = failure.error
            defer: failure_value.release()
            expect_eq(failure_value.kind, kind)
            expect_eq(failure_value.path.as_str(), path)
            expect(failure_value.message.as_str().len > 0)


function expect_encode_at_failure[T](
    input_codec: codec.Codec[T],
    value: const_ptr[T],
    root_path: str,
    expected_path: str,
    kind: codec.ErrorKind,
) -> void:
    match input_codec.encode_at(value, root_path):
        Result.success as payload:
            var json_value = payload.value
            json_value.release()
            expect(false, "invalid encode unexpectedly succeeded")
        Result.failure as failure:
            var failure_value = failure.error
            defer: failure_value.release()
            expect_eq(failure_value.kind, kind)
            expect_eq(failure_value.path.as_str(), expected_path)
            expect(failure_value.message.as_str().len > 0)


function expect_encode_failure[T](
    input_codec: codec.Codec[T],
    value: const_ptr[T],
    path: str,
    kind: codec.ErrorKind,
) -> void:
    expect_encode_at_failure[T](input_codec, value, "$", path, kind)


function invalid_utf8_string() -> string.String:
    var result = string.String.with_capacity(2)
    result.push_byte(0xC0)
    result.push_byte(0x80)
    return result

# ── Variant arm callbacks ───────────────────────────────────────────────────

function shape_is_circle(value: const_ptr[Shape]) -> bool:
    match unsafe: read(value):
        Shape.circle:
            return true
        _:
            return false


function shape_is_rectangle(value: const_ptr[Shape]) -> bool:
    match unsafe: read(value):
        Shape.rectangle:
            return true
        _:
            return false


function shape_is_empty(value: const_ptr[Shape]) -> bool:
    match unsafe: read(value):
        Shape.empty:
            return true
        _:
            return false


function encode_circle(value: const_ptr[Shape], path: str) -> Result[strict.Value, CError]:
    match unsafe: read(value):
        Shape.circle as payload:
            var result = strict.make_object()
            result.set_float("radius", payload.radius)
            return Result[strict.Value, CError].success(value = move_value(result))
        _:
            pass
    return Result[strict.Value, CError].failure(
        error = codec.error_at(codec.ErrorKind.invalid_value, path, "expected circle"),
    )


function decode_circle(
    payload: const_ptr[strict.Value],
    path: str,
    dest: ptr[Shape],
) -> Option[CError]:
    let json_value = unsafe: read(payload)
    if json_value.kind != strict.Kind.object_:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.type_mismatch,
            path,
            "circle payload must be an object",
        ))
    var radius_path = codec.field_path(path, "radius")
    let radius = json_value.get_float("radius") else:
        let failure = codec.error_at(
            codec.ErrorKind.missing_field,
            radius_path.as_str(),
            "circle radius is missing",
        )
        radius_path.release()
        return Option[CError].some(value = failure)
    radius_path.release()
    unsafe: read(dest) = Shape.circle(radius = radius)
    return Option[CError].none()


function release_circle(value: ptr[Shape]) -> void:
    let _ = value


function encode_rectangle(value: const_ptr[Shape], path: str) -> Result[strict.Value, CError]:
    match unsafe: read(value):
        Shape.rectangle as payload:
            var result = strict.make_object()
            result.set_float("width", payload.width)
            result.set_float("height", payload.height)
            result.set_string("label", payload.label.as_str())
            return Result[strict.Value, CError].success(value = move_value(result))
        _:
            pass
    return Result[strict.Value, CError].failure(
        error = codec.error_at(codec.ErrorKind.invalid_value, path, "expected rectangle"),
    )


function decode_rectangle(
    payload: const_ptr[strict.Value],
    path: str,
    dest: ptr[Shape],
) -> Option[CError]:
    let json_value = unsafe: read(payload)
    if json_value.kind != strict.Kind.object_:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.type_mismatch,
            path,
            "rectangle payload must be an object",
        ))
    var label_path = codec.field_path(path, "label")
    let label_text = json_value.get_string("label") else:
        let failure = codec.error_at(
            codec.ErrorKind.missing_field,
            label_path.as_str(),
            "rectangle label is missing",
        )
        label_path.release()
        return Option[CError].some(value = failure)
    label_path.release()
    var label = string.String.from_str(label_text)
    var width_path = codec.field_path(path, "width")
    let width = json_value.get_float("width") else:
        label.release()
        let failure = codec.error_at(
            codec.ErrorKind.missing_field,
            width_path.as_str(),
            "rectangle width is missing",
        )
        width_path.release()
        return Option[CError].some(value = failure)
    width_path.release()
    var height_path = codec.field_path(path, "height")
    let height = json_value.get_float("height") else:
        label.release()
        let failure = codec.error_at(
            codec.ErrorKind.missing_field,
            height_path.as_str(),
            "rectangle height is missing",
        )
        height_path.release()
        return Option[CError].some(value = failure)
    height_path.release()
    unsafe: read(dest) = Shape.rectangle(width = width, height = height, label = move_value(label))
    return Option[CError].none()


function release_rectangle(value: ptr[Shape]) -> void:
    match unsafe: read(value):
        Shape.rectangle as payload:
            payload.label.release()
        _:
            pass


function encode_empty(value: const_ptr[Shape], path: str) -> Result[strict.Value, CError]:
    match unsafe: read(value):
        Shape.empty:
            return Result[strict.Value, CError].success(value = strict.make_null())
        _:
            pass
    return Result[strict.Value, CError].failure(
        error = codec.error_at(codec.ErrorKind.invalid_value, path, "expected empty"),
    )


function decode_empty(
    payload: const_ptr[strict.Value],
    path: str,
    dest: ptr[Shape],
) -> Option[CError]:
    let json_value = unsafe: read(payload)
    if json_value.kind != strict.Kind.null_:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.type_mismatch,
            path,
            "empty payload must be null",
        ))
    unsafe: read(dest) = Shape.empty
    return Option[CError].none()


function release_empty(value: ptr[Shape]) -> void:
    let _ = value

# ── Custom codec callbacks ──────────────────────────────────────────────────

function semver_text(value: Semver) -> string.String:
    var result = string.String.create()
    fmt.append_int(ref_of(result), value.major)
    result.push_byte(46)
    fmt.append_int(ref_of(result), value.minor)
    result.push_byte(46)
    fmt.append_int(ref_of(result), value.patch)
    return result


function encode_semver(
    value: const_ptr[void],
    path: str,
    context: ptr[void]?,
) -> Result[strict.Value, CError]:
    let _ = context
    let version = unsafe: read(const_ptr[Semver]<-value)
    if version.major < 0 or version.minor < 0 or version.patch < 0:
        return Result[strict.Value, CError].failure(error = codec.error_at(
            codec.ErrorKind.out_of_range,
            path,
            "semver components must be nonnegative",
        ))
    if version.major > 9999 or version.minor > 9999 or version.patch > 9999:
        return Result[strict.Value, CError].failure(error = codec.error_at(
            codec.ErrorKind.out_of_range,
            path,
            "semver components exceed 9999",
        ))
    var text = semver_text(version)
    let encoded = strict.make_string_copy(text.as_str())
    text.release()
    return Result[strict.Value, CError].success(value = encoded)


function parse_semver_component(text_value: str, start: ptr_uint, stop: ptr_uint) -> Option[int]:
    if start >= stop:
        return Option[int].none()
    var value: long = 0
    var index = start
    while index < stop:
        let byte_value = text_value.byte_at(index)
        if byte_value < 48 or byte_value > 57:
            return Option[int].none()
        value = value * 10 + long<-(byte_value - 48)
        if value > 9999:
            return Option[int].none()
        index += 1
    return Option[int].some(value = int<-value)


function decode_semver(
    value: const_ptr[strict.Value],
    path: str,
    dest: ptr[void],
    context: ptr[void]?,
) -> Option[CError]:
    let _ = context
    let json_value = unsafe: read(value)
    if json_value.kind != strict.Kind.string_:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.type_mismatch,
            path,
            "semver must be a JSON string",
        ))
    let text = json_value.as_string() else:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.invalid_value,
            path,
            "semver text is unavailable",
        ))
    var first_dot: ptr_uint = text.len
    var second_dot: ptr_uint = text.len
    var dot_count = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 46:
            if dot_count == 0:
                first_dot = index
            else if dot_count == 1:
                second_dot = index
            else:
                return Option[CError].some(value = codec.error_at(
                    codec.ErrorKind.invalid_value,
                    path,
                    "semver must have three components",
                ))
            dot_count += 1
        index += 1
    if dot_count != 2:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.invalid_value,
            path,
            "semver must have three components",
        ))
    let major = parse_semver_component(text, 0, first_dot) else:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.out_of_range,
            path,
            "semver major component is invalid",
        ))
    let minor = parse_semver_component(text, first_dot + 1, second_dot) else:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.out_of_range,
            path,
            "semver minor component is invalid",
        ))
    let patch = parse_semver_component(text, second_dot + 1, text.len) else:
        return Option[CError].some(value = codec.error_at(
            codec.ErrorKind.out_of_range,
            path,
            "semver patch component is invalid",
        ))
    unsafe: read(ptr[Semver]<-dest) = Semver(major = major, minor = minor, patch = patch)
    return Option[CError].none()


function release_semver(value: ptr[void], context: ptr[void]?) -> void:
    let _ = value
    let _ = context

# ── Tests ───────────────────────────────────────────────────────────────────


@[test]
function test_primitive_codecs_and_ranges() -> void:
    var bool_c = codec.bool_codec()
    defer: bool_c.release()
    var int_c = codec.int_codec()
    defer: int_c.release()
    var uint_c = codec.uint_codec()
    defer: uint_c.release()
    var long_c = codec.long_codec()
    defer: long_c.release()
    var double_c = codec.double_codec()
    defer: double_c.release()
    var string_c = codec.string_codec()
    defer: string_c.release()

    var decoded_bool = bool_c.decode_text("true") else as failure:
        failure.release()
        expect(false, "bool decode failed")
        return
    defer: bool_c.release_value(ref_of(decoded_bool))
    expect(decoded_bool)
    var encoded_bool = bool_c.encode_text(const_ptr_of(decoded_bool)) else as failure:
        failure.release()
        expect(false, "bool encode failed")
        return
    defer: encoded_bool.release()
    expect_eq(encoded_bool.as_str(), "true")
    expect_decode_failure[bool](bool_c, "1", codec.ErrorKind.type_mismatch, "$")

    var max_int = int_c.decode_text("2147483647") else as failure:
        failure.release()
        expect(false, "max int decode failed")
        return
    expect_eq(max_int, 2147483647)
    var min_int = int_c.decode_text("-2147483648") else as failure:
        failure.release()
        expect(false, "min int decode failed")
        return
    expect_eq(min_int, -2147483648)
    expect_decode_failure[int](int_c, "2147483648", codec.ErrorKind.out_of_range, "$")
    expect_decode_failure[int](int_c, "-2147483649", codec.ErrorKind.out_of_range, "$")
    expect_decode_failure[int](int_c, "1.0", codec.ErrorKind.type_mismatch, "$")

    var max_uint = uint_c.decode_text("4294967295") else as failure:
        failure.release()
        expect(false, "max uint decode failed")
        return
    expect_eq(max_uint, 4294967295u)
    var zero_uint = uint_c.decode_text("0") else as failure:
        failure.release()
        expect(false, "zero uint decode failed")
        return
    expect_eq(zero_uint, 0u)
    expect_decode_failure[uint](uint_c, "-1", codec.ErrorKind.out_of_range, "$")
    expect_decode_failure[uint](uint_c, "4294967296", codec.ErrorKind.out_of_range, "$")

    var max_long = long_c.decode_text("9223372036854775807") else as failure:
        failure.release()
        expect(false, "max long decode failed")
        return
    expect_eq(max_long, 9223372036854775807l)
    var min_long = long_c.decode_text("-9223372036854775808") else as failure:
        failure.release()
        expect(false, "min long decode failed")
        return
    expect_eq(min_long, -9223372036854775808l)
    expect_decode_failure[long](long_c, "\"42\"", codec.ErrorKind.type_mismatch, "$")
    expect_decode_failure[long](long_c, "9223372036854775808", codec.ErrorKind.json_number_out_of_range, "$")

    match codec.bounded_long_codec(10l, 20l):
        Result.failure as failure:
            failure.error.release()
            expect(false, "valid bounded codec rejected")
        Result.success as payload:
            var bounded = payload.value
            defer: bounded.release()
            var low = bounded.decode_text("10") else as failure:
                failure.release()
                expect(false, "bounded lower bound decode failed")
                return
            expect_eq(low, 10l)
            var high = bounded.decode_text("20") else as failure:
                failure.release()
                expect(false, "bounded upper bound decode failed")
                return
            expect_eq(high, 20l)
            expect_decode_failure[long](bounded, "9", codec.ErrorKind.out_of_range, "$")
            expect_decode_failure[long](bounded, "21", codec.ErrorKind.out_of_range, "$")
            var too_high = 21l
            expect_encode_failure[long](bounded, const_ptr_of(too_high), "$", codec.ErrorKind.out_of_range)
    match codec.bounded_long_codec(20l, 10l):
        Result.success as payload:
            var invalid_range = payload.value
            invalid_range.release()
            expect(false, "inverted bounded codec accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            expect_eq(err.path.as_str(), "$")
            err.release()

    var exact_float = double_c.decode_text("1.23456789") else as failure:
        failure.release()
        expect(false, "float decode failed")
        return
    expect(exact_float == 1.23456789)
    var exact_float_text = double_c.encode_text(const_ptr_of(exact_float)) else as failure:
        failure.release()
        expect(false, "float encode failed")
        return
    expect_eq(exact_float_text.as_str(), "1.23456789")
    exact_float_text.release()
    var integral_float = double_c.decode_text("1.0") else as failure:
        failure.release()
        expect(false, "integral float decode failed")
        return
    var integral_text = double_c.encode_text(const_ptr_of(integral_float)) else as failure:
        failure.release()
        expect(false, "integral float encode failed")
        return
    expect_eq(integral_text.as_str(), "1.0")
    var reparsed_integral = strict.parse(integral_text.as_str()) else as failure:
        failure.release()
        expect(false, "reparse integral failed")
        return
    defer: reparsed_integral.release()
    expect(reparsed_integral.is_float())
    integral_text.release()

    var signed_zero = double_c.decode_text("-0.0") else as failure:
        failure.release()
        expect(false, "signed zero decode failed")
        return
    expect_eq(unsafe: reinterpret[ulong](signed_zero), 9223372036854775808ul)
    var signed_zero_text = double_c.encode_text(const_ptr_of(signed_zero)) else as failure:
        failure.release()
        expect(false, "signed zero encode failed")
        return
    expect_eq(signed_zero_text.as_str(), "-0.0")
    signed_zero_text.release()
    var integer_as_double = double_c.decode_text("42") else as failure:
        failure.release()
        expect(false, "integer to double decode failed")
        return
    expect(integer_as_double == 42.0)
    expect_decode_failure[double](double_c, "9007199254740993", codec.ErrorKind.out_of_range, "$")
    expect_decode_failure[double](double_c, "\"1.0\"", codec.ErrorKind.type_mismatch, "$")

    var nan_value: double = unsafe: reinterpret[double](0x7FF8000000000000ul)
    expect_encode_at_failure[double](
        double_c, const_ptr_of(nan_value), "$.number", "$.number", codec.ErrorKind.non_finite
    )
    var inf_value: double = unsafe: reinterpret[double](0x7FF0000000000000ul)
    expect_encode_at_failure[double](
        double_c, const_ptr_of(inf_value), "$.number", "$.number", codec.ErrorKind.non_finite
    )
    var invalid_float_json = strict.make_float(nan_value)
    defer: invalid_float_json.release()
    match double_c.decode_at(const_ptr_of(invalid_float_json), "$.number"):
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.non_finite)
            expect_eq(err.path.as_str(), "$.number")
            err.release()
        Result.success as payload:
            expect(false, "NaN input accepted, got #{payload.value}")

    var unicode = string_c.decode_text("\"A\\u00e9\\ud83d\\ude00\\u0000B\"") else as failure:
        failure.release()
        expect(false, "string decode failed")
        return
    expect_eq(unicode.as_str(), "Aé😀\0B")
    var unicode_text = string_c.encode_text(const_ptr_of(unicode)) else as failure:
        unicode.release()
        failure.release()
        expect(false, "string encode failed")
        return
    expect_eq(unicode_text.as_str(), "\"Aé😀\\u0000B\"")
    unicode_text.release()
    unicode.release()

    expect_decode_failure[string.String](string_c, "42", codec.ErrorKind.type_mismatch, "$")
    var invalid_text = invalid_utf8_string()
    defer: invalid_text.release()
    expect_encode_at_failure[string.String](
        string_c,
        const_ptr_of(invalid_text),
        "$.text",
        "$.text",
        codec.ErrorKind.json_invalid_utf8,
    )
    var invalid_json_string = strict.make_string(move_value(invalid_utf8_string()))
    defer: invalid_json_string.release()

    match string_c.decode_at(const_ptr_of(invalid_json_string), "$.text"):
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_invalid_utf8)
            expect_eq(err.path.as_str(), "$.text")
            err.release()
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "invalid UTF-8 JSON string accepted")

    match int_c.decode_text("{\"a\":1}"):
        Result.success as payload:
            var value = payload.value
            var local = int_c
            local.release_value(ref_of(value))
            expect(false, "object decoded as int")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.type_mismatch)
            err.release()
    match int_c.decode_text("42 trailing"):
        Result.success as payload:
            var value = payload.value
            var local = int_c
            local.release_value(ref_of(value))
            expect(false, "trailing input decoded")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_syntax)
            expect_eq(err.path.as_str(), "$")
            expect(err.line == 1)
            expect(err.column > 1)
            expect(err.offset > 0)
            err.release()
    match int_c.decode_text("{\"a\":1,\"a\":2}"):
        Result.success as payload:
            var value = payload.value
            var local = int_c
            local.release_value(ref_of(value))
            expect(false, "duplicate keys accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_duplicate_key)
            expect(err.line == 1)
            expect(err.column > 1)
            err.release()


@[test]
function test_nested_structs_ownership_and_cleanup() -> void:
    var long_c = codec.long_codec()
    defer: long_c.release()
    var bool_c = codec.bool_codec()
    defer: bool_c.release()
    var int_c = codec.int_codec()
    defer: int_c.release()
    var double_c = codec.double_codec()
    defer: double_c.release()
    var string_c = codec.string_codec()
    defer: string_c.release()
    var opt_string_c = codec.option_codec[string.String](string_c)
    defer: opt_string_c.release()
    var string_vec_c = codec.vec_codec[string.String](string_c)
    defer: string_vec_c.release()

    var geo_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(geo_fields))
    geo_fields.push(codec.field[double]("lat", double_c))
    geo_fields.push(codec.field[double]("lon", double_c))
    var geo_codec = codec.struct_codec[Geo](
        geo_fields.as_span(),
        codec.default_struct_options(),
    ) else as failure:
        failure.release()
        expect(false, "Geo codec build failed")
        return
    defer: geo_codec.release()

    var label_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(label_fields))
    label_fields.push(codec.field[string.String]("text", string_c))
    var label_codec = codec.struct_codec[Label](
        label_fields.as_span(),
        codec.default_struct_options(),
    ) else as failure:
        failure.release()
        expect(false, "Label codec build failed")
        return
    defer: label_codec.release()
    var label_vec_c = codec.vec_codec[Label](label_codec)
    defer: label_vec_c.release()
    var empty_labels = strict.make_array()
    defer: empty_labels.release()
    var empty_tags = strict.make_array()
    defer: empty_tags.release()
    var null_default = strict.make_null()
    defer: null_default.release()

    var profile_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(profile_fields))
    profile_fields.push(codec.field[long]("id", long_c))
    profile_fields.push(codec.field[bool]("active", bool_c))
    var name_field = codec.field[string.String]("name", string_c)
    profile_fields.push(name_field)
    var bio_field = codec.field[Option[string.String]]("bio", opt_string_c)
    bio_field.with_default(const_ptr_of(null_default))
    profile_fields.push(move_value(bio_field))
    var tags_field = codec.field[vec.Vec[string.String]]("tags", string_vec_c)
    tags_field.with_default(const_ptr_of(empty_tags))
    profile_fields.push(move_value(tags_field))
    var geo_field = codec.field[Geo]("geo", geo_codec)
    profile_fields.push(geo_field)
    var labels_field = codec.field[vec.Vec[Label]]("labels", label_vec_c)
    labels_field.with_default(const_ptr_of(empty_labels))
    profile_fields.push(move_value(labels_field))
    var nickname_field = codec.field[Option[string.String]]("nickname", opt_string_c)
    nickname_field.with_default(const_ptr_of(null_default))
    profile_fields.push(move_value(nickname_field))
    var profile_codec = codec.struct_codec[Profile](
        profile_fields.as_span(),
        codec.default_struct_options(),
    ) else as failure:
        failure.release()
        expect(false, "Profile codec build failed")
        return
    defer: profile_codec.release()

    let input_text = "{\"id\":9007199254740993,\"active\":true,\"name\":\"An\",\"bio\":\"Đà Nẵng\",\"tags\":[\"a\",\"b\"],\"geo\":{\"lat\":16.0544,\"lon\":108.2022},\"labels\":[{\"text\":\"first\"},{\"text\":\"second\"}]}"
    var parsed = strict.parse(input_text) else as failure:
        failure.release()
        expect(false, "profile input parse failed")
        return
    var profile = profile_codec.decode(const_ptr_of(parsed)) else as failure:
        parsed.release()
        failure.release()
        expect(false, "profile decode failed")
        return
    # Release the parsed input before inspecting decoded owned text.
    parsed.release()
    expect_eq(profile.id, 9007199254740993l)
    expect(profile.active)
    expect_eq(profile.name.as_str(), "An")
    expect(profile.bio.is_some())
    match profile.bio:
        Option.some as payload:
            expect_eq(payload.value.as_str(), "Đà Nẵng")
        Option.none:
            expect(false, "bio missing")
    expect_eq(profile.tags.len(), 2z)
    let first_tag = profile.tags.get(0) else:
        expect(false, "tag 0 missing")
        profile_codec.release_value(ref_of(profile))
        return
    expect_eq(unsafe: read(first_tag).as_str(), "a")
    expect(profile.geo.lat == 16.0544)
    expect_eq(profile.labels.len(), 2z)
    let second_label = profile.labels.get(1) else:
        expect(false, "label 1 missing")
        profile_codec.release_value(ref_of(profile))
        return
    expect_eq(unsafe: read(second_label).text.as_str(), "second")
    expect(profile.nickname.is_none())

    var encoded = profile_codec.encode_text(const_ptr_of(profile)) else as failure:
        profile_codec.release_value(ref_of(profile))
        failure.release()
        expect(false, "profile encode failed")
        return
    expect_eq(
        encoded.as_str(),
        "{\"active\":true,\"bio\":\"Đà Nẵng\",\"geo\":{\"lat\":16.0544,\"lon\":108.2022},\"id\":9007199254740993,\"labels\":[{\"text\":\"first\"},{\"text\":\"second\"}],\"name\":\"An\",\"nickname\":null,\"tags\":[\"a\",\"b\"]}",
    )
    var reparsed = profile_codec.decode_text(encoded.as_str()) else as failure:
        encoded.release()
        profile_codec.release_value(ref_of(profile))
        failure.release()
        expect(false, "profile reparse failed")
        return
    defer: profile_codec.release_value(ref_of(reparsed))
    expect_eq(reparsed.name.as_str(), "An")
    expect(reparsed.nickname.is_none())
    encoded.release()
    profile_codec.release_value(ref_of(profile))

    # Missing nested required field.
    expect_decode_failure[Profile](
        profile_codec,
        "{\"id\":1,\"active\":false,\"name\":\"x\",\"geo\":{\"lat\":1.0}}",
        codec.ErrorKind.missing_field,
        "$.geo.lon",
    )
    expect_decode_failure[Profile](
        profile_codec,
        "[]",
        codec.ErrorKind.type_mismatch,
        "$",
    )
    expect_decode_failure[Profile](
        profile_codec,
        "{\"id\":1,\"active\":false,\"name\":\"x\",\"geo\":{\"lat\":1.0,\"lon\":2.0},\"tags\":[\"a\",2]}",
        codec.ErrorKind.type_mismatch,
        "$.tags[1]",
    )
    # Partial failure cleanup: valid owned fields before the invalid nested
    # field, including a vector element that already owns text.
    expect_decode_failure[Profile](
        profile_codec,
        "{\"id\":1,\"active\":false,\"name\":\"owned\",\"bio\":\"kept\",\"tags\":[\"t1\",\"t2\"],\"geo\":{\"lat\":\"bad\",\"lon\":2.0}}",
        codec.ErrorKind.type_mismatch,
        "$.geo.lat",
    )
    expect_decode_failure[Profile](
        profile_codec,
        "{\"id\":1,\"active\":false,\"name\":\"owned\",\"bio\":\"kept\",\"tags\":[\"t1\"],\"geo\":{\"lat\":1.0,\"lon\":2.0},\"labels\":[{\"text\":\"ok\"},{\"text\":3}]}",
        codec.ErrorKind.type_mismatch,
        "$.labels[1].text",
    )
    # Encode failure cleanup after earlier fields were serialized.
    var broken = Profile(
        id = 7,
        active = true,
        name = invalid_utf8_string(),
        bio = Option[string.String].none,
        tags = vec.Vec[string.String].create(),
        geo = Geo(lat = 1.0, lon = 2.0),
        labels = vec.Vec[Label].create(),
        nickname = Option[string.String].none,
    )
    defer:
        broken.name.release()
        broken.tags.release()
        broken.labels.release()
    expect_encode_failure[Profile](
        profile_codec,
        const_ptr_of(broken),
        "$.name",
        codec.ErrorKind.json_invalid_utf8,
    )

    # Retained inner codec remains usable after the caller releases its own ref.
    var shared_inner = codec.string_codec()
    var shared_vec = codec.vec_codec[string.String](shared_inner)
    shared_inner.release()
    defer: shared_vec.release()
    var shared_decoded = shared_vec.decode_text("[\"retained\"]") else as failure:
        failure.release()
        expect(false, "retained codec decode failed")
        return
    defer: shared_vec.release_value(ref_of(shared_decoded))
    let shared_item = shared_decoded.get(0) else:
        expect(false, "shared item missing")
        return
    expect_eq(unsafe: read(shared_item).as_str(), "retained")


@[test]
function test_struct_policies_rename_defaults_and_skips() -> void:
    var string_c = codec.string_codec()
    defer: string_c.release()
    var int_c = codec.int_codec()
    defer: int_c.release()
    var opt_string_c = codec.option_codec[string.String](string_c)
    defer: opt_string_c.release()
    var null_default = strict.make_null()
    defer: null_default.release()
    var count_default = strict.make_int(5)
    defer: count_default.release()

    var fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(fields))
    var name_field = codec.field[string.String]("name", string_c)
    name_field.renamed("full_name")
    fields.push(move_value(name_field))
    var count_field = codec.field[int]("count", int_c)
    count_field.with_default(const_ptr_of(count_default))
    fields.push(move_value(count_field))
    var secret_field = codec.field[string.String]("secret", string_c)
    secret_field.skipped()
    fields.push(move_value(secret_field))
    var cache_field = codec.field[int]("cache", int_c)
    cache_field.skip_encoding()
    fields.push(move_value(cache_field))
    var note_field = codec.field[Option[string.String]]("note", opt_string_c)
    note_field.skip_decoding()
    note_field.with_default(const_ptr_of(null_default))
    fields.push(move_value(note_field))

    var strict_codec = codec.struct_codec[PoliciesRecord](
        fields.as_span(),
        codec.default_struct_options(),
    ) else as failure:
        failure.release()
        expect(false, "policies codec build failed")
        return
    defer: strict_codec.release()

    var record = PoliciesRecord(
        name = string.String.from_str("An"),
        count = 3,
        secret = string.String.from_str("hide-me"),
        cache = 99,
        note = Option[string.String].some(value = string.String.from_str("shown")),
    )
    defer:
        record.name.release()
        record.secret.release()
        match record.note:
            Option.some as payload:
                payload.value.release()
            Option.none:
                pass
    var encoded = strict_codec.encode_text(const_ptr_of(record)) else as failure:
        failure.release()
        expect(false, "policies encode failed")
        return
    expect_eq(encoded.as_str(), "{\"count\":3,\"full_name\":\"An\",\"note\":\"shown\"}")
    encoded.release()

    var decoded = strict_codec.decode_text(
        "{\"full_name\":\"Binh\",\"count\":4,\"secret\":\"ignored\",\"cache\":9,\"note\":\"ignored\"}",
    ) else as failure:
        failure.release()
        expect(false, "policies decode failed")
        return
    defer: strict_codec.release_value(ref_of(decoded))
    expect_eq(decoded.name.as_str(), "Binh")
    expect_eq(decoded.count, 4)
    expect(decoded.secret.is_empty())
    expect_eq(decoded.cache, 9)
    expect(decoded.note.is_none())

    # Missing count uses its explicit default; cache has no default and is
    # required under MissingFieldsPolicy.error.
    var defaults_decoded = strict_codec.decode_text(
        "{\"full_name\":\"Chi\",\"cache\":8}",
    ) else as failure:
        failure.release()
        expect(false, "policy default decode failed")
        return
    defer: strict_codec.release_value(ref_of(defaults_decoded))
    expect_eq(defaults_decoded.count, 5)
    expect_eq(defaults_decoded.cache, 8)
    expect_eq(defaults_decoded.name.as_str(), "Chi")

    expect_decode_failure[PoliciesRecord](
        strict_codec,
        "{\"full_name\":\"D\",}",
        codec.ErrorKind.json_syntax,
        "$",
    )
    expect_decode_failure[PoliciesRecord](
        strict_codec,
        "{\"full_name\":\"D\"}",
        codec.ErrorKind.missing_field,
        "$.cache",
    )
    expect_decode_failure[PoliciesRecord](
        strict_codec,
        "{\"full_name\":\"D\",\"cache\":1,\"extra.key\":true}",
        codec.ErrorKind.unknown_field,
        "$[\"extra.key\"]",
    )
    expect_decode_failure[PoliciesRecord](
        strict_codec,
        "{\"name\":\"D\",\"cache\":1}",
        codec.ErrorKind.unknown_field,
        "$.name",
    )

    let ignore_options = codec.StructOptions(
        unknown_fields = codec.UnknownFieldsPolicy.ignore,
        missing_fields = codec.MissingFieldsPolicy.zero,
    )
    var relaxed_codec = codec.struct_codec[PoliciesRecord](
        fields.as_span(),
        ignore_options,
    ) else as failure:
        failure.release()
        expect(false, "relaxed policies build failed")
        return
    defer: relaxed_codec.release()
    var relaxed = relaxed_codec.decode_text(
        "{\"full_name\":\"Dung\",\"legacy\":123,\"note\":\"ignored\"}",
    ) else as failure:
        failure.release()
        expect(false, "relaxed decode failed")
        return
    defer: relaxed_codec.release_value(ref_of(relaxed))
    expect_eq(relaxed.name.as_str(), "Dung")
    expect_eq(relaxed.count, 5)
    expect_eq(relaxed.cache, 0)
    expect(relaxed.note.is_none())
    expect(relaxed.secret.is_empty())
    var relaxed_text = relaxed_codec.encode_text(const_ptr_of(relaxed)) else as failure:
        failure.release()
        expect(false, "relaxed encode failed")
        return
    expect_eq(relaxed_text.as_str(), "{\"count\":5,\"full_name\":\"Dung\",\"note\":null}")
    relaxed_text.release()

    # Builder validation: missing, extra, duplicate, duplicate JSON name and
    # wrong codec type are rejected before the codec exists.
    var missing_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(missing_fields))
    missing_fields.push(codec.field[string.String]("name", string_c))
    match codec.struct_codec[PoliciesRecord](
        missing_fields.as_span(),
        codec.default_struct_options(),
    ):
        Result.success as payload:
            var unexpected = payload.value
            unexpected.release()
            expect(false, "missing field specs accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            expect(err.message.as_str().contains_substring("missing field spec"))
            err.release()

    var extra_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(extra_fields))
    extra_fields.push(codec.field[string.String]("name", string_c))
    extra_fields.push(codec.field[int]("count", int_c))
    extra_fields.push(codec.field[string.String]("secret", string_c))
    extra_fields.push(codec.field[int]("cache", int_c))
    extra_fields.push(codec.field[Option[string.String]]("note", opt_string_c))
    extra_fields.push(codec.field[int]("unknown", int_c))
    match codec.struct_codec[PoliciesRecord](
        extra_fields.as_span(),
        codec.default_struct_options(),
    ):
        Result.success as payload:
            var unexpected = payload.value
            unexpected.release()
            expect(false, "extra field spec accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            expect(err.message.as_str().contains_substring("does not match any reflected field"))
            err.release()

    var duplicate_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(duplicate_fields))
    duplicate_fields.push(codec.field[string.String]("name", string_c))
    duplicate_fields.push(codec.field[string.String]("name", string_c))
    match codec.struct_codec[PoliciesRecord](
        duplicate_fields.as_span(),
        codec.default_struct_options(),
    ):
        Result.success as payload:
            var unexpected = payload.value
            unexpected.release()
            expect(false, "duplicate field spec accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            err.release()

    var duplicate_json_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(duplicate_json_fields))
    duplicate_json_fields.push(codec.field[string.String]("name", string_c))
    var renamed_same = codec.field[int]("count", int_c)
    renamed_same.renamed("name")
    duplicate_json_fields.push(move_value(renamed_same))
    match codec.struct_codec[PoliciesRecord](
        duplicate_json_fields.as_span(),
        codec.default_struct_options(),
    ):
        Result.success as payload:
            var unexpected = payload.value
            unexpected.release()
            expect(false, "duplicate JSON name accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            err.release()

    var wrong_type_fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(wrong_type_fields))
    wrong_type_fields.push(codec.field[int]("name", int_c))
    wrong_type_fields.push(codec.field[int]("count", int_c))
    wrong_type_fields.push(codec.field[string.String]("secret", string_c))
    wrong_type_fields.push(codec.field[int]("cache", int_c))
    wrong_type_fields.push(codec.field[Option[string.String]]("note", opt_string_c))
    match codec.struct_codec[PoliciesRecord](
        wrong_type_fields.as_span(),
        codec.default_struct_options(),
    ):
        Result.success as payload:
            var unexpected = payload.value
            unexpected.release()
            expect(false, "wrong field codec type accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            expect(err.message.as_str().contains_substring("type does not match"))
            err.release()


@[test]
function test_enum_codecs_and_errors() -> void:
    var offset_codec = codec.enum_codec[Offset]() else as failure:
        failure.release()
        expect(false, "Offset enum codec failed")
        return
    defer: offset_codec.release()
    var priority_codec = codec.enum_codec[Priority]() else as failure:
        failure.release()
        expect(false, "Priority enum codec failed")
        return
    defer: priority_codec.release()

    let offset = Offset.neg
    var offset_text = offset_codec.encode_text(const_ptr_of(offset)) else as failure:
        failure.release()
        expect(false, "Offset encode failed")
        return
    expect_eq(offset_text.as_str(), "\"neg\"")
    offset_text.release()
    var offset_decoded = offset_codec.decode_text("\"neg\"") else as failure:
        failure.release()
        expect(false, "Offset decode failed")
        return
    expect(offset_decoded == Offset.neg)
    var reencoded_offset = offset_codec.encode_text(const_ptr_of(offset_decoded)) else as failure:
        failure.release()
        expect(false, "Offset re-encode failed")
        return
    expect_eq(reencoded_offset.as_str(), "\"neg\"")
    reencoded_offset.release()
    var pos_decoded = offset_codec.decode_text("\"pos\"") else as failure:
        failure.release()
        expect(false, "Offset pos decode failed")
        return
    expect(pos_decoded == Offset.pos)
    expect_decode_failure[Offset](offset_codec, "\"missing\"", codec.ErrorKind.unknown_enum_member, "$")
    expect_decode_failure[Offset](offset_codec, "42", codec.ErrorKind.type_mismatch, "$")
    expect_decode_failure[Offset](offset_codec, "\"\"", codec.ErrorKind.unknown_enum_member, "$")

    let priority = Priority.high
    var priority_text = priority_codec.encode_text(const_ptr_of(priority)) else as failure:
        failure.release()
        expect(false, "Priority encode failed")
        return
    expect_eq(priority_text.as_str(), "\"high\"")
    priority_text.release()
    var priority_decoded = priority_codec.decode_text("\"high\"") else as failure:
        failure.release()
        expect(false, "Priority decode failed")
        return
    expect(priority_decoded == Priority.high)
    var low_decoded = priority_codec.decode_text("\"low\"") else as failure:
        failure.release()
        expect(false, "Priority low decode failed")
        return
    expect(low_decoded == Priority.low)
    expect_decode_failure[Priority](priority_codec, "\"urgent\"", codec.ErrorKind.unknown_enum_member, "$")


@[test]
function test_tagged_variant_fixture_and_cleanup() -> void:
    var arms = vec.Vec[codec.VariantArm[Shape]].create()
    defer: codec.release_variant_arms[Shape](ref_of(arms))
    arms.push(codec.variant_arm[Shape](
        "circle", shape_is_circle, encode_circle, decode_circle, release_circle,
    ))
    arms.push(codec.variant_arm[Shape](
        "rect", shape_is_rectangle, encode_rectangle, decode_rectangle, release_rectangle,
    ))
    arms.push(codec.variant_arm[Shape](
        "empty", shape_is_empty, encode_empty, decode_empty, release_empty,
    ))
    var shape_codec = codec.tagged_variant_codec[Shape](arms.as_span()) else as failure:
        failure.release()
        expect(false, "Shape codec build failed")
        return
    defer: shape_codec.release()

    let circle = Shape.circle(radius = 2.5)
    var circle_text = shape_codec.encode_text(const_ptr_of(circle)) else as failure:
        failure.release()
        expect(false, "circle encode failed")
        return
    expect_eq(circle_text.as_str(), "{\"payload\":{\"radius\":2.5},\"tag\":\"circle\"}")
    circle_text.release()

    let empty = Shape.empty
    var empty_text = shape_codec.encode_text(const_ptr_of(empty)) else as failure:
        failure.release()
        expect(false, "empty encode failed")
        return
    expect_eq(empty_text.as_str(), "{\"payload\":null,\"tag\":\"empty\"}")
    empty_text.release()

    var empty_decoded = shape_codec.decode_text("{\"tag\":\"empty\",\"payload\":null}") else as failure:
        failure.release()
        expect(false, "empty decode failed")
        return
    defer: shape_codec.release_value(ref_of(empty_decoded))
    match empty_decoded:
        Shape.empty:
            pass
        _:
            expect(false, "empty decoded to wrong arm")

    var rect_text = shape_codec.decode_text(
        "{\"tag\":\"rect\",\"payload\":{\"width\":3.0,\"height\":4.0,\"label\":\"box\"}}",
    )
    var rect = rect_text else as failure:
        failure.release()
        expect(false, "rect decode failed")
        return
    defer: shape_codec.release_value(ref_of(rect))
    match rect:
        Shape.rectangle as payload:
            expect_eq(payload.label.as_str(), "box")
            expect(payload.width == 3.0)
            expect(payload.height == 4.0)
        _:
            expect(false, "rect decoded to wrong arm")
    var rect_encoded = shape_codec.encode_text(const_ptr_of(rect)) else as failure:
        failure.release()
        expect(false, "rect encode failed")
        return
    expect_eq(
        rect_encoded.as_str(),
        "{\"payload\":{\"height\":4.0,\"label\":\"box\",\"width\":3.0},\"tag\":\"rect\"}",
    )
    rect_encoded.release()

    # Dispatcher errors.
    match shape_codec.decode_text("{\"tag\":\"nope\",\"payload\":null}"):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "unknown tag accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.unknown_variant_tag)
            expect_eq(err.path.as_str(), "$.tag")
            expect_eq(err.message.as_str(), "unknown tagged variant")
            err.release()
    match shape_codec.decode_text("{\"payload\":null}"):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "missing tag accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.missing_field)
            expect_eq(err.path.as_str(), "$.tag")
            err.release()
    match shape_codec.decode_text("{\"tag\":\"circle\"}"):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "missing payload accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.missing_field)
            expect_eq(err.path.as_str(), "$.payload")
            err.release()
    match shape_codec.decode_text("{\"tag\":7,\"payload\":null}"):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "non-string tag accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.type_mismatch)
            expect_eq(err.path.as_str(), "$.tag")
            err.release()
    match shape_codec.decode_text("{\"tag\":\"empty\",\"payload\":null,\"extra\":1}"):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "unknown variant wrapper field accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.unknown_field)
            expect_eq(err.path.as_str(), "$.extra")
            err.release()
    match shape_codec.decode_text("{\"tag\":\"circle\",\"payload\":{\"other\":1}}"):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "missing circle radius accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.missing_field)
            expect_eq(err.path.as_str(), "$.payload.radius")
            err.release()
    # Partial payload cleanup: label string is allocated before width validation.
    match shape_codec.decode_text(
        "{\"tag\":\"rect\",\"payload\":{\"label\":\"temp\",\"height\":4.0}}",
    ):
        Result.success as payload:
            var value = payload.value
            shape_codec.release_value(ref_of(value))
            expect(false, "missing rectangle width accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.missing_field)
            expect_eq(err.path.as_str(), "$.payload.width")
            err.release()

    # Duplicate/empty arm tags are rejected.
    var duplicate_arms = vec.Vec[codec.VariantArm[Shape]].create()
    defer: codec.release_variant_arms[Shape](ref_of(duplicate_arms))
    duplicate_arms.push(codec.variant_arm[Shape](
        "same", shape_is_circle, encode_circle, decode_circle, release_circle,
    ))
    duplicate_arms.push(codec.variant_arm[Shape](
        "same", shape_is_empty, encode_empty, decode_empty, release_empty,
    ))
    match codec.tagged_variant_codec[Shape](duplicate_arms.as_span()):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "duplicate variant tag accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.invalid_config)
            err.release()


@[test]
function test_vec_limits_roundtrip_and_old_save_preservation() -> void:
    var int_c = codec.int_codec()
    defer: int_c.release()
    var vec_c = codec.vec_codec[int](int_c)
    defer: vec_c.release()

    let default_limits = strict.default_limits()
    expect_eq(default_limits.max_items, 65536z)
    expect(default_limits.max_bytes > 0z)
    expect(default_limits.max_depth > 0z)

    var at_limit = vec.Vec[int].with_capacity(65536z)
    defer: at_limit.release()
    while at_limit.len() < 65535z:
        at_limit.push(1)
    var text_65535 = vec_c.encode_text(const_ptr_of(at_limit)) else as failure:
        failure.release()
        expect(false, "default encode of 65,535 items failed")
        return
    var decoded_65535 = vec_c.decode_text(text_65535.as_str()) else as failure:
        text_65535.release()
        failure.release()
        expect(false, "default decode of 65,535 items failed")
        return
    expect_eq(decoded_65535.len(), 65535z)
    vec_c.release_value(ref_of(decoded_65535))
    text_65535.release()

    at_limit.push(1)
    var text_65536 = vec_c.encode_text(const_ptr_of(at_limit)) else as failure:
        failure.release()
        expect(false, "default encode of 65,536 items failed")
        return
    var decoded_65536 = vec_c.decode_text(text_65536.as_str()) else as failure:
        text_65536.release()
        failure.release()
        expect(false, "default decode of 65,536 items failed")
        return
    expect_eq(decoded_65536.len(), 65536z)
    vec_c.release_value(ref_of(decoded_65536))
    text_65536.release()

    at_limit.push(1)
    match vec_c.encode_text(const_ptr_of(at_limit)):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "default encode of 65,537 items accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            expect_eq(err.path.as_str(), "$")
            expect(err.message.as_str().len > 0)
            err.release()

    let generous = strict.Limits(
        max_bytes = 32z * 1024z * 1024z,
        max_depth = 64z,
        max_items = 65537z,
    )
    var generous_over_text = vec_c.encode_text_with_limits(const_ptr_of(at_limit), generous) else as failure:
        failure.release()
        expect(false, "explicit-limit encode of 65,537 items failed")
        return
    defer: generous_over_text.release()
    var generous_over_decoded = vec_c.decode_text_with_limits(
        generous_over_text.as_str(),
        generous,
    ) else as failure:
        failure.release()
        expect(false, "explicit-limit decode of 65,537 items failed")
        return
    defer: vec_c.release_value(ref_of(generous_over_decoded))
    expect_eq(generous_over_decoded.len(), 65537z)
    match vec_c.decode_text(generous_over_text.as_str()):
        Result.success as payload:
            var value = payload.value
            vec_c.release_value(ref_of(value))
            expect(false, "default decode of 65,537 items accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            err.release()

    let small = strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 3)
    var four = vec.Vec[int].create()
    defer: four.release()
    var push_index: ptr_uint = 0
    while push_index < 4:
        four.push(1)
        push_index += 1
    match vec_c.encode_text_with_limits(const_ptr_of(four), small):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "encode item limit accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            err.release()
    match vec_c.decode_text_with_limits("[1,2,3,4]", small):
        Result.success as payload:
            var value = payload.value
            vec_c.release_value(ref_of(value))
            expect(false, "decode item limit accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            err.release()

    let byte_fit = strict.Limits(max_bytes = 7, max_depth = 8, max_items = 3)
    var three = vec.Vec[int].create()
    defer: three.release()
    three.push(1)
    three.push(2)
    three.push(3)
    var fit_text = vec_c.encode_text_with_limits(const_ptr_of(three), byte_fit) else as failure:
        failure.release()
        expect(false, "encode byte boundary failed")
        return
    expect_eq(fit_text.as_str(), "[1,2,3]")
    fit_text.release()
    let byte_short = strict.Limits(max_bytes = 6, max_depth = 8, max_items = 3)
    match vec_c.encode_text_with_limits(const_ptr_of(three), byte_short):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "encode byte quota accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_quota)
            err.release()
    match vec_c.decode_text_with_limits("[1,2,3]", byte_short):
        Result.success as payload:
            var value = payload.value
            vec_c.release_value(ref_of(value))
            expect(false, "decode byte quota accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_quota)
            err.release()

    var string_c = codec.string_codec()
    defer: string_c.release()
    var escaped = string.String.from_str("a\n")
    defer: escaped.release()
    let escaped_fit = strict.Limits(max_bytes = 5, max_depth = 8, max_items = 8)
    var escaped_text = string_c.encode_text_with_limits(const_ptr_of(escaped), escaped_fit) else as failure:
        failure.release()
        expect(false, "escaped string boundary encode failed")
        return
    expect_eq(escaped_text.as_str(), "\"a\\n\"")
    escaped_text.release()
    let escaped_short = strict.Limits(max_bytes = 4, max_depth = 8, max_items = 8)
    match string_c.encode_text_with_limits(const_ptr_of(escaped), escaped_short):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "oversized escaped output accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_quota)
            err.release()
    match string_c.decode_text_with_limits("\"a\\n\"", escaped_short):
        Result.success as payload:
            var value = payload.value
            string_c.release_value(ref_of(value))
            expect(false, "oversized escaped input accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_quota)
            err.release()

    var multibyte = string.String.from_str("éé")
    defer: multibyte.release()
    let utf8_fit = strict.Limits(max_bytes = 6, max_depth = 8, max_items = 8)
    var utf8_text = string_c.encode_text_with_limits(const_ptr_of(multibyte), utf8_fit) else as failure:
        failure.release()
        expect(false, "multibyte string boundary encode failed")
        return
    expect_eq(utf8_text.as_str(), "\"éé\"")
    utf8_text.release()
    let utf8_short = strict.Limits(max_bytes = 5, max_depth = 8, max_items = 8)
    match string_c.encode_text_with_limits(const_ptr_of(multibyte), utf8_short):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "multibyte byte quota accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_quota)
            err.release()

    let depth_fit = strict.Limits(max_bytes = 1024, max_depth = 2, max_items = 8)
    var inner_c = codec.vec_codec[int](int_c)
    defer: inner_c.release()
    var outer_c = codec.vec_codec[vec.Vec[int]](inner_c)
    defer: outer_c.release()
    var outer = vec.Vec[vec.Vec[int]].create()
    defer: outer.release()
    var inner = vec.Vec[int].create()
    defer: inner.release()
    inner.push(1)
    inner.push(2)
    outer.push(move_value(inner))
    var nested_text = outer_c.encode_text_with_limits(const_ptr_of(outer), depth_fit) else as failure:
        failure.release()
        expect(false, "encode depth boundary failed")
        return
    expect_eq(nested_text.as_str(), "[[1,2]]")
    nested_text.release()
    let depth_short = strict.Limits(max_bytes = 1024, max_depth = 1, max_items = 8)
    match outer_c.encode_text_with_limits(const_ptr_of(outer), depth_short):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "encode depth limit accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            err.release()
    match outer_c.decode_text_with_limits("[[1,2]]", depth_short):
        Result.success as payload:
            var value = payload.value
            outer_c.release_value(ref_of(value))
            expect(false, "decode depth limit accepted")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            err.release()

    let generous_small = strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 4)
    var generous_text = vec_c.encode_text_with_limits(const_ptr_of(four), generous_small) else as failure:
        failure.release()
        expect(false, "explicit generous encode failed")
        return
    defer: generous_text.release()
    var generous_decoded = vec_c.decode_text_with_limits(generous_text.as_str(), generous_small) else as failure:
        failure.release()
        expect(false, "explicit generous decode failed")
        return
    defer: vec_c.release_value(ref_of(generous_decoded))
    expect_eq(generous_decoded.len(), 4z)

    var root = fs.create_temporary_directory_in_system_temp("mt-json-codec-save-") else as failure:
        failure.release()
        expect(false, "temp dir creation failed")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var err = failure.error
                err.release()
        root.release()
    var save_path = path_ops.join(root.as_str(), "save.json")
    defer: save_path.release()
    var old_vec = vec.Vec[int].create()
    defer: old_vec.release()
    old_vec.push(7)
    old_vec.push(8)
    old_vec.push(9)
    var old_text = vec_c.encode_text(const_ptr_of(old_vec)) else as failure:
        failure.release()
        expect(false, "old save encode failed")
        return
    defer: old_text.release()
    var written = durable.write_text_atomic(save_path.as_str(), old_text.as_str()) else as failure:
        failure.release()
        expect(false, "old save write failed")
        return
    expect(written.is_durable())
    written.release()
    match vec_c.encode_text(const_ptr_of(at_limit)):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "oversized default encode unexpectedly succeeded")
        Result.failure as failure:
            var err = failure.error
            expect_eq(err.kind, codec.ErrorKind.json_limit)
            err.release()
    var preserved = fs.read_text(save_path.as_str()) else as failure:
        failure.release()
        expect(false, "old save read failed")
        return
    defer: preserved.release()
    expect_eq(preserved.as_str(), old_text.as_str())
    var loaded = vec_c.decode_text(preserved.as_str()) else as failure:
        failure.release()
        expect(false, "preserved old save failed to load")
        return
    defer: vec_c.release_value(ref_of(loaded))
    expect_eq(loaded.len(), 3z)
    expect_eq(loaded.at(0).unwrap(), 7)
    expect_eq(loaded.at(2).unwrap(), 9)


@[test]
function test_custom_codec_and_struct_fixture() -> void:
    var string_c = codec.string_codec()
    defer: string_c.release()
    var semver_c = codec.stateless_codec[Semver](
        encode_semver,
        decode_semver,
        release_semver,
    )
    defer: semver_c.release()

    var fields = vec.Vec[codec.FieldSpec].create()
    defer: codec.release_fields(ref_of(fields))
    fields.push(codec.field[string.String]("name", string_c))
    fields.push(codec.field[Semver]("version", semver_c))
    var release_codec = codec.struct_codec[Release](
        fields.as_span(),
        codec.default_struct_options(),
    ) else as failure:
        failure.release()
        expect(false, "Release codec build failed")
        return
    defer: release_codec.release()

    var record = Release(
        name = string.String.from_str("milktea"),
        version = Semver(major = 1, minor = 2, patch = 3),
    )
    defer: record.name.release()
    var text = release_codec.encode_text(const_ptr_of(record)) else as failure:
        failure.release()
        expect(false, "Release encode failed")
        return
    expect_eq(text.as_str(), "{\"name\":\"milktea\",\"version\":\"1.2.3\"}")
    text.release()
    var decoded = release_codec.decode_text("{\"name\":\"boba\",\"version\":\"0.41.0\"}") else as failure:
        failure.release()
        expect(false, "Release decode failed")
        return
    defer: release_codec.release_value(ref_of(decoded))
    expect_eq(decoded.name.as_str(), "boba")
    expect_eq(decoded.version.major, 0)
    expect_eq(decoded.version.minor, 41)
    expect_eq(decoded.version.patch, 0)

    expect_decode_failure[Release](
        release_codec,
        "{\"name\":\"x\",\"version\":\"1.2\"}",
        codec.ErrorKind.invalid_value,
        "$.version",
    )
    expect_decode_failure[Release](
        release_codec,
        "{\"name\":\"x\",\"version\":\"1.2.10000\"}",
        codec.ErrorKind.out_of_range,
        "$.version",
    )
    expect_decode_failure[Release](
        release_codec,
        "{\"name\":\"x\",\"version\":\"1.two.3\"}",
        codec.ErrorKind.out_of_range,
        "$.version",
    )
    expect_decode_failure[Release](
        release_codec,
        "{\"name\":\"x\",\"version\":123}",
        codec.ErrorKind.type_mismatch,
        "$.version",
    )
    expect_decode_failure[Release](
        release_codec,
        "{\"name\":\"x\",\"version\":\"1.2.3\",\"extra\":1}",
        codec.ErrorKind.unknown_field,
        "$.extra",
    )
    # Decode failure after the owned name field was allocated cleans it up.
    expect_decode_failure[Release](
        release_codec,
        "{\"name\":\"owned-name\",\"version\":\"bad\"}",
        codec.ErrorKind.invalid_value,
        "$.version",
    )
    var too_large = Release(
        name = string.String.from_str("x"),
        version = Semver(major = 100000, minor = 0, patch = 0),
    )
    defer: too_large.name.release()
    expect_encode_failure[Release](
        release_codec,
        const_ptr_of(too_large),
        "$.version",
        codec.ErrorKind.out_of_range,
    )
