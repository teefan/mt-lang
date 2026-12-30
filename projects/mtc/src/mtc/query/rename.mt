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


## One identifier occurrence with absolute byte offsets and 1-based line and
## byte column.
struct Occurrence:
    start_byte: ptr_uint
    end_byte: ptr_uint
    line: ptr_uint
    column: ptr_uint


## One renamed occurrence plus the hover text it rendered before the edit.
struct RenameSite:
    occurrence: Occurrence
    hover: string.String


## A binding with the lexical extent of its block, in 1-based lines.
struct BindingSite:
    name: str
    line: ptr_uint
    end_line: ptr_uint
    decl_column: ptr_uint
    is_toplevel: bool
    kind: ptr_uint


## Per-line block depth from the lexer's indent/dedent tokens, so a binding's
## scope is its real lexical block instead of the AST's under-approximated
## region end (statement nodes record only their first line).
struct BlockMap:
    entries: vec.Vec[DepthEntry]
    last_line: ptr_uint


struct DepthEntry:
    line: ptr_uint
    depth: ptr_uint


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
function collect_occurrences(source: str, name: str, hit_limit: ref[bool]) -> vec.Vec[Occurrence]:
    var result = vec.Vec[Occurrence].create()
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer:
        lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer:
        tokens.release()
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if token.kind == tk.TokenKind.identifier:
            if token_mod.token_lexeme(token, source).equal(name):
                result.push(Occurrence(
                    start_byte = token.start_offset,
                    end_byte = token.end_offset,
                    line = token.line,
                    column = token.column,
                ))
        else if token.kind == tk.TokenKind.fstring:
            let lexeme = token_mod.token_lexeme(token, source)
            var inner = fstring.interpolation_tokens(token.start_offset, lexeme, token.line, token.column, hit_limit)
            defer:
                inner.release()
            var inner_index: ptr_uint = 0
            while inner_index < inner.len():
                let inner_ptr = inner.get(inner_index) else:
                    break
                let part = unsafe: read(inner_ptr)
                inner_index += 1
                if part.kind != tk.TokenKind.identifier:
                    continue
                let text = source.slice(part.start_offset, part.end_offset - part.start_offset)
                if text.equal(name):
                    result.push(Occurrence(
                        start_byte = part.start_offset,
                        end_byte = part.end_offset,
                        line = part.line,
                        column = part.column,
                    ))
    return result


## Occurrences of `name` per line, as a count lookup by 1-based line.
function count_occurrences_on_line(occurrences: span[Occurrence], line: ptr_uint) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < occurrences.len:
        if occurrences[index].line == line:
            count += 1
        index += 1
    return count


function first_occurrence_column(occurrences: span[Occurrence], line: ptr_uint) -> Option[ptr_uint]:
    var best: ptr_uint = 0
    var found = false
    var index: ptr_uint = 0
    while index < occurrences.len:
        let occ = occurrences[index]
        index += 1
        if occ.line != line:
            continue
        if not found or occ.column < best:
            best = occ.column
            found = true
    if not found:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = best)


function last_line_of(source: str) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < source.len:
        if source.byte_at(index) == 10:
            count += 1
        index += 1
    if source.len > 0 and source.byte_at(source.len - 1) != 10:
        count += 1
    return count


## Depth of every statement-start line (the lexer's block structure).  Blank
## lines and continuations inherit the previous statement's depth through
## `depth_at`, which is what the block-end scan wants.
function build_block_map(source: str) -> BlockMap:
    var entries = vec.Vec[DepthEntry].create()
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer:
        lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer:
        tokens.release()
    var depth: ptr_uint = 0
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if token.kind == tk.TokenKind.indent:
            depth += 1
            continue
        if token.kind == tk.TokenKind.dedent:
            if depth > 0:
                depth -= 1
            continue
        if token.kind == tk.TokenKind.newline or token.kind == tk.TokenKind.eof:
            continue
        if entries.len() > 0:
            let previous = entries.get(entries.len() - 1) else:
                break
            if unsafe: read(previous).line == token.line:
                continue
        entries.push(DepthEntry(line = token.line, depth = depth))
    return BlockMap(entries = entries, last_line = last_line_of(source))


function release_block_map(map: ref[BlockMap]) -> void:
    map.entries.release()


## The block depth in effect at `line` (the last statement at or before it).
function depth_at(map: ref[BlockMap], line: ptr_uint) -> ptr_uint:
    var depth: ptr_uint = 0
    var index: ptr_uint = 0
    while index < map.entries.len():
        let entry_ptr = map.entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        index += 1
        if entry.line > line:
            break
        depth = entry.depth
    return depth


## The last line of the block that contains `line` at `depth`: the line before
## the first later statement at a shallower depth.
function block_end(map: ref[BlockMap], line: ptr_uint, depth: ptr_uint) -> ptr_uint:
    var probe = line + 1
    while probe <= map.last_line:
        if depth_at(map, probe) < depth:
            return probe - 1
        probe += 1
    return map.last_line


function is_name_byte(ch: ubyte) -> bool:
    return utils.is_word_byte(ch) or ch >= 128


function bytes_match_at(text: str, offset: ptr_uint, needle: str) -> bool:
    if offset + needle.len > text.len:
        return false
    var i: ptr_uint = 0
    while i < needle.len:
        if text.byte_at(offset + i) != needle.byte_at(i):
            return false
        i += 1
    return true


