## Shared JSON output helpers and diagnostic model for the query/context/
## impact/verify commands.

import std.env as env
import std.string as string
import std.vec as vec
import std.stdio as stdio

import mtc.cli_help as cli_help
import mtc.inspect.context as inspect_ctx
import mtc.loader.path_resolver as resolver
import mtc.inspect.json as inspect_json
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public struct Diagnostic:
    path: string.String
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint
    severity: string.String
    code: string.String
    message: string.String


extending Diagnostic:
    public editable function release() -> void:
        this.path.release()
        this.severity.release()
        this.code.release()
        this.message.release()


public function create_diagnostic(
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    length: ptr_uint,
    severity: str,
    code: str,
    message: str,
) -> Diagnostic:
    return Diagnostic(
        path = string.String.from_str(path),
        line = line,
        column = column,
        length = length,
        severity = string.String.from_str(severity),
        code = string.String.from_str(code),
        message = string.String.from_str(message),
    )


public function release_diagnostics(items: ref[vec.Vec[Diagnostic]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


public function collect_program_diagnostics(
    snapshot: ref[snapshot_mod.Snapshot],
    items: ref[vec.Vec[Diagnostic]],
) -> void:
    var index: ptr_uint = 0
    while index < snapshot.program.diagnostics.len():
        let diag_ptr = snapshot.program.diagnostics.get(index) else:
            break
        index += 1
        let diag = unsafe: read(diag_ptr)
        if not diag.severity.equal("error") and not diag.severity.equal("warning"):
            continue
        var relative = inspect_ctx.relative_path_text(
            diag.path.as_str(), snapshot.path_root.as_str(),
        )
        defer: relative.release()
        var sanitized = sanitize_host_paths(diag.message.as_str(), snapshot.path_root.as_str())
        defer: sanitized.release()
        items.push(create_diagnostic(
            relative.as_str(), diag.line, diag.column, diag.length,
            diag.severity, diag.code, sanitized.as_str(),
        ))


function compiler_commit() -> string.String:
    match env.get("MT_LANG_COMMIT"):
        Option.some as configured:
            let trimmed = configured.value.trim_ascii_whitespace()
            if trimmed.len > 0:
                return string.String.from_str(trimmed)
        Option.none:
            pass
    return string.String.from_str("unknown")


public function write_compiler_object(
    output: ref[string.String],
    target: str,
) -> void:
    var commit = compiler_commit()
    defer: commit.release()
    output.append("{\"version\":")
    inspect_json.value_string(output, cli_help.VERSION)
    output.append(",\"commit\":")
    inspect_json.value_string(output, commit.as_str())
    output.append(",\"target\":")
    inspect_json.value_string(output, target)
    output.push_byte(125)


function write_optional_string(
    output: ref[string.String],
    first: ref[bool],
    key_name: str,
    value: Option[string.String],
) -> void:
    match value:
        Option.some as text:
            inspect_json.key_string(output, first, key_name, text.value.as_str())
        Option.none:
            inspect_json.key_null(output, first, key_name)


function platform_text(platform: resolver.Platform) -> str:
    match platform:
        resolver.Platform.windows:
            return "windows"
        resolver.Platform.wasm:
            return "wasm"
        resolver.Platform.android:
            return "android"
        resolver.Platform.linux:
            return "linux"
        _:
            return "linux"


public function write_scope_object(
    output: ref[string.String],
    snapshot: ref[snapshot_mod.Snapshot],
) -> void:
    output.push_byte(123)
    var first = true
    write_optional_string(output, ref_of(first), "package", snapshot.package_name)
    inspect_json.key_string(output, ref_of(first), "package_kind", snapshot.package_kind)
    if snapshot.entry_rel.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "entry", snapshot.entry_rel.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "entry")
    inspect_json.key_string(output, ref_of(first), "root_module", snapshot.root_module.as_str())
    write_optional_string(output, ref_of(first), "source_root", snapshot.source_root_rel)
    inspect_json.key_string(output, ref_of(first), "platform", platform_text(snapshot.platform))
    inspect_json.key_string(output, ref_of(first), "target", snapshot.target_label.as_str())
    inspect_json.key(output, ref_of(first), "dependencies")
    output.push_byte(91)
    var di: ptr_uint = 0
    while di < snapshot.dependency_modules.len():
        if di > 0:
            output.push_byte(44)
        let item = snapshot.dependency_modules.get(di) else:
            break
        inspect_json.value_string(output, unsafe: read(item).as_str())
        di += 1
    output.push_byte(93)
    output.push_byte(125)


## Start the one canonical JSON document.  Callers append operation members with
## a fresh `first = false` ref and terminate through `close_document`.
public function begin_document(
    output: ref[string.String],
    schema: str,
    ok: bool,
    complete: bool,
    snapshot: ref[snapshot_mod.Snapshot],
) -> void:
    output.append("{\"schema\":")
    inspect_json.value_string(output, schema)
    output.append(",\"ok\":")
    inspect_json.value_bool(output, ok)
    output.append(",\"complete\":")
    inspect_json.value_bool(output, complete)
    output.append(",\"compiler\":")
    write_compiler_object(output, snapshot.target_label.as_str())
    output.append(",\"scope\":")
    write_scope_object(output, snapshot)


public function close_document(
    output: ref[string.String],
    diagnostics: vec.Vec[Diagnostic],
) -> void:
    output.append(",\"diagnostics\":")
    write_diagnostics_array(output, diagnostics)
    output.push_byte(125)


public function write_diagnostics_array(
    output: ref[string.String],
    items: vec.Vec[Diagnostic],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < items.len():
        if index > 0:
            output.push_byte(44)
        let item = items.get(index) else:
            break
        write_diagnostic_object(output, unsafe: read(item))
        index += 1
    output.push_byte(93)


public function write_diagnostic_object(
    output: ref[string.String],
    diagnostic: Diagnostic,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "path", diagnostic.path.as_str())
    inspect_json.key_int(output, ref_of(first), "line", int<-diagnostic.line)
    inspect_json.key_int(output, ref_of(first), "column", int<-diagnostic.column)
    inspect_json.key_int(output, ref_of(first), "length", int<-diagnostic.length)
    inspect_json.key_string(output, ref_of(first), "severity", diagnostic.severity.as_str())
    inspect_json.key_string(output, ref_of(first), "code", diagnostic.code.as_str())
    inspect_json.key_string(output, ref_of(first), "message", diagnostic.message.as_str())
    output.push_byte(125)


function write_range_fields(
    output: ref[string.String],
    start_line: ptr_uint,
    start_column: ptr_uint,
    start_offset: ptr_uint,
    end_line: ptr_uint,
    end_column: ptr_uint,
    end_offset: ptr_uint,
) -> void:
    output.append("{\"start\":{\"line\":")
    inspect_json.value_uint(output, start_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, start_column)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, start_offset)
    output.append("},\"end\":{\"line\":")
    inspect_json.value_uint(output, end_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, end_column)
    output.append(",\"offset\":")
    inspect_json.value_uint(output, end_offset)
    output.append("}}")


public function write_symbol_object(
    output: ref[string.String],
    symbol: symbols.Symbol,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "qualified_name", symbol.qualified_name.as_str())
    inspect_json.key_string(output, ref_of(first), "name", symbol.name.as_str())
    inspect_json.key_string(output, ref_of(first), "kind", symbol.kind)
    inspect_json.key_string(output, ref_of(first), "module", symbol.module_name.as_str())
    if symbol.parent.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "parent", symbol.parent.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "parent")
    if symbol.owner_type.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "owner_type", symbol.owner_type.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "owner_type")
    inspect_json.key_string(output, ref_of(first), "path", symbol.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    write_range_fields(
        output, symbol.line, symbol.column, symbol.start_offset,
        symbol.end_line, symbol.end_column, symbol.end_offset,
    )
    inspect_json.key_string(output, ref_of(first), "signature", symbol.signature.as_str())
    inspect_json.key_string(output, ref_of(first), "doc", symbol.doc.as_str())
    inspect_json.key_string(
        output, ref_of(first), "visibility",
        if symbol.is_public: "public" else: "private",
    )
    inspect_json.key_bool(output, ref_of(first), "external", symbol.is_external)
    inspect_json.key_bool(output, ref_of(first), "is_test", symbol.is_test)
    inspect_json.key_bool(output, ref_of(first), "has_body", symbol.has_body)
    output.push_byte(125)


public function write_symbol_candidate(
    output: ref[string.String],
    symbol: symbols.Symbol,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "qualified_name", symbol.qualified_name.as_str())
    inspect_json.key_string(output, ref_of(first), "name", symbol.name.as_str())
    inspect_json.key_string(output, ref_of(first), "kind", symbol.kind)
    inspect_json.key_string(output, ref_of(first), "module", symbol.module_name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", symbol.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    write_range_fields(
        output, symbol.line, symbol.column, symbol.start_offset,
        symbol.end_line, symbol.end_column, symbol.end_offset,
    )
    inspect_json.key_string(output, ref_of(first), "signature", symbol.signature.as_str())
    inspect_json.key_bool(output, ref_of(first), "external", symbol.is_external)
    output.push_byte(125)


public function write_edge_range(output: ref[string.String], edge: symbols.Edge) -> void:
    let start_line = if edge.line > 0: edge.line else: 1
    let start_column = if edge.line > 0: edge.column else: 1
    let start_offset = edge.start_offset
    let end_offset = if edge.end_offset >= edge.start_offset: edge.end_offset else: edge.start_offset
    let width = end_offset - start_offset
    write_range_fields(
        output, start_line, start_column, start_offset,
        start_line, start_column + width, end_offset,
    )


public function write_edge_object(
    output: ref[string.String],
    edge: symbols.Edge,
) -> void:
    output.push_byte(123)
    var first = true
    if edge.source.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "from", edge.source.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "from")
    if edge.target.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "to", edge.target.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "to")
    inspect_json.key_string(output, ref_of(first), "kind", edge.kind)
    inspect_json.key_string(output, ref_of(first), "certainty", edge.certainty)
    inspect_json.key_string(output, ref_of(first), "reason", edge.reason)
    inspect_json.key_string(output, ref_of(first), "module", edge.module_name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", edge.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    write_edge_range(output, edge)
    output.push_byte(125)


public function write_candidates_prefix(
    output: ref[string.String],
    facts: ref[symbols.FactSet],
    candidates: vec.Vec[ptr_uint],
    limit: ptr_uint,
) -> void:
    output.push_byte(91)
    let shown = if limit < candidates.len(): limit else: candidates.len()
    var index: ptr_uint = 0
    while index < shown:
        if index > 0:
            output.push_byte(44)
        let item = candidates.get(index) else:
            break
        let idx = unsafe: read(item)
        let sym_ptr = facts.symbols.get(idx) else:
            index += 1
            continue
        write_symbol_candidate(output, unsafe: read(sym_ptr))
        index += 1
    output.push_byte(93)


public function write_candidates_array(
    output: ref[string.String],
    facts: ref[symbols.FactSet],
    candidates: vec.Vec[ptr_uint],
) -> void:
    write_candidates_prefix(output, facts, candidates, candidates.len())


## Length of the longest valid UTF-8 prefix of `text` that fits in
## `max_bytes` bytes.  When the byte at the cut is a continuation byte, the
## length backs up to the start of that scalar instead of splitting it.
public function utf8_prefix_length(text: str, max_bytes: ptr_uint) -> ptr_uint:
    if max_bytes >= text.len:
        return text.len
    if max_bytes == 0:
        return 0
    var end = max_bytes
    while end > 0 and (text.byte_at(end) & 192) == 128:
        end -= 1
    return end


## Return the longest valid UTF-8 prefix of `text` within `max_bytes`.
public function utf8_safe_prefix(text: str, max_bytes: ptr_uint) -> str:
    let end = utf8_prefix_length(text, max_bytes)
    if end == text.len:
        return text
    return text.slice(0, end)


## Append as much of `text` as fits within the total `max_bytes` cap of
## `output`, never splitting a UTF-8 scalar.  Returns true when any bytes of
## `text` were omitted.
public function append_utf8_prefix(
    output: ref[string.String],
    text: str,
    max_bytes: ptr_uint,
) -> bool:
    if text.len == 0:
        return false
    if output.len >= max_bytes:
        return true
    let room = max_bytes - output.len
    if text.len <= room:
        output.append(text)
        return false
    let end = utf8_prefix_length(text, room)
    if end > 0:
        output.append(text.slice(0, end))
    return true


## Truncate `text` to at most `max_bytes` UTF-8 bytes, including the three
## ASCII dots appended when truncation occurs, without splitting a scalar.
public function truncate_utf8_with_ellipsis(text: str, max_bytes: ptr_uint) -> string.String:
    if text.len <= max_bytes:
        return string.String.from_str(text)
    let suffix_len: ptr_uint = 3
    if max_bytes <= suffix_len:
        return string.String.from_str(utf8_safe_prefix(text, max_bytes))
    let prefix_len = utf8_prefix_length(text, max_bytes - suffix_len)
    var result = string.String.create()
    if prefix_len > 0:
        result.append(text.slice(0, prefix_len))
    result.append("...")
    return result


public function print_json_line(json_text: str) -> void:
    stdio.print_format(c"%.*s\n", int<-json_text.len, json_text.data)


## Minimal one-object JSON failure envelope for failures that occur before a
## Snapshot exists (bad project path, invalid base, missing tool).
public function write_bare_failure_document(
    output: ref[string.String],
    schema: str,
    target: str,
    code: str,
    message: str,
) -> void:
    output.append("{\"schema\":")
    inspect_json.value_string(output, schema)
    output.append(",\"ok\":false,\"complete\":false,\"compiler\":")
    write_compiler_object(output, target)
    output.append(",\"scope\":{\"package\":null,\"package_kind\":\"none\",\"entry\":null,\"root_module\":\"\",\"target\":")
    inspect_json.value_string(output, target)
    output.append("},\"diagnostics\":[{")
    var first = true
    inspect_json.key_string(output, ref_of(first), "path", "")
    inspect_json.key_int(output, ref_of(first), "line", 0)
    inspect_json.key_int(output, ref_of(first), "column", 0)
    inspect_json.key_int(output, ref_of(first), "length", 0)
    inspect_json.key_string(output, ref_of(first), "severity", "error")
    inspect_json.key_string(output, ref_of(first), "code", code)
    inspect_json.key_string(output, ref_of(first), "message", message)
    output.append("}]}")


## Replace host root prefixes in error/diagnostic text with relative markers.
public function sanitize_host_paths(text: str, root: str) -> string.String:
    var result = string.String.create()
    if root.len == 0:
        result.append(text)
        return result
    var root_slash = string.String.create()
    defer: root_slash.release()
    root_slash.append(root)
    root_slash.push_byte(47)
    var index: ptr_uint = 0
    while index < text.len:
        if index + root_slash.len <= text.len and text.slice(index, root_slash.len).equal(root_slash.as_str()):
            index += root_slash.len()
            continue
        if index + root.len <= text.len and text.slice(index, root.len).equal(root):
            result.push_byte(46)
            index += root.len
            continue
        result.push_byte(text.byte_at(index))
        index += 1
    return result


## Snapshot-aware one-object failure envelope (scope + compiler preserved).
public function write_snapshot_failure_document(
    output: ref[string.String],
    schema: str,
    snapshot: ref[snapshot_mod.Snapshot],
    code: str,
    message: str,
) -> void:
    var diagnostics = vec.Vec[Diagnostic].create()
    defer: release_diagnostics(ref_of(diagnostics))
    diagnostics.push(create_diagnostic("", 0, 0, 0, "error", code, message))
    begin_document(output, schema, false, false, snapshot)
    close_document(output, diagnostics)


public function close_document_empty(output: ref[string.String]) -> void:
    output.append(",\"diagnostics\":[]}")


public function print_text_line(text: str) -> void:
    stdio.print_format(c"%.*s\n", int<-text.len, text.data)


public function write_symbol_range_fields(
    output: ref[string.String],
    symbol: symbols.Symbol,
) -> void:
    write_range_fields(
        output, symbol.line, symbol.column, symbol.start_offset,
        symbol.end_line, symbol.end_column, symbol.end_offset,
    )


public function write_edge_brief(
    output: ref[string.String],
    edge: symbols.Edge,
) -> void:
    output.push_byte(123)
    var first = true
    if edge.source.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "from", edge.source.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "from")
    if edge.target.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "to", edge.target.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "to")
    inspect_json.key_string(output, ref_of(first), "kind", edge.kind)
    inspect_json.key_string(output, ref_of(first), "certainty", edge.certainty)
    inspect_json.key_string(output, ref_of(first), "reason", edge.reason)
    inspect_json.key_string(output, ref_of(first), "path", edge.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    write_edge_range(output, edge)
    output.push_byte(125)
