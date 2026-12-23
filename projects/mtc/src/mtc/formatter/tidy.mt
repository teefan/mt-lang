## Tidy formatter — the Ruby `MilkTea::Formatter` modes that are not the AST
## pretty printer: `:tidy` (CST normalize → wrap → blank lines), `:preserve`
## (CST reconstruct), plus the mode dispatch the CLI and the LSP handlers share.
##
## Host references (lib/milk_tea/tooling/formatter.rb): tidy_format 54-59,
## resolve_max_line_length 61-69, wrap_long_argument_lists 71-104,
## build_long_line_wrap_fix 106-168, build_wrapped_* 170-216,
## normalize_blank_lines 225-316 with its helpers 318-621, and the wrap
## candidate machinery 623-778.

import std.str
import std.string as string
import std.vec as vec
import std.mem.heap as heap

import mtc.formatter.cst as cst
import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk
import mtc.lexer.trivia as triv
import mtc.linter.config as lint_config
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.pretty_printer.ast_formatter as ast_formatter
import mtc.profile as profile_mod

const DEFAULT_MAX_LINE_LENGTH: ptr_uint = 120

## Minimum wrap-fix budget.  The pass may need one fix per line, and a single
## line may need more than one (nested delimited groups), so the real bound is
## scaled by the source's line count in `wrap_long_argument_lists`; a fixed 100
## left files with more long lines unformatted until the next invocation.
const MAX_WRAP_ITERATIONS: ptr_uint = 100

public enum FormatMode: ubyte
    safe = 0
    canonical = 1
    preserve = 2
    tidy = 3

## Top-level declaration groups for the blank-line rules (host
## `top_level_declaration_group`).
public enum DeclGroup: ubyte
    directive = 0
    opaque_decl = 1
    type_decl = 2
    struct_decl = 3
    union_decl = 4
    variant_decl = 5
    enum_decl = 6
    flags_decl = 7
    const_decl = 8
    var_decl = 9
    external_function = 10
    external_decl = 11

# =============================================================================
#  Mode dispatch
# =============================================================================

## Parse a client-provided mode name the way the LSP configuration does
## (strip, case-insensitive; only the host's `Formatter::MODES` count).
public function parse_format_mode(name: str) -> Option[FormatMode]:
    let trimmed = name.trim_ascii_whitespace()
    if equals_ignore_case(trimmed, "safe"):
        return Option[FormatMode].some(value = FormatMode.safe)
    if equals_ignore_case(trimmed, "canonical"):
        return Option[FormatMode].some(value = FormatMode.canonical)
    if equals_ignore_case(trimmed, "preserve"):
        return Option[FormatMode].some(value = FormatMode.preserve)
    if equals_ignore_case(trimmed, "tidy"):
        return Option[FormatMode].some(value = FormatMode.tidy)
    return Option[FormatMode].none


## `Formatter.format_source`.  `explicit_max_line_length` of 0 means "resolve
## from the linter config, else the default" (the host's `explicit: nil`).
public function format_source(
    source: str,
    path: str,
    mode: FormatMode,
    explicit_max_line_length: ptr_uint,
) -> Option[string.String]:
    return format_source_profiled(source, path, mode, explicit_max_line_length, null)


## `format_source` with the host's `--timings` phase profile: the outer
## `format` phase plus each mode's steps (`format.lex`/`format.parse`/
## `format.ast` for the AST modes; `format.cst`, `format.normalize`,
## `format.wrap`, `format.blank_lines`, `format.cst_fmt` for the CST modes).
public function format_source_profiled(
    source: str,
    path: str,
    mode: FormatMode,
    explicit_max_line_length: ptr_uint,
    profile: ptr[profile_mod.Profile]?,
) -> Option[string.String]:
    let started = profile_mod.now_ms()
    var result = Option[string.String].none
    match mode:
        FormatMode.preserve:
            result = format_preserve(source, profile)
        FormatMode.tidy:
            result = format_tidy(source, path, resolve_max_line_length(path, explicit_max_line_length), profile)
        FormatMode.safe:
            ## `safe` is the source-preserving default.  It is an alias for
            ## tidy; the old `safe = canonical` mapping destroyed blank lines
            ## and collapsed multi-line calls.
            result = format_tidy(source, path, resolve_max_line_length(path, explicit_max_line_length), profile)
        _:
            result = format_canonical(source, profile)
    profile_mod.record(profile, "format", profile_mod.now_ms() - started)
    return result


## `Formatter.resolve_max_line_length`.
public function resolve_max_line_length(path: str, explicit: ptr_uint) -> ptr_uint:
    var value = explicit
    if value == 0:
        var config = lint_config.load_for_path(path)
        value = config.max_line_length
        config.release()
    if value > 0:
        return value
    return DEFAULT_MAX_LINE_LENGTH


## `:preserve` — CST reconstruct, verbatim.
public function format_preserve(source: str, profile: ptr[profile_mod.Profile]?) -> Option[string.String]:
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    let cst_started = profile_mod.now_ms()
    var cst_file = cst.build_cst(source, ref_of(diags))
    profile_mod.record(profile, "format.cst", profile_mod.now_ms() - cst_started)
    defer: cst.release_cst(ref_of(cst_file))
    if diags.len() > 0:
        return Option[string.String].none
    let fmt_started = profile_mod.now_ms()
    let result = cst.reconstruct(cst_file)
    profile_mod.record(profile, "format.cst_fmt", profile_mod.now_ms() - fmt_started)
    return Option[string.String].some(value = result)


## `:safe` / `:canonical` — AST pretty printer with comment reattachment
## (trivia from a `lex_with_trivia` pass, as the host's `canonical_format` does).
public function format_canonical(source: str, profile: ptr[profile_mod.Profile]?) -> Option[string.String]:
    # The parser's AST nodes are `heap.must_alloc` allocations, which the
    # compiler normally reclaims with a per-file region.  The formatter has no
    # such caller, so scope the parse here: without it every canonical format
    # retains its whole AST (`mtc format DIR` grew by one file's AST per file).
    var region = heap.create_region()
    defer: region.release_all()
    let previous_region = heap.begin_region(ptr_of(region))
    var diags = vec.Vec[pstate.ParseDiagnostic].create()
    let parse_started = profile_mod.now_ms()
    let file = parser.parse_source(source, ref_of(diags))
    let parse_failed = diags.len() > 0
    # Region-owned storage: this release is a no-op while the region is active,
    # and it keeps the linter's owning-release check from flagging `diags`.
    diags.release()
    heap.end_region(previous_region)
    profile_mod.record(profile, "format.parse", profile_mod.now_ms() - parse_started)
    if parse_failed:
        return Option[string.String].none
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    let lex_started = profile_mod.now_ms()
    var lexed = lexer_mod.lex_with_trivia(source, ref_of(lex_diags))
    profile_mod.record(profile, "format.lex", profile_mod.now_ms() - lex_started)
    if lex_diags.len() > 0:
        lexed.tokens.release()
        lexed.trivia.release()
        return Option[string.String].none
    let ast_started = profile_mod.now_ms()
    var result = ast_formatter.format_source_file_with_trivia(file, source, lexed.trivia.as_span())
    profile_mod.record(profile, "format.ast", profile_mod.now_ms() - ast_started)
    lexed.tokens.release()
    lexed.trivia.release()
    if not regenerated_source_is_valid(result.as_str()):
        result.release()
        return Option[string.String].none
    return Option[string.String].some(value = result)


## Before canonical output is returned (and potentially written), prove the
## regenerated bytes lex and parse cleanly.  Parsing alone is not semantic
## verification; this gate only prevents writing syntactically corrupt output
## and preserves the original file on refusal.
public function regenerated_source_is_valid(source: str) -> bool:
    var region = heap.create_region()
    defer: region.release_all()
    let previous = heap.begin_region(ptr_of(region))
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    var lexed_tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    let lex_ok = lex_diags.len() == 0
    lexed_tokens.release()
    lex_diags.release()
    var parse_ok = false
    if lex_ok:
        var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
        let _parsed = parser.parse_source(source, ref_of(parse_diags))
        parse_ok = parse_diags.len() == 0
        parse_diags.release()
    heap.end_region(previous)
    return lex_ok and parse_ok


## `:tidy` — CST normalize → wrap → blank lines.
public function format_tidy(
    source: str,
    path: str,
    max_line_length: ptr_uint,
    profile: ptr[profile_mod.Profile]?,
) -> Option[string.String]:
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    let cst_started = profile_mod.now_ms()
    var cst_file = cst.build_cst(source, ref_of(diags))
    profile_mod.record(profile, "format.cst", profile_mod.now_ms() - cst_started)
    defer: cst.release_cst(ref_of(cst_file))
    if diags.len() > 0:
        return Option[string.String].none

    let norm_started = profile_mod.now_ms()
    var normalized = cst.reconstruct_normalized(cst_file)
    profile_mod.record(profile, "format.normalize", profile_mod.now_ms() - norm_started)
    defer: normalized.release()

    let punct_started = profile_mod.now_ms()
    var punctuated = normalize_punctuation_spacing(normalized.as_str())
    profile_mod.record(profile, "format.punctuation", profile_mod.now_ms() - punct_started)
    defer: punctuated.release()

    let spacing_started = profile_mod.now_ms()
    var spaced = normalize_operator_spacing(punctuated.as_str())
    profile_mod.record(profile, "format.operators", profile_mod.now_ms() - spacing_started)
    defer: spaced.release()

    let wrap_started = profile_mod.now_ms()
    var wrapped = wrap_long_argument_lists(spaced.as_str(), max_line_length, path)
    profile_mod.record(profile, "format.wrap", profile_mod.now_ms() - wrap_started)
    defer: wrapped.release()

    let commas_started = profile_mod.now_ms()
    var comma_fixed = ensure_multiline_trailing_commas(wrapped.as_str())
    profile_mod.record(profile, "format.trailing_commas", profile_mod.now_ms() - commas_started)
    defer: comma_fixed.release()

    var wrap_tokens = lexer_mod.lex(comma_fixed.as_str())
    defer: wrap_tokens.release()
    var protected = protected_string_lines(comma_fixed.as_str(), wrap_tokens, false)
    defer: protected.release()
    let blank_started = profile_mod.now_ms()
    let result = normalize_blank_lines_with(comma_fixed.as_str(), protected.as_span())
    profile_mod.record(profile, "format.blank_lines", profile_mod.now_ms() - blank_started)
    return Option[string.String].some(value = result)