## 1-based byte column of the first whole-word `name` in `line_text`.
function first_word_column(line_text: str, name: str) -> Option[ptr_uint]:
    if name.len == 0:
        return Option[ptr_uint].none
    var index: ptr_uint = 0
    while index + name.len <= line_text.len:
        if (
            bytes_match_at(line_text, index, name)
            and (index == 0 or not is_name_byte(line_text.byte_at(index - 1)))
            and (index + name.len == line_text.len or not is_name_byte(line_text.byte_at(index + name.len)))
        ):
            return Option[ptr_uint].some(value = index + 1)
        index += 1
    return Option[ptr_uint].none


## Build identity sites for every binding the scope walk reports.  Extents are
## lexical (indentation), not the AST's region approximation.
function build_binding_sites(source: str, ast_file: ast.SourceFile, map: ref[BlockMap]) -> vec.Vec[BindingSite]:
    var bindings = scope_mod.collect_bindings(source, ast_file)
    defer:
        bindings.release()
    var sites = vec.Vec[BindingSite].create()
    var index: ptr_uint = 0
    while index < bindings.len():
        let binding_ptr = bindings.get(index) else:
            break
        let binding = unsafe: read(binding_ptr)
        index += 1
        var end_line: ptr_uint = map.last_line
        var decl_column: ptr_uint = 0
        let line_text = utils.source_line(source, binding.line)
        if binding.is_toplevel:
            end_line = map.last_line
        else if binding.kind == scope_mod.BINDING_PARAM:
            # A parameter is declared on the function header line, whose
            # indentation depth is the outer one (0 at top level); block_end
            # from that depth scans to EOF and made a later helper's parameter
            # cover an earlier function.  The scope walk already bounds a
            # parameter to its enclosing declaration region.
            end_line = binding.scope_end
        else:
            end_line = block_end(map, binding.line, depth_at(map, binding.line))
        match first_word_column(line_text, binding.name):
            Option.some as column:
                decl_column = column.value
            Option.none:
                decl_column = 1
        sites.push(BindingSite(
            name = binding.name,
            line = binding.line,
            end_line = end_line,
            decl_column = decl_column,
            is_toplevel = binding.is_toplevel,
            kind = binding.kind,
        ))
    return sites


## True when the binding is in effect at the 1-based `line`/`column`.
function site_covers(site: BindingSite, line: ptr_uint, column: ptr_uint) -> bool:
    if site.is_toplevel:
        return true
    if line < site.line or line > site.end_line:
        return false
    if line == site.line and column < site.decl_column:
        return false
    return true


## The innermost binding of `name` in effect at a position.
function effective_binding(sites: span[BindingSite], name: str, line: ptr_uint, column: ptr_uint) -> Option[ptr_uint]:
    var best: ptr_uint = 0
    var best_line: ptr_uint = 0
    var found = false
    var index: ptr_uint = 0
    while index < sites.len:
        let site = sites[index]
        index += 1
        if not site.name.equal(name):
            continue
        if not site_covers(site, line, column):
            continue
        if not found or site.line >= best_line:
            best = index - 1
            best_line = site.line
            found = true
    if not found:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = best)


## Check the declaration statement that starts at `line` for the binding
## `name`: the statement must contain no other occurrence of the name (an
## initializer or inline branch that refers to an outer binding would be
## indistinguishable from the new binding in a line-range scope), and a
## top-level `else:` must not open a block (a guarded `let ... else:` binds the
## name only on success, but the scope walk covers the else body too).
## None when the statement is safe to rename; otherwise the refusal text.
function statement_name_check(source: str, line: ptr_uint, name: str) -> Option[str]:
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer:
        lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer:
        tokens.release()
    var started = false
    var depth: ptr_uint = 0
    var occurrences: ptr_uint = 0
    var else_pending = false
    var incomplete = false
    var last_kind: tk.TokenKind = tk.TokenKind.eof
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if not started:
            if (
                token.line == line
                and token.kind == tk.TokenKind.identifier
                and token_mod.token_lexeme(token, source).equal(name)
            ):
                started = true
                occurrences = 1
            continue
        if else_pending:
            if token.kind == tk.TokenKind.colon:
                continue
            if token.kind == tk.TokenKind.newline or token.kind == tk.TokenKind.eof:
                return Option[str].some(value = "the declaration is a guarded `let ... else:` binding; the scope walk cannot separate the success binding from the else body")
            else_pending = false
        if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
            depth += 1
            continue
        if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
            if depth > 0:
                depth -= 1
            continue
        if depth == 0 and token.kind == tk.TokenKind.newline:
            if last_kind == tk.TokenKind.colon:
                return Option[str].some(value = "the declaration opens a block before its end; the statement span cannot be established")
            break
        if depth == 0 and token.kind == tk.TokenKind.tk_else:
            else_pending = true
        if token.kind == tk.TokenKind.identifier:
            if token_mod.token_lexeme(token, source).equal(name):
                occurrences += 1
        else if token.kind == tk.TokenKind.fstring:
            let lexeme = token_mod.token_lexeme(token, source)
            var inner = fstring.interpolation_tokens(
                token.start_offset, lexeme, token.line, token.column, ref_of(incomplete)
            )
            defer:
                inner.release()
            var inner_index: ptr_uint = 0
            while inner_index < inner.len():
                let inner_ptr = inner.get(inner_index) else:
                    break
                let part = unsafe: read(inner_ptr)
                inner_index += 1
                if part.kind != tk.TokenKind.identifier:
                    continue
                let text = source.slice(part.start_offset, part.end_offset - part.start_offset)
                if text.equal(name):
                    occurrences += 1
        if (
            token.kind != tk.TokenKind.newline
            and token.kind != tk.TokenKind.indent
            and token.kind != tk.TokenKind.dedent
        ):
            last_kind = token.kind
    if incomplete:
        return Option[str].some(value = "a format-string interpolation in the declaration is nested beyond the bounded traversal depth; its references cannot be proven complete")
    if occurrences > 1:
        return Option[str].some(value = "the declaration statement contains another occurrence of the same name; the scope walk cannot prove which one each reference means")
    return Option[str].none

