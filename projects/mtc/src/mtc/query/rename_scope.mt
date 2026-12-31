## Lexical scope, occurrence and binding helpers for semantic rename.
##
## This module owns block-map construction, occurrence collection, binding-site
## discovery, effective-binding resolution, collision/capture checks and the
## declaration/ambiguity guards used by the rename orchestrator.
import std.string as string
import std.vec as vec

import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk
import mtc.lsp.fstring as fstring
import mtc.lsp.scope as scope_mod
import mtc.lsp.utils as utils
import mtc.parser.ast as ast

public struct Occurrence:
    start_byte: ptr_uint
    end_byte: ptr_uint
    line: ptr_uint
    column: ptr_uint

## One lexical binding declaration site.

public struct BindingSite:
    name: str
    line: ptr_uint
    end_line: ptr_uint
    decl_column: ptr_uint
    is_toplevel: bool
    kind: ptr_uint

## Per-line block depth from the lexer's indent/dedent tokens, so a binding's
## scope is its real lexical block instead of the AST's under-approximated
## region end (statement nodes record only their first line).
public struct BlockMap:
    entries: vec.Vec[DepthEntry]
    ## For each entry i: index of the next entry j > i with depth strictly
    ## shallower than entries[i].depth, or entries.len() when none exists.
    next_shallower: vec.Vec[ptr_uint]
    last_line: ptr_uint

public struct DepthEntry:
    line: ptr_uint
    depth: ptr_uint


public function collect_occurrences(source: str, name: str, hit_limit: ref[bool]) -> vec.Vec[Occurrence]:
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


public function first_occurrence_column(occurrences: span[Occurrence], line: ptr_uint) -> Option[ptr_uint]:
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


public function last_line_of(source: str) -> ptr_uint:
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
public function build_block_map(source: str) -> BlockMap:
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
    let next_shallower = build_next_shallower(ref_of(entries))
    return BlockMap(entries = entries, next_shallower = next_shallower, last_line = last_line_of(source))


## Precompute, for each entry, the index of the next entry with a strictly
## shallower depth.  Reverse monotonic stack: equal/deeper entries are popped,
## so the remaining top (if any) is the first later shallower statement.
function build_next_shallower(entries: ref[vec.Vec[DepthEntry]]) -> vec.Vec[ptr_uint]:
    var nexts = vec.Vec[ptr_uint].create()
    let n = entries.len()
    var i: ptr_uint = 0
    while i < n:
        nexts.push(n)
        i += 1
    var stack = vec.Vec[ptr_uint].create()
    defer:
        stack.release()
    var k = n
    while k > 0:
        k -= 1
        let entry_k = entries.get(k) else:
            continue
        let depth_k = unsafe: read(entry_k).depth
        while stack.len() > 0:
            let top_ptr = stack.get(stack.len() - 1) else:
                break
            let top = unsafe: read(top_ptr)
            let top_entry = entries.get(top) else:
                break
            let top_depth = unsafe: read(top_entry).depth
            if top_depth < depth_k:
                break
            let _popped = stack.pop()
        if stack.len() > 0:
            let top_ptr2 = stack.get(stack.len() - 1) else:
                stack.push(k)
                continue
            let top = unsafe: read(top_ptr2)
            let slot = nexts.get(k) else:
                stack.push(k)
                continue
            unsafe:
                read(slot) = top
        stack.push(k)
    return nexts


public function release_block_map(map: ref[BlockMap]) -> void:
    map.entries.release()
    map.next_shallower.release()


## Index of the last entry with entry.line <= line, or entries.len() when none.
function predecessor_index(map: ref[BlockMap], line: ptr_uint) -> ptr_uint:
    let n = map.entries.len()
    var lo: ptr_uint = 0
    var hi: ptr_uint = n
    var found: ptr_uint = n
    while lo < hi:
        let mid = lo + (hi - lo) / 2
        let entry_ptr = map.entries.get(mid) else:
            hi = mid
            continue
        let entry = unsafe: read(entry_ptr)
        if entry.line <= line:
            found = mid
            lo = mid + 1
        else:
            hi = mid
    return found


## The block depth in effect at `line` (the last statement at or before it).
public function depth_at(map: ref[BlockMap], line: ptr_uint) -> ptr_uint:
    let pred = predecessor_index(map, line)
    if pred >= map.entries.len():
        return 0
    let entry_ptr = map.entries.get(pred) else:
        return 0
    return unsafe: read(entry_ptr).depth


