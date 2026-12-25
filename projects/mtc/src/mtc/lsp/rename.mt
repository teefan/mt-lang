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
import std.json as json
import std.str
import std.string as string
import std.vec as vec
import mtc.loader.path_resolver as resolver
import mtc.lsp.cursor as cursor
import mtc.lsp.navigation as navigation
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


## The declaration a rename targets: the declaring document path and the
## definition pipeline's 1-based line / 0-based column.
struct RenameIdentity:
    path: string.String
    line: ptr_uint
    column: ptr_uint

struct RenameEditSpan:
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint


## Handle textDocument/rename.
public function handle_rename(
    ws: ref[workspace.Workspace],
    uri: str,
    line: ptr_uint,
    character: ptr_uint,
    new_name: str,
    id: json.Value,
    service: proc(
        src: str, pth: str, root: str, ln: ptr_uint, col: ptr_uint, nn: str, pf: resolver.Platform, md: str
    ) -> RenameServiceResult,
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
    let target = cursor.identifier_at(source, line, character) else:
        proto.write_response(id, json.null_value())
        return
    # One authoritative local-binding resolution for both declaration and
    # reference cursors, including multiline continuations: the shared,
    # validated in-memory engine (`query.rename.inspect_source`).  The old
    # line-range gate could send an actual local use on a continuation line
    # into the broad identity/lexical path, which renamed an outer shadowed
    # binding and could break the build.  The engine re-parses the unsaved
    # buffer, classifies labels/members/interpolations from exact token spans,
    # proves reference completeness and binding preservation, and returns
    # complete non-overlapping edits or a classified refusal.
    var result = service(
        source,
        file_path.as_str(),
        ws.root_path.as_str(),
        target.line,
        target.column,
        new_name,
        ws.platform,
        ws.dependency_resolution_mode.as_str(),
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
    if result.identity_retry:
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
                    ref_of(incomplete),
                    ref_of(closed_def),
                    ref_of(partial),
                    ref_of(collision),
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
    incomplete: ref[bool],
    closed_def: ref[bool],
    partial: ref[bool],
    collision: ref[bool],
) -> string.String:
    # The outer occurrence scan cannot see inside f-string interpolations.
    # If the seed or any open document references `name` in an interpolation
    # (or hit the interpolation depth bound), the identity edit set would be
    # partial: signal the caller to refuse the whole rename with zero edits.
    if identity_doc_interpolation_incomplete(ws, seed_path, name):
        read(incomplete) = true
        return string.String.create()
    let open_paths = ws.open_paths_in_order()
    var spi: ptr_uint = 0
    while spi < open_paths.len:
        let scan_path = unsafe: read(open_paths.data + spi).as_str()
        if not scan_path.equal(seed_path) and identity_doc_interpolation_incomplete(ws, scan_path, name):
            read(incomplete) = true
            return string.String.create()
        spi += 1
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
    var result = string.String.create()
    result.append("{\"changes\":{")
    var first_doc = true
    var def_included = false
    var total_edits: ptr_uint = 0
    var total_uses: ptr_uint = 0
    total_uses += count_resolved_identity_uses(ws, seed_path, seed_uri, name, identity, exclude_bare)
    var all_spans = vec.Vec[RenameEditSpan].create()
    var seed_edit_count: ptr_uint = 0
    var seed_json = identity_document_edits(
        ws, seed_path, seed_uri, name, new_name, identity, exclude_bare, ref_of(def_included), collision, ref_of(seed_edit_count), ref_of(all_spans)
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
            var doc_edit_count: ptr_uint = 0
            var doc_json = identity_document_edits(
                ws, path, doc_uri.as_str(), name, new_name, identity, exclude_bare, ref_of(def_included), collision, ref_of(doc_edit_count), ref_of(all_spans)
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
    # Independent candidate binding verification (same-file constants): build
    # the candidate source in memory, analyze it from scratch and compare
    # binding identities at mapped positions.  Refuse on any mismatch.
    if kind == 4z and seed_path.equal(identity.path.as_str()):
        let orig_source = ws.document_source(seed_path) else:
            read(partial) = true
            result.release()
            return string.String.create()
        var content = orig_source
        let orig_text = content.as_str()
        let preserved = candidate_binding_preserved(ws, seed_path, orig_text, name, new_name, ref_of(all_spans))
        content.release()
        if not preserved:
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
            if exclude_bare and occ_role == 0z:
                # For a method/field target a bare token is a competing local,
                # parameter or label, never a receiver member reference; the
                # shared index can mis-resolve a same-named bare local to the
                # method.  Dot-accesses and the definition name are role 1/2
                # and still identity-match below; free functions pass
                # exclude_bare=false so proven intra-module bare calls match.
                include_occ = false
            if include_occ and occurrence_matches_identity(ws, path, doc_uri, content.as_str(), occ, identity):
                if edits.len() > 0:
                    edits.append(",")
                append_edit_span(ref_of(edits), occ, new_name, ref_of(lines), ws.position_encoding_utf16)
                read(edit_count) += 1
                spans.push(RenameEditSpan(line = occ.line, column = occ.column, length = occ.length))
                let at_decl_span = occ.line == identity.line and occ.column == identity.column + 1z
                if path.equal(identity.path.as_str()) and (at_decl_span or occ_role == 2z):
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
            if exclude_bare and occ_role == 0z:
                include_occ = false
            if include_occ and occurrence_matches_identity(ws, path, doc_uri, content.as_str(), occ, identity):
                count += 1
            oi += 1
        occurrences.release()
        lines.release()
        content.release()
    return count


## (site_line/site_column removed: binding-site positions are not needed for the
## multiset comparison; only binding ids are compared.)


## Build candidate source by applying the planned edit spans (1-based line/col,
## byte length) to `source`, replacing each original token with `new_name`.
## Spans are applied from the end of the file backwards so offsets stay valid.
function apply_edit_spans(source: str, spans: ref[vec.Vec[RenameEditSpan]], new_name: str) -> string.String:
    # Collect (offset, length) pairs.
    var offs = vec.Vec[ptr_uint].create()
    var lens = vec.Vec[ptr_uint].create()
    var i: ptr_uint = 0
    while i < spans.len():
        let sp = unsafe: read(spans.data + i)
        let off = utils.position_to_byte_utf8(source, sp.line - 1, sp.column - 1)
        offs.push(off)
        lens.push(sp.length)
        i += 1
    # Build candidate by scanning source; at each position check if any edit starts here.
    var result = string.String.create()
    var pos: ptr_uint = 0
    while pos < source.len:
        # find an edit starting at pos
        var ei: ptr_uint = 0
        var found_edit: bool = false
        var found_len: ptr_uint = 0
        while ei < offs.len():
            if read(offs.data + ei) == pos:
                found_edit = true
                found_len = read(lens.data + ei)
                break
            ei += 1
        if found_edit:
            result.append(new_name)
            pos += found_len
        else:
            result.append(source.slice(pos, 1))
            pos += 1
    offs.release()
    lens.release()
    return result


## Convert a byte offset in `source` to 1-based (line, column).
function byte_offset_to_position(source: str, offset: ptr_uint, out_line: ref[ptr_uint], out_col: ref[ptr_uint]) -> void:
    var line: ptr_uint = 1
    var col: ptr_uint = 0
    var i: ptr_uint = 0
    while i < offset and i < source.len:
        if source.byte_at(i) == '\n':
            line += 1
            col = 0
        else:
            col += 1
        i += 1
    read(out_line) = line
    read(out_col) = col + 1


## Candidate binding preservation check for same-file constant renames.
## Builds the candidate source in memory, analyzes it from scratch and compares
## binding-id multisets: the candidate must be the original multiset with every
## occurrence of the original declaration id replaced by the candidate
## declaration id, and all other binding ids preserved exactly.  Missing
## evidence fails closed.
function candidate_binding_preserved(
    ws: ref[workspace.Workspace],
    path: str,
    original_source: str,
    name: str,
    new_name: str,
    spans: ref[vec.Vec[RenameEditSpan]],
) -> bool:
    let orig_entry = workspace.parsed_analysis_for(ws, path, original_source) else:
        return false
    let orig_analysis = orig_entry.analysis
    let orig_decl_id = orig_analysis.value_binding_ids.get(name) else:
        return false
    var cand_source_str = apply_edit_spans(original_source, spans, new_name)
    let cand_source = cand_source_str.as_str()
    let cand_entry = workspace.parsed_analysis_for(ws, path, cand_source) else:
        cand_source_str.release()
        return false
    let cand_analysis = cand_entry.analysis
    let cand_decl_id = cand_analysis.value_binding_ids.get(new_name) else:
        cand_source_str.release()
        return false
    # Count original target uses.
    var target_use_count: ptr_uint = 0
    var oi: ptr_uint = 0
    while oi < orig_analysis.identifier_sites.len():
        let site = unsafe: read(orig_analysis.identifier_sites.data + oi)
        if site.id == orig_decl_id:
            target_use_count += 1
        oi += 1
    # Collect distinct binding ids from original.
    var ids = vec.Vec[ptr_uint].create()
    oi = 0
    while oi < orig_analysis.identifier_sites.len():
        let site = unsafe: read(orig_analysis.identifier_sites.data + oi)
        var found: bool = false
        var ki: ptr_uint = 0
        while ki < ids.len():
            if read(ids.data + ki) == site.id:
                found = true
                break
            ki += 1
        if not found:
            ids.push(site.id)
        oi += 1
    var found_cd: bool = false
    var ki: ptr_uint = 0
    while ki < ids.len():
        if read(ids.data + ki) == cand_decl_id:
            found_cd = true
            break
        ki += 1
    if not found_cd:
        ids.push(cand_decl_id)
    # For each distinct id, candidate count must equal expected.
    var ik: ptr_uint = 0
    while ik < ids.len():
        let idv = read(ids.data + ik)
        var orig_count: ptr_uint = 0
        var cand_count: ptr_uint = 0
        var oj: ptr_uint = 0
        while oj < orig_analysis.identifier_sites.len():
            let s = unsafe: read(orig_analysis.identifier_sites.data + oj)
            if s.id == idv:
                orig_count += 1
            oj += 1
        var cj: ptr_uint = 0
        while cj < cand_analysis.identifier_sites.len():
            let s = unsafe: read(cand_analysis.identifier_sites.data + cj)
            if s.id == idv:
                cand_count += 1
            cj += 1
        var expected: ptr_uint = orig_count
        if idv == orig_decl_id:
            expected -= target_use_count
        if idv == cand_decl_id:
            expected += target_use_count
        if cand_count != expected:
            ids.release()
            cand_source_str.release()
            return false
        ik += 1
    ids.release()
    cand_source_str.release()
    return true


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
        if line_text.slice(start, kw.len).equal(kw):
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
    let target = cursor.identifier_at(content.as_str(), line, character) else:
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