const ROLE_LABEL: ptr_uint = 1
const ROLE_MEMBER: ptr_uint = 2


## An identifier name that is not a local-variable reference: a named
## argument/constructor label (`f(name = ...)`, `Point(name = ...)`) or a
## member-access name (`obj.field`).  Spans are exact original byte ranges.
struct SpecialSpan:
    start_byte: ptr_uint
    end_byte: ptr_uint
    role: ptr_uint


## Syntactic role map for one source file.  Built from the lexer tokens (which
## already remove comments and whitespace), so a label is recognized even when
## a newline or comment follows the opening paren — the case the old
## space/tab-only backward scan missed.
struct RoleMap:
    spans: vec.Vec[SpecialSpan]
    ## True when an interpolation traversal hit the depth bound and the role
    ## set may be incomplete; gates fail closed rather than trust partial facts.
    incomplete: bool


function release_role_map(roles: ref[RoleMap]) -> void:
    roles.spans.release()


## Index of the nearest significant token strictly before `pos`, skipping
## newline/indent/dedent (comments are never lexed).  None at the start.
function prev_significant_index(tokens: span[token_mod.Token], pos: ptr_uint) -> Option[ptr_uint]:
    var j = pos
    while j > 0:
        j -= 1
        let kind = tokens[j].kind
        if kind == tk.TokenKind.newline or kind == tk.TokenKind.indent or kind == tk.TokenKind.dedent:
            continue
        return Option[ptr_uint].some(value = j)
    return Option[ptr_uint].none


## The syntactic role of one identifier from its significant neighbor kinds:
## a named-argument label (`name =` directly after `(` or `,`) or a member name
## (`.name`, but not `..name`).  Outer-code and interpolation-group traversals
## share this decision so both apply the parser's exact named-argument grammar.
## Returns 0 for an ordinary declaration/reference.
function role_from_kinds(
    has_next: bool,
    next_kind: tk.TokenKind,
    has_prev: bool,
    prev_kind: tk.TokenKind,
    has_before_dot: bool,
    before_dot_kind: tk.TokenKind,
) -> ptr_uint:
    if has_next and next_kind == tk.TokenKind.equal and has_prev:
        if prev_kind == tk.TokenKind.lparen or prev_kind == tk.TokenKind.comma:
            return ROLE_LABEL
    if has_prev and prev_kind == tk.TokenKind.dot:
        if not has_before_dot:
            return ROLE_MEMBER
        if before_dot_kind != tk.TokenKind.dot and before_dot_kind != tk.TokenKind.dot_dot:
            return ROLE_MEMBER
    return 0


## Classify argument labels and member names inside every `#{...}` interpolation
## of one fstring token.  Each interpolation part is classified on its own
## significant-token group (the lexer already drops newline/indent/dedent), so
## neighbor context never joins across the `}` / `#{` boundary.  Spans are
## absolute document offsets, matching `collect_occurrences`.
function collect_interpolation_roles(
    spans: ref[vec.Vec[SpecialSpan]],
    source: str,
    token: token_mod.Token,
    hit_limit: ref[bool],
) -> void:
    let lexeme = token_mod.token_lexeme(token, source)
    var inner = fstring.interpolation_tokens(token.start_offset, lexeme, token.line, token.column, hit_limit)
    defer:
        inner.release()
    var group_start: ptr_uint = 0
    while group_start < inner.len():
        let first_ptr = inner.get(group_start) else:
            break
        let first = unsafe: read(first_ptr)
        let group = first.part
        var group_end = group_start + 1
        while group_end < inner.len():
            let group_ptr = inner.get(group_end) else:
                break
            let group_token = unsafe: read(group_ptr)
            if group_token.part != group:
                break
            group_end += 1
        var k = group_start
        while k < group_end:
            let inner_ptr = inner.get(k) else:
                break
            let it = unsafe: read(inner_ptr)
            if it.kind == tk.TokenKind.identifier:
                var has_next = false
                var next_kind: tk.TokenKind = tk.TokenKind.eof
                if k + 1 < group_end:
                    let next_ptr = inner.get(k + 1) else:
                        break
                    let next_token = unsafe: read(next_ptr)
                    has_next = true
                    next_kind = next_token.kind
                var has_prev = false
                var prev_kind: tk.TokenKind = tk.TokenKind.eof
                if k > group_start:
                    let prev_ptr = inner.get(k - 1) else:
                        break
                    let prev_token = unsafe: read(prev_ptr)
                    has_prev = true
                    prev_kind = prev_token.kind
                var has_before_dot = false
                var before_dot_kind: tk.TokenKind = tk.TokenKind.eof
                if has_prev and prev_kind == tk.TokenKind.dot and k - 1 > group_start:
                    let before_ptr = inner.get(k - 2) else:
                        break
                    let before_token = unsafe: read(before_ptr)
                    has_before_dot = true
                    before_dot_kind = before_token.kind
                let role = role_from_kinds(has_next, next_kind, has_prev, prev_kind, has_before_dot, before_dot_kind)
                if role != 0:
                    spans.push(SpecialSpan(start_byte = it.start_offset, end_byte = it.end_offset, role = role))
            k += 1
        group_start = group_end


