# Native DAP async launch probe: drive the real lldb-dap bridge
# with VS Code's launch ordering (launch then configurationDone without
# waiting for the launch response) and assert the breakpoint flow.
#
#   mtc-tools dap_async_probe [--bin PATH] [-q]

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.json as json
import common as common_mod
import dap_smoke_wire as wire

const PROBE_PROGRAM: str = <<-PROBE_MT
    import std.stdio as stdio

    function add(a: int, b: int) -> int:
        let total = a + b
        return total

    function main() -> int:
        let x = add(1, 2)
        stdio.print_line(f"{x}")
        return 0
    PROBE_MT


function usage() -> void:
    io.print_line("Usage: mtc-tools dap_async_probe [options]")
    io.print_line("        --bin PATH                   Milk Tea compiler (default build/stage2/mtc)")
    io.print_line("    -q, --quiet                      print only failures and the summary")
    io.print_line("    -h, --help")


function breakpoint_line_of(source: str) -> int:
    var line_number: int = 1
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= source.len:
        let at_end = index == source.len
        let newline = not at_end and source.byte_at(index) == 10
        if at_end or newline:
            let line_view = source.slice(start, index - start)
            if line_view.contains_substring("print_line"):
                return line_number
            if at_end:
                break
            line_number += 1
            start = index + 1
        index += 1
    return 0


struct ProbeClient:
    conn: wire.Connection
    seq: ptr_uint
    events: vec.Vec[json.Value]


function probe_client_create(args: ref[vec.Vec[string.String]], cwd: str) -> ProbeClient:
    return ProbeClient(
        conn = wire.connection_spawn(args, Option[str].some(value = cwd)),
        seq = 0,
        events = vec.Vec[json.Value].create(),
    )


function probe_write(client: ref[ProbeClient], command: str, arguments_json: str) -> ptr_uint:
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


function probe_answer_reverse(client: ref[ProbeClient], message: json.Value) -> void:
    let object = message.object_value else:
        return
    var command_text = ""
    match wire.object_string(object, "command"):
        Option.some as command:
            command_text = command.value
        Option.none:
            pass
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
    if command_text.equal("runInTerminal"):
        response.append("{\"processId\":0,\"shellProcessId\":0}")
    else:
        response.append("{}")
    response.append("}")
    let _ = wire.connection_write_frame(ref_of(client.conn), response.as_str())


function probe_read_message(client: ref[ProbeClient], timeout_ms: int) -> Option[json.Value]:
    var outcome = wire.connection_read_frame(ref_of(client.conn), timeout_ms)
    if outcome.kind != wire.FRAME_MESSAGE:
        outcome.error_text.release()
        return Option[json.Value].none
    outcome.error_text.release()
    return Option[json.Value].some(value = outcome.message)


function probe_read_response(
    client: ref[ProbeClient],
    command: str,
    timeout_ms: int,
) -> Option[json.Value]:
    let deadline = wire.monotonic_ms() + double<-timeout_ms
    while wire.monotonic_ms() < deadline:
        let left = deadline - wire.monotonic_ms()
        var slice_ms = int<-left
        if slice_ms < 1:
            slice_ms = 1
        let message_option = probe_read_message(client, slice_ms)
        match message_option:
            Option.none:
                if client.conn.eof or client.conn.failed:
                    wire.sleep_ms(10)
            Option.some as payload:
                let message = payload.value
                let object = message.object_value else:
                    json.release_value(message)
                    continue
                var message_type = ""
                match wire.object_string(object, "type"):
                    Option.some as type_value:
                        message_type = type_value.value
                    Option.none:
                        pass
                if message_type.equal("response"):
                    var command_matches = false
                    match wire.object_string(object, "command"):
                        Option.some as response_command:
                            if response_command.value.equal(command):
                                command_matches = true
                        Option.none:
                            pass
                    if command_matches:
                        return Option[json.Value].some(value = message)
                    json.release_value(message)
                else if message_type.equal("event"):
                    client.events.push(message)
                else if message_type.equal("request"):
                    probe_answer_reverse(client, message)
                    json.release_value(message)
                else:
                    json.release_value(message)
    return Option[json.Value].none


