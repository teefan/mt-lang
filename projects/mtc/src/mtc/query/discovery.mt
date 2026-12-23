## Read-only project discovery and direct caller/callee/implementation
## queries over the shared query snapshot and semantic fact tables.
##
## Metadata (`query project`) reads the checked snapshot, active project file
## list, module facts, declared build settings and dependency module paths
## without materializing a full reference edge graph.  Relationship queries
## (`callers`, `callees`, `implementations`) filter the already-resolved fact
## edges and symbol ownership tables; they never guess from source names.
## Every response is UTF-8, deterministic and bounded by `--max-bytes`
## (minimum 1536, default 32768) with explicit omission counts.

import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.loader.path_resolver as resolver
import mtc.parser.ast as ast
import mtc.query.output as output_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public const MIN_QUERY_BYTES: ptr_uint = 1536
public const DEFAULT_QUERY_BYTES: ptr_uint = 32768


struct QueryGap:
    code: str
    message: str


function push_gap(gaps: ref[vec.Vec[QueryGap]], code: str, message: str) -> void:
    var index: ptr_uint = 0
    while index < gaps.len():
        let item = gaps.get(index) else:
            break
        if unsafe: read(item).code == code:
            return
        index += 1
    gaps.push(QueryGap(code = code, message = message))


function write_gaps_array(
    output: ref[string.String],
    gaps: vec.Vec[QueryGap],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < gaps.len():
        let item_ptr = gaps.get(index) else:
            break
        index += 1
        if index > 1:
            output.push_byte(44)
        let item = unsafe: read(item_ptr)
        output.append("{\"code\":")
        inspect_json.value_string(output, item.code)
        output.append(",\"message\":")
        inspect_json.value_string(output, item.message)
        output.push_byte(125)
    output.push_byte(93)


function append_gap_lines_human(
    output: ref[string.String],
    gaps: vec.Vec[QueryGap],
) -> void:
    var index: ptr_uint = 0
    while index < gaps.len():
        let gap_ptr = gaps.get(index) else:
            break
        let gap = unsafe: read(gap_ptr)
        output.push_byte(10)
        output.append("coverage gap [")
        output.append(gap.code)
        output.append("]: ")
        output.append(gap.message)
        index += 1


function write_budget_preamble(
    output: ref[string.String],
    max_bytes: ptr_uint,
    truncated: bool,
) -> void:
    output.append("{\"max_bytes\":")
    inspect_json.value_uint(output, max_bytes)
    output.append(",\"minimum_bytes\":")
    inspect_json.value_uint(output, MIN_QUERY_BYTES)
    output.append(",\"truncated\":")
    inspect_json.value_bool(output, truncated)


## True when one original argument can be safely represented without exposing
## an absolute host path or emitting control/invalid-UTF-8 bytes.  Option
## spellings such as `--path=/abs` are rejected for the same reason.
function retry_token_safe(token: str) -> bool:
    if not token.is_valid_utf8():
        return false
    var index: ptr_uint = 0
    while index < token.len:
        let byte_value = token.byte_at(index)
        if byte_value < 32 or byte_value == 127:
            return false
        index += 1
    if path_ops.is_absolute(token):
        return false
    var eq: ptr_uint = 0
    while eq < token.len:
        if token.byte_at(eq) == 61:
            let after = token.slice(eq + 1, token.len - (eq + 1))
            if path_ops.is_absolute(after):
                return false
            break
        eq += 1
    return true


function retry_args_safe(args: span[str]) -> bool:
    if args.len == 0:
        return false
    var index: ptr_uint = 0
    while index < args.len:
        if not retry_token_safe(args[index]):
            return false
        index += 1
    return true


function retry_option_takes_value(token: str) -> bool:
    return (
        token == "-I" or token == "--include-path" or token == "--path"
        or token == "--format" or token == "--platform" or token == "--select"
    )


function append_retry_budget_option(items: ref[vec.Vec[string.String]], budget: ptr_uint) -> void:
    items.push(string.String.from_str("--max-bytes"))
    var value = string.String.create()
    fmt.append_ptr_uint(ref_of(value), budget)
    items.push(value)


## Build the complete retry argument vector from the original query arguments,
## preserving operand, format, disambiguation, include roots, platform, lock
## and positional-separator order.  Existing `--max-bytes` options before `--`
## are replaced; otherwise the doubled budget is inserted before the separator
## or appended.  Option values are skipped so a path value named
## `--max-bytes` is never rewritten.
function build_retry_argv(args: span[str], budget: ptr_uint) -> vec.Vec[string.String]:
    var items = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    var inserted = false
    var after_separator = false
    while index < args.len:
        let token = args[index]
        if not after_separator and token == "--":
            if not inserted:
                append_retry_budget_option(ref_of(items), budget)
                inserted = true
            items.push(string.String.from_str(token))
            after_separator = true
            index += 1
            continue
        if not after_separator and token == "--max-bytes":
            if index + 1 < args.len:
                append_retry_budget_option(ref_of(items), budget)
                inserted = true
                index += 2
                continue
        if not after_separator and token.starts_with("--max-bytes="):
            var replaced = string.String.from_str("--max-bytes=")
            fmt.append_ptr_uint(ref_of(replaced), budget)
            items.push(replaced)
            inserted = true
            index += 1
            continue
        if not after_separator and retry_option_takes_value(token):
            items.push(string.String.from_str(token))
            index += 1
            if index < args.len:
                items.push(string.String.from_str(args[index]))
                index += 1
            continue
        items.push(string.String.from_str(token))
        index += 1
    if not inserted:
        append_retry_budget_option(ref_of(items), budget)
    return items


function release_retry_argv(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function ascii_shell_safe(byte_value: ubyte) -> bool:
    return (
        (byte_value >= 48 and byte_value <= 57)
        or (byte_value >= 65 and byte_value <= 90)
        or (byte_value >= 97 and byte_value <= 122)
        or byte_value == 95 or byte_value == 64 or byte_value == 37
        or byte_value == 43 or byte_value == 61 or byte_value == 58
        or byte_value == 44 or byte_value == 46 or byte_value == 47
        or byte_value == 45
    )


## POSIX single-quote one safe argument for the informational shell command.
function append_shell_word(output: ref[string.String], token: str) -> void:
    var quote = token.len == 0
    if not quote:
        var check: ptr_uint = 0
        while check < token.len:
            if not ascii_shell_safe(token.byte_at(check)):
                quote = true
                break
            check += 1
    if not quote:
        output.append(token)
        return
    output.push_byte(39)
    var index: ptr_uint = 0
    while index < token.len:
        let byte_value = token.byte_at(index)
        if byte_value == 39:
            output.append("'\\''")
        else:
            output.push_byte(byte_value)
        index += 1
    output.push_byte(39)


function build_retry_command(items: ref[vec.Vec[string.String]]) -> string.String:
    var command = string.String.create()
    command.append("mtc")
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        command.push_byte(32)
        append_shell_word(ref_of(command), unsafe: read(item).as_str())
        index += 1
    return command


function write_retry_instruction(output: ref[string.String], budget: ptr_uint) -> void:
    output.append(
        "\"instruction\":\"reuse the original argument vector and replace --max-bytes with ",
    )
    fmt.append_ptr_uint(output, budget)
    output.append(" (insert it before any -- separator if absent)\"")

## How much retry detail still fits the byte budget.  The ladder is shared by
## every bounded query renderer so a long operand degrades deterministically:
## keep the display command and full argv, then drop only the duplicate shell
## command, then fall back to the argv=null + instruction contract.
public enum RetryDetail: ubyte
    full = 0
    no_next = 1
    instruction = 2


## The next, less detailed level, or none when the instruction contract is the
## last resort.
public function compact_retry_detail(current: RetryDetail) -> Option[RetryDetail]:
    match current:
        RetryDetail.full:
            return Option[RetryDetail].some(value = RetryDetail.no_next)
        RetryDetail.no_next:
            return Option[RetryDetail].some(value = RetryDetail.instruction)
        RetryDetail.instruction:
            return Option[RetryDetail].none


## Append budget `next` and structured `retry` fields.  `next` remains the
## shell-quoted informational command for compatible clients; `retry` carries
## the option replacement contract and a complete argv when the detail level
## allows it and every original token is representable.  Unsafe tokens
## (absolute paths, controls, invalid UTF-8) suppress `next` and `retry.argv`
## but keep the reuse instruction.
public function write_budget_retry(
    output: ref[string.String],
    retry_args: span[str],
    truncated: bool,
    max_bytes: ptr_uint,
    detail: RetryDetail = RetryDetail.full,
) -> void:
    let next_budget = max_bytes * 2
    let safe = retry_args_safe(retry_args)
    let include_next = detail == RetryDetail.full
    let include_argv = detail != RetryDetail.instruction
    output.append(",\"next\":")
    if not truncated or not safe or not include_next:
        inspect_json.value_null(output)
    else:
        var argv = build_retry_argv(retry_args, next_budget)
        defer: release_retry_argv(ref_of(argv))
        var command = build_retry_command(ref_of(argv))
        defer: command.release()
        inspect_json.value_string(output, command.as_str())

    output.append(",\"retry\":")
    if not truncated:
        inspect_json.value_null(output)
        return
    output.append("{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":")
    inspect_json.value_uint(output, next_budget)
    output.append(",\"argv\":")
    if safe and include_argv:
        var argv = build_retry_argv(retry_args, next_budget)
        defer: release_retry_argv(ref_of(argv))
        output.push_byte(91)
        var index: ptr_uint = 0
        while index < argv.len():
            if index > 0:
                output.push_byte(44)
            let item = argv.get(index) else:
                break
            inspect_json.value_string(output, unsafe: read(item).as_str())
            index += 1
        output.push_byte(93)
    else:
        inspect_json.value_null(output)
        output.push_byte(44)
        write_retry_instruction(output, next_budget)
    output.push_byte(125)


## Human-mode retry guidance appended after the omission/gap lines.
public function append_budget_retry_human(
    output: ref[string.String],
    retry_args: span[str],
    truncated: bool,
    max_bytes: ptr_uint,
) -> void:
    if not truncated:
        return
    let next_budget = max_bytes * 2
    output.push_byte(10)
    output.append("retry: ")
    if retry_args_safe(retry_args):
        var argv = build_retry_argv(retry_args, next_budget)
        defer: release_retry_argv(ref_of(argv))
        var command = build_retry_command(ref_of(argv))
        defer: command.release()
        output.append(command.as_str())
    else:
        output.append("reuse the original argument vector and replace --max-bytes with ")
        fmt.append_ptr_uint(output, next_budget)
        output.append(" (insert it before any -- separator if absent)")


function append_uint(output: ref[string.String], value: ptr_uint) -> void:
    fmt.append_ptr_uint(output, value)


function platform_text(platform: resolver.Platform) -> str:
    match platform:
        resolver.Platform.windows:
            return "windows"
        resolver.Platform.wasm:
            return "wasm"
        resolver.Platform.android:
            return "android"
        _:
            return "linux"


function symbol_ptr_at(facts: ref[symbols.FactSet], index: ptr_uint) -> ptr[symbols.Symbol]:
    let found = facts.symbols.get(index) else:
        fatal(c"query discovery missing symbol")
    return found


function edge_ptr_at(facts: ref[symbols.FactSet], index: ptr_uint) -> ptr[symbols.Edge]:
    let found = facts.edges.get(index) else:
        fatal(c"query discovery missing edge")
    return found


function is_call_edge(edge: symbols.Edge) -> bool:
    return edge.kind == "call" or edge.kind == "method_call"


function is_callable_kind(kind: str) -> bool:
    return kind == "function" or kind == "method" or kind == "interface_method"


function has_unresolved_call_edges(facts: ref[symbols.FactSet]) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if (
            edge.certainty == "unresolved"
            and (edge.kind == "call" or edge.kind == "method_call")
        ):
            return true
        index += 1
    return false


function has_callable_value_use(facts: ref[symbols.FactSet], qualified_name: str) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if (
            edge.kind == "value_reference"
            and edge.target.as_str().equal(qualified_name)
            and (
                edge.reason == "callable-value"
                or edge.reason == "imported-callable-value"
                or edge.reason == "global-callable"
            )
        ):
            return true
        index += 1
    return false

# =============================================================================
#  Direct callers and callees
# =============================================================================


struct RelationView:
    edges: vec.Vec[ptr[symbols.Edge]]
    gaps: vec.Vec[QueryGap]
    proven: ptr_uint
    possible: ptr_uint
    unresolved: ptr_uint


extending RelationView:
    public editable function release() -> void:
        this.edges.release()
        this.gaps.release()


function build_relation_view(
    facts: ref[symbols.FactSet],
    selected: ptr_uint,
    query_kind: str,
) -> RelationView:
    var view = RelationView(
        edges = vec.Vec[ptr[symbols.Edge]].create(),
        gaps = vec.Vec[QueryGap].create(),
        proven = 0,
        possible = 0,
        unresolved = 0,
    )
    let target_ptr = symbol_ptr_at(ref_of(facts), selected)
    let target = unsafe: read(target_ptr)
    let target_name = target.qualified_name.as_str()
    if not is_callable_kind(target.kind):
        push_gap(
            ref_of(view.gaps), "query/not-callable-symbol",
            "callers/callees require a function, method or interface method symbol",
        )
        return view
    if query_kind == "callers":
        var unresolved_calls = false
        if (
            (target.kind == "method" or target.kind == "interface_method")
            and has_unresolved_call_edges(ref_of(facts))
        ):
            unresolved_calls = true
        if has_callable_value_use(ref_of(facts), target_name) or unresolved_calls:
            push_gap(
                ref_of(view.gaps), "query/indirect-callers-possible",
                "a callable value or unresolved dispatch can reach this symbol outside direct edges",
            )
    else if not target.has_body:
        push_gap(
            ref_of(view.gaps), "query/no-body",
            "callee declarations without a body have no analyzer call edges",
        )
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        index += 1
        let edge = unsafe: read(edge_ptr)
        if not is_call_edge(edge):
            continue
        var matched = false
        if query_kind == "callers":
            matched = edge.target.as_str().equal(target_name)
        else:
            matched = edge.source.as_str().equal(target_name)
        if not matched:
            continue
        view.edges.push(edge_ptr)
        if edge.certainty == "proven":
            view.proven += 1
        else if edge.certainty == "possible":
            view.possible += 1
        else:
            view.unresolved += 1
    if query_kind == "callees":
        if view.unresolved > 0:
            push_gap(
                ref_of(view.gaps), "query/unresolved-callees",
                "one or more call sites are unresolved; indirect dispatch has no concrete target",
            )
        if view.possible > 0:
            push_gap(
                ref_of(view.gaps), "query/possible-callees",
                "one or more call edges are only possible, not proven",
            )
    return view


function write_relation_item(output: ref[string.String], edge: symbols.Edge) -> void:
    output.push_byte(123)
    var first = true
    if edge.source.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "caller", edge.source.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "caller")
    if edge.target.as_str().len > 0:
        inspect_json.key_string(output, ref_of(first), "callee", edge.target.as_str())
    else:
        inspect_json.key_null(output, ref_of(first), "callee")
    inspect_json.key_string(output, ref_of(first), "kind", edge.kind)
    inspect_json.key_string(output, ref_of(first), "certainty", edge.certainty)
    inspect_json.key_string(output, ref_of(first), "reason", edge.reason)
    inspect_json.key_string(output, ref_of(first), "module", edge.module_name.as_str())
    inspect_json.key(output, ref_of(first), "origin")
    output.append("{\"path\":")
    inspect_json.value_string(output, edge.path_rel.as_str())
    output.append(",\"range\":")
    output_mod.write_edge_range(output, edge)
    output.push_byte(125)
    output.push_byte(125)


function render_relation_json(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    query_kind: str,
    query: str,
    selected: ptr_uint,
    view: ref[RelationView],
    max_bytes: ptr_uint,
    limit: ptr_uint,
    retry_args: span[str],
    detail: RetryDetail,
) -> string.String:
    let total = view.edges.len()
    let returned = if limit < total: limit else: total
    let omitted = total - returned
    let truncated = omitted > 0
    let complete = view.gaps.len() == 0 and not truncated
    let sym = unsafe: read(symbol_ptr_at(ref_of(facts), selected))
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), "mtc.query.v1", true, complete, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
    inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", true)
    inspect_json.key(ref_of(output), ref_of(first), "symbol")
    output_mod.write_symbol_object(output, sym)
    inspect_json.key(ref_of(output), ref_of(first), "counts")
    output.append("{\"matched\":")
    inspect_json.value_uint(output, total)
    output.append(",\"returned\":")
    inspect_json.value_uint(output, returned)
    output.append(",\"omitted\":")
    inspect_json.value_uint(output, omitted)
    output.append(",\"proven\":")
    inspect_json.value_uint(output, view.proven)
    output.append(",\"possible\":")
    inspect_json.value_uint(output, view.possible)
    output.append(",\"unresolved\":")
    inspect_json.value_uint(output, view.unresolved)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "budget")
    write_budget_preamble(ref_of(output), max_bytes, truncated)
    output.append(",\"omitted\":{\"edges\":")
    inspect_json.value_uint(output, omitted)
    output.push_byte(125)
    write_budget_retry(
        ref_of(output), retry_args, truncated, max_bytes, detail,
    )
    output.push_byte(125)
    inspect_json.key(
        ref_of(output), ref_of(first),
        if query_kind == "callers": "callers" else: "callees",
    )
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < returned:
        let slot = view.edges.get(index) else:
            break
        if index > 0:
            output.push_byte(44)
        let edge_ptr = unsafe: read(slot)
        write_relation_item(ref_of(output), unsafe: read(edge_ptr))
        index += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
    write_gaps_array(ref_of(output), view.gaps)
    output_mod.close_document_empty(ref_of(output))
    return output


