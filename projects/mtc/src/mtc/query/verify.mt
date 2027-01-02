## End-to-end verification stages for `mtc verify`: read-only format/check/
## lint, impacted build, and file-level test runners with captured output,
## timeouts, memory caps, explicit statuses and verify.v1 JSON.

import std.env as env
import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.time as time
import std.vec as vec

import mtc.formatter.tidy as tidy
import mtc.inspect.json as inspect_json
import mtc.linter.linter as linter_mod
import mtc.linter.scope_tracking as scope_tracking
import mtc.lexer.token as token_mod
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.parser.ast as ast
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.query.facts as facts_mod
import mtc.query.impact as impact_mod
import mtc.query.impact_git as impact_git
import mtc.query.output as output_mod
import mtc.query.process_runner as runner_mod
import mtc.query.project as project_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.tap as tap_mod

public const VERIFY_SCHEMA: str = "mtc.verify.v1"

const STAGE_OUTPUT_LIMIT: ptr_uint = 4096
const TEST_REPORT_LIMIT: ptr_uint = 4194304

public struct VerifyOptions:
    mode: str
    json_mode: bool
    since: str
    profile: str
    include_paths: span[str]
    locked: bool
    frozen: bool
    jobs: ptr_uint
    timeout_sec: ptr_uint
    mem_mb: ptr_uint
    werror: bool
    cc: str
    strict_types: bool

public struct VerifyStage:
    name: string.String
    status: str
    target: string.String
    summary: string.String
    required: bool
    inputs: vec.Vec[string.String]
    reason_codes: vec.Vec[string.String]
    reasons: vec.Vec[string.String]
    diagnostics: vec.Vec[output_mod.Diagnostic]
    output: string.String
    output_truncated: bool
    test_discovered: ptr_uint
    test_selected: ptr_uint
    test_executed: ptr_uint
    test_passed: ptr_uint
    test_failed: ptr_uint
    test_reported: ptr_uint
    test_skipped: ptr_uint
    test_timed_out: ptr_uint


extending VerifyStage:
    public editable function release() -> void:
        this.name.release()
        this.target.release()
        this.summary.release()
        release_owned_strings(ref_of(this.inputs))
        release_owned_strings(ref_of(this.reason_codes))
        release_owned_strings(ref_of(this.reasons))
        output_mod.release_diagnostics(ref_of(this.diagnostics))
        this.output.release()

public struct VerifyReport:
    mode: str
    complete: bool
    ok: bool
    stages: vec.Vec[VerifyStage]
    impact: Option[impact_mod.ImpactReport]
    scope_note: string.String


extending VerifyReport:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.stages.len():
            let item = this.stages.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.stages.release()
        match this.impact:
            Option.some as report:
                report.value.release()
            Option.none:
                pass
        this.scope_note.release()


function release_owned_strings(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()

public struct ChangedVerifyDecision:
    skip_build_and_tests: bool
    full_scope: bool
    build_required: bool
    tests_required: bool


## One changed-mode decision shared by build/test execution, stage
## requirements, selection reporting and the final exit status.  Skipping is
## valid only with a complete impact result, complete current input coverage
## and no required fallback.
public function changed_verify_decision(
    has_changes: bool,
    impact_complete: bool,
    fallback_required: bool,
    current_inputs_complete: bool,
    runnable_tests: ptr_uint,
) -> ChangedVerifyDecision:
    if not current_inputs_complete:
        return ChangedVerifyDecision(
            skip_build_and_tests = false, full_scope = true,
            build_required = true, tests_required = true,
        )
    if fallback_required or not impact_complete:
        return ChangedVerifyDecision(
            skip_build_and_tests = false, full_scope = true,
            build_required = true, tests_required = true,
        )
    if not has_changes:
        return ChangedVerifyDecision(
            skip_build_and_tests = true, full_scope = false,
            build_required = false, tests_required = false,
        )
    return ChangedVerifyDecision(
        skip_build_and_tests = false, full_scope = false,
        build_required = true, tests_required = runnable_tests > 0,
    )


public function changed_verify_decision_for(
    impact_report: ref[impact_mod.ImpactReport],
    current_inputs_complete: bool,
) -> ChangedVerifyDecision:
    return changed_verify_decision(
        impact_report.has_changes,
        impact_report.complete,
        impact_report.fallback_required,
        current_inputs_complete,
        impact_report.runner_files.len(),
    )


function add_owned_unique(items: ref[vec.Vec[string.String]], text: str) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text):
            return
        index += 1
    items.push(string.String.from_str(text))


function first_owned_string(items: vec.Vec[string.String]) -> str:
    let first_ptr = items.get(0) else:
        return ""
    return unsafe: read(first_ptr).as_str()


function add_stage_reason(stage: ref[VerifyStage], code: str, message: str) -> void:
    add_owned_unique(ref_of(stage.reason_codes), code)
    var text = string.String.create()
    text.append(code)
    text.append(": ")
    text.append(message)
    var index: ptr_uint = 0
    while index < stage.reasons.len():
        let item = stage.reasons.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text.as_str()):
            text.release()
            return
        index += 1
    stage.reasons.push(text)


function make_stage(name: str, target: str, required: bool) -> VerifyStage:
    return VerifyStage(
        name = string.String.from_str(name),
        status = "skipped",
        target = string.String.from_str(target),
        summary = string.String.create(),
        required = required,
        inputs = vec.Vec[string.String].create(),
        reason_codes = vec.Vec[string.String].create(),
        reasons = vec.Vec[string.String].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
        output = string.String.create(),
        output_truncated = false,
        test_discovered = 0,
        test_selected = 0,
        test_executed = 0,
        test_passed = 0,
        test_failed = 0,
        test_reported = 0,
        test_skipped = 0,
        test_timed_out = 0,
    )


function set_stage_summary(stage: ref[VerifyStage], text: str) -> void:
    stage.summary.release()
    stage.summary = string.String.from_str(text)


function append_stage_output(stage: ref[VerifyStage], text: str) -> void:
    if output_mod.append_utf8_prefix(ref_of(stage.output), text, STAGE_OUTPUT_LIMIT):
        stage.output_truncated = true


function first_line(text: str) -> str:
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 10:
            return text.slice(0, index).trim_ascii_whitespace()
        index += 1
    return text.trim_ascii_whitespace()


function position_of_first_diff(left: str, right: str) -> (ptr_uint, ptr_uint):
    let limit = if left.len < right.len: left.len else: right.len
    var index: ptr_uint = 0
    while index < limit and left.byte_at(index) == right.byte_at(index):
        index += 1
    var line: ptr_uint = 1
    var column: ptr_uint = 1
    var scan: ptr_uint = 0
    while scan < index:
        if left.byte_at(scan) == 10:
            line += 1
            column = 1
        else:
            column += 1
        scan += 1
    return (line, column)


function run_format_stage(snapshot: ref[snapshot_mod.Snapshot], target: ref[project_mod.Target]) -> VerifyStage:
    var stage = make_stage("format", target.target_label.as_str(), true)
    var checked: ptr_uint = 0
    var needs: ptr_uint = 0
    var index: ptr_uint = 0
    while index < snapshot.project_files.len():
        if runner_mod.interrupt_requested():
            stage.status = "cancelled"
            add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during format")
            var cancelled_summary = string.String.create()
            defer: cancelled_summary.release()
            cancelled_summary.append("format cancelled after ")
            fmt.append_ptr_uint(ref_of(cancelled_summary), checked)
            cancelled_summary.append(" file(s)")
            set_stage_summary(ref_of(stage), cancelled_summary.as_str())
            return stage
        let item = snapshot.project_files.get(index) else:
            break
        index += 1
        let pf = unsafe: read(item)
        if pf.is_expect_error:
            continue
        let rel = pf.path_rel.as_str()
        add_owned_unique(ref_of(stage.inputs), rel)
        let abs_path = pf.path_abs.as_str()
        var source = fs.read_text(abs_path) else as error:
            defer: error.release()
            stage.diagnostics.push(output_mod.create_diagnostic(
                rel, 1, 1, 0, "error", "format/io", error.message.as_str(),
            ))
            continue
        defer: source.release()
        checked += 1
        var formatted = tidy.format_source(source.as_str(), abs_path, tidy.FormatMode.tidy, 0) else:
            stage.diagnostics.push(output_mod.create_diagnostic(
                rel, 1, 1, 0, "error", "format/parse", "file could not be formatted or parsed",
            ))
            needs += 1
            continue
        defer: formatted.release()
        if source.as_str() != formatted.as_str():
            needs += 1
            let (line, column) = position_of_first_diff(source.as_str(), formatted.as_str())
            stage.diagnostics.push(output_mod.create_diagnostic(
                pf.path_rel.as_str(), line, column, 0, "error", "format/needs-formatting",
                "file needs formatting",
            ))
    if needs == 0:
        stage.status = "passed"
    else:
        stage.status = "failed"
        add_stage_reason(ref_of(stage), "format-failed", "one or more files need formatting")
    var summary = string.String.create()
    defer: summary.release()
    summary.append("checked ")
    fmt.append_ptr_uint(ref_of(summary), checked)
    summary.append(" file(s); ")
    fmt.append_ptr_uint(ref_of(summary), needs)
    summary.append(" need formatting")
    set_stage_summary(ref_of(stage), summary.as_str())
    return stage


