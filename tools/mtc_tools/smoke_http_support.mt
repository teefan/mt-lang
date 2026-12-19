## Shared HTTP client and child-server lifecycle helpers for the docs and wasm
## smoke commands: banner discovery over a captured stdout pipe, SIGINT/SIGTERM
## shutdown with an exit-status wait, std.http request wrappers, a raw HEAD
## reader (std.http always consumes a response body keyed off Content-Length,
## which breaks HEAD), and the response/stdout normalization helpers.

import std.async as aio
import std.bytes as bytes
import std.env as env_mod
import std.fs as fs
import std.http as http
import std.net as net
import std.process as process_mod
import std.str as text
import std.string as string
import std.time as time
import std.vec as vec
import common as common_mod

public const SIGNAL_INT: int = 2
public const SIGNAL_TERM: int = 15
public const SIGNAL_KILL: int = 9

public enum BannerKind: int
    docs = 1
    wasm = 2

public struct ServerSession:
    child: process_mod.ChildProcess
    stdout: string.String
    stderr: string.String
    stdout_closed: bool
    stderr_closed: bool
    exited: bool
    status: process_mod.ExitStatus

public struct RawHeadResponse:
    status_code: int
    content_length: string.String
    has_content_length: bool
    body_len: ptr_uint


extending RawHeadResponse:
    public editable function release() -> void:
        this.content_length.release()


public function monotonic_ms() -> double:
    var snapshot = zero[time.TimeSpec]
    let status_code = time.monotonic(ref_of(snapshot))
    if status_code != 0:
        return 0.0
    return snapshot.tv_sec * 1000.0 + snapshot.tv_nsec / 1000000.0


function ascii_digit(value: ubyte) -> bool:
    return value >= 48 and value <= 57


function ascii_space(value: ubyte) -> bool:
    return value == 32 or value == 9 or value == 10 or value == 11 or value == 12 or value == 13


function ascii_fold(value: ubyte) -> ubyte:
    if value >= 65 and value <= 90:
        return value + 32
    return value


function ascii_case_equal(left: str, right: str) -> bool:
    if left.len != right.len:
        return false
    var index: ptr_uint = 0
    while index < left.len:
        if ascii_fold(left.byte_at(index)) != ascii_fold(right.byte_at(index)):
            return false
        index += 1
    return true


## Ruby-style inspect for short diagnostic values (quotes and escapes).
public function inspect_text(value: str) -> string.String:
    var result = string.String.with_capacity(value.len + 2)
    result.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34:
            result.append("\\\"")
        else if byte_value == 92:
            result.append("\\\\")
        else if byte_value == 10:
            result.append("\\n")
        else if byte_value == 13:
            result.append("\\r")
        else if byte_value == 9:
            result.append("\\t")
        else if byte_value == 12:
            result.append("\\f")
        else if byte_value == 11:
            result.append("\\v")
        else if byte_value == 7:
            result.append("\\a")
        else if byte_value == 8:
            result.append("\\b")
        else if byte_value == 27:
            result.append("\\e")
        else if byte_value < 32 or byte_value == 127:
            let digits = "0123456789abcdef"
            result.append("\\x")
            result.push_byte(digits.byte_at(ptr_uint<-(byte_value >> 4)))
            result.push_byte(digits.byte_at(ptr_uint<-(byte_value & 15)))
        else:
            result.push_byte(byte_value)
        index += 1
    result.push_byte(34)
    return result


public function is_executable_file(path: str) -> bool:
    if not fs.is_file(path):
        return false
    match fs.metadata(path):
        Result.success as payload:
            return (payload.value.mode & 73) != 0
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


public function exit_status_text(status: process_mod.ExitStatus) -> string.String:
    if status.term_signal != 0:
        return string.String.from_str("nil")
    return common_mod.int_string(int<-status.exit_code)


