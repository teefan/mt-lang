import std.fmt as fmt
import std.json.strict as strict
import std.string as string


@[test]
function test_exact_integers_and_overflow() -> void:
    var max_value = strict.parse("9223372036854775807") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: max_value.release()
    expect_eq(max_value.as_int(), Option[long].some(value = 9223372036854775807l))

    var min_value = strict.parse("-9223372036854775808") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: min_value.release()
    expect_eq(min_value.as_int(), Option[long].some(value = -9223372036854775808l))

    var safe = strict.parse("9007199254740993") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: safe.release()
    expect_eq(safe.as_int(), Option[long].some(value = 9007199254740993l))
    var rendered = strict.render(safe) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: rendered.release()
    expect_eq(rendered.as_str(), "9007199254740993")

    var zero_neg = strict.parse("-0") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: zero_neg.release()
    expect(zero_neg.is_int())
    expect_eq(zero_neg.as_int(), Option[long].some(value = 0))

    expect_parse_error("9223372036854775808", strict.ErrorKind.number_out_of_range, 1, 1, 0)
    expect_parse_error("-9223372036854775809", strict.ErrorKind.number_out_of_range, 1, 1, 0)
    expect_parse_error("999999999999999999999999999999", strict.ErrorKind.number_out_of_range, 1, 1, 0)
    expect_parse_error("1e999", strict.ErrorKind.number_out_of_range, 1, 1, 0)
    expect_parse_error("-1.5e999", strict.ErrorKind.number_out_of_range, 1, 1, 0)


@[test]
function test_strings_decoding_and_escapes() -> void:
    var decoded = strict.parse("\"A\\u00e9\\ud83d\\ude00\\u0000B\\n\\t\\\"\\\\\\/\"") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: decoded.release()
    expect_eq(decoded.as_string(), Option[str].some(value = "Aé😀\0B\n\t\"\\/"))
    var rendered = strict.render(decoded) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: rendered.release()
    expect_eq(rendered.as_str(), "\"Aé😀\\u0000B\\n\\t\\\"\\\\/\"")

    var raw_unicode = strict.parse("\"héllo 日本語\"") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: raw_unicode.release()
    expect_eq(raw_unicode.as_string(), Option[str].some(value = "héllo 日本語"))

    expect_parse_error("  \"\\x\"", strict.ErrorKind.syntax, 1, 5, 4)
    expect_parse_error("\"\\u12\"", strict.ErrorKind.syntax, 1, 6, 5)
    expect_parse_error("\"\\u12xz\"", strict.ErrorKind.syntax, 1, 6, 5)
    expect_parse_error("\"\\ud800\"", strict.ErrorKind.syntax, 1, 8, 7)
    expect_parse_error("\"\\udc00\"", strict.ErrorKind.syntax, 1, 8, 7)
    expect_parse_error("\"\\ud800\\u0041\"", strict.ErrorKind.syntax, 1, 14, 13)
    expect_parse_error("\"unterminated", strict.ErrorKind.syntax, 1, 14, 13)
    expect_parse_error("\"raw\ncontrol\"", strict.ErrorKind.syntax, 1, 5, 4)

    var raw_nul = string.String.with_capacity(3)
    defer: raw_nul.release()
    raw_nul.push_byte(34)
    raw_nul.push_byte(0)
    raw_nul.push_byte(34)
    expect_parse_error(raw_nul.as_str(), strict.ErrorKind.syntax, 1, 2, 1)

    var invalid_render_input = string.String.with_capacity(2)
    invalid_render_input.push_byte(0xC0)
    invalid_render_input.push_byte(0x80)
    var invalid_value = strict.make_string(move_value(invalid_render_input))
    defer: invalid_value.release()
    match strict.render(invalid_value):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "invalid UTF-8 string rendered")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.invalid_utf8)
            failure.error.release()


@[test]
function test_duplicate_decoded_keys_and_locations() -> void:
    expect_parse_error("{\"a\":1,\"a\":2}", strict.ErrorKind.duplicate_key, 1, 8, 7)
    expect_parse_error("{\"a\":1,\"\\u0061\":2}", strict.ErrorKind.duplicate_key, 1, 8, 7)
    expect_parse_error("{\"é\":1,\"\\u00e9\":2}", strict.ErrorKind.duplicate_key, 1, 9, 8)
    expect_parse_error("{\n  \"a\": 1,\n  \"a\": 2\n}", strict.ErrorKind.duplicate_key, 3, 3, 14)

    var nested = strict.parse("{\"outer\":{\"x\":1,\"x\":2}}") else as failure:
        expect_eq(failure.kind, strict.ErrorKind.duplicate_key)
        failure.release()
        return
    nested.release()
    expect(false, "duplicate nested key accepted")


