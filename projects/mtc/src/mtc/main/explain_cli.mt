## `mtc explain` — M6 bounded compiler explanations (`mtc.explain.v1`).

import std.fmt as fmt
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.ir as ir
import mtc.loader.path_resolver as resolver
import mtc.lowering.contracts as contracts_mod
import mtc.lowering.driver as driver_mod
import mtc.lowering.lowering as lowering
import mtc.main as main
import mtc.main.query_cli as query_cli
import mtc.query.explain as explain_mod
import mtc.query.explain_types as explain_types
import mtc.query.facts as facts_mod
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols


function explain_argument_error(prefix: str, message: str) -> int:
    main.eprint_line(prefix + message)
    return 1


function print_snapshot_diagnostics(
    items: ref[vec.Vec[output_mod.Diagnostic]],
) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item_ptr = items.get(index) else:
            break
        let item = unsafe: read(item_ptr)
        index += 1
        var line = string.String.create()
        defer: line.release()
        line.append(item.path.as_str())
        line.push_byte(58)
        line.append_format(f"#{item.line}:#{item.column}: ")
        line.append(item.severity.as_str())
        line.push_byte(91)
        line.append(item.code.as_str())
        line.append("]: ")
        line.append(item.message.as_str())
        main.eprint_line(line.as_str())


function emit_snapshot_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
) -> int:
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    output_mod.collect_program_diagnostics(ref_of(snapshot), ref_of(diagnostics))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(
            ref_of(output), explain_types.EXPLAIN_SCHEMA, false, false, snapshot,
        )
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_snapshot_diagnostics(ref_of(diagnostics))
    return 1


function emit_explain_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    topic: str,
    query: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(
            ref_of(output), explain_types.EXPLAIN_SCHEMA, false, false, snapshot,
        )
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "topic", topic)
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        inspect_json.key_bool(ref_of(output), ref_of(first), "resolved", false)
        inspect_json.key(ref_of(output), ref_of(first), "coverage_gaps")
        output.append("[{\"code\":")
        inspect_json.value_string(ref_of(output), code)
        output.append(",\"message\":")
        inspect_json.value_string(ref_of(output), message)
        output.append("}]")
        output_mod.close_document_empty(ref_of(output))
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