function event_name_matches(message: json.Value, name: str) -> bool:
    let object = message.object_value else:
        return false
    match wire.object_string(object, "event"):
        Option.some as event_value:
            return event_value.value.equal(name)
        Option.none:
            return false
    return false


function probe_read_event(
    client: ref[ProbeClient],
    name: str,
    timeout_ms: int,
) -> Option[json.Value]:
    var event_index: ptr_uint = 0
    var found_index: ptr_uint = 0
    var found = false
    while event_index < client.events.len():
        let item = client.events.get(event_index) else:
            break
        if event_name_matches(unsafe: read(item), name):
            found_index = event_index
            found = true
            break
        event_index += 1
    if found:
        match client.events.remove(found_index):
            Option.some as removed:
                return Option[json.Value].some(value = removed.value)
            Option.none:
                pass
        return Option[json.Value].none
    let deadline = wire.monotonic_ms() + double<-timeout_ms
    while wire.monotonic_ms() < deadline:
        let left = deadline - wire.monotonic_ms()
        var slice_ms = int<-left
        if slice_ms < 1:
            slice_ms = 1
        let message_option = probe_read_message(client, slice_ms)
        match message_option:
            Option.none:
                if client.conn.eof or client.conn.failed:
                    wire.sleep_ms(10)
            Option.some as payload:
                let message = payload.value
                let object = message.object_value else:
                    json.release_value(message)
                    continue
                var message_type = ""
                match wire.object_string(object, "type"):
                    Option.some as type_value:
                        message_type = type_value.value
                    Option.none:
                        pass
                if message_type.equal("event"):
                    if event_name_matches(message, name):
                        return Option[json.Value].some(value = message)
                    client.events.push(message)
                else if message_type.equal("request"):
                    probe_answer_reverse(client, message)
                    json.release_value(message)
                else:
                    json.release_value(message)
    return Option[json.Value].none


function probe_close(client: ref[ProbeClient]) -> void:
    wire.connection_close_stdin(ref_of(client.conn))
    let exited = wire.connection_wait_exit(ref_of(client.conn), 5000)
    if not exited:
        wire.connection_kill(ref_of(client.conn), 9)
        let _ = wire.connection_wait_exit(ref_of(client.conn), 1000)
    wire.connection_drain_stderr_to_eof(ref_of(client.conn), 500)
    wire.connection_release(ref_of(client.conn))
    var index: ptr_uint = 0
    while index < client.events.len():
        let item = client.events.get(index) else:
            break
        unsafe:
            json.release_value(read(item))
        index += 1
    client.events.release()


function release_message_option(value: ref[Option[json.Value]]) -> void:
    match read(value):
        Option.some as payload:
            json.release_value(payload.value)
        Option.none:
            pass
    read(value) = Option[json.Value].none


function append_optional_int(output: ref[string.String], value: Option[int]) -> void:
    match value:
        Option.some as payload:
            wire.append_int_text(output, payload.value)
        Option.none:
            output.append("null")


function args_single_optional(key: str, value: Option[int]) -> string.String:
    var output = string.String.create()
    output.append("{\"")
    wire.append_escaped(ref_of(output), key)
    output.append("\":")
    append_optional_int(ref_of(output), value)
    output.append("}")
    return output


function args_probe_launch(program: str, cwd: str) -> string.String:
    var output = string.String.create()
    output.append("{\"type\":\"milk-tea\",\"request\":\"launch\",\"name\":\"probe\",\"program\":\"")
    wire.append_escaped(ref_of(output), program)
    output.append("\",\"backend\":\"lldb-dap\",\"stopOnEntry\":true,\"cwd\":\"")
    wire.append_escaped(ref_of(output), cwd)
    output.append("\"}")
    return output


function args_probe_breakpoints(path: str, line: int) -> string.String:
    var output = string.String.create()
    output.append("{\"source\":{\"path\":\"")
    wire.append_escaped(ref_of(output), path)
    output.append("\"},\"breakpoints\":[{\"line\":")
    wire.append_int_text(ref_of(output), line)
    output.append("}]}")
    return output


