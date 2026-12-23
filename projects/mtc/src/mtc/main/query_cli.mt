## `mtc query symbol` / `mtc query references` — read-only symbol lookup and
## reference evidence over the shared analysis snapshot.

import std.fmt as fmt
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.discovery as discovery_mod
import mtc.query.facts as facts_mod
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols

public const QUERY_SCHEMA: str = "mtc.query.v1"


struct QueryCounts:
    references: ptr_uint
    calls: ptr_uint
    value_refs: ptr_uint
    type_refs: ptr_uint
    member_accesses: ptr_uint
    constructions: ptr_uint


function print_diagnostic_lines(items: vec.Vec[output_mod.Diagnostic]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        let diag = unsafe: read(item)
        var line = string.String.create()
        defer: line.release()
        line.append(diag.severity.as_str())
        line.append("[")
        line.append(diag.code.as_str())
        line.append("]: ")
        line.append(diag.message.as_str())
        if diag.path.as_str().len > 0:
            line.append(" -- ")
            line.append(diag.path.as_str())
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), diag.line)
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), diag.column)
        main.eprint_line(line.as_str())
        index += 1


function error_message(prefix: str, detail: str) -> int:
    var line = string.String.create()
    defer: line.release()
    line.append(prefix)
    line.append(detail)
    main.eprint_line(line.as_str())
    return 1


function emit_bare_failure(
    schema: str,
    json_mode: bool,
    target_label: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), schema, target_label, code, message,
        )
        output_mod.print_json_line(output.as_str())
        return 1
    var line = string.String.create()
    defer: line.release()
    line.append("error[")
    line.append(code)
    line.append("]: ")
    line.append(message)
    main.eprint_line(line.as_str())
    return 1


function emit_snapshot_failure(
    schema: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
) -> int:
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    output_mod.collect_program_diagnostics(ref_of(snapshot), ref_of(diagnostics))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), schema, false, false, snapshot)
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_diagnostic_lines(diagnostics)
    return 1


## Concise diagnostic used when a resolution failure's full candidate list
## would exceed the discovery budget.  The structured envelope carries exact
## matched/returned/omitted counts; this text stays actionable and bounded.
function bounded_target_failure_message(code: str, total_candidates: ptr_uint) -> string.String:
    var message = string.String.create()
    if code == "query/ambiguous-target":
        message.append("ambiguous symbol (")
        fmt.append_ptr_uint(ref_of(message), total_candidates)
        message.append(" candidates); candidate list truncated by --max-bytes; pass a qualified name or --select INDEX (1..")
        fmt.append_ptr_uint(ref_of(message), total_candidates)
        message.append(") or increase --max-bytes")
    else if code == "query/invalid-selection":
        message.append("--select is outside the candidate list; pass a valid --select INDEX or a qualified name")
    else if code == "query/target-not-found":
        message.append("symbol not found; pass a qualified name")
    else:
        message.append("diagnostic truncated by --max-bytes")
    return message