# =============================================================================
#  Punctuation and comment spacing
# =============================================================================

## One replacement in the normalized source: `[start, end)` becomes
## `replacement`.  Insertions have `start == end`.
struct SpacingEdit:
    start: ptr_uint
    end: ptr_uint
    replacement: str


## Normalize the spaces around colons and inline comments.  The CST normalizer
## only collapses interior runs to one space; Black/ruff also require no space
## before a colon, one after a same-line colon, two before an inline comment,
## and one after a plain `#`.  Token/trivia offsets keep strings, f-strings and
## comments out of the edit ranges.
function normalize_punctuation_spacing(source: str) -> string.String:
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    var lexed = lexer_mod.lex_with_trivia(source, ref_of(diags))
    defer:
        lexed.tokens.release()
        lexed.trivia.release()
    if diags.len() > 0:
        return string.String.from_str(source)

    var edits = vec.Vec[SpacingEdit].create()
    defer: edits.release()

    var ti: ptr_uint = 0
    while ti < lexed.tokens.len():
        let token_ptr = lexed.tokens.get(ti) else:
            break
        let token = unsafe: read(token_ptr)
        if token.kind == tk.TokenKind.colon:
            push_colon_spacing_edits(source, token, ref_of(edits))
        ti += 1

    var vi: ptr_uint = 0
    while vi < lexed.trivia.len():
        let entry_ptr = lexed.trivia.get(vi) else:
            break
        let entry = unsafe: read(entry_ptr)
        if entry.kind == triv.TriviaKind.comment:
            push_comment_spacing_edits(source, entry, ref_of(edits))
        vi += 1

    sort_spacing_edits(ref_of(edits))
    return apply_spacing_edits(source, ref_of(edits))


function line_start_offset(source: str, offset: ptr_uint) -> ptr_uint:
    var i = offset
    while i > 0:
        if source.byte_at(i - 1) == '\n':
            break
        i -= 1
    return i


function push_spacing_edit(
    edits: ref[vec.Vec[SpacingEdit]],
    start: ptr_uint,
    end: ptr_uint,
    replacement: str,
) -> void:
    edits.push(SpacingEdit(start = start, end = end, replacement = replacement))


function push_colon_spacing_edits(
    source: str,
    token: token_mod.Token,
    edits: ref[vec.Vec[SpacingEdit]],
) -> void:
    let line_start = line_start_offset(source, token.start_offset)

    var before = token.start_offset
    while before > line_start and is_space_or_tab(source.byte_at(before - 1)):
        before -= 1
    # Never eat the line's indentation if the colon is the first token.
    if before > line_start and before < token.start_offset:
        push_spacing_edit(edits, before, token.start_offset, "")

    var after = token.end_offset
    while after < source.len and is_space_or_tab(source.byte_at(after)):
        after += 1

    if after >= source.len or source.byte_at(after) == '\n':
        if after > token.end_offset:
            push_spacing_edit(edits, token.end_offset, after, "")
        return
    # An inline comment owns the gap before `#`; the comment pass sets two.
    if source.byte_at(after) == '#':
        return
    push_spacing_edit(edits, token.end_offset, after, " ")


function push_comment_spacing_edits(
    source: str,
    entry: triv.TriviaEntry,
    edits: ref[vec.Vec[SpacingEdit]],
) -> void:
    let start = entry.start_offset
    if start >= source.len:
        return
    # A full-line comment's trivia entry includes its leading indentation;
    # anchor on the `#` itself so the inline/full-line test is correct.
    var hash = start
    while hash < entry.end_offset and hash < source.len:
        if source.byte_at(hash) == '#':
            break
        hash += 1
    if hash >= entry.end_offset or hash >= source.len:
        return
    let comment_start = hash

    let line_start = line_start_offset(source, comment_start)
    var before = comment_start
    while before > line_start and is_space_or_tab(source.byte_at(before - 1)):
        before -= 1

    if before > line_start:
        # Inline comment: exactly two spaces before `#`.
        if comment_start - before != 2:
            push_spacing_edit(edits, before, comment_start, "  ")

    # `##` documentation keeps its marker; `#!` / `#:` are directives.
    let marker_end = comment_start + 1
    if marker_end >= source.len:
        return
    let marker = source.byte_at(marker_end)
    if marker == '#' or marker == '\n':
        return
    if marker == ' ' or marker == '\t' or marker == '!' or marker == ':':
        return
    push_spacing_edit(edits, marker_end, marker_end, " ")


function sort_spacing_edits(edits: ref[vec.Vec[SpacingEdit]]) -> void:
    var i: ptr_uint = 1
    while i < edits.len():
        let key_entry = edits.get(i) else:
            break
        let key = unsafe: read(key_entry)
        var j = i
        while j > 0:
            let previous_entry = edits.get(j - 1) else:
                break
            let previous = unsafe: read(previous_entry)
            if previous.start <= key.start:
                break
            let shift_target = edits.get(j) else:
                break
            unsafe:
                read(shift_target) = previous
            j -= 1
        let insert_target = edits.get(j) else:
            break
        unsafe:
            read(insert_target) = key
        i += 1


function apply_spacing_edits(source: str, edits: ref[vec.Vec[SpacingEdit]]) -> string.String:
    var output = string.String.create()
    var cursor: ptr_uint = 0
    var i: ptr_uint = 0
    while i < edits.len():
        let entry = edits.get(i) else:
            break
        let edit = unsafe: read(entry)
        if (
            edit.start >= cursor
            and edit.end >= edit.start
            and edit.start <= source.len
            and edit.end <= source.len
        ):
            append_to(ref_of(output), slice_span(source, cursor, edit.start))
            append_to(ref_of(output), edit.replacement)
            cursor = edit.end
        i += 1
    append_to(ref_of(output), slice_span(source, cursor, source.len))
    return output


## Normalize horizontal gaps between tokens: one space around binary
## operators, no space inside delimiters or around `.`, `..`, and casts, and
## no space after unary `-`/`+`/`~`/`!`.  Gaps that contain comments are left
## to the comment pass.
function normalize_operator_spacing(source: str) -> string.String:
    var tokens = lexer_mod.lex(source)
    defer: tokens.release()
    var edits = vec.Vec[SpacingEdit].create()
    defer: edits.release()
    var significant = vec.Vec[ptr_uint].create()
    defer: significant.release()

    var i: ptr_uint = 0
    while i < tokens.len():
        let entry = tokens.get(i) else:
            break
        if not structural_token(unsafe: read(entry)):
            significant.push(i)
        i += 1

    var k: ptr_uint = 0
    while k + 1 < significant.len():
        let prev = token_at(tokens, significant, k)
        let next = token_at(tokens, significant, k + 1)
        if prev.line == next.line and prev.kind != tk.TokenKind.colon and next.kind != tk.TokenKind.colon:
            let gap_start = prev.end_offset
            let gap_end = next.start_offset
            if (
                gap_start <= gap_end
                and gap_end <= source.len
                and horizontal_space_only(source, gap_start, gap_end)
            ):
                let desired = desired_gap(tokens, significant, k)
                let current = gap_end - gap_start
                if desired == 0 and current > 0:
                    push_spacing_edit(edits, gap_start, gap_end, "")
                else if desired == 1 and current != 1:
                    push_spacing_edit(edits, gap_start, gap_end, " ")
        k += 1

    if edits.len() == 0:
        return string.String.from_str(source)
    sort_spacing_edits(ref_of(edits))
    return apply_spacing_edits(source, ref_of(edits))


function token_at(tokens: vec.Vec[token_mod.Token], significant: vec.Vec[ptr_uint], index: ptr_uint) -> token_mod.Token:
    let token_index_ptr = significant.get(index) else:
        return token_mod.Token(kind = tk.TokenKind.eof, start_offset = 0, end_offset = 0, line = 0, column = 0)
    let token_index = unsafe: read(token_index_ptr)
    let token_ptr = tokens.get(token_index) else:
        return token_mod.Token(kind = tk.TokenKind.eof, start_offset = 0, end_offset = 0, line = 0, column = 0)
    return unsafe: read(token_ptr)


function horizontal_space_only(source: str, start: ptr_uint, end: ptr_uint) -> bool:
    var i = start
    while i < end:
        let b = source.byte_at(i)
        if b != ' ' and b != '\t':
            return false
        i += 1
    return true


function desired_gap(
    tokens: vec.Vec[token_mod.Token],
    significant: vec.Vec[ptr_uint],
    k: ptr_uint,
) -> ptr_uint:
    let prev = token_at(tokens, significant, k)
    let next = token_at(tokens, significant, k + 1)

    # `Type<-Expr` is a prefix cast, not less-than followed by unary minus.
    # The parser relies on the adjacent `<` and `-`; keep both gaps at zero.
    if next.kind == tk.TokenKind.less and is_cast_less(tokens, significant, k + 1):
        return 0
    if prev.kind == tk.TokenKind.less and is_cast_less(tokens, significant, k):
        return 0

    # No space before closing punctuation, commas, member access, or type
    # suffixes.
    if (
        next.kind == tk.TokenKind.comma
        or next.kind == tk.TokenKind.rparen
        or next.kind == tk.TokenKind.rbracket
        or next.kind == tk.TokenKind.dot
        or next.kind == tk.TokenKind.colon
        or next.kind == tk.TokenKind.question
        or next.kind == tk.TokenKind.dot_dot
    ):
        return 0

    # No space after opening punctuation, member access, attributes, nullable
    # markers, or ranges.
    if (
        prev.kind == tk.TokenKind.lparen
        or prev.kind == tk.TokenKind.lbracket
        or prev.kind == tk.TokenKind.dot
        or prev.kind == tk.TokenKind.at
        or prev.kind == tk.TokenKind.question
        or prev.kind == tk.TokenKind.dot_dot
    ):
        return 0

    if next.kind == tk.TokenKind.lparen:
        if (
            prev.kind == tk.TokenKind.identifier
            or prev.kind == tk.TokenKind.rparen
            or prev.kind == tk.TokenKind.rbracket
            or prev.kind == tk.TokenKind.tk_fn
            or prev.kind == tk.TokenKind.tk_proc
        ):
            return 0
        if prev.kind == tk.TokenKind.tilde:
            return 0
        if prev.kind == tk.TokenKind.plus or prev.kind == tk.TokenKind.minus:
            if not operator_is_binary(tokens, significant, k):
                return 0
        return 1

    if next.kind == tk.TokenKind.lbracket:
        if (
            prev.kind == tk.TokenKind.identifier
            or prev.kind == tk.TokenKind.rparen
            or prev.kind == tk.TokenKind.rbracket
            or prev.kind == tk.TokenKind.tk_dyn
        ):
            return 0
        return 1

    if prev.kind == tk.TokenKind.comma:
        return 1

    if is_operator_kind(prev.kind):
        if prev.kind == tk.TokenKind.plus or prev.kind == tk.TokenKind.minus:
            if not operator_is_binary(tokens, significant, k):
                return 0
            return 1
        if prev.kind == tk.TokenKind.tilde:
            return 0
        return 1

    return 1


