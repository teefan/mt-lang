## Read-only local binding discovery for ordinary function-local `let`/`var`
## declarations (`mtc query binding`, internal M5.3A service).
##
## Reuses the rename proof: cursor selection, role/scope resolution, full
## occurrence collection, selected-occurrence membership, dependency-graph and
## malformed-dependency proof.  Returns owned facts only; no edits, diff,
## replacement name, plan id or write authority.
import std.crypto as crypto
import std.str as text_ops
import std.string as string
import std.vec as vec

import mtc.lexer.token as token_mod
import mtc.loader.path_resolver as resolver
import mtc.lsp.cursor as cursor
import mtc.lsp.rename as rename_mod
import mtc.lsp.scope as scope_mod
import mtc.lsp.workspace as workspace
import mtc.query.output as output_mod
import mtc.query.rename_overlay as rename_overlay
import mtc.query.rename_scope as rename_scope
import mtc.query.rename_snapshot as dep_snapshot
import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer

public struct BindingRange:
    start_byte: ptr_uint
    end_byte: ptr_uint
    line: ptr_uint
    column: ptr_uint

public struct LocalBindingResult:
    ok: bool
    complete: bool
    ## True when a nonlocal/module-level/member target may belong to the
    ## definition-identity path (same meaning as rename.inspect_local).
    identity_retry: bool
    status: str
    path_rel: string.String
    path_abs: string.String
    module_name: string.String
    spelling: string.String
    source_hash: string.String
    ## Clicked cursor/token metadata (legacy rename JSON target source).
    clicked_line: ptr_uint
    clicked_column: ptr_uint
    clicked_length: ptr_uint
    has_token: bool
    module_resolved: bool
    declaration_proven: bool
    declaration: BindingRange
    selected: BindingRange
    occurrences: vec.Vec[BindingRange]
    diagnostics: vec.Vec[output_mod.Diagnostic]


extending LocalBindingResult:
    public editable function release() -> void:
        this.path_rel.release()
        this.path_abs.release()
        this.module_name.release()
        this.spelling.release()
        this.source_hash.release()
        this.occurrences.release()
        output_mod.release_diagnostics(ref_of(this.diagnostics))


function empty_range() -> BindingRange:
    return BindingRange(start_byte = 0, end_byte = 0, line = 0, column = 0)


function range_from_occurrence(occ: rename_scope.Occurrence) -> BindingRange:
    return BindingRange(
        start_byte = occ.start_byte,
        end_byte = occ.end_byte,
        line = occ.line,
        column = occ.column,
    )


function sha256_source(text: str) -> string.String:
    return crypto.sha256_to_str(text_ops.as_byte_span(text))