public function resolve_self_path(root: str, explicit: Option[str]) -> string.String:
    var selected: str = "build/stage2/mtc"
    match explicit:
        Option.some as value:
            selected = value.value
        Option.none:
            match env_mod.get("SELF"):
                Option.some as value:
                    selected = value.value
                Option.none:
                    pass
    return common_mod.resolve_path(root, selected)


## Start a server with stdin closed and BROWSER=true inherited into its
## environment, mirroring Open3.popen3(env, *command, chdir: cwd).
public function spawn_server(command: span[str], cwd: str) -> Result[ServerSession, string.String]:
    var browser_entry = process_mod.EnvironmentEntry(name = "BROWSER", value = "true")
    let entries = array[process_mod.EnvironmentEntry, 1](browser_entry)
    match process_mod.spawn_inheriting_env(command, Option[str].some(value = cwd), entries.as_span()):
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("server failed to start: ")
            message.append(error.message.as_str())
            error.release()
            return Result[ServerSession, string.String].failure(error = message)
        Result.success as payload:
            var child = payload.value
            match child.close_stdin():
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                Result.success:
                    pass
            var session = ServerSession(
                child = child,
                stdout = string.String.create(),
                stderr = string.String.create(),
                stdout_closed = false,
                stderr_closed = false,
                exited = false,
                status = process_mod.ExitStatus(exit_code = 0, term_signal = 0),
            )
            return Result[ServerSession, string.String].success(value = session)


function consume_read(
    result: Result[process_mod.ReadResult, process_mod.ProcessError],
    target: ref[string.String],
    closed: ref[bool],
) -> void:
    match result:
        Result.success as payload:
            var chunk = payload.value
            if chunk.ready:
                if chunk.data.len > 0:
                    match chunk.text():
                        Option.some as text_value:
                            target.append(text_value.value)
                        Option.none:
                            pass
                if chunk.closed:
                    unsafe: read(closed) = true
            chunk.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
            unsafe: read(closed) = true


public function read_step(session: ref[ServerSession], wait_ms: int) -> void:
    if not session.stdout_closed:
        let out_result = session.child.read_stdout(wait_ms)
        consume_read(out_result, ref_of(session.stdout), ref_of(session.stdout_closed))
    if not session.stderr_closed:
        let err_result = session.child.read_stderr(0)
        consume_read(err_result, ref_of(session.stderr), ref_of(session.stderr_closed))


public function poll_exit(session: ref[ServerSession]) -> void:
    if session.exited or session.child.pid <= 0:
        return
    match session.child.try_wait():
        Result.success as payload:
            match payload.value:
                Option.some as status_payload:
                    session.exited = true
                    session.status = status_payload.value
                Option.none:
                    pass
        Result.failure as failure:
            var error = failure.error
            error.release()


function drain_within(session: ref[ServerSession], max_ms: double) -> void:
    let deadline = monotonic_ms() + max_ms
    while not (session.stdout_closed and session.stderr_closed):
        read_step(session, 2)
        if session.stdout_closed and session.stderr_closed:
            break
        if monotonic_ms() >= deadline:
            break


## Length of a complete `http://127.0.0.1:<digits>/` prefix at the start of
## `value` (including the trailing slash), or none.
function local_url_prefix_len(value: str) -> Option[ptr_uint]:
    let scheme = "http://127.0.0.1:"
    if not value.starts_with(scheme):
        return Option[ptr_uint].none
    var cursor = scheme.len
    let digits_start = cursor
    while cursor < value.len and ascii_digit(value.byte_at(cursor)):
        cursor += 1
    if cursor == digits_start:
        return Option[ptr_uint].none
    if cursor >= value.len or value.byte_at(cursor) != 47:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = cursor + 1)