function run_check_stage(
    snapshot: ref[snapshot_mod.Snapshot],
    target: ref[project_mod.Target],
    werror: bool,
) -> VerifyStage:
    var stage = make_stage("check", target.target_label.as_str(), true)
    var project_input_index: ptr_uint = 0
    while project_input_index < snapshot.project_files.len():
        let input_item = snapshot.project_files.get(project_input_index) else:
            break
        let input_file = unsafe: read(input_item)
        if not input_file.is_expect_error:
            add_owned_unique(ref_of(stage.inputs), input_file.path_rel.as_str())
        project_input_index += 1
    var errors: ptr_uint = 0
    var warnings: ptr_uint = 0
    if runner_mod.interrupt_requested():
        stage.status = "cancelled"
        add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during check")
        set_stage_summary(ref_of(stage), "check cancelled")
        return stage
    var index: ptr_uint = 0
    while index < snapshot.program.diagnostics.len():
        if runner_mod.interrupt_requested():
            stage.status = "cancelled"
            add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during check")
            set_stage_summary(ref_of(stage), "check cancelled")
            return stage
        let diag_ptr = snapshot.program.diagnostics.get(index) else:
            break
        index += 1
        let diag = unsafe: read(diag_ptr)
        if not diag.severity.equal("error") and not diag.severity.equal("warning"):
            continue
        if diag.severity.equal("error"):
            errors += 1
        else:
            warnings += 1
        var relative = inspect_ctx_relative(diag.path.as_str(), snapshot.path_root.as_str())
        defer: relative.release()
        var clean_message = output_mod.sanitize_host_paths(diag.message.as_str(), snapshot.path_root.as_str())
        defer: clean_message.release()
        stage.diagnostics.push(output_mod.create_diagnostic(
            relative.as_str(), diag.line, diag.column, diag.length,
            diag.severity, diag.code, clean_message.as_str(),
        ))
    if errors > 0 or (werror and warnings > 0):
        stage.status = "failed"
        add_stage_reason(ref_of(stage), "semantic-errors", "semantic analysis reported diagnostics")
    else:
        stage.status = "passed"
    var summary = string.String.create()
    defer: summary.release()
    fmt.append_ptr_uint(ref_of(summary), errors)
    summary.append(" error(s), ")
    fmt.append_ptr_uint(ref_of(summary), warnings)
    summary.append(" warning(s)")
    set_stage_summary(ref_of(stage), summary.as_str())
    return stage


function inspect_ctx_relative(path: str, root: str) -> string.String:
    match path_ops.relative_path(path, root):
        Option.some as rel:
            return rel.value
        Option.none:
            return string.String.from_str(path)


function run_lint_stage(
    snapshot: ref[snapshot_mod.Snapshot],
    target: ref[project_mod.Target],
    werror: bool,
) -> VerifyStage:
    var stage = make_stage("lint", target.target_label.as_str(), true)
    var files_checked: ptr_uint = 0
    var total_diagnostics: ptr_uint = 0
    var warning_count: ptr_uint = 0
    var parse_blocked = false
    var index: ptr_uint = 0
    while index < snapshot.project_files.len():
        if runner_mod.interrupt_requested():
            stage.status = "cancelled"
            add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during lint")
            var cancelled_summary = string.String.create()
            defer: cancelled_summary.release()
            cancelled_summary.append("lint cancelled after ")
            fmt.append_ptr_uint(ref_of(cancelled_summary), files_checked)
            cancelled_summary.append(" file(s)")
            set_stage_summary(ref_of(stage), cancelled_summary.as_str())
            return stage
        let item = snapshot.project_files.get(index) else:
            break
        index += 1
        let pf = unsafe: read(item)
        if pf.is_expect_error:
            continue
        let rel = pf.path_rel.as_str()
        add_owned_unique(ref_of(stage.inputs), rel)
        let abs_path = pf.path_abs.as_str()
        var source = fs.read_text(abs_path) else as error:
            defer: error.release()
            stage.diagnostics.push(output_mod.create_diagnostic(
                rel, 1, 1, 0, "error", "lint/io", error.message.as_str(),
            ))
            continue
        defer: source.release()
        files_checked += 1
        var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
        defer: parse_diags.release()
        var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
        defer: lex_diags.release()
        let file = parser.parse_source_reporting(
            source.as_str(), ref_of(parse_diags), ref_of(lex_diags),
        )
        if parse_diags.len() > 0 or lex_diags.len() > 0:
            parse_blocked = true
            stage.diagnostics.push(output_mod.create_diagnostic(
                rel, 1, 1, 0, "error", "lint/parse",
                "file has parse or lex errors; lint analysis was blocked",
            ))
            continue
        var options = linter_mod.default_lint_options()
        options.owning_type_names = snapshot.program.owning_type_span()
        var unresolved = vec.Vec[str].create()
        defer: unresolved.release()
        var ui: ptr_uint = 0
        while ui < snapshot.program.unresolved_import_paths.len():
            let up = snapshot.program.unresolved_import_paths.get(ui) else:
                break
            unresolved.push(unsafe: read(up).as_str())
            ui += 1
        options.unresolved_import_paths = unresolved.as_span()
        var mi: ptr_uint = 0
        while mi < snapshot.modules.len():
            let mod_ptr = snapshot.modules.get(mi) else:
                break
            let modinfo = unsafe: read(mod_ptr)
            if not modinfo.is_external and modinfo.path_rel.as_str().equal(rel):
                let analysis_ptr = modinfo.analysis
                options.analysis = analysis_ptr
                let analysis = unsafe: read(analysis_ptr)
                options.editable_sites = analysis.editable_receiver_sites.as_span()
                options.mutating_sites = analysis.mutating_argument_sites.as_span()
                options.mutable_lvalue_sites = analysis.mutable_lvalue_sites.as_span()
                options.directional_ffi_sites = analysis.directional_ffi_sites.as_span()
                break
            mi += 1
        var providers = scope_tracking.build_import_method_providers(
            file, snapshot.program.analyses.as_span(),
        )
        defer: providers.release()
        options.method_providers = providers.as_span()
        var warnings = linter_mod.lint_source_with(
            file, source.as_str(), abs_path, options,
        )
        defer: warnings.release()
        var wi: ptr_uint = 0
        while wi < warnings.len():
            let warning_ptr = warnings.get(wi) else:
                break
            let warning = unsafe: read(warning_ptr)
            wi += 1
            total_diagnostics += 1
            if warning.severity.equal("warning"):
                warning_count += 1
            stage.diagnostics.push(output_mod.create_diagnostic(
                rel, warning.line, warning.column, warning.length,
                warning.severity, warning.code, warning.message,
            ))
    if parse_blocked:
        stage.status = "blocked"
        add_stage_reason(ref_of(stage), "lint-source-errors", "lint was blocked by source parse errors")
    else if werror and warning_count > 0:
        stage.status = "failed"
        add_stage_reason(ref_of(stage), "lint-warnings", "lint warnings failed under -Werror")
    else:
        stage.status = "passed"
    var summary = string.String.create()
    defer: summary.release()
    summary.append("checked ")
    fmt.append_ptr_uint(ref_of(summary), files_checked)
    summary.append(" file(s); ")
    fmt.append_ptr_uint(ref_of(summary), total_diagnostics)
    summary.append(" lint diagnostic(s)")
    set_stage_summary(ref_of(stage), summary.as_str())
    return stage


function self_executable() -> string.String:
    match fs.canonicalize("/proc/self/exe"):
        Result.success as payload:
            return payload.value
        Result.failure:
            return string.String.from_str("mtc")


function platform_argument(platform: resolver.Platform) -> str:
    match platform:
        resolver.Platform.windows:
            return "windows"
        resolver.Platform.wasm:
            return "wasm"
        resolver.Platform.android:
            return "android"
        _:
            return "linux"


function push_arg(parts: ref[vec.Vec[string.String]], text: str) -> void:
    parts.push(string.String.from_str(text))


function push_number_arg(parts: ref[vec.Vec[string.String]], prefix: str, value: ptr_uint) -> void:
    var text = string.String.create()
    text.append(prefix)
    fmt.append_ptr_uint(ref_of(text), value)
    parts.push(text)


function capture_owned_command(
    parts: ref[vec.Vec[string.String]],
    cwd: str,
    timeout_ms: double,
    mem_mb: ptr_uint,
) -> runner_mod.ChildCapture:
    var views = vec.Vec[str].create()
    defer: views.release()
    var index: ptr_uint = 0
    while index < parts.len():
        let item = parts.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    return runner_mod.run_capture_limited(views, cwd, timeout_ms, mem_mb)


function matches_at(text: str, offset: ptr_uint, needle: str) -> bool:
    if offset + needle.len > text.len:
        return false
    var index: ptr_uint = 0
    while index < needle.len:
        if text.byte_at(offset + index) != needle.byte_at(index):
            return false
        index += 1
    return true


function sanitize_host_text(text: str, root: str, temp: str) -> string.String:
    var result = string.String.create()
    var root_slash = string.String.create()
    defer: root_slash.release()
    root_slash.append(root)
    root_slash.push_byte(47)
    var index: ptr_uint = 0
    while index < text.len:
        if temp.len > 0 and matches_at(text, index, temp):
            result.append("<verify-tmp>")
            index += temp.len
            continue
        if root_slash.len() > 0 and matches_at(text, index, root_slash.as_str()):
            index += root_slash.len()
            continue
        if root.len > 0 and matches_at(text, index, root):
            result.push_byte(46)
            index += root.len
            continue
        result.push_byte(text.byte_at(index))
        index += 1
    return result


function append_capture_to_stage(
    stage: ref[VerifyStage],
    capture: ref[runner_mod.ChildCapture],
    label: str,
    root: str,
    temp: str,
) -> void:
    var header = string.String.create()
    defer: header.release()
    if label.len > 0:
        header.append(label)
        header.push_byte(10)
        append_stage_output(ref_of(stage), header.as_str())
    if capture.stdout.len > 0:
        var cleaned_out = sanitize_host_text(capture.stdout.as_str(), root, temp)
        defer: cleaned_out.release()
        append_stage_output(ref_of(stage), cleaned_out.as_str())
    if capture.stderr.len > 0:
        var cleaned_err = sanitize_host_text(capture.stderr.as_str(), root, temp)
        defer: cleaned_err.release()
        append_stage_output(ref_of(stage), cleaned_err.as_str())
    if capture.truncated:
        stage.output_truncated = true


