## Read-only local binding discovery for ordinary function-local `let`/`var`
## declarations (`mtc query binding`, internal M5.3A service).
##
## Reuses the rename proof: cursor selection, role/scope resolution, full
## occurrence collection, selected-occurrence membership, dependency-graph and
## malformed-dependency proof.  Returns owned facts only; no edits, diff,
## replacement name, plan id or write authority.
##
## Result integrity: `LocalBindingResult` carries verified binding facts
## only. A refused result publishes no declaration, selected range or
## occurrence at all. Stage-specific discovery facts needed by the rename
## adapter's legacy JSON target metadata (requested/clicked position,
## module-resolution stage, provisional declaration position) live in the
## separate caller-owned `BindingDiscoveryMetadata`, never in the result.
##
## Request-scoped context (M5.3A.1c): `begin_local_discovery` runs ONE
## original-program discovery and returns a `BindingDiscoveryContext` that
## retains everything the proof built — normalized overrides, role map,
## block map, binding sites, target index/scope bounds, clicked metadata,
## namesake count and the exact verified occurrence ranges — so binding
## inspection, prepareRename and full rename share a single authoritative
## proof instead of rediscovering. Ownership rules:
##   - The caller declares the context (`var ctx = begin_local_discovery(...)`),
##     passes only `ref_of(ctx)` onward, and releases it exactly once on
##     every path (`defer: ctx.release()`). The context is never copied
##     after receipt, so no field ever aliases another field of a moved
##     copy: every retained collection owns a heap buffer, and no span
##     into the context's own storage is stored in it.
##   - Borrowed views stored in the context (`root`, `mode`, `roots` spans
##     and the override entries' strings) point into caller-owned request
##     inputs that outlive the context by caller discipline.
##   - Site names borrow AST strings owned by the retained workspace's
##     analysis cache; the workspace is released last. Document analyses
##     are never stored borrowed in the context: helpers that need one
##     reacquire it from the retained workspace
##     (`workspace.document_analysis_for`) at the point of use.
##   - Dependency direction is rename -> binding only; no global caches.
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

## Internal discovery staging for the rename adapter's legacy target
## metadata. Caller-owned plain data written during discovery; it owns
## nothing and borrows nothing. The provisional declaration position mirrors
## the historical rename staging: set to the requested column once the plain
## declaration is proven, then to the proven declaration column once the
## declaration occurrence column is found. It is never a verified binding
## range.
public struct BindingDiscoveryMetadata:
    requested_line: ptr_uint
    requested_column: ptr_uint
    clicked_line: ptr_uint
    clicked_column: ptr_uint
    clicked_length: ptr_uint
    has_token: bool
    module_resolved: bool
    has_provisional_declaration: bool
    provisional_line: ptr_uint
    provisional_column: ptr_uint


public function empty_discovery(line: ptr_uint, column: ptr_uint) -> BindingDiscoveryMetadata:
    return BindingDiscoveryMetadata(
        requested_line = line,
        requested_column = column,
        clicked_line = 0,
        clicked_column = 0,
        clicked_length = 0,
        has_token = false,
        module_resolved = false,
        has_provisional_declaration = false,
        provisional_line = 0,
        provisional_column = 0,
    )

## Verified binding facts only. On refusal `declaration`/`selected` are the
## empty range and `occurrences` is empty; `spelling`, `module_name`,
## paths and `source_hash` are source identity and may survive a refusal.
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

## One request's complete original-program discovery proof. The caller owns
## its lifetime: receive it once from `begin_local_discovery`, pass
## `ref_of(ctx)` to helpers, and release it exactly once. See the module
## header for the ownership rules. `verified` holds the exact proven
## occurrence ranges (sorted, unique) and is committed to `result` only
## after every proof gate succeeds; on refusal it is never projected.
public struct BindingDiscoveryContext:
    result: LocalBindingResult
    metadata: BindingDiscoveryMetadata
    ## Retained original-program workspace (overrides already applied).
    workspace: workspace.Workspace
    normalized_overrides: vec.Vec[rename_mod.RenameSourceOverride]
    roles: rename_scope.RoleMap
    block_map: rename_scope.BlockMap
    sites: vec.Vec[rename_scope.BindingSite]
    target_index: ptr_uint
    target_line: ptr_uint
    target_end_line: ptr_uint
    namesake_count: ptr_uint
    interpolation_origin: bool
    hit_start_byte: ptr_uint
    hit_end_byte: ptr_uint
    candidate_declaration: BindingRange
    candidate_selected: BindingRange
    verified: vec.Vec[BindingRange]
    ## Borrowed request inputs (caller-owned; valid while the caller frame
    ## that began discovery is alive).
    root: str
    platform: resolver.Platform
    mode: str
    roots: span[str]