function find_docs_url(value: str) -> Option[string.String]:
    let marker = "Serving Milk Tea docs at "
    var search_from: ptr_uint = 0
    while search_from < value.len:
        let tail = value.slice(search_from, value.len - search_from)
        let relative = tail.find_substring(marker) else:
            return Option[string.String].none
        let absolute = search_from + relative
        let rest_start = absolute + marker.len
        let rest = value.slice(rest_start, value.len - rest_start)
        match local_url_prefix_len(rest):
            Option.some as prefix_len:
                return Option[string.String].some(
                    value = string.String.from_str(rest.slice(0, prefix_len.value))
                )
            Option.none:
                search_from = rest_start
    return Option[string.String].none


function find_wasm_url(value: str) -> Option[string.String]:
    let marker = "serving "
    let suffix = " (press Ctrl-C to stop)"
    var search_from: ptr_uint = 0
    while search_from < value.len:
        let tail = value.slice(search_from, value.len - search_from)
        let relative = tail.find_substring(marker) else:
            return Option[string.String].none
        let absolute = search_from + relative
        let rest_start = absolute + marker.len
        let rest = value.slice(rest_start, value.len - rest_start)
        let prefix_ok = local_url_prefix_len(rest)
        match prefix_ok:
            Option.some as prefix_len:
                match rest.find_substring(suffix):
                    Option.some as suffix_payload:
                        let suffix_index = suffix_payload.value
                        if suffix_index > prefix_len.value:
                            var valid = true
                            var index: ptr_uint = 0
                            while index < suffix_index:
                                if ascii_space(rest.byte_at(index)):
                                    valid = false
                                    break
                                index += 1
                            if valid:
                                return Option[string.String].some(
                                    value = string.String.from_str(rest.slice(0, suffix_index))
                                )
                    Option.none:
                        pass
            Option.none:
                pass
        search_from = rest_start
    return Option[string.String].none


function find_banner_url(value: str, kind: BannerKind) -> Option[string.String]:
    match kind:
        BannerKind.docs:
            return find_docs_url(value)
        BannerKind.wasm:
            return find_wasm_url(value)
    return Option[string.String].none


public function await_banner(
    session: ref[ServerSession],
    kind: BannerKind,
    timeout_ms: double,
) -> Result[string.String, string.String]:
    let deadline = monotonic_ms() + timeout_ms
    while true:
        read_step(session, 20)
        match find_banner_url(session.stdout.as_str(), kind):
            Option.some as url_payload:
                return Result[string.String, string.String].success(value = url_payload.value)
            Option.none:
                pass
        poll_exit(session)
        if session.exited:
            drain_within(session, 200.0)
            match find_banner_url(session.stdout.as_str(), kind):
                Option.some as url_payload:
                    return Result[string.String, string.String].success(value = url_payload.value)
                Option.none:
                    var message = string.String.create()
                    message.append("server exited before its banner:\n")
                    message.append(session.stderr.as_str())
                    return Result[string.String, string.String].failure(error = message)
        if monotonic_ms() >= deadline:
            return Result[string.String, string.String].failure(
                error = string.String.from_str("server did not print its banner before timeout")
            )


## Send `signal`, wait up to `timeout_ms` for the child to exit, draining its
## output, then drain through EOF for at most another second like the Ruby
## reader-thread joins.
public function signal_and_wait(
    session: ref[ServerSession],
    signal: int,
    timeout_ms: double,
) -> Result[bool, string.String]:
    if session.exited or session.child.pid <= 0:
        drain_within(session, 1000.0)
        return Result[bool, string.String].success(value = false)
    match session.child.kill(signal):
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("server signal failed: ")
            message.append(error.message.as_str())
            error.release()
            return Result[bool, string.String].failure(error = message)
        Result.success:
            pass
    let deadline = monotonic_ms() + timeout_ms
    while not session.exited:
        read_step(session, 20)
        poll_exit(session)
        if session.exited:
            break
        if monotonic_ms() >= deadline:
            return Result[bool, string.String].failure(
                error = string.String.from_str("server did not exit after signal")
            )
    drain_within(session, 1000.0)
    return Result[bool, string.String].success(value = true)


