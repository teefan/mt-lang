## Shared source-coordinate helpers for multi-file semantic refactorings.

import std.string as string
import std.vec as vec

import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lexer.token_kinds as tk

public struct RefactorSourcePosition:
    line: ptr_uint
    column: ptr_uint

public struct RefactorSourceRange:
    start: ptr_uint
    end: ptr_uint


public function line_start_offset(source: str, line: ptr_uint) -> ptr_uint:
    if line <= 1:
        return 0
    var current: ptr_uint = 1
    var index: ptr_uint = 0
    while index < source.len:
        if source.byte_at(index) == 10:
            current += 1
            if current == line:
                return index + 1
        index += 1
    return source.len


public function line_content_end_offset(source: str, line: ptr_uint) -> ptr_uint:
    var index = line_start_offset(source, line)
    while index < source.len and source.byte_at(index) != 10:
        index += 1
    return index


public function after_line_offset(source: str, line: ptr_uint) -> ptr_uint:
    var end = line_content_end_offset(source, line)
    if end < source.len and source.byte_at(end) == 10:
        return end + 1
    return end


public function position_at_offset(source: str, offset: ptr_uint) -> RefactorSourcePosition:
    var line: ptr_uint = 1
    var column: ptr_uint = 1
    var index: ptr_uint = 0
    let limit = if offset <= source.len: offset else: source.len
    while index < limit:
        if source.byte_at(index) == 10:
            line += 1
            column = 1
        else:
            column += 1
        index += 1
    return RefactorSourcePosition(line = line, column = column)


public function line_text(source: str, line: ptr_uint) -> str:
    let start = line_start_offset(source, line)
    let end = line_content_end_offset(source, line)
    if end < start:
        return ""
    return source.slice(start, end - start)


public function valid_refactor_identifier(text: str) -> bool:
    if text.len == 0 or text.equal("_") or text.equal("this"):
        return false
    var diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: diags.release()
    var tokens = lexer_mod.lex_reporting(text, ref_of(diags))
    defer: tokens.release()
    if diags.len() > 0:
        return false
    var identifiers: ptr_uint = 0
    var index: ptr_uint = 0
    while index < tokens.len():
        let item = tokens.get(index) else:
            break
        let token = unsafe: read(item)
        index += 1
        if token.kind == tk.TokenKind.eof:
            continue
        if token.kind == tk.TokenKind.newline or token.kind == tk.TokenKind.indent or token.kind == tk.TokenKind.dedent:
            continue
        if token.kind != tk.TokenKind.identifier:
            return false
        identifiers += 1
    return identifiers == 1


public function identifier_byte(value: ubyte) -> bool:
    return (
        (value >= 65 and value <= 90)
        or (value >= 97 and value <= 122)
        or (value >= 48 and value <= 57)
        or value == 95
    )


public function token_is_identifier_text(token: token_mod.Token, source: str, text: str) -> bool:
    if token.kind != tk.TokenKind.identifier:
        return false
    let length = token.end_offset - token.start_offset
    if length != text.len:
        return false
    return source.slice(token.start_offset, length).equal(text)


public function offset_in_ranges(
    offset: ptr_uint,
    ranges: span[RefactorSourceRange],
) -> bool:
    var index: ptr_uint = 0
    while index < ranges.len:
        let item = unsafe: read(ranges.data + index)
        if offset >= item.start and offset < item.end:
            return true
        index += 1
    return false


public function trim_ascii_span(text: str) -> RefactorSourceRange:
    var start: ptr_uint = 0
    var end = text.len
    while start < end and is_space_byte(text.byte_at(start)):
        start += 1
    while end > start and is_space_byte(text.byte_at(end - 1)):
        end -= 1
    return RefactorSourceRange(start = start, end = end)


function is_space_byte(value: ubyte) -> bool:
    return value == 32 or value == 9 or value == 10 or value == 13


public function last_segment(text: str) -> str:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 46:
            start = index + 1
        index += 1
    return text.slice(start, text.len - start)