function is_operator_kind(kind: tk.TokenKind) -> bool:
    return (
        kind == tk.TokenKind.plus
        or kind == tk.TokenKind.minus
        or kind == tk.TokenKind.star
        or kind == tk.TokenKind.slash
        or kind == tk.TokenKind.percent
        or kind == tk.TokenKind.amp
        or kind == tk.TokenKind.pipe
        or kind == tk.TokenKind.caret
        or kind == tk.TokenKind.shift_left
        or kind == tk.TokenKind.shift_right
        or kind == tk.TokenKind.equal
        or kind == tk.TokenKind.equal_equal
        or kind == tk.TokenKind.bang_equal
        or kind == tk.TokenKind.less
        or kind == tk.TokenKind.less_equal
        or kind == tk.TokenKind.greater
        or kind == tk.TokenKind.greater_equal
        or kind == tk.TokenKind.plus_equal
        or kind == tk.TokenKind.minus_equal
        or kind == tk.TokenKind.star_equal
        or kind == tk.TokenKind.slash_equal
        or kind == tk.TokenKind.percent_equal
        or kind == tk.TokenKind.amp_equal
        or kind == tk.TokenKind.pipe_equal
        or kind == tk.TokenKind.caret_equal
        or kind == tk.TokenKind.shift_left_equal
        or kind == tk.TokenKind.shift_right_equal
        or kind == tk.TokenKind.arrow
        or kind == tk.TokenKind.dot_dot
        or kind == tk.TokenKind.tilde
    )


## True when the `<` at `less_index` is the `<` of an adjacent `<-` cast.
function is_cast_less(
    tokens: vec.Vec[token_mod.Token],
    significant: vec.Vec[ptr_uint],
    less_index: ptr_uint,
) -> bool:
    if less_index + 1 >= significant.len():
        return false
    let less = token_at(tokens, significant, less_index)
    let minus = token_at(tokens, significant, less_index + 1)
    if less.kind != tk.TokenKind.less or minus.kind != tk.TokenKind.minus:
        return false
    return less.end_offset == minus.start_offset


## `-`/`+` is binary when an operand ends immediately before it; otherwise it
## is unary.  Other operator kinds in `is_operator_kind` are always binary
## except `~` and `!`, which the gap rules treat as unary.
function operator_is_binary(
    tokens: vec.Vec[token_mod.Token],
    significant: vec.Vec[ptr_uint],
    operator_index: ptr_uint,
) -> bool:
    if operator_index == 0:
        return false
    let previous = token_at(tokens, significant, operator_index - 1)
    return (
        previous.kind == tk.TokenKind.identifier
        or previous.kind == tk.TokenKind.integer
        or previous.kind == tk.TokenKind.float_literal
        or previous.kind == tk.TokenKind.string
        or previous.kind == tk.TokenKind.cstring
        or previous.kind == tk.TokenKind.char_literal
        or previous.kind == tk.TokenKind.fstring
        or previous.kind == tk.TokenKind.rparen
        or previous.kind == tk.TokenKind.rbracket
    )


## One comma that the trailing-comma pass will insert, with its zero-based
## source line so the wrap pass can measure the post-comma line width.
struct TrailingCommaInsertion:
    line: ptr_uint
    offset: ptr_uint


## Collect trailing commas required by already-multiline call/declaration
## lists.  Only `(` groups whose opening delimiter follows a callable name are
## touched; parenthesized expressions (`if (...)`, `return (...)`,
## `let x = (...)`) must not grow a comma.
function collect_trailing_comma_insertions(tokens: vec.Vec[token_mod.Token]) -> vec.Vec[TrailingCommaInsertion]:
    var insertions = vec.Vec[TrailingCommaInsertion].create()
    var stack = vec.Vec[ptr_uint].create()
    defer: stack.release()

    var i: ptr_uint = 0
    while i < tokens.len():
        let token_ptr = tokens.get(i) else:
            break
        let token = unsafe: read(token_ptr)
        if token.kind == tk.TokenKind.lparen:
            stack.push(i)
        else if token.kind == tk.TokenKind.rparen:
            let open_option = stack.pop()
            if open_option.is_none():
                i += 1
                continue
            let open_index = open_option.unwrap()
            let open_entry = tokens.get(open_index) else:
                i += 1
                continue
            let open_token = unsafe: read(open_entry)
            if open_token.line >= token.line:
                i += 1
                continue

            let previous = previous_significant_token(tokens, open_index)
            if previous.is_none():
                i += 1
                continue
            let previous_token = previous.unwrap()
            if (
                previous_token.kind != tk.TokenKind.identifier
                and previous_token.kind != tk.TokenKind.rparen
                and previous_token.kind != tk.TokenKind.rbracket
            ):
                i += 1
                continue

            let last = previous_significant_token_before(tokens, i, open_index)
            if last.is_none():
                i += 1
                continue
            let last_token = last.unwrap()
            if last_token.kind == tk.TokenKind.comma or last_token.line >= token.line:
                i += 1
                continue
            let first = next_significant_token_after(tokens, open_index, i)
            if first.is_none():
                i += 1
                continue
            let first_token = first.unwrap()
            ## A compact inner line (all arguments on one continuation line)
            ## is not an exploded list; only add the comma when the content
            ## itself spans multiple lines.
            if first_token.line >= last_token.line:
                i += 1
                continue

            let target_line = if last_token.line > 0: last_token.line - 1 else: 0
            insertions.push(TrailingCommaInsertion(
                line = target_line,
                offset = last_token.end_offset,
            ))
        i += 1

    return insertions


## Add a trailing comma to an already-multiline call or declaration list.
## Black/ruff treat the comma as the "keep this exploded" marker, and an
## exploded list without it is half-formatted.
function ensure_multiline_trailing_commas(source: str) -> string.String:
    var tokens = lexer_mod.lex(source)
    defer: tokens.release()
    var insertions = collect_trailing_comma_insertions(tokens)
    defer: insertions.release()
    if insertions.len() == 0:
        return string.String.from_str(source)
    var edits = vec.Vec[SpacingEdit].create()
    defer: edits.release()
    var index: ptr_uint = 0
    while index < insertions.len():
        let insertion_ptr = insertions.get(index) else:
            break
        let insertion = unsafe: read(insertion_ptr)
        push_spacing_edit(edits, insertion.offset, insertion.offset, ",")
        index += 1
    sort_spacing_edits(ref_of(edits))
    return apply_spacing_edits(source, ref_of(edits))


function previous_significant_token(
    tokens: vec.Vec[token_mod.Token],
    before_index: ptr_uint,
) -> Option[token_mod.Token]:
    var i = before_index
    while i > 0:
        i -= 1
        let entry = tokens.get(i) else:
            break
        let token = unsafe: read(entry)
        if not structural_token(token):
            return Option[token_mod.Token].some(value = token)
    return Option[token_mod.Token].none


function previous_significant_token_before(
    tokens: vec.Vec[token_mod.Token],
    close_index: ptr_uint,
    open_index: ptr_uint,
) -> Option[token_mod.Token]:
    var i = close_index
    while i > open_index + 1:
        i -= 1
        let entry = tokens.get(i) else:
            break
        let token = unsafe: read(entry)
        if not structural_token(token):
            return Option[token_mod.Token].some(value = token)
    return Option[token_mod.Token].none


function next_significant_token_after(
    tokens: vec.Vec[token_mod.Token],
    open_index: ptr_uint,
    close_index: ptr_uint,
) -> Option[token_mod.Token]:
    var i = open_index + 1
    while i < close_index:
        let entry = tokens.get(i) else:
            break
        let token = unsafe: read(entry)
        if not structural_token(token):
            return Option[token_mod.Token].some(value = token)
        i += 1
    return Option[token_mod.Token].none


function structural_token(token: token_mod.Token) -> bool:
    return (
        token.kind == tk.TokenKind.newline
        or token.kind == tk.TokenKind.indent
        or token.kind == tk.TokenKind.dedent
        or token.kind == tk.TokenKind.eof
    )

# =============================================================================
#  Text helpers
# =============================================================================

function append_to(output: ref[string.String], text: str) -> void:
    read(output).append(text)


function slice_span(text: str, start: ptr_uint, end_offset: ptr_uint) -> str:
    if end_offset <= start or end_offset > text.len:
        return ""
    return unsafe: str(data = text.data + start, len = end_offset - start)


function is_space_or_tab(b: ubyte) -> bool:
    return b == ' ' or b == '\t'


function identifier_head_byte(b: ubyte) -> bool:
    return (b >= 'A' and b <= 'Z') or (b >= 'a' and b <= 'z') or b == '_'


function identifier_tail_byte(b: ubyte) -> bool:
    return identifier_head_byte(b) or (b >= '0' and b <= '9')


function ascii_lower_byte(b: ubyte) -> ubyte:
    if b >= 'A' and b <= 'Z':
        return b + 32
    return b


function equals_ignore_case(left: str, right: str) -> bool:
    if left.len != right.len:
        return false
    var i: ptr_uint = 0
    while i < left.len:
        if ascii_lower_byte(left.byte_at(i)) != ascii_lower_byte(right.byte_at(i)):
            return false
        i += 1
    return true


## Ruby `String#length` for UTF-8 text (code points, not bytes).
function utf8_char_count(text: str) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if b < 0x80 or b > 0xBF:
            count += 1
        i += 1
    return count


