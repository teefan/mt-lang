## `mtc refactor` — multi-file semantic refactoring preview/apply
## (`mtc.refactor.v1`).  M5.5 transaction-backed `move` and
## `change-signature` commands.

import std.fmt as fmt
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.inspect.json as inspect_json
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.main.query_cli as query_cli
import mtc.query.facts as facts_mod
import mtc.query.symbols as symbols
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.refactor_move as move_mod
import mtc.query.refactor_signature as signature_mod
import mtc.query.refactor_transaction as transaction
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod

const REFACTOR_DIFF_LIMIT: ptr_uint = 4096


function refactor_argument_error(prefix: str, message: str) -> int:
    main.eprint_line(prefix + message)
    return 1


function refactor_options_key(
    target: ref[project_mod.Target],
    locked: bool,
    frozen: bool,
) -> string.String:
    var key = string.String.create()
    key.append("platform=")
    key.append(target.target_label.as_str())
    key.append(";mode=")
    if frozen:
        key.append("frozen")
    else if locked:
        key.append("locked")
    else:
        key.append("auto")
    key.append(";roots=")
    let package_root = target.package_root.as_str()
    let roots = target.roots_span()
    var index: ptr_uint = 0
    var first_root = true
    while index < roots.len:
        let root = roots[index]
        match path_ops.relative_path(root, package_root):
            Option.some as relative:
                var rel = relative.value
                let inside = (
                    not rel.starts_with("..") and not path_ops.is_absolute(rel.as_str())
                )
                if inside:
                    if not first_root:
                        key.append(",")
                    key.append(rel.as_str())
                    first_root = false
                rel.release()
            Option.none:
                pass
        index += 1
    return key


function is_plan_id_text(text: str) -> bool:
    if text.len != 64:
        return false
    var index: ptr_uint = 0
    while index < text.len:
        let value = text.byte_at(index)
        if not ((value >= 48 and value <= 57) or (value >= 97 and value <= 102)):
            return false
        index += 1
    return true


function print_snapshot_diagnostics(items: vec.Vec[output_mod.Diagnostic]) -> void:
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
            ref_of(output), transaction.REFACTOR_SCHEMA, false, false, snapshot,
        )
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    print_snapshot_diagnostics(diagnostics)
    return 1


function emit_refactor_error_json(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    mode: str,
    operation: str,
    plan_id: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(
            ref_of(output), transaction.REFACTOR_SCHEMA, false, false, snapshot,
        )
        var first = false
        inspect_json.key_string(ref_of(output), ref_of(first), "mode", mode)
        inspect_json.key_string(ref_of(output), ref_of(first), "status", "refused")
        inspect_json.key_string(ref_of(output), ref_of(first), "operation", operation)
        if plan_id.len > 0:
            inspect_json.key_string(ref_of(output), ref_of(first), "plan_id", plan_id)
        else:
            inspect_json.key_null(ref_of(output), ref_of(first), "plan_id")
        var diagnostics = vec.Vec[output_mod.Diagnostic].create()
        defer: output_mod.release_diagnostics(ref_of(diagnostics))
        diagnostics.push(output_mod.create_diagnostic(
            "", 1, 1, 0, "error", code, message,
        ))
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
            transaction.REFACTOR_SCHEMA, query, code, message, candidates,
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


function write_move_files_array(
    output: ref[string.String],
    files: vec.Vec[transaction.RefactorFilePlan],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < files.len():
        let item_ptr = files.get(index) else:
            break
        let file = unsafe: read(item_ptr)
        if index > 0:
            output.push_byte(44)
        output.push_byte(123)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "path", file.path_rel.as_str())
        inspect_json.key_string(ref_of(output), ref_of(first), "old_sha256", file.old_sha256.as_str())
        inspect_json.key_string(ref_of(output), ref_of(first), "new_sha256", file.new_sha256.as_str())
        inspect_json.key_int(ref_of(output), ref_of(first), "edits", int<-file.edits.len())
        inspect_json.key_string(ref_of(output), ref_of(first), "diff", file.diff.as_str())
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function write_validation_fields(
    output: ref[string.String],
    first: ref[bool],
    validation: transaction.RefactorValidation,
) -> void:
    inspect_json.key(ref_of(output), first, "validation")
    output.push_byte(123)
    var inner_first = true
    inspect_json.key_bool(ref_of(output), ref_of(inner_first), "performed", validation.performed)
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "parse",
        if validation.parse_clean: "passed" else: "failed",
    )
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "bindings",
        if validation.bindings_stable: "passed" else: "failed",
    )
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "detail", validation.detail.as_str(),
    )
    output.push_byte(125)


