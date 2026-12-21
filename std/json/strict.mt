## Native strict JSON parser and deterministic renderer.
##
## This module is the shared implementation for strict JSON: exact signed
## 64-bit integers, binary64 floats with round-trip rendering, duplicate-key
## rejection after escape decoding, UTF-8 and surrogate validation, bounded
## nesting and container sizes, line/column/byte-offset errors, and cleanup of
## partially built values on failure.  It is independent of the legacy
## `std.json` cJSON-backed facade, which remains available for existing
## consumers.
##
## Rendering contract: compact output has no insignificant whitespace; object
## keys are sorted by UTF-8 byte order (`str.compare`); arrays preserve source
## order; strings emit valid UTF-8 unchanged except `"`, `\`, and control bytes
## (which use `\b`, `\f`, `\n`, `\r`, `\t`, or lowercase `\u00xx`); integers use
## exact decimal digits; finite floats use the shortest decimal that parses
## back to the same binary64 value, integral floats retain `.0` (or exponent),
## and signed zero renders as `-0.0`.  Non-finite floats and invalid UTF-8 in
## values are rejected rather than emitted.

import std.c.json as json_c
import std.fmt as fmt
import std.libc as libc
import std.map as map_mod
import std.mem.arena as arena
import std.str as text_ops
import std.string as string
import std.vec as vec

public const DEFAULT_MAX_BYTES: ptr_uint = 32z * 1024z * 1024z
public const DEFAULT_MAX_DEPTH: ptr_uint = 64z
public const DEFAULT_MAX_ITEMS: ptr_uint = 65536z

public enum ErrorKind: int
    syntax = 0
    invalid_utf8 = 1
    duplicate_key = 2
    number_out_of_range = 3
    limit = 4
    quota = 5
    non_finite = 6

public struct Error:
    kind: ErrorKind
    message: string.String
    line: ptr_uint
    column: ptr_uint
    offset: ptr_uint

public struct Limits:
    max_bytes: ptr_uint
    max_depth: ptr_uint
    max_items: ptr_uint

public enum Kind: int
    null_ = 0
    bool_ = 1
    int_ = 2
    float_ = 3
    string_ = 4
    array_ = 5
    object_ = 6

public struct Value:
    kind: Kind
    bool_value: bool
    int_value: long
    float_value: double
    string_value: string.String
    array_values: vec.Vec[Value]
    object_entries: vec.Vec[Entry]
    object_index: map_mod.Map[str, ptr_uint]

public struct Entry:
    key: string.String
    value: Value


public function default_limits() -> Limits:
    return Limits(
        max_bytes = DEFAULT_MAX_BYTES,
        max_depth = DEFAULT_MAX_DEPTH,
        max_items = DEFAULT_MAX_ITEMS,
    )


function make_error(
    kind: ErrorKind,
    message: str,
    line: ptr_uint,
    column: ptr_uint,
    offset: ptr_uint,
) -> Error:
    return Error(
        kind = kind,
        message = string.String.from_str(message),
        line = line,
        column = column,
        offset = offset,
    )


extending Error:
    public editable function release() -> void:
        this.message.release()


function empty_value(kind: Kind) -> Value:
    return Value(
        kind = kind,
        bool_value = false,
        int_value = 0,
        float_value = 0.0,
        string_value = string.String.create(),
        array_values = vec.Vec[Value].create(),
        object_entries = vec.Vec[Entry].create(),
        object_index = map_mod.Map[str, ptr_uint].create(),
    )


public function make_null() -> Value:
    return empty_value(Kind.null_)


public function make_bool(value: bool) -> Value:
    var result = empty_value(Kind.bool_)
    result.bool_value = value
    return result


public function make_int(value: long) -> Value:
    var result = empty_value(Kind.int_)
    result.int_value = value
    return result


public function make_float(value: double) -> Value:
    var result = empty_value(Kind.float_)
    result.float_value = value
    return result


## Take ownership of `value`'s heap buffer.
public function make_string(value: string.String) -> Value:
    var result = empty_value(Kind.string_)
    result.string_value = move_value(value)
    return result


function raw_string_view(value: string.String) -> str:
    let data = value.data
    if data == null or value.len == 0:
        return ""
    return unsafe: str(data = ptr[char]<-data, len = value.len)


public function make_string_copy(value: str) -> Value:
    return make_string(string.String.from_str(value))


public function make_array() -> Value:
    return empty_value(Kind.array_)


public function make_object() -> Value:
    return empty_value(Kind.object_)


