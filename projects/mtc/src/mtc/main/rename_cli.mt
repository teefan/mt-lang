## `mtc rename` - read-only preview and exact-plan apply for the M5.1 local
## semantic rename (`mtc.rename.v1`).  The engine lives in
## `mtc.query.rename`; this module owns argument parsing and deterministic
## human/JSON rendering.

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.inspect.json as inspect_json
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.rename as rename_mod


## Deterministic, relocation-independent fingerprint of the effective
## compiler options a rename plan was previewed under.  Platform and
## resolution mode are normalized labels; include roots are relativized
## against the package root so an identical project at another absolute
## path yields the same key.  Roots outside the package (compiler/stdlib or
## external `-I`) are omitted from the literal key: the modules they resolve
## are already content-bound by the engine's dependency-closure snapshot.
function rename_options_key(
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
    var ri: ptr_uint = 0
    var first_root = true
    while ri < roots.len:
        let root = roots[ri]
        match path_ops.relative_path(root, package_root):
            Option.some as rel_opt:
                let rel = rel_opt.value
                if not rel.starts_with("..") and not path_ops.is_absolute(rel.as_str()):
                    if not first_root:
                        key.append(",")
                    key.append(rel.as_str())
                    first_root = false
            Option.none:
                pass
        ri += 1
    return key


function rename_argument_error(prefix: str, message: str) -> int:
    main.eprint_line(prefix + message)
    return 1


## The file path from the operand, relative to the target's path root, or none
## when it escapes that root (the same boundary repair uses).
function rename_target_rel(target: ref[project_mod.Target], operand: str) -> Option[string.String]:
    var absolute = loader.absolute_path(operand)
    defer: absolute.release()
    if fs.is_directory(absolute.as_str()):
        return Option[string.String].none
    match path_ops.relative_path(absolute.as_str(), target.path_root.as_str()):
        Option.some as relative:
            if (
                relative.value.as_str().len == 0
                or relative.value.as_str().equal("..")
                or relative.value.as_str().starts_with("../")
            ):
                relative.value.release()
                return Option[string.String].none
            return Option[string.String].some(value = relative.value)
        Option.none:
            return Option[string.String].none


function rename_absolute_path(operand: str) -> Option[string.String]:
    var absolute = loader.absolute_path(operand)
    if fs.is_directory(absolute.as_str()):
        absolute.release()
        return Option[string.String].none
    match fs.canonicalize(absolute.as_str()):
        Result.success as canonical:
            absolute.release()
            return Option[string.String].some(value = canonical.value)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].some(value = absolute)


function write_validation_object(output: ref[string.String], validation: rename_mod.RenameValidation) -> void:
    output.append("{\"performed\":")
    inspect_json.value_bool(output, validation.performed)
    output.append(",\"parse\":")
    inspect_json.value_string(output, if validation.parse_clean: "passed" else: "failed")
    output.append(",\"bindings\":")
    inspect_json.value_string(output, if validation.bindings_stable: "passed" else: "failed")
    output.append(",\"types\":")
    inspect_json.value_string(output, if validation.types_stable: "passed" else: "failed")
    output.append(",\"diagnostics\":")
    inspect_json.value_string(output, if validation.diagnostics_stable: "passed" else: "failed")
    output.append(",\"detail\":")
    inspect_json.value_string(output, validation.detail.as_str())
    output.push_byte(125)


function write_evidence_array(output: ref[string.String], evidence: vec.Vec[string.String]) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < evidence.len():
        let item = evidence.get(index) else:
            break
        if index > 0:
            output.push_byte(44)
        inspect_json.value_string(output, unsafe: read(item).as_str())
        index += 1
    output.push_byte(93)


