import std.json as json
import std.string as string
import std.fmt as fmt
import std.vec as vec
import std.str as text

## Small JSON construction, comparison and rendering helpers shared by the
## native LSP snapshot/soak ports.  The pretty renderer matches Ruby's
## `JSON.pretty_generate` layout (two-space indent, `": "` separators, empty
## containers on one line, no trailing newline).

public function new_object() -> json.Value:
    return json.create_object_value()


public function new_array() -> json.Value:
    return json.create_array_value()


public function object_ptr(value: json.Value) -> ptr[json.Object]:
    let pointer = value.object_value else:
        fatal(c"json helper: expected object value")
    return pointer


public function array_ptr(value: json.Value) -> ptr[json.Array]:
    let pointer = value.array_value else:
        fatal(c"json helper: expected array value")
    return pointer


public function value_as_object_ptr(value: json.Value) -> ptr[json.Object]?:
    if value.kind != json.ValueKind.object_:
        return null
    return value.object_value


public function value_as_array_ptr(value: json.Value) -> ptr[json.Array]?:
    if value.kind != json.ValueKind.array_:
        return null
    return value.array_value


public function set_string(object: ptr[json.Object], key: str, value: str) -> void:
    unsafe:
        read(object).set(key, json.string_from_str(value))


public function set_bool(object: ptr[json.Object], key: str, value: bool) -> void:
    unsafe:
        read(object).set(key, json.boolean_value(value))


public function set_int(object: ptr[json.Object], key: str, value: int) -> void:
    unsafe:
        read(object).set(key, json.number_value(double<-value))


public function set_uint(object: ptr[json.Object], key: str, value: ptr_uint) -> void:
    unsafe:
        read(object).set(key, json.number_value(double<-value))


public function set_double(object: ptr[json.Object], key: str, value: double) -> void:
    unsafe:
        read(object).set(key, json.number_value(value))


public function set_null(object: ptr[json.Object], key: str) -> void:
    unsafe:
        read(object).set(key, json.null_value())


public function set_value(object: ptr[json.Object], key: str, value: json.Value) -> void:
    unsafe:
        read(object).set(key, value)


public function push_string(array: ptr[json.Array], value: str) -> void:
    unsafe:
        read(array).push(json.string_from_str(value))


public function push_int(array: ptr[json.Array], value: int) -> void:
    unsafe:
        read(array).push(json.number_value(double<-value))


public function push_double(array: ptr[json.Array], value: double) -> void:
    unsafe:
        read(array).push(json.number_value(value))


public function push_bool(array: ptr[json.Array], value: bool) -> void:
    unsafe:
        read(array).push(json.boolean_value(value))


public function push_null(array: ptr[json.Array]) -> void:
    unsafe:
        read(array).push(json.null_value())


public function push_value(array: ptr[json.Array], value: json.Value) -> void:
    unsafe:
        read(array).push(value)


public function clone_value(value: json.Value) -> json.Value:
    match value.kind:
        json.ValueKind.null_:
            return json.null_value()
        json.ValueKind.boolean:
            return json.boolean_value(value.boolean_value)
        json.ValueKind.number:
            return json.number_value(value.number_value)
        json.ValueKind.string_:
            return json.string_value(string.String.from_str(value.string_value.as_str()))
        json.ValueKind.array_:
            let source = value.array_value else:
                return json.create_array_value()
            var result = json.create_array_value()
            let target = result.array_value else:
                fatal(c"json helper: missing clone array")
            unsafe:
                var index: ptr_uint = 0
                while index < read(source).len():
                    let item = read(source).get(index) else:
                        break
                    read(target).push(clone_value(read(item)))
                    index += 1
            return result
        json.ValueKind.object_:
            let source = value.object_value else:
                return json.create_object_value()
            var result = json.create_object_value()
            let target = result.object_value else:
                fatal(c"json helper: missing clone object")
            unsafe:
                var index: ptr_uint = 0
                while index < read(source).entries.len():
                    let entry = read(source).entries.get(index) else:
                        break
                    let entry_value = read(entry)
                    read(target).set(entry_value.key.as_str(), clone_value(entry_value.value))
                    index += 1
            return result
    return json.null_value()


public function value_equals_nil_aware(left: ptr[json.Value]?, right: ptr[json.Value]?) -> bool:
    let left_value = left else:
        let right_value = right else:
            return true
        return unsafe: read(right_value).is_null()
    let right_value = right else:
        return unsafe: read(left_value).is_null()
    return unsafe: json_value_equal(read(left_value), read(right_value))


public function json_value_equal(left: json.Value, right: json.Value) -> bool:
    if left.kind != right.kind:
        return false
    match left.kind:
        json.ValueKind.null_:
            return true
        json.ValueKind.boolean:
            return left.boolean_value == right.boolean_value
        json.ValueKind.number:
            return left.number_value == right.number_value
        json.ValueKind.string_:
            return left.string_value.as_str().equal(right.string_value.as_str())
        json.ValueKind.array_:
            let left_array = left.array_value else:
                return right.array_value == null
            let right_array = right.array_value else:
                return false
            unsafe:
                if read(left_array).len() != read(right_array).len():
                    return false
                var index: ptr_uint = 0
                while index < read(left_array).len():
                    let lv = read(left_array).get(index) else:
                        return false
                    let rv = read(right_array).get(index) else:
                        return false
                    if not json_value_equal(read(lv), read(rv)):
                        return false
                    index += 1
                return true
        json.ValueKind.object_:
            let left_object = left.object_value else:
                return right.object_value == null
            let right_object = right.object_value else:
                return false
            unsafe:
                if read(left_object).len() != read(right_object).len():
                    return false
                var index: ptr_uint = 0
                while index < read(left_object).entries.len():
                    let entry = read(left_object).entries.get(index) else:
                        return false
                    let entry_value = read(entry)
                    let right_value = read(right_object).get(entry_value.key.as_str()) else:
                        return false
                    if not json_value_equal(entry_value.value, read(right_value)):
                        return false
                    index += 1
                return true
    return false