extending Value:
    public function is_null() -> bool:
        return this.kind == Kind.null_

    public function is_bool() -> bool:
        return this.kind == Kind.bool_

    public function is_int() -> bool:
        return this.kind == Kind.int_

    public function is_float() -> bool:
        return this.kind == Kind.float_

    public function is_number() -> bool:
        return this.kind == Kind.int_ or this.kind == Kind.float_

    public function is_string() -> bool:
        return this.kind == Kind.string_

    public function is_array() -> bool:
        return this.kind == Kind.array_

    public function is_object() -> bool:
        return this.kind == Kind.object_

    public function as_bool() -> Option[bool]:
        if this.kind == Kind.bool_:
            return Option[bool].some(value = this.bool_value)
        return Option[bool].none()

    public function as_int() -> Option[long]:
        if this.kind == Kind.int_:
            return Option[long].some(value = this.int_value)
        return Option[long].none()

    public function as_float() -> Option[double]:
        if this.kind == Kind.float_:
            return Option[double].some(value = this.float_value)
        if this.kind == Kind.int_:
            return Option[double].some(value = double<-this.int_value)
        return Option[double].none()

    public function as_string() -> Option[str]:
        if this.kind == Kind.string_:
            return Option[str].some(value = raw_string_view(this.string_value))
        return Option[str].none()

    public function array_len() -> ptr_uint:
        if this.kind != Kind.array_:
            return 0
        return this.array_values.len()

    public function array_get(index: ptr_uint) -> ptr[Value]?:
        if this.kind != Kind.array_:
            return null
        return this.array_values.get(index)

    public function object_len() -> ptr_uint:
        if this.kind != Kind.object_:
            return 0
        return this.object_entries.len()

    function find_entry(key: str) -> ptr[Entry]?:
        if this.kind != Kind.object_:
            return null
        let slot = this.object_index.get(key) else:
            return null
        let entry_index = unsafe: read(slot)
        return this.object_entries.get(entry_index)

    public function get(key: str) -> ptr[Value]?:
        let entry_ptr = this.find_entry(key) else:
            return null
        return unsafe: ptr_of(read(entry_ptr).value)

    public function get_string(key: str) -> Option[str]:
        let value_ptr = this.get(key) else:
            return Option[str].none()
        return unsafe: read(value_ptr).as_string()

    public function get_int(key: str) -> Option[long]:
        let value_ptr = this.get(key) else:
            return Option[long].none()
        return unsafe: read(value_ptr).as_int()

    public function get_bool(key: str) -> Option[bool]:
        let value_ptr = this.get(key) else:
            return Option[bool].none()
        return unsafe: read(value_ptr).as_bool()

    public function get_float(key: str) -> Option[double]:
        let value_ptr = this.get(key) else:
            return Option[double].none()
        return unsafe: read(value_ptr).as_float()

    public function get_array(key: str) -> Option[ptr[Value]]:
        let value_ptr = this.get(key) else:
            return Option[ptr[Value]].none()
        if not unsafe: read(value_ptr).is_array():
            return Option[ptr[Value]].none()
        return Option[ptr[Value]].some(value = value_ptr)

    public function get_object(key: str) -> Option[ptr[Value]]:
        let value_ptr = this.get(key) else:
            return Option[ptr[Value]].none()
        if not unsafe: read(value_ptr).is_object():
            return Option[ptr[Value]].none()
        return Option[ptr[Value]].some(value = value_ptr)

    public editable function set(key: str, value_json: Value) -> void:
        if this.kind != Kind.object_:
            var ignored = value_json
            ignored.release()
            return
        let slot = this.object_index.get(key) else:
            let entry_index = this.object_entries.len()
            this.object_entries.push(Entry(
                key = string.String.from_str(key),
                value = move_value(value_json),
            ))
            let entry_ptr = this.object_entries.get(entry_index) else:
                fatal(c"json: missing inserted object entry")
            let stored_key = unsafe: read(entry_ptr).key.as_str()
            this.object_index.set(stored_key, entry_index)
            return
        let entry_index = unsafe: read(slot)
        let entry_ptr = this.object_entries.get(entry_index) else:
            fatal(c"json: object index out of range")
        unsafe:
            read(entry_ptr).value.release()
            read(entry_ptr).value = move_value(value_json)

    public editable function push(value_json: Value) -> void:
        if this.kind != Kind.array_:
            var ignored = value_json
            ignored.release()
            return
        this.array_values.push(move_value(value_json))

    public editable function set_null(key: str) -> void:
        this.set(key, make_null())

    public editable function set_bool(key: str, value: bool) -> void:
        this.set(key, make_bool(value))

    public editable function set_int(key: str, value: long) -> void:
        this.set(key, make_int(value))

    public editable function set_float(key: str, value: double) -> void:
        this.set(key, make_float(value))

    public editable function set_string(key: str, value: str) -> void:
        this.set(key, make_string_copy(value))

    public editable function push_string(value: str) -> void:
        this.push(make_string_copy(value))

    public editable function push_int(value: long) -> void:
        this.push(make_int(value))

    public function clone() -> Value:
        match this.kind:
            Kind.null_:
                return make_null()
            Kind.bool_:
                return make_bool(this.bool_value)
            Kind.int_:
                return make_int(this.int_value)
            Kind.float_:
                return make_float(this.float_value)
            Kind.string_:
                var copied = string.String.from_str(raw_string_view(this.string_value))
                return make_string(move_value(copied))
            Kind.array_:
                var result = make_array()
                var index: ptr_uint = 0
                while index < this.array_values.len():
                    let item = this.array_values.get(index) else:
                        break
                    result.push(unsafe: read(item).clone())
                    index += 1
                return result
            Kind.object_:
                var result = make_object()
                var index: ptr_uint = 0
                while index < this.object_entries.len():
                    let item = this.object_entries.get(index) else:
                        break
                    let key_text = unsafe: read(item).key.as_str()
                    let cloned = unsafe: read(item).value.clone()
                    result.set(key_text, cloned)
                    index += 1
                return result
        return make_null()

    public editable function release() -> void:
        this.object_index.release()
        var array_index: ptr_uint = 0
        while array_index < this.array_values.len():
            let item = this.array_values.get(array_index) else:
                break
            unsafe: read(item).release()
            array_index += 1
        this.array_values.release()
        var entry_index: ptr_uint = 0
        while entry_index < this.object_entries.len():
            let item = this.object_entries.get(entry_index) else:
                break
            unsafe:
                read(item).key.release()
                read(item).value.release()
            entry_index += 1
        this.object_entries.release()
        this.string_value.release()
        this.kind = Kind.null_

# ── Numeric conversion and deterministic formatting ─────────────────────────

function double_bits(value: double) -> ulong:
    return unsafe: reinterpret[ulong](value)


function double_is_finite(value: double) -> bool:
    let bits = double_bits(value)
    return (bits & 0x7FF0000000000000ul) != 0x7FF0000000000000ul


function decimal_point_text() -> str:
    return text_ops.cstr_as_str(json_c.mt_json_decimal_point())


function decimal_point_is_dot() -> bool:
    let point = decimal_point_text()
    return point.len == 1 and point.byte_at(0) == 46


