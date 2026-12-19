import std.process as process_mod
import std.json as json
import std.string as string
import std.str as text
import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.time as time_mod
import lsp_snapshot_json as jh
import lsp_snapshot_signal as signal_mod

## Content-Length framed JSON-RPC client over std.process pipes, with the
## same timeout/closed/malformed semantics as the Ruby lsp_snapshot client.
## Reads buffer raw bytes without assuming UTF-8 boundaries until a complete
## JSON body is framed.

public enum ReadKind: int
    message = 0
    closed = 1
    timeout = 2
    malformed = 3

public struct ReadOutcome:
    kind: ReadKind
    message: json.Value


enum FillKind: int
    data = 0
    closed = 1
    timeout = 2
    failed = 3

public struct Client:
    child: process_mod.ChildProcess
    buffer: string.String
    start: ptr_uint
    next_id: int
    timeout_ms: int
    failed: bool
    failure: string.String
    stderr_buffer: string.String
    root: str
    envelope_only: bool


public function monotonic_ns() -> ulong:
    var spec = zero[time_mod.TimeSpec]
    let _ = time_mod.monotonic(ref_of(spec))
    return ulong<-spec.tv_sec * 1000000000ul + ulong<-spec.tv_nsec


public function client_create(child: process_mod.ChildProcess, timeout_s: int, root: str) -> Client:
    let _ = signal_mod.sigignore(13)
    var timeout_ms = timeout_s * 1000
    if timeout_ms < 0:
        timeout_ms = 0
    return Client(
        child = child,
        buffer = string.String.create(),
        start = 0,
        next_id = 1,
        timeout_ms = timeout_ms,
        failed = false,
        failure = string.String.create(),
        stderr_buffer = string.String.create(),
        root = root,
        envelope_only = false,
    )


public function client_set_envelope_only(client: ref[Client], enabled: bool) -> void:
    client.envelope_only = enabled


function append_raw_string(destination: ref[string.String], data: string.String) -> void:
    if data.len == 0:
        return
    let pointer = data.data else:
        return
    unsafe:
        let view = str(data = ptr[char]<-pointer, len = data.len)
        destination.append(view)


function buffer_view(client: ref[Client]) -> str:
    if client.buffer.len == 0:
        return ""
    let pointer = client.buffer.data else:
        return ""
    unsafe:
        return str(data = ptr[char]<-pointer, len = client.buffer.len)


function raw_slice(view: str, start: ptr_uint, length: ptr_uint) -> str:
    unsafe:
        return str(data = view.data + start, len = length)


function client_fail(client: ref[Client], message: str) -> void:
    if client.failed:
        return
    client.failed = true
    client.failure.assign(message)


extending Client:
    editable function fail_format(prefix: str, detail: str) -> void:
        if this.failed:
            return
        this.failed = true
        this.failure.assign_format(f"#{prefix}#{detail}")


public function client_drain_stderr(client: ref[Client]) -> void:
    while true:
        match client.child.read_stderr(0):
            Result.failure as failure:
                var error = failure.error
                error.release()
                break
            Result.success as payload:
                var data = payload.value
                let has_data = data.data.len > 0
                let closed = data.closed
                if has_data:
                    append_raw_string(ref_of(client.stderr_buffer), data.data)
                data.release()
                if closed or not has_data:
                    break


function client_write_bytes(client: ref[Client], value: str) -> bool:
    match client.child.write_stdin(value):
        Result.failure as failure:
            var error = failure.error
            if error.code == 32:
                client_fail(client, "Errno::EPIPE: Broken pipe")
            else:
                client.fail_format("IOError: ", error.message.as_str())
            error.release()
            return false
        Result.success as payload:
            if ptr_uint<-payload.value != value.len:
                client_fail(client, "IOError: short write to server")
                return false
            return true


