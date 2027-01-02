## Source-coordinate and documentation helpers for `mtc inspect`.
##
## Coordinates are 1-based lines and 1-based UTF-8 byte columns within a line;
## offsets are 0-based byte offsets from the start of the source text.  Ranges
## are half-open: `end` is the position immediately after the last byte of the
## construct.  A declaration's range starts at its declared name token and ends
## at the end of its last non-blank line (excluding trailing newlines and CR).

import std.string as string
import std.vec as vec

import mtc.inspect.json as inspect_json

public struct SourceView:
    source: str
    line_starts: vec.Vec[ptr_uint]


## Build the line-start index for `source` (offset 0 is line 1).
public function create_view(source: str) -> SourceView:
    var starts = vec.Vec[ptr_uint].create()
    starts.push(0)
    var index: ptr_uint = 0
    while index < source.len:
        if source.byte_at(index) == 10:
            starts.push(index + 1)
        index += 1
    return SourceView(source = source, line_starts = starts)


public function release_view(view: ref[SourceView]) -> void:
    view.line_starts.release()


public function line_count(view: ref[SourceView]) -> ptr_uint:
    return view.line_starts.len()


## Byte offset of the first character of 1-based `line` (clamped).
public function line_start_offset(view: ref[SourceView], line: ptr_uint) -> ptr_uint:
    if line <= 1:
        return 0
    let item = view.line_starts.get(line - 1) else:
        return view.source.len
    return unsafe: read(item)


## Byte offset just past the last content byte of 1-based `line` (excludes LF
## and a trailing CR).
public function line_end_offset(view: ref[SourceView], line: ptr_uint) -> ptr_uint:
    var end = view.source.len
    if line < view.line_starts.len():
        let next = view.line_starts.get(line)
        if next != null:
            end = unsafe: read(next) - 1
    if end > 0 and end <= view.source.len and view.source.byte_at(end - 1) == 13:
        end -= 1
    return end


## Borrowed source text of 1-based `line` without its newline or trailing CR.
public function line_text(view: ref[SourceView], line: ptr_uint) -> str:
    let start = line_start_offset(view, line)
    let end = line_end_offset(view, line)
    if end <= start:
        return ""
    return view.source.slice(start, end - start)


## 1-based line containing byte `offset` (clamped into the file).
public function offset_line(view: ref[SourceView], offset: ptr_uint) -> ptr_uint:
    var clamped = offset
    if clamped > view.source.len:
        clamped = view.source.len
    var low: ptr_uint = 0
    var high: ptr_uint = view.line_starts.len()
    while low + 1 < high:
        let mid = (low + high) / 2
        let item = view.line_starts.get(mid) else:
            break
        if unsafe: read(item) <= clamped:
            low = mid
        else:
            high = mid
    return low + 1


## 1-based byte column of `offset` within its line.
public function offset_column(view: ref[SourceView], offset: ptr_uint) -> ptr_uint:
    let line = offset_line(view, offset)
    let start = line_start_offset(view, line)
    if offset < start:
        return 1
    return offset - start + 1


## Convert a 1-based line/column recorded by the AST into a byte offset.
public function line_column_offset(view: ref[SourceView], line: ptr_uint, column: ptr_uint) -> ptr_uint:
    if line == 0 or column == 0:
        return 0
    let start = line_start_offset(view, line)
    let end = line_end_offset(view, line)
    var offset = start + column - 1
    if offset > end:
        offset = end
    if offset > view.source.len:
        offset = view.source.len
    return offset


## Emit `{"start":{"line":..,"column":..,"offset":..},"end":{...}}`.
public function write_range(
    output: ref[string.String],
    view: ref[SourceView],
    start_offset: ptr_uint,
    end_offset: ptr_uint,
) -> void:
    output.append("{\"start\":{\"line\":")
    inspect_json.value_uint(output, offset_line(view, start_offset))
    output.append(",\"column\":")
    inspect_json.value_uint(output, offset_column(view, start_offset))
    output.append(",\"offset\":")
    inspect_json.value_uint(output, start_offset)
    output.append("},\"end\":{\"line\":")
    inspect_json.value_uint(output, offset_line(view, end_offset))
    output.append(",\"column\":")
    inspect_json.value_uint(output, offset_column(view, end_offset))
    output.append(",\"offset\":")
    inspect_json.value_uint(output, end_offset)
    output.append("}}")


