## Support layer for the native lsp_conformance port: JSON-RPC conformance
## client over std.process pipes, JSON traversal/inspection helpers, assertions,
## fixture helpers and shared URI/protocol encoding.

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str as text
import std.vec as vec
import std.json as json
import std.process as process_mod
import std.time as time_mod
import std.mem.heap as heap
import std.fmt as fmt
import common as common_mod

public const DEFAULT_TIMEOUT_SECONDS: double = 5.0
public const WORK_ROOT_RELATIVE: str = "tmp/lsp-conformance"

const MEMORY_LIMIT_COMMAND: str = "ulimit -v 20000000; exec \"$@\""

public struct Message:
    root: json.Value
    is_request: bool
    is_notification: bool
    is_response: bool
    has_method: bool
    method: str
    timed_out: bool

public struct LspClient:
    child: process_mod.ChildProcess
    started: bool
    timeout_seconds: double
    next_id: int
    buffer: string.String
    buffer_start: ptr_uint
    exited: bool
    exit_known: bool
    exit_status: int
    notifications: vec.Vec[Message]
    server_requests: vec.Vec[Message]
    owned_roots: vec.Vec[json.Value]
    stderr_text: string.String
    start_error: Option[string.String]

public struct CaseContext:
    root: string.String
    failures: vec.Vec[string.String]

public struct CaseReport:
    name: string.String
    failures: vec.Vec[string.String]
    error: Option[string.String]
    stderr_text: string.String
    duration_ms: double

public struct NotificationFilter:
    match_uri: bool
    uri: str
    require_items: bool
    match_token: bool
    token: str
    require_value_object: bool
    value_kind: str

public struct StrList:
    present: bool
    values: vec.Vec[str]


struct HeaderInfo:
    found: bool
    length: int


enum FillResult: int
    data = 0
    closed = 1
    timeout = 2
    failed = 3


## Monotonic clock in milliseconds.
public function monotonic_ms() -> double:
    var spec = zero[time_mod.TimeSpec]
    let rc = time_mod.monotonic(ref_of(spec))
    if rc != 0:
        return 0.0
    return spec.tv_sec * 1000.0 + spec.tv_nsec / 1000000.0

# ── string byte views ───────────────────────────────────────────────────────

function raw_view(value: ref[string.String]) -> str:
    unsafe:
        let data = value.data else:
            return ""
        return str(data = ptr[char]<-data, len = value.len)


function raw_slice(view: str, start: ptr_uint, length: ptr_uint) -> str:
    unsafe:
        return str(data = view.data + start, len = length)


function append_raw_string(destination: ref[string.String], source: string.String) -> void:
    if source.len == 0:
        return
    let pointer = source.data else:
        return
    unsafe:
        let view = str(data = ptr[char]<-pointer, len = source.len)
        destination.append(view)

# ── JSON construction ───────────────────────────────────────────────────────

public function append_escaped(output: ref[string.String], value: str) -> void:
    var i: ptr_uint = 0
    while i < value.len:
        let b = value.byte_at(i)
        if b == '"':
            output.append("\\\"")
        else if b == '\\':
            output.append("\\\\")
        else if b == '\n':
            output.append("\\n")
        else if b == '\r':
            output.append("\\r")
        else if b == '\t':
            output.append("\\t")
        else:
            output.push_byte(b)
        i += 1


public function append_json_string(output: ref[string.String], value: str) -> void:
    output.push_byte('"')
    append_escaped(output, value)
    output.push_byte('"')


public function append_json_value(output: ref[string.String], value: json.Value) -> void:
    if value.is_null():
        output.append("null")
        return
    match value.as_boolean():
        Option.some as b:
            if b.value:
                output.append("true")
            else:
                output.append("false")
            return
        Option.none:
            pass
    match value.as_number():
        Option.some as n:
            output.append_format(f"#{n.value}")
            return
        Option.none:
            pass
    match value.as_string():
        Option.some as s:
            append_json_string(output, s.value)
            return
        Option.none:
            pass
    let obj_ptr = value.as_object()
    if obj_ptr != null:
        output.append("{")
        var first_entry = true
        var ei: ptr_uint = 0
        unsafe:
            while ei < read(obj_ptr).len():
                let entry_ptr = read(obj_ptr).entries.get(ei)
                if entry_ptr == null:
                    break
                if not first_entry:
                    output.append(",")
                first_entry = false
                let entry = read(entry_ptr)
                append_json_string(output, entry.key.as_str())
                output.append(":")
                append_json_value(output, entry.value)
                ei += 1
        output.append("}")
        return
    let arr_ptr = value.as_array()
    if arr_ptr != null:
        output.append("[")
        var first = true
        var ai: ptr_uint = 0
        unsafe:
            while ai < read(arr_ptr).len():
                let elem_ptr = read(arr_ptr).get(ai)
                if elem_ptr == null:
                    break
                if not first:
                    output.append(",")
                first = false
                append_json_value(output, read(elem_ptr))
                ai += 1
        output.append("]")
        return
    output.append("null")

# ── JSON traversal ──────────────────────────────────────────────────────────

public function j_field_raw(value: json.Value, key: str) -> Option[json.Value]:
    let obj = value.as_object() else:
        return Option[json.Value].none
    unsafe:
        let ptr = read(obj).get(key) else:
            return Option[json.Value].none
        return Option[json.Value].some(value = read(ptr))


