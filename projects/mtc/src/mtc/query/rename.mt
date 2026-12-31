## Semantic rename for ordinary function-local `let`/`var` bindings
## (`mtc rename`, `mtc.rename.v1`).
##
## Binding identity comes from the LSP's scope walk (`mtc.lsp.scope`), refined
## with the lexer's block structure: an occurrence belongs to the innermost
## same-named binding whose block contains it.  A rename is refused whenever
## that line-based identity cannot be proven (a same-named binding declared on
## a line shared with other occurrences, a non-plain declaration in scope, an
## unresolved occurrence inside the target's scope).
##
## Preview is read-only: it hashes the original bytes, validates the new name,
## checks capture in both directions, applies the edits in memory, reanalyzes
## the proposed text and compares mapped bindings, hover types and diagnostics.
## Apply requires the exact previewed plan id and rewrites through the shared
## safe writer only after re-reading and revalidating the same bytes.
import std.crypto as crypto
import std.fs as fs
import std.str as text_ops
import std.string as string
import std.vec as vec
import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk
import mtc.loader.path_resolver as resolver
import mtc.lsp.cursor as cursor
import mtc.lsp.fstring as fstring
import mtc.lsp.navigation as navigation
import mtc.lsp.rename as rename_mod
import mtc.lsp.scope as scope_mod
import mtc.lsp.utils as utils
import mtc.lsp.workspace as workspace
import mtc.parser.ast as ast
import mtc.query.output as output_mod
import mtc.query.rename_snapshot as dep_snapshot
import mtc.query.rename_transaction as rename_tx
import mtc.query.rename_overlay as rename_overlay
import mtc.query.rename_diff as rename_diff
import mtc.query.rename_scope as rename_scope
import mtc.query.binding as binding_query
import mtc.safe_write as safe_write_mod
import mtc.semantic.analyzer as analyzer

public const RENAME_SCHEMA: str = "mtc.rename.v1"

## The preview diff is bounded; the full plan id still covers every edit.
const RENAME_DIFF_LIMIT: ptr_uint = 4096

## One identifier replacement, in original-file bytes (half-open) and 1-based
## source coordinates.
public struct RenameEdit:
    start_byte: ptr_uint
    end_byte: ptr_uint
    line: ptr_uint
    column: ptr_uint

## What the in-memory reanalysis of the proposed bytes proved.
public struct RenameValidation:
    performed: bool
    parse_clean: bool
    bindings_stable: bool
    types_stable: bool
    diagnostics_stable: bool
    detail: string.String


extending RenameValidation:
    public editable function release() -> void:
        this.detail.release()

    public function all_ok() -> bool:
        return this.performed and this.parse_clean and this.bindings_stable and this.types_stable and this.diagnostics_stable

## The complete preview.  `source` is the exact inspected file text, kept so
## apply can build the candidate from the same bytes it validated.
public struct RenamePlan:
    ok: bool
    ## True when the engine refused because the target is a module-level or
    ## cross-document definition the LSP definition-identity rename path owns,
    ## so the transport may retry via identity resolution.  False for local
    ## safety refusals and ambiguous/incomplete analysis, which fail closed.
    identity_retry: bool
    status: str
    path_rel: string.String
    path_abs: string.String
    module_name: string.String
    target_name: string.String
    new_name: string.String
    original_sha256: string.String
    plan_id: string.String
    target_line: ptr_uint
    target_column: ptr_uint
    target_length: ptr_uint
    post_diagnostic_count: ptr_uint
    edits: vec.Vec[RenameEdit]
    diff: string.String
    evidence: vec.Vec[string.String]
    validation: RenameValidation
    diagnostics: vec.Vec[output_mod.Diagnostic]
    source: string.String
    dependency_snapshot: dep_snapshot.DependencySnapshot


## Semantic diagnostics after the proposed edit (set by validation).
extending RenamePlan:
    public editable function release() -> void:
        this.path_rel.release()
        this.path_abs.release()
        this.module_name.release()
        this.target_name.release()
        this.new_name.release()
        this.original_sha256.release()
        this.plan_id.release()
        this.edits.release()
        this.diff.release()
        var index: ptr_uint = 0
        while index < this.evidence.len():
            let item = this.evidence.get(index) else:
                break
            unsafe: read(item).release()
            index += 1
        this.evidence.release()
        this.validation.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))
        this.source.release()
        this.dependency_snapshot.release()

public struct RenameApplyResult:
    ok: bool
    status: str
    plan_id: string.String
    new_sha256: string.String
    validation: RenameValidation
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending RenameApplyResult:
    public editable function release() -> void:
        this.plan_id.release()
        this.new_sha256.release()
        this.validation.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))


## One renamed occurrence plus the hover text it rendered before the edit.
struct RenameSite:
    occurrence: rename_scope.Occurrence
    hover: string.String


function default_validation() -> RenameValidation:
    return RenameValidation(
        performed = false,
        parse_clean = false,
        bindings_stable = false,
        types_stable = false,
        diagnostics_stable = false,
        detail = string.String.create(),
    )