## Classify every identifier token as an argument label, a member name or an
## ordinary reference, mirroring the parser's own named-argument grammar
## (`call_args`: a name followed by a single `=`, after `(` or `,`).
function collect_role_map(source: str) -> RoleMap:
    var spans = vec.Vec[SpecialSpan].create()
    var incomplete = false
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer:
        lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer:
        tokens.release()
    let token_span = tokens.as_span()
    var index: ptr_uint = 0
    while index < tokens.len():
        let token_ptr = tokens.get(index) else:
            break
        let token = unsafe: read(token_ptr)
        index += 1
        if token.kind == tk.TokenKind.fstring:
            collect_interpolation_roles(ref_of(spans), source, token, ref_of(incomplete))
            continue
        if token.kind != tk.TokenKind.identifier:
            continue
        let start = token.start_offset
        let end = token.end_offset
        var has_next = false
        var next_kind: tk.TokenKind = tk.TokenKind.eof
        if index < tokens.len():
            let next_ptr = tokens.get(index) else:
                break
            let next_token = unsafe: read(next_ptr)
            has_next = true
            next_kind = next_token.kind
        var prev_index: ptr_uint = 0
        var has_prev = false
        var prev_kind: tk.TokenKind = tk.TokenKind.eof
        match prev_significant_index(token_span, index - 1):
            Option.some as prev:
                has_prev = true
                prev_index = prev.value
                prev_kind = token_span[prev.value].kind
            Option.none:
                pass
        var has_before_dot = false
        var before_dot_kind: tk.TokenKind = tk.TokenKind.eof
        if has_prev and prev_kind == tk.TokenKind.dot:
            match prev_significant_index(token_span, prev_index):
                Option.some as before_dot:
                    has_before_dot = true
                    before_dot_kind = token_span[before_dot.value].kind
                Option.none:
                    pass
        let role = role_from_kinds(has_next, next_kind, has_prev, prev_kind, has_before_dot, before_dot_kind)
        if role != 0:
            spans.push(SpecialSpan(start_byte = start, end_byte = end, role = role))
    return RoleMap(spans = spans, incomplete = incomplete)


## The special role of the exact identifier span, or 0 for an ordinary
## declaration/reference/interpolation occurrence.
function role_at(spans: span[SpecialSpan], start: ptr_uint, end: ptr_uint) -> ptr_uint:
    var index: ptr_uint = 0
    while index < spans.len:
        let sp = spans[index]
        if sp.start_byte == start and sp.end_byte == end:
            return sp.role
        index += 1
    return 0


## The ordered protected-name facts of one source: every named-argument label
## (`L:name`) and member-access name (`M:name`), including identifiers inside
## `#{...}` interpolations, in source order and newline-joined.  A correct local
## rename changes none of them; only declaration and ordinary value identifiers
## (which carry no protected role) may change.
function protected_fact_string(source: str, incomplete: ref[bool]) -> string.String:
    var facts = string.String.create()
    var roles = collect_role_map(source)
    defer:
        release_role_map(ref_of(roles))
    read(incomplete) = roles.incomplete
    var index: ptr_uint = 0
    while index < roles.spans.len():
        let span_ptr = roles.spans.get(index) else:
            break
        let special = unsafe: read(span_ptr)
        index += 1
        if special.role == ROLE_LABEL:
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
function is_ambiguous_colon_occurrence(source: str, occ: Occurrence) -> bool:
    var next = occ.end_byte
    while next < source.len and (source.byte_at(next) == 32 or source.byte_at(next) == 9):
        next += 1
    if next >= source.len or source.byte_at(next) != 58:
        return false
    if next + 1 < source.len and source.byte_at(next + 1) == 58:
        return false
    let line_text = utils.source_line(source, occ.line)
    var start: ptr_uint = 0
    while start < line_text.len and (line_text.byte_at(start) == 32 or line_text.byte_at(start) == 9):
        start += 1
    return start == occ.column - 1


## True when the declaration line is a plain top-of-line `let NAME` / `var NAME`
## statement (not destructuring, a parameter, a loop or an arm binding).
function plain_local_decl(source: str, line: ptr_uint, name: str) -> bool:
    let text = utils.source_line(source, line).trim_ascii_whitespace()
    var after_keyword: str
    if text.starts_with("let "):
        after_keyword = text.slice(4, text.len - 4)
    else if text.starts_with("var "):
        after_keyword = text.slice(4, text.len - 4)
    else:
        return false
    if not after_keyword.starts_with(name):
        return false
    if after_keyword.len > name.len:
        if is_name_byte(after_keyword.byte_at(name.len)):
            return false
    return true