function write_edits_array(output: ref[string.String], edits: vec.Vec[rename_mod.RenameEdit]) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < edits.len():
        let item = edits.get(index) else:
            break
        let edit = unsafe: read(item)
        if index > 0:
            output.push_byte(44)
        output.append("{\"start_byte\":")
        inspect_json.value_uint(output, edit.start_byte)
        output.append(",\"end_byte\":")
        inspect_json.value_uint(output, edit.end_byte)
        output.append(",\"line\":")
        inspect_json.value_uint(output, edit.line)
        output.append(",\"column\":")
        inspect_json.value_uint(output, edit.column)
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function render_preview_json(plan: ref[rename_mod.RenamePlan], target_label: str) -> string.String:
    var output = string.String.create()
    output.append("{\"schema\":")
    inspect_json.value_string(output, rename_mod.RENAME_SCHEMA)
    output.append(",\"ok\":")
    inspect_json.value_bool(output, plan.ok)
    output.append(",\"complete\":")
    inspect_json.value_bool(output, plan.ok)
    output.append(",\"mode\":\"preview\",\"status\":")
    inspect_json.value_string(output, plan.status)
    output.append(",\"compiler\":{\"version\":")
    inspect_json.value_string(output, cli_help.VERSION)
    output.append(",\"target\":")
    inspect_json.value_string(output, target_label)
    output.push_byte(125)
    output.append(",\"target\":{\"kind\":\"local-binding\",\"name\":")
    inspect_json.value_string(output, plan.target_name.as_str())
    output.append(",\"module\":")
    inspect_json.value_string(output, plan.module_name.as_str())
    output.append(",\"path\":")
    inspect_json.value_string(output, plan.path_rel.as_str())
    output.append(",\"line\":")
    inspect_json.value_uint(output, plan.target_line)
    output.append(",\"column\":")
    inspect_json.value_uint(output, plan.target_column)
    output.append(",\"length\":")
    inspect_json.value_uint(output, plan.target_length)
    output.push_byte(125)
    output.append(",\"new_name\":")
    inspect_json.value_string(output, plan.new_name.as_str())
    output.append(",\"original_sha256\":")
    inspect_json.value_string(output, plan.original_sha256.as_str())
    output.append(",\"plan_id\":")
    if plan.plan_id.len() > 0:
        inspect_json.value_string(output, plan.plan_id.as_str())
    else:
        inspect_json.value_null(output)
    output.append(",\"edits\":")
    write_edits_array(ref_of(output), plan.edits)
    output.append(",\"diff\":")
    inspect_json.value_string(output, plan.diff.as_str())
    output.append(",\"evidence\":")
    write_evidence_array(ref_of(output), plan.evidence)
    output.append(",\"validation\":")
    write_validation_object(ref_of(output), plan.validation)
    output.append(",\"diagnostics\":")
    output_mod.write_diagnostics_array(ref_of(output), plan.diagnostics)
    output.push_byte(125)
    return output


function render_apply_json(result: ref[rename_mod.RenameApplyResult], target_label: str) -> string.String:
    var output = string.String.create()
    output.append("{\"schema\":")
    inspect_json.value_string(output, rename_mod.RENAME_SCHEMA)
    output.append(",\"ok\":")
    inspect_json.value_bool(output, result.ok)
    output.append(",\"complete\":")
    inspect_json.value_bool(output, result.ok)
    output.append(",\"mode\":\"apply\",\"status\":")
    inspect_json.value_string(output, result.status)
    output.append(",\"compiler\":{\"version\":")
    inspect_json.value_string(output, cli_help.VERSION)
    output.append(",\"target\":")
    inspect_json.value_string(output, target_label)
    output.push_byte(125)
    output.append(",\"plan_id\":")
    inspect_json.value_string(output, result.plan_id.as_str())
    output.append(",\"new_sha256\":")
    if result.new_sha256.len() > 0:
        inspect_json.value_string(output, result.new_sha256.as_str())
    else:
        inspect_json.value_null(output)
    output.append(",\"validation\":")
    write_validation_object(ref_of(output), result.validation)
    output.append(",\"diagnostics\":")
    output_mod.write_diagnostics_array(ref_of(output), result.diagnostics)
    output.push_byte(125)
    return output


function print_preview_human(plan: ref[rename_mod.RenamePlan]) -> void:
    var line = string.String.create()
    defer: line.release()
    line.append("rename ")
    line.append(plan.target_name.as_str())
    line.append(" -> ")
    line.append(plan.new_name.as_str())
    line.append("  ")
    line.append(plan.path_rel.as_str())
    line.push_byte(58)
    line.append_format(f"#{plan.target_line}:#{plan.target_column}")
    output_mod.print_text_line(line.as_str())
    if not plan.ok:
        var index: ptr_uint = 0
        while index < plan.diagnostics.len():
            let item = plan.diagnostics.get(index) else:
                break
            let diag = unsafe: read(item)
            output_mod.print_text_line(diag.message.as_str())
            index += 1
        return
    var summary = string.String.create()
    defer: summary.release()
    summary.append("plan: ")
    summary.append(plan.plan_id.as_str())
    summary.append_format(f"  edits: #{plan.edits.len()}")
    output_mod.print_text_line(summary.as_str())
    output_mod.print_text_line(plan.diff.as_str())
    var hint = string.String.create()
    defer: hint.release()
    hint.append("apply: mtc rename ")
    hint.append(plan.path_rel.as_str())
    hint.append_format(f" #{plan.target_line} #{plan.target_column} ")
    hint.append(plan.new_name.as_str())
    hint.append(" --apply ")
    hint.append(plan.plan_id.as_str())
    output_mod.print_text_line(hint.as_str())


function print_apply_human(result: ref[rename_mod.RenameApplyResult]) -> void:
    var line = string.String.create()
    defer: line.release()
    line.append("rename apply: ")
    line.append(result.status)
    line.append("  plan ")
    line.append(result.plan_id.as_str())
    output_mod.print_text_line(line.as_str())
    if result.new_sha256.len() > 0:
        var digest = string.String.create()
        defer: digest.release()
        digest.append("new sha256: ")
        digest.append(result.new_sha256.as_str())
        output_mod.print_text_line(digest.as_str())
    var index: ptr_uint = 0
    while index < result.diagnostics.len():
        let item = result.diagnostics.get(index) else:
            break
        let diag = unsafe: read(item)
        output_mod.print_text_line(diag.message.as_str())
        index += 1