function empty_plan(path_rel: str, line: ptr_uint, column: ptr_uint, new_name: str) -> RenamePlan:
    return RenamePlan(
        ok = false,
        identity_retry = false,
        status = "refused",
        path_rel = string.String.from_str(path_rel),
        path_abs = string.String.create(),
        module_name = string.String.create(),
        target_name = string.String.create(),
        new_name = string.String.from_str(new_name),
        original_sha256 = string.String.create(),
        plan_id = string.String.create(),
        target_line = line,
        target_column = column,
        target_length = 0,
        post_diagnostic_count = 0,
        edits = vec.Vec[RenameEdit].create(),
        diff = string.String.create(),
        evidence = vec.Vec[string.String].create(),
        validation = default_validation(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
        source = string.String.create(),
        dependency_snapshot = dep_snapshot.DependencySnapshot(entries = vec.Vec[dep_snapshot.DependencySnapshotEntry].create()),
    )


function push_diag(plan: ref[RenamePlan], line: ptr_uint, column: ptr_uint, code: str, message: str) -> void:
    plan.diagnostics.push(output_mod.create_diagnostic(plan.path_rel.as_str(), line, column, 0, "error", code, message))


## Every unsuccessful authorization must expose zero actionable edits/plan id.
## Diagnostics and target metadata are preserved for the caller.
function scrub_refused_plan(plan: ref[RenamePlan]) -> void:
    plan.ok = false
    plan.status = "refused"
    plan.plan_id.release()
    plan.plan_id = string.String.create()
    plan.diff.release()
    plan.diff = string.String.create()
    plan.edits.clear()


function refuse(plan: ref[RenamePlan], line: ptr_uint, column: ptr_uint, code: str, message: str) -> void:
    scrub_refused_plan(plan)
    push_diag(plan, line, column, code, message)


function sha256_source(text: str) -> string.String:
    return crypto.sha256_to_str(text_ops.as_byte_span(text))


## True when `text` lexes as exactly one identifier token (keywords lex as
## their own kinds and are therefore rejected).
function valid_identifier(text: str) -> bool:
    if text.len == 0 or text.equal("_") or text.equal("this"):
        return false
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer:
        lex_diags.release()
    var tokens = lexer_mod.lex_reporting(text, ref_of(lex_diags))
    defer:
        tokens.release()
    if lex_diags.len() > 0:
        return false
    var identifiers: ptr_uint = 0
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if (
            token.kind == tk.TokenKind.eof
            or token.kind == tk.TokenKind.newline
            or token.kind == tk.TokenKind.indent
            or token.kind == tk.TokenKind.dedent
        ):
            continue
        if token.kind != tk.TokenKind.identifier:
            return false
        identifiers += 1
    return identifiers == 1


## Every identifier token spelling `name`, including identifiers inside
## `#{...}` format-string interpolations, in source order.
## The ordered protected-name facts of one source: every named-argument label
## (`L:name`) and member-access name (`M:name`), including identifiers inside
## `#{...}` interpolations, in source order and newline-joined.  A correct local
## rename changes none of them; only declaration and ordinary value identifiers
## (which carry no protected role) may change.
function protected_fact_string(source: str, incomplete: ref[bool]) -> string.String:
    var facts = string.String.create()
    var roles = rename_scope.collect_role_map(source)
    defer:
        rename_scope.release_role_map(ref_of(roles))
    read(incomplete) = roles.incomplete
    var index: ptr_uint = 0
    while index < roles.spans.len():
        let span_ptr = roles.spans.get(index) else:
            break
        let special = unsafe: read(span_ptr)
        index += 1
        if special.role == rename_scope.ROLE_LABEL:
            facts.append("L:")
        else:
            facts.append("M:")
        facts.append(source.slice(special.start_byte, special.end_byte - special.start_byte))
        facts.push_byte(10)
    return facts


## Independent before/after semantic-preservation gate.  This is not a second
## edit-overlap check: it compares the protected argument-label and member-name
## facts of the original text against those of the fully re-parsed candidate
## text.  A candidate that retargets a named argument (`g(x = x)` ->
## `g(y = y)`) or a resolved field (`p.x` -> `p.y`) changes those facts and is
## refused even when the result type-checks with no diagnostics.  Facts that
## cannot be shown identical fail closed: the caller must not apply the plan.
public function candidate_semantics_preserved(original: str, candidate: str) -> bool:
    var before_incomplete = false
    var before = protected_fact_string(original, ref_of(before_incomplete))
    defer:
        before.release()
    var after_incomplete = false
    var after = protected_fact_string(candidate, ref_of(after_incomplete))
    defer:
        after.release()
    if before_incomplete or after_incomplete:
        return false
    return before.as_str().equal(after.as_str())


## True when the occurrence is the first token of its line and is followed by
## `:`: a match-arm pattern, a label or another construct whose meaning the
## scope walk does not prove.  Rename refuses instead of guessing.
## Apply the plan's edits (ordered and non-overlapping) to `source`.
public function apply_edits(source: str, edits: span[RenameEdit], new_name: str) -> string.String:
    var result = string.String.create()
    var current: ptr_uint = 0
    var index: ptr_uint = 0
    while index < edits.len:
        let edit = edits[index]
        index += 1
        if edit.start_byte > current:
            result.append(source.slice(current, edit.start_byte - current))
        result.append(new_name)
        current = edit.end_byte
    if current < source.len:
        result.append(source.slice(current, source.len - current))
    return result


## Map an original byte column through whole edits only. Interior positions
## cannot be proved. Keep arithmetic at pointer width even on very long lines.
function map_column_before(
    edits: span[RenameEdit],
    line: ptr_uint,
    column: ptr_uint,
    old_len: ptr_uint,
    new_len: ptr_uint,
    out_col: ref[ptr_uint],
) -> bool:
    var mapped = column
    let max_size: ptr_uint = 0 - 1
    var index: ptr_uint = 0
    while index < edits.len:
        let edit = edits[index]
        index += 1
        if edit.line != line or edit.column >= column:
            continue
        if column - edit.column < old_len:
            return false
        if new_len >= old_len:
            let growth = new_len - old_len
            if growth > max_size - mapped:
                return false
            mapped += growth
        else:
            let reduction = old_len - new_len
            if reduction > mapped:
                return false
            mapped -= reduction
    unsafe: read(out_col) = mapped
    return true


## The declaration edit's index, or none when the declaration token is absent.
function declaration_edit_index(
    edits: span[RenameEdit],
    target_line: ptr_uint,
    target_column: ptr_uint,
) -> Option[ptr_uint]:
    var index: ptr_uint = 0
    while index < edits.len:
        let edit = edits[index]
        if edit.line == target_line and edit.column == target_column:
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


## Canonical plan identity: schema, path, original bytes, target declaration,
## new name, every edit, the normalized analysis options (platform, resolver
## mode, include roots) and the resolved dependency snapshot.  Any semantic
## input change changes the id, so a preview cannot be applied after the
## platform, resolution mode, roots or an imported signature changes.
function compute_plan_id(plan: ref[RenamePlan], options_key: str, snapshot_key: str) -> string.String:
    var canonical = string.String.create()
    defer:
        canonical.release()
    canonical.append(RENAME_SCHEMA)
    canonical.push_byte(10)
    canonical.append("path=")
    canonical.append(plan.path_rel.as_str())
    canonical.push_byte(10)
    canonical.append("original_sha256=")
    canonical.append(plan.original_sha256.as_str())
    canonical.push_byte(10)
    canonical.append("target=")
    canonical.append_format(f"#{plan.target_line}:#{plan.target_column}:")
    canonical.append(plan.target_name.as_str())
    canonical.push_byte(10)
    canonical.append("new_name=")
    canonical.append(plan.new_name.as_str())
    canonical.push_byte(10)
    canonical.append("options=")
    canonical.append(options_key)
    canonical.push_byte(10)
    canonical.append("snapshot=")
    canonical.append(snapshot_key)
    canonical.push_byte(10)
    var index: ptr_uint = 0
    while index < plan.edits.len():
        let edit_ptr = plan.edits.get(index) else:
            break
        let edit = unsafe: read(edit_ptr)
        canonical.append_format(f"edit=#{edit.start_byte}:#{edit.end_byte}")
        canonical.push_byte(10)
        index += 1
    return sha256_source(canonical.as_str())


function is_plan_id_text(text: str) -> bool:
    if text.len != 64:
        return false
    var index: ptr_uint = 0
    while index < text.len:
        let byte_value = text.byte_at(index)
        let digit = byte_value >= 48 and byte_value <= 57
        let lower = byte_value >= 97 and byte_value <= 102
        if not digit and not lower:
            return false
        index += 1
    return true


## Insert the edit in source order, rejecting empty, overlapping or unordered
## ranges (a partial reference set must never reach the writer).
function push_edit(edits: ref[vec.Vec[RenameEdit]], occ: rename_scope.Occurrence) -> bool:
    if occ.end_byte <= occ.start_byte:
        return false
    if edits.len() > 0:
        let last_ptr = edits.get(edits.len() - 1) else:
            return false
        let last = unsafe: read(last_ptr)
        if occ.start_byte < last.end_byte:
            return false
    edits.push(RenameEdit(start_byte = occ.start_byte, end_byte = occ.end_byte, line = occ.line, column = occ.column))
    return true


function release_sites(sites: ref[vec.Vec[RenameSite]]) -> void:
    var index: ptr_uint = 0
    while index < sites.len():
        let item = sites.get(index) else:
            break
        unsafe: read(item).hover.release()
        index += 1
    sites.release()


## Replace whole identifier words `from_name` with `to_name` in a hover text.
function replace_words(text: str, from_name: str, to_name: str) -> string.String:
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < text.len:
        if (
            index + from_name.len <= text.len
            and rename_scope.bytes_match_at(text, index, from_name)
            and (index == 0 or not rename_scope.is_name_byte(text.byte_at(index - 1)))
            and (index + from_name.len == text.len or not rename_scope.is_name_byte(text.byte_at(index + from_name.len)))
        ):
            result.append(to_name)
            index += from_name.len
            continue
        result.push_byte(text.byte_at(index))
        index += 1
    return result


## The unique binding site with this name, declaration line and column.
function unique_site(
    sites: span[rename_scope.BindingSite],
    name: str,
    line: ptr_uint,
    column: ptr_uint,
) -> Option[ptr_uint]:
    var found: ptr_uint = 0
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < sites.len:
        let site = sites[index]
        if site.name.equal(name) and site.line == line and site.decl_column == column:
            found = index
            count += 1
        index += 1
    if count != 1:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = found)


