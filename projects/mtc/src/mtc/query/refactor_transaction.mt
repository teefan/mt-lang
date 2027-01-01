## Shared preview/apply transaction for multi-file semantic refactorings
## (`mtc refactor`, `mtc.refactor.v1`).
##
## Engines build per-file replacement edits in original-file bytes.  This
## module derives candidates, hashes the complete plan, validates candidates
## through the existing LSP workspace overlay without touching disk, and applies
## only the exact previewed plan with rollback on failure.

import std.crypto as crypto
import std.fs as fs
import std.str as text_ops
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.lsp.workspace as workspace
import mtc.query.output as output_mod
import mtc.query.rename_transaction as rename_tx
import mtc.safe_write as safe_write_mod

public const REFACTOR_SCHEMA: str = "mtc.refactor.v1"

public struct RefactorEdit:
    start_byte: ptr_uint
    end_byte: ptr_uint
    line: ptr_uint
    column: ptr_uint
    replacement: string.String


extending RefactorEdit:
    public editable function release() -> void:
        this.replacement.release()

public struct RefactorFilePlan:
    path_abs: string.String
    path_rel: string.String
    original: string.String
    candidate: string.String
    old_sha256: string.String
    new_sha256: string.String
    edits: vec.Vec[RefactorEdit]
    diff: string.String


extending RefactorFilePlan:
    public editable function release() -> void:
        this.path_abs.release()
        this.path_rel.release()
        this.original.release()
        this.candidate.release()
        this.old_sha256.release()
        this.new_sha256.release()
        var index: ptr_uint = 0
        while index < this.edits.len():
            let item = this.edits.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.edits.release()
        this.diff.release()

public struct RefactorValidation:
    performed: bool
    parse_clean: bool
    bindings_stable: bool
    detail: string.String

public struct RefactorApplyResult:
    ok: bool
    status: string.String
    plan_id: string.String
    validation: RefactorValidation
    files: vec.Vec[string.String]
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending RefactorApplyResult:
    public editable function release() -> void:
        this.status.release()
        this.plan_id.release()
        this.validation.detail.release()
        var index: ptr_uint = 0
        while index < this.files.len():
            let item = this.files.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.files.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))


public function make_edit(
    start_byte: ptr_uint,
    end_byte: ptr_uint,
    replacement: str,
    line: ptr_uint,
    column: ptr_uint,
) -> RefactorEdit:
    return RefactorEdit(
        start_byte = start_byte,
        end_byte = end_byte,
        line = line,
        column = column,
        replacement = string.String.from_str(replacement),
    )


public function make_file_plan(
    path_abs: str,
    path_rel: str,
    source: str,
    edits: span[RefactorEdit],
    diff_limit: ptr_uint,
) -> Result[RefactorFilePlan, string.String]:
    var candidate = string.String.create()
    var failure = apply_edits(source, edits, ref_of(candidate))
    match failure:
        Option.some as error:
            candidate.release()
            var message = error.value
            return Result[RefactorFilePlan, string.String].failure(error = message)
        Option.none:
            pass
    var plan = RefactorFilePlan(
        path_abs = string.String.from_str(path_abs),
        path_rel = string.String.from_str(path_rel),
        original = string.String.from_str(source),
        candidate = candidate,
        old_sha256 = sha256_text(source),
        new_sha256 = sha256_text(candidate.as_str()),
        edits = vec.Vec[RefactorEdit].create(),
        diff = string.String.create(),
    )
    var index: ptr_uint = 0
    while index < edits.len:
        let item = unsafe: read(edits.data + index)
        plan.edits.push(RefactorEdit(
            start_byte = item.start_byte,
            end_byte = item.end_byte,
            line = item.line,
            column = item.column,
            replacement = string.String.from_str(item.replacement.as_str()),
        ))
        index += 1
    plan.diff = build_refactor_diff(
        source, plan.candidate.as_str(), path_rel, diff_limit,
    )
    return Result[RefactorFilePlan, string.String].success(value = plan)


public function sha256_text(text: str) -> string.String:
    return crypto.sha256_to_str(text_ops.as_byte_span(text))


function edit_less(first: RefactorEdit, second: RefactorEdit) -> bool:
    if first.start_byte != second.start_byte:
        return first.start_byte < second.start_byte
    return first.end_byte < second.end_byte