function render_relation_human(
    facts: ref[symbols.FactSet],
    query_kind: str,
    query: str,
    selected: ptr_uint,
    view: ref[RelationView],
    max_bytes: ptr_uint,
    limit: ptr_uint,
    retry_args: span[str],
) -> string.String:
    let total = view.edges.len()
    let returned = if limit < total: limit else: total
    let omitted = total - returned
    let sym = unsafe: read(symbol_ptr_at(ref_of(facts), selected))
    var output = string.String.create()
    output.append(query_kind)
    output.append(" of ")
    output.append(sym.qualified_name.as_str())
    output.append(" [")
    output.append(sym.kind)
    output.append("] (")
    output.append(sym.path_rel.as_str())
    output.push_byte(58)
    append_uint(ref_of(output), sym.line)
    output.push_byte(58)
    append_uint(ref_of(output), sym.column)
    output.append(") — ")
    append_uint(ref_of(output), total)
    output.append(" matched, ")
    append_uint(ref_of(output), returned)
    output.append(" returned, ")
    append_uint(ref_of(output), omitted)
    output.append(" omitted")
    var index: ptr_uint = 0
    while index < returned:
        let slot = view.edges.get(index) else:
            break
        let edge = unsafe: read(unsafe: read(slot))
        output.push_byte(10)
        output.append("  ")
        output.append(edge.path_rel.as_str())
        output.push_byte(58)
        append_uint(ref_of(output), edge.line)
        output.push_byte(58)
        append_uint(ref_of(output), edge.column)
        output.append("  ")
        output.append(edge.kind)
        output.append(" [")
        output.append(edge.certainty)
        output.append("] ")
        if edge.source.as_str().len > 0:
            output.append(edge.source.as_str())
        else:
            output.push_byte(63)
        output.append(" -> ")
        if edge.target.as_str().len > 0:
            output.append(edge.target.as_str())
        else:
            output.push_byte(63)
        output.append("  ")
        output.append(edge.reason)
        index += 1
    if omitted > 0:
        output.push_byte(10)
        output.append("omitted ")
        append_uint(ref_of(output), omitted)
        output.append(" edge(s) at --max-bytes ")
        append_uint(ref_of(output), max_bytes)
        output.append("; rerun with a larger budget")
    append_budget_retry_human(ref_of(output), retry_args, omitted > 0, max_bytes)
    append_gap_lines_human(ref_of(output), view.gaps)
    return output