function library_source_files(
    snapshot: ref[snapshot_mod.Snapshot],
    target: ref[project_mod.Target],
) -> vec.Vec[string.String]:
    var roots = vec.Vec[string.String].create()
    match target.source_root:
        Option.some as source_root:
            var source_rel = string.String.from_str(".")
            match path_ops.relative_path(source_root.value.as_str(), target.path_root.as_str()):
                Option.some as rel:
                    source_rel.release()
                    source_rel = rel.value
                Option.none:
                    pass
            defer: source_rel.release()
            var index: ptr_uint = 0
            while index < snapshot.project_files.len():
                let item = snapshot.project_files.get(index) else:
                    break
                let pf = unsafe: read(item)
                index += 1
                if pf.is_expect_error or not pf.path_rel.as_str().ends_with(".mt"):
                    continue
                let rel = pf.path_rel.as_str()
                var under = false
                if source_rel.as_str().equal("."):
                    under = true
                else:
                    var prefix = string.String.create()
                    defer: prefix.release()
                    prefix.append(source_rel.as_str())
                    prefix.push_byte(47)
                    under = rel.starts_with(prefix.as_str())
                if under:
                    roots.push(string.String.from_str(pf.path_rel.as_str()))
            return roots
        Option.none:
            return roots


function string_list_contains(items: vec.Vec[string.String], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        if unsafe: read(item).as_str().equal(needle):
            return true
        index += 1
    return false


function run_build_stage(
    snapshot: ref[snapshot_mod.Snapshot],
    target: ref[project_mod.Target],
    options: ref[VerifyOptions],
    allowed_paths: vec.Vec[string.String],
) -> VerifyStage:
    var stage = make_stage("build", target.target_label.as_str(), true)
    if runner_mod.interrupt_requested():
        stage.status = "cancelled"
        add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted before build")
        set_stage_summary(ref_of(stage), "build cancelled")
        return stage
    if not snapshot.build_inputs.complete:
        stage.status = "failed"
        add_stage_reason(
            ref_of(stage), "build-input-unavailable",
            "required build inputs could not be read or resolved",
        )
        stage.diagnostics.push(output_mod.create_diagnostic(
            "", 0, 0, 0, "error", "verify/build-input-unavailable",
            snapshot.build_inputs.error.as_str(),
        ))
        set_stage_summary(ref_of(stage), "build failed: required build inputs are unreadable")
        return stage
    var self_bin = self_executable()
    defer: self_bin.release()
    var temp_dir = fs.create_temporary_directory_in_system_temp("mtc-verify-build-") else as error:
        defer: error.release()
        stage.status = "blocked"
        add_stage_reason(ref_of(stage), "temp-dir-unavailable", "cannot create verification temp directory")
        set_stage_summary(ref_of(stage), "build blocked: temp directory unavailable")
        return stage
    defer:
        match fs.remove_tree(temp_dir.as_str()):
            Result.success:
                pass
            Result.failure as remove_failure:
                var remove_error = remove_failure.error
                remove_error.release()
        temp_dir.release()

    var timeout_cap_sec = options.timeout_sec * 10
    if timeout_cap_sec < 30:
        timeout_cap_sec = 30
    if timeout_cap_sec > 3600:
        timeout_cap_sec = 3600
    let timeout_ms = double<-timeout_cap_sec * 1000.0
    var built_count: ptr_uint = 0

    if target.package_kind == "library":
        var library_roots = library_source_files(ref_of(snapshot), ref_of(target))
        defer: release_owned_strings(ref_of(library_roots))
        if library_roots.len() == 0:
            stage.required = true
            stage.status = "blocked"
            add_stage_reason(ref_of(stage), "no-library-sources", "library package has no source files to build")
            set_stage_summary(ref_of(stage), "build blocked: no library sources")
            return stage
        var root_index: ptr_uint = 0
        while root_index < library_roots.len():
            let rel_ptr = library_roots.get(root_index) else:
                break
            let rel = unsafe: read(rel_ptr)
            root_index += 1
            if allowed_paths.len() > 0 and not string_list_contains(allowed_paths, rel.as_str()):
                continue
            add_owned_unique(ref_of(stage.inputs), rel.as_str())
            var abs_root = path_ops.join(target.path_root.as_str(), rel.as_str())
            defer: abs_root.release()
            var out_name = string.String.create()
            defer: out_name.release()
            out_name.append("lib_")
            fmt.append_ptr_uint(ref_of(out_name), root_index)
            out_name.append(".a")
            var output_path = path_ops.join(temp_dir.as_str(), out_name.as_str())
            defer: output_path.release()
            var parts = vec.Vec[string.String].create()
            defer: release_owned_strings(ref_of(parts))
            push_arg(ref_of(parts), self_bin.as_str())
            push_arg(ref_of(parts), "build")
            push_arg(ref_of(parts), abs_root.as_str())
            push_arg(ref_of(parts), "--kind")
            push_arg(ref_of(parts), "static")
            push_arg(ref_of(parts), "-o")
            push_arg(ref_of(parts), output_path.as_str())
            push_arg(ref_of(parts), "--no-cache")
            push_arg(ref_of(parts), "--profile")
            push_arg(ref_of(parts), options.profile)
            push_arg(ref_of(parts), "--platform")
            push_arg(ref_of(parts), platform_argument(target.platform))
            if options.strict_types:
                push_arg(ref_of(parts), "--strict-types")
            else:
                push_arg(ref_of(parts), "--permissive-types")
            if options.locked:
                push_arg(ref_of(parts), "--locked")
            if options.frozen:
                push_arg(ref_of(parts), "--frozen")
            if options.cc.len > 0:
                push_arg(ref_of(parts), "--cc")
                push_arg(ref_of(parts), options.cc)
            if options.jobs > 0:
                push_arg(ref_of(parts), "--jobs")
                push_number_arg(ref_of(parts), "", options.jobs)
            var ii: ptr_uint = 0
            while ii < options.include_paths.len:
                push_arg(ref_of(parts), "-I")
                push_arg(ref_of(parts), unsafe: read(options.include_paths.data + ii))
                ii += 1
            var capture = capture_owned_command(ref_of(parts), target.path_root.as_str(), timeout_ms, options.mem_mb)
            defer: capture.release()
            var label = string.String.create()
            defer: label.release()
            label.append("# build library root ")
            label.append(rel.as_str())
            append_capture_to_stage(
                ref_of(stage), ref_of(capture), label.as_str(),
                target.path_root.as_str(), temp_dir.as_str(),
            )
            if capture.cancelled:
                stage.status = "cancelled"
                add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during build")
                set_stage_summary(ref_of(stage), "build cancelled")
                return stage
            if not capture.started:
                stage.status = "blocked"
                add_stage_reason(ref_of(stage), "tool-unavailable", "cannot start the compiler child process")
                set_stage_summary(ref_of(stage), "build blocked: compiler child could not start")
                return stage
            if capture.timed_out:
                stage.status = "timed-out"
                add_stage_reason(ref_of(stage), "stage-timeout", "build child exceeded the verification time limit")
                set_stage_summary(ref_of(stage), "build timed out")
                return stage
            if capture.term_signal != 0:
                stage.status = "failed"
                add_stage_reason(ref_of(stage), "child-signal", "build child terminated by a signal")
                stage.diagnostics.push(output_mod.create_diagnostic(
                    rel.as_str(), 1, 1, 0, "error", "verify/build-signal", "build child was terminated by a signal",
                ))
                set_stage_summary(ref_of(stage), "build failed: signal")
                return stage
            if capture.exit_code != 0:
                stage.status = "failed"
                add_stage_reason(ref_of(stage), "build-failed", "build command exited nonzero")
                var message_source = if capture.stderr.len > 0: capture.stderr.as_str() else: capture.stdout.as_str()
                var cleaned = sanitize_host_text(message_source, target.path_root.as_str(), temp_dir.as_str())
                defer: cleaned.release()
                var short_message = output_mod.truncate_utf8_with_ellipsis(first_line(cleaned.as_str()), 512)
                defer: short_message.release()
                stage.diagnostics.push(output_mod.create_diagnostic(
                    rel.as_str(), 1, 1, 0, "error", "verify/build-failed", short_message.as_str(),
                ))
                set_stage_summary(ref_of(stage), "build failed")
                return stage
            built_count += 1
    else:
        stage.required = true
        var operand = string.String.create()
        defer: operand.release()
        if target.has_package:
            operand.append(target.package_root.as_str())
        else:
            match target.entry_abs:
                Option.some as entry:
                    operand.append(entry.value.as_str())
                Option.none:
                    stage.status = "blocked"
                    add_stage_reason(ref_of(stage), "no-entry", "project has no build entry")
                    set_stage_summary(ref_of(stage), "build blocked: no build entry")
                    return stage
        add_owned_unique(ref_of(stage.inputs), target.entry_rel.as_str())
        var output_path = path_ops.join(temp_dir.as_str(), "verify-app")
        defer: output_path.release()
        var parts = vec.Vec[string.String].create()
        defer: release_owned_strings(ref_of(parts))
        push_arg(ref_of(parts), self_bin.as_str())
        push_arg(ref_of(parts), "build")
        push_arg(ref_of(parts), operand.as_str())
        push_arg(ref_of(parts), "-o")
        push_arg(ref_of(parts), output_path.as_str())
        push_arg(ref_of(parts), "--no-cache")
        push_arg(ref_of(parts), "--profile")
        push_arg(ref_of(parts), options.profile)
        push_arg(ref_of(parts), "--platform")
        push_arg(ref_of(parts), platform_argument(target.platform))
        if options.locked:
            push_arg(ref_of(parts), "--locked")
        if options.frozen:
            push_arg(ref_of(parts), "--frozen")
        if options.cc.len > 0:
            push_arg(ref_of(parts), "--cc")
            push_arg(ref_of(parts), options.cc)
        if options.jobs > 0:
            push_arg(ref_of(parts), "--jobs")
            push_number_arg(ref_of(parts), "", options.jobs)
        if options.strict_types:
            push_arg(ref_of(parts), "--strict-types")
        else:
            push_arg(ref_of(parts), "--permissive-types")
        var ii: ptr_uint = 0
        while ii < options.include_paths.len:
            push_arg(ref_of(parts), "-I")
            push_arg(ref_of(parts), unsafe: read(options.include_paths.data + ii))
            ii += 1
        var capture = capture_owned_command(ref_of(parts), target.path_root.as_str(), timeout_ms, options.mem_mb)
        defer: capture.release()
        append_capture_to_stage(
            ref_of(stage), ref_of(capture), "# build application",
            target.path_root.as_str(), temp_dir.as_str(),
        )
        if capture.cancelled:
            stage.status = "cancelled"
            add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during build")
            set_stage_summary(ref_of(stage), "build cancelled")
            return stage
        if not capture.started:
            stage.status = "blocked"
            add_stage_reason(ref_of(stage), "tool-unavailable", "cannot start the compiler child process")
            set_stage_summary(ref_of(stage), "build blocked: compiler child could not start")
            return stage
        if capture.timed_out:
            stage.status = "timed-out"
            add_stage_reason(ref_of(stage), "stage-timeout", "build child exceeded the verification time limit")
            set_stage_summary(ref_of(stage), "build timed out")
            return stage
        if capture.term_signal != 0:
            stage.status = "failed"
            add_stage_reason(ref_of(stage), "child-signal", "build child terminated by a signal")
            stage.diagnostics.push(output_mod.create_diagnostic(
                target.entry_rel.as_str(), 1, 1, 0, "error", "verify/build-signal",
                "build child was terminated by a signal",
            ))
            set_stage_summary(ref_of(stage), "build failed: signal")
            return stage
        if capture.exit_code != 0:
            stage.status = "failed"
            add_stage_reason(ref_of(stage), "build-failed", "build command exited nonzero")
            var message_source = if capture.stderr.len > 0: capture.stderr.as_str() else: capture.stdout.as_str()
            var cleaned = sanitize_host_text(message_source, target.path_root.as_str(), temp_dir.as_str())
            defer: cleaned.release()
            var short_message = output_mod.truncate_utf8_with_ellipsis(first_line(cleaned.as_str()), 512)
            defer: short_message.release()
            stage.diagnostics.push(output_mod.create_diagnostic(
                target.entry_rel.as_str(), 1, 1, 0, "error", "verify/build-failed", short_message.as_str(),
            ))
            set_stage_summary(ref_of(stage), "build failed")
            return stage
        built_count = 1
    stage.status = "passed"
    var summary = string.String.create()
    defer: summary.release()
    summary.append("built ")
    fmt.append_ptr_uint(ref_of(summary), built_count)
    summary.append(" target(s)")
    set_stage_summary(ref_of(stage), summary.as_str())
    return stage


function count_tests_at_path(facts: ref[symbols.FactSet], path_rel: str) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sym_ptr = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sym_ptr)
        if sym.is_test and not sym.is_external and sym.path_rel.as_str().equal(path_rel):
            count += 1
        index += 1
    return count