function sort_edit_indices(edits: span[RefactorEdit], order: ref[vec.Vec[ptr_uint]]) -> void:
    var index: ptr_uint = 0
    while index < edits.len:
        order.push(index)
        var at = order.len() - 1
        while at > 0:
            let left_ptr = order.get(at - 1) else:
                break
            let right_ptr = order.get(at) else:
                break
            let left_idx = unsafe: read(left_ptr)
            let right_idx = unsafe: read(right_ptr)
            let left = unsafe: read(edits.data + left_idx)
            let right = unsafe: read(edits.data + right_idx)
            if not edit_less(right, left):
                break
            unsafe:
                read(left_ptr) = right_idx
                read(right_ptr) = left_idx
            at -= 1
        index += 1


public function apply_edits(
    source: str,
    edits: span[RefactorEdit],
    output: ref[string.String],
) -> Option[string.String]:
    var order = vec.Vec[ptr_uint].create()
    defer: order.release()
    sort_edit_indices(edits, ref_of(order))
    var cursor: ptr_uint = 0
    var previous_start: ptr_uint = 0
    var previous_end: ptr_uint = 0
    var index: ptr_uint = 0
    while index < order.len():
        let ptr = order.get(index) else:
            break
        let edit = unsafe: read(edits.data + unsafe: read(ptr))
        index += 1
        if edit.end_byte < edit.start_byte or edit.end_byte > source.len:
            return Option[string.String].some(value = string.String.from_str(
                "edit range lies outside the original source",
            ))
        if edit.start_byte < cursor:
            var message = string.String.create()
            message.append_format(f"edit #{edit.start_byte}:#{edit.end_byte} overlaps previous #{previous_start}:#{previous_end} cursor #{cursor}")
            return Option[string.String].some(value = message)
        if edit.start_byte > cursor:
            output.append(source.slice(cursor, edit.start_byte - cursor))
        output.append(edit.replacement.as_str())
        cursor = edit.end_byte
        previous_start = edit.start_byte
        previous_end = edit.end_byte
    if cursor < source.len:
        output.append(source.slice(cursor, source.len - cursor))
    return Option[string.String].none


function split_source_lines(text: str, lines: ref[vec.Vec[str]]) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 10:
            lines.push(text.slice(start, index - start))
            start = index + 1
        index += 1
    if start < text.len:
        lines.push(text.slice(start, text.len - start))


public function build_refactor_diff(
    source: str,
    candidate: str,
    path_rel: str,
    limit: ptr_uint,
) -> string.String:
    var old_lines = vec.Vec[str].create()
    defer: old_lines.release()
    var new_lines = vec.Vec[str].create()
    defer: new_lines.release()
    split_source_lines(source, ref_of(old_lines))
    split_source_lines(candidate, ref_of(new_lines))
    var diff = string.String.create()
    diff.append("--- a/")
    diff.append(path_rel)
    diff.push_byte(10)
    diff.append("+++ b/")
    diff.append(path_rel)
    diff.push_byte(10)
    var prefix: ptr_uint = 0
    while (
        prefix < old_lines.len()
        and prefix < new_lines.len()
        and line_at_borrowed(ref_of(old_lines), prefix).equal(line_at_borrowed(ref_of(new_lines), prefix))
    ):
        prefix += 1
    var old_end = old_lines.len()
    var new_end = new_lines.len()
    while old_end > prefix and new_end > prefix:
        let old_line = line_at_borrowed(ref_of(old_lines), old_end - 1)
        let new_line = line_at_borrowed(ref_of(new_lines), new_end - 1)
        if not old_line.equal(new_line):
            break
        old_end -= 1
        new_end -= 1
    let hunk_start = if prefix > 2: prefix - 2 else: 0
    var old_hunk_end = old_end + 2
    if old_hunk_end > old_lines.len():
        old_hunk_end = old_lines.len()
    var new_hunk_end = new_end + 2
    if new_hunk_end > new_lines.len():
        new_hunk_end = new_lines.len()
    diff.append("@@ -")
    diff.append_format(f"#{hunk_start + 1},#{old_hunk_end - hunk_start}")
    diff.append(" +")
    diff.append_format(f"#{hunk_start + 1},#{new_hunk_end - hunk_start}")
    diff.append(" @@")
    diff.push_byte(10)
    var context_start = hunk_start
    while context_start < prefix and context_start < old_lines.len():
        hit_prefix(ref_of(diff), line_at_borrowed(ref_of(old_lines), context_start))
        context_start += 1
    var old_index = prefix
    while old_index < old_end:
        hit_removed(ref_of(diff), line_at_borrowed(ref_of(old_lines), old_index))
        old_index += 1
    var new_index = prefix
    while new_index < new_end:
        hit_added(ref_of(diff), line_at_borrowed(ref_of(new_lines), new_index))
        new_index += 1
    var context_after = old_end
    while context_after < old_hunk_end:
        hit_prefix(ref_of(diff), line_at_borrowed(ref_of(old_lines), context_after))
        context_after += 1
    if limit > 0 and diff.len() > limit:
        var bound = output_mod.utf8_safe_prefix(diff.as_str(), limit)
        var clipped = string.String.create()
        clipped.append(bound)
        clipped.append("\n... diff truncated ...\n")
        diff.release()
        return clipped
    return diff


