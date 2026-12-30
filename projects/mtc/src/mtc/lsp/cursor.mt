## Cursor utilities — token-at-position resolution over the lexer token stream.
##
## Shared by navigation, rename, signature help, and completion so every
## position-based feature resolves identifiers the same way.  Token-based
## resolution is more precise than raw byte scanning: positions inside string
## literals and comments do not match identifier tokens.
##
## LSP positions are 0-based (line, character), with `character` counted in
## UTF-16 code units; lexer tokens are 1-based (line, column), with `column`
## counted in bytes.  Requests convert the position to a byte offset at the
## boundary (`workspace.position_byte_column`), so the helpers here take byte
## offsets.

import std.str
import std.string as string
import std.vec as vec

import mtc.lsp.fstring as fstring
import mtc.lsp.utils as utils
import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk

## An identifier token under the cursor.  `text` is a view into the caller's
## source buffer; `line`/`column` are 1-based lexer coordinates.
public struct CursorToken:
    text: str
    line: ptr_uint
    column: ptr_uint
    length: ptr_uint

## The innermost call at the cursor: its callee name and 0-based parameter.
public struct CallContext:
    name: str
    active_parameter: ptr_uint


## The identifier token at the LSP position (0-based line/character).
## A cursor immediately after the last character of an identifier still
## resolves to that identifier, matching editor conventions.
public function identifier_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[CursorToken]:
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer: tokens.release()
    return identifier_at_in(tokens.as_span(), source, line, character)