function count_all_project_tests(facts: ref[symbols.FactSet]) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sym_ptr = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sym_ptr)
        if sym.is_test and not sym.is_external:
            count += 1
        index += 1
    return count


function count_fixture_files(snapshot: ref[snapshot_mod.Snapshot]) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < snapshot.project_files.len():
        let item = snapshot.project_files.get(index) else:
            break
        if unsafe: read(item).is_expect_error:
            count += 1
        index += 1
    return count


function count_discovered_cases(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
) -> ptr_uint:
    return count_all_project_tests(ref_of(facts)) + count_fixture_files(ref_of(snapshot))


function snapshot_file_is_fixture(snapshot: ref[snapshot_mod.Snapshot], rel: str) -> bool:
    var index: ptr_uint = 0
    while index < snapshot.project_files.len():
        let item = snapshot.project_files.get(index) else:
            break
        let pf = unsafe: read(item)
        if pf.path_rel.as_str().equal(rel):
            return pf.is_expect_error
        index += 1
    return false


function append_expected_runner_names(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    rel: str,
    abs_path: str,
    output: ref[vec.Vec[string.String]],
) -> void:
    if snapshot_file_is_fixture(ref_of(snapshot), rel):
        var fixture_name = string.String.from_str(abs_path)
        fixture_name.append(" (compile-fail)")
        output.push(fixture_name)
        return
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sym_ptr = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sym_ptr)
        if sym.is_test and not sym.is_external and sym.path_rel.as_str().equal(rel):
            output.push(string.String.from_str(sym.name.as_str()))
        index += 1


function expected_runner_count(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    rel: str,
) -> ptr_uint:
    if snapshot_file_is_fixture(ref_of(snapshot), rel):
        return 1
    return count_tests_at_path(ref_of(facts), rel)


function test_symbol_position(
    facts: ref[symbols.FactSet],
    path_rel: str,
    tap_name: str,
) -> (ptr_uint, ptr_uint):
    var base_name = tap_name
    if base_name.ends_with(" (expect_fatal)"):
        base_name = base_name.slice(0, base_name.len - 15)
    var index: ptr_uint = 0
    while index < facts.symbols.len():
        let sym_ptr = facts.symbols.get(index) else:
            break
        let sym = unsafe: read(sym_ptr)
        if sym.is_test and sym.path_rel.as_str().equal(path_rel):
            if sym.name.as_str().equal(base_name):
                return (sym.line, sym.column)
        index += 1
    return (1z, 1z)


function append_tap_failures(
    stage: ref[VerifyStage],
    facts: ref[symbols.FactSet],
    rel: str,
    rows: vec.Vec[tap_mod.TapRow],
    is_fixture: bool,
    root: str,
    temp: str,
) -> void:
    var index: ptr_uint = 0
    while index < rows.len():
        let row_ptr = rows.get(index) else:
            break
        let failure = unsafe: read(row_ptr)
        index += 1
        if failure.status != "failed":
            continue
        var line: ptr_uint = 1
        var column: ptr_uint = 1
        if not is_fixture:
            let (position_line, position_column) = test_symbol_position(
                ref_of(facts), rel, failure.name.as_str(),
            )
            line = position_line
            column = position_column
        var message = string.String.create()
        defer: message.release()
        if failure.timed_out:
            message.append("test timed out: ")
        else:
            message.append("test failed: ")
        if is_fixture:
            message.append(rel)
            message.append(" (compile-fail)")
        else:
            message.append(failure.name.as_str())
        if failure.detail.as_str().len > 0:
            var safe_detail = sanitize_host_text(failure.detail.as_str(), root, temp)
            defer: safe_detail.release()
            var clipped_detail = output_mod.truncate_utf8_with_ellipsis(safe_detail.as_str(), 256)
            defer: clipped_detail.release()
            message.append(": ")
            message.append(clipped_detail.as_str())
        stage.diagnostics.push(output_mod.create_diagnostic(
            rel, line, column, 0, "error",
            if failure.timed_out: "verify/test-timeout" else: "verify/test-failed",
            message.as_str(),
        ))


function add_runner_validation_failure(
    stage: ref[VerifyStage],
    rel: str,
    code: str,
    message: str,
) -> void:
    add_stage_reason(ref_of(stage), code, message)
    var diag_code = string.String.from_str("verify/")
    diag_code.append(code)
    stage.diagnostics.push(output_mod.create_diagnostic(
        rel, 1, 1, 0, "error", diag_code.as_str(), message,
    ))
    diag_code.release()


function capture_owned_command_report(
    parts: ref[vec.Vec[string.String]],
    cwd: str,
    timeout_ms: double,
    mem_mb: ptr_uint,
    report_limit: ptr_uint,
) -> runner_mod.ChildCapture:
    var views = vec.Vec[str].create()
    defer: views.release()
    var index: ptr_uint = 0
    while index < parts.len():
        let item = parts.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    return runner_mod.run_capture_limited_report(views, cwd, timeout_ms, mem_mb, report_limit)