public function render_relation(
    query_kind: str,
    query: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    selected: ptr_uint,
    max_bytes: ptr_uint,
    retry_args: span[str] = span[str](),
) -> Option[string.String]:
    var view = build_relation_view(ref_of(facts), selected, query_kind)
    defer: view.release()
    var detail = RetryDetail.full
    while true:
        var full = if json_mode:
            render_relation_json(
                ref_of(snapshot), ref_of(facts), query_kind, query, selected,
                ref_of(view), max_bytes, view.edges.len(), retry_args,
                detail,
            )
        else:
            render_relation_human(
                ref_of(facts), query_kind, query, selected, ref_of(view),
                max_bytes, view.edges.len(), retry_args,
            )
        if full.as_str().len + 1 <= max_bytes:
            return Option[string.String].some(value = full)
        full.release()
        var base = if json_mode:
            render_relation_json(
                ref_of(snapshot), ref_of(facts), query_kind, query, selected,
                ref_of(view), max_bytes, 0, retry_args, detail,
            )
        else:
            render_relation_human(
                ref_of(facts), query_kind, query, selected, ref_of(view),
                max_bytes, 0, retry_args,
            )
        if base.as_str().len + 1 <= max_bytes:
            base.release()
            var low: ptr_uint = 0
            var high = view.edges.len()
            while high - low > 1:
                let mid = low + (high - low) / 2
                var probe = if json_mode:
                    render_relation_json(
                        ref_of(snapshot), ref_of(facts), query_kind, query,
                        selected, ref_of(view), max_bytes, mid, retry_args,
                        detail,
                    )
                else:
                    render_relation_human(
                        ref_of(facts), query_kind, query, selected, ref_of(view),
                        max_bytes, mid, retry_args,
                    )
                let fits = probe.as_str().len + 1 <= max_bytes
                probe.release()
                if fits:
                    low = mid
                else:
                    high = mid
            var result = if json_mode:
                render_relation_json(
                    ref_of(snapshot), ref_of(facts), query_kind, query, selected,
                    ref_of(view), max_bytes, low, retry_args, detail,
                )
            else:
                render_relation_human(
                    ref_of(facts), query_kind, query, selected, ref_of(view),
                    max_bytes, low, retry_args,
                )
            return Option[string.String].some(value = result)
        base.release()
        if not json_mode:
            return Option[string.String].none
        # Retry metadata is the larger addition to a minimal envelope: drop the
        # duplicate shell command first, then fall back to the argv=null +
        # instruction contract before refusing the response.
        match compact_retry_detail(detail):
            Option.some as next_detail:
                detail = next_detail.value
            Option.none:
                return Option[string.String].none

# =============================================================================
#  Implementations
# =============================================================================


struct ImplMappingView:
    implementor: ptr[symbols.Symbol]
    method_decl: ptr[symbols.Symbol]
    implementation: ptr[symbols.Symbol]
    evidence: ptr[symbols.Edge]


struct ImplementationView:
    implementors: vec.Vec[ptr[symbols.Edge]]
    implementations: vec.Vec[ImplMappingView]
    unknown_dispatch: vec.Vec[ptr[symbols.Edge]]
    gaps: vec.Vec[QueryGap]
    unresolved: ptr_uint


extending ImplementationView:
    public editable function release() -> void:
        this.implementors.release()
        this.implementations.release()
        this.unknown_dispatch.release()
        this.gaps.release()


public function symbol_supports_implementations(kind: str) -> bool:
    return kind == "interface" or kind == "interface_method"


