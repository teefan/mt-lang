import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str as text
import std.vec as vec
import std.json as json
import std.parse as parse_mod
import std.fmt as fmt
import std.time as time_mod
import std.process as process_mod
import common as common_mod
import lsp_snapshot_json as jh
import lsp_snapshot_client as lsp_client
import lsp_snapshot_fixtures as fixtures


struct Paths:
    alpha: string.String
    beta: string.String
    holding: string.String
    flat: string.String
    main: string.String
    scratch: string.String
    containers: string.String
    generics: string.String
    helper: string.String
    user: string.String
    inlay: string.String
    reserved: string.String
    format_file: string.String
    imported: string.String
    package_manifest: string.String
    package_local: string.String
    package_user: string.String
    strings: string.String
    nested_types: string.String


struct Pos:
    line: int
    col: int


function release_paths(paths: ref[Paths]) -> void:
    paths.alpha.release()
    paths.beta.release()
    paths.holding.release()
    paths.flat.release()
    paths.main.release()
    paths.scratch.release()
    paths.containers.release()
    paths.generics.release()
    paths.helper.release()
    paths.user.release()
    paths.inlay.release()
    paths.reserved.release()
    paths.format_file.release()
    paths.imported.release()
    paths.package_manifest.release()
    paths.package_local.release()
    paths.package_user.release()
    paths.strings.release()
    paths.nested_types.release()


function path_to_uri(path: str) -> string.String:
    var result = string.String.with_capacity(path.len + 8)
    result.append("file://")
    var index: ptr_uint = 0
    while index < path.len:
        let value = path.byte_at(index)
        if value == 47:
            result.push_byte(47)
        else if ascii_uri_safe(value):
            result.push_byte(value)
        else:
            result.push_byte(37)
            result.push_byte(hex_upper(value >> 4))
            result.push_byte(hex_upper(value & 0x0F))
        index += 1
    return result


