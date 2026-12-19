# Fake lldb-dap adapter fixture compiled at run time by dap_smoke.
# The source speaks the DAP wire protocol over stdio (including a runInTerminal
# reverse request) with the exact command behavior the Ruby smoke fixture had.

public const SOURCE: str = <<-FAKE_LLDB_DAP
    import std.stdio as io
    import std.process as process
    import std.json as json
    import std.string as string


    struct Reader:
        buffer: string.String
        start: ptr_uint


    function append_escaped(output: ref[string.String], value: str) -> void:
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

    function object_string(object: ptr[json.Object], key: str) -> Option[str]:
        return unsafe: read(object).get_string(key)


    function object_number(object: ptr[json.Object], key: str) -> Option[double]:
        return unsafe: read(object).get_number(key)


    function object_array(object: ptr[json.Object], key: str) -> ptr[json.Array]?:
        return unsafe: read(object).get_array(key)


    function object_object(object: ptr[json.Object], key: str) -> ptr[json.Object]?:
        return unsafe: read(object).get_object(key)


    function array_len(array: ptr[json.Array]) -> ptr_uint:
        return unsafe: read(array).len()


    function array_get(array: ptr[json.Array], index: ptr_uint) -> ptr[json.Value]?:
        return unsafe: read(array).get(index)


    function value_object(value: json.Value) -> ptr[json.Object]?:
        return value.object_value


    function parse_unsigned(value: str) -> ptr_uint:
        var result: ptr_uint = 0
        var index: ptr_uint = 0
        while index < value.len:
            let byte_value = value.byte_at(index)
            if byte_value < 48 or byte_value > 57:
                break
            result = result * 10z + ptr_uint<-ptr_uint<-ubyte<-byte_value - 48z
            index += 1
        return result


    function header_length(headers: str) -> Option[ptr_uint]:
        var position: ptr_uint = 0
        while position <= headers.len:
            var end = position
            while end < headers.len and headers.byte_at(end) != 10:
                end += 1
            var line = headers.slice(position, end - position).trim_ascii_whitespace()
            if line.starts_with("Content-Length:"):
                let value = line.slice(15, line.len - 15).trim_ascii_whitespace()
                return Option[ptr_uint].some(value = parse_unsigned(value))
            if end >= headers.len:
                break
            position = end + 1
        return Option[ptr_uint].none


    function read_message(reader: ref[Reader]) -> Option[json.Value]:
        while true:
            if reader.start < reader.buffer.len():
                let remaining = reader.buffer.as_str().slice(reader.start, reader.buffer.len() - reader.start)
                match remaining.find_substring("\r\n\r\n"):
                    Option.some as divider:
                        let headers = remaining.slice(0, divider.value)
                        match header_length(headers):
                            Option.some as length_option:
                                let body_offset = divider.value + 4
                                let length = length_option.value
                                if remaining.len >= body_offset + length:
                                    let body = remaining.slice(body_offset, length)
                                    reader.start += body_offset + length
                                    match json.parse(body):
                                        Result.success as parsed:
                                            return Option[json.Value].some(value = parsed.value)
                                        Result.failure as failure:
                                            var error = failure.error
                                            error.release()
                                            return Option[json.Value].none
                            Option.none:
                                return Option[json.Value].none
                    Option.none:
                        pass
            match process.read_fd(0, -1):
                Result.success as payload:
                    var result = payload.value
                    if result.has_data():
                        reader.buffer.append(result.data.as_str())
                        result.release()
                        continue
                    let closed = result.closed
                    result.release()
                    if closed:
                        return Option[json.Value].none
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    return Option[json.Value].none
        return Option[json.Value].none


    function write_framed(json_text: str) -> void:
        var frame = string.String.create()
        defer: frame.release()
        frame.append("Content-Length: ")
        frame.append_format(f"#{json_text.len}")
        frame.append("\r\n\r\n")
        frame.append(json_text)
        io.print(frame.as_str())
        let _ = io.file_flush(null)


    function write_response(
        seq: ref[ptr_uint],
        request: ptr[json.Object],
        body_json: str,
        success: bool,
        error_message: str,
    ) -> void:
        var output = string.String.create()
        defer: output.release()
        output.append("{\"seq\":")
        output.append_format(f"#{read(seq)}")
        output.append(",\"type\":\"response\",\"request_seq\":")
        var request_seq: ptr_uint = 0
        match object_number(request, "seq"):
            Option.some as number:
                request_seq = ptr_uint<-int<-number.value
            Option.none:
                pass
        output.append_format(f"#{request_seq}")
        output.append(",\"command\":\"")
        match object_string(request, "command"):
            Option.some as command:
                append_escaped(ref_of(output), command.value)
            Option.none:
                pass
        output.append("\",\"success\":")
        if success:
            output.append("true")
        else:
            output.append("false")
        if success:
            output.append(",\"body\":")
            output.append(body_json)
        else if error_message.len > 0:
            output.append(",\"message\":\"")
            append_escaped(ref_of(output), error_message)
            output.append("\"")
        output.append("}")
        write_framed(output.as_str())
        read(seq) += 1


    function write_event(seq: ref[ptr_uint], event_name: str, body_json: str) -> void:
        var output = string.String.create()
        defer: output.release()
        output.append("{\"seq\":")
        output.append_format(f"#{read(seq)}")
        output.append(",\"type\":\"event\",\"event\":\"")
        append_escaped(ref_of(output), event_name)
        output.append("\"")
        if body_json.len > 0:
            output.append(",\"body\":")
            output.append(body_json)
        output.append("}")
        write_framed(output.as_str())
        read(seq) += 1


    function request_arguments(request: ptr[json.Object]) -> Option[ptr[json.Object]]:
        let arguments = object_object(request, "arguments") else:
            return Option[ptr[json.Object]].none
        return Option[ptr[json.Object]].some(value = arguments)


    function set_breakpoints_body(request: ptr[json.Object]) -> string.String:
        var body = string.String.create()
        body.append("{\"breakpoints\":[")
        var count: ptr_uint = 0
        match request_arguments(request):
            Option.some as arguments:
                let requested = object_array(arguments.value, "breakpoints")
                if requested != null:
                    let array = requested
                    count = array_len(array)
                    var index: ptr_uint = 0
                    while index < count:
                        let item = array_get(array, index)
                        var line: int = 0
                        if item != null:
                            let item_object = unsafe: read(item).object_value
                            if item_object != null:
                                match object_number(item_object, "line"):
                                    Option.some as number:
                                        line = int<-number.value
                                    Option.none:
                                        pass
                        if index > 0:
                            body.append(",")
                        body.append("{\"id\":")
                        body.append_format(f"#{100 + int<-index}")
                        body.append(",\"verified\":true,\"line\":")
                        body.append_format(f"#{line}")
                        body.append("}")
                        index += 1
            Option.none:
                pass
        body.append("]}")
        return body


    function handle_configuration_done(seq: ref[ptr_uint], reader: ref[Reader], request: ptr[json.Object]) -> void:
        let reverse_seq = read(seq)
        var reverse = string.String.create()
        reverse.append("{\"seq\":")
        reverse.append_format(f"#{reverse_seq}")
        reverse.append(
            ",\"type\":\"request\",\"command\":\"runInTerminal\",\"arguments\":{\"kind\":\"integrated\",\"title\":\"Milk Tea Debuggee\",\"cwd\":\"/tmp\",\"args\":[\"/usr/bin/true\"]}}"
        )
        write_framed(reverse.as_str())
        reverse.release()
        read(seq) += 1
        while true:
            let reply = read_message(reader) else:
                break
            var matched = false
            let object_opt = reply.object_value
            if object_opt != null:
                let object = object_opt
                match object_string(object, "type"):
                    Option.some as type_value:
                        if type_value.value.equal("response"):
                            match object_number(object, "request_seq"):
                                Option.some as response_seq:
                                    if ptr_uint<-int<-response_seq.value == reverse_seq:
                                        matched = true
                                Option.none:
                                    pass
                    Option.none:
                        pass
            json.release_value(reply)
            if matched:
                break
        write_response(seq, request, "{}", true, "")
        write_event(seq, "stopped", "{\"reason\":\"entry\",\"threadId\":99,\"allThreadsStopped\":true}")


    function main() -> int:
        var reader = Reader(buffer = string.String.create(), start = 0)
        var seq: ptr_uint = 1
        while true:
            let message = read_message(ref_of(reader)) else:
                break
            let object_opt = message.object_value
            if object_opt == null:
                json.release_value(message)
                continue
            let object = object_opt
            var command = string.String.create()
            match object_string(object, "command"):
                Option.some as command_value:
                    command.append(command_value.value)
                Option.none:
                    pass
            var is_request = false
            match object_string(object, "type"):
                Option.some as type_value:
                    if type_value.value.equal("request"):
                        is_request = true
                Option.none:
                    pass
            if not is_request:
                command.release()
                json.release_value(message)
                continue
            if command.as_str().equal("initialize"):
                write_response(ref_of(seq), object, "{\"supportsConfigurationDoneRequest\":true}", true, "")
            else if command.as_str().equal("launch") or command.as_str().equal("attach"):
                write_response(ref_of(seq), object, "{}", true, "")
            else if command.as_str().equal("setBreakpoints"):
                var body = set_breakpoints_body(object)
                write_response(ref_of(seq), object, body.as_str(), true, "")
                body.release()
            else if command.as_str().equal("configurationDone"):
                handle_configuration_done(ref_of(seq), ref_of(reader), object)
            else if command.as_str().equal("threads"):
                write_response(ref_of(seq), object, "{\"threads\":[{\"id\":99,\"name\":\"lldb-main\"}]}", true, "")
            else if command.as_str().equal("stackTrace"):
                write_response(
                    ref_of(seq),
                    object,
                    "{\"stackFrames\":[{\"id\":1,\"name\":\"lldb_main\",\"line\":1,\"column\":1,\"source\":{\"name\":\"demo\",\"path\":\"/tmp/demo.mt\"}}],\"totalFrames\":1}",
                    true,
                    "",
                )
            else if command.as_str().equal("scopes"):
                write_response(
                    ref_of(seq),
                    object,
                    "{\"scopes\":[{\"name\":\"Locals\",\"variablesReference\":11,\"expensive\":false}]}",
                    true,
                    "",
                )
            else if command.as_str().equal("variables"):
                write_response(
                    ref_of(seq),
                    object,
                    "{\"variables\":[{\"name\":\"a\",\"value\":\"1\",\"type\":\"int\",\"variablesReference\":0}]}",
                    true,
                    "",
                )
            else if command.as_str().equal("setExceptionBreakpoints"):
                write_response(ref_of(seq), object, "{}", true, "")
            else if command.as_str().equal("evaluate"):
                write_response(ref_of(seq), object, "{\"result\":\"not_impl\",\"variablesReference\":0}", true, "")
            else if command.as_str().equal("source"):
                write_response(ref_of(seq), object, "{\"content\":\"# not available\"}", true, "")
            else if command.as_str().equal("loadedSources"):
                write_response(ref_of(seq), object, "{\"sources\":[]}", true, "")
            else if command.as_str().equal("continue"):
                write_response(ref_of(seq), object, "{\"allThreadsContinued\":true}", true, "")
                write_event(ref_of(seq), "continued", "{\"threadId\":99,\"allThreadsContinued\":true}")
            else if command.as_str().equal("next") or command.as_str().equal("stepIn") or command.as_str().equal("stepOut"):
                write_response(ref_of(seq), object, "{}", true, "")
                write_event(ref_of(seq), "stopped", "{\"reason\":\"step\",\"threadId\":99,\"allThreadsStopped\":true}")
            else if command.as_str().equal("pause"):
                write_response(ref_of(seq), object, "{}", true, "")
                write_event(ref_of(seq), "stopped", "{\"reason\":\"pause\",\"threadId\":99,\"allThreadsStopped\":true}")
            else if command.as_str().equal("disconnect"):
                write_response(ref_of(seq), object, "{}", true, "")
                write_event(ref_of(seq), "terminated", "")
                write_event(ref_of(seq), "exited", "{\"exitCode\":0}")
                command.release()
                json.release_value(message)
                break
            else:
                write_response(ref_of(seq), object, "", false, "unsupported command")
            command.release()
            json.release_value(message)
        reader.buffer.release()
        return 0
    FAKE_LLDB_DAP