function implementor_edge_seen(
    implementors: vec.Vec[ptr[symbols.Edge]],
    type_name: str,
) -> bool:
    var index: ptr_uint = 0
    while index < implementors.len():
        let slot = implementors.get(index) else:
            break
        let edge_ptr = unsafe: read(slot)
        if unsafe: read(edge_ptr).source.as_str().equal(type_name):
            return true
        index += 1
    return false


function build_implementation_view(
    facts: ref[symbols.FactSet],
    selected: ptr_uint,
) -> ImplementationView:
    var view = ImplementationView(
        implementors = vec.Vec[ptr[symbols.Edge]].create(),
        implementations = vec.Vec[ImplMappingView].create(),
        unknown_dispatch = vec.Vec[ptr[symbols.Edge]].create(),
        gaps = vec.Vec[QueryGap].create(),
        unresolved = 0,
    )
    let selected_ptr = symbol_ptr_at(ref_of(facts), selected)
    let selected_sym = unsafe: read(selected_ptr)
    var iface_qname = ""
    var interface_methods = vec.Vec[ptr[symbols.Symbol]].create()
    defer: interface_methods.release()
    if selected_sym.kind == "interface":
        iface_qname = selected_sym.qualified_name.as_str()
        var si: ptr_uint = 0
        while si < facts.symbols.len():
            let sp = facts.symbols.get(si) else:
                break
            let sym = unsafe: read(sp)
            if (
                sym.kind == "interface_method"
                and sym.owner_type.as_str().equal(iface_qname)
            ):
                interface_methods.push(sp)
            si += 1
    else if selected_sym.kind == "interface_method":
        iface_qname = selected_sym.owner_type.as_str()
        interface_methods.push(selected_ptr)
    else:
        push_gap(
            ref_of(view.gaps), "query/implementations-unsupported",
            "implementations queries require an interface or interface method",
        )
        return view

    match facts.find_qname(iface_qname):
        Option.some as iface_idx:
            let iface_sym = unsafe: read(symbol_ptr_at(ref_of(facts), iface_idx.value))
            if iface_sym.is_external:
                push_gap(
                    ref_of(view.gaps), "query/external-interface-boundary",
                    "external interfaces may have implementations outside this snapshot",
                )
        Option.none:
            push_gap(
                ref_of(view.gaps), "query/interface-declaration-missing",
                "the interface declaration is not present in this snapshot",
            )

    var edge_index: ptr_uint = 0
    while edge_index < facts.edges.len():
        let edge_ptr = edge_ptr_at(ref_of(facts), edge_index)
        let edge = unsafe: read(edge_ptr)
        edge_index += 1
        if (
            edge.kind == "type_reference"
            and edge.reason == "implementation"
            and edge.target.as_str().equal(iface_qname)
        ):
            if implementor_edge_seen(view.implementors, edge.source.as_str()):
                continue
            view.implementors.push(edge_ptr)
            match facts.find_qname(edge.source.as_str()):
                Option.some as type_idx:
                    let type_ptr = symbol_ptr_at(ref_of(facts), type_idx.value)
                    var mi: ptr_uint = 0
                    while mi < interface_methods.len():
                        let method_slot = interface_methods.get(mi) else:
                            break
                        let method_ptr = unsafe: read(method_slot)
                        let method_decl = unsafe: read(method_ptr)
                        match symbols.find_method_symbol(
                            ref_of(facts), edge.source.as_str(), method_decl.name.as_str()
                        ):
                            Option.some as concrete_idx:
                                view.implementations.push(ImplMappingView(
                                    implementor = type_ptr,
                                    method_decl = method_ptr,
                                    implementation = symbol_ptr_at(ref_of(facts), concrete_idx.value),
                                    evidence = edge_ptr,
                                ))
                            Option.none:
                                view.unresolved += 1
                                push_gap(
                                    ref_of(view.gaps), "query/unresolved-implementation",
                                    "an implementor lacks a resolved concrete method for an interface method",
                                )
                        mi += 1
                Option.none:
                    view.unresolved += 1
                    push_gap(
                        ref_of(view.gaps), "query/unresolved-implementation",
                        "an implementation clause could not be resolved to a concrete type symbol",
                    )
        else if (
            edge.kind == "type_reference"
            and edge.reason == "dynamic-interface"
            and edge.target.as_str().equal(iface_qname)
        ):
            view.unknown_dispatch.push(edge_ptr)
    if view.unknown_dispatch.len() > 0:
        push_gap(
            ref_of(view.gaps), "query/dynamic-dispatch-unknown",
            "dyn[Interface] uses exist; runtime receiver types are not inferred",
        )
    return view


function write_symbol_ref(output: ref[string.String], symbol: symbols.Symbol) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(
        output, ref_of(first), "qualified_name", symbol.qualified_name.as_str(),
    )
    inspect_json.key_string(output, ref_of(first), "kind", symbol.kind)
    inspect_json.key_string(output, ref_of(first), "module", symbol.module_name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", symbol.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    output_mod.write_symbol_range_fields(output, symbol)
    output.push_byte(125)


function write_edge_evidence(output: ref[string.String], edge: symbols.Edge) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "path", edge.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    output_mod.write_edge_range(output, edge)
    output.push_byte(125)


function render_implementations_json(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    query: str,
    selected: ptr_uint,
    view: ref[ImplementationView],
    max_bytes: ptr_uint,
    limit: ptr_uint,
    retry_args: span[str],
    detail: RetryDetail,
) -> string.String:
    let total_implementors = view.implementors.len()
    let total_implementations = view.implementations.len()
    let total_dynamic = view.unknown_dispatch.len()
    let shown_implementors = if limit < total_implementors: limit else: total_implementors
    let shown_implementations = if limit < total_implementations: limit else: total_implementations
    let shown_dynamic = if limit < total_dynamic: limit else: total_dynamic
    let omitted_implementors = total_implementors - shown_implementors
    let omitted_implementations = total_implementations - shown_implementations
    let omitted_dynamic = total_dynamic - shown_dynamic
    let truncated = (
        omitted_implementors > 0 or omitted_implementations > 0 or omitted_dynamic > 0
    )
    let complete = view.gaps.len() == 0 and not truncated and view.unresolved == 0
    let sym = unsafe: read(symbol_ptr_at(ref_of(facts), selected))
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), "mtc.query.v1", true, complete, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
    inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", true)
    inspect_json.key(ref_of(output), ref_of(first), "declaration")
    output_mod.write_symbol_object(output, sym)
    inspect_json.key(ref_of(output), ref_of(first), "counts")
    output.append("{\"implementors\":")
    inspect_json.value_uint(output, total_implementors)
    output.append(",\"implementations\":")
    inspect_json.value_uint(output, total_implementations)
    output.append(",\"unknown_dispatch\":")
    inspect_json.value_uint(output, total_dynamic)
    output.append(",\"unresolved_implementations\":")
    inspect_json.value_uint(output, view.unresolved)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "budget")
    write_budget_preamble(ref_of(output), max_bytes, truncated)
    output.append(",\"omitted\":{\"implementors\":")
    inspect_json.value_uint(output, omitted_implementors)
    output.append(",\"implementations\":")
    inspect_json.value_uint(output, omitted_implementations)
    output.append(",\"unknown_dispatch\":")
    inspect_json.value_uint(output, omitted_dynamic)
    output.push_byte(125)
    write_budget_retry(
        ref_of(output), retry_args, truncated, max_bytes, detail,
    )
    output.push_byte(125)

    inspect_json.key(ref_of(output), ref_of(first), "implementors")
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < shown_implementors:
        let slot = view.implementors.get(index) else:
            break
        let edge = unsafe: read(unsafe: read(slot))
        if index > 0:
            output.push_byte(44)
        output.push_byte(123)
        var item_first = true
        match facts.find_qname(edge.source.as_str()):
            Option.some as type_idx:
                inspect_json.key(ref_of(output), ref_of(item_first), "type")
                write_symbol_ref(
                    ref_of(output),
                    unsafe: read(symbol_ptr_at(ref_of(facts), type_idx.value)),
                )
            Option.none:
                inspect_json.key_null(ref_of(output), ref_of(item_first), "type")
        inspect_json.key(ref_of(output), ref_of(item_first), "evidence")
        write_edge_evidence(ref_of(output), edge)
        output.push_byte(125)
        index += 1
    output.push_byte(93)

    inspect_json.key(ref_of(output), ref_of(first), "implementations")
    output.push_byte(91)
    index = 0
    while index < shown_implementations:
        let mapping = view.implementations.get(index) else:
            break
        if index > 0:
            output.push_byte(44)
        let item = unsafe: read(mapping)
        output.push_byte(123)
        var item_first = true
        inspect_json.key(ref_of(output), ref_of(item_first), "implementor")
        write_symbol_ref(ref_of(output), unsafe: read(item.implementor))
        inspect_json.key(ref_of(output), ref_of(item_first), "interface_method")
        write_symbol_ref(ref_of(output), unsafe: read(item.method_decl))
        inspect_json.key(ref_of(output), ref_of(item_first), "implementation")
        write_symbol_ref(ref_of(output), unsafe: read(item.implementation))
        inspect_json.key(ref_of(output), ref_of(item_first), "evidence")
        write_edge_evidence(ref_of(output), unsafe: read(item.evidence))
        output.push_byte(125)
        index += 1
    output.push_byte(93)

    inspect_json.key(ref_of(output), ref_of(first), "unknown_dispatch")
    output.push_byte(91)
    index = 0
    while index < shown_dynamic:
        let slot = view.unknown_dispatch.get(index) else:
            break
        let edge = unsafe: read(unsafe: read(slot))
        if index > 0:
            output.push_byte(44)
        output.push_byte(123)
        var item_first = true
        if edge.source.as_str().len > 0:
            inspect_json.key_string(
                ref_of(output), ref_of(item_first), "container", edge.source.as_str(),
            )
        else:
            inspect_json.key_null(ref_of(output), ref_of(item_first), "container")
        inspect_json.key(ref_of(output), ref_of(item_first), "evidence")
        write_edge_evidence(ref_of(output), edge)
        output.push_byte(125)
        index += 1
    output.push_byte(93)
    inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
    write_gaps_array(ref_of(output), view.gaps)
    output_mod.close_document_empty(ref_of(output))
    return output


