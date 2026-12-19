## lsp_conformance — drive the native LSP (`mtc lsp`) over stdio and assert
## behavior against the LSP 3.18 specification.  Native port of
## Native LSP conformance harness: spec cases, framing and expectations.
##
## Usage (index 2 is the first option, as for the other mtc-tools commands):
##   mtc-tools lsp_conformance [--bin PATH] [--only PATTERN]
##                             [--timeout SEC] [--json OUT]
##
## Exit status: 0 when every selected case passes, 1 when any fails, 2 on usage.

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.json as json
import std.libc as libc
import common as common_mod
import lsp_conformance_support as sup
import lsp_conformance_cases as cases_mod


type SignalHandler = fn(signum: int) -> void


external function signal(signum: int, handler: SignalHandler) -> SignalHandler


function ignore_sigpipe(signum: int) -> void:
    pass


function print_usage() -> void:
    io.print_line("usage: lsp_conformance [--bin PATH] [--only PATTERN]")
    io.print_line("                       [--timeout SEC] [--json OUT]")


function parse_seconds(value: str) -> double:
    return libc.parse_double_to_end(value, null)


function is_executable_file(path: str) -> bool:
    if not fs.is_file(path):
        return false
    match fs.metadata(path):
        Result.success as payload:
            let metadata = payload.value
            return metadata.is_file() and (metadata.mode & 73) != 0
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function remove_tree_if_present(path: str) -> void:
    if fs.exists(path):
        match fs.remove_tree(path):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass


function make_case_dir_name(name: str) -> string.String:
    var raw_name = string.String.from_str(name)
    let replaced = raw_name.replace("/", "-")
    raw_name.release()
    return replaced


function report_passed(report: sup.CaseReport) -> bool:
    return report.failures.len() == 0 and report.error.is_none()


function round_one_decimal(value: double) -> double:
    let tenths = int<-(value * 10.0 + 0.5)
    return double<-tenths / 10.0


function last_three_stripped(raw: str) -> string.String:
    if raw.len == 0:
        return string.String.create()
    var newlines: ptr_uint = 0
    var index: ptr_uint = 0
    while index < raw.len:
        if raw.byte_at(index) == 10:
            newlines += 1
        index += 1
    var total_lines = newlines
    if raw.len > 0 and raw.byte_at(raw.len - 1) != 10:
        total_lines += 1
    var skip: ptr_uint = 0
    if total_lines > 3:
        skip = total_lines - 3
    var start: ptr_uint = 0
    if skip > 0:
        var seen: ptr_uint = 0
        index = 0
        while index < raw.len and seen < skip:
            if raw.byte_at(index) == 10:
                seen += 1
            index += 1
        start = index
    let tail = unsafe: str(data = raw.data + start, len = raw.len - start)
    let trimmed = tail.trim_ascii_whitespace()
    var result_text = trimmed
    if trimmed.len > 500:
        result_text = unsafe: str(data = trimmed.data, len = 500)
    return string.String.from_str(result_text)


function append_plain_line(prefix: str, value: str) -> void:
    var line = string.String.create()
    line.append(prefix)
    line.append(value)
    io.print_line(line.as_str())
    line.release()


function append_stderr_lines(array: ptr[json.Array], raw: str) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < raw.len:
        if raw.byte_at(index) == 10:
            let line = raw.slice(start, index + 1 - start)
            unsafe:
                read(array).push(json.string_from_str(line))
            start = index + 1
        index += 1
    if start < raw.len:
        let line = raw.slice(start, raw.len - start)
        unsafe:
            read(array).push(json.string_from_str(line))


function build_report_payload(
    bin_path: str,
    passed: ptr_uint,
    failed: ptr_uint,
    total: ptr_uint,
    reports: ref[vec.Vec[sup.CaseReport]],
) -> json.Value:
    var root_value = json.create_object_value()
    let root_object = root_value.object_value else:
        fatal(c"lsp_conformance missing root object")
    unsafe:
        read(root_object).set("bin", json.string_from_str(bin_path))
        read(root_object).set("passed", json.number_value(double<-passed))
        read(root_object).set("failed", json.number_value(double<-failed))
        read(root_object).set("total", json.number_value(double<-total))
    var cases_value = json.create_array_value()
    let cases_array = cases_value.array_value else:
        fatal(c"lsp_conformance missing cases array")
    var index: ptr_uint = 0
    while index < reports.len():
        let report_ptr = reports.get(index) else:
            break
        let report = unsafe: read(report_ptr)
        var row_value = json.create_object_value()
        let row_object = row_value.object_value else:
            fatal(c"lsp_conformance missing case object")
        var failures_value = json.create_array_value()
        let failures_array = failures_value.array_value else:
            fatal(c"lsp_conformance missing failures array")
        var failure_index: ptr_uint = 0
        while failure_index < report.failures.len():
            let failure_ptr = report.failures.get(failure_index) else:
                break
            unsafe:
                let failure_text = read(failure_ptr)
                read(failures_array).push(json.string_from_str(failure_text.as_str()))
            failure_index += 1
        var stderr_value = json.create_array_value()
        let stderr_array = stderr_value.array_value else:
            fatal(c"lsp_conformance missing stderr array")
        append_stderr_lines(stderr_array, report.stderr_text.as_str())
        unsafe:
            read(row_object).set("name", json.string_from_str(report.name.as_str()))
            read(row_object).set("passed", json.boolean_value(report_passed(report)))
            read(row_object).set("failures", failures_value)
            match report.error:
                Option.some as error_payload:
                    read(row_object).set("error", json.string_from_str(error_payload.value.as_str()))
                Option.none:
                    read(row_object).set("error", json.null_value())
            read(row_object).set("stderr", stderr_value)
            read(row_object).set("duration_ms", json.number_value(round_one_decimal(report.duration_ms)))
            read(cases_array).push(row_value)
        index += 1
    unsafe:
        read(root_object).set("cases", cases_value)
    return root_value