## Parse a JSON numeric token independent of the process locale's decimal
## separator.  The token grammar has already been validated by the parser.
function parse_double_token(token: str) -> Option[double]:
    var localized = string.String.with_capacity(token.len + 8)
    defer: localized.release()
    if decimal_point_is_dot():
        localized.append(token)
    else:
        let point = decimal_point_text()
        var index: ptr_uint = 0
        while index < token.len:
            let b = token.byte_at(index)
            if b == 46:
                localized.append(point)
            else:
                localized.push_byte(b)
            index += 1
    var space = arena.create(localized.len() + 1)
    defer: space.release()
    let c_text = space.to_cstr(localized.as_str())
    return Option[double].some(value = libc.parse_double_to_end(c_text, null))


## Translate a libc-formatted float from the process locale back to JSON's
## mandatory '.' decimal separator.
function normalize_decimal_separator(output: ref[string.String]) -> void:
    if decimal_point_is_dot():
        return
    let point = decimal_point_text()
    if point.len == 0:
        return
    let text = output.as_str()
    var fixed = string.String.with_capacity(text.len + 4)
    defer: fixed.release()
    var index: ptr_uint = 0
    while index < text.len:
        if text.starts_with_at(index, point):
            fixed.push_byte(46)
            index += point.len
        else:
            fixed.push_byte(text.byte_at(index))
            index += 1
    output.clear()
    output.append(fixed.as_str())


function float_has_marker(text: str) -> bool:
    var index: ptr_uint = 0
    while index < text.len:
        let b = text.byte_at(index)
        if b == 46 or b == 101 or b == 69:
            return true
        index += 1
    return false


## Shortest `%g` precision (1..17) whose decimal text parses back bit-exactly.
function format_short_float(value: double, precision: int) -> Option[string.String]:
    var candidate = string.String.create()
    fmt.append_double_g(ref_of(candidate), value, precision)
    normalize_decimal_separator(ref_of(candidate))
    let parsed = parse_double_token(candidate.as_str()) else:
        candidate.release()
        return Option[string.String].none()
    if parsed == value:
        if not float_has_marker(candidate.as_str()):
            candidate.append(".0")
        return Option[string.String].some(value = candidate)
    candidate.release()
    return Option[string.String].none()


function writer_write_float(output: ref[string.String], value: double) -> void:
    let bits = double_bits(value)
    if value == 0.0:
        if (bits & 0x8000000000000000ul) != 0ul:
            output.append("-0.0")
        else:
            output.append("0.0")
        return
    var precision = 1
    while precision <= 17:
        match format_short_float(value, precision):
            Option.some as formatted:
                var text = formatted.value
                defer: text.release()
                output.append(text.as_str())
                return
            Option.none:
                pass
        precision += 1
    # Full 17-significant-digit output always round-trips a finite binary64.
    var fallback = string.String.create()
    defer: fallback.release()
    fmt.append_double_full(ref_of(fallback), value)
    normalize_decimal_separator(ref_of(fallback))
    if not float_has_marker(fallback.as_str()):
        fallback.append(".0")
    output.append(fallback.as_str())

# ── UTF-8 validation and locations ──────────────────────────────────────────

function continuation_byte(value: ubyte) -> bool:
    return (value & 0xC0) == 0x80


## Byte offset of the first invalid UTF-8 sequence, or none when valid.
function find_invalid_utf8(text: str) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < text.len:
        let first = text.byte_at(index)
        if first < 0x80:
            index += 1
        else if first >= 0xC2 and first <= 0xDF:
            if index + 1 >= text.len or not continuation_byte(text.byte_at(index + 1)):
                return Option[ptr_uint].some(value = index)
            index += 2
        else if first == 0xE0:
            if (
                index + 2 >= text.len
                or text.byte_at(index + 1) < 0xA0
                or text.byte_at(index + 1) > 0xBF
                or not continuation_byte(text.byte_at(index + 2))
            ):
                return Option[ptr_uint].some(value = index)
            index += 3
        else if first >= 0xE1 and first <= 0xEC:
            if (
                index + 2 >= text.len
                or not continuation_byte(text.byte_at(index + 1))
                or not continuation_byte(text.byte_at(index + 2))
            ):
                return Option[ptr_uint].some(value = index)
            index += 3
        else if first == 0xED:
            if (
                index + 2 >= text.len
                or text.byte_at(index + 1) < 0x80
                or text.byte_at(index + 1) > 0x9F
                or not continuation_byte(text.byte_at(index + 2))
            ):
                return Option[ptr_uint].some(value = index)
            index += 3
        else if first >= 0xEE and first <= 0xEF:
            if (
                index + 2 >= text.len
                or not continuation_byte(text.byte_at(index + 1))
                or not continuation_byte(text.byte_at(index + 2))
            ):
                return Option[ptr_uint].some(value = index)
            index += 3
        else if first == 0xF0:
            if (
                index + 3 >= text.len
                or text.byte_at(index + 1) < 0x90
                or text.byte_at(index + 1) > 0xBF
                or not continuation_byte(text.byte_at(index + 2))
                or not continuation_byte(text.byte_at(index + 3))
            ):
                return Option[ptr_uint].some(value = index)
            index += 4
        else if first >= 0xF1 and first <= 0xF3:
            if (
                index + 3 >= text.len
                or not continuation_byte(text.byte_at(index + 1))
                or not continuation_byte(text.byte_at(index + 2))
                or not continuation_byte(text.byte_at(index + 3))
            ):
                return Option[ptr_uint].some(value = index)
            index += 4
        else if first == 0xF4:
            if (
                index + 3 >= text.len
                or text.byte_at(index + 1) < 0x80
                or text.byte_at(index + 1) > 0x8F
                or not continuation_byte(text.byte_at(index + 2))
                or not continuation_byte(text.byte_at(index + 3))
            ):
                return Option[ptr_uint].some(value = index)
            index += 4
        else:
            return Option[ptr_uint].some(value = index)
    return Option[ptr_uint].none()