function render_implementations_human(
    facts: ref[symbols.FactSet],
    query: str,
    selected: ptr_uint,
    view: ref[ImplementationView],
    max_bytes: ptr_uint,
    limit: ptr_uint,
    retry_args: span[str],
) -> string.String:
    let total_implementors = view.implementors.len()
    let total_implementations = view.implementations.len()
    let total_dynamic = view.unknown_dispatch.len()
    let shown_implementors = if limit < total_implementors: limit else: total_implementors
    let shown_implementations = if limit < total_implementations: limit else: total_implementations
    let shown_dynamic = if limit < total_dynamic: limit else: total_dynamic
    let omitted_implementors = total_implementors - shown_implementors
    let omitted_implementations = total_implementations - shown_implementations
    let omitted_dynamic = total_dynamic - shown_dynamic
    let sym = unsafe: read(symbol_ptr_at(ref_of(facts), selected))
    var output = string.String.create()
    output.append("implementations of ")
    output.append(sym.qualified_name.as_str())
    output.append(" [")
    output.append(sym.kind)
    output.append("] (")
    output.append(sym.path_rel.as_str())
    output.push_byte(58)
    append_uint(ref_of(output), sym.line)
    output.push_byte(58)
    append_uint(ref_of(output), sym.column)
    output.append("): ")
    append_uint(ref_of(output), total_implementors)
    output.append(" implementor(s), ")
    append_uint(ref_of(output), total_implementations)
    output.append(" method mapping(s), ")
    append_uint(ref_of(output), total_dynamic)
    output.append(" unknown dispatch site(s)")
    var index: ptr_uint = 0
    while index < shown_implementors:
        let slot = view.implementors.get(index) else:
            break
        let edge = unsafe: read(unsafe: read(slot))
        output.push_byte(10)
        output.append("  implementor ")
        output.append(edge.source.as_str())
        output.append(" at ")
        output.append(edge.path_rel.as_str())
        output.push_byte(58)
        append_uint(ref_of(output), edge.line)
        output.push_byte(58)
        append_uint(ref_of(output), edge.column)
        index += 1
    index = 0
    while index < shown_implementations:
        let mapping = view.implementations.get(index) else:
            break
        let item = unsafe: read(mapping)
        let decl_sym = unsafe: read(item.method_decl)
        let impl_sym = unsafe: read(item.implementation)
        output.push_byte(10)
        output.append("  ")
        output.append(decl_sym.qualified_name.as_str())
        output.append(" -> ")
        output.append(impl_sym.qualified_name.as_str())
        output.append(" (")
        output.append(impl_sym.path_rel.as_str())
        output.push_byte(58)
        append_uint(ref_of(output), impl_sym.line)
        output.push_byte(58)
        append_uint(ref_of(output), impl_sym.column)
        output.push_byte(41)
        index += 1
    index = 0
    while index < shown_dynamic:
        let slot = view.unknown_dispatch.get(index) else:
            break
        let edge = unsafe: read(unsafe: read(slot))
        output.push_byte(10)
        output.append("  unknown dispatch ")
        if edge.source.as_str().len > 0:
            output.append(edge.source.as_str())
        else:
            output.push_byte(63)
        output.append(" at ")
        output.append(edge.path_rel.as_str())
        output.push_byte(58)
        append_uint(ref_of(output), edge.line)
        output.push_byte(58)
        append_uint(ref_of(output), edge.column)
        index += 1
    if omitted_implementors > 0 or omitted_implementations > 0 or omitted_dynamic > 0:
        output.push_byte(10)
        output.append("omitted implementors=")
        append_uint(ref_of(output), omitted_implementors)
        output.append(" implementations=")
        append_uint(ref_of(output), omitted_implementations)
        output.append(" unknown_dispatch=")
        append_uint(ref_of(output), omitted_dynamic)
        output.append(" at --max-bytes ")
        append_uint(ref_of(output), max_bytes)
        output.append("; rerun with a larger budget")
    append_budget_retry_human(
        ref_of(output), retry_args,
        omitted_implementors > 0 or omitted_implementations > 0 or omitted_dynamic > 0,
        max_bytes,
    )
    append_gap_lines_human(ref_of(output), view.gaps)
    return output


public function render_implementations(
    query: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    selected: ptr_uint,
    max_bytes: ptr_uint,
    retry_args: span[str] = span[str](),
) -> Option[string.String]:
    var view = build_implementation_view(ref_of(facts), selected)
    defer: view.release()
    var max_items = view.implementors.len()
    if view.implementations.len() > max_items:
        max_items = view.implementations.len()
    if view.unknown_dispatch.len() > max_items:
        max_items = view.unknown_dispatch.len()
    var detail = RetryDetail.full
    while true:
        var full = if json_mode:
            render_implementations_json(
                ref_of(snapshot), ref_of(facts), query, selected, ref_of(view),
                max_bytes, max_items, retry_args, detail,
            )
        else:
            render_implementations_human(
                ref_of(facts), query, selected, ref_of(view), max_bytes, max_items,
                retry_args,
            )
        if full.as_str().len + 1 <= max_bytes:
            return Option[string.String].some(value = full)
        full.release()
        var base = if json_mode:
            render_implementations_json(
                ref_of(snapshot), ref_of(facts), query, selected, ref_of(view),
                max_bytes, 0, retry_args, detail,
            )
        else:
            render_implementations_human(
                ref_of(facts), query, selected, ref_of(view), max_bytes, 0,
                retry_args,
            )
        if base.as_str().len + 1 <= max_bytes:
            base.release()
            var low: ptr_uint = 0
            var high = max_items
            while high - low > 1:
                let mid = low + (high - low) / 2
                var probe = if json_mode:
                    render_implementations_json(
                        ref_of(snapshot), ref_of(facts), query, selected,
                        ref_of(view), max_bytes, mid, retry_args, detail,
                    )
                else:
                    render_implementations_human(
                        ref_of(facts), query, selected, ref_of(view), max_bytes,
                        mid, retry_args,
                    )
                let fits = probe.as_str().len + 1 <= max_bytes
                probe.release()
                if fits:
                    low = mid
                else:
                    high = mid
            var result = if json_mode:
                render_implementations_json(
                    ref_of(snapshot), ref_of(facts), query, selected,
                    ref_of(view), max_bytes, low, retry_args, detail,
                )
            else:
                render_implementations_human(
                    ref_of(facts), query, selected, ref_of(view), max_bytes, low,
                    retry_args,
                )
            return Option[string.String].some(value = result)
        base.release()
        if not json_mode:
            return Option[string.String].none
        match compact_retry_detail(detail):
            Option.some as next_detail:
                detail = next_detail.value
            Option.none:
                return Option[string.String].none