## Every renamed occurrence resolves to the renamed declaration in the
## proposed text.
function mapped_bindings_ok(
    candidate: str,
    ast_file: ast.SourceFile,
    edits: span[RenameEdit],
    target_line: ptr_uint,
    expected_column: ptr_uint,
    new_name: str,
    old_len: ptr_uint,
    new_len: ptr_uint,
    target_name: str,
) -> bool:
    var map = rename_scope.build_block_map(candidate)
    defer:
        rename_scope.release_block_map(ref_of(map))
    var sites = rename_scope.build_binding_sites(candidate, ast_file, ref_of(map))
    defer:
        sites.release()
    let target_opt = unique_site(sites.as_span(), new_name, target_line, expected_column)
    if target_opt.is_none():
        return false
    let target_index = target_opt.unwrap()
    var index: ptr_uint = 0
    while index < edits.len:
        let edit = edits[index]
        var column: ptr_uint = 0
        if not map_column_before(edits, edit.line, edit.column, old_len, new_len, ref_of(column)):
            return false
        match rename_scope.effective_binding(sites.as_span(), new_name, edit.line, column):
            Option.some as found:
                if found.value != target_index:
                    return false
            Option.none:
                return false
        index += 1
    # Reference completeness for UNEDITED sites.  The edited-site loop above
    # proves every applied edit still resolves to the renamed declaration; it
    # cannot see a use the traversal missed.  After the inner declaration is
    # renamed, a leftover ordinary old-name reference inside its scope that
    # resolves to an OUTER (earlier-line) same-name binding has silently
    # rebound outward — exactly the nested interpolated-string failure.  Refuse
    # that candidate.  A genuine inner shadow namesake resolves to a later-line
    # declaration and is deliberately left unchanged, so it is not flagged.
    let target_ptr = sites.get(target_index) else:
        return false
    let target_site = unsafe: read(target_ptr)
    let target_end = target_site.end_line
    var leftover_hit = false
    var leftover = rename_scope.collect_occurrences(candidate, target_name, ref_of(leftover_hit))
    defer:
        leftover.release()
    var leftover_roles = rename_scope.collect_role_map(candidate)
    defer:
        rename_scope.release_role_map(ref_of(leftover_roles))
    if leftover_hit or leftover_roles.incomplete:
        return false
    var li: ptr_uint = 0
    while li < leftover.len():
        let lo_ptr = leftover.get(li) else:
            break
        let lo = unsafe: read(lo_ptr)
        li += 1
        if lo.line < target_line or lo.line > target_end:
            continue
        if rename_scope.role_at(leftover_roles.spans.as_span(), lo.start_byte, lo.end_byte) != 0:
            continue
        match rename_scope.effective_binding(sites.as_span(), target_name, lo.line, lo.column):
            Option.some as bound_index:
                let bound_ptr = sites.get(bound_index.value) else:
                    continue
                let bound_site = unsafe: read(bound_ptr)
                if bound_site.line < target_line:
                    return false
            Option.none:
                pass
    return true


## The renamed declaration keeps the same rendered hover (type/signature),
## with the new name normalized back to the old one.  The declaration is the
## authoritative type site: mapped bindings already prove every use still
## resolves to it, and hover at a use can depend on AST scope approximations
## that the rename does not change.
function mapped_types_ok(
    ws: ref[workspace.Workspace],
    path_abs: str,
    candidate: str,
    decl_line: ptr_uint,
    decl_column: ptr_uint,
    before_hover: str,
    target_name: str,
    new_name: str,
) -> bool:
    let hover_opt = navigation.binding_hover_at(ws, path_abs, candidate, decl_line - 1, decl_column - 1)
    match hover_opt:
        Option.some as hover:
            var normalized = replace_words(hover.value.as_str(), new_name, target_name)
            let same = normalized.as_str().equal(before_hover)
            normalized.release()
            hover.value.release()
            return same
        Option.none:
            return before_hover.len == 0


## Semantic diagnostics are unchanged by position, severity and code.  A
## diagnostic must land at its exact mapped start, including zero shifts.
public function semantic_diagnostics_stable(
    before: span[analyzer.SemanticDiagnostic],
    after: span[analyzer.SemanticDiagnostic],
    edits: span[RenameEdit],
    old_len: ptr_uint,
    new_len: ptr_uint,
) -> bool:
    if before.len != after.len:
        return false
    var index: ptr_uint = 0
    while index < before.len:
        let left = before[index]
        let right = after[index]
        index += 1
        if left.line != right.line:
            return false
        if not left.severity.equal(right.severity) or not left.code.equal(right.code):
            return false
        var expected: ptr_uint = 0
        if not map_column_before(edits, left.line, left.column, old_len, new_len, ref_of(expected)):
            return false
        if right.column != expected:
            return false
    return true


function append_bool_detail(output: ref[string.String], label: str, value: bool) -> void:
    output.append(label)
    output.append(if value: "=ok" else: "=FAILED")


## Reanalyze the proposed bytes in memory: parse, bindings, hover types and
## diagnostics.  A clean parse alone is not accepted.
function validate_candidate(
    plan: ref[RenamePlan],
    settings: rename_overlay.RenameSettings,
    sites: span[RenameSite],
    before_semantic: span[analyzer.SemanticDiagnostic],
    before_parse: ptr_uint,
    before_lex: ptr_uint,
    candidate: str,
) -> RenameValidation:
    var validation = default_validation()
    validation.performed = true
    var candidate_overrides = rename_overlay.normalized_target_overrides(
        plan.path_abs.as_str(),
        candidate,
        settings.overrides,
    )
    defer:
        candidate_overrides.release()
    let candidate_settings = rename_overlay.RenameSettings(
        root = settings.root,
        platform = settings.platform,
        mode = settings.mode,
        roots = settings.roots,
        overrides = candidate_overrides.as_span(),
    )
    var ws = rename_overlay.rename_workspace(candidate_settings)
    defer:
        ws.release()
    var after_parse: ptr_uint = 1
    var after_lex: ptr_uint = 1
    var parsed_ok = false
    let entry_opt = workspace.parsed_analysis_entry_for(ws, plan.path_abs.as_str(), candidate)
    match entry_opt:
        Option.some as entry_ptr:
            let entry = unsafe: read(entry_ptr.value)
            after_parse = entry.parse_diagnostics.len()
            after_lex = entry.lex_diagnostics.len()
            parsed_ok = true
        Option.none:
            pass
    validation.parse_clean = parsed_ok and after_parse == 0 and after_lex == 0 and before_parse == 0 and before_lex == 0
    let doc_opt = workspace.document_analysis_for(ws, plan.path_abs.as_str())
    if doc_opt.is_none():
        validation.bindings_stable = false
        validation.types_stable = false
        validation.diagnostics_stable = false
        validation.detail.append("candidate analysis unavailable; rename refused")
        return validation
    let doc = doc_opt.unwrap()
    var analysis = doc.analysis
    plan.post_diagnostic_count = analysis.diagnostics.len()
    let old_len = plan.target_name.as_str().len
    let new_len = plan.new_name.as_str().len
    var expected_column: ptr_uint = 0
    let decl_index_opt = declaration_edit_index(plan.edits.as_span(), plan.target_line, plan.target_column)
    let mapped_decl = decl_index_opt.is_some() and map_column_before(
        plan.edits.as_span(), plan.target_line, plan.target_column, old_len, new_len, ref_of(expected_column),
    )
    let mapped_ok = mapped_decl and mapped_bindings_ok(
        candidate,
        doc.ast_file,
        plan.edits.as_span(),
        plan.target_line,
        expected_column,
        plan.new_name.as_str(),
        old_len,
        new_len,
        plan.target_name.as_str(),
    )
    let semantics_preserved = candidate_semantics_preserved(plan.source.as_str(), candidate)
    validation.bindings_stable = mapped_ok and semantics_preserved
    var decl_before_hover: str = ""
    if decl_index_opt.is_some():
        let decl_index = decl_index_opt.unwrap()
        if decl_index < sites.len:
            decl_before_hover = sites[decl_index].hover.as_str()
    validation.types_stable = mapped_decl and mapped_types_ok(
        ws,
        plan.path_abs.as_str(),
        candidate,
        plan.target_line,
        expected_column,
        decl_before_hover,
        plan.target_name.as_str(),
        plan.new_name.as_str(),
    )
    validation.diagnostics_stable = before_parse == after_parse and before_lex == after_lex and semantic_diagnostics_stable(
        before_semantic,
        analysis.diagnostics.as_span(),
        plan.edits.as_span(),
        old_len,
        new_len,
    )
    append_bool_detail(ref_of(validation.detail), "parse", validation.parse_clean)
    validation.detail.append("; ")
    append_bool_detail(ref_of(validation.detail), "bindings", validation.bindings_stable)
    validation.detail.append("; ")
    append_bool_detail(ref_of(validation.detail), "types", validation.types_stable)
    validation.detail.append("; ")
    append_bool_detail(ref_of(validation.detail), "diagnostics", validation.diagnostics_stable)
    validation.detail.append_format(f" (#{before_parse + before_lex} parse/lex before, #{after_parse + after_lex} after)")
    return validation


