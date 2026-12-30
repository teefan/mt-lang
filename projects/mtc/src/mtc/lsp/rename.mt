## Rename — find all occurrences of an identifier and return a WorkspaceEdit.
##
## Token-accurate cursor resolution ensures identifiers inside string literals
## and comments are never rewritten.  A local binding keeps the scope-aware
## same-file rename via lsp.scope; every other name follows the host's
## `workspace_symbol_identity_rename_changes`: resolve the cursor's definition
## and rename each occurrence whose own definition resolves to the same
## declaration, across every open document.  A name with no resolvable
## definition falls back to the host's lexical same-file scan.
import std.fmt
import std.map as map_mod
import std.mem.heap as heap
import std.json as json
import std.str
import std.string as string
import std.vec as vec
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.lsp.cursor as cursor
import mtc.lsp.navigation as navigation
import mtc.lsp.rename_span as rename_span
import mtc.lsp.scope as scope_mod
import mtc.lsp.protocol as proto
import mtc.lsp.uri as uri_ops
import mtc.lsp.utils as utils
import mtc.lsp.workspace as workspace
import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer

## Transport-independent rename result returned by the injected rename
## service.  The concrete query-engine adapter is wired by the composition
## root (`main`), so the LSP transport layer never imports the higher-ranked
## query layer.
public struct RenameServiceEdit:
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint

public struct RenameServiceResult:
    ok: bool
    identity_retry: bool
    message: string.String
    edits: vec.Vec[RenameServiceEdit]


extending RenameServiceResult:
    public editable function release() -> void:
        this.message.release()
        this.edits.release()

## Name-independent local-rename eligibility probe result.  Returned by the
## query-side prepare service for interpolation-origin prepareRename.
public struct RenamePrepareResult:
    ok: bool
    identity_retry: bool
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint

## One open-document snapshot forwarded into a rename inspection.  The path is
## the canonical file path key (same key workspace/document_source uses) and the
## source is the current editor buffer.  Borrowed for the request scope.
public struct RenameSourceOverride:
    path: str
    source: str

## Narrow request-scoped inspection context.  Carries the effective workspace
## settings and frozen open-document overlays so the query-side rename engine
## can analyze the same bytes the LSP diagnostics see, without importing the
## mutable workspace.
public struct RenameInspectionContext:
    root: str
    platform: resolver.Platform
    mode: str
    roots: span[str]
    overrides: span[RenameSourceOverride]


## The declaration a rename targets: the declaring document path and the
## definition pipeline's 1-based line / 0-based column.
struct RenameIdentity:
    path: string.String
    line: ptr_uint
    column: ptr_uint


struct RenameEditSpan:
    doc_index: ptr_uint
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint

## Test-only fault classes for in-process verification proofs (zero effect on
## production `handle_rename`, which always passes `hook = null`).
public const FAULT_NONE: ptr_uint = 0
public const FAULT_EXTRA_EDIT: ptr_uint = 1
public const FAULT_OMITTED_EDIT: ptr_uint = 2
public const FAULT_SWAPPED_SAME_COUNT: ptr_uint = 3
public const FAULT_WRONG_DOC: ptr_uint = 4
public const FAULT_STALE_BYTES: ptr_uint = 5
public const FAULT_UNKNOWN_FACT: ptr_uint = 6
public const FAULT_CONFLICTING_ROLE: ptr_uint = 7
public const FAULT_OVERLAP: ptr_uint = 8
public const FAULT_STALE_FRESHNESS: ptr_uint = 9
## Injects a structurally valid extra edit pointing at an old-name token that
## appears inside a provider comment (not a callable site). Caller-owned test
## fault; injection is generic over the frozen snapshot/plan.
public const FAULT_EXTRA_COMMENT_EDIT: ptr_uint = 10
## Injects a structurally valid extra edit pointing at an old-name token that
## appears inside a string literal (not a callable site).
public const FAULT_EXTRA_STRING_EDIT: ptr_uint = 11
## Mutates frozen request cursor after anchor (test-only): missing/shifted/wrong length.
public const FAULT_ORIGIN_MISSING: ptr_uint = 12
public const FAULT_ORIGIN_SHIFTED: ptr_uint = 13
public const FAULT_ORIGIN_WRONG_LENGTH: ptr_uint = 14
## Post-validation faults (test-only): injected after validation, before verification.
public const FAULT_POST_ROLE_SUBSTITUTION: ptr_uint = 15
public const FAULT_POST_DUPLICATE_EDIT: ptr_uint = 16
public const FAULT_POST_OUT_OF_ORDER_EXTRA: ptr_uint = 17
public const FAULT_POST_PERMUTED_EDITS: ptr_uint = 18
public const FAULT_PROVIDER_SWAP: ptr_uint = 19

public const SWAP_REFUSAL_NONE: ptr_uint = 0
public const SWAP_REFUSAL_NO_ALTERNATE: ptr_uint = 1
public const SWAP_REFUSAL_ORIGIN_KEY_MISMATCH: ptr_uint = 2
public const SWAP_REFUSAL_ORIGIN_MISSING: ptr_uint = 3
public const SWAP_REFUSAL_ORIGIN_WRONG_LENGTH: ptr_uint = 4

## Test-only observation for orig-vs-cand callable verification.  Records the
## actual checks performed so probes can prove which guard fired without relying
## on counters alone.  Allocation-free (integers only).
public const VERIFY_REFUSAL_NONE: ptr_uint = 0
public const VERIFY_REFUSAL_ORIGINAL_KEY_MISMATCH: ptr_uint = 1
public const VERIFY_REFUSAL_ORIGIN_NOT_VISITED: ptr_uint = 2

public struct RenameVerifyObservation:
    origin_visited: ptr_uint
    original_comparisons: ptr_uint
    refusal_reason: ptr_uint

## Caller-owned, test-scoped hook for fault injection and candidate-analysis
## entry/completion counters.  Production paths pass `null` and perform zero
## global counter writes.
public struct RenameTestHook:
    fault_kind: ptr_uint
    candidate_entries: ptr_uint
    candidate_completions: ptr_uint
    swap_attempted: ptr_uint
    swap_applied: ptr_uint
    swap_refusal_stage: ptr_uint
    swap_expected_provider: string.String
    swap_actual_provider: string.String
    swap_expected_owner_module: string.String
    swap_expected_owner_name: string.String
    swap_actual_owner_module: string.String
    swap_actual_owner_name: string.String
    swap_expected_kind: ptr_uint
    swap_actual_kind: ptr_uint
    swap_expected_decl_line: ptr_uint
    swap_expected_decl_column: ptr_uint
    swap_actual_decl_line: ptr_uint
    swap_actual_decl_column: ptr_uint
    # Test-owned requested alternate identity (explicit; never inferred).
    swap_requested_provider: string.String
    swap_requested_name: string.String
    swap_requested_kind: ptr_uint
    swap_requested_decl_line: ptr_uint
    swap_requested_decl_column: ptr_uint
    swap_requested_owner_module: string.String
    swap_requested_owner_name: string.String


public function make_rename_test_hook(fault_kind: ptr_uint) -> RenameTestHook:
    return RenameTestHook(
        fault_kind = fault_kind,
        candidate_entries = 0,
        candidate_completions = 0,
        swap_attempted = 0,
        swap_applied = 0,
        swap_refusal_stage = SWAP_REFUSAL_NONE,
        swap_expected_provider = string.String.create(),
        swap_actual_provider = string.String.create(),
        swap_expected_owner_module = string.String.create(),
        swap_expected_owner_name = string.String.create(),
        swap_actual_owner_module = string.String.create(),
        swap_actual_owner_name = string.String.create(),
        swap_expected_kind = 0,
        swap_actual_kind = 0,
        swap_expected_decl_line = 0,
        swap_expected_decl_column = 0,
        swap_actual_decl_line = 0,
        swap_actual_decl_column = 0,
        swap_requested_provider = string.String.create(),
        swap_requested_name = string.String.create(),
        swap_requested_kind = 0,
        swap_requested_decl_line = 0,
        swap_requested_decl_column = 0,
        swap_requested_owner_module = string.String.create(),
        swap_requested_owner_name = string.String.create(),
    )


public function release_rename_test_hook(hook: ref[RenameTestHook]) -> void:
    hook.swap_expected_provider.release()
    hook.swap_actual_provider.release()
    hook.swap_expected_owner_module.release()
    hook.swap_expected_owner_name.release()
    hook.swap_actual_owner_module.release()
    hook.swap_actual_owner_name.release()
    hook.swap_requested_provider.release()
    hook.swap_requested_name.release()
    hook.swap_requested_owner_module.release()
    hook.swap_requested_owner_name.release()

const PLAN_ROLE_UNKNOWN: ptr_uint = 0
const PLAN_ROLE_DECL: ptr_uint = 1
const PLAN_ROLE_BARE_READ: ptr_uint = 2
const PLAN_ROLE_BARE_WRITE: ptr_uint = 3
const PLAN_ROLE_QUALIFIED: ptr_uint = 4

public struct RenamePlanEdit:
    doc_index: ptr_uint
    line: ptr_uint
    column: ptr_uint
    start_byte: ptr_uint
    length: ptr_uint
    role: ptr_uint
    binding_id: ptr_uint
    provider_doc_index: ptr_uint

## Frozen original request identity for callable rename verification.
## Kept separate from the mutable plan so verification binds to the
## user-requested declaration/cursor, not to a plan that may have been mutated.
public struct CallableRequest:
    request_path: string.String
    request_doc_index: ptr_uint
    request_line: ptr_uint
    request_column: ptr_uint
    request_length: ptr_uint
    provider_path: string.String
    provider_canonical_path: string.String
    decl_line: ptr_uint
    decl_column: ptr_uint
    old_name: string.String
    new_name: string.String
    kind: ptr_uint
    owner_module: string.String
    owner_name: string.String


extending CallableRequest:
    public editable function release() -> void:
        this.request_path.release()
        this.provider_path.release()
        this.provider_canonical_path.release()
        this.old_name.release()
        this.new_name.release()
        this.owner_module.release()
        this.owner_name.release()

public struct RenamePlan:
    callable: bool
    edits: vec.Vec[RenamePlanEdit]
    old_name: str
    new_name: str
    decl_doc_index: ptr_uint
    decl_line: ptr_uint
    decl_column: ptr_uint
    has_decl: bool
    validated: bool


struct SimpleSite:
    line: ptr_uint
    column: ptr_uint
    id: ptr_uint


## Handle textDocument/rename (production entry; no test hook, no global counters).
public function handle_rename(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
    new_name: str,
    id: json.Value,
    service: proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, nn: str, ctx: RenameInspectionContext
    ) -> RenameServiceResult,
) -> void:
    handle_rename_with_hook(ws, uri, line, character, new_name, id, service, null)


## Test-only entry point accepting a caller-owned `RenameTestHook` (counters +
## optional fault class) without env vars or global mutable production state.
public function handle_rename_test_hook(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
    new_name: str,
    id: json.Value,
    service: proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, nn: str, ctx: RenameInspectionContext
    ) -> RenameServiceResult,
    hook: ptr[RenameTestHook]?,
) -> void:
    handle_rename_with_hook(ws, uri, line, character, new_name, id, service, hook)


## Test-only convenience entry point injecting an extra-edit fault below the
## early filters so existing refusal RSS / cache-isolation probes exercise late
## candidate-verification refusal without env vars.
public function handle_rename_test_inject_bad_plan(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
    new_name: str,
    id: json.Value,
    service: proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, nn: str, ctx: RenameInspectionContext
    ) -> RenameServiceResult,
) -> void:
    var hook = make_rename_test_hook(FAULT_EXTRA_EDIT)
    defer: release_rename_test_hook(ref_of(hook))
    handle_rename_with_hook(ws, uri, line, character, new_name, id, service, ptr_of(hook))


function collect_root_views(ws: ref[workspace.Workspace], views: ref[vec.Vec[str]]) -> void:
    var i: ptr_uint = 0
    while i < ws.module_roots.len():
        let root_ptr = ws.module_roots.get(i) else:
            break
        let root = unsafe: read(root_ptr)
        views.push(root.as_str())
        i += 1


function collect_overrides(ws: ref[workspace.Workspace], items: ref[vec.Vec[RenameSourceOverride]]) -> void:
    var i: ptr_uint = 0
    while i < ws.open_doc_order.len():
        let path_ptr = ws.open_doc_order.get(i) else:
            break
        let path = unsafe: read(path_ptr)
        var key = string.String.from_str(path.as_str())
        defer:
            key.release()
        let source_ptr = ws.open_docs.get(key) else:
            i += 1
            continue
        items.push(RenameSourceOverride(
            path = path.as_str(),
            source = unsafe: read(source_ptr).as_str(),
        ))
        i += 1


