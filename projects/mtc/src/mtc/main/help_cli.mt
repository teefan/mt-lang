## `mtc help [COMMAND] [--json]`: the authored text help or a machine-readable
## command index.  The index and the text command list share
## `cli_help.command_summary_at`; usage lines share `cli_help.usage_at`.

import std.stdio as stdio
import std.string as string

import mtc.cli_help as cli_help
import mtc.main as main


public function run(args: span[str]) -> int:
    var as_json = false
    var topic: str = ""
    var ai: ptr_uint = 1
    while ai < args.len:
        let arg = args[ai]
        if arg == "--json":
            as_json = true
        else if arg == "-h" or arg == "--help":
            pass
        else if arg.starts_with("-"):
            var unknown = string.String.create()
            defer: unknown.release()
            unknown.append("help: unknown option ")
            unknown.append(arg)
            main.eprint_line(unknown.as_str())
            main.eprint_line("Run `mtc help` for usage.")
            return 1
        else if topic.len == 0:
            topic = arg
        else:
            var extra = string.String.create()
            defer: extra.release()
            extra.append("help: unexpected argument ")
            extra.append(arg)
            main.eprint_line(extra.as_str())
            return 1
        ai += 1

    if not as_json:
        if topic.len > 0:
            if not cli_help.print_command_help(topic, false):
                var unknown = string.String.create()
                defer: unknown.release()
                unknown.append("help: unknown command ")
                unknown.append(topic)
                main.eprint_line(unknown.as_str())
                main.eprint_line("Run `mtc help` for a list of commands.")
                return 1
        else:
            cli_help.print_help(false)
        return 0

    if topic.len > 0 and not cli_help.has_command(topic):
        var unknown = string.String.create()
        defer: unknown.release()
        unknown.append("help: unknown command ")
        unknown.append(topic)
        main.eprint_line(unknown.as_str())
        main.eprint_line("Run `mtc help --json` for the machine-readable command index.")
        return 1

    emit_json(topic)
    return 0


function emit_json(topic: str) -> void:
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"schema\":\"mtc.help.v1\",\"version\":")
    append_json_string(ref_of(buffer), cli_help.VERSION)
    buffer.append(",\"commands\":[")
    var first = true
    var index: ptr_uint = 0
    while index < cli_help.command_summary_count():
        let entry = cli_help.command_summary_at(index)
        if topic.len == 0 or entry.name.equal(topic):
            if not first:
                buffer.push_byte(',')
            first = false
            buffer.append("{\"name\":")
            append_json_string(ref_of(buffer), entry.name)
            buffer.append(",\"summary\":")
            append_json_string(ref_of(buffer), entry.summary)
            buffer.append(",\"usage\":[")
            var first_usage = true
            var ui: ptr_uint = 0
            while ui < cli_help.usage_count():
                let usage = cli_help.usage_at(ui)
                if usage.command.equal(entry.name):
                    if not first_usage:
                        buffer.push_byte(',')
                    first_usage = false
                    append_json_string(ref_of(buffer), usage.text.trim_ascii_whitespace())
                ui += 1
            buffer.append("]}")
        index += 1
    buffer.append("]}")
    stdio.print_format(c"%.*s\n", int<-buffer.as_str().len, buffer.as_str().data)


function append_json_string(buffer: ref[string.String], value: str) -> void:
    buffer.push_byte('"')
    var index: ptr_uint = 0
    while index < value.len:
        let current = value.byte_at(index)
        if current == 34:
            buffer.append("\\\"")
        else if current == 92:
            buffer.append("\\\\")
        else if current == 10:
            buffer.append("\\n")
        else if current == 13:
            buffer.append("\\r")
        else if current == 9:
            buffer.append("\\t")
        else:
            buffer.push_byte(current)
        index += 1
    buffer.push_byte('"')
