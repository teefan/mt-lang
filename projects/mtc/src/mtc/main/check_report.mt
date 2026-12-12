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
    var source_files = vec.Vec[string.String].create()
    defer: source_files.release()
    var reported_source_files = vec.Vec[bool].create()
    defer: reported_source_files.release()
    append_program_seen(program, report, ref_of(source_files), ref_of(reported_source_files))


## `append_program` with the error state shared across the files of one
## `check`.  A module imported by several operands is analysed once per root;
## the first error for an operand file is kept and later roots skip it.
public function append_program_seen(
    program: ref[loader.Program],
    report: ref[CheckReport],
    source_files: ref[vec.Vec[string.String]],
    reported_source_files: ref[vec.Vec[bool]],
) -> void:
    var local_seen = vec.Vec[str].create()
    defer: local_seen.release()
    var index: ptr_uint = 0
    while index < program.diagnostics.len():
        let entry = program.diagnostics.get(index) else:
            break
        unsafe:
            let diagnostic = read(entry)
            let severity = if diagnostic.severity == "warning": "warning" else: "error"
            if severity == "error":
                if not error_path_is_new(
                    ref_of(local_seen),
                    source_files,
                    reported_source_files,
                    diagnostic.path.as_str(),
                ):
                    index += 1
                    continue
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


## True when `path` has not produced an error yet.  The per-program set stops a
## second error for the same path inside one analysis; the operand-file flags
## stop a module imported by an earlier root from reporting again.  Only paths
## that are themselves operands are tracked across files, so the shared state is
## a bool per operand and needs no allocation while a file's heap region is
## active.
public function error_path_is_new(
    local_seen: ref[vec.Vec[str]],
    source_files: ref[vec.Vec[string.String]],
    reported_source_files: ref[vec.Vec[bool]],
    path: str,
) -> bool:
    var index: ptr_uint = 0
    while index < local_seen.len():
        let entry = local_seen.get(index) else:
            break
        if unsafe: read(entry) == path:
            return false
        index += 1
    local_seen.push(path)
    var file_index: ptr_uint = 0
    while file_index < source_files.len():
        let file = source_files.get(file_index) else:
            break
        if unsafe: read(file).as_str() == path:
            let flag = reported_source_files.get(file_index) else:
                return true
            if unsafe: read(flag):
                return false
            unsafe: read(flag) = true
            return true
        file_index += 1
    return true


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