struct Location:
    line: ptr_uint
    column: ptr_uint


function location_at(text: str, offset: ptr_uint) -> Location:
    var line: ptr_uint = 1
    var column: ptr_uint = 1
    var index: ptr_uint = 0
    while index < offset and index < text.len:
        if text.byte_at(index) == 10:
            line += 1
            column = 1
        else:
            column += 1
        index += 1
    return Location(line = line, column = column)

# ── Parser ───────────────────────────────────────────────────────────────────


struct Parser:
    text: str
    pos: ptr_uint
    line: ptr_uint
    column: ptr_uint
    max_depth: ptr_uint
    max_items: ptr_uint


function parser_at_end(p: ref[Parser]) -> bool:
    return p.pos >= p.text.len


function parser_peek(p: ref[Parser]) -> ubyte:
    if p.pos >= p.text.len:
        return 0
    return p.text.byte_at(p.pos)


function parser_advance(p: ref[Parser]) -> ubyte:
    let byte_value = p.text.byte_at(p.pos)
    p.pos += 1
    if byte_value == 10:
        p.line += 1
        p.column = 1
    else:
        p.column += 1
    return byte_value


function parser_skip_ws(p: ref[Parser]) -> void:
    while p.pos < p.text.len:
        let b = p.text.byte_at(p.pos)
        if b == 32 or b == 9 or b == 10 or b == 13:
            parser_advance(p)
        else:
            break


function parser_fail(p: ref[Parser], kind: ErrorKind, message: str) -> Result[Value, Error]:
    return Result[Value, Error].failure(
        error = make_error(kind, message, p.line, p.column, p.pos),
    )


function parser_fail_string(p: ref[Parser], kind: ErrorKind, message: str) -> Result[string.String, Error]:
    return Result[string.String, Error].failure(
        error = make_error(kind, message, p.line, p.column, p.pos),
    )


function parser_fail_at(
    p: ref[Parser],
    kind: ErrorKind,
    message: str,
    line: ptr_uint,
    column: ptr_uint,
    offset: ptr_uint,
) -> Result[Value, Error]:
    return Result[Value, Error].failure(
        error = make_error(kind, message, line, column, offset),
    )


function parser_expect(p: ref[Parser], expected: ubyte, message: str) -> Result[void, Error]:
    if parser_at_end(p) or parser_peek(p) != expected:
        return Result[void, Error].failure(
            error = make_error(ErrorKind.syntax, message, p.line, p.column, p.pos),
        )
    parser_advance(p)
    return Result[void, Error].success(value = zero[void])


function parser_match_literal(p: ref[Parser], literal: str) -> bool:
    if p.text.starts_with_at(p.pos, literal):
        var index: ptr_uint = 0
        while index < literal.len:
            parser_advance(p)
            index += 1
        return true
    return false


function hex_digit_value(byte_value: ubyte) -> int:
    if byte_value >= 48 and byte_value <= 57:
        return int<-byte_value - 48
    if byte_value >= 65 and byte_value <= 70:
        return int<-byte_value - 55
    if byte_value >= 97 and byte_value <= 102:
        return int<-byte_value - 87
    return -1


function parser_read_hex4(p: ref[Parser]) -> Result[int, Error]:
    var value = 0
    var index: ptr_uint = 0
    while index < 4:
        if parser_at_end(p):
            return Result[int, Error].failure(
                error = make_error(
                    ErrorKind.syntax,
                    "incomplete unicode escape",
                    p.line,
                    p.column,
                    p.pos,
                ),
            )
        let digit_line = p.line
        let digit_column = p.column
        let digit_offset = p.pos
        let digit = hex_digit_value(parser_advance(p))
        if digit < 0:
            return Result[int, Error].failure(
                error = make_error(
                    ErrorKind.syntax,
                    "invalid unicode escape digit",
                    digit_line,
                    digit_column,
                    digit_offset,
                ),
            )
        value = value * 16 + digit
        index += 1
    return Result[int, Error].success(value = value)


function append_utf8_codepoint(output: ref[string.String], codepoint: int) -> void:
    if codepoint <= 0x7F:
        output.push_byte(ubyte<-codepoint)
    else if codepoint <= 0x7FF:
        output.push_byte(ubyte<-(0xC0 | (codepoint >> 6)))
        output.push_byte(ubyte<-(0x80 | (codepoint & 0x3F)))
    else if codepoint <= 0xFFFF:
        output.push_byte(ubyte<-(0xE0 | (codepoint >> 12)))
        output.push_byte(ubyte<-(0x80 | ((codepoint >> 6) & 0x3F)))
        output.push_byte(ubyte<-(0x80 | (codepoint & 0x3F)))
    else:
        output.push_byte(ubyte<-(0xF0 | (codepoint >> 18)))
        output.push_byte(ubyte<-(0x80 | ((codepoint >> 12) & 0x3F)))
        output.push_byte(ubyte<-(0x80 | ((codepoint >> 6) & 0x3F)))
        output.push_byte(ubyte<-(0x80 | (codepoint & 0x3F)))


