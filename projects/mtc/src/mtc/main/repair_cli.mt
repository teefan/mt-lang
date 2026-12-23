## `mtc repair` — read-only preview and exact-plan apply for one
## compiler-verified `prefer-let` local edit (`mtc.repair.v1`).

import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.repair as repair_mod
import mtc.query.snapshot as snapshot_mod


function repair_argument_error(prefix: str, detail: str) -> int:
    var line = string.String.create()
    defer: line.release()
    line.append(prefix)
    line.append(detail)
    main.eprint_line(line.as_str())
    return 1


function emit_bare_repair_failure(
    json_mode: bool,
    target_label: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), repair_mod.REPAIR_SCHEMA, target_label, code, message,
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


function print_repair_diags(items: vec.Vec[output_mod.Diagnostic]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        let diag = unsafe: read(item)
        var line = string.String.create()
        defer: line.release()
        line.append_format(f"#{diag.severity.as_str()}[#{diag.code.as_str()}]: #{diag.message.as_str()}")
        if diag.path.as_str().len > 0:
            line.append_format(f" -- #{diag.path.as_str()}:#{diag.line}:#{diag.column}")
        main.eprint_line(line.as_str())
        index += 1


function target_file_rel(
    target: ref[project_mod.Target],
    selected_operand: Option[str],
) -> Option[string.String]:
    match selected_operand:
        Option.none:
            if target.entry_rel.as_str().len > 0:
                return Option[string.String].some(
                    value = string.String.from_str(target.entry_rel.as_str()),
                )
            return Option[string.String].none
        Option.some as operand:
            var abs = loader.absolute_path(operand.value)
            defer: abs.release()
            if fs.is_directory(abs.as_str()):
                if target.entry_rel.as_str().len > 0:
                    return Option[string.String].some(
                        value = string.String.from_str(target.entry_rel.as_str()),
                    )
                return Option[string.String].none
            match path_ops.relative_path(abs.as_str(), target.path_root.as_str()):
                Option.some as rel:
                    if (
                        rel.value.as_str().len == 0
                        or rel.value.as_str().equal("..")
                        or rel.value.as_str().starts_with("../")
                    ):
                        rel.value.release()
                        return Option[string.String].none
                    return Option[string.String].some(value = rel.value)
                Option.none:
                    return Option[string.String].none


function write_range_object(output: ref[string.String], plan: repair_mod.RepairPlan) -> void:
    output.append("{\"start_byte\":")
    inspect_json.value_uint(output, plan.start_byte)
    output.append(",\"end_byte\":")
    inspect_json.value_uint(output, plan.end_byte)
    output.push_byte(125)


function write_plan_core_fields(
    output: ref[string.String],
    first: ref[bool],
    plan: repair_mod.RepairPlan,
) -> void:
    inspect_json.key_string(output, first, "rule", plan.rule)
    inspect_json.key_string(output, first, "explanation", plan.explanation.as_str())
    inspect_json.key_string(output, first, "applicability", plan.applicability)
    inspect_json.key(output, first, "target")
    repair_mod.write_plan_target_object(output, plan)
    inspect_json.key_string(output, first, "path", plan.path_rel.as_str())
    inspect_json.key_string(
        output, first, "original_sha256", plan.original_sha256.as_str(),
    )
    inspect_json.key(output, first, "range")
    write_range_object(output, plan)
    inspect_json.key_string(output, first, "expected", plan.expected.as_str())
    inspect_json.key_string(output, first, "replacement", plan.replacement.as_str())
    inspect_json.key_string(output, first, "diff", plan.diff.as_str())
    inspect_json.key_bool(output, first, "diff_truncated", plan.diff_truncated)


function write_plan_fields(
    output: ref[string.String],
    first: ref[bool],
    plan: repair_mod.RepairPlan,
) -> void:
    write_plan_core_fields(output, first, plan)
    inspect_json.key_string(output, first, "plan_id", plan.plan_id.as_str())
    inspect_json.key(output, first, "validation")
    repair_mod.write_validation_object(output, plan.validation)


function write_null_plan_fields(
    output: ref[string.String],
    first: ref[bool],
    explanation: str,
    applicability: str,
    path_rel: str,
    original_sha: str,
) -> void:
    inspect_json.key_string(output, first, "rule", repair_mod.REPAIR_RULE)
    inspect_json.key_string(output, first, "explanation", explanation)
    inspect_json.key_string(output, first, "applicability", applicability)
    inspect_json.key_null(output, first, "target")
    inspect_json.key_string(output, first, "path", path_rel)
    inspect_json.key_string(output, first, "original_sha256", original_sha)
    inspect_json.key_null(output, first, "range")
    inspect_json.key_null(output, first, "expected")
    inspect_json.key_null(output, first, "replacement")
    inspect_json.key_string(output, first, "diff", "")
    inspect_json.key_bool(output, first, "diff_truncated", false)


function append_candidate_object(
    output: ref[string.String],
    plan: repair_mod.RepairPlan,
    index: ptr_uint,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_int(output, ref_of(first), "index", int<-index)
    inspect_json.key_string(output, ref_of(first), "explanation", plan.explanation.as_str())
    inspect_json.key(output, ref_of(first), "target")
    repair_mod.write_plan_target_object(output, plan)
    inspect_json.key_string(output, ref_of(first), "path", plan.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "range")
    write_range_object(output, plan)
    inspect_json.key_string(output, ref_of(first), "expected", plan.expected.as_str())
    inspect_json.key_string(output, ref_of(first), "replacement", plan.replacement.as_str())
    inspect_json.key_string(output, ref_of(first), "diff", plan.diff.as_str())
    inspect_json.key_bool(output, ref_of(first), "diff_truncated", plan.diff_truncated)
    output.push_byte(125)


function render_preview_proposed_json(
    snapshot: ref[snapshot_mod.Snapshot],
    plan: repair_mod.RepairPlan,
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), repair_mod.REPAIR_SCHEMA, true, true, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "preview")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", "change-proposed")
    write_plan_fields(ref_of(output), ref_of(first), plan)
    output_mod.close_document_empty(ref_of(output))
    return output


function render_preview_no_changes_json(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[repair_mod.RepairInspection],
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), repair_mod.REPAIR_SCHEMA, true, true, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "preview")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", "no-changes")
    write_null_plan_fields(
        ref_of(output), ref_of(first),
        "no eligible compiler-authorized prefer-let repair found", "none",
        inspection.path_rel.as_str(), inspection.original_sha256.as_str(),
    )
    inspect_json.key_null(ref_of(output), ref_of(first), "plan_id")
    inspect_json.key_null(ref_of(output), ref_of(first), "validation")
    output_mod.close_document_empty(ref_of(output))
    return output