## Rescue-path cleanup: SIGKILL a still-live child, reap it briefly, then
## release the inherited descriptors and captured output.
public function cleanup_session(session: ref[ServerSession]) -> void:
    poll_exit(session)
    if not session.exited and session.child.pid > 0:
        match session.child.kill(SIGNAL_KILL):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass
        let deadline = monotonic_ms() + 1000.0
        while not session.exited and monotonic_ms() < deadline:
            poll_exit(session)
            if session.exited:
                break
            read_step(session, 2)
    session.child.release()
    session.stdout.release()
    session.stderr.release()


## Replace every `http://127.0.0.1:<digits>/` with `<URL>/`.
public function normalize_urls(value: str) -> string.String:
    var result = string.String.with_capacity(value.len)
    let marker = "http://127.0.0.1:"
    var cursor: ptr_uint = 0
    while cursor < value.len:
        if value.starts_with_at(cursor, marker):
            let digits_start = cursor + marker.len
            var digit_end = digits_start
            while digit_end < value.len and ascii_digit(value.byte_at(digit_end)):
                digit_end += 1
            if digit_end > digits_start and digit_end < value.len and value.byte_at(digit_end) == 47:
                result.append("<URL>/")
                cursor = digit_end + 1
                continue
        result.push_byte(value.byte_at(cursor))
        cursor += 1
    return result


## Ruby's content_type helper: drop all whitespace, ASCII-lowercase.
public function normalize_content_type(value: str) -> string.String:
    var result = string.String.with_capacity(value.len)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if not ascii_space(byte_value):
            if byte_value >= 65 and byte_value <= 90:
                result.push_byte(byte_value + 32)
            else:
                result.push_byte(byte_value)
        index += 1
    return result


public function inspect_header(response: ref[http.Response], header_name: str) -> string.String:
    match response.header(header_name):
        Option.some as header_value:
            return inspect_text(header_value.value)
        Option.none:
            return string.String.from_str("nil")


public function response_header_equals(
    response: ref[http.Response],
    header_name: str,
    expected: str,
) -> bool:
    match response.header(header_name):
        Option.some as header_value:
            return header_value.value.equal(expected)
        Option.none:
            return false


public function response_body_len(response: ref[http.Response]) -> ptr_uint:
    return response.body.len


public function body_contains(response: ref[http.Response], needle: str) -> bool:
    match response.body_as_str():
        Option.some as body_text:
            return body_text.value.contains_substring(needle)
        Option.none:
            return false


function body_bytes_equal(left: bytes.Bytes, right: bytes.Bytes) -> bool:
    if left.len != right.len:
        return false
    let left_span = left.as_span()
    let right_span = right.as_span()
    var index: ptr_uint = 0
    while index < left_span.len:
        if unsafe: read(left_span.data + index) != unsafe: read(right_span.data + index):
            return false
        index += 1
    return true


public function response_bodies_equal(left: ref[http.Response], right: ref[http.Response]) -> bool:
    return body_bytes_equal(left.body, right.body)


public function http_request(
    runtime: aio.Runtime,
    url: str,
    method: str,
) -> Result[http.Response, string.String]:
    let headers = zero[span[http.RequestHeader]]
    let body = Option[span[ubyte]].none
    let outcome = aio.wait_on(runtime, http.request(url, method, headers, body))
    match outcome:
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str(error.message.as_str())
            error.release()
            return Result[http.Response, string.String].failure(error = message)
        Result.success as payload:
            return Result[http.Response, string.String].success(value = payload.value)


public function request_checked(
    runtime: aio.Runtime,
    url: str,
    method: str,
    label: str,
) -> Result[http.Response, string.String]:
    let response = http_request(runtime, url, method) else as error:
        var owned_error = error
        var message = string.String.create()
        message.append(label)
        message.append(": ")
        message.append(method)
        message.append(" ")
        message.append(url)
        message.append(" failed: ")
        message.append(owned_error.as_str())
        owned_error.release()
        return Result[http.Response, string.String].failure(error = message)
    return Result[http.Response, string.String].success(value = response)