function render_target_failure_json(
    schema: str,
    query: str,
    code: str,
    message: str,
    candidates: vec.Vec[ptr_uint],
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    limit: ptr_uint,
    bounded: bool,
    max_bytes: ptr_uint,
    retry_args: span[str],
    detail: discovery_mod.RetryDetail = discovery_mod.RetryDetail.full,
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(ref_of(output), schema, false, false, snapshot)
    output.push_byte(44)
    var field_first = true
    inspect_json.key_string(ref_of(output), ref_of(field_first), "query", query)
    inspect_json.key(ref_of(output), ref_of(field_first), "candidates")
    if bounded:
        output_mod.write_candidates_prefix(ref_of(output), ref_of(facts), candidates, limit)
        let total = candidates.len()
        let returned = if limit < total: limit else: total
        let omitted = total - returned
        output.push_byte(44)
        output.append("\"counts\":{\"matched\":")
        inspect_json.value_uint(ref_of(output), total)
        output.append(",\"returned\":")
        inspect_json.value_uint(ref_of(output), returned)
        output.append(",\"omitted\":")
        inspect_json.value_uint(ref_of(output), omitted)
        output.push_byte(125)
        output.push_byte(44)
        output.append("\"budget\":{\"max_bytes\":")
        inspect_json.value_uint(ref_of(output), max_bytes)
        output.append(",\"minimum_bytes\":")
        inspect_json.value_uint(ref_of(output), discovery_mod.MIN_QUERY_BYTES)
        output.append(",\"truncated\":")
        inspect_json.value_bool(ref_of(output), omitted > 0)
        output.append(",\"omitted\":{\"candidates\":")
        inspect_json.value_uint(ref_of(output), omitted)
        output.push_byte(125)
        discovery_mod.write_budget_retry(
            ref_of(output), retry_args, omitted > 0, max_bytes, detail,
        )
        output.push_byte(125)
    else:
        output_mod.write_candidates_array(ref_of(output), ref_of(facts), candidates)
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    diagnostics.push(output_mod.create_diagnostic(
        "", 0, 0, 0, "error", code, message,
    ))
    output_mod.close_document(ref_of(output), diagnostics)
    return output


## Render one target-resolution failure.  The full candidate list is kept when
## it fits; otherwise the shared retry ladder is tried (drop the display
## command, then the argv) before the candidate list is shrunk, so a long
## relative operand still yields an actionable bounded v1 envelope.
public function render_target_failure(
    schema: str,
    query: str,
    code: str,
    message: str,
    candidates: vec.Vec[ptr_uint],
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    max_bytes: ptr_uint,
    retry_args: span[str],
) -> string.String:
    var output = render_target_failure_json(
        schema, query, code, message, candidates, facts, snapshot,
        candidates.len(), false, 0, retry_args,
    )
    if max_bytes == 0 or output.as_str().len + 1 <= max_bytes:
        return output
    output.release()
    var bounded_message = bounded_target_failure_message(code, candidates.len())
    defer: bounded_message.release()
    var detail = discovery_mod.RetryDetail.full
    while true:
        var base = render_target_failure_json(
            schema, query, code, bounded_message.as_str(), candidates,
            facts, snapshot, 0, true, max_bytes, retry_args, detail,
        )
        if base.as_str().len + 1 <= max_bytes:
            base.release()
            var low: ptr_uint = 0
            var high = candidates.len() + 1
            while high - low > 1:
                let mid = low + (high - low) / 2
                var probe = render_target_failure_json(
                    schema, query, code, bounded_message.as_str(),
                    candidates, facts, snapshot, mid, true, max_bytes,
                    retry_args, detail,
                )
                let fits = probe.as_str().len + 1 <= max_bytes
                probe.release()
                if fits:
                    low = mid
                else:
                    high = mid
            var bounded = render_target_failure_json(
                schema, query, code, bounded_message.as_str(),
                candidates, facts, snapshot, low, true, max_bytes,
                retry_args, detail,
            )
            if bounded.as_str().len + 1 <= max_bytes:
                return bounded
            bounded.release()
        else:
            base.release()
        match discovery_mod.compact_retry_detail(detail):
            Option.some as next_detail:
                detail = next_detail.value
            Option.none:
                break
    # Last resort: no candidates, short text, instruction-only retry.  This
    # stays a bounded v1 envelope instead of reverting to the oversized error.
    return render_target_failure_json(
        schema, query, code, "diagnostic truncated by --max-bytes",
        candidates, facts, snapshot, 0, true, max_bytes, retry_args,
        discovery_mod.RetryDetail.instruction,
    )


function emit_target_failure(
    schema: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    code: str,
    message: str,
    candidates: vec.Vec[ptr_uint],
    facts: ref[symbols.FactSet],
    max_bytes: ptr_uint = 0,
    retry_args: span[str] = span[str](),
) -> int:
    if json_mode:
        var output = render_target_failure(
            schema, query, code, message, candidates, facts, snapshot,
            max_bytes, retry_args,
        )
        defer: output.release()
        output_mod.print_json_line(output.as_str())
        return 1
    var line = string.String.create()
    defer: line.release()
    line.append("error[")
    line.append(code)
    line.append("]: ")
    line.append(message)
    if max_bytes > 0 and line.as_str().len + 1 > max_bytes:
        var bounded_message = bounded_target_failure_message(code, candidates.len())
        defer: bounded_message.release()
        line.clear()
        line.append("error[")
        line.append(code)
        line.append("]: ")
        line.append(bounded_message.as_str())
    main.eprint_line(line.as_str())
    return 1


function emit_query_failure(
    schema: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    code: str,
    message: str,
) -> int:
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    diagnostics.push(output_mod.create_diagnostic(
        "", 0, 0, 0, "error", code, message,
    ))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(
            ref_of(output), schema, false, false, ref_of(snapshot),
        )
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    var line = string.String.create()
    defer: line.release()
    line.append("error[")
    line.append(code)
    line.append("]: ")
    line.append(message)
    main.eprint_line(line.as_str())
    return 1


function emit_budget_failure(
    schema: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    max_bytes: ptr_uint,
) -> int:
    var message = string.String.create()
    defer: message.release()
    if max_bytes < discovery_mod.MIN_QUERY_BYTES:
        message.append("--max-bytes ")
        fmt.append_ptr_uint(ref_of(message), max_bytes)
        message.append(" is below the minimum supported budget ")
        fmt.append_ptr_uint(ref_of(message), discovery_mod.MIN_QUERY_BYTES)
    else:
        message.append("response for ")
        message.append(query)
        message.append(" cannot fit within --max-bytes ")
        fmt.append_ptr_uint(ref_of(message), max_bytes)
        message.append("; increase the budget")
    return emit_query_failure(
        schema, json_mode, snapshot, query, "query/budget-too-small",
        message.as_str(),
    )


function is_discovery_command(subcommand: str) -> bool:
    return (
        subcommand == "project" or subcommand == "callers"
        or subcommand == "callees" or subcommand == "implementations"
    )


function query_budget(max_bytes_opt: Option[ptr_uint]) -> ptr_uint:
    match max_bytes_opt:
        Option.some as value:
            return value.value
        Option.none:
            return discovery_mod.DEFAULT_QUERY_BYTES


function write_symbol_field(
    output: ref[string.String],
    facts: ref[symbols.FactSet],
    symbol_index: Option[ptr_uint],
) -> void:
    output.push_byte(44)
    var first = true
    inspect_json.key(output, ref_of(first), "symbol")
    match symbol_index:
        Option.some as idx_opt:
            let sym_ptr = facts.symbols.get(idx_opt.value) else:
                inspect_json.value_null(output)
                return
            output_mod.write_symbol_object(output, unsafe: read(sym_ptr))
        Option.none:
            inspect_json.value_null(output)


function write_symbol_candidates_field(
    output: ref[string.String],
    facts: ref[symbols.FactSet],
    candidates: vec.Vec[ptr_uint],
) -> void:
    output.push_byte(44)
    var first = true
    inspect_json.key(output, ref_of(first), "candidates")
    output_mod.write_candidates_array(output, facts, candidates)


function write_common_query_fields(
    output: ref[string.String],
    query: str,
    resolved: bool,
) -> void:
    output.push_byte(44)
    var first = true
    inspect_json.key_string(output, ref_of(first), "query", query)
    inspect_json.key_bool(output, ref_of(first), "resolved", resolved)


function print_query_symbol_human(
    facts: ref[symbols.FactSet],
    result: ref[resolve_mod.CandidateSet],
) -> void:
    match result.selected:
        Option.some as selected:
            let sym_ptr = facts.symbols.get(selected.value) else:
                return
            let sym = unsafe: read(sym_ptr)
            var line = string.String.create()
            defer: line.release()
            line.append(sym.qualified_name.as_str())
            line.append(" [")
            line.append(sym.kind)
            line.append("] ")
            line.append(sym.path_rel.as_str())
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), sym.line)
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), sym.column)
            line.append("\n  ")
            line.append(sym.signature.as_str())
            if sym.doc.as_str().len > 0:
                line.append("\n  \"")
                line.append(sym.doc.as_str())
                line.append("\"")
            output_mod.print_text_line(line.as_str())
        Option.none:
            output_mod.print_text_line("candidates:")
            var index: ptr_uint = 0
            while index < result.candidates.len():
                let idx_ptr = result.candidates.get(index) else:
                    break
                let sym_ptr = facts.symbols.get(unsafe: read(idx_ptr)) else:
                    index += 1
                    continue
                let sym = unsafe: read(sym_ptr)
                var line = string.String.create()
                defer: line.release()
                fmt.append_ptr_uint(ref_of(line), index + 1)
                line.append("  ")
                line.append(sym.qualified_name.as_str())
                line.append("  ")
                line.append(sym.kind)
                line.append("  ")
                line.append(sym.path_rel.as_str())
                line.push_byte(58)
                fmt.append_ptr_uint(ref_of(line), sym.line)
                line.push_byte(58)
                fmt.append_ptr_uint(ref_of(line), sym.column)
                line.append("  ")
                line.append(sym.signature.as_str())
                output_mod.print_text_line(line.as_str())
                index += 1
            output_mod.print_text_line("select with --select INDEX or pass a qualified name")


