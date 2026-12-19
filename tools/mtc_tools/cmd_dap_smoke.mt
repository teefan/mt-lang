# Native DAP smoke: drive `mtc dap` through the process
# backend, the embedded fake lldb-dap adapter, and the real lldb-dap bridge.
#
#   mtc-tools dap_smoke [--json OUT] [--verbose] [--self-bin PATH]
#                       [--allow-skip]

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.json as json
import std.process as process_mod
import std.env as env
import common as common_mod
import dap_smoke_wire as wire
import dap_smoke_fake as fake_mod

const SMOKE_PROGRAM: str = <<-SMOKE_MT
    import std.stdio as io

    function add(a: int, b: int) -> int:
        let total = a + b
        return total

    function main() -> int:
        let value = add(2, 3)
        io.print_format("value=%d\n", value)
        return 0
    SMOKE_MT

const INIT_ARGS: str = "{\"adapterID\":\"milk-tea\",\"clientID\":\"dap_smoke\"}"


function usage() -> void:
    io.print_line("Usage: mtc-tools dap_smoke [options]")
    io.print_line("        --json PATH")
    io.print_line("        --verbose")
    io.print_line("        --self-bin PATH              Server binary (default build/stage2/mtc)")
    io.print_line("        --allow-skip                 Allow the real lldb-dap rows to be skipped")


function truncate_view(value: str, limit: ptr_uint) -> str:
    if value.len <= limit:
        return value
    return value.slice(0, limit)


function append_exception_text(report: ref[string.String], prefix: str, detail: str, limit: ptr_uint) -> void:
    report.append(prefix)
    report.append(truncate_view(detail, limit))


## Build one program with the server binary under test.  Returns false on a
## spawn failure or non-zero exit, matching Ruby `system(...)`.
function build_with_compiler(self_bin: str, source: str, output: str, cwd: str) -> bool:
    var args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "build")
    common_mod.push_arg(ref_of(args), source)
    common_mod.push_arg(ref_of(args), "-o")
    common_mod.push_arg(ref_of(args), output)
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        unsafe:
            views.push(read(item).as_str())
        index += 1
    var ok = false
    match process_mod.capture_in(views.as_span(), cwd):
        Result.success as payload:
            var result = payload.value
            ok = result.status.exit_code == 0 and result.status.term_signal == 0
            result.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
    views.release()
    common_mod.release_arg_strings(ref_of(args))
    return ok


function server_command(
    self_bin: str,
    backend: str,
    adapter_path: Option[str],
) -> vec.Vec[string.String]:
    var args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "dap")
    var backend_flag = string.String.create()
    backend_flag.append("--backend=")
    backend_flag.append(backend)
    common_mod.push_arg(ref_of(args), backend_flag.as_str())
    backend_flag.release()
    match adapter_path:
        Option.some as payload:
            var adapter_flag = string.String.create()
            adapter_flag.append("--adapter-path=")
            adapter_flag.append(payload.value)
            common_mod.push_arg(ref_of(args), adapter_flag.as_str())
            adapter_flag.release()
        Option.none:
            pass
    return args


function args_launch(program: str, backend: str, stop_on_entry: bool) -> string.String:
    var report = string.String.create()
    report.append("{\"program\":\"")
    wire.append_escaped(ref_of(report), program)
    report.append("\"")
    if backend.len > 0:
        report.append(",\"backend\":\"")
        wire.append_escaped(ref_of(report), backend)
        report.append("\"")
    report.append(",\"stopOnEntry\":")
    if stop_on_entry:
        report.append("true")
    else:
        report.append("false")
    report.append("}")
    return report


function args_set_breakpoints(path: str, line: int) -> string.String:
    var report = string.String.create()
    report.append("{\"source\":{\"path\":\"")
    wire.append_escaped(ref_of(report), path)
    report.append("\"},\"breakpoints\":[{\"line\":")
    wire.append_int_text(ref_of(report), line)
    report.append("}]}")
    return report


function args_thread(thread_id: int) -> string.String:
    var report = string.String.create()
    report.append("{\"threadId\":")
    wire.append_int_text(ref_of(report), thread_id)
    report.append("}")
    return report


function args_frame(frame_id: int) -> string.String:
    var report = string.String.create()
    report.append("{\"frameId\":")
    wire.append_int_text(ref_of(report), frame_id)
    report.append("}")
    return report


function args_variables(variables_reference: int) -> string.String:
    var report = string.String.create()
    report.append("{\"variablesReference\":")
    wire.append_int_text(ref_of(report), variables_reference)
    report.append("}")
    return report


function args_evaluate(expression: str, frame_id: int) -> string.String:
    var report = string.String.create()
    report.append("{\"expression\":\"")
    wire.append_escaped(ref_of(report), expression)
    report.append("\",\"frameId\":")
    wire.append_int_text(ref_of(report), frame_id)
    report.append("}")
    return report


function args_attach(program: str) -> string.String:
    var report = string.String.create()
    report.append("{\"program\":\"")
    wire.append_escaped(ref_of(report), program)
    report.append("\"}")
    return report


struct DapClient:
    conn: wire.Connection
    seq: ptr_uint
    events: vec.Vec[string.String]
    reverse_requests: int
    stderr_lines: vec.Vec[string.String]


function client_create(args: ref[vec.Vec[string.String]], cwd: str) -> DapClient:
    return DapClient(
        conn = wire.connection_spawn(args, Option[str].some(value = cwd)),
        seq = 0,
        events = vec.Vec[string.String].create(),
        reverse_requests = 0,
        stderr_lines = vec.Vec[string.String].create(),
    )