## The number of physical lines in `source` (a final newline does not add an
## empty line).  Used only to bound the wrap-fix loop.
function source_line_count(source: str) -> ptr_uint:
    var count: ptr_uint = 0
    var i: ptr_uint = 0
    while i < source.len:
        if source.byte_at(i) == 10:
            count += 1
        i += 1
    if source.len > 0 and source.byte_at(source.len - 1) != 10:
        count += 1
    return count


function newline_count_between(source: str, start: ptr_uint, end: ptr_uint) -> ptr_uint:
    var count: ptr_uint = 0
    var i = start
    while i < end and i < source.len:
        if source.byte_at(i) == 10:
            count += 1
        i += 1
    return count


## Lines covered by a multi-line string/heredoc token.  A heredoc is one token
## whose span runs from `<<-TAG` through the terminator line; its body is source
## text, not trivia, so the line-based wrap and blank-line passes must copy it
## verbatim.  `include_opening` is true for the wrap pass (never wrap a line
## that opens a heredoc) and false for the blank-line pass (the opening line is
## ordinary code and still follows declaration spacing).
function protected_string_lines(source: str, tokens: vec.Vec[token_mod.Token], include_opening: bool) -> vec.Vec[bool]:
    let line_count = source_line_count(source)
    var line_flags = vec.Vec[bool].create()
    var fi: ptr_uint = 0
    while fi < line_count:
        line_flags.push(false)
        fi += 1

    var ti: ptr_uint = 0
    while ti < tokens.len():
        let token_ptr = tokens.get(ti) else:
            break
        let token = unsafe: read(token_ptr)
        let is_string = (
            token.kind == tk.TokenKind.string
            or token.kind == tk.TokenKind.cstring
            or token.kind == tk.TokenKind.fstring
        )
        if is_string and token.end_offset > token.start_offset and token.line > 0:
            let newlines = newline_count_between(source, token.start_offset, token.end_offset)
            if newlines > 0:
                let start_line = token.line - 1
                var first = start_line
                if not include_opening:
                    first = start_line + 1
                let last = start_line + newlines
                var li = first
                while li <= last and li < line_count:
                    let flag_ptr = line_flags.get(li) else:
                        break
                    unsafe:
                        read(flag_ptr) = true
                    li += 1
        ti += 1
    return line_flags


function protected_at(line_flags: vec.Vec[bool], index: ptr_uint) -> bool:
    if index >= line_flags.len():
        return false
    let flag_ptr = line_flags.get(index) else:
        return false
    return unsafe: read(flag_ptr)


## Separator before a top-level comment block (with optional attribute lines)
## that introduces a declaration: 2 for a function or type declaration, 1 for a
## `const`/`var`/directive, 0 when the block is standalone or detached.  This is
## PEP 8 / Black / ruff format: two blank lines around defs and classes, one
## around module-level assignments, with the declaration's comment block carried
## along (no blank between the block and the declaration).
function comment_block_separator(lines: vec.Vec[str], start_index: ptr_uint) -> ptr_uint:
    let first = line_at(lines, start_index) else:
        return 0
    if leading_indent_width(first) != 0 or not line_is_comment(first):
        return 0

    var cursor = start_index
    while cursor < lines.len():
        let line = line_at(lines, cursor) else:
            return 0
        if leading_indent_width(line) != 0:
            return 0
        if line_is_comment(line):
            cursor += 1
            continue
        if blank_line(line):
            return 0
        if attribute_application_line(line):
            if top_level_function_attached_to_attribute_start(lines, cursor).is_some():
                return 2
            return 0
        if function_line(line) or extending_block_header_line(line) or interface_block_header_line(line):
            return 2
        let group = top_level_declaration_group(line)
        if group.is_some():
            let g = group.unwrap()
            if g == DeclGroup.const_decl or g == DeclGroup.var_decl or g == DeclGroup.directive:
                return 1
            return 2
        return 0
    return 0


## Ruby `String#lines` — every line keeps its "\n".
function split_lines_keep(source: str) -> vec.Vec[str]:
    var lines = vec.Vec[str].create()
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < source.len:
        if source.byte_at(i) == '\n':
            lines.push(slice_span(source, start, i + 1))
            start = i + 1
        i += 1
    if start < source.len:
        lines.push(slice_span(source, start, source.len))
    return lines


## Ruby `String#lines(chomp: true)`.
function split_lines_chomp(source: str) -> vec.Vec[str]:
    var lines = vec.Vec[str].create()
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < source.len:
        if source.byte_at(i) == '\n':
            lines.push(chomp_carriage_return(slice_span(source, start, i)))
            start = i + 1
        i += 1
    if start < source.len:
        lines.push(chomp_carriage_return(slice_span(source, start, source.len)))
    return lines


function chomp_carriage_return(line: str) -> str:
    if line.len > 0 and line.byte_at(line.len - 1) == '\r':
        return slice_span(line, 0, line.len - 1)
    return line


function strip_trailing_newline(line: str) -> str:
    if line.len > 0 and line.byte_at(line.len - 1) == '\n':
        return slice_span(line, 0, line.len - 1)
    return line


function line_at(lines: vec.Vec[str], index: ptr_uint) -> Option[str]:
    let entry = lines.get(index) else:
        return Option[str].none
    return Option[str].some(value = unsafe: read(entry))


## Byte offset of character index `char_index` in `text` (clamped to the end).
## Ruby strings index by character; the lexer's token columns are byte offsets
## (`Token#column`), so every `line[...]` slice the host's wrap machinery makes
## mixes byte indices with character slicing.  Reproducing that mixed model is
## what keeps the wrapped text byte-identical on lines with multi-byte text.
function byte_offset_of_char(text: str, char_index: ptr_uint) -> ptr_uint:
    var chars: ptr_uint = 0
    var i: ptr_uint = 0
    while i < text.len:
        if chars == char_index:
            return i
        let b = text.byte_at(i)
        if b < 0x80 or b > 0xBF:
            chars += 1
        i += 1
    return text.len


function char_at(text: str, char_index: ptr_uint) -> ubyte:
    let byte_index = byte_offset_of_char(text, char_index)
    if byte_index >= text.len:
        return 0
    return text.byte_at(byte_index)


## Ruby `text[start...stop]` by character index (nil slices become "").
function char_slice(text: str, start_char: ptr_uint, stop_char: ptr_uint) -> str:
    let start_byte = byte_offset_of_char(text, start_char)
    if start_byte >= text.len:
        return ""
    let stop_byte = byte_offset_of_char(text, stop_char)
    if stop_byte <= start_byte:
        return ""
    return slice_span(text, start_byte, stop_byte)


## Ruby `text[start..]` by character index (nil slices become "").
function char_slice_from(text: str, start_char: ptr_uint) -> str:
    let start_byte = byte_offset_of_char(text, start_char)
    if start_byte >= text.len:
        return ""
    return slice_span(text, start_byte, text.len)


## The whole text with `lines[index]` replaced by `new_text` (which may hold
## several newlines).
function replace_line(lines: vec.Vec[str], index: ptr_uint, new_text: str) -> string.String:
    var output = string.String.create()
    var i: ptr_uint = 0
    while i < lines.len():
        if i == index:
            append_to(ref_of(output), new_text)
        else:
            let entry = lines.get(i) else:
                break
            append_to(ref_of(output), unsafe: read(entry))
        i += 1
    return output


function join_lines_with_newlines(lines: vec.Vec[str]) -> string.String:
    var output = string.String.create()
    var i: ptr_uint = 0
    while i < lines.len():
        if i > 0:
            append_to(ref_of(output), "\n")
        let entry = lines.get(i) else:
            break
        append_to(ref_of(output), unsafe: read(entry))
        i += 1
    append_to(ref_of(output), "\n")
    return output

# =============================================================================
#  Line classification (host helpers 318-621)
# =============================================================================

function blank_line(line: str) -> bool:
    var i: ptr_uint = 0
    while i < line.len:
        let b = line.byte_at(i)
        if b != ' ' and b != '\t':
            return false
        i += 1
    return true


function leading_indent_width(line: str) -> ptr_uint:
    var i: ptr_uint = 0
    while i < line.len:
        let b = line.byte_at(i)
        if b != ' ' and b != '\t':
            break
        i += 1
    return i


function line_indented(line: str) -> bool:
    return leading_indent_width(line) > 0


function leading_indent_text(line: str) -> str:
    return slice_span(line, 0, leading_indent_width(line))


## Host `function_line?`: after any run of words, a `function` keyword followed
## by whitespace.
function function_line(line: str) -> bool:
    var i: ptr_uint = 0
    while i < line.len:
        let b = line.byte_at(i)
        if b != ' ' and b != '\t':
            break
        i += 1
    if i >= line.len:
        return false

    while true:
        let word_start = i
        if not identifier_head_byte(line.byte_at(i)):
            return false
        i += 1
        while i < line.len and identifier_tail_byte(line.byte_at(i)):
            i += 1

        if slice_span(line, word_start, i).equal("function"):
            return i < line.len and is_space_or_tab(line.byte_at(i))

        if i >= line.len or not is_space_or_tab(line.byte_at(i)):
            return false
        while i < line.len and is_space_or_tab(line.byte_at(i)):
            i += 1

    return false


## Host `bodyless_function_line?`: the line does not end with ':'.
function bodyless_function_line(line: str) -> bool:
    var i = line.len
    while i > 0:
        let b = line.byte_at(i - 1)
        if b != ' ' and b != '\t':
            break
        i -= 1
    if i == 0:
        return false
    return line.byte_at(i - 1) != ':'


function bodyless_function_header_at(lines: vec.Vec[str], line_index: ptr_uint) -> bool:
    let line = line_at(lines, line_index) else:
        return false
    if not function_line(line):
        return false
    if not bodyless_function_line(line):
        return false

    let function_indent = leading_indent_width(line)
    var cursor = line_index + 1
    while cursor < lines.len():
        let candidate = line_at(lines, cursor) else:
            break
        if blank_line(candidate):
            cursor += 1
            continue

        let candidate_indent = leading_indent_width(candidate)
        if candidate_indent < function_indent:
            break
        else if candidate_indent == function_indent and not function_header_continuation_line(candidate):
            break

        if not bodyless_function_line(candidate):
            return false
        cursor += 1

    return true


function function_header_continuation_line(line: str) -> bool:
    let stripped = line.trim_ascii_whitespace()
    if stripped.len == 0:
        return false
    return stripped.starts_with(")") or stripped.starts_with("]") or stripped.starts_with(",") or stripped.starts_with("->")