function is_reference_edge(kind: str) -> bool:
    return (
        kind == "call" or kind == "method_call" or kind == "value_reference"
        or kind == "type_reference" or kind == "member_access" or kind == "construction"
    )


function count_reference_kind(counts: ref[QueryCounts], edge: symbols.Edge) -> void:
    counts.references += 1
    if edge.kind == "call" or edge.kind == "method_call":
        counts.calls += 1
    else if edge.kind == "value_reference":
        counts.value_refs += 1
    else if edge.kind == "type_reference":
        counts.type_refs += 1
    else if edge.kind == "member_access":
        counts.member_accesses += 1
    else if edge.kind == "construction":
        counts.constructions += 1


function has_unresolved_call_edges(facts: ref[symbols.FactSet]) -> bool:
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.certainty == "unresolved" and (edge.kind == "call" or edge.kind == "method_call"):
            return true
        index += 1
    return false


function run_query_references(
    query: str,
    json_mode: bool,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    symbol_index: ptr_uint,
) -> int:
    let sym_ptr = facts.symbols.get(symbol_index) else:
        return emit_bare_failure(
            QUERY_SCHEMA, json_mode, snapshot.target_label.as_str(),
            "query/target-not-found", "symbol not found",
        )
    let sym = unsafe: read(sym_ptr)
    var counts = QueryCounts(
        references = 0, calls = 0, value_refs = 0,
        type_refs = 0, member_accesses = 0, constructions = 0,
    )
    var value_edges = false
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        index += 1
        let edge = unsafe: read(edge_ptr)
        if not is_reference_edge(edge.kind) or not edge.target.as_str().equal(sym.qualified_name.as_str()):
            continue
        count_reference_kind(ref_of(counts), edge)
        if edge.kind == "value_reference" and (
            edge.reason == "callable-value" or edge.reason == "imported-callable-value"
            or edge.reason == "global-callable"
        ):
            value_edges = true

    let method_dispatch_possible = (
        (sym.kind == "method" or sym.kind == "interface_method")
        and has_unresolved_call_edges(ref_of(facts))
    )
    let indirect_gap = value_edges or method_dispatch_possible
    let complete = not indirect_gap

    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), QUERY_SCHEMA, true, complete, snapshot)
        write_common_query_fields(ref_of(output), query, true)
        write_symbol_field(ref_of(output), facts, Option[ptr_uint].some(value = symbol_index))
        output.push_byte(44)
        var first = true
        inspect_json.key(ref_of(output), ref_of(first), "references")
        output.push_byte(91)
        var emitted: ptr_uint = 0
        index = 0
        while index < facts.edges.len():
            let edge_ptr = facts.edges.get(index) else:
                break
            index += 1
            let edge = unsafe: read(edge_ptr)
            if not is_reference_edge(edge.kind) or not edge.target.as_str().equal(sym.qualified_name.as_str()):
                continue
            if emitted > 0:
                output.push_byte(44)
            output_mod.write_edge_object(ref_of(output), edge)
            emitted += 1
        output.push_byte(93)
        inspect_json.key(ref_of(output), ref_of(first), "counts")
        output.append("{\"references\":")
        inspect_json.value_uint(ref_of(output), counts.references)
        output.append(",\"calls\":")
        inspect_json.value_uint(ref_of(output), counts.calls)
        output.append(",\"value_references\":")
        inspect_json.value_uint(ref_of(output), counts.value_refs)
        output.append(",\"type_references\":")
        inspect_json.value_uint(ref_of(output), counts.type_refs)
        output.append(",\"member_accesses\":")
        inspect_json.value_uint(ref_of(output), counts.member_accesses)
        output.append(",\"constructions\":")
        inspect_json.value_uint(ref_of(output), counts.constructions)
        output.push_byte(125)
        inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
        output.push_byte(91)
        if indirect_gap:
            output.append(
                "{\"code\":\"query/indirect-callers-possible\",\"message\":\"a callable value or unresolved dispatch can reach this symbol outside direct edges\"}",
            )
        output.push_byte(93)
        output_mod.close_document_empty(ref_of(output))
        output_mod.print_json_line(output.as_str())
        return 0

    var header = string.String.create()
    defer: header.release()
    header.append(sym.qualified_name.as_str())
    header.append(" — ")
    header.append(sym.kind)
    header.append(" (")
    header.append(sym.path_rel.as_str())
    header.push_byte(58)
    fmt.append_ptr_uint(ref_of(header), sym.line)
    header.push_byte(58)
    fmt.append_ptr_uint(ref_of(header), sym.column)
    header.append(")\n")
    header.append(sym.signature.as_str())
    header.append("\nreferences: ")
    fmt.append_ptr_uint(ref_of(header), counts.references)
    if indirect_gap:
        header.append("\ncoverage gap: callable value or indirect dispatch may call this symbol")
    output_mod.print_text_line(header.as_str())
    index = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        index += 1
        let edge = unsafe: read(edge_ptr)
        if not is_reference_edge(edge.kind) or not edge.target.as_str().equal(sym.qualified_name.as_str()):
            continue
        var line = string.String.create()
        defer: line.release()
        line.append(edge.path_rel.as_str())
        line.push_byte(58)
        fmt.append_ptr_uint(ref_of(line), edge.line)
        line.push_byte(58)
        fmt.append_ptr_uint(ref_of(line), edge.column)
        line.append("  ")
        line.append(edge.kind)
        line.append("  [")
        line.append(edge.certainty)
        line.append("] ")
        line.append(edge.reason)
        if edge.source.as_str().len > 0:
            line.append("  in ")
            line.append(edge.source.as_str())
        output_mod.print_text_line(line.as_str())
    return 0