function render_preview_candidates_json(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[repair_mod.RepairInspection],
    status: str,
    explanation: str,
    applicability: str,
    diagnostics: vec.Vec[output_mod.Diagnostic],
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), repair_mod.REPAIR_SCHEMA, false, false, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "preview")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", status)
    write_null_plan_fields(
        ref_of(output), ref_of(first), explanation, applicability,
        inspection.path_rel.as_str(), inspection.original_sha256.as_str(),
    )
    inspect_json.key_null(ref_of(output), ref_of(first), "plan_id")
    inspect_json.key_null(ref_of(output), ref_of(first), "validation")
    inspect_json.key(ref_of(output), ref_of(first), "candidates")
    output.push_byte(91)
    var i: ptr_uint = 0
    while i < inspection.candidates.len():
        if i > 0:
            output.push_byte(44)
        let item = inspection.candidates.get(i) else:
            break
        append_candidate_object(
            ref_of(output), unsafe: read(item), i + 1,
        )
        i += 1
    output.push_byte(93)
    output_mod.close_document(ref_of(output), diagnostics)
    return output


function render_preview_failure_json(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[repair_mod.RepairInspection],
    diagnostics: vec.Vec[output_mod.Diagnostic],
) -> string.String:
    var explanation = "repair preview failed"
    if diagnostics.len() > 0:
        let first_diag = diagnostics.get(0) else:
            return string.String.create()
        let diag = unsafe: read(first_diag)
        explanation = diag.message.as_str()
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), repair_mod.REPAIR_SCHEMA, false, false, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "preview")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", "error")
    write_null_plan_fields(
        ref_of(output), ref_of(first), explanation, "none",
        inspection.path_rel.as_str(), inspection.original_sha256.as_str(),
    )
    inspect_json.key_null(ref_of(output), ref_of(first), "plan_id")
    inspect_json.key_null(ref_of(output), ref_of(first), "validation")
    output_mod.close_document(ref_of(output), diagnostics)
    return output