extending BindingDiscoveryContext:
    public editable function release() -> void:
        this.sites.release()
        rename_scope.release_block_map(ref_of(this.block_map))
        rename_scope.release_role_map(ref_of(this.roles))
        this.verified.release()
        this.normalized_overrides.release()
        this.workspace.release()
        this.result.release()


function empty_range() -> BindingRange:
    return BindingRange(start_byte = 0, end_byte = 0, line = 0, column = 0)


function range_from_occurrence(occ: rename_scope.Occurrence) -> BindingRange:
    return BindingRange(
        start_byte = occ.start_byte,
        end_byte = occ.end_byte,
        line = occ.line,
        column = occ.column,
    )


function ranges_equal(a: BindingRange, b: BindingRange) -> bool:
    return a.start_byte == b.start_byte and a.end_byte == b.end_byte and a.line == b.line and a.column == b.column


function sha256_source(text: str) -> string.String:
    return crypto.sha256_to_str(text_ops.as_byte_span(text))


function empty_result(path_rel: str, path_abs: str) -> LocalBindingResult:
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
        declaration = empty_range(),
        selected = empty_range(),
        occurrences = vec.Vec[BindingRange].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )


function empty_roles() -> rename_scope.RoleMap:
    return rename_scope.RoleMap(
        spans = vec.Vec[rename_scope.SpecialSpan].create(),
        incomplete = false,
    )