function write_move_target_object(
    output: ref[string.String],
    first: ref[bool],
    plan: ref[move_mod.RefactorMovePlan],
) -> void:
    inspect_json.key(ref_of(output), first, "target")
    output.push_byte(123)
    var inner_first = true
    inspect_json.key_string(ref_of(output), ref_of(inner_first), "name", plan.symbol_name.as_str())
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "qualified_name", plan.old_qualified_name.as_str(),
    )
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "new_qualified_name", plan.new_qualified_name.as_str(),
    )
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "from_module", plan.from_module.as_str(),
    )
    inspect_json.key_string(ref_of(output), ref_of(inner_first), "to_module", plan.to_module.as_str())
    inspect_json.key_string(ref_of(output), ref_of(inner_first), "source_path", plan.source_path.as_str())
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "destination_path", plan.destination_path.as_str(),
    )
    output.push_byte(125)


function render_move_preview_json(
    snapshot: ref[snapshot_mod.Snapshot],
    plan: ref[move_mod.RefactorMovePlan],
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), transaction.REFACTOR_SCHEMA, plan.ok, plan.complete, snapshot,
    )
    var first = false
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "preview")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", plan.status.as_str())
    inspect_json.key_string(ref_of(output), ref_of(first), "operation", "move")
    if plan.plan_id.len() > 0:
        inspect_json.key_string(ref_of(output), ref_of(first), "plan_id", plan.plan_id.as_str())
    else:
        inspect_json.key_null(ref_of(output), ref_of(first), "plan_id")
    write_move_target_object(ref_of(output), ref_of(first), plan)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.append("{\"files_changed\":")
    inspect_json.value_uint(ref_of(output), plan.files.len())
    output.append(",\"references_updated\":")
    inspect_json.value_uint(ref_of(output), plan.references_updated)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "files")
    write_move_files_array(ref_of(output), plan.files)
    output_mod.close_document(ref_of(output), plan.diagnostics)
    return output


function render_move_apply_json(
    snapshot: ref[snapshot_mod.Snapshot],
    plan: ref[move_mod.RefactorMovePlan],
    result: ref[transaction.RefactorApplyResult],
) -> string.String:
    var output = string.String.create()
    var complete = result.ok and plan.complete
    output_mod.begin_document(
        ref_of(output), transaction.REFACTOR_SCHEMA, result.ok, complete, snapshot,
    )
    var first = false
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "apply")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", result.status.as_str())
    inspect_json.key_string(ref_of(output), ref_of(first), "operation", "move")
    inspect_json.key_string(ref_of(output), ref_of(first), "plan_id", result.plan_id.as_str())
    write_move_target_object(ref_of(output), ref_of(first), plan)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.append("{\"files_changed\":")
    inspect_json.value_uint(ref_of(output), plan.files.len())
    output.append(",\"references_updated\":")
    inspect_json.value_uint(ref_of(output), plan.references_updated)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "files")
    write_move_files_array(ref_of(output), plan.files)
    write_validation_fields(ref_of(output), ref_of(first), result.validation)
    output_mod.close_document(ref_of(output), result.diagnostics)
    return output


function print_move_preview_human(plan: ref[move_mod.RefactorMovePlan]) -> void:
    var header = string.String.create()
    defer: header.release()
    header.append("refactor move ")
    header.append(plan.old_qualified_name.as_str())
    header.append(" -> ")
    header.append(plan.new_qualified_name.as_str())
    output_mod.print_text_line(header.as_str())
    if not plan.ok:
        var index: ptr_uint = 0
        while index < plan.diagnostics.len():
            let item = plan.diagnostics.get(index) else:
                break
            main.eprint_line(unsafe: read(item).message.as_str())
            index += 1
        return
    var summary = string.String.create()
    defer: summary.release()
    summary.append("plan: ")
    summary.append(plan.plan_id.as_str())
    summary.append_format(f"  files: #{plan.files.len()}  references: #{plan.references_updated}")
    output_mod.print_text_line(summary.as_str())
    var index: ptr_uint = 0
    while index < plan.files.len():
        let item_ptr = plan.files.get(index) else:
            break
        let file = unsafe: read(item_ptr)
        output_mod.print_text_line(file.diff.as_str())
        index += 1