@[test]
function test_invalid_utf8_locations() -> void:
    expect_invalid_utf8(array[ubyte, 4](91, 34, 192, 34), 2, 1, 3)
    expect_invalid_utf8(array[ubyte, 4](91, 34, 128, 34), 2, 1, 3)
    expect_invalid_utf8(array[ubyte, 5](91, 34, 237, 160, 128), 2, 1, 3)
    expect_invalid_utf8(array[ubyte, 4](34, 226, 130, 34), 1, 1, 2)
    expect_invalid_utf8(array[ubyte, 4](34, 244, 144, 128), 1, 1, 2)
    expect_invalid_utf8(array[ubyte, 4](34, 65, 10, 192), 3, 2, 1)


@[test]
function test_numbers_syntax_and_trailing_input() -> void:
    expect_parse_error("01", strict.ErrorKind.syntax, 1, 2, 1)
    expect_parse_error("-", strict.ErrorKind.syntax, 1, 2, 1)
    expect_parse_error("1.", strict.ErrorKind.syntax, 1, 3, 2)
    expect_parse_error("1.e2", strict.ErrorKind.syntax, 1, 3, 2)
    expect_parse_error("1e", strict.ErrorKind.syntax, 1, 3, 2)
    expect_parse_error("1e+", strict.ErrorKind.syntax, 1, 4, 3)
    expect_parse_error(".5", strict.ErrorKind.syntax, 1, 1, 0)
    expect_parse_error("+1", strict.ErrorKind.syntax, 1, 1, 0)
    expect_parse_error("tru", strict.ErrorKind.syntax, 1, 1, 0)
    expect_parse_error("nulx", strict.ErrorKind.syntax, 1, 1, 0)
    expect_parse_error("[1,]", strict.ErrorKind.syntax, 1, 4, 3)
    expect_parse_error("{\"a\":1,}", strict.ErrorKind.syntax, 1, 8, 7)
    expect_parse_error("[1] trailing", strict.ErrorKind.syntax, 1, 5, 4)
    expect_parse_error("1 2", strict.ErrorKind.syntax, 1, 3, 2)
    expect_parse_error("", strict.ErrorKind.syntax, 1, 1, 0)
    expect_parse_error("   \n  ", strict.ErrorKind.syntax, 2, 3, 6)
    expect_parse_error("[\n  1,\n  x\n]", strict.ErrorKind.syntax, 3, 3, 9)


@[test]
function test_depth_item_and_size_limits() -> void:
    var two_deep = strict.parse_with_limits(
        "[[1]]", strict.Limits(max_bytes = 1024, max_depth = 2, max_items = 8)
    ) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    two_deep.release()
    match strict.parse_with_limits("[[[1]]]", strict.Limits(max_bytes = 1024, max_depth = 2, max_items = 8)):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "depth limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            expect_eq(failure.error.line, 1)
            expect_eq(failure.error.column, 3)
            expect_eq(failure.error.offset, 2)
            failure.error.release()
    match strict.parse_with_limits("[[[]]]", strict.Limits(max_bytes = 1024, max_depth = 2, max_items = 8)):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "empty container depth limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()

    var fits = strict.parse_with_limits(
        "[1,2,3]", strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 3)
    ) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    fits.release()
    match strict.parse_with_limits("[1,2,3,4]", strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 3)):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "array item limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()
    var object_fits = strict.parse_with_limits(
        "{\"a\":1,\"b\":2,\"c\":3}", strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 3)
    ) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    object_fits.release()
    match strict.parse_with_limits(
        "{\"a\":1,\"b\":2,\"c\":3,\"d\":4}", strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 3)
    ):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "object item limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()
    expect_parse_with_limits_error(
        "[1,2]",
        strict.Limits(max_bytes = 4, max_depth = 8, max_items = 8),
        strict.ErrorKind.quota,
        1,
        1,
        0,
    )