function empty_block_map() -> rename_scope.BlockMap:
    return rename_scope.BlockMap(
        entries = vec.Vec[rename_scope.DepthEntry].create(),
        last_line = 0,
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
    result.declaration = empty_range()
    result.selected = empty_range()
    push_diag(result, line, column, code, message)


function refuse_if_dependency_graph_unproven(
    result: ref[LocalBindingResult],
    doc: ref[workspace.DocumentAnalysis],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    var proof = dep_snapshot.DependencyProofStatus(
        proven = true,
        code = string.String.create(),
        message = string.String.create(),
    )
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            proof.release()
            proof = dep_snapshot.prove_program_dependencies(ref_of(program), result.path_abs.as_str())
        Option.none:
            proof.release()
            proof = dep_snapshot.prove_no_program_dependencies(doc.ast_file)
    if proof.proven:
        proof.release()
        return false
    refuse(result, line, column, proof.code.as_str(), proof.message.as_str())
    proof.release()
    return true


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


function range_less(left: BindingRange, right: BindingRange) -> bool:
    if left.start_byte != right.start_byte:
        return left.start_byte < right.start_byte
    if left.end_byte != right.end_byte:
        return left.end_byte < right.end_byte
    if left.line != right.line:
        return left.line < right.line
    return left.column < right.column


function sort_ranges(ranges: ref[vec.Vec[BindingRange]]) -> void:
    # simple insertion sort by (start_byte, end_byte, line, column); the
    # occurrence stream is already in source order, so this is linear here.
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
            if not range_less(cur, prev):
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


function canonical_occurrences_contains(ranges: span[BindingRange], target: BindingRange) -> bool:
    var index: ptr_uint = 0
    while index < ranges.len:
        if ranges_equal(ranges[index], target):
            return true
        index += 1
    return false


## Canonicalize provisional verified ranges in place: deterministic sort,
## collapse exact duplicates, reject overlapping/conflicting ranges, and
## require declaration + selected membership in the final canonical set.
function canonicalize_range_set(
    verified: ref[vec.Vec[BindingRange]],
    declaration: BindingRange,
    selected: BindingRange,
    result: ref[LocalBindingResult],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    sort_ranges(verified)
    var canonical = vec.Vec[BindingRange].create()
    var index: ptr_uint = 0
    while index < verified.len():
        let range_ptr = verified.get(index) else:
            break
        let r = unsafe: read(range_ptr)
        index += 1
        if canonical.len() > 0:
            let last_ptr = canonical.get(canonical.len() - 1) else:
                break
            let last = unsafe: read(last_ptr)
            if ranges_equal(last, r):
                continue
            # Overlap/conflict: sorted by start_byte, so any non-duplicate
            # overlap means the next range starts before the previous ends.
            # Same byte span with different coordinates is also conflicting.
            if r.start_byte < last.end_byte:
                canonical.release()
                refuse(
                    result,
                    r.line,
                    r.column,
                    "rename/overlapping-reference",
                    "reference ranges overlap or conflict; refusing an unprovable reference set",
                )
                return false
        canonical.push(r)
    verified.clear()
    var write_index: ptr_uint = 0
    while write_index < canonical.len():
        let canonical_ptr = canonical.get(write_index) else:
            break
        verified.push(unsafe: read(canonical_ptr))
        write_index += 1
    canonical.release()
    if verified.len() == 0:
        refuse(
            result,
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return false
    if not canonical_occurrences_contains(verified.as_span(), declaration):
        refuse(
            result,
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return false
    if not canonical_occurrences_contains(verified.as_span(), selected):
        refuse(
            result,
            line,
            column,
            "rename/partial-reference",
            "selected occurrence is outside the proven edit set",
        )
        return false
    return true


## This is the single authoritative occurrence collection consumed by both
## result projection and rename finalization.
function canonicalize_verified_occurrences(
    ctx: ref[BindingDiscoveryContext],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    return canonicalize_range_set(
        ref_of(ctx.verified),
        ctx.candidate_declaration,
        ctx.candidate_selected,
        ref_of(ctx.result),
        line,
        column,
    )


## Test-only helper: canonicalize provisional ranges with the same rules as
## discovery (sort, exact-duplicate collapse, overlap/conflict rejection,
## declaration+selected membership). Returns an owned result carrying the
## canonical ranges or a refusal diagnostic.
public function canonicalize_binding_ranges_for_test(
    provisional: span[BindingRange],
    declaration: BindingRange,
    selected: BindingRange,
) -> LocalBindingResult:
    var result = empty_result("test.mt", "test.mt")
    var verified = vec.Vec[BindingRange].create()
    var index: ptr_uint = 0
    while index < provisional.len:
        verified.push(provisional[index])
        index += 1
    let ok = canonicalize_range_set(ref_of(verified), declaration, selected, ref_of(result), 1, 1)
    if ok:
        result.ok = true
        result.complete = true
        result.status = "resolved"
        result.declaration = declaration
        result.selected = selected
        index = 0
        while index < verified.len():
            let range_ptr = verified.get(index) else:
                break
            result.occurrences.push(unsafe: read(range_ptr))
            index += 1
    verified.release()
    return result


## The rename settings for the retained workspace: the request inputs plus
## the normalized overrides built at discovery entry. Rebuilt transiently at
## each use so no span into the context is ever stored.
public function context_settings(ctx: ref[BindingDiscoveryContext]) -> rename_overlay.RenameSettings:
    return rename_overlay.RenameSettings(
        root = ctx.root,
        platform = ctx.platform,
        mode = ctx.mode,
        roots = ctx.roots,
        overrides = ctx.normalized_overrides.as_span(),
    )


## Input validation: 1-based position, source hash, and target-alias
## conflict against the raw request overrides. Returns false on refusal.
function validate_discovery_input(
    ctx: ref[BindingDiscoveryContext],
    source: str,
    overrides: span[rename_mod.RenameSourceOverride],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    ctx.metadata.requested_line = line
    ctx.metadata.requested_column = column
    if line == 0 or column == 0:
        refuse(
            ref_of(ctx.result), line, column, "rename/invalid-position", "line and column are 1-based positive positions"
        )
        return false
    ctx.result.source_hash = sha256_source(source)
    var conflict_message = string.String.create()
    if rename_overlay.target_override_conflict(
        ctx.result.path_abs.as_str(), source, overrides, ref_of(conflict_message)
    ):
        var conflict = string.String.from_str(conflict_message.as_str())
        conflict_message.release()
        refuse(ref_of(ctx.result), line, column, "rename/target-alias-conflict", conflict.as_str())
        conflict.release()
        return false
    conflict_message.release()
    return true


## Overlay/cursor resolution: role map, clicked identifier, interpolation
## origin and unsupported-role refusal. Returns false on refusal.
function resolve_cursor_target(
    ctx: ref[BindingDiscoveryContext],
    source: str,
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    ctx.roles = rename_scope.collect_role_map(source)
    let hit = cursor.rename_identifier_at(source, line - 1, column - 1)
    if ctx.roles.incomplete or hit.state == 3:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/incomplete-traversal",
            "a format-string interpolation is nested beyond the bounded traversal depth; the complete reference and role set cannot be proven, so no rename is planned",
        )
        return false
    if hit.state == 0:
        refuse(ref_of(ctx.result), line, column, "rename/no-identifier", "no identifier at the requested position")
        return false
    let target_token = hit.token
    ctx.result.spelling = string.String.from_str(target_token.text)
    ctx.metadata.clicked_line = target_token.line
    ctx.metadata.clicked_column = target_token.column
    ctx.metadata.clicked_length = target_token.length
    ctx.metadata.has_token = true
    ctx.interpolation_origin = hit.state == 2
    ctx.hit_start_byte = hit.start_offset
    ctx.hit_end_byte = hit.end_offset
    let clicked_role = rename_scope.role_at(
        ctx.roles.spans.as_span(), hit.start_offset, hit.start_offset + target_token.length
    )
    if refuse_unsupported_role(ref_of(ctx.result), line, column, clicked_role, hit.state == 2):
        return false
    return true


## Semantic target resolution: analysis for the target document (reacquired
## from the retained workspace), binding sites, effective-binding lookup and
## the plain function-local let/var gates. Returns false on refusal.
function resolve_semantic_target(
    ctx: ref[BindingDiscoveryContext],
    source: str,
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    let doc_opt = workspace.document_analysis_for(ref_of(ctx.workspace), ctx.result.path_abs.as_str())
    if doc_opt.is_none():
        refuse(
            ref_of(ctx.result), line, column, "rename/analysis-unavailable", "no semantic analysis is available for this file"
        )
        return false
    let doc = doc_opt.unwrap()
    var analysis = doc.analysis
    ctx.result.module_name.release()
    ctx.result.module_name = string.String.from_str(analysis.module_name)
    ctx.metadata.module_resolved = true
    var map = rename_scope.build_block_map(source)
    ctx.sites = rename_scope.build_binding_sites(source, doc.ast_file, ref_of(map))
    ctx.block_map = map
    let target_index_opt = rename_scope.effective_binding(
        ctx.sites.as_span(), ctx.result.spelling.as_str(), ctx.metadata.clicked_line, ctx.metadata.clicked_column
    )
    if target_index_opt.is_none():
        refuse_retryable_nonlocal(
            ref_of(ctx.result), line, column, ctx.interpolation_origin, "the identifier is not a local binding in scope"
        )
        return false
    let target_index = target_index_opt.unwrap()
    let target_ptr = ctx.sites.get(target_index) else:
        refuse_retryable_nonlocal(
            ref_of(ctx.result), line, column, ctx.interpolation_origin, "the identifier is not a local binding in scope"
        )
        return false
    let target = unsafe: read(target_ptr)
    if target.is_toplevel:
        refuse_retryable_nonlocal(
            ref_of(ctx.result),
            line,
            column,
            ctx.interpolation_origin,
            "target is a module-level declaration; M5.1 renames function-local let/var bindings only",
        )
        return false
    if target.kind != scope_mod.BINDING_IMMUTABLE and target.kind != scope_mod.BINDING_MUTABLE:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/unsupported-target",
            "target is a parameter or a non-local binding; M5.1 renames let/var locals only",
        )
        return false
    if not rename_scope.plain_local_decl(source, target.line, ctx.result.spelling.as_str()):
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/unsupported-target",
            "declaration is not a plain top-of-line `let NAME`/`var NAME`; destructuring, parameters, loop and match bindings are unsupported",
        )
        return false
    # Discovery staging only (never published in the result): main exposed
    # the declaration line once the plain local decl was proven, with the
    # requested column until the declaration occurrence column is proven.
    ctx.metadata.has_provisional_declaration = true
    ctx.metadata.provisional_line = target.line
    ctx.metadata.provisional_column = column
    ctx.target_index = target_index
    ctx.target_line = target.line
    ctx.target_end_line = target.end_line
    return true


## Occurrence proof: classify every same-spelling occurrence once — in
## scope, ordinary role, unambiguous, same effective binding — counting
## namesakes left unchanged, and collect the exact verified ranges.
## Candidates stay in the context until `commit_verified_occurrences`;
## nothing is published to the result here. Returns false on refusal.
function prove_occurrences(
    ctx: ref[BindingDiscoveryContext],
    source: str,
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    let target_ptr = ctx.sites.get(ctx.target_index) else:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return false
    let target = unsafe: read(target_ptr)
    var occ_hit = false
    var occurrences = rename_scope.collect_occurrences(source, ctx.result.spelling.as_str(), ref_of(occ_hit))
    defer:
        occurrences.release()
    if occ_hit:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/incomplete-traversal",
            "an interpolation traversal hit the depth bound while collecting references; the reference set may be incomplete, so no rename is planned",
        )
        return false
    if not local_scope_proven(ref_of(ctx.result), source, ctx.sites.as_span(), target, line, column):
        return false
    let decl_column = rename_scope.first_occurrence_column(occurrences.as_span(), ctx.target_line) else:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return false
    ctx.metadata.provisional_column = decl_column
    var declaration_seen = false
    var selected_seen = false
    var index: ptr_uint = 0
    while index < occurrences.len():
        let occ_ptr = occurrences.get(index) else:
            break
        let occ = unsafe: read(occ_ptr)
        index += 1
        if occ.line < ctx.target_line or occ.line > ctx.target_end_line:
            continue
        if rename_scope.role_at(ctx.roles.spans.as_span(), occ.start_byte, occ.end_byte) != 0:
            continue
        if rename_scope.is_ambiguous_colon_occurrence(source, occ):
            refuse(
                ref_of(ctx.result),
                occ.line,
                occ.column,
                "rename/ambiguous-scope",
                "an occurrence in this scope is a line-leading `name:` pattern the scope walk does not classify; refusing to guess",
            )
            return false
        var same_binding = false
        match rename_scope.effective_binding(ctx.sites.as_span(), ctx.result.spelling.as_str(), occ.line, occ.column):
            Option.some as found:
                same_binding = found.value == ctx.target_index
            Option.none:
                same_binding = false
        if not same_binding:
            ctx.namesake_count += 1
            continue
        let r = range_from_occurrence(occ)
        ctx.verified.push(r)
        if occ.line == ctx.target_line and occ.column == decl_column:
            declaration_seen = true
            ctx.candidate_declaration = r
        if occ.start_byte == ctx.hit_start_byte and occ.end_byte == ctx.hit_end_byte:
            selected_seen = true
            ctx.candidate_selected = r
    if ctx.verified.len() == 0 or not declaration_seen:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return false
    if not selected_seen:
        refuse(
            ref_of(ctx.result),
            line,
            column,
            "rename/partial-reference",
            "selected occurrence is outside the proven edit set",
        )
        return false
    return true


## Commit gate: dependency proof over a freshly reacquired document
## analysis, then canonicalize the provisional ranges into the single
## authoritative verified set (sorted, exact-duplicate-collapsed,
## overlap/conflict-rejected, declaration+selected-validated), then
## project that same set to the result.  Returns false on refusal.
function commit_verified_occurrences(
    ctx: ref[BindingDiscoveryContext],
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    let doc_opt = workspace.document_analysis_for(ref_of(ctx.workspace), ctx.result.path_abs.as_str())
    if doc_opt.is_none():
        refuse(
            ref_of(ctx.result), line, column, "rename/analysis-unavailable", "no semantic analysis is available for this file"
        )
        return false
    let doc = doc_opt.unwrap()
    if refuse_if_dependency_graph_unproven(ref_of(ctx.result), ref_of(doc), line, column):
        return false
    if not canonicalize_verified_occurrences(ctx, line, column):
        return false
    var index: ptr_uint = 0
    while index < ctx.verified.len():
        let proven_ptr = ctx.verified.get(index) else:
            break
        ctx.result.occurrences.push(unsafe: read(proven_ptr))
        index += 1
    ctx.result.declaration = ctx.candidate_declaration
    ctx.result.selected = ctx.candidate_selected
    ctx.result.ok = true
    ctx.result.complete = true
    ctx.result.status = "resolved"
    return true


## Owned-result projection: deep-copy the context's verified facts into an
## independently owned `LocalBindingResult` that is safe to return after
## `ctx.release()`. Refusals project empty semantic ranges by construction.
public function projected_result(ctx: ref[BindingDiscoveryContext]) -> LocalBindingResult:
    var projected = LocalBindingResult(
        ok = ctx.result.ok,
        complete = ctx.result.complete,
        identity_retry = ctx.result.identity_retry,
        status = ctx.result.status,
        path_rel = string.String.from_str(ctx.result.path_rel.as_str()),
        path_abs = string.String.from_str(ctx.result.path_abs.as_str()),
        module_name = string.String.from_str(ctx.result.module_name.as_str()),
        spelling = string.String.from_str(ctx.result.spelling.as_str()),
        source_hash = string.String.from_str(ctx.result.source_hash.as_str()),
        declaration = ctx.result.declaration,
        selected = ctx.result.selected,
        occurrences = vec.Vec[BindingRange].create(),
        diagnostics = vec.Vec[output_mod.Diagnostic].create(),
    )
    var index: ptr_uint = 0
    while index < ctx.result.occurrences.len():
        let occ_ptr = ctx.result.occurrences.get(index) else:
            break
        projected.occurrences.push(unsafe: read(occ_ptr))
        index += 1
    index = 0
    while index < ctx.result.diagnostics.len():
        let diag_ptr = ctx.result.diagnostics.get(index) else:
            break
        let diag = unsafe: read(diag_ptr)
        index += 1
        projected.diagnostics.push(output_mod.create_diagnostic(
            diag.path.as_str(), diag.line, diag.column, diag.length,
            diag.severity.as_str(), diag.code.as_str(), diag.message.as_str(),
        ))
    return projected


## Run the one authoritative original-program discovery for a request and
## return its request-scoped context. Discovery metadata is reset on entry
## (fresh `empty_discovery`); the normalized overrides and retained
## workspace are built once here. The caller owns the returned context and
## must release it exactly once; see the module header.
public function begin_local_discovery(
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
) -> BindingDiscoveryContext:
    var normalized_overrides = rename_overlay.normalized_target_overrides(path_abs, source, overrides)
    let settings = rename_overlay.RenameSettings(
        root = package_root,
        platform = platform,
        mode = mode,
        roots = roots,
        overrides = normalized_overrides.as_span(),
    )
    var ctx = BindingDiscoveryContext(
        result = empty_result(path_rel, path_abs),
        metadata = empty_discovery(line, column),
        workspace = rename_overlay.rename_workspace(settings),
        normalized_overrides = normalized_overrides,
        roles = empty_roles(),
        block_map = empty_block_map(),
        sites = vec.Vec[rename_scope.BindingSite].create(),
        target_index = 0,
        target_line = 0,
        target_end_line = 0,
        namesake_count = 0,
        interpolation_origin = false,
        hit_start_byte = 0,
        hit_end_byte = 0,
        candidate_declaration = empty_range(),
        candidate_selected = empty_range(),
        verified = vec.Vec[BindingRange].create(),
        root = package_root,
        platform = platform,
        mode = mode,
        roots = roots,
    )
    if not validate_discovery_input(ref_of(ctx), source, overrides, line, column):
        return ctx
    if not resolve_cursor_target(ref_of(ctx), source, line, column):
        return ctx
    if not resolve_semantic_target(ref_of(ctx), source, line, column):
        return ctx
    if not prove_occurrences(ref_of(ctx), source, line, column):
        return ctx
    commit_verified_occurrences(ref_of(ctx), line, column)
    return ctx


## Public name-independent query: runs one discovery in a temporary
## request-scoped context and returns only the independently owned
## verified facts. The context (and its workspace) is released here.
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
    var ctx = begin_local_discovery(
        source, path_abs, path_rel, package_root, line, column, platform, mode, roots, overrides,
    )
    defer:
        ctx.release()
    return projected_result(ref_of(ctx))