# =============================================================================
#  Project discovery
# =============================================================================


struct DependencyView:
    name: ptr[string.String]
    module_index: ptr_uint


struct ProjectView:
    test_flags: vec.Vec[bool]
    test_indices: vec.Vec[ptr_uint]
    dependencies: vec.Vec[DependencyView]
    source_roots: vec.Vec[string.String]
    gaps: vec.Vec[QueryGap]
    expect_error_count: ptr_uint
    lockfile_present: bool


extending ProjectView:
    public editable function release() -> void:
        this.test_flags.release()
        this.test_indices.release()
        this.dependencies.release()
        var index: ptr_uint = 0
        while index < this.source_roots.len():
            let item = this.source_roots.get(index) else:
                break
            unsafe: read(item).release()
            index += 1
        this.source_roots.release()
        this.gaps.release()


function attributes_have_test(attrs: span[ast.AttributeApplication]) -> bool:
    var index: ptr_uint = 0
    while index < attrs.len:
        let attr = unsafe: read(attrs.data + index)
        if attr.name.parts.len > 0:
            let last = unsafe: read(attr.name.parts.data + (attr.name.parts.len - 1))
            if last.equal("test"):
                return true
        index += 1
    return false


function source_file_has_tests(file: ast.SourceFile) -> bool:
    var index: ptr_uint = 0
    while index < file.declarations.len:
        let decl = unsafe: read(file.declarations.data + index)
        match decl:
            ast.Decl.decl_function as item:
                if attributes_have_test(item.attributes):
                    return true
            ast.Decl.decl_extending_block as ext:
                var mi: ptr_uint = 0
                while mi < ext.methods.len:
                    let method = unsafe: read(ext.methods.data + mi)
                    if attributes_have_test(method.attributes):
                        return true
                    mi += 1
            _:
                pass
        index += 1
    return false


function module_has_tests(
    snapshot: ref[snapshot_mod.Snapshot],
    module_name: str,
) -> bool:
    let module_ptr = snapshot.find_module(module_name) else:
        return false
    let module_info = unsafe: read(module_ptr)
    return source_file_has_tests(module_info.source_file)


function module_index_for_name(
    snapshot: ref[snapshot_mod.Snapshot],
    name: str,
) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < snapshot.modules.len():
        let module_ptr = snapshot.modules.get(index) else:
            break
        if unsafe: read(module_ptr).name.equal(name):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function append_unique_owned(
    items: ref[vec.Vec[string.String]],
    candidate: string.String,
) -> void:
    var owned = candidate
    var index: ptr_uint = 0
    while index < items.len():
        let existing = items.get(index) else:
            break
        if unsafe: read(existing).as_str().equal(owned.as_str()):
            owned.release()
            return
        index += 1
    items.push(owned)


function compare_owned_strings(
    left: ptr[string.String],
    right: ptr[string.String],
) -> int:
    return unsafe: read(left).as_str().compare(unsafe: read(right).as_str())


function build_project_view(snapshot: ref[snapshot_mod.Snapshot]) -> ProjectView:
    var view = ProjectView(
        test_flags = vec.Vec[bool].create(),
        test_indices = vec.Vec[ptr_uint].create(),
        dependencies = vec.Vec[DependencyView].create(),
        source_roots = vec.Vec[string.String].create(),
        gaps = vec.Vec[QueryGap].create(),
        expect_error_count = 0,
        lockfile_present = false,
    )
    var file_index: ptr_uint = 0
    while file_index < snapshot.project_files.len():
        let pf_ptr = snapshot.project_files.get(file_index) else:
            break
        let pf = unsafe: read(pf_ptr)
        var is_test = false
        if pf.is_expect_error:
            view.expect_error_count += 1
        else:
            is_test = module_has_tests(ref_of(snapshot), pf.module_name.as_str())
        view.test_flags.push(is_test)
        if pf.is_expect_error or is_test:
            view.test_indices.push(file_index)
        file_index += 1

    var di: ptr_uint = 0
    while di < snapshot.dependency_modules.len():
        let name_ptr = snapshot.dependency_modules.get(di) else:
            break
        let name = unsafe: read(name_ptr).as_str()
        match module_index_for_name(ref_of(snapshot), name):
            Option.some as module_idx:
                view.dependencies.push(DependencyView(name = name_ptr, module_index = module_idx.value))
            Option.none:
                pass
        di += 1

    var ri: ptr_uint = 0
    while ri < snapshot.source_target.roots.len():
        let root_ptr = snapshot.source_target.roots.get(ri) else:
            break
        let root_abs = unsafe: read(root_ptr).as_str()
        match path_ops.relative_path(root_abs, snapshot.path_root.as_str()):
            Option.some as rel:
                var keep = (
                    rel.value.as_str().len > 0
                    and not rel.value.as_str().equal("..")
                    and not rel.value.as_str().starts_with("../")
                    and not path_ops.is_absolute(rel.value.as_str())
                )
                if keep:
                    append_unique_owned(ref_of(view.source_roots), rel.value)
                else:
                    rel.value.release()
            Option.none:
                pass
        ri += 1
    view.source_roots.sort_by(compare_owned_strings)

    if snapshot.has_package:
        var lock_path = path_ops.join(
            snapshot.source_target.package_root.as_str(), "package.lock",
        )
        defer: lock_path.release()
        view.lockfile_present = fs.is_file(lock_path.as_str())
    else:
        push_gap(
            ref_of(view.gaps), "query/file-target",
            "target is a single source file; package build and test metadata are unavailable",
        )
    if not snapshot.build_inputs.complete:
        push_gap(
            ref_of(view.gaps), "query/build-inputs-incomplete",
            "one or more required build inputs could not be resolved for this snapshot",
        )
    return view