function release_reports(reports: ref[vec.Vec[sup.CaseReport]]) -> void:
    var index: ptr_uint = 0
    while index < reports.len():
        let report_ptr = reports.get(index) else:
            break
        unsafe:
            var report = read(report_ptr)
            report.name.release()
            report.stderr_text.release()
            var failure_index: ptr_uint = 0
            while failure_index < report.failures.len():
                let failure_ptr = report.failures.get(failure_index) else:
                    break
                var failure_text = read(failure_ptr)
                failure_text.release()
                failure_index += 1
            report.failures.release()
            match report.error:
                Option.some as error_payload:
                    var error_text = error_payload.value
                    error_text.release()
                Option.none:
                    pass
        index += 1
    reports.release()


function run_one_case(
    index: ptr_uint,
    bin_path: str,
    server_root: str,
    work_root: str,
    timeout_seconds: double,
) -> sup.CaseReport:
    let name_text = cases_mod.case_name_at(index)
    var report = sup.CaseReport(
        name = string.String.from_str(name_text),
        failures = vec.Vec[string.String].create(),
        error = Option[string.String].none,
        stderr_text = string.String.create(),
        duration_ms = 0.0,
    )
    var dir_name = make_case_dir_name(name_text)
    var case_root = path_ops.join(work_root, dir_name.as_str())
    dir_name.release()
    remove_tree_if_present(case_root.as_str())
    match fs.create_directories(case_root.as_str()):
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("cannot create case root: ")
            message.append(error.message.as_str())
            error.release()
            report.error = Option[string.String].some(value = message)
            case_root.release()
            return report
        Result.success:
            pass

    var ctx = sup.case_context_create(case_root.as_str())
    let started_ms = sup.monotonic_ms()
    var client = sup.lsp_client_create(bin_path, server_root, timeout_seconds)
    match client.start_error:
        Option.some as start_failure:
            var message = string.String.create()
            message.append(start_failure.value.as_str())
            report.error = Option[string.String].some(value = message)
        Option.none:
            cases_mod.run_case_at(index, ref_of(ctx), ref_of(client))

    sup.lsp_client_stop(ref_of(client))
    report.duration_ms = sup.monotonic_ms() - started_ms
    if client.stderr_text.len > 0:
        report.stderr_text = string.String.from_str(client.stderr_text.as_str())
    report.failures = ctx.failures
    ctx.failures = vec.Vec[string.String].create()
    sup.ctx_release(ref_of(ctx))
    sup.lsp_client_release(ref_of(client))
    case_root.release()
    return report


public function run(args: span[str]) -> int:
    let _ = signal(13, ignore_sigpipe)
    var bin_arg = ""
    var only = ""
    var timeout_seconds = sup.DEFAULT_TIMEOUT_SECONDS
    var json_out = ""
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--bin":
            if index >= args.len:
                io.print_err_line("lsp_conformance: missing value for --bin")
                return 2
            bin_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--only":
            if index >= args.len:
                io.print_err_line("lsp_conformance: missing value for --only")
                return 2
            only = unsafe: read(args.data + index)
            index += 1
        else if argument == "--timeout":
            if index >= args.len:
                io.print_err_line("lsp_conformance: missing value for --timeout")
                return 2
            timeout_seconds = parse_seconds(unsafe: read(args.data + index))
            index += 1
        else if argument == "--json":
            if index >= args.len:
                io.print_err_line("lsp_conformance: missing value for --json")
                return 2
            json_out = unsafe: read(args.data + index)
            index += 1
        else if argument == "-h" or argument == "--help":
            print_usage()
            return 0
        else:
            var warning = string.String.create()
            warning.append("lsp_conformance: unknown option ")
            warning.append(argument)
            io.print_err_line(warning.as_str())
            warning.release()
            print_usage()
            return 2

    var root = common_mod.repo_root()
    defer: root.release()
    var bin_path = string.String.create()
    if bin_arg.len == 0:
        let default_path = path_ops.join(root.as_str(), "build/stage2/mtc")
        bin_path = default_path
    else:
        bin_path = common_mod.resolve_path(root.as_str(), bin_arg)
    if not is_executable_file(bin_path.as_str()):
        var message = string.String.create()
        message.append("lsp_conformance: no executable at ")
        message.append(bin_path.as_str())
        io.print_err_line(message.as_str())
        message.release()
        bin_path.release()
        return 2
    let status = run_with_bin(root.as_str(), bin_path.as_str(), bin_arg, only, timeout_seconds, json_out)
    bin_path.release()
    return status


