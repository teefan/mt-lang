## Conformance cases for the native `mtc lsp` server, ported from
## Each case states explicit assertions; a failing
## case names the expectation it broke.

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str as text
import std.vec as vec
import std.json as json
import std.fmt as fmt
import lsp_conformance_support as sup

const UTF16_SOURCE: str = <<-MT
function add(a: int, b: int) -> int:
    return a + b

function main() -> int:
    let before = 1
    let s = "😀" + before
    let t = "😀" + add(before, 2)
    let u = "😀" + missing_after
    return before
MT

const ASCII_SOURCE: str = <<-MT
function add(a: int, b: int) -> int:
    return a + b

function main() -> int:
    let before = 1
    let s = "abc" + before
    let u = "abc" + missing_after
    return before
MT

const DID_CHANGE_SOURCE: str = <<-MT
function main() -> int:
    let s = "😀" + 1
    return 1
MT

const WHOLE_REPLACE_OLD: str = <<-MT
function old_value() -> int:
    return 1

function main() -> int:
    return old_value()
MT

const WHOLE_REPLACE_NEW: str = <<-MT
## Replaced document.

function new_value() -> int:
    return 2

function main() -> int:
    return new_value()
MT

const DOCS_SOURCE: str = <<-MT
## Adds two numbers.
## @param a first addend
function foo(a: int, b: int) -> int:
    return a + b

function main() -> int:
    return fo
MT

const INCOMPLETE_DOT_SOURCE: str = <<-MT
struct P:
    x: int
    y: int

extending P:
    static function origin() -> P:
        return P(x = 0, y = 0)

function make() -> P:
    return P(x = 1, y = 2)

function demo(p: P) -> int:
    let q = make().
    let r = p.
    let arr = array[P, 1](p)
    let s = arr[0].
    let t = P.
    return 0
MT

const HELPER_SOURCE: str = <<-MT
public function helper_sum(a: int, b: int) -> int:
    return a + b
MT

const USER_SOURCE: str = <<-MT
import helper

function user_call() -> int:
    return int<-helper_sum(1, 2)
MT

const WATCHED_SOURCE: str = <<-MT
public function watched_one() -> int:
    return 1
MT

const WATCHED_UPDATED: str = <<-MT
public function watched_one() -> int:
    return 1

public function watched_two() -> int:
    return 2
MT

const MULTI_ROOT_A: str = <<-MT
public function multi_root_a() -> int:
    return 1
MT

const MULTI_ROOT_B: str = <<-MT
public function multi_root_b() -> int:
    return 2
MT

const PULL_OPEN_SOURCE: str = <<-MT
function pull_open() -> int:
    return missing_open
MT

const PULL_CLOSED_SOURCE: str = <<-MT
function pull_closed() -> int:
    return missing_closed
MT

const DEP_SOURCE: str = <<-MT
public function dep_value() -> int:
    return 1
MT

const DEP_UPDATED: str = <<-MT
public function dep_value() -> int:
    return 2
MT

const USER_OF_DEP_SOURCE: str = <<-MT
import dep

function use_dep() -> int:
    return dep.dep_value()
MT

const PKG_DEP_LIB_MANIFEST: str = (
    "[package]\n"
    "name = \"demo.lib\"\n"
    "version = \"1.0.0\"\n"
    "kind = \"library\"\n"
    "source_root = \"src\"\n"
)

const PKG_DEP_APP_MANIFEST: str = (
    "[package]\n"
    "name = \"demo.app\"\n"
    "version = \"0.1.0\"\n"
    "source_root = \"src\"\n"
    "\n"
    "[build]\n"
    "entry = \"src/demo/app/main.mt\"\n"
    "\n"
    "[dependencies]\n"
    "\"demo.lib\" = { path = \"../lib\" }\n"
)

const PKG_DEP_LIB_SOURCE: str = (
    "public function answer() -> int:\n"
    "    return 42\n"
)

const PKG_DEP_MAIN_SOURCE: str = (
    "import demo.lib.math\n"
    "\n"
    "public function main() -> int:\n"
    "    return math.answer()\n"
)

const SIMPLE_SOURCE: str = <<-MT
function main() -> int:
    let value = 1
    return value
MT

const ERROR_SOURCE: str = <<-MT
function broken() -> int:
    return missing_name
MT

const GENERIC_OUTLINE_SOURCE: str = <<-MT
public variant MyOption[T]:
    some(value: T)
    none

public struct Pair[A, B]:
    first: A
    second: B

public interface Holder[K]:
    function get(key: K) -> int

public struct Nested[C]:
    inner: C

    public struct Leaf[D]:
        value: D
MT

const CODE_ACTION_DIAG: str = "{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":8}},\"severity\":2,\"code\":\"shadow\",\"source\":\"milk-tea\",\"message\":\"shadowed name\"}"
const CODE_ACTION_RANGE: str = "{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":8}}"

# ── helpers ─────────────────────────────────────────────────────────────────


struct SemanticToken:
    line: int
    character: int
    length: int
    token_type: int
    modifiers: int


function opt_int_is(value: Option[int], expected: int) -> bool:
    match value:
        Option.some as payload:
            return payload.value == expected
        Option.none:
            return false


function opt_int_differs(value: Option[int], expected: int) -> bool:
    match value:
        Option.some as payload:
            return payload.value != expected
        Option.none:
            return true


function push_owned_failure(ctx: ref[sup.CaseContext], message: string.String) -> void:
    ctx.failures.push(message)


function build_text_document_params(uri: str, extra: str) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append("}")
    if extra.len > 0:
        params.append(extra)
    params.append("}")
    return params


function build_inlay_params(uri: str, start_line: int, start_char: int, end_line: int, end_char: int) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append("},\"range\":{\"start\":{\"line\":")
    fmt.append_int(ref_of(params), start_line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), start_char)
    params.append("},\"end\":{\"line\":")
    fmt.append_int(ref_of(params), end_line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), end_char)
    params.append("}}}")
    return params


function build_selection_range_params(uri: str, line: int, character: int) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append("},\"positions\":[{\"line\":")
    fmt.append_int(ref_of(params), line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), character)
    params.append("}]}")
    return params


function build_ranges_formatting_params(
    uri: str,
    start_line: int,
    start_char: int,
    end_line: int,
    end_char: int,
) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append("},\"ranges\":[{\"start\":{\"line\":")
    fmt.append_int(ref_of(params), start_line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), start_char)
    params.append("},\"end\":{\"line\":")
    fmt.append_int(ref_of(params), end_line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), end_char)
    params.append("}}],\"options\":{\"tabSize\":4,\"insertSpaces\":true}}")
    return params


function build_did_change_full(uri: str, version: int, new_text: str) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append(",\"version\":")
    fmt.append_int(ref_of(params), version)
    params.append("},\"contentChanges\":[{\"text\":")
    sup.append_json_string(ref_of(params), new_text)
    params.append("}]}")
    return params


function build_did_change_range(
    uri: str,
    version: int,
    start_line: int,
    start_char: int,
    end_line: int,
    end_char: int,
    new_text: str,
) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append(",\"version\":")
    fmt.append_int(ref_of(params), version)
    params.append("},\"contentChanges\":[{\"range\":{\"start\":{\"line\":")
    fmt.append_int(ref_of(params), start_line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), start_char)
    params.append("},\"end\":{\"line\":")
    fmt.append_int(ref_of(params), end_line)
    params.append(",\"character\":")
    fmt.append_int(ref_of(params), end_char)
    params.append("}},\"text\":")
    sup.append_json_string(ref_of(params), new_text)
    params.append("}]}")
    return params


function build_pull_diagnostic_params(uri: str) -> string.String:
    return build_text_document_params(uri, "")


function build_pull_diagnostic_previous_params(uri: str, result_id: Option[str]) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append("},\"previousResultId\":")
    match result_id:
        Option.some as payload:
            sup.append_json_string(ref_of(params), payload.value)
        Option.none:
            params.append("null")
    params.append("}")
    return params


function build_query_params(query: str) -> string.String:
    var params = string.String.create()
    params.append("{\"query\":")
    sup.append_json_string(ref_of(params), query)
    params.append("}")
    return params


function build_workspace_symbol_progress_params(query: str, work_token: str, partial_token: str) -> string.String:
    var params = string.String.create()
    params.append("{\"query\":")
    sup.append_json_string(ref_of(params), query)
    params.append(",\"workDoneToken\":")
    sup.append_json_string(ref_of(params), work_token)
    params.append(",\"partialResultToken\":")
    sup.append_json_string(ref_of(params), partial_token)
    params.append("}")
    return params


function build_code_action_params(uri: str) -> string.String:
    var params = string.String.create()
    params.append("{\"textDocument\":{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append("},\"range\":")
    params.append(CODE_ACTION_RANGE)
    params.append(",\"context\":{\"diagnostics\":[")
    params.append(CODE_ACTION_DIAG)
    params.append("],\"only\":[\"quickfix\"]}}")
    return params


function build_will_rename_params(old_uri: str, new_uri: str) -> string.String:
    var params = string.String.create()
    params.append("{\"files\":[{\"oldUri\":")
    sup.append_json_string(ref_of(params), old_uri)
    params.append(",\"newUri\":")
    sup.append_json_string(ref_of(params), new_uri)
    params.append("}]}")
    return params


function build_did_change_workspace_folders_params(removed_uri: str) -> string.String:
    var params = string.String.create()
    params.append("{\"event\":{\"added\":[],\"removed\":[{\"uri\":")
    sup.append_json_string(ref_of(params), removed_uri)
    params.append(",\"name\":\"B\"}]}}")
    return params