function empty_result(path_rel: str, path_abs: str, line: ptr_uint, column: ptr_uint) -> LocalBindingResult:
    return LocalBindingResult(
        ok = false,
        complete = false,
        identity_retry = false,
        status = "refused",
        path_rel = string.String.from_str(path_rel),
        path_abs = string.String.from_str(path_abs),
        module_name = string.String.create(),
        spelling = string.String.create(),
        source_hash = string.String.create(),
        clicked_line = line,
        clicked_column = column,
        clicked_length = 0,
        has_token = false,
        module_resolved = false,
        declaration_proven = false,
        declaration = empty_range(),
        selected = empty_range(),
        occurrences = vec.Vec[BindingRange].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function push_diag(result: ref[LocalBindingResult], line: ptr_uint, column: ptr_uint, code: str, message: str) -> void:
    result.diagnostics.push(output_mod.create_diagnostic(
        result.path_rel.as_str(), line, column, 0, "error", code, message,
    ))


function refuse(result: ref[LocalBindingResult], line: ptr_uint, column: ptr_uint, code: str, message: str) -> void:
    result.ok = false
    result.complete = false
    result.status = "refused"
    result.occurrences.clear()
    if not result.declaration_proven:
        result.declaration = empty_range()
    result.selected = empty_range()
    push_diag(result, line, column, code, message)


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


function refuse_if_dependency_graph_unproven(
    result: ref[LocalBindingResult],
    doc: ref[workspace.DocumentAnalysis],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    if not dependency_graph_is_proven(ref_of(doc)):
        refuse(
            result,
            line,
            column,
            "rename/incomplete-graph",
            "required dependency evidence is unavailable; resolve imports/modules and run preview again",
        )
        return true
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            if dep_snapshot.has_malformed_dependency(ref_of(program), result.path_abs.as_str()):
                var msg = dep_snapshot.malformed_dependency_message(ref_of(program), result.path_abs.as_str())
                defer:
                    msg.release()
                refuse(result, line, column, "rename/malformed-dependency", msg.as_str())
                return true
        Option.none:
            pass
    return false


function refuse_retryable_nonlocal(
    result: ref[LocalBindingResult],
    line: ptr_uint,
    column: ptr_uint,
    interpolation_origin: bool,
    message: str,
) -> void:
    if not interpolation_origin:
        result.identity_retry = true
    refuse(result, line, column, "rename/unsupported-target", message)


function refuse_unsupported_role(
    result: ref[LocalBindingResult],
    line: ptr_uint,
    column: ptr_uint,
    role: ptr_uint,
    interpolation_origin: bool,
) -> bool:
    if role == rename_scope.ROLE_MEMBER:
        if not interpolation_origin:
            result.identity_retry = true
        refuse(
            result,
            line,
            column,
            "rename/unsupported-target",
            "the identifier is a member name after `.`; M5.1 renames local bindings only",
        )
        return true
    if role == rename_scope.ROLE_LABEL:
        refuse(
            result,
            line,
            column,
            "rename/unsupported-target",
            "the identifier is a named-argument label; M5.1 renames local bindings only",
        )
        return true
    return false


function local_scope_proven(
    result: ref[LocalBindingResult],
    source: str,
    sites: span[rename_scope.BindingSite],
    target: rename_scope.BindingSite,
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    match rename_scope.statement_name_check(source, target.line, result.spelling.as_str()):
        Option.some as problem:
            refuse(result, line, column, "rename/ambiguous-scope", problem.value)
            return false
        Option.none:
            pass
    var guard_index: ptr_uint = 0
    while guard_index < sites.len:
        let guard = sites[guard_index]
        guard_index += 1
        if (
            guard.is_toplevel
            or not guard.name.equal(result.spelling.as_str())
            or guard.line <= target.line
            or guard.line > target.end_line
        ):
            continue
        if not rename_scope.plain_local_decl(source, guard.line, result.spelling.as_str()):
            refuse(
                result,
                guard.line,
                1,
                "rename/ambiguous-scope",
                "a same-named binding in this scope is not a plain let/var declaration; capture cannot be proven",
            )
            return false
        match rename_scope.statement_name_check(source, guard.line, result.spelling.as_str()):
            Option.some as problem:
                refuse(result, guard.line, 1, "rename/ambiguous-scope", problem.value)
                return false
            Option.none:
                pass
    return true


function push_unique_range(ranges: ref[vec.Vec[BindingRange]], r: BindingRange) -> bool:
    var i: ptr_uint = 0
    while i < ranges.len():
        let p = ranges.get(i) else:
            break
        let e = unsafe: read(p)
        if e.start_byte == r.start_byte and e.end_byte == r.end_byte and e.line == r.line and e.column == r.column:
            return false
        i += 1
    ranges.push(r)
    return true


function sort_ranges(ranges: ref[vec.Vec[BindingRange]]) -> void:
    # simple insertion sort by (start_byte, end_byte, line, column)
    var i: ptr_uint = 1
    while i < ranges.len():
        let cur_ptr = ranges.get(i) else:
            break
        let cur = unsafe: read(cur_ptr)
        var j = i
        while j > 0:
            let prev_ptr = ranges.get(j - 1) else:
                break
            let prev = unsafe: read(prev_ptr)
            var swap = false
            if prev.start_byte > cur.start_byte:
                swap = true
            else if prev.start_byte == cur.start_byte and prev.end_byte > cur.end_byte:
                swap = true
            else if prev.start_byte == cur.start_byte and prev.end_byte == cur.end_byte and prev.line > cur.line:
                swap = true
            else if (
                prev.start_byte == cur.start_byte
                and prev.end_byte == cur.end_byte
                and prev.line == cur.line
                and prev.column > cur.column
            ):
                swap = true
            if not swap:
                break
            let dst = ranges.get(j) else:
                break
            unsafe:
                read(dst) = prev
            j -= 1
        let dst2 = ranges.get(j) else:
            break
        unsafe:
            read(dst2) = cur
        i += 1


## Resolve one ordinary function-local let/var binding at a source position.
## The returned result owns all data and remains valid after workspace teardown.
public function inspect_local_binding(
    source: str,
    path_abs: str,
    path_rel: str,
    package_root: str,
    line: ptr_uint,
    column: ptr_uint,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
    overrides: span[rename_mod.RenameSourceOverride],
) -> LocalBindingResult:
    var result = empty_result(path_rel, path_abs, line, column)
    if line == 0 or column == 0:
        refuse(
            ref_of(result), line, column, "rename/invalid-position", "line and column are 1-based positive positions"
        )
        return result
    result.source_hash = sha256_source(source)
    var conflict_message = string.String.create()
    if rename_overlay.target_override_conflict(path_abs, source, overrides, ref_of(conflict_message)):
        var conflict = string.String.from_str(conflict_message.as_str())
        conflict_message.release()
        refuse(ref_of(result), line, column, "rename/target-alias-conflict", conflict.as_str())
        conflict.release()
        return result
    conflict_message.release()
    var normalized_overrides = rename_overlay.normalized_target_overrides(path_abs, source, overrides)
    defer:
        normalized_overrides.release()
    let local_settings = rename_overlay.RenameSettings(
        root = package_root,
        platform = platform,
        mode = mode,
        roots = roots,
        overrides = normalized_overrides.as_span(),
    )
    var roles = rename_scope.collect_role_map(source)
    defer:
        rename_scope.release_role_map(ref_of(roles))
    let hit = cursor.rename_identifier_at(source, line - 1, column - 1)
    if roles.incomplete or hit.state == 3:
        refuse(
            ref_of(result),
            line,
            column,
            "rename/incomplete-traversal",
            "a format-string interpolation is nested beyond the bounded traversal depth; the complete reference and role set cannot be proven, so no rename is planned",
        )
        return result
    var ws = rename_overlay.rename_workspace(local_settings)
    defer: ws.release()
    if hit.state == 0:
        refuse(ref_of(result), line, column, "rename/no-identifier", "no identifier at the requested position")
        return result
    let target_token = hit.token
    let token_offset = hit.start_offset
    result.spelling = string.String.from_str(target_token.text)
    result.clicked_line = target_token.line
    result.clicked_column = target_token.column
    result.clicked_length = target_token.length
    result.has_token = true
    let clicked_role = rename_scope.role_at(roles.spans.as_span(), token_offset, token_offset + target_token.length)
    if refuse_unsupported_role(ref_of(result), line, column, clicked_role, hit.state == 2):
        return result
    let doc_opt = workspace.document_analysis_for(ws, path_abs)
    if doc_opt.is_none():
        refuse(
            ref_of(result), line, column, "rename/analysis-unavailable", "no semantic analysis is available for this file"
        )
        return result
    let doc = doc_opt.unwrap()
    var analysis = doc.analysis
    result.module_name.release()
    result.module_name = string.String.from_str(analysis.module_name)
    result.module_resolved = true
    var map = rename_scope.build_block_map(source)
    defer:
        rename_scope.release_block_map(ref_of(map))
    var sites = rename_scope.build_binding_sites(source, doc.ast_file, ref_of(map))
    defer:
        sites.release()
    let target_index_opt = rename_scope.effective_binding(
        sites.as_span(), result.spelling.as_str(), target_token.line, target_token.column
    )
    if target_index_opt.is_none():
        refuse_retryable_nonlocal(
            ref_of(result), line, column, hit.state == 2, "the identifier is not a local binding in scope"
        )
        return result
    let target_index = target_index_opt.unwrap()
    let target_ptr = sites.get(target_index) else:
        refuse_retryable_nonlocal(
            ref_of(result), line, column, hit.state == 2, "the identifier is not a local binding in scope"
        )
        return result
    let target = unsafe: read(target_ptr)
    if target.is_toplevel:
        refuse_retryable_nonlocal(
            ref_of(result),
            line,
            column,
            hit.state == 2,
            "target is a module-level declaration; M5.1 renames function-local let/var bindings only",
        )
        return result
    if target.kind != scope_mod.BINDING_IMMUTABLE and target.kind != scope_mod.BINDING_MUTABLE:
        refuse(
            ref_of(result),
            line,
            column,
            "rename/unsupported-target",
            "target is a parameter or a non-local binding; M5.1 renames let/var locals only",
        )
        return result
    if not rename_scope.plain_local_decl(source, target.line, result.spelling.as_str()):
        refuse(
            ref_of(result),
            line,
            column,
            "rename/unsupported-target",
            "declaration is not a plain top-of-line `let NAME`/`var NAME`; destructuring, parameters, loop and match bindings are unsupported",
        )
        return result
    # Legacy metadata: main exposed declaration line once the plain local decl
    # was proven (before occurrence/decl-column proof). Keep clicked column/length.
    result.declaration = BindingRange(start_byte = 0, end_byte = 0, line = target.line, column = result.clicked_column)
    result.declaration_proven = true
    var occ_hit = false
    var occurrences = rename_scope.collect_occurrences(source, result.spelling.as_str(), ref_of(occ_hit))
    defer:
        occurrences.release()
    if occ_hit:
        refuse(
            ref_of(result),
            line,
            column,
            "rename/incomplete-traversal",
            "an interpolation traversal hit the depth bound while collecting references; the reference set may be incomplete, so no rename is planned",
        )
        return result
    if not local_scope_proven(ref_of(result), source, sites.as_span(), target, line, column):
        return result
    let decl_column = rename_scope.first_occurrence_column(occurrences.as_span(), target.line) else:
        refuse(
            ref_of(result),
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return result
    # Collect proven occurrences for this binding.
    var selected_seen = false
    var declaration_seen = false
    var selected_range = empty_range()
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
        if rename_scope.is_ambiguous_colon_occurrence(source, occ):
            refuse(
                ref_of(result),
                occ.line,
                occ.column,
                "rename/ambiguous-scope",
                "an occurrence in this scope is a line-leading `name:` pattern the scope walk does not classify; refusing to guess",
            )
            return result
        var same_binding = false
        match rename_scope.effective_binding(sites.as_span(), result.spelling.as_str(), occ.line, occ.column):
            Option.some as found:
                same_binding = found.value == target_index
            Option.none:
                same_binding = false
        if not same_binding:
            continue
        let r = range_from_occurrence(occ)
        push_unique_range(ref_of(result.occurrences), r)
        if occ.line == target.line and occ.column == decl_column:
            declaration_seen = true
            result.declaration = r
            result.declaration_proven = true
        if occ.start_byte == hit.start_offset and occ.end_byte == hit.end_offset:
            selected_seen = true
            selected_range = r
    if result.occurrences.len() == 0 or not declaration_seen:
        result.occurrences.clear()
        refuse(
            ref_of(result),
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return result
    if not selected_seen:
        result.occurrences.clear()
        refuse(
            ref_of(result),
            line,
            column,
            "rename/partial-reference",
            "selected occurrence is outside the proven edit set",
        )
        return result
    if refuse_if_dependency_graph_unproven(ref_of(result), ref_of(doc), line, column):
        result.occurrences.clear()
        return result
    sort_ranges(ref_of(result.occurrences))
    result.selected = selected_range
    # Ensure declaration range is the declaration occurrence (may already be set).
    if result.declaration.line == 0:
        result.declaration = BindingRange(start_byte = 0, end_byte = 0, line = target.line, column = decl_column)
    result.ok = true
    result.complete = true
    result.status = "resolved"
    return result