## True when some occurrence of `new_name` inside the target's scope would be
## captured by the renamed binding (it currently resolves to an outer binding,
## a parameter declared before the target, a module-level name or nothing).
function capture_inward(
    source: str,
    roles: ref[RoleMap],
    sites: span[BindingSite],
    target_line: ptr_uint,
    target_end: ptr_uint,
    new_name: str,
) -> bool:
    var new_hit = false
    var occurrences = collect_occurrences(source, new_name, ref_of(new_hit))
    defer:
        occurrences.release()
    if new_hit:
        return true
    var index: ptr_uint = 0
    while index < occurrences.len():
        let occ_ptr = occurrences.get(index) else:
            break
        let occ = unsafe: read(occ_ptr)
        index += 1
        if occ.line < target_line or occ.line > target_end:
            continue
        if role_at(roles.spans.as_span(), occ.start_byte, occ.end_byte) != 0:
            continue
        if is_ambiguous_colon_occurrence(source, occ):
            return true
        match effective_binding(sites, new_name, occ.line, occ.column):
            Option.some as found:
                let site = sites[found.value]
                if site.line > target_line:
                    continue
                return true
            Option.none:
                return true
    return false


## True when a renamed occurrence would be captured by an inner binding of
## `new_name` declared after the target.
function capture_outward(
    sites: span[BindingSite],
    target_line: ptr_uint,
    new_name: str,
    renamed_lines: span[ptr_uint],
) -> bool:
    var index: ptr_uint = 0
    while index < sites.len:
        let site = sites[index]
        index += 1
        if site.is_toplevel or not site.name.equal(new_name):
            continue
        if site.line <= target_line:
            continue
        var occurrence: ptr_uint = 0
        while occurrence < renamed_lines.len:
            let line = renamed_lines[occurrence]
            occurrence += 1
            if line >= site.line and line <= site.end_line:
                return true
    return false


## True when `new_name` already declares a binding on the target's line, in
## the target's scope, or later in the same block.
function binding_collision(
    sites: span[BindingSite],
    target_line: ptr_uint,
    target_end: ptr_uint,
    new_name: str,
) -> bool:
    var index: ptr_uint = 0
    while index < sites.len:
        let site = sites[index]
        index += 1
        if not site.name.equal(new_name):
            continue
        if site.line == target_line:
            return true
        if site_covers(site, target_line, 1):
            return true
        if site.line >= target_line and site.line <= target_end and site.end_line == target_end:
            return true
    return false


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


## Push the lines of `text` (without the newline) into `lines`.
function split_lines(text: str, lines: ref[vec.Vec[str]]) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 10:
            lines.push(text.slice(start, index - start))
            start = index + 1
        index += 1
    if start < text.len:
        lines.push(text.slice(start, text.len - start))


function line_at(lines: ref[vec.Vec[str]], index: ptr_uint) -> str:
    let item = lines.get(index) else:
        return ""
    return unsafe: read(item)


## Unified diff with two context lines.  Identifier replacement never changes
## the line count, so old and new lines compare index by index; each run of
## changed lines emits all removals before all additions.
function build_rename_diff(source: str, candidate: str, path_rel: str) -> string.String:
    var old_lines = vec.Vec[str].create()
    defer:
        old_lines.release()
    var new_lines = vec.Vec[str].create()
    defer:
        new_lines.release()
    split_lines(source, ref_of(old_lines))
    split_lines(candidate, ref_of(new_lines))
    let total = old_lines.len()
    var diff = string.String.create()
    diff.append("--- a/")
    diff.append(path_rel)
    diff.push_byte(10)
    diff.append("+++ b/")
    diff.append(path_rel)
    diff.push_byte(10)
    var changes = vec.Vec[ptr_uint].create()
    defer:
        changes.release()
    var scan: ptr_uint = 0
    while scan < total:
        if not line_at(old_lines, scan).equal(line_at(new_lines, scan)):
            changes.push(scan)
        scan += 1
    var group_start_index: ptr_uint = 0
    while group_start_index < changes.len():
        let first_ptr = changes.get(group_start_index) else:
            break
        let first_change = unsafe: read(first_ptr)
        var last_change = first_change
        var next = group_start_index + 1
        while next < changes.len():
            let candidate_change_ptr = changes.get(next) else:
                break
            let candidate_change = unsafe: read(candidate_change_ptr)
            if candidate_change - last_change - 1 > 4:
                break
            last_change = candidate_change
            next += 1
        let hunk_start = if first_change > 2: first_change - 2 else: 0
        var hunk_end = last_change + 2
        if hunk_end >= total:
            hunk_end = total - 1
        append_hunk_header(ref_of(diff), hunk_start, hunk_end)
        var line_index = hunk_start
        while line_index <= hunk_end:
            if line_at(old_lines, line_index).equal(line_at(new_lines, line_index)):
                diff.push_byte(32)
                diff.append(line_at(old_lines, line_index))
                diff.push_byte(10)
                line_index += 1
                continue
            var run_end = line_index
            while run_end <= hunk_end and not line_at(old_lines, run_end).equal(line_at(new_lines, run_end)):
                run_end += 1
            var removal = line_index
            while removal < run_end:
                diff.push_byte(45)
                diff.append(line_at(old_lines, removal))
                diff.push_byte(10)
                removal += 1
            var addition = line_index
            while addition < run_end:
                diff.push_byte(43)
                diff.append(line_at(new_lines, addition))
                diff.push_byte(10)
                addition += 1
            line_index = run_end
        group_start_index = next
    return diff


function append_hunk_header(output: ref[string.String], start: ptr_uint, end: ptr_uint) -> void:
    output.append("@@ -")
    output.append_format(f"#{start + 1},#{end - start + 1}")
    output.append(" +")
    output.append_format(f"#{start + 1},#{end - start + 1}")
    output.append(" @@")
    output.push_byte(10)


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
function push_edit(edits: ref[vec.Vec[RenameEdit]], occ: Occurrence) -> bool:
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
            and bytes_match_at(text, index, from_name)
            and (index == 0 or not is_name_byte(text.byte_at(index - 1)))
            and (index + from_name.len == text.len or not is_name_byte(text.byte_at(index + from_name.len)))
        ):
            result.append(to_name)
            index += from_name.len
            continue
        result.push_byte(text.byte_at(index))
        index += 1
    return result