function render_apply_json(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[repair_mod.RepairInspection],
    result: ref[repair_mod.RepairApplyResult],
    requested_plan_id: str,
) -> string.String:
    let outcome = read(result)
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), repair_mod.REPAIR_SCHEMA, outcome.ok, outcome.ok, snapshot,
    )
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "apply")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", outcome.status)
    var has_plan = false
    if outcome.has_plan:
        match inspection.candidates.at(outcome.plan_index):
            Option.some as plan_payload:
                has_plan = true
                let plan = plan_payload.value
                write_plan_core_fields(ref_of(output), ref_of(first), plan)
                inspect_json.key_string(
                    ref_of(output), ref_of(first), "plan_id", requested_plan_id,
                )
                inspect_json.key(ref_of(output), ref_of(first), "new_sha256")
                if outcome.ok:
                    inspect_json.value_string(
                        ref_of(output), outcome.new_sha256.as_str(),
                    )
                else:
                    inspect_json.value_null(ref_of(output))
                inspect_json.key_bool(
                    ref_of(output), ref_of(first), "applied", outcome.ok,
                )
                if outcome.validation.performed:
                    inspect_json.key(ref_of(output), ref_of(first), "validation")
                    repair_mod.write_validation_object(output, outcome.validation)
                else:
                    inspect_json.key_null(ref_of(output), ref_of(first), "validation")
            Option.none:
                pass
    if not has_plan:
        var explanation = "repair refused"
        if outcome.diagnostics.len() > 0:
            let diag_ptr = outcome.diagnostics.get(0) else:
                return output
            let diag = unsafe: read(diag_ptr)
            explanation = diag.message.as_str()
        write_null_plan_fields(
            ref_of(output), ref_of(first), explanation, "none",
            inspection.path_rel.as_str(), inspection.original_sha256.as_str(),
        )
        inspect_json.key_string(ref_of(output), ref_of(first), "plan_id", requested_plan_id)
        inspect_json.key_null(ref_of(output), ref_of(first), "new_sha256")
        inspect_json.key_bool(ref_of(output), ref_of(first), "applied", false)
        if outcome.validation.performed:
            inspect_json.key(ref_of(output), ref_of(first), "validation")
            repair_mod.write_validation_object(output, outcome.validation)
        else:
            inspect_json.key_null(ref_of(output), ref_of(first), "validation")
    output_mod.close_document(ref_of(output), outcome.diagnostics)
    return output


