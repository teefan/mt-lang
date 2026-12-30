## Compiler-verified single-edit repair workflow (`mtc repair`, `mtc.repair.v1`).
##
## One file and one proven local `prefer-let` edit: discovery reuses the
## linter's prefer-let diagnostic, the fix engine's precise token edit and the
## snapshot compiler facts; preview is read-only, and apply rediscovers the
## exact plan, revalidates bytes/diagnostics/preconditions, then replaces the
## file through a sibling temporary file and rename.

import std.crypto as crypto
import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.inspect.json as inspect_json
import mtc.lexer.token as token_mod
import mtc.linter.config as lint_config
import mtc.linter.fix_engine as fix_engine
import mtc.linter.linter as linter_mod
import mtc.linter.scope_tracking as scope_tracking
import mtc.parser.ast as ast
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.repair_diff as repair_diff_mod
import mtc.query.repair_evidence as repair_evidence_mod
import mtc.query.snapshot as snapshot_mod
import mtc.safe_write as safe_write_mod
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types

public const REPAIR_SCHEMA: str = "mtc.repair.v1"
public const REPAIR_RULE: str = "prefer-let"
public const REPAIR_DIFF_LIMIT: ptr_uint = 4096

public struct RepairValidation:
    performed: bool
    syntax_ok: bool
    semantics_checked: bool
    semantics_ok: bool
    target_diagnostic_removed: bool
    errors_before: ptr_uint
    errors_after: ptr_uint
    detail: string.String


extending RepairValidation:
    public editable function release() -> void:
        this.detail.release()

    public function all_ok() -> bool:
        return (
            this.performed
            and this.syntax_ok
            and this.semantics_checked
            and this.semantics_ok
            and this.target_diagnostic_removed
        )

public struct RepairPlan:
    rule: str
    explanation: string.String
    applicability: str
    path_rel: string.String
    module_name: string.String
    target_kind: str
    target_name: string.String
    target_line: ptr_uint
    target_column: ptr_uint
    target_length: ptr_uint
    original_sha256: string.String
    start_byte: ptr_uint
    end_byte: ptr_uint
    expected: string.String
    replacement: string.String
    diff: string.String
    diff_truncated: bool
    plan_id: string.String
    scope_key: string.String
    semantic_key: string.String
    ignore_key: string.String
    validation: RepairValidation


extending RepairPlan:
    public editable function release() -> void:
        this.explanation.release()
        this.path_rel.release()
        this.module_name.release()
        this.target_name.release()
        this.original_sha256.release()
        this.expected.release()
        this.replacement.release()
        this.diff.release()
        this.plan_id.release()
        this.scope_key.release()
        this.semantic_key.release()
        this.ignore_key.release()
        this.validation.release()

public struct RepairInspection:
    ok: bool
    path_rel: string.String
    path_abs: string.String
    source: string.String
    original_sha256: string.String
    scope_key: string.String
    ignore_key: string.String
    module_name: string.String
    candidates: vec.Vec[RepairPlan]
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending RepairInspection:
    public editable function release() -> void:
        var i: ptr_uint = 0
        while i < this.candidates.len():
            let item = this.candidates.get(i) else:
                break
            unsafe:
                read(item).release()
            i += 1
        this.candidates.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))
        this.path_rel.release()
        this.path_abs.release()
        this.source.release()
        this.original_sha256.release()
        this.scope_key.release()
        this.ignore_key.release()
        this.module_name.release()

public struct RepairApplyResult:
    ok: bool
    status: str
    has_plan: bool
    plan_index: ptr_uint
    new_sha256: string.String
    validation: RepairValidation
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending RepairApplyResult:
    public editable function release() -> void:
        this.new_sha256.release()
        this.validation.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))


function default_validation() -> RepairValidation:
    return RepairValidation(
        performed = false,
        syntax_ok = false,
        semantics_checked = false,
        semantics_ok = false,
        target_diagnostic_removed = false,
        errors_before = 0,
        errors_after = 0,
        detail = string.String.create(),
    )