## The unique binding site with this name, declaration line and column.
function unique_site(sites: span[BindingSite], name: str, line: ptr_uint, column: ptr_uint) -> Option[ptr_uint]:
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
    var map = build_block_map(candidate)
    defer:
        release_block_map(ref_of(map))
    var sites = build_binding_sites(candidate, ast_file, ref_of(map))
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
        match effective_binding(sites.as_span(), new_name, edit.line, column):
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
    var leftover = collect_occurrences(candidate, target_name, ref_of(leftover_hit))
    defer:
        leftover.release()
    var leftover_roles = collect_role_map(candidate)
    defer:
        release_role_map(ref_of(leftover_roles))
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
        if role_at(leftover_roles.spans.as_span(), lo.start_byte, lo.end_byte) != 0:
            continue
        match effective_binding(sites.as_span(), target_name, lo.line, lo.column):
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
struct RenameSettings:
    root: str
    platform: resolver.Platform
    mode: str
    roots: span[str]
    overrides: span[rename_mod.RenameSourceOverride]


function canonical_or_self(path: str) -> string.String:
    match fs.canonicalize(path):
        Result.success as ok:
            return ok.value
        Result.failure as failure:
            var err = failure.error
            err.release()
            return string.String.from_str(path)


function same_target_identity(path: str, target_path: str, target_canonical: str) -> bool:
    if path.equal(target_path):
        return true
    if target_canonical.len == 0:
        return false
    var path_canon = canonical_or_self(path)
    defer: path_canon.release()
    return path_canon.as_str().equal(target_canonical)


function target_override_conflict(
    path_abs: str,
    source: str,
    overrides: span[rename_mod.RenameSourceOverride],
    message: ref[string.String],
) -> bool:
    var target_canon = canonical_or_self(path_abs)
    defer: target_canon.release()
    var i: ptr_uint = 0
    while i < overrides.len:
        let ov = unsafe: read(overrides.data + i)
        i += 1
        if not same_target_identity(ov.path, path_abs, target_canon.as_str()):
            continue
        if not ov.source.equal(source):
            message.append("conflicting open buffers for target ")
            message.append(path_abs)
            message.append(": requested buffer differs from ")
            message.append(ov.path)
            return true
    return false


function normalized_target_overrides(
    path_abs: str,
    source: str,
    overrides: span[rename_mod.RenameSourceOverride],
) -> vec.Vec[rename_mod.RenameSourceOverride]:
    var target_canon = canonical_or_self(path_abs)
    defer: target_canon.release()
    var result = vec.Vec[rename_mod.RenameSourceOverride].create()
    var saw_target = false
    var i: ptr_uint = 0
    while i < overrides.len:
        let ov = unsafe: read(overrides.data + i)
        i += 1
        if same_target_identity(ov.path, path_abs, target_canon.as_str()):
            result.push(rename_mod.RenameSourceOverride(path = ov.path, source = source))
            if ov.path.equal(path_abs):
                saw_target = true
            continue
        result.push(ov)
    if not saw_target:
        result.push(rename_mod.RenameSourceOverride(path = path_abs, source = source))
    return result


function rename_workspace(settings: RenameSettings) -> workspace.Workspace:
    var ws = workspace.Workspace.create(settings.root)
    ws.platform = settings.platform
    if settings.mode.len > 0 and not settings.mode.equal("auto"):
        ws.set_dependency_resolution_mode(settings.mode)
    if settings.roots.len > 0:
        ws.set_roots(settings.roots)
    var i: ptr_uint = 0
    while i < settings.overrides.len:
        let ov = unsafe: read(settings.overrides.data + i)
        ws.open_path(ov.path, ov.source)
        i += 1
    return ws


function validate_candidate(
    plan: ref[RenamePlan],
    settings: RenameSettings,
    sites: span[RenameSite],
    before_semantic: span[analyzer.SemanticDiagnostic],
    before_parse: ptr_uint,
    before_lex: ptr_uint,
    candidate: str,
) -> RenameValidation:
    var validation = default_validation()
    validation.performed = true
    var candidate_overrides = normalized_target_overrides(
        plan.path_abs.as_str(),
        candidate,
        settings.overrides,
    )
    defer:
        candidate_overrides.release()
    let candidate_settings = RenameSettings(
        root = settings.root,
        platform = settings.platform,
        mode = settings.mode,
        roots = settings.roots,
        overrides = candidate_overrides.as_span(),
    )
    var ws = rename_workspace(candidate_settings)
    defer:
        ws.release()
    ws.open_path(plan.path_abs.as_str(), candidate)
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
    plan.diff = build_rename_diff(plan.source.as_str(), candidate, plan.path_rel.as_str())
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
    settings: RenameSettings,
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
    if not dependency_graph_is_proven(ref_of(doc)):
        refuse(
            plan,
            line,
            column,
            "rename/incomplete-graph",
            "required dependency evidence is unavailable; resolve imports/modules and run preview again",
        )
        return
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            if dep_snapshot.has_malformed_dependency(ref_of(program), plan.path_abs.as_str()):
                var msg = dep_snapshot.malformed_dependency_message(ref_of(program), plan.path_abs.as_str())
                defer:
                    msg.release()
                refuse(plan, line, column, "rename/malformed-dependency", msg.as_str())
                return
        Option.none:
            pass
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