public function j_field(value: json.Value, key: str) -> Option[json.Value]:
    match j_field_raw(value, key):
        Option.some as payload:
            if payload.value.is_null():
                return Option[json.Value].none
            return Option[json.Value].some(value = payload.value)
        Option.none:
            return Option[json.Value].none


public function j_dig(value: Option[json.Value], key: str) -> Option[json.Value]:
    match value:
        Option.some as payload:
            return j_field(payload.value, key)
        Option.none:
            return Option[json.Value].none


public function j_index(value: Option[json.Value], index: ptr_uint) -> Option[json.Value]:
    match value:
        Option.some as payload:
            let arr = payload.value.as_array() else:
                return Option[json.Value].none
            return j_at(arr, index)
        Option.none:
            return Option[json.Value].none


public function j_str(value: Option[json.Value]) -> Option[str]:
    match value:
        Option.some as payload:
            return payload.value.as_string()
        Option.none:
            return Option[str].none


public function j_int(value: Option[json.Value]) -> Option[int]:
    match value:
        Option.some as payload:
            match payload.value.as_number():
                Option.some as number:
                    return Option[int].some(value = int<-number.value)
                Option.none:
                    return Option[int].none
        Option.none:
            return Option[int].none


public function j_bool(value: Option[json.Value]) -> Option[bool]:
    match value:
        Option.some as payload:
            return payload.value.as_boolean()
        Option.none:
            return Option[bool].none


public function j_arr(value: Option[json.Value]) -> ptr[json.Array]?:
    match value:
        Option.some as payload:
            return payload.value.as_array()
        Option.none:
            return null


public function j_obj(value: Option[json.Value]) -> ptr[json.Object]?:
    match value:
        Option.some as payload:
            return payload.value.as_object()
        Option.none:
            return null


public function j_array_len(array: ptr[json.Array]) -> ptr_uint:
    unsafe:
        return read(array).len()


public function j_array_len_opt(array: ptr[json.Array]?) -> ptr_uint:
    if array == null:
        return 0
    return j_array_len(array)


public function j_at(array: ptr[json.Array], index: ptr_uint) -> Option[json.Value]:
    unsafe:
        let element = read(array).get(index) else:
            return Option[json.Value].none
        let value = read(element)
        if value.is_null():
            return Option[json.Value].none
        return Option[json.Value].some(value = value)


public function j_at_raw(array: ptr[json.Array], index: ptr_uint) -> Option[json.Value]:
    unsafe:
        let element = read(array).get(index) else:
            return Option[json.Value].none
        return Option[json.Value].some(value = read(element))


public function j_str_field(value: json.Value, key: str) -> Option[str]:
    return j_str(j_field(value, key))


public function j_int_field(value: json.Value, key: str) -> Option[int]:
    return j_int(j_field(value, key))


public function j_bool_field(value: json.Value, key: str) -> Option[bool]:
    return j_bool(j_field(value, key))


public function j_obj_field(value: json.Value, key: str) -> ptr[json.Object]?:
    return j_obj(j_field(value, key))


public function j_arr_field(value: json.Value, key: str) -> ptr[json.Array]?:
    return j_arr(j_field(value, key))


public function object_entry_count(obj: ptr[json.Object]) -> ptr_uint:
    unsafe:
        return read(obj).len()


public function object_entry_key(obj: ptr[json.Object], index: ptr_uint) -> Option[str]:
    unsafe:
        let entry = read(obj).entries.get(index) else:
            return Option[str].none
        return Option[str].some(value = read(entry).key.as_str())


public function object_entry_value(obj: ptr[json.Object], index: ptr_uint) -> Option[json.Value]:
    unsafe:
        let entry = read(obj).entries.get(index) else:
            return Option[json.Value].none
        let value = read(entry).value
        if value.is_null():
            return Option[json.Value].none
        return Option[json.Value].some(value = value)


public function flatten_array_value(value: json.Value, output: ref[vec.Vec[json.Value]]) -> void:
    let arr = value.as_array() else:
        output.push(value)
        return
    var index: ptr_uint = 0
    while index < j_array_len(arr):
        match j_at(arr, index):
            Option.some as element:
                flatten_array_value(element.value, output)
            Option.none:
                pass
        index += 1


public function flatten_object_values(obj: ptr[json.Object], output: ref[vec.Vec[json.Value]]) -> void:
    var index: ptr_uint = 0
    let count = object_entry_count(obj)
    while index < count:
        match object_entry_value(obj, index):
            Option.some as entry_value:
                flatten_array_value(entry_value.value, output)
            Option.none:
                pass
        index += 1

# ── message accessors ───────────────────────────────────────────────────────

public function m_field(message: Message, key: str) -> Option[json.Value]:
    return j_field(message.root, key)


public function m_field_raw(message: Message, key: str) -> Option[json.Value]:
    return j_field_raw(message.root, key)


public function m_result(message: Message) -> Option[json.Value]:
    return j_field(message.root, "result")


public function m_error_code(message: Message) -> Option[int]:
    let error_value = j_field(message.root, "error")
    return j_int(j_dig(error_value, "code"))


public function m_has_error(message: Message) -> bool:
    return j_field(message.root, "error").is_some()


public function m_timed_out(message: Message) -> bool:
    return message.timed_out


public function timeout_message() -> Message:
    return Message(
        root = json.null_value(),
        is_request = false,
        is_notification = false,
        is_response = false,
        has_method = false,
        method = "",
        timed_out = true,
    )


