## `mtc impact SYMBOL` and `mtc impact --since REV` CLI adapter.

import std.fmt as fmt
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.context as context_mod
import mtc.query.facts as facts_mod
import mtc.query.impact as impact_mod
import mtc.query.impact_git as impact_git
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols


function impact_error(prefix: str, detail: str) -> int:
    var line = string.String.create()
    defer: line.release()
    line.append(prefix)
    line.append(detail)
    main.eprint_line(line.as_str())
    return 1


function emit_bare_impact_failure(
    json_mode: bool,
    target_label: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), impact_mod.IMPACT_SCHEMA, target_label, code, message,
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


function emit_stale_impact_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_snapshot_failure_document(
            ref_of(output), impact_mod.IMPACT_SCHEMA, snapshot, "impact/stale-snapshot", message,
        )
        output_mod.print_json_line(output.as_str())
        return 1
    main.eprint_line("error[impact/stale-snapshot]: source files changed while reading the analysis snapshot")
    return 1


function print_impact_diags(items: vec.Vec[output_mod.Diagnostic]) -> void:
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


function emit_snapshot_impact_failure(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
) -> int:
    var diagnostics = vec.Vec[output_mod.Diagnostic].create()
    defer: output_mod.release_diagnostics(ref_of(diagnostics))
    output_mod.collect_program_diagnostics(ref_of(snapshot), ref_of(diagnostics))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), impact_mod.IMPACT_SCHEMA, false, false, ref_of(snapshot))
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_impact_diags(diagnostics)
    return 1


function emit_symbol_target_failure(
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
    diagnostics.push(output_mod.create_diagnostic("", 0, 0, 0, "error", code, message))
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), impact_mod.IMPACT_SCHEMA, false, false, ref_of(snapshot))
        output.push_byte(44)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "query", query)
        inspect_json.key(ref_of(output), ref_of(first), "candidates")
        output_mod.write_candidates_array(ref_of(output), ref_of(facts), candidates)
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_impact_diags(diagnostics)
    return 1


function print_report(
    report: ref[impact_mod.ImpactReport],
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
) -> int:
    if not snapshot.is_fresh():
        return emit_stale_impact_failure(
            json_mode, ref_of(snapshot),
            "source files changed while reading the analysis snapshot; rerun the command",
        )
    if json_mode:
        var rendered = impact_mod.render_impact_json(ref_of(report), ref_of(snapshot))
        defer: rendered.release()
        if not snapshot.is_fresh():
            return emit_stale_impact_failure(
                json_mode, ref_of(snapshot),
                "source files changed while rendering the analysis snapshot; rerun the command",
            )
        output_mod.print_json_line(rendered.as_str())
    else:
        var rendered = impact_mod.render_impact_human(ref_of(report))
        defer: rendered.release()
        if not snapshot.is_fresh():
            return emit_stale_impact_failure(
                json_mode, ref_of(snapshot),
                "source files changed while rendering the analysis snapshot; rerun the command",
            )
        output_mod.print_text_line(rendered.as_str())
    return 0


function run_symbol_impact(
    query: str,
    json_mode: bool,
    select: Option[ptr_uint],
    target: ref[project_mod.Target],
) -> int:
    var attempts: ptr_uint = 0
    while attempts < 2:
        attempts += 1
        var snapshot = snapshot_mod.open_snapshot(ref_of(target))
        if snapshot.has_errors():
            let code = emit_snapshot_impact_failure(json_mode, ref_of(snapshot))
            snapshot.release()
            return code
        var facts = facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            facts.release()
            snapshot.release()
            continue
        var resolved = resolve_mod.resolve_symbol(ref_of(facts), query, select)
        defer: resolved.release()
        var code = 0
        match resolved.selected:
            Option.some as selected:
                var report = impact_mod.analyze_symbol_impact(
                    ref_of(snapshot), ref_of(facts), selected.value,
                )
                defer: report.release()
                code = print_report(ref_of(report), json_mode, ref_of(snapshot))
            Option.none:
                var message = string.String.create()
                defer: message.release()
                var diag_code = ""
                if resolved.status == "not-found":
                    diag_code = "query/target-not-found"
                    message.append("symbol not found: ")
                    message.append(query)
                else if resolved.status == "invalid-selection":
                    diag_code = "query/invalid-selection"
                    message.append("--select is outside the candidate list for ")
                    message.append(query)
                else:
                    diag_code = "query/ambiguous-target"
                    message.append("ambiguous symbol ")
                    message.append(query)
                    message.append(" (")
                    fmt.append_ptr_uint(ref_of(message), resolved.candidates.len())
                    message.append(" candidates); pass a qualified name or --select INDEX")
                code = emit_symbol_target_failure(
                    json_mode, ref_of(snapshot), query, diag_code, message.as_str(),
                    resolved.candidates, ref_of(facts),
                )
        facts.release()
        snapshot.release()
        return code
    return emit_bare_impact_failure(
        json_mode, target.target_label.as_str(), "impact/stale-snapshot",
        "source files changed while reading the snapshot",
    )


