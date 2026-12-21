## Small deterministic JSON writer used by `mtc inspect`.
##
## The compiler's `std.json` value model stores numbers as IEEE doubles, which
## cannot preserve 64-bit integer attribute arguments.  This writer emits
## strings, booleans, null, and exact decimal integers directly into a
## `string.String`; every caller owns the fixed key order it emits.

import std.fmt as fmt
import std.string as string

import std.str as str


## Append a JSON string literal for `value`, escaping quotes, backslashes, and
## control bytes.  Valid UTF-8 bytes pass through unchanged.
public function append_string(output: ref[string.String], value: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let current = value.byte_at(index)
        if current == 34:
            output.append("\\\"")
        else if current == 92:
            output.append("\\\\")
        else if current == 8:
            output.append("\\b")
        else if current == 12:
            output.append("\\f")
        else if current == 10:
            output.append("\\n")
        else if current == 13:
            output.append("\\r")
        else if current == 9:
            output.append("\\t")
        else if current < 32:
            output.append("\\u00")
            output.push_byte(hex_digit(current >> 4))
            output.push_byte(hex_digit(current & 15))
        else:
            output.push_byte(current)
        index += 1
    output.push_byte(34)


function hex_digit(value: ubyte) -> ubyte:
    if value < 10:
        return ubyte<-(48 + value)
    return ubyte<-(87 + value)


## Append `,` unless this is the first member of the enclosing object/array.
public function separator(output: ref[string.String], first: ref[bool]) -> void:
    if not read(first):
        output.push_byte(44)
    read(first) = false


## Append a JSON object key and colon, with an optional comma separator.
public function key(output: ref[string.String], first: ref[bool], name: str) -> void:
    separator(output, first)
    append_string(output, name)
    output.push_byte(58)


## Append a complete `"name": "value"` member.
public function key_string(output: ref[string.String], first: ref[bool], name: str, value: str) -> void:
    key(output, first, name)
    append_string(output, value)


## Append a complete `"name": <int>` member.
public function key_int(output: ref[string.String], first: ref[bool], name: str, value: int) -> void:
    key(output, first, name)
    fmt.append_int(output, value)


## Append a complete `"name": <bool>` member.
public function key_bool(output: ref[string.String], first: ref[bool], name: str, value: bool) -> void:
    key(output, first, name)
    fmt.append_bool(output, value)


## Append a complete `"name": null` member.
public function key_null(output: ref[string.String], first: ref[bool], name: str) -> void:
    key(output, first, name)
    output.append("null")


## Append `null` as a bare value.
public function value_null(output: ref[string.String]) -> void:
    output.append("null")


## Append a bare string value.
public function value_string(output: ref[string.String], value: str) -> void:
    append_string(output, value)


## Append a bare boolean value.
public function value_bool(output: ref[string.String], value: bool) -> void:
    fmt.append_bool(output, value)


## Append a bare unsigned integer value.
public function value_uint(output: ref[string.String], value: ptr_uint) -> void:
    fmt.append_ptr_uint(output, value)


## Append a bare signed 64-bit integer value.
public function value_long(output: ref[string.String], value: long) -> void:
    fmt.append_long(output, value)


## Append a bare double value using full 17-digit precision (finite inputs only).
public function value_double(output: ref[string.String], value: double) -> void:
    fmt.append_double_full(output, value)


## True when `value` renders as a finite JSON number (rejects NaN/infinity).
public function double_is_finite(value: double) -> bool:
    var probe = string.String.create()
    defer: probe.release()
    fmt.append_double_full(ref_of(probe), value)
    let text = probe.as_str()
    if text.equal("nan") or text.equal("-nan"):
        return false
    if text.equal("inf") or text.equal("-inf"):
        return false
    return true