function build_watched_files_params(uri: str) -> string.String:
    var params = string.String.create()
    params.append("{\"changes\":[{\"uri\":")
    sup.append_json_string(ref_of(params), uri)
    params.append(",\"type\":2}]}")
    return params


function build_did_change_configuration_dependency_params(mode: str) -> string.String:
    var params = string.String.create()
    params.append("{\"settings\":{\"milkTea\":{\"lsp\":{\"dependencyResolution\":")
    sup.append_json_string(ref_of(params), mode)
    params.append("}}}}")
    return params


function json_value_to_text(value: Option[json.Value]) -> string.String:
    var rendered = string.String.create()
    match value:
        Option.some as payload:
            sup.append_json_value(ref_of(rendered), payload.value)
        Option.none:
            pass
    return rendered


function line_count(value: str) -> int:
    var count: int = 0
    var index: ptr_uint = 0
    while index < value.len:
        if value.byte_at(index) == 10:
            count += 1
        index += 1
    if value.len > 0 and value.byte_at(value.len - 1) != 10:
        count += 1
    return count


function rstrip_text(value: str) -> str:
    var end = value.len
    while end > 0:
        let b = value.byte_at(end - 1)
        if b == 32 or b == 9 or b == 10 or b == 13 or b == 12:
            end -= 1
        else:
            break
    return unsafe: str(data = value.data, len = end)


function collect_array_values(value: Option[json.Value]) -> vec.Vec[json.Value]:
    var values = vec.Vec[json.Value].create()
    let arr = sup.j_arr(value)
    if arr == null:
        return values
    var index: ptr_uint = 0
    let count = sup.j_array_len(arr)
    while index < count:
        match sup.j_at(arr, index):
            Option.some as payload:
                values.push(payload.value)
            Option.none:
                pass
        index += 1
    return values


function collect_result_values(message: sup.Message) -> vec.Vec[json.Value]:
    return collect_array_values(sup.m_result(message))


function find_symbol(symbols: ref[vec.Vec[json.Value]], name: str) -> Option[json.Value]:
    var index: ptr_uint = 0
    while index < symbols.len():
        let item = symbols.get(index) else:
            break
        let value = unsafe: read(item)
        match sup.j_str_field(value, "name"):
            Option.some as found:
                if found.value.equal(name):
                    return Option[json.Value].some(value = value)
            Option.none:
                pass
        index += 1
    return Option[json.Value].none


function symbol_detail(symbols: ref[vec.Vec[json.Value]], name: str) -> Option[str]:
    match find_symbol(symbols, name):
        Option.some as payload:
            return sup.j_str_field(payload.value, "detail")
        Option.none:
            return Option[str].none


function children_names_of_symbol(symbol: Option[json.Value]) -> vec.Vec[str]:
    var names = vec.Vec[str].create()
    match symbol:
        Option.some as payload:
            var children = collect_array_values(sup.j_field(payload.value, "children"))
            var index: ptr_uint = 0
            while index < children.len():
                let item = children.get(index) else:
                    break
                match sup.j_str_field(unsafe: read(item), "name"):
                    Option.some as found:
                        names.push(found.value)
                    Option.none:
                        names.push("")
                index += 1
            children.release()
        Option.none:
            pass
    return names


function symbol_children_names(symbols: ref[vec.Vec[json.Value]], name: str) -> vec.Vec[str]:
    return children_names_of_symbol(find_symbol(symbols, name))


function find_symbol_child(symbols: ref[vec.Vec[json.Value]], parent_name: str, child_name: str) -> Option[json.Value]:
    let parent = find_symbol(symbols, parent_name)
    match parent:
        Option.some as payload:
            var children = collect_array_values(sup.j_field(payload.value, "children"))
            var found: Option[json.Value] = Option[json.Value].none
            var index: ptr_uint = 0
            while index < children.len():
                let item = children.get(index) else:
                    break
                let value = unsafe: read(item)
                match sup.j_str_field(value, "name"):
                    Option.some as name_payload:
                        if name_payload.value.equal(child_name):
                            found = Option[json.Value].some(value = value)
                            break
                    Option.none:
                        pass
                index += 1
            children.release()
            return found
        Option.none:
            return Option[json.Value].none


function walk_type_parameter_names(value: Option[json.Value], names: ref[vec.Vec[str]]) -> void:
    match value:
        Option.none:
            pass
        Option.some as payload:
            let arr = payload.value.as_array()
            if arr != null:
                var index: ptr_uint = 0
                let count = sup.j_array_len(arr)
                while index < count:
                    match sup.j_at(arr, index):
                        Option.some as element:
                            walk_type_parameter_names(Option[json.Value].some(value = element.value), names)
                        Option.none:
                            pass
                    index += 1
                return
            let kind = sup.j_int_field(payload.value, "kind")
            if opt_int_is(kind, 26):
                match sup.j_str_field(payload.value, "name"):
                    Option.some as found:
                        names.push(found.value)
                    Option.none:
                        names.push("")
            let children = sup.j_field(payload.value, "children")
            walk_type_parameter_names(children, names)


function array_int_at(arr: ptr[json.Array], index: ptr_uint) -> int:
    match sup.j_at(arr, index):
        Option.some as payload:
            match sup.j_int(Option[json.Value].some(value = payload.value)):
                Option.some as number:
                    return number.value
                Option.none:
                    return 0
        Option.none:
            return 0


function decode_semantic_tokens(data: Option[json.Value]) -> vec.Vec[SemanticToken]:
    var tokens = vec.Vec[SemanticToken].create()
    let arr = sup.j_arr(data)
    if arr == null:
        return tokens
    let count = sup.j_array_len(arr)
    var line: int = 0
    var character: int = 0
    var index: ptr_uint = 0
    while index + 4 < count:
        let delta_line = array_int_at(arr, index)
        let delta_char = array_int_at(arr, index + 1)
        let length = array_int_at(arr, index + 2)
        let token_type = array_int_at(arr, index + 3)
        let modifiers = array_int_at(arr, index + 4)
        line += delta_line
        if delta_line == 0:
            character += delta_char
        else:
            character = delta_char
        tokens.push(SemanticToken(
            line = line,
            character = character,
            length = length,
            token_type = token_type,
            modifiers = modifiers,
        ))
        index += 5
    return tokens


function find_string_token(tokens: ref[vec.Vec[SemanticToken]], line: int, token_type: int) -> Option[SemanticToken]:
    var index: ptr_uint = 0
    while index < tokens.len():
        let item = tokens.get(index) else:
            break
        let token = unsafe: read(item)
        if token.line == line and token.token_type == token_type:
            return Option[SemanticToken].some(value = token)
        index += 1
    return Option[SemanticToken].none


function find_range_for_start_line(value: Option[json.Value], line: int) -> Option[json.Value]:
    let arr = sup.j_arr(value)
    if arr == null:
        return Option[json.Value].none
    var index: ptr_uint = 0
    let count = sup.j_array_len(arr)
    while index < count:
        match sup.j_at(arr, index):
            Option.some as payload:
                let range = sup.range_of(payload.value)
                if opt_int_is(sup.range_start_line(range), line):
                    return range
            Option.none:
                pass
        index += 1
    return Option[json.Value].none


function find_range_in_values(values: ref[vec.Vec[json.Value]], line: int) -> Option[json.Value]:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        let range = sup.range_of(unsafe: read(item))
        if opt_int_is(sup.range_start_line(range), line):
            return range
        index += 1
    return Option[json.Value].none


function find_item_for_start_line(value: Option[json.Value], line: int) -> Option[json.Value]:
    let arr = sup.j_arr(value)
    if arr == null:
        return Option[json.Value].none
    var index: ptr_uint = 0
    let count = sup.j_array_len(arr)
    while index < count:
        match sup.j_at(arr, index):
            Option.some as payload:
                let range = sup.range_of(payload.value)
                if opt_int_is(sup.range_start_line(range), line):
                    return Option[json.Value].some(value = payload.value)
            Option.none:
                pass
        index += 1
    return Option[json.Value].none


function find_inlay_hint(result: Option[json.Value]) -> Option[json.Value]:
    let arr = sup.j_arr(result)
    if arr == null:
        return Option[json.Value].none
    var index: ptr_uint = 0
    let count = sup.j_array_len(arr)
    while index < count:
        match sup.j_at(arr, index):
            Option.some as payload:
                let position = sup.j_field(payload.value, "position")
                if opt_int_is(sup.j_int(sup.j_dig(position, "line")), 6):
                    match sup.j_str_field(payload.value, "label"):
                        Option.some as label:
                            if label.value.starts_with("a:"):
                                return Option[json.Value].some(value = payload.value)
                        Option.none:
                            pass
            Option.none:
                pass
        index += 1
    return Option[json.Value].none


function find_diag_at_line(message: Option[sup.Message], line: int) -> Option[json.Value]:
    match message:
        Option.none:
            return Option[json.Value].none
        Option.some as payload:
            let diagnostics = sup.m_diagnostics(payload.value)
            let arr = diagnostics else:
                return Option[json.Value].none
            var index: ptr_uint = 0
            let count = sup.j_array_len(arr)
            while index < count:
                match sup.j_at(arr, index):
                    Option.some as diag:
                        let range = sup.range_of(diag.value)
                        if opt_int_is(sup.range_start_line(range), line):
                            return Option[json.Value].some(value = diag.value)
                    Option.none:
                        pass
                index += 1
            return Option[json.Value].none