function print_preview_human(plan: repair_mod.RepairPlan) -> void:
    var line = string.String.create()
    defer: line.release()
    line.append(plan.rule)
    line.push_byte(32)
    line.append(plan.path_rel.as_str())
    line.push_byte(58)
    fmt.append_ptr_uint(ref_of(line), plan.target_line)
    line.push_byte(58)
    fmt.append_ptr_uint(ref_of(line), plan.target_column)
    line.append(" (")
    line.append(plan.applicability)
    line.append(")")
    output_mod.print_text_line(line.as_str())
    output_mod.print_text_line(plan.explanation.as_str())
    var detail = string.String.create()
    defer: detail.release()
    detail.append("bytes [")
    fmt.append_ptr_uint(ref_of(detail), plan.start_byte)
    detail.push_byte(44)
    fmt.append_ptr_uint(ref_of(detail), plan.end_byte)
    detail.append("): \"")
    detail.append(plan.expected.as_str())
    detail.append("\" -> \"")
    detail.append(plan.replacement.as_str())
    detail.append("\"")
    output_mod.print_text_line(detail.as_str())
    var plan_line = string.String.create()
    defer: plan_line.release()
    plan_line.append("plan: ")
    plan_line.append(plan.plan_id.as_str())
    output_mod.print_text_line(plan_line.as_str())
    output_mod.print_text_line(plan.diff.as_str())
    var hint = string.String.create()
    defer: hint.release()
    hint.append("apply: mtc repair ")
    hint.append(plan.path_rel.as_str())
    hint.append(" --apply ")
    hint.append(plan.plan_id.as_str())
    output_mod.print_text_line(hint.as_str())


function print_apply_human(
    inspection: ref[repair_mod.RepairInspection],
    result: ref[repair_mod.RepairApplyResult],
    requested_plan_id: str,
) -> void:
    let outcome = read(result)
    if not outcome.ok:
        print_repair_diags(outcome.diagnostics)
        return
    var has_plan = false
    var plan = zero[repair_mod.RepairPlan]
    match inspection.candidates.at(outcome.plan_index):
        Option.some as plan_payload:
            plan = plan_payload.value
            has_plan = true
        Option.none:
            pass
    if not has_plan:
        return
    var applied = string.String.create()
    defer: applied.release()
    applied.append("applied ")
    applied.append(plan.rule)
    applied.append(" to ")
    applied.append(plan.path_rel.as_str())
    applied.append(" at bytes [")
    fmt.append_ptr_uint(ref_of(applied), plan.start_byte)
    applied.push_byte(44)
    fmt.append_ptr_uint(ref_of(applied), plan.end_byte)
    applied.append("): \"")
    applied.append(plan.expected.as_str())
    applied.append("\" -> \"")
    applied.append(plan.replacement.as_str())
    applied.append("\"")
    output_mod.print_text_line(applied.as_str())
    var plan_line = string.String.create()
    defer: plan_line.release()
    plan_line.append("plan: ")
    plan_line.append(requested_plan_id)
    output_mod.print_text_line(plan_line.as_str())
    var validation_line = string.String.create()
    defer: validation_line.release()
    validation_line.append("validation: syntax=")
    validation_line.append(if outcome.validation.syntax_ok: "passed" else: "failed")
    validation_line.append(" semantics=")
    if not outcome.validation.semantics_checked:
        validation_line.append("not-run")
    else:
        validation_line.append(if outcome.validation.semantics_ok: "passed" else: "failed")
    validation_line.append(" target-diagnostic=")
    validation_line.append(
        if outcome.validation.target_diagnostic_removed: "removed" else: "present",
    )
    validation_line.append(" tests=not-run")
    output_mod.print_text_line(validation_line.as_str())
    var sha_line = string.String.create()
    defer: sha_line.release()
    sha_line.append("new sha256: ")
    sha_line.append(outcome.new_sha256.as_str())
    output_mod.print_text_line(sha_line.as_str())