function emit_target_failure(
    json_mode: bool,
    facts: ref[symbols.FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    query: str,
    code: str,
    message: str,
    candidates: vec.Vec[ptr_uint],
    retry_args: span[str],
) -> int:
    if json_mode:
        var output = query_cli.render_target_failure(
            explain_types.EXPLAIN_SCHEMA, query, code, message, candidates,
            facts, snapshot, 0, retry_args,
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
    main.eprint_line(line.as_str())
    return 1


public function explain_command(args: span[str]) -> int:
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
                return explain_argument_error("explain: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return explain_argument_error("explain: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return explain_argument_error("explain: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return explain_argument_error("explain: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return explain_argument_error("explain: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return explain_argument_error("explain: ", "--platform requires a value")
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
                return explain_argument_error("explain: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return explain_argument_error("explain: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return explain_argument_error("explain: ", "--select requires a positive integer")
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
            return explain_argument_error("explain: unknown option ", arg)
        positionals.push(arg)
        index += 1

    if positionals.len() < 2:
        return explain_argument_error(
            "explain: ",
            "expected `allocations|ownership|dispatch|lowering|contracts NAME [PATH_OR_PACKAGE]`",
        )
    let topic_ptr = positionals.get(0) else:
        return 1
    let topic = unsafe: read(topic_ptr)
    let query_ptr = positionals.get(1) else:
        return 1
    let query = unsafe: read(query_ptr)
    var operand: Option[str] = path_opt
    if positionals.len() > 3:
        return explain_argument_error("explain: ", "unexpected extra operand")
    if path_opt.is_some() and positionals.len() > 2:
        return explain_argument_error(
            "explain: ", "pass the path either positionally or with --path",
        )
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
            if json_mode:
                var rendered = string.String.create()
                defer: rendered.release()
                output_mod.write_bare_failure_document(
                    ref_of(rendered), explain_types.EXPLAIN_SCHEMA,
                    fail_target_label.as_str(), "explain/target-error", error.as_str(),
                )
                output_mod.print_json_line(rendered.as_str())
            else:
                var line = string.String.create()
                defer: line.release()
                line.append("explain: ")
                line.append(error.as_str())
                main.eprint_line(line.as_str())
            error.release()
            return 1
        Result.success as resolved_target:
            var target = resolved_target.value
            defer: target.release()
            return run_explain_target(
                topic, query, json_mode, select_opt, ref_of(target),
                fail_target_label.as_str(), args,
            )


function run_explain_target(
    topic: str,
    query: str,
    json_mode: bool,
    select_opt: Option[ptr_uint],
    target: ref[project_mod.Target],
    target_label: str,
    retry_args: span[str],
) -> int:
    var attempt: ptr_uint = 0
    while attempt < 2:
        attempt += 1
        var snapshot = snapshot_mod.open_snapshot(ref_of(target))
        if snapshot.has_errors():
            let code = emit_snapshot_failure(json_mode, ref_of(snapshot))
            snapshot.release()
            return code
        var facts = if topic == "allocations":
            facts_mod.build_facts_with_external_sources(ref_of(snapshot))
        else:
            facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            facts.release()
            snapshot.release()
            continue
        var result = resolve_mod.resolve_symbol(ref_of(facts), query, select_opt)
        defer: result.release()
        match result.selected:
            Option.none:
                var message = string.String.create()
                defer: message.release()
                var code = ""
                if result.status == "not-found":
                    code = "explain/target-not-found"
                    message.append("symbol not found: ")
                    message.append(query)
                else if result.status == "invalid-selection":
                    code = "explain/invalid-selection"
                    message.append("--select is outside the candidate list for ")
                    message.append(query)
                else:
                    code = "explain/ambiguous-target"
                    message.append("ambiguous symbol ")
                    message.append(query)
                    message.append(" (")
                    fmt.append_ptr_uint(ref_of(message), result.candidates.len())
                    message.append(" candidates); pass a qualified name or --select INDEX")
                let exit_code = emit_target_failure(
                    json_mode, ref_of(facts), ref_of(snapshot), query, code,
                    message.as_str(), result.candidates, retry_args,
                )
                facts.release()
                snapshot.release()
                return exit_code
            Option.some as selected:
                var ir_program: Option[ir.Program] = Option[ir.Program].none
                var proof_opt: Option[contracts_mod.ProgramProof] = Option[contracts_mod.ProgramProof].none
                if topic == "allocations" or topic == "lowering" or topic == "contracts":
                    let outcome = driver_mod.lower_checked_for_platform(
                        snapshot.program, snapshot.platform,
                    )
                    let diag_count = lowering.outcome_diagnostic_count(outcome)
                    proof_opt = lowering.outcome_contract_proof(outcome)
                    if outcome.failed:
                        var blocking_failure = true
                        if topic == "contracts" and proof_opt.is_some():
                            blocking_failure = false
                        if (
                            (topic == "allocations" or topic == "lowering")
                            and diag_count > 0 and proof_opt.is_some()
                        ):
                            blocking_failure = false
                        if blocking_failure:
                            let exit_code = emit_explain_failure(
                                json_mode, ref_of(snapshot), topic, query,
                                "explain/lowering-failed", outcome.error.message,
                            )
                            facts.release()
                            snapshot.release()
                            return exit_code
                    ir_program = Option[ir.Program].some(value = outcome.program)
                    if not snapshot.is_fresh():
                        facts.release()
                        snapshot.release()
                        continue
                var rendered = explain_mod.render_explain_with_proof(
                    topic, query, selected.value, ref_of(facts), ref_of(snapshot),
                    ir_program, proof_opt, json_mode,
                )
                let ok = rendered.ok
                if json_mode:
                    output_mod.print_json_line(rendered.text.as_str())
                else if ok:
                    let text = rendered.text.as_str()
                    var printable = text
                    if text.len > 0 and text.byte_at(text.len - 1) == 10:
                        printable = text.slice(0, text.len - 1)
                    output_mod.print_text_line(printable)
                else:
                    main.eprint_line(rendered.text.as_str())
                rendered.release()
                facts.release()
                snapshot.release()
                if ok:
                    return 0
                return 1
    var label = target_label
    return emit_explain_bare_failure(
        json_mode, label, topic, query, "explain/stale-snapshot",
        "source files changed while reading the snapshot",
    )


function emit_explain_bare_failure(
    json_mode: bool,
    target_label: str,
    topic: str,
    query: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), explain_types.EXPLAIN_SCHEMA, target_label, code, message,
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