function diag_start_char(diag: Option[json.Value]) -> Option[int]:
    match diag:
        Option.some as payload:
            return sup.range_start_char(sup.range_of(payload.value))
        Option.none:
            return Option[int].none


function diag_end_char(diag: Option[json.Value]) -> Option[int]:
    match diag:
        Option.some as payload:
            return sup.range_end_char(sup.range_of(payload.value))
        Option.none:
            return Option[int].none


function completion_items_array(message: sup.Message) -> ptr[json.Array]?:
    match sup.m_result(message):
        Option.none:
            return null
        Option.some as payload:
            if payload.value.as_object() != null:
                return sup.j_arr(sup.j_field(payload.value, "items"))
            return payload.value.as_array()


function find_completion_item(items: ptr[json.Array]?, label: str) -> Option[json.Value]:
    if items == null:
        return Option[json.Value].none
    var index: ptr_uint = 0
    let count = sup.j_array_len(items)
    while index < count:
        match sup.j_at(items, index):
            Option.some as payload:
                match sup.j_str_field(payload.value, "label"):
                    Option.some as found:
                        if found.value.equal(label):
                            return Option[json.Value].some(value = payload.value)
                    Option.none:
                        pass
            Option.none:
                pass
        index += 1
    return Option[json.Value].none


function completion_labels(message: sup.Message) -> vec.Vec[str]:
    var labels = vec.Vec[str].create()
    let items = completion_items_array(message)
    if items == null:
        return labels
    var index: ptr_uint = 0
    let count = sup.j_array_len(items)
    while index < count:
        match sup.j_at(items, index):
            Option.some as payload:
                match sup.j_str_field(payload.value, "label"):
                    Option.some as found:
                        labels.push(found.value)
                    Option.none:
                        pass
            Option.none:
                pass
        index += 1
    return labels


function check_completion_field(
    ctx: ref[sup.CaseContext],
    labels: ref[vec.Vec[str]],
    field_name: str,
    line: int,
    character: int,
) -> void:
    if sup.str_vec_contains(labels, field_name):
        return
    var message = string.String.create()
    message.append("completion at ")
    message.append_format(f"#{line}")
    message.append(":")
    message.append_format(f"#{character}")
    message.append(" did not offer field ")
    message.append(field_name)
    message.append(" (got ")
    var got = sup.inspect_str_vec(labels)
    message.append(got.as_str())
    got.release()
    message.append(")")
    push_owned_failure(ctx, message)


function check_completion_static_field(
    ctx: ref[sup.CaseContext],
    labels: ref[vec.Vec[str]],
    field_name: str,
) -> void:
    if sup.str_vec_contains(labels, field_name):
        return
    var message = string.String.create()
    message.append("completion after P. did not offer static member ")
    message.append(field_name)
    message.append(" (got ")
    var got = sup.inspect_str_vec(labels)
    message.append(got.as_str())
    got.release()
    message.append(")")
    push_owned_failure(ctx, message)


function documentation_text(result: Option[json.Value]) -> Option[str]:
    let doc = sup.j_dig(result, "documentation")
    match doc:
        Option.some as payload:
            if payload.value.as_object() != null:
                return sup.j_str(sup.j_field(payload.value, "value"))
            return payload.value.as_string()
        Option.none:
            return Option[str].none


function hover_contents_value(result: Option[json.Value]) -> Option[str]:
    return sup.j_str(sup.j_dig(sup.j_dig(result, "contents"), "value"))


function check_quoted_contains(
    ctx: ref[sup.CaseContext],
    actual: Option[str],
    needle: str,
    prefix: str,
) -> void:
    let condition = sup.opt_str_contains(actual, needle)
    var message = string.String.create()
    message.append(prefix)
    match actual:
        Option.some as payload:
            sup.append_json_string(ref_of(message), payload.value)
        Option.none:
            message.append("\"\"")
    sup.ctx_check_owned(ctx, condition, message)


function check_quoted_text_contains(
    ctx: ref[sup.CaseContext],
    actual: str,
    needle: str,
    prefix: str,
) -> void:
    let condition = actual.contains_substring(needle)
    var message = string.String.create()
    message.append(prefix)
    sup.append_json_string(ref_of(message), actual)
    sup.ctx_check_owned(ctx, condition, message)


function check_quoted_text_not_contains(
    ctx: ref[sup.CaseContext],
    actual: str,
    needle: str,
    prefix: str,
) -> void:
    let condition = not actual.contains_substring(needle)
    var message = string.String.create()
    message.append(prefix)
    sup.append_json_string(ref_of(message), actual)
    sup.ctx_check_owned(ctx, condition, message)


function result_item_uris(message: sup.Message) -> vec.Vec[str]:
    var uris = vec.Vec[str].create()
    let items = sup.j_arr(sup.j_dig(sup.m_result(message), "items"))
    if items == null:
        return uris
    var index: ptr_uint = 0
    let count = sup.j_array_len(items)
    while index < count:
        match sup.j_at(items, index):
            Option.some as payload:
                match sup.j_str_field(payload.value, "uri"):
                    Option.some as found:
                        uris.push(found.value)
                    Option.none:
                        pass
            Option.none:
                pass
        index += 1
    return uris


function result_symbol_names(message: sup.Message) -> vec.Vec[str]:
    var names = vec.Vec[str].create()
    let items = sup.j_arr(sup.m_result(message))
    if items == null:
        return names
    var index: ptr_uint = 0
    let count = sup.j_array_len(items)
    while index < count:
        match sup.j_at(items, index):
            Option.some as payload:
                match sup.j_str_field(payload.value, "name"):
                    Option.some as found:
                        names.push(found.value)
                    Option.none:
                        pass
            Option.none:
                pass
        index += 1
    return names


function progress_uris(message: Option[sup.Message]) -> vec.Vec[str]:
    var uris = vec.Vec[str].create()
    match message:
        Option.none:
            pass
        Option.some as payload:
            let items = sup.j_arr(sup.j_dig(sup.j_dig(sup.m_field(payload.value, "params"), "value"), "items"))
            if items != null:
                var index: ptr_uint = 0
                let count = sup.j_array_len(items)
                while index < count:
                    match sup.j_at(items, index):
                        Option.some as item:
                            match sup.j_str_field(item.value, "uri"):
                                Option.some as found:
                                    uris.push(found.value)
                                Option.none:
                                    pass
                        Option.none:
                            pass
                    index += 1
    return uris


function progress_symbol_names(message: Option[sup.Message]) -> vec.Vec[str]:
    var names = vec.Vec[str].create()
    match message:
        Option.none:
            pass
        Option.some as payload:
            let items = sup.j_arr(sup.j_dig(sup.m_field(payload.value, "params"), "value"))
            if items != null:
                var index: ptr_uint = 0
                let count = sup.j_array_len(items)
                while index < count:
                    match sup.j_at(items, index):
                        Option.some as item:
                            match sup.j_str_field(item.value, "name"):
                                Option.some as found:
                                    names.push(found.value)
                                Option.none:
                                    pass
                        Option.none:
                            pass
                    index += 1
    return names


function registration_methods(message: sup.Message) -> vec.Vec[str]:
    var methods = vec.Vec[str].create()
    let registrations = sup.j_arr(sup.j_dig(sup.m_field(message, "params"), "registrations"))
    if registrations == null:
        return methods
    var index: ptr_uint = 0
    let count = sup.j_array_len(registrations)
    while index < count:
        match sup.j_at(registrations, index):
            Option.some as payload:
                match sup.j_str_field(payload.value, "method"):
                    Option.some as found:
                        methods.push(found.value)
                    Option.none:
                        pass
            Option.none:
                pass
        index += 1
    return methods

# ── cases ───────────────────────────────────────────────────────────────────