function args_probe_evaluate(expression: str, frame_id: Option[int]) -> string.String:
    var output = string.String.create()
    output.append("{\"expression\":\"")
    wire.append_escaped(ref_of(output), expression)
    output.append("\",\"frameId\":")
    append_optional_int(ref_of(output), frame_id)
    output.append("}")
    return output


function message_object(message: Option[json.Value]) -> ptr[json.Object]?:
    match message:
        Option.some as payload:
            return payload.value.object_value
        Option.none:
            return null
    return null


function message_success(message: Option[json.Value]) -> Option[bool]:
    let object = message_object(message) else:
        return Option[bool].none
    return wire.object_boolean(object, "success")


function message_stopped_reason(message: Option[json.Value]) -> Option[str]:
    let object = message_object(message) else:
        return Option[str].none
    let body = wire.object_object(object, "body")
    if body == null:
        return Option[str].none
    return wire.object_string(body, "reason")


function message_stopped_thread_id(message: Option[json.Value]) -> Option[int]:
    let object = message_object(message) else:
        return Option[int].none
    let body = wire.object_object(object, "body")
    if body == null:
        return Option[int].none
    return wire.object_int(body, "threadId")


function stack_frame_from_message(message: Option[json.Value]) -> ptr[json.Object]?:
    let object = message_object(message) else:
        return null
    let body = wire.object_object(object, "body")
    if body == null:
        return null
    let frames = wire.object_array(body, "stackFrames")
    if frames == null or wire.array_len(frames) == 0:
        return null
    return wire.array_object(frames, 0)


function scopes_reference(message: Option[json.Value]) -> Option[int]:
    let object = message_object(message) else:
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


function variables_find_value(message: Option[json.Value], name: str) -> Option[str]:
    let object = message_object(message) else:
        return Option[str].none
    let body = wire.object_object(object, "body")
    if body == null:
        return Option[str].none
    let variables = wire.object_array(body, "variables")
    if variables == null:
        return Option[str].none
    let count = wire.array_len(variables)
    var index: ptr_uint = 0
    while index < count:
        let variable = wire.array_object(variables, index)
        if variable != null:
            var matches = false
            match wire.object_string(variable, "name"):
                Option.some as variable_name:
                    if variable_name.value.equal(name):
                        matches = true
                Option.none:
                    pass
            if matches:
                return wire.object_string(variable, "value")
        index += 1
    return Option[str].none


function evaluate_result(message: Option[json.Value]) -> Option[str]:
    let object = message_object(message) else:
        return Option[str].none
    let body = wire.object_object(object, "body")
    if body == null:
        return Option[str].none
    return wire.object_string(body, "result")


function append_ruby_inspect_string(output: ref[string.String], value: str) -> void:
    output.append("\"")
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
        else:
            output.push_byte(byte_value)
        index += 1
    output.append("\"")


function append_inspect_bool(output: ref[string.String], value: bool) -> void:
    if value:
        output.append("true")
    else:
        output.append("false")


function check_bool(
    name: str,
    actual: Option[bool],
    expected: bool,
    quiet: bool,
    failures: ref[vec.Vec[string.String]],
) -> void:
    var ok = false
    var actual_text = string.String.create()
    match actual:
        Option.some as payload:
            append_inspect_bool(ref_of(actual_text), payload.value)
            if payload.value == expected:
                ok = true
        Option.none:
            actual_text.append("nil")
    var expected_text = string.String.create()
    append_inspect_bool(ref_of(expected_text), expected)
    report_check(name, ok, actual_text.as_str(), expected_text.as_str(), quiet, failures)
    actual_text.release()
    expected_text.release()


function check_text(
    name: str,
    actual: Option[str],
    expected: str,
    quiet: bool,
    failures: ref[vec.Vec[string.String]],
) -> void:
    var ok = false
    var actual_text = string.String.create()
    match actual:
        Option.some as payload:
            append_ruby_inspect_string(ref_of(actual_text), payload.value)
            if payload.value.equal(expected):
                ok = true
        Option.none:
            actual_text.append("nil")
    var expected_text = string.String.create()
    append_ruby_inspect_string(ref_of(expected_text), expected)
    report_check(name, ok, actual_text.as_str(), expected_text.as_str(), quiet, failures)
    actual_text.release()
    expected_text.release()