function handle_rename_with_hook(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
    new_name: str,
    id: json.Value,
    service: proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, nn: str, ctx: RenameInspectionContext
    ) -> RenameServiceResult,
    hook: ptr[RenameTestHook]?,
) -> void:
    var file_path = uri_ops.file_uri_to_path(uri) else:
        proto.write_response(id, json.null_value())
        return
    defer:
        file_path.release()
    var content = ws.document_source(file_path.as_str()) else:
        proto.write_response(id, json.null_value())
        return
    defer:
        content.release()
    let source = content.as_str()
    let hit = cursor.rename_identifier_at(source, line, character)
    if hit.state == 0 or hit.state == 3:
        proto.write_response(id, json.null_value())
        return
    let target = hit.token
    let is_interpolation = (hit.state == 2)
    # Module-value name at a non-occurrence position (field decl/label etc.)
    # must not be renamed as the module value.
    if not is_interpolation:
        match workspace.analysis_entry_for(ws, file_path.as_str()):
            Option.some as epmv:
                let emv = unsafe: read(epmv.value)
                let vbmv = emv.analysis.value_binding_ids.get(target.text)
                if vbmv != null:
                    var incmv = false
                    var probemv = navigation.collect_module_value_occurrences(
                        ws, file_path.as_str(), emv.analysis.module_name, target.text, true, ref_of(incmv)
                    )
                    let inmv = if not incmv: navigation.occurrence_set_contains(
                        ref_of(probemv), file_path.as_str(), target.line, target.column
                    ) else: false
                    let probemv_len = probemv.len()
                    probemv.release()
                    if not inmv and not incmv and probemv_len > 0:
                        var msgmv = string.String.from_str("rename/incomplete: cursor is not a semantic occurrence of this module value; no WorkspaceEdit was produced")
                        proto.write_error(id, -32603, msgmv.as_str())
                        msgmv.release()
                        return
            Option.none:
                pass
    # One authoritative local-binding resolution for both declaration and
    # reference cursors, including multiline continuations: the shared,
    # validated in-memory engine (`query.rename.inspect_source`).  The old
    # line-range gate could send an actual local use on a continuation line
    # into the broad identity/lexical path, which renamed an outer shadowed
    # binding and could break the build.  The engine re-parses the unsaved
    # buffer, classifies labels/members/interpolations from exact token spans,
    # proves reference completeness and binding preservation, and returns
    # complete non-overlapping edits or a classified refusal.
    var root_views = vec.Vec[str].create()
    defer:
        root_views.release()
    collect_root_views(ws, ref_of(root_views))
    var overrides = vec.Vec[RenameSourceOverride].create()
    defer:
        overrides.release()
    collect_overrides(ws, ref_of(overrides))
    let ctx = RenameInspectionContext(
        root = ws.root_path.as_str(),
        platform = ws.platform,
        mode = ws.dependency_resolution_mode.as_str(),
        roots = root_views.as_span(),
        overrides = overrides.as_span(),
    )
    var result = service(
        source,
        file_path.as_str(),
        target.line,
        target.column,
        new_name,
        ctx,
    )
    defer:
        result.release()
    if result.ok:
        var engine_json = build_engine_edits_json(
            uri, new_name, ref_of(result.edits), source, ws.position_encoding_utf16
        )
        proto.write_response_raw(id, engine_json.as_str())
        engine_json.release()
        return
    # The engine refused.  Only a proven non-local/definition-identity target
    # (a resolved method, imported/qualified function or module-level symbol
    # the engine flags for identity retry) may use the cross-document identity
    # rename, and only when navigation resolves its definition and every edit
    # is identity-matched.  Local safety refusals (capture, incomplete
    # traversal, ambiguous scope, labels, parameters), unresolved/ambiguous
    # identity, and any interpolated reference that cannot be proven complete
    # fail closed with zero edits.  There is no broad spelling/lexical fallback.
    # Interpolation origins must never reach identity retry (B7/module-value).
    if (not is_interpolation) and result.identity_retry:
        match resolve_rename_identity(ws, uri, line, character):
            Option.some as identity:
                var incomplete = false
                var closed_def = false
                var partial = false
                var collision = false
                var identity_json = build_identity_edits_json(
                    ws,
                    file_path.as_str(),
                    uri,
                    target.text,
                    new_name,
                    identity.value,
                    file_path.as_str(),
                    target.line,
                    target.column,
                    target.length,
                    ref_of(incomplete),
                    ref_of(closed_def),
                    ref_of(partial),
                    ref_of(collision),
                    hook,
                )
                if not incomplete and not closed_def and not partial and not collision and identity_json.len() > 0:
                    proto.write_response_raw(id, identity_json.as_str())
                    identity_json.release()
                    identity.value.path.release()
                    return
                identity_json.release()
                identity.value.path.release()
                if closed_def:
                    var closed_msg = string.String.from_str("rename/incomplete: the resolved declaration document is not open or editable; no WorkspaceEdit was produced")
                    proto.write_error(id, -32603, closed_msg.as_str())
                    closed_msg.release()
                    return
                if collision:
                    var collision_msg = string.String.from_str("rename/incomplete: the destination name cannot be bound safely: it is already declared in the target owner/namespace, or it would be captured by an existing local binding; renaming would silently rebind or shadow an existing declaration, so no WorkspaceEdit was produced")
                    proto.write_error(id, -32603, collision_msg.as_str())
                    collision_msg.release()
                    return
                if partial:
                    var partial_msg = string.String.from_str("rename/incomplete: the resolved declaration and all proven references could not be renamed together; the exact declaration span or a bound reference is missing from the proven edit set, so no WorkspaceEdit was produced")
                    proto.write_error(id, -32603, partial_msg.as_str())
                    partial_msg.release()
                    return
                if incomplete:
                    var incomplete_msg = string.String.from_str("rename/incomplete: an interpolated reference to this symbol could not be proven complete; no WorkspaceEdit was produced")
                    proto.write_error(id, -32603, incomplete_msg.as_str())
                    incomplete_msg.release()
                    return
            Option.none:
                # Identity resolved but produced no proven edits: fall through
                # to the engine refusal below rather than lexical spelling.
                pass
    var refusal = string.String.from_str("rename/incomplete: ")
    if result.message.len() > 0:
        refusal.append(result.message.as_str())
    else:
        refusal.append("the validated in-memory rename plan was refused; no WorkspaceEdit was produced")
    proto.write_error(id, -32603, refusal.as_str())
    refusal.release()


## The cursor's definition, as the identity each candidate must match.  None
## when the definition pipeline answers nothing (the host then falls through to
## its lexical rename).
function resolve_rename_identity(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
) -> Option[RenameIdentity]:
    var payload = navigation.resolve_cursor_at(ws, uri, line, character, false) else:
        return Option[RenameIdentity].none
    payload.hover_text.release()
    payload.docs.release()
    payload.from_modules.release()
    if payload.line == 0:
        payload.target_uri.release()
        return Option[RenameIdentity].none
    var path = string.String.create()
    if payload.target_uri.len() > 0:
        match uri_ops.file_uri_to_path(payload.target_uri.as_str()):
            Option.some as resolved_path:
                path.append(resolved_path.value.as_str())
                resolved_path.value.release()
            Option.none:
                path.append(payload.target_uri.as_str())
    else:
        match uri_ops.file_uri_to_path(uri):
            Option.some as resolved_path:
                path.append(resolved_path.value.as_str())
                resolved_path.value.release()
            Option.none:
                path.append(uri)
    payload.target_uri.release()
    return Option[RenameIdentity].some(value = RenameIdentity(
        path = path, line = payload.line, column = payload.column
    ))


## The `{"changes":{…}}` edit set: every occurrence of `name` in the seed
## document and in each open document whose own definition resolves to
## `identity`.  Empty when no occurrence matches, so the caller can fall back.
function build_identity_edits_json(
    ws: ref[workspace.Workspace],
    seed_path: str,
    seed_uri: str,
    name: str,
    new_name: str,
    identity: RenameIdentity,
    request_path: str,
    request_line: ptr_uint,
    request_column: ptr_uint,
    request_length: ptr_uint,
    incomplete: ref[bool],
    closed_def: ref[bool],
    partial: ref[bool],
    collision: ref[bool],
    hook: ptr[RenameTestHook]?,
) -> string.String:
    let open_paths = ws.open_paths_in_order()
    # Frozen document list for this request: seed first, then open documents in
    # order (excluding the seed).  Each document gets a stable index used by
    # edit spans and candidate analysis.
    var doc_paths = vec.Vec[string.String].create()
    doc_paths.push(string.String.from_str(seed_path))
    var dpi: ptr_uint = 0
    while dpi < open_paths.len:
        let dp = unsafe: read(open_paths.data + dpi).as_str()
        if not dp.equal(seed_path):
            doc_paths.push(string.String.from_str(dp))
        dpi += 1
    defer:
        var rdpi: ptr_uint = 0
        while rdpi < doc_paths.len():
            let rds = unsafe: read(doc_paths.data + rdpi)
            rds.release()
            rdpi += 1
        doc_paths.release()
    # Classify the resolved declaration from parsed compiler facts (the AST
    # extending-block owner and the definition index's keyword kind), never from
    # the initiating cursor's syntactic role or source indentation.  The policy is
    # identical from a reference and a declaration cursor.  Methods and type-owned
    # fields are only reached through a receiver/dot, so a bare same-named token is
    # a competing local/parameter; free functions and module constants/globals also
    # have legitimate bare intra-module uses.  Anything uncertain fails safe with
    # bare exclusion and the completeness gate's zero-edit refusal.
    var kind = classify_identity_kind(ws, identity, name)
    var exclude_bare = true
    if kind == 2z or kind == 4z:
        exclude_bare = false
    # The outer occurrence scan cannot see inside f-string interpolations.
    # If the seed or any open document references `name` in an interpolation
    # (or hit the interpolation depth bound), the identity edit set would be
    # partial: signal the caller to refuse the whole rename with zero edits.
    # Kind 4 uses the semantic occurrence set, not text scan.
    if kind != 4z:
        if identity_doc_interpolation_incomplete(ws, seed_path, name):
            read(incomplete) = true
            return string.String.create()
        var spi: ptr_uint = 0
        while spi < open_paths.len:
            let scan_path = unsafe: read(open_paths.data + spi).as_str()
            if not scan_path.equal(seed_path) and identity_doc_interpolation_incomplete(ws, scan_path, name):
                read(incomplete) = true
                return string.String.create()
            spi += 1
    # The resolved definition document must be an editable buffer.  If it is
    # not the seed and is not an open document (e.g. an imported module the
    # client never opened), its declaration span cannot be proven or edited:
    # refuse the whole rename rather than return a partial use-only edit set.
    if not seed_path.equal(identity.path.as_str()):
        var def_available = false
        var cdi: ptr_uint = 0
        while cdi < open_paths.len:
            let open_path = unsafe: read(open_paths.data + cdi).as_str()
            if open_path.equal(identity.path.as_str()):
                def_available = true
            cdi += 1
        if not def_available:
            read(closed_def) = true
            return string.String.create()
    # Destination collision: an instance-method rename must not rebind a name the
    # same owner/namespace already declares (sum -> points when Sample already has
    # points()).  Refuse before emitting any WorkspaceEdit; a same-named method on a
    # different type does not match because method_sigs keys are Type.method.  Only
    # a positive semantic collision refuses; unavailable analysis never blocks.
    if kind == 1z and not new_name.equal(name):
        match navigation.definition_owner_name(ws, identity.path.as_str(), identity.line):
            Option.some as owner:
                let collides = navigation.type_declares_method(
                    ws, identity.path.as_str(), owner.value.as_str(), new_name
                )
                owner.value.release()
                if collides:
                    read(collision) = true
                    return string.String.create()
            Option.none:
                pass
    # Module-scope destination duplicate: a free function or module
    # constant/global must not be renamed to a name the same module already
    # declares (score -> an existing points(), BONUS -> an existing REWARD).
    # Methods are type-namespaced and handled by the owner collision above.
    if (kind == 2z or kind == 4z) and not new_name.equal(name):
        if navigation.module_declares_name(ws, identity.path.as_str(), new_name):
            read(collision) = true
            return string.String.create()
    if kind == 4z:
        return handle_module_value_identity_rename(
            ws, name, new_name, identity, incomplete, closed_def, partial, collision, hook
        )
    if kind == 1z or kind == 2z:
        return plan_callable_rename(
            ws,
            identity,
            name,
            new_name,
            exclude_bare,
            request_path,
            request_line,
            request_column,
            request_length,
            incomplete,
            partial,
            collision,
            hook,
        )

    var result = string.String.create()
    result.append("{\"changes\":{")
    var first_doc = true
    var def_included = false
    var total_edits: ptr_uint = 0
    var total_uses: ptr_uint = 0
    total_uses += count_resolved_identity_uses(ws, seed_path, seed_uri, name, identity, exclude_bare)
    var all_spans = vec.Vec[RenameEditSpan].create()
    defer:
        all_spans.release()
    var seed_edit_count: ptr_uint = 0
    var seed_json = identity_document_edits(
        ws, seed_path, seed_uri, name, new_name, identity, exclude_bare, ref_of(def_included), collision, ref_of(seed_edit_count), ref_of(all_spans), 0z
    )
    total_edits += seed_edit_count
    if seed_json.len() > 0:
        append_document_changes(ref_of(result), seed_uri, ref_of(seed_json), ref_of(first_doc))
        seed_json.release()
    else:
        seed_json.release()
    var pi: ptr_uint = 0
    while pi < open_paths.len:
        let path = unsafe: read(open_paths.data + pi).as_str()
        if not path.equal(seed_path):
            var doc_uri = navigation.file_uri_for_path(path)
            total_uses += count_resolved_identity_uses(ws, path, doc_uri.as_str(), name, identity, exclude_bare)
            # find doc_index for this path
            var doc_index: ptr_uint = 0
            var di: ptr_uint = 0
            while di < doc_paths.len():
                let dpp = unsafe: read(doc_paths.data + di).as_str()
                if dpp.equal(path):
                    doc_index = di
                    break
                di += 1
            var doc_edit_count: ptr_uint = 0
            var doc_json = identity_document_edits(
                ws, path, doc_uri.as_str(), name, new_name, identity, exclude_bare, ref_of(def_included), collision, ref_of(doc_edit_count), ref_of(all_spans), doc_index
            )
            total_edits += doc_edit_count
            if doc_json.len() > 0:
                append_document_changes(ref_of(result), doc_uri.as_str(), ref_of(doc_json), ref_of(first_doc))
                doc_json.release()
            else:
                doc_json.release()
            doc_uri.release()
        pi += 1
    if read(collision):
        # A per-use destination check (local capture) failed after edit
        # enumeration began; discard the partial JSON and refuse atomically.
        result.release()
        return string.String.create()
    if total_edits != total_uses:
        # Independent enumeration found a different number of resolved uses
        # than edits produced: an edit was omitted (or an extra added).  Refuse
        # atomically with zero edits rather than emit a partial plan.
        read(partial) = true
        result.release()
        return string.String.create()
    if first_doc:
        # No occurrence resolved to the target: let the caller fall back.
        result.release()
        return string.String.create()
    if not def_included:
        # The definition document is editable and references were found, but
        # the exact declaration span was not among the proven edits (e.g. a
        # field whose struct declaration and constructor labels cannot all be
        # renamed).  The plan is partial: refuse atomically with zero edits.
        read(partial) = true
        result.release()
        return string.String.create()
    result.append("}}")
    return result


## Whether `path`'s current buffer has an fstring interpolation that hides a
## reference to `name` (or hit the interpolation depth bound).  Such references
## are invisible to the outer identity occurrence scan, so the whole identity
## rename must be refused rather than emit partial outer-only edits.
function identity_doc_interpolation_incomplete(ws: ref[workspace.Workspace], path: str, name: str) -> bool:
    var incomplete = false
    let content_opt = ws.document_source(path)
    if content_opt.is_some():
        var content = content_opt.unwrap()
        incomplete = cursor.interpolation_rename_incomplete(content.as_str(), name)
        content.release()
    return incomplete


## One document's edit array for the identity rename, or an empty string when
## none of its occurrences resolves to `identity`.
function identity_document_edits(
    ws: ref[workspace.Workspace],
    path: str,
    doc_uri: str,
    name: str,
    new_name: str,
    identity: RenameIdentity,
    exclude_bare: bool,
    def_included: ref[bool],
    dest_conflict: ref[bool],
    edit_count: ref[ptr_uint],
    spans: ref[vec.Vec[RenameEditSpan]],
    doc_index: ptr_uint,
) -> string.String:
    var edits = string.String.create()
    let content_opt = ws.document_source(path)
    if content_opt.is_some():
        var content = content_opt.unwrap()
        var lines = utils.split_lines(content.as_str())
        var occurrences = cursor.identifier_occurrences(content.as_str(), name)
        var oi: ptr_uint = 0
        while oi < occurrences.len():
            let op = occurrences.get(oi) else:
                break
            let occ = unsafe: read(op)
            let occ_role = occurrence_member_role(ref_of(lines), occ)
            var include_occ = true
            let at_decl_span = occ.line == identity.line and occ.column == identity.column + 1z
            let is_def_decl = path.equal(identity.path.as_str()) and at_decl_span
            if exclude_bare and occ_role == 0z:
                # For a method/field target a bare token is a competing local,
                # parameter or label, never a receiver member reference; the
                # shared index can mis-resolve a same-named bare local to the
                # method.  Dot-accesses and the definition name are role 1/2
                # and still identity-match below; free functions pass
                # exclude_bare=false so proven intra-module bare calls match.
                include_occ = false
            # A declaration-name occurrence that is not the target declaration is
            # a different symbol (e.g. a struct field sharing a module-const name).
            if occ_role == 2z and not is_def_decl:
                include_occ = false
            if include_occ and occurrence_matches_identity(ws, path, doc_uri, content.as_str(), occ, identity):
                if edits.len() > 0:
                    edits.append(",")
                append_edit_span(ref_of(edits), occ, new_name, ref_of(lines), ws.position_encoding_utf16)
                read(edit_count) += 1
                spans.push(RenameEditSpan(
                    doc_index = doc_index, line = occ.line, column = occ.column, length = occ.length
                ))
                if is_def_decl:
                    read(def_included) = true
                # A bare included use that would be captured by an existing
                # local/parameter of the destination name is unsafe (the rename
                # would bind to that local instead of the module/type identity).
                if occ_role == 0z and not read(dest_conflict):
                    if navigation.local_name_captures_at(ws, path, occ.line, new_name):
                        read(dest_conflict) = true
            oi += 1
        occurrences.release()
        lines.release()
        content.release()
    return edits