function case_capabilities_code_action_kinds(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let response = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let caps = sup.j_dig(sup.m_result(response), "capabilities")
    let kinds = sup.j_dig(sup.j_dig(caps, "codeActionProvider"), "codeActionKinds")
    let expected = array[str, 2]("quickfix", "source.fixAll")
    sup.ctx_eq_str_array_opt(ctx, kinds, expected.as_span(), "codeActionProvider.codeActionKinds")


function case_outline_generic_parameters(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", GENERIC_OUTLINE_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    var uri = sup.path_to_uri(path.as_str())
    var params = build_text_document_params(uri.as_str(), "")
    let response = sup.lsp_client_request(client, "textDocument/documentSymbol", params.as_str())
    params.release()

    var symbols = vec.Vec[json.Value].create()
    match sup.m_result(response):
        Option.some as result:
            sup.flatten_array_value(result.value, ref_of(symbols))
        Option.none:
            pass

    sup.ctx_eq_str(ctx, symbol_detail(ref_of(symbols), "MyOption"), "[T]", "variant keeps its generics in detail")
    sup.ctx_eq_str(ctx, symbol_detail(ref_of(symbols), "Pair"), "[A, B]", "struct keeps its generics in detail")
    sup.ctx_eq_str(ctx, symbol_detail(ref_of(symbols), "Holder"), "[K]", "interface keeps its generics in detail")

    var type_parameters = vec.Vec[str].create()
    match sup.m_result(response):
        Option.some as result:
            walk_type_parameter_names(Option[json.Value].some(value = result.value), ref_of(type_parameters))
        Option.none:
            pass
    var empty = vec.Vec[str].create()
    sup.ctx_eq_str_vec(ctx, ref_of(type_parameters), empty.as_span(), "outline must not contain TypeParameter symbols")
    empty.release()
    type_parameters.release()

    var variant_children = symbol_children_names(ref_of(symbols), "MyOption")
    let expected_arms = array[str, 2]("some", "none")
    sup.ctx_eq_str_vec(ctx, ref_of(variant_children), expected_arms.as_span(), "variant arms")
    variant_children.release()

    var struct_children = symbol_children_names(ref_of(symbols), "Pair")
    let expected_fields = array[str, 2]("first", "second")
    sup.ctx_eq_str_vec(ctx, ref_of(struct_children), expected_fields.as_span(), "struct fields")
    struct_children.release()

    var interface_children = symbol_children_names(ref_of(symbols), "Holder")
    let expected_methods = array[str, 1]("get")
    sup.ctx_eq_str_vec(ctx, ref_of(interface_children), expected_methods.as_span(), "interface methods")
    interface_children.release()

    let nested = find_symbol_child(ref_of(symbols), "Nested", "Leaf")
    let _ = sup.ctx_check(ctx, nested.is_some(), "nested struct Leaf missing from the outline")
    var nested_children = children_names_of_symbol(nested)
    let expected_nested = array[str, 1]("value")
    sup.ctx_eq_str_vec(
        ctx,
        ref_of(nested_children),
        expected_nested.as_span(),
        "nested struct field, with its own type parameter omitted",
    )
    nested_children.release()
    symbols.release()
    uri.release()
    path.release()


function case_capabilities_workspace_shape(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let response = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let caps = sup.j_dig(sup.m_result(response), "capabilities")
    let watched = sup.j_dig(sup.j_dig(caps, "workspace"), "didChangeWatchedFiles")
    sup.ctx_eq_nil(
        ctx,
        watched,
        "workspace.didChangeWatchedFiles must not be advertised (not a ServerCapabilities field)",
    )
    let supported = sup.j_bool(
        sup.j_dig(sup.j_dig(sup.j_dig(caps, "workspace"), "workspaceFolders"), "supported")
    )
    sup.ctx_eq_bool(ctx, supported, true, "workspace.workspaceFolders.supported")
    let workspace_diag = sup.j_bool(sup.j_dig(sup.j_dig(caps, "diagnosticProvider"), "workspaceDiagnostics"))
    sup.ctx_eq_bool(ctx, workspace_diag, true, "diagnosticProvider.workspaceDiagnostics")


function case_encoding_utf8_negotiation(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let capabilities = "{\"general\":{\"positionEncodings\":[\"utf-8\",\"utf-16\"]}}"
    let response = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    let caps = sup.j_dig(sup.m_result(response), "capabilities")
    sup.ctx_eq_str(
        ctx,
        sup.j_str(sup.j_dig(caps, "positionEncoding")),
        "utf-8",
        "advertised position encoding when the client offers utf-8",
    )

    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)

    var tokens_params = build_text_document_params(uri.as_str(), "")
    let tokens_response = sup.lsp_client_request(client, "textDocument/semanticTokens/full", tokens_params.as_str())
    tokens_params.release()
    let data = sup.j_dig(sup.m_result(tokens_response), "data")
    var tokens = decode_semantic_tokens(data)
    let token = find_string_token(ref_of(tokens), 5, 18)
    match token:
        Option.some as payload:
            let _ = sup.ctx_check(ctx, true, "no string token on the astral line")
            sup.ctx_eq_int(
                ctx, Option[int].some(value = payload.value.length), 6, "UTF-8 semantic token length (bytes)"
            )
        Option.none:
            let _ = sup.ctx_check(ctx, false, "no string token on the astral line")
    tokens.release()

    var hover_params = sup.position_params(path.as_str(), 5, 21)
    let hover_response = sup.lsp_client_request(client, "textDocument/hover", hover_params.as_str())
    hover_params.release()
    let range = sup.m_result_range(hover_response)
    let _ = sup.ctx_check(ctx, range.is_some(), "UTF-8 hover returned no range on a later line")
    if range.is_some():
        sup.ctx_eq_int(ctx, sup.range_start_char(range), 21, "UTF-8 hover range start")
        sup.ctx_eq_int(ctx, sup.range_end_char(range), 27, "UTF-8 hover range end")

    let message = sup.publish_for(client, uri.as_str(), 5.0, true)
    let diag = find_diag_at_line(message, 7)
    sup.ctx_eq_int(ctx, diag_start_char(diag), 21, "UTF-8 diagnostic start")

    path.release()
    uri.release()


function case_utf16_document_highlight(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    var params = sup.position_params(path.as_str(), 5, 20)
    let response = sup.lsp_client_request(client, "textDocument/documentHighlight", params.as_str())
    params.release()
    let range = find_range_for_start_line(sup.m_result(response), 5)
    let _ = sup.ctx_check(ctx, range.is_some(), "no document highlight on the astral line")
    if range.is_some():
        sup.ctx_eq_int(ctx, sup.range_start_char(range), 19, "highlight start (UTF-16)")
        sup.ctx_eq_int(ctx, sup.range_end_char(range), 25, "highlight end (UTF-16)")
    path.release()


function case_utf16_references(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    var params = sup.position_params_extra(
        path.as_str(),
        5,
        20,
        ",\"context\":{\"includeDeclaration\":true}",
    )
    let response = sup.lsp_client_request(client, "textDocument/references", params.as_str())
    params.release()
    let range = find_range_for_start_line(sup.m_result(response), 5)
    let _ = sup.ctx_check(ctx, range.is_some(), "no reference on the astral line")
    if range.is_some():
        sup.ctx_eq_int(ctx, sup.range_start_char(range), 19, "reference start (UTF-16)")
        sup.ctx_eq_int(ctx, sup.range_end_char(range), 25, "reference end (UTF-16)")
    path.release()


function case_utf16_semantic_token_length(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    var uri = sup.path_to_uri(path.as_str())
    var params = build_text_document_params(uri.as_str(), "")
    let response = sup.lsp_client_request(client, "textDocument/semanticTokens/full", params.as_str())
    params.release()
    let data = sup.j_dig(sup.m_result(response), "data")
    var tokens = decode_semantic_tokens(data)
    let token = find_string_token(ref_of(tokens), 5, 18)
    match token:
        Option.some as payload:
            let _ = sup.ctx_check(ctx, true, "no string token on the astral line")
            sup.ctx_eq_int(
                ctx,
                Option[int].some(value = payload.value.length),
                4,
                "semantic token length for \"😀\" (UTF-16 units)",
            )
        Option.none:
            let _ = sup.ctx_check(ctx, false, "no string token on the astral line")
    tokens.release()
    uri.release()
    path.release()


function case_utf16_diagnostic_range(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    let message = sup.publish_for(client, uri.as_str(), 5.0, true)
    let _ = sup.ctx_check(ctx, message.is_some(), "no diagnostics published")
    let diag = find_diag_at_line(message, 7)
    let _ = sup.ctx_check(ctx, diag.is_some(), "no diagnostic on the astral line")
    if diag.is_some():
        sup.ctx_eq_int(ctx, diag_start_char(diag), 19, "diagnostic start character (UTF-16)")
        sup.ctx_eq_int(ctx, diag_end_char(diag), 32, "diagnostic end character (UTF-16)")
    uri.release()
    path.release()


function case_utf16_hover_range(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    var params = sup.position_params(path.as_str(), 5, 20)
    let response = sup.lsp_client_request(client, "textDocument/hover", params.as_str())
    params.release()
    let range = sup.m_result_range(response)
    let _ = sup.ctx_check(ctx, range.is_some(), "hover returned no range")
    sup.ctx_eq_int(ctx, sup.range_start_char(range), 19, "hover range start (UTF-16)")
    sup.ctx_eq_int(ctx, sup.range_end_char(range), 25, "hover range end (UTF-16)")
    path.release()


function case_utf16_rename_edit(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    var params = sup.position_params_extra(path.as_str(), 5, 20, ",\"newName\":\"renamed\"")
    let response = sup.lsp_client_request(client, "textDocument/rename", params.as_str())
    params.release()
    var edits = vec.Vec[json.Value].create()
    let changes = sup.j_obj(sup.j_dig(sup.m_result(response), "changes"))
    if changes != null:
        sup.flatten_object_values(changes, ref_of(edits))
    let range = find_range_in_values(ref_of(edits), 5)
    let _ = sup.ctx_check(ctx, range.is_some(), "no rename edit on the astral line")
    if range.is_some():
        sup.ctx_eq_int(ctx, sup.range_start_char(range), 19, "rename edit start (UTF-16)")
        sup.ctx_eq_int(ctx, sup.range_end_char(range), 25, "rename edit end (UTF-16)")
    edits.release()
    path.release()


function case_utf16_inlay_hint(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var params = build_inlay_params(uri.as_str(), 0, 0, 10, 0)
    let response = sup.lsp_client_request(client, "textDocument/inlayHint", params.as_str())
    params.release()
    let hint = find_inlay_hint(sup.m_result(response))
    let _ = sup.ctx_check(ctx, hint.is_some(), "no argument hint on the astral call line")
    if hint.is_some():
        let hint_value = hint.unwrap()
        let position = sup.j_field(hint_value, "position")
        sup.ctx_eq_int(ctx, sup.j_int(sup.j_dig(position, "character")), 23, "inlay hint position (UTF-16)")
    uri.release()
    path.release()


function case_utf16_selection_range(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", UTF16_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var params = build_selection_range_params(uri.as_str(), 5, 20)
    let response = sup.lsp_client_request(client, "textDocument/selectionRange", params.as_str())
    params.release()
    let first = sup.j_index(sup.m_result(response), 0)
    let range = sup.j_dig(first, "range")
    let _ = sup.ctx_check(ctx, range.is_some(), "selectionRange returned no range")
    sup.ctx_eq_int(ctx, sup.range_start_char(range), 19, "selection range start (UTF-16)")
    sup.ctx_eq_int(ctx, sup.range_end_char(range), 25, "selection range end (UTF-16)")
    uri.release()
    path.release()


function formatting_new_text(message: sup.Message) -> Option[str]:
    let first = sup.j_index(sup.m_result(message), 0)
    return sup.j_str(sup.j_dig(first, "newText"))


function case_utf16_did_change(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", DID_CHANGE_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var change = build_did_change_range(uri.as_str(), 2, 1, 19, 1, 20, "replaced")
    sup.lsp_client_notify(client, "textDocument/didChange", change.as_str())
    change.release()
    var params = build_text_document_params(uri.as_str(), ",\"options\":{\"tabSize\":4,\"insertSpaces\":true}")
    let response = sup.lsp_client_request(client, "textDocument/formatting", params.as_str())
    params.release()
    let new_text = formatting_new_text(response)
    let _ = sup.ctx_check(ctx, new_text.is_some(), "formatting returned no edit")
    match new_text:
        Option.some as payload:
            let value = payload.value
            let _ = sup.ctx_check(
                ctx, value.contains_substring("replaced"), "didChange did not insert the replacement text"
            )
            let _ = sup.ctx_check(
                ctx,
                not value.contains_substring("1replaced"),
                "didChange used scalar columns: the replacement landed after the '1'",
            )
            let _ = sup.ctx_check(
                ctx,
                value.contains_substring("let s = \"😀\" + replaced"),
                "didChange landed on the wrong line: positions must be absolute",
            )
        Option.none:
            pass
    uri.release()
    path.release()


function case_did_change_whole_document_replace(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", WHOLE_REPLACE_OLD)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    let _ = sup.publish_for(client, uri.as_str(), 5.0, false)
    let _ = sup.settled_diagnostics_count(client, uri.as_str(), 5.0)
    let old_line_count = line_count(WHOLE_REPLACE_OLD)
    var change = build_did_change_range(uri.as_str(), 2, 0, 0, old_line_count, 0, WHOLE_REPLACE_NEW)
    sup.lsp_client_notify(client, "textDocument/didChange", change.as_str())
    change.release()

    var params = build_text_document_params(uri.as_str(), ",\"options\":{\"tabSize\":4,\"insertSpaces\":true}")
    let response = sup.lsp_client_request(client, "textDocument/formatting", params.as_str())
    params.release()
    let new_text = formatting_new_text(response)
    let _ = sup.ctx_check(ctx, new_text.is_some(), "formatting returned no edit")
    match new_text:
        Option.some as payload:
            let value = payload.value
            let _ = sup.ctx_check(ctx, value.contains_substring("new_value"), "replacement text is missing")
            let _ = sup.ctx_check(
                ctx,
                not value.contains_substring("old_value"),
                "replacement kept the old document: the range end did not reach the text end",
            )
        Option.none:
            pass

    let diagnostics = sup.settled_diagnostics_count(client, uri.as_str(), 5.0)
    sup.ctx_eq_int(
        ctx,
        Option[int].some(value = int<-diagnostics),
        0,
        "replaced document should have no diagnostics",
    )
    uri.release()
    path.release()


function case_ascii_outputs_unchanged(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", ASCII_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)

    var tokens_params = build_text_document_params(uri.as_str(), "")
    let tokens_response = sup.lsp_client_request(client, "textDocument/semanticTokens/full", tokens_params.as_str())
    tokens_params.release()
    let data = sup.j_dig(sup.m_result(tokens_response), "data")
    var tokens = decode_semantic_tokens(data)
    let token = find_string_token(ref_of(tokens), 5, 18)
    match token:
        Option.some as payload:
            let _ = sup.ctx_check(ctx, true, "no string token on the ASCII line")
            sup.ctx_eq_int(ctx, Option[int].some(value = payload.value.length), 5, "ASCII semantic token length")
        Option.none:
            let _ = sup.ctx_check(ctx, false, "no string token on the ASCII line")
    tokens.release()

    var hover_params = sup.position_params(path.as_str(), 5, 20)
    let hover_response = sup.lsp_client_request(client, "textDocument/hover", hover_params.as_str())
    hover_params.release()
    let range = sup.m_result_range(hover_response)
    if range.is_some():
        sup.ctx_eq_int(ctx, sup.range_start_char(range), 20, "ASCII hover range start")
        sup.ctx_eq_int(ctx, sup.range_end_char(range), 26, "ASCII hover range end")

    let message = sup.publish_for(client, uri.as_str(), 5.0, true)
    let diag = find_diag_at_line(message, 6)
    sup.ctx_eq_int(ctx, diag_start_char(diag), 20, "ASCII diagnostic start")
    uri.release()
    path.release()


function case_code_action_returned_kind(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", SIMPLE_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var params = build_code_action_params(uri.as_str())
    let response = sup.lsp_client_request(client, "textDocument/codeAction", params.as_str())
    params.release()
    let action = sup.j_index(sup.m_result(response), 0)
    let _ = sup.ctx_check(ctx, action.is_some(), "no quickfix returned")
    if action.is_some():
        let action_value = action.unwrap()
        sup.ctx_eq_str(ctx, sup.j_str_field(action_value, "kind"), "quickfix", "returned code action kind")
    uri.release()
    path.release()


function case_completion_resolve_docs(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", DOCS_SOURCE)
    var params = sup.position_params(path.as_str(), 6, 13)
    sup.open_document(client, path.as_str(), 1)
    let list = sup.lsp_client_request(client, "textDocument/completion", params.as_str())
    params.release()
    let items = completion_items_array(list)
    let item = find_completion_item(items, "foo")
    let _ = sup.ctx_check(ctx, item.is_some(), "completion did not offer foo")
    match item:
        Option.none:
            path.release()
            return
        Option.some as item_payload:
            let resolved = sup.lsp_client_request_value(client, "completionItem/resolve", item_payload.value)
            let documentation = documentation_text(sup.m_result(resolved))
            let _ = sup.ctx_check(
                ctx,
                sup.opt_str_contains(documentation, "Adds two numbers."),
                "completionItem/resolve returned no documentation for foo",
            )
    path.release()


function case_completion_resolve_preserves_item(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", DOCS_SOURCE)
    var params = sup.position_params(path.as_str(), 6, 13)
    sup.open_document(client, path.as_str(), 1)
    let list = sup.lsp_client_request(client, "textDocument/completion", params.as_str())
    params.release()
    let items = completion_items_array(list)
    let item = find_completion_item(items, "foo")
    let _ = sup.ctx_check(ctx, item.is_some(), "completion did not offer foo")
    match item:
        Option.none:
            path.release()
            return
        Option.some as item_payload:
            let resolved = sup.lsp_client_request_value(client, "completionItem/resolve", item_payload.value)
            let resolved_result = sup.m_result(resolved)
            let documentation = documentation_text(resolved_result)
            let _ = sup.ctx_check(
                ctx,
                sup.opt_str_contains(documentation, "Adds two numbers."),
                "completionItem/resolve returned no documentation for foo",
            )
            let fields = array[str, 5]("kind", "detail", "insertText", "sortText", "data")
            var field_index: ptr_uint = 0
            while field_index < 5:
                let field_name = fields[field_index]
                let actual = sup.j_dig(resolved_result, field_name)
                let expected = sup.j_field(item_payload.value, field_name)
                var label = string.String.create()
                label.append("resolved item field ")
                label.append(field_name)
                sup.ctx_eq_value(ctx, actual, expected, label.as_str())
                label.release()
                field_index += 1
    path.release()


function case_completion_incomplete_dot_receiver(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", INCOMPLETE_DOT_SOURCE)
    sup.open_document(client, path.as_str(), 1)
    let lines = array[int, 3](12, 13, 15)
    let characters = array[int, 3](19, 14, 19)
    var index: ptr_uint = 0
    while index < 3:
        let line = lines[index]
        let character = characters[index]
        var params = sup.position_params(path.as_str(), line, character)
        let list = sup.lsp_client_request(client, "textDocument/completion", params.as_str())
        params.release()
        var labels = completion_labels(list)
        check_completion_field(ctx, ref_of(labels), "x", line, character)
        check_completion_field(ctx, ref_of(labels), "y", line, character)
        labels.release()
        index += 1

    var static_params = sup.position_params(path.as_str(), 16, 14)
    let static_list = sup.lsp_client_request(client, "textDocument/completion", static_params.as_str())
    static_params.release()
    var static_labels = completion_labels(static_list)
    check_completion_static_field(ctx, ref_of(static_labels), "origin")
    static_labels.release()
    path.release()


function case_hover_aliased_enum_member(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var enums_path = sup.write_fixture(
        ctx.root.as_str(), "enums.mt", "public enum Color: int\n    red = 1\n    blue = 2\n"
    )
    enums_path.release()
    var alias_path = sup.write_fixture(
        ctx.root.as_str(),
        "alias.mt",
        "import enums as e\n\npublic type ColorAlias = e.Color\n",
    )
    alias_path.release()
    var path = sup.write_fixture(
        ctx.root.as_str(),
        "main.mt",
        "import alias as a\n\nfunction main() -> int:\n    let c = a.ColorAlias.red\n    return 0\n",
    )
    sup.open_document(client, path.as_str(), 1)
    var params = sup.position_params(path.as_str(), 3, 25)
    let response = sup.lsp_client_request(client, "textDocument/hover", params.as_str())
    params.release()
    let value = hover_contents_value(sup.m_result(response))
    check_quoted_contains(
        ctx,
        value,
        "red: Color = 1",
        "hover on an enum member behind a type alias returned ",
    )
    check_quoted_contains(
        ctx,
        value,
        "*From enums*",
        "aliased enum member hover did not name the owning module: ",
    )
    path.release()


function case_capabilities_ranges_formatting(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let response = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let caps = sup.j_dig(sup.m_result(response), "capabilities")
    let ranges_support = sup.j_bool(
        sup.j_dig(sup.j_dig(caps, "documentRangeFormattingProvider"), "rangesSupport")
    )
    sup.ctx_eq_bool(ctx, ranges_support, true, "documentRangeFormattingProvider.rangesSupport")


function case_formatting_ranges(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let source = "function main() -> int:\n    let x = 1   \n    return x\n"
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", source)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var params = build_ranges_formatting_params(uri.as_str(), 1, 0, 2, 0)
    let response = sup.lsp_client_request(client, "textDocument/rangesFormatting", params.as_str())
    params.release()
    let _ = sup.ctx_check(ctx, true, "rangesFormatting did not return an array")
    let edit = find_item_for_start_line(sup.m_result(response), 1)
    let _ = sup.ctx_check(ctx, edit.is_some(), "rangesFormatting produced no edit for the requested range")
    if edit.is_some():
        let edit_value = edit.unwrap()
        let range = sup.range_of(edit_value)
        sup.ctx_eq_int(ctx, sup.range_end_line(range), 2, "edit end line")
        let new_text = sup.j_str_field(edit_value, "newText")
        var stripped: Option[str] = Option[str].none
        match new_text:
            Option.some as payload:
                stripped = Option[str].some(value = rstrip_text(payload.value))
            Option.none:
                stripped = Option[str].some(value = "")
        sup.ctx_eq_str(ctx, stripped, "    let x = 1", "formatted range text")
    uri.release()
    path.release()


function case_workspace_refresh_endpoints(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let capabilities = "{\"textDocument\":{\"diagnostic\":{}},\"workspace\":{\"diagnostics\":{\"refreshSupport\":true},\"codeLens\":{\"refreshSupport\":true},\"semanticTokens\":{\"refreshSupport\":true},\"inlayHint\":{\"refreshSupport\":true}}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", SIMPLE_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var changed = string.String.from_str(SIMPLE_SOURCE)
    changed.append("\n")
    var change = build_did_change_full(uri.as_str(), 2, changed.as_str())
    sup.lsp_client_notify(client, "textDocument/didChange", change.as_str())
    change.release()
    changed.release()

    let methods = array[str, 4](
        "workspace/diagnostic/refresh",
        "workspace/codeLens/refresh",
        "workspace/semanticTokens/refresh",
        "workspace/inlayHint/refresh",
    )
    var index: ptr_uint = 0
    while index < 4:
        let method_name = methods[index]
        let request = sup.lsp_client_wait_server_request(client, method_name, 2.0)
        var message = string.String.create()
        message.append("no ")
        message.append(method_name)
        message.append(" after a content change")
        let _ = sup.ctx_check_owned(ctx, request.is_some(), message)
        index += 1
    uri.release()
    path.release()


function case_workspace_multi_root(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var root_a = path_ops.join(ctx.root.as_str(), "a")
    var root_b = path_ops.join(ctx.root.as_str(), "b")
    var path_a = sup.write_fixture(root_a.as_str(), "a.mt", MULTI_ROOT_A)
    var path_b = sup.write_fixture(root_b.as_str(), "b.mt", MULTI_ROOT_B)
    var uri_a = sup.path_to_uri(root_a.as_str())
    var uri_b = sup.path_to_uri(root_b.as_str())
    var folders = string.String.create()
    folders.append("[{\"uri\":")
    sup.append_json_string(ref_of(folders), uri_a.as_str())
    folders.append(",\"name\":\"A\"},{\"uri\":")
    sup.append_json_string(ref_of(folders), uri_b.as_str())
    folders.append(",\"name\":\"B\"}]")
    let _ = sup.lsp_initialize(client, root_a.as_str(), "{}", folders.as_str())
    folders.release()

    var query = build_query_params("multi_root_b")
    let first = sup.lsp_client_request(client, "workspace/symbol", query.as_str())
    var first_names = result_symbol_names(first)
    let _ = sup.ctx_check(
        ctx,
        sup.str_vec_contains(ref_of(first_names), "multi_root_b"),
        "symbol from the added workspace folder is missing",
    )
    first_names.release()

    var change = build_did_change_workspace_folders_params(uri_b.as_str())
    sup.lsp_client_notify(client, "workspace/didChangeWorkspaceFolders", change.as_str())
    change.release()
    let second = sup.lsp_client_request(client, "workspace/symbol", query.as_str())
    query.release()
    var second_names = result_symbol_names(second)
    let _ = sup.ctx_check(
        ctx,
        not sup.str_vec_contains(ref_of(second_names), "multi_root_b"),
        "symbol survived removal of its workspace folder",
    )
    second_names.release()
    uri_a.release()
    uri_b.release()
    path_a.release()
    path_b.release()
    root_a.release()
    root_b.release()


function case_progress_workspace_diagnostic(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let capabilities = "{\"textDocument\":{\"diagnostic\":{}},\"window\":{\"workDoneProgress\":true}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    var path = sup.write_fixture(ctx.root.as_str(), "open.mt", PULL_OPEN_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    let params = "{\"previousResultIds\":[],\"workDoneToken\":\"wd\",\"partialResultToken\":\"pd\"}"
    let response = sup.lsp_client_request(client, "workspace/diagnostic", params)
    let items = sup.j_dig(sup.m_result(response), "items")
    sup.ctx_eq_int(
        ctx,
        Option[int].some(value = int<-sup.j_array_like_len(items)),
        0,
        "partial workspace report final items",
    )
    let begin_msg = sup.lsp_client_wait_notification(
        client,
        "$/progress",
        2.0,
        sup.notification_filter_progress("wd", false, "begin"),
    )
    let _ = sup.ctx_check(ctx, begin_msg.is_some(), "no workDone progress begin")
    let partial = sup.lsp_client_wait_notification(
        client,
        "$/progress",
        2.0,
        sup.notification_filter_progress("pd", true, ""),
    )
    let _ = sup.ctx_check(ctx, partial.is_some(), "no partial workspace diagnostic result")
    if partial.is_some():
        var uris = progress_uris(partial)
        let _ = sup.ctx_check(
            ctx,
            sup.str_vec_contains(ref_of(uris), uri.as_str()),
            "partial workspace report omitted the open document",
        )
        uris.release()
    let end_msg = sup.lsp_client_wait_notification(
        client,
        "$/progress",
        2.0,
        sup.notification_filter_progress("wd", false, "end"),
    )
    let _ = sup.ctx_check(ctx, end_msg.is_some(), "no workDone progress end")
    uri.release()
    path.release()


function case_progress_workspace_symbol(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let capabilities = "{\"window\":{\"workDoneProgress\":true}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", SIMPLE_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    sup.open_document(client, path.as_str(), 1)
    var params = build_workspace_symbol_progress_params("main", "sw", "sp")
    let response = sup.lsp_client_request(client, "workspace/symbol", params.as_str())
    params.release()
    sup.ctx_eq_int(
        ctx,
        Option[int].some(value = int<-sup.j_array_like_len(sup.m_result(response))),
        0,
        "partial workspace symbol final result",
    )
    let partial = sup.lsp_client_wait_notification(
        client,
        "$/progress",
        2.0,
        sup.notification_filter_progress("sp", false, ""),
    )
    let _ = sup.ctx_check(ctx, partial.is_some(), "no partial workspace symbol result")
    if partial.is_some():
        var names = progress_symbol_names(partial)
        let _ = sup.ctx_check(
            ctx,
            sup.str_vec_contains(ref_of(names), "main"),
            "partial workspace symbol result omitted main",
        )
        names.release()
    let begin_msg = sup.lsp_client_wait_notification(
        client,
        "$/progress",
        2.0,
        sup.notification_filter_progress("sw", false, "begin"),
    )
    let _ = sup.ctx_check(ctx, begin_msg.is_some(), "no workspace symbol progress begin")
    let end_msg = sup.lsp_client_wait_notification(
        client,
        "$/progress",
        2.0,
        sup.notification_filter_progress("sw", false, "end"),
    )
    let _ = sup.ctx_check(ctx, end_msg.is_some(), "no workspace symbol progress end")
    uri.release()
    path.release()


function case_workspace_will_rename_files(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var helper = sup.write_fixture(ctx.root.as_str(), "helper.mt", HELPER_SOURCE)
    var user = sup.write_fixture(ctx.root.as_str(), "user.mt", USER_SOURCE)
    var new_path = path_ops.join(ctx.root.as_str(), "util.mt")
    var old_uri = sup.path_to_uri(helper.as_str())
    var new_uri = sup.path_to_uri(new_path.as_str())
    var params = build_will_rename_params(old_uri.as_str(), new_uri.as_str())
    let response = sup.lsp_client_request_timeout(client, "workspace/willRenameFiles", params.as_str(), 2.0)
    params.release()
    if sup.m_timed_out(response):
        let _ = sup.ctx_check(ctx, false, "workspace/willRenameFiles did not respond within 2s")
        old_uri.release()
        new_uri.release()
        helper.release()
        user.release()
        new_path.release()
        return

    let changes = sup.j_obj(sup.j_dig(sup.m_result(response), "changes"))
    var user_edits: ptr[json.Array]?= null
    if changes != null:
        let count = sup.object_entry_count(changes)
        var index: ptr_uint = 0
        while index < count:
            match sup.object_entry_key(changes, index):
                Option.some as key:
                    if key.value.ends_with("/user.mt"):
                        match sup.object_entry_value(changes, index):
                            Option.some as entry_value:
                                user_edits = sup.j_arr(Option[json.Value].some(value = entry_value.value))
                            Option.none:
                                user_edits = null
                        break
                Option.none:
                    pass
            index += 1

    var has_user_edits = false
    if user_edits != null:
        has_user_edits = sup.j_array_len(user_edits) > 0
    let _ = sup.ctx_check(
        ctx,
        has_user_edits,
        "workspace/willRenameFiles returned no edit rewriting user.mt's import",
    )
    if has_user_edits and user_edits != null:
        match sup.j_at(user_edits, 0):
            Option.some as first:
                let new_text = sup.j_str_field(first.value, "newText")
                var text_value: str = ""
                match new_text:
                    Option.some as payload:
                        text_value = payload.value
                    Option.none:
                        pass
                check_quoted_text_contains(ctx, text_value, "util", "import rewrite does not name util: ")
                check_quoted_text_not_contains(ctx, text_value, "helper", "import rewrite still names helper: ")
            Option.none:
                pass
    old_uri.release()
    new_uri.release()
    helper.release()
    user.release()
    new_path.release()


function case_workspace_watched_files(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var path = sup.write_fixture(ctx.root.as_str(), "watched.mt", WATCHED_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    let capabilities = "{\"workspace\":{\"didChangeWatchedFiles\":{\"dynamicRegistration\":true}}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    let registration = sup.lsp_client_wait_server_request(client, "client/registerCapability", 2.0)
    let _ = sup.ctx_check(ctx, registration.is_some(), "no client/registerCapability after initialized")
    if registration.is_some():
        let registration_message = registration.unwrap()
        var methods = registration_methods(registration_message)
        var message = string.String.create()
        message.append("watched files were not dynamically registered: ")
        var got = sup.inspect_str_vec(ref_of(methods))
        message.append(got.as_str())
        got.release()
        let _ = sup.ctx_check_owned(
            ctx,
            sup.str_vec_contains(ref_of(methods), "workspace/didChangeWatchedFiles"),
            message,
        )
        methods.release()

    var watched_query = build_query_params("watched_one")
    let _ = sup.lsp_client_request(client, "workspace/symbol", watched_query.as_str())
    watched_query.release()
    match fs.write_text(path.as_str(), WATCHED_UPDATED):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    var change = build_watched_files_params(uri.as_str())
    sup.lsp_client_notify(client, "workspace/didChangeWatchedFiles", change.as_str())
    change.release()
    var query = build_query_params("watched_two")
    let response = sup.lsp_client_request(client, "workspace/symbol", query.as_str())
    query.release()
    var labels = result_symbol_names(response)
    let _ = sup.ctx_check(
        ctx,
        sup.str_vec_contains(ref_of(labels), "watched_two"),
        "an on-disk change did not reach the workspace index without reopening",
    )
    labels.release()
    uri.release()
    path.release()


function case_pull_document_full_unchanged(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", PULL_OPEN_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    let capabilities = "{\"textDocument\":{\"diagnostic\":{}}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    sup.open_document(client, path.as_str(), 2)

    var params = build_pull_diagnostic_params(uri.as_str())
    let first = sup.lsp_client_request(client, "textDocument/diagnostic", params.as_str())
    params.release()
    sup.ctx_eq_str(ctx, sup.j_str(sup.j_dig(sup.m_result(first), "kind")), "full", "first pull report kind")
    let items = sup.j_dig(sup.m_result(first), "items")
    let _ = sup.ctx_check(
        ctx,
        sup.j_array_like_len(items) > 0,
        "first pull report carried no diagnostics",
    )
    let result_id = sup.j_str(sup.j_dig(sup.m_result(first), "resultId"))
    let _ = sup.ctx_check(ctx, result_id.is_some(), "first pull report carried no resultId")
    var second_params = build_pull_diagnostic_previous_params(uri.as_str(), result_id)
    let second = sup.lsp_client_request(client, "textDocument/diagnostic", second_params.as_str())
    second_params.release()
    sup.ctx_eq_str(
        ctx,
        sup.j_str(sup.j_dig(sup.m_result(second), "kind")),
        "unchanged",
        "repeat pull report kind",
    )
    uri.release()
    path.release()


function case_pull_workspace_scope(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var open_path = sup.write_fixture(ctx.root.as_str(), "open.mt", PULL_OPEN_SOURCE)
    var closed_path = sup.write_fixture(ctx.root.as_str(), "closed.mt", PULL_CLOSED_SOURCE)
    let capabilities = "{\"textDocument\":{\"diagnostic\":{}}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    sup.open_document(client, open_path.as_str(), 1)
    let response = sup.lsp_client_request(client, "workspace/diagnostic", "{\"previousResultIds\":[]}")
    var uris = result_item_uris(response)
    let _ = sup.ctx_check(
        ctx,
        sup.str_vec_any_ends_with(ref_of(uris), "/closed.mt"),
        "workspace/diagnostic omitted the unopened workspace file closed.mt",
    )
    uris.release()
    open_path.release()
    closed_path.release()


function case_pull_refresh_after_import_change(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var dep = sup.write_fixture(ctx.root.as_str(), "dep.mt", DEP_SOURCE)
    var user = sup.write_fixture(ctx.root.as_str(), "user.mt", USER_OF_DEP_SOURCE)
    let capabilities = "{\"textDocument\":{\"diagnostic\":{}},\"workspace\":{\"diagnostics\":{\"refreshSupport\":true}}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    sup.open_document(client, user.as_str(), 1)
    sup.open_document(client, dep.as_str(), 1)
    var dep_uri = sup.path_to_uri(dep.as_str())
    var change = build_did_change_full(dep_uri.as_str(), 2, DEP_UPDATED)
    sup.lsp_client_notify(client, "textDocument/didChange", change.as_str())
    change.release()
    let refresh = sup.lsp_client_wait_server_request(client, "workspace/diagnostic/refresh", 2.0)
    let _ = sup.ctx_check(
        ctx,
        refresh.is_some(),
        "no workspace/diagnostic/refresh after a dependency change",
    )
    dep_uri.release()
    dep.release()
    user.release()


function case_publish_diagnostics_version(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", ERROR_SOURCE)
    var uri = sup.path_to_uri(path.as_str())
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    sup.open_document(client, path.as_str(), 9)
    let message = sup.publish_for(client, uri.as_str(), 5.0, true)
    let _ = sup.ctx_check(ctx, message.is_some(), "no diagnostics published")
    if message.is_some():
        let payload = message.unwrap()
        let version = sup.j_int(sup.j_dig(sup.m_field(payload, "params"), "version"))
        sup.ctx_eq_int(ctx, version, 9, "publishDiagnostics.version")
    uri.release()
    path.release()


function case_lifecycle_server_info(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let response = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let info = sup.j_dig(sup.m_result(response), "serverInfo")
    let name = sup.j_str(sup.j_dig(info, "name"))
    let version = sup.j_str(sup.j_dig(info, "version"))
    let _ = sup.ctx_check(ctx, sup.text_length(name) > 0, "serverInfo.name is missing")
    let _ = sup.ctx_check(ctx, sup.text_length(version) > 0, "serverInfo.version is missing")
    let experimental = sup.j_dig(sup.j_dig(sup.m_result(response), "experimental"), "milkTea")
    sup.ctx_eq_bool(
        ctx,
        sup.j_bool(sup.j_dig(experimental, "documentContext")),
        true,
        "experimental.milkTea.documentContext",
    )
    sup.ctx_eq_bool(
        ctx,
        sup.j_bool(sup.j_dig(experimental, "debugInfo")),
        true,
        "experimental.milkTea.debugInfo",
    )


function case_lifecycle_pre_init_request(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var path = path_ops.join(ctx.root.as_str(), "main.mt")
    var params = sup.position_params(path.as_str(), 0, 0)
    let response = sup.lsp_client_request(client, "textDocument/hover", params.as_str())
    params.release()
    sup.ctx_eq_int(ctx, sup.m_error_code(response), -32002, "request before initialize")
    path.release()


function case_lifecycle_duplicate_initialize(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    var params = sup.initialize_params_json(ctx.root.as_str(), "{}", "")
    let response = sup.lsp_client_request(client, "initialize", params.as_str())
    params.release()
    sup.ctx_eq_int(ctx, sup.m_error_code(response), -32600, "second initialize")


function case_lifecycle_post_shutdown_request(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let _ = sup.lsp_client_request(client, "shutdown", "null")
    var path = path_ops.join(ctx.root.as_str(), "main.mt")
    var params = sup.position_params(path.as_str(), 0, 0)
    let response = sup.lsp_client_request(client, "textDocument/hover", params.as_str())
    params.release()
    sup.ctx_eq_int(ctx, sup.m_error_code(response), -32600, "request after shutdown")
    path.release()


function case_lifecycle_exit_without_shutdown(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    sup.lsp_client_notify(client, "exit", "{}")
    let status = sup.lsp_client_wait_for_exit(client, 3.0)
    sup.ctx_eq_int(ctx, status, 1, "exit status without shutdown")


function case_lifecycle_exit_after_shutdown(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    let _ = sup.lsp_client_request(client, "shutdown", "null")
    sup.lsp_client_notify(client, "exit", "{}")
    let status = sup.lsp_client_wait_for_exit(client, 3.0)
    sup.ctx_eq_int(ctx, status, 0, "exit status after shutdown")


function case_cancel_completed_id_reuse(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var path = sup.write_fixture(ctx.root.as_str(), "main.mt", SIMPLE_SOURCE)
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), "{}", "")
    sup.open_document(client, path.as_str(), 1)
    var params = sup.position_params(path.as_str(), 1, 9)
    let first = sup.lsp_client_request_with_id(
        client,
        "textDocument/hover",
        params.as_str(),
        7,
        client.timeout_seconds,
    )
    let _ = sup.ctx_check(
        ctx,
        not sup.m_timed_out(first) and not sup.m_has_error(first),
        "the first request did not complete",
    )
    sup.lsp_client_notify(client, "$/cancelRequest", "{\"id\":7}")
    let second = sup.lsp_client_request_with_id(
        client,
        "textDocument/hover",
        params.as_str(),
        7,
        client.timeout_seconds,
    )
    let _ = sup.ctx_check(
        ctx,
        opt_int_differs(sup.m_error_code(second), -32800),
        "a completed request id cancelled a later request that reused it",
    )
    params.release()
    path.release()


function case_workspace_package_dependencies(ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    var lib_manifest = sup.write_fixture(ctx.root.as_str(), "lib/package.toml", PKG_DEP_LIB_MANIFEST)
    var lib_source = sup.write_fixture(ctx.root.as_str(), "lib/src/demo/lib/math.mt", PKG_DEP_LIB_SOURCE)
    var app_manifest = sup.write_fixture(ctx.root.as_str(), "app/package.toml", PKG_DEP_APP_MANIFEST)
    var app_source = sup.write_fixture(ctx.root.as_str(), "app/src/demo/app/main.mt", PKG_DEP_MAIN_SOURCE)
    var app_uri = sup.path_to_uri(app_source.as_str())
    let capabilities = "{\"textDocument\":{\"diagnostic\":{}}}"
    let _ = sup.lsp_initialize(client, ctx.root.as_str(), capabilities, "")
    sup.open_document(client, app_source.as_str(), 1)

    var diag_params = build_pull_diagnostic_params(app_uri.as_str())
    let diag_response = sup.lsp_client_request(client, "textDocument/diagnostic", diag_params.as_str())
    diag_params.release()
    sup.ctx_eq_str(
        ctx,
        sup.j_str(sup.j_dig(sup.m_result(diag_response), "kind")),
        "full",
        "package dependency diagnostic kind",
    )
    let items = sup.j_arr(sup.j_dig(sup.m_result(diag_response), "items"))
    sup.ctx_eq_int(
        ctx,
        Option[int].some(value = int<-sup.j_array_len_opt(items)),
        0,
        "package dependency diagnostics",
    )

    var definition_params = sup.position_params(app_source.as_str(), 3, 17)
    let definition_response = sup.lsp_client_request(
        client,
        "textDocument/definition",
        definition_params.as_str(),
    )
    definition_params.release()
    var definition_text = json_value_to_text(sup.m_result(definition_response))
    defer: definition_text.release()
    let _ = sup.ctx_check(
        ctx,
        definition_text.as_str().contains_substring("/lib/src/demo/lib/math.mt"),
        "definition did not resolve into the dependency package",
    )

    var config_params = build_did_change_configuration_dependency_params("frozen")
    sup.lsp_client_notify(client, "workspace/didChangeConfiguration", config_params.as_str())
    config_params.release()
    var frozen_params = build_pull_diagnostic_params(app_uri.as_str())
    let frozen_response = sup.lsp_client_request(
        client,
        "textDocument/diagnostic",
        frozen_params.as_str(),
    )
    frozen_params.release()
    var frozen_text = json_value_to_text(sup.j_dig(sup.m_result(frozen_response), "items"))
    defer: frozen_text.release()
    let _ = sup.ctx_check(
        ctx,
        frozen_text.as_str().contains_substring("package.lock"),
        "frozen mode did not surface a lockfile diagnostic",
    )
    app_uri.release()
    lib_manifest.release()
    lib_source.release()
    app_manifest.release()
    app_source.release()

# ── registry ────────────────────────────────────────────────────────────────

public function case_count() -> ptr_uint:
    return 40


public function case_name_at(index: ptr_uint) -> str:
    if index == 0: return "capabilities/code-action-kinds"
    if index == 1: return "outline/generic-parameters-are-not-symbols"
    if index == 2: return "capabilities/workspace-shape"
    if index == 3: return "encoding/utf8-negotiation"
    if index == 4: return "utf16/document-highlight"
    if index == 5: return "utf16/references"
    if index == 6: return "utf16/semantic-token-length"
    if index == 7: return "utf16/diagnostic-range"
    if index == 8: return "utf16/hover-range"
    if index == 9: return "utf16/rename-edit"
    if index == 10: return "utf16/inlay-hint"
    if index == 11: return "utf16/selection-range"
    if index == 12: return "utf16/did-change"
    if index == 13: return "didChange/whole-document-replace"
    if index == 14: return "ascii/outputs-unchanged"
    if index == 15: return "code-action/returned-kind"
    if index == 16: return "completion/resolve-docs"
    if index == 17: return "completion/resolve-preserves-item"
    if index == 18: return "completion/incomplete-dot-receiver"
    if index == 19: return "hover/aliased-enum-member"
    if index == 20: return "capabilities/ranges-formatting"
    if index == 21: return "formatting/ranges"
    if index == 22: return "workspace/refresh-endpoints"
    if index == 23: return "progress/workspace-diagnostic"
    if index == 24: return "progress/workspace-symbol"
    if index == 25: return "workspace/will-rename-files"
    if index == 26: return "workspace/multi-root"
    if index == 27: return "workspace/watched-files"
    if index == 28: return "pull/document-full-unchanged"
    if index == 29: return "pull/workspace-scope"
    if index == 30: return "pull/refresh-after-import-change"
    if index == 31: return "publish/diagnostics-version"
    if index == 32: return "lifecycle/server-info"
    if index == 33: return "lifecycle/pre-init-request"
    if index == 34: return "lifecycle/duplicate-initialize"
    if index == 35: return "lifecycle/post-shutdown-request"
    if index == 36: return "lifecycle/exit-without-shutdown"
    if index == 37: return "lifecycle/exit-after-shutdown"
    if index == 38: return "cancel/completed-id-reuse"
    return "workspace/package-dependencies"


public function run_case_at(index: ptr_uint, ctx: ref[sup.CaseContext], client: ref[sup.LspClient]) -> void:
    if index == 0:
        case_capabilities_code_action_kinds(ctx, client)
    else if index == 1:
        case_outline_generic_parameters(ctx, client)
    else if index == 2:
        case_capabilities_workspace_shape(ctx, client)
    else if index == 3:
        case_encoding_utf8_negotiation(ctx, client)
    else if index == 4:
        case_utf16_document_highlight(ctx, client)
    else if index == 5:
        case_utf16_references(ctx, client)
    else if index == 6:
        case_utf16_semantic_token_length(ctx, client)
    else if index == 7:
        case_utf16_diagnostic_range(ctx, client)
    else if index == 8:
        case_utf16_hover_range(ctx, client)
    else if index == 9:
        case_utf16_rename_edit(ctx, client)
    else if index == 10:
        case_utf16_inlay_hint(ctx, client)
    else if index == 11:
        case_utf16_selection_range(ctx, client)
    else if index == 12:
        case_utf16_did_change(ctx, client)
    else if index == 13:
        case_did_change_whole_document_replace(ctx, client)
    else if index == 14:
        case_ascii_outputs_unchanged(ctx, client)
    else if index == 15:
        case_code_action_returned_kind(ctx, client)
    else if index == 16:
        case_completion_resolve_docs(ctx, client)
    else if index == 17:
        case_completion_resolve_preserves_item(ctx, client)
    else if index == 18:
        case_completion_incomplete_dot_receiver(ctx, client)
    else if index == 19:
        case_hover_aliased_enum_member(ctx, client)
    else if index == 20:
        case_capabilities_ranges_formatting(ctx, client)
    else if index == 21:
        case_formatting_ranges(ctx, client)
    else if index == 22:
        case_workspace_refresh_endpoints(ctx, client)
    else if index == 23:
        case_progress_workspace_diagnostic(ctx, client)
    else if index == 24:
        case_progress_workspace_symbol(ctx, client)
    else if index == 25:
        case_workspace_will_rename_files(ctx, client)
    else if index == 26:
        case_workspace_multi_root(ctx, client)
    else if index == 27:
        case_workspace_watched_files(ctx, client)
    else if index == 28:
        case_pull_document_full_unchanged(ctx, client)
    else if index == 29:
        case_pull_workspace_scope(ctx, client)
    else if index == 30:
        case_pull_refresh_after_import_change(ctx, client)
    else if index == 31:
        case_publish_diagnostics_version(ctx, client)
    else if index == 32:
        case_lifecycle_server_info(ctx, client)
    else if index == 33:
        case_lifecycle_pre_init_request(ctx, client)
    else if index == 34:
        case_lifecycle_duplicate_initialize(ctx, client)
    else if index == 35:
        case_lifecycle_post_shutdown_request(ctx, client)
    else if index == 36:
        case_lifecycle_exit_without_shutdown(ctx, client)
    else if index == 37:
        case_lifecycle_exit_after_shutdown(ctx, client)
    else if index == 38:
        case_cancel_completed_id_reuse(ctx, client)
    else:
        case_workspace_package_dependencies(ctx, client)
