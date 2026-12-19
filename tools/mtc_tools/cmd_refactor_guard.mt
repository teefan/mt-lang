## Native command entry for the structural guard (`refactor_guard`).
## Native structural guard CLI.

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.parse as parse_mod
import common as common_mod
import refactor_guard as guard_mod


function usage() -> void:
    io.print_line("Usage: mtc-tools refactor_guard [options]")
    io.print_line("        --root DIR")
    io.print_line("        --baseline FILE")
    io.print_line("        --window N")
    io.print_line("        --tolerance N")
    io.print_line("        --check")
    io.print_line("        --strict")
    io.print_line("        --ratchet")
    io.print_line("        --write-baseline")
    io.print_line("        --json FILE")
    io.print_line("        --top N")
    io.print_line("    -q, --quiet")
    io.print_line("    -h, --help")


function display_relative(root: str, path: str) -> str:
    if path.starts_with(root) and path.len > root.len and path.byte_at(root.len) == 47:
        return path.slice(root.len + 1, path.len - root.len - 1)
    return path


public function run(args: span[str]) -> int:
    var repo_root = common_mod.repo_root()
    defer: repo_root.release()
    let repo_root_text = repo_root.as_str()

    var root_value = ""
    var root_was_set = false
    var root_resolved = string.String.create()
    var baseline_resolved = string.String.create()
    var has_baseline = false
    var json_resolved = string.String.create()
    var has_json = false
    var window = 12
    var tolerance = 0
    var top = 10
    var check = false
    var strict = false
    var ratchet = false
    var write_baseline = false
    var quiet = false

    var index: ptr_uint = 2
    while index < args.len:
        let raw_argument = unsafe: read(args.data + index)
        index += 1
        var argument = raw_argument
        var inline_value = ""
        var has_inline = false
        if raw_argument.starts_with("--"):
            match raw_argument.find_byte(61):
                Option.some as equals:
                    argument = raw_argument.slice(0, equals.value)
                    inline_value = raw_argument.slice(equals.value + 1, raw_argument.len - equals.value - 1)
                    has_inline = true
                Option.none:
                    pass

        if (
            argument == "--root"
            or argument == "--baseline"
            or argument == "--window"
            or argument == "--tolerance"
            or argument == "--json"
            or argument == "--top"
        ):
            var value_text = inline_value
            if not has_inline:
                if index >= args.len:
                    var message = common_mod.build_message(array[str, 3]("error: missing value for ", argument, ""))
                    common_mod.die(2, message.as_str())
                    return 2
                value_text = unsafe: read(args.data + index)
                index += 1
            if argument == "--root":
                root_resolved = guard_mod.expand_path(repo_root_text, value_text)
                root_was_set = true
            else if argument == "--baseline":
                baseline_resolved = guard_mod.expand_path(repo_root_text, value_text)
                has_baseline = true
            else if argument == "--json":
                json_resolved = guard_mod.expand_path(repo_root_text, value_text)
                has_json = true
            else if argument == "--window":
                window = parse_mod.parse_int(value_text, 10)
            else if argument == "--tolerance":
                tolerance = parse_mod.parse_int(value_text, 10)
            else:
                top = parse_mod.parse_int(value_text, 10)
        else if argument == "--check":
            check = true
        else if argument == "--strict":
            strict = true
        else if argument == "--ratchet":
            ratchet = true
        else if argument == "--write-baseline":
            write_baseline = true
        else if argument == "-q" or argument == "--quiet":
            quiet = true
        else if argument == "-h" or argument == "--help":
            usage()
            return 0
        else if argument.starts_with("-"):
            var message = common_mod.build_message(array[str, 3]("error: unknown option ", argument, ""))
            common_mod.die(2, message.as_str())
            return 2
        else:
            pass

    if window < 0:
        common_mod.die(2, "error: --window must be non-negative")
        return 2
    if top < 0:
        common_mod.die(2, "error: --top must be non-negative")
        return 2

    let root_text = if root_was_set: root_resolved.as_str() else: repo_root_text
    let baseline_text = if has_baseline: baseline_resolved.as_str() else: ""
    var guard = guard_mod.create_guard(
        root_text,
        baseline_text,
        ptr_uint<-window,
        tolerance,
    )

    if write_baseline:
        var wrote_path = guard.write_baseline()
        var line = string.String.create()
        line.append("wrote ")
        line.append(display_relative(guard.root.as_str(), wrote_path.as_str()))
        wrote_path.release()
        io.print_line(line.as_str())
        line.release()
        return 0

    if check:
        let result = guard.check(strict, ratchet)
        if result.ok:
            io.print_line("refactor_guard: ok")
            return 0
        var header = string.String.create()
        header.append("refactor_guard: FAIL (")
        var count_text = common_mod.uint_string(result.failures.len())
        header.append(count_text.as_str())
        count_text.release()
        header.append(")")
        io.print_err_line(header.as_str())
        header.release()
        var failure_index: ptr_uint = 0
        while failure_index < result.failures.len():
            let item = result.failures.get(failure_index) else:
                break
            var failure_line = string.String.create()
            failure_line.append("  ")
            failure_line.append(unsafe: read(item).as_str())
            io.print_err_line(failure_line.as_str())
            failure_line.release()
            failure_index += 1
        return 1

    let report = guard.build_report()
    if has_json:
        var json_text = guard_mod.render_report_json(report)
        json_text.push_byte(10)
        common_mod.write_text_required(json_resolved.as_str(), json_text.as_str())
        json_text.release()
        if not quiet:
            var wrote = string.String.create()
            wrote.append("wrote ")
            wrote.append(json_resolved.as_str())
            io.print_line(wrote.as_str())
            wrote.release()
    if not quiet:
        guard_mod.render_report(report, ptr_uint<-top)
    return 0