## Inspect one file and build a deterministic, read-only rename plan for the
## binding at the 1-based `line` / byte `column`.  `path_abs` must be absolute
## (canonical when the caller can canonicalize); `path_rel` is the stable
## display path and `package_root` the workspace root.
public function inspect_file(
    path_abs: str,
    path_rel: str,
    package_root: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    options_key: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> RenamePlan:
    match fs.read_text(path_abs):
        Result.failure as failure:
            var plan = empty_plan(path_rel, line, column, new_name)
            plan.path_abs.release()
            plan.path_abs = string.String.from_str(path_abs)
            var err = failure.error
            push_diag(ref_of(plan), line, column, "rename/io-error", err.message.as_str())
            err.release()
            return plan
        Result.success as payload:
            var text = payload.value
            var empty_overrides = vec.Vec[rename_mod.RenameSourceOverride].create()
            defer:
                empty_overrides.release()
            var inspected = inspect_source(
                text.as_str(),
                path_abs,
                path_rel,
                package_root,
                line,
                column,
                new_name,
                options_key,
                platform,
                mode,
                roots,
                empty_overrides.as_span(),
            )
            text.release()
            return inspected

## In-memory, transport- and filesystem-write-free rename plan over `source`,
## the current (possibly unsaved) document text.  The CLI reads disk and calls
## this; the LSP feeds its synchronized buffer through the same entry so both
## surfaces share one validated, completeness-checked plan and its edits.

function finalize_local_rename_plan(
    plan: ref[RenamePlan],
    candidate: str,
    options_key: str,
    doc: ref[workspace.DocumentAnalysis],
    target_line: ptr_uint,
    namesakes: ptr_uint,
) -> void:
    plan.diff = rename_diff.build_rename_diff(plan.source.as_str(), candidate, plan.path_rel.as_str())
    if plan.diff.as_str().len > RENAME_DIFF_LIMIT:
        let bounded = output_mod.truncate_utf8_with_ellipsis(plan.diff.as_str(), RENAME_DIFF_LIMIT)
        plan.diff.release()
        plan.diff = bounded
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            plan.dependency_snapshot.release()
            plan.dependency_snapshot = dep_snapshot.capture(ref_of(program), plan.path_abs.as_str())
        Option.none:
            plan.dependency_snapshot.release()
            plan.dependency_snapshot = dep_snapshot.DependencySnapshot(entries = vec.Vec[dep_snapshot.DependencySnapshotEntry].create())
    var snapshot_key = dep_snapshot.encode(ref_of(plan.dependency_snapshot))
    defer:
        snapshot_key.release()
    plan.plan_id = compute_plan_id(plan, options_key, snapshot_key.as_str())
    plan.ok = true
    plan.status = "change-proposed"
    var evidence = string.String.create()
    evidence.append_format(f"target: function-local binding at #{target_line}:#{plan.target_column}")
    plan.evidence.push(evidence)
    var references = string.String.create()
    references.append_format(f"references: #{plan.edits.len()} renamed, #{namesakes} same-name occurrences left unchanged")
    plan.evidence.push(references)
    plan.evidence.push(string.String.from_str(plan.validation.detail.as_str()))


function verify_and_finalize_local_rename(
    plan: ref[RenamePlan],
    ws: ref[workspace.Workspace],
    doc: ref[workspace.DocumentAnalysis],
    analysis: ref[analyzer.Analysis],
    rename_sites: ref[vec.Vec[RenameSite]],
    path_abs: str,
    settings: rename_overlay.RenameSettings,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    options_key: str,
    target_line: ptr_uint,
    namesakes: ptr_uint,
) -> void:
    let before_entry_opt = workspace.parsed_analysis_entry_for(ws, path_abs, plan.source.as_str())
    var before_parse: ptr_uint = 1
    var before_lex: ptr_uint = 1
    match before_entry_opt:
        Option.some as entry_ptr:
            let entry = unsafe: read(entry_ptr.value)
            before_parse = entry.parse_diagnostics.len()
            before_lex = entry.lex_diagnostics.len()
        Option.none:
            pass
    if refuse_if_dependency_graph_unproven(plan, ref_of(doc), line, column):
        return
    var candidate = apply_edits(plan.source.as_str(), plan.edits.as_span(), new_name)
    defer:
        candidate.release()
    plan.validation.release()
    plan.validation = validate_candidate(
        plan,
        settings,
        rename_sites.as_span(),
        analysis.diagnostics.as_span(),
        before_parse,
        before_lex,
        candidate.as_str(),
    )
    if not plan.validation.all_ok():
        var detail = string.String.from_str("candidate validation failed")
        if plan.validation.detail.as_str().len > 0:
            detail.append(": ")
            detail.append(plan.validation.detail.as_str())
        refuse(plan, line, column, "rename/validation-failed", detail.as_str())
        detail.release()
        return
    finalize_local_rename_plan(plan, candidate.as_str(), options_key, doc, target_line, namesakes)


function refuse_if_dependency_graph_unproven(
    plan: ref[RenamePlan],
    doc: ref[workspace.DocumentAnalysis],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    if not dependency_graph_is_proven(ref_of(doc)):
        refuse(
            plan,
            line,
            column,
            "rename/incomplete-graph",
            "required dependency evidence is unavailable; resolve imports/modules and run preview again",
        )
        return true
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            if dep_snapshot.has_malformed_dependency(ref_of(program), plan.path_abs.as_str()):
                var msg = dep_snapshot.malformed_dependency_message(ref_of(program), plan.path_abs.as_str())
                defer:
                    msg.release()
                refuse(plan, line, column, "rename/malformed-dependency", msg.as_str())
                return true
        Option.none:
            pass
    return false


function collect_and_finalize_local_rename(
    plan: ref[RenamePlan],
    ws: ref[workspace.Workspace],
    doc: ref[workspace.DocumentAnalysis],
    analysis: ref[analyzer.Analysis],
    roles: ref[rename_scope.RoleMap],
    sites: span[rename_scope.BindingSite],
    occurrences: ref[vec.Vec[rename_scope.Occurrence]],
    target: rename_scope.BindingSite,
    target_index: ptr_uint,
    path_abs: str,
    settings: rename_overlay.RenameSettings,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    options_key: str,
    hit: cursor.RenameCursorHit,
    prepare: ptr[rename_mod.RenamePrepareResult]?,
) -> void:
    var rename_sites = vec.Vec[RenameSite].create()
    defer:
        release_sites(ref_of(rename_sites))
    var namesakes: ptr_uint = 0
    var selected = false
    var declaration_seen = false
    var index: ptr_uint = 0
    while index < occurrences.len():
        let occ_ptr = occurrences.get(index) else:
            break
        let occ = unsafe: read(occ_ptr)
        index += 1
        if occ.line < target.line or occ.line > target.end_line:
            continue
        if rename_scope.role_at(roles.spans.as_span(), occ.start_byte, occ.end_byte) != 0:
            continue
        if rename_scope.is_ambiguous_colon_occurrence(plan.source.as_str(), occ):
            refuse(
                plan,
                occ.line,
                occ.column,
                "rename/ambiguous-scope",
                "an occurrence in this scope is a line-leading `name:` pattern the scope walk does not classify; refusing to guess",
            )
            return
        var same_binding = false
        match rename_scope.effective_binding(sites, plan.target_name.as_str(), occ.line, occ.column):
            Option.some as found:
                same_binding = found.value == target_index
            Option.none:
                same_binding = false
        if not same_binding:
            namesakes += 1
            continue
        if not push_edit(ref_of(plan.edits), occ):
            refuse(
                plan,
                occ.line,
                occ.column,
                "rename/overlapping-reference",
                "reference ranges overlap or are out of order",
            )
            return
        if occ.line == target.line and occ.column == plan.target_column:
            declaration_seen = true
        if occ.start_byte == hit.start_offset and occ.end_byte == hit.end_offset:
            selected = true
        if prepare != null:
            continue
        var hover = string.String.create()
        match navigation.binding_hover_at(ws, path_abs, plan.source.as_str(), occ.line - 1, occ.column - 1):
            Option.some as hover_text:
                hover.release()
                hover = hover_text.value
            Option.none:
                pass
        rename_sites.push(RenameSite(occurrence = occ, hover = hover))
    if plan.edits.len() == 0 or not declaration_seen:
        refuse(
            plan,
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return
    if not selected:
        plan.edits.clear()
        refuse(plan, line, column, "rename/partial-reference", "selected occurrence is outside the proven edit set")
        return
    # Shared name-independent eligibility proof: dependency closure and
    # structural validity must hold before prepare success and before rename.
    # Capture/collision remain rename-only below.
    if refuse_if_dependency_graph_unproven(plan, ref_of(doc), line, column):
        return
    if prepare != null:
        unsafe:
            read(prepare).ok = true
            read(prepare).line = hit.token.line
            read(prepare).column = hit.token.column
            read(prepare).length = hit.token.length
        return
    if rename_scope.binding_collision(sites, target.line, target.end_line, new_name):
        refuse(
            plan,
            line,
            column,
            "rename/collision",
            "new name already declares a binding on this line, in this scope, or later in this block",
        )
        return
    if rename_scope.capture_inward(plan.source.as_str(), roles, sites, target.line, target.end_line, new_name):
        refuse(
            plan,
            line,
            column,
            "rename/capture",
            "a use of the new name inside this scope would be captured by the renamed binding",
        )
        return
    var renamed_lines = vec.Vec[ptr_uint].create()
    defer:
        renamed_lines.release()
    index = 0
    while index < rename_sites.len():
        let site_ptr = rename_sites.get(index) else:
            break
        let site = unsafe: read(site_ptr)
        renamed_lines.push(site.occurrence.line)
        index += 1
    if rename_scope.capture_outward(sites, target.line, new_name, renamed_lines.as_span()):
        refuse(
            plan,
            line,
            column,
            "rename/capture",
            "a renamed occurrence would be captured by an inner binding of the new name",
        )
        return
    verify_and_finalize_local_rename(
        plan,
        ws,
        doc,
        analysis,
        ref_of(rename_sites),
        path_abs,
        settings,
        line,
        column,
        new_name,
        options_key,
        target.line,
        namesakes,
    )


## Check the selected declaration before nested namesakes, in source order.
function local_scope_proven(
    plan: ref[RenamePlan],
    sites: span[rename_scope.BindingSite],
    target: rename_scope.BindingSite,
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    match rename_scope.statement_name_check(plan.source.as_str(), target.line, plan.target_name.as_str()):
        Option.some as problem:
            refuse(plan, line, column, "rename/ambiguous-scope", problem.value)
            return false
        Option.none:
            pass
    var guard_index: ptr_uint = 0
    while guard_index < sites.len:
        let guard = sites[guard_index]
        guard_index += 1
        if (
            guard.is_toplevel
            or not guard.name.equal(plan.target_name.as_str())
            or guard.line <= target.line
            or guard.line > target.end_line
        ):
            continue
        if not rename_scope.plain_local_decl(plan.source.as_str(), guard.line, plan.target_name.as_str()):
            refuse(
                plan,
                guard.line,
                1,
                "rename/ambiguous-scope",
                "a same-named binding in this scope is not a plain let/var declaration; capture cannot be proven",
            )
            return false
        match rename_scope.statement_name_check(plan.source.as_str(), guard.line, plan.target_name.as_str()):
            Option.some as problem:
                refuse(plan, guard.line, 1, "rename/ambiguous-scope", problem.value)
                return false
            Option.none:
                pass
    return true


public function inspect_source(
    source: str,
    path_abs: str,
    path_rel: str,
    package_root: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    options_key: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
    overrides: span[rename_mod.RenameSourceOverride],
) -> RenamePlan:
    let settings = rename_overlay.RenameSettings(
        root = package_root,
        platform = platform,
        mode = mode,
        roots = roots,
        overrides = overrides,
    )
    return inspect_local(source, path_abs, path_rel, line, column, new_name, options_key, settings)


function refuse_retryable_nonlocal(
    plan: ref[RenamePlan],
    line: ptr_uint,
    column: ptr_uint,
    interpolation_origin: bool,
    message: str,
) -> void:
    if not interpolation_origin:
        plan.identity_retry = true
    refuse(plan, line, column, "rename/unsupported-target", message)


function refuse_unsupported_role(
    plan: ref[RenamePlan],
    line: ptr_uint,
    column: ptr_uint,
    role: ptr_uint,
    interpolation_origin: bool,
) -> bool:
    if role == rename_scope.ROLE_MEMBER:
        if not interpolation_origin:
            plan.identity_retry = true
        refuse(
            plan,
            line,
            column,
            "rename/unsupported-target",
            "the identifier is a member name after `.`; M5.1 renames local bindings only",
        )
        return true
    if role == rename_scope.ROLE_LABEL:
        refuse(
            plan,
            line,
            column,
            "rename/unsupported-target",
            "the identifier is a named-argument label; M5.1 renames local bindings only",
        )
        return true
    return false


function inspect_local(
    source: str, path_abs: str, path_rel: str, line: ptr_uint, column: ptr_uint,
    new_name: str, options_key: str, settings: rename_overlay.RenameSettings,
) -> RenamePlan:
    var plan = empty_plan(path_rel, line, column, new_name)
    plan.path_abs.release()
    plan.path_abs = string.String.from_str(path_abs)
    if line == 0 or column == 0:
        refuse(ref_of(plan), line, column, "rename/invalid-position", "line and column are 1-based positive positions")
        return plan
    if not valid_identifier(new_name):
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/invalid-name",
            "new name must be one Milk Tea identifier, not a keyword, `_` or `this`",
        )
        return plan

    # Name-independent proof (shared with prepare/binding query). The
    # discovery metadata is caller-owned here: legacy stage-specific target
    # fields below are built from it, never from the binding result's
    # verified ranges (which a refusal leaves empty).
    var discovery = binding_query.empty_discovery(line, column)
    var binding = binding_query.discover_local_binding(
        source, path_abs, path_rel, settings.root, line, column, settings.platform, settings.mode, settings.roots, settings.overrides, ref_of(discovery),
    )
    defer:
        binding.release()
    plan.source = string.String.from_str(source)
    plan.original_sha256.release()
    plan.original_sha256 = string.String.from_str(binding.source_hash.as_str())
    # Stage-specific legacy metadata (main compat): clicked token first, then
    # module after analysis, then provisional declaration once staged.
    if discovery.has_token:
        plan.target_name.release()
        plan.target_name = string.String.from_str(binding.spelling.as_str())
        plan.target_length = discovery.clicked_length
    if discovery.module_resolved:
        plan.module_name.release()
        plan.module_name = string.String.from_str(binding.module_name.as_str())
    if discovery.has_provisional_declaration:
        plan.target_line = discovery.provisional_line
        plan.target_column = discovery.provisional_column
        # length stays the clicked token length (main behavior)
    if not binding.ok:
        # Preserve legacy ordering: same-name is reported before role/target-kind
        # refusals when the cursor resolved an identifier name.
        if discovery.has_token and binding.spelling.as_str().len > 0 and binding.spelling.as_str().equal(new_name):
            # Same-name was checked before analysis in main: clicked pos, no module.
            plan.module_name.release()
            plan.module_name = string.String.create()
            plan.target_line = line
            plan.target_column = column
            plan.target_length = discovery.clicked_length
            refuse(ref_of(plan), line, column, "rename/same-name", "new name is identical to the current name")
            return plan
        # Keep only stage-appropriate metadata on refusal (no partial binding facts).
        if not discovery.module_resolved:
            plan.module_name.release()
            plan.module_name = string.String.create()
        if not discovery.has_provisional_declaration:
            plan.target_line = line
            plan.target_column = column
            if discovery.has_token:
                plan.target_length = discovery.clicked_length
            else:
                plan.target_length = 0
        plan.identity_retry = binding.identity_retry
        if binding.diagnostics.len() > 0:
            let diag_ptr = binding.diagnostics.get(0) else:
                return plan
            let diag = unsafe: read(diag_ptr)
            refuse(ref_of(plan), diag.line, diag.column, diag.code.as_str(), diag.message.as_str())
        else:
            refuse(ref_of(plan), line, column, "rename/unsupported-target", "rename target could not be proven")
        return plan
    if discovery.has_token and plan.target_name.as_str().equal(new_name):
        # Same-name was checked before analysis in main: clicked pos, no module.
        plan.module_name.release()
        plan.module_name = string.String.create()
        plan.target_line = line
        plan.target_column = column
        plan.target_length = discovery.clicked_length
        refuse(ref_of(plan), line, column, "rename/same-name", "new name is identical to the current name")
        return plan

    # Rename-specific proof: capture/collision + candidate validation.
    var conflict_message = string.String.create()
    if rename_overlay.target_override_conflict(
        path_abs, plan.source.as_str(), settings.overrides, ref_of(conflict_message)
    ):
        var conflict = string.String.from_str(conflict_message.as_str())
        conflict_message.release()
        refuse(ref_of(plan), line, column, "rename/target-alias-conflict", conflict.as_str())
        conflict.release()
        return plan
    conflict_message.release()
    var normalized_overrides = rename_overlay.normalized_target_overrides(
        path_abs, plan.source.as_str(), settings.overrides
    )
    defer:
        normalized_overrides.release()
    let local_settings = rename_overlay.RenameSettings(
        root = settings.root,
        platform = settings.platform,
        mode = settings.mode,
        roots = settings.roots,
        overrides = normalized_overrides.as_span(),
    )
    var roles = rename_scope.collect_role_map(plan.source.as_str())
    defer:
        rename_scope.release_role_map(ref_of(roles))
    let hit = cursor.rename_identifier_at(plan.source.as_str(), line - 1, column - 1)
    var ws = rename_overlay.rename_workspace(local_settings)
    defer: ws.release()
    let doc_opt = workspace.document_analysis_for(ws, path_abs)
    if doc_opt.is_none():
        refuse(
            ref_of(plan), line, column, "rename/analysis-unavailable", "no semantic analysis is available for this file"
        )
        return plan
    let doc = doc_opt.unwrap()
    var analysis = doc.analysis
    var map = rename_scope.build_block_map(plan.source.as_str())
    defer:
        rename_scope.release_block_map(ref_of(map))
    var sites = rename_scope.build_binding_sites(plan.source.as_str(), doc.ast_file, ref_of(map))
    defer:
        sites.release()
    let target_index_opt = rename_scope.effective_binding(
        sites.as_span(), plan.target_name.as_str(), binding.declaration.line, binding.declaration.column
    )
    if target_index_opt.is_none():
        refuse(
            ref_of(plan), line, column, "rename/unsupported-target", "the identifier is not a local binding in scope"
        )
        return plan
    let target_index = target_index_opt.unwrap()
    let target_ptr = sites.get(target_index) else:
        refuse(
            ref_of(plan), line, column, "rename/unsupported-target", "the identifier is not a local binding in scope"
        )
        return plan
    let target = unsafe: read(target_ptr)
    var occ_hit = false
    var occurrences = rename_scope.collect_occurrences(plan.source.as_str(), plan.target_name.as_str(), ref_of(occ_hit))
    defer:
        occurrences.release()
    if occ_hit:
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/incomplete-traversal",
            "an interpolation traversal hit the depth bound while collecting references; the reference set may be incomplete, so no rename is planned",
        )
        return plan
    collect_and_finalize_local_rename(
        ref_of(plan),
        ws,
        ref_of(doc),
        ref_of(analysis),
        ref_of(roles),
        sites.as_span(),
        ref_of(occurrences),
        target,
        target_index,
        path_abs,
        local_settings,
        line,
        column,
        new_name,
        options_key,
        hit,
        null,
    )
    return plan


## Name-independent local-rename eligibility for prepareRename.  Proves the
## cursor selects a supported ordinary local let/var binding with complete role
## traversal, provable scope and exact selected-occurrence membership.  Does
## not check capture/collision against a new name (those depend on the real
## rename request).
public function prepare_source(
    source: str,
    path_abs: str,
    line: ptr_uint,
    column: ptr_uint,
    ctx: rename_mod.RenameInspectionContext,
) -> rename_mod.RenamePrepareResult:
    var prep = rename_mod.RenamePrepareResult(ok = false, identity_retry = false, line = 0, column = 0, length = 0)
    var binding = binding_query.inspect_local_binding(
        source,
        path_abs,
        path_abs,
        ctx.root,
        line,
        column,
        ctx.platform,
        ctx.mode,
        ctx.roots,
        ctx.overrides,
    )
    defer:
        binding.release()
    if binding.ok:
        prep.ok = true
        prep.line = binding.selected.line
        prep.column = binding.selected.column
        prep.length = binding.selected.end_byte - binding.selected.start_byte
        return prep
    if binding.identity_retry:
        prep.identity_retry = true
    return prep


public function lsp_prepare_service_proc() -> proc(
    src: str, pth: str, ln: ptr_uint, col: ptr_uint, ctx: rename_mod.RenameInspectionContext
) -> rename_mod.RenamePrepareResult:
    return proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, ctx: rename_mod.RenameInspectionContext
    ) -> rename_mod.RenamePrepareResult: prepare_source(src, pth, ln, col, ctx)


## Composition-root adapter: the LSP transport injects this as its rename
## service.  It runs the transport-free in-memory inspection over the current
## (possibly unsaved) buffer and maps the validated plan to the lsp-layer
## result DTO.  Defined on the query side so the dependency points downward
## (query -> lsp port); the lsp transport never imports query.
public function lsp_rename_service(
    source: str,
    path_abs: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    ctx: rename_mod.RenameInspectionContext,
) -> rename_mod.RenameServiceResult:
    var plan = inspect_source(
        source,
        path_abs,
        path_abs,
        ctx.root,
        line,
        column,
        new_name,
        "",
        ctx.platform,
        ctx.mode,
        ctx.roots,
        ctx.overrides,
    )
    var message = string.String.create()
    if not plan.ok and plan.diagnostics.len() > 0:
        let diag_ptr = plan.diagnostics.get(0)
        if diag_ptr != null:
            let diag = unsafe: read(diag_ptr)
            message.append(diag.message.as_str())
    var edits = vec.Vec[rename_mod.RenameServiceEdit].create()
    var ei: ptr_uint = 0
    while ei < plan.edits.len():
        let edit_ptr = plan.edits.get(ei) else:
            break
        let edit = unsafe: read(edit_ptr)
        edits.push(rename_mod.RenameServiceEdit(
            line = edit.line, column = edit.column, length = edit.end_byte - edit.start_byte
        ))
        ei += 1
    var result = rename_mod.RenameServiceResult(
        ok = plan.ok, identity_retry = plan.identity_retry, message = message, edits = edits
    )
    plan.release()
    return result


## First-class proc factory for the LSP composition root.  A bare top-level
## function is a raw C function pointer while an injected `proc(...)` slot is a
## fat closure value, so the service is handed over as an explicit closure.
## The wrapper lives here (where the lsp result DTO is nameable) so `main`
## only references the query-side factory and needs no second lsp alias.
public function lsp_rename_service_proc() -> proc(
    src: str,
    pth: str,
    ln: ptr_uint,
    col: ptr_uint,
    nn: str,
    ctx: rename_mod.RenameInspectionContext,
) -> rename_mod.RenameServiceResult:
    return proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, nn: str, ctx: rename_mod.RenameInspectionContext
    ) -> rename_mod.RenameServiceResult: lsp_rename_service(src, pth, ln, col, nn, ctx)