function run_repair_preview(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[repair_mod.RepairInspection],
    select_opt: Option[ptr_uint],
    json_mode: bool,
) -> int:
    if not inspection.ok:
        if json_mode:
            var rendered = render_preview_failure_json(
                ref_of(snapshot), ref_of(inspection), inspection.diagnostics,
            )
            defer: rendered.release()
            if rendered.as_str().len == 0:
                return emit_bare_repair_failure(
                    json_mode, snapshot.target_label.as_str(),
                    "repair/target-error", "repair preview failed",
                )
            output_mod.print_json_line(rendered.as_str())
        else:
            print_repair_diags(inspection.diagnostics)
        return 1
    if select_opt.is_some():
        let wanted = select_opt.unwrap()
        if wanted == 0 or wanted > inspection.candidates.len():
            var diags = vec.Vec[output_mod.Diagnostic].create()
            defer: output_mod.release_diagnostics(ref_of(diags))
            var invalid_message = string.String.create()
            defer: invalid_message.release()
            invalid_message.append("--select ")
            fmt.append_ptr_uint(ref_of(invalid_message), wanted)
            invalid_message.append(" is outside the current candidate list (")
            fmt.append_ptr_uint(ref_of(invalid_message), inspection.candidates.len())
            invalid_message.append(" candidate(s)); pass --select INDEX")
            diags.push(output_mod.create_diagnostic(
                inspection.path_rel.as_str(), 1, 1, 0, "error",
                "repair/invalid-selection", invalid_message.as_str(),
            ))
            if json_mode:
                var rendered = render_preview_candidates_json(
                    ref_of(snapshot), ref_of(inspection), "invalid-selection",
                    invalid_message.as_str(), "none", diags,
                )
                defer: rendered.release()
                output_mod.print_json_line(rendered.as_str())
            else:
                print_repair_diags(diags)
            return 1

    if inspection.candidates.len() == 0:
        if json_mode:
            var rendered = render_preview_no_changes_json(
                ref_of(snapshot), ref_of(inspection),
            )
            defer: rendered.release()
            output_mod.print_json_line(rendered.as_str())
        else:
            var line = string.String.create()
            defer: line.release()
            line.append("no eligible prefer-let repair in ")
            line.append(inspection.path_rel.as_str())
            output_mod.print_text_line(line.as_str())
        return 0

    var selected_index: ptr_uint = 0
    var has_selected = false
    var selection_status = ""
    var selection_code = ""
    var selection_applicability = "none"
    var selection_message = string.String.create()
    defer: selection_message.release()
    if select_opt.is_some():
        selected_index = select_opt.unwrap() - 1
        has_selected = true
    else if inspection.candidates.len() == 1:
        selected_index = 0
        has_selected = true
    else:
        selection_status = "ambiguous"
        selection_code = "repair/ambiguous-target"
        selection_applicability = "ambiguous"
        fmt.append_ptr_uint(ref_of(selection_message), inspection.candidates.len())
        selection_message.append(" compiler-authorized prefer-let repairs found; pass --select INDEX to choose one")
    if not has_selected:
        var diags = vec.Vec[output_mod.Diagnostic].create()
        defer: output_mod.release_diagnostics(ref_of(diags))
        diags.push(output_mod.create_diagnostic(
            inspection.path_rel.as_str(), 1, 1, 0, "error",
            selection_code, selection_message.as_str(),
        ))
        if json_mode:
            var rendered = render_preview_candidates_json(
                ref_of(snapshot), ref_of(inspection), selection_status,
                selection_message.as_str(), selection_applicability, diags,
            )
            defer: rendered.release()
            output_mod.print_json_line(rendered.as_str())
        else:
            print_repair_diags(diags)
        return 1
    let selected_ptr = inspection.candidates.get(selected_index) else:
        return 1
    let selected_plan = unsafe: read(selected_ptr)
    if json_mode:
        var rendered = render_preview_proposed_json(
            ref_of(snapshot), selected_plan,
        )
        defer: rendered.release()
        output_mod.print_json_line(rendered.as_str())
    else:
        print_preview_human(selected_plan)
    return 0