## Independently enumerate resolved uses of `identity` in one document.  This
## is a separate code path from identity_document_edits: it counts occurrences
## whose definition resolves to identity, applying the same bare-exclusion
## policy, so a missing edit (omission) is detectable even when the planner's
## own enumeration is wrong.  Returns the count only; no edits are produced.
function count_resolved_identity_uses(
    ws: ref[workspace.Workspace],
    path: str,
    doc_uri: str,
    name: str,
    identity: RenameIdentity,
    exclude_bare: bool,
) -> ptr_uint:
    var count: ptr_uint = 0
    let content_opt = ws.document_source(path)
    if content_opt.is_some():
        var content = content_opt.unwrap()
        var lines = utils.split_lines(content.as_str())
        var occurrences = cursor.identifier_occurrences(content.as_str(), name)
        var oi: ptr_uint = 0
        while oi < occurrences.len():
            let op = occurrences.get(oi) else:
                break
            let occ = unsafe: read(op)
            let occ_role = occurrence_member_role(ref_of(lines), occ)
            var include_occ = true
            let at_decl_span = occ.line == identity.line and occ.column == identity.column + 1z
            let is_def_decl = path.equal(identity.path.as_str()) and at_decl_span
            if exclude_bare and occ_role == 0z:
                include_occ = false
            if occ_role == 2z and not is_def_decl:
                include_occ = false
            if include_occ and occurrence_matches_identity(ws, path, doc_uri, content.as_str(), occ, identity):
                count += 1
            oi += 1
        occurrences.release()
        lines.release()
        content.release()
    return count


## Read an identifier site's 1-based line/column by reinterpreting its node
## pointer.  Returns (0,0)-equivalent 0 when the node is not an expr_identifier.
function site_line(node: ptr_uint) -> ptr_uint:
    let ep = unsafe: reinterpret[ptr[ast.Expr]](node)
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return id.line
            _:
                return 0


function site_column(node: ptr_uint) -> ptr_uint:
    let ep = unsafe: reinterpret[ptr[ast.Expr]](node)
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as id:
                return id.column
            _:
                return 0


function bytes_match_at_lsp(text: str, offset: ptr_uint, needle: str) -> bool:
    if offset + needle.len > text.len:
        return false
    var i: ptr_uint = 0
    while i < needle.len:
        if text.byte_at(offset + i) != needle.byte_at(i):
            return false
        i += 1
    return true


function byte_offset_to_line_col_fast(
    starts: span[ptr_uint],
    offset: ptr_uint,
    out_line: ref[ptr_uint],
    out_col: ref[ptr_uint],
) -> void:
    rename_span.byte_offset_to_line_col_fast(starts, offset, out_line, out_col)


## Orchestrate the DESIGN C/D module-value rename pipeline:
##   1. Freeze reachable documents, roots, sources, versions, and import edges.
##   2. Collect semantic occurrences (reusing the frozen snapshot).
##   3. Build, sort, deduplicate, and validate one immutable `RenamePlan`.
##   4. Verify isolated original-vs-candidate programs across every affected
##      open root (`cache=null`, `require_resolved_imports=true`, complete
##      source overrides) with zero live cache mutation.
##   5. Recheck open-document freshness against live workspace state.
##   6. Serialize ONLY the validated `RenamePlan`.
function handle_module_value_identity_rename(
    ws: ref[workspace.Workspace],
    name: str,
    new_name: str,
    identity: RenameIdentity,
    incomplete: ref[bool],
    closed_def: ref[bool],
    partial: ref[bool],
    collision: ref[bool],
    hook: ptr[RenameTestHook]?,
) -> string.String:
    let open_paths = ws.open_paths_in_order()
    var snapshot = navigation.build_frozen_program_snapshot(ws, identity.path.as_str(), open_paths)
    defer: snapshot.release()
    if snapshot.incomplete or not snapshot.has_provider:
        read(incomplete) = true
        return string.String.create()
    let prov_doc = unsafe: read(snapshot.docs.data + snapshot.provider_index)
    if not prov_doc.is_open or not prov_doc.has_source:
        read(closed_def) = true
        return string.String.create()
    let prov_entry_opt = workspace.analysis_entry_for(ws, prov_doc.path.as_str())
    let prov_entry_ptr = prov_entry_opt else:
        read(incomplete) = true
        return string.String.create()
    let prov_entry = unsafe: read(prov_entry_ptr)
    let prov_mod = prov_entry.analysis.module_name
    let decl_id_ptr = prov_entry.analysis.value_binding_ids.get(name)
    if decl_id_ptr == null:
        read(partial) = true
        return string.String.create()
    let decl_id = unsafe: read(decl_id_ptr)

    var occs_incomplete = false
    var occs = navigation.collect_module_value_occurrences_with_snapshot(
        ws, prov_doc.path.as_str(), prov_mod, name, true, ref_of(occs_incomplete), ptr_of(snapshot)
    )
    defer: occs.release()
    if occs_incomplete:
        read(incomplete) = true
        return string.String.create()
    if occs.len() == 0:
        return string.String.create()

    # Early lexical capture check on bare uses (preserves collision classification).
    var ci: ptr_uint = 0
    while ci < occs.len():
        let occ = unsafe: read(occs.data + ci)
        ci += 1
        if occ.role == navigation.MODULE_VALUE_BARE_READ or occ.role == navigation.MODULE_VALUE_BARE_WRITE:
            if navigation.local_name_captures_at(ws, occ.path, occ.line, new_name):
                read(collision) = true
                return string.String.create()

    var plan = build_module_value_plan(ref_of(snapshot), ref_of(occs), name, new_name, decl_id, identity)
    defer: plan.edits.release()
    return publish_identity_plan(ws, ref_of(snapshot), ref_of(plan), incomplete, partial, hook, null)


public function publish_identity_plan(
    ws: ref[workspace.Workspace],
    snapshot: ref[navigation.FrozenProgramSnapshot],
    plan: ref[RenamePlan],
    incomplete: ref[bool],
    partial: ref[bool],
    hook: ptr[RenameTestHook]?,
    callable_req: ptr[CallableRequest]?,
) -> string.String:
    if hook != null:
        inject_pre_validation_fault(plan, snapshot, unsafe: read(hook).fault_kind)
    if not validate_rename_plan(plan, snapshot):
        read(partial) = true
        return string.String.create()
    if hook != null:
        inject_post_validation_fault(plan, snapshot, unsafe: read(hook).fault_kind)
    if not verify_rename_plan_original_vs_candidate(snapshot, plan, hook, callable_req, null):
        read(partial) = true
        return string.String.create()
    if hook != null and unsafe: read(hook).fault_kind == FAULT_STALE_FRESHNESS:
        unsafe: read(snapshot.docs.data + snapshot.provider_index).content_hash ^= 1
    if not snapshot_is_fresh(ws, snapshot):
        read(incomplete) = true
        return string.String.create()
    return serialize_validated_plan(plan, snapshot)


## Transitional collector. Verify the complete open edit set against every
## affected root, including closed importers, before serializing any edits.
function find_callable_identity_key(
    ws: ref[workspace.Workspace],
    identity: RenameIdentity,
    name: str,
) -> Option[analyzer.CallableDeclKey]:
    let entry_opt = workspace.analysis_entry_for(ws, identity.path.as_str()) else:
        return Option[analyzer.CallableDeclKey].none
    let entry = unsafe: read(entry_opt)
    var ana = entry.analysis
    let decl_col = identity.column + 1z
    let site = analyzer.callable_site_at(ref_of(ana), identity.line, decl_col) else:
        return Option[analyzer.CallableDeclKey].none
    if site.length != name.len:
        return Option[analyzer.CallableDeclKey].none
    return analyzer.callable_decl_by_index(ref_of(ana), site.decl_index)


function line_col_to_byte_fast(starts: span[ptr_uint], src_len: ptr_uint, line0: ptr_uint, col0: ptr_uint) -> ptr_uint:
    return rename_span.line_col_to_byte_fast(starts, src_len, line0, col0)


public function collect_callable_plan_edits(
    ws: ref[workspace.Workspace],
    snap: ref[navigation.FrozenProgramSnapshot],
    plan: ref[RenamePlan],
    target_key: analyzer.CallableDeclKey,
    name: str,
    new_name: str,
    provider_doc_index: ptr_uint,
    incomplete: ref[bool],
    partial: ref[bool],
    collision: ref[bool],
) -> bool:
    var di: ptr_uint = 0
    while di < snap.docs.len():
        let idx = di
        di += 1
        let doc = unsafe: read(snap.docs.data + idx)
        if not doc.is_open:
            continue
        let src = doc.source.as_str()
        let path = doc.path.as_str()
        let entry_opt = workspace.analysis_entry_for(ws, path) else:
            continue
        let entry = unsafe: read(entry_opt)
        var ana = entry.analysis
        var lines = utils.split_lines(src)
        var line_starts = utils.build_line_starts(src)
        var bindings = scope_mod.collect_bindings(src, ana.source_file)
        defer:
            lines.release()
            line_starts.release()
            bindings.release()
        var si: ptr_uint = 0
        while si < ana.callable_sites.len():
            let site = unsafe: read(ana.callable_sites.data + si)
            si += 1
            if site.length != name.len:
                continue
            let key = analyzer.callable_decl_by_index(ref_of(ana), site.decl_index) else:
                read(partial) = true
                return false
            if not analyzer.callable_decl_key_equal(key, target_key):
                continue
            let occ = cursor.CursorToken(line = site.line, column = site.column, length = site.length, text = name)
            let occ_role = occurrence_member_role(ref_of(lines), occ)
            if occ_role == 0z and scope_mod.local_binding_line(ref_of(bindings), new_name, site.line).is_some():
                read(collision) = true
                return false
            let edit_role = callable_role_to_plan_role(site.role)
            if edit_role == PLAN_ROLE_UNKNOWN:
                read(partial) = true
                return false
            if edit_role == PLAN_ROLE_DECL:
                plan.has_decl = true
            plan.edits.push(RenamePlanEdit(
                doc_index = idx, line = site.line, column = site.column,
                start_byte = line_col_to_byte_fast(line_starts.as_span(), src.len, site.line - 1, site.column - 1),
                length = site.length, role = edit_role,
                binding_id = 0, provider_doc_index = provider_doc_index,
            ))
    return true


function select_test_alternate(
    ws: ref[workspace.Workspace],
    snap: ref[navigation.FrozenProgramSnapshot],
    target_key: analyzer.CallableDeclKey,
    hook: ptr[RenameTestHook],
) -> Option[analyzer.CallableDeclKey]:
    # Deterministic test-only injection: resolve the explicitly requested
    # alternate identity once. Never scan for "any other same-named decl".
    let req_provider = unsafe: read(hook).swap_requested_provider.as_str()
    if req_provider.len == 0:
        return Option[analyzer.CallableDeclKey].none
    var alt_doc_index = snap.docs.len()
    var alt_doc_matches: ptr_uint = 0
    var di_swap: ptr_uint = 0
    while di_swap < snap.docs.len():
        let dp = unsafe: read(snap.docs.data + di_swap)
        if dp.path.as_str().equal(req_provider) or dp.canonical_path.as_str().equal(req_provider):
            alt_doc_matches += 1
            alt_doc_index = di_swap
        di_swap += 1
    if alt_doc_matches != 1 or alt_doc_index >= snap.docs.len() or alt_doc_index == snap.provider_index:
        return Option[analyzer.CallableDeclKey].none
    let doc_swap = unsafe: read(snap.docs.data + alt_doc_index)
    let entry_swap_opt = workspace.analysis_entry_for(ws, doc_swap.path.as_str()) else:
        return Option[analyzer.CallableDeclKey].none
    let entry_swap = unsafe: read(entry_swap_opt)
    var ana_swap = entry_swap.analysis
    let req_name = unsafe: read(hook).swap_requested_name.as_str()
    let req_kind = unsafe: read(hook).swap_requested_kind
    let req_line = unsafe: read(hook).swap_requested_decl_line
    let req_col = unsafe: read(hook).swap_requested_decl_column
    let req_owner_mod = unsafe: read(hook).swap_requested_owner_module.as_str()
    let req_owner_name = unsafe: read(hook).swap_requested_owner_name.as_str()
    var match_index: ptr_uint = 0
    var match_count: ptr_uint = 0
    var si_swap: ptr_uint = 0
    while si_swap < ana_swap.callable_decls.len():
        let d2 = unsafe: read(ana_swap.callable_decls.data + si_swap)
        let is_match = (
            d2.name.equal(req_name)
            and d2.provider_module.equal(ana_swap.module_name)
            and d2.kind == target_key.kind
            and d2.kind == req_kind
            and d2.line == req_line
            and d2.column == req_col
            and d2.owner_module.equal(req_owner_mod)
            and d2.owner_name.equal(req_owner_name)
        )
        if is_match:
            match_index = si_swap
            match_count += 1
        si_swap += 1
    if match_count != 1:
        return Option[analyzer.CallableDeclKey].none
    let d2 = unsafe: read(ana_swap.callable_decls.data + match_index)
    if analyzer.callable_decl_key_equal(d2, target_key):
        return Option[analyzer.CallableDeclKey].none
    unsafe:
        read(hook).swap_applied = 1
        read(hook).swap_actual_provider.clear()
        read(hook).swap_actual_provider.append(doc_swap.path.as_str())
        read(hook).swap_actual_owner_module.clear()
        read(hook).swap_actual_owner_module.append(d2.owner_module)
        read(hook).swap_actual_owner_name.clear()
        read(hook).swap_actual_owner_name.append(d2.owner_name)
        read(hook).swap_actual_kind = d2.kind
        read(hook).swap_actual_decl_line = d2.line
        read(hook).swap_actual_decl_column = d2.column
    return Option[analyzer.CallableDeclKey].some(value = d2)