function empty_inspection(path_rel: str) -> RepairInspection:
    return RepairInspection(
        ok = false,
        path_rel = string.String.from_str(path_rel),
        path_abs = string.String.create(),
        source = string.String.create(),
        original_sha256 = string.String.create(),
        scope_key = string.String.create(),
        ignore_key = string.String.create(),
        module_name = string.String.create(),
        candidates = vec.Vec[RepairPlan].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function push_diag(
    diagnostics: ref[vec.Vec[output_mod.Diagnostic]],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    code: str,
    message: str,
) -> void:
    diagnostics.push(output_mod.create_diagnostic(
        path, line, column, 0, "error", code, message,
    ))


function append_plan_field(buf: ref[string.String], field_name: str, value: str) -> void:
    buf.append(field_name)
    buf.push_byte(58)
    fmt.append_ptr_uint(buf, value.len)
    buf.push_byte(58)
    buf.append(value)
    buf.push_byte(10)


function append_plan_uint(buf: ref[string.String], field_name: str, value: ptr_uint) -> void:
    buf.append(field_name)
    buf.push_byte(58)
    var digits = string.String.create()
    defer: digits.release()
    fmt.append_ptr_uint(ref_of(digits), value)
    buf.append(digits.as_str())
    buf.push_byte(10)


function snapshot_scope_key(snapshot: ref[snapshot_mod.Snapshot]) -> string.String:
    var buf = string.String.create()
    append_plan_field(ref_of(buf), "schema", REPAIR_SCHEMA)
    append_plan_field(ref_of(buf), "compiler_version", cli_help.VERSION)
    append_plan_field(ref_of(buf), "target", snapshot.target_label.as_str())
    append_plan_field(ref_of(buf), "package_kind", snapshot.package_kind)
    append_plan_field(ref_of(buf), "entry", snapshot.entry_rel.as_str())
    append_plan_field(ref_of(buf), "root_module", snapshot.root_module.as_str())
    match snapshot.package_name:
        Option.some as package_name:
            append_plan_field(ref_of(buf), "package", package_name.value.as_str())
        Option.none:
            append_plan_field(ref_of(buf), "package", "")
    match snapshot.source_root_rel:
        Option.some as source_root:
            append_plan_field(ref_of(buf), "source_root", source_root.value.as_str())
        Option.none:
            append_plan_field(ref_of(buf), "source_root", "")
    return buf


function config_ignore_key(config: ref[lint_config.LintConfig]) -> string.String:
    var buf = string.String.create()
    append_plan_field(ref_of(buf), "has_ignore", if config.has_ignore: "true" else: "false")
    append_plan_uint(ref_of(buf), "ignore_count", config.ignore.len())
    var i: ptr_uint = 0
    while i < config.ignore.len():
        let item = config.ignore.get(i) else:
            break
        append_plan_field(ref_of(buf), "ignore", unsafe: read(item).as_str())
        i += 1
    return buf


function compute_plan_id(plan: ref[RepairPlan]) -> string.String:
    var buf = string.String.create()
    defer: buf.release()
    append_plan_field(ref_of(buf), "schema", REPAIR_SCHEMA)
    append_plan_field(ref_of(buf), "rule", plan.rule)
    append_plan_field(ref_of(buf), "explanation", plan.explanation.as_str())
    append_plan_field(ref_of(buf), "applicability", plan.applicability)
    append_plan_field(ref_of(buf), "path", plan.path_rel.as_str())
    append_plan_field(ref_of(buf), "module", plan.module_name.as_str())
    append_plan_field(ref_of(buf), "target_kind", plan.target_kind)
    append_plan_field(ref_of(buf), "target_name", plan.target_name.as_str())
    append_plan_uint(ref_of(buf), "target_line", plan.target_line)
    append_plan_uint(ref_of(buf), "target_column", plan.target_column)
    append_plan_uint(ref_of(buf), "target_length", plan.target_length)
    append_plan_field(ref_of(buf), "original_sha256", plan.original_sha256.as_str())
    append_plan_uint(ref_of(buf), "start_byte", plan.start_byte)
    append_plan_uint(ref_of(buf), "end_byte", plan.end_byte)
    append_plan_field(ref_of(buf), "expected", plan.expected.as_str())
    append_plan_field(ref_of(buf), "replacement", plan.replacement.as_str())
    append_plan_field(ref_of(buf), "scope_key", plan.scope_key.as_str())
    append_plan_field(ref_of(buf), "semantic_key", plan.semantic_key.as_str())
    append_plan_field(ref_of(buf), "ignore_key", plan.ignore_key.as_str())
    return crypto.sha256_to_str(text_ops.as_byte_span(buf.as_str()))


function sha256_source(text: str) -> string.String:
    return crypto.sha256_to_str(text_ops.as_byte_span(text))


function is_plan_id_text(text: str) -> bool:
    if text.len != 64:
        return false
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if not ((b >= 48 and b <= 57) or (b >= 97 and b <= 102)):
            return false
        i += 1
    return true


function find_project_file(
    snapshot: ref[snapshot_mod.Snapshot],
    path_rel: str,
) -> Option[ptr[snapshot_mod.ProjectFile]]:
    var i: ptr_uint = 0
    while i < snapshot.project_files.len():
        let item = snapshot.project_files.get(i) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return Option[ptr[snapshot_mod.ProjectFile]].some(value = item)
        i += 1
    return Option[ptr[snapshot_mod.ProjectFile]].none


function find_module(
    snapshot: ref[snapshot_mod.Snapshot],
    path_rel: str,
) -> Option[ptr[snapshot_mod.ModuleInfo]]:
    var i: ptr_uint = 0
    while i < snapshot.modules.len():
        let item = snapshot.modules.get(i) else:
            break
        let info = unsafe: read(item)
        if not info.is_external and info.path_rel.as_str().equal(path_rel):
            return Option[ptr[snapshot_mod.ModuleInfo]].some(value = item)
        i += 1
    return Option[ptr[snapshot_mod.ModuleInfo]].none


function collect_unresolved(
    snapshot: ref[snapshot_mod.Snapshot],
    collected: ref[vec.Vec[str]],
) -> void:
    var i: ptr_uint = 0
    while i < snapshot.program.unresolved_import_paths.len():
        let item = snapshot.program.unresolved_import_paths.get(i) else:
            break
        collected.push(unsafe: read(item).as_str())
        i += 1


function make_lint_options(
    snapshot: ref[snapshot_mod.Snapshot],
    analysis: ptr[analyzer.Analysis],
    unresolved: span[str],
    providers: span[scope_tracking.ImportMethodProvider],
    ignore_codes: span[str],
    select_codes: span[str],
) -> linter_mod.LintOptions:
    var options = linter_mod.default_lint_options()
    options.owning_type_names = snapshot.program.owning_type_span()
    options.unresolved_import_paths = unresolved
    unsafe:
        options.editable_sites = read(analysis).editable_receiver_sites.as_span()
        options.mutating_sites = read(analysis).mutating_argument_sites.as_span()
        options.mutable_lvalue_sites = read(analysis).mutable_lvalue_sites.as_span()
        options.directional_ffi_sites = read(analysis).directional_ffi_sites.as_span()
    options.analysis = analysis
    options.method_providers = providers
    options.select = select_codes
    options.ignore = ignore_codes
    options.respect_config = false
    return options


function line_start_offset(source: str, line: ptr_uint) -> Option[ptr_uint]:
    if line == 0:
        return Option[ptr_uint].none
    var current_line: ptr_uint = 1
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i <= source.len:
        if current_line == line:
            return Option[ptr_uint].some(value = start)
        if i == source.len:
            break
        if source.byte_at(i) == 10:
            current_line += 1
            start = i + 1
        i += 1
    return Option[ptr_uint].none


function line_slice_at(source: str, line: ptr_uint) -> Option[str]:
    if line == 0:
        return Option[str].none
    var current_line: ptr_uint = 1
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i <= source.len:
        if i == source.len or source.byte_at(i) == 10:
            if current_line == line:
                var stop = i
                if stop > start and source.byte_at(stop - 1) == 13:
                    stop -= 1
                return Option[str].some(value = source.slice(start, stop - start))
            current_line += 1
            start = i + 1
        i += 1
    return Option[str].none


function compare_warnings(left: ptr[linter_mod.Warning], right: ptr[linter_mod.Warning]) -> int:
    let a = unsafe: read(left)
    let b = unsafe: read(right)
    if a.line != b.line:
        return if a.line < b.line: -1 else: 1
    if a.column != b.column:
        return if a.column < b.column: -1 else: 1
    let by_code = a.code.compare(b.code)
    if by_code != 0:
        return by_code
    return a.message.compare(b.message)


function count_error_diagnostics(analysis: ref[analyzer.Analysis]) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < read(analysis).diagnostics.len():
        let item = read(analysis).diagnostics.get(i) else:
            break
        let d = unsafe: read(item)
        if d.severity.equal("error"):
            count += 1
        i += 1
    return count


function count_diag_signature(
    analysis: ref[analyzer.Analysis],
    line: ptr_uint,
    column: ptr_uint,
    message: str,
) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < read(analysis).diagnostics.len():
        let item = read(analysis).diagnostics.get(i) else:
            break
        let d = unsafe: read(item)
        if d.line == line and d.column == column and d.message.equal(message):
            count += 1
        i += 1
    return count


function program_sema_error_count(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < read(snapshot).program.diagnostics.len():
        let dp = read(snapshot).program.diagnostics.get(i) else:
            break
        let d = unsafe: read(dp)
        if (
            d.severity.equal("error")
            and d.code.equal("sema/error")
            and d.path.as_str().equal(path_abs)
        ):
            count += 1
        i += 1
    return count


function program_sema_error_signature_count(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
    line: ptr_uint,
    column: ptr_uint,
    message: str,
) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < read(snapshot).program.diagnostics.len():
        let dp = read(snapshot).program.diagnostics.get(i) else:
            break
        let d = unsafe: read(dp)
        if (
            d.severity.equal("error")
            and d.code.equal("sema/error")
            and d.path.as_str().equal(path_abs)
            and d.line == line
            and d.column == column
            and d.message.as_str().equal(message)
        ):
            count += 1
        i += 1
    return count


function original_error_count(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
    analysis: ref[analyzer.Analysis],
) -> ptr_uint:
    let direct = count_error_diagnostics(analysis)
    if direct > 0:
        return direct
    return program_sema_error_count(snapshot, path_abs)


function original_error_signature_count(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
    analysis: ref[analyzer.Analysis],
    line: ptr_uint,
    column: ptr_uint,
    message: str,
) -> ptr_uint:
    if count_error_diagnostics(analysis) > 0:
        return count_diag_signature(analysis, line, column, message)
    return program_sema_error_signature_count(
        snapshot, path_abs, line, column, message,
    )


function introduces_new_error(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
    original: ref[analyzer.Analysis],
    candidate: ref[analyzer.Analysis],
) -> bool:
    var i: ptr_uint = 0
    while i < read(candidate).diagnostics.len():
        let item = read(candidate).diagnostics.get(i) else:
            break
        let d = unsafe: read(item)
        if d.severity.equal("error"):
            let before = original_error_signature_count(
                snapshot, path_abs, original, d.line, d.column, d.message,
            )
            let after = count_diag_signature(candidate, d.line, d.column, d.message)
            if after > before:
                return true
        i += 1
    return false


function first_new_error_message(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
    original: ref[analyzer.Analysis],
    candidate: ref[analyzer.Analysis],
) -> string.String:
    var i: ptr_uint = 0
    while i < read(candidate).diagnostics.len():
        let item = read(candidate).diagnostics.get(i) else:
            break
        let d = unsafe: read(item)
        if d.severity.equal("error"):
            let before = original_error_signature_count(
                snapshot, path_abs, original, d.line, d.column, d.message,
            )
            let after = count_diag_signature(candidate, d.line, d.column, d.message)
            if after > before:
                return string.String.from_str(d.message)
        i += 1
    return string.String.create()


function lint_with_snapshot(
    snapshot: ref[snapshot_mod.Snapshot],
    source_file: ast.SourceFile,
    analysis: ptr[analyzer.Analysis],
    path_abs: str,
    source_text: str,
) -> vec.Vec[linter_mod.Warning]:
    var config = lint_config.load_for_path(path_abs)
    defer: config.release()
    var unresolved = vec.Vec[str].create()
    defer: unresolved.release()
    collect_unresolved(snapshot, ref_of(unresolved))
    var providers = scope_tracking.build_import_method_providers(
        source_file, snapshot.program.analyses.as_span(),
    )
    defer: providers.release()
    let select_codes = array[str, 1](REPAIR_RULE)
    var ignore_codes = vec.Vec[str].create()
    defer: ignore_codes.release()
    if config.has_ignore:
        var ci: ptr_uint = 0
        while ci < config.ignore.len():
            let item = config.ignore.get(ci) else:
                break
            ignore_codes.push(unsafe: read(item).as_str())
            ci += 1
    var options = make_lint_options(
        snapshot, analysis, unresolved.as_span(), providers.as_span(),
        ignore_codes.as_span(), select_codes.as_span(),
    )
    return linter_mod.lint_source_with(
        source_file, source_text, path_abs, options,
    )


## Parse, semantically re-analyze with the original import facts, and lint a
## candidate text; validate that syntax is clean, no new semantic errors exist,
## and the target prefer-let diagnostic is gone.  Never writes files.
public function validate_candidate_text(
    snapshot: ref[snapshot_mod.Snapshot],
    path_abs: str,
    original_analysis: ptr[analyzer.Analysis],
    target_line: ptr_uint,
    target_column: ptr_uint,
    candidate_text: str,
) -> RepairValidation:
    var result = default_validation()
    result.performed = true
    result.errors_before = original_error_count(
        snapshot, path_abs, unsafe: ref_of(read(original_analysis)),
    )

    var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
    defer: parse_diags.release()
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    let candidate_file = parser.parse_source_reporting(
        candidate_text, ref_of(parse_diags), ref_of(lex_diags),
    )
    if parse_diags.len() > 0 or lex_diags.len() > 0:
        result.detail.release()
        if lex_diags.len() > 0:
            let first = lex_diags.get(0) else:
                result.detail = string.String.create()
                return result
            result.detail = string.String.from_str(
                text_ops.cstr_as_str(unsafe: read(first).message),
            )
        else:
            let first = parse_diags.get(0) else:
                result.detail = string.String.create()
                return result
            result.detail = string.String.from_str(
                text_ops.cstr_as_str(unsafe: read(first).message),
            )
        return result
    result.syntax_ok = true

    var candidate_analysis = analyzer.check_module(
        candidate_file,
        unsafe: read(original_analysis).imported_modules,
        unsafe: read(original_analysis).module_name,
        path_abs,
    )
    result.semantics_checked = true
    result.errors_after = count_error_diagnostics(ref_of(candidate_analysis))
    if introduces_new_error(
        snapshot, path_abs,
        unsafe: ref_of(read(original_analysis)), ref_of(candidate_analysis),
    ):
        result.semantics_ok = false
        result.detail.release()
        result.detail = first_new_error_message(
            snapshot, path_abs,
            unsafe: ref_of(read(original_analysis)), ref_of(candidate_analysis),
        )
        return result
    result.semantics_ok = true

    var warnings = lint_with_snapshot(
        snapshot, candidate_file, ptr_of(candidate_analysis), path_abs, candidate_text,
    )
    defer: warnings.release()
    var target_remains = false
    var i: ptr_uint = 0
    while i < warnings.len():
        let item = warnings.get(i) else:
            break
        let w = unsafe: read(item)
        if (
            w.code.equal(REPAIR_RULE)
            and w.line == target_line
            and w.column == target_column
        ):
            target_remains = true
            break
        i += 1
    result.target_diagnostic_removed = not target_remains
    if target_remains:
        result.detail.release()
        result.detail = string.String.from_str(
            "candidate still reports prefer-let at the selected target",
        )
    else:
        result.detail.release()
        result.detail = string.String.from_str(
            "syntax clean; no new semantic errors; selected prefer-let diagnostic removed",
        )
    return result


function config_for_ignore_key(path_abs: str) -> string.String:
    var config = lint_config.load_for_path(path_abs)
    defer: config.release()
    return config_ignore_key(ref_of(config))


function binding_semantic_key(
    analysis: ref[analyzer.Analysis],
    line: ptr_uint,
    column: ptr_uint,
    evidence: repair_evidence_mod.BindingEvidence,
) -> string.String:
    let id = repair_evidence_mod.declaration_binding_id(analysis, line, column)
    var type_text = "<unknown>"
    var info = unsafe: read(analysis)
    var i: ptr_uint = 0
    while i < info.binding_types.len():
        let bp = info.binding_types.get(i) else:
            break
        let entry = unsafe: read(bp)
        if entry.id == id:
            type_text = types.type_to_string(entry.ty)
            break
        i += 1
    var key = string.String.create()
    append_plan_field(ref_of(key), "binding_type", type_text)
    append_plan_field(ref_of(key), "has_span_view", if evidence.has_span_view: "true" else: "false")
    append_plan_field(ref_of(key), "has_borrow_argument", if evidence.has_borrow_argument: "true" else: "false")
    return key


function make_plan_candidate(
    snapshot: ref[snapshot_mod.Snapshot],
    module_info: ptr[snapshot_mod.ModuleInfo],
    path_rel: str,
    path_abs: str,
    source: str,
    original_sha: str,
    scope_key: str,
    ignore_key: str,
    warning: linter_mod.Warning,
) -> Option[RepairPlan]:
    if not warning.code.equal(REPAIR_RULE) or warning.line == 0:
        return Option[RepairPlan].none
    var name = ""
    match line_slice_at(source, warning.line):
        Option.some as line_text_opt:
            let line_text = line_text_opt.value
            if warning.column == 0:
                return Option[RepairPlan].none
            let start_in_line = warning.column - 1
            if start_in_line + warning.length > line_text.len:
                return Option[RepairPlan].none
            name = line_text.slice(start_in_line, warning.length)
            if name.len == 0:
                return Option[RepairPlan].none
        Option.none:
            return Option[RepairPlan].none
    let analysis_ptr = unsafe: read(module_info).analysis
    let evidence = repair_evidence_mod.binding_evidence(
        unsafe: ref_of(read(analysis_ptr)), warning.line, warning.column,
    )
    if not evidence.found or evidence.has_span_view or evidence.has_borrow_argument:
        return Option[RepairPlan].none

    let token_edit_opt = fix_engine.prefer_let_token_edit(
        source, warning.line, warning.column, name,
    )
    match token_edit_opt:
        Option.none:
            return Option[RepairPlan].none
        Option.some as edit_opt:
            var edit = edit_opt.value
            let line_start_opt = line_start_offset(source, warning.line)
            if line_start_opt.is_none():
                edit.new_text.release()
                return Option[RepairPlan].none
            let line_start = line_start_opt.unwrap()
            if edit.start_char > source.len or edit.end_char > source.len or edit.end_char <= edit.start_char:
                edit.new_text.release()
                return Option[RepairPlan].none
            let start_byte = line_start + edit.start_char
            let end_byte = line_start + edit.end_char
            if end_byte > source.len:
                edit.new_text.release()
                return Option[RepairPlan].none
            let expected_len = end_byte - start_byte
            let expected = source.slice(start_byte, expected_len)
            if not expected.equal("var"):
                edit.new_text.release()
                return Option[RepairPlan].none
            if not edit.new_text.as_str().equal("let"):
                edit.new_text.release()
                return Option[RepairPlan].none
            edit.new_text.release()

            var candidate = string.String.create()
            defer: candidate.release()
            candidate.append(source.slice(0, start_byte))
            candidate.append("let")
            candidate.append(source.slice(end_byte, source.len - end_byte))

            var validation = validate_candidate_text(
                snapshot, path_abs, unsafe: read(module_info).analysis,
                warning.line, warning.column, candidate.as_str(),
            )
            if not validation.all_ok():
                validation.release()
                return Option[RepairPlan].none

            let (diff, diff_truncated) = repair_diff_mod.build_diff(
                source, candidate.as_str(), path_rel, warning.line,
                start_byte, end_byte, REPAIR_DIFF_LIMIT,
            )
            let analysis_ref = unsafe: ref_of(read(unsafe: read(module_info).analysis))
            var semantic_key = binding_semantic_key(
                analysis_ref, warning.line, warning.column, evidence,
            )
            var plan = RepairPlan(
                rule = REPAIR_RULE,
                explanation = string.String.from_str(warning.message),
                applicability = "safe",
                path_rel = string.String.from_str(path_rel),
                module_name = string.String.from_str(unsafe: read(module_info).name),
                target_kind = "local-binding",
                target_name = string.String.from_str(name),
                target_line = warning.line,
                target_column = warning.column,
                target_length = warning.length,
                original_sha256 = string.String.from_str(original_sha),
                start_byte = start_byte,
                end_byte = end_byte,
                expected = string.String.from_str(expected),
                replacement = string.String.from_str("let"),
                diff = diff,
                diff_truncated = diff_truncated,
                plan_id = string.String.create(),
                scope_key = string.String.from_str(scope_key),
                semantic_key = semantic_key,
                ignore_key = string.String.from_str(ignore_key),
                validation = validation,
            )
            return Option[RepairPlan].some(value = plan)


## Inspect one active project file and return deterministic, compiler-validated
## prefer-let repair candidates in source order.
public function inspect_target(
    target: ref[project_mod.Target],
    snapshot: ref[snapshot_mod.Snapshot],
    path_rel: str,
) -> RepairInspection:
    var result = empty_inspection(path_rel)
    let project_file_opt = find_project_file(snapshot, path_rel)
    match project_file_opt:
        Option.none:
            push_diag(
                ref_of(result.diagnostics), path_rel, 1, 1,
                "repair/target-error", "target is not an active project source file",
            )
            return result
        Option.some as pf_opt:
            let pf = unsafe: read(pf_opt.value)
            if pf.is_expect_error:
                push_diag(
                    ref_of(result.diagnostics), path_rel, 1, 1,
                    "repair/target-error", "compile-fail fixtures are not repair targets",
                )
                return result
            result.path_abs.release()
            result.path_abs = string.String.from_str(pf.path_abs.as_str())
    let module_opt = find_module(snapshot, path_rel)
    match module_opt:
        Option.none:
            push_diag(
                ref_of(result.diagnostics), path_rel, 1, 1,
                "repair/target-error", "target has no active compiler analysis",
            )
            return result
        Option.some as module_opt_value:
            let module_info = module_opt_value.value
            result.module_name.release()
            result.module_name = string.String.from_str(unsafe: read(module_info).name)
            result.scope_key.release()
            result.scope_key = snapshot_scope_key(snapshot)

            match safe_write_mod.check_safe_write_target(result.path_abs.as_str()):
                Option.some as problem:
                    var refusal = problem.value
                    push_diag(
                        ref_of(result.diagnostics), path_rel, 1, 1,
                        "repair/target-error", refusal.message.as_str(),
                    )
                    refusal.release()
                    return result
                Option.none:
                    pass

            match fs.read_text(result.path_abs.as_str()):
                Result.failure as failure:
                    var err = failure.error
                    var msg = string.String.from_str(err.message.as_str())
                    err.release()
                    push_diag(
                        ref_of(result.diagnostics), path_rel, 1, 1,
                        "repair/io-error", msg.as_str(),
                    )
                    msg.release()
                    return result
                Result.success as payload:
                    result.source.release()
                    result.source = payload.value
            if not result.source.as_str().equal(unsafe: read(module_info).source):
                push_diag(
                    ref_of(result.diagnostics), path_rel, 1, 1,
                    "repair/stale-snapshot",
                    "target source changed while reading compiler facts",
                )
                return result
            result.original_sha256.release()
            result.original_sha256 = sha256_source(result.source.as_str())
            result.ignore_key.release()
            result.ignore_key = config_for_ignore_key(result.path_abs.as_str())

            var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
            defer: parse_diags.release()
            var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
            defer: lex_diags.release()
            let _parsed = parser.parse_source_reporting(
                result.source.as_str(), ref_of(parse_diags), ref_of(lex_diags),
            )
            if parse_diags.len() > 0 or lex_diags.len() > 0:
                var d_line: ptr_uint = 1
                var d_col: ptr_uint = 1
                var d_msg = string.String.create()
                if lex_diags.len() > 0:
                    let first = lex_diags.get(0) else:
                        return result
                    let diag = unsafe: read(first)
                    d_line = diag.line
                    d_col = diag.column
                    d_msg.append(text_ops.cstr_as_str(diag.message))
                else:
                    let first = parse_diags.get(0) else:
                        return result
                    let diag = unsafe: read(first)
                    d_line = diag.line
                    d_col = diag.column
                    d_msg.append(text_ops.cstr_as_str(diag.message))
                var safe = output_mod.sanitize_host_paths(
                    d_msg.as_str(), target.path_root.as_str(),
                )
                push_diag(
                    ref_of(result.diagnostics), path_rel, d_line, d_col,
                    "repair/parse-error", safe.as_str(),
                )
                safe.release()
                d_msg.release()
                return result

            var unresolved = vec.Vec[str].create()
            defer: unresolved.release()
            collect_unresolved(snapshot, ref_of(unresolved))
            if unresolved.len() > 0:
                push_diag(
                    ref_of(result.diagnostics), path_rel, 1, 1,
                    "repair/unresolved-imports",
                    "imports did not resolve; compiler facts are incomplete and repair is refused",
                )
                return result

            var warnings = lint_with_snapshot(
                snapshot,
                unsafe: read(module_info).source_file,
                unsafe: read(module_info).analysis,
                result.path_abs.as_str(),
                result.source.as_str(),
            )
            defer: warnings.release()
            warnings.sort_by(compare_warnings)
            var wi: ptr_uint = 0
            while wi < warnings.len():
                let wp = warnings.get(wi) else:
                    break
                let warning = unsafe: read(wp)
                if warning.code.equal(REPAIR_RULE):
                    match make_plan_candidate(
                        snapshot, module_info, path_rel, result.path_abs.as_str(),
                        result.source.as_str(), result.original_sha256.as_str(),
                        result.scope_key.as_str(), result.ignore_key.as_str(),
                        warning,
                    ):
                        Option.some as plan_opt:
                            var plan = plan_opt.value
                            plan.plan_id.release()
                            plan.plan_id = compute_plan_id(ref_of(plan))
                            result.candidates.push(plan)
                        Option.none:
                            pass
                wi += 1
            if not snapshot.is_fresh():
                push_diag(
                    ref_of(result.diagnostics), path_rel, 1, 1,
                    "repair/stale-snapshot",
                    "source files changed while reading the analysis snapshot",
                )
                return result
            result.ok = true
            return result
    return result


function validate_plan_preconditions(
    inspection: ref[RepairInspection],
    plan_ptr: ptr[RepairPlan],
    plan_id: str,
    match_index: ptr_uint,
    result: ref[RepairApplyResult],
) -> bool:
    let plan = unsafe: read(plan_ptr)
    if (
        not plan.rule.equal(REPAIR_RULE)
        or not plan.applicability.equal("safe")
        or not plan.expected.as_str().equal("var")
        or not plan.replacement.as_str().equal("let")
    ):
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/unsupported-edit",
            "plan is not a supported compiler-authorized prefer-let edit",
        )
        return false
    if (
        plan.start_byte >= plan.end_byte
        or plan.end_byte > inspection.source.len
        or plan.end_byte - plan.start_byte != plan.expected.len()
    ):
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/invalid-range",
            "plan byte range is outside the original file or has the wrong extent",
        )
        return false
    let sliced = inspection.source.as_str().slice(
        plan.start_byte, plan.end_byte - plan.start_byte,
    )
    if not sliced.equal(plan.expected.as_str()):
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/expected-mismatch",
            "bytes at the plan range do not match the expected original text",
        )
        return false

    let line_start_opt = line_start_offset(inspection.source.as_str(), plan.target_line)
    if line_start_opt.is_none():
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/target-mismatch",
            "target declaration line is outside the inspected source",
        )
        return false
    let target_offset = line_start_opt.unwrap() + plan.target_column - 1
    if plan.target_column == 0 or target_offset + plan.target_length > inspection.source.len:
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/target-mismatch",
            "target identity range is outside the inspected source",
        )
        return false
    let target_slice = inspection.source.as_str().slice(
        target_offset, plan.target_length,
    )
    if not target_slice.equal(plan.target_name.as_str()):
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/target-mismatch",
            "target binding identity no longer matches the inspected source",
        )
        return false

    var recomputed = compute_plan_id(unsafe: ref_of(plan))
    defer: recomputed.release()
    if (
        not recomputed.as_str().equal(plan.plan_id.as_str())
        or not recomputed.as_str().equal(plan_id)
    ):
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/plan-mismatch",
            "plan fields do not match the preview identifier; refusing tampered or corrupted edit",
        )
        return false

    var oi: ptr_uint = 0
    while oi < inspection.candidates.len():
        if oi != match_index:
            let other_ptr = inspection.candidates.get(oi) else:
                break
            let other = unsafe: read(other_ptr)
            let overlaps = (
                other.start_byte < plan.end_byte
                and plan.start_byte < other.end_byte
            )
            if overlaps:
                push_diag(
                    ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                    "repair/overlapping-edits",
                    "selected edit overlaps another compiler-authorized repair edit",
                )
                return false
        oi += 1
    return true