function parser_parse_string_body(p: ref[Parser], result: ref[string.String]) -> Result[void, Error]:
    while true:
        if parser_at_end(p):
            return Result[void, Error].failure(
                error = make_error(ErrorKind.syntax, "unterminated string", p.line, p.column, p.pos),
            )
        let b = parser_peek(p)
        if b == 34:
            parser_advance(p)
            return Result[void, Error].success(value = zero[void])
        if b < 0x20:
            return Result[void, Error].failure(
                error = make_error(
                    ErrorKind.syntax,
                    "control character in string",
                    p.line,
                    p.column,
                    p.pos,
                ),
            )
        if b == 92:
            parser_advance(p)
            if parser_at_end(p):
                return Result[void, Error].failure(
                    error = make_error(
                        ErrorKind.syntax,
                        "unterminated escape",
                        p.line,
                        p.column,
                        p.pos,
                    ),
                )
            let escaped_line = p.line
            let escaped_column = p.column
            let escaped_offset = p.pos
            let escaped = parser_advance(p)
            if escaped == 34:
                result.push_byte(34)
            else if escaped == 92:
                result.push_byte(92)
            else if escaped == 47:
                result.push_byte(47)
            else if escaped == 98:
                result.push_byte(8)
            else if escaped == 102:
                result.push_byte(12)
            else if escaped == 110:
                result.push_byte(10)
            else if escaped == 114:
                result.push_byte(13)
            else if escaped == 116:
                result.push_byte(9)
            else if escaped == 117:
                let first = try parser_read_hex4(ref_of(p))
                var codepoint = first
                if first >= 0xD800 and first <= 0xDBFF:
                    if parser_at_end(p) or parser_peek(p) != 92:
                        return Result[void, Error].failure(
                            error = make_error(
                                ErrorKind.syntax,
                                "unpaired high surrogate",
                                p.line,
                                p.column,
                                p.pos,
                            ),
                        )
                    parser_advance(p)
                    if parser_at_end(p) or parser_peek(p) != 117:
                        return Result[void, Error].failure(
                            error = make_error(
                                ErrorKind.syntax,
                                "unpaired high surrogate",
                                p.line,
                                p.column,
                                p.pos,
                            ),
                        )
                    parser_advance(p)
                    let second = try parser_read_hex4(ref_of(p))
                    if second < 0xDC00 or second > 0xDFFF:
                        return Result[void, Error].failure(
                            error = make_error(
                                ErrorKind.syntax,
                                "invalid low surrogate",
                                p.line,
                                p.column,
                                p.pos,
                            ),
                        )
                    codepoint = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                else if first >= 0xDC00 and first <= 0xDFFF:
                    return Result[void, Error].failure(
                        error = make_error(
                            ErrorKind.syntax,
                            "unpaired low surrogate",
                            p.line,
                            p.column,
                            p.pos,
                        ),
                    )
                append_utf8_codepoint(ref_of(result), codepoint)
            else:
                return Result[void, Error].failure(
                    error = make_error(
                        ErrorKind.syntax,
                        "invalid escape",
                        escaped_line,
                        escaped_column,
                        escaped_offset,
                    ),
                )
        else:
            parser_advance(p)
            result.push_byte(b)


function parser_parse_string(p: ref[Parser]) -> Result[string.String, Error]:
    if parser_at_end(p) or parser_peek(p) != 34:
        return parser_fail_string(p, ErrorKind.syntax, "expected string")
    parser_advance(p)
    var result = string.String.create()
    match parser_parse_string_body(ref_of(p), ref_of(result)):
        Result.failure as failure:
            result.release()
            return Result[string.String, Error].failure(error = failure.error)
        Result.success:
            return Result[string.String, Error].success(value = move_value(result))


function parse_int64_token(token: str) -> Option[long]:
    let negative = token.len > 0 and token.byte_at(0) == 45
    var index: ptr_uint = 0
    if negative:
        index = 1
    if index >= token.len:
        return Option[long].none()
    var bound: ulong = 9223372036854775807ul
    if negative:
        bound = 9223372036854775808ul
    var value: ulong = 0ul
    while index < token.len:
        let b = token.byte_at(index)
        if b < 48 or b > 57:
            return Option[long].none()
        let digit = ulong<-(b - 48)
        if value > (bound - digit) / 10ul:
            return Option[long].none()
        value = value * 10ul + digit
        index += 1
    if negative:
        if value == 9223372036854775808ul:
            return Option[long].some(value = -9223372036854775808l)
        return Option[long].some(value = -long<-value)
    return Option[long].some(value = long<-value)


function parser_parse_number(p: ref[Parser]) -> Result[Value, Error]:
    let start = p.pos
    let start_line = p.line
    let start_column = p.column
    var is_float = false
    if not parser_at_end(p) and parser_peek(p) == 45:
        parser_advance(p)
    if parser_at_end(p):
        return parser_fail(p, ErrorKind.syntax, "invalid number")
    let first = parser_peek(p)
    if first < 48 or first > 57:
        return parser_fail(p, ErrorKind.syntax, "invalid number")
    if first == 48:
        parser_advance(p)
        if not parser_at_end(p):
            let next = parser_peek(p)
            if next >= 48 and next <= 57:
                return parser_fail(p, ErrorKind.syntax, "leading zero in number")
    else:
        while not parser_at_end(p):
            let b = parser_peek(p)
            if b >= 48 and b <= 57:
                parser_advance(p)
            else:
                break
    if not parser_at_end(p) and parser_peek(p) == 46:
        is_float = true
        parser_advance(p)
        if parser_at_end(p) or parser_peek(p) < 48 or parser_peek(p) > 57:
            return parser_fail(p, ErrorKind.syntax, "missing fraction digits")
        while not parser_at_end(p):
            let b = parser_peek(p)
            if b >= 48 and b <= 57:
                parser_advance(p)
            else:
                break
    if not parser_at_end(p) and (parser_peek(p) == 101 or parser_peek(p) == 69):
        is_float = true
        parser_advance(p)
        if not parser_at_end(p) and (parser_peek(p) == 43 or parser_peek(p) == 45):
            parser_advance(p)
        if parser_at_end(p) or parser_peek(p) < 48 or parser_peek(p) > 57:
            return parser_fail(p, ErrorKind.syntax, "missing exponent digits")
        while not parser_at_end(p):
            let b = parser_peek(p)
            if b >= 48 and b <= 57:
                parser_advance(p)
            else:
                break
    let token = p.text.slice(start, p.pos - start)
    if is_float:
        let parsed = parse_double_token(token) else:
            return parser_fail_at(
                ref_of(p),
                ErrorKind.number_out_of_range,
                "number out of range",
                start_line,
                start_column,
                start,
            )
        if not double_is_finite(parsed):
            return parser_fail_at(
                ref_of(p),
                ErrorKind.number_out_of_range,
                "number out of range",
                start_line,
                start_column,
                start,
            )
        return Result[Value, Error].success(value = make_float(parsed))
    let parsed = parse_int64_token(token) else:
        return parser_fail_at(
            ref_of(p),
            ErrorKind.number_out_of_range,
            "integer out of range",
            start_line,
            start_column,
            start,
        )
    return Result[Value, Error].success(value = make_int(parsed))