function collect_and_finalize_local_rename(
    plan: ref[RenamePlan],
    ws: ref[workspace.Workspace],
    doc: ref[workspace.DocumentAnalysis],
    analysis: ref[analyzer.Analysis],
    roles: ref[RoleMap],
    sites: span[BindingSite],
    occurrences: ref[vec.Vec[Occurrence]],
    target: BindingSite,
    target_index: ptr_uint,
    path_abs: str,
    settings: RenameSettings,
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
        if role_at(roles.spans.as_span(), occ.start_byte, occ.end_byte) != 0:
            continue
        if is_ambiguous_colon_occurrence(plan.source.as_str(), occ):
            refuse(
                plan,
                occ.line,
                occ.column,
                "rename/ambiguous-scope",
                "an occurrence in this scope is a line-leading `name:` pattern the scope walk does not classify; refusing to guess",
            )
            return
        var same_binding = false
        match effective_binding(sites, plan.target_name.as_str(), occ.line, occ.column):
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
    if not dependency_graph_is_proven(ref_of(doc)):
        refuse(
            plan,
            line,
            column,
            "rename/incomplete-graph",
            "required dependency evidence is unavailable; resolve imports/modules and run preview again",
        )
        return
    match doc.program:
        Option.some as program_opt:
            let program = program_opt.value
            if dep_snapshot.has_malformed_dependency(ref_of(program), plan.path_abs.as_str()):
                var msg = dep_snapshot.malformed_dependency_message(ref_of(program), plan.path_abs.as_str())
                defer:
                    msg.release()
                refuse(plan, line, column, "rename/malformed-dependency", msg.as_str())
                return
        Option.none:
            pass
    if prepare != null:
        unsafe:
            read(prepare).ok = true
            read(prepare).line = hit.token.line
            read(prepare).column = hit.token.column
            read(prepare).length = hit.token.length
        return
    if binding_collision(sites, target.line, target.end_line, new_name):
        refuse(
            plan,
            line,
            column,
            "rename/collision",
            "new name already declares a binding on this line, in this scope, or later in this block",
        )
        return
    if capture_inward(plan.source.as_str(), roles, sites, target.line, target.end_line, new_name):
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
    if capture_outward(sites, target.line, new_name, renamed_lines.as_span()):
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
    sites: span[BindingSite],
    target: BindingSite,
    line: ptr_uint,
    column: ptr_uint,
) -> bool:
    match statement_name_check(plan.source.as_str(), target.line, plan.target_name.as_str()):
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
        if not plain_local_decl(plan.source.as_str(), guard.line, plan.target_name.as_str()):
            refuse(
                plan,
                guard.line,
                1,
                "rename/ambiguous-scope",
                "a same-named binding in this scope is not a plain let/var declaration; capture cannot be proven",
            )
            return false
        match statement_name_check(plan.source.as_str(), guard.line, plan.target_name.as_str()):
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
    let settings = RenameSettings(
        root = package_root,
        platform = platform,
        mode = mode,
        roots = roots,
        overrides = overrides,
    )
    return inspect_local(source, path_abs, path_rel, line, column, new_name, options_key, settings, null)