function write_optional_owned_string(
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


function write_project_json_object(
    snapshot: ref[snapshot_mod.Snapshot],
    view: ref[ProjectView],
    output: ref[string.String],
    shown_modules: ptr_uint,
    shown_dependencies: ptr_uint,
    shown_roots: ptr_uint,
    shown_tests: ptr_uint,
) -> void:
    output.push_byte(123)
    var pf = true
    write_optional_owned_string(
        ref_of(output), ref_of(pf), "package", snapshot.package_name,
    )
    inspect_json.key_string(ref_of(output), ref_of(pf), "package_kind", snapshot.package_kind)
    inspect_json.key_bool(ref_of(output), ref_of(pf), "has_package", snapshot.has_package)
    if snapshot.entry_rel.as_str().len > 0:
        inspect_json.key_string(ref_of(output), ref_of(pf), "entry", snapshot.entry_rel.as_str())
    else:
        inspect_json.key_null(ref_of(output), ref_of(pf), "entry")
    inspect_json.key_string(ref_of(output), ref_of(pf), "root_module", snapshot.root_module.as_str())
    inspect_json.key_string(ref_of(output), ref_of(pf), "platform", platform_text(snapshot.platform))
    inspect_json.key_string(ref_of(output), ref_of(pf), "target", snapshot.target_label.as_str())
    write_optional_owned_string(
        ref_of(output), ref_of(pf), "source_root", snapshot.source_root_rel,
    )
    inspect_json.key(ref_of(output), ref_of(pf), "source_roots")
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < shown_roots:
        if index > 0:
            output.push_byte(44)
        let root = view.source_roots.get(index) else:
            break
        inspect_json.value_string(ref_of(output), unsafe: read(root).as_str())
        index += 1
    output.push_byte(93)
    if view.lockfile_present:
        inspect_json.key_string(ref_of(output), ref_of(pf), "lockfile", "package.lock")
    else:
        inspect_json.key_null(ref_of(output), ref_of(pf), "lockfile")

    inspect_json.key(ref_of(output), ref_of(pf), "active_modules")
    output.push_byte(91)
    index = 0
    while index < shown_modules:
        let file_ptr = snapshot.project_files.get(index) else:
            break
        let file = unsafe: read(file_ptr)
        if index > 0:
            output.push_byte(44)
        output.push_byte(123)
        var mf = true
        inspect_json.key_string(ref_of(output), ref_of(mf), "name", file.module_name.as_str())
        inspect_json.key_string(ref_of(output), ref_of(mf), "path", file.path_rel.as_str())
        inspect_json.key_string(
            ref_of(output), ref_of(mf), "kind",
            if file.is_expect_error: "expect-error" else: "source",
        )
        let flag_ptr = view.test_flags.get(index) else:
            inspect_json.key_bool(ref_of(output), ref_of(mf), "has_tests", false)
            output.push_byte(125)
            index += 1
            continue
        inspect_json.key_bool(ref_of(output), ref_of(mf), "has_tests", unsafe: read(flag_ptr))
        output.push_byte(125)
        index += 1
    output.push_byte(93)

    inspect_json.key(ref_of(output), ref_of(pf), "dependencies")
    output.push_byte(91)
    index = 0
    while index < shown_dependencies:
        let dep_ptr = view.dependencies.get(index) else:
            break
        let dep = unsafe: read(dep_ptr)
        if index > 0:
            output.push_byte(44)
        output.push_byte(123)
        var df = true
        inspect_json.key_string(
            ref_of(output), ref_of(df), "module", unsafe: read(dep.name).as_str(),
        )
        let module_ptr = snapshot.modules.get(dep.module_index)
        if module_ptr != null:
            inspect_json.key_string(
                ref_of(output), ref_of(df), "path",
                unsafe: read(module_ptr).path_rel.as_str(),
            )
        else:
            inspect_json.key_null(ref_of(output), ref_of(df), "path")
        output.push_byte(125)
        index += 1
    output.push_byte(93)

    let target = snapshot.source_target
    inspect_json.key(ref_of(output), ref_of(pf), "build")
    output.append("{\"package_build\":")
    inspect_json.value_bool(ref_of(output), snapshot.has_package)
    output.append(",\"kind\":")
    inspect_json.value_string(ref_of(output), snapshot.package_kind)
    output.append(",\"profile_default\":")
    inspect_json.value_string(ref_of(output), target.profile_default.as_str())
    output.append(",\"declared_assets\":")
    inspect_json.value_uint(ref_of(output), target.build_assets.len())
    output.append(",\"declared_sources\":")
    inspect_json.value_uint(ref_of(output), target.build_sources.len())
    output.append(",\"compiler_flags\":")
    inspect_json.value_uint(ref_of(output), target.build_compiler_flags.len())
    output.append(",\"has_html_template\":")
    inspect_json.value_bool(ref_of(output), target.build_template.is_some())
    output.append(",\"has_linker_script\":")
    inspect_json.value_bool(ref_of(output), target.build_linker_script.is_some())
    output.append(",\"build_inputs\":")
    inspect_json.value_uint(ref_of(output), snapshot.build_inputs.entries.len())
    output.append(",\"build_inputs_complete\":")
    inspect_json.value_bool(ref_of(output), snapshot.build_inputs.complete)
    output.push_byte(125)

    inspect_json.key(ref_of(output), ref_of(pf), "tests")
    output.push_byte(123)
    var tf = true
    inspect_json.key_string(
        ref_of(output), ref_of(tf), "discovery",
        "active project modules with @[test] declarations plus expect-error fixtures",
    )
    inspect_json.key_int(
        ref_of(output), ref_of(tf), "expect_error_files", int<-view.expect_error_count,
    )
    inspect_json.key(ref_of(output), ref_of(tf), "files")
    output.push_byte(91)
    index = 0
    while index < shown_tests:
        let file_index_ptr = view.test_indices.get(index) else:
            break
        let test_file_index = unsafe: read(file_index_ptr)
        let file_ptr = snapshot.project_files.get(test_file_index) else:
            break
        if index > 0:
            output.push_byte(44)
        inspect_json.value_string(ref_of(output), unsafe: read(file_ptr).path_rel.as_str())
        index += 1
    output.push_byte(93)
    output.push_byte(125)
    output.push_byte(125)


function render_project_json(
    snapshot: ref[snapshot_mod.Snapshot],
    view: ref[ProjectView],
    max_bytes: ptr_uint,
    limit: ptr_uint,
    retry_args: span[str],
    detail: RetryDetail,
) -> string.String:
    let total_modules = snapshot.project_files.len()
    let total_dependencies = view.dependencies.len()
    let total_roots = view.source_roots.len()
    let total_tests = view.test_indices.len()
    let shown_modules = if limit < total_modules: limit else: total_modules
    let shown_dependencies = if limit < total_dependencies: limit else: total_dependencies
    let shown_roots = if limit < total_roots: limit else: total_roots
    let shown_tests = if limit < total_tests: limit else: total_tests
    let omitted_modules = total_modules - shown_modules
    let omitted_dependencies = total_dependencies - shown_dependencies
    let omitted_roots = total_roots - shown_roots
    let omitted_tests = total_tests - shown_tests
    let truncated = (
        omitted_modules > 0 or omitted_dependencies > 0
        or omitted_roots > 0 or omitted_tests > 0
    )
    let complete = view.gaps.len() == 0 and not truncated
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), "mtc.query.v1", true, complete, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "query", "project")
    inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", true)
    inspect_json.key(ref_of(output), ref_of(first), "project")
    write_project_json_object(
        ref_of(snapshot), ref_of(view), ref_of(output),
        shown_modules, shown_dependencies, shown_roots, shown_tests,
    )

    inspect_json.key(ref_of(output), ref_of(first), "counts")
    output.append("{\"active_modules\":")
    inspect_json.value_uint(ref_of(output), total_modules)
    output.append(",\"dependencies\":")
    inspect_json.value_uint(ref_of(output), total_dependencies)
    output.append(",\"source_roots\":")
    inspect_json.value_uint(ref_of(output), total_roots)
    output.append(",\"test_files\":")
    inspect_json.value_uint(ref_of(output), total_tests)
    output.append(",\"expect_error_files\":")
    inspect_json.value_uint(ref_of(output), view.expect_error_count)
    output.append(",\"build_inputs\":")
    inspect_json.value_uint(ref_of(output), snapshot.build_inputs.entries.len())
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "budget")
    write_budget_preamble(ref_of(output), max_bytes, truncated)
    output.append(",\"omitted\":{\"active_modules\":")
    inspect_json.value_uint(ref_of(output), omitted_modules)
    output.append(",\"dependencies\":")
    inspect_json.value_uint(ref_of(output), omitted_dependencies)
    output.append(",\"source_roots\":")
    inspect_json.value_uint(ref_of(output), omitted_roots)
    output.append(",\"test_files\":")
    inspect_json.value_uint(ref_of(output), omitted_tests)
    output.push_byte(125)
    write_budget_retry(
        ref_of(output), retry_args, truncated, max_bytes, detail,
    )
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
    write_gaps_array(ref_of(output), view.gaps)
    output_mod.close_document_empty(ref_of(output))
    return output