public function union_keys(left: ptr[json.Object]?, right: ptr[json.Object]?) -> vec.Vec[string.String]:
    var keys = vec.Vec[string.String].create()
    append_union_keys(ref_of(keys), left)
    append_union_keys(ref_of(keys), right)
    return keys


function append_union_keys(keys: ref[vec.Vec[string.String]], object: ptr[json.Object]?) -> void:
    let object_ptr = object else:
        return
    unsafe:
        var index: ptr_uint = 0
        while index < read(object_ptr).entries.len():
            let entry = read(object_ptr).entries.get(index) else:
                break
            let key = read(entry).key.as_str()
            if not key_list_contains(keys, key):
                keys.push(string.String.from_str(key))
            index += 1


public function key_list_contains(keys: ref[vec.Vec[string.String]], key: str) -> bool:
    var index: ptr_uint = 0
    while index < keys.len():
        let entry = keys.get(index) else:
            break
        unsafe:
            if read(entry).as_str().equal(key):
                return true
        index += 1
    return false


public function sort_keys(keys: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 1
    while index < keys.len():
        var inner = index
        while inner > 0:
            let left = keys.get(inner - 1) else:
                break
            let right = keys.get(inner) else:
                break
            if unsafe: read(left).as_str().compare(read(right).as_str()) <= 0:
                break
            keys.swap(inner - 1, inner)
            inner -= 1
        index += 1


public function append_json_string(output: ref[string.String], value: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34 or byte_value == 92:
            output.push_byte(92)
            output.push_byte(byte_value)
        else if byte_value == 8:
            output.append("\\b")
        else if byte_value == 12:
            output.append("\\f")
        else if byte_value == 10:
            output.append("\\n")
        else if byte_value == 13:
            output.append("\\r")
        else if byte_value == 9:
            output.append("\\t")
        else if byte_value < 32:
            output.append("\\u00")
            output.push_byte(hex_lower(byte_value >> 4))
            output.push_byte(hex_lower(byte_value & 0x0F))
        else:
            output.push_byte(byte_value)
        index += 1
    output.push_byte(34)


function hex_lower(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 87 + value


public function append_number(output: ref[string.String], number: double) -> void:
    if number >= -2147483648.0 and number <= 2147483647.0:
        let truncated = int<-number
        if double<-truncated == number:
            fmt.append_int(output, truncated)
            return
    fmt.append_double_g(output, number, 15)


function append_spaces(output: ref[string.String], count: ptr_uint) -> void:
    var index: ptr_uint = 0
    while index < count:
        output.push_byte(32)
        index += 1


function append_pretty(output: ref[string.String], value: json.Value, indent: ptr_uint) -> void:
    match value.kind:
        json.ValueKind.null_:
            output.append("null")
        json.ValueKind.boolean:
            if value.boolean_value:
                output.append("true")
            else:
                output.append("false")
        json.ValueKind.number:
            append_number(output, value.number_value)
        json.ValueKind.string_:
            append_json_string(output, value.string_value.as_str())
        json.ValueKind.array_:
            let array = value.array_value else:
                output.append("[]")
                return
            let length = unsafe: read(array).len()
            if length == 0:
                output.append("[]")
                return
            output.append("[\n")
            var index: ptr_uint = 0
            while index < length:
                let item = unsafe: read(array).get(index) else:
                    break
                append_spaces(output, indent + 2)
                append_pretty(output, unsafe: read(item), indent + 2)
                if index + 1 < length:
                    output.append(",")
                output.append("\n")
                index += 1
            append_spaces(output, indent)
            output.append("]")
        json.ValueKind.object_:
            let object = value.object_value else:
                output.append("{}")
                return
            let length = unsafe: read(object).entries.len()
            if length == 0:
                output.append("{}")
                return
            output.append("{\n")
            var index: ptr_uint = 0
            while index < length:
                let entry = unsafe: read(object).entries.get(index) else:
                    break
                append_spaces(output, indent + 2)
                append_json_string(output, unsafe: read(entry).key.as_str())
                output.append(": ")
                append_pretty(output, unsafe: read(entry).value, indent + 2)
                if index + 1 < length:
                    output.append(",")
                output.append("\n")
                index += 1
            append_spaces(output, indent)
            output.append("}")


public function render_pretty_ruby(value: json.Value) -> string.String:
    var output = string.String.create()
    append_pretty(ref_of(output), value, 0)
    return output


public function render_compact_value(value: json.Value) -> string.String:
    match json.render(value):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            return string.String.from_str("null")


public function render_compact_or_null(value: ptr[json.Value]?) -> string.String:
    let existing = value else:
        return string.String.from_str("null")
    return render_compact_value(unsafe: read(existing))


## Ruby `String#[0, max_chars]` semantics: a prefix of at most `max_chars`
## Unicode code points (invalid bytes count as one byte each).
public function truncate_chars(value: str, max_chars: ptr_uint) -> str:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < value.len and count < max_chars:
        let byte_value = value.byte_at(index)
        index += 1
        count += 1
        while index < value.len:
            let continuation = value.byte_at(index)
            if (continuation & 0xC0) == 0x80:
                index += 1
            else:
                break
    return unsafe: str(data = value.data, len = index)


public function truncate_value(value: str, max_chars: ptr_uint) -> string.String:
    let prefix = truncate_chars(value, max_chars)
    return string.String.from_str(prefix)