## Apply the exact compiler-authorized plan selected by `plan_id`: rediscover
## and match the previewed plan, revalidate file bytes/target/diagnostics, and
## replace through a safe sibling temporary file.  Refuses stale, tampered,
## ambiguous, overlapping or unsupported edits without touching the file.
public function apply_plan(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[RepairInspection],
    plan_id: str,
) -> RepairApplyResult:
    return apply_plan_with_hook(
        snapshot, inspection, plan_id,
        proc() -> void: noop_repair_before_rename(),
    )


public function apply_plan_with_hook(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[RepairInspection],
    plan_id: str,
    before_rename: proc() -> void,
) -> RepairApplyResult:
    return apply_plan_internal(
        snapshot, inspection, plan_id, before_rename,
    )


function noop_repair_before_rename() -> void:
    pass


function apply_plan_internal(
    snapshot: ref[snapshot_mod.Snapshot],
    inspection: ref[RepairInspection],
    plan_id: str,
    before_rename: proc() -> void,
) -> RepairApplyResult:
    var result = RepairApplyResult(
        ok = false,
        status = "refused",
        has_plan = false,
        plan_index = 0,
        new_sha256 = string.String.create(),
        validation = default_validation(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )
    if not is_plan_id_text(plan_id):
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/invalid-plan",
            "plan identifier must be 64 lowercase hexadecimal characters; run preview again",
        )
        return result
    if not inspection.ok:
        var code = "repair/target-error"
        var message = "no valid compiler inspection is available for apply"
        if inspection.diagnostics.len() > 0:
            let dp = inspection.diagnostics.get(0) else:
                fatal(c"repair: missing inspection diagnostic")
            let diag = unsafe: read(dp)
            code = diag.code.as_str()
            message = diag.message.as_str()
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            code, message,
        )
        return result
    var match_index: ptr_uint = 0
    var matches: ptr_uint = 0
    var ci: ptr_uint = 0
    while ci < inspection.candidates.len():
        let cp = inspection.candidates.get(ci) else:
            break
        let plan = unsafe: read(cp)
        if plan.plan_id.as_str().equal(plan_id):
            match_index = ci
            matches += 1
        ci += 1
    if matches == 0:
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/stale-plan",
            "plan does not match a current compiler-authorized prefer-let repair; source or target changed or the edit was already applied — run preview again",
        )
        return result
    if matches > 1:
        push_diag(
            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
            "repair/ambiguous-edit",
            "plan identifier matches more than one current edit; refusing apply",
        )
        return result
    let plan_ptr = inspection.candidates.get(match_index) else:
        return result
    result.has_plan = true
    result.plan_index = match_index
    let plan = unsafe: read(plan_ptr)
    if not validate_plan_preconditions(
        inspection, plan_ptr, plan_id, match_index, ref_of(result),
    ):
        return result

    let module_opt = find_module(snapshot, inspection.path_rel.as_str())
    match module_opt:
        Option.none:
            push_diag(
                ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                "repair/target-error", "target module facts are unavailable",
            )
            return result
        Option.some as module_opt_value:
            let module_info = module_opt_value.value
            match fs.read_text(inspection.path_abs.as_str()):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    push_diag(
                        ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                        "repair/concurrent-edit", message.as_str(),
                    )
                    message.release()
                    return result
                Result.success as current_payload:
                    var current = current_payload.value
                    defer: current.release()
                    var current_sha = sha256_source(current.as_str())
                    defer: current_sha.release()
                    if (
                        not current.as_str().equal(inspection.source.as_str())
                        or not current_sha.as_str().equal(inspection.original_sha256.as_str())
                    ):
                        push_diag(
                            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                            "repair/concurrent-edit",
                            "source changed after inspection; refusing to overwrite the current file",
                        )
                        return result
            var candidate = string.String.create()
            defer: candidate.release()
            let original_text = inspection.source.as_str()
            candidate.append(original_text.slice(0, plan.start_byte))
            candidate.append("let")
            candidate.append(original_text.slice(
                plan.end_byte, original_text.len - plan.end_byte,
            ))
            var validation = validate_candidate_text(
                snapshot, inspection.path_abs.as_str(), unsafe: read(module_info).analysis,
                plan.target_line, plan.target_column, candidate.as_str(),
            )
            result.validation.release()
            result.validation = validation
            if not result.validation.all_ok():
                var msg = string.String.from_str("candidate validation rejected the edit")
                if result.validation.detail.as_str().len > 0:
                    msg.append(": ")
                    msg.append(result.validation.detail.as_str())
                push_diag(
                    ref_of(result.diagnostics), inspection.path_rel.as_str(),
                    plan.target_line, plan.target_column,
                    "repair/validation-failed", msg.as_str(),
                )
                msg.release()
                return result

            match safe_write_mod.rewrite_file_safely_hooked(
                inspection.path_abs.as_str(),
                inspection.source.as_str(),
                candidate.as_str(),
                before_rename,
            ):
                Option.some as problem:
                    var refusal = problem.value
                    let is_concurrent = refusal.code.as_str().equal("safe-write/concurrent-edit") or refusal.code.as_str().equal("safe-write/metadata-changed")
                    let code = if is_concurrent: "repair/concurrent-edit" else: "repair/write-failed"
                    push_diag(
                        ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                        code, refusal.message.as_str(),
                    )
                    refusal.release()
                    return result
                Option.none:
                    pass
            match fs.read_text(inspection.path_abs.as_str()):
                Result.failure as failure:
                    var err = failure.error
                    var message = string.String.from_str(err.message.as_str())
                    err.release()
                    push_diag(
                        ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                        "repair/write-failed", message.as_str(),
                    )
                    message.release()
                    return result
                Result.success as disk_payload:
                    var disk_text = disk_payload.value
                    defer: disk_text.release()
                    if not disk_text.as_str().equal(candidate.as_str()):
                        push_diag(
                            ref_of(result.diagnostics), inspection.path_rel.as_str(), 1, 1,
                            "repair/concurrent-edit",
                            "target changed concurrently after replacement; not reporting success",
                        )
                        return result
                    result.new_sha256.release()
                    result.new_sha256 = sha256_source(disk_text.as_str())
            result.ok = true
            result.status = "applied"
            return result
    return result