function inspect_local(
    source: str, path_abs: str, path_rel: str, line: ptr_uint, column: ptr_uint,
    new_name: str, options_key: str, settings: RenameSettings, prepare: ptr[rename_mod.RenamePrepareResult]?,
) -> RenamePlan:
    var plan = empty_plan(path_rel, line, column, new_name)
    plan.path_abs.release()
    plan.path_abs = string.String.from_str(path_abs)
    if line == 0 or column == 0:
        refuse(ref_of(plan), line, column, "rename/invalid-position", "line and column are 1-based positive positions")
        return plan
    if prepare == null and not valid_identifier(new_name):
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/invalid-name",
            "new name must be one Milk Tea identifier, not a keyword, `_` or `this`",
        )
        return plan
    plan.source = string.String.from_str(source)
    plan.original_sha256 = sha256_source(plan.source.as_str())
    var conflict_message = string.String.create()
    if target_override_conflict(path_abs, plan.source.as_str(), settings.overrides, ref_of(conflict_message)):
        var conflict = string.String.from_str(conflict_message.as_str())
        conflict_message.release()
        refuse(ref_of(plan), line, column, "rename/target-alias-conflict", conflict.as_str())
        conflict.release()
        return plan
    conflict_message.release()
    var normalized_overrides = normalized_target_overrides(path_abs, plan.source.as_str(), settings.overrides)
    defer:
        normalized_overrides.release()
    let local_settings = RenameSettings(
        root = settings.root,
        platform = settings.platform,
        mode = settings.mode,
        roots = settings.roots,
        overrides = normalized_overrides.as_span(),
    )
    var roles = collect_role_map(plan.source.as_str())
    defer:
        release_role_map(ref_of(roles))
    let hit = cursor.rename_identifier_at(plan.source.as_str(), line - 1, column - 1)
    if roles.incomplete or hit.state == 3:
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/incomplete-traversal",
            "a format-string interpolation is nested beyond the bounded traversal depth; the complete reference and role set cannot be proven, so no rename is planned",
        )
        return plan
    var ws = rename_workspace(local_settings)
    defer: ws.release()
    ws.open_path(path_abs, plan.source.as_str())
    if hit.state == 0:
        refuse(ref_of(plan), line, column, "rename/no-identifier", "no identifier at the requested position")
        return plan
    let target_token = hit.token
    let token_offset = hit.start_offset
    plan.target_name = string.String.from_str(target_token.text)
    plan.target_length = target_token.length
    if prepare == null and plan.target_name.as_str().equal(new_name):
        refuse(ref_of(plan), line, column, "rename/same-name", "new name is identical to the current name")
        return plan
    let clicked_role = role_at(roles.spans.as_span(), token_offset, token_offset + target_token.length)
    if clicked_role == ROLE_MEMBER:
        # A direct click on a member after `.` is an intentional non-local
        # target (a method, an imported module function or a field), not the
        # protected-member span of a local rename.  Let the transport try the
        # proven definition-identity rename; unresolved/ambiguous identity
        # still fails closed there.  ROLE_LABEL and local safety refusals stay
        # non-retryable.  Interpolation origins never retry: the cursor is
        # inside an interpolation expression and must not fall through to the
        # B7/module-value identity path.
        if hit.state != 2:
            plan.identity_retry = true
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/unsupported-target",
            "the identifier is a member name after `.`; M5.1 renames local bindings only",
        )
        return plan
    if clicked_role == ROLE_LABEL:
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/unsupported-target",
            "the identifier is a named-argument label; M5.1 renames local bindings only",
        )
        return plan
    let doc_opt = workspace.document_analysis_for(ws, path_abs)
    if doc_opt.is_none():
        refuse(
            ref_of(plan), line, column, "rename/analysis-unavailable", "no semantic analysis is available for this file"
        )
        return plan
    let doc = doc_opt.unwrap()
    var analysis = doc.analysis
    plan.module_name.release()
    plan.module_name = string.String.from_str(analysis.module_name)
    var map = build_block_map(plan.source.as_str())
    defer:
        release_block_map(ref_of(map))
    var sites = build_binding_sites(plan.source.as_str(), doc.ast_file, ref_of(map))
    defer:
        sites.release()
    let target_index_opt = effective_binding(
        sites.as_span(), plan.target_name.as_str(), target_token.line, target_token.column
    )
    if target_index_opt.is_none():
        # Interpolation origins must not reach the B7/module-value identity
        # retry: only ordinary outer-token clicks may fall through.
        if hit.state != 2:
            plan.identity_retry = true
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
    if target.is_toplevel:
        # Interpolation origins must not reach the B7/module-value identity
        # retry path.
        if hit.state != 2:
            plan.identity_retry = true
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/unsupported-target",
            "target is a module-level declaration; M5.1 renames function-local let/var bindings only",
        )
        return plan
    if target.kind != scope_mod.BINDING_IMMUTABLE and target.kind != scope_mod.BINDING_MUTABLE:
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/unsupported-target",
            "target is a parameter or a non-local binding; M5.1 renames let/var locals only",
        )
        return plan
    if not plain_local_decl(plan.source.as_str(), target.line, plan.target_name.as_str()):
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/unsupported-target",
            "declaration is not a plain top-of-line `let NAME`/`var NAME`; destructuring, parameters, loop and match bindings are unsupported",
        )
        return plan
    plan.target_line = target.line
    var occ_hit = false
    var occurrences = collect_occurrences(plan.source.as_str(), plan.target_name.as_str(), ref_of(occ_hit))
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
    if not local_scope_proven(ref_of(plan), sites.as_span(), target, line, column):
        return plan
    let decl_column = first_occurrence_column(occurrences.as_span(), target.line) else:
        refuse(
            ref_of(plan),
            line,
            column,
            "rename/partial-reference",
            "the declaration occurrence was not found; refusing an unprovable reference set",
        )
        return plan
    plan.target_column = decl_column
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
        prepare,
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
    let settings = RenameSettings(
        root = ctx.root,
        platform = ctx.platform,
        mode = ctx.mode,
        roots = ctx.roots,
        overrides = ctx.overrides,
    )
    var plan = inspect_local(source, path_abs, path_abs, line, column, "", "", settings, ptr_of(prep))
    if not prep.ok and plan.identity_retry:
        prep.identity_retry = true
    plan.release()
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
    let settings = RenameSettings(root = package_root, platform = platform, mode = mode, roots = roots)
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
            var ws = rename_workspace(settings)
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


function dependency_snapshot_refusal(
    expected: ref[dep_snapshot.DependencySnapshot],
    path_abs: str,
    package_root: str,
    platform: resolver.Platform,
    mode: str,
    roots: span[str],
) -> Option[string.String]:
    let current_opt = current_dependency_snapshot(path_abs, package_root, platform, mode, roots)
    match current_opt:
        Option.none:
            return Option[string.String].some(value = string.String.from_str(
                "resolved dependencies could not be revalidated after preview",
            ))
        Option.some as current_payload:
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
        Option.none:
            return Option[string.String].some(value = string.String.from_str(
                "resolved dependencies could not be revalidated before replacement",
            ))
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


## Re-read the written text: parse clean, the same semantic-diagnostic count
## and every mapped occurrence still resolving to the renamed declaration.
function verify_final_file(plan: ref[RenamePlan], settings: RenameSettings, disk: str) -> bool:
    var uri = navigation.file_uri_for_path(plan.path_abs.as_str())
    defer:
        uri.release()
    var ws = rename_workspace(settings)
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
    let settings = RenameSettings(root = package_root, platform = platform, mode = mode, roots = roots)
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