function line_inside_bodyless_function_header(lines: vec.Vec[str], line_index: ptr_uint) -> bool:
    var cursor = line_index + 1
    while cursor > 0:
        cursor -= 1
        let line = line_at(lines, cursor) else:
            break
        if function_line(line):
            return bodyless_function_header_at(lines, cursor) and line_in_function_header_span(
                lines,
                cursor,
                line_index,
            )
    return false


function line_in_function_header_span(lines: vec.Vec[str], start_index: ptr_uint, target_index: ptr_uint) -> bool:
    if target_index < start_index:
        return false

    let start_line = line_at(lines, start_index) else:
        return false
    let function_indent = leading_indent_width(start_line)
    var header_end = start_index
    var cursor = start_index + 1

    while cursor < lines.len():
        let candidate = line_at(lines, cursor) else:
            break
        if blank_line(candidate):
            cursor += 1
            continue

        let candidate_indent = leading_indent_width(candidate)
        if candidate_indent < function_indent:
            break
        else if candidate_indent == function_indent and not function_header_continuation_line(candidate):
            break

        header_end = cursor
        cursor += 1

    return target_index <= header_end


## True when `text[word_start..]` is the word `external` or `foreign` followed
## by `function` (host `/\A(?:external|foreign)\s+function\b/` suffix).
function word_followed_by_function(text: str, word_start: ptr_uint) -> bool:
    var i = word_start
    if i >= text.len or not identifier_head_byte(text.byte_at(i)):
        return false
    i += 1
    while i < text.len and identifier_tail_byte(text.byte_at(i)):
        i += 1

    var k = i
    while k < text.len and is_space_or_tab(text.byte_at(k)):
        k += 1
    if k == i:
        return false
    if k >= text.len or not identifier_head_byte(text.byte_at(k)):
        return false

    var m = k + 1
    while m < text.len and identifier_tail_byte(text.byte_at(m)):
        m += 1
    return slice_span(text, k, m).equal("function")


## Host `external_or_foreign_function_header_line?`.
function external_or_foreign_function_header_line(line: str) -> bool:
    let stripped = line.trim_ascii_whitespace()
    var i: ptr_uint = 0
    while i < stripped.len:
        if not identifier_head_byte(stripped.byte_at(i)):
            return false
        let word_start = i
        i += 1
        while i < stripped.len and identifier_tail_byte(stripped.byte_at(i)):
            i += 1

        let word = slice_span(stripped, word_start, i)
        if word.equal("external") or word.equal("foreign"):
            return word_followed_by_function(stripped, word_start)

        if i >= stripped.len or not is_space_or_tab(stripped.byte_at(i)):
            return false
        while i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
            i += 1
    return false


function line_inside_external_or_foreign_function_header(lines: vec.Vec[str], line_index: ptr_uint) -> bool:
    var cursor = line_index + 1
    while cursor > 0:
        cursor -= 1
        let line = line_at(lines, cursor) else:
            break
        if external_or_foreign_function_header_line(line):
            return line_in_function_header_span(lines, cursor, line_index)
        if function_line(line):
            break
    return false


## Host `fn_type_signature_start_line?`.
function fn_type_signature_start_line(line: str) -> bool:
    let stripped = line.trim_ascii_whitespace()
    if stripped.len == 0:
        return false

    if stripped.starts_with("type"):
        var i: ptr_uint = 4
        if i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
            while i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
                i += 1
            if i >= stripped.len or not identifier_head_byte(stripped.byte_at(i)):
                return false
            i += 1
            while i < stripped.len and identifier_tail_byte(stripped.byte_at(i)):
                i += 1
            while i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
                i += 1
            if i >= stripped.len or stripped.byte_at(i) != '=':
                return false
            i += 1
            while i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
                i += 1
            return fn_keyword_then_lparen(stripped, i)

    if not identifier_head_byte(stripped.byte_at(0)):
        return false
    var i: ptr_uint = 1
    while i < stripped.len and identifier_tail_byte(stripped.byte_at(i)):
        i += 1
    while i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
        i += 1
    if i >= stripped.len or stripped.byte_at(i) != ':':
        return false
    i += 1
    while i < stripped.len and is_space_or_tab(stripped.byte_at(i)):
        i += 1
    return fn_keyword_then_lparen(stripped, i)


function fn_keyword_then_lparen(text: str, index: ptr_uint) -> bool:
    if index + 2 > text.len:
        return false
    if text.byte_at(index) != 'f' or text.byte_at(index + 1) != 'n':
        return false
    var i = index + 2
    while i < text.len and is_space_or_tab(text.byte_at(i)):
        i += 1
    return i < text.len and text.byte_at(i) == '('


function line_inside_fn_type_signature(lines: vec.Vec[str], line_index: ptr_uint) -> bool:
    var cursor = line_index + 1
    while cursor > 0:
        cursor -= 1
        let line = line_at(lines, cursor) else:
            break
        if fn_type_signature_start_line(line):
            return line_in_function_header_span(lines, cursor, line_index)
        if function_line(line) or external_or_foreign_function_header_line(line):
            break
    return false


function extending_block_header_line(line: str) -> bool:
    let stripped = line.trim_ascii_whitespace()
    if not stripped.ends_with(":"):
        return false
    return stripped.starts_with("extending ")


function interface_block_header_line(line: str) -> bool:
    let stripped = line.trim_ascii_whitespace()
    if not stripped.ends_with(":"):
        return false
    return stripped.starts_with("interface ")


function line_is_import(line: str) -> bool:
    return line.trim_ascii_whitespace().starts_with("import ")


function line_is_comment(line: str) -> bool:
    return line.trim_ascii_whitespace().starts_with("#")


## A `##` documentation comment.  Docs attach to the next declaration only when
## no blank line intervenes, so the blank-line pass must not insert one.
function line_is_doc_comment(line: str) -> bool:
    return line.trim_ascii_whitespace().starts_with("##")


function attribute_application_line(line: str) -> bool:
    return line.trim_ascii_whitespace().starts_with("@[")


function attribute_application_end_line(lines: vec.Vec[str], start_index: ptr_uint) -> Option[ptr_uint]:
    let start_line = line_at(lines, start_index) else:
        return Option[ptr_uint].none
    if not attribute_application_line(start_line):
        return Option[ptr_uint].none

    var depth: int = 0
    var open_seen = false
    var index = start_index

    while index < lines.len():
        let text = line_at(lines, index) else:
            break
        var char_index: ptr_uint = 0
        while char_index < text.len:
            let b = text.byte_at(char_index)
            if b == '[':
                depth += 1
                open_seen = true
            else if b == ']' and depth > 0:
                depth -= 1
                if open_seen and depth == 0:
                    return Option[ptr_uint].some(value = index)
            char_index += 1
        index += 1

    return Option[ptr_uint].none


function line_inside_attribute_application(lines: vec.Vec[str], line_index: ptr_uint) -> bool:
    var cursor = line_index + 1
    while cursor > 0:
        cursor -= 1
        let line = line_at(lines, cursor) else:
            break
        if attribute_application_line(line):
            let end_index = attribute_application_end_line(lines, cursor) else:
                return false
            return line_index <= end_index
        if function_line(line):
            break
    return false


function top_level_function_attached_to_attribute_start(lines: vec.Vec[str], line_index: ptr_uint) -> Option[ptr_uint]:
    let line = line_at(lines, line_index) else:
        return Option[ptr_uint].none
    if leading_indent_width(line) != 0:
        return Option[ptr_uint].none
    if not attribute_application_line(line):
        return Option[ptr_uint].none
    if line_index > 0 and line_inside_attribute_application(lines, line_index - 1):
        return Option[ptr_uint].none

    var cursor = line_index
    while true:
        let end_index = attribute_application_end_line(lines, cursor) else:
            return Option[ptr_uint].none
        cursor = end_index + 1
        while cursor < lines.len():
            let candidate = line_at(lines, cursor) else:
                break
            if not blank_line(candidate):
                break
            cursor += 1
        if cursor >= lines.len():
            return Option[ptr_uint].none

        let next_line = line_at(lines, cursor) else:
            return Option[ptr_uint].none
        if attribute_application_line(next_line) and leading_indent_width(next_line) == 0:
            continue

        if function_line(next_line) and leading_indent_width(next_line) == 0:
            return Option[ptr_uint].some(value = cursor)

        return Option[ptr_uint].none

    return Option[ptr_uint].none


function first_identifier(text: str) -> str:
    if text.len == 0 or not identifier_head_byte(text.byte_at(0)):
        return ""
    var i: ptr_uint = 1
    while i < text.len and identifier_tail_byte(text.byte_at(i)):
        i += 1
    return slice_span(text, 0, i)


## Host `top_level_declaration_group`.
function top_level_declaration_group(line: str) -> Option[DeclGroup]:
    let stripped = line.trim_ascii_whitespace()
    if stripped.len == 0:
        return Option[DeclGroup].none
    if leading_indent_width(line) != 0:
        return Option[DeclGroup].none

    let first = first_identifier(stripped)
    if first.len == 0:
        return Option[DeclGroup].none

    if first.equal("link") or first.equal("include") or first.equal("compiler_flag"):
        return Option[DeclGroup].some(value = DeclGroup.directive)
    if first.equal("opaque"):
        return Option[DeclGroup].some(value = DeclGroup.opaque_decl)
    if first.equal("type"):
        return Option[DeclGroup].some(value = DeclGroup.type_decl)
    if first.equal("struct"):
        return Option[DeclGroup].some(value = DeclGroup.struct_decl)
    if first.equal("union"):
        return Option[DeclGroup].some(value = DeclGroup.union_decl)
    if first.equal("variant"):
        return Option[DeclGroup].some(value = DeclGroup.variant_decl)
    if first.equal("enum"):
        return Option[DeclGroup].some(value = DeclGroup.enum_decl)
    if first.equal("flags"):
        return Option[DeclGroup].some(value = DeclGroup.flags_decl)
    if first.equal("const"):
        return Option[DeclGroup].some(value = DeclGroup.const_decl)
    if first.equal("var"):
        return Option[DeclGroup].some(value = DeclGroup.var_decl)
    if first.equal("external"):
        if word_followed_by_function(stripped, 0):
            return Option[DeclGroup].some(value = DeclGroup.external_function)
        return Option[DeclGroup].some(value = DeclGroup.external_decl)
    return Option[DeclGroup].none