function run_one_test_runner(
    stage: ref[VerifyStage],
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    target: ref[project_mod.Target],
    options: ref[VerifyOptions],
    self_bin: str,
    rel: str,
    temp_marker: str,
    test_cwd: str,
) -> str:
    var abs_path = string.String.create()
    defer: abs_path.release()
    var found_file = false
    var pi: ptr_uint = 0
    while pi < snapshot.project_files.len():
        let item = snapshot.project_files.get(pi) else:
            break
        let pf = unsafe: read(item)
        if pf.path_rel.as_str().equal(rel):
            abs_path.append(pf.path_abs.as_str())
            found_file = true
            break
        pi += 1
    if not found_file:
        var joined = path_ops.join(target.path_root.as_str(), rel)
        abs_path.release()
        abs_path = joined
    let is_fixture = snapshot_file_is_fixture(ref_of(snapshot), rel)
    var expected_names = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(expected_names))
    append_expected_runner_names(
        ref_of(snapshot), ref_of(facts), rel, abs_path.as_str(), ref_of(expected_names),
    )
    let expected = expected_names.len()
    var parts = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(parts))
    push_arg(ref_of(parts), self_bin)
    push_arg(ref_of(parts), "test")
    push_arg(ref_of(parts), abs_path.as_str())
    push_arg(ref_of(parts), "--format")
    push_arg(ref_of(parts), "tap")
    push_arg(ref_of(parts), "--timeout")
    push_number_arg(ref_of(parts), "", options.timeout_sec)
    push_arg(ref_of(parts), "--mem")
    push_number_arg(ref_of(parts), "", options.mem_mb)
    push_arg(ref_of(parts), "--profile")
    push_arg(ref_of(parts), options.profile)
    push_arg(ref_of(parts), "--platform")
    push_arg(ref_of(parts), platform_argument(target.platform))
    push_arg(ref_of(parts), "--no-cache")
    if options.locked:
        push_arg(ref_of(parts), "--locked")
    if options.frozen:
        push_arg(ref_of(parts), "--frozen")
    if options.cc.len > 0:
        push_arg(ref_of(parts), "--cc")
        push_arg(ref_of(parts), options.cc)
    var ii: ptr_uint = 0
    while ii < options.include_paths.len:
        push_arg(ref_of(parts), "-I")
        push_arg(ref_of(parts), unsafe: read(options.include_paths.data + ii))
        ii += 1
    var cap_sec = options.timeout_sec * (expected + 4) + 10
    if cap_sec < 15:
        cap_sec = 15
    if cap_sec > 1800:
        cap_sec = 1800
    var capture = capture_owned_command_report(
        ref_of(parts), test_cwd, double<-cap_sec * 1000.0,
        options.mem_mb, TEST_REPORT_LIMIT,
    )
    defer: capture.release()
    var label = string.String.create()
    defer: label.release()
    label.append("# test ")
    label.append(rel)
    append_capture_to_stage(
        ref_of(stage), ref_of(capture), label.as_str(),
        target.path_root.as_str(), temp_marker,
    )
    if capture.cancelled:
        return "cancelled"
    if not capture.started:
        add_stage_reason(ref_of(stage), "tool-unavailable", "cannot start the test child process")
        return "blocked"
    if capture.timed_out:
        stage.test_timed_out += if expected > 0: expected else: 1
        add_stage_reason(ref_of(stage), "stage-timeout", "test child exceeded the verification time limit")
        stage.diagnostics.push(output_mod.create_diagnostic(
            rel, 1, 1, 0, "error", "verify/test-timeout", "test runner timed out",
        ))
        return "timed-out"
    var tap = tap_mod.parse_tap(if capture.report_truncated: "" else: capture.report_stdout.as_str())
    defer: tap.release()
    if not capture.report_truncated:
        stage.test_reported += tap.reported
        stage.test_executed += tap.executed
        stage.test_passed += tap.passed
        stage.test_failed += tap.failed
        stage.test_timed_out += tap.timed_out
        stage.test_skipped += tap.skipped
    if capture.term_signal != 0:
        add_stage_reason(ref_of(stage), "child-signal", "test child terminated by a signal")
        stage.diagnostics.push(output_mod.create_diagnostic(
            rel, 1, 1, 0, "error", "verify/test-signal", "test runner was terminated by a signal",
        ))
        return "failed"
    if capture.exit_code != 0:
        if capture.report_truncated:
            add_runner_validation_failure(
                ref_of(stage), rel, "test-report-too-large",
                "test report exceeded the verification parse budget",
            )
        else if tap.failed > 0:
            if tap.timed_out > 0:
                add_stage_reason(ref_of(stage), "stage-timeout", "one or more tests timed out")
            if tap.failed > tap.timed_out:
                add_stage_reason(ref_of(stage), "tests-failed", "one or more tests failed")
            append_tap_failures(
                ref_of(stage), ref_of(facts), rel, tap.rows, is_fixture,
                target.path_root.as_str(), temp_marker,
            )
            if tap.timed_out == tap.failed:
                return "timed-out"
            return "failed"
        var message_source = if capture.stderr.len > 0: capture.stderr.as_str() else: capture.stdout.as_str()
        var cleaned = sanitize_host_text(message_source, target.path_root.as_str(), temp_marker)
        defer: cleaned.release()
        add_stage_reason(ref_of(stage), "test-runner-error", "test runner exited nonzero without TAP failures")
        var raw_diag_message = first_line(cleaned.as_str())
        if raw_diag_message.len == 0:
            raw_diag_message = "test runner failed before reporting results"
        var short_message = output_mod.truncate_utf8_with_ellipsis(raw_diag_message, 512)
        defer: short_message.release()
        stage.diagnostics.push(output_mod.create_diagnostic(
            rel, 1, 1, 0, "error", "verify/test-runner-error", short_message.as_str(),
        ))
        return "failed"
    if capture.report_truncated:
        add_runner_validation_failure(
            ref_of(stage), rel, "test-report-too-large",
            "test report exceeded the verification parse budget",
        )
        return "failed"
    if not tap.valid:
        add_runner_validation_failure(
            ref_of(stage), rel, tap.error_code, tap.error_message.as_str(),
        )
        return "failed"
    if tap.failed > 0:
        if tap.timed_out > 0:
            add_stage_reason(ref_of(stage), "stage-timeout", "one or more tests timed out")
        if tap.failed > tap.timed_out:
            add_stage_reason(ref_of(stage), "tests-failed", "one or more tests failed")
        append_tap_failures(
            ref_of(stage), ref_of(facts), rel, tap.rows, is_fixture,
            target.path_root.as_str(), temp_marker,
        )
        if tap.timed_out == tap.failed:
            return "timed-out"
        return "failed"
    var coverage = tap_mod.check_tap_coverage(ref_of(tap), ref_of(expected_names))
    defer: coverage.release()
    if not coverage.ok:
        add_runner_validation_failure(
            ref_of(stage), rel, coverage.code, coverage.message.as_str(),
        )
        return "failed"
    return ""