function render_project_human(
    snapshot: ref[snapshot_mod.Snapshot],
    view: ref[ProjectView],
    max_bytes: ptr_uint,
    limit: ptr_uint,
    retry_args: span[str],
) -> string.String:
    let total_modules = snapshot.project_files.len()
    let total_dependencies = view.dependencies.len()
    let total_roots = view.source_roots.len()
    let total_tests = view.test_indices.len()
    let shown_modules = if limit < total_modules: limit else: total_modules
    let shown_dependencies = if limit < total_dependencies: limit else: total_dependencies
    let shown_roots = if limit < total_roots: limit else: total_roots
    let shown_tests = if limit < total_tests: limit else: total_tests
    var output = string.String.create()
    output.append("project: ")
    match snapshot.package_name:
        Option.some as package_name:
            output.append(package_name.value.as_str())
        Option.none:
            output.append("(single file)")
    output.append(" [")
    output.append(snapshot.package_kind)
    output.append("] entry=")
    if snapshot.entry_rel.as_str().len > 0:
        output.append(snapshot.entry_rel.as_str())
    else:
        output.push_byte(45)
    output.append(" root=")
    output.append(snapshot.root_module.as_str())
    output.append(" platform=")
    output.append(platform_text(snapshot.platform))
    output.append(" target=")
    output.append(snapshot.target_label.as_str())
    output.push_byte(10)
    output.append("source root: ")
    match snapshot.source_root_rel:
        Option.some as source_root:
            output.append(source_root.value.as_str())
        Option.none:
            output.push_byte(45)
    output.append("; module roots: ")
    var index: ptr_uint = 0
    while index < shown_roots:
        let root = view.source_roots.get(index) else:
            break
        if index > 0:
            output.append(", ")
        output.append(unsafe: read(root).as_str())
        index += 1
    output.append("; lockfile: ")
    if view.lockfile_present:
        output.append("package.lock")
    else:
        output.append("absent")
    output.push_byte(10)
    output.append("active modules (")
    append_uint(ref_of(output), total_modules)
    output.append("):")
    index = 0
    while index < shown_modules:
        let file_ptr = snapshot.project_files.get(index) else:
            break
        let file = unsafe: read(file_ptr)
        output.push_byte(10)
        output.append("  ")
        output.append(file.path_rel.as_str())
        output.append("  ")
        output.append(file.module_name.as_str())
        output.append("  [")
        output.append(if file.is_expect_error: "expect-error" else: "source")
        if index < view.test_flags.len():
            let flag_ptr = view.test_flags.get(index) else:
                index += 1
                continue
            if unsafe: read(flag_ptr):
                output.append(", tests")
        output.push_byte(93)
        index += 1
    output.push_byte(10)
    output.append("dependencies (")
    append_uint(ref_of(output), total_dependencies)
    output.append("):")
    index = 0
    while index < shown_dependencies:
        let dep_ptr = view.dependencies.get(index) else:
            break
        let dep = unsafe: read(dep_ptr)
        output.push_byte(10)
        output.append("  ")
        output.append(unsafe: read(dep.name).as_str())
        let module_ptr = snapshot.modules.get(dep.module_index)
        if module_ptr != null:
            output.append("  ")
            output.append(unsafe: read(module_ptr).path_rel.as_str())
        index += 1
    let target = snapshot.source_target
    output.push_byte(10)
    output.append("build: package=")
    output.append(if snapshot.has_package: "yes" else: "no")
    output.append(" kind=")
    output.append(snapshot.package_kind)
    output.append(" profile=")
    output.append(target.profile_default.as_str())
    output.append(" assets=")
    append_uint(ref_of(output), target.build_assets.len())
    output.append(" sources=")
    append_uint(ref_of(output), target.build_sources.len())
    output.append(" flags=")
    append_uint(ref_of(output), target.build_compiler_flags.len())
    output.append(" inputs=")
    append_uint(ref_of(output), snapshot.build_inputs.entries.len())
    output.append(" complete=")
    output.append(if snapshot.build_inputs.complete: "yes" else: "no")
    output.push_byte(10)
    output.append("tests: ")
    append_uint(ref_of(output), total_tests)
    output.append(" file(s), expect-error=")
    append_uint(ref_of(output), view.expect_error_count)
    index = 0
    while index < shown_tests:
        let index_ptr = view.test_indices.get(index) else:
            break
        let test_index = unsafe: read(index_ptr)
        let file_ptr = snapshot.project_files.get(test_index) else:
            break
        output.push_byte(10)
        output.append("  ")
        output.append(unsafe: read(file_ptr).path_rel.as_str())
        index += 1
    let omitted_modules = total_modules - shown_modules
    let omitted_dependencies = total_dependencies - shown_dependencies
    let omitted_roots = total_roots - shown_roots
    let omitted_tests = total_tests - shown_tests
    if (
        omitted_modules > 0 or omitted_dependencies > 0
        or omitted_roots > 0 or omitted_tests > 0
    ):
        output.push_byte(10)
        output.append("omitted active_modules=")
        append_uint(ref_of(output), omitted_modules)
        output.append(" dependencies=")
        append_uint(ref_of(output), omitted_dependencies)
        output.append(" source_roots=")
        append_uint(ref_of(output), omitted_roots)
        output.append(" test_files=")
        append_uint(ref_of(output), omitted_tests)
        output.append(" at --max-bytes ")
        append_uint(ref_of(output), max_bytes)
        output.append("; rerun with a larger budget")
    append_budget_retry_human(
        ref_of(output), retry_args,
        omitted_modules > 0 or omitted_dependencies > 0
        or omitted_roots > 0 or omitted_tests > 0,
        max_bytes,
    )
    append_gap_lines_human(ref_of(output), view.gaps)
    return output


public function render_project(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    max_bytes: ptr_uint,
    retry_args: span[str] = span[str](),
) -> Option[string.String]:
    var view = build_project_view(ref_of(snapshot))
    defer: view.release()
    var max_items = snapshot.project_files.len()
    if view.dependencies.len() > max_items:
        max_items = view.dependencies.len()
    if view.source_roots.len() > max_items:
        max_items = view.source_roots.len()
    if view.test_indices.len() > max_items:
        max_items = view.test_indices.len()
    var detail = RetryDetail.full
    while true:
        var full = if json_mode:
            render_project_json(
                ref_of(snapshot), ref_of(view), max_bytes, max_items, retry_args,
                detail,
            )
        else:
            render_project_human(
                ref_of(snapshot), ref_of(view), max_bytes, max_items, retry_args,
            )
        if full.as_str().len + 1 <= max_bytes:
            return Option[string.String].some(value = full)
        full.release()
        var base = if json_mode:
            render_project_json(
                ref_of(snapshot), ref_of(view), max_bytes, 0, retry_args,
                detail,
            )
        else:
            render_project_human(
                ref_of(snapshot), ref_of(view), max_bytes, 0, retry_args,
            )
        if base.as_str().len + 1 <= max_bytes:
            base.release()
            var low: ptr_uint = 0
            var high = max_items
            while high - low > 1:
                let mid = low + (high - low) / 2
                var probe = if json_mode:
                    render_project_json(
                        ref_of(snapshot), ref_of(view), max_bytes, mid,
                        retry_args, detail,
                    )
                else:
                    render_project_human(
                        ref_of(snapshot), ref_of(view), max_bytes, mid, retry_args,
                    )
                let fits = probe.as_str().len + 1 <= max_bytes
                probe.release()
                if fits:
                    low = mid
                else:
                    high = mid
            var result = if json_mode:
                render_project_json(
                    ref_of(snapshot), ref_of(view), max_bytes, low, retry_args,
                    detail,
                )
            else:
                render_project_human(
                    ref_of(snapshot), ref_of(view), max_bytes, low, retry_args,
                )
            return Option[string.String].some(value = result)
        base.release()
        if not json_mode:
            return Option[string.String].none
        match compact_retry_detail(detail):
            Option.some as next_detail:
                detail = next_detail.value
            Option.none:
                return Option[string.String].none