@[test]
function test_render_limits_and_boundaries() -> void:
    let limits = strict.Limits(max_bytes = 1024, max_depth = 8, max_items = 3)
    let defaults = strict.default_limits()
    expect_eq(defaults.max_items, 65536z)
    expect(defaults.max_bytes > 0z)
    expect(defaults.max_depth > 0z)

    var three = strict.make_array()
    defer: three.release()
    three.push_int(1)
    three.push_int(2)
    three.push_int(3)
    var fits = strict.render_with_limits(three, limits) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect_eq(fits.as_str(), "[1,2,3]")
    fits.release()

    var four = three.clone()
    defer: four.release()
    four.push_int(4)
    match strict.render_with_limits(four, limits):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "render item limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()

    let byte_limits = strict.Limits(max_bytes = 7, max_depth = 8, max_items = 8)
    var exact = strict.render_with_limits(three, byte_limits) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect_eq(exact.as_str(), "[1,2,3]")
    exact.release()
    let short_limits = strict.Limits(max_bytes = 6, max_depth = 8, max_items = 8)
    match strict.render_with_limits(three, short_limits):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "render byte quota accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.quota)
            failure.error.release()

    var two_deep = strict.parse("[[1]]") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: two_deep.release()
    let depth_two = strict.Limits(max_bytes = 1024, max_depth = 2, max_items = 8)
    var depth_text = strict.render_with_limits(two_deep, depth_two) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect_eq(depth_text.as_str(), "[[1]]")
    depth_text.release()
    let depth_one = strict.Limits(max_bytes = 1024, max_depth = 1, max_items = 8)
    match strict.render_with_limits(two_deep, depth_one):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "render depth limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()

    var object = strict.make_object()
    defer: object.release()
    object.set_int("a", 1)
    object.set_int("b", 2)
    object.set_int("c", 3)
    var object_fits = strict.render_with_limits(object, limits) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect_eq(object_fits.as_str(), "{\"a\":1,\"b\":2,\"c\":3}")
    object_fits.release()
    object.set_int("d", 4)
    match strict.render_with_limits(object, limits):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "render object item limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()
    var nested_object = strict.parse("{\"a\":{\"b\":1}}") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: nested_object.release()
    var nested_object_text = strict.render_with_limits(nested_object, depth_two) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect_eq(nested_object_text.as_str(), "{\"a\":{\"b\":1}}")
    nested_object_text.release()
    match strict.render_with_limits(nested_object, depth_one):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "render nested object depth limit accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.limit)
            failure.error.release()

    var pretty = strict.render_pretty_with_limits(three, limits) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect(pretty.as_str().contains_substring("[\n  1,"))
    pretty.release()


@[test]
function test_float_roundtrip_kind_and_deterministic_rendering() -> void:
    let input = "[1.23456789,1.0,-0.0,0.0,1e3,1.5e-3,0.1,1e20]"
    var value = strict.parse(input) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: value.release()
    expect_eq(value.array_len(), 8)
    let first = value.array_get(0) else:
        expect(false, "missing float 0")
        return
    expect(unsafe: read(first).is_float())
    expect_eq(unsafe: read(first).float_value, 1.23456789)
    let integral = value.array_get(1) else:
        expect(false, "missing integral float")
        return
    expect(unsafe: read(integral).is_float())
    let signed_zero = value.array_get(2) else:
        expect(false, "missing signed zero")
        return
    expect_eq(unsafe: reinterpret[ulong](read(signed_zero).float_value), 9223372036854775808ul)
    var rendered = strict.render(value) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: rendered.release()
    expect_eq(
        rendered.as_str(),
        "[1.23456789,1.0,-0.0,0.0,1e+03,0.0015,0.1,1e+20]",
    )
    var reparsed = strict.parse(rendered.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: reparsed.release()
    let reparsed_integral = reparsed.array_get(1) else:
        expect(false, "missing reparsed integral float")
        return
    expect(unsafe: read(reparsed_integral).is_float())
    expect(unsafe: read(reparsed_integral).float_value == 1.0)
    let reparsed_signed_zero = reparsed.array_get(2) else:
        expect(false, "missing reparsed signed zero")
        return
    expect_eq(unsafe: reinterpret[ulong](read(reparsed_signed_zero).float_value), 9223372036854775808ul)

    var object = strict.parse("{\"z\":1,\"a\":{\"y\":true,\"b\":[3,1,2]},\"n\":null}") else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: object.release()
    expect_eq(object.get_int("z"), Option[long].some(value = 1))
    var compact = strict.render(object) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: compact.release()
    expect_eq(compact.as_str(), "{\"a\":{\"b\":[3,1,2],\"y\":true},\"n\":null,\"z\":1}")
    var pretty = strict.render_pretty(object) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: pretty.release()
    expect_eq(
        pretty.as_str(),
        "{\n  \"a\": {\n    \"b\": [\n      3,\n      1,\n      2\n    ],\n    \"y\": true\n  },\n  \"n\": null,\n  \"z\": 1\n}",
    )
    var cloned = object.clone()
    defer: cloned.release()
    var cloned_text = strict.render(cloned) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    expect_eq(cloned_text.as_str(), compact.as_str())
    cloned_text.release()


@[test]
function test_nonfinite_rejection_and_programmatic_mutation() -> void:
    var holder = strict.make_array()
    defer: holder.release()
    holder.push_int(1)
    holder.push(strict.make_float(unsafe: reinterpret[double](0x7FF0000000000000ul)))
    match strict.render(holder):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "infinity rendered")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.non_finite)
            failure.error.release()
    match strict.render_pretty(holder):
        Result.success as payload:
            var text = payload.value
            text.release()
            expect(false, "NaN rendered")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.non_finite)
            failure.error.release()

    var object = strict.make_object()
    defer: object.release()
    object.set_int("b", 2)
    object.set_string("a", "one")
    object.set_int("b", 9)
    object.set_bool("c", true)
    expect_eq(object.object_len(), 3)
    expect_eq(object.get_int("b"), Option[long].some(value = 9))
    var text = strict.render(object) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: text.release()
    expect_eq(text.as_str(), "{\"a\":\"one\",\"b\":9,\"c\":true}")