function plan_callable_rename(
    ws: ref[workspace.Workspace],
    identity: RenameIdentity,
    name: str,
    new_name: str,
    exclude_bare: bool,
    request_path: str,
    request_line: ptr_uint,
    request_column: ptr_uint,
    request_length: ptr_uint,
    incomplete: ref[bool],
    partial: ref[bool],
    collision: ref[bool],
    hook: ptr[RenameTestHook]?,
) -> string.String:
    let paths = ws.open_paths_in_order()
    var snap = navigation.build_frozen_program_snapshot(ws, identity.path.as_str(), paths)
    defer: snap.release()
    if snap.incomplete or not snap.has_provider:
        read(incomplete) = true
        return string.String.create()
    var plan = RenamePlan(
        callable = true, edits = vec.Vec[RenamePlanEdit].create(),
        old_name = name, new_name = new_name, decl_doc_index = snap.provider_index,
        decl_line = identity.line, decl_column = identity.column + 1z,
        has_decl = false, validated = false,
    )
    defer: plan.edits.release()

    # Semantic-table plan (authoritative): required edit set is all callable
    # sites bound to the resolved declaration key.
    let target_key_opt = find_callable_identity_key(ws, identity, name)
    if target_key_opt.is_some():
        var target_key = target_key_opt.unwrap()
        if hook != null and unsafe: read(hook).fault_kind == FAULT_PROVIDER_SWAP:
            unsafe:
                read(hook).swap_attempted = 1
                read(hook).swap_applied = 0
                read(hook).swap_refusal_stage = SWAP_REFUSAL_NONE
                read(hook).swap_expected_provider.clear()
                let expected_provider_doc = unsafe: read(snap.docs.data + snap.provider_index)
                read(hook).swap_expected_provider.append(expected_provider_doc.path.as_str())
                read(hook).swap_actual_provider.clear()
                read(hook).swap_expected_owner_module.clear()
                read(hook).swap_expected_owner_module.append(target_key.owner_module)
                read(hook).swap_expected_owner_name.clear()
                read(hook).swap_expected_owner_name.append(target_key.owner_name)
                read(hook).swap_actual_owner_module.clear()
                read(hook).swap_actual_owner_name.clear()
                read(hook).swap_expected_kind = target_key.kind
                read(hook).swap_actual_kind = 0
                read(hook).swap_expected_decl_line = target_key.line
                read(hook).swap_expected_decl_column = target_key.column
                read(hook).swap_actual_decl_line = 0
                read(hook).swap_actual_decl_column = 0
            let alternate = select_test_alternate(ws, ref_of(snap), target_key, hook) else:
                unsafe: read(hook).swap_refusal_stage = SWAP_REFUSAL_NO_ALTERNATE
                read(partial) = true
                return string.String.create()
            target_key = alternate
        # Anchor the original request cursor before any mutable-plan fault injection.
        let req_entry = workspace.analysis_entry_for(ws, request_path) else:
            if hook != null and unsafe: read(hook).fault_kind == FAULT_PROVIDER_SWAP:
                unsafe: read(hook).swap_refusal_stage = SWAP_REFUSAL_ORIGIN_MISSING
            read(partial) = true
            return string.String.create()
        var req_ana = unsafe: read(req_entry).analysis
        let origin_site = analyzer.callable_site_at(ref_of(req_ana), request_line, request_column) else:
            if hook != null and unsafe: read(hook).fault_kind == FAULT_PROVIDER_SWAP:
                unsafe: read(hook).swap_refusal_stage = SWAP_REFUSAL_ORIGIN_MISSING
            read(partial) = true
            return string.String.create()
        if origin_site.length != request_length:
            if hook != null and unsafe: read(hook).fault_kind == FAULT_PROVIDER_SWAP:
                unsafe: read(hook).swap_refusal_stage = SWAP_REFUSAL_ORIGIN_WRONG_LENGTH
            read(partial) = true
            return string.String.create()
        let origin_key = analyzer.callable_decl_by_index(ref_of(req_ana), origin_site.decl_index) else:
            if hook != null and unsafe: read(hook).fault_kind == FAULT_PROVIDER_SWAP:
                unsafe: read(hook).swap_refusal_stage = SWAP_REFUSAL_ORIGIN_MISSING
            read(partial) = true
            return string.String.create()
        if not analyzer.callable_decl_key_equal(origin_key, target_key):
            if hook != null and unsafe: read(hook).fault_kind == FAULT_PROVIDER_SWAP:
                unsafe: read(hook).swap_refusal_stage = SWAP_REFUSAL_ORIGIN_KEY_MISMATCH
            read(partial) = true
            return string.String.create()
        # Test-only origin faults: mutate the frozen request AFTER anchor.
        var req_line = request_line
        var req_col = request_column
        var req_len = request_length
        if hook != null:
            let hk = unsafe: read(hook).fault_kind
            if hk == FAULT_ORIGIN_MISSING:
                req_line = 9999z
            else if hk == FAULT_ORIGIN_SHIFTED:
                req_col = request_column + 1z
            else if hk == FAULT_ORIGIN_WRONG_LENGTH:
                req_len = request_length + 1z
        let prov_doc = unsafe: read(snap.docs.data + snap.provider_index)
        var req_doc_index = snap.docs.len()
        var rdi: ptr_uint = 0
        while rdi < snap.docs.len():
            let d = unsafe: read(snap.docs.data + rdi)
            if d.path.as_str().equal(request_path) or d.canonical_path.as_str().equal(request_path):
                if req_doc_index != snap.docs.len() and req_doc_index != rdi:
                    read(partial) = true
                    return string.String.create()
                req_doc_index = rdi
            rdi += 1
        if req_doc_index >= snap.docs.len():
            read(partial) = true
            return string.String.create()
        var req = CallableRequest(
            request_path = string.String.from_str(request_path),
            request_doc_index = req_doc_index,
            request_line = req_line,
            request_column = req_col,
            request_length = req_len,
            provider_path = string.String.from_str(prov_doc.path.as_str()),
            provider_canonical_path = string.String.from_str(prov_doc.canonical_path.as_str()),
            decl_line = identity.line,
            decl_column = identity.column + 1z,
            old_name = string.String.from_str(name),
            new_name = string.String.from_str(new_name),
            kind = target_key.kind,
            owner_module = string.String.from_str(target_key.owner_module),
            owner_name = string.String.from_str(target_key.owner_name),
        )
        defer: req.release()
        if not collect_callable_plan_edits(
            ws, snap, plan, target_key, name, new_name, snap.provider_index, incomplete, partial, collision
        ):
            return string.String.create()
        return publish_identity_plan(ws, ref_of(snap), ref_of(plan), incomplete, partial, hook, ptr_of(req))

    # An unproven callable cannot authorize a lexical edit.
    read(partial) = true
    return string.String.create()


function map_occ_role_to_plan_role(occ_role: ptr_uint) -> ptr_uint:
    if occ_role == navigation.MODULE_VALUE_DECL:
        return PLAN_ROLE_DECL
    if occ_role == navigation.MODULE_VALUE_BARE_READ:
        return PLAN_ROLE_BARE_READ
    if occ_role == navigation.MODULE_VALUE_BARE_WRITE:
        return PLAN_ROLE_BARE_WRITE
    if occ_role == navigation.MODULE_VALUE_QUALIFIED:
        return PLAN_ROLE_QUALIFIED
    return PLAN_ROLE_UNKNOWN


## Canonical callable-site role conversion used by planning and verification.
function callable_role_to_plan_role(site_role: ptr_uint) -> ptr_uint:
    if site_role == analyzer.CALLABLE_ROLE_DECL:
        return PLAN_ROLE_DECL
    if (
        site_role == analyzer.CALLABLE_ROLE_BARE_CALL
        or site_role == analyzer.CALLABLE_ROLE_CALLABLE_VALUE
        or site_role == analyzer.CALLABLE_ROLE_RECURSION
    ):
        return PLAN_ROLE_BARE_READ
    if site_role == analyzer.CALLABLE_ROLE_QUALIFIED or site_role == analyzer.CALLABLE_ROLE_RECEIVER_CALL:
        return PLAN_ROLE_QUALIFIED
    return PLAN_ROLE_UNKNOWN


function build_module_value_plan(
    snap: ref[navigation.FrozenProgramSnapshot],
    occs: ref[vec.Vec[navigation.ModuleValueOccurrence]],
    old_name: str,
    new_name: str,
    decl_id: ptr_uint,
    identity: RenameIdentity,
) -> RenamePlan:
    var plan = RenamePlan(
        callable = false,
        edits = vec.Vec[RenamePlanEdit].create(),
        old_name = old_name,
        new_name = new_name,
        decl_doc_index = snap.provider_index,
        decl_line = 0,
        decl_column = 0,
        has_decl = false,
        validated = false,
    )
    var i: ptr_uint = 0
    while i < occs.len():
        let o = unsafe: read(occs.data + i)
        i += 1
        let doc_idx = navigation.snapshot_find_doc_index(snap, o.path) else:
            plan.edits.clear()
            return plan
        let doc = unsafe: read(snap.docs.data + doc_idx)
        if not doc.is_open or not doc.has_source or o.line == 0 or o.column == 0:
            plan.edits.clear()
            return plan
        let start_byte = utils.position_to_byte_utf8(doc.source.as_str(), o.line - 1, o.column - 1)
        let role = map_occ_role_to_plan_role(o.role)
        let bid = if role == PLAN_ROLE_QUALIFIED: 0z else: decl_id
        if (
            role == PLAN_ROLE_DECL
            and doc_idx == snap.provider_index
            and o.line == identity.line
            and o.column == identity.column + 1z
        ):
            plan.decl_doc_index = doc_idx
            plan.decl_line = o.line
            plan.decl_column = o.column
            plan.has_decl = true
        plan.edits.push(RenamePlanEdit(
            doc_index = doc_idx,
            line = o.line,
            column = o.column,
            start_byte = start_byte,
            length = o.length,
            role = role,
            binding_id = bid,
            provider_doc_index = snap.provider_index,
        ))
    return plan


function inject_pre_validation_fault(
    plan: ref[RenamePlan],
    snap: ref[navigation.FrozenProgramSnapshot],
    fault_kind: ptr_uint,
) -> void:
    if fault_kind == FAULT_NONE or plan.edits.len() == 0:
        return
    if fault_kind == FAULT_WRONG_DOC:
        let first = unsafe: read(plan.edits.data + 0)
        var bad_doc = snap.docs.len()
        if snap.docs.len() > 1:
            bad_doc = if first.doc_index == 0z: 1z else: 0z
        unsafe: read(plan.edits.data + 0).doc_index = bad_doc
    else if fault_kind == FAULT_STALE_BYTES:
        let first = unsafe: read(plan.edits.data + 0)
        unsafe: read(plan.edits.data + 0).start_byte = first.start_byte + 1z
    else if fault_kind == FAULT_UNKNOWN_FACT:
        unsafe: read(plan.edits.data + (plan.edits.len() - 1)).role = PLAN_ROLE_UNKNOWN
    else if fault_kind == FAULT_CONFLICTING_ROLE:
        let first = unsafe: read(plan.edits.data + 0)
        plan.edits.push(RenamePlanEdit(
            doc_index = first.doc_index,
            line = first.line,
            column = first.column,
            start_byte = first.start_byte,
            length = first.length,
            role = PLAN_ROLE_BARE_WRITE,
            binding_id = first.binding_id + 1z,
            provider_doc_index = first.provider_doc_index,
        ))
    else if fault_kind == FAULT_OVERLAP:
        let first = unsafe: read(plan.edits.data + 0)
        plan.edits.push(RenamePlanEdit(
            doc_index = first.doc_index,
            line = first.line,
            column = first.column + 1z,
            start_byte = first.start_byte + 1z,
            length = first.length,
            role = first.role,
            binding_id = first.binding_id,
            provider_doc_index = first.provider_doc_index,
        ))
    else if fault_kind == FAULT_EXTRA_COMMENT_EDIT:
        let doc = unsafe: read(snap.docs.data + snap.provider_index)
        let src = doc.source.as_str()
        var scan: ptr_uint = 0
        while scan + plan.old_name.len <= src.len:
            if bytes_match_at_lsp(src, scan, plan.old_name):
                var already_planned = false
                var pi: ptr_uint = 0
                while pi < plan.edits.len():
                    let pe = unsafe: read(plan.edits.data + pi)
                    if pe.doc_index == snap.provider_index and pe.start_byte == scan:
                        already_planned = true
                        break
                    pi += 1
                if not already_planned:
                    var line_start = scan
                    while line_start > 0 and src.byte_at(line_start - 1) != 10:
                        line_start -= 1
                    var is_comment = false
                    var cj: ptr_uint = line_start
                    while cj < scan:
                        if src.byte_at(cj) == 35:
                            is_comment = true
                            break
                        cj += 1
                    if is_comment:
                        var starts = utils.build_line_starts(src)
                        var al: ptr_uint = 1
                        var ac: ptr_uint = 1
                        byte_offset_to_line_col_fast(starts.as_span(), scan, ref_of(al), ref_of(ac))
                        starts.release()
                        plan.edits.push(RenamePlanEdit(
                            doc_index = snap.provider_index,
                            line = al,
                            column = ac,
                            start_byte = scan,
                            length = plan.old_name.len,
                            role = PLAN_ROLE_BARE_READ,
                            binding_id = 0z,
                            provider_doc_index = snap.provider_index,
                        ))
                        return
            scan += 1
    else if fault_kind == FAULT_EXTRA_STRING_EDIT:
        let doc = unsafe: read(snap.docs.data + snap.provider_index)
        let src = doc.source.as_str()
        var scan: ptr_uint = 0
        while scan + plan.old_name.len <= src.len:
            if bytes_match_at_lsp(src, scan, plan.old_name):
                var already_planned = false
                var pi: ptr_uint = 0
                while pi < plan.edits.len():
                    let pe = unsafe: read(plan.edits.data + pi)
                    if pe.doc_index == snap.provider_index and pe.start_byte == scan:
                        already_planned = true
                        break
                    pi += 1
                if not already_planned:
                    var line_start = scan
                    while line_start > 0 and src.byte_at(line_start - 1) != 10:
                        line_start -= 1
                    var in_string = false
                    var cj: ptr_uint = line_start
                    while cj < scan:
                        let b = src.byte_at(cj)
                        if b == 34 or b == 39:
                            in_string = true
                        cj += 1
                    if in_string:
                        var starts = utils.build_line_starts(src)
                        var al: ptr_uint = 1
                        var ac: ptr_uint = 1
                        byte_offset_to_line_col_fast(starts.as_span(), scan, ref_of(al), ref_of(ac))
                        starts.release()
                        plan.edits.push(RenamePlanEdit(
                            doc_index = snap.provider_index,
                            line = al,
                            column = ac,
                            start_byte = scan,
                            length = plan.old_name.len,
                            role = PLAN_ROLE_BARE_READ,
                            binding_id = 0z,
                            provider_doc_index = snap.provider_index,
                        ))
                        return
            scan += 1


function inject_post_validation_fault(
    plan: ref[RenamePlan],
    snap: ref[navigation.FrozenProgramSnapshot],
    fault_kind: ptr_uint,
) -> void:
    if fault_kind == FAULT_NONE:
        return
    if fault_kind == FAULT_EXTRA_EDIT:
        plan.edits.push(RenamePlanEdit(
            doc_index = snap.provider_index,
            line = 1z,
            column = 1z,
            start_byte = 0z,
            length = 1z,
            role = PLAN_ROLE_BARE_READ,
            binding_id = 0z,
            provider_doc_index = snap.provider_index,
        ))
    else if fault_kind == FAULT_OMITTED_EDIT:
        var oi = plan.edits.len()
        while oi > 0:
            oi -= 1
            let e = unsafe: read(plan.edits.data + oi)
            if e.role != PLAN_ROLE_DECL:
                let _ = plan.edits.remove(oi)
                return
    else if fault_kind == FAULT_SWAPPED_SAME_COUNT:
        # Replace one real non-decl edit with a non-semantic span of the same
        # length so total edit count stays identical to the valid plan.
        var si = plan.edits.len()
        while si > 0:
            si -= 1
            let e = unsafe: read(plan.edits.data + si)
            if e.role == PLAN_ROLE_DECL:
                continue
            let doc = unsafe: read(snap.docs.data + e.doc_index)
            let src = doc.source.as_str()
            var alt_off: ptr_uint = 0
            var found_alt = false
            var scan: ptr_uint = 0
            while scan + plan.old_name.len <= src.len:
                if bytes_match_at_lsp(src, scan, plan.old_name):
                    var already_planned = false
                    var pi: ptr_uint = 0
                    while pi < plan.edits.len():
                        let pe = unsafe: read(plan.edits.data + pi)
                        if pe.doc_index == e.doc_index and pe.start_byte == scan:
                            already_planned = true
                            break
                        pi += 1
                    if not already_planned:
                        alt_off = scan
                        found_alt = true
                        break
                scan += 1
            if not found_alt:
                alt_off = 0z
            var starts = utils.build_line_starts(src)
            var al: ptr_uint = 1
            var ac: ptr_uint = 1
            byte_offset_to_line_col_fast(starts.as_span(), alt_off, ref_of(al), ref_of(ac))
            starts.release()
            unsafe:
                read(plan.edits.data + si) = RenamePlanEdit(
                    doc_index = e.doc_index,
                    line = al,
                    column = ac,
                    start_byte = alt_off,
                    length = e.length,
                    role = e.role,
                    binding_id = e.binding_id,
                    provider_doc_index = e.provider_doc_index,
                )
            return
    else if fault_kind == FAULT_POST_ROLE_SUBSTITUTION:
        var si: ptr_uint = plan.edits.len()
        while si > 0:
            si -= 1
            let e = unsafe: read(plan.edits.data + si)
            if e.role == PLAN_ROLE_DECL:
                continue
            var bad_role = PLAN_ROLE_BARE_WRITE
            if e.role == PLAN_ROLE_BARE_WRITE:
                bad_role = PLAN_ROLE_QUALIFIED
            unsafe:
                read(plan.edits.data + si).role = bad_role
            return
    else if fault_kind == FAULT_POST_DUPLICATE_EDIT:
        let first = unsafe: read(plan.edits.data + 0)
        plan.edits.push(first)
        return
    else if fault_kind == FAULT_POST_OUT_OF_ORDER_EXTRA:
        let doc = unsafe: read(snap.docs.data + snap.provider_index)
        let src = doc.source.as_str()
        var scan: ptr_uint = 0
        while scan + plan.old_name.len <= src.len:
            if bytes_match_at_lsp(src, scan, plan.old_name):
                var already_planned = false
                var pi: ptr_uint = 0
                while pi < plan.edits.len():
                    let pe = unsafe: read(plan.edits.data + pi)
                    if pe.doc_index == snap.provider_index and pe.start_byte == scan:
                        already_planned = true
                        break
                    pi += 1
                if not already_planned:
                    var starts = utils.build_line_starts(src)
                    var al: ptr_uint = 1
                    var ac: ptr_uint = 1
                    byte_offset_to_line_col_fast(starts.as_span(), scan, ref_of(al), ref_of(ac))
                    starts.release()
                    plan.edits.push(RenamePlanEdit(
                        doc_index = snap.provider_index,
                        line = al,
                        column = ac,
                        start_byte = scan,
                        length = plan.old_name.len,
                        role = PLAN_ROLE_BARE_READ,
                        binding_id = 0z,
                        provider_doc_index = snap.provider_index,
                    ))
                    return
            scan += 1
        let first2 = unsafe: read(plan.edits.data + 0)
        plan.edits.push(first2)
        return
    else if fault_kind == FAULT_POST_PERMUTED_EDITS:
        # Pure permutation (no add/remove/change): interleave the two documents so
        # the same doc_index appears twice non-adjacently. This keeps every edit
        # identical but breaks canonical doc grouping.
        if plan.edits.len() == 3z:
            let e0 = unsafe: read(plan.edits.data + 0)
            let e1 = unsafe: read(plan.edits.data + 1)
            let e2 = unsafe: read(plan.edits.data + 2)
            # Find which doc appears twice.
            if e0.doc_index == e1.doc_index and e0.doc_index != e2.doc_index:
                # [A,A,B] -> [A,B,A]
                unsafe:
                    read(plan.edits.data + 0) = e0
                    read(plan.edits.data + 1) = e2
                    read(plan.edits.data + 2) = e1
                return
            if e1.doc_index == e2.doc_index and e0.doc_index != e1.doc_index:
                # [A,B,B] -> [B,A,B]
                unsafe:
                    read(plan.edits.data + 0) = e1
                    read(plan.edits.data + 1) = e0
                    read(plan.edits.data + 2) = e2
                return
            if e0.doc_index == e2.doc_index and e0.doc_index != e1.doc_index:
                # already interleaved [A,B,A] -> [A,A,B] (reverse interleave) to still be a permutation
                unsafe:
                    read(plan.edits.data + 0) = e0
                    read(plan.edits.data + 1) = e2
                    read(plan.edits.data + 2) = e1
                return
        return