function run_with_bin(
    root: str,
    bin_path: str,
    bin_arg: str,
    only: str,
    timeout_seconds: double,
    json_out: str,
) -> int:
    var work_root = path_ops.join(root, sup.WORK_ROOT_RELATIVE)
    defer: work_root.release()
    remove_tree_if_present(work_root.as_str())
    match fs.create_directories(work_root.as_str()):
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("lsp_conformance: cannot create work root: ")
            message.append(error.message.as_str())
            error.release()
            io.print_err_line(message.as_str())
            message.release()
            return 2
        Result.success:
            pass

    var selected = vec.Vec[ptr_uint].create()
    defer: selected.release()
    var index: ptr_uint = 0
    while index < cases_mod.case_count():
        let name_text = cases_mod.case_name_at(index)
        if only.len == 0 or name_text.contains_substring(only):
            selected.push(index)
        index += 1
    if selected.len() == 0:
        var message = string.String.create()
        message.append("lsp_conformance: no cases match ")
        sup.append_json_string(ref_of(message), only)
        io.print_err_line(message.as_str())
        message.release()
        return 2

    var reports = vec.Vec[sup.CaseReport].create()
    var selected_index: ptr_uint = 0
    while selected_index < selected.len():
        let case_index_ptr = selected.get(selected_index) else:
            break
        let case_index = unsafe: read(case_index_ptr)
        reports.push(run_one_case(case_index, bin_path, root, work_root.as_str(), timeout_seconds))
        selected_index += 1

    var passed_count: ptr_uint = 0
    var failed_count: ptr_uint = 0
    var report_index: ptr_uint = 0
    while report_index < reports.len():
        let report_ptr = reports.get(report_index) else:
            break
        let report = unsafe: read(report_ptr)
        if report_passed(report):
            passed_count += 1
            append_plain_line("ok    ", report.name.as_str())
        else:
            failed_count += 1
            append_plain_line("FAIL  ", report.name.as_str())
            var failure_index: ptr_uint = 0
            while failure_index < report.failures.len():
                let failure_ptr = report.failures.get(failure_index) else:
                    break
                let failure_text = unsafe: read(failure_ptr)
                append_plain_line("        ", failure_text.as_str())
                failure_index += 1
            match report.error:
                Option.some as error_payload:
                    append_plain_line("        ", error_payload.value.as_str())
                Option.none:
                    pass
            if report.stderr_text.len > 0:
                var summary = last_three_stripped(report.stderr_text.as_str())
                var line = string.String.create()
                line.append("        server stderr: ")
                line.append(summary.as_str())
                io.print_line(line.as_str())
                line.release()
                summary.release()
        report_index += 1

    io.print_line("")
    var summary = string.String.create()
    summary.append("lsp conformance: ")
    summary.append_format(f"#{passed_count}")
    summary.append(" passed, ")
    summary.append_format(f"#{failed_count}")
    summary.append(" failed (")
    summary.append_format(f"#{reports.len()}")
    summary.append(" cases)")
    io.print_line(summary.as_str())
    summary.release()

    var status: int = if failed_count == 0: 0 else: 1
    if json_out.len > 0:
        var payload = build_report_payload(
            if bin_arg.len > 0: bin_arg else: bin_path,
            passed_count,
            failed_count,
            reports.len(),
            ref_of(reports),
        )
        match json.render_pretty(payload):
            Result.success as rendered:
                var content = rendered.value
                var json_path = common_mod.resolve_path(root, json_out)
                common_mod.write_text_required(json_path.as_str(), content.as_str())
                json_path.release()
                content.release()
            Result.failure as failure:
                var error = failure.error
                var message = string.String.create()
                message.append("lsp_conformance: cannot render report: ")
                message.append(error.message.as_str())
                error.release()
                io.print_err_line(message.as_str())
                message.release()
        json.release_value(payload)
        var wrote = string.String.create()
        wrote.append("wrote ")
        wrote.append(json_out)
        io.print_line(wrote.as_str())
        wrote.release()
        # Ruby writes the JSON after the summary and prints the path.
    release_reports(ref_of(reports))
    return status