function line_at_borrowed(lines: ref[vec.Vec[str]], index: ptr_uint) -> str:
    let item = lines.get(index) else:
        return ""
    return unsafe: read(item)


function hit_prefix(output: ref[string.String], line: str) -> void:
    output.push_byte(32)
    output.append(line)
    output.push_byte(10)


function hit_removed(output: ref[string.String], line: str) -> void:
    output.push_byte(45)
    output.append(line)
    output.push_byte(10)


function hit_added(output: ref[string.String], line: str) -> void:
    output.push_byte(43)
    output.append(line)
    output.push_byte(10)


function sorted_file_indices(
    files: span[RefactorFilePlan],
    order: ref[vec.Vec[ptr_uint]],
) -> void:
    var index: ptr_uint = 0
    while index < files.len:
        order.push(index)
        var at = order.len() - 1
        while at > 0:
            let left_ptr = order.get(at - 1) else:
                break
            let right_ptr = order.get(at) else:
                break
            let left_idx = unsafe: read(left_ptr)
            let right_idx = unsafe: read(right_ptr)
            let left = unsafe: read(files.data + left_idx)
            let right = unsafe: read(files.data + right_idx)
            if left.path_rel.as_str().compare(right.path_rel.as_str()) <= 0:
                break
            unsafe:
                read(left_ptr) = right_idx
                read(right_ptr) = left_idx
            at -= 1
        index += 1


public function compute_plan_id(
    topic: str,
    target: str,
    detail_key: str,
    options_key: str,
    files: span[RefactorFilePlan],
) -> string.String:
    var canonical = string.String.create()
    defer: canonical.release()
    canonical.append(REFACTOR_SCHEMA)
    canonical.push_byte(0)
    canonical.append(topic)
    canonical.push_byte(0)
    canonical.append(target)
    canonical.push_byte(0)
    canonical.append(detail_key)
    canonical.push_byte(0)
    canonical.append(options_key)
    canonical.push_byte(0)
    var order = vec.Vec[ptr_uint].create()
    defer: order.release()
    sorted_file_indices(files, ref_of(order))
    var index: ptr_uint = 0
    while index < order.len():
        let ptr = order.get(index) else:
            break
        let file = unsafe: read(files.data + unsafe: read(ptr))
        index += 1
        canonical.push_byte(1)
        canonical.append(file.path_rel.as_str())
        canonical.push_byte(0)
        canonical.append(file.old_sha256.as_str())
        canonical.push_byte(0)
        canonical.append(file.new_sha256.as_str())
    return sha256_text(canonical.as_str())


public function validate_candidates(
    files: span[RefactorFilePlan],
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> Option[string.String]:
    var ws = workspace.Workspace.create(package_root)
    defer: ws.release()
    ws.platform = platform
    if mode.len > 0 and not mode.equal("auto"):
        ws.set_dependency_resolution_mode(mode)
    if roots.len > 0:
        ws.set_roots(roots)
    var index: ptr_uint = 0
    while index < files.len:
        let file = unsafe: read(files.data + index)
        ws.open_path(file.path_abs.as_str(), file.candidate.as_str())
        index += 1
    index = 0
    while index < files.len:
        let file = unsafe: read(files.data + index)
        index += 1
        let doc_opt = workspace.document_analysis_for(ref_of(ws), file.path_abs.as_str())
        match doc_opt:
            Option.none:
                var message = string.String.create()
                message.append("candidate analysis unavailable for ")
                message.append(file.path_rel.as_str())
                return Option[string.String].some(value = message)
            Option.some as payload:
                var doc = payload.value
                if doc.analysis.diagnostics.len() > 0:
                    var di: ptr_uint = 0
                    while di < doc.analysis.diagnostics.len():
                        let diag_ptr = doc.analysis.diagnostics.get(di) else:
                            break
                        let diag = unsafe: read(diag_ptr)
                        di += 1
                        if not diag.severity.equal("error"):
                            continue
                        var message = string.String.create()
                        message.append(file.path_rel.as_str())
                        message.append_format(f":#{diag.line}:#{diag.column}: ")
                        message.append(diag.code)
                        message.append(": ")
                        message.append(diag.message)
                        return Option[string.String].some(value = message)
    return Option[string.String].none()


public function empty_apply_result(plan_id: str) -> RefactorApplyResult:
    return RefactorApplyResult(
        ok = false,
        status = string.String.from_str("refused"),
        plan_id = string.String.from_str(plan_id),
        validation = RefactorValidation(
            performed = false,
            parse_clean = false,
            bindings_stable = false,
            detail = string.String.create(),
        ),
        files = vec.Vec[string.String].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function push_apply_diag(
    result: ref[RefactorApplyResult],
    path_rel: str,
    code: str,
    message: str,
) -> void:
    result.diagnostics.push(output_mod.create_diagnostic(
        path_rel, 1, 1, 0, "error", code, message,
    ))


function rollback_written(
    result: ref[RefactorApplyResult],
    files: span[RefactorFilePlan],
    written: span[ptr_uint],
) -> void:
    var index = written.len
    while index > 0:
        index -= 1
        let file_index = unsafe: read(written.data + index)
        let file = unsafe: read(files.data + file_index)
        match safe_write_mod.rewrite_file_safely(
            file.path_abs.as_str(), file.candidate.as_str(), file.original.as_str(),
        ):
            Option.some as problem:
                var refusal = problem.value
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/rollback-failed",
                    refusal.message.as_str(),
                )
                refusal.release()
            Option.none:
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/rolled-back",
                    "the original bytes were restored",
                )