## All validated edits have the same old and new byte lengths. The shift
## is monotone in each document. Keep every prefix and its negation in int32.
function shift_fits(old_len: ptr_uint, new_len: ptr_uint, count: ptr_uint, src_len: ptr_uint) -> bool:
    let step = if new_len >= old_len: new_len - old_len else: old_len - new_len
    if step == 0:
        return true
    if count > 2147483647z / step:
        return false
    if new_len < old_len:
        return count * step <= src_len
    let max_size: ptr_uint = 0 - 1
    return count * step <= max_size - src_len


## Sort, deduplicate identical facts, and validate every edit in `plan` against
## `snap` once before verification and serialization.
public function validate_rename_plan(
    plan: ref[RenamePlan],
    snap: ref[navigation.FrozenProgramSnapshot],
) -> bool:
    if plan.old_name.len == 0 or plan.new_name.len == 0 or plan.edits.len() == 0:
        return false
    if not snap.has_provider or snap.incomplete or not plan.has_decl:
        return false
    if plan.decl_doc_index != snap.provider_index:
        return false
    var cached_doc = snap.docs.len()
    var starts = vec.Vec[ptr_uint].create()
    defer: starts.release()
    var ci: ptr_uint = 0
    while ci < plan.edits.len():
        let e = unsafe: read(plan.edits.data + ci)
        ci += 1
        if e.role == PLAN_ROLE_UNKNOWN or e.doc_index >= snap.docs.len():
            return false
        if e.provider_doc_index != snap.provider_index:
            return false
        if e.line == 0 or e.column == 0 or e.length != plan.old_name.len:
            return false
        let doc = unsafe: read(snap.docs.data + e.doc_index)
        if not doc.is_open or not doc.has_source:
            return false
        let src = doc.source.as_str()
        if cached_doc != e.doc_index:
            starts.release()
            starts = utils.build_line_starts(src)
            cached_doc = e.doc_index
        let expected_byte = line_col_to_byte_fast(starts.as_span(), src.len, e.line - 1, e.column - 1)
        if e.start_byte != expected_byte:
            return false
        if e.start_byte > src.len or e.length > src.len - e.start_byte:
            return false
        if not bytes_match_at_lsp(src, e.start_byte, plan.old_name):
            return false
        if e.role == PLAN_ROLE_DECL and e.doc_index != snap.provider_index:
            return false

    # Insertion sort once by (doc_index, start_byte, length).
    var i: ptr_uint = 1
    while i < plan.edits.len():
        let key = unsafe: read(plan.edits.data + i)
        var j = i
        while j > 0:
            let prev = unsafe: read(plan.edits.data + (j - 1))
            let greater = (
                prev.doc_index > key.doc_index
                or (prev.doc_index == key.doc_index and prev.start_byte > key.start_byte)
                or (prev.doc_index == key.doc_index and prev.start_byte == key.start_byte and prev.length > key.length)
            )
            if not greater:
                break
            unsafe: read(plan.edits.data + j) = prev
            j -= 1
        unsafe: read(plan.edits.data + j) = key
        i += 1

    # Deduplicate only strictly identical facts; reject conflicts & overlaps.
    var validated = vec.Vec[RenamePlanEdit].create()
    var decl_count: ptr_uint = 0
    var doc_count: ptr_uint = 0
    var shift_doc = snap.docs.len()
    var k: ptr_uint = 0
    while k < plan.edits.len():
        let cur = unsafe: read(plan.edits.data + k)
        k += 1
        if validated.len() > 0:
            let last = unsafe: read(validated.data + (validated.len() - 1))
            if last.doc_index == cur.doc_index:
                if last.start_byte == cur.start_byte:
                    if (
                        last.length == cur.length
                        and last.role == cur.role
                        and last.binding_id == cur.binding_id
                        and last.provider_doc_index == cur.provider_doc_index
                    ):
                        continue
                    validated.release()
                    return false
                if last.start_byte + last.length > cur.start_byte:
                    validated.release()
                    return false
        if cur.role == PLAN_ROLE_DECL:
            decl_count += 1
            if cur.doc_index != plan.decl_doc_index or cur.line != plan.decl_line or cur.column != plan.decl_column:
                validated.release()
                return false
        if shift_doc != cur.doc_index:
            shift_doc = cur.doc_index
            doc_count = 0
        doc_count += 1
        let current_doc = unsafe: read(snap.docs.data + cur.doc_index)
        if not shift_fits(plan.old_name.len, plan.new_name.len, doc_count, current_doc.source.as_str().len):
            validated.release()
            return false
        validated.push(cur)
    if decl_count != 1z:
        validated.release()
        return false
    plan.edits.release()
    plan.edits = validated
    plan.validated = true
    return true


## Apply `plan`'s edits for `doc_index` to `source` using UTF-8-safe chunk slicing.
function apply_plan_edits_to_source(
    source: str,
    plan: ref[RenamePlan],
    doc_index: ptr_uint,
) -> string.String:
    var offs = vec.Vec[ptr_uint].create()
    var lens = vec.Vec[ptr_uint].create()
    defer:
        offs.release()
        lens.release()
    var i: ptr_uint = 0
    while i < plan.edits.len():
        let e = unsafe: read(plan.edits.data + i)
        if e.doc_index == doc_index:
            offs.push(e.start_byte)
            lens.push(e.length)
        i += 1
    var si: ptr_uint = 1
    while si < offs.len():
        let ko = unsafe: read(offs.data + si)
        let kl = unsafe: read(lens.data + si)
        var sj = si
        while sj > 0 and unsafe: read(offs.data + (sj - 1)) > ko:
            unsafe:
                read(offs.data + sj) = read(offs.data + (sj - 1))
                read(lens.data + sj) = read(lens.data + (sj - 1))
            sj -= 1
        unsafe:
            read(offs.data + sj) = ko
            read(lens.data + sj) = kl
        si += 1
    var result = string.String.create()
    var pos: ptr_uint = 0
    var ei: ptr_uint = 0
    while ei < offs.len():
        let eoff = unsafe: read(offs.data + ei)
        let elen = unsafe: read(lens.data + ei)
        ei += 1
        if eoff < pos or eoff > source.len:
            continue
        if eoff > pos:
            result.append(source.slice(pos, eoff - pos))
        result.append(plan.new_name)
        pos = if eoff + elen <= source.len: eoff + elen else: source.len
    if pos < source.len:
        result.append(source.slice(pos, source.len - pos))
    return result


## Project a validated, ordered document slice into the independent span module.
## The index owns its arrays and retains no plan or workspace references.
function build_doc_delta_index(plan: ref[RenamePlan], doc_index: ptr_uint) -> rename_span.DocDeltaIndex:
    var edits = vec.Vec[rename_span.DeltaEdit].create()
    defer: edits.release()
    var i: ptr_uint = 0
    while i < plan.edits.len():
        let e = unsafe: read(plan.edits.data + i)
        i += 1
        if e.doc_index < doc_index:
            continue
        if e.doc_index > doc_index:
            break
        edits.push(rename_span.DeltaEdit(start_byte = e.start_byte, length = e.length))
    return rename_span.build_doc_delta_index(edits.as_span(), plan.new_name.len)


function map_orig_span_to_cand(
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_src: str,
    plan: ref[RenamePlan],
    doc_index: ptr_uint,
    line: ptr_uint,
    column: ptr_uint,
) -> rename_span.MappedPosition:
    var idx = build_doc_delta_index(plan, doc_index)
    defer: rename_span.release_doc_delta_index(ref_of(idx))
    return rename_span.map_orig_span_to_cand_indexed(
        orig_starts, cand_starts, orig_src, cand_src, plan.new_name.len, ref_of(idx), line, column
    )


function count_plan_edits_for_doc(plan: ref[RenamePlan], doc_index: ptr_uint) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < plan.edits.len():
        if unsafe: read(plan.edits.data + i).doc_index == doc_index:
            count += 1
        i += 1
    return count


function count_sema_errors(analysis: ref[analyzer.Analysis]) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < analysis.diagnostics.len():
        if unsafe: read(analysis.diagnostics.data + i).severity.equal("error"):
            count += 1
        i += 1
    return count


function find_program_module_index(
    prog: ref[loader.Program],
    target_path: str,
    target_canon: str,
) -> Option[ptr_uint]:
    var found: ptr_uint = 0
    var has = false
    var i: ptr_uint = 0
    while i < prog.modules.len():
        let m = unsafe: read(prog.modules.data + i)
        var mc = navigation.canonical_path_string(m.path.as_str())
        let eq = m.path.as_str().equal(target_path) or m.path.as_str().equal(target_canon) or mc.as_str().equal(target_canon)
        mc.release()
        if eq:
            if has and found != i:
                return Option[ptr_uint].none
            found = i
            has = true
        i += 1
    if not has:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = found)


function find_program_analysis_by_name(prog: ref[loader.Program], mod_name: str) -> Option[ptr_uint]:
    var found: ptr_uint = 0
    var has = false
    var i: ptr_uint = 0
    while i < prog.analyses.len():
        if unsafe: read(prog.analyses.data + i).module_name.equal(mod_name):
            if has and found != i:
                return Option[ptr_uint].none
            found = i
            has = true
        i += 1
    if not has:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = found)


function collect_unique_bare_sites(
    analysis: ref[analyzer.Analysis],
    out_sites: ref[vec.Vec[SimpleSite]],
) -> bool:
    var si: ptr_uint = 0
    while si < analysis.identifier_sites.len():
        let site = unsafe: read(analysis.identifier_sites.data + si)
        si += 1
        let l = site_line(site.node)
        let c = site_column(site.node)
        if l == 0 or c == 0:
            continue
        var dup = false
        var di: ptr_uint = 0
        while di < out_sites.len():
            let ex = unsafe: read(out_sites.data + di)
            if ex.line == l and ex.column == c:
                if ex.id != site.id:
                    return false
                dup = true
                break
            di += 1
        if not dup:
            out_sites.push(SimpleSite(line = l, column = c, id = site.id))
    var ti: ptr_uint = 0
    while ti < analysis.type_value_sites.len():
        let ts = unsafe: read(analysis.type_value_sites.data + ti)
        ti += 1
        if ts.line == 0 or ts.column == 0:
            continue
        var dup2 = false
        var di2: ptr_uint = 0
        while di2 < out_sites.len():
            let ex2 = unsafe: read(out_sites.data + di2)
            if ex2.line == ts.line and ex2.column == ts.column:
                if ex2.id != ts.binding_id and ts.binding_id != 0 and ex2.id != 0:
                    return false
                dup2 = true
                break
            di2 += 1
        if not dup2:
            out_sites.push(SimpleSite(line = ts.line, column = ts.column, id = ts.binding_id))
    return true


function find_simple_site_id(sites: ref[vec.Vec[SimpleSite]], line: ptr_uint, column: ptr_uint) -> Option[ptr_uint]:
    var i: ptr_uint = 0
    while i < sites.len():
        let s = unsafe: read(sites.data + i)
        if s.line == line and s.column == column:
            return Option[ptr_uint].some(value = s.id)
        i += 1
    return Option[ptr_uint].none


function compare_diagnostics_non_regressing(
    orig_prog: ref[loader.Program],
    cand_prog: ref[loader.Program],
) -> bool:
    if cand_prog.diagnostic_error_count() > orig_prog.diagnostic_error_count():
        return false
    var mi: ptr_uint = 0
    while mi < orig_prog.modules.len():
        let om = unsafe: read(orig_prog.modules.data + mi)
        mi += 1
        var found_mod = false
        var ci: ptr_uint = 0
        while ci < cand_prog.modules.len():
            let cm = unsafe: read(cand_prog.modules.data + ci)
            ci += 1
            if cm.module_name.as_str().equal(om.module_name.as_str()):
                found_mod = true
                if cm.lex_diagnostics.len() > om.lex_diagnostics.len():
                    return false
                if cm.parse_diagnostics.len() > om.parse_diagnostics.len():
                    return false
                break
        if not found_mod:
            return false
    var ai: ptr_uint = 0
    while ai < orig_prog.analyses.len():
        let oa = unsafe: read(orig_prog.analyses.data + ai)
        ai += 1
        let ca_idx = find_program_analysis_by_name(cand_prog, oa.module_name) else:
            return false
        let ca = unsafe: read(cand_prog.analyses.data + ca_idx)
        if count_sema_errors(ref_of(ca)) > count_sema_errors(ref_of(oa)):
            return false
    return true