function print_move_apply_human(
    plan: ref[move_mod.RefactorMovePlan],
    result: ref[transaction.RefactorApplyResult],
) -> void:
    var header = string.String.create()
    defer: header.release()
    header.append("refactor move apply: ")
    header.append(result.status.as_str())
    header.append("  plan ")
    header.append(result.plan_id.as_str())
    output_mod.print_text_line(header.as_str())
    if result.ok:
        var index: ptr_uint = 0
        while index < plan.files.len():
            let item_ptr = plan.files.get(index) else:
                break
            let file = unsafe: read(item_ptr)
            var line = string.String.create()
            defer: line.release()
            line.append("  ")
            line.append(file.path_rel.as_str())
            line.append(" ")
            line.append(file.new_sha256.as_str())
            output_mod.print_text_line(line.as_str())
            index += 1
        return
    var index: ptr_uint = 0
    while index < result.diagnostics.len():
        let item_ptr = result.diagnostics.get(index) else:
            break
        main.eprint_line(unsafe: read(item_ptr).message.as_str())
        index += 1


function run_move_target(
    symbol_query: str,
    destination_module: str,
    json_mode: bool,
    select_opt: Option[ptr_uint],
    apply_opt: Option[str],
    target: ref[project_mod.Target],
    locked: bool,
    frozen: bool,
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
        var facts = facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            facts.release()
            snapshot.release()
            continue
        var resolved = resolve_mod.resolve_symbol(ref_of(facts), symbol_query, select_opt)
        defer: resolved.release()
        match resolved.selected:
            Option.none:
                var message = string.String.create()
                defer: message.release()
                var code = ""
                if resolved.status == "not-found":
                    code = "refactor/target-not-found"
                    message.append("symbol not found: ")
                    message.append(symbol_query)
                else if resolved.status == "invalid-selection":
                    code = "refactor/invalid-selection"
                    message.append("--select is outside the candidate list for ")
                    message.append(symbol_query)
                else:
                    code = "refactor/ambiguous-target"
                    message.append("ambiguous symbol ")
                    message.append(symbol_query)
                    message.append(" (")
                    fmt.append_ptr_uint(ref_of(message), resolved.candidates.len())
                    message.append(" candidates); pass a qualified name or --select INDEX")
                let exit_code = emit_target_failure(
                    json_mode, ref_of(facts), ref_of(snapshot), symbol_query, code,
                    message.as_str(), resolved.candidates, retry_args,
                )
                facts.release()
                snapshot.release()
                return exit_code
            Option.some as selected:
                var options_key = refactor_options_key(ref_of(target), locked, frozen)
                defer: options_key.release()
                let mode_text = if frozen: "frozen" else: (if locked: "locked" else: "auto")
                var plan = move_mod.preview_move(
                    ref_of(snapshot), ref_of(facts), selected.value,
                    destination_module, options_key.as_str(), REFACTOR_DIFF_LIMIT,
                    target.package_root.as_str(), target.platform, mode_text,
                    target.roots_span(),
                )
                defer: plan.release()
                match apply_opt:
                    Option.none:
                        if json_mode:
                            var rendered = render_move_preview_json(ref_of(snapshot), ref_of(plan))
                            defer: rendered.release()
                            output_mod.print_json_line(rendered.as_str())
                        else:
                            print_move_preview_human(ref_of(plan))
                        let ok = plan.ok
                        facts.release()
                        snapshot.release()
                        if ok:
                            return 0
                        return 1
                    Option.some as plan_id:
                        if not is_plan_id_text(plan_id.value):
                            let code = emit_refactor_error_json(
                                json_mode, ref_of(snapshot), "apply", "move", plan_id.value,
                                "refactor/invalid-plan",
                                "plan identifier must be 64 lowercase hexadecimal characters; run preview again",
                            )
                            facts.release()
                            snapshot.release()
                            return code
                        if not plan.ok:
                            if json_mode:
                                var rendered = render_move_preview_json(ref_of(snapshot), ref_of(plan))
                                defer: rendered.release()
                                output_mod.print_json_line(rendered.as_str())
                            else:
                                print_move_preview_human(ref_of(plan))
                            facts.release()
                            snapshot.release()
                            return 1
                        if not plan.plan_id.as_str().equal(plan_id.value):
                            let code = emit_refactor_error_json(
                                json_mode, ref_of(snapshot), "apply", "move", plan_id.value,
                                "refactor/stale-plan",
                                "plan does not match a current compiler-authorized refactor; source, target or options changed - run preview again",
                            )
                            facts.release()
                            snapshot.release()
                            return code
                        var apply_result = transaction.apply_file_plans(
                            plan.files.as_span(), plan_id.value,
                        )
                        defer: apply_result.release()
                        if json_mode:
                            var rendered = render_move_apply_json(
                                ref_of(snapshot), ref_of(plan), ref_of(apply_result),
                            )
                            defer: rendered.release()
                            output_mod.print_json_line(rendered.as_str())
                        else:
                            print_move_apply_human(ref_of(plan), ref_of(apply_result))
                        let ok = apply_result.ok
                        facts.release()
                        snapshot.release()
                        if ok:
                            return 0
                        return 1
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), transaction.REFACTOR_SCHEMA, target.target_label.as_str(),
            "refactor/stale-snapshot", "source files changed while reading the snapshot",
        )
        output_mod.print_json_line(output.as_str())
    else:
        main.eprint_line("error[refactor/stale-snapshot]: source files changed while reading the snapshot")
    return 1


