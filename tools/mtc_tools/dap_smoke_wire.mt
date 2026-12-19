# Shared DAP transport helpers for the native smoke and async probe tools.
# Framing, buffered reads, stderr capture, and the ordered result map used by
# the smoke report all live here so both commands use one implementation.

import std.fs as fs
import std.string as string
import std.vec as vec
import std.json as json
import std.process as process_mod
import std.time as time
import std.fmt as fmt

public const FRAME_TIMEOUT: int = 0
public const FRAME_MESSAGE: int = 1
public const FRAME_CLOSED: int = 2
public const FRAME_FAILED: int = 3

public const RESPONSE_NORMAL: int = 0
public const RESPONSE_CLOSED: int = 1
public const RESPONSE_TIMEOUT: int = 2


## Milliseconds from the monotonic clock.
public function monotonic_ms() -> double:
    var ts = zero[time.TimeSpec]
    let rc = time.monotonic(ref_of(ts))
    if rc != 0:
        return 0.0
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1000000.0


public function sleep_ms(milliseconds: int) -> void:
    if milliseconds <= 0:
        return
    let _ = time.sleep_milliseconds(ptr_uint<-milliseconds)


public function append_int_text(output: ref[string.String], value: int) -> void:
    fmt.append_int(output, value)


public function append_escaped(output: ref[string.String], value: str) -> void:
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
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
        else:
            output.push_byte(byte_value)
        index += 1


## JSON string escaping for pretty output (Ruby's JSON.pretty_generate shape).
function append_json_escaped(output: ref[string.String], value: str) -> void:
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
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
        else if byte_value == 8:
            output.append("\\b")
        else if byte_value == 12:
            output.append("\\f")
        else if byte_value < 32:
            output.append("\\u00")
            let high = byte_value / 16
            let low = byte_value % 16
            output.push_byte(hex_digit(high))
            output.push_byte(hex_digit(low))
        else:
            output.push_byte(byte_value)
        index += 1