function compare_provider_bare_sites(
    orig_prov: ref[analyzer.Analysis],
    cand_prov: ref[analyzer.Analysis],
    orig_decl_id: ptr_uint,
    cand_decl_id: ptr_uint,
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_src: str,
    plan: ref[RenamePlan],
    provider_idx: ptr_uint,
    matched_targets: ref[ptr_uint],
) -> bool:
    var orig_sites = vec.Vec[SimpleSite].create()
    var cand_sites = vec.Vec[SimpleSite].create()
    if not collect_unique_bare_sites(orig_prov, ref_of(orig_sites)):
        return false
    if not collect_unique_bare_sites(cand_prov, ref_of(cand_sites)):
        return false
    var edit_idx = build_doc_delta_index(plan, provider_idx)
    defer: rename_span.release_doc_delta_index(ref_of(edit_idx))
    var oi: ptr_uint = 0
    while oi < orig_sites.len():
        let os = unsafe: read(orig_sites.data + oi)
        oi += 1
        let mapped = rename_span.map_orig_span_to_cand_indexed(
            orig_starts, cand_starts, orig_src, cand_src, plan.new_name.len, ref_of(edit_idx), os.line, os.column
        )
        if not mapped.ok:
            return false
        let cand_id = find_simple_site_id(ref_of(cand_sites), mapped.line, mapped.column) else:
            return false
        if os.id == orig_decl_id:
            if not mapped.is_edited or cand_id != cand_decl_id:
                return false
            read(matched_targets) += 1
        else if os.id == 0z:
            if mapped.is_edited or cand_id != 0z:
                return false
        else:
            if mapped.is_edited or cand_id == 0z or cand_id == cand_decl_id:
                return false
    # Reverse check: no unexpected candidate site may bind to cand_decl_id.
    var cand_target_count: ptr_uint = 0
    var ci: ptr_uint = 0
    while ci < cand_sites.len():
        if unsafe: read(cand_sites.data + ci).id == cand_decl_id:
            cand_target_count += 1
        ci += 1
    return cand_target_count == read(matched_targets)


function compare_importer_bare_sites(
    orig_ana: ref[analyzer.Analysis],
    cand_ana: ref[analyzer.Analysis],
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_src: str,
    plan: ref[RenamePlan],
    doc_idx: ptr_uint,
) -> bool:
    var orig_sites = vec.Vec[SimpleSite].create()
    var cand_sites = vec.Vec[SimpleSite].create()
    if not collect_unique_bare_sites(orig_ana, ref_of(orig_sites)):
        return false
    if not collect_unique_bare_sites(cand_ana, ref_of(cand_sites)):
        return false
    var edit_idx = build_doc_delta_index(plan, doc_idx)
    defer: rename_span.release_doc_delta_index(ref_of(edit_idx))
    var oi: ptr_uint = 0
    while oi < orig_sites.len():
        let os = unsafe: read(orig_sites.data + oi)
        oi += 1
        let mapped = rename_span.map_orig_span_to_cand_indexed(
            orig_starts, cand_starts, orig_src, cand_src, plan.new_name.len, ref_of(edit_idx), os.line, os.column
        )
        if not mapped.ok or mapped.is_edited:
            return false
        let cand_id = find_simple_site_id(ref_of(cand_sites), mapped.line, mapped.column) else:
            return false
        if os.id == 0z:
            if cand_id != 0z:
                return false
        else if cand_id == 0z:
            return false
    return true


function compare_module_imported_sites(
    orig_ana: ref[analyzer.Analysis],
    cand_ana: ref[analyzer.Analysis],
    snap: ref[navigation.FrozenProgramSnapshot],
    doc_idx: ptr_uint,
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_src: str,
    plan: ref[RenamePlan],
    matched_qualified: ref[ptr_uint],
) -> bool:
    let prov_canon = unsafe: read(snap.docs.data + snap.provider_index).canonical_path.as_str()
    let doc_ptr = unsafe: snap.docs.data + doc_idx
    var edit_idx = build_doc_delta_index(plan, doc_idx)
    defer: rename_span.release_doc_delta_index(ref_of(edit_idx))
    var oi: ptr_uint = 0
    while oi < orig_ana.imported_value_sites.len():
        let os = unsafe: read(orig_ana.imported_value_sites.data + oi)
        oi += 1
        let mapped = rename_span.map_orig_span_to_cand_indexed(
            orig_starts, cand_starts, orig_src, cand_src, plan.new_name.len, ref_of(edit_idx), os.member_line, os.member_column
        )
        if not mapped.ok:
            return false
        var orig_res = navigation.resolve_module_with_roots(
            os.module_name, unsafe: ref_of(read(doc_ptr).roots), snap.platform
        ) else:
            return false
        var orig_canon = navigation.canonical_path_string(orig_res.as_str())
        orig_res.release()
        let is_target = orig_canon.as_str().equal(prov_canon) and os.member_name.equal(plan.old_name)
        var found_cand = false
        var cand_matches = false
        var ci: ptr_uint = 0
        while ci < cand_ana.imported_value_sites.len():
            let cs = unsafe: read(cand_ana.imported_value_sites.data + ci)
            ci += 1
            if cs.member_line == mapped.line and cs.member_column == mapped.column:
                found_cand = true
                var cand_res = navigation.resolve_module_with_roots(
                    cs.module_name, unsafe: ref_of(read(doc_ptr).roots), snap.platform
                ) else:
                    orig_canon.release()
                    return false
                var cand_canon = navigation.canonical_path_string(cand_res.as_str())
                cand_res.release()
                if is_target:
                    cand_matches = cand_canon.as_str().equal(prov_canon) and cs.member_name.equal(plan.new_name)
                else:
                    cand_matches = cand_canon.as_str().equal(orig_canon.as_str()) and cs.member_name.equal(os.member_name)
                cand_canon.release()
                break
        orig_canon.release()
        if not found_cand or not cand_matches:
            return false
        if is_target:
            if not mapped.is_edited:
                return false
            read(matched_qualified) += 1
        else if mapped.is_edited:
            return false
    # Reverse check: count candidate imported sites targeting (prov_canon, new_name).
    var cand_target_count: ptr_uint = 0
    var ci2: ptr_uint = 0
    while ci2 < cand_ana.imported_value_sites.len():
        let cs2 = unsafe: read(cand_ana.imported_value_sites.data + ci2)
        ci2 += 1
        var cres2 = navigation.resolve_module_with_roots(
            cs2.module_name, unsafe: ref_of(read(doc_ptr).roots), snap.platform
        ) else:
            return false
        var ccanon2 = navigation.canonical_path_string(cres2.as_str())
        cres2.release()
        if ccanon2.as_str().equal(prov_canon) and cs2.member_name.equal(plan.new_name):
            cand_target_count += 1
        ccanon2.release()
    return cand_target_count == read(matched_qualified)


## Production orig-vs-cand verification for callable (function/method) rename
## plans.  Module values are proven through value binding ids; callables carry
## no such id (bare call sites record id 0), so the proof is identity/span based
## and reuses the id-free imported-site join:
##
##  1. Every planned edit in this root maps to an applied orig->cand change
##     (completeness + count closure; map_orig_span_to_cand also rejects overlap
##     and stale offsets).
##  2. compare_module_imported_sites proves bidirectional cross-file semantic
##     binding: target qualified sites become (provider, new_name) and are
##     edited, non-target sites (other owners such as an unrelated Other.BONUS)
##     stay on their original module/member and are unedited, and the candidate
##     target count reverse-matches.
##
## Diagnostic non-regression runs in the caller before this point; a closed
## importer whose unedited call would break against the renamed provider is
## refused there (atomic empty plan), not faked clean by the old early return.
function callable_key_same_decl(a: analyzer.CallableDeclKey, b: analyzer.CallableDeclKey) -> bool:
    return a.provider_module.equal(b.provider_module) and
        a.line == b.line and
        a.column == b.column and
        a.kind == b.kind and
        a.owner_module.equal(b.owner_module) and
        a.owner_name.equal(b.owner_name)


function compare_callable_sites(
    orig_ana: ref[analyzer.Analysis],
    cand_ana: ref[analyzer.Analysis],
    plan: ref[RenamePlan],
    root_idx: ptr_uint,
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_src: str,
    orig_target: analyzer.CallableDeclKey,
    cand_target: analyzer.CallableDeclKey,
) -> bool:
    # One-to-one correspondence by mapped span. Use a document-local edit index
    # (sorted offsets + prefix deltas) so mapping is O(log n) per site.
    var matched_cand = vec.Vec[ptr_uint].create()
    var edit_idx = build_doc_delta_index(plan, root_idx)
    defer:
        matched_cand.release()
        rename_span.release_doc_delta_index(ref_of(edit_idx))
    var matched: ptr_uint = 0
    var oi: ptr_uint = 0
    while oi < orig_ana.callable_sites.len():
        let os = unsafe: read(orig_ana.callable_sites.data + oi)
        oi += 1
        let ok = analyzer.callable_decl_by_index(orig_ana, os.decl_index)
        var is_target = false
        if ok.is_some():
            let okey = ok.unwrap()
            is_target = callable_key_same_decl(okey, orig_target) and okey.name.equal(plan.old_name)
        let mapped = rename_span.map_orig_span_to_cand_indexed(
            orig_starts, cand_starts, orig_src, cand_src, plan.new_name.len, ref_of(edit_idx), os.line, os.column
        )
        if not mapped.ok:
            return false
        var found_ci: ptr_uint = cand_ana.callable_sites.len()
        var ci: ptr_uint = 0
        while ci < cand_ana.callable_sites.len():
            let cs_scan = unsafe: read(cand_ana.callable_sites.data + ci)
            if cs_scan.line == mapped.line and cs_scan.column == mapped.column:
                if found_ci != cand_ana.callable_sites.len():
                    return false
                found_ci = ci
            ci += 1
        if found_ci >= cand_ana.callable_sites.len():
            return false
        var dup_i: ptr_uint = 0
        while dup_i < matched_cand.len():
            if unsafe: read(matched_cand.data + dup_i) == found_ci:
                return false
            dup_i += 1
        let cs = unsafe: read(cand_ana.callable_sites.data + found_ci)
        if cs.role != os.role:
            return false
        if is_target:
            if os.length != plan.old_name.len or cs.length != plan.new_name.len:
                return false
        else:
            if cs.length != os.length:
                return false
        let ck_opt = analyzer.callable_decl_by_index(cand_ana, cs.decl_index)
        if is_target:
            if not mapped.is_edited:
                return false
            if ck_opt.is_none():
                return false
            let ck = ck_opt.unwrap()
            if not (callable_key_same_decl(ck, cand_target) and ck.name.equal(plan.new_name)):
                return false
            matched += 1
        else:
            if mapped.is_edited:
                return false
            # Unknown/conflict callable site: cannot prove it is not target-relevant.
            if ok.is_none() or ck_opt.is_none():
                return false
            let okey2 = ok.unwrap()
            let ck2 = ck_opt.unwrap()
            if not (callable_key_same_decl(ck2, okey2) and ck2.name.equal(okey2.name)):
                return false
        matched_cand.push(found_ci)
    # Every candidate site must be consumed (no unmatched extras).
    if matched_cand.len() != cand_ana.callable_sites.len():
        return false
    return true


function verify_callable_root(
    snap: ref[navigation.FrozenProgramSnapshot],
    plan: ref[RenamePlan],
    root_idx: ptr_uint,
    orig_src: str,
    cand_root_src: str,
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_root_ana: ref[analyzer.Analysis],
    cand_root_ana: ref[analyzer.Analysis],
    orig_target: analyzer.CallableDeclKey,
    cand_target: analyzer.CallableDeclKey,
) -> bool:
    # Every plan edit for this root must be exactly one original target site.
    var matched_orig_sites = vec.Vec[ptr_uint].create()
    defer: matched_orig_sites.release()
    var applied: ptr_uint = 0
    var ei: ptr_uint = 0
    while ei < plan.edits.len():
        let ed = unsafe: read(plan.edits.data + ei)
        ei += 1
        if ed.doc_index != root_idx:
            continue
        applied += 1
        let fact = analyzer.callable_site_at(orig_root_ana, ed.line, ed.column) else:
            return false
        let key = analyzer.callable_decl_by_index(orig_root_ana, fact.decl_index) else:
            return false
        if not analyzer.callable_decl_key_equal(key, orig_target):
            return false
        if ed.length != fact.length:
            return false
        if ed.start_byte != line_col_to_byte_fast(orig_starts, orig_src.len, fact.line - 1, fact.column - 1):
            return false
        let expected_role = callable_role_to_plan_role(fact.role)
        if expected_role == PLAN_ROLE_UNKNOWN or ed.role != expected_role:
            return false
        var si: ptr_uint = 0
        var found_si: ptr_uint = orig_root_ana.callable_sites.len()
        while si < orig_root_ana.callable_sites.len():
            let cs = unsafe: read(orig_root_ana.callable_sites.data + si)
            if (
                cs.line == fact.line
                and cs.column == fact.column
                and cs.role == fact.role
                and cs.length == fact.length
                and cs.decl_index == fact.decl_index
            ):
                found_si = si
                break
            si += 1
        if found_si >= orig_root_ana.callable_sites.len():
            return false
        var di: ptr_uint = 0
        while di < matched_orig_sites.len():
            if unsafe: read(matched_orig_sites.data + di) == found_si:
                return false
            di += 1
        matched_orig_sites.push(found_si)

    var target_total: ptr_uint = 0
    var oi: ptr_uint = 0
    while oi < orig_root_ana.callable_sites.len():
        let os = unsafe: read(orig_root_ana.callable_sites.data + oi)
        oi += 1
        let ok = analyzer.callable_decl_by_index(orig_root_ana, os.decl_index)
        if ok.is_some():
            let okey = ok.unwrap()
            if callable_key_same_decl(okey, orig_target) and okey.name.equal(plan.old_name):
                target_total += 1
    if applied != target_total or matched_orig_sites.len() != target_total:
        return false

    if not compare_callable_sites(
        orig_root_ana, cand_root_ana, plan, root_idx,
        orig_starts, cand_starts, orig_src, cand_root_src,
        orig_target, cand_target,
    ):
        return false

    var qual_targets: ptr_uint = 0
    if not compare_module_imported_sites(
        orig_root_ana, cand_root_ana, snap, root_idx,
        orig_starts, cand_starts, orig_src, cand_root_src,
        plan, ref_of(qual_targets),
    ):
        return false
    return true


function verify_callable_request_cursor(
    orig_root_ana: ref[analyzer.Analysis],
    cand_root_ana: ref[analyzer.Analysis],
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_root_src: str,
    plan: ref[RenamePlan],
    root_idx: ptr_uint,
    req: CallableRequest,
    orig_target: analyzer.CallableDeclKey,
    cand_target: analyzer.CallableDeclKey,
    obs: ptr[RenameVerifyObservation]?,
) -> bool:
    let origin = analyzer.callable_site_at(orig_root_ana, req.request_line, req.request_column) else:
        return false
    if origin.length != req.request_length:
        return false
    let bound = analyzer.callable_decl_by_index(orig_root_ana, origin.decl_index) else:
        return false
    if obs != null:
        unsafe: read(obs).original_comparisons += 1
    if not analyzer.callable_decl_key_equal(bound, orig_target):
        if obs != null:
            unsafe: read(obs).refusal_reason = VERIFY_REFUSAL_ORIGINAL_KEY_MISMATCH
        return false
    let mapped_origin = map_orig_span_to_cand(
        orig_starts, cand_starts,
        orig_src, cand_root_src,
        plan, root_idx, req.request_line, req.request_column,
    )
    if not mapped_origin.ok:
        return false
    let cand_origin = analyzer.callable_site_at(cand_root_ana, mapped_origin.line, mapped_origin.column) else:
        return false
    let cand_bound = analyzer.callable_decl_by_index(cand_root_ana, cand_origin.decl_index) else:
        return false
    if not analyzer.callable_decl_key_equal(cand_bound, cand_target):
        return false
    return true