public function refactor_move_command(args: span[str], subcommand_index: ptr_uint) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var format_text = "human"
    var path_opt: Option[str] = Option[str].none
    var apply_opt: Option[str] = Option[str].none
    var destination_opt: Option[str] = Option[str].none
    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var select_opt: Option[ptr_uint] = Option[ptr_uint].none
    var explicit_preview = false
    var index: ptr_uint = 1
    var seen_separator = false
    while index < args.len:
        if index == subcommand_index:
            index += 1
            continue
        let arg = args[index]
        if not seen_separator and (arg == "-I" or arg == "--include-path"):
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return refactor_argument_error("refactor: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return refactor_argument_error("refactor: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--apply":
            if apply_opt.is_some():
                return refactor_argument_error("refactor: ", "--apply cannot be repeated")
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--apply="):
            if apply_opt.is_some():
                return refactor_argument_error("refactor: ", "--apply cannot be repeated")
            let value = arg.slice(8, arg.len - 8)
            if value.len == 0:
                return refactor_argument_error("refactor: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = value)
            index += 1
            continue
        if not seen_separator and (arg == "--to" or arg.starts_with("--to=")):
            if destination_opt.is_some():
                return refactor_argument_error("refactor: ", "--to cannot be repeated")
            if arg == "--to":
                if index + 1 >= args.len:
                    return refactor_argument_error("refactor: ", "--to requires a module name")
                destination_opt = Option[str].some(value = args[index + 1])
                index += 2
            else:
                let value = arg.slice(5, arg.len - 5)
                if value.len == 0:
                    return refactor_argument_error("refactor: ", "--to requires a module name")
                destination_opt = Option[str].some(value = value)
                index += 1
            continue
        if not seen_separator and arg == "--preview":
            explicit_preview = true
            index += 1
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--platform requires a value")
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
                return refactor_argument_error("refactor: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return refactor_argument_error("refactor: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return refactor_argument_error("refactor: ", "--select requires a positive integer")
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
            return refactor_argument_error("refactor: unknown option ", arg)
        positionals.push(arg)
        index += 1
    if positionals.len() < 1:
        return refactor_argument_error("refactor: ", "move requires SYMBOL")
    if positionals.len() > 2:
        return refactor_argument_error("refactor: ", "unexpected extra operand")
    if path_opt.is_some() and positionals.len() > 1:
        return refactor_argument_error("refactor: ", "pass the path either positionally or with --path")
    if explicit_preview and apply_opt.is_some():
        return refactor_argument_error("refactor: ", "--preview and --apply cannot be combined")
    let destination = destination_opt else:
        return refactor_argument_error("refactor: ", "move requires --to MODULE")
    let symbol_ptr = positionals.get(0) else:
        return 1
    let symbol = unsafe: read(symbol_ptr)
    var operand: Option[str] = path_opt
    if positionals.len() == 2:
        let path_ptr = positionals.get(1) else:
            return 1
        operand = Option[str].some(value = unsafe: read(path_ptr))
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
                    ref_of(rendered), transaction.REFACTOR_SCHEMA,
                    fail_target_label.as_str(), "refactor/target-error", error.as_str(),
                )
                output_mod.print_json_line(rendered.as_str())
            else:
                var line = string.String.create()
                defer: line.release()
                line.append("refactor: ")
                line.append(error.as_str())
                main.eprint_line(line.as_str())
            error.release()
            return 1
        Result.success as resolved_target:
            var target = resolved_target.value
            defer: target.release()
            return run_move_target(
                symbol, destination, json_mode, select_opt, apply_opt, ref_of(target),
                locked, frozen, args,
            )


function write_signature_changes_array(
    output: ref[string.String],
    changes: vec.Vec[signature_mod.SignatureChange],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < changes.len():
        let item_ptr = changes.get(index) else:
            break
        let change = unsafe: read(item_ptr)
        if index > 0:
            output.push_byte(44)
        output.push_byte(123)
        var first = true
        inspect_json.key_string(ref_of(output), ref_of(first), "kind", change.kind.as_str())
        inspect_json.key_string(ref_of(output), ref_of(first), "name", change.name.as_str())
        inspect_json.key_string(ref_of(output), ref_of(first), "detail", change.detail.as_str())
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function write_signature_target_object(
    output: ref[string.String],
    first: ref[bool],
    plan: ref[signature_mod.RefactorSignaturePlan],
) -> void:
    inspect_json.key(ref_of(output), first, "target")
    output.push_byte(123)
    var inner_first = true
    inspect_json.key_string(ref_of(output), ref_of(inner_first), "name", plan.symbol_name.as_str())
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "qualified_name", plan.qualified_name.as_str(),
    )
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "module", plan.module_name.as_str(),
    )
    inspect_json.key_string(ref_of(output), ref_of(inner_first), "path", plan.path_rel.as_str())
    inspect_json.key_string(
        ref_of(output), ref_of(inner_first), "signature_before", plan.signature_before.as_str(),
    )
    output.push_byte(125)


function render_signature_preview_json(
    snapshot: ref[snapshot_mod.Snapshot],
    plan: ref[signature_mod.RefactorSignaturePlan],
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(
        ref_of(output), transaction.REFACTOR_SCHEMA, plan.ok, plan.complete, snapshot,
    )
    var first = false
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "preview")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", plan.status.as_str())
    inspect_json.key_string(ref_of(output), ref_of(first), "operation", "change-signature")
    if plan.plan_id.len() > 0:
        inspect_json.key_string(ref_of(output), ref_of(first), "plan_id", plan.plan_id.as_str())
    else:
        inspect_json.key_null(ref_of(output), ref_of(first), "plan_id")
    write_signature_target_object(ref_of(output), ref_of(first), plan)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.append("{\"files_changed\":")
    inspect_json.value_uint(ref_of(output), plan.files.len())
    output.append(",\"call_sites_updated\":")
    inspect_json.value_uint(ref_of(output), plan.call_sites_updated)
    output.append(",\"changes\":")
    inspect_json.value_uint(ref_of(output), plan.changes.len())
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "changes")
    write_signature_changes_array(ref_of(output), plan.changes)
    inspect_json.key(ref_of(output), ref_of(first), "files")
    write_move_files_array(ref_of(output), plan.files)
    output_mod.close_document(ref_of(output), plan.diagnostics)
    return output