function client_destroy_events(lines: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < lines.len():
        let item = lines.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    lines.release()


function client_destroy(client: ref[DapClient]) -> void:
    client_destroy_events(ref_of(client.events))
    client_destroy_events(ref_of(client.stderr_lines))


function client_add_event(client: ref[DapClient], message: json.Value) -> void:
    let object = message.object_value else:
        return
    match wire.object_string(object, "event"):
        Option.some as name:
            client.events.push(string.String.from_str(name.value))
        Option.none:
            pass


function client_send(client: ref[DapClient], command: str, arguments_json: str) -> ptr_uint:
    client.seq += 1
    let seq = client.seq
    var message = string.String.create()
    defer: message.release()
    message.append("{\"seq\":")
    message.append_format(f"#{seq}")
    message.append(",\"type\":\"request\",\"command\":\"")
    wire.append_escaped(ref_of(message), command)
    message.append("\",\"arguments\":")
    message.append(arguments_json)
    message.append("}")
    let _ = wire.connection_write_frame(ref_of(client.conn), message.as_str())
    return seq


function client_answer_reverse(client: ref[DapClient], message: json.Value) -> void:
    let object = message.object_value else:
        return
    client.reverse_requests += 1
    var command_text = ""
    match wire.object_string(object, "command"):
        Option.some as command:
            command_text = command.value
        Option.none:
            pass
    var body = string.String.create()
    defer: body.release()
    var spawned = false
    var child_pid: int = 0
    if command_text.equal("runInTerminal"):
        var argument_strings = vec.Vec[string.String].create()
        var cwd_option: Option[str] = Option[str].none
        let arguments = wire.object_object(object, "arguments")
        if arguments != null:
            let args_array = wire.object_array(arguments, "args")
            if args_array != null:
                let count = wire.array_len(args_array)
                var index: ptr_uint = 0
                while index < count:
                    match wire.array_string(args_array, index):
                        Option.some as item:
                            argument_strings.push(string.String.from_str(item.value))
                        Option.none:
                            pass
                    index += 1
            match wire.object_string(arguments, "cwd"):
                Option.some as cwd:
                    if cwd.value.len > 0:
                        cwd_option = Option[str].some(value = cwd.value)
                Option.none:
                    pass
        if argument_strings.len() > 0:
            var views = vec.Vec[str].create()
            defer: views.release()
            var arg_index: ptr_uint = 0
            while arg_index < argument_strings.len():
                let item = argument_strings.get(arg_index) else:
                    break
                unsafe:
                    views.push(read(item).as_str())
                arg_index += 1
            match process_mod.spawn_detached_with_env(
                views.as_span(), cwd_option, span[process_mod.EnvironmentEntry]()
            ):
                Result.success as payload:
                    child_pid = payload.value
                    spawned = true
                Result.failure as failure:
                    var error = failure.error
                    error.release()
        common_mod.release_owned_texts(ref_of(argument_strings))
    if spawned:
        body.append("{\"processId\":")
        wire.append_int_text(ref_of(body), child_pid)
        body.append(",\"shellProcessId\":")
        wire.append_int_text(ref_of(body), child_pid)
        body.append("}")
    else:
        body.append("{\"processId\":0}")
    client.seq += 1
    var response = string.String.create()
    defer: response.release()
    response.append("{\"seq\":")
    response.append_format(f"#{client.seq}")
    response.append(",\"type\":\"response\",\"request_seq\":")
    var request_seq: int = 0
    match wire.object_int(object, "seq"):
        Option.some as seq_value:
            request_seq = seq_value.value
        Option.none:
            pass
    wire.append_int_text(ref_of(response), request_seq)
    response.append(",\"command\":\"")
    wire.append_escaped(ref_of(response), command_text)
    response.append("\",\"success\":true,\"body\":")
    response.append(body.as_str())
    response.append("}")
    let _ = wire.connection_write_frame(ref_of(client.conn), response.as_str())


struct DapResponse:
    kind: int
    message: json.Value


function response_empty(kind: int) -> DapResponse:
    return DapResponse(kind = kind, message = json.null_value())


function response_release(response: ref[DapResponse]) -> void:
    if response.kind == wire.RESPONSE_NORMAL:
        json.release_value(response.message)
    response.kind = wire.RESPONSE_CLOSED
    response.message = json.null_value()


function client_read_until_response(client: ref[DapClient], seq: ptr_uint, timeout_ms: int) -> DapResponse:
    let deadline = wire.monotonic_ms() + double<-timeout_ms
    while true:
        if client.conn.failed:
            return response_empty(wire.RESPONSE_CLOSED)
        let left = deadline - wire.monotonic_ms()
        if left <= 0.0:
            return response_empty(wire.RESPONSE_TIMEOUT)
        var slice_ms = int<-left
        if slice_ms < 1:
            slice_ms = 1
        var outcome = wire.connection_read_frame(ref_of(client.conn), slice_ms)
        if outcome.kind == wire.FRAME_TIMEOUT:
            outcome.error_text.release()
            return response_empty(wire.RESPONSE_TIMEOUT)
        if outcome.kind == wire.FRAME_CLOSED:
            outcome.error_text.release()
            return response_empty(wire.RESPONSE_CLOSED)
        if outcome.kind == wire.FRAME_FAILED:
            outcome.error_text.release()
            return response_empty(wire.RESPONSE_CLOSED)
        outcome.error_text.release()
        let message = outcome.message
        let object_option = message.object_value
        if object_option == null:
            json.release_value(message)
            continue
        let object = object_option
        var message_type = ""
        match wire.object_string(object, "type"):
            Option.some as type_value:
                message_type = type_value.value
            Option.none:
                pass
        if message_type.equal("event"):
            client_add_event(client, message)
            json.release_value(message)
        else if message_type.equal("request"):
            client_answer_reverse(client, message)
            let failed = client.conn.failed
            json.release_value(message)
            if failed:
                return response_empty(wire.RESPONSE_CLOSED)
        else if message_type.equal("response"):
            var matches = false
            match wire.object_int(object, "request_seq"):
                Option.some as request_seq:
                    if ptr_uint<-request_seq.value == seq:
                        matches = true
                Option.none:
                    pass
            if matches:
                return DapResponse(kind = wire.RESPONSE_NORMAL, message = message)
            json.release_value(message)
        else:
            json.release_value(message)
    return response_empty(wire.RESPONSE_TIMEOUT)


function client_request(
    client: ref[DapClient],
    command: str,
    arguments_json: str,
    timeout_ms: int,
) -> DapResponse:
    if client.conn.failed:
        return response_empty(wire.RESPONSE_CLOSED)
    let seq = client_send(client, command, arguments_json)
    if client.conn.failed:
        return response_empty(wire.RESPONSE_CLOSED)
    return client_read_until_response(client, seq, timeout_ms)


function client_request_discard(
    client: ref[DapClient],
    command: str,
    arguments_json: str,
    timeout_ms: int,
) -> bool:
    var response = client_request(client, command, arguments_json, timeout_ms)
    let failed = client.conn.failed
    response_release(ref_of(response))
    return not failed


function client_notify(client: ref[DapClient], command: str, arguments_json: str) -> void:
    let _ = client_send(client, command, arguments_json)


function client_drain(client: ref[DapClient], seconds: double) -> void:
    let deadline = wire.monotonic_ms() + seconds * 1000.0
    while true:
        if client.conn.failed:
            return
        let left = deadline - wire.monotonic_ms()
        if left <= 0.0:
            return
        var slice_ms = int<-left
        if slice_ms < 1:
            slice_ms = 1
        var outcome = wire.connection_read_frame(ref_of(client.conn), slice_ms)
        if outcome.kind == wire.FRAME_TIMEOUT or outcome.kind == wire.FRAME_CLOSED or outcome.kind == wire.FRAME_FAILED:
            outcome.error_text.release()
            return
        outcome.error_text.release()
        let message = outcome.message
        let object_option = message.object_value
        if object_option != null:
            let object = object_option
            var message_type = ""
            match wire.object_string(object, "type"):
                Option.some as type_value:
                    message_type = type_value.value
                Option.none:
                    pass
            if message_type.equal("event"):
                client_add_event(client, message)
            else if message_type.equal("request"):
                client_answer_reverse(client, message)
        json.release_value(message)


function client_wait_for_event(
    client: ref[DapClient],
    event_name: str,
    timeout_ms: int,
) -> Option[json.Value]:
    let deadline = wire.monotonic_ms() + double<-timeout_ms
    while true:
        if client.conn.failed:
            return Option[json.Value].none
        let left = deadline - wire.monotonic_ms()
        if left <= 0.0:
            return Option[json.Value].none
        var slice_ms = int<-left
        if slice_ms < 1:
            slice_ms = 1
        var outcome = wire.connection_read_frame(ref_of(client.conn), slice_ms)
        if outcome.kind != wire.FRAME_MESSAGE:
            outcome.error_text.release()
            return Option[json.Value].none
        outcome.error_text.release()
        let message = outcome.message
        let object_option = message.object_value
        if object_option == null:
            json.release_value(message)
            continue
        let object = object_option
        var message_type = ""
        match wire.object_string(object, "type"):
            Option.some as type_value:
                message_type = type_value.value
            Option.none:
                pass
        if message_type.equal("event"):
            var event_value = ""
            match wire.object_string(object, "event"):
                Option.some as name:
                    event_value = name.value
                Option.none:
                    pass
            client_add_event(client, message)
            if event_value.equal(event_name):
                return Option[json.Value].some(value = message)
            json.release_value(message)
        else if message_type.equal("request"):
            client_answer_reverse(client, message)
            json.release_value(message)
        else:
            json.release_value(message)
    return Option[json.Value].none


function client_wait_for_stopped_reason(
    client: ref[DapClient],
    reason: str,
    timeout_ms: int,
) -> Option[json.Value]:
    let deadline = wire.monotonic_ms() + double<-timeout_ms
    while true:
        if client.conn.failed:
            return Option[json.Value].none
        let left = deadline - wire.monotonic_ms()
        if left <= 0.0:
            return Option[json.Value].none
        var slice_ms = int<-left
        if slice_ms < 1:
            slice_ms = 1
        var outcome = wire.connection_read_frame(ref_of(client.conn), slice_ms)
        if outcome.kind != wire.FRAME_MESSAGE:
            outcome.error_text.release()
            return Option[json.Value].none
        outcome.error_text.release()
        let message = outcome.message
        let object_option = message.object_value
        if object_option == null:
            json.release_value(message)
            continue
        let object = object_option
        var message_type = ""
        match wire.object_string(object, "type"):
            Option.some as type_value:
                message_type = type_value.value
            Option.none:
                pass
        if message_type.equal("event"):
            var event_value = ""
            match wire.object_string(object, "event"):
                Option.some as name:
                    event_value = name.value
                Option.none:
                    pass
            client_add_event(client, message)
            if event_value.equal("stopped"):
                var stop_reason = ""
                let body = wire.object_object(object, "body")
                if body != null:
                    match wire.object_string(body, "reason"):
                        Option.some as reason_value:
                            stop_reason = reason_value.value
                        Option.none:
                            pass
                if stop_reason.equal(reason):
                    return Option[json.Value].some(value = message)
            json.release_value(message)
        else if message_type.equal("request"):
            client_answer_reverse(client, message)
            json.release_value(message)
        else:
            json.release_value(message)
    return Option[json.Value].none


function client_close(client: ref[DapClient]) -> void:
    wire.connection_close_stdin(ref_of(client.conn))
    wire.sleep_ms(200)
    wire.connection_kill(ref_of(client.conn), 9)
    let _ = wire.connection_wait_exit(ref_of(client.conn), 500)
    wire.connection_drain_stderr_to_eof(ref_of(client.conn), 2000)
    let lines = wire.connection_stderr_lines(ref_of(client.conn))
    client.stderr_lines = lines
    wire.connection_release(ref_of(client.conn))


function count_events(events: ref[vec.Vec[string.String]], name: str) -> int:
    var count: int = 0
    var index: ptr_uint = 0
    while index < events.len():
        let item = events.get(index) else:
            break
        unsafe:
            if read(item).as_str().equal(name):
                count += 1
        index += 1
    return count


function has_event(events: ref[vec.Vec[string.String]], name: str) -> bool:
    return count_events(events, name) > 0


function events_tally(events: ref[vec.Vec[string.String]]) -> string.String:
    var names = vec.Vec[str].create()
    defer: names.release()
    var counts = vec.Vec[int].create()
    defer: counts.release()
    var index: ptr_uint = 0
    while index < events.len():
        let item = events.get(index) else:
            break
        let name = unsafe: read(item).as_str()
        var found = false
        var position: ptr_uint = 0
        while position < names.len():
            let existing = names.get(position) else:
                break
            if unsafe: read(existing).equal(name):
                let count_ptr = counts.get(position) else:
                    break
                unsafe:
                    read(count_ptr) += 1
                found = true
                break
            position += 1
        if not found:
            names.push(name)
            counts.push(1)
        index += 1
    var result = string.String.create()
    var position: ptr_uint = 0
    while position < names.len():
        let existing = names.get(position) else:
            break
        let count_ptr = counts.get(position) else:
            break
        if position > 0:
            result.append(" ")
        result.append(unsafe: read(existing))
        result.append("x")
        wire.append_int_text(ref_of(result), unsafe: read(count_ptr))
        position += 1
    return result


function summarize(response: DapResponse) -> string.String:
    if response.kind == wire.RESPONSE_CLOSED:
        return string.String.from_str("closed")
    if response.kind == wire.RESPONSE_TIMEOUT:
        return string.String.from_str("timeout")
    let object = response.message.object_value else:
        return string.String.from_str("ok")
    var is_success = true
    match wire.object_boolean(object, "success"):
        Option.some as flag:
            if not flag.value:
                is_success = false
        Option.none:
            pass
    if not is_success:
        var message_text = ""
        match wire.object_string(object, "message"):
            Option.some as value:
                message_text = value.value
            Option.none:
                pass
        var result = string.String.create()
        result.append("error: ")
        result.append(truncate_view(message_text, 60))
        return result
    let body_value = wire.object_value(object, "body")
    if body_value == null:
        return string.String.from_str("ok ")
    var empty_body = false
    unsafe:
        let kind = read(body_value).kind
        if kind == json.ValueKind.null_:
            empty_body = true
        else if kind == json.ValueKind.boolean:
            if not read(body_value).boolean_value:
                empty_body = true
    if empty_body:
        return string.String.from_str("ok ")
    let body = wire.object_object(object, "body")
    if body == null:
        return string.String.from_str("ok")
    var interesting = false
    if (
        truthy_field(body, "allThreadsContinued")
        or truthy_field(body, "threads")
        or truthy_field(body, "stackFrames")
        or truthy_field(body, "scopes")
        or truthy_field(body, "variables")
        or truthy_field(body, "breakpoints")
    ):
        interesting = true
    if interesting:
        var result = string.String.create()
        result.append("ok ")
        var first_count = true
        append_count_field(ref_of(result), body, "threads", ref_of(first_count))
        append_count_field(ref_of(result), body, "stackFrames", ref_of(first_count))
        append_count_field(ref_of(result), body, "scopes", ref_of(first_count))
        append_count_field(ref_of(result), body, "variables", ref_of(first_count))
        append_count_field(ref_of(result), body, "breakpoints", ref_of(first_count))
        return result
    var result = string.String.create()
    result.append("ok ")
    let key_count = wire.object_key_count(body)
    let limit = if key_count < 4: key_count else: 4
    var index: ptr_uint = 0
    while index < limit:
        if index > 0:
            result.append(",")
        match wire.object_key_at(body, index):
            Option.some as key:
                result.append(key.value)
            Option.none:
                pass
        index += 1
    return result


function truthy_field(object: ptr[json.Object], key: str) -> bool:
    let value_ptr = wire.object_value(object, key)
    if value_ptr == null:
        return false
    unsafe:
        let kind = read(value_ptr).kind
        if kind == json.ValueKind.null_:
            return false
        if kind == json.ValueKind.boolean:
            return read(value_ptr).boolean_value
        return true
    return false


function append_count_field(
    output: ref[string.String],
    body: ptr[json.Object],
    key: str,
    first: ref[bool],
) -> void:
    let array = wire.object_array(body, key)
    if array == null:
        return
    if not read(first):
        output.append(" ")
    output.append(key)
    output.append("=")
    wire.append_int_text(output, int<-wire.array_len(array))
    read(first) = false


function capabilities_summary(response: DapResponse) -> string.String:
    if response.kind != wire.RESPONSE_NORMAL:
        return string.String.create()
    let object = response.message.object_value else:
        return string.String.create()
    let body = wire.object_object(object, "body")
    if body == null:
        return string.String.create()
    let count = wire.object_key_count(body)
    var keys = vec.Vec[str].create()
    defer: keys.release()
    var index: ptr_uint = 0
    while index < count:
        match wire.object_key_at(body, index):
            Option.some as key:
                keys.push(key.value)
            Option.none:
                pass
        index += 1
    keys.sort_by(proc(left: ptr[str], right: ptr[str]) -> int: unsafe: read(left).compare(read(right)))
    var result = string.String.create()
    var position: ptr_uint = 0
    while position < keys.len():
        let key = keys.get(position) else:
            break
        if position > 0:
            result.append(",")
        result.append(unsafe: read(key))
        position += 1
    return result


function response_success_present(response: DapResponse) -> bool:
    if response.kind != wire.RESPONSE_NORMAL:
        return false
    let object = response.message.object_value else:
        return false
    let value_ptr = wire.object_value(object, "success")
    if value_ptr == null:
        return false
    unsafe:
        let kind = read(value_ptr).kind
        if kind == json.ValueKind.boolean:
            return read(value_ptr).boolean_value
        if kind == json.ValueKind.null_:
            return false
        return true
    return false


function record_row(
    client: ref[DapClient],
    report: ref[wire.ResultMap],
    key: str,
    response: ref[DapResponse],
) -> bool:
    if client.conn.failed:
        response_release(response)
        return false
    var summary = summarize(unsafe: read(response))
    wire.result_map_set_text(report, key, summary.as_str())
    summary.release()
    response_release(response)
    return true


function request_row(
    client: ref[DapClient],
    report: ref[wire.ResultMap],
    key: str,
    command: str,
    arguments_json: str,
    timeout_ms: int,
) -> bool:
    var response = client_request(client, command, arguments_json, timeout_ms)
    return record_row(client, report, key, ref_of(response))


function set_stderr_rows(
    report: ref[wire.ResultMap],
    key: str,
    lines: ref[vec.Vec[string.String]],
    limit: ptr_uint,
    reject_empty: bool,
) -> void:
    var selected = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < lines.len() and index < limit:
        let item = lines.get(index) else:
            break
        let line = unsafe: read(item).as_str()
        if not (reject_empty and line.len == 0):
            selected.push(string.String.from_str(line))
        index += 1
    wire.result_map_set_text_list(report, key, ref_of(selected))
    client_destroy_events(ref_of(selected))


function run_session_body(
    client: ref[DapClient],
    program_binary: str,
    report: ref[wire.ResultMap],
) -> bool:
    var response = client_request(client, "initialize", INIT_ARGS, 20000)
    if client.conn.failed:
        response_release(ref_of(response))
        return false
    var init_summary = summarize(response)
    wire.result_map_set_text(report, "initialize", init_summary.as_str())
    init_summary.release()
    var capabilities = capabilities_summary(response)
    wire.result_map_set_text(report, "capabilities", capabilities.as_str())
    capabilities.release()
    response_release(ref_of(response))

    var launch_arguments = args_launch(program_binary, "", false)
    var launched = request_row(client, report, "launch(binary)", "launch", launch_arguments.as_str(), 20000)
    launch_arguments.release()
    if not launched:
        return false

    client_drain(client, 2.0)
    if client.conn.failed:
        return false
    wire.result_map_set_int(report, "output before configurationDone", count_events(ref_of(client.events), "output"))
    if not client_request_discard(client, "configurationDone", "{}", 20000):
        return false
    client_drain(client, 2.0)
    if client.conn.failed:
        return false
    wire.result_map_set_int(report, "output events", count_events(ref_of(client.events), "output"))
    wire.result_map_set_bool(report, "terminated", has_event(ref_of(client.events), "terminated"))
    var tally = events_tally(ref_of(client.events))
    wire.result_map_set_text(report, "events", tally.as_str())
    tally.release()

    if not request_row(client, report, "threads", "threads", "{}", 20000):
        return false
    var thread_arguments = args_thread(1)
    var ok = request_row(client, report, "stackTrace", "stackTrace", thread_arguments.as_str(), 20000)
    thread_arguments.release()
    if not ok:
        return false
    var frame_arguments = args_frame(1)
    ok = request_row(client, report, "scopes", "scopes", frame_arguments.as_str(), 20000)
    frame_arguments.release()
    if not ok:
        return false
    var variable_arguments = args_variables(1)
    ok = request_row(client, report, "variables", "variables", variable_arguments.as_str(), 20000)
    variable_arguments.release()
    if not ok:
        return false
    var thread_arguments_again = args_thread(1)
    ok = request_row(client, report, "next", "next", thread_arguments_again.as_str(), 20000)
    if ok:
        ok = request_row(client, report, "stepIn", "stepIn", thread_arguments_again.as_str(), 20000)
    if ok:
        ok = request_row(client, report, "stepOut", "stepOut", thread_arguments_again.as_str(), 20000)
    thread_arguments_again.release()
    if not ok:
        return false
    var evaluate_arguments = args_evaluate("value", 1)
    ok = request_row(client, report, "evaluate", "evaluate", evaluate_arguments.as_str(), 20000)
    evaluate_arguments.release()
    if not ok:
        return false
    if not request_row(
        client,
        report,
        "setVariable",
        "setVariable",
        "{\"variablesReference\":1,\"name\":\"a\",\"value\":\"7\"}",
        20000,
    ):
        return false
    var attach_arguments = args_attach(program_binary)
    ok = request_row(client, report, "attach", "attach", attach_arguments.as_str(), 20000)
    attach_arguments.release()
    if not ok:
        return false
    if not request_row(client, report, "restart", "restart", "{}", 20000):
        return false
    if not request_row(client, report, "dataBreakpointInfo", "dataBreakpointInfo", "{\"name\":\"a\"}", 20000):
        return false
    if not request_row(client, report, "cancel", "cancel", "{\"requestId\":1}", 20000):
        return false
    if not request_row(client, report, "loadedSources", "loadedSources", "{}", 20000):
        return false
    var breakpoint_arguments = args_set_breakpoints("src/main.mt", 9)
    ok = request_row(client, report, "setBreakpoints", "setBreakpoints", breakpoint_arguments.as_str(), 20000)
    breakpoint_arguments.release()
    if not ok:
        return false
    if not request_row(client, report, "disconnect", "disconnect", "{}", 20000):
        return false
    return true


function run_session(
    workdir: str,
    program_binary: str,
    self_bin: str,
    report: ref[wire.ResultMap],
) -> void:
    var command = server_command(self_bin, "process", Option[str].none)
    var client = client_create(ref_of(command), workdir)
    common_mod.release_arg_strings(ref_of(command))
    var ok = false
    if client.conn.started:
        ok = run_session_body(ref_of(client), program_binary, report)
    if not ok:
        wire.result_map_set_text(report, "exception", client.conn.failure.as_str())
    client_close(ref_of(client))
    set_stderr_rows(report, "stderr", ref_of(client.stderr_lines), 3, false)
    client_destroy(ref_of(client))


function run_launch_body(
    client: ref[DapClient],
    program: str,
    label: str,
    report: ref[wire.ResultMap],
) -> bool:
    var response = client_request(client, "initialize", INIT_ARGS, 20000)
    let failed_init = client.conn.failed
    response_release(ref_of(response))
    if failed_init:
        return false
    var launch_arguments = args_launch(program, "", false)
    response = client_request(client, "launch", launch_arguments.as_str(), 20000)
    launch_arguments.release()
    if client.conn.failed:
        response_release(ref_of(response))
        return false
    let success = response_success_present(response)
    var label_text = summarize(response)
    wire.result_map_set_text(report, label, label_text.as_str())
    label_text.release()
    response_release(ref_of(response))
    if not success:
        return true
    client_drain(client, 2.0)
    if client.conn.failed:
        return false
    let events_while_idle = count_events(ref_of(client.events), "output")
    if not client_request_discard(client, "configurationDone", "{}", 20000):
        return false
    client_drain(client, 2.5)
    if client.conn.failed:
        return false
    var idle_key = string.String.create()
    idle_key.append(label)
    idle_key.append(" output while idle")
    wire.result_map_set_int(report, idle_key.as_str(), events_while_idle)
    idle_key.release()
    var events_key = string.String.create()
    events_key.append(label)
    events_key.append(" output events")
    wire.result_map_set_int(report, events_key.as_str(), count_events(ref_of(client.events), "output"))
    events_key.release()
    var terminated_key = string.String.create()
    terminated_key.append(label)
    terminated_key.append(" terminated")
    wire.result_map_set_bool(report, terminated_key.as_str(), has_event(ref_of(client.events), "terminated"))
    terminated_key.release()
    return true


function run_launch_session(
    workdir: str,
    program: str,
    label: str,
    self_bin: str,
    report: ref[wire.ResultMap],
) -> void:
    var command = server_command(self_bin, "process", Option[str].none)
    var client = client_create(ref_of(command), workdir)
    common_mod.release_arg_strings(ref_of(command))
    var ok = false
    if client.conn.started:
        ok = run_launch_body(ref_of(client), program, label, report)
    if not ok:
        var exception_text = string.String.create()
        append_exception_text(ref_of(exception_text), "exception: ", client.conn.failure.as_str(), 50)
        wire.result_map_set_text(report, label, exception_text.as_str())
        exception_text.release()
    client_close(ref_of(client))
    client_destroy(ref_of(client))


function run_fake_backend_body(
    client: ref[DapClient],
    program_binary: str,
    report: ref[wire.ResultMap],
) -> bool:
    var response = client_request(client, "initialize", INIT_ARGS, 20000)
    if client.conn.failed:
        response_release(ref_of(response))
        return false
    var init_summary = summarize(response)
    wire.result_map_set_text(report, "lldb initialize", init_summary.as_str())
    init_summary.release()
    var capabilities = capabilities_summary(response)
    wire.result_map_set_text(report, "lldb capabilities", capabilities.as_str())
    capabilities.release()
    response_release(ref_of(response))

    var launch_arguments = args_launch(program_binary, "lldb-dap", false)
    var ok = request_row(client, report, "lldb launch", "launch", launch_arguments.as_str(), 20000)
    launch_arguments.release()
    if not ok:
        return false
    var breakpoint_arguments = args_set_breakpoints("src/main.mt", 4)
    ok = request_row(
        client, report, "lldb setBreakpoints", "setBreakpoints", breakpoint_arguments.as_str(), 20000
    )
    breakpoint_arguments.release()
    if not ok:
        return false
    if not request_row(client, report, "lldb configurationDone", "configurationDone", "{}", 20000):
        return false
    client_drain(client, 0.4)
    if client.conn.failed:
        return false
    wire.result_map_set_int(report, "lldb stopped events", count_events(ref_of(client.events), "stopped"))
    wire.result_map_set_int(report, "lldb capabilities events", count_events(ref_of(client.events), "capabilities"))
    if not request_row(client, report, "lldb threads", "threads", "{}", 20000):
        return false
    var thread_arguments = args_thread(99)
    ok = request_row(client, report, "lldb stackTrace", "stackTrace", thread_arguments.as_str(), 20000)
    thread_arguments.release()
    if not ok:
        return false
    var frame_arguments = args_frame(1)
    ok = request_row(client, report, "lldb scopes", "scopes", frame_arguments.as_str(), 20000)
    frame_arguments.release()
    if not ok:
        return false
    var variable_arguments = args_variables(11)
    ok = request_row(client, report, "lldb variables", "variables", variable_arguments.as_str(), 20000)
    variable_arguments.release()
    if not ok:
        return false
    var evaluate_arguments = args_evaluate("a", 1)
    ok = request_row(client, report, "lldb evaluate", "evaluate", evaluate_arguments.as_str(), 20000)
    evaluate_arguments.release()
    if not ok:
        return false
    var step_arguments = args_thread(99)
    ok = request_row(client, report, "lldb next", "next", step_arguments.as_str(), 20000)
    if ok:
        ok = request_row(client, report, "lldb stepIn", "stepIn", step_arguments.as_str(), 20000)
    if ok:
        ok = request_row(client, report, "lldb stepOut", "stepOut", step_arguments.as_str(), 20000)
    if ok:
        ok = request_row(client, report, "lldb pause", "pause", step_arguments.as_str(), 20000)
    if ok:
        ok = request_row(client, report, "lldb continue", "continue", step_arguments.as_str(), 20000)
    step_arguments.release()
    if not ok:
        return false
    client_drain(client, 0.3)
    if client.conn.failed:
        return false
    var tally = events_tally(ref_of(client.events))
    wire.result_map_set_text(report, "lldb events", tally.as_str())
    tally.release()
    wire.result_map_set_int(report, "lldb reverse requests", client.reverse_requests)
    if not request_row(client, report, "lldb disconnect", "disconnect", "{}", 20000):
        return false
    return true


function run_fake_backend_session(
    workdir: str,
    program_binary: str,
    adapter_path: str,
    self_bin: str,
    report: ref[wire.ResultMap],
) -> void:
    var command = server_command(self_bin, "lldb-dap", Option[str].some(value = adapter_path))
    var client = client_create(ref_of(command), workdir)
    common_mod.release_arg_strings(ref_of(command))
    var ok = false
    if client.conn.started:
        ok = run_fake_backend_body(ref_of(client), program_binary, report)
    if not ok:
        var exception_text = string.String.create()
        append_exception_text(ref_of(exception_text), "exception: ", client.conn.failure.as_str(), 80)
        wire.result_map_set_text(report, "lldb exception", exception_text.as_str())
        exception_text.release()
    client_close(ref_of(client))
    set_stderr_rows(report, "lldb stderr", ref_of(client.stderr_lines), 3, false)
    client_destroy(ref_of(client))


function extract_stop_thread_id(stop: Option[json.Value]) -> int:
    match stop:
        Option.some as payload:
            let object = payload.value.object_value else:
                return 1
            let body = wire.object_object(object, "body")
            if body == null:
                return 1
            match wire.object_int(body, "threadId"):
                Option.some as thread_id:
                    return thread_id.value
                Option.none:
                    return 1
        Option.none:
            return 1
    return 1


function release_optional_value(value: ref[Option[json.Value]]) -> void:
    match read(value):
        Option.some as payload:
            json.release_value(payload.value)
        Option.none:
            pass
    read(value) = Option[json.Value].none


function frame_name_from_stack(response: ref[DapResponse]) -> Option[str]:
    if response.kind != wire.RESPONSE_NORMAL:
        return Option[str].none
    let object = response.message.object_value else:
        return Option[str].none
    let body = wire.object_object(object, "body")
    if body == null:
        return Option[str].none
    let frames = wire.object_array(body, "stackFrames")
    if frames == null or wire.array_len(frames) == 0:
        return Option[str].none
    let frame = wire.array_object(frames, 0)
    if frame == null:
        return Option[str].none
    return wire.object_string(frame, "name")


function frame_source_name_from_stack(response: ref[DapResponse]) -> string.String:
    if response.kind != wire.RESPONSE_NORMAL:
        return string.String.create()
    let object = response.message.object_value else:
        return string.String.create()
    let body = wire.object_object(object, "body")
    if body == null:
        return string.String.create()
    let frames = wire.object_array(body, "stackFrames")
    if frames == null or wire.array_len(frames) == 0:
        return string.String.create()
    let frame = wire.array_object(frames, 0)
    if frame == null:
        return string.String.create()
    let source = wire.object_object(frame, "source")
    if source == null:
        return string.String.create()
    match wire.object_string(source, "path"):
        Option.some as path_value:
            return string.String.from_str(path_ops.basename(path_value.value))
        Option.none:
            return string.String.create()
    return string.String.create()


function frame_id_from_stack(response: ref[DapResponse]) -> int:
    if response.kind != wire.RESPONSE_NORMAL:
        return 1
    let object = response.message.object_value else:
        return 1
    let body = wire.object_object(object, "body")
    if body == null:
        return 1
    let frames = wire.object_array(body, "stackFrames")
    if frames == null or wire.array_len(frames) == 0:
        return 1
    let frame = wire.array_object(frames, 0)
    if frame == null:
        return 1
    match wire.object_int(frame, "id"):
        Option.some as frame_id:
            return frame_id.value
        Option.none:
            return 1
    return 1


function scopes_locals_reference(response: ref[DapResponse]) -> Option[int]:
    if response.kind != wire.RESPONSE_NORMAL:
        return Option[int].none
    let object = response.message.object_value else:
        return Option[int].none
    let body = wire.object_object(object, "body")
    if body == null:
        return Option[int].none
    let scopes = wire.object_array(body, "scopes")
    if scopes == null or wire.array_len(scopes) == 0:
        return Option[int].none
    let scope = wire.array_object(scopes, 0)
    if scope == null:
        return Option[int].none
    return wire.object_int(scope, "variablesReference")


function collect_variable_names(response: ref[DapResponse]) -> vec.Vec[string.String]:
    var names = vec.Vec[string.String].create()
    if response.kind != wire.RESPONSE_NORMAL:
        return names
    let object = response.message.object_value else:
        return names
    let body = wire.object_object(object, "body")
    if body == null:
        return names
    let variables = wire.object_array(body, "variables")
    if variables == null:
        return names
    let count = wire.array_len(variables)
    var index: ptr_uint = 0
    while index < count:
        let variable = wire.array_object(variables, index)
        if variable != null:
            match wire.object_string(variable, "name"):
                Option.some as name:
                    names.push(string.String.from_str(name.value))
                Option.none:
                    pass
        index += 1
    return names


function arguments_with_optional_int(key: str, value: Option[int]) -> string.String:
    var report = string.String.create()
    report.append("{\"")
    wire.append_escaped(ref_of(report), key)
    report.append("\":")
    match value:
        Option.some as payload:
            wire.append_int_text(ref_of(report), payload.value)
        Option.none:
            report.append("null")
    report.append("}")
    return report


function lookup_ci(value: str) -> bool:
    return wire.contains_ignore_case(value, "error") or wire.contains_ignore_case(value, "malformed")


function versioned_lldb_name(name: str) -> bool:
    if not name.starts_with("lldb-dap"):
        return false
    var index: ptr_uint = 8
    if index == name.len:
        return true
    if name.byte_at(index) != 45:
        return false
    index += 1
    if index >= name.len:
        return false
    var digits = 0
    while index < name.len and name.byte_at(index) >= 48 and name.byte_at(index) <= 57:
        digits += 1
        index += 1
    if digits == 0:
        return false
    while index < name.len:
        if name.byte_at(index) != 46:
            return false
        index += 1
        var part = 0
        while index < name.len and name.byte_at(index) >= 48 and name.byte_at(index) <= 57:
            part += 1
            index += 1
        if part == 0:
            return false
    return true


function digit_runs(name: str) -> vec.Vec[int]:
    var runs = vec.Vec[int].create()
    var index: ptr_uint = 0
    while index < name.len:
        let byte_value = name.byte_at(index)
        if byte_value >= 48 and byte_value <= 57:
            var value: int = 0
            while index < name.len:
                let digit = name.byte_at(index)
                if digit < 48 or digit > 57:
                    break
                value = value * 10 + int<-ubyte<-digit - 48
                index += 1
            runs.push(value)
            continue
        index += 1
    return runs


function compare_digit_runs(left: ref[vec.Vec[int]], right: ref[vec.Vec[int]]) -> int:
    var index: ptr_uint = 0
    let left_len = left.len()
    let right_len = right.len()
    let limit = if left_len < right_len: left_len else: right_len
    while index < limit:
        let a = left.get(index) else:
            break
        let b = right.get(index) else:
            break
        let av = unsafe: read(a)
        let bv = unsafe: read(b)
        if av < bv:
            return -1
        if av > bv:
            return 1
        index += 1
    if left_len < right_len:
        return -1
    if left_len > right_len:
        return 1
    return 0


function scan_versioned_lldb(path_text: str) -> string.String:
    var best = string.String.create()
    var best_digits = vec.Vec[int].create()
    defer: best_digits.release()
    var position: ptr_uint = 0
    while position <= path_text.len:
        var end = position
        while end < path_text.len and path_text.byte_at(end) != 58:
            end += 1
        let directory = path_text.slice(position, end - position)
        if directory.len > 0:
            match fs.list_entries(directory):
                Result.success as payload:
                    var entries = payload.value
                    var index: ptr_uint = 0
                    while index < entries.len():
                        match entries.get(index):
                            Option.some as name:
                                if versioned_lldb_name(name.value):
                                    var candidate = path_ops.join(directory, name.value)
                                    if wire.path_executable(candidate.as_str()):
                                        var digits = digit_runs(name.value)
                                        if (
                                            best.len() == 0
                                            or compare_digit_runs(ref_of(digits), ref_of(best_digits)) > 0
                                        ):
                                            best.release()
                                            best = string.String.from_str(candidate.as_str())
                                            best_digits.release()
                                            best_digits = digits
                                        else:
                                            digits.release()
                                    candidate.release()
                            Option.none:
                                pass
                        index += 1
                    entries.release()
                Result.failure as failure:
                    var error = failure.error
                    error.release()
        if end >= path_text.len:
            break
        position = end + 1
    return best


function lldb_dap_from_path() -> string.String:
    var path_text = ""
    match env.get("PATH"):
        Option.some as payload:
            path_text = payload.value
        Option.none:
            pass
    var position: ptr_uint = 0
    while position <= path_text.len:
        var end = position
        while end < path_text.len and path_text.byte_at(end) != 58:
            end += 1
        let directory = path_text.slice(position, end - position)
        if directory.len > 0:
            var candidate = path_ops.join(directory, "lldb-dap")
            let usable = wire.path_executable(candidate.as_str())
            if usable:
                return candidate
            candidate.release()
        if end >= path_text.len:
            break
        position = end + 1
    return scan_versioned_lldb(path_text)


function find_lldb_dap() -> string.String:
    match env.get("LLDB_DAP"):
        Option.some as override:
            if override.value.len > 0 and wire.path_executable(override.value):
                return string.String.from_str(override.value)
        Option.none:
            pass
    return lldb_dap_from_path()


function run_real_lldb_body(
    client: ref[DapClient],
    source: str,
    report: ref[wire.ResultMap],
) -> bool:
    var response = client_request(client, "initialize", INIT_ARGS, 20000)
    if client.conn.failed:
        response_release(ref_of(response))
        return false
    var init_summary = summarize(response)
    wire.result_map_set_text(report, "lldb-real initialize", init_summary.as_str())
    init_summary.release()
    response_release(ref_of(response))
    client_drain(client, 0.1)
    if client.conn.failed:
        return false
    var launch_arguments = args_launch(source, "lldb-dap", false)
    client_notify(client, "launch", launch_arguments.as_str())
    launch_arguments.release()
    if client.conn.failed:
        return false
    var initialized = client_wait_for_event(client, "initialized", 10000)
    var initialized_ok = initialized is Option.some
    if initialized_ok:
        wire.result_map_set_text(report, "lldb-real initialized after launch", "yes")
        wire.result_map_set_text(report, "lldb-real launch(.mt)", "ok (deferred)")
    else:
        wire.result_map_set_text(report, "lldb-real initialized after launch", "no")
        wire.result_map_set_text(report, "lldb-real launch(.mt)", "no initialized")
    release_optional_value(ref_of(initialized))
    if client.conn.failed:
        return false
    var breakpoint_arguments = args_set_breakpoints(source, 4)
    var ok = request_row(
        client, report, "lldb-real setBreakpoints", "setBreakpoints", breakpoint_arguments.as_str(), 20000
    )
    breakpoint_arguments.release()
    if not ok:
        return false
    if not request_row(client, report, "lldb-real configurationDone", "configurationDone", "{}", 20000):
        return false
    var stop = client_wait_for_stopped_reason(client, "breakpoint", 25000)
    var stop_found = stop is Option.some
    if stop_found:
        wire.result_map_set_text(report, "lldb-real breakpoint stop", "breakpoint")
    else:
        wire.result_map_set_text(report, "lldb-real breakpoint stop", "none")
    let thread_id = extract_stop_thread_id(stop)
    release_optional_value(ref_of(stop))
    if client.conn.failed:
        return false

    var stack_arguments = args_thread(thread_id)
    response = client_request(client, "stackTrace", stack_arguments.as_str(), 20000)
    stack_arguments.release()
    if client.conn.failed:
        response_release(ref_of(response))
        return false
    match frame_name_from_stack(ref_of(response)):
        Option.some as name:
            wire.result_map_set_text(report, "lldb-real frame0 name", name.value)
        Option.none:
            wire.result_map_set_null(report, "lldb-real frame0 name")
    var source_name = frame_source_name_from_stack(ref_of(response))
    wire.result_map_set_text(report, "lldb-real frame0 source", source_name.as_str())
    source_name.release()
    let frame_id = frame_id_from_stack(ref_of(response))
    response_release(ref_of(response))

    var scope_arguments = args_frame(frame_id)
    response = client_request(client, "scopes", scope_arguments.as_str(), 20000)
    scope_arguments.release()
    if client.conn.failed:
        response_release(ref_of(response))
        return false
    let locals_ref = scopes_locals_reference(ref_of(response))
    response_release(ref_of(response))

    var names = vec.Vec[string.String].create()
    match locals_ref:
        Option.some as reference:
            var variables_arguments = args_variables(reference.value)
            response = client_request(client, "variables", variables_arguments.as_str(), 20000)
            variables_arguments.release()
            if client.conn.failed:
                response_release(ref_of(response))
                return false
            names = collect_variable_names(ref_of(response))
            response_release(ref_of(response))
        Option.none:
            pass
    names.sort_by(proc(
        left: ptr[string.String], right: ptr[string.String]
    ) -> int: unsafe: read(left).as_str().compare(unsafe: read(right).as_str()))
    var names_text = string.String.create()
    var name_index: ptr_uint = 0
    while name_index < names.len():
        let item = names.get(name_index) else:
            break
        if name_index > 0:
            names_text.append(",")
        names_text.append(unsafe: read(item).as_str())
        name_index += 1
    wire.result_map_set_text(report, "lldb-real variable names", names_text.as_str())
    names_text.release()
    common_mod.release_owned_texts(ref_of(names))

    var evaluate_arguments = args_evaluate("a", frame_id)
    ok = request_row(client, report, "lldb-real evaluate", "evaluate", evaluate_arguments.as_str(), 20000)
    evaluate_arguments.release()
    if not ok:
        return false
    var next_arguments = args_thread(thread_id)
    ok = request_row(client, report, "lldb-real next", "next", next_arguments.as_str(), 20000)
    next_arguments.release()
    if not ok:
        return false
    var step_stop = client_wait_for_stopped_reason(client, "step", 10000)
    release_optional_value(ref_of(step_stop))
    if client.conn.failed:
        return false
    var continue_arguments = args_thread(thread_id)
    ok = request_row(client, report, "lldb-real continue", "continue", continue_arguments.as_str(), 20000)
    continue_arguments.release()
    if not ok:
        return false
    var terminated_event = client_wait_for_event(client, "terminated", 15000)
    release_optional_value(ref_of(terminated_event))
    if client.conn.failed:
        return false
    client_drain(client, 0.5)
    if client.conn.failed:
        return false
    wire.result_map_set_bool(report, "lldb-real terminated", has_event(ref_of(client.events), "terminated"))
    wire.result_map_set_bool(report, "lldb-real exited", has_event(ref_of(client.events), "exited"))
    if not request_row(client, report, "lldb-real disconnect", "disconnect", "{}", 20000):
        return false
    return true


function run_real_lldb_session(
    workdir: str,
    source: str,
    self_bin: str,
    report: ref[wire.ResultMap],
) -> void:
    var adapter = find_lldb_dap()
    let skipped = adapter.len() == 0
    adapter.release()
    if skipped:
        wire.result_map_set_text(report, "lldb-real skipped", "lldb-dap not found on PATH")
        return
    var command = server_command(self_bin, "lldb-dap", Option[str].none)
    var client = client_create(ref_of(command), workdir)
    common_mod.release_arg_strings(ref_of(command))
    var ok = false
    if client.conn.started:
        ok = run_real_lldb_body(ref_of(client), source, report)
    if not ok:
        var exception_text = string.String.create()
        append_exception_text(ref_of(exception_text), "exception: ", client.conn.failure.as_str(), 80)
        wire.result_map_set_text(report, "lldb-real exception", exception_text.as_str())
        exception_text.release()
    client_close(ref_of(client))
    set_stderr_rows(report, "lldb-real stderr", ref_of(client.stderr_lines), 3, true)
    client_destroy(ref_of(client))


function print_padded(left: str, right: str, width: ptr_uint) -> void:
    var line = string.String.create()
    defer: line.release()
    line.append(left)
    var length = left.len
    while length < width:
        line.append(" ")
        length += 1
    line.append("  ")
    line.append(right)
    io.print_line(line.as_str())


function print_report(results: ref[wire.ResultMap], verbose: bool) -> void:
    var width: ptr_uint = 0
    var index: ptr_uint = 0
    while index < results.fields.len():
        let entry = results.fields.get(index) else:
            break
        let key_len = unsafe: read(entry).key.len()
        if key_len > width:
            width = key_len
        index += 1
    print_padded("request", "self", width)
    index = 0
    while index < results.fields.len():
        let entry = results.fields.get(index) else:
            break
        let key = unsafe: read(entry).key.as_str()
        if not key.equal("stderr"):
            var display = wire.result_map_output_line(unsafe: read(entry))
            let truncated = truncate_view(display.as_str(), 80)
            print_padded(key, truncated, width)
            display.release()
        index += 1
    io.print_line("")
    var stderr_count: ptr_uint = 0
    var servers_error = false
    let stderr_field = wire.result_map_field(results, "stderr")
    if stderr_field != null:
        unsafe:
            let field = read(stderr_field)
            stderr_count = field.list.len()
            var item_index: ptr_uint = 0
            while item_index < field.list.len():
                let item = field.list.get(item_index) else:
                    break
                if lookup_ci(read(item).as_str()):
                    servers_error = true
                item_index += 1
    var summary = string.String.create()
    defer: summary.release()
    summary.append("stderr: ")
    wire.append_int_text(ref_of(summary), int<-stderr_count)
    summary.append(" line(s)")
    if servers_error:
        summary.append(" (check lines)")
    io.print_line(summary.as_str())
    if verbose:
        io.print_line("== stderr ==")
        if stderr_field != null:
            unsafe:
                let field = read(stderr_field)
                var item_index: ptr_uint = 0
                while item_index < field.list.len():
                    let item = field.list.get(item_index) else:
                        break
                    var line = string.String.create()
                    line.append("  ")
                    line.append(read(item).as_str())
                    io.print_line(line.as_str())
                    line.release()
                    item_index += 1


function check_status_ok(results: ref[wire.ResultMap], key: str, expected: str) -> bool:
    match wire.result_map_text(results, key):
        Option.some as value:
            return value.value.equal(expected)
        Option.none:
            return false


public function run(args: span[str]) -> int:
    var json_target = ""
    var has_json = false
    var verbose = false
    var self_arg = ""
    var have_self = false
    var allow_skip = false
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--":
            break
        if argument == "--json":
            if index >= args.len:
                io.print_err_line("missing argument: --json")
                return 1
            json_target = unsafe: read(args.data + index)
            index += 1
            has_json = true
        else if argument.starts_with("--json="):
            json_target = argument.slice(7, argument.len - 7)
            has_json = true
        else if argument == "--verbose":
            verbose = true
        else if argument == "--self-bin":
            if index >= args.len:
                io.print_err_line("missing argument: --self-bin")
                return 1
            self_arg = unsafe: read(args.data + index)
            index += 1
            have_self = true
        else if argument.starts_with("--self-bin="):
            self_arg = argument.slice(11, argument.len - 11)
            have_self = true
        else if argument == "--allow-skip":
            allow_skip = true
        else if argument == "-h" or argument == "--help":
            usage()
            return 0
        else if argument.starts_with("-"):
            var message = common_mod.build_message(array[str, 3]("invalid option: ", argument, ""))
            io.print_err_line(message.as_str())
            return 1
        else:
            pass

    var root = common_mod.repo_root()
    defer: root.release()
    var default_self = path_ops.join(root.as_str(), "build/stage2/mtc")
    defer: default_self.release()
    var self_bin = default_self.as_str()
    if have_self:
        self_bin = self_arg

    var temp_root = string.String.create()
    match fs.create_temporary_directory_in_system_temp("dap-smoke"):
        Result.success as payload:
            temp_root = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            common_mod.die(1, "error: cannot create temporary directory")
            return 1
    defer:
        wire.remove_directory(temp_root.as_str())
        temp_root.release()

    var workdir = path_ops.join(temp_root.as_str(), "proj")
    defer: workdir.release()
    var source_path = path_ops.join(workdir.as_str(), "src/main.mt")
    defer: source_path.release()
    var binary = path_ops.join(temp_root.as_str(), "main")
    defer: binary.release()
    var fake_source = path_ops.join(temp_root.as_str(), "fake_lldb_dap.mt")
    defer: fake_source.release()
    var fake_binary = path_ops.join(temp_root.as_str(), "fake_lldb_dap")
    defer: fake_binary.release()

    common_mod.write_text_required(source_path.as_str(), SMOKE_PROGRAM)
    if not build_with_compiler(self_bin, source_path.as_str(), binary.as_str(), workdir.as_str()):
        wire.remove_directory(temp_root.as_str())
        common_mod.die(1, "could not build the smoke program")
        return 1
    common_mod.write_text_required(fake_source.as_str(), fake_mod.SOURCE)
    if not build_with_compiler(self_bin, fake_source.as_str(), fake_binary.as_str(), temp_root.as_str()):
        wire.remove_directory(temp_root.as_str())
        common_mod.die(1, "could not build the fake lldb-dap adapter")
        return 1

    var results = wire.result_map_create()
    defer: wire.result_map_release(ref_of(results))

    run_session(workdir.as_str(), binary.as_str(), self_bin, ref_of(results))
    let launch_program = "src/main.mt"
    run_launch_session(workdir.as_str(), launch_program, "launch(.mt)", self_bin, ref_of(results))
    run_fake_backend_session(
        workdir.as_str(), binary.as_str(), fake_binary.as_str(), self_bin, ref_of(results)
    )
    run_real_lldb_session(workdir.as_str(), source_path.as_str(), self_bin, ref_of(results))

    print_report(ref_of(results), verbose)

    var json_failed = false
    if has_json:
        if not wire.result_map_write_json(ref_of(results), json_target):
            var message = common_mod.build_message(array[str, 3]("error: cannot write ", json_target, ""))
            io.print_err_line(message.as_str())
            json_failed = true

    let skipped = wire.result_map_has(ref_of(results), "lldb-real skipped")
    var aborted = wire.result_map_has(ref_of(results), "lldb-real exception")
    if not aborted:
        match wire.result_map_text(ref_of(results), "exception"):
            Option.some as value:
                if value.value.len > 0:
                    aborted = true
            Option.none:
                pass
    var bad_rows = false
    var row_index: ptr_uint = 0
    while row_index < results.fields.len():
        let entry = results.fields.get(row_index) else:
            break
        let key = unsafe: read(entry).key.as_str()
        if not key.equal("stderr"):
            var display = wire.result_map_output_line(unsafe: read(entry))
            if display.as_str().starts_with("exception:"):
                bad_rows = true
            display.release()
        row_index += 1

    var check_failures = false
    if not skipped:
        var ok = check_status_ok(ref_of(results), "lldb-real initialized after launch", "yes")
        io.print_line(if ok: "check lldb-real initialized after launch: ok" else: "check lldb-real initialized after launch: FAIL")
        if not ok:
            check_failures = true
        ok = check_status_ok(ref_of(results), "lldb-real breakpoint stop", "breakpoint")
        io.print_line(if ok: "check lldb-real breakpoint stop: ok" else: "check lldb-real breakpoint stop: FAIL")
        if not ok:
            check_failures = true
        ok = check_status_ok(ref_of(results), "lldb-real frame0 name", "add")
        io.print_line(if ok: "check lldb-real frame0 name: ok" else: "check lldb-real frame0 name: FAIL")
        if not ok:
            check_failures = true
        ok = false
        match wire.result_map_bool(ref_of(results), "lldb-real terminated"):
            Option.some as terminated:
                if terminated.value:
                    ok = true
            Option.none:
                pass
        io.print_line(if ok: "check lldb-real terminated: ok" else: "check lldb-real terminated: FAIL")
        if not ok:
            check_failures = true
    if skipped and not allow_skip:
        io.print_line("lldb-dap is required (pass --allow-skip to accept a missing adapter)")

    if aborted or bad_rows or check_failures or json_failed or (skipped and not allow_skip):
        return 1
    return 0