function run_test_stage(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    target: ref[project_mod.Target],
    options: ref[VerifyOptions],
    runner_files: vec.Vec[string.String],
    required: bool,
    full_scope: bool,
    temp_marker: str,
    test_cwd: str,
) -> VerifyStage:
    var stage = make_stage("test", target.target_label.as_str(), required)
    let discovered = count_discovered_cases(ref_of(snapshot), ref_of(facts))
    stage.test_discovered = discovered
    if options.mode == "quick":
        stage.status = "skipped"
        add_stage_reason(ref_of(stage), "not-requested-quick", "quick verification does not execute tests")
        set_stage_summary(ref_of(stage), "tests skipped (quick mode)")
        return stage
    if runner_files.len() == 0:
        stage.status = "skipped"
        if full_scope or options.mode == "full":
            add_stage_reason(
                ref_of(stage), "no-tests-discovered", "no @[test] functions or expect-error fixtures were discovered"
            )
            set_stage_summary(ref_of(stage), "0 tests discovered")
        else:
            add_stage_reason(ref_of(stage), "no-affected-tests", "no test files were affected by the change set")
            set_stage_summary(ref_of(stage), "tests skipped (no affected tests)")
        return stage
    if target.platform == resolver.Platform.android:
        stage.status = "blocked"
        add_stage_reason(ref_of(stage), "unsupported-platform", "mtc test does not support --platform android")
        set_stage_summary(ref_of(stage), "tests blocked: unsupported execution target")
        return stage
    var self_bin = self_executable()
    defer: self_bin.release()
    var selected_functions: ptr_uint = 0
    var ri: ptr_uint = 0
    while ri < runner_files.len():
        let item = runner_files.get(ri) else:
            break
        let rel = unsafe: read(item).as_str()
        ri += 1
        add_owned_unique(ref_of(stage.inputs), rel)
        selected_functions += expected_runner_count(ref_of(snapshot), ref_of(facts), rel)
    stage.test_selected = selected_functions
    var any_failed = false
    var any_timed_out = false
    var any_cancelled = false
    var blocked = false
    ri = 0
    while ri < runner_files.len():
        let item = runner_files.get(ri) else:
            break
        let rel = unsafe: read(item).as_str()
        ri += 1
        if runner_mod.interrupt_requested():
            any_cancelled = true
            break
        let outcome = run_one_test_runner(
            ref_of(stage), ref_of(snapshot), ref_of(facts), ref_of(target),
            ref_of(options), self_bin.as_str(), rel, temp_marker, test_cwd,
        )
        if outcome == "blocked":
            blocked = true
            break
        else if outcome == "cancelled":
            any_cancelled = true
            break
        else if outcome == "timed-out":
            any_timed_out = true
        else if outcome == "failed":
            any_failed = true
    if blocked:
        stage.status = "blocked"
    else if any_cancelled:
        stage.status = "cancelled"
        add_stage_reason(ref_of(stage), "cancelled", "verification was interrupted during tests")
    else if any_failed:
        stage.status = "failed"
    else if any_timed_out:
        stage.status = "timed-out"
    else:
        stage.status = "passed"
    if stage.status == "passed" and stage.required and stage.test_executed == 0:
        stage.status = "failed"
        if stage.test_skipped > 0:
            add_runner_validation_failure(
                ref_of(stage), first_owned_string(stage.inputs), "all-tests-skipped",
                "all selected test rows were skipped",
            )
        else:
            add_runner_validation_failure(
                ref_of(stage), first_owned_string(stage.inputs), "no-executed-tests",
                "no selected test rows were executed",
            )
    var summary = string.String.create()
    defer: summary.release()
    summary.append("discovered ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_discovered)
    summary.append(", selected ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_selected)
    summary.append(", executed ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_executed)
    summary.append(", passed ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_passed)
    summary.append(", failed ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_failed)
    summary.append(", skipped ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_skipped)
    summary.append(", timed_out ")
    fmt.append_ptr_uint(ref_of(summary), stage.test_timed_out)
    set_stage_summary(ref_of(stage), summary.as_str())
    return stage


function full_runner_files(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[symbols.FactSet],
    output: ref[vec.Vec[string.String]],
) -> void:
    var index: ptr_uint = 0
    while index < snapshot.project_files.len():
        let item = snapshot.project_files.get(index) else:
            break
        let pf = unsafe: read(item)
        index += 1
        if not pf.path_rel.as_str().ends_with(".mt"):
            continue
        var should_include = pf.is_expect_error
        if not should_include:
            should_include = count_tests_at_path(ref_of(facts), pf.path_rel.as_str()) > 0
        if should_include:
            output.push(string.String.from_str(pf.path_rel.as_str()))


function clone_owned_strings(source: ref[vec.Vec[string.String]], output: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < source.len():
        let item = source.get(index) else:
            break
        output.push(string.String.from_str(unsafe: read(item).as_str()))
        index += 1


function write_string_list(output: ref[string.String], items: vec.Vec[string.String]) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < items.len():
        if index > 0:
            output.push_byte(44)
        let item = items.get(index) else:
            break
        inspect_json.value_string(output, unsafe: read(item).as_str())
        index += 1
    output.push_byte(93)


function write_reason_code_list(output: ref[string.String], reasons: vec.Vec[string.String]) -> void:
    output.push_byte(91)
    var emitted: ptr_uint = 0
    var index: ptr_uint = 0
    while index < reasons.len():
        let item = reasons.get(index) else:
            break
        let text = unsafe: read(item).as_str()
        var colon = text.len
        var scan: ptr_uint = 0
        while scan < text.len:
            if text.byte_at(scan) == 58:
                colon = scan
                break
            scan += 1
        if emitted > 0:
            output.push_byte(44)
        inspect_json.value_string(output, text.slice(0, colon))
        emitted += 1
        index += 1
    output.push_byte(93)


function write_stage_json(output: ref[string.String], stage: VerifyStage) -> void:
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", stage.name.as_str())
    inspect_json.key_string(output, ref_of(first), "status", stage.status)
    inspect_json.key_bool(output, ref_of(first), "required", stage.required)
    inspect_json.key_string(output, ref_of(first), "target", stage.target.as_str())
    inspect_json.key(ref_of(output), ref_of(first), "selected_inputs")
    write_string_list(output, stage.inputs)
    inspect_json.key_string(output, ref_of(first), "summary", stage.summary.as_str())
    inspect_json.key(ref_of(output), ref_of(first), "reason_codes")
    write_reason_code_list(output, stage.reason_codes)
    inspect_json.key(ref_of(output), ref_of(first), "reasons")
    write_string_list(output, stage.reasons)
    inspect_json.key(ref_of(output), ref_of(first), "diagnostics")
    output_mod.write_diagnostics_array(output, stage.diagnostics)
    if stage.name.as_str().equal("test"):
        inspect_json.key(ref_of(output), ref_of(first), "tests")
        output.push_byte(123)
        var tf = true
        inspect_json.key_int(ref_of(output), ref_of(tf), "discovered", int<-stage.test_discovered)
        inspect_json.key_int(ref_of(output), ref_of(tf), "selected", int<-stage.test_selected)
        inspect_json.key_int(ref_of(output), ref_of(tf), "reported", int<-stage.test_reported)
        inspect_json.key_int(ref_of(output), ref_of(tf), "executed", int<-stage.test_executed)
        inspect_json.key_int(ref_of(output), ref_of(tf), "passed", int<-stage.test_passed)
        inspect_json.key_int(ref_of(output), ref_of(tf), "failed", int<-stage.test_failed)
        inspect_json.key_int(ref_of(output), ref_of(tf), "skipped", int<-stage.test_skipped)
        inspect_json.key_int(ref_of(output), ref_of(tf), "timed_out", int<-stage.test_timed_out)
        output.push_byte(125)
    inspect_json.key_bool(output, ref_of(first), "output_truncated", stage.output_truncated)
    inspect_json.key_string(output, ref_of(first), "output", stage.output.as_str())
    output.push_byte(125)


function render_verify_json(
    report: ref[VerifyReport],
    snapshot: ref[snapshot_mod.Snapshot],
) -> string.String:
    var output = string.String.create()
    output_mod.begin_document(ref_of(output), VERIFY_SCHEMA, report.ok, report.complete, snapshot)
    output.push_byte(44)
    var first = true
    inspect_json.key_string(ref_of(output), ref_of(first), "mode", report.mode)
    var requested_text = "full project scope and discovered tests"
    if report.mode == "quick":
        requested_text = "quick checks only"
    else if report.mode == "changed":
        requested_text = "changed files and affected builds/tests"
    inspect_json.key_string(
        ref_of(output), ref_of(first), "requested_scope", requested_text,
    )
    var actual_scope_text = string.String.create()
    defer: actual_scope_text.release()
    if report.mode == "quick":
        actual_scope_text.append("project quick checks (format, check, lint)")
    else if report.mode == "full":
        actual_scope_text.append("full project scope and all discovered test files for the selected target")
    else:
        match report.impact:
            Option.some as impact_wrap:
                let impact_report = impact_wrap.value
                if impact_report.fallback_required:
                    actual_scope_text.append("full project fallback (")
                    var fi: ptr_uint = 0
                    while fi < impact_report.fallback_reasons.len():
                        if fi > 0:
                            actual_scope_text.append("; ")
                        let reason_ptr = impact_report.fallback_reasons.get(fi) else:
                            break
                        actual_scope_text.append(unsafe: read(reason_ptr).as_str())
                        fi += 1
                    actual_scope_text.append(")")
                else:
                    actual_scope_text.append("selective changed-file and affected-test scope")
            Option.none:
                actual_scope_text.append("changed-file scope")
    inspect_json.key_string(ref_of(output), ref_of(first), "actual_scope", actual_scope_text.as_str())
    inspect_json.key_bool(ref_of(output), ref_of(first), "all_required_stages_succeeded", report.ok)
    inspect_json.key(ref_of(output), ref_of(first), "selection")
    output.push_byte(123)
    var sel_first = true
    match report.impact:
        Option.some as impact_wrap:
            let impact_report = impact_wrap.value
            inspect_json.key_string(
                ref_of(output), ref_of(sel_first), "mode",
                if impact_report.fallback_required: "full" else: "selective",
            )
            inspect_json.key_bool(
                ref_of(output), ref_of(sel_first), "fallback_required", impact_report.fallback_required
            )
            inspect_json.key_bool(ref_of(output), ref_of(sel_first), "has_changes", impact_report.has_changes)
            inspect_json.key(ref_of(output), ref_of(sel_first), "reason_codes")
            write_reason_code_list(ref_of(output), impact_report.fallback_reasons)
            inspect_json.key(ref_of(output), ref_of(sel_first), "reasons")
            write_string_list(ref_of(output), impact_report.fallback_reasons)
            inspect_json.key_int(ref_of(output), ref_of(sel_first), "changed_symbols", int<-impact_report.changes.len())
            inspect_json.key_int(
                ref_of(output), ref_of(sel_first), "selected_test_files", int<-impact_report.selected_test_files
            )
            inspect_json.key_int(
                ref_of(output), ref_of(sel_first), "full_test_files", int<-impact_report.full_test_files
            )
            inspect_json.key(ref_of(output), ref_of(sel_first), "affected_files")
            write_string_list(ref_of(output), impact_report.affected_files)
        Option.none:
            var sel_mode = "full"
            var sel_fallback = false
            var sel_has_changes = true
            var sel_reason_code = "full-requested"
            var sel_reason_text = "full verification covers the declared project scope and all discovered test files"
            if report.mode == "quick":
                sel_mode = "quick"
                sel_has_changes = false
                sel_reason_code = "quick-requested"
                sel_reason_text = "quick verification runs read-only format, check and lint only"
            else if report.mode == "changed":
                sel_mode = "full"
                sel_fallback = true
                sel_reason_code = "impact-unavailable"
                sel_reason_text = "semantic analysis failed before change impact could be computed"
            inspect_json.key_string(ref_of(output), ref_of(sel_first), "mode", sel_mode)
            inspect_json.key_bool(ref_of(output), ref_of(sel_first), "fallback_required", sel_fallback)
            inspect_json.key_bool(ref_of(output), ref_of(sel_first), "has_changes", sel_has_changes)
            inspect_json.key(ref_of(output), ref_of(sel_first), "reason_codes")
            output.push_byte(91)
            inspect_json.value_string(ref_of(output), sel_reason_code)
            output.push_byte(93)
            inspect_json.key(ref_of(output), ref_of(sel_first), "reasons")
            output.push_byte(91)
            inspect_json.value_string(ref_of(output), sel_reason_text)
            output.push_byte(93)
            inspect_json.key_int(ref_of(output), ref_of(sel_first), "changed_symbols", 0)
            var selected_runner_count: ptr_uint = 0
            var ri: ptr_uint = 0
            while ri < report.stages.len():
                let stage_ptr = report.stages.get(ri) else:
                    break
                let stage = unsafe: read(stage_ptr)
                if stage.name.as_str().equal("test"):
                    selected_runner_count = stage.inputs.len()
                ri += 1
            inspect_json.key_int(ref_of(output), ref_of(sel_first), "selected_test_files", int<-selected_runner_count)
            var full_runner_count = selected_runner_count
            if report.mode == "quick":
                full_runner_count = 0
            inspect_json.key_int(ref_of(output), ref_of(sel_first), "full_test_files", int<-full_runner_count)
            inspect_json.key(ref_of(output), ref_of(sel_first), "affected_files")
            if report.mode == "full" or (report.mode == "changed" and report.stages.len() > 0):
                var file_first = true
                output.push_byte(91)
                var fi: ptr_uint = 0
                while fi < snapshot.project_files.len():
                    let item = snapshot.project_files.get(fi) else:
                        break
                    fi += 1
                    let pf = unsafe: read(item)
                    inspect_json.separator(ref_of(output), ref_of(file_first))
                    inspect_json.value_string(ref_of(output), pf.path_rel.as_str())
                output.push_byte(93)
            else:
                output.push_byte(91)
                output.push_byte(93)
    output.push_byte(125)
    inspect_json.key(ref_of(output), ref_of(first), "stages")
    output.push_byte(91)
    var si: ptr_uint = 0
    while si < report.stages.len():
        if si > 0:
            output.push_byte(44)
        let stage_ptr = report.stages.get(si) else:
            break
        write_stage_json(ref_of(output), unsafe: read(stage_ptr))
        si += 1
    output.push_byte(93)
    inspect_json.key_string(ref_of(output), ref_of(first), "scope_note", report.scope_note.as_str())
    output_mod.close_document_empty(ref_of(output))
    return output


function render_verify_human(report: ref[VerifyReport]) -> string.String:
    var doc_out = string.String.create()
    doc_out.append("verify ")
    doc_out.append(report.mode)
    doc_out.append(": ")
    doc_out.append(if report.ok: "ok" else: "failed")
    doc_out.append(if report.complete: " (complete)" else: " (incomplete)")
    doc_out.push_byte(10)
    var si: ptr_uint = 0
    while si < report.stages.len():
        let stage_ptr = report.stages.get(si) else:
            break
        let stage = unsafe: read(stage_ptr)
        si += 1
        doc_out.append("  ")
        doc_out.append(stage.name.as_str())
        doc_out.append(": ")
        doc_out.append(stage.status)
        doc_out.append(" — ")
        doc_out.append(stage.summary.as_str())
        if not stage.required and stage.status == "skipped":
            doc_out.append(" (not required)")
        doc_out.push_byte(10)
        var ri: ptr_uint = 0
        while ri < stage.reasons.len():
            let reason_ptr = stage.reasons.get(ri) else:
                break
            doc_out.append("    ")
            doc_out.append(unsafe: read(reason_ptr).as_str())
            doc_out.push_byte(10)
            ri += 1
        var di: ptr_uint = 0
        while di < stage.diagnostics.len():
            let diag_ptr = stage.diagnostics.get(di) else:
                break
            let diag = unsafe: read(diag_ptr)
            di += 1
            doc_out.append("    ")
            doc_out.append(diag.path.as_str())
            doc_out.push_byte(58)
            fmt.append_ptr_uint(ref_of(doc_out), diag.line)
            doc_out.push_byte(58)
            fmt.append_ptr_uint(ref_of(doc_out), diag.column)
            doc_out.append(" ")
            doc_out.append(diag.severity.as_str())
            doc_out.append("[")
            doc_out.append(diag.code.as_str())
            doc_out.append("]: ")
            doc_out.append(diag.message.as_str())
            doc_out.push_byte(10)
    return doc_out


public function emit_verify_bare_failure(
    json_mode: bool,
    target_label: str,
    code: str,
    message: str,
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_bare_failure_document(
            ref_of(output), VERIFY_SCHEMA, target_label, code, message,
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


function emit_verify_preflight_diagnostics(
    json_mode: bool,
    snapshot: ref[snapshot_mod.Snapshot],
    diagnostics: vec.Vec[output_mod.Diagnostic],
) -> int:
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.begin_document(ref_of(output), VERIFY_SCHEMA, false, false, ref_of(snapshot))
        output_mod.close_document(ref_of(output), diagnostics)
        output_mod.print_json_line(output.as_str())
        return 1
    var index: ptr_uint = 0
    while index < diagnostics.len():
        let diag_ptr = diagnostics.get(index) else:
            break
        let diag = unsafe: read(diag_ptr)
        index += 1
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
    return 1


function blocked_test_stage(
    snapshot: ref[snapshot_mod.Snapshot],
    target: ref[project_mod.Target],
    facts: ref[symbols.FactSet],
    required: bool,
    build_status: str,
) -> VerifyStage:
    var test_stage = make_stage("test", target.target_label.as_str(), required)
    test_stage.status = "blocked"
    test_stage.test_discovered = count_discovered_cases(ref_of(snapshot), ref_of(facts))
    if build_status == "cancelled":
        test_stage.status = "cancelled"
        add_stage_reason(ref_of(test_stage), "cancelled", "build stage was cancelled")
        set_stage_summary(ref_of(test_stage), "tests cancelled by build interruption")
        return test_stage
    if build_status == "timed-out":
        add_stage_reason(ref_of(test_stage), "stage-timeout", "build stage timed out")
    else if build_status == "blocked":
        add_stage_reason(ref_of(test_stage), "build-blocked", "build stage was blocked")
    else:
        add_stage_reason(ref_of(test_stage), "build-failed", "build stage did not pass")
    set_stage_summary(ref_of(test_stage), "tests blocked by build failure")
    return test_stage


function verify_stale_failure(json_mode: bool, snapshot: ref[snapshot_mod.Snapshot]) -> int:
    let message = "source files changed while verifying the snapshot; rerun verification"
    if json_mode:
        var output = string.String.create()
        defer: output.release()
        output_mod.write_snapshot_failure_document(
            ref_of(output), VERIFY_SCHEMA, snapshot, "verify/stale-snapshot", message,
        )
        output_mod.print_json_line(output.as_str())
        return 1
    main.eprint_line("error[verify/stale-snapshot]: source files changed while verifying; rerun verification")
    return 1


public function run_verify(
    target: ref[project_mod.Target],
    options: ref[VerifyOptions],
) -> int:
    runner_mod.install_interrupt_handler()
    var temp_root = string.String.create()
    var previous_tmpdir = string.String.create()
    var has_temp_root = false
    var had_previous_tmpdir = false
    match fs.create_temporary_directory_in_system_temp("mtc-verify-run-"):
        Result.success as created:
            temp_root.release()
            temp_root = created.value
            has_temp_root = true
            match env.get("TMPDIR"):
                Option.some as previous:
                    previous_tmpdir.append(previous.value)
                    had_previous_tmpdir = true
                Option.none:
                    pass
            let _ = env.set("TMPDIR", temp_root.as_str(), 1)
        Result.failure as create_failure:
            var create_error = create_failure.error
            create_error.release()
    defer:
        if has_temp_root:
            if had_previous_tmpdir:
                let _ = env.set("TMPDIR", previous_tmpdir.as_str(), 1)
            else:
                let _ = env.remove("TMPDIR")
            match fs.remove_tree(temp_root.as_str()):
                Result.success:
                    pass
                Result.failure as remove_failure:
                    var remove_error = remove_failure.error
                    remove_error.release()
        temp_root.release()
        previous_tmpdir.release()
    var test_cwd = string.String.create()
    defer: test_cwd.release()
    match fs.current_directory():
        Result.success as cwd_payload:
            test_cwd.release()
            test_cwd = cwd_payload.value
        Result.failure:
            test_cwd.append(target.path_root.as_str())

    var snapshot_opt: Option[snapshot_mod.Snapshot] = Option[snapshot_mod.Snapshot].none
    var attempts: ptr_uint = 0
    while attempts < 2:
        attempts += 1
        var snap = snapshot_mod.open_snapshot(ref_of(target))
        if snap.is_fresh():
            snapshot_opt = Option[snapshot_mod.Snapshot].some(value = snap)
            break
        snap.release()
    var snapshot = snapshot_opt else:
        return emit_verify_bare_failure(
            options.json_mode, target.target_label.as_str(), "verify/stale-snapshot",
            "source files changed while reading the snapshot",
        )
    defer: snapshot.release()

    var report = VerifyReport(
        mode = options.mode,
        complete = false,
        ok = false,
        stages = vec.Vec[VerifyStage].create(),
        impact = Option[impact_mod.ImpactReport].none,
        scope_note = string.String.from_str(
            "Full verification covers the declared project scope and discovered tests for the selected target; it does not imply every dependency, consumer, configuration or other target was exercised.",
        ),
    )
    defer: report.release()

    var quick_runner_files = vec.Vec[string.String].create()
    defer: release_owned_strings(ref_of(quick_runner_files))
    var current_facts_opt: Option[symbols.FactSet] = Option[symbols.FactSet].none

    if options.mode == "changed":
        var revision_text = options.since
        if revision_text.len == 0:
            revision_text = "HEAD"
        var base_checkout = impact_git.prepare_base_checkout(ref_of(target), revision_text) else as error:
            defer: error.release()
            var diag_code = "impact/base-error"
            let err_text = error.as_str()
            if err_text.contains_substring("invalid base revision"):
                diag_code = "impact/invalid-base"
            else if err_text.contains_substring("not inside a Git repository"):
                diag_code = "impact/not-a-git-repository"
            else if err_text.contains_substring("git is unavailable"):
                diag_code = "impact/tool-unavailable"
            else if err_text.contains_substring("git discovery failed"):
                diag_code = "impact/git-discovery-failed"
            return emit_verify_bare_failure(
                options.json_mode, target.target_label.as_str(), diag_code, err_text,
            )
        defer: base_checkout.release()
        var base_operand = Option[str].some(value = base_checkout.base_root.as_str())
        var base_target = project_mod.resolve_target(
            base_operand, options.include_paths, target.platform, true, false, false,
        ) else as error:
            defer: error.release()
            return emit_verify_bare_failure(
                options.json_mode, target.target_label.as_str(), "impact/base-target-error", error.as_str(),
            )
        defer: base_target.release()
        var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
        defer: base_snapshot.release()
        if not base_snapshot.is_fresh():
            return emit_verify_bare_failure(
                options.json_mode, target.target_label.as_str(), "impact/stale-snapshot",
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
            return emit_verify_preflight_diagnostics(
                options.json_mode, ref_of(snapshot), diagnostics,
            )
        if snapshot.has_errors():
            var format_stage = run_format_stage(ref_of(snapshot), ref_of(target))
            report.stages.push(format_stage)
            var check_stage = run_check_stage(ref_of(snapshot), ref_of(target), options.werror)
            report.stages.push(check_stage)
            var lint_stage = run_lint_stage(ref_of(snapshot), ref_of(target), options.werror)
            report.stages.push(lint_stage)
            var build_stage = make_stage("build", target.target_label.as_str(), true)
            build_stage.status = "blocked"
            add_stage_reason(ref_of(build_stage), "quick-checks-failed", "semantic analysis failed")
            set_stage_summary(ref_of(build_stage), "build blocked by check failure")
            report.stages.push(build_stage)
            var test_stage = make_stage("test", target.target_label.as_str(), true)
            test_stage.status = "blocked"
            add_stage_reason(ref_of(test_stage), "quick-checks-failed", "semantic analysis failed")
            set_stage_summary(ref_of(test_stage), "tests blocked by check failure")
            report.stages.push(test_stage)
            report.ok = false
            report.complete = false
            if not snapshot.is_fresh():
                return verify_stale_failure(options.json_mode, ref_of(snapshot))
            if options.json_mode:
                var rendered = render_verify_json(ref_of(report), ref_of(snapshot))
                defer: rendered.release()
                output_mod.print_json_line(rendered.as_str())
            else:
                var rendered = render_verify_human(ref_of(report))
                defer: rendered.release()
                output_mod.print_text_line(rendered.as_str())
            return 1
        var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
        defer: base_facts.release()
        var current_facts = facts_mod.build_facts(ref_of(snapshot))
        if not snapshot.is_fresh():
            current_facts.release()
            return verify_stale_failure(options.json_mode, ref_of(snapshot))
        let analyzed = impact_mod.analyze_revision_impact(
            ref_of(base_checkout), ref_of(base_snapshot), ref_of(base_facts),
            ref_of(snapshot), ref_of(current_facts),
        )
        report.impact = Option[impact_mod.ImpactReport].some(value = analyzed)
        if not snapshot.is_fresh():
            current_facts.release()
            return verify_stale_failure(options.json_mode, ref_of(snapshot))
        match report.impact:
            Option.some as impact_ref:
                clone_owned_strings(ref_of(impact_ref.value.runner_files), ref_of(quick_runner_files))
            Option.none:
                pass
        current_facts_opt = Option[symbols.FactSet].some(value = current_facts)

    if snapshot.has_errors():
        var format_stage = run_format_stage(ref_of(snapshot), ref_of(target))
        report.stages.push(format_stage)
        var check_stage = run_check_stage(ref_of(snapshot), ref_of(target), options.werror)
        report.stages.push(check_stage)
        var lint_stage = run_lint_stage(ref_of(snapshot), ref_of(target), options.werror)
        report.stages.push(lint_stage)
        var build_stage = make_stage("build", target.target_label.as_str(), options.mode != "quick")
        build_stage.status = "blocked"
        add_stage_reason(ref_of(build_stage), "quick-checks-failed", "semantic analysis failed")
        set_stage_summary(ref_of(build_stage), "build blocked by check failure")
        report.stages.push(build_stage)
        var test_stage = make_stage("test", target.target_label.as_str(), options.mode != "quick")
        test_stage.status = "blocked"
        add_stage_reason(ref_of(test_stage), "quick-checks-failed", "semantic analysis failed")
        set_stage_summary(ref_of(test_stage), "tests blocked by check failure")
        report.stages.push(test_stage)
        report.ok = false
        report.complete = false
        if not snapshot.is_fresh():
            return verify_stale_failure(options.json_mode, ref_of(snapshot))
        if options.json_mode:
            var rendered = render_verify_json(ref_of(report), ref_of(snapshot))
            defer: rendered.release()
            output_mod.print_json_line(rendered.as_str())
        else:
            var rendered = render_verify_human(ref_of(report))
            defer: rendered.release()
            output_mod.print_text_line(rendered.as_str())
        return 1

    var facts = match current_facts_opt:
        Option.some as held: held.value
        Option.none: facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()

    var format_stage = run_format_stage(ref_of(snapshot), ref_of(target))
    report.stages.push(format_stage)
    var check_stage = run_check_stage(ref_of(snapshot), ref_of(target), options.werror)
    report.stages.push(check_stage)
    var lint_stage = run_lint_stage(ref_of(snapshot), ref_of(target), options.werror)
    report.stages.push(lint_stage)
    if not snapshot.is_fresh():
        return verify_stale_failure(options.json_mode, ref_of(snapshot))
    var quick_ok = true
    var qsi: ptr_uint = 0
    while qsi < report.stages.len():
        let stage_ptr = report.stages.get(qsi) else:
            break
        if unsafe: read(stage_ptr).status != "passed":
            quick_ok = false
        qsi += 1

    var temp_marker = string.String.create()
    defer: temp_marker.release()
    if options.mode == "quick":
        var build_stage = make_stage("build", target.target_label.as_str(), false)
        build_stage.status = "skipped"
        add_stage_reason(ref_of(build_stage), "not-requested-quick", "quick verification does not build")
        set_stage_summary(ref_of(build_stage), "build skipped (quick mode)")
        report.stages.push(build_stage)
        var test_stage = make_stage("test", target.target_label.as_str(), false)
        test_stage.status = "skipped"
        add_stage_reason(ref_of(test_stage), "not-requested-quick", "quick verification does not execute tests")
        set_stage_summary(ref_of(test_stage), "tests skipped (quick mode)")
        test_stage.test_discovered = count_discovered_cases(ref_of(snapshot), ref_of(facts))
        report.stages.push(test_stage)
    else if not quick_ok:
        var build_stage = make_stage("build", target.target_label.as_str(), true)
        build_stage.status = "blocked"
        add_stage_reason(ref_of(build_stage), "quick-checks-failed", "format, check or lint did not pass")
        set_stage_summary(ref_of(build_stage), "build blocked by quick-check failure")
        report.stages.push(build_stage)
        var test_stage = make_stage("test", target.target_label.as_str(), true)
        test_stage.status = "blocked"
        add_stage_reason(ref_of(test_stage), "quick-checks-failed", "format, check or lint did not pass")
        set_stage_summary(ref_of(test_stage), "tests blocked by quick-check failure")
        test_stage.test_discovered = count_discovered_cases(ref_of(snapshot), ref_of(facts))
        report.stages.push(test_stage)
    else if options.mode == "full":
        var empty_allowed = vec.Vec[string.String].create()
        defer: empty_allowed.release()
        var build_stage = run_build_stage(ref_of(snapshot), ref_of(target), ref_of(options), empty_allowed)
        let build_passed = build_stage.status == "passed"
        let build_status = build_stage.status
        report.stages.push(build_stage)
        if not build_passed:
            var blocked_tests = blocked_test_stage(ref_of(snapshot), ref_of(target), ref_of(facts), true, build_status)
            report.stages.push(blocked_tests)
        else:
            var runner_files = vec.Vec[string.String].create()
            defer: release_owned_strings(ref_of(runner_files))
            full_runner_files(ref_of(snapshot), ref_of(facts), ref_of(runner_files))
            var test_stage = run_test_stage(
                ref_of(snapshot), ref_of(facts), ref_of(target), ref_of(options),
                runner_files, true, true, temp_marker.as_str(), test_cwd.as_str(),
            )
            report.stages.push(test_stage)
    else:
        var decision = ChangedVerifyDecision(
            skip_build_and_tests = false, full_scope = true,
            build_required = true, tests_required = true,
        )
        match report.impact:
            Option.some as impact_ref:
                decision = changed_verify_decision_for(
                    ref_of(impact_ref.value), snapshot.build_inputs.complete,
                )
            Option.none:
                pass
        if decision.skip_build_and_tests:
            var build_stage = make_stage("build", target.target_label.as_str(), false)
            build_stage.status = "skipped"
            add_stage_reason(ref_of(build_stage), "no-changes", "no project changes were detected")
            set_stage_summary(ref_of(build_stage), "build skipped (no changes)")
            report.stages.push(build_stage)
            var test_stage = make_stage("test", target.target_label.as_str(), false)
            test_stage.status = "skipped"
            add_stage_reason(ref_of(test_stage), "no-changes", "no project changes were detected")
            set_stage_summary(ref_of(test_stage), "tests skipped (no changes)")
            test_stage.test_discovered = count_discovered_cases(ref_of(snapshot), ref_of(facts))
            report.stages.push(test_stage)
        else:
            var allowed_build = vec.Vec[string.String].create()
            defer: release_owned_strings(ref_of(allowed_build))
            if not decision.full_scope:
                match report.impact:
                    Option.some as impact_wrap:
                        clone_owned_strings(ref_of(impact_wrap.value.affected_files), ref_of(allowed_build))
                    Option.none:
                        pass
            var build_stage = run_build_stage(
                ref_of(snapshot), ref_of(target), ref_of(options), allowed_build,
            )
            let build_passed = build_stage.status == "passed"
            let build_status = build_stage.status
            report.stages.push(build_stage)
            let test_required = decision.tests_required
            if not build_passed:
                var blocked_tests = blocked_test_stage(
                    ref_of(snapshot), ref_of(target), ref_of(facts), test_required, build_status,
                )
                report.stages.push(blocked_tests)
            else:
                var runner_files = vec.Vec[string.String].create()
                defer: release_owned_strings(ref_of(runner_files))
                if decision.full_scope:
                    full_runner_files(ref_of(snapshot), ref_of(facts), ref_of(runner_files))
                else:
                    clone_owned_strings(ref_of(quick_runner_files), ref_of(runner_files))
                var test_stage = run_test_stage(
                    ref_of(snapshot), ref_of(facts), ref_of(target), ref_of(options),
                    runner_files, test_required, decision.full_scope, temp_marker.as_str(),
                    test_cwd.as_str(),
                )
                report.stages.push(test_stage)
    if not snapshot.is_fresh():
        return verify_stale_failure(options.json_mode, ref_of(snapshot))
    var any_cancelled = false
    var all_required = true
    var si: ptr_uint = 0
    while si < report.stages.len():
        let stage_ptr = report.stages.get(si) else:
            break
        let stage = unsafe: read(stage_ptr)
        si += 1
        if stage.status == "cancelled":
            any_cancelled = true
        if stage.required and stage.status != "passed":
            all_required = false
    if runner_mod.interrupt_requested() and not any_cancelled:
        any_cancelled = true
        all_required = false
        if report.stages.len() > 0:
            let last_ptr = report.stages.get(report.stages.len() - 1) else:
                fatal(c"verify missing final stage")
            unsafe: read(last_ptr).status = "cancelled"
            add_stage_reason(
                unsafe: ref_of(read(last_ptr)), "cancelled",
                "verification was interrupted before completion",
            )
            set_stage_summary(unsafe: ref_of(read(last_ptr)), "cancelled")
    report.ok = all_required
    report.complete = all_required
    if options.json_mode:
        var rendered = render_verify_json(ref_of(report), ref_of(snapshot))
        defer: rendered.release()
        output_mod.print_json_line(rendered.as_str())
    else:
        var rendered = render_verify_human(ref_of(report))
        defer: rendered.release()
        output_mod.print_text_line(rendered.as_str())
    var exit_code = 1
    if any_cancelled:
        exit_code = 130
    else:
        if report.ok:
            exit_code = 0
    return exit_code