function parser_parse_array_body(
    p: ref[Parser],
    depth: ptr_uint,
    result: ref[Value],
) -> Result[void, Error]:
    parser_skip_ws(p)
    if not parser_at_end(p) and parser_peek(p) == 93:
        parser_advance(p)
        return Result[void, Error].success(value = zero[void])
    while true:
        if result.array_values.len() >= p.max_items:
            return Result[void, Error].failure(
                error = make_error(
                    ErrorKind.limit,
                    "JSON array exceeds item limit",
                    p.line,
                    p.column,
                    p.pos,
                ),
            )
        let item = try parser_parse_value(ref_of(p), depth + 1)
        result.array_values.push(move_value(item))
        parser_skip_ws(p)
        if parser_at_end(p):
            return Result[void, Error].failure(
                error = make_error(
                    ErrorKind.syntax,
                    "unterminated array",
                    p.line,
                    p.column,
                    p.pos,
                ),
            )
        let b = parser_peek(p)
        if b == 93:
            parser_advance(p)
            return Result[void, Error].success(value = zero[void])
        if b == 44:
            parser_advance(p)
            parser_skip_ws(p)
            if not parser_at_end(p) and parser_peek(p) == 93:
                return Result[void, Error].failure(
                    error = make_error(
                        ErrorKind.syntax,
                        "trailing comma in array",
                        p.line,
                        p.column,
                        p.pos,
                    ),
                )
            continue
        return Result[void, Error].failure(
            error = make_error(
                ErrorKind.syntax,
                "expected ',' or ']' in array",
                p.line,
                p.column,
                p.pos,
            ),
        )


function parser_parse_array(p: ref[Parser], depth: ptr_uint) -> Result[Value, Error]:
    parser_advance(p)
    var result = make_array()
    match parser_parse_array_body(ref_of(p), depth, ref_of(result)):
        Result.failure as failure:
            result.release()
            return Result[Value, Error].failure(error = failure.error)
        Result.success:
            return Result[Value, Error].success(value = move_value(result))


function parser_parse_object_body(
    p: ref[Parser],
    depth: ptr_uint,
    result: ref[Value],
) -> Result[void, Error]:
    parser_skip_ws(p)
    if not parser_at_end(p) and parser_peek(p) == 125:
        parser_advance(p)
        return Result[void, Error].success(value = zero[void])
    while true:
        if result.object_entries.len() >= p.max_items:
            return Result[void, Error].failure(
                error = make_error(
                    ErrorKind.limit,
                    "JSON object exceeds item limit",
                    p.line,
                    p.column,
                    p.pos,
                ),
            )
        parser_skip_ws(p)
        let key_line = p.line
        let key_column = p.column
        let key_offset = p.pos
        var key = try parser_parse_string(p)
        if result.object_index.contains(key.as_str()):
            key.release()
            return Result[void, Error].failure(
                error = make_error(
                    ErrorKind.duplicate_key,
                    "duplicate object key",
                    key_line,
                    key_column,
                    key_offset,
                ),
            )
        parser_skip_ws(p)
        match parser_expect(ref_of(p), 58, "expected ':' after object key"):
            Result.failure as failure:
                key.release()
                return Result[void, Error].failure(error = failure.error)
            Result.success:
                pass
        match parser_parse_value(ref_of(p), depth + 1):
            Result.failure as failure:
                key.release()
                return Result[void, Error].failure(error = failure.error)
            Result.success as payload:
                let item = payload.value
                let entry_index = result.object_entries.len()
                result.object_entries.push(Entry(
                    key = move_value(key),
                    value = move_value(item),
                ))
                let entry_ptr = result.object_entries.get(entry_index) else:
                    fatal(c"json: missing parsed object entry")
                let stored_key = unsafe: read(entry_ptr).key.as_str()
                result.object_index.set(stored_key, entry_index)
        parser_skip_ws(p)
        if parser_at_end(p):
            return Result[void, Error].failure(
                error = make_error(
                    ErrorKind.syntax,
                    "unterminated object",
                    p.line,
                    p.column,
                    p.pos,
                ),
            )
        let b = parser_peek(p)
        if b == 125:
            parser_advance(p)
            return Result[void, Error].success(value = zero[void])
        if b == 44:
            parser_advance(p)
            parser_skip_ws(p)
            if not parser_at_end(p) and parser_peek(p) == 125:
                return Result[void, Error].failure(
                    error = make_error(
                        ErrorKind.syntax,
                        "trailing comma in object",
                        p.line,
                        p.column,
                        p.pos,
                    ),
                )
            continue
        return Result[void, Error].failure(
            error = make_error(
                ErrorKind.syntax,
                "expected ',' or '}' in object",
                p.line,
                p.column,
                p.pos,
            ),
        )


function parser_parse_object(p: ref[Parser], depth: ptr_uint) -> Result[Value, Error]:
    parser_advance(p)
    var result = make_object()
    match parser_parse_object_body(ref_of(p), depth, ref_of(result)):
        Result.failure as failure:
            result.release()
            return Result[Value, Error].failure(error = failure.error)
        Result.success:
            return Result[Value, Error].success(value = move_value(result))