function client_write_value(client: ref[Client], value: json.Value) -> bool:
    let rendered = json.render(value)
    var body: string.String
    match rendered:
        Result.success as payload:
            body = payload.value
        Result.failure as failure:
            var error = failure.error
            client.fail_format("JSON::RendererError: ", error.message.as_str())
            error.release()
            return false
    var frame = string.String.with_capacity(body.len + 48)
    frame.append("Content-Length: ")
    fmt.append_ptr_uint(ref_of(frame), body.len)
    frame.append("\r\n\r\n")
    frame.append(unsafe_raw_view(body))
    let ok = client_write_bytes(client, frame.as_str())
    frame.release()
    body.release()
    return ok


function unsafe_raw_view(value: string.String) -> str:
    if value.len == 0:
        return ""
    let pointer = value.data else:
        return ""
    unsafe:
        return str(data = ptr[char]<-pointer, len = value.len)


public function client_notify(client: ref[Client], method: str, params: json.Value) -> void:
    var message = jh.new_object()
    let object = jh.object_ptr(message)
    jh.set_string(object, "jsonrpc", "2.0")
    jh.set_string(object, "method", method)
    jh.set_value(object, "params", params)
    let _ = client_write_value(client, message)
    json.release_value(message)


public function client_write_raw(client: ref[Client], value: str) -> void:
    let _ = client_write_bytes(client, value)