# =============================================================================
#  Blank-line normalization (host 225-316)
# =============================================================================

## Blank-line normalization, with lines that must be copied verbatim (heredoc
## bodies and their terminators).  The line-based rules otherwise see a
## heredoc's `function ...` text as a top-level function and a `#` line as a
## comment, and rewrite the literal's contents.
public function normalize_blank_lines_with(source: str, protected: span[bool]) -> string.String:
    var lines = split_lines_chomp(source)
    defer: lines.release()

    var result = vec.Vec[str].create()
    defer: result.release()

    var blank_run: ptr_uint = 0
    var emitted_content = false
    var previous_content_line: str = ""
    var previous_content_index: Option[ptr_uint] = Option[ptr_uint].none
    var previous_group: Option[DeclGroup] = Option[DeclGroup].none
    var previous_was_bodyful_function = false
    var previous_was_comment = false

    var line_index: ptr_uint = 0
    while line_index < lines.len():
        let line = line_at(lines, line_index) else:
            break

        # A heredoc body is data, not layout: copy it and its blank lines
        # verbatim, and do not let its text update the declaration/comment state.
        if line_index < protected.len and protected[line_index]:
            result.push(line)
            blank_run = 0
            emitted_content = true
            previous_content_line = line
            previous_content_index = Option[ptr_uint].some(value = line_index)
            line_index += 1
            continue

        if blank_line(line):
            blank_run += 1
        else:
            let current_group = top_level_declaration_group(line)
            let decorated = top_level_function_attached_to_attribute_start(lines, line_index)

            if emitted_content:
                var needed: ptr_uint = 0
                # A declaration's leading comment block belongs to it: the
                # separator goes before the block, and no blank goes between the
                # block and the declaration.  This is PEP 8 / Black / ruff
                # format (two blank lines around defs and classes, one around
                # module-level assignments), and it makes a formatted file
                # stable on the next pass.
                let attached_comment = previous_was_comment and blank_run == 0
                let comment_separator = if previous_was_comment: 0 else: comment_block_separator(lines, line_index)
                let current_is_declaration = (
                    function_line(line)
                    or current_group.is_some()
                    or extending_block_header_line(line)
                    or interface_block_header_line(line)
                    or decorated.is_some()
                )
                # No blank line belongs immediately after a block opener
                # (`function …:`, `if …:`, `unsafe:`, a struct body, …); the
                # legacy formatter inserted them, especially in c_backend.
                let previous_opens_block = (
                    not line_is_comment(previous_content_line)
                    and previous_content_line.trim_ascii_whitespace().ends_with(":")
                    and leading_indent_width(line) > leading_indent_width(previous_content_line)
                )
                let is_else_branch = line.trim_ascii_whitespace().starts_with("else")
                if previous_opens_block or is_else_branch:
                    needed = 0
                else if attached_comment and current_is_declaration:
                    needed = 0
                else if comment_separator > 0:
                    needed = comment_separator
                # An adjacent doc block and its declaration are one unit: a blank
                # here would detach the docs (the `##` attachment rule), not
                # separate declarations.
                else if previous_was_comment and blank_run == 0 and line_is_doc_comment(previous_content_line):
                    needed = 0
                else if decorated.is_some():
                    needed = if line_indented(line): 1 else: 2
                else if previous_content_index.is_some() and line_inside_attribute_application(
                    lines,
                    previous_content_index.unwrap(),
                ):
                    needed = 0
                else if extending_block_header_line(line):
                    if previous_was_comment:
                        needed = 1
                    else:
                        needed = 2
                else if function_line(line):
                    if bodyless_function_header_at(lines, line_index):
                        if previous_content_index.is_some() and line_inside_bodyless_function_header(
                            lines,
                            previous_content_index.unwrap(),
                        ):
                            needed = 0
                        else if interface_block_header_line(previous_content_line):
                            needed = 0
                        else:
                            needed = if line_indented(line): 1 else: 2
                    else if extending_block_header_line(previous_content_line):
                        needed = 0
                    else if previous_was_comment:
                        needed = 1
                    else if previous_was_bodyful_function:
                        needed = if line_indented(line): 1 else: 2
                    else:
                        needed = if line_indented(line): 1 else: 2
                else if current_group.is_some():
                    let group = current_group.unwrap()
                    ## PEP 8 / Black / ruff format: two blank lines around
                    ## top-level type declarations; module-level const/var/
                    ## directive groups keep their one-line grouping.
                    if (
                        group == DeclGroup.const_decl
                        or group == DeclGroup.var_decl
                        or group == DeclGroup.directive
                    ):
                        if previous_group.is_some() and group == previous_group.unwrap():
                            if blank_run < 1:
                                needed = blank_run
                            else:
                                needed = 1
                        else:
                            needed = 1
                    else:
                        needed = 2
                else:
                    if blank_run < 1:
                        needed = blank_run
                    else:
                        needed = 1

                var emitted_blank: ptr_uint = 0
                while emitted_blank < needed:
                    result.push("")
                    emitted_blank += 1

            result.push(line)
            blank_run = 0
            emitted_content = true
            previous_content_line = line
            previous_content_index = Option[ptr_uint].some(value = line_index)
            let line_group = top_level_declaration_group(line)
            if line_group.is_some():
                previous_group = line_group

            if decorated.is_some():
                if not bodyless_function_header_at(lines, decorated.unwrap()):
                    previous_was_bodyful_function = true
            else if function_line(line) and not bodyless_function_header_at(lines, line_index):
                previous_was_bodyful_function = true
            else if (
                line_group.is_some()
                or extending_block_header_line(line)
                or interface_block_header_line(line)
                or line_is_import(line)
                or line_is_comment(line)
            ):
                previous_was_bodyful_function = false

            previous_was_comment = line_is_comment(line)

        line_index += 1

    if result.len() == 0:
        return string.String.create()

    return join_lines_with_newlines(result)

# =============================================================================
#  Long-line wrapping (host 71-216 + 623-778)
# =============================================================================


struct WrapCandidate:
    depth: ptr_uint
    start_char: ptr_uint
    end_char: ptr_uint
    opening_delimiter: str
    closing_delimiter: str
    arguments: vec.Vec[str]


struct ChainCandidate:
    start_char: ptr_uint
    end_char: ptr_uint
    operators: vec.Vec[str]
    segments: vec.Vec[str]


struct DelimiterEntry:
    kind: tk.TokenKind
    index: ptr_uint
    depth: ptr_uint

public struct WrapFix:
    line_index: ptr_uint
    new_text: string.String


function is_trivia_token_kind(kind: tk.TokenKind) -> bool:
    return kind == tk.TokenKind.newline or kind == tk.TokenKind.indent or kind == tk.TokenKind.dedent or kind == tk.TokenKind.eof


function non_trivia_tokens_on_line(tokens: vec.Vec[token_mod.Token], line_number: ptr_uint) -> vec.Vec[token_mod.Token]:
    var collected = vec.Vec[token_mod.Token].create()
    var i: ptr_uint = 0
    while i < tokens.len():
        let entry = tokens.get(i) else:
            break
        let token = unsafe: read(entry)
        if token.line == line_number and not is_trivia_token_kind(token.kind):
            collected.push(token)
        i += 1
    return collected


## Host `wrappable_long_line_candidate_text?`: the line has a delimiter or a
## logical chain to wrap.  Also the linter's `line-too-long` gate.
public function wrappable_long_line_candidate_text(line: str) -> bool:
    if line.contains_substring("(") or line.contains_substring("["):
        return true
    return line.contains_substring(" and ") or line.contains_substring(" or ")

# =============================================================================
#  Single-line wrap fixes (linter `line-too-long` and the LSP quickfix)
# =============================================================================

## The wrap fix for one line of `source` (0-based `line_index`), or none.
## `validate` mirrors the host's flag: the linter only asks whether a fix
## exists (`validate = false`), the editor quickfix needs a fix that parses.
public function build_long_line_wrap_fix(
    source: str,
    line_index: ptr_uint,
    max_line_length: ptr_uint,
    path: str,
    validate: bool,
) -> Option[WrapFix]:
    var tokens = lexer_mod.lex(source)
    defer: tokens.release()
    return build_line_wrap_fix_with_tokens(source, tokens, line_index, max_line_length, path, validate)


## `build_long_line_wrap_fix` with the caller's already-lexed tokens.
public function build_line_wrap_fix_with_tokens(
    source: str,
    tokens: vec.Vec[token_mod.Token],
    line_index: ptr_uint,
    max_line_length: ptr_uint,
    path: str,
    validate: bool,
) -> Option[WrapFix]:
    if max_line_length == 0:
        return Option[WrapFix].none
    var protected = protected_string_lines(source, tokens, true)
    defer: protected.release()
    if protected_at(protected, line_index):
        return Option[WrapFix].none
    var lines = split_lines_keep(source)
    defer: lines.release()
    let original_line = line_at(lines, line_index) else:
        return Option[WrapFix].none
    let line = strip_trailing_newline(original_line)
    return build_wrap_fix_from_parts(
        lines, line_index, line, original_line, max_line_length, 0, tokens, validate,
    )


## Collapse long delimited argument lists / logical chains onto continuation
## lines; ports `wrap_long_argument_lists`.
public function wrap_long_argument_lists(source: str, max_line_length: ptr_uint, path: str) -> string.String:
    var current = string.String.create()
    current.append(source)
    if max_line_length == 0:
        return current

    let max_iterations = source_line_count(source) * 4 + MAX_WRAP_ITERATIONS
    var iterations: ptr_uint = 0
    while iterations < max_iterations:
        iterations += 1

        let text = current.as_str()
        var lines = split_lines_keep(text)
        let maybe_fix = find_wrap_fix(text, lines, max_line_length, path)
        if maybe_fix.is_none():
            lines.release()
            break

        var fix = maybe_fix.unwrap()
        let updated = replace_line(lines, fix.line_index, fix.new_text.as_str())
        fix.new_text.release()
        lines.release()

        let unchanged = updated.as_str().equal(text)
        current.release()
        current = updated
        if unchanged:
            break

    if current.as_str().equal(source):
        return current

    # The host re-validates the wrapped text and falls back to the input.
    # The re-parse happens once per file; keep its AST out of the process-lifetime
    # heap (see `format_canonical`).  The diagnostics vector is created inside the
    # region too, so `release_all` owns its storage.
    var region = heap.create_region()
    defer: region.release_all()
    let previous_region = heap.begin_region(ptr_of(region))
    var diags = vec.Vec[pstate.ParseDiagnostic].create()
    var _file = parser.parse_source(current.as_str(), ref_of(diags))
    let parse_failed = diags.len() > 0
    diags.release()
    heap.end_region(previous_region)
    if parse_failed:
        current.release()
        var fallback = string.String.create()
        fallback.append(source)
        return fallback

    return current