public function m_diagnostics(message: Message) -> ptr[json.Array]?:
    return j_arr(j_dig(m_field(message, "params"), "diagnostics"))


public function range_of(value: json.Value) -> Option[json.Value]:
    return j_field(value, "range")


public function range_start_line(range: Option[json.Value]) -> Option[int]:
    return j_int(j_dig(j_dig(range, "start"), "line"))


public function range_start_char(range: Option[json.Value]) -> Option[int]:
    return j_int(j_dig(j_dig(range, "start"), "character"))


public function range_end_line(range: Option[json.Value]) -> Option[int]:
    return j_int(j_dig(j_dig(range, "end"), "line"))


public function range_end_char(range: Option[json.Value]) -> Option[int]:
    return j_int(j_dig(j_dig(range, "end"), "character"))


public function m_result_range(message: Message) -> Option[json.Value]:
    return j_dig(m_result(message), "range")

# ── string list helpers ─────────────────────────────────────────────────────

public function str_vec_create() -> vec.Vec[str]:
    return vec.Vec[str].create()


public function str_vec_release(values: ref[vec.Vec[str]]) -> void:
    values.release()


public function str_vec_contains(values: ref[vec.Vec[str]], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).equal(needle):
            return true
        index += 1
    return false


public function str_vec_any_ends_with(values: ref[vec.Vec[str]], suffix: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).ends_with(suffix):
            return true
        index += 1
    return false


public function str_vec_from_value(value: Option[json.Value]) -> vec.Vec[str]:
    var values = vec.Vec[str].create()
    let arr = j_arr(value)
    if arr == null:
        return values
    var index: ptr_uint = 0
    let count = j_array_len(arr)
    while index < count:
        match j_at_raw(arr, index):
            Option.some as payload:
                match payload.value.as_string():
                    Option.some as item:
                        values.push(item.value)
                    Option.none:
                        values.push("")
            Option.none:
                values.push("")
        index += 1
    return values


## Kernel#Array length semantics for a parsed JSON value (nil/absent -> 0,
## array -> length, object -> entries, scalar -> 1), used where Ruby wraps a
## result with Array(...).
public function j_array_like_len(value: Option[json.Value]) -> ptr_uint:
    match value:
        Option.none:
            return 0
        Option.some as payload:
            if payload.value.is_null():
                return 0
            let arr = payload.value.as_array()
            if arr != null:
                return j_array_len(arr)
            let obj = payload.value.as_object()
            if obj != null:
                return object_entry_count(obj)
            return 1


public function str_list_from_value(value: Option[json.Value]) -> StrList:
    return StrList(present = j_arr(value) != null, values = str_vec_from_value(value))


public function str_list_release(list: ref[StrList]) -> void:
    list.values.release()


public function str_list_contains(list: ref[StrList], needle: str) -> bool:
    return str_vec_contains(ref_of(list.values), needle)


public function str_list_missing_message(label: str) -> string.String:
    return string.String.from_str(label)

# ── inspection helpers ──────────────────────────────────────────────────────

public function inspect_json_value(value: json.Value) -> string.String:
    if value.is_null():
        return string.String.from_str("nil")
    var buffer = string.String.create()
    append_json_value(ref_of(buffer), value)
    return buffer


public function inspect_value_opt(value: Option[json.Value]) -> string.String:
    match value:
        Option.some as payload:
            return inspect_json_value(payload.value)
        Option.none:
            return string.String.from_str("nil")


public function inspect_str_opt(value: Option[str]) -> string.String:
    match value:
        Option.some as payload:
            var buffer = string.String.create()
            append_json_string(ref_of(buffer), payload.value)
            return buffer
        Option.none:
            return string.String.from_str("nil")


public function inspect_int_opt(value: Option[int]) -> string.String:
    match value:
        Option.some as payload:
            var buffer = string.String.create()
            buffer.append_format(f"#{payload.value}")
            return buffer
        Option.none:
            return string.String.from_str("nil")


public function inspect_bool_opt(value: Option[bool]) -> string.String:
    match value:
        Option.some as payload:
            return string.String.from_str(if payload.value: "true" else: "false")
        Option.none:
            return string.String.from_str("nil")


function append_str_span_inspect(buffer: ref[string.String], values: span[str]) -> void:
    buffer.append("[")
    var index: ptr_uint = 0
    while index < values.len:
        if index > 0:
            buffer.append(", ")
        append_json_string(buffer, unsafe: read(values.data + index))
        index += 1
    buffer.append("]")


public function inspect_str_vec(values: ref[vec.Vec[str]]) -> string.String:
    var buffer = string.String.create()
    append_str_span_inspect(ref_of(buffer), values.as_span())
    return buffer


public function inspect_str_span(values: span[str]) -> string.String:
    var buffer = string.String.create()
    append_str_span_inspect(ref_of(buffer), values)
    return buffer

# ── assertions ──────────────────────────────────────────────────────────────

public function case_context_create(root: str) -> CaseContext:
    return CaseContext(root = string.String.from_str(root), failures = vec.Vec[string.String].create())


public function ctx_release(ctx: ref[CaseContext]) -> void:
    ctx.root.release()
    var index: ptr_uint = 0
    while index < ctx.failures.len():
        let item = ctx.failures.get(index) else:
            break
        unsafe:
            var message = read(item)
            message.release()
        index += 1
    ctx.failures.release()