function flag_object(name: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    jh.set_bool(object, name, true)
    return value


function value_truthy(value: json.Value) -> bool:
    if value.kind == json.ValueKind.null_:
        return false
    if value.kind == json.ValueKind.boolean:
        return value.boolean_value
    return true


function pointer_truthy(pointer: ptr[json.Value]?) -> bool:
    let existing = pointer else:
        return false
    return value_truthy(unsafe: read(existing))


function configuration_item_count(params_pointer: ptr[json.Value]?) -> ptr_uint:
    let params = params_pointer else:
        return 0
    let params_object = jh.value_as_object_ptr(unsafe: read(params))
    let object = params_object else:
        return 0
    let items = unsafe: read(object).get_array("items") else:
        return 0
    return unsafe: read(items).len()


function client_answer_server_request(client: ref[Client], message: json.Value) -> void:
    let object = jh.value_as_object_ptr(message) else:
        return
    let id_ptr = unsafe: read(object).get("id") else:
        return
    let id_value = unsafe: read(id_ptr)
    if not value_truthy(id_value):
        return
    var result = json.null_value()
    let method_value = unsafe: read(object).get_string("method")
    match method_value:
        Option.some as method_payload:
            if method_payload.value.equal("workspace/configuration"):
                let params_pointer = unsafe: read(object).get("params")
                let count = configuration_item_count(params_pointer)
                var reply_result = jh.new_array()
                let result_array = jh.array_ptr(reply_result)
                var index: ptr_uint = 0
                while index < count:
                    jh.push_null(result_array)
                    index += 1
                result = reply_result
        Option.none:
            pass
    var response = jh.new_object()
    let response_object = jh.object_ptr(response)
    jh.set_string(response_object, "jsonrpc", "2.0")
    jh.set_value(response_object, "id", jh.clone_value(id_value))
    jh.set_value(response_object, "result", result)
    let _ = client_write_value(client, response)
    json.release_value(response)


function client_read_until(client: ref[Client], id: int) -> json.Value:
    let timeout_ns = ulong<-client.timeout_ms * 1000000ul
    let deadline = monotonic_ns() + timeout_ns
    while true:
        let outcome = client_read_message(client, deadline)
        match outcome.kind:
            ReadKind.message:
                var message = outcome.message
                let object = jh.value_as_object_ptr(message) else:
                    client_fail(client, "TypeError: JSON-RPC message is not an object")
                    json.release_value(message)
                    return json.null_value()
                let method_pointer = unsafe: read(object).get("method")
                let has_method = pointer_truthy(method_pointer)
                if has_method:
                    let id_ptr = unsafe: read(object).get("id") else:
                        json.release_value(message)
                        continue
                    if value_truthy(unsafe: read(id_ptr)):
                        client_answer_server_request(client, message)
                    json.release_value(message)
                    continue
                let response_id_ptr = unsafe: read(object).get("id") else:
                    json.release_value(message)
                    continue
                let response_id_value = unsafe: read(response_id_ptr)
                var matched = false
                match response_id_value.as_number():
                    Option.some as number_payload:
                        matched = number_payload.value == double<-id
                    Option.none:
                        matched = false
                if matched:
                    return message
                json.release_value(message)
                continue
            ReadKind.timeout:
                return flag_object("timeout")
            ReadKind.closed:
                return flag_object("timeout")
            ReadKind.malformed:
                return json.null_value()
    return json.null_value()


public function client_request(client: ref[Client], method: str, params: json.Value) -> json.Value:
    let id = client.next_id
    client.next_id += 1
    var message = jh.new_object()
    let object = jh.object_ptr(message)
    jh.set_string(object, "jsonrpc", "2.0")
    jh.set_int(object, "id", id)
    jh.set_string(object, "method", method)
    jh.set_value(object, "params", params)
    let ok = client_write_value(client, message)
    json.release_value(message)
    if not ok:
        return json.null_value()
    return client_read_until(client, id)


public function client_read_after_raw_frame(client: ref[Client]) -> json.Value:
    let timeout_ns = ulong<-client.timeout_ms * 1000000ul
    let deadline = monotonic_ns() + timeout_ns
    let outcome = client_read_message(client, deadline)
    match outcome.kind:
        ReadKind.message:
            return outcome.message
        ReadKind.closed:
            return flag_object("closed")
        ReadKind.timeout:
            return flag_object("timeout")
        ReadKind.malformed:
            return json.null_value()
    return json.null_value()


function fill_buffer(client: ref[Client], deadline_ns: ulong) -> FillKind:
    let now = monotonic_ns()
    if now >= deadline_ns:
        return FillKind.timeout
    let remaining = deadline_ns - now
    var wait_ms = int<-(remaining / 1000000ul)
    if wait_ms < 1:
        wait_ms = 1
    match client.child.read_stdout(wait_ms):
        Result.failure as failure:
            var error = failure.error
            client.fail_format("IOError: ", error.message.as_str())
            error.release()
            return FillKind.failed
        Result.success as payload:
            var data = payload.value
            let has_data = data.data.len > 0
            let was_ready = data.ready
            let closed = data.closed
            if has_data:
                append_raw_string(ref_of(client.buffer), data.data)
            data.release()
            if has_data:
                return FillKind.data
            if closed:
                return FillKind.closed
            if was_ready:
                return FillKind.data
            return FillKind.timeout


struct HeaderInfo:
    found: bool
    length: int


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


function parse_headers(header_text: str) -> HeaderInfo:
    var info = HeaderInfo(found = false, length = 0)
    var line_start: ptr_uint = 0
    while line_start < header_text.len:
        var line_end = line_start
        while line_end < header_text.len and header_text.byte_at(line_end) != 10:
            line_end += 1
        var content_end = line_end
        if content_end > line_start and header_text.byte_at(content_end - 1) == 13:
            content_end -= 1
        let line = raw_slice(header_text, line_start, content_end - line_start)
        let colon = line.find_byte(58) else:
            line_start = line_end + 1
            continue
        let key = raw_slice(line, 0, colon).trim_ascii_whitespace()
        let rest = raw_slice(line, colon + 1, line.len - colon - 1).trim_ascii_whitespace()
        if key.equal("Content-Length"):
            info.found = true
            info.length = decimal_digits(rest)
        line_start = line_end + 1
    return info


function dump_frame_error(client: ref[Client], body: str, declared: ptr_uint, error_text: str) -> void:
    var tmp_path = path_ops.join(client.root, "tmp")
    defer: tmp_path.release()
    match fs.create_directories(tmp_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    var dump_path = path_ops.join(tmp_path.as_str(), "lsp-frame-error.bin")
    defer: dump_path.release()
    let bytes = text.as_byte_span(body)
    match fs.write_bytes(dump_path.as_str(), bytes):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    client.failure.assign_format(
        f"JSON::ParserError: #{error_text} (declared=#{declared}, read=#{body.len}, dumped to #{dump_path.as_str()})"
    )
    client.failed = true


function consume_buffer(client: ref[Client], amount: ptr_uint) -> void:
    client.start += amount
    if client.start >= client.buffer.len:
        client.buffer.clear()
        client.start = 0
        return
    if client.start >= 65536 or client.start * 2 >= client.buffer.len:
        let remaining = client.buffer.len - client.start
        let view = buffer_view(client)
        let tail = raw_slice(view, client.start, remaining)
        var replacement = string.String.with_capacity(remaining)
        replacement.append(tail)
        client.buffer.release()
        client.buffer = replacement
        client.start = 0


function skip_json_whitespace(value: str, index: ref[ptr_uint]) -> void:
    while read(index) < value.len:
        let byte_value = value.byte_at(read(index))
        if byte_value == 32 or byte_value == 9 or byte_value == 10 or byte_value == 13:
            read(index) = read(index) + 1
        else:
            break


function skip_json_string(value: str, index: ref[ptr_uint]) -> void:
    if read(index) >= value.len or value.byte_at(read(index)) != 34:
        return
    read(index) = read(index) + 1
    while read(index) < value.len:
        let byte_value = value.byte_at(read(index))
        read(index) = read(index) + 1
        if byte_value == 92:
            if read(index) < value.len:
                read(index) = read(index) + 1
        else if byte_value == 34:
            return


function skip_json_value(value: str, index: ref[ptr_uint]) -> void:
    skip_json_whitespace(value, index)
    if read(index) >= value.len:
        return
    let byte_value = value.byte_at(read(index))
    if byte_value == 34:
        skip_json_string(value, index)
        return
    if byte_value == 123 or byte_value == 91:
        let closing: ubyte = if byte_value == 123: 125 else: 93
        read(index) = read(index) + 1
        while read(index) < value.len:
            skip_json_whitespace(value, index)
            if read(index) >= value.len:
                return
            if value.byte_at(read(index)) == closing:
                read(index) = read(index) + 1
                return
            if value.byte_at(read(index)) == 44:
                read(index) = read(index) + 1
                continue
            if byte_value == 123:
                skip_json_string(value, index)
                skip_json_whitespace(value, index)
                if read(index) < value.len and value.byte_at(read(index)) == 58:
                    read(index) = read(index) + 1
                skip_json_value(value, index)
            else:
                skip_json_value(value, index)
        return
    if byte_value == 116 or byte_value == 102 or byte_value == 110:
        while read(index) < value.len:
            let current = value.byte_at(read(index))
            if current >= 97 and current <= 122:
                read(index) = read(index) + 1
            else:
                break
        return
    while read(index) < value.len:
        let current = value.byte_at(read(index))
        if current == 44 or current == 125 or current == 93 or current == 32 or current == 9 or
            current == 10 or current == 13:
            break
        read(index) = read(index) + 1


function parse_json_string_unescaped(value: str, index: ref[ptr_uint]) -> string.String:
    var result = string.String.create()
    if read(index) >= value.len or value.byte_at(read(index)) != 34:
        return result
    read(index) = read(index) + 1
    while read(index) < value.len:
        let byte_value = value.byte_at(read(index))
        read(index) = read(index) + 1
        if byte_value == 34:
            return result
        if byte_value != 92:
            result.push_byte(byte_value)
            continue
        if read(index) >= value.len:
            return result
        let escaped = value.byte_at(read(index))
        read(index) = read(index) + 1
        if escaped == 110:
            result.push_byte(10)
        else if escaped == 114:
            result.push_byte(13)
        else if escaped == 116:
            result.push_byte(9)
        else if escaped == 98:
            result.push_byte(8)
        else if escaped == 102:
            result.push_byte(12)
        else if escaped == 117:
            var codepoint: uint = 0
            var count: int = 0
            while count < 4 and read(index) < value.len:
                let digit = value.byte_at(read(index))
                var digit_value: int = 0
                if digit >= 48 and digit <= 57:
                    digit_value = int<-(digit - 48)
                else if digit >= 65 and digit <= 70:
                    digit_value = 10 + int<-(digit - 65)
                else if digit >= 97 and digit <= 102:
                    digit_value = 10 + int<-(digit - 97)
                else:
                    break
                codepoint = codepoint * 16u + uint<-digit_value
                read(index) = read(index) + 1
                count += 1
            if codepoint < 128u:
                result.push_byte(ubyte<-codepoint)
            else if codepoint < 2048u:
                result.push_byte(ubyte<-(192u + (codepoint >> 6)))
                result.push_byte(ubyte<-(128u + (codepoint & 63u)))
            else:
                result.push_byte(ubyte<-(224u + (codepoint >> 12)))
                result.push_byte(ubyte<-(128u + ((codepoint >> 6) & 63u)))
                result.push_byte(ubyte<-(128u + (codepoint & 63u)))
        else:
            result.push_byte(escaped)
    return result


function parse_json_number_unescaped(value: str, index: ref[ptr_uint]) -> json.Value:
    var sign: double = 1.0
    if read(index) < value.len and value.byte_at(read(index)) == 45:
        sign = -1.0
        read(index) = read(index) + 1
    var whole: double = 0.0
    while read(index) < value.len:
        let byte_value = value.byte_at(read(index))
        if byte_value < 48 or byte_value > 57:
            break
        whole = whole * 10.0 + double<-(byte_value - 48)
        read(index) = read(index) + 1
    var fraction: double = 0.0
    var scale: double = 1.0
    if read(index) < value.len and value.byte_at(read(index)) == 46:
        read(index) = read(index) + 1
        while read(index) < value.len:
            let byte_value = value.byte_at(read(index))
            if byte_value < 48 or byte_value > 57:
                break
            if scale > 1.0e-12:
                scale = scale * 0.1
                fraction += double<-(byte_value - 48) * scale
            read(index) = read(index) + 1
    var number_value = (whole + fraction) * sign
    if read(index) < value.len and (value.byte_at(read(index)) == 101 or value.byte_at(read(index)) == 69):
        read(index) = read(index) + 1
        var exponent_sign: int = 1
        if read(index) < value.len and (value.byte_at(read(index)) == 43 or value.byte_at(read(index)) == 45):
            if value.byte_at(read(index)) == 45:
                exponent_sign = -1
            read(index) = read(index) + 1
        var exponent: int = 0
        while read(index) < value.len:
            let byte_value = value.byte_at(read(index))
            if byte_value < 48 or byte_value > 57:
                break
            exponent = exponent * 10 + int<-(byte_value - 48)
            read(index) = read(index) + 1
        var power: double = 1.0
        var p: int = 0
        while p < exponent:
            power = power * 10.0
            p += 1
        if exponent_sign < 0:
            number_value = number_value / power
        else:
            number_value = number_value * power
    return json.number_value(number_value)


function parse_envelope(body: str) -> Option[json.Value]:
    var result = jh.new_object()
    let object = jh.object_ptr(result)
    var index: ptr_uint = 0
    skip_json_whitespace(body, ref_of(index))
    if index >= body.len or body.byte_at(index) != 123:
        json.release_value(result)
        return Option[json.Value].none
    index += 1
    var id_value = json.null_value()
    var has_id = false
    var method_value = string.String.create()
    var has_method = false
    var malformed = false
    while true:
        skip_json_whitespace(body, ref_of(index))
        if index >= body.len:
            malformed = true
            break
        let next_byte = body.byte_at(index)
        if next_byte == 125:
            break
        if next_byte == 44:
            index += 1
            continue
        if next_byte != 34:
            malformed = true
            break
        var key = parse_json_string_unescaped(body, ref_of(index))
        let key_view = key.as_str()
        skip_json_whitespace(body, ref_of(index))
        if index >= body.len or body.byte_at(index) != 58:
            key.release()
            malformed = true
            break
        index += 1
        skip_json_whitespace(body, ref_of(index))
        if key_view.equal("id"):
            if index < body.len and body.byte_at(index) == 34:
                var id_text = parse_json_string_unescaped(body, ref_of(index))
                json.release_value(id_value)
                id_value = json.string_value(id_text)
                has_id = true
            else if index < body.len and (
                body.byte_at(index) == 45 or (body.byte_at(index) >= 48 and body.byte_at(index) <= 57)
            ):
                json.release_value(id_value)
                id_value = parse_json_number_unescaped(body, ref_of(index))
                has_id = true
            else:
                skip_json_value(body, ref_of(index))
                json.release_value(id_value)
                id_value = json.null_value()
                has_id = true
        else if key_view.equal("method"):
            if index < body.len and body.byte_at(index) == 34:
                let parsed_method = parse_json_string_unescaped(body, ref_of(index))
                method_value.release()
                method_value = parsed_method
                has_method = true
            else:
                skip_json_value(body, ref_of(index))
        else:
            skip_json_value(body, ref_of(index))
        key.release()
    if malformed:
        json.release_value(id_value)
        method_value.release()
        json.release_value(result)
        return Option[json.Value].none
    if has_id:
        jh.set_value(object, "id", id_value)
    else:
        json.release_value(id_value)
    if has_method:
        jh.set_value(object, "method", json.string_value(method_value))
    else:
        method_value.release()
    return Option[json.Value].some(value = result)


public function client_read_message(client: ref[Client], deadline_ns: ulong) -> ReadOutcome:
    while true:
        let view = buffer_view(client)
        if client.start < view.len:
            let tail = raw_slice(view, client.start, view.len - client.start)
            match tail.find_substring("\r\n\r\n"):
                Option.some as header_payload:
                    let header_end = client.start + header_payload.value
                    let header_text = raw_slice(view, client.start, header_end - client.start)
                    let header = parse_headers(header_text)
                    if not header.found or header.length <= 0:
                        return ReadOutcome(kind = ReadKind.closed, message = json.null_value())
                    let body_start = header_end + 4
                    let body_length = ptr_uint<-header.length
                    if body_start + body_length <= view.len:
                        let body = raw_slice(view, body_start, body_length)
                        if client.envelope_only:
                            match parse_envelope(body):
                                Option.some as envelope:
                                    consume_buffer(client, body_start + body_length - client.start)
                                    return ReadOutcome(kind = ReadKind.message, message = envelope.value)
                                Option.none:
                                    pass
                        match json.parse(body):
                            Result.failure as failure:
                                var error = failure.error
                                var error_message = string.String.from_str(error.message.as_str())
                                error.release()
                                dump_frame_error(client, body, body_length, error_message.as_str())
                                error_message.release()
                                return ReadOutcome(kind = ReadKind.malformed, message = json.null_value())
                            Result.success as payload:
                                consume_buffer(client, body_start + body_length - client.start)
                                return ReadOutcome(kind = ReadKind.message, message = payload.value)
                Option.none:
                    pass
        match fill_buffer(client, deadline_ns):
            FillKind.data:
                continue
            FillKind.closed:
                return ReadOutcome(kind = ReadKind.closed, message = json.null_value())
            FillKind.timeout:
                return ReadOutcome(kind = ReadKind.timeout, message = json.null_value())
            FillKind.failed:
                return ReadOutcome(kind = ReadKind.malformed, message = json.null_value())
    return ReadOutcome(kind = ReadKind.timeout, message = json.null_value())


public function client_shutdown(client: ref[Client]) -> void:
    match client.child.close_stdin():
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    if client.child.pid > 0:
        match client.child.kill(15):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
        var exited = false
        var spins: int = 0
        while spins < 100 and not exited:
            match client.child.try_wait():
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    break
                Result.success as payload:
                    match payload.value:
                        Option.some:
                            exited = true
                        Option.none:
                            pass
            if not exited:
                let _ = time_mod.sleep_milliseconds(50)
            spins += 1
        if not exited and client.child.pid > 0:
            match client.child.kill(9):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                Result.success:
                    pass
            var kill_spins: int = 0
            while kill_spins < 50 and not exited:
                match client.child.try_wait():
                    Result.failure as failure:
                        var error = failure.error
                        error.release()
                        break
                    Result.success as payload:
                        match payload.value:
                            Option.some:
                                exited = true
                            Option.none:
                                pass
                if not exited:
                    let _ = time_mod.sleep_milliseconds(10)
                kill_spins += 1
    client.child.release()


public function client_release(client: ref[Client]) -> void:
    client.buffer.release()
    client.failure.release()
    client.stderr_buffer.release()


public function client_failure_message(client: ref[Client]) -> str:
    return client.failure.as_str()