public function render_query_symbol_json(
    query: str,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    result: ref[resolve_mod.CandidateSet],
) -> string.String:
    let candidates_mode = result.status == "candidates"
    var output = string.String.create()
    output_mod.begin_document(ref_of(output), QUERY_SCHEMA, true, true, snapshot)
    write_common_query_fields(ref_of(output), query, not candidates_mode)
    write_symbol_field(ref_of(output), facts, result.selected)
    write_symbol_candidates_field(ref_of(output), facts, result.candidates)
    output_mod.close_document_empty(ref_of(output))
    return output


function run_query_symbol(
    query: str,
    json_mode: bool,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    result: ref[resolve_mod.CandidateSet],
) -> int:
    if result.status == "not-found":
        var message = string.String.create()
        defer: message.release()
        message.append("symbol not found: ")
        message.append(query)
        return emit_target_failure(
            QUERY_SCHEMA, json_mode, snapshot, query, "query/target-not-found",
            message.as_str(), result.candidates, facts,
        )
    if result.status == "invalid-selection":
        var message = string.String.create()
        defer: message.release()
        message.append("--select is outside the candidate list for ")
        message.append(query)
        return emit_target_failure(
            QUERY_SCHEMA, json_mode, snapshot, query, "query/invalid-selection",
            message.as_str(), result.candidates, facts,
        )
    let candidates_mode = result.status == "candidates"
    if json_mode:
        var output = render_query_symbol_json(query, facts, snapshot, result)
        defer: output.release()
        output_mod.print_json_line(output.as_str())
        return 0
    print_query_symbol_human(ref_of(facts), ref_of(result))
    return 0