function check_int(
    name: str,
    actual: Option[int],
    expected: int,
    quiet: bool,
    failures: ref[vec.Vec[string.String]],
) -> void:
    var ok = false
    var actual_text = string.String.create()
    match actual:
        Option.some as payload:
            wire.append_int_text(ref_of(actual_text), payload.value)
            if payload.value == expected:
                ok = true
        Option.none:
            actual_text.append("nil")
    var expected_text = string.String.create()
    wire.append_int_text(ref_of(expected_text), expected)
    report_check(name, ok, actual_text.as_str(), expected_text.as_str(), quiet, failures)
    actual_text.release()
    expected_text.release()


function report_check(
    name: str,
    ok: bool,
    actual_text: str,
    expected_text: str,
    quiet: bool,
    failures: ref[vec.Vec[string.String]],
) -> void:
    if not ok:
        var failure = string.String.create()
        failure.append(name)
        failure.append(": expected ")
        failure.append(expected_text)
        failure.append(", got ")
        failure.append(actual_text)
        failures.push(failure)
    if not (quiet and ok):
        var line = string.String.create()
        if ok:
            line.append("ok   ")
        else:
            line.append("FAIL ")
        line.append(name)
        line.append(": ")
        line.append(actual_text)
        io.print_line(line.as_str())
        line.release()