function parser_parse_value(p: ref[Parser], depth: ptr_uint) -> Result[Value, Error]:
    parser_skip_ws(p)
    if parser_at_end(p):
        return parser_fail(p, ErrorKind.syntax, "unexpected end of input")
    let b = parser_peek(p)
    if b == 123:
        if depth >= p.max_depth:
            return parser_fail(p, ErrorKind.limit, "JSON nesting exceeds limit")
        return parser_parse_object(p, depth)
    if b == 91:
        if depth >= p.max_depth:
            return parser_fail(p, ErrorKind.limit, "JSON nesting exceeds limit")
        return parser_parse_array(p, depth)
    if b == 34:
        let parsed = try parser_parse_string(p)
        return Result[Value, Error].success(value = make_string(move_value(parsed)))
    if b == 116:
        if parser_match_literal(p, "true"):
            return Result[Value, Error].success(value = make_bool(true))
        return parser_fail(p, ErrorKind.syntax, "invalid literal")
    if b == 102:
        if parser_match_literal(p, "false"):
            return Result[Value, Error].success(value = make_bool(false))
        return parser_fail(p, ErrorKind.syntax, "invalid literal")
    if b == 110:
        if parser_match_literal(p, "null"):
            return Result[Value, Error].success(value = make_null())
        return parser_fail(p, ErrorKind.syntax, "invalid literal")
    if b == 45 or (b >= 48 and b <= 57):
        return parser_parse_number(p)
    return parser_fail(p, ErrorKind.syntax, "unexpected character")


public function parse_with_limits(text_value: str, limits: Limits) -> Result[Value, Error]:
    if text_value.len > limits.max_bytes:
        return Result[Value, Error].failure(
            error = make_error(ErrorKind.quota, "JSON document exceeds size limit", 1, 1, 0),
        )
    match find_invalid_utf8(text_value):
        Option.some as invalid_offset:
            let offset = invalid_offset.value
            let location = location_at(text_value, offset)
            return Result[Value, Error].failure(
                error = make_error(
                    ErrorKind.invalid_utf8,
                    "JSON document is not valid UTF-8",
                    location.line,
                    location.column,
                    offset,
                ),
            )
        Option.none:
            pass
    var parser = Parser(
        text = text_value,
        pos = 0,
        line = 1,
        column = 1,
        max_depth = limits.max_depth,
        max_items = limits.max_items,
    )
    let parsed = parser_parse_value(ref_of(parser), 0)
    match parsed:
        Result.failure as failure:
            return Result[Value, Error].failure(error = failure.error)
        Result.success as payload:
            parser_skip_ws(ref_of(parser))
            if parser.pos < parser.text.len:
                var value = payload.value
                value.release()
                return Result[Value, Error].failure(
                    error = make_error(
                        ErrorKind.syntax,
                        "trailing content after JSON value",
                        parser.line,
                        parser.column,
                        parser.pos,
                    ),
                )
            return Result[Value, Error].success(value = payload.value)


public function parse(text_value: str) -> Result[Value, Error]:
    return parse_with_limits(text_value, default_limits())

# ── Renderer ────────────────────────────────────────────────────────────────

function validate_render_value(
    value: Value,
    depth: ptr_uint,
    limits: Limits,
) -> Result[void, Error]:
    match value.kind:
        Kind.float_:
            if not double_is_finite(value.float_value):
                return Result[void, Error].failure(
                    error = make_error(
                        ErrorKind.non_finite,
                        "cannot encode non-finite float",
                        0,
                        0,
                        0,
                    ),
                )
        Kind.string_:
            if not raw_string_view(value.string_value).is_valid_utf8():
                return Result[void, Error].failure(
                    error = make_error(
                        ErrorKind.invalid_utf8,
                        "cannot encode invalid UTF-8 string",
                        0,
                        0,
                        0,
                    ),
                )
        Kind.array_:
            if depth >= limits.max_depth:
                return Result[void, Error].failure(
                    error = make_error(ErrorKind.limit, "JSON nesting exceeds render limit", 0, 0, 0),
                )
            if value.array_values.len() > limits.max_items:
                return Result[void, Error].failure(
                    error = make_error(ErrorKind.limit, "JSON array exceeds item limit", 0, 0, 0),
                )
            var index: ptr_uint = 0
            while index < value.array_values.len():
                let item = value.array_values.get(index) else:
                    break
                try validate_render_value(unsafe: read(item), depth + 1, limits)
                index += 1
        Kind.object_:
            if depth >= limits.max_depth:
                return Result[void, Error].failure(
                    error = make_error(ErrorKind.limit, "JSON nesting exceeds render limit", 0, 0, 0),
                )
            if value.object_entries.len() > limits.max_items:
                return Result[void, Error].failure(
                    error = make_error(ErrorKind.limit, "JSON object exceeds item limit", 0, 0, 0),
                )
            var index: ptr_uint = 0
            while index < value.object_entries.len():
                let entry = value.object_entries.get(index) else:
                    break
                let current = unsafe: read(entry)
                if not current.key.as_str().is_valid_utf8():
                    return Result[void, Error].failure(
                        error = make_error(
                            ErrorKind.invalid_utf8,
                            "cannot encode invalid UTF-8 object key",
                            0,
                            0,
                            0,
                        ),
                    )
                try validate_render_value(current.value, depth + 1, limits)
                index += 1
        _:
            pass
    return Result[void, Error].success(value = zero[void])


function hex_digit_byte(value: ubyte) -> ubyte:
    if value < 10:
        return ubyte<-(48 + value)
    return ubyte<-(87 + value)