function hex_upper(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 55 + value


function ascii_uri_safe(value: ubyte) -> bool:
    if value >= 48 and value <= 57:
        return true
    if value >= 65 and value <= 90:
        return true
    if value >= 97 and value <= 122:
        return true
    return value == 45 or value == 46 or value == 95 or value == 126


function join_path(left: str, right: str) -> string.String:
    return path_ops.join(left, right)


function build_workspace(dir: str) -> Paths:
    var paths = Paths(
        alpha = path_ops.join(dir, "mod_alpha/lib.mt"),
        beta = path_ops.join(dir, "mod_beta/lib.mt"),
        holding = path_ops.join(dir, "mod_holding/lib.mt"),
        flat = path_ops.join(dir, "flat_mod.mt"),
        main = path_ops.join(dir, "main.mt"),
        scratch = path_ops.join(dir, "scratch.mt"),
        containers = path_ops.join(dir, "containers.mt"),
        generics = path_ops.join(dir, "generics.mt"),
        helper = path_ops.join(dir, "helper.mt"),
        user = path_ops.join(dir, "user.mt"),
        inlay = path_ops.join(dir, "inlay.mt"),
        reserved = path_ops.join(dir, "reserved.mt"),
        format_file = path_ops.join(dir, "format.mt"),
        imported = path_ops.join(dir, "imported.mt"),
        package_manifest = path_ops.join(dir, "pkg/package.toml"),
        package_local = path_ops.join(dir, "pkg/src/local_mod.mt"),
        package_user = path_ops.join(dir, "pkg/src/user.mt"),
        strings = path_ops.join(dir, "strings.mt"),
        nested_types = path_ops.join(dir, "nested_types.mt"),
    )
    common_mod.write_text_required(paths.alpha.as_str(), fixtures.ALPHA_SOURCE)
    common_mod.write_text_required(paths.beta.as_str(), fixtures.BETA_SOURCE)
    common_mod.write_text_required(paths.holding.as_str(), fixtures.HOLDING_SOURCE)
    common_mod.write_text_required(paths.flat.as_str(), fixtures.FLAT_SOURCE)
    common_mod.write_text_required(paths.main.as_str(), fixtures.MAIN_SOURCE)
    common_mod.write_text_required(
        paths.scratch.as_str(), "function scratch_fn() -> int:\n    return 1\n"
    )
    common_mod.write_text_required(paths.containers.as_str(), fixtures.CONTAINERS_SOURCE)
    common_mod.write_text_required(paths.generics.as_str(), fixtures.GENERICS_SOURCE)
    common_mod.write_text_required(paths.helper.as_str(), fixtures.HELPER_SOURCE)
    common_mod.write_text_required(paths.user.as_str(), fixtures.USER_SOURCE)
    common_mod.write_text_required(paths.inlay.as_str(), fixtures.INLAY_SOURCE)
    common_mod.write_text_required(paths.reserved.as_str(), fixtures.RESERVED_SOURCE)
    common_mod.write_text_required(paths.format_file.as_str(), fixtures.FORMAT_SOURCE)
    common_mod.write_text_required(paths.imported.as_str(), fixtures.IMPORTED_SOURCE)
    common_mod.write_text_required(paths.package_manifest.as_str(), fixtures.PACKAGE_MANIFEST)
    common_mod.write_text_required(paths.package_local.as_str(), fixtures.PACKAGE_LOCAL_SOURCE)
    common_mod.write_text_required(paths.package_user.as_str(), fixtures.PACKAGE_USER_SOURCE)
    common_mod.write_text_required(paths.strings.as_str(), fixtures.STR_METHOD_SOURCE)
    common_mod.write_text_required(paths.nested_types.as_str(), fixtures.NESTED_TYPES_SOURCE)
    var asset_path = path_ops.join(dir, "assets/file.txt")
    common_mod.write_text_required(asset_path.as_str(), "hello\n")
    asset_path.release()
    return paths


function find_pos(source: str, marker: str) -> Option[Pos]:
    var line_index: int = 0
    var line_start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= source.len:
        let at_end = index == source.len
        let at_newline = not at_end and source.byte_at(index) == 10
        if at_end or at_newline:
            let line_length = index - line_start
            let line = source.slice(line_start, line_length)
            match line.find_substring(marker):
                Option.some as column:
                    return Option[Pos].some(
                        value = Pos(line = line_index, col = int<-column.value)
                    )
                Option.none:
                    pass
            if at_end:
                break
            line_index += 1
            line_start = index + 1
        index += 1
    return Option[Pos].none


function fail_marker(client: ref[lsp_client.Client], marker: str) -> void:
    if client.failed:
        return
    client.failed = true
    client.failure.assign_format(f"RuntimeError: marker not found: #{marker}")


function resolve_pos(client: ref[lsp_client.Client], source: str, marker: str) -> Pos:
    match find_pos(source, marker):
        Option.some as payload:
            return payload.value
        Option.none:
            fail_marker(client, marker)
            return Pos(line = 0, col = 0)


function text_document_value(uri: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    jh.set_string(jh.object_ptr(document), "uri", uri)
    jh.set_value(object, "textDocument", document)
    return value


function position_value(line: int, character: int) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    jh.set_int(object, "line", line)
    jh.set_int(object, "character", character)
    return value


function position_params(uri: str, line: int, character: int) -> json.Value:
    var value = text_document_value(uri)
    let object = jh.object_ptr(value)
    jh.set_value(object, "position", position_value(line, character))
    return value


function range_value(start_line: int, start_character: int, end_line: int, end_character: int) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    jh.set_value(object, "start", position_value(start_line, start_character))
    jh.set_value(object, "end", position_value(end_line, end_character))
    return value


function set_member(params: json.Value, key: str, member: json.Value) -> void:
    if params.kind != json.ValueKind.object_:
        json.release_value(member)
        return
    let object = jh.value_as_object_ptr(params) else:
        json.release_value(member)
        return
    jh.set_value(object, key, member)


function add_string_member(params: json.Value, key: str, value: str) -> void:
    set_member(params, key, json.string_from_str(value))


function add_int_member(params: json.Value, key: str, value: int) -> void:
    set_member(params, key, json.number_value(double<-value))


function add_context_include(params: json.Value, include_declaration: bool) -> void:
    var context = jh.new_object()
    jh.set_bool(jh.object_ptr(context), "includeDeclaration", include_declaration)
    set_member(params, "context", context)


function at_params(
    client: ref[lsp_client.Client],
    main_uri: str,
    source: str,
    marker: str,
    off: int,
) -> json.Value:
    let pos = resolve_pos(client, source, marker)
    return position_params(main_uri, pos.line, pos.col + off)


function make_options() -> json.Value:
    var options = jh.new_object()
    let object = jh.object_ptr(options)
    jh.set_int(object, "tabSize", 4)
    jh.set_bool(object, "insertSpaces", true)
    return options


function formatting_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    set_member(value, "options", make_options())
    return value


function range_formatting_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    set_member(value, "range", range_value(10, 0, 12, 0))
    set_member(value, "options", make_options())
    return value


function on_type_formatting_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    set_member(value, "position", position_value(14, 0))
    add_string_member(value, "ch", "\n")
    set_member(value, "options", make_options())
    return value


function will_save_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    add_int_member(value, "reason", 1)
    return value


function inlay_hint_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    set_member(value, "range", range_value(0, 0, 40, 0))
    return value


function semantic_range_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    set_member(value, "range", range_value(0, 0, 40, 0))
    return value


function code_action_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    set_member(value, "range", range_value(0, 0, 40, 0))
    var context = jh.new_object()
    jh.set_value(jh.object_ptr(context), "diagnostics", jh.new_array())
    set_member(value, "context", context)
    return value


function quickfix_diagnostic(
    start_line: int,
    start_character: int,
    end_line: int,
    end_character: int,
    severity: int,
    has_code: bool,
    code: str,
    message: str,
    stage: str,
    has_suggestion: bool,
    suggestion: str,
) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    jh.set_value(object, "range", range_value(start_line, start_character, end_line, end_character))
    jh.set_int(object, "severity", severity)
    jh.set_string(object, "source", "milk-tea")
    if has_code:
        jh.set_string(object, "code", code)
    jh.set_string(object, "message", message)
    var data = jh.new_object()
    let data_object = jh.object_ptr(data)
    jh.set_string(data_object, "stage", stage)
    if has_suggestion:
        jh.set_string(data_object, "suggestion", suggestion)
    jh.set_value(object, "data", data)
    return value


function quickfix_params(main_uri: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    jh.set_string(jh.object_ptr(document), "uri", main_uri)
    jh.set_value(object, "textDocument", document)
    jh.set_value(object, "range", range_value(0, 0, 47, 0))
    var context = jh.new_object()
    let context_object = jh.object_ptr(context)
    var diagnostics = jh.new_array()
    let array = jh.array_ptr(diagnostics)
    jh.push_value(
        array,
        quickfix_diagnostic(
            37, 8, 37, 9, 1, false, "", "cannot assign str to s: expected int", "sema", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            36, 8, 36, 13, 4, true, "prefer-let",
            "variable 'total' is never reassigned, prefer 'let'", "lint", false, "",
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            43, 8, 43, 10, 4, true, "shadow", "local 'a' shadows an earlier binding", "lint", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            32, 17, 32, 18, 4, true, "unused-param", "unused parameter 'a'", "lint", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            43, 8, 43, 10, 4, true, "dead-assignment", "dead assignment to 'a'", "lint", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            39, 13, 39, 14, 1, false, "", "pointer cast requires unsafe", "sema", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            38, 4, 38, 9, 1, false, "", "match on Color is missing cases: blue, red", "sema", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            0, 7, 0, 16, 4, true, "unused-import", "unused import 'mod_alpha'", "lint", false, ""
        ),
    )
    jh.push_value(
        array,
        quickfix_diagnostic(
            37, 8, 37, 9, 1, false, "", "unknown type Vec", "sema", true,
            "did you mean 'std.vec.Vec'?",
        ),
    )
    jh.set_value(context_object, "diagnostics", diagnostics)
    jh.set_value(object, "context", context)
    return value


function reserved_code_action_params(uri: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    jh.set_string(jh.object_ptr(document), "uri", uri)
    jh.set_value(object, "textDocument", document)
    jh.set_value(object, "range", range_value(0, 0, 0, 0))
    var context = jh.new_object()
    let context_object = jh.object_ptr(context)
    var diagnostics = jh.new_array()
    let array = jh.array_ptr(diagnostics)
    jh.push_value(
        array,
        quickfix_diagnostic(
            0, 9, 0, 12, 2, true, "reserved-primitive-name",
            "function 'int' uses reserved built-in type name 'int'; rename it before this becomes a hard error",
            "lint", false, "",
        ),
    )
    jh.set_value(context_object, "diagnostics", diagnostics)
    jh.set_value(object, "context", context)
    return value


function open_params(uri: str, content: str, version: int) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    let document_object = jh.object_ptr(document)
    jh.set_string(document_object, "uri", uri)
    jh.set_string(document_object, "languageId", "milk-tea")
    jh.set_int(document_object, "version", version)
    jh.set_string(document_object, "text", content)
    jh.set_value(object, "textDocument", document)
    return value


function did_change_range_params(
    uri: str,
    version: int,
    line: int,
    column: int,
    new_text: str,
) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    let document_object = jh.object_ptr(document)
    jh.set_string(document_object, "uri", uri)
    jh.set_int(document_object, "version", version)
    jh.set_value(object, "textDocument", document)
    var changes = jh.new_array()
    let array = jh.array_ptr(changes)
    var change = jh.new_object()
    let change_object = jh.object_ptr(change)
    jh.set_value(change_object, "range", range_value(line, column, line, column))
    jh.set_string(change_object, "text", new_text)
    jh.push_value(array, change)
    jh.set_value(object, "contentChanges", changes)
    return value


function did_change_full_params(uri: str, version: int, new_text: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    let document_object = jh.object_ptr(document)
    jh.set_string(document_object, "uri", uri)
    jh.set_int(document_object, "version", version)
    jh.set_value(object, "textDocument", document)
    var changes = jh.new_array()
    let array = jh.array_ptr(changes)
    var change = jh.new_object()
    jh.set_string(jh.object_ptr(change), "text", new_text)
    jh.push_value(array, change)
    jh.set_value(object, "contentChanges", changes)
    return value


function did_close_params(uri: str) -> json.Value:
    return text_document_value(uri)


function did_save_params(uri: str, content: str) -> json.Value:
    var value = text_document_value(uri)
    add_string_member(value, "text", content)
    return value


function document_context_params(uri: str, source_name: str) -> json.Value:
    var value = text_document_value(uri)
    add_string_member(value, "source", source_name)
    return value


function set_trace_params() -> json.Value:
    var value = jh.new_object()
    jh.set_string(jh.object_ptr(value), "value", "off")
    return value


function did_change_configuration_params(mode: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var settings = jh.new_object()
    let settings_object = jh.object_ptr(settings)
    var milk_tea = jh.new_object()
    let milk_tea_object = jh.object_ptr(milk_tea)
    var format_config = jh.new_object()
    let format_object = jh.object_ptr(format_config)
    jh.set_string(format_object, "mode", mode)
    jh.set_value(milk_tea_object, "format", format_config)
    jh.set_value(settings_object, "milkTea", milk_tea)
    jh.set_value(object, "settings", settings)
    return value


function did_change_watched_params(uri: str, change_type: int) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var changes = jh.new_array()
    let array = jh.array_ptr(changes)
    var change = jh.new_object()
    let change_object = jh.object_ptr(change)
    jh.set_string(change_object, "uri", uri)
    jh.set_int(change_object, "type", change_type)
    jh.push_value(array, change)
    jh.set_value(object, "changes", changes)
    return value


function did_change_folders_added_params(uri: str, name: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var event_value = jh.new_object()
    let event_object = jh.object_ptr(event_value)
    var added = jh.new_array()
    let added_array = jh.array_ptr(added)
    var folder = jh.new_object()
    let folder_object = jh.object_ptr(folder)
    jh.set_string(folder_object, "uri", uri)
    jh.set_string(folder_object, "name", name)
    jh.push_value(added_array, folder)
    jh.set_value(event_object, "added", added)
    jh.set_value(event_object, "removed", jh.new_array())
    jh.set_value(object, "event", event_value)
    return value


function did_change_folders_empty_params() -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var event_value = jh.new_object()
    let event_object = jh.object_ptr(event_value)
    jh.set_value(event_object, "added", jh.new_array())
    jh.set_value(event_object, "removed", jh.new_array())
    jh.set_value(object, "event", event_value)
    return value


function will_rename_files_params(old_uri: str, new_uri: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var files = jh.new_array()
    let array = jh.array_ptr(files)
    var file = jh.new_object()
    let file_object = jh.object_ptr(file)
    jh.set_string(file_object, "oldUri", old_uri)
    jh.set_string(file_object, "newUri", new_uri)
    jh.push_value(array, file)
    jh.set_value(object, "files", files)
    return value


function safe_notify(client: ref[lsp_client.Client], method: str, params: json.Value) -> void:
    if client.failed:
        json.release_value(params)
        return
    lsp_client.client_notify(client, method, params)
    lsp_client.client_drain_stderr(client)


function record_request(
    client: ref[lsp_client.Client],
    recordings: ptr[json.Object],
    label: str,
    method: str,
    params: json.Value,
) -> void:
    if client.failed:
        json.release_value(params)
        return
    let response = lsp_client.client_request(client, method, params)
    lsp_client.client_drain_stderr(client)
    if client.failed:
        json.release_value(response)
        return
    jh.set_value(recordings, label, response)


function open_document(client: ref[lsp_client.Client], path: str, content: str) -> void:
    var uri = path_to_uri(path)
    defer: uri.release()
    safe_notify(client, "textDocument/didOpen", open_params(uri.as_str(), content, 1))


function selection_range_params(uri: str, line: int, character: int) -> json.Value:
    var value = text_document_value(uri)
    let object = jh.object_ptr(value)
    var positions = jh.new_array()
    jh.push_value(jh.array_ptr(positions), position_value(line, character))
    jh.set_value(object, "positions", positions)
    return value


function workspace_symbol_params(query: str) -> json.Value:
    var value = jh.new_object()
    jh.set_string(jh.object_ptr(value), "query", query)
    return value


function code_lens_resolve_value(recordings: ptr[json.Object]) -> Option[json.Value]:
    let request_pointer = unsafe: read(recordings).get("codeLens") else:
        return Option[json.Value].none
    let request_object = jh.value_as_object_ptr(unsafe: read(request_pointer)) else:
        return Option[json.Value].none
    let result_pointer = unsafe: read(request_object).get("result") else:
        return Option[json.Value].none
    let result_value = unsafe: read(result_pointer)
    let result_array = jh.value_as_array_ptr(result_value) else:
        return Option[json.Value].none
    if unsafe: read(result_array).len() == 0:
        return Option[json.Value].none
    let item = unsafe: read(result_array).get(0) else:
        return Option[json.Value].none
    return Option[json.Value].some(value = jh.clone_value(unsafe: read(item)))


function completion_item_resolve_value(recordings: ptr[json.Object]) -> Option[json.Value]:
    let request_pointer = unsafe: read(recordings).get("completion/member") else:
        return Option[json.Value].none
    let request_object = jh.value_as_object_ptr(unsafe: read(request_pointer)) else:
        return Option[json.Value].none
    let result_pointer = unsafe: read(request_object).get("result") else:
        return Option[json.Value].none
    let result_object = jh.value_as_object_ptr(unsafe: read(result_pointer)) else:
        return Option[json.Value].none
    let items_pointer = unsafe: read(result_object).get("items") else:
        return Option[json.Value].none
    let items_array = jh.value_as_array_ptr(unsafe: read(items_pointer)) else:
        return Option[json.Value].none
    if unsafe: read(items_array).len() == 0:
        return Option[json.Value].none
    let item = unsafe: read(items_array).get(0) else:
        return Option[json.Value].none
    return Option[json.Value].some(value = jh.clone_value(unsafe: read(item)))


function document_link_resolve_value(recordings: ptr[json.Object]) -> Option[json.Value]:
    let request_pointer = unsafe: read(recordings).get("documentLink") else:
        return Option[json.Value].none
    let request_object = jh.value_as_object_ptr(unsafe: read(request_pointer)) else:
        return Option[json.Value].none
    let result_pointer = unsafe: read(request_object).get("result") else:
        return Option[json.Value].none
    let result_value = unsafe: read(result_pointer)
    let result_array = jh.value_as_array_ptr(result_value) else:
        return Option[json.Value].none
    if unsafe: read(result_array).len() == 0:
        return Option[json.Value].none
    let item = unsafe: read(result_array).get(0) else:
        return Option[json.Value].none
    return Option[json.Value].some(value = jh.clone_value(unsafe: read(item)))


function run_corpus(
    client: ref[lsp_client.Client],
    dir: str,
    paths: ref[Paths],
    recordings: ptr[json.Object],
) -> void:
    var dir_uri = path_to_uri(dir)
    defer: dir_uri.release()
    var init_params = jh.new_object()
    let init_object = jh.object_ptr(init_params)
    jh.set_string(init_object, "rootUri", dir_uri.as_str())
    jh.set_value(init_object, "capabilities", jh.new_object())
    record_request(client, recordings, "initialize", "initialize", init_params)

    safe_notify(client, "initialized", jh.new_object())
    open_document(client, paths.main.as_str(), fixtures.MAIN_SOURCE)
    open_document(client, paths.alpha.as_str(), fixtures.ALPHA_SOURCE)
    open_document(client, paths.flat.as_str(), fixtures.FLAT_SOURCE)
    open_document(client, paths.beta.as_str(), fixtures.BETA_SOURCE)
    open_document(client, paths.scratch.as_str(), "function scratch_fn() -> int:\n    return 1\n")
    open_document(client, paths.containers.as_str(), fixtures.CONTAINERS_SOURCE)
    open_document(client, paths.generics.as_str(), fixtures.GENERICS_SOURCE)
    open_document(client, paths.helper.as_str(), fixtures.HELPER_SOURCE)
    open_document(client, paths.inlay.as_str(), fixtures.INLAY_SOURCE)
    open_document(client, paths.nested_types.as_str(), fixtures.NESTED_TYPES_SOURCE)

    let _ = time_mod.sleep_seconds(1)
    lsp_client.client_drain_stderr(client)

    var main_uri = path_to_uri(paths.main.as_str())
    defer: main_uri.release()
    var alpha_uri = path_to_uri(paths.alpha.as_str())
    defer: alpha_uri.release()
    var beta_uri = path_to_uri(paths.beta.as_str())
    defer: beta_uri.release()
    var scratch_uri = path_to_uri(paths.scratch.as_str())
    defer: scratch_uri.release()
    let main = main_uri.as_str()

    record_request(
        client, recordings, "hover/function-call", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 0),
    )
    record_request(
        client, recordings, "hover/struct", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "struct Sample", 0),
    )
    record_request(
        client, recordings, "hover/local", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "let s = Sample", 0),
    )
    record_request(
        client, recordings, "hover/method-call", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "s.sum()", 0),
    )
    record_request(
        client, recordings, "hover/chained-method", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "make_sample().sum()", 14),
    )
    record_request(
        client, recordings, "hover/enum-member", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "Color.green", 6),
    )
    record_request(
        client, recordings, "definition/enum-member", "textDocument/definition",
        at_params(client, main, fixtures.MAIN_SOURCE, "Color.green", 6),
    )
    record_request(
        client, recordings, "hover/imported-fn", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "alpha.fn_alpha", 0),
    )
    record_request(
        client, recordings, "hover/field", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "x = 1, y = 2", 0),
    )
    record_request(
        client, recordings, "hover/keyword", "textDocument/hover",
        position_params(main, 0, 0),
    )
    record_request(
        client, recordings, "definition/compute", "textDocument/definition",
        at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 0),
    )
    record_request(
        client, recordings, "definition/local", "textDocument/definition",
        at_params(client, main, fixtures.MAIN_SOURCE, "total += s.sum()", 0),
    )
    record_request(
        client, recordings, "definition/imported", "textDocument/definition",
        at_params(client, main, fixtures.MAIN_SOURCE, "alpha.fn_alpha", 0),
    )
    record_request(
        client, recordings, "definition/imported-member", "textDocument/definition",
        at_params(client, main, fixtures.MAIN_SOURCE, "alpha.fn_alpha", 6),
    )
    var containers_uri = path_to_uri(paths.containers.as_str())
    defer: containers_uri.release()
    record_request(
        client, recordings, "typeDefinition/std-member", "textDocument/typeDefinition",
        position_params(containers_uri.as_str(), 3, 16),
    )
    record_request(
        client, recordings, "typeDefinition/imported-method", "textDocument/typeDefinition",
        position_params(containers_uri.as_str(), 6, 20),
    )
    record_request(
        client, recordings, "declaration/struct", "textDocument/declaration",
        at_params(client, main, fixtures.MAIN_SOURCE, "Sample(x = 1", 0),
    )
    record_request(
        client, recordings, "typeDefinition/circle", "textDocument/typeDefinition",
        at_params(client, main, fixtures.MAIN_SOURCE, "Circle(radius", 0),
    )
    record_request(
        client, recordings, "implementation/area", "textDocument/implementation",
        at_params(client, main, fixtures.MAIN_SOURCE, "c.area()", 0),
    )
    var ref_compute = at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 0)
    add_context_include(ref_compute, true)
    record_request(client, recordings, "references/compute", "textDocument/references", ref_compute)
    var ref_sum = at_params(client, main, fixtures.MAIN_SOURCE, "s.sum()", 0)
    add_context_include(ref_sum, true)
    record_request(client, recordings, "references/sum", "textDocument/references", ref_sum)
    var ref_imported_decl = position_params(alpha_uri.as_str(), 1, 16)
    add_context_include(ref_imported_decl, true)
    record_request(
        client, recordings, "references/imported-decl", "textDocument/references",
        ref_imported_decl,
    )
    var helper_uri = path_to_uri(paths.helper.as_str())
    defer: helper_uri.release()
    var ref_imported_call = position_params(helper_uri.as_str(), 0, 20)
    add_context_include(ref_imported_call, true)
    record_request(
        client, recordings, "references/imported-call", "textDocument/references",
        ref_imported_call,
    )
    record_request(
        client, recordings, "documentHighlight", "textDocument/documentHighlight",
        at_params(client, main, fixtures.MAIN_SOURCE, "total += s.sum()", 0),
    )
    record_request(client, recordings, "documentSymbol", "textDocument/documentSymbol", text_document_value(main))
    record_request(client, recordings, "foldingRange", "textDocument/foldingRange", text_document_value(main))
    var selection_pos = resolve_pos(client, fixtures.MAIN_SOURCE, "total += s.sum()")
    record_request(
        client, recordings, "selectionRange", "textDocument/selectionRange",
        selection_range_params(main, selection_pos.line, selection_pos.col),
    )
    record_request(
        client, recordings, "completion/member", "textDocument/completion",
        at_params(client, main, fixtures.MAIN_SOURCE, "s.sum()", 2),
    )
    record_request(
        client, recordings, "completion/import-member", "textDocument/completion",
        at_params(client, main, fixtures.MAIN_SOURCE, "alpha.fn_alpha", 6),
    )
    record_request(
        client, recordings, "completion/top-level", "textDocument/completion",
        at_params(client, main, fixtures.MAIN_SOURCE, "return total", 0),
    )
    record_request(
        client, recordings, "completion/struct-field", "textDocument/completion",
        at_params(client, main, fixtures.MAIN_SOURCE, "Sample(x = 1", 8),
    )
    let format_line: int = 2
    var format_uri = path_to_uri(paths.format_file.as_str())
    defer: format_uri.release()
    let format_pos = resolve_pos(client, fixtures.FORMAT_SOURCE, "#{")
    let format_open = format_pos.col + 2
    record_request(
        client, recordings, "completion/format-string", "textDocument/completion",
        position_params(format_uri.as_str(), format_line, format_open + 3),
    )
    record_request(
        client, recordings, "hover/format-string", "textDocument/hover",
        position_params(format_uri.as_str(), format_line, format_open + 3),
    )
    var imported_uri = path_to_uri(paths.imported.as_str())
    defer: imported_uri.release()
    let ref_pos = resolve_pos(client, fixtures.IMPORTED_SOURCE, "r.lookup.len()")
    let value_pos = resolve_pos(client, fixtures.IMPORTED_SOURCE, "h.lookup.len()")
    record_request(
        client, recordings, "completion/ref-imported-field", "textDocument/completion",
        position_params(imported_uri.as_str(), ref_pos.line, ref_pos.col + 2),
    )
    record_request(
        client, recordings, "hover/imported-field-method", "textDocument/hover",
        position_params(imported_uri.as_str(), ref_pos.line, ref_pos.col + 9),
    )
    record_request(
        client, recordings, "hover/imported-field-method/value", "textDocument/hover",
        position_params(imported_uri.as_str(), value_pos.line, value_pos.col + 9),
    )
    var rename_imported = at_params(client, main, fixtures.MAIN_SOURCE, "flat_mod.flat_fn(5)", 11)
    add_string_member(rename_imported, "newName", "renamed_flat_fn")
    record_request(
        client, recordings, "rename/imported-function", "textDocument/rename", rename_imported
    )
    var package_uri = path_to_uri(paths.package_user.as_str())
    defer: package_uri.release()
    let pkg_pos = resolve_pos(client, fixtures.PACKAGE_USER_SOURCE, "local.Local) -> int")
    record_request(
        client, recordings, "hover/package-module", "textDocument/hover",
        position_params(package_uri.as_str(), pkg_pos.line, pkg_pos.col),
    )
    record_request(
        client, recordings, "hover/package-type", "textDocument/hover",
        position_params(package_uri.as_str(), pkg_pos.line, pkg_pos.col + 6),
    )
    let payload_pos = resolve_pos(client, fixtures.PACKAGE_USER_SOURCE, "o.value")
    record_request(
        client, recordings, "hover/variant-payload-field", "textDocument/hover",
        position_params(package_uri.as_str(), payload_pos.line, payload_pos.col + 2),
    )
    let method_pos = resolve_pos(client, fixtures.PACKAGE_USER_SOURCE, "b.get()")
    record_request(
        client, recordings, "hover/package-method", "textDocument/hover",
        position_params(package_uri.as_str(), method_pos.line, method_pos.col + 2),
    )
    let arm_pos = resolve_pos(client, fixtures.PACKAGE_USER_SOURCE, "local.Local.one as o")
    record_request(
        client, recordings, "hover/imported-variant-arm", "textDocument/hover",
        position_params(package_uri.as_str(), arm_pos.line, arm_pos.col + 12),
    )
    var strings_uri = path_to_uri(paths.strings.as_str())
    defer: strings_uri.release()
    let str_pos = resolve_pos(client, fixtures.STR_METHOD_SOURCE, "a.equal(b)")
    record_request(
        client, recordings, "hover/str-method", "textDocument/hover",
        position_params(strings_uri.as_str(), str_pos.line, str_pos.col + 2),
    )
    let named_pos = resolve_pos(client, fixtures.STR_METHOD_SOURCE, "n.name.equal")
    record_request(
        client, recordings, "hover/str-method-field-chain", "textDocument/hover",
        position_params(strings_uri.as_str(), named_pos.line, named_pos.col + 7),
    )
    let text_pos = resolve_pos(client, fixtures.STR_METHOD_SOURCE, "text.as_str()")
    record_request(
        client, recordings, "hover/guarded-local-str-method", "textDocument/hover",
        position_params(strings_uri.as_str(), text_pos.line, text_pos.col + 5),
    )
    let holder_pos = resolve_pos(client, fixtures.STR_METHOD_SOURCE, "holder.doubled()")
    record_request(
        client, recordings, "hover/guarded-local-method", "textDocument/hover",
        position_params(strings_uri.as_str(), holder_pos.line, holder_pos.col + 8),
    )
    record_request(
        client, recordings, "hover/field-declaration", "textDocument/hover",
        at_params(client, main, fixtures.MAIN_SOURCE, "x: int", 0),
    )
    record_request(
        client, recordings, "signatureHelp", "textDocument/signatureHelp",
        at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 8),
    )
    record_request(
        client, recordings, "prepareRename", "textDocument/prepareRename",
        at_params(client, main, fixtures.MAIN_SOURCE, "s.sum()", 2),
    )
    var rename_params = at_params(client, main, fixtures.MAIN_SOURCE, "s.sum()", 2)
    add_string_member(rename_params, "newName", "renamed_sum")
    record_request(client, recordings, "rename", "textDocument/rename", rename_params)
    record_request(
        client, recordings, "linkedEditingRange", "textDocument/linkedEditingRange",
        at_params(client, main, fixtures.MAIN_SOURCE, "total += s.sum()", 0),
    )
    record_request(client, recordings, "inlayHint", "textDocument/inlayHint", inlay_hint_params(main))
    var inlay_uri = path_to_uri(paths.inlay.as_str())
    defer: inlay_uri.release()
    record_request(
        client, recordings, "inlayHint/fixture", "textDocument/inlayHint",
        inlay_hint_params(inlay_uri.as_str()),
    )
    record_request(
        client, recordings, "semanticTokens/full", "textDocument/semanticTokens/full",
        text_document_value(main),
    )
    record_request(
        client, recordings, "semanticTokens/range", "textDocument/semanticTokens/range",
        semantic_range_params(main),
    )
    record_request(client, recordings, "codeLens", "textDocument/codeLens", text_document_value(main))
    record_request(
        client, recordings, "codeAction", "textDocument/codeAction", code_action_params(main)
    )
    record_request(
        client, recordings, "codeAction/quickfixes", "textDocument/codeAction",
        quickfix_params(main),
    )
    record_request(
        client, recordings, "documentLink", "textDocument/documentLink", text_document_value(main)
    )
    record_request(
        client, recordings, "prepareCallHierarchy", "textDocument/prepareCallHierarchy",
        at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 0),
    )
    record_request(
        client, recordings, "prepareCallHierarchy/imported", "textDocument/prepareCallHierarchy",
        at_params(client, main, fixtures.MAIN_SOURCE, "alpha.fn_alpha", 6),
    )
    record_request(
        client, recordings, "prepareCallHierarchy/method", "textDocument/prepareCallHierarchy",
        at_params(client, main, fixtures.MAIN_SOURCE, "s.sum()", 2),
    )
    record_request(
        client, recordings, "typeDefinition/function", "textDocument/typeDefinition",
        at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 0),
    )
    record_request(
        client, recordings, "typeDefinition/imported", "textDocument/typeDefinition",
        at_params(client, main, fixtures.MAIN_SOURCE, "alpha.fn_alpha", 6),
    )
    record_request(
        client, recordings, "linkedEditingRange/type", "textDocument/linkedEditingRange",
        at_params(client, main, fixtures.MAIN_SOURCE, "struct Sample", 7),
    )
    record_request(
        client, recordings, "linkedEditingRange/function", "textDocument/linkedEditingRange",
        at_params(client, main, fixtures.MAIN_SOURCE, "compute(3, 4)", 0),
    )
    var execute_params = jh.new_object()
    let execute_object = jh.object_ptr(execute_params)
    jh.set_string(execute_object, "command", "mtc.noSuchCommand")
    jh.set_value(execute_object, "arguments", jh.new_array())
    record_request(
        client, recordings, "executeCommand/unknown", "workspace/executeCommand", execute_params
    )
    var reserved_uri = path_to_uri(paths.reserved.as_str())
    defer: reserved_uri.release()
    record_request(
        client, recordings, "codeAction/reserved-name", "textDocument/codeAction",
        reserved_code_action_params(reserved_uri.as_str()),
    )
    record_request(
        client, recordings, "prepareTypeHierarchy", "textDocument/prepareTypeHierarchy",
        at_params(client, main, fixtures.MAIN_SOURCE, "struct Circle", 0),
    )
    record_request(
        client, recordings, "diagnostic/pull", "textDocument/diagnostic", text_document_value(main)
    )
    record_request(client, recordings, "workspace/diagnostic", "workspace/diagnostic", jh.new_object())
    record_request(
        client, recordings, "milkTea/documentContext", "milkTea/documentContext",
        text_document_value(main),
    )
    record_request(
        client, recordings, "milkTea/debugInfo", "milkTea/debugInfo", text_document_value(main)
    )
    var nested_uri = path_to_uri(paths.nested_types.as_str())
    defer: nested_uri.release()
    record_request(
        client, recordings, "milkTea/debugInfo/nested-types", "milkTea/debugInfo",
        text_document_value(nested_uri.as_str()),
    )
    record_request(
        client, recordings, "workspace/symbol", "workspace/symbol", workspace_symbol_params("compute")
    )
    record_request(client, recordings, "formatting", "textDocument/formatting", formatting_params(main))
    record_request(
        client, recordings, "rangeFormatting", "textDocument/rangeFormatting",
        range_formatting_params(main),
    )
    record_request(
        client, recordings, "onTypeFormatting", "textDocument/onTypeFormatting",
        on_type_formatting_params(main),
    )
    record_request(
        client, recordings, "willSaveWaitUntil", "textDocument/willSaveWaitUntil",
        will_save_params(main),
    )
    record_request(
        client, recordings, "foldingRange/scratch", "textDocument/foldingRange",
        text_document_value(scratch_uri.as_str()),
    )
    record_request(
        client, recordings, "hover/alpha", "textDocument/hover",
        position_params(alpha_uri.as_str(), 1, 10),
    )
    record_request(
        client, recordings, "documentSymbol/beta", "textDocument/documentSymbol",
        text_document_value(beta_uri.as_str()),
    )
    record_request(
        client, recordings, "documentSymbol/containers", "textDocument/documentSymbol",
        text_document_value(containers_uri.as_str()),
    )
    var generics_uri = path_to_uri(paths.generics.as_str())
    defer: generics_uri.release()
    record_request(
        client, recordings, "documentSymbol/generics", "textDocument/documentSymbol",
        text_document_value(generics_uri.as_str()),
    )

    match code_lens_resolve_value(recordings):
        Option.some as lens:
            record_request(client, recordings, "codeLens/resolve", "codeLens/resolve", lens.value)
        Option.none:
            pass
    match completion_item_resolve_value(recordings):
        Option.some as item:
            record_request(
                client, recordings, "completionItem/resolve", "completionItem/resolve", item.value
            )
        Option.none:
            pass
    match document_link_resolve_value(recordings):
        Option.some as link_payload:
            record_request(
                client, recordings, "documentLink/resolve", "documentLink/resolve",
                link_payload.value,
            )
        Option.none:
            pass

    safe_notify(client, "$/setTrace", set_trace_params())
    safe_notify(
        client, "textDocument/didSave", did_save_params(main, fixtures.MAIN_SOURCE)
    )
    safe_notify(
        client, "milkTea/documentContext",
        document_context_params(main, "active-editor"),
    )