public function repair_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var format_text = "human"
    var path_opt: Option[str] = Option[str].none
    var select_opt: Option[ptr_uint] = Option[ptr_uint].none
    var apply_opt: Option[str] = Option[str].none
    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var index: ptr_uint = 1
    var seen_separator = false
    while index < args.len:
        let arg = args[index]
        if not seen_separator and (arg == "-I" or arg == "--include-path"):
            if index + 1 >= args.len:
                return repair_argument_error("repair: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return repair_argument_error("repair: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return repair_argument_error("repair: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return repair_argument_error("repair: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return repair_argument_error("repair: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--select":
            if select_opt.is_some():
                return repair_argument_error("repair: ", "--select cannot be repeated")
            if index + 1 >= args.len:
                return repair_argument_error("repair: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return repair_argument_error("repair: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            if select_opt.is_some():
                return repair_argument_error("repair: ", "--select cannot be repeated")
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return repair_argument_error("repair: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 1
            continue
        if not seen_separator and arg == "--apply":
            if apply_opt.is_some():
                return repair_argument_error("repair: ", "--apply cannot be repeated")
            if index + 1 >= args.len:
                return repair_argument_error("repair: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--apply="):
            if apply_opt.is_some():
                return repair_argument_error("repair: ", "--apply cannot be repeated")
            let value = arg.slice(8, arg.len - 8)
            if value.len == 0:
                return repair_argument_error("repair: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = value)
            index += 1
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return repair_argument_error("repair: ", "--platform requires a value")
            match main.parse_platform_name(args[index + 1]):
                Option.some as parsed:
                    platform = parsed.value
                    platform_explicit = true
                Option.none:
                    return 1
            index += 2
            continue
        if not seen_separator and arg == "--locked":
            locked = true
            index += 1
            continue
        if not seen_separator and arg == "--frozen":
            frozen = true
            index += 1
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
        if not seen_separator and arg.starts_with("-"):
            return repair_argument_error("repair: unknown option ", arg)
        positionals.push(arg)
        index += 1

    if select_opt.is_some() and apply_opt.is_some():
        return repair_argument_error("repair: ", "--select and --apply cannot be combined")
    if positionals.len() > 1:
        return repair_argument_error("repair: ", "expected at most one path or package operand")
    if path_opt.is_some() and positionals.len() > 0:
        return repair_argument_error("repair: ", "pass the path either positionally or with --path")
    var operand: Option[str] = path_opt
    if positionals.len() == 1:
        let first = positionals.get(0) else:
            return 1
        operand = Option[str].some(value = unsafe: read(first))
    let json_mode = format_text == "json"
    var fail_label = project_mod.target_label_for(platform, "")
    defer: fail_label.release()
    var target = project_mod.resolve_target(
        operand, roots.as_span(), platform, platform_explicit, locked, frozen,
    ) else as error:
        defer: error.release()
        return emit_bare_repair_failure(
            json_mode, fail_label.as_str(), "repair/target-error", error.as_str(),
        )
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var target_rel_opt = target_file_rel(ref_of(target), operand)
    if target_rel_opt.is_none():
        return emit_bare_repair_failure(
            json_mode, target.target_label.as_str(), "repair/target-error",
            "cannot determine a single target source file; pass a .mt file path",
        )
    var target_rel = target_rel_opt.unwrap()
    defer: target_rel.release()
    var inspection = repair_mod.inspect_target(
        ref_of(target), ref_of(snapshot), target_rel.as_str(),
    )
    defer: inspection.release()

    if apply_opt.is_some():
        let plan_id = apply_opt.unwrap()
        var result = repair_mod.apply_plan(
            ref_of(snapshot), ref_of(inspection), plan_id,
        )
        defer: result.release()
        if json_mode:
            var rendered = render_apply_json(
                ref_of(snapshot), ref_of(inspection), ref_of(result), plan_id,
            )
            defer: rendered.release()
            output_mod.print_json_line(rendered.as_str())
        else:
            print_apply_human(ref_of(inspection), ref_of(result), plan_id)
        if result.ok:
            return 0
        return 1

    return run_repair_preview(
        ref_of(snapshot), ref_of(inspection), select_opt, json_mode,
    )