function writer_write_string(output: ref[string.String], value: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let b = value.byte_at(index)
        if b == 34:
            output.append("\\\"")
        else if b == 92:
            output.append("\\\\")
        else if b == 10:
            output.append("\\n")
        else if b == 13:
            output.append("\\r")
        else if b == 9:
            output.append("\\t")
        else if b == 8:
            output.append("\\b")
        else if b == 12:
            output.append("\\f")
        else if b < 0x20:
            output.append("\\u00")
            output.push_byte(hex_digit_byte(b >> 4))
            output.push_byte(hex_digit_byte(b & 0x0F))
        else:
            output.push_byte(b)
        index += 1
    output.push_byte(34)


function writer_indent(output: ref[string.String], depth: ptr_uint) -> void:
    var index: ptr_uint = 0
    while index < depth * 2:
        output.push_byte(32)
        index += 1


function compare_entry_keys(entries: vec.Vec[Entry], left_index: ptr_uint, right_index: ptr_uint) -> int:
    let left_ptr = entries.get(left_index) else:
        return 0
    let right_ptr = entries.get(right_index) else:
        return 0
    let left_key = unsafe: read(left_ptr).key.as_str()
    let right_key = unsafe: read(right_ptr).key.as_str()
    return left_key.compare(right_key)


## Stable bottom-up merge sort of object entry indices by UTF-8 key bytes.
function sorted_object_indices(entries: vec.Vec[Entry]) -> vec.Vec[ptr_uint]:
    let count = entries.len()
    var indices = vec.Vec[ptr_uint].with_capacity(count)
    if count == 0:
        return indices
    var seed: ptr_uint = 0
    while seed < count:
        indices.push(seed)
        seed += 1
    if count <= 1:
        return indices
    var scratch = vec.Vec[ptr_uint].with_capacity(count)
    var zero_index: ptr_uint = 0
    while zero_index < count:
        scratch.push(zero_index)
        zero_index += 1
    var width: ptr_uint = 1
    while width < count:
        var left: ptr_uint = 0
        while left < count:
            var middle = left + width
            if middle > count:
                middle = count
            var right = middle + width
            if right > count:
                right = count
            var i = left
            var j = middle
            var output_index = left
            while i < middle and j < right:
                let left_slot = indices.get(i) else:
                    break
                let right_slot = indices.get(j) else:
                    break
                let left_entry_index = unsafe: read(left_slot)
                let right_entry_index = unsafe: read(right_slot)
                let target = scratch.get(output_index) else:
                    break
                if compare_entry_keys(entries, left_entry_index, right_entry_index) <= 0:
                    unsafe: read(target) = left_entry_index
                    i += 1
                else:
                    unsafe: read(target) = right_entry_index
                    j += 1
                output_index += 1
            while i < middle:
                let source = indices.get(i) else:
                    break
                let target = scratch.get(output_index) else:
                    break
                unsafe: read(target) = read(source)
                i += 1
                output_index += 1
            while j < right:
                let source = indices.get(j) else:
                    break
                let target = scratch.get(output_index) else:
                    break
                unsafe: read(target) = read(source)
                j += 1
                output_index += 1
            left += width * 2
        var copy_index: ptr_uint = 0
        while copy_index < count:
            let source = scratch.get(copy_index) else:
                break
            let target = indices.get(copy_index) else:
                break
            unsafe: read(target) = read(source)
            copy_index += 1
        width *= 2
    scratch.release()
    return indices


function render_value(
    output: ref[string.String],
    value: Value,
    pretty: bool,
    depth: ptr_uint,
) -> void:
    match value.kind:
        Kind.null_:
            output.append("null")
        Kind.bool_:
            if value.bool_value:
                output.append("true")
            else:
                output.append("false")
        Kind.int_:
            fmt.append_long(output, value.int_value)
        Kind.float_:
            writer_write_float(output, value.float_value)
        Kind.string_:
            writer_write_string(output, raw_string_view(value.string_value))
        Kind.array_:
            if value.array_values.len() == 0:
                output.append("[]")
                return
            output.append("[")
            if pretty:
                output.push_byte(10)
            var index: ptr_uint = 0
            while index < value.array_values.len():
                if pretty:
                    writer_indent(output, depth + 1)
                let item = value.array_values.get(index) else:
                    break
                render_value(output, unsafe: read(item), pretty, depth + 1)
                index += 1
                if index < value.array_values.len():
                    output.append(",")
                if pretty:
                    output.push_byte(10)
            if pretty:
                writer_indent(output, depth)
            output.append("]")
        Kind.object_:
            if value.object_entries.len() == 0:
                output.append("{}")
                return
            output.append("{")
            if pretty:
                output.push_byte(10)
            var indices = sorted_object_indices(value.object_entries)
            defer: indices.release()
            var index: ptr_uint = 0
            while index < indices.len():
                if pretty:
                    writer_indent(output, depth + 1)
                let entry_index_ptr = indices.get(index) else:
                    break
                let entry_index = unsafe: read(entry_index_ptr)
                let entry_ptr = value.object_entries.get(entry_index) else:
                    break
                let entry = unsafe: read(entry_ptr)
                writer_write_string(output, entry.key.as_str())
                output.append(":")
                if pretty:
                    output.push_byte(32)
                render_value(output, entry.value, pretty, depth + 1)
                index += 1
                if index < indices.len():
                    output.append(",")
                if pretty:
                    output.push_byte(10)
            if pretty:
                writer_indent(output, depth)
            output.append("}")


function render_with_limits_mode(
    value: Value,
    pretty: bool,
    limits: Limits,
) -> Result[string.String, Error]:
    try validate_render_value(value, 0, limits)
    var output = string.String.create()
    render_value(ref_of(output), value, pretty, 0)
    if output.len > limits.max_bytes:
        output.release()
        return Result[string.String, Error].failure(
            error = make_error(ErrorKind.quota, "JSON document exceeds size limit", 0, 0, 0),
        )
    return Result[string.String, Error].success(value = move_value(output))


public function render_with_limits(value: Value, limits: Limits) -> Result[string.String, Error]:
    return render_with_limits_mode(value, false, limits)


public function render_pretty_with_limits(value: Value, limits: Limits) -> Result[string.String, Error]:
    return render_with_limits_mode(value, true, limits)


public function render(value: Value) -> Result[string.String, Error]:
    return render_with_limits(value, default_limits())


public function render_pretty(value: Value) -> Result[string.String, Error]:
    return render_pretty_with_limits(value, default_limits())