function find_wrap_fix(text: str, lines: vec.Vec[str], max_line_length: ptr_uint, path: str) -> Option[WrapFix]:
    var tokens = lexer_mod.lex(text)
    defer: tokens.release()
    var protected = protected_string_lines(text, tokens, true)
    defer: protected.release()
    var comma_insertions = collect_trailing_comma_insertions(tokens)
    defer: comma_insertions.release()

    var line_index: ptr_uint = 0
    while line_index < lines.len():
        let original_line = line_at(lines, line_index) else:
            break
        if protected_at(protected, line_index):
            line_index += 1
            continue
        let line = strip_trailing_newline(original_line)
        ## Trailing commas from an enclosing multiline list are appended after
        ## wrapping; measure them now so a line at the exact width wraps in
        ## this pass instead of growing past the limit on the next pass.
        var pending_chars: ptr_uint = 0
        var ci: ptr_uint = 0
        while ci < comma_insertions.len():
            let insertion_ptr = comma_insertions.get(ci) else:
                break
            if unsafe: read(insertion_ptr).line == line_index:
                pending_chars += 1
            ci += 1
        if utf8_char_count(line) + pending_chars > max_line_length:
            let fix = build_wrap_fix_from_parts(
                lines, line_index, line, original_line, max_line_length,
                pending_chars, tokens, true,
            )
            if fix.is_some():
                return fix
        line_index += 1

    return Option[WrapFix].none


function build_wrap_fix_from_parts(
    lines: vec.Vec[str],
    line_index: ptr_uint,
    line: str,
    original_line: str,
    max_line_length: ptr_uint,
    pending_chars: ptr_uint,
    tokens: vec.Vec[token_mod.Token],
    validate: bool,
) -> Option[WrapFix]:
    if max_line_length == 0:
        return Option[WrapFix].none
    if line_inside_external_or_foreign_function_header(lines, line_index):
        return Option[WrapFix].none
    if line_inside_fn_type_signature(lines, line_index):
        return Option[WrapFix].none
    if utf8_char_count(line) + pending_chars <= max_line_length:
        return Option[WrapFix].none
    if not wrappable_long_line_candidate_text(line):
        return Option[WrapFix].none

    var line_tokens = non_trivia_tokens_on_line(tokens, line_index + 1)
    defer: line_tokens.release()

    let indent = leading_indent_text(line)
    var item_indent = string.String.create()
    defer: item_indent.release()
    item_indent.append(indent)
    item_indent.append("    ")
    let line_terminator = if original_line.ends_with("\n"): "\n" else: ""

    var candidates = long_line_wrap_candidates(line, line_tokens)
    defer: release_wrap_candidates(ref_of(candidates))

    ## A control header with a top-level `and`/`or` chain wraps as a whole
    ## condition first.  Otherwise a long header (`if a and b(...) and c`)
    ## preferred exploding the inner call and left the condition split across
    ## the first and last lines.
    let chain_first = build_wrapped_logical_chain_fix(
        lines,
        line_index,
        line,
        line_tokens,
        line_terminator,
        validate,
    )
    if chain_first.is_some():
        return chain_first

    if candidates.len() > 0:
        sort_wrap_candidates(ref_of(candidates))
        var candidate_index: ptr_uint = 0
        while candidate_index < candidates.len():
            let candidate_entry = candidates.get(candidate_index) else:
                break
            let candidate = unsafe: read(candidate_entry)
            if not function_line(line):
                let compact = build_compact_delimited_group_text(
                    line,
                    candidate,
                    indent,
                    item_indent.as_str(),
                    line_terminator,
                    max_line_length,
                )
                if compact.is_some():
                    var compact_text = compact.unwrap()
                    if (
                        not compact_text.as_str().equal(original_line)
                        and ((not validate) or validate_wrap(lines, line_index, compact_text.as_str()))
                    ):
                        return Option[WrapFix].some(value = WrapFix(line_index = line_index, new_text = compact_text))
                    compact_text.release()

            var new_text = build_wrapped_delimited_group_text(
                line,
                candidate,
                indent,
                item_indent.as_str(),
                line_terminator,
            )
            if new_text.as_str().equal(original_line):
                new_text.release()
                candidate_index += 1
                continue

            if (not validate) or validate_wrap(lines, line_index, new_text.as_str()):
                return Option[WrapFix].some(value = WrapFix(line_index = line_index, new_text = new_text))

            new_text.release()
            candidate_index += 1

    return build_wrapped_logical_chain_fix(lines, line_index, line, line_tokens, line_terminator, validate)


## Host `Parser.parse(updated_lines.join, path:)` validation inside the wrap
## candidate loop: a candidate that does not parse is skipped.
function validate_wrap(lines: vec.Vec[str], line_index: ptr_uint, new_text: str) -> bool:
    var updated = replace_line(lines, line_index, new_text)
    defer: updated.release()

    # One validation parse per candidate per wrap iteration.  Left unregioned,
    # each parse retained its full AST and a long file's wrap pass peaked at
    # gigabytes.  Release the diagnostics vector while the region is active
    # (a no-op for region memory) so the linter sees an owned release.
    var region = heap.create_region()
    defer: region.release_all()
    let previous_region = heap.begin_region(ptr_of(region))
    var diags = vec.Vec[pstate.ParseDiagnostic].create()
    var _file = parser.parse_source(updated.as_str(), ref_of(diags))
    let parsed_cleanly = diags.len() == 0
    diags.release()
    heap.end_region(previous_region)
    return parsed_cleanly


function release_wrap_candidates(candidates: ref[vec.Vec[WrapCandidate]]) -> void:
    var i: ptr_uint = 0
    while i < candidates.len():
        let entry = candidates.get(i) else:
            break
        var candidate = unsafe: read(entry)
        candidate.arguments.release()
        i += 1
    candidates.release()


## Host `sort_by { |entry| [-(end_char - start_char), depth] }`, widest first
## then shallowest.  Insertion sort keeps equal keys in discovery order, which
## is what the host's sort does for the small candidate lists a line produces.
function wrap_candidate_order(left: WrapCandidate, right: WrapCandidate) -> int:
    let left_width = left.end_char - left.start_char
    let right_width = right.end_char - right.start_char
    if left_width > right_width:
        return -1
    if left_width < right_width:
        return 1
    if left.depth < right.depth:
        return -1
    if left.depth > right.depth:
        return 1
    return 0


function sort_wrap_candidates(candidates: ref[vec.Vec[WrapCandidate]]) -> void:
    var i: ptr_uint = 1
    while i < candidates.len():
        let key_entry = candidates.get(i) else:
            break
        let key = unsafe: read(key_entry)

        var j = i
        while j > 0:
            let previous_entry = candidates.get(j - 1) else:
                break
            let previous = unsafe: read(previous_entry)
            if wrap_candidate_order(previous, key) <= 0:
                break
            let shift_target = candidates.get(j) else:
                break
            unsafe:
                read(shift_target) = previous
            j -= 1

        let insert_target = candidates.get(j) else:
            break
        unsafe:
            read(insert_target) = key
        i += 1


function matching_delimiter_pair(opening_kind: tk.TokenKind, closing_kind: tk.TokenKind) -> bool:
    if opening_kind == tk.TokenKind.lparen and closing_kind == tk.TokenKind.rparen:
        return true
    return opening_kind == tk.TokenKind.lbracket and closing_kind == tk.TokenKind.rbracket


function long_line_wrap_candidates(line: str, line_tokens: vec.Vec[token_mod.Token]) -> vec.Vec[WrapCandidate]:
    var stack = vec.Vec[DelimiterEntry].create()
    defer: stack.release()
    var candidates = vec.Vec[WrapCandidate].create()

    var index: ptr_uint = 0
    while index < line_tokens.len():
        let entry = line_tokens.get(index) else:
            break
        let token = unsafe: read(entry)

        if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
            stack.push(DelimiterEntry(kind = token.kind, index = index, depth = stack.len()))
        else if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
            let opening_option = stack.pop()
            if opening_option.is_some():
                let opening = opening_option.unwrap()
                if matching_delimiter_pair(opening.kind, token.kind):
                    let candidate = build_long_line_wrap_candidate(
                        line,
                        line_tokens,
                        opening.index,
                        index,
                        opening.depth,
                    )
                    if candidate.is_some():
                        candidates.push(candidate.unwrap())
        index += 1

    return candidates