function compare_orig_and_cand_programs(
    orig_prog: ref[loader.Program],
    cand_prog: ref[loader.Program],
    snap: ref[navigation.FrozenProgramSnapshot],
    plan: ref[RenamePlan],
    root_idx: ptr_uint,
    cand_root_src: str,
    callable_req: ptr[CallableRequest]?,
    obs: ptr[RenameVerifyObservation]?,
) -> bool:
    if orig_prog.unresolved_import_paths.len() > 0 or cand_prog.unresolved_import_paths.len() > 0:
        return false
    if orig_prog.root_index >= orig_prog.analyses.len() or cand_prog.root_index >= cand_prog.analyses.len():
        return false
    if orig_prog.modules.len() != orig_prog.analyses.len() or cand_prog.modules.len() != cand_prog.analyses.len():
        return false
    if orig_prog.modules.len() != cand_prog.modules.len():
        return false
    if not compare_diagnostics_non_regressing(orig_prog, cand_prog):
        return false

    let root_doc = unsafe: read(snap.docs.data + root_idx)
    let orig_src = root_doc.source.as_str()
    var orig_starts = utils.build_line_starts(orig_src)
    var cand_starts = utils.build_line_starts(cand_root_src)
    let orig_root_ana = unsafe: read(orig_prog.analyses.data + orig_prog.root_index)
    let cand_root_ana = unsafe: read(cand_prog.analyses.data + cand_prog.root_index)

    # Callable (function/method) plans carry no module-value binding id (bare
    # call sites record id 0), so the value binding/bare-site proof below does
    # not apply.  Verify callables through resolved-identity edit mapping plus
    # the id-free imported-site semantic join.  The original request identity is
    # frozen separately from the mutable plan; verification binds to that request.
    if plan.callable:
        if callable_req == null:
            return false
        let req = unsafe: read(callable_req)
        # Reject plan/provider/declaration substitutions.
        if plan.decl_line != req.decl_line or plan.decl_column != req.decl_column:
            return false
        if not plan.old_name.equal(req.old_name.as_str()) or not plan.new_name.equal(req.new_name.as_str()):
            return false
        let provider = unsafe: read(snap.docs.data + snap.provider_index)
        if not provider.canonical_path.as_str().equal(req.provider_canonical_path.as_str()):
            return false
        # Original: canonical provider module + analysis must be unambiguous and paired.
        let omi = find_program_module_index(
            orig_prog, req.provider_path.as_str(), req.provider_canonical_path.as_str()
        ) else:
            return false
        let omod = unsafe: read(orig_prog.modules.data + omi)
        let oai = find_program_analysis_by_name(orig_prog, omod.module_name.as_str()) else:
            return false
        let oa = unsafe: read(orig_prog.analyses.data + oai)
        let osite = analyzer.callable_site_at(ref_of(oa), req.decl_line, req.decl_column) else:
            return false
        if osite.role != analyzer.CALLABLE_ROLE_DECL or osite.length != req.old_name.len:
            return false
        let orig_target = analyzer.callable_decl_by_index(ref_of(oa), osite.decl_index) else:
            return false
        if not orig_target.name.equal(req.old_name.as_str()) or orig_target.kind != req.kind:
            return false
        if req.kind == analyzer.CALLABLE_KIND_METHOD:
            if (
                not orig_target.owner_module.equal(req.owner_module.as_str())
                or not orig_target.owner_name.equal(req.owner_name.as_str())
            ):
                return false
        # Candidate: independently locate same canonical provider and map the
        # requested declaration through provider-local edit deltas to obtain the
        # real candidate declaration key (never a synthetic renamed copy).
        let cmi = find_program_module_index(
            cand_prog, req.provider_path.as_str(), req.provider_canonical_path.as_str()
        ) else:
            return false
        let cmod = unsafe: read(cand_prog.modules.data + cmi)
        let cai = find_program_analysis_by_name(cand_prog, cmod.module_name.as_str()) else:
            return false
        let ca = unsafe: read(cand_prog.analyses.data + cai)
        let prov_doc = unsafe: read(snap.docs.data + snap.provider_index)
        let prov_orig_src = prov_doc.source.as_str()
        var prov_orig_starts = utils.build_line_starts(prov_orig_src)
        var prov_cand_src = if count_plan_edits_for_doc(plan, snap.provider_index) > 0z: apply_plan_edits_to_source(
            prov_orig_src, plan, snap.provider_index
        ) else: string.String.from_str(prov_orig_src)
        defer: prov_cand_src.release()
        var prov_cand_starts = utils.build_line_starts(prov_cand_src.as_str())
        let mapped_decl = map_orig_span_to_cand(
            prov_orig_starts.as_span(), prov_cand_starts.as_span(),
            prov_orig_src, prov_cand_src.as_str(),
            plan, snap.provider_index, req.decl_line, req.decl_column,
        )
        prov_cand_starts.release()
        prov_orig_starts.release()
        if not mapped_decl.ok:
            return false
        let csite = analyzer.callable_site_at(ref_of(ca), mapped_decl.line, mapped_decl.column) else:
            return false
        if csite.role != analyzer.CALLABLE_ROLE_DECL or csite.length != req.new_name.len:
            return false
        let cand_target = analyzer.callable_decl_by_index(ref_of(ca), csite.decl_index) else:
            return false
        if not cand_target.name.equal(req.new_name.as_str()) or cand_target.kind != orig_target.kind:
            return false
        if not cand_target.provider_module.equal(orig_target.provider_module):
            return false
        if cand_target.kind == analyzer.CALLABLE_KIND_METHOD:
            if (
                not cand_target.owner_module.equal(orig_target.owner_module)
                or not cand_target.owner_name.equal(orig_target.owner_name)
            ):
                return false
        # Independently verify the frozen original request cursor on its own root.
        if root_idx == req.request_doc_index:
            if not verify_callable_request_cursor(
                ref_of(orig_root_ana), ref_of(cand_root_ana),
                orig_starts.as_span(), cand_starts.as_span(),
                orig_src, cand_root_src,
                plan, root_idx, req,
                orig_target, cand_target,
                obs,
            ):
                return false

        return verify_callable_root(
            snap, plan, root_idx, orig_src, cand_root_src,
            orig_starts.as_span(), cand_starts.as_span(),
            ref_of(orig_root_ana), ref_of(cand_root_ana),
            orig_target, cand_target,
        )

    var matched_edits: ptr_uint = 0

    if root_idx == snap.provider_index:
        let orig_decl_id_ptr = orig_root_ana.value_binding_ids.get(plan.old_name)
        let cand_decl_id_ptr = cand_root_ana.value_binding_ids.get(plan.new_name)
        if orig_decl_id_ptr == null or cand_decl_id_ptr == null:
            return false
        if not plan.new_name.equal(plan.old_name):
            if orig_root_ana.value_binding_ids.get(plan.new_name) != null:
                return false
            if cand_root_ana.value_binding_ids.get(plan.old_name) != null:
                return false
        let orig_decl_occ = navigation.module_value_decl_in_ast(orig_root_ana.source_file, plan.old_name) else:
            return false
        let cand_decl_occ = navigation.module_value_decl_in_ast(cand_root_ana.source_file, plan.new_name) else:
            return false
        if orig_decl_occ.line != plan.decl_line or orig_decl_occ.column != plan.decl_column:
            return false
        let mapped_decl = map_orig_span_to_cand(
            orig_starts.as_span(), cand_starts.as_span(), orig_src, cand_root_src, plan, root_idx, orig_decl_occ.line, orig_decl_occ.column
        )
        if (
            not mapped_decl.ok
            or not mapped_decl.is_edited
            or mapped_decl.line != cand_decl_occ.line
            or mapped_decl.column != cand_decl_occ.column
        ):
            return false
        matched_edits += 1
        var bare_targets: ptr_uint = 0
        if not compare_provider_bare_sites(
            ref_of(orig_root_ana), ref_of(cand_root_ana),
            unsafe: read(orig_decl_id_ptr), unsafe: read(cand_decl_id_ptr),
            orig_starts.as_span(), cand_starts.as_span(), orig_src, cand_root_src,
            plan, root_idx, ref_of(bare_targets),
        ):
            return false
        matched_edits += bare_targets
    else:
        # Verify provider module is present and renamed in this importer's program.
        let prov_doc = unsafe: read(snap.docs.data + snap.provider_index)
        let op_mi = find_program_module_index(orig_prog, prov_doc.path.as_str(), prov_doc.canonical_path.as_str()) else:
            return count_plan_edits_for_doc(plan, root_idx) == 0z
        let cp_mi = find_program_module_index(cand_prog, prov_doc.path.as_str(), prov_doc.canonical_path.as_str()) else:
            return false
        let op_mname = unsafe: read(orig_prog.modules.data + op_mi).module_name.as_str()
        let cp_mname = unsafe: read(cand_prog.modules.data + cp_mi).module_name.as_str()
        let op_ai = find_program_analysis_by_name(orig_prog, op_mname) else:
            return false
        let cp_ai = find_program_analysis_by_name(cand_prog, cp_mname) else:
            return false
        let op_ana = unsafe: read(orig_prog.analyses.data + op_ai)
        let cp_ana = unsafe: read(cand_prog.analyses.data + cp_ai)
        if op_ana.value_binding_ids.get(plan.old_name) == null or cp_ana.value_binding_ids.get(plan.new_name) == null:
            return false
        if not compare_importer_bare_sites(
            ref_of(orig_root_ana), ref_of(cand_root_ana),
            orig_starts.as_span(), cand_starts.as_span(), orig_src, cand_root_src,
            plan, root_idx,
        ):
            return false

    var qual_targets: ptr_uint = 0
    if not compare_module_imported_sites(
        ref_of(orig_root_ana), ref_of(cand_root_ana), snap, root_idx,
        orig_starts.as_span(), cand_starts.as_span(), orig_src, cand_root_src,
        plan, ref_of(qual_targets),
    ):
        return false
    matched_edits += qual_targets
    return matched_edits == count_plan_edits_for_doc(plan, root_idx)


function verify_single_root_orig_vs_cand(
    snap: ref[navigation.FrozenProgramSnapshot],
    plan: ref[RenamePlan],
    cand_overrides: ref[map_mod.Map[string.String, string.String]],
    root_idx: ptr_uint,
    callable_req: ptr[CallableRequest]?,
    obs: ptr[RenameVerifyObservation]?,
) -> bool:
    let doc = unsafe: read(snap.docs.data + root_idx)
    if not doc.has_source:
        return false
    var key = string.String.from_str(doc.path.as_str())
    let cand_ptr = cand_overrides.get(key)
    key.release()
    if cand_ptr == null:
        return false
    let cand_root_src = unsafe: read(cand_ptr).as_str()
    var root_views = vec.Vec[str].create()
    var rvi: ptr_uint = 0
    while rvi < doc.roots.len():
        root_views.push(unsafe: read(doc.roots.data + rvi).as_str())
        rvi += 1
    var verify_region = heap.create_region()
    let prev = heap.begin_region(ptr_of(verify_region))
    var orig_prog = loader.check_program_with_source(
        doc.path.as_str(),
        root_views.as_span(),
        snap.platform,
        doc.source.as_str(),
        true,
        null,
        ptr_of(snap.open_overrides),
    )
    var cand_prog = loader.check_program_with_source(
        doc.path.as_str(),
        root_views.as_span(),
        snap.platform,
        cand_root_src,
        true,
        null,
        ptr_of(cand_overrides),
    )
    let ok = compare_orig_and_cand_programs(
        ref_of(orig_prog), ref_of(cand_prog), snap, plan, root_idx, cand_root_src, callable_req, obs
    )
    cand_prog.release()
    orig_prog.release()
    heap.end_region(prev)
    verify_region.release_all()
    root_views.release()
    return ok


## Verify `plan` across isolated original and candidate programs for every
## affected open root (provider + every open reverse-dependency importer + any
## open doc touched by `plan.edits`) with zero live workspace cache mutation.
public function verify_rename_plan_original_vs_candidate(
    snap: ref[navigation.FrozenProgramSnapshot],
    plan: ref[RenamePlan],
    hook: ptr[RenameTestHook]?,
    callable_req: ptr[CallableRequest]?,
    obs: ptr[RenameVerifyObservation]?,
) -> bool:
    if hook != null:
        unsafe: read(hook).candidate_entries += 1
    if obs != null:
        unsafe:
            read(obs).origin_visited = 0
            read(obs).original_comparisons = 0
            read(obs).refusal_reason = VERIFY_REFUSAL_NONE
    defer:
        if hook != null:
            unsafe: read(hook).candidate_completions += 1
    # Canonical-order/shape invariant: validation sorts and dedupes once, then a
    # post-validation fault hook may mutate. Reject any corruption here (read-only)
    # before building overlays or serializing. Never resort/repair.
    if not plan.validated or plan.edits.len() == 0:
        return false
    var order_i: ptr_uint = 0
    var doc_count: ptr_uint = 0
    while order_i < plan.edits.len():
        let ed = unsafe: read(plan.edits.data + order_i)
        if ed.doc_index >= snap.docs.len() or ed.provider_doc_index != snap.provider_index:
            return false
        if ed.role == PLAN_ROLE_UNKNOWN or ed.length == 0z or ed.line == 0z or ed.column == 0z:
            return false
        if ed.length != plan.old_name.len:
            return false
        let doc = unsafe: read(snap.docs.data + ed.doc_index)
        if not doc.is_open or not doc.has_source:
            return false
        let src_len = doc.source.as_str().len
        if ed.start_byte > src_len or ed.length > src_len - ed.start_byte:
            return false
        if (
            ed.role == PLAN_ROLE_DECL
            and (ed.doc_index != plan.decl_doc_index or ed.line != plan.decl_line or ed.column != plan.decl_column)
        ):
            return false
        if order_i > 0:
            let prev = unsafe: read(plan.edits.data + (order_i - 1))
            if prev.doc_index > ed.doc_index:
                return false
            if prev.doc_index == ed.doc_index and prev.start_byte >= ed.start_byte:
                return false
            if prev.doc_index == ed.doc_index and prev.start_byte + prev.length > ed.start_byte:
                return false
            if prev.doc_index != ed.doc_index:
                doc_count = 0
        doc_count += 1
        if not shift_fits(plan.old_name.len, plan.new_name.len, doc_count, src_len):
            return false
        order_i += 1
    var cand_overrides = map_mod.Map[string.String, string.String].create()
    defer: workspace.release_string_string_map(ref_of(cand_overrides))
    var di: ptr_uint = 0
    while di < snap.docs.len():
        let doc = unsafe: read(snap.docs.data + di)
        if doc.has_source:
            var cand_src = if count_plan_edits_for_doc(plan, di) > 0z: apply_plan_edits_to_source(
                doc.source.as_str(), plan, di
            ) else: string.String.from_str(doc.source.as_str())
            if not doc.canonical_path.as_str().equal(doc.path.as_str()):
                workspace.set_owned_string_map_entry(
                    ref_of(cand_overrides),
                    string.String.from_str(doc.canonical_path.as_str()),
                    string.String.from_str(cand_src.as_str()),
                )
            workspace.set_owned_string_map_entry(
                ref_of(cand_overrides),
                string.String.from_str(doc.path.as_str()),
                cand_src,
            )
        di += 1

    var affected_roots = vec.Vec[ptr_uint].create()
    defer: affected_roots.release()
    var ri: ptr_uint = 0
    while ri < snap.rev_indices.len():
        let idx = unsafe: read(snap.rev_indices.data + ri)
        ri += 1
        if plan.callable or unsafe: read(snap.docs.data + idx).is_open:
            affected_roots.push(idx)
    var ei: ptr_uint = 0
    while ei < plan.edits.len():
        let eidx = unsafe: read(plan.edits.data + ei).doc_index
        ei += 1
        var seen = false
        var ai: ptr_uint = 0
        while ai < affected_roots.len():
            if unsafe: read(affected_roots.data + ai) == eidx:
                seen = true
                break
            ai += 1
        if not seen:
            affected_roots.push(eidx)

    var origin_seen = false
    var vi: ptr_uint = 0
    while vi < affected_roots.len():
        let root_idx = unsafe: read(affected_roots.data + vi)
        vi += 1
        if plan.callable and callable_req != null:
            let req = unsafe: read(callable_req)
            if root_idx == req.request_doc_index:
                origin_seen = true
                if obs != null:
                    unsafe: read(obs).origin_visited = 1
        if not verify_single_root_orig_vs_cand(snap, plan, ref_of(cand_overrides), root_idx, callable_req, obs):
            return false
    if plan.callable and not origin_seen:
        if obs != null:
            unsafe: read(obs).refusal_reason = VERIFY_REFUSAL_ORIGIN_NOT_VISITED
        return false
    return true


