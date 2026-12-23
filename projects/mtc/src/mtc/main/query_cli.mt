## `mtc query symbol` / `mtc query references` — read-only symbol lookup and
## reference evidence over the shared analysis snapshot.

import std.fmt as fmt
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.loader.path_resolver as resolver
import mtc.main as main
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


function emit_target_failure(
    schema: str,
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    code: str,
    message: str,
    candidates: vec.Vec[ptr_uint],
    facts: ref[symbols.FactSet],
) -> int:
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    diagnostics.push(output_mod.create_diagnostic(
        "", 0, 0, 0, "error", code, message,
    ))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), schema, false, false, snapshot)
        output.push_byte(44)
        var field_first = true
        inspect_json.key_string(ref_of(output), ref_of(field_first), "query", query)
        inspect_json.key(ref_of(output), ref_of(field_first), "candidates")
        output_mod.write_candidates_array(ref_of(output), ref_of(facts), candidates)
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_diagnostic_lines(diagnostics)
    return 1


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
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
) -> int:
    var result = resolve_mod.resolve_symbol(ref_of(facts), query, select)
    defer: result.release()
    if subcommand == "symbol":
        return run_query_symbol(query, json_mode, facts, snapshot, ref_of(result))
    match result.selected:
        Option.some as selected:
            return run_query_references(query, json_mode, facts, snapshot, selected.value)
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
            return emit_target_failure(
                QUERY_SCHEMA, json_mode, snapshot, query, code, message.as_str(),
                result.candidates, facts,
            )


public function run_query_target(
    subcommand: str,
    query: str,
    json_mode: bool,
    select: Option[ptr_uint],
    target: ref[project_mod.Target],
    schema: str,
) -> int:
    var attempt: ptr_uint = 0
    while attempt < 2:
        attempt += 1
        var snapshot = snapshot_mod.open_snapshot(ref_of(target))
        if snapshot.has_errors():
            let code = emit_snapshot_failure(schema, json_mode, ref_of(snapshot))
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
            subcommand, query, json_mode, select, ref_of(facts), ref_of(snapshot),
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

    if positionals.len() < 2:
        return error_message("query: ", "expected `symbol NAME` or `references NAME`")
    let subcommand_ptr = positionals.get(0) else:
        return 1
    let subcommand = unsafe: read(subcommand_ptr)
    let query_ptr = positionals.get(1) else:
        return 1
    let query = unsafe: read(query_ptr)
    if not subcommand.equal("symbol") and not subcommand.equal("references"):
        return error_message("query: ", "unknown subcommand (expected symbol or references)")
    if positionals.len() > 3:
        return error_message("query: ", "unexpected extra operand")
    if path_opt.is_some() and positionals.len() > 2:
        return error_message("query: ", "pass the path either positionally or with --path")
    var operand: Option[str] = path_opt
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
                subcommand, query, json_mode, select_opt, ref_of(target), QUERY_SCHEMA,
            )