function render_signature_apply_json(
    snapshot: ref[snapshot_mod.Snapshot],
    plan: ref[signature_mod.RefactorSignaturePlan],
    result: ref[transaction.RefactorApplyResult],
) -> string.String:
    var output = string.String.create()
    var complete = result.ok and plan.complete
    output_mod.begin_document(
        ref_of(output), transaction.REFACTOR_SCHEMA, result.ok, complete, snapshot,
    )
    var first = false
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", "apply")
    inspect_json.key_string(ref_of(output), ref_of(first), "status", result.status.as_str())
    inspect_json.key_string(ref_of(output), ref_of(first), "operation", "change-signature")
    inspect_json.key_string(ref_of(output), ref_of(first), "plan_id", result.plan_id.as_str())
    write_signature_target_object(ref_of(output), ref_of(first), plan)
    inspect_json.key(ref_of(output), ref_of(first), "summary")
    output.append("{\"files_changed\":")
    inspect_json.value_uint(ref_of(output), plan.files.len())
    output.append(",\"call_sites_updated\":")
    inspect_json.value_uint(ref_of(output), plan.call_sites_updated)
    output.append(",\"changes\":")
    inspect_json.value_uint(ref_of(output), plan.changes.len())
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "changes")
    write_signature_changes_array(ref_of(output), plan.changes)
    inspect_json.key(ref_of(output), ref_of(first), "files")
    write_move_files_array(ref_of(output), plan.files)
    write_validation_fields(ref_of(output), ref_of(first), result.validation)
    output_mod.close_document(ref_of(output), result.diagnostics)
    return output