public function run(args: span[str]) -> int:
    var bin_arg = ""
    var have_bin = false
    var quiet = false
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--":
            break
        if argument == "--bin":
            if index >= args.len:
                io.print_err_line("missing argument: --bin")
                return 1
            bin_arg = unsafe: read(args.data + index)
            index += 1
            have_bin = true
        else if argument.starts_with("--bin="):
            bin_arg = argument.slice(6, argument.len - 6)
            have_bin = true
        else if argument == "-q" or argument == "--quiet":
            quiet = true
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
    var bin_path = string.String.create()
    if have_bin:
        if path_ops.is_absolute(bin_arg):
            bin_path.assign(bin_arg)
        else:
            bin_path = path_ops.join(root.as_str(), bin_arg)
    else:
        bin_path = path_ops.join(root.as_str(), "build/stage2/mtc")
    defer: bin_path.release()
    if not wire.path_executable(bin_path.as_str()):
        var message = common_mod.build_message(array[str, 3]("compiler not found: ", bin_path.as_str(), ""))
        common_mod.die(1, message.as_str())
        return 1

    var temp_dir = string.String.create()
    match fs.create_temporary_directory_in_system_temp("dap-async-probe-"):
        Result.success as payload:
            temp_dir = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            common_mod.die(1, "error: cannot create temporary directory")
            return 1
    defer:
        wire.remove_directory(temp_dir.as_str())
        temp_dir.release()

    var program = path_ops.join(temp_dir.as_str(), "main.mt")
    defer: program.release()
    common_mod.write_text_required(program.as_str(), PROBE_PROGRAM)
    let breakpoint_line = breakpoint_line_of(PROBE_PROGRAM)

    var command = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(command), bin_path.as_str())
    common_mod.push_arg(ref_of(command), "dap")
    common_mod.push_arg(ref_of(command), "--backend=lldb-dap")
    var client = probe_client_create(ref_of(command), temp_dir.as_str())
    common_mod.release_arg_strings(ref_of(command))
    if not client.conn.started:
        var message = common_mod.build_message(array[str, 3](
            "error: cannot start compiler: ", client.conn.failure.as_str(), ""
        ))
        io.print_err_line(message.as_str())
        wire.connection_release(ref_of(client.conn))
        client.events.release()
        return 1

    var failures = vec.Vec[string.String].create()
    defer: client_destroy_failures(ref_of(failures))

    probe_write(ref_of(client), "initialize", "{\"adapterID\":\"milk-tea\",\"clientID\":\"dap_async_probe\"}")
    var init = probe_read_response(ref_of(client), "initialize", 10000)
    check_bool("initialize", message_success(init), true, quiet, ref_of(failures))
    release_message_option(ref_of(init))

    var launch_arguments = args_probe_launch(program.as_str(), temp_dir.as_str())
    probe_write(ref_of(client), "launch", launch_arguments.as_str())
    launch_arguments.release()
    var breakpoint_arguments = args_probe_breakpoints(program.as_str(), breakpoint_line)
    probe_write(ref_of(client), "setBreakpoints", breakpoint_arguments.as_str())
    breakpoint_arguments.release()
    probe_write(ref_of(client), "configurationDone", "{}")

    var launch_response = probe_read_response(ref_of(client), "launch", 20000)
    check_bool("launch success", message_success(launch_response), true, quiet, ref_of(failures))
    release_message_option(ref_of(launch_response))

    var entry = probe_read_event(ref_of(client), "stopped", 20000)
    check_text("entry stop", message_stopped_reason(entry), "entry", quiet, ref_of(failures))
    let entry_thread_id = message_stopped_thread_id(entry)
    release_message_option(ref_of(entry))

    var continue_arguments = args_single_optional("threadId", entry_thread_id)
    probe_write(ref_of(client), "continue", continue_arguments.as_str())
    continue_arguments.release()

    var stopped = probe_read_event(ref_of(client), "stopped", 20000)
    check_text("breakpoint stop", message_stopped_reason(stopped), "breakpoint", quiet, ref_of(failures))
    let stopped_thread_id = message_stopped_thread_id(stopped)
    release_message_option(ref_of(stopped))

    var stack_arguments = args_single_optional("threadId", stopped_thread_id)
    probe_write(ref_of(client), "stackTrace", stack_arguments.as_str())
    stack_arguments.release()
    var stack = probe_read_response(ref_of(client), "stackTrace", 10000)
    let frame = stack_frame_from_message(stack)
    var frame_name: Option[str] = Option[str].none
    var frame_line: Option[int] = Option[int].none
    var frame_id: Option[int] = Option[int].none
    if frame != null:
        frame_name = wire.object_string(frame, "name")
        frame_line = wire.object_int(frame, "line")
        frame_id = wire.object_int(frame, "id")
    check_text("frame name", frame_name, "main", quiet, ref_of(failures))
    check_int("frame line", frame_line, breakpoint_line, quiet, ref_of(failures))
    release_message_option(ref_of(stack))

    var scopes_arguments = args_single_optional("frameId", frame_id)
    probe_write(ref_of(client), "scopes", scopes_arguments.as_str())
    scopes_arguments.release()
    var scopes = probe_read_response(ref_of(client), "scopes", 10000)
    let scope_reference = scopes_reference(scopes)
    release_message_option(ref_of(scopes))

    var variables_arguments = args_single_optional("variablesReference", scope_reference)
    probe_write(ref_of(client), "variables", variables_arguments.as_str())
    variables_arguments.release()
    var variables = probe_read_response(ref_of(client), "variables", 10000)
    check_text("local x", variables_find_value(variables, "x"), "3", quiet, ref_of(failures))
    release_message_option(ref_of(variables))

    var evaluate_arguments = args_probe_evaluate("x", frame_id)
    probe_write(ref_of(client), "evaluate", evaluate_arguments.as_str())
    evaluate_arguments.release()
    var evaluated = probe_read_response(ref_of(client), "evaluate", 10000)
    check_text("evaluate x", evaluate_result(evaluated), "3", quiet, ref_of(failures))
    release_message_option(ref_of(evaluated))

    probe_write(ref_of(client), "disconnect", "{}")
    var disconnect = probe_read_response(ref_of(client), "disconnect", 5000)
    release_message_option(ref_of(disconnect))

    probe_close(ref_of(client))

    if failures.len() == 0:
        io.print_line("dap async probe: ok")
    else:
        io.print_line("dap async probe: FAILED")
        var failure_index: ptr_uint = 0
        while failure_index < failures.len():
            let item = failures.get(failure_index) else:
                break
            var line = string.String.create()
            line.append("  ")
            line.append(unsafe: read(item).as_str())
            io.print_line(line.as_str())
            line.release()
            failure_index += 1
    if failures.len() == 0:
        return 0
    return 1


function client_destroy_failures(failures: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < failures.len():
        let item = failures.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    failures.release()