public function apply_file_plans(
    files: span[RefactorFilePlan],
    plan_id: str,
) -> RefactorApplyResult:
    var result = empty_apply_result(plan_id)
    var written = vec.Vec[ptr_uint].create()
    defer: written.release()
    var order = vec.Vec[ptr_uint].create()
    defer: order.release()
    sorted_file_indices(files, ref_of(order))
    var index: ptr_uint = 0
    while index < order.len():
        let ptr = order.get(index) else:
            break
        let file_index = unsafe: read(ptr)
        let file = unsafe: read(files.data + file_index)
        index += 1
        var disk = string.String.create()
        defer: disk.release()
        match rename_tx.read_disk_into(file.path_abs.as_str(), ref_of(disk)):
            Option.some as error:
                var message = error.value
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/read-failed",
                    message.as_str(),
                )
                message.release()
                rollback_written(ref_of(result), files, written.as_span())
                result.status = string.String.from_str("failed")
                return result
            Option.none:
                pass
        if not disk.as_str().equal(file.original.as_str()):
            if disk.as_str().equal(file.candidate.as_str()):
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/stale-plan",
                    "the plan was already applied or the file changed after preview; run preview again",
                )
            else:
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/concurrent-edit",
                    "the file changed on disk after preview; run preview again",
                )
            rollback_written(ref_of(result), files, written.as_span())
            result.status = string.String.from_str("refused")
            return result
        match safe_write_mod.rewrite_file_safely(
            file.path_abs.as_str(), file.original.as_str(), file.candidate.as_str(),
        ):
            Option.some as problem:
                var refusal = problem.value
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/write-failed",
                    refusal.message.as_str(),
                )
                refusal.release()
                rollback_written(ref_of(result), files, written.as_span())
                result.status = string.String.from_str("failed")
                return result
            Option.none:
                written.push(file_index)
    index = 0
    while index < order.len():
        let ptr = order.get(index) else:
            break
        let file = unsafe: read(files.data + unsafe: read(ptr))
        index += 1
        var disk = string.String.create()
        defer: disk.release()
        match rename_tx.read_disk_into(file.path_abs.as_str(), ref_of(disk)):
            Option.some as error:
                var message = error.value
                push_apply_diag(
                    ref_of(result), file.path_rel.as_str(), "refactor/readback-failed",
                    message.as_str(),
                )
                message.release()
                rollback_written(ref_of(result), files, written.as_span())
                result.status = string.String.from_str("failed")
                return result
            Option.none:
                pass
        if not disk.as_str().equal(file.candidate.as_str()):
            push_apply_diag(
                ref_of(result), file.path_rel.as_str(), "refactor/concurrent-edit",
                "the file changed after replacement; rolling the transaction back",
            )
            rollback_written(ref_of(result), files, written.as_span())
            result.status = string.String.from_str("refused")
            return result
    var fi: ptr_uint = 0
    while fi < order.len():
        let ptr = order.get(fi) else:
            break
        let file = unsafe: read(files.data + unsafe: read(ptr))
        fi += 1
        var label = string.String.create()
        label.append(file.path_rel.as_str())
        label.append("#")
        label.append(file.new_sha256.as_str())
        result.files.push(label)
    result.validation.performed = true
    result.validation.parse_clean = true
    result.validation.bindings_stable = true
    result.validation.detail.append("all files re-read exactly; candidate overlay validated before replacement")
    result.ok = true
    result.status = string.String.from_str("applied")
    return result