function print_signature_preview_human(plan: ref[signature_mod.RefactorSignaturePlan]) -> void:
    var header = string.String.create()
    defer: header.release()
    header.append("refactor change-signature ")
    header.append(plan.qualified_name.as_str())
    output_mod.print_text_line(header.as_str())
    if not plan.ok:
        var index: ptr_uint = 0
        while index < plan.diagnostics.len():
            let item = plan.diagnostics.get(index) else:
                break
            main.eprint_line(unsafe: read(item).message.as_str())
            index += 1
        return
    var change_index: ptr_uint = 0
    while change_index < plan.changes.len():
        let item_ptr = plan.changes.get(change_index) else:
            break
        let change = unsafe: read(item_ptr)
        var line = string.String.create()
        defer: line.release()
        line.append("  ")
        line.append(change.kind.as_str())
        line.append(" ")
        line.append(change.name.as_str())
        line.append(": ")
        line.append(change.detail.as_str())
        output_mod.print_text_line(line.as_str())
        change_index += 1
    var summary = string.String.create()
    defer: summary.release()
    summary.append("plan: ")
    summary.append(plan.plan_id.as_str())
    summary.append_format(f"  files: #{plan.files.len()}  call sites: #{plan.call_sites_updated}")
    output_mod.print_text_line(summary.as_str())
    var file_index: ptr_uint = 0
    while file_index < plan.files.len():
        let item_ptr = plan.files.get(file_index) else:
            break
        let file = unsafe: read(item_ptr)
        output_mod.print_text_line(file.diff.as_str())
        file_index += 1


function print_signature_apply_human(
    plan: ref[signature_mod.RefactorSignaturePlan],
    result: ref[transaction.RefactorApplyResult],
) -> void:
    var header = string.String.create()
    defer: header.release()
    header.append("refactor change-signature apply: ")
    header.append(result.status.as_str())
    header.append("  plan ")
    header.append(result.plan_id.as_str())
    output_mod.print_text_line(header.as_str())
    if result.ok:
        var index: ptr_uint = 0
        while index < plan.files.len():
            let item_ptr = plan.files.get(index) else:
                break
            let file = unsafe: read(item_ptr)
            var line = string.String.create()
            defer: line.release()
            line.append("  ")
            line.append(file.path_rel.as_str())
            line.append(" ")
            line.append(file.new_sha256.as_str())
            output_mod.print_text_line(line.as_str())
            index += 1
        return
    var index: ptr_uint = 0
    while index < result.diagnostics.len():
        let item_ptr = result.diagnostics.get(index) else:
            break
        main.eprint_line(unsafe: read(item_ptr).message.as_str())
        index += 1