## The last line of the block that contains `line` at `depth`: the line before
## the first later statement at a shallower depth.
public function block_end(map: ref[BlockMap], line: ptr_uint, depth: ptr_uint) -> ptr_uint:
    let pred = predecessor_index(map, line)
    if pred >= map.entries.len():
        # No statement at or before line; find the first statement after line
        # whose depth is shallower than the requested depth.
        return block_end_scan_forward(map, 0, line, depth)
    let pentry_ptr = map.entries.get(pred) else:
        return map.last_line
    let pentry = unsafe: read(pentry_ptr)
    if pentry.line == line and pentry.depth == depth:
        let ns_ptr = map.next_shallower.get(pred) else:
            return map.last_line
        let ns = unsafe: read(ns_ptr)
        if ns < map.entries.len():
            let next_ptr = map.entries.get(ns) else:
                return map.last_line
            let next_entry = unsafe: read(next_ptr)
            if next_entry.line > line:
                return next_entry.line - 1
            return block_end_scan_forward(map, pred + 1, line, depth)
        return map.last_line
    if depth <= pentry.depth:
        # Effective depth at line is pentry.depth (inherited blank/continuation
        # or a line after pred).  The next-shallower chain from pred skips only
        # entries with depth >= pentry.depth, so it is safe for any target depth
        # <= pentry.depth.
        var j_ptr = map.next_shallower.get(pred) else:
            return map.last_line
        var j = unsafe: read(j_ptr)
        while j < map.entries.len():
            let e_ptr = map.entries.get(j) else:
                return map.last_line
            let e = unsafe: read(e_ptr)
            if e.line > line and e.depth < depth:
                return e.line - 1
            if e.depth < depth:
                let next_j_ptr = map.next_shallower.get(j) else:
                    return map.last_line
                j = unsafe: read(next_j_ptr)
                continue
            let next_j_ptr = map.next_shallower.get(j) else:
                return map.last_line
            j = unsafe: read(next_j_ptr)
        return map.last_line
    # Arbitrary depth deeper than the effective depth at line: rare.
    # The block of `depth` may end at `line` itself if the next line is
    # already shallower than `depth`; preserve old semantics.
    if depth_at(map, line + 1) < depth:
        return line
    return block_end_scan_forward(map, pred + 1, line, depth)


## Forward scan over entries (not lines) used only for unusual arbitrary-depth
## queries.  Normal binding-site queries take the next_shallower path above.
function block_end_scan_forward(map: ref[BlockMap], start: ptr_uint, line: ptr_uint, depth: ptr_uint) -> ptr_uint:
    var i = start
    while i < map.entries.len():
        let e_ptr = map.entries.get(i) else:
            i += 1
            continue
        let e = unsafe: read(e_ptr)
        if e.line > line and e.depth < depth:
            return e.line - 1
        i += 1
    return map.last_line


public function is_name_byte(ch: ubyte) -> bool:
    return utils.is_word_byte(ch) or ch >= 128


public function bytes_match_at(text: str, offset: ptr_uint, needle: str) -> bool:
    if offset + needle.len > text.len:
        return false
    var i: ptr_uint = 0
    while i < needle.len:
        if text.byte_at(offset + i) != needle.byte_at(i):
            return false
        i += 1
    return true


## 1-based byte column of the first whole-word `name` in `line_text`.
public function first_word_column(line_text: str, name: str) -> Option[ptr_uint]:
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
public function build_binding_sites(source: str, ast_file: ast.SourceFile, map: ref[BlockMap]) -> vec.Vec[BindingSite]:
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
public function site_covers(site: BindingSite, line: ptr_uint, column: ptr_uint) -> bool:
    if site.is_toplevel:
        return true
    if line < site.line or line > site.end_line:
        return false
    if line == site.line and column < site.decl_column:
        return false
    return true


## The innermost binding of `name` in effect at a position.
public function effective_binding(
    sites: span[BindingSite],
    name: str,
    line: ptr_uint,
    column: ptr_uint,
) -> Option[ptr_uint]:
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
public function statement_name_check(source: str, line: ptr_uint, name: str) -> Option[str]:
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


public function is_ambiguous_colon_occurrence(source: str, occ: Occurrence) -> bool:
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
public function plain_local_decl(source: str, line: ptr_uint, name: str) -> bool:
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

public const ROLE_LABEL: ptr_uint = 1
public const ROLE_MEMBER: ptr_uint = 2

## An identifier name that is not a local-variable reference: a named
## argument/constructor label (`f(name = ...)`, `Point(name = ...)`) or a
## member-access name (`obj.field`).  Spans are exact original byte ranges.
public struct SpecialSpan:
    start_byte: ptr_uint
    end_byte: ptr_uint
    role: ptr_uint

## Syntactic role map for one source file.  Built from the lexer tokens (which
## already remove comments and whitespace), so a label is recognized even when
## a newline or comment follows the opening paren — the case the old
## space/tab-only backward scan missed.
public struct RoleMap:
    spans: vec.Vec[SpecialSpan]
    ## True when an interpolation traversal hit the depth bound and the role
    ## set may be incomplete; gates fail closed rather than trust partial facts.
    incomplete: bool


public function release_role_map(roles: ref[RoleMap]) -> void:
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
public function collect_role_map(source: str) -> RoleMap:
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
public function role_at(spans: span[SpecialSpan], start: ptr_uint, end: ptr_uint) -> ptr_uint:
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

## True when some occurrence of `new_name` inside the target's scope would be
## captured by the renamed binding (it currently resolves to an outer binding,
## a parameter declared before the target, a module-level name or nothing).
public function capture_inward(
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
public function capture_outward(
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
public function binding_collision(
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