@[test]
function test_partial_failure_cleanup_and_large_object() -> void:
    # Each failure exercises cleanup of already-built nested values/keys.
    var iteration = 0
    while iteration < 64:
        match strict.parse("{\"a\":[1,2,{\"b\":\"text\",\"c\":[true,false,null]}],\"d\":{\"e\":1},\"bad\":[1,2,"):
            Result.success as payload:
                var value = payload.value
                value.release()
                expect(false, "truncated JSON accepted")
            Result.failure as failure:
                expect_eq(failure.error.kind, strict.ErrorKind.syntax)
                failure.error.release()
        iteration += 1

    let count: ptr_uint = 4096
    var text = string.String.with_capacity(count * 24 + 16)
    defer: text.release()
    text.append("{")
    var index: ptr_uint = 0
    while index < count:
        if index > 0:
            text.push_byte(44)
        text.append("\"k")
        append_fixed_width_key(ref_of(text), count - 1 - index)
        text.append("\":")
        fmt.append_ptr_uint(ref_of(text), index)
        index += 1
    text.append("}")
    var parsed = strict.parse(text.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: parsed.release()
    expect_eq(parsed.object_len(), count)
    index = 0
    while index < count:
        var key = string.String.with_capacity(8)
        defer: key.release()
        key.append("k")
        append_fixed_width_key(ref_of(key), index)
        expect_eq(parsed.get_int(key.as_str()), Option[long].some(value = long<-(count - 1 - index)))
        index += 1
    var rendered = strict.render(parsed) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: rendered.release()
    expect_eq(rendered.as_str().starts_with("{\"k0000\":4095,\"k0001\":4094,\"k0002\":4093,"), true)
    var reparsed = strict.parse(rendered.as_str()) else as failure:
        expect(false, failure.message.as_str())
        failure.release()
        return
    defer: reparsed.release()
    expect_eq(reparsed.object_len(), count)


function expect_parse_error(
    text: str,
    kind: strict.ErrorKind,
    line: ptr_uint,
    column: ptr_uint,
    offset: ptr_uint,
) -> void:
    match strict.parse(text):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "invalid JSON accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, kind)
            expect_eq(failure.error.line, line)
            expect_eq(failure.error.column, column)
            expect_eq(failure.error.offset, offset)
            failure.error.release()


function expect_parse_with_limits_error(
    text: str,
    limits: strict.Limits,
    kind: strict.ErrorKind,
    line: ptr_uint,
    column: ptr_uint,
    offset: ptr_uint,
) -> void:
    match strict.parse_with_limits(text, limits):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "invalid JSON accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, kind)
            expect_eq(failure.error.line, line)
            expect_eq(failure.error.column, column)
            expect_eq(failure.error.offset, offset)
            failure.error.release()


function expect_invalid_utf8[N](
    bytes: array[ubyte, N],
    expected_offset: ptr_uint,
    expected_line: ptr_uint,
    expected_column: ptr_uint,
) -> void:
    var storage = string.String.create()
    defer: storage.release()
    for value in bytes:
        storage.push_byte(value)
    let storage_data = storage.data
    if storage_data == null:
        expect(false, "invalid UTF-8 fixture allocated no storage")
        return
    let raw_text = unsafe: str(data = ptr[char]<-storage_data, len = storage.len)
    match strict.parse(raw_text):
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "invalid UTF-8 accepted")
        Result.failure as failure:
            expect_eq(failure.error.kind, strict.ErrorKind.invalid_utf8)
            expect_eq(failure.error.offset, expected_offset)
            expect_eq(failure.error.line, expected_line)
            expect_eq(failure.error.column, expected_column)
            failure.error.release()


function append_fixed_width_key(output: ref[string.String], value: ptr_uint) -> void:
    var remaining = value
    var width: ptr_uint = 4
    while width > 0:
        width -= 1
        var divisor: ptr_uint = 1
        var step: ptr_uint = 0
        while step < width:
            divisor *= 10
            step += 1
        let digit = (remaining / divisor) % 10
        output.push_byte(ubyte<-(48 + digit))