function run_revision_impact(
    revision: str,
    json_mode: bool,
    include_paths: span[str],
    target: ref[project_mod.Target],
) -> int:
    var current_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: current_snapshot.release()
    if current_snapshot.has_errors():
        return emit_snapshot_impact_failure(json_mode, ref_of(current_snapshot))
    var current_facts = facts_mod.build_facts(ref_of(current_snapshot))
    defer: current_facts.release()
    if not current_snapshot.is_fresh():
        return emit_bare_impact_failure(
            json_mode, target.target_label.as_str(), "impact/stale-snapshot",
            "source files changed while reading the current snapshot",
        )
    var base_checkout = impact_git.prepare_base_checkout(ref_of(target), revision) else as error:
        defer: error.release()
        var error_text = error.as_str()
        var diag_code = "impact/base-error"
        if error_text.contains_substring("invalid base revision"):
            diag_code = "impact/invalid-base"
        else if error_text.contains_substring("not inside a Git repository"):
            diag_code = "impact/not-a-git-repository"
        else if error_text.contains_substring("git is unavailable"):
            diag_code = "impact/tool-unavailable"
        else if error_text.contains_substring("git discovery failed"):
            diag_code = "impact/git-discovery-failed"
        return emit_bare_impact_failure(
            json_mode, target.target_label.as_str(), diag_code, error_text,
        )
    defer: base_checkout.release()
    var base_operand = Option[str].some(value = base_checkout.base_root.as_str())
    var base_target = project_mod.resolve_target(
        base_operand, include_paths, target.platform, true, false, false,
    ) else as error:
        defer: error.release()
        return emit_bare_impact_failure(
            json_mode, target.target_label.as_str(), "impact/base-target-error", error.as_str(),
        )
    defer: base_target.release()
    var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
    defer: base_snapshot.release()
    if not base_snapshot.is_fresh():
        return emit_bare_impact_failure(
            json_mode, target.target_label.as_str(), "impact/stale-snapshot",
            "source files changed while reading the base snapshot",
        )
    if base_snapshot.has_errors():
        var diagnostics = vec.Vec[output_mod.Diagnostic].create()
        defer: output_mod.release_diagnostics(ref_of(diagnostics))
        diagnostics.push(output_mod.create_diagnostic(
            "", 0, 0, 0, "error", "impact/base-error",
            "base revision could not be analyzed by the current compiler; see the base diagnostics below",
        ))
        output_mod.collect_program_diagnostics(ref_of(base_snapshot), ref_of(diagnostics))
        if json_mode:
            var output = string.String.create()
            defer: output.release()
            output_mod.begin_document(ref_of(output), impact_mod.IMPACT_SCHEMA, false, false, ref_of(current_snapshot))
            output_mod.close_document(ref_of(output), diagnostics)
            output_mod.print_json_line(output.as_str())
        else:
            print_impact_diags(diagnostics)
        return 1
    if not current_snapshot.is_fresh():
        return emit_bare_impact_failure(
            json_mode, target.target_label.as_str(), "impact/stale-snapshot",
            "source files changed while preparing the base comparison; rerun the command",
        )
    var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
    defer: base_facts.release()
    var report = impact_mod.analyze_revision_impact(
        ref_of(base_checkout), ref_of(base_snapshot), ref_of(base_facts),
        ref_of(current_snapshot), ref_of(current_facts),
    )
    defer: report.release()
    return print_report(ref_of(report), json_mode, ref_of(current_snapshot))


public function impact_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var format_text = "human"
    var since_opt: Option[str] = Option[str].none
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
                return impact_error("impact: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return impact_error("impact: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return impact_error("impact: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return impact_error("impact: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--since":
            if index + 1 >= args.len:
                return impact_error("impact: ", "--since requires a Git revision")
            since_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--since="):
            since_opt = Option[str].some(value = arg.slice(8, arg.len - 8))
            index += 1
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return impact_error("impact: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return impact_error("impact: ", "--platform requires a value")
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
                return impact_error("impact: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return impact_error("impact: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return impact_error("impact: ", "--select requires a positive integer")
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
            return impact_error("impact: unknown option ", arg)
        positionals.push(arg)
        index += 1

    if since_opt.is_some():
        if positionals.len() > 1:
            return impact_error("impact: ", "--since accepts at most one path operand")
        if path_opt.is_some() and positionals.len() > 0:
            return impact_error("impact: ", "pass the path either positionally or with --path")
        var operand: Option[str] = path_opt
        if positionals.len() == 1:
            let first_ptr = positionals.get(0) else:
                return 1
            operand = Option[str].some(value = unsafe: read(first_ptr))
        var fail_label = project_mod.target_label_for(platform, "")
        defer: fail_label.release()
        var json_mode = format_text == "json"
        var target = project_mod.resolve_target(
            operand, roots.as_span(), platform, platform_explicit, locked, frozen,
        ) else as error:
            defer: error.release()
            return emit_bare_impact_failure(
                json_mode, fail_label.as_str(), "impact/target-error", error.as_str(),
            )
        defer: target.release()
        var revision_text = ""
        match since_opt:
            Option.some as since_value:
                revision_text = since_value.value
            Option.none:
                pass
        return run_revision_impact(
            revision_text, json_mode, roots.as_span(), ref_of(target),
        )

    if positionals.len() < 1:
        return impact_error("impact: ", "expected a symbol name or --since REV")
    if positionals.len() > 2:
        return impact_error("impact: ", "unexpected extra operand")
    if path_opt.is_some() and positionals.len() > 1:
        return impact_error("impact: ", "pass the path either positionally or with --path")
    var query_ptr = positionals.get(0) else:
        return 1
    let query = unsafe: read(query_ptr)
    var operand: Option[str] = path_opt
    if positionals.len() == 2:
        let second_ptr = positionals.get(1) else:
            return 1
        operand = Option[str].some(value = unsafe: read(second_ptr))
    var fail_label = project_mod.target_label_for(platform, "")
    defer: fail_label.release()
    var json_mode = format_text == "json"
    var target = project_mod.resolve_target(
        operand, roots.as_span(), platform, platform_explicit, locked, frozen,
    ) else as error:
        defer: error.release()
        return emit_bare_impact_failure(
            json_mode, fail_label.as_str(), "impact/target-error", error.as_str(),
        )
    defer: target.release()
    return run_symbol_impact(query, json_mode, select_opt, ref_of(target))