## Ruby's `URI(url).path`: the text from the first `/` after the authority.
public function url_path(url: str) -> str:
    if not url.starts_with("http://"):
        return url
    let remainder = url.slice(7, url.len - 7)
    match remainder.find_byte(47):
        Option.some as slash_index:
            return remainder.slice(slash_index.value, remainder.len - slash_index.value)
        Option.none:
            return "/"


## HEAD via a minimal HTTP/1.1 exchange on std.net: std.http's response reader
## insists on reading Content-Length bytes, which an RFC-compliant HEAD reply
## omits.  Returns status, headers needed for the smoke check, and body length.
public function raw_head(runtime: aio.Runtime, url: str) -> Result[RawHeadResponse, string.String]:
    if not url.starts_with("http://"):
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD requires an http:// URL")
        )
    let remainder = url.slice(7, url.len - 7)
    var slash_index = remainder.len
    match remainder.find_byte(47):
        Option.some as found:
            slash_index = found.value
        Option.none:
            pass
    let authority = remainder.slice(0, slash_index)
    var target = "/"
    if slash_index < remainder.len:
        target = remainder.slice(slash_index, remainder.len - slash_index)
    let colon_index = authority.find_byte(58) else:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD URL has no port")
        )
    let host = authority.slice(0, colon_index)
    if host.len == 0:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD URL host is empty")
        )
    let port_text = authority.slice(colon_index + 1, authority.len - colon_index - 1)
    var port: int = 0
    var port_index: ptr_uint = 0
    while port_index < port_text.len and ascii_digit(port_text.byte_at(port_index)):
        port = port * 10 + int<-(port_text.byte_at(port_index) - 48ub)
        port_index += 1
    if port_index == 0 or port_index != port_text.len or port <= 0 or port > 65535:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD URL port is invalid")
        )

    var request = string.String.with_capacity(url.len + 160)
    defer: request.release()
    request.append("HEAD ")
    request.append(target)
    request.append(" HTTP/1.1\r\nHost: ")
    request.append(authority)
    request.append("\r\nConnection: close\r\nUser-Agent: milk-tea/std.http\r\nContent-Length: 0\r\n\r\n")

    var address = net.ipv4(host, port) else as error:
        var owned_error = error
        var message = string.String.create()
        message.append("HEAD address failed: ")
        message.append(owned_error.message.as_str())
        owned_error.release()
        return Result[RawHeadResponse, string.String].failure(error = message)
    defer: address.release()

    var stream = aio.wait_on(runtime, net.connect_on(runtime, address)) else as error:
        var owned_error = error
        var message = string.String.create()
        message.append("HEAD connect failed: ")
        message.append(owned_error.message.as_str())
        owned_error.release()
        return Result[RawHeadResponse, string.String].failure(error = message)
    defer: stream.release()

    let written = aio.wait_on(runtime, stream.write_bytes(text.as_byte_span(request.as_str()))) else as error:
        var owned_error = error
        var message = string.String.create()
        message.append("HEAD write failed: ")
        message.append(owned_error.message.as_str())
        owned_error.release()
        return Result[RawHeadResponse, string.String].failure(error = message)
    if written != request.len:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD request write did not send the full request")
        )

    var received = vec.Vec[ubyte].create()
    defer: received.release()
    while true:
        let read_outcome = aio.wait_on(runtime, stream.read_once(4096))
        match read_outcome:
            Result.failure as failure:
                var error = failure.error
                var message = string.String.create()
                message.append("HEAD read failed: ")
                message.append(error.message.as_str())
                error.release()
                return Result[RawHeadResponse, string.String].failure(error = message)
            Result.success as payload:
                var chunk = payload.value
                if chunk.len == 0:
                    chunk.release()
                    break
                received.append_span(chunk.as_span())
                chunk.release()

    let raw = received.as_span()
    var header_end: ptr_uint = 0
    var header_found = false
    var scan: ptr_uint = 0
    while scan + 3 < raw.len:
        if (
            unsafe: read(raw.data + scan) == 13
            and unsafe: read(raw.data + scan + 1) == 10
            and unsafe: read(raw.data + scan + 2) == 13
            and unsafe: read(raw.data + scan + 3) == 10
        ):
            header_end = scan
            header_found = true
            break
        scan += 1
    if not header_found:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD response ended before headers were complete")
        )

    let header_bytes = span[ubyte](data = raw.data, len = header_end)
    let header_text = text.utf8_byte_span_as_str(header_bytes) else:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD response headers are not valid UTF-8")
        )

    var line_end = header_text.len
    match header_text.find_substring("\r\n"):
        Option.some as found:
            line_end = found.value
        Option.none:
            pass
    let status_line = header_text.slice(0, line_end)
    if not status_line.starts_with("HTTP/1."):
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD response has an unsupported HTTP version")
        )
    let first_space = status_line.find_byte(32) else:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD response is missing a status code")
        )
    if first_space + 4 > status_line.len:
        return Result[RawHeadResponse, string.String].failure(
            error = string.String.from_str("HEAD response is missing a status code")
        )
    let code_text = status_line.slice(first_space + 1, 3)
    var status_code: int = 0
    var code_index: ptr_uint = 0
    while code_index < 3:
        let code_byte = code_text.byte_at(code_index)
        if not ascii_digit(code_byte):
            return Result[RawHeadResponse, string.String].failure(
                error = string.String.from_str("HEAD response status code is invalid")
            )
        status_code = status_code * 10 + int<-(code_byte - 48ub)
        code_index += 1

    var content_length = string.String.create()
    defer: content_length.release()
    var has_content_length = false
    var cursor = if line_end < header_text.len: line_end + 2 else: header_text.len
    while cursor < header_text.len:
        var next_end = header_text.len
        let remaining = header_text.slice(cursor, header_text.len - cursor)
        match remaining.find_substring("\r\n"):
            Option.some as found:
                next_end = cursor + found.value
            Option.none:
                pass
        let line = header_text.slice(cursor, next_end - cursor)
        match line.find_byte(58):
            Option.some as separator:
                let name = line.slice(0, separator.value)
                let value_start = separator.value + 1
                let value = line.slice(value_start, line.len - value_start).trim_ascii_whitespace()
                if ascii_case_equal(name, "content-length"):
                    content_length.assign(value)
                    has_content_length = true
            Option.none:
                pass
        if next_end >= header_text.len:
            break
        cursor = next_end + 2

    let body_len = raw.len - header_end - 4
    return Result[RawHeadResponse, string.String].success(
        value = RawHeadResponse(
            status_code = status_code,
            content_length = string.String.from_str(content_length.as_str()),
            has_content_length = has_content_length,
            body_len = body_len,
        ),
    )


public function failure_text(label: str, detail: str) -> Option[string.String]:
    var message = string.String.create()
    message.append(label)
    message.append(": ")
    message.append(detail)
    return Option[string.String].some(value = message)


public function failure_int(label: str, detail: str, value: int) -> Option[string.String]:
    var message = string.String.create()
    message.append(label)
    message.append(": ")
    message.append(detail)
    message.append(" ")
    var number = common_mod.int_string(value)
    message.append(number.as_str())
    number.release()
    return Option[string.String].some(value = message)


public function failure_header(
    label: str,
    detail: str,
    response: ref[http.Response],
    header_name: str,
) -> Option[string.String]:
    var message = string.String.create()
    message.append(label)
    message.append(": ")
    message.append(detail)
    message.append(" ")
    var inspected = inspect_header(response, header_name)
    message.append(inspected.as_str())
    inspected.release()
    return Option[string.String].some(value = message)