function run_resolved_query(
    subcommand: str,
    query: str,
    json_mode: bool,
    select: Option[ptr_uint],
    max_bytes: ptr_uint,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    retry_args: span[str],
) -> int:
    var result = resolve_mod.resolve_symbol(ref_of(facts), query, select)
    defer: result.release()
    if subcommand == "symbol":
        return run_query_symbol(query, json_mode, facts, snapshot, ref_of(result))
    match result.selected:
        Option.some as selected:
            if subcommand == "references":
                return run_query_references(query, json_mode, facts, snapshot, selected.value)
            if subcommand == "callers" or subcommand == "callees":
                let rendered = discovery_mod.render_relation(
                    subcommand, query, json_mode, ref_of(snapshot), ref_of(facts),
                    selected.value, max_bytes, retry_args,
                )
                match rendered:
                    Option.some as text:
                        defer: text.value.release()
                        if json_mode:
                            output_mod.print_json_line(text.value.as_str())
                        else:
                            output_mod.print_text_line(text.value.as_str())
                        return 0
                    Option.none:
                        return emit_budget_failure(
                            QUERY_SCHEMA, json_mode, ref_of(snapshot), query, max_bytes,
                        )
            if subcommand == "implementations":
                let sym_ptr = facts.symbols.get(selected.value) else:
                    return emit_query_failure(
                        QUERY_SCHEMA, json_mode, ref_of(snapshot), query,
                        "query/target-not-found", "symbol not found",
                    )
                let sym = unsafe: read(sym_ptr)
                if not discovery_mod.symbol_supports_implementations(sym.kind):
                    var message = string.String.create()
                    defer: message.release()
                    message.append("implementations query supports interface or interface_method symbols, not ")
                    message.append(sym.kind)
                    message.append(": ")
                    message.append(sym.qualified_name.as_str())
                    return emit_query_failure(
                        QUERY_SCHEMA, json_mode, ref_of(snapshot), query,
                        "query/implementations-unsupported", message.as_str(),
                    )
                let rendered = discovery_mod.render_implementations(
                    query, json_mode, ref_of(snapshot), ref_of(facts),
                    selected.value, max_bytes, retry_args,
                )
                match rendered:
                    Option.some as text:
                        defer: text.value.release()
                        if json_mode:
                            output_mod.print_json_line(text.value.as_str())
                        else:
                            output_mod.print_text_line(text.value.as_str())
                        return 0
                    Option.none:
                        return emit_budget_failure(
                            QUERY_SCHEMA, json_mode, ref_of(snapshot), query, max_bytes,
                        )
            return emit_query_failure(
                QUERY_SCHEMA, json_mode, ref_of(snapshot), query,
                "query/unsupported-operation", "unsupported query operation",
            )
        Option.none:
            var message = string.String.create()
            defer: message.release()
            var code = ""
            if result.status == "not-found":
                code = "query/target-not-found"
                message.append("symbol not found: ")
                message.append(query)
            else if result.status == "invalid-selection":
                code = "query/invalid-selection"
                message.append("--select is outside the candidate list for ")
                message.append(query)
            else:
                code = "query/ambiguous-target"
                message.append("ambiguous symbol ")
                message.append(query)
                message.append(" (")
                fmt.append_ptr_uint(ref_of(message), result.candidates.len())
                message.append(" candidates); pass a qualified name or --select INDEX")
            let error_budget = if is_discovery_command(subcommand): max_bytes else: 0
            return emit_target_failure(
                QUERY_SCHEMA, json_mode, snapshot, query, code, message.as_str(),
                result.candidates, facts, error_budget, retry_args,
            )