## Number of leading ASCII spaces on a line.
public function leading_spaces(text: str) -> ptr_uint:
    var index: ptr_uint = 0
    while index < text.len and text.byte_at(index) == 32:
        index += 1
    return index


function delimiter_depth_after(text: str, starting_depth: int) -> int:
    var depth = starting_depth
    var quote: ubyte = 0
    var escaped = false
    var index: ptr_uint = 0
    while index < text.len:
        let value = text.byte_at(index)
        index += 1
        if quote != 0:
            if escaped:
                escaped = false
            else if value == 92:
                escaped = true
            else if value == quote:
                quote = 0
            continue
        if value == 35:
            break
        if value == 34 or value == 39:
            quote = value
            continue
        if value == 40 or value == 91 or value == 123:
            depth += 1
        else if value == 41 or value == 93 or value == 125:
            if depth > 0:
                depth -= 1
    return depth


## Last non-blank line belonging to a block declaration starting on `start_line`.
## Continuation lines are indented more deeply than the declaration header, or
## close a delimiters-open multi-line declaration header; blank lines between
## declarations are not counted.
public function block_end_line(view: ref[SourceView], start_line: ptr_uint) -> ptr_uint:
    if start_line == 0 or start_line > line_count(view):
        return start_line
    let base = leading_spaces(line_text(view, start_line))
    var last = start_line
    var line = start_line + 1
    let count = line_count(view)
    var header_depth = delimiter_depth_after(line_text(view, start_line), 0)
    while line <= count:
        let text = line_text(view, line)
        let trimmed = text.trim_ascii_whitespace()
        if trimmed.len == 0:
            line += 1
            continue
        if leading_spaces(text) <= base:
            if header_depth <= 0:
                break
            header_depth = delimiter_depth_after(text, header_depth)
            last = line
            line += 1
            continue
        if header_depth > 0:
            header_depth = delimiter_depth_after(text, header_depth)
        last = line
        line += 1
    return last


## End offset for a single-line declaration at `line`, from its name token
## through the last non-newline byte on that line.
public function single_line_range_end(view: ref[SourceView], line: ptr_uint) -> ptr_uint:
    return line_end_offset(view, line)


## Range start offset for an AST token position.
public function position_offset(view: ref[SourceView], line: ptr_uint, column: ptr_uint) -> ptr_uint:
    return line_column_offset(view, line, column)


function leading_space_count(text: str) -> ptr_uint:
    var index: ptr_uint = 0
    while index < text.len:
        let current = text.byte_at(index)
        if current != 32 and current != 9:
            break
        index += 1
    return index


## Body of a `##` documentation line, or none when the line is not a doc line.
## One optional space after `##` is stripped.
function doc_line_body(text: str) -> Option[str]:
    let indent = leading_space_count(text)
    if indent + 1 >= text.len:
        return Option[str].none()
    if text.byte_at(indent) != 35 or text.byte_at(indent + 1) != 35:
        return Option[str].none()
    var start = indent + 2
    if start < text.len and text.byte_at(start) == 32:
        start += 1
    return Option[str].some(value = text.slice(start, text.len - start))


## Contiguous `##` documentation block immediately above `anchor_line`.
## `anchor_line` is the first attribute line when the declaration has
## attributes, otherwise the declaration line.  Blank or non-doc lines stop
## attachment.
public function doc_comment(view: ref[SourceView], anchor_line: ptr_uint) -> string.String:
    var docs = string.String.create()
    if anchor_line <= 1:
        return docs
    var first = anchor_line
    var probe = anchor_line - 1
    while probe >= 1:
        let body = doc_line_body(line_text(view, probe))
        match body:
            Option.some:
                first = probe
                if probe == 1:
                    break
                probe -= 1
            Option.none:
                break
    if first >= anchor_line:
        return docs
    var line = first
    while line < anchor_line:
        let body = doc_line_body(line_text(view, line))
        match body:
            Option.some as text:
                if docs.as_str().len > 0:
                    docs.push_byte(10)
                docs.append(text.value)
            Option.none:
                break
        line += 1
    return docs