## `identifier_at` over an existing token stream (the workspace's cached
## document tokens), so a request does not re-lex the file per lookup.
public function identifier_at_in(
    tokens: span[token_mod.Token],
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> Option[CursorToken]:
    let target_line = line + 1
    let target_col = character + 1

    # Pass 1: exact containment [column, column + len).
    var ti: ptr_uint = 0
    while ti < tokens.len:
        let tok = unsafe: read(tokens.data + ti)
        if tok.kind == tk.TokenKind.identifier and tok.line == target_line:
            let len = tok.end_offset - tok.start_offset
            if target_col >= tok.column and target_col < tok.column + len:
                return Option[CursorToken].some(value = cursor_token(source, tok))
        ti += 1

    # Pass 2: end-inclusive — cursor sitting right after the identifier.
    ti = 0
    while ti < tokens.len:
        let tok = unsafe: read(tokens.data + ti)
        if tok.kind == tk.TokenKind.identifier and tok.line == target_line:
            let len = tok.end_offset - tok.start_offset
            if target_col == tok.column + len:
                return Option[CursorToken].some(value = cursor_token(source, tok))
        ti += 1

    return Option[CursorToken].none

## Rename-target lookup result.  `state`: 0 = no eligible token, 1 = ordinary
## identifier (existing outer-token behavior, including trailing edge),
## 2 = interpolation identifier (containment only, exact original range),
## 3 = incomplete traversal (depth cap/conflicting match) — fail closed.
public struct RenameCursorHit:
    state: ptr_uint
    token: CursorToken
    start_offset: ptr_uint
    end_offset: ptr_uint


function rename_hit_none() -> RenameCursorHit:
    return RenameCursorHit(
        state = 0,
        token = CursorToken(text = "", line = 0, column = 0, length = 0),
        start_offset = 0,
        end_offset = 0,
    )


function rename_hit_incomplete() -> RenameCursorHit:
    return RenameCursorHit(
        state = 3,
        token = CursorToken(text = "", line = 0, column = 0, length = 0),
        start_offset = 0,
        end_offset = 0,
    )


function offset_of_line_col(source: str, line: ptr_uint, column: ptr_uint) -> ptr_uint:
    var current_line: ptr_uint = 1
    var i: ptr_uint = 0
    while i < source.len:
        if current_line == line:
            let off = i + column - 1
            if off > source.len:
                return source.len
            return off
        if source.byte_at(i) == '\n':
            current_line += 1
        i += 1
    if current_line == line:
        let off = i + column - 1
        if off > source.len:
            return source.len
        return off
    return source.len


## Rename-only cursor resolution.  Preserves ordinary outer identifier lookup
## (including trailing-edge) and only then considers identifiers inside a
## format-string interpolation expression.  Interpolation matches require
## containment (start <= byte < end) and never snap to literal text, braces,
## punctuation, format specs or whitespace.  Nested f-strings are descended
## the same way as role/occurrence collection; depth-cap or conflicting
## matches return incomplete.
public function rename_identifier_at(source: str, line: ptr_uint, character: ptr_uint) -> RenameCursorHit:
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer:
        lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer:
        tokens.release()
    return rename_identifier_at_in(tokens.as_span(), source, line, character)


public function rename_identifier_at_in(
    tokens: span[token_mod.Token],
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> RenameCursorHit:
    match identifier_at_in(tokens, source, line, character):
        Option.some as tok:
            let start = offset_of_line_col(source, tok.value.line, tok.value.column)
            let end = start + tok.value.length
            return RenameCursorHit(state = 1, token = tok.value, start_offset = start, end_offset = end)
        Option.none:
            pass
    return interpolation_rename_identifier_at_in(tokens, source, line, character)


function interpolation_rename_identifier_at_in(
    tokens: span[token_mod.Token],
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> RenameCursorHit:
    let target_line = line + 1
    let target_col = character + 1
    var found = false
    var found_tok = CursorToken(text = "", line = 0, column = 0, length = 0)
    var found_start: ptr_uint = 0
    var found_end: ptr_uint = 0
    var ti: ptr_uint = 0
    while ti < tokens.len:
        let tok = unsafe: read(tokens.data + ti)
        if tok.kind == tk.TokenKind.fstring:
            if not token_contains_position(tok, source, target_line, target_col):
                ti += 1
                continue
            let lexeme = token_mod.token_lexeme(tok, source)
            var hit_limit = false
            var inner = fstring.interpolation_tokens(tok.start_offset, lexeme, tok.line, tok.column, ref_of(hit_limit))
            defer:
                inner.release()
            if hit_limit:
                return rename_hit_incomplete()
            var j: ptr_uint = 0
            while j < inner.len():
                let it_ptr = inner.get(j) else:
                    break
                let it = unsafe: read(it_ptr)
                j += 1
                if it.kind != tk.TokenKind.identifier:
                    continue
                let length = it.end_offset - it.start_offset
                if it.line == target_line and target_col >= it.column and target_col < it.column + length:
                    if found:
                        if found_start == it.start_offset and found_end == it.end_offset:
                            continue
                        return rename_hit_incomplete()
                    found = true
                    found_start = it.start_offset
                    found_end = it.end_offset
                    found_tok = CursorToken(
                        text = source.slice(it.start_offset, length),
                        line = it.line,
                        column = it.column,
                        length = length,
                    )
            # A position inside this f-string but not on an identifier is not
            # a rename target (literal text / braces / punctuation / format).
            # Do not keep scanning other f-strings; f-string tokens do not nest
            # as outer lexer tokens.
            if token_contains_position(tok, source, target_line, target_col):
                if found:
                    return RenameCursorHit(
                        state = 2, token = found_tok, start_offset = found_start, end_offset = found_end
                    )
                return rename_hit_none()
        ti += 1
    if found:
        return RenameCursorHit(state = 2, token = found_tok, start_offset = found_start, end_offset = found_end)
    return rename_hit_none()


function token_contains_position(
    tok: token_mod.Token,
    source: str,
    target_line: ptr_uint,
    target_col: ptr_uint,
) -> bool:
    # Coarse containment by line/column span for the f-string token.
    # Used only to decide "inside this f-string but not on an identifier".
    if tok.line > target_line:
        return false
    # Compute end line/column by scanning lexeme.
    var line = tok.line
    var col = tok.column
    var i = tok.start_offset
    while i < tok.end_offset and i < source.len:
        let b = source.byte_at(i)
        if b == '\n':
            line += 1
            col = 1
        else:
            col += 1
        i += 1
    if target_line < tok.line:
        return false
    if target_line == tok.line and target_col < tok.column:
        return false
    if target_line > line:
        return false
    if target_line == line and target_col > col:
        return false
    return true


## `interpolation_identifier_at_in` over an existing token stream.
public function interpolation_identifier_at_in(
    tokens: span[token_mod.Token],
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> Option[CursorToken]:
    match interpolation_token_at_in(tokens, source, line, character):
        Option.some as tok:
            if tok.value.kind != tk.TokenKind.identifier:
                return Option[CursorToken].none
            let length = tok.value.end_offset - tok.value.start_offset
            return Option[CursorToken].some(value = CursorToken(
                text = source.slice(tok.value.start_offset, length),
                line = tok.value.line,
                column = tok.value.column,
                length = length,
            ))
        Option.none:
            return Option[CursorToken].none


## The token at the LSP position inside an f-string interpolation, whatever its
## kind: a hover ranges the inner token, and the caller decides what to resolve.
## Every f-string token is offered to the splitter, which only answers when the
## position falls inside one of its `#{…}` expressions.
public function interpolation_token_at(
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> Option[fstring.FstringToken]:
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer: tokens.release()
    return interpolation_token_at_in(tokens.as_span(), source, line, character)


## `interpolation_token_at` over an existing token stream.
public function interpolation_token_at_in(
    tokens: span[token_mod.Token],
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> Option[fstring.FstringToken]:
    let target_line = line + 1
    let target_col = character + 1
    var ti: ptr_uint = 0
    while ti < tokens.len:
        let tok = unsafe: read(tokens.data + ti)
        if tok.kind == tk.TokenKind.fstring:
            let lexeme = token_mod.token_lexeme(tok, source)
            match fstring.interpolation_token_at(
                tok.start_offset,
                lexeme,
                tok.line,
                tok.column,
                target_line,
                target_col,
            ):
                Option.some as hit:
                    return Option[fstring.FstringToken].some(value = hit.value)
                Option.none:
                    pass
        ti += 1
    return Option[fstring.FstringToken].none


## The token at the LSP position regardless of kind, excluding the structural
## tokens the host never hovers (newline / indent / dedent / eof).  The host
## returns a hover range for keywords and builtins as well as identifiers.
public function token_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[CursorToken]:
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer: tokens.release()
    return token_at_in(tokens.as_span(), source, line, character)


## `token_at` over an existing token stream.
public function token_at_in(
    tokens: span[token_mod.Token],
    source: str,
    line: ptr_uint,
    character: ptr_uint,
) -> Option[CursorToken]:
    let target_line = line + 1
    let target_col = character + 1

    # Pass 1: exact containment [column, column + len).
    var ti: ptr_uint = 0
    while ti < tokens.len:
        let tok = unsafe: read(tokens.data + ti)
        if hoverable_token_kind(tok.kind) and tok.line == target_line:
            let len = tok.end_offset - tok.start_offset
            if target_col >= tok.column and target_col < tok.column + len:
                return Option[CursorToken].some(value = cursor_token(source, tok))
        ti += 1

    # Pass 2: end-inclusive — cursor sitting right after the token.
    ti = 0
    while ti < tokens.len:
        let tok = unsafe: read(tokens.data + ti)
        if hoverable_token_kind(tok.kind) and tok.line == target_line:
            let len = tok.end_offset - tok.start_offset
            if target_col == tok.column + len:
                return Option[CursorToken].some(value = cursor_token(source, tok))
        ti += 1

    return Option[CursorToken].none


function hoverable_token_kind(kind: tk.TokenKind) -> bool:
    if (
        kind == tk.TokenKind.newline
        or kind == tk.TokenKind.indent
        or kind == tk.TokenKind.dedent
        or kind == tk.TokenKind.eof
    ):
        return false
    return true


## The host's `find_call_context`: the callee before the innermost open `(` and
## the 0-based active parameter, counted as the top-level commas before the
## cursor.  `character` is the byte column `position_params` passes.
public function call_context_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[CallContext]:
    var current: ptr_uint = 0
    var line_start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < source.len:
        if source.byte_at(i) == '\n':
            if current == line:
                break
            current += 1
            line_start = i + 1
        i += 1

    var pos = line_start + character
    if pos > source.len:
        pos = source.len

    var depth: ptr_uint = 0
    var active_parameter: ptr_uint = 0
    var paren_pos: ptr_uint = 0
    var found_paren = false
    while pos > 0:
        pos -= 1
        let b = source.byte_at(pos)
        if b == ')' or b == ']':
            depth += 1
        else if b == '[':
            if depth == 0:
                return Option[CallContext].none
            depth -= 1
        else if b == '(':
            if depth == 0:
                paren_pos = pos
                found_paren = true
                break
            depth -= 1
        else if b == ',':
            if depth == 0:
                active_parameter += 1

    if not found_paren:
        return Option[CallContext].none

    # The identifier immediately before the `(`, skipping spaces and tabs.
    var end = paren_pos
    while end > 0 and (source.byte_at(end - 1) == ' ' or source.byte_at(end - 1) == '\t'):
        end -= 1
    if end == 0 or not utils.is_word_byte(source.byte_at(end - 1)):
        return Option[CallContext].none
    var start = end - 1
    while start > 0 and utils.is_word_byte(source.byte_at(start - 1)):
        start -= 1
    return Option[CallContext].some(value = CallContext(
        name = source.slice(start, end - start),
        active_parameter = active_parameter,
    ))


function cursor_token(source: str, tok: token_mod.Token) -> CursorToken:
    return CursorToken(
        text = token_text(source, tok),
        line = tok.line,
        column = tok.column,
        length = tok.end_offset - tok.start_offset,
    )


## The lexeme of a token as a view into the source buffer.
public function token_text(source: str, tok: token_mod.Token) -> str:
    if tok.start_offset >= source.len or tok.end_offset > source.len or tok.end_offset <= tok.start_offset:
        return ""
    return unsafe: str(data = source.data + tok.start_offset, len = tok.end_offset - tok.start_offset)


## All identifier tokens whose lexeme equals `name`, in source order.  Token
## matching (rather than raw text scanning) means occurrences inside string
## literals and comments are excluded.
public function identifier_occurrences(source: str, name: str) -> vec.Vec[CursorToken]:
    var result = vec.Vec[CursorToken].create()
    if name.len == 0:
        return result

    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    defer: tokens.release()

    var ti: ptr_uint = 0
    while ti < tokens.len():
        let tp = tokens.get(ti) else:
            break
        let tok = unsafe: read(tp)
        if tok.kind == tk.TokenKind.identifier:
            if token_text(source, tok).equal(name):
                result.push(cursor_token(source, tok))
        ti += 1
    return result


## True when `name` occurs as an identifier inside any `#{...}` fstring
## interpolation, or interpolation traversal hit its depth bound.  The plain
## `identifier_occurrences` scan treats an fstring as one token and skips its
## interpolation contents, so a definition-identity rename cannot prove those
## references and must refuse the whole operation rather than emit outer-only
## partial edits.  This is independent of the depth cap: a shallow, perfectly
## valid interpolation is still invisible to the outer scan.
public function interpolation_rename_incomplete(source: str, name: str) -> bool:
    if name.len == 0:
        return false
    var hit_limit = false
    var found = false
    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    var tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    var ti: ptr_uint = 0
    while ti < tokens.len() and not found:
        let tp = tokens.get(ti) else:
            break
        let tok = unsafe: read(tp)
        ti += 1
        if tok.kind == tk.TokenKind.fstring:
            let lexeme = token_text(source, tok)
            var inner = fstring.interpolation_tokens(
                tok.start_offset, lexeme, tok.line, tok.column, ref_of(hit_limit)
            )
            var ii: ptr_uint = 0
            while ii < inner.len() and not found:
                let ip = inner.get(ii) else:
                    break
                let part = unsafe: read(ip)
                ii += 1
                if part.kind == tk.TokenKind.identifier:
                    let text = source.slice(part.start_offset, part.end_offset - part.start_offset)
                    if text.equal(name):
                        found = true
                if hit_limit:
                    found = true
            inner.release()
    tokens.release()
    lex_diags.release()
    return found


## The identifier immediately before a `.` that precedes the cursor's current
## word (`vec.pu|` resolves to "vec"), or none when the cursor is not in a
## dot-member context.
public function dot_receiver_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[str]:
    let line_text = source_line(source, line + 1)
    var pos = character
    if pos > line_text.len:
        pos = line_text.len

    # Skip back over the word prefix being typed.
    while pos > 0 and utils.is_word_byte(line_text.byte_at(pos - 1)):
        pos -= 1

    if pos == 0 or line_text.byte_at(pos - 1) != 46:
        # Newline continuation: `receiver.\n    member` puts the dot at the end
        # of the previous source line.
        if line == 0:
            return Option[str].none
        let prev = source_line(source, line)
        var p = prev.len
        while p > 0 and (prev.byte_at(p - 1) == 32 or prev.byte_at(p - 1) == 9 or prev.byte_at(p - 1) == 13):
            p -= 1
        if p == 0 or prev.byte_at(p - 1) != 46:
            return Option[str].none
        p -= 1
        var start2 = p
        while start2 > 0 and utils.is_word_byte(prev.byte_at(start2 - 1)):
            start2 -= 1
        if start2 == p:
            return Option[str].none
        return Option[str].some(value = prev.slice(start2, p - start2))
    pos -= 1

    var start = pos
    while start > 0 and utils.is_word_byte(line_text.byte_at(start - 1)):
        start -= 1
    if start == pos:
        return Option[str].none
    return Option[str].some(value = line_text.slice(start, pos - start))

## The receiver of a *type* member access at the cursor: `Type.method`,
## `Type[T].method`, or `alias.Type.method`.  The name is the type (or value)
## identifier before the `.`, with any `[…]` argument list on the receiver
## skipped; the alias is set when the access is `alias.`-qualified.  The caller
## decides whether the name is a value (a method on a value) or a type (a static
## method), exactly as the host's receiver resolution does.
public struct TypeReceiver:
    name: str
    module_alias: str


public function type_receiver_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[TypeReceiver]:
    let line_text = source_line(source, line + 1)
    var pos = character
    if pos > line_text.len:
        pos = line_text.len

    # Skip back over the identifier being hovered.
    while pos > 0 and utils.is_word_byte(line_text.byte_at(pos - 1)):
        pos -= 1
    if pos == 0 or line_text.byte_at(pos - 1) != '.':
        return Option[TypeReceiver].none
    pos -= 1

    # A receiver argument list (`Type[T]`) sits between the name and the dot.
    if pos > 0 and line_text.byte_at(pos - 1) == ']':
        var depth = 1
        pos -= 1
        while pos > 0 and depth > 0:
            let bracket_byte = line_text.byte_at(pos - 1)
            if bracket_byte == ']':
                depth += 1
            else if bracket_byte == '[':
                depth -= 1
            pos -= 1
        if depth != 0:
            return Option[TypeReceiver].none
        while pos > 0 and (line_text.byte_at(pos - 1) == ' ' or line_text.byte_at(pos - 1) == '\t'):
            pos -= 1

    let name_end = pos
    while pos > 0 and utils.is_word_byte(line_text.byte_at(pos - 1)):
        pos -= 1
    if pos == name_end:
        return Option[TypeReceiver].none
    let name = line_text.slice(pos, name_end - pos)

    var module_alias: str = ""
    if pos > 0 and line_text.byte_at(pos - 1) == '.':
        var alias_end = pos - 1
        while alias_end > 0 and utils.is_word_byte(line_text.byte_at(alias_end - 1)):
            alias_end -= 1
        if alias_end < pos - 1:
            module_alias = line_text.slice(alias_end, pos - 1 - alias_end)
    return Option[TypeReceiver].some(value = TypeReceiver(name = name, module_alias = module_alias))


## The full dot-receiver path before the cursor as one contiguous slice of the
## line — `ctx.lookup|` gives "ctx.lookup" — or none when the chain contains a
## `[…]` group (the completion path joins skipped segments, so it is not a
## slice).  Used where the receiver is a field chain (`ctx.lookup.set`), which
## the immediate-receiver helpers cannot type.
public function dot_receiver_path_text_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[str]:
    let line_text = source_line(source, line + 1)
    var idx: int = int<-character
    if idx > int<-line_text.len:
        idx = int<-line_text.len
    idx -= 1
    # Walk back past the hovered identifier to its dot.
    while idx >= 0 and utils.is_word_byte(line_text.byte_at(ptr_uint<-idx)):
        idx -= 1
    if idx < 0 or line_text.byte_at(ptr_uint<-idx) != 46:
        return Option[str].none
    let path_end = ptr_uint<-idx

    var left: int = idx - 1
    var start_pos: int = -1
    while true:
        if left < 0 or not utils.is_word_byte(line_text.byte_at(ptr_uint<-left)):
            return Option[str].none
        while left >= 0 and utils.is_word_byte(line_text.byte_at(ptr_uint<-left)):
            left -= 1
        start_pos = left + 1
        if left >= 0 and line_text.byte_at(ptr_uint<-left) == 46:
            left -= 1
            continue
        break
    return Option[str].some(value = line_text.slice(ptr_uint<-start_pos, path_end - ptr_uint<-start_pos))


## True when the cursor's identifier is the member of a dot access (`x.mem|`),
## whatever the receiver shape — `read(p).get|` and `a[0].b|` included.  The
## text-based receiver path resolves only name/field chains; the hover falls
## back to the analyzer's recorded receiver type for the rest.
public function member_dot_at(source: str, line: ptr_uint, character: ptr_uint) -> bool:
    let line_text = source_line(source, line + 1)
    var pos = character
    if pos > line_text.len:
        pos = line_text.len

    while pos > 0 and utils.is_word_byte(line_text.byte_at(pos - 1)):
        pos -= 1
    if pos > 0 and line_text.byte_at(pos - 1) == 46:
        return true
    if line == 0:
        return false
    let prev = source_line(source, line)
    var p = prev.len
    while p > 0 and (prev.byte_at(p - 1) == 32 or prev.byte_at(p - 1) == 9 or prev.byte_at(p - 1) == 13):
        p -= 1
    return p > 0 and prev.byte_at(p - 1) == 46


## True when the identifier token at (line, character) (0-based) is followed by
## a call paren `(` (optionally after horizontal whitespace and `[...]` generic
## type arguments).  Distinguishes a method call `recv.NAME()` from a field
## read `recv.NAME`.
public function member_call_at(source: str, line: ptr_uint, character: ptr_uint) -> bool:
    let line_text = source_line(source, line + 1)
    var pos = character
    if pos > line_text.len:
        pos = line_text.len
    while pos < line_text.len and utils.is_word_byte(line_text.byte_at(pos)):
        pos += 1
    while pos < line_text.len and (line_text.byte_at(pos) == 32 or line_text.byte_at(pos) == 9):
        pos += 1
    if pos < line_text.len and line_text.byte_at(pos) == 91:
        var depth: ptr_uint = 1
        pos += 1
        while pos < line_text.len and depth > 0:
            let b = line_text.byte_at(pos)
            if b == 91:
                depth += 1
            else if b == 93:
                depth -= 1
            pos += 1
        while pos < line_text.len and (line_text.byte_at(pos) == 32 or line_text.byte_at(pos) == 9):
            pos += 1
    return pos < line_text.len and line_text.byte_at(pos) == 40


## The full dot-receiver path at the cursor — the host's
## `find_dot_receiver_path`: every identifier segment before the hovered dot,
## joined by `.`, with `[…]` groups skipped (`a[0].b` gives `a.b`).  Unlike
## `dot_receiver_at` (which the hover/definition endpoints use and which
## requires a plain identifier), any dot context yields a path here — digit
## segments included — because the host falls back to its method table for a
## receiver it cannot resolve, so every dot position must answer that fallback.
public function member_receiver_path_at(source: str, line: ptr_uint, character: ptr_uint) -> Option[str]:
    let line_text = source_line(source, line + 1)
    var idx: int = int<-character
    if idx > int<-line_text.len:
        idx = int<-line_text.len
    idx -= 1
    # Walk back past the hovered identifier to its dot.
    while idx >= 0 and utils.is_word_byte(line_text.byte_at(ptr_uint<-idx)):
        idx -= 1
    if idx < 0 or line_text.byte_at(ptr_uint<-idx) != 46:
        return Option[str].none

    var segments = vec.Vec[str].create()
    defer: segments.release()
    var left: int = idx - 1
    while true:
        # Skip a `[…]` group and its contents.
        if left >= 0 and line_text.byte_at(ptr_uint<-left) == 93:
            var depth: int = 1
            left -= 1
            while left >= 0 and depth > 0:
                let b = line_text.byte_at(ptr_uint<-left)
                if b == 93:
                    depth += 1
                else if b == 91:
                    depth -= 1
                if depth > 0 and left > 0:
                    left -= 1
            left -= 1

        # Walk back over identifier characters.
        var start: int = left
        while start >= 0 and utils.is_word_byte(line_text.byte_at(ptr_uint<-start)):
            start -= 1
        if start < left:
            segments.push(line_text.slice(ptr_uint<-(start + 1), ptr_uint<-(left - start)))

        if start >= 0 and line_text.byte_at(ptr_uint<-start) == 46:
            left = start - 1
            continue
        break

    if segments.len() == 0:
        return Option[str].none
    var path = string.String.create()
    # Segments were collected right-to-left; join them in source order.
    var si: ptr_uint = segments.len()
    while si > 0:
        si -= 1
        if si + 1 < segments.len():
            path.push_byte(46)
        let seg = segments.get(si) else:
            break
        path.append(unsafe: read(seg))
    return Option[str].some(value = path.as_str())


## The text of 1-based line `line_no` in `source`, without the newline.
public function source_line(source: str, line_no: ptr_uint) -> str:
    if line_no == 0:
        return ""
    var current: ptr_uint = 1
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < source.len:
        if source.byte_at(i) == '\n':
            if current == line_no:
                return source.slice(start, i - start)
            current += 1
            start = i + 1
        i += 1
    if current == line_no:
        return source.slice(start, source.len - start)
    return ""


## The 0-based character offset of the first whole-token occurrence of `name`
## in `line_text`, or none.  Whole-token matching prevents "arg" from
## matching inside "argv".
public function token_start_in_line(line_text: str, name: str) -> Option[ptr_uint]:
    if name.len == 0 or name.len > line_text.len:
        return Option[ptr_uint].none
    let limit = line_text.len - name.len
    var n: ptr_uint = 0
    while n <= limit:
        var matched = true
        var mi: ptr_uint = 0
        while mi < name.len:
            if line_text.byte_at(n + mi) != name.byte_at(mi):
                matched = false
                break
            mi += 1
        if matched:
            var before_ok = true
            if n > 0:
                before_ok = not utils.is_word_byte(line_text.byte_at(n - 1))
            var after_ok = true
            let after = n + name.len
            if after < line_text.len:
                after_ok = not utils.is_word_byte(line_text.byte_at(after))
            if before_ok and after_ok:
                return Option[ptr_uint].some(value = n)
        n += 1
    return Option[ptr_uint].none