## Write one plan's target object for JSON output by the CLI adapter.
public function write_plan_target_object(
    output: ref[string.String],
    plan: RepairPlan,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "kind", plan.target_kind)
    inspect_json.key_string(output, ref_of(first), "name", plan.target_name.as_str())
    inspect_json.key_string(output, ref_of(first), "module", plan.module_name.as_str())
    inspect_json.key_string(output, ref_of(first), "path", plan.path_rel.as_str())
    inspect_json.key_int(output, ref_of(first), "line", int<-plan.target_line)
    inspect_json.key_int(output, ref_of(first), "column", int<-plan.target_column)
    inspect_json.key_int(output, ref_of(first), "length", int<-plan.target_length)
    output.push_byte(125)


public function write_validation_object(
    output: ref[string.String],
    validation: RepairValidation,
) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_bool(output, ref_of(first), "performed", validation.performed)
    inspect_json.key_string(
        output, ref_of(first), "syntax",
        if validation.syntax_ok: "passed" else: "failed",
    )
    var semantics_text = "not-run"
    if validation.semantics_checked:
        semantics_text = if validation.semantics_ok: "passed" else: "failed"
    inspect_json.key_string(output, ref_of(first), "semantics", semantics_text)
    inspect_json.key_bool(
        output, ref_of(first), "target_diagnostic_removed",
        validation.target_diagnostic_removed,
    )
    inspect_json.key_int(output, ref_of(first), "errors_before", int<-validation.errors_before)
    inspect_json.key_int(output, ref_of(first), "errors_after", int<-validation.errors_after)
    inspect_json.key_bool(output, ref_of(first), "tests_run", false)
    inspect_json.key_string(
        output, ref_of(first), "coverage",
        "target-file lex/parse, semantic reanalysis against original import facts, and selected prefer-let lint; project build/tests are not run",
    )
    inspect_json.key_string(output, ref_of(first), "detail", validation.detail.as_str())
    output.push_byte(125)
