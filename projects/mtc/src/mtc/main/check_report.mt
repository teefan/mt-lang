## Machine-readable `mtc check --format json` diagnostics.
##
## The human path prints each diagnostic as it is produced; JSON mode appends
## semantic, lint, and lowering diagnostics here and emits one document after
## every source has been processed.

import std.stdio as stdio
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.loader.module_loader as loader

public struct CheckDiagnostic:
    path: string.String
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint
    severity: string.String
    code: string.String
    message: string.String

public struct CheckReport:
    diagnostics: vec.Vec[CheckDiagnostic]
    errors: ptr_uint
    warnings: ptr_uint
    notes: ptr_uint


public function create() -> CheckReport:
    return CheckReport(
        diagnostics = vec.Vec[CheckDiagnostic].create(),
        errors = 0,
        warnings = 0,
        notes = 0,
    )


public function release(report: ref[CheckReport]) -> void:
    var index: ptr_uint = 0
    while index < report.diagnostics.len():
        let entry = report.diagnostics.get(index) else:
            break
        unsafe:
            var diagnostic = read(entry)
            diagnostic.path.release()
            diagnostic.severity.release()
            diagnostic.code.release()
            diagnostic.message.release()
        index += 1
    report.diagnostics.release()


public function append(
    report: ref[CheckReport],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
    severity: str,
    code: str,
    message: str,
) -> void:
    report.diagnostics.push(CheckDiagnostic(
        path = string.String.from_str(path),
        line = line,
        column = column,
        length = length,
        severity = string.String.from_str(severity),
        code = string.String.from_str(code),
        message = string.String.from_str(message),
    ))
    if severity.equal("error"):
        report.errors += 1
    else if severity.equal("warning"):
        report.warnings += 1
    else:
        report.notes += 1


## Append a checked program's diagnostics using the same severity policy as the
## human renderer: a non-warning diagnostic is an error, and only the first
## error per path is kept (the loader stops that file at its first error).
public function append_program(program: ref[loader.Program], report: ref[CheckReport]) -> void:
    var seen_error_paths = vec.Vec[str].create()
    defer: seen_error_paths.release()
    var index: ptr_uint = 0
    while index < program.diagnostics.len():
        let entry = program.diagnostics.get(index) else:
            break
        unsafe:
            let diagnostic = read(entry)
            let severity = if diagnostic.severity == "warning": "warning" else: "error"
            if severity == "error":
                var seen = false
                var si: ptr_uint = 0
                while si < seen_error_paths.len():
                    let path = seen_error_paths.get(si) else:
                        break
                    if unsafe: read(path).equal(diagnostic.path.as_str()):
                        seen = true
                        break
                    si += 1
                if seen:
                    index += 1
                    continue
                seen_error_paths.push(diagnostic.path.as_str())
            append(
                report,
                diagnostic.path.as_str(),
                diagnostic.line,
                diagnostic.column,
                diagnostic.length,
                severity,
                diagnostic.code,
                diagnostic.message.as_str(),
            )
        index += 1


public function is_ok(report: ref[CheckReport], warnings_as_errors: bool) -> bool:
    if report.errors > 0:
        return false
    if warnings_as_errors and report.warnings > 0:
        return false
    return true


public function emit_json(report: ref[CheckReport], files: ptr_uint, warnings_as_errors: bool) -> void:
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"schema\":\"mtc.check.v1\",\"version\":")
    append_json_string(ref_of(buffer), cli_help.VERSION)
    buffer.append(",\"ok\":")
    if is_ok(report, warnings_as_errors):
        buffer.append("true")
    else:
        buffer.append("false")
    buffer.append(",\"files\":")
    buffer.append_format(f"#{files}")
    buffer.append(",\"summary\":{\"errors\":")
    buffer.append_format(f"#{report.errors}")
    buffer.append(",\"warnings\":")
    buffer.append_format(f"#{report.warnings}")
    buffer.append(",\"notes\":")
    buffer.append_format(f"#{report.notes}")
    buffer.append("},\"diagnostics\":[")
    var index: ptr_uint = 0
    while index < report.diagnostics.len():
        let entry = report.diagnostics.get(index) else:
            break
        let diagnostic = unsafe: read(entry)
        if index > 0:
            buffer.push_byte(',')
        buffer.append("{\"path\":")
        append_json_string(ref_of(buffer), diagnostic.path.as_str())
        buffer.append(",\"line\":")
        buffer.append_format(f"#{diagnostic.line}")
        buffer.append(",\"column\":")
        buffer.append_format(f"#{diagnostic.column}")
        buffer.append(",\"length\":")
        buffer.append_format(f"#{diagnostic.length}")
        buffer.append(",\"severity\":")
        append_json_string(ref_of(buffer), diagnostic.severity.as_str())
        buffer.append(",\"code\":")
        append_json_string(ref_of(buffer), diagnostic.code.as_str())
        buffer.append(",\"message\":")
        append_json_string(ref_of(buffer), diagnostic.message.as_str())
        buffer.push_byte('}')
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