function hex_digit(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 87 + value


public function contains_ignore_case(haystack: str, needle: str) -> bool:
    if needle.len == 0:
        return true
    if haystack.len < needle.len:
        return false
    var start: ptr_uint = 0
    while start <= haystack.len - needle.len:
        var matched = true
        var offset: ptr_uint = 0
        while offset < needle.len:
            let left = lower_byte(haystack.byte_at(start + offset))
            let right = lower_byte(needle.byte_at(offset))
            if left != right:
                matched = false
                break
            offset += 1
        if matched:
            return true
        start += 1
    return false


function lower_byte(value: ubyte) -> ubyte:
    if value >= 65 and value <= 90:
        return value + 32
    return value


public function object_string(object: ptr[json.Object], key: str) -> Option[str]:
    return unsafe: read(object).get_string(key)


public function object_number(object: ptr[json.Object], key: str) -> Option[double]:
    return unsafe: read(object).get_number(key)


public function object_int(object: ptr[json.Object], key: str) -> Option[int]:
    match unsafe: read(object).get_number(key):
        Option.some as number:
            return Option[int].some(value = int<-number.value)
        Option.none:
            return Option[int].none


public function object_boolean(object: ptr[json.Object], key: str) -> Option[bool]:
    return unsafe: read(object).get_boolean(key)


public function object_object(object: ptr[json.Object], key: str) -> ptr[json.Object]?:
    return unsafe: read(object).get_object(key)


public function object_array(object: ptr[json.Object], key: str) -> ptr[json.Array]?:
    return unsafe: read(object).get_array(key)


public function object_value(object: ptr[json.Object], key: str) -> ptr[json.Value]?:
    return unsafe: read(object).get(key)


public function object_key_count(object: ptr[json.Object]) -> ptr_uint:
    return unsafe: read(object).len()


public function object_key_at(object: ptr[json.Object], index: ptr_uint) -> Option[str]:
    unsafe:
        let entries = read(object).entries
        let entry = entries.get(index) else:
            return Option[str].none
        return Option[str].some(value = read(entry).key.as_str())


public function array_len(array: ptr[json.Array]) -> ptr_uint:
    return unsafe: read(array).len()


public function array_get(array: ptr[json.Array], index: ptr_uint) -> ptr[json.Value]?:
    return unsafe: read(array).get(index)


public function array_string(array: ptr[json.Array], index: ptr_uint) -> Option[str]:
    return unsafe: read(array).get_string(index)


public function array_object(array: ptr[json.Array], index: ptr_uint) -> ptr[json.Object]?:
    return unsafe: read(array).get_object(index)


public function array_int(array: ptr[json.Array], index: ptr_uint) -> Option[int]:
    match unsafe: read(array).get_number(index):
        Option.some as number:
            return Option[int].some(value = int<-number.value)
        Option.none:
            return Option[int].none


public function parse_unsigned(value: str) -> ptr_uint:
    var result: ptr_uint = 0
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value < 48 or byte_value > 57:
            break
        result = result * 10z + ptr_uint<-ubyte<-byte_value - 48z
        index += 1
    return result


function header_content_length(headers: str) -> Option[ptr_uint]:
    var position: ptr_uint = 0
    while position <= headers.len:
        var end = position
        while end < headers.len and headers.byte_at(end) != 10:
            end += 1
        let line = headers.slice(position, end - position).trim_ascii_whitespace()
        var colon: ptr_uint = 0
        while colon < line.len and line.byte_at(colon) != 58:
            colon += 1
        if colon < line.len:
            let key = line.slice(0, colon).trim_ascii_whitespace()
            if contains_ignore_case(key, "content-length") and key.len == 14:
                let value = line.slice(colon + 1, line.len - colon - 1).trim_ascii_whitespace()
                return Option[ptr_uint].some(value = parse_unsigned(value))
        if end >= headers.len:
            break
        position = end + 1
    return Option[ptr_uint].none

public struct Connection:
    child: process_mod.ChildProcess
    buffer: string.String
    start: ptr_uint
    eof: bool
    failed: bool
    failure: string.String
    stderr_raw: string.String
    stderr_closed: bool
    started: bool


function connection_empty() -> Connection:
    return Connection(
        child = process_mod.ChildProcess(pid = 0, stdin_fd = -1, stdout_fd = -1, stderr_fd = -1),
        buffer = string.String.create(),
        start = 0,
        eof = false,
        failed = false,
        failure = string.String.create(),
        stderr_raw = string.String.create(),
        stderr_closed = false,
        started = false,
    )


## Spawn `args` with `cwd`, inheriting the parent environment, and wrap its
## pipes in a Connection.  A spawn failure is recorded in `failure` and leaves
## `started` false.
public function connection_spawn(args: ref[vec.Vec[string.String]], cwd: Option[str]) -> Connection:
    var connection = connection_empty()
    var views = vec.Vec[str].create()
    defer: views.release()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        unsafe:
            views.push(read(item).as_str())
        index += 1
    match process_mod.spawn_inheriting_env(
        views.as_span(), cwd, span[process_mod.EnvironmentEntry]()
    ):
        Result.success as payload:
            connection.child = payload.value
            connection.started = true
        Result.failure as failure:
            var error = failure.error
            connection.failure.append(error.message.as_str())
            error.release()
    return connection


public function connection_write_frame(connection: ref[Connection], json_text: str) -> bool:
    if connection.failed or not connection.started:
        return false
    var frame = string.String.create()
    defer: frame.release()
    frame.append("Content-Length: ")
    frame.append_format(f"#{json_text.len}")
    frame.append("\r\n\r\n")
    frame.append(json_text)
    var sent: ptr_uint = 0
    let total = frame.len()
    while sent < total:
        let slice = frame.as_str().slice(sent, total - sent)
        match connection.child.write_stdin(slice):
            Result.success as payload:
                let written = payload.value
                if written == 0:
                    connection_mark_failed(connection, "write failed")
                    return false
                sent += written
            Result.failure as failure:
                var error = failure.error
                var message = string.String.from_str("write failed: ")
                message.append(error.message.as_str())
                connection_mark_failed_owned(connection, message)
                error.release()
                return false
    return true


function connection_mark_failed(connection: ref[Connection], message: str) -> void:
    if not connection.failed:
        connection.failed = true
        connection.failure.assign(message)


function connection_mark_failed_owned(connection: ref[Connection], message: string.String) -> void:
    if not connection.failed:
        connection.failed = true
        connection.failure.assign(message.as_str())
    var owned = message
    owned.release()

public struct StderrPoll:
    closed: bool
    got_data: bool


public function connection_poll_stderr(connection: ref[Connection], timeout_ms: int) -> StderrPoll:
    if connection.stderr_closed or not connection.started:
        return StderrPoll(closed = true, got_data = false)
    match connection.child.read_stderr(timeout_ms):
        Result.success as payload:
            var result = payload.value
            let got = result.has_data()
            if got:
                connection.stderr_raw.append(result.data.as_str())
            let closed = result.closed
            result.release()
            if closed:
                connection.stderr_closed = true
            return StderrPoll(closed = closed, got_data = got)
        Result.failure as failure:
            var error = failure.error
            error.release()
            connection.stderr_closed = true
            return StderrPoll(closed = true, got_data = false)

public struct FrameOutcome:
    kind: int
    message: json.Value
    error_text: string.String


function frame_outcome(kind: int) -> FrameOutcome:
    return FrameOutcome(
        kind = kind,
        message = json.null_value(),
        error_text = string.String.create(),
    )


function failed_outcome(connection: ref[Connection]) -> FrameOutcome:
    return FrameOutcome(
        kind = FRAME_FAILED,
        message = json.null_value(),
        error_text = string.String.from_str(connection.failure.as_str()),
    )


function compact_buffer(connection: ref[Connection]) -> void:
    if connection.start == 0:
        return
    let total = connection.buffer.len()
    if connection.start >= 4096 and connection.start * 2 >= total:
        let remaining = connection.buffer.as_str().slice(connection.start, total - connection.start)
        var copy = string.String.from_str(remaining)
        connection.buffer.release()
        connection.buffer = copy
        connection.start = 0


## Try to extract one complete frame from the buffer.  Returns 0 when more
## bytes are needed, 1 on success (outcome set to FRAME_MESSAGE), 2 on a
## malformed frame or JSON parse failure.
function extract_frame(connection: ref[Connection], report: ref[FrameOutcome]) -> int:
    if connection.start >= connection.buffer.len():
        return 0
    let buffered = connection.buffer.as_str().slice(
        connection.start, connection.buffer.len() - connection.start
    )
    match buffered.find_substring("\r\n\r\n"):
        Option.some as divider:
            let headers = buffered.slice(0, divider.value)
            match header_content_length(headers):
                Option.some as length_option:
                    let body_offset = divider.value + 4
                    let body_length = length_option.value
                    if buffered.len < body_offset + body_length:
                        return 0
                    let body = buffered.slice(body_offset, body_length)
                    match json.parse(body):
                        Result.success as parsed:
                            connection.start += body_offset + body_length
                            compact_buffer(connection)
                            report.kind = FRAME_MESSAGE
                            report.message = parsed.value
                            return 1
                        Result.failure as failure:
                            var error = failure.error
                            var message = string.String.from_str("json parse failed: ")
                            message.append(error.message.as_str())
                            error.release()
                            connection_mark_failed_owned(connection, message)
                            report.kind = FRAME_FAILED
                            report.error_text = string.String.from_str(connection.failure.as_str())
                            return 2
                Option.none:
                    connection_mark_failed(connection, "malformed frame header")
                    report.kind = FRAME_FAILED
                    report.error_text = string.String.from_str(connection.failure.as_str())
                    return 2
        Option.none:
            return 0
    return 0


## Read one framed JSON message within `timeout_ms`.  The reader polls stdout
## in short slices so stderr is drained alongside it, mirroring the Ruby
## client's background stderr reader.
public function connection_read_frame(connection: ref[Connection], timeout_ms: int) -> FrameOutcome:
    if connection.failed:
        return failed_outcome(connection)
    let deadline = monotonic_ms() + double<-timeout_ms
    while true:
        var outcome = frame_outcome(FRAME_TIMEOUT)
        let status = extract_frame(connection, ref_of(outcome))
        if status == 1:
            return outcome
        if status == 2:
            return outcome
        if connection.eof:
            return frame_outcome(FRAME_CLOSED)
        let now = monotonic_ms()
        let left = deadline - now
        if left <= 0.0:
            return frame_outcome(FRAME_TIMEOUT)
        var slice_ms = int<-left
        if slice_ms > 100:
            slice_ms = 100
        if slice_ms < 0:
            slice_ms = 0
        let _ = connection_poll_stderr(connection, 0)
        match connection.child.read_stdout(slice_ms):
            Result.success as payload:
                var result = payload.value
                let got = result.has_data()
                if got:
                    connection.buffer.append(result.data.as_str())
                let closed = result.closed
                result.release()
                if closed:
                    connection.eof = true
                if not got and not closed and slice_ms == 0:
                    return frame_outcome(FRAME_TIMEOUT)
            Result.failure as failure:
                var error = failure.error
                var message = string.String.from_str("read failed: ")
                message.append(error.message.as_str())
                error.release()
                connection_mark_failed_owned(connection, message)
                return failed_outcome(connection)
    return frame_outcome(FRAME_TIMEOUT)


public function connection_close_stdin(connection: ref[Connection]) -> void:
    if not connection.started:
        return
    match connection.child.close_stdin():
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


public function connection_kill(connection: ref[Connection], signal: int) -> void:
    if not connection.started or connection.child.pid <= 0:
        return
    match connection.child.kill(signal):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


## Wait up to `timeout_ms` for the child to exit; returns true when exited.
public function connection_wait_exit(connection: ref[Connection], timeout_ms: int) -> bool:
    if not connection.started or connection.child.pid <= 0:
        return true
    let deadline = monotonic_ms() + double<-timeout_ms
    while true:
        match connection.child.try_wait():
            Result.success as payload:
                match payload.value:
                    Option.some:
                        return true
                    Option.none:
                        pass
            Result.failure as failure:
                var error = failure.error
                error.release()
                return false
        if monotonic_ms() >= deadline:
            return false
        sleep_ms(10)
    return false


public function connection_drain_stderr_to_eof(connection: ref[Connection], timeout_ms: int) -> void:
    let deadline = monotonic_ms() + double<-timeout_ms
    while not connection.stderr_closed:
        let left = deadline - monotonic_ms()
        if left <= 0.0:
            return
        var slice_ms = int<-left
        if slice_ms > 50:
            slice_ms = 50
        let _ = connection_poll_stderr(connection, slice_ms)


## Split captured stderr into stripped lines (Ruby String#lines + strip).
public function connection_stderr_lines(connection: ref[Connection]) -> vec.Vec[string.String]:
    var lines = vec.Vec[string.String].create()
    let raw = connection.stderr_raw.as_str()
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < raw.len:
        if raw.byte_at(index) == 10:
            var end = index
            if end > start and raw.byte_at(end - 1) == 13:
                end -= 1
            let line = raw.slice(start, end - start).trim_ascii_whitespace()
            lines.push(string.String.from_str(line))
            start = index + 1
        index += 1
    if start < raw.len:
        let line = raw.slice(start, raw.len - start).trim_ascii_whitespace()
        lines.push(string.String.from_str(line))
    return lines


public function connection_release(connection: ref[Connection]) -> void:
    connection.buffer.release()
    connection.failure.release()
    connection.stderr_raw.release()
    if connection.started:
        connection.child.release()
    connection.started = false


## True when `path` resolves to a regular file with at least one execute bit.
public function path_executable(path: str) -> bool:
    match fs.canonicalize(path):
        Result.success as canonical:
            var resolved = canonical.value
            var executable = false
            match fs.metadata(resolved.as_str()):
                Result.success as payload:
                    let metadata = payload.value
                    if metadata.is_file() and (metadata.mode & 73) != 0:
                        executable = true
                Result.failure as failure:
                    var error = failure.error
                    error.release()
            resolved.release()
            return executable
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


public function remove_directory(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass

public enum ResultKind: int
    text = 0
    number = 1
    boolean = 2
    text_list = 3
    null_ = 4

public struct ResultField:
    key: string.String
    kind: ResultKind
    text: string.String
    number: int
    flag: bool
    list: vec.Vec[string.String]

public struct ResultMap:
    fields: vec.Vec[ResultField]


public function result_map_create() -> ResultMap:
    return ResultMap(fields = vec.Vec[ResultField].create())


function result_field_empty(key: str) -> ResultField:
    return ResultField(
        key = string.String.from_str(key),
        kind = ResultKind.text,
        text = string.String.create(),
        number = 0,
        flag = false,
        list = vec.Vec[string.String].create(),
    )


function result_field_clear(field: ref[ResultField]) -> void:
    field.text.release()
    var list = field.list
    list.release()
    field.list = vec.Vec[string.String].create()


function result_map_find(map: ref[ResultMap], key: str) -> ptr[ResultField]?:
    var index: ptr_uint = 0
    while index < map.fields.len():
        let entry = map.fields.get(index) else:
            return null
        unsafe:
            if read(entry).key.as_str().equal(key):
                return entry
        index += 1
    return null


public function result_map_has(map: ref[ResultMap], key: str) -> bool:
    return result_map_find(map, key) != null


function result_map_slot(map: ref[ResultMap], key: str) -> ptr[ResultField]:
    let existing = result_map_find(map, key)
    if existing != null:
        let field = existing
        unsafe:
            result_field_clear(ref_of(read(field)))
        return field
    map.fields.push(result_field_empty(key))
    let last = map.fields.last() else:
        fatal(c"dap_smoke_wire result map missing field")
    return last


public function result_map_set_text(map: ref[ResultMap], key: str, value: str) -> void:
    let field = result_map_slot(map, key)
    unsafe:
        read(field).kind = ResultKind.text
        read(field).text.append(value)


public function result_map_set_int(map: ref[ResultMap], key: str, value: int) -> void:
    let field = result_map_slot(map, key)
    unsafe:
        read(field).kind = ResultKind.number
        read(field).number = value


public function result_map_set_bool(map: ref[ResultMap], key: str, value: bool) -> void:
    let field = result_map_slot(map, key)
    unsafe:
        read(field).kind = ResultKind.boolean
        read(field).flag = value


public function result_map_set_null(map: ref[ResultMap], key: str) -> void:
    let field = result_map_slot(map, key)
    unsafe:
        read(field).kind = ResultKind.null_


public function result_map_set_text_list(
    map: ref[ResultMap],
    key: str,
    values: ref[vec.Vec[string.String]],
) -> void:
    let field = result_map_slot(map, key)
    unsafe:
        read(field).kind = ResultKind.text_list
        var index: ptr_uint = 0
        while index < values.len():
            let item = values.get(index) else:
                break
            read(field).list.push(string.String.from_str(read(item).as_str()))
            index += 1


public function result_map_field(map: ref[ResultMap], key: str) -> ptr[ResultField]?:
    return result_map_find(map, key)


public function result_map_text(map: ref[ResultMap], key: str) -> Option[str]:
    let field = result_map_find(map, key) else:
        return Option[str].none
    unsafe:
        if read(field).kind != ResultKind.text:
            return Option[str].none
        return Option[str].some(value = read(field).text.as_str())


public function result_map_bool(map: ref[ResultMap], key: str) -> Option[bool]:
    let field = result_map_find(map, key) else:
        return Option[bool].none
    unsafe:
        if read(field).kind != ResultKind.boolean:
            return Option[bool].none
        return Option[bool].some(value = read(field).flag)


public function result_map_output_line(field: ResultField) -> string.String:
    if field.kind == ResultKind.text:
        return string.String.from_str(field.text.as_str())
    if field.kind == ResultKind.number:
        var buffer = string.String.create()
        fmt.append_int(ref_of(buffer), field.number)
        return buffer
    if field.kind == ResultKind.boolean:
        if field.flag:
            return string.String.from_str("true")
        return string.String.from_str("false")
    if field.kind == ResultKind.null_:
        return string.String.create()
    var buffer = string.String.create()
    buffer.append("[")
    var index: ptr_uint = 0
    while index < field.list.len():
        let item = field.list.get(index) else:
            break
        if index > 0:
            buffer.append(", ")
        buffer.append("\"")
        append_escaped(ref_of(buffer), unsafe: read(item).as_str())
        buffer.append("\"")
        index += 1
    buffer.append("]")
    return buffer


function append_pretty_value(output: ref[string.String], field: ResultField, indent: ptr_uint) -> void:
    if field.kind == ResultKind.text:
        output.append("\"")
        append_json_escaped(output, field.text.as_str())
        output.append("\"")
        return
    if field.kind == ResultKind.number:
        fmt.append_int(output, field.number)
        return
    if field.kind == ResultKind.boolean:
        if field.flag:
            output.append("true")
        else:
            output.append("false")
        return
    if field.kind == ResultKind.null_:
        output.append("null")
        return
    if field.list.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < field.list.len():
        let item = field.list.get(index) else:
            break
        var space_index: ptr_uint = 0
        while space_index < indent + 2:
            output.append(" ")
            space_index += 1
        output.append("\"")
        append_json_escaped(output, unsafe: read(item).as_str())
        output.append("\"")
        if index + 1 < field.list.len():
            output.append(",")
        output.append("\n")
        index += 1
    var close_space: ptr_uint = 0
    while close_space < indent:
        output.append(" ")
        close_space += 1
    output.append("]")


## Write the result map as pretty JSON matching Ruby's JSON.pretty_generate
## shape for flat string/number/bool/string-array objects.
public function result_map_write_json(map: ref[ResultMap], path: str) -> bool:
    var content = string.String.create()
    defer: content.release()
    if map.fields.len() == 0:
        content.append("{}")
    else:
        content.append("{\n")
        var index: ptr_uint = 0
        while index < map.fields.len():
            let entry = map.fields.get(index) else:
                break
            content.append("  \"")
            append_json_escaped(ref_of(content), unsafe: read(entry).key.as_str())
            content.append("\": ")
            unsafe:
                append_pretty_value(ref_of(content), read(entry), 2)
            if index + 1 < map.fields.len():
                content.append(",")
            content.append("\n")
            index += 1
        content.append("}")
    match fs.write_text(path, content.as_str()):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
    return false


public function result_map_release(map: ref[ResultMap]) -> void:
    var index: ptr_uint = 0
    while index < map.fields.len():
        let entry = map.fields.get(index) else:
            break
        unsafe:
            read(entry).key.release()
            result_field_clear(ref_of(read(entry)))
        index += 1
    map.fields.release()