public function rename_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var format_text = "human"
    var path_opt: Option[str] = Option[str].none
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
                return rename_argument_error("rename: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return rename_argument_error("rename: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return rename_argument_error("rename: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return rename_argument_error("rename: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return rename_argument_error("rename: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--apply":
            if apply_opt.is_some():
                return rename_argument_error("rename: ", "--apply cannot be repeated")
            if index + 1 >= args.len:
                return rename_argument_error("rename: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg.starts_with("--apply="):
            if apply_opt.is_some():
                return rename_argument_error("rename: ", "--apply cannot be repeated")
            let value = arg.slice(8, arg.len - 8)
            if value.len == 0:
                return rename_argument_error("rename: ", "--apply requires a plan identifier")
            apply_opt = Option[str].some(value = value)
            index += 1
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return rename_argument_error("rename: ", "--platform requires a value")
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
            return rename_argument_error("rename: unknown option ", arg)
        positionals.push(arg)
        index += 1

    let json_mode = format_text == "json"
    var operand: Option[str] = path_opt
    var base: ptr_uint = 0
    if path_opt.is_some():
        if positionals.len() != 3:
            return rename_argument_error("rename: ",
                "expected LINE COLUMN NEW_NAME when --path is given")
    else:
        if positionals.len() != 4:
            return rename_argument_error("rename: ",
                "usage: mtc rename PATH LINE COLUMN NEW_NAME [--apply PLAN_ID]")
        let first = positionals.get(0) else:
            return 1
        operand = Option[str].some(value = unsafe: read(first))
        base = 1
    let line_ptr = positionals.get(base) else:
        return 1
    let line_text = unsafe: read(line_ptr)
    let column_ptr = positionals.get(base + 1) else:
        return 1
    let column_text = unsafe: read(column_ptr)
    let name_ptr = positionals.get(base + 2) else:
        return 1
    let new_name = unsafe: read(name_ptr)
    let line = main.parse_positive_int(line_text) else:
        return rename_argument_error("rename: ", "LINE must be a positive integer")
    let column = main.parse_positive_int(column_text) else:
        return rename_argument_error("rename: ", "COLUMN must be a positive integer")

    var target = project_mod.resolve_target(
        operand, roots.as_span(), platform, platform_explicit, locked, frozen,
    ) else as error:
        defer: error.release()
        if json_mode:
            var label = project_mod.target_label_for(platform, "")
            defer: label.release()
            var rendered = string.String.create()
            defer: rendered.release()
            output_mod.write_bare_failure_document(
                ref_of(rendered), rename_mod.RENAME_SCHEMA, label.as_str(),
                "rename/target-error", error.as_str(),
            )
            output_mod.print_json_line(rendered.as_str())
        else:
            rename_argument_error("rename: ", error.as_str())
        return 1
    defer: target.release()
    var target_rel_opt = rename_target_rel(ref_of(target), operand.unwrap())
    if target_rel_opt.is_none():
        if json_mode:
            var rendered = string.String.create()
            defer: rendered.release()
            output_mod.write_bare_failure_document(
                ref_of(rendered), rename_mod.RENAME_SCHEMA,
                target.target_label.as_str(), "rename/target-error",
                "cannot determine a single target source file; pass a .mt file path",
            )
            output_mod.print_json_line(rendered.as_str())
        else:
            rename_argument_error("rename: ",
                "cannot determine a single target source file; pass a .mt file path")
        return 1
    var target_rel = target_rel_opt.unwrap()
    defer: target_rel.release()
    var absolute = rename_absolute_path(operand.unwrap()) else:
        return rename_argument_error("rename: ", "target is not a file")
    defer: absolute.release()

    var options_key = rename_options_key(ref_of(target), locked, frozen)
    defer: options_key.release()
    var resolution_mode: str = "auto"
    if frozen:
        resolution_mode = "frozen"
    else if locked:
        resolution_mode = "locked"
    let effective_roots = target.roots_span()

    if apply_opt.is_some():
        let plan_id = apply_opt.unwrap()
        var result = rename_mod.apply_plan(
            absolute.as_str(), target_rel.as_str(), target.package_root.as_str(),
            line, column, new_name, plan_id,
            options_key.as_str(), platform, resolution_mode, effective_roots,
        )
        defer: result.release()
        if json_mode:
            var rendered = render_apply_json(ref_of(result), target.target_label.as_str())
            defer: rendered.release()
            output_mod.print_json_line(rendered.as_str())
        else:
            print_apply_human(ref_of(result))
        if result.ok:
            return 0
        return 1

    var plan = rename_mod.inspect_file(
        absolute.as_str(), target_rel.as_str(), target.package_root.as_str(),
        line, column, new_name,
        options_key.as_str(), platform, resolution_mode, effective_roots,
    )
    defer: plan.release()
    if json_mode:
        var rendered = render_preview_json(ref_of(plan), target.target_label.as_str())
        defer: rendered.release()
        output_mod.print_json_line(rendered.as_str())
    else:
        print_preview_human(ref_of(plan))
    if plan.ok:
        return 0
    return 1