function run_signature_target(
    symbol_query: str,
    rename_specs: vec.Vec[str],
    add_specs: vec.Vec[str],
    default_specs: vec.Vec[str],
    json_mode: bool,
    select_opt: Option[ptr_uint],
    apply_opt: Option[str],
    target: ref[project_mod.Target],
    locked: bool,
    frozen: bool,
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
        var facts = facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            facts.release()
            snapshot.release()
            continue
        var resolved = resolve_mod.resolve_symbol(ref_of(facts), symbol_query, select_opt)
        defer: resolved.release()
        match resolved.selected:
            Option.none:
                var message = string.String.create()
                defer: message.release()
                var code = ""
                if resolved.status == "not-found":
                    code = "refactor/target-not-found"
                    message.append("symbol not found: ")
                    message.append(symbol_query)
                else if resolved.status == "invalid-selection":
                    code = "refactor/invalid-selection"
                    message.append("--select is outside the candidate list for ")
                    message.append(symbol_query)
                else:
                    code = "refactor/ambiguous-target"
                    message.append("ambiguous symbol ")
                    message.append(symbol_query)
                    message.append(" (")
                    fmt.append_ptr_uint(ref_of(message), resolved.candidates.len())
                    message.append(" candidates); pass a qualified name or --select INDEX")
                if apply_opt.is_some():
                    var code_result = emit_refactor_error_json(
                        json_mode, ref_of(snapshot), "apply", "change-signature",
                        apply_opt.unwrap(), "refactor/stale-plan",
                        "plan does not match a current compiler-authorized refactor; source, target or options changed - run preview again",
                    )
                    facts.release()
                    snapshot.release()
                    return code_result
                let exit_code = emit_target_failure(
                    json_mode, ref_of(facts), ref_of(snapshot), symbol_query, code,
                    message.as_str(), resolved.candidates, retry_args,
                )
                facts.release()
                snapshot.release()
                return exit_code
            Option.some as selected:
                var options_key = refactor_options_key(ref_of(target), locked, frozen)
                defer: options_key.release()
                let mode_text = if frozen: "frozen" else: (if locked: "locked" else: "auto")
                var plan = signature_mod.preview_signature(
                    ref_of(snapshot), ref_of(facts), selected.value,
                    rename_specs.as_span(), add_specs.as_span(), default_specs.as_span(),
                    options_key.as_str(), REFACTOR_DIFF_LIMIT,
                    target.package_root.as_str(), target.platform, mode_text,
                    target.roots_span(),
                )
                defer: plan.release()
                match apply_opt:
                    Option.none:
                        if json_mode:
                            var rendered = render_signature_preview_json(ref_of(snapshot), ref_of(plan))
                            defer: rendered.release()
                            output_mod.print_json_line(rendered.as_str())
                        else:
                            print_signature_preview_human(ref_of(plan))
                        let ok = plan.ok
                        facts.release()
                        snapshot.release()
                        if ok:
                            return 0
                        return 1
                    Option.some as plan_id:
                        if not is_plan_id_text(plan_id.value):
                            let code = emit_refactor_error_json(
                                json_mode, ref_of(snapshot), "apply", "change-signature",
                                plan_id.value, "refactor/invalid-plan",
                                "plan identifier must be 64 lowercase hexadecimal characters; run preview again",
                            )
                            facts.release()
                            snapshot.release()
                            return code
                        if not plan.ok:
                            if json_mode:
                                var rendered = render_signature_preview_json(ref_of(snapshot), ref_of(plan))
                                defer: rendered.release()
                                output_mod.print_json_line(rendered.as_str())
                            else:
                                print_signature_preview_human(ref_of(plan))
                            facts.release()
                            snapshot.release()
                            return 1
                        if not plan.plan_id.as_str().equal(plan_id.value):
                            let code = emit_refactor_error_json(
                                json_mode, ref_of(snapshot), "apply", "change-signature",
                                plan_id.value, "refactor/stale-plan",
                                "plan does not match a current compiler-authorized refactor; source, target or options changed - run preview again",
                            )
                            facts.release()
                            snapshot.release()
                            return code
                        var apply_result = transaction.apply_file_plans(
                            plan.files.as_span(), plan_id.value,
                        )
                        defer: apply_result.release()
                        if json_mode:
                            var rendered = render_signature_apply_json(
                                ref_of(snapshot), ref_of(plan), ref_of(apply_result),
                            )
                            defer: rendered.release()
                            output_mod.print_json_line(rendered.as_str())
                        else:
                            print_signature_apply_human(ref_of(plan), ref_of(apply_result))
                        let ok = apply_result.ok
                        facts.release()
                        snapshot.release()
                        if ok:
                            return 0
                        return 1
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), transaction.REFACTOR_SCHEMA, target.target_label.as_str(),
            "refactor/stale-snapshot", "source files changed while reading the snapshot",
        )
        output_mod.print_json_line(output.as_str())
    else:
        main.eprint_line("error[refactor/stale-snapshot]: source files changed while reading the snapshot")
    return 1