public function ctx_check(ctx: ref[CaseContext], condition: bool, message: str) -> bool:
    if not condition:
        ctx.failures.push(string.String.from_str(message))
    return condition


public function ctx_check_owned(ctx: ref[CaseContext], condition: bool, message: string.String) -> bool:
    if condition:
        var owned = message
        owned.release()
    else:
        ctx.failures.push(message)
    return condition


public function ctx_eq_int(ctx: ref[CaseContext], actual: Option[int], expected: int, label: str) -> void:
    var matches = false
    match actual:
        Option.some as payload:
            matches = payload.value == expected
        Option.none:
            pass
    if matches:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": expected ")
    message.append_format(f"#{expected}")
    message.append(", got ")
    var got = inspect_int_opt(actual)
    message.append(got.as_str())
    got.release()
    ctx.failures.push(message)


public function ctx_eq_str(ctx: ref[CaseContext], actual: Option[str], expected: str, label: str) -> void:
    var matches = false
    match actual:
        Option.some as payload:
            matches = payload.value.equal(expected)
        Option.none:
            pass
    if matches:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": expected ")
    append_json_string(ref_of(message), expected)
    message.append(", got ")
    var got = inspect_str_opt(actual)
    message.append(got.as_str())
    got.release()
    ctx.failures.push(message)


public function ctx_eq_bool(ctx: ref[CaseContext], actual: Option[bool], expected: bool, label: str) -> void:
    var matches = false
    match actual:
        Option.some as payload:
            matches = payload.value == expected
        Option.none:
            pass
    if matches:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": expected ")
    message.append(if expected: "true" else: "false")
    message.append(", got ")
    var got = inspect_bool_opt(actual)
    message.append(got.as_str())
    got.release()
    ctx.failures.push(message)


function option_values_equal(left: Option[json.Value], right: Option[json.Value]) -> bool:
    match left:
        Option.some as lv:
            match right:
                Option.some as rv:
                    return common_mod.json_value_equal(lv.value, rv.value)
                Option.none:
                    return lv.value.is_null()
        Option.none:
            match right:
                Option.some as rv:
                    return rv.value.is_null()
                Option.none:
                    return true


public function ctx_eq_value(
    ctx: ref[CaseContext],
    actual: Option[json.Value],
    expected: Option[json.Value],
    label: str,
) -> void:
    if option_values_equal(actual, expected):
        return
    var message = string.String.create()
    message.append(label)
    message.append(": expected ")
    var expected_text = inspect_value_opt(expected)
    message.append(expected_text.as_str())
    expected_text.release()
    message.append(", got ")
    var actual_text = inspect_value_opt(actual)
    message.append(actual_text.as_str())
    actual_text.release()
    ctx.failures.push(message)


public function ctx_eq_nil(ctx: ref[CaseContext], actual: Option[json.Value], label: str) -> void:
    ctx_eq_value(ctx, actual, Option[json.Value].none, label)


public function ctx_eq_str_vec(
    ctx: ref[CaseContext],
    actual: ref[vec.Vec[str]],
    expected: span[str],
    label: str,
) -> void:
    var matches = actual.len() == expected.len
    if matches:
        var index: ptr_uint = 0
        while index < expected.len:
            let item = actual.get(index) else:
                matches = false
                break
            if not unsafe: read(item).equal(unsafe: read(expected.data + index)):
                matches = false
                break
            index += 1
    if matches:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": expected ")
    append_str_span_inspect(ref_of(message), expected)
    message.append(", got ")
    var got = inspect_str_vec(actual)
    message.append(got.as_str())
    got.release()
    ctx.failures.push(message)


public function ctx_eq_str_array_opt(
    ctx: ref[CaseContext],
    actual: Option[json.Value],
    expected: span[str],
    label: str,
) -> void:
    let arr = j_arr(actual)
    if arr == null:
        var message = string.String.create()
        message.append(label)
        message.append(": expected ")
        append_str_span_inspect(ref_of(message), expected)
        message.append(", got ")
        var got = inspect_value_opt(actual)
        message.append(got.as_str())
        got.release()
        ctx.failures.push(message)
        return
    var values = str_vec_from_value(actual)
    ctx_eq_str_vec(ctx, ref_of(values), expected, label)
    values.release()


public function ctx_fail(ctx: ref[CaseContext], message: str) -> void:
    ctx.failures.push(string.String.from_str(message))

# ── URI and fixtures ────────────────────────────────────────────────────────

function uri_safe_byte(value: ubyte) -> bool:
    let upper = value >= 65 and value <= 90
    let lower = value >= 97 and value <= 122
    let digit = value >= 48 and value <= 57
    return upper or lower or digit or value == 45 or value == 95 or value == 46 or value == 126