## Recheck every frozen document in `snap` against live workspace buffers and
## versions immediately before serializing a verified plan.
function snapshot_is_fresh(
    ws: ref[workspace.Workspace],
    snap: ref[navigation.FrozenProgramSnapshot],
) -> bool:
    var i: ptr_uint = 0
    while i < snap.docs.len():
        let doc = unsafe: read(snap.docs.data + i)
        i += 1
        if ws.is_open_path(doc.path.as_str()) != doc.is_open:
            return false
        var cur_src = ws.document_source(doc.path.as_str()) else:
            return false
        let hash_ok = workspace.source_content_hash(cur_src.as_str()) == doc.content_hash
        let bytes_ok = cur_src.as_str().equal(doc.source.as_str())
        cur_src.release()
        if not hash_ok or not bytes_ok:
            return false
        match ws.document_version(doc.path.as_str()):
            Option.some as cur_ver:
                if not doc.has_version or cur_ver.value != doc.version:
                    return false
            Option.none:
                if doc.has_version:
                    return false
    return true


## Serialize ONLY the validated `RenamePlan` using its frozen document texts
## and negotiated position encoding.
function serialize_validated_plan(
    plan: ref[RenamePlan],
    snap: ref[navigation.FrozenProgramSnapshot],
) -> string.String:
    if not plan.validated or plan.edits.len() == 0:
        return string.String.create()
    var result = string.String.create()
    result.append("{\"changes\":{")
    var first_doc = true
    var idx: ptr_uint = 0
    while idx < plan.edits.len():
        let cur_doc_idx = unsafe: read(plan.edits.data + idx).doc_index
        let doc = unsafe: read(snap.docs.data + cur_doc_idx)
        var lines = utils.split_lines(doc.source.as_str())
        var doc_edits = string.String.create()
        while idx < plan.edits.len() and unsafe: read(plan.edits.data + idx).doc_index == cur_doc_idx:
            let e = unsafe: read(plan.edits.data + idx)
            idx += 1
            if doc_edits.len() > 0:
                doc_edits.append(",")
            let tok = cursor.CursorToken(line = e.line, column = e.column, length = e.length, text = plan.old_name)
            append_edit_span(ref_of(doc_edits), tok, plan.new_name, ref_of(lines), snap.position_encoding_utf16)
        lines.release()
        if doc_edits.len() > 0:
            var doc_uri = navigation.file_uri_for_path(doc.path.as_str())
            append_document_changes(ref_of(result), doc_uri.as_str(), ref_of(doc_edits), ref_of(first_doc))
            doc_uri.release()
        doc_edits.release()
    if first_doc:
        result.release()
        return string.String.create()
    result.append("}}")
    return result


## Syntactic role of an identifier occurrence for a member/qualified rename:
## 1 = member access (`.name`), 2 = function/method definition name, 0 = a bare
## local/use/call.  The shared definition index can mis-resolve a same-named
## bare local to a method, so member identity renames classify the exact token
## context instead of trusting navigation for bare occurrences.
function occurrence_member_role(lines: ref[vec.Vec[str]], occ: cursor.CursorToken) -> ptr_uint:
    let lz = if occ.line > 0: occ.line - 1 else: 0z
    let line_text = utils.line_at(lines, lz)
    var plen = if occ.column > 0: occ.column - 1 else: 0z
    if plen > line_text.len:
        plen = line_text.len
    var j: ptr_uint = plen
    while j > 0:
        let bc = line_text.byte_at(j - 1)
        if bc == 32 or bc == 9 or bc == 10 or bc == 13:
            j -= 1
        else:
            break
    if j > 0 and line_text.byte_at(j - 1) == 46:
        return 1z
    let kw = "function"
    if j >= kw.len:
        let start = j - kw.len
        if bytes_match_at_lsp(line_text, start, kw):
            if start == 0:
                return 2z
            let before = line_text.byte_at(start - 1)
            if before == 32 or before == 9 or before == 10 or before == 13:
                return 2z
    return 0z


## Cursor-independent category of the resolved declaration, from parsed compiler
## facts rather than the initiating click or source indentation:
##   1 = method (a non-static function in an `extending Type:` block),
##   2 = free or module/top-level function,
##   4 = module-level constant/global value,
##   3 = type-owned field, another unsupported declaration, or uncertain facts.
## Declaration and reference cursors resolve to the same identity, so this
## classification is identical from either initiation point.  Owner and keyword
## kind come from the AST and the definition index; there is no comment or
## indentation exception list and no lexical fallback.
function classify_identity_kind(ws: ref[workspace.Workspace], identity: RenameIdentity, name: str) -> ptr_uint:
    let def_line = identity.line
    match navigation.definition_owner_name(ws, identity.path.as_str(), def_line):
        Option.some as owner:
            owner.value.release()
            return 1z
        Option.none:
            pass
    # LSP SymbolKinds from the parsed declaration keyword (definition_index):
    # 12 = Function, 13 = Variable, 14 = Constant.
    let sym_kind = navigation.definition_symbol_kind(ws, identity.path.as_str(), def_line, name)
    if sym_kind == 12z:
        return 2z
    if sym_kind == 14z or sym_kind == 13z:
        return 4z
    # No method owner and no function/value keyword symbol: a struct field, a
    # named label, an unsupported type declaration, or an unwarmed/uncertain
    # document.  Member bare-exclusion plus the declaration completeness gate
    # refuse such renames atomically with zero edits rather than emit an
    # unprovable partial edit set.
    return 3z


## Whether the occurrence's own definition resolves to `identity`.
function occurrence_matches_identity(
    ws: ref[workspace.Workspace],
    path: str,
    doc_uri: str,
    source: str,
    occ: cursor.CursorToken,
    identity: RenameIdentity,
) -> bool:
    var payload = navigation.resolve_cursor(ws, doc_uri, source, occ.line - 1, occ.column - 1, false) else:
        return false
    payload.hover_text.release()
    payload.docs.release()
    payload.from_modules.release()
    var matches = false
    if payload.line == identity.line and payload.column == identity.column:
        if payload.target_uri.len() > 0:
            match uri_ops.file_uri_to_path(payload.target_uri.as_str()):
                Option.some as candidate_path:
                    matches = candidate_path.value.as_str().equal(identity.path.as_str())
                    candidate_path.value.release()
                Option.none:
                    pass
        else:
            matches = path.equal(identity.path.as_str())
    payload.target_uri.release()
    return matches


## Append `"<uri>":[<edits>]` to the changes object, comma-separated.
function append_document_changes(
    result: ref[string.String],
    doc_uri: str,
    edits: ref[string.String],
    first_doc: ref[bool],
) -> void:
    if not read(first_doc):
        result.append(",")
    read(first_doc) = false
    result.append("\"")
    proto.append_escaped(result, doc_uri)
    result.append("\":[")
    result.append(edits.as_str())
    result.append("]")


## Handle textDocument/prepareRename: the range of the identifier under the
## cursor when there is one, else null (rename not possible here).
public function handle_prepare_rename(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
    id: json.Value,
    prepare_service: proc(
        src: str, pth: str, ln: ptr_uint, col: ptr_uint, ctx: RenameInspectionContext
    ) -> RenamePrepareResult,
) -> void:
    var file_path = uri_ops.file_uri_to_path(uri) else:
        proto.write_response(id, json.null_value())
        return
    defer:
        file_path.release()
    var content = ws.document_source(file_path.as_str()) else:
        proto.write_response(id, json.null_value())
        return
    defer:
        content.release()
    let hit = cursor.rename_identifier_at(content.as_str(), line, character)
    if hit.state == 0 or hit.state == 3:
        proto.write_response(id, json.null_value())
        return
    let target = hit.token

    if hit.state == 2:
        # Interpolation origin: prove local-rename eligibility without a probe
        # new name.  Only a proven plain local let/var is preparable.
        var root_views = vec.Vec[str].create()
        defer:
            root_views.release()
        collect_root_views(ws, ref_of(root_views))
        var overrides = vec.Vec[RenameSourceOverride].create()
        defer:
            overrides.release()
        collect_overrides(ws, ref_of(overrides))
        let ctx = RenameInspectionContext(
            root = ws.root_path.as_str(),
            platform = ws.platform,
            mode = ws.dependency_resolution_mode.as_str(),
            roots = root_views.as_span(),
            overrides = overrides.as_span(),
        )
        let pr = prepare_service(
            content.as_str(),
            file_path.as_str(),
            target.line,
            target.column,
            ctx,
        )
        if not pr.ok:
            proto.write_response(id, json.null_value())
            return
        # Prepare returns the clicked occurrence range, not the declaration.
    else:
        # Shared imported-value / local-field / local-method classification:
        # a receiver shadowed by a nearer local is a local field on a non-call read
        # (prepareRename answers null), while a method call (`a.BONUS()`) proceeds.
        match workspace.analysis_entry_for(ws, file_path.as_str()):
            Option.some as doc_pr:
                let epr = unsafe: read(doc_pr.value)
                let cls = navigation.classify_imported_value(
                    content.as_str(), epr.analysis.source_file, ref_of(epr.analysis), line, character, target
                )
                if cls.kind == navigation.IMPORTED_CURSOR_LOCAL_FIELD:
                    proto.write_response(id, json.null_value())
                    return
                if cls.kind == navigation.IMPORTED_CURSOR_UNKNOWN:
                    proto.write_response(id, json.null_value())
                    return
                if (
                    cls.kind == navigation.IMPORTED_CURSOR_NOT_APPLICABLE
                    and cursor.member_dot_at(content.as_str(), line, character)
                    and not cursor.member_call_at(content.as_str(), line, character)
                ):
                    match cursor.dot_receiver_at(content.as_str(), line, character):
                        Option.some as recv_pr:
                            var bpr = scope_mod.collect_bindings(content.as_str(), epr.analysis.source_file)
                            let ilpr = scope_mod.local_binding_line(ref_of(bpr), recv_pr.value, target.line)
                            bpr.release()
                            match ilpr:
                                Option.some:
                                    proto.write_response(id, json.null_value())
                                    return
                                Option.none:
                                    pass
                        Option.none:
                            pass
            Option.none:
                pass
        # A module-value name at a non-occurrence position (field decl/label etc.)
        # must not be prepared as the module value.
        match workspace.analysis_entry_for(ws, file_path.as_str()):
            Option.some as doc_pr2:
                let epr2 = unsafe: read(doc_pr2.value)
                let vb2 = epr2.analysis.value_binding_ids.get(target.text)
                if vb2 != null:
                    var prep_incomplete = false
                    var probe2 = navigation.collect_module_value_occurrences(
                        ws, file_path.as_str(), epr2.analysis.module_name, target.text, true, ref_of(prep_incomplete)
                    )
                    if prep_incomplete:
                        probe2.release()
                        proto.write_response(id, json.null_value())
                        return
                    let in_set2 = navigation.occurrence_set_contains(
                        ref_of(probe2), file_path.as_str(), target.line, target.column
                    )
                    let probe2_len = probe2.len()
                    probe2.release()
                    if not in_set2 and not prep_incomplete and probe2_len > 0:
                        proto.write_response(id, json.null_value())
                        return
            Option.none:
                pass

    # Ordinary origin: run shared name-independent local eligibility proof.
    # Nonlocal/module-value identity cases keep existing prepare behavior via
    # identity_retry; local malformed/missing dependency graphs are refused.
    if hit.state != 2:
        var root_views_pr = vec.Vec[str].create()
        defer: root_views_pr.release()
        collect_root_views(ws, ref_of(root_views_pr))
        var overrides_pr = vec.Vec[RenameSourceOverride].create()
        defer: overrides_pr.release()
        collect_overrides(ws, ref_of(overrides_pr))
        let ctx_pr = RenameInspectionContext(
            root = ws.root_path.as_str(),
            platform = ws.platform,
            mode = ws.dependency_resolution_mode.as_str(),
            roots = root_views_pr.as_span(),
            overrides = overrides_pr.as_span(),
        )
        let pr2 = prepare_service(
            content.as_str(),
            file_path.as_str(),
            target.line,
            target.column,
            ctx_pr,
        )
        if not pr2.ok and not pr2.identity_retry:
            proto.write_response(id, json.null_value())
            return

    let lz = if target.line > 0: target.line - 1 else: 0z
    var col = if target.column > 0: target.column - 1 else: 0z
    var end_col = col + target.length
    if ws.position_encoding_utf16:
        let line_text = utils.source_line(content.as_str(), target.line)
        end_col = utils.byte_to_utf16_column(line_text, end_col)
        col = utils.byte_to_utf16_column(line_text, col)
    var json_text = string.String.create()
    defer:
        json_text.release()
    json_text.append("{\"range\":{\"start\":{\"line\":")
    json_text.append_format(f"#{lz}")
    json_text.append(",\"character\":")
    json_text.append_format(f"#{col}")
    json_text.append("},\"end\":{\"line\":")
    json_text.append_format(f"#{lz}")
    json_text.append(",\"character\":")
    json_text.append_format(f"#{end_col}")
    json_text.append("}},\"placeholder\":\"")
    proto.append_escaped(ref_of(json_text), target.text)
    json_text.append("\"}")
    proto.write_response_raw(id, json_text.as_str())


## One `TextEdit` object for an occurrence.  `utf16` is always true when the
## caller is an LSP request; the parameter keeps the same-file and identity
## paths on one conversion boundary.
function append_edit_span(
    result: ref[string.String],
    occ: cursor.CursorToken,
    new_name: str,
    lines: ref[vec.Vec[str]],
    utf16: bool,
) -> void:
    let lz = if occ.line > 0: occ.line - 1 else: 0z
    var col = if occ.column > 0: occ.column - 1 else: 0z
    var end_col = col + occ.length
    if utf16:
        let line_text = utils.line_at(lines, lz)
        end_col = utils.byte_to_utf16_column(line_text, end_col)
        col = utils.byte_to_utf16_column(line_text, col)
    result.append("{\"range\":{\"start\":{\"line\":")
    result.append_format(f"#{lz}")
    result.append(",\"character\":")
    result.append_format(f"#{col}")
    result.append("},\"end\":{\"line\":")
    result.append_format(f"#{lz}")
    result.append(",\"character\":")
    result.append_format(f"#{end_col}")
    result.append("}},\"newText\":\"")
    proto.append_escaped(result, new_name)
    result.append("\"}")


## Build the `{"changes":{…}}` WorkspaceEdit for a validated engine plan.  The
## engine edits are exact 1-based byte ranges; `append_edit_span` performs the
## LSP 0-based line and UTF-16 code-unit conversion on the current buffer.
function build_engine_edits_json(
    uri: str,
    new_name: str,
    edits: ref[vec.Vec[RenameServiceEdit]],
    source: str,
    utf16: bool,
) -> string.String:
    var result = string.String.create()
    result.append("{\"changes\":{\"")
    append_escaped(ref_of(result), uri)
    result.append("\":[")
    var lines = utils.split_lines(source)
    var ei: ptr_uint = 0
    while ei < edits.len():
        let edit_ptr = edits.get(ei) else:
            break
        let edit = unsafe: read(edit_ptr)
        if ei > 0:
            result.append(",")
        let token = cursor.CursorToken(text = new_name, line = edit.line, column = edit.column, length = edit.length)
        append_edit_span(ref_of(result), token, new_name, ref_of(lines), utf16)
        ei += 1
    lines.release()
    result.append("]}}")
    return result


function append_escaped(output: ref[string.String], text: str) -> void:
    proto.append_escaped(output, text)