public function refactor_signature_command(args: span[str], subcommand_index: ptr_uint) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var rename_specs = vec.Vec[str].create()
    defer: rename_specs.release()
    var add_specs = vec.Vec[str].create()
    defer: add_specs.release()
    var default_specs = vec.Vec[str].create()
    defer: default_specs.release()
    var format_text = "human"
    var path_opt: Option[str] = Option[str].none
    var apply_opt: Option[str] = Option[str].none
    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var select_opt: Option[ptr_uint] = Option[ptr_uint].none
    var index: ptr_uint = 1
    var seen_separator = false
    while index < args.len:
        if index == subcommand_index:
            index += 1
            continue
        let arg = args[index]
        if not seen_separator and (arg == "-I" or arg == "--include-path"):
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return refactor_argument_error("refactor: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return refactor_argument_error("refactor: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--apply":
            if apply_opt.is_some():
                return refactor_argument_error("refactor: ", "--apply cannot be repeated")
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--apply="):
            if apply_opt.is_some():
                return refactor_argument_error("refactor: ", "--apply cannot be repeated")
            let value = arg.slice(8, arg.len - 8)
            if value.len == 0:
                return refactor_argument_error("refactor: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = value)
            index += 1
            continue
        if not seen_separator and arg == "--rename-param":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--rename-param requires OLD=NEW")
            rename_specs.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--rename-param="):
            let value = arg.slice(15, arg.len - 15)
            if value.len == 0:
                return refactor_argument_error("refactor: ", "--rename-param requires OLD=NEW")
            rename_specs.push(value)
            index += 1
            continue
        if not seen_separator and arg == "--add-param":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--add-param requires NAME: TYPE = DEFAULT")
            add_specs.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--add-param="):
            let value = arg.slice(12, arg.len - 12)
            if value.len == 0:
                return refactor_argument_error("refactor: ", "--add-param requires NAME: TYPE = DEFAULT")
            add_specs.push(value)
            index += 1
            continue
        if not seen_separator and arg == "--set-default":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--set-default requires NAME=EXPR")
            default_specs.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--set-default="):
            let value = arg.slice(14, arg.len - 14)
            if value.len == 0:
                return refactor_argument_error("refactor: ", "--set-default requires NAME=EXPR")
            default_specs.push(value)
            index += 1
            continue
        if not seen_separator and arg == "--preview":
            index += 1
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return refactor_argument_error("refactor: ", "--platform requires a value")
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
                return refactor_argument_error("refactor: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return refactor_argument_error("refactor: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return refactor_argument_error("refactor: ", "--select requires a positive integer")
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
            return refactor_argument_error("refactor: unknown option ", arg)
        positionals.push(arg)
        index += 1
    if positionals.len() < 1:
        return refactor_argument_error("refactor: ", "change-signature requires SYMBOL")
    if positionals.len() > 2:
        return refactor_argument_error("refactor: ", "unexpected extra operand")
    if path_opt.is_some() and positionals.len() > 1:
        return refactor_argument_error("refactor: ", "pass the path either positionally or with --path")
    let symbol_ptr = positionals.get(0) else:
        return 1
    let symbol = unsafe: read(symbol_ptr)
    var operand: Option[str] = path_opt
    if positionals.len() == 2:
        let path_ptr = positionals.get(1) else:
            return 1
        operand = Option[str].some(value = unsafe: read(path_ptr))
    let json_mode = format_text == "json"
    return resolve_and_run_signature(
        symbol, operand, roots, platform, platform_explicit, locked, frozen,
        json_mode, rename_specs, add_specs, default_specs, select_opt,
        apply_opt, args,
    )


function resolve_and_run_signature(
    symbol: str,
    operand: Option[str],
    roots: vec.Vec[str],
    platform: resolver.Platform,
    platform_explicit: bool,
    locked: bool,
    frozen: bool,
    json_mode: bool,
    rename_specs: vec.Vec[str],
    add_specs: vec.Vec[str],
    default_specs: vec.Vec[str],
    select_opt: Option[ptr_uint],
    apply_opt: Option[str],
    args: span[str],
) -> int:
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
                    ref_of(rendered), transaction.REFACTOR_SCHEMA,
                    fail_target_label.as_str(), "refactor/target-error", error.as_str(),
                )
                output_mod.print_json_line(rendered.as_str())
            else:
                var line = string.String.create()
                defer: line.release()
                line.append("refactor: ")
                line.append(error.as_str())
                main.eprint_line(line.as_str())
            error.release()
            return 1
        Result.success as resolved_target:
            var target = resolved_target.value
            defer: target.release()
            return run_signature_target(
                symbol, rename_specs, add_specs, default_specs, json_mode,
                select_opt, apply_opt, ref_of(target), locked, frozen, args,
            )


public function refactor_command(args: span[str]) -> int:
    if args.len < 2:
        return refactor_argument_error(
            "refactor: ", "expected `move SYMBOL --to MODULE` or `change-signature SYMBOL`",
        )
    var subcommand_index: ptr_uint = 0
    var index: ptr_uint = 1
    while index < args.len:
        let token = args[index]
        if token == "move" or token == "change-signature":
            subcommand_index = index
            break
        index += 1
    if subcommand_index == 0:
        return refactor_argument_error("refactor: ", "unknown refactor subcommand")
    let subcommand = args[subcommand_index]
    if subcommand == "move":
        return refactor_move_command(args, subcommand_index)
    if subcommand == "change-signature":
        return refactor_signature_command(args, subcommand_index)
    return refactor_argument_error("refactor: ", "unknown refactor subcommand")