function build_long_line_wrap_candidate(
    line: str,
    line_tokens: vec.Vec[token_mod.Token],
    open_index: ptr_uint,
    close_index: ptr_uint,
    depth: ptr_uint,
) -> Option[WrapCandidate]:
    let open_entry = line_tokens.get(open_index) else:
        return Option[WrapCandidate].none
    let close_entry = line_tokens.get(close_index) else:
        return Option[WrapCandidate].none
    let open_token = unsafe: read(open_entry)
    let close_token = unsafe: read(close_entry)

    var nested_group_depth: int = 0
    var comma_indexes = vec.Vec[ptr_uint].create()
    defer: comma_indexes.release()

    var index = open_index + 1
    while index < close_index:
        let token_entry = line_tokens.get(index) else:
            break
        let token = unsafe: read(token_entry)
        if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
            nested_group_depth += 1
        else if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
            if nested_group_depth > 0:
                nested_group_depth -= 1
        else if token.kind == tk.TokenKind.comma:
            if nested_group_depth == 0 and token.line == open_token.line:
                comma_indexes.push(index)
        index += 1

    if comma_indexes.len() == 0:
        return Option[WrapCandidate].none

    let start_char = open_token.column - 1
    let end_char = close_token.column
    var current_start = start_char + 1
    var arguments = vec.Vec[str].create()

    var comma_index: ptr_uint = 0
    while comma_index < comma_indexes.len():
        let comma_entry = comma_indexes.get(comma_index) else:
            break
        let comma_token_index = unsafe: read(comma_entry)
        let comma_token_entry = line_tokens.get(comma_token_index) else:
            break
        let comma_token = unsafe: read(comma_token_entry)
        let argument = char_slice(line, current_start, comma_token.column - 1).trim_ascii_whitespace()
        if argument.len == 0:
            arguments.release()
            return Option[WrapCandidate].none
        arguments.push(argument)
        current_start = comma_token.column
        comma_index += 1

    let final_argument = char_slice(line, current_start, close_token.column - 1).trim_ascii_whitespace()
    if final_argument.len == 0:
        arguments.release()
        return Option[WrapCandidate].none
    arguments.push(final_argument)

    return Option[WrapCandidate].some(
        value = WrapCandidate(
            depth = depth,
            start_char = start_char,
            end_char = end_char,
            opening_delimiter = slice_span(
                line,
                open_token.column - 1,
                open_token.end_offset - open_token.start_offset + open_token.column - 1,
            ),
            closing_delimiter = slice_span(
                line,
                close_token.column - 1,
                close_token.end_offset - close_token.start_offset + close_token.column - 1,
            ),
            arguments = arguments,
        ),
    )


function build_compact_delimited_group_text(
    line: str,
    candidate: WrapCandidate,
    indent: str,
    item_indent: str,
    line_terminator: str,
    max_line_length: ptr_uint,
) -> Option[string.String]:
    var content_chars: ptr_uint = 0
    var index: ptr_uint = 0
    while index < candidate.arguments.len():
        let argument_entry = candidate.arguments.get(index) else:
            break
        if index > 0:
            content_chars += 2
        content_chars += utf8_char_count(unsafe: read(argument_entry))
        index += 1

    let inner_chars = utf8_char_count(item_indent) + content_chars
    let prefix_chars = (
        utf8_char_count(char_slice(line, 0, candidate.start_char))
        + utf8_char_count(candidate.opening_delimiter)
    )
    let suffix_chars = (
        utf8_char_count(indent)
        + utf8_char_count(candidate.closing_delimiter)
        + utf8_char_count(char_slice_from(line, candidate.end_char))
    )
    if inner_chars > max_line_length or prefix_chars > max_line_length or suffix_chars > max_line_length:
        return Option[string.String].none

    var output = string.String.create()
    append_to(ref_of(output), char_slice(line, 0, candidate.start_char))
    append_to(ref_of(output), candidate.opening_delimiter)
    append_to(ref_of(output), "\n")
    append_to(ref_of(output), item_indent)
    index = 0
    while index < candidate.arguments.len():
        let argument_entry = candidate.arguments.get(index) else:
            break
        if index > 0:
            append_to(ref_of(output), ", ")
        append_to(ref_of(output), unsafe: read(argument_entry))
        index += 1
    append_to(ref_of(output), "\n")
    append_to(ref_of(output), indent)
    append_to(ref_of(output), candidate.closing_delimiter)
    append_to(ref_of(output), char_slice_from(line, candidate.end_char))
    append_to(ref_of(output), line_terminator)
    return Option[string.String].some(value = output)


function build_wrapped_delimited_group_text(
    line: str,
    candidate: WrapCandidate,
    indent: str,
    item_indent: str,
    line_terminator: str,
) -> string.String:
    var output = string.String.create()
    append_to(ref_of(output), char_slice(line, 0, candidate.start_char))
    append_to(ref_of(output), candidate.opening_delimiter)
    append_to(ref_of(output), "\n")

    var index: ptr_uint = 0
    while index < candidate.arguments.len():
        let argument_entry = candidate.arguments.get(index) else:
            break
        append_to(ref_of(output), item_indent)
        append_to(ref_of(output), unsafe: read(argument_entry))
        append_to(ref_of(output), ",")
        append_to(ref_of(output), "\n")
        index += 1

    append_to(ref_of(output), indent)
    append_to(ref_of(output), candidate.closing_delimiter)
    append_to(ref_of(output), char_slice_from(line, candidate.end_char))
    append_to(ref_of(output), line_terminator)
    return output


function build_wrapped_logical_chain_fix(
    lines: vec.Vec[str],
    line_index: ptr_uint,
    line: str,
    line_tokens: vec.Vec[token_mod.Token],
    line_terminator: str,
    validate: bool,
) -> Option[WrapFix]:
    let maybe_candidate = logical_chain_wrap_candidate(line, line_tokens)
    if maybe_candidate.is_none():
        return Option[WrapFix].none
    var candidate = maybe_candidate.unwrap()
    defer: release_chain_candidate(ref_of(candidate))

    let indent = leading_indent_text(line)
    var item_indent = string.String.create()
    defer: item_indent.release()
    item_indent.append(indent)
    item_indent.append("    ")

    var new_text = build_wrapped_logical_chain_text(line, candidate, indent, item_indent.as_str(), line_terminator)
    let original_entry = lines.get(line_index) else:
        new_text.release()
        return Option[WrapFix].none
    if new_text.as_str().equal(unsafe: read(original_entry)):
        new_text.release()
        return Option[WrapFix].none

    if validate and not validate_wrap(lines, line_index, new_text.as_str()):
        new_text.release()
        return Option[WrapFix].none

    return Option[WrapFix].some(value = WrapFix(line_index = line_index, new_text = new_text))


function release_chain_candidate(candidate: ref[ChainCandidate]) -> void:
    candidate.operators.release()
    candidate.segments.release()


function build_wrapped_logical_chain_text(
    line: str,
    candidate: ChainCandidate,
    indent: str,
    item_indent: str,
    line_terminator: str,
) -> string.String:
    var output = string.String.create()
    append_to(ref_of(output), char_slice(line, 0, candidate.start_char))
    append_to(ref_of(output), "(\n")

    let first_segment_entry = candidate.segments.get(0) else:
        return output
    append_to(ref_of(output), item_indent)
    append_to(ref_of(output), unsafe: read(first_segment_entry))
    append_to(ref_of(output), "\n")

    var index: ptr_uint = 0
    while index < candidate.operators.len():
        let operator_entry = candidate.operators.get(index) else:
            break
        let segment_entry = candidate.segments.get(index + 1) else:
            break
        append_to(ref_of(output), item_indent)
        append_to(ref_of(output), unsafe: read(operator_entry))
        append_to(ref_of(output), " ")
        append_to(ref_of(output), unsafe: read(segment_entry))
        append_to(ref_of(output), "\n")
        index += 1

    append_to(ref_of(output), indent)
    append_to(ref_of(output), ")")
    append_to(ref_of(output), char_slice_from(line, candidate.end_char))
    append_to(ref_of(output), line_terminator)
    return output


function logical_chain_wrap_candidate(line: str, line_tokens: vec.Vec[token_mod.Token]) -> Option[ChainCandidate]:
    if line_tokens.len() < 4:
        return Option[ChainCandidate].none

    let first_token_entry = line_tokens.get(0) else:
        return Option[ChainCandidate].none
    let first_token = unsafe: read(first_token_entry)
    var header_length: ptr_uint = 0
    if first_token.kind == tk.TokenKind.tk_if or first_token.kind == tk.TokenKind.tk_while:
        header_length = 1
    else if first_token.kind == tk.TokenKind.tk_else:
        let second_token_entry = line_tokens.get(1) else:
            return Option[ChainCandidate].none
        if unsafe: read(second_token_entry).kind == tk.TokenKind.tk_if:
            header_length = 2
        else:
            header_length = 0
    if header_length == 0:
        return Option[ChainCandidate].none

    var colon_index_option: Option[ptr_uint] = Option[ptr_uint].none
    var reverse_index = line_tokens.len()
    while reverse_index > 0:
        reverse_index -= 1
        let token_entry = line_tokens.get(reverse_index) else:
            break
        let token = unsafe: read(token_entry)
        if token.kind == tk.TokenKind.colon:
            colon_index_option = Option[ptr_uint].some(value = reverse_index)
            break
    if colon_index_option.is_none():
        return Option[ChainCandidate].none
    let colon_index = colon_index_option.unwrap()

    let colon_token_entry = line_tokens.get(colon_index) else:
        return Option[ChainCandidate].none
    let colon_token = unsafe: read(colon_token_entry)

    let expression_start_token_entry = line_tokens.get(header_length) else:
        return Option[ChainCandidate].none
    let expression_start_token = unsafe: read(expression_start_token_entry)
    let start_char = expression_start_token.column - 1
    if char_at(line, start_char) == '(':
        return Option[ChainCandidate].none

    var nested_group_depth: int = 0
    var operators = vec.Vec[str].create()
    var segments = vec.Vec[str].create()
    var current_start = start_char

    var index = header_length
    while index < colon_index:
        let token_entry = line_tokens.get(index) else:
            break
        let token = unsafe: read(token_entry)
        if token.kind == tk.TokenKind.lparen or token.kind == tk.TokenKind.lbracket:
            nested_group_depth += 1
        else if token.kind == tk.TokenKind.rparen or token.kind == tk.TokenKind.rbracket:
            if nested_group_depth > 0:
                nested_group_depth -= 1
        else if token.kind == tk.TokenKind.tk_and or token.kind == tk.TokenKind.tk_or:
            if nested_group_depth == 0:
                let segment_text = char_slice(line, current_start, token.column - 1).trim_ascii_whitespace()
                if segment_text.len == 0:
                    operators.release()
                    segments.release()
                    return Option[ChainCandidate].none
                segments.push(segment_text)
                let operator_start = token.column - 1
                let operator_length = token.end_offset - token.start_offset
                operators.push(slice_span(line, operator_start, operator_start + operator_length))
                current_start = operator_start + operator_length
        index += 1

    if operators.len() == 0:
        operators.release()
        segments.release()
        return Option[ChainCandidate].none

    let final_segment = char_slice(line, current_start, colon_token.column - 1).trim_ascii_whitespace()
    if final_segment.len == 0:
        operators.release()
        segments.release()
        return Option[ChainCandidate].none
    segments.push(final_segment)

    return Option[ChainCandidate].some(
        value = ChainCandidate(
            start_char = start_char,
            end_char = colon_token.column - 1,
            operators = operators,
            segments = segments,
        ),
    )