public function run_query_target(
    subcommand: str,
    query: str,
    json_mode: bool,
    select: Option[ptr_uint],
    max_bytes_opt: Option[ptr_uint],
    target: ref[project_mod.Target],
    schema: str,
    retry_args: span[str],
) -> int:
    let max_bytes = query_budget(max_bytes_opt)
    let bounded = is_discovery_command(subcommand)
    var attempt: ptr_uint = 0
    while attempt < 2:
        attempt += 1
        var snapshot = snapshot_mod.open_snapshot(ref_of(target))
        if snapshot.has_errors():
            let code = emit_snapshot_failure(schema, json_mode, ref_of(snapshot))
            snapshot.release()
            return code
        if bounded and max_bytes < discovery_mod.MIN_QUERY_BYTES:
            let code = emit_budget_failure(
                schema, json_mode, ref_of(snapshot), query, max_bytes,
            )
            snapshot.release()
            return code
        if subcommand == "project":
            var rendered = discovery_mod.render_project(
                json_mode, ref_of(snapshot), max_bytes, retry_args,
            )
            if not snapshot.is_fresh():
                match rendered:
                    Option.some as text:
                        text.value.release()
                    Option.none:
                        pass
                snapshot.release()
                continue
            match rendered:
                Option.some as text:
                    defer: text.value.release()
                    if json_mode:
                        output_mod.print_json_line(text.value.as_str())
                    else:
                        output_mod.print_text_line(text.value.as_str())
                    snapshot.release()
                    return 0
                Option.none:
                    let code = emit_budget_failure(
                        schema, json_mode, ref_of(snapshot), query, max_bytes,
                    )
                    snapshot.release()
                    return code
        var facts = if subcommand.equal("symbol"):
            facts_mod.build_declaration_facts(ref_of(snapshot))
        else:
            facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            facts.release()
            snapshot.release()
            continue
        let code = run_resolved_query(
            subcommand, query, json_mode, select, max_bytes,
            ref_of(facts), ref_of(snapshot), retry_args,
        )
        facts.release()
        snapshot.release()
        return code
    return emit_bare_failure(
        schema, json_mode, target.target_label.as_str(), "query/stale-snapshot",
        "source files changed while reading the snapshot",
    )