function main_versioned_source(source: str, suffix: str) -> string.String:
    var result = string.String.from_str(source)
    result.append(suffix)
    return result


function run_stress(
    client: ref[lsp_client.Client],
    dir: str,
    paths: ref[Paths],
    outcomes: ptr[json.Object],
) -> void:
    var main_uri = path_to_uri(paths.main.as_str())
    defer: main_uri.release()
    var scratch_uri = path_to_uri(paths.scratch.as_str())
    defer: scratch_uri.release()
    let main = main_uri.as_str()
    var version: int = 100

    let insert_pos = resolve_pos(client, fixtures.MAIN_SOURCE, "return total")
    var rapid_index: int = 0
    while rapid_index < 20:
        version += 1
        var rapid_text = build_stress_edit(rapid_index)
        safe_notify(
            client, "textDocument/didChange",
            did_change_range_params(
                main, version, insert_pos.line, insert_pos.col, rapid_text.as_str()
            ),
        )
        rapid_text.release()
        rapid_index += 1
    record_request(
        client, outcomes, "stress/rapid-didChange+hover", "textDocument/hover",
        position_params(main, insert_pos.line, insert_pos.col + 4),
    )

    var edit_index: int = 0
    while edit_index < 5:
        version += 1
        var suffix = build_edit_suffix(edit_index)
        var edited = main_versioned_source(fixtures.MAIN_SOURCE, suffix.as_str())
        suffix.release()
        let edited_view = edited.as_str()
        safe_notify(
            client, "textDocument/didChange",
            did_change_full_params(main, version, edited_view),
        )
        edited.release()
        edit_index += 1
    record_request(
        client, outcomes, "stress/full-didChange+symbols", "textDocument/documentSymbol",
        text_document_value(main),
    )

    let out_of_range_lines = array[int, 3](-5, 9999, 0)
    var range_index: ptr_uint = 0
    while range_index < 3:
        let line_number = out_of_range_lines[range_index]
        var label = string.String.create()
        label.append_format(f"stress/out-of-range-#{range_index}")
        record_request(
            client, outcomes, label.as_str(), "textDocument/hover",
            position_params(main, line_number, 9999),
        )
        label.release()
        range_index += 1

    record_request(
        client, outcomes, "stress/unknown-method", "textDocument/definitelyNotAMethod",
        jh.new_object(),
    )
    record_request(
        client, outcomes, "stress/missing-params", "textDocument/hover", jh.new_object()
    )
    record_request(
        client, outcomes, "stress/wrong-param-type", "textDocument/hover",
        wrong_param_type_params(main),
    )
    var missing_path = path_ops.join(dir, "missing.mt")
    defer: missing_path.release()
    var missing_uri = path_to_uri(missing_path.as_str())
    defer: missing_uri.release()
    record_request(
        client, outcomes, "stress/unknown-document", "textDocument/hover",
        position_params(missing_uri.as_str(), 0, 0),
    )

    version += 1
    safe_notify(
        client, "textDocument/didChange",
        did_change_full_params(
            main, version, "function broken(\n    if (\n        \"unterminated\n"
        ),
    )
    record_request(
        client, outcomes, "stress/unterminated-source+diagnostic", "textDocument/diagnostic",
        text_document_value(main),
    )
    record_request(
        client, outcomes, "stress/unterminated-source+tokens", "textDocument/semanticTokens/full",
        text_document_value(main),
    )
    record_request(
        client, outcomes, "stress/unterminated-source+symbols", "textDocument/documentSymbol",
        text_document_value(main),
    )

    lsp_client.client_write_raw(client, "Content-Length: 7\r\n\r\nnotjson")
    let raw_response = lsp_client.client_read_after_raw_frame(client)
    lsp_client.client_drain_stderr(client)
    if client.failed:
        json.release_value(raw_response)
    else:
        jh.set_value(outcomes, "stress/malformed-frame+parseError", raw_response)
    record_request(
        client, outcomes, "stress/malformed-frame+recovery", "textDocument/documentSymbol",
        text_document_value(main),
    )

    var helper_uri = path_to_uri(paths.helper.as_str())
    defer: helper_uri.release()
    safe_notify(
        client, "textDocument/didOpen",
        open_params(helper_uri.as_str(), fixtures.HELPER_SOURCE, 1),
    )
    version += 1
    var helper_edit = main_versioned_source(
        fixtures.HELPER_SOURCE,
        "\npublic function helper_extra() -> int:\n    return 3\n",
    )
    let helper_edit_view = helper_edit.as_str()
    safe_notify(
        client, "textDocument/didChange",
        did_change_full_params(helper_uri.as_str(), version + 1, helper_edit_view),
    )
    helper_edit.release()
    record_request(
        client, outcomes, "stress/edited-symbol+workspaceSymbol", "workspace/symbol",
        workspace_symbol_params("helper_extra"),
    )

    version += 1
    safe_notify(
        client, "textDocument/didChange",
        did_change_full_params(
            main, version,
            "function main() -> int:\n    let s = \"héllo 🌍 wörld\"\n    let n = s.len\n    return n\n",
        ),
    )
    record_request(
        client, outcomes, "stress/unicode+semanticTokens", "textDocument/semanticTokens/full",
        text_document_value(main),
    )
    record_request(
        client, outcomes, "stress/unicode+hover-mid-char", "textDocument/hover",
        position_params(main, 1, 14),
    )
    record_request(
        client, outcomes, "stress/unicode+completion", "textDocument/completion",
        position_params(main, 2, 14),
    )

    var cycle_index: int = 0
    while cycle_index < 5:
        var cycle_name = string.String.create()
        cycle_name.append_format(f"cycle_#{cycle_index}.mt")
        var cycle_path = path_ops.join(dir, cycle_name.as_str())
        cycle_name.release()
        var cycle_uri = path_to_uri(cycle_path.as_str())
        cycle_path.release()
        let cycle_uri_view = cycle_uri.as_str()
        safe_notify(
            client, "textDocument/didOpen",
            open_params(cycle_uri_view, fixtures.MAIN_SOURCE, 1),
        )
        safe_notify(
            client, "textDocument/didClose", did_close_params(cycle_uri_view)
        )
        cycle_uri.release()
        cycle_index += 1
    record_request(
        client, outcomes, "stress/open-close+hover", "textDocument/hover",
        position_params(main, 0, 0),
    )

    version += 1
    safe_notify(
        client, "textDocument/didChange",
        did_change_full_params(main, version, fixtures.MAIN_SOURCE),
    )
    let compute_pos = resolve_pos(client, fixtures.MAIN_SOURCE, "compute(3, 4)")
    var no_decl = position_params(main, compute_pos.line, compute_pos.col)
    add_context_include(no_decl, false)
    record_request(
        client, outcomes, "c5/references-no-declaration", "textDocument/references", no_decl
    )

    safe_notify(
        client, "workspace/didChangeConfiguration", did_change_configuration_params("preserve")
    )
    record_request(
        client, outcomes, "c5/config-preserve+formatting", "textDocument/formatting",
        formatting_params(main),
    )
    safe_notify(
        client, "workspace/didChangeConfiguration", did_change_configuration_params("tidy")
    )
    record_request(
        client, outcomes, "c5/config-tidy+formatting", "textDocument/formatting",
        formatting_params(main),
    )

    var watched_path = path_ops.join(dir, "watched.mt")
    defer: watched_path.release()
    common_mod.write_text_required(
        watched_path.as_str(), "public function watched_marker() -> int:\n    return 7\n"
    )
    var watched_uri = path_to_uri(watched_path.as_str())
    defer: watched_uri.release()
    safe_notify(
        client, "workspace/didChangeWatchedFiles",
        did_change_watched_params(watched_uri.as_str(), 1),
    )
    record_request(
        client, outcomes, "c5/watched-created+workspaceSymbol", "workspace/symbol",
        workspace_symbol_params("watched_marker"),
    )

    var cancel_params = jh.new_object()
    jh.set_int(jh.object_ptr(cancel_params), "id", 987654)
    safe_notify(client, "$/cancelRequest", cancel_params)
    record_request(
        client, outcomes, "c5/cancel-then-hover", "textDocument/hover",
        position_params(main, 0, 0),
    )

    var extra_dir = path_ops.join(dir, "extra_ws")
    defer: extra_dir.release()
    match fs.create_directories(extra_dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    var extra_file = path_ops.join(extra_dir.as_str(), "extra.mt")
    defer: extra_file.release()
    common_mod.write_text_required(
        extra_file.as_str(), "public function extra_marker() -> int:\n    return 9\n"
    )
    var extra_uri = path_to_uri(extra_dir.as_str())
    defer: extra_uri.release()
    safe_notify(
        client, "workspace/didChangeWorkspaceFolders",
        did_change_folders_added_params(extra_uri.as_str(), "extra_ws"),
    )
    var folder_symbol_result = json.null_value()
    var attempt: int = 0
    while attempt < 5:
        if attempt > 0:
            let _ = time_mod.sleep_milliseconds(50)
        if client.failed:
            break
        let response = lsp_client.client_request(
            client, "workspace/symbol", workspace_symbol_params("extra_marker")
        )
        lsp_client.client_drain_stderr(client)
        json.release_value(folder_symbol_result)
        if client.failed:
            json.release_value(response)
            folder_symbol_result = json.null_value()
            break
        folder_symbol_result = response
        attempt += 1
    if client.failed:
        json.release_value(folder_symbol_result)
    else:
        jh.set_value(
            outcomes, "c5/workspace-folder-added+workspaceSymbol", folder_symbol_result
        )

    safe_notify(
        client,
        "textDocument/didOpen",
        open_params(scratch_uri.as_str(), "function scratch_fn() -> int:\n    return 1\n", 1),
    )
    record_request(
        client, outcomes, "c5/closed-edit-before", "textDocument/hover",
        position_params(scratch_uri.as_str(), 0, 10),
    )
    safe_notify(client, "textDocument/didClose", did_close_params(scratch_uri.as_str()))
    common_mod.write_text_required(
        paths.scratch.as_str(), "function scratch_renamed() -> int:\n    return 2\n"
    )
    let _ = time_mod.sleep_milliseconds(200)
    record_request(
        client, outcomes, "c5/closed-edit-after-hover", "textDocument/hover",
        position_params(scratch_uri.as_str(), 0, 10),
    )

    safe_notify(
        client, "workspace/didChangeConfiguration", did_change_configuration_params("tidy")
    )
    safe_notify(
        client, "workspace/didChangeWatchedFiles", did_change_watched_params(main, 2)
    )
    safe_notify(
        client, "workspace/didChangeWorkspaceFolders", did_change_folders_empty_params()
    )
    var renamed_path = path_ops.join(dir, "renamed.mt")
    defer: renamed_path.release()
    var renamed_uri = path_to_uri(renamed_path.as_str())
    defer: renamed_uri.release()
    safe_notify(
        client, "workspace/willRenameFiles",
        will_rename_files_params(main, renamed_uri.as_str()),
    )
    var rename_ref = position_params(main, compute_pos.line, compute_pos.col)
    add_context_include(rename_ref, true)
    record_request(
        client, outcomes, "c5/willRenameFiles+references", "textDocument/references",
        rename_ref,
    )


function build_stress_edit(index: int) -> string.String:
    var value = string.String.create()
    value.append_format(f"let __stress_#{index} = #{index}\n")
    return value


function build_edit_suffix(index: int) -> string.String:
    var value = string.String.create()
    value.append_format(f"\n# edit #{index}\n")
    return value


function wrong_param_type_params(uri: str) -> json.Value:
    var value = text_document_value(uri)
    let object = jh.object_ptr(value)
    jh.set_string(object, "position", "not-a-position")
    return value


function raw_view_of_string(value: string.String) -> str:
    if value.len == 0:
        return ""
    let pointer = value.data else:
        return ""
    unsafe:
        return str(data = ptr[char]<-pointer, len = value.len)


function raw_view_slice(view: str, start: ptr_uint, length: ptr_uint) -> str:
    unsafe:
        return str(data = view.data + start, len = length)


function replace_literal(input: str, needle: str, replacement: str) -> string.String:
    var result = string.String.with_capacity(input.len)
    if needle.len == 0:
        result.append(input)
        return result
    var cursor: ptr_uint = 0
    while cursor <= input.len:
        let remaining = input.slice(cursor, input.len - cursor)
        match remaining.find_substring(needle):
            Option.some as position:
                let offset = position.value
                result.append(input.slice(cursor, offset))
                result.append(replacement)
                cursor += offset + needle.len
            Option.none:
                result.append(remaining)
                break
    return result


function normalize_binding_ids(input: str) -> string.String:
    let marker: str = " → binding_id:"
    var result = string.String.with_capacity(input.len)
    var index: ptr_uint = 0
    while index < input.len:
        if input.starts_with_at(index, "obj "):
            var probe = index + 4
            var digits: ptr_uint = 0
            while probe < input.len:
                let byte_value = input.byte_at(probe)
                if byte_value < 48 or byte_value > 57:
                    break
                probe += 1
                digits += 1
            if digits > 0 and input.starts_with_at(probe, marker):
                result.append("obj <OBJ> → binding_id:")
                index = probe + marker.len
                continue
        result.push_byte(input.byte_at(index))
        index += 1
    return result


function normalize_string(input: str, workspace: str) -> string.String:
    var replaced = replace_literal(input, workspace, "<WS>")
    let replaced_view = replaced.as_str()
    var result = normalize_binding_ids(replaced_view)
    replaced.release()
    return result


function normalize_value(value: json.Value, workspace: str) -> json.Value:
    match value.kind:
        json.ValueKind.null_:
            return json.null_value()
        json.ValueKind.boolean:
            return json.boolean_value(value.boolean_value)
        json.ValueKind.number:
            return json.number_value(value.number_value)
        json.ValueKind.string_:
            return json.string_value(normalize_string(value.string_value.as_str(), workspace))
        json.ValueKind.array_:
            var result = jh.new_array()
            let target = jh.array_ptr(result)
            let source = value.array_value else:
                return result
            unsafe:
                var index: ptr_uint = 0
                while index < read(source).len():
                    let item = read(source).get(index) else:
                        break
                    jh.push_value(target, normalize_value(read(item), workspace))
                    index += 1
            return result
        json.ValueKind.object_:
            var result = jh.new_object()
            let target = jh.object_ptr(result)
            let source = value.object_value else:
                return result
            unsafe:
                var index: ptr_uint = 0
                while index < read(source).entries.len():
                    let entry = read(source).entries.get(index) else:
                        break
                    let entry_value = read(entry)
                    let key = entry_value.key.as_str()
                    if not key.equal("resultId"):
                        jh.set_value(target, key, normalize_value(entry_value.value, workspace))
                    index += 1
            return result
    return json.null_value()


function get_object_member(object: ptr[json.Object]?, key: str) -> ptr[json.Object]?:
    let existing = object else:
        return null
    let value_ptr = unsafe: read(existing).get(key) else:
        return null
    return jh.value_as_object_ptr(unsafe: read(value_ptr))


function get_array_member(object: ptr[json.Object]?, key: str) -> ptr[json.Array]?:
    let existing = object else:
        return null
    let value_ptr = unsafe: read(existing).get(key) else:
        return null
    return jh.value_as_array_ptr(unsafe: read(value_ptr))


function section_object(root: ptr[json.Object], key: str) -> ptr[json.Object]?:
    let value_ptr = unsafe: read(root).get(key) else:
        return null
    let value = unsafe: read(value_ptr)
    if value.is_null():
        return null
    return jh.value_as_object_ptr(value)


function value_member_pointer(object: ptr[json.Object]?, key: str) -> ptr[json.Value]?:
    let existing = object else:
        return null
    let value_ptr = unsafe: read(existing).get(key)
    return value_ptr


function extract_legend(requests_value: json.Value) -> json.Value:
    let requests_object = jh.value_as_object_ptr(requests_value) else:
        return json.null_value()
    let initialize_ptr = get_object_member(requests_object, "initialize") else:
        return json.null_value()
    let result_ptr = get_object_member(initialize_ptr, "result") else:
        return json.null_value()
    let capabilities = get_object_member(result_ptr, "capabilities") else:
        return json.null_value()
    let semantic = get_object_member(capabilities, "semanticTokensProvider") else:
        return json.null_value()
    let legend_ptr = unsafe: read(semantic).get("legend") else:
        return json.null_value()
    return jh.clone_value(unsafe: read(legend_ptr))


function count_stderr_lines(view: str) -> ptr_uint:
    if view.len == 0:
        return 0
    var lines: ptr_uint = 0
    var index: ptr_uint = 0
    while index < view.len:
        if view.byte_at(index) == 10:
            lines += 1
        index += 1
    if view.byte_at(view.len - 1) != 10:
        lines += 1
    return lines


function stderr_lines_array(client: ref[lsp_client.Client]) -> json.Value:
    var result = jh.new_array()
    let array = jh.array_ptr(result)
    let view = raw_view_of_string(client.stderr_buffer)
    if view.len == 0:
        return result
    let total = count_stderr_lines(view)
    let skip = if total > 400: total - 400 else: 0
    var line_number: ptr_uint = 0
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < view.len:
        if view.byte_at(index) == 10:
            if line_number >= skip:
                jh.push_string(array, raw_view_slice(view, start, index - start + 1))
            line_number += 1
            start = index + 1
        index += 1
    if start < view.len:
        if line_number >= skip:
            jh.push_string(array, raw_view_slice(view, start, view.len - start))
    return result


function json_truthy(value: json.Value) -> bool:
    if value.kind == json.ValueKind.null_:
        return false
    if value.kind == json.ValueKind.boolean:
        return value.boolean_value
    return true


function is_timeout_object(value: json.Value) -> bool:
    let inner = jh.value_as_object_ptr(value) else:
        return false
    let timeout_pointer = unsafe: read(inner).get("timeout") else:
        return false
    return json_truthy(unsafe: read(timeout_pointer))


function count_timeouts(requests_object: ptr[json.Object]) -> ptr_uint:
    var count: ptr_uint = 0
    unsafe:
        var index: ptr_uint = 0
        while index < read(requests_object).entries.len():
            let entry = read(requests_object).entries.get(index) else:
                break
            if is_timeout_object(read(entry).value):
                count += 1
            index += 1
    return count


function dig_capabilities(root: ptr[json.Object]) -> ptr[json.Object]?:
    let requests_ptr = get_object_member(root, "requests") else:
        return null
    let initialize_ptr = get_object_member(requests_ptr, "initialize") else:
        return null
    let result_ptr = get_object_member(initialize_ptr, "result") else:
        return null
    return get_object_member(result_ptr, "capabilities")


function append_padded(output: ref[string.String], value: str, width: ptr_uint) -> void:
    output.append(value)
    var count = value.len
    while count < width:
        output.push_byte(32)
        count += 1


function append_spaces_to(output: ref[string.String], count: ptr_uint) -> void:
    var index: ptr_uint = 0
    while index < count:
        output.push_byte(32)
        index += 1


function append_dump_pointer_truncated(
    output: ref[string.String],
    value: ptr[json.Value]?,
    limit: ptr_uint,
) -> void:
    var rendered = jh.render_compact_or_null(value)
    output.append(jh.truncate_chars(rendered.as_str(), limit))
    rendered.release()


function append_dump_value_truncated(
    output: ref[string.String],
    value: json.Value,
    limit: ptr_uint,
) -> void:
    var rendered = jh.render_compact_value(value)
    output.append(jh.truncate_chars(rendered.as_str(), limit))
    rendered.release()


struct DecodedTokens:
    present: bool
    value: json.Value


function array_number(array: ptr[json.Array], index: ptr_uint) -> double:
    match unsafe: read(array).get_number(index):
        Option.some as value:
            return value.value
        Option.none:
            return 0.0


function token_type_value(types: ptr[json.Array]?, index: int) -> json.Value:
    let existing = types else:
        return json.number_value(double<-index)
    match unsafe: read(existing).get_string(ptr_uint<-index):
        Option.some as type_name:
            return json.string_from_str(type_name.value)
        Option.none:
            return json.number_value(double<-index)


function decode_semantic_tokens(
    root: ptr[json.Object],
    label: str,
    legend: ptr[json.Value]?,
) -> DecodedTokens:
    var empty = DecodedTokens(present = false, value = json.null_value())
    let legend_ptr = legend else:
        return empty
    let legend_object = jh.value_as_object_ptr(unsafe: read(legend_ptr)) else:
        return empty
    let requests = get_object_member(root, "requests") else:
        return empty
    let request = get_object_member(requests, label) else:
        return empty
    let result = get_object_member(request, "result") else:
        return empty
    let data = get_array_member(result, "data") else:
        return empty
    let types = get_array_member(legend_object, "tokenTypes")
    var output = jh.new_array()
    let output_array = jh.array_ptr(output)
    let length = unsafe: read(data).len()
    var index: ptr_uint = 0
    var line: int = 0
    var character: int = 0
    while index + 5 <= length:
        let delta_line = int<-array_number(data, index)
        let delta_character = int<-array_number(data, index + 1)
        let token_length = int<-array_number(data, index + 2)
        let type_index = int<-array_number(data, index + 3)
        let modifiers = int<-array_number(data, index + 4)
        line += delta_line
        if delta_line == 0:
            character += delta_character
        else:
            character = delta_character
        var token = jh.new_object()
        let token_object = jh.object_ptr(token)
        jh.set_int(token_object, "line", line)
        jh.set_int(token_object, "char", character)
        jh.set_int(token_object, "len", token_length)
        jh.set_value(token_object, "type", token_type_value(types, type_index))
        jh.set_int(token_object, "mods", modifiers)
        jh.push_value(output_array, token)
        index += 5
    return DecodedTokens(present = true, value = output)


function append_decoded_size(output: ref[string.String], decoded: DecodedTokens) -> void:
    if not decoded.present:
        return
    let array = jh.value_as_array_ptr(decoded.value) else:
        return
    fmt.append_ptr_uint(output, unsafe: read(array).len())


function print_section_dump_line(prefix: str, value: ptr[json.Value]?, limit: ptr_uint) -> void:
    var line = string.String.create()
    line.append(prefix)
    append_dump_pointer_truncated(ref_of(line), value, limit)
    io.print_line(line.as_str())
    line.release()


function compare_recorded_section(
    name: str,
    root_a: ptr[json.Object],
    root_b: ptr[json.Object],
    section_key: str,
    full: bool,
) -> ptr_uint:
    let left_object = section_object(root_a, section_key) else:
        return 0
    let right_object = section_object(root_b, section_key) else:
        return 0
    var keys = jh.union_keys(left_object, right_object)
    defer: common_mod.release_owned_texts(ref_of(keys))
    var diffs = vec.Vec[string.String].create()
    defer: common_mod.release_owned_texts(ref_of(diffs))
    var key_index: ptr_uint = 0
    while key_index < keys.len():
        let key = keys.get(key_index) else:
            break
        let key_view = unsafe: read(key).as_str()
        let skip = key_view.equal("semanticTokens/full") or key_view.equal(
            "semanticTokens/range"
        )
        if not skip:
            let left_value = value_member_pointer(left_object, key_view)
            let right_value = value_member_pointer(right_object, key_view)
            if not jh.value_equals_nil_aware(left_value, right_value):
                diffs.push(string.String.from_str(key_view))
        key_index += 1
    let left_size = unsafe: read(left_object).len()
    let right_size = unsafe: read(right_object).len()
    var summary = string.String.create()
    summary.append_format(
        f"#{name}: #{left_size} vs #{right_size} recorded, #{diffs.len()} differ"
    )
    io.print_line(summary.as_str())
    summary.release()
    let limit: ptr_uint = if full: 900 else: 220
    var diff_index: ptr_uint = 0
    while diff_index < diffs.len():
        let key = diffs.get(diff_index) else:
            break
        let key_view = unsafe: read(key).as_str()
        var header = string.String.create()
        header.append("  ── ")
        header.append(key_view)
        io.print_line(header.as_str())
        header.release()
        let left_value = value_member_pointer(left_object, key_view)
        let right_value = value_member_pointer(right_object, key_view)
        print_section_dump_line("     baseline: ", left_value, limit)
        print_section_dump_line("     candidate: ", right_value, limit)
        diff_index += 1
    return diffs.len()


function a_or_space_padded(output: ref[string.String], value: str, width: ptr_uint) -> void:
    append_padded(output, value, width)


function run_compare(args: span[str], start_index: ptr_uint, root: str) -> int:
    var index = start_index
    var a_arg: str = ""
    var b_arg: str = ""
    var full = false
    if index < args.len:
        a_arg = unsafe: read(args.data + index)
        index += 1
    if index < args.len:
        b_arg = unsafe: read(args.data + index)
        index += 1
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--full":
            full = true
    if a_arg.len == 0 or b_arg.len == 0:
        io.print_err_line(
            "usage: lsp_snapshot record --out FILE [--self PATH] [--timeout SEC] [--stress] | compare BASELINE CANDIDATE [--full]"
        )
        return 1
    var a_path = common_mod.resolve_path(root, a_arg)
    defer: a_path.release()
    var b_path = common_mod.resolve_path(root, b_arg)
    defer: b_path.release()
    var root_a_value = common_mod.load_json_required(a_path.as_str())
    defer: json.release_value(root_a_value)
    var root_b_value = common_mod.load_json_required(b_path.as_str())
    defer: json.release_value(root_b_value)
    let root_a_object = jh.value_as_object_ptr(root_a_value) else:
        common_mod.die(1, "error: snapshot is not a JSON object")
        return 1
    let root_b_object = jh.value_as_object_ptr(root_b_value) else:
        common_mod.die(1, "error: snapshot is not a JSON object")
        return 1

    let cap_a = dig_capabilities(root_a_object)
    let cap_b = dig_capabilities(root_b_object)
    var cap_keys = jh.union_keys(cap_a, cap_b)
    defer: common_mod.release_owned_texts(ref_of(cap_keys))
    jh.sort_keys(ref_of(cap_keys))
    var cap_diffs = vec.Vec[string.String].create()
    defer: common_mod.release_owned_texts(ref_of(cap_diffs))
    var cap_index: ptr_uint = 0
    while cap_index < cap_keys.len():
        let key = cap_keys.get(cap_index) else:
            break
        let key_view = unsafe: read(key).as_str()
        let left_value = value_member_pointer(cap_a, key_view)
        let right_value = value_member_pointer(cap_b, key_view)
        if not jh.value_equals_nil_aware(left_value, right_value):
            cap_diffs.push(string.String.from_str(key_view))
        cap_index += 1
    let cap_diff_count = cap_diffs.len()
    var cap_summary = string.String.create()
    cap_summary.append_format(
        f"capabilities: #{cap_keys.len()} keys, #{cap_diff_count} differ"
    )
    io.print_line(cap_summary.as_str())
    cap_summary.release()
    var cap_diff_index: ptr_uint = 0
    while cap_diff_index < cap_diffs.len():
        let key = cap_diffs.get(cap_diff_index) else:
            break
        let key_view = unsafe: read(key).as_str()
        var line = string.String.create()
        line.append("  ── ")
        append_padded(ref_of(line), key_view, 32)
        line.append(" baseline=")
        append_dump_pointer_truncated(
            ref_of(line), value_member_pointer(cap_a, key_view), 200
        )
        line.append("\n     ")
        a_or_space_padded(ref_of(line), "", 32)
        line.append(" candidate=")
        append_dump_pointer_truncated(
            ref_of(line), value_member_pointer(cap_b, key_view), 200
        )
        line.append("\n")
        io.print(line.as_str())
        line.release()
        cap_diff_index += 1

    let legend_a = value_member_pointer(root_a_object, "legend")
    let legend_b = value_member_pointer(root_b_object, "legend")
    let token_labels = array[str, 2]("semanticTokens/full", "semanticTokens/range")
    var token_diff_count: ptr_uint = 0
    var token_index: ptr_uint = 0
    while token_index < 2:
        let label = token_labels[token_index]
        let decoded_a = decode_semantic_tokens(root_a_object, label, legend_a)
        let decoded_b = decode_semantic_tokens(root_b_object, label, legend_b)
        var equal = false
        if decoded_a.present and decoded_b.present:
            equal = jh.json_value_equal(decoded_a.value, decoded_b.value)
        else if not decoded_a.present and not decoded_b.present:
            equal = true
        if not equal:
            token_diff_count += 1
            if full:
                var size_a = string.String.create()
                append_decoded_size(ref_of(size_a), decoded_a)
                var size_b = string.String.create()
                append_decoded_size(ref_of(size_b), decoded_b)
                var header = string.String.create()
                header.append("  ── ")
                header.append(label)
                header.append(" decoded (baseline ")
                header.append(size_a.as_str())
                header.append(" vs candidate ")
                header.append(size_b.as_str())
                header.append(" tokens)")
                io.print_line(header.as_str())
                header.release()
                size_a.release()
                size_b.release()
                var base_line = string.String.create()
                base_line.append("     baseline: ")
                append_dump_value_truncated(ref_of(base_line), decoded_a.value, 500)
                io.print_line(base_line.as_str())
                base_line.release()
                var cand_line = string.String.create()
                cand_line.append("     candidate: ")
                append_dump_value_truncated(ref_of(cand_line), decoded_b.value, 500)
                io.print_line(cand_line.as_str())
                cand_line.release()
        json.release_value(decoded_a.value)
        json.release_value(decoded_b.value)
        token_index += 1

    var total_diff: ptr_uint = cap_diff_count + token_diff_count
    total_diff += compare_recorded_section(
        "requests", root_a_object, root_b_object, "requests", full
    )
    total_diff += compare_recorded_section(
        "stress", root_a_object, root_b_object, "stress", full
    )
    var total_line = string.String.create()
    total_line.append_format(f"TOTAL differing entries: #{total_diff}")
    io.print_line(total_line.as_str())
    total_line.release()
    if total_diff == 0:
        return 0
    return 1


function run_record(args: span[str], start_index: ptr_uint, root: str) -> int:
    var self_arg: str = ""
    var out_arg: str = ""
    var workspace_arg: str = ""
    var timeout_s: int = 20
    var stress = false
    var index = start_index
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(1, "missing value for --self")
                return 1
            self_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--out":
            if index >= args.len:
                common_mod.die(1, "missing value for --out")
                return 1
            out_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--timeout":
            if index >= args.len:
                common_mod.die(1, "missing value for --timeout")
                return 1
            timeout_s = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--workspace":
            if index >= args.len:
                common_mod.die(1, "missing value for --workspace")
                return 1
            workspace_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--stress":
            stress = true
        else:
            var message = common_mod.build_message(array[str, 3]("unknown option: ", argument, ""))
            common_mod.die(1, message.as_str())
            return 1
    if out_arg.len == 0:
        common_mod.die(1, "record requires --out FILE")
        return 1

    var self_path: string.String
    if self_arg.len > 0:
        self_path = common_mod.resolve_path(root, self_arg)
    else:
        self_path = path_ops.join(root, "build/stage2/mtc")
    defer: self_path.release()
    var workspace: string.String
    if workspace_arg.len > 0:
        workspace = common_mod.resolve_path(root, workspace_arg)
    else:
        workspace = path_ops.join(root, "tmp/lsp-snapshot-ws")
    defer: workspace.release()
    var out_path = common_mod.resolve_path(root, out_arg)
    defer: out_path.release()

    match fs.remove_tree(workspace.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    var paths = build_workspace(workspace.as_str())
    defer: release_paths(ref_of(paths))

    var command = vec.Vec[str].create()
    command.push(self_path.as_str())
    command.push("lsp")
    let spawn_result = process_mod.spawn_in(command.as_span(), root)
    command.release()
    var child: process_mod.ChildProcess
    match spawn_result:
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 4](
                "error: cannot spawn ", self_path.as_str(), ": ", error.message.as_str()
            ))
            error.release()
            common_mod.die(1, message.as_str())
            return 1
        Result.success as payload:
            child = payload.value

    var client = lsp_client.client_create(child, timeout_s, root)
    var requests_value = jh.new_object()
    var stress_value = jh.new_object()
    var crashed = false
    var error_message = string.String.create()
    defer: error_message.release()

    run_corpus(client, workspace.as_str(), ref_of(paths), jh.object_ptr(requests_value))
    if client.failed:
        crashed = true
        error_message.assign(lsp_client.client_failure_message(client))
        json.release_value(requests_value)
        requests_value = jh.new_object()
    if stress and not crashed:
        run_stress(client, workspace.as_str(), ref_of(paths), jh.object_ptr(stress_value))
        if client.failed:
            crashed = true
            error_message.assign(lsp_client.client_failure_message(client))
            json.release_value(stress_value)
            stress_value = jh.new_object()
    lsp_client.client_drain_stderr(ref_of(client))
    var stderr_array = stderr_lines_array(ref_of(client))
    var stderr_count = unsafe: read(jh.array_ptr(stderr_array)).len()
    var legend_value = extract_legend(requests_value)

    var exit_value = json.null_value()
    match client.child.try_wait():
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as payload:
            match payload.value:
                Option.some as status_payload:
                    if status_payload.value.term_signal == 0:
                        exit_value = json.number_value(double<-status_payload.value.exit_code)
                Option.none:
                    pass
    lsp_client.client_shutdown(ref_of(client))
    lsp_client.client_release(ref_of(client))

    var normalized_requests = normalize_value(requests_value, workspace.as_str())
    json.release_value(requests_value)
    let requests_object = jh.value_as_object_ptr(normalized_requests) else:
        fatal(c"snapshot requests is not an object")
    let request_count = unsafe: read(requests_object).len()
    let timeout_count = count_timeouts(requests_object)
    var normalized_stress = normalize_value(stress_value, workspace.as_str())
    json.release_value(stress_value)
    let stress_object = jh.value_as_object_ptr(normalized_stress) else:
        fatal(c"snapshot stress is not an object")
    let stress_count = unsafe: read(stress_object).len()

    var output_value = jh.new_object()
    let output_object = jh.object_ptr(output_value)
    jh.set_string(output_object, "compiler", "self")
    jh.set_value(output_object, "requests", normalized_requests)
    jh.set_value(output_object, "stress", normalized_stress)
    jh.set_bool(output_object, "crashed", crashed)
    jh.set_value(output_object, "stderr", stderr_array)
    if crashed:
        jh.set_string(output_object, "error", error_message.as_str())
    jh.set_value(output_object, "exit", exit_value)
    jh.set_value(output_object, "legend", legend_value)
    var pretty = jh.render_pretty_ruby(output_value)
    common_mod.write_text_required(out_path.as_str(), pretty.as_str())
    pretty.release()
    json.release_value(output_value)

    var summary = string.String.create()
    summary.append_format(
        f"recorded #{request_count} requests + #{stress_count} stress probes -> #{out_arg}"
    )
    io.print_line(summary.as_str())
    summary.clear()
    summary.append_format(f"server stderr lines: #{stderr_count}")
    io.print_line(summary.as_str())
    summary.clear()
    summary.append_format(f"timed-out requests: #{timeout_count}")
    io.print_line(summary.as_str())
    if crashed:
        summary.clear()
        summary.append_format(f"CRASHED: #{error_message.as_str()}")
        io.print_line(summary.as_str())
    summary.release()
    return 0


public function run(args: span[str]) -> int:
    if args.len < 3:
        io.print_err_line(
            "usage: lsp_snapshot record --out FILE [--self PATH] [--timeout SEC] [--stress] | compare BASELINE CANDIDATE [--full]"
        )
        return 1
    let mode = unsafe: read(args.data + 2)
    var root = common_mod.repo_root()
    defer: root.release()
    if mode == "record":
        return run_record(args, 3, root.as_str())
    if mode == "compare":
        return run_compare(args, 3, root.as_str())
    io.print_err_line(
        "usage: lsp_snapshot record --out FILE [--self PATH] [--timeout SEC] [--stress] | compare BASELINE CANDIDATE [--full]"
    )
    return 1