function uri_hex_digit(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 65 + (value - 10)


## `file://` URI with Ruby CGI.escape per path segment semantics (slash kept
## as the segment join separator).  The paths the harness uses carry no
## trailing slash; leading slashes and empty inner segments survive.
public function path_to_uri(path: str) -> string.String:
    var result = string.String.create()
    result.append("file://")
    var index: ptr_uint = 0
    while index < path.len:
        let value = path.byte_at(index)
        if value == 47:
            result.push_byte(47)
        else if uri_safe_byte(value):
            result.push_byte(value)
        else:
            result.push_byte(37)
            result.push_byte(uri_hex_digit(value >> 4))
            result.push_byte(uri_hex_digit(value & 0x0F))
        index += 1
    return result


public function write_fixture(dir: str, name: str, text_value: str) -> string.String:
    let path = path_ops.join(dir, name)
    common_mod.write_text_required(path.as_str(), text_value)
    return path

# ── notification filters ────────────────────────────────────────────────────

public function notification_filter_any() -> NotificationFilter:
    return NotificationFilter(
        match_uri = false,
        uri = "",
        require_items = false,
        match_token = false,
        token = "",
        require_value_object = false,
        value_kind = "",
    )


public function notification_filter_uri(uri: str, require_items: bool) -> NotificationFilter:
    return NotificationFilter(
        match_uri = true,
        uri = uri,
        require_items = require_items,
        match_token = false,
        token = "",
        require_value_object = false,
        value_kind = "",
    )


public function notification_filter_progress(
    token: str,
    require_value_object: bool,
    value_kind: str,
) -> NotificationFilter:
    return NotificationFilter(
        match_uri = false,
        uri = "",
        require_items = false,
        match_token = true,
        token = token,
        require_value_object = require_value_object,
        value_kind = value_kind,
    )


function notification_filter_matches(filter: NotificationFilter, root: json.Value) -> bool:
    let params = j_field(root, "params")
    if filter.match_uri:
        let actual_uri = j_str(j_dig(params, "uri"))
        var uri_ok = false
        match actual_uri:
            Option.some as payload:
                uri_ok = payload.value.equal(filter.uri)
            Option.none:
                pass
        if not uri_ok:
            return false
        if filter.require_items:
            let diagnostics = j_arr(j_dig(params, "diagnostics"))
            if diagnostics == null:
                return false
            if j_array_len(diagnostics) == 0:
                return false
    if filter.match_token:
        let actual_token = j_str(j_dig(params, "token"))
        var token_ok = false
        match actual_token:
            Option.some as payload:
                token_ok = payload.value.equal(filter.token)
            Option.none:
                pass
        if not token_ok:
            return false
    if filter.require_value_object:
        if j_obj(j_dig(params, "value")) == null:
            return false
    if filter.value_kind.len > 0:
        let actual_kind = j_str(j_dig(j_dig(params, "value"), "kind"))
        var kind_ok = false
        match actual_kind:
            Option.some as payload:
                kind_ok = payload.value.equal(filter.value_kind)
            Option.none:
                pass
        if not kind_ok:
            return false
    return true

# ── client protocol ─────────────────────────────────────────────────────────

public function lsp_client_create(bin: str, root: str, timeout_seconds: double) -> LspClient:
    var client = LspClient(
        child = process_mod.ChildProcess(pid = 0, stdin_fd = -1, stdout_fd = -1, stderr_fd = -1),
        started = false,
        timeout_seconds = timeout_seconds,
        next_id = 1,
        buffer = string.String.create(),
        buffer_start = 0,
        exited = false,
        exit_known = false,
        exit_status = 0,
        notifications = vec.Vec[Message].create(),
        server_requests = vec.Vec[Message].create(),
        owned_roots = vec.Vec[json.Value].create(),
        stderr_text = string.String.create(),
        start_error = Option[string.String].none,
    )
    let command = array[str, 6]("bash", "-c", MEMORY_LIMIT_COMMAND, "bash", bin, "lsp")
    match process_mod.spawn_in(command.as_span(), root):
        Result.success as payload:
            client.child = payload.value
            client.started = true
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("spawn failed: ")
            message.append(error.message.as_str())
            error.release()
            client.start_error = Option[string.String].some(value = message)
    return client


function consume_buffer(client: ref[LspClient], amount: ptr_uint) -> void:
    client.buffer_start += amount
    if client.buffer_start >= client.buffer.len:
        client.buffer.clear()
        client.buffer_start = 0
        return
    if client.buffer_start >= 65536 or client.buffer_start * 2 >= client.buffer.len:
        let remaining = client.buffer.len - client.buffer_start
        let view = raw_view(ref_of(client.buffer))
        let tail = raw_slice(view, client.buffer_start, remaining)
        var replacement = string.String.with_capacity(remaining)
        replacement.append(tail)
        client.buffer.release()
        client.buffer = replacement
        client.buffer_start = 0


function fill_buffer(client: ref[LspClient], deadline_ms: double) -> FillResult:
    let now = monotonic_ms()
    if now >= deadline_ms:
        return FillResult.timeout
    let remaining = deadline_ms - now
    var wait_ms = int<-remaining
    if wait_ms < 1:
        wait_ms = 1
    match client.child.read_stdout(wait_ms):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return FillResult.failed
        Result.success as payload:
            var data = payload.value
            let has_data = data.data.len > 0
            let closed = data.closed
            if has_data:
                append_raw_string(ref_of(client.buffer), data.data)
            data.release()
            if has_data:
                return FillResult.data
            if closed:
                return FillResult.closed
            return FillResult.timeout


function decimal_digits(value: str) -> int:
    var index: ptr_uint = 0
    var result: int = 0
    var any = false
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value < 48 or byte_value > 57:
            break
        any = true
        result = result * 10 + int<-(byte_value - 48)
        index += 1
    if not any:
        return 0
    return result


function key_is_content_length(key: str) -> bool:
    if key.len != 14:
        return false
    let target = "content-length"
    var index: ptr_uint = 0
    while index < 14:
        var lower = int<-key.byte_at(index)
        if lower >= 65 and lower <= 90:
            lower += 32
        if lower != int<-target.byte_at(index):
            return false
        index += 1
    return true


function parse_headers(header_text: str) -> HeaderInfo:
    var info = HeaderInfo(found = false, length = 0)
    var line_start: ptr_uint = 0
    while line_start < header_text.len:
        let view = header_text
        var line_end = line_start
        while line_end < view.len and view.byte_at(line_end) != 10:
            line_end += 1
        var content_end = line_end
        if content_end > line_start and view.byte_at(content_end - 1) == 13:
            content_end -= 1
        let line = raw_slice(view, line_start, content_end - line_start)
        let colon = line.find_byte(58)
        match colon:
            Option.some as payload:
                let key = raw_slice(line, 0, payload.value).trim_ascii_whitespace()
                let rest = raw_slice(line, payload.value + 1, line.len - payload.value - 1).trim_ascii_whitespace()
                if key_is_content_length(key):
                    info.found = true
                    info.length = decimal_digits(rest)
            Option.none:
                pass
        line_start = line_end + 1
    return info


function make_message(root: json.Value) -> Message:
    var message = Message(
        root = root,
        is_request = false,
        is_notification = false,
        is_response = true,
        has_method = false,
        method = "",
        timed_out = false,
    )
    let obj = root.as_object() else:
        return message
    unsafe:
        let method_opt = read(obj).get_string("method")
        match method_opt:
            Option.some as found:
                message.has_method = true
                message.method = found.value
                let id_ptr = read(obj).get("id")
                if id_ptr != null:
                    message.is_request = true
                    message.is_notification = false
                    message.is_response = false
                else:
                    message.is_request = false
                    message.is_notification = true
                    message.is_response = false
            Option.none:
                pass
    return message


function read_message(client: ref[LspClient], deadline_ms: double) -> Option[Message]:
    while true:
        let view = raw_view(ref_of(client.buffer))
        if client.buffer_start < view.len:
            let tail = raw_slice(view, client.buffer_start, view.len - client.buffer_start)
            match tail.find_substring("\r\n\r\n"):
                Option.some as header_payload:
                    let header_end = client.buffer_start + header_payload.value
                    let header_text = raw_slice(view, client.buffer_start, header_end - client.buffer_start)
                    let header = parse_headers(header_text)
                    let new_start = header_end + 4
                    if not header.found or header.length <= 0:
                        consume_buffer(client, new_start - client.buffer_start)
                        return Option[Message].none
                    consume_buffer(client, new_start - client.buffer_start)
                    let body_length = ptr_uint<-header.length
                    while client.buffer.len - client.buffer_start < body_length:
                        match fill_buffer(client, deadline_ms):
                            FillResult.data:
                                pass
                            FillResult.closed:
                                return Option[Message].none
                            FillResult.timeout:
                                return Option[Message].none
                            FillResult.failed:
                                return Option[Message].none
                    let body_view = raw_view(ref_of(client.buffer))
                    let body = raw_slice(body_view, client.buffer_start, body_length)
                    let parsed = json.parse(body)
                    consume_buffer(client, body_length)
                    match parsed:
                        Result.success as payload:
                            let root = payload.value
                            client.owned_roots.push(root)
                            return Option[Message].some(value = make_message(root))
                        Result.failure as failure:
                            var error = failure.error
                            error.release()
                            return Option[Message].none
                Option.none:
                    pass
        match fill_buffer(client, deadline_ms):
            FillResult.data:
                pass
            FillResult.closed:
                return Option[Message].none
            FillResult.timeout:
                return Option[Message].none
            FillResult.failed:
                return Option[Message].none


public function lsp_client_write_raw(client: ref[LspClient], body: str) -> void:
    var frame = string.String.with_capacity(body.len + 48)
    defer: frame.release()
    frame.append("Content-Length: ")
    fmt.append_ptr_uint(ref_of(frame), body.len)
    frame.append("\r\n\r\n")
    frame.append(body)
    match client.child.write_stdin(frame.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            client.exited = true
            client.exit_known = false
        Result.success:
            pass


function answer_server_request(client: ref[LspClient], message: Message) -> void:
    var result_text = string.String.create()
    defer: result_text.release()
    if message.has_method and message.method.equal("workspace/configuration"):
        var count: ptr_uint = 0
        let params = m_field(message, "params")
        let params_array = j_arr(params)
        if params_array != null:
            count = j_array_len(params_array)
        else:
            let items_array = j_arr(j_dig(params, "items"))
            if items_array != null:
                count = j_array_len(items_array)
        result_text.append("[")
        var index: ptr_uint = 0
        while index < count:
            if index > 0:
                result_text.append(",")
            result_text.append("null")
            index += 1
        result_text.append("]")
    else:
        result_text.append("null")

    var body = string.String.create()
    defer: body.release()
    body.append("{\"jsonrpc\":\"2.0\",\"id\":")
    match m_field_raw(message, "id"):
        Option.some as id_payload:
            append_json_value(ref_of(body), id_payload.value)
        Option.none:
            body.append("null")
    body.append(",\"result\":")
    body.append(result_text.as_str())
    body.append("}")
    lsp_client_write_raw(client, body.as_str())


function read_next(client: ref[LspClient], deadline_ms: double) -> Option[Message]:
    let message = read_message(client, deadline_ms)
    match message:
        Option.none:
            return Option[Message].none
        Option.some as payload:
            let item = payload.value
            if item.has_method:
                if item.is_request:
                    client.server_requests.push(item)
                    answer_server_request(client, item)
                else if item.is_notification:
                    client.notifications.push(item)
            return Option[Message].some(value = item)


public function lsp_client_notify(client: ref[LspClient], method: str, params_json: str) -> void:
    var body = string.String.create()
    defer: body.release()
    body.append("{\"jsonrpc\":\"2.0\",\"method\":")
    append_json_string(ref_of(body), method)
    body.append(",\"params\":")
    body.append(params_json)
    body.append("}")
    lsp_client_write_raw(client, body.as_str())


function read_until(client: ref[LspClient], id: int, timeout_seconds: double) -> Message:
    let deadline_ms = monotonic_ms() + timeout_seconds * 1000.0
    while true:
        match read_next(client, deadline_ms):
            Option.none:
                return timeout_message()
            Option.some as payload:
                let item = payload.value
                if item.is_response:
                    let actual_id = j_int(m_field_raw(item, "id"))
                    var matches = false
                    match actual_id:
                        Option.some as number:
                            matches = number.value == id
                        Option.none:
                            pass
                    if matches:
                        return item


public function lsp_client_request_with_id(
    client: ref[LspClient],
    method: str,
    params_json: str,
    id: int,
    timeout_seconds: double,
) -> Message:
    var body = string.String.create()
    defer: body.release()
    body.append("{\"jsonrpc\":\"2.0\",\"id\":")
    fmt.append_int(ref_of(body), id)
    body.append(",\"method\":")
    append_json_string(ref_of(body), method)
    body.append(",\"params\":")
    body.append(params_json)
    body.append("}")
    lsp_client_write_raw(client, body.as_str())
    return read_until(client, id, timeout_seconds)


public function lsp_client_request_timeout(
    client: ref[LspClient],
    method: str,
    params_json: str,
    timeout_seconds: double,
) -> Message:
    let id = client.next_id
    client.next_id += 1
    return lsp_client_request_with_id(client, method, params_json, id, timeout_seconds)


public function lsp_client_request(client: ref[LspClient], method: str, params_json: str) -> Message:
    return lsp_client_request_timeout(client, method, params_json, client.timeout_seconds)


public function lsp_client_request_value(client: ref[LspClient], method: str, params_value: json.Value) -> Message:
    let id = client.next_id
    client.next_id += 1
    var body = string.String.create()
    defer: body.release()
    body.append("{\"jsonrpc\":\"2.0\",\"id\":")
    fmt.append_int(ref_of(body), id)
    body.append(",\"method\":")
    append_json_string(ref_of(body), method)
    body.append(",\"params\":")
    append_json_value(ref_of(body), params_value)
    body.append("}")
    lsp_client_write_raw(client, body.as_str())
    return read_until(client, id, client.timeout_seconds)


public function lsp_client_wait_notification(
    client: ref[LspClient],
    method: str,
    timeout_seconds: double,
    filter: NotificationFilter,
) -> Option[Message]:
    var index: ptr_uint = 0
    while index < client.notifications.len():
        let item = client.notifications.get(index) else:
            break
        let message = unsafe: read(item)
        if message.has_method and message.is_notification and message.method.equal(method) and
            notification_filter_matches(filter, message.root):
            let removed = client.notifications.remove(index)
            match removed:
                Option.some as payload:
                    return Option[Message].some(value = payload.value)
                Option.none:
                    return Option[Message].none
        index += 1

    let deadline_ms = monotonic_ms() + timeout_seconds * 1000.0
    while true:
        match read_next(client, deadline_ms):
            Option.none:
                return Option[Message].none
            Option.some as payload:
                let message = payload.value
                if message.has_method and message.is_notification and message.method.equal(method) and
                    notification_filter_matches(filter, message.root):
                    return Option[Message].some(value = message)


public function lsp_client_wait_server_request(
    client: ref[LspClient],
    method: str,
    timeout_seconds: double,
) -> Option[Message]:
    var index: ptr_uint = 0
    while index < client.server_requests.len():
        let item = client.server_requests.get(index) else:
            break
        let message = unsafe: read(item)
        if message.has_method and message.is_request and message.method.equal(method):
            let removed = client.server_requests.remove(index)
            match removed:
                Option.some as payload:
                    return Option[Message].some(value = payload.value)
                Option.none:
                    return Option[Message].none
        index += 1

    let deadline_ms = monotonic_ms() + timeout_seconds * 1000.0
    while true:
        match read_next(client, deadline_ms):
            Option.none:
                return Option[Message].none
            Option.some as payload:
                let message = payload.value
                if message.has_method and message.is_request and message.method.equal(method):
                    return Option[Message].some(value = message)


public function lsp_client_wait_for_exit(client: ref[LspClient], timeout_seconds: double) -> Option[int]:
    if client.exited:
        if client.exit_known:
            return Option[int].some(value = client.exit_status)
        return Option[int].none
    let deadline_ms = monotonic_ms() + timeout_seconds * 1000.0
    while true:
        match client.child.try_wait():
            Result.failure as failure:
                var error = failure.error
                error.release()
                client.exited = true
                client.exit_known = false
                return Option[int].none
            Result.success as payload:
                match payload.value:
                    Option.some as status:
                        client.exited = true
                        if status.value.term_signal == 0:
                            client.exit_status = int<-status.value.exit_code
                            client.exit_known = true
                            return Option[int].some(value = client.exit_status)
                        client.exit_known = false
                        return Option[int].none
                    Option.none:
                        pass
        if monotonic_ms() >= deadline_ms:
            return Option[int].none
        let _ = time_mod.sleep_milliseconds(10)


function collect_stderr(client: ref[LspClient]) -> void:
    while true:
        match client.child.read_stderr(0):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return
            Result.success as payload:
                var data = payload.value
                let has_data = data.data.len > 0
                let closed = data.closed
                if has_data:
                    append_raw_string(ref_of(client.stderr_text), data.data)
                data.release()
                if closed or not has_data:
                    return


public function lsp_client_stop(client: ref[LspClient]) -> void:
    if not client.started:
        client.child.release()
        return
    match client.child.close_stdin():
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    if not client.exited:
        let _ = lsp_client_wait_for_exit(client, 1.0)
        if not client.exited:
            match client.child.kill(15):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                Result.success:
                    pass
            let _ = lsp_client_wait_for_exit(client, 1.0)
            if not client.exited:
                match client.child.kill(9):
                    Result.failure as failure:
                        var error = failure.error
                        error.release()
                    Result.success:
                        pass
                let _ = lsp_client_wait_for_exit(client, 1.0)
    collect_stderr(client)
    client.child.release()


public function lsp_client_release(client: ref[LspClient]) -> void:
    client.buffer.release()
    client.stderr_text.release()
    client.notifications.release()
    client.server_requests.release()
    var index: ptr_uint = 0
    while index < client.owned_roots.len():
        let item = client.owned_roots.get(index) else:
            break
        unsafe:
            let value = read(item)
            json.release_value(value)
        index += 1
    client.owned_roots.release()
    match client.start_error:
        Option.some as payload:
            var message = payload.value
            message.release()
            client.start_error = Option[string.String].none
        Option.none:
            pass

# ── protocol helpers ────────────────────────────────────────────────────────

public function initialize_params_json(root: str, capabilities_json: str, folders_json: str) -> string.String:
    var params = string.String.create()
    params.append("{\"processId\":null,\"rootUri\":")
    var uri = path_to_uri(root)
    append_json_string(ref_of(params), uri.as_str())
    uri.release()
    params.append(",\"capabilities\":")
    params.append(capabilities_json)
    if folders_json.len > 0:
        params.append(",\"workspaceFolders\":")
        params.append(folders_json)
    params.append("}")
    return params


public function lsp_initialize(
    client: ref[LspClient],
    root: str,
    capabilities_json: str,
    folders_json: str,
) -> Message:
    var params = initialize_params_json(root, capabilities_json, folders_json)
    defer: params.release()
    let response = lsp_client_request(client, "initialize", params.as_str())
    lsp_client_notify(client, "initialized", "{}")
    return response


public function open_document(client: ref[LspClient], path: str, version: int) -> void:
    var source = string.String.create()
    match fs.read_text(path):
        Result.success as payload:
            source = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
    defer: source.release()
    var uri = path_to_uri(path)
    defer: uri.release()
    var params = string.String.create()
    defer: params.release()
    params.append("{\"textDocument\":{\"uri\":")
    append_json_string(ref_of(params), uri.as_str())
    params.append(",\"languageId\":\"milk-tea\",\"version\":")
    fmt.append_int(ref_of(params), version)
    params.append(",\"text\":")
    append_json_string(ref_of(params), source.as_str())
    params.append("}}")
    lsp_client_notify(client, "textDocument/didOpen", params.as_str())


public function position_params_extra(path: str, line: int, character: int, extra: str) -> string.String:
    var params = string.String.create()
    var uri = path_to_uri(path)
    params.append("{\"textDocument\":{\"uri\":")
    append_json_string(ref_of(params), uri.as_str())
    params.append("},\"position\":{\"line\":")
    fmt.append_int(ref_of(params), line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), character)
    params.append("}")
    if extra.len > 0:
        params.append(extra)
    params.append("}")
    uri.release()
    return params


public function position_params(path: str, line: int, character: int) -> string.String:
    return position_params_extra(path, line, character, "")


public function publish_for(
    client: ref[LspClient],
    uri: str,
    timeout_seconds: double,
    require_items: bool,
) -> Option[Message]:
    return lsp_client_wait_notification(
        client,
        "textDocument/publishDiagnostics",
        timeout_seconds,
        notification_filter_uri(uri, require_items),
    )


public function settled_diagnostics_count(client: ref[LspClient], uri: str, timeout_seconds: double) -> ptr_uint:
    var last = publish_for(client, uri, timeout_seconds, false)
    while true:
        let next_message = publish_for(client, uri, 0.25, false)
        match next_message:
            Option.some as payload:
                last = Option[Message].some(value = payload.value)
            Option.none:
                break
    match last:
        Option.some as payload:
            let diagnostics = m_diagnostics(payload.value)
            let array = diagnostics else:
                return 0
            return j_array_len(array)
        Option.none:
            return 0


public function text_length(value: Option[str]) -> ptr_uint:
    match value:
        Option.some as payload:
            return payload.value.len
        Option.none:
            return 0


public function opt_str_contains(value: Option[str], needle: str) -> bool:
    match value:
        Option.some as payload:
            return payload.value.contains_substring(needle)
        Option.none:
            return false