function noop_rename_before_write() -> void:
    pass


function noop_rename_before_accept() -> void:
    pass


function empty_apply_result(plan_id: str) -> RenameApplyResult:
    return RenameApplyResult(
        ok = false,
        status = "refused",
        plan_id = string.String.from_str(plan_id),
        new_sha256 = string.String.create(),
        validation = default_validation(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function push_apply_diag(result: ref[RenameApplyResult], path_rel: str, code: str, message: str) -> void:
    result.diagnostics.push(output_mod.create_diagnostic(path_rel, 1, 1, 0, "error", code, message))


## Read disk bytes for apply/transaction validation. On failure records
## rename/write-failed and returns false.
function read_apply_disk_text(
    result: ref[RenameApplyResult], path_abs: str, path_rel: str, dest: ref[string.String],
) -> bool:
    match rename_tx.read_disk_into(path_abs, dest):
        Option.some as failure:
            var msg = failure.value
            push_apply_diag(result, path_rel, "rename/write-failed", msg.as_str())
            msg.release()
            return false
        Option.none:
            return true


## Refuse when on-disk bytes no longer exactly match the expected candidate.
function refuse_if_candidate_mismatch(
    result: ref[RenameApplyResult], path_rel: str, disk: str, candidate: str, message: str,
) -> bool:
    if rename_tx.disk_matches_candidate(disk, candidate):
        return false
    push_apply_diag(result, path_rel, "rename/concurrent-edit", message)
    return true


## Read current disk and require it to still equal candidate. Returns false (and
## records a diagnostic) on read failure or concurrent target change.
function ensure_target_still_candidate(
    result: ref[RenameApplyResult], path_abs: str, path_rel: str, candidate: str, mismatch_message: str,
) -> bool:
    var now = string.String.create()
    defer:
        now.release()
    match rename_tx.read_disk_into(path_abs, ref_of(now)):
        Option.some as failure:
            var msg = failure.value
            push_apply_diag(result, path_rel, "rename/write-failed", msg.as_str())
            msg.release()
            return false
        Option.none:
            pass
    if rename_tx.disk_matches_candidate(now.as_str(), candidate):
        return true
    push_apply_diag(result, path_rel, "rename/concurrent-edit", mismatch_message)
    return false


## Copy the inspection's first refusal into the apply result (owned).
function copy_first_diagnostic(result: ref[RenameApplyResult], inspection: ref[RenamePlan]) -> void:
    if inspection.diagnostics.len() == 0:
        return
    let diag_ptr = inspection.diagnostics.get(0) else:
        return
    let diag = unsafe: read(diag_ptr)
    result.diagnostics.push(output_mod.create_diagnostic(
        diag.path.as_str(),
        diag.line,
        diag.column,
        diag.length,
        diag.severity.as_str(),
        diag.code.as_str(),
        diag.message.as_str(),
    ))


function has_import_dependencies(ast_file: ast.SourceFile) -> bool:
    if ast_file.imports.len > 0:
        return true
    var index: ptr_uint = 0
    while index < ast_file.directives.len:
        var decl: ast.Decl
        unsafe:
            decl = read(ast_file.directives.data + index)
        match decl:
            ast.Decl.decl_include:
                return true
            _:
                pass
        index += 1
    return false


function dependency_graph_is_proven(doc: ref[workspace.DocumentAnalysis]) -> bool:
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            if program.unresolved_import_paths.len() > 0 or dep_snapshot.has_override_conflict(ref_of(program)):
                return false
            return true
        Option.none:
            return not has_import_dependencies(doc.ast_file)


function current_dependency_snapshot(
    path_abs: str,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> Option[dep_snapshot.DependencySnapshot]:
    let settings = rename_overlay.RenameSettings(root = package_root, platform = platform, mode = mode, roots = roots)
    var uri = navigation.file_uri_for_path(path_abs)
    defer:
        uri.release()
    match fs.read_text(path_abs):
        Result.failure as failure:
            var err = failure.error
            err.release()
            return Option[dep_snapshot.DependencySnapshot].none
        Result.success as payload:
            var disk = payload.value
            defer:
                disk.release()
            var ws = rename_overlay.rename_workspace(settings)
            defer:
                ws.release()
            ws.open(uri.as_str(), disk.as_str())
            let doc_opt = workspace.document_analysis_for(ws, path_abs)
            if doc_opt.is_none():
                return Option[dep_snapshot.DependencySnapshot].none
            let doc = doc_opt.unwrap()
            match doc.program:
                Option.some as program_opt:
                    let program = program_opt.value
                    if not dep_snapshot.dependency_closure_is_proven(ref_of(program), path_abs):
                        return Option[dep_snapshot.DependencySnapshot].none
                    return Option[dep_snapshot.DependencySnapshot].some(
                        value = dep_snapshot.capture(ref_of(program), path_abs),
                    )
                Option.none:
                    if has_import_dependencies(doc.ast_file):
                        return Option[dep_snapshot.DependencySnapshot].none
                    return Option[dep_snapshot.DependencySnapshot].some(
                        value = dep_snapshot.DependencySnapshot(entries = vec.Vec[dep_snapshot.DependencySnapshotEntry].create()),
                    )


function current_snapshot_or_error(
    path_abs: str,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
    missing_message: str,
) -> Result[dep_snapshot.DependencySnapshot, string.String]:
    let current_opt = current_dependency_snapshot(path_abs, package_root, platform, mode, roots)
    match current_opt:
        Option.none:
            return Result[dep_snapshot.DependencySnapshot, string.String].failure(
                error = string.String.from_str(missing_message),
            )
        Option.some as current_payload:
            return Result[dep_snapshot.DependencySnapshot, string.String].success(value = current_payload.value)


function dependency_snapshot_refusal(
    expected: ref[dep_snapshot.DependencySnapshot],
    path_abs: str,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> Option[string.String]:
    match current_snapshot_or_error(
        path_abs, package_root, platform, mode, roots,
        "resolved dependencies could not be revalidated after preview",
    ):
        Result.failure as failure:
            return Option[string.String].some(value = failure.error)
        Result.success as current_payload:
            var current = current_payload.value
            defer:
                current.release()
            return dep_snapshot.compare(expected, ref_of(current))


function dependency_snapshot_drift(
    expected_key: str,
    path_abs: str,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> Option[string.String]:
    let current_opt = current_dependency_snapshot(path_abs, package_root, platform, mode, roots)
    match current_opt:
        Option.some as current_payload:
            var current = current_payload.value
            defer:
                current.release()
            var current_key = dep_snapshot.encode(ref_of(current))
            defer:
                current_key.release()
            if current_key.as_str().equal(expected_key):
                return Option[string.String].none
            return Option[string.String].some(value = string.String.from_str(
                "a resolved dependency changed, was removed, added, redirected, or became unresolved after preview; run preview again",
            ))
        Option.none:
            return Option[string.String].some(value = string.String.from_str(
                "resolved dependencies could not be revalidated before replacement",
            ))


## Re-read the written text: parse clean, the same semantic-diagnostic count
## and every mapped occurrence still resolving to the renamed declaration.
function verify_final_file(plan: ref[RenamePlan], settings: rename_overlay.RenameSettings, disk: str) -> bool:
    var uri = navigation.file_uri_for_path(plan.path_abs.as_str())
    defer:
        uri.release()
    var ws = rename_overlay.rename_workspace(settings)
    defer:
        ws.release()
    ws.open(uri.as_str(), disk)
    let entry_opt = workspace.parsed_analysis_entry_for(ws, plan.path_abs.as_str(), disk)
    match entry_opt:
        Option.some as entry_ptr:
            let entry = unsafe: read(entry_ptr.value)
            if entry.parse_diagnostics.len() > 0 or entry.lex_diagnostics.len() > 0:
                return false
        Option.none:
            return false
    let doc_opt = workspace.document_analysis_for(ws, plan.path_abs.as_str())
    if doc_opt.is_none():
        return false
    let doc = doc_opt.unwrap()
    var analysis = doc.analysis
    if analysis.diagnostics.len() != plan.post_diagnostic_count:
        return false
    let old_len = plan.target_name.as_str().len
    let new_len = plan.new_name.as_str().len
    var expected_column: ptr_uint = 0
    let decl_index_opt = declaration_edit_index(plan.edits.as_span(), plan.target_line, plan.target_column)
    let mapped_decl = decl_index_opt.is_some() and map_column_before(
        plan.edits.as_span(), plan.target_line, plan.target_column, old_len, new_len, ref_of(expected_column),
    )
    let mapped_ok = mapped_decl and mapped_bindings_ok(
        disk,
        doc.ast_file,
        plan.edits.as_span(),
        plan.target_line,
        expected_column,
        plan.new_name.as_str(),
        old_len,
        new_len,
        plan.target_name.as_str(),
    )
    let semantics_preserved = candidate_semantics_preserved(plan.source.as_str(), disk)
    return mapped_ok and semantics_preserved


function rollback_or_report(
    result: ref[RenameApplyResult],
    path_rel: str,
    path_abs: str,
    current_text: str,
    original_text: str,
) -> void:
    match rename_tx.rollback_original_if_candidate(path_abs, current_text, original_text):
        Option.some as problem:
            var refusal = problem.value
            result.diagnostics.push(output_mod.create_diagnostic(
                path_rel, 1, 1, 0, "error", "rename/rollback-failed", refusal.message.as_str()
            ))
            refusal.release()
        Option.none:
            result.diagnostics.push(output_mod.create_diagnostic(
                path_rel, 1, 1, 0, "error", "rename/rolled-back", "the original bytes were restored"
            ))


public function apply_plan(
    path_abs: str,
    path_rel: str,
    package_root: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    plan_id: str,
    options_key: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> RenameApplyResult:
    return apply_plan_with_hook(
        path_abs,
        path_rel,
        package_root,
        line,
        column,
        new_name,
        plan_id,
        proc() -> void: noop_rename_before_write(),
        options_key,
        platform,
        mode,
        roots,
    )


## Apply exactly the previewed plan: re-read and revalidate the file, require
## the same plan id, write through the safe writer, verify the written bytes
## and restore the original on a failed verification.
public function apply_plan_with_hook(
    path_abs: str,
    path_rel: str,
    package_root: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    plan_id: str,
    before_write: proc() -> void,
    options_key: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> RenameApplyResult:
    return apply_plan_with_hooks(
        path_abs,
        path_rel,
        package_root,
        line,
        column,
        new_name,
        plan_id,
        before_write,
        proc() -> void: noop_rename_before_accept(),
        options_key,
        platform,
        mode,
        roots,
    )


## Apply with deterministic in-process transaction hooks.
## `before_write` runs inside the safe writer before replacement (existing
## race tests). `before_accept` runs after the post-replacement candidate
## readback and before final acceptance; it exists for deterministic
## concurrency/failure simulation and must not be used as an environment
## bypass. Filesystem observation limits: checks are exact byte readbacks at
## observation points; a mutation between the final readback and process
## return cannot be observed by this process.
public function apply_plan_with_hooks(
    path_abs: str,
    path_rel: str,
    package_root: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    plan_id: str,
    before_write: proc() -> void,
    before_accept: proc() -> void,
    options_key: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> RenameApplyResult:
    var result = empty_apply_result(plan_id)
    if not is_plan_id_text(plan_id):
        push_apply_diag(
            ref_of(result),
            path_rel,
            "rename/invalid-plan",
            "plan identifier must be 64 lowercase hexadecimal characters; run preview again",
        )
        return result
    var inspection = inspect_file(
        path_abs, path_rel, package_root, line, column, new_name, options_key, platform, mode, roots
    )
    defer:
        inspection.release()
    if not inspection.ok:
        copy_first_diagnostic(ref_of(result), ref_of(inspection))
        return result
    if not inspection.plan_id.as_str().equal(plan_id):
        push_apply_diag(
            ref_of(result),
            path_rel,
            "rename/stale-plan",
            "plan does not match a current compiler-authorized rename; source, target or options changed or the edit was already applied - run preview again",
        )
        return result
    var candidate = apply_edits(inspection.source.as_str(), inspection.edits.as_span(), new_name)
    defer:
        candidate.release()
    var expected_dep_key = dep_snapshot.encode(ref_of(inspection.dependency_snapshot))
    defer:
        expected_dep_key.release()
    let expected_dep_key_str = expected_dep_key.as_str()
    let pre_abs = path_abs
    let pre_root = package_root
    let pre_platform = platform
    let pre_mode = mode
    let pre_roots = roots
    let precommit = proc() -> Option[safe_write_mod.SafeWriteRefusal]:
        match dependency_snapshot_drift(expected_dep_key_str, pre_abs, pre_root, pre_platform, pre_mode, pre_roots):
            Option.none:
                return Option[safe_write_mod.SafeWriteRefusal].none
            Option.some as drift:
                var message = drift.value
                return Option[safe_write_mod.SafeWriteRefusal].some(value = safe_write_mod.SafeWriteRefusal(
                    code = string.String.from_str("rename/stale-plan"),
                    message = message,
                ))
    match safe_write_mod.rewrite_file_safely_hooked_precommit(
        path_abs, inspection.source.as_str(), candidate.as_str(), before_write, precommit
    ):
        Option.some as problem:
            var refusal = problem.value
            let is_concurrent = refusal.code.as_str().equal("safe-write/concurrent-edit") or refusal.code.as_str().equal("safe-write/metadata-changed")
            let is_dep_drift = refusal.code.as_str().equal("rename/stale-plan")
            let code = if is_concurrent: "rename/concurrent-edit" else: (if is_dep_drift: "rename/stale-plan" else: "rename/write-failed")
            push_apply_diag(ref_of(result), path_rel, code, refusal.message.as_str())
            refusal.release()
            return result
        Option.none:
            pass
    var disk = string.String.create()
    defer:
        disk.release()
    if not read_apply_disk_text(ref_of(result), path_abs, path_rel, ref_of(disk)):
        return result
    if refuse_if_candidate_mismatch(
        ref_of(result), path_rel, disk.as_str(), candidate.as_str(),
        "target changed concurrently after replacement; not reporting success",
    ):
        return result
    before_accept()
    if not read_apply_disk_text(ref_of(result), path_abs, path_rel, ref_of(disk)):
        return result
    if refuse_if_candidate_mismatch(
        ref_of(result), path_rel, disk.as_str(), candidate.as_str(),
        "target changed concurrently before final acceptance; not reporting success",
    ):
        return result
    result.new_sha256 = sha256_source(disk.as_str())
    result.validation.performed = true
    let settings = rename_overlay.RenameSettings(root = package_root, platform = platform, mode = mode, roots = roots)
    if not verify_final_file(ref_of(inspection), settings, disk.as_str()):
        result.validation.bindings_stable = false
        result.validation.detail.append("final file verification failed")
        if not ensure_target_still_candidate(
            ref_of(result), path_abs, path_rel, candidate.as_str(),
            "target changed concurrently after replacement; not reporting success",
        ):
            return result
        push_apply_diag(ref_of(result), path_rel, "rename/validation-failed", "written file did not revalidate")
        rollback_or_report(ref_of(result), path_rel, path_abs, disk.as_str(), inspection.source.as_str())
        return result
    match dependency_snapshot_refusal(
        ref_of(inspection.dependency_snapshot), path_abs, package_root, platform, mode, roots
    ):
        Option.some as dep_refusal:
            var dep_message = dep_refusal.value
            result.validation.bindings_stable = false
            result.validation.detail.append("dependency drift detected after replacement")
            if not ensure_target_still_candidate(
                ref_of(result), path_abs, path_rel, candidate.as_str(),
                "target changed concurrently after replacement; not reporting success",
            ):
                dep_message.release()
                return result
            push_apply_diag(ref_of(result), path_rel, "rename/stale-plan", dep_message.as_str())
            dep_message.release()
            rollback_or_report(ref_of(result), path_rel, path_abs, disk.as_str(), inspection.source.as_str())
            return result
        Option.none:
            pass
    ## Final exact candidate-byte readback immediately before success.
    ## Filesystem observation limit: a mutation after this readback cannot be
    ## observed by this process.
    if not read_apply_disk_text(ref_of(result), path_abs, path_rel, ref_of(disk)):
        return result
    if refuse_if_candidate_mismatch(
        ref_of(result), path_rel, disk.as_str(), candidate.as_str(),
        "target changed concurrently before final acceptance; not reporting success",
    ):
        return result
    result.validation.parse_clean = true
    result.validation.bindings_stable = true
    result.validation.types_stable = true
    result.validation.diagnostics_stable = true
    result.validation.detail.append("final file reanalyzed: parse clean, diagnostics unchanged, mapped bindings stable")
    result.ok = true
    result.status = "applied"
    return result