## `mtc query symbol NAME|mtc query references NAME [PATH] [options]`.
public function query_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var format_text = "human"
    var path_opt: Option[str] = Option[str].none
    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var select_opt: Option[ptr_uint] = Option[ptr_uint].none
    var max_bytes_opt: Option[ptr_uint] = Option[ptr_uint].none
    var index: ptr_uint = 1
    var seen_separator = false
    while index < args.len:
        let arg = args[index]
        if not seen_separator and (arg == "-I" or arg == "--include-path"):
            if index + 1 >= args.len:
                return error_message("query: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return error_message("query: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return error_message("query: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return error_message("query: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return error_message("query: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return error_message("query: ", "--platform requires a value")
            match main.parse_platform_name(args[index + 1]):
                Option.some as parsed:
                    platform = parsed.value
                    platform_explicit = true
                Option.none:
                    return 1
            index += 2
            continue
        if not seen_separator and arg.starts_with("--platform="):
            match main.parse_platform_name(arg.slice(11, arg.len - 11)):
                Option.some as parsed:
                    platform = parsed.value
                    platform_explicit = true
                Option.none:
                    return 1
            index += 1
            continue
        if not seen_separator and arg == "--select":
            if index + 1 >= args.len:
                return error_message("query: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return error_message("query: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return error_message("query: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 1
            continue
        if not seen_separator and arg == "--max-bytes":
            if index + 1 >= args.len:
                return error_message("query: ", "--max-bytes requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return error_message("query: ", "--max-bytes requires a positive integer")
            max_bytes_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--max-bytes="):
            let parsed = main.parse_positive_int(arg.slice(12, arg.len - 12)) else:
                return error_message("query: ", "--max-bytes requires a positive integer")
            max_bytes_opt = Option[ptr_uint].some(value = parsed)
            index += 1
            continue
        if not seen_separator and arg == "--locked":
            locked = true
            index += 1
            continue
        if not seen_separator and arg == "--frozen":
            frozen = true
            index += 1
            continue
        if not seen_separator and arg.starts_with("-"):
            return error_message("query: unknown option ", arg)
        positionals.push(arg)
        index += 1

    if positionals.len() < 1:
        return error_message(
            "query: ",
            "expected `project` or `symbol|references|callers|callees|implementations NAME`",
        )
    let subcommand_ptr = positionals.get(0) else:
        return 1
    let subcommand = unsafe: read(subcommand_ptr)
    let known_subcommand = (
        subcommand.equal("symbol") or subcommand.equal("references")
        or subcommand.equal("project") or subcommand.equal("callers")
        or subcommand.equal("callees") or subcommand.equal("implementations")
    )
    if not known_subcommand:
        return error_message(
            "query: ",
            "unknown subcommand (expected symbol, references, project, callers, callees or implementations)",
        )
    var query = "project"
    var operand: Option[str] = path_opt
    if subcommand.equal("project"):
        if select_opt.is_some():
            return error_message("query: ", "--select is not valid for project")
        if positionals.len() > 2:
            return error_message("query: ", "unexpected extra operand")
        if positionals.len() == 2:
            if path_opt.is_some():
                return error_message("query: ", "pass the path either positionally or with --path")
            let second_ptr = positionals.get(1) else:
                return 1
            operand = Option[str].some(value = unsafe: read(second_ptr))
    else:
        if max_bytes_opt.is_some() and not (
            subcommand.equal("callers") or subcommand.equal("callees")
            or subcommand.equal("implementations")
        ):
            return error_message(
                "query: ",
                "--max-bytes is only supported for project, callers, callees and implementations",
            )
        if positionals.len() < 2:
            return error_message(
                "query: ",
                "expected `symbol NAME`, `references NAME`, `callers NAME`, `callees NAME` or `implementations NAME`",
            )
        let query_ptr = positionals.get(1) else:
            return 1
        query = unsafe: read(query_ptr)
        if positionals.len() > 3:
            return error_message("query: ", "unexpected extra operand")
        if path_opt.is_some() and positionals.len() > 2:
            return error_message("query: ", "pass the path either positionally or with --path")
        if positionals.len() == 3:
            let third_ptr = positionals.get(2) else:
                return 1
            operand = Option[str].some(value = unsafe: read(third_ptr))
    let json_mode = format_text == "json"
    var fail_target_label = project_mod.target_label_for(platform, "")
    defer: fail_target_label.release()
    match project_mod.resolve_target(
        operand, roots.as_span(), platform, platform_explicit, locked, frozen,
    ):
        Result.failure as failure:
            var error = failure.error
            let code = emit_bare_failure(
                QUERY_SCHEMA, json_mode, fail_target_label.as_str(),
                "query/target-error", error.as_str(),
            )
            error.release()
            return code
        Result.success as resolved:
            var target = resolved.value
            defer: target.release()
            return run_query_target(
                subcommand, query, json_mode, select_opt, max_bytes_opt,
                ref_of(target), QUERY_SCHEMA, args,
            )
