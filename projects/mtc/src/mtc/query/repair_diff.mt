## Bounded unified-diff rendering for `mtc repair`: keeps changed lines and
## nearby context, drops the most distant context first with recomputed hunk
## headers, and falls back to a clearly marked long-line fragment carrying
## original file byte coordinates when a changed line itself exceeds the bound.
## Never splits a UTF-8 code point.

import std.fmt as fmt
import std.str
import std.string as string
import std.vec as vec

import mtc.query.output as output_mod

const DIFF_CONTEXT_LINES: ptr_uint = 3


struct DiffLine:
    start: ptr_uint
    content_end: ptr_uint
    end: ptr_uint


function split_diff_lines(text: str, collected: ref[vec.Vec[DiffLine]]) -> void:
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < text.len:
        if text.byte_at(i) == 10:
            var content_end = i
            if content_end > start and text.byte_at(content_end - 1) == 13:
                content_end -= 1
            collected.push(DiffLine(start = start, content_end = content_end, end = i + 1))
            start = i + 1
        i += 1
    if start < text.len:
        var content_end = text.len
        if content_end > start and text.byte_at(content_end - 1) == 13:
            content_end -= 1
        collected.push(DiffLine(start = start, content_end = content_end, end = text.len))


function append_diff_line(
    buffer: ref[string.String],
    prefix: str,
    line_text: str,
    has_newline: bool,
) -> void:
    buffer.append(prefix)
    buffer.append(line_text)
    buffer.push_byte(10)
    if not has_newline:
        buffer.append("\\ No newline at end of file\n")


function diff_line_has_newline(text: str, line: DiffLine) -> bool:
    return line.end > line.content_end and text.byte_at(line.end - 1) == 10


function utf8_floor_boundary(text: str, pos: ptr_uint) -> ptr_uint:
    var p = if pos > text.len: text.len else: pos
    while p > 0 and p < text.len:
        let b = text.byte_at(p)
        if (b & 192) == 128:
            p -= 1
        else:
            break
    return p


function append_hunk_header(
    buffer: ref[string.String],
    start_line: ptr_uint,
    count: ptr_uint,
) -> void:
    buffer.append("@@ -")
    fmt.append_ptr_uint(buffer, start_line)
    buffer.push_byte(44)
    fmt.append_ptr_uint(buffer, count)
    buffer.append(" +")
    fmt.append_ptr_uint(buffer, start_line)
    buffer.push_byte(44)
    fmt.append_ptr_uint(buffer, count)
    buffer.append(" @@\n")


function render_unified_diff(
    source: str,
    path_rel: str,
    old_lines: ref[vec.Vec[DiffLine]],
    new_lines: ref[vec.Vec[DiffLine]],
    changed_index: ptr_uint,
    before: ptr_uint,
    after: ptr_uint,
    old_changed_text: str,
    new_changed_text: str,
    old_changed_has_nl: bool,
    new_changed_has_nl: bool,
) -> string.String:
    var diff = string.String.create()
    diff.append("--- a/")
    diff.append(path_rel)
    diff.push_byte(10)
    diff.append("+++ b/")
    diff.append(path_rel)
    diff.push_byte(10)
    let start_line = changed_index - before + 1
    let hunk_count = before + 1 + after
    append_hunk_header(ref_of(diff), start_line, hunk_count)

    var bi: ptr_uint = 0
    while bi < before:
        let line_index = changed_index - before + bi
        let old_line_ptr = old_lines.get(line_index) else:
            break
        let old_line = unsafe: read(old_line_ptr)
        let old_text = source.slice(old_line.start, old_line.content_end - old_line.start)
        append_diff_line(
            ref_of(diff), " ", old_text, diff_line_has_newline(source, old_line),
        )
        bi += 1
    append_diff_line(
        ref_of(diff), "-", old_changed_text, old_changed_has_nl,
    )
    append_diff_line(
        ref_of(diff), "+", new_changed_text, new_changed_has_nl,
    )
    var ai: ptr_uint = 0
    while ai < after:
        let line_index = changed_index + 1 + ai
        let old_line_ptr = old_lines.get(line_index) else:
            break
        let old_line = unsafe: read(old_line_ptr)
        let old_text = source.slice(old_line.start, old_line.content_end - old_line.start)
        append_diff_line(
            ref_of(diff), " ", old_text, diff_line_has_newline(source, old_line),
        )
        ai += 1
    return diff


function build_fragment_marker(
    line_number: ptr_uint,
    fragment_start_abs: ptr_uint,
    fragment_end_abs: ptr_uint,
    line_start_abs: ptr_uint,
    line_end_abs: ptr_uint,
    edit_start_abs: ptr_uint,
    edit_end_abs: ptr_uint,
) -> string.String:
    var marker = string.String.create()
    marker.append("[fragment line ")
    fmt.append_ptr_uint(ref_of(marker), line_number)
    marker.append(" bytes ")
    fmt.append_ptr_uint(ref_of(marker), fragment_start_abs)
    marker.append("..")
    fmt.append_ptr_uint(ref_of(marker), fragment_end_abs)
    marker.append(" of line ")
    fmt.append_ptr_uint(ref_of(marker), line_start_abs)
    marker.append("..")
    fmt.append_ptr_uint(ref_of(marker), line_end_abs)
    marker.append("; edit ")
    fmt.append_ptr_uint(ref_of(marker), edit_start_abs)
    marker.append("..")
    fmt.append_ptr_uint(ref_of(marker), edit_end_abs)
    marker.append("] ")
    return marker


function build_fragmented_diff(
    source: str,
    candidate: str,
    path_rel: str,
    old_lines: ref[vec.Vec[DiffLine]],
    new_lines: ref[vec.Vec[DiffLine]],
    changed_index: ptr_uint,
    edit_start_byte: ptr_uint,
    edit_end_byte: ptr_uint,
    limit: ptr_uint,
) -> (string.String, bool):
    let old_line_ptr = old_lines.get(changed_index) else:
        return (string.String.create(), true)
    let new_line_ptr = new_lines.get(changed_index) else:
        return (string.String.create(), true)
    let old_line = unsafe: read(old_line_ptr)
    let new_line = unsafe: read(new_line_ptr)
    let old_len = old_line.content_end - old_line.start
    let new_len = new_line.content_end - new_line.start
    let old_text = source.slice(old_line.start, old_len)
    let new_text = candidate.slice(new_line.start, new_len)
    let old_changed_has_nl = diff_line_has_newline(source, old_line)
    let new_changed_has_nl = diff_line_has_newline(candidate, new_line)

    var edit_local_start: ptr_uint = 0
    var edit_local_end: ptr_uint = 0
    if edit_start_byte >= old_line.start and edit_start_byte <= old_line.content_end:
        edit_local_start = edit_start_byte - old_line.start
        if edit_end_byte >= edit_start_byte and edit_end_byte <= old_line.content_end:
            edit_local_end = edit_end_byte - old_line.start
        else:
            edit_local_end = edit_local_start + 3
    if edit_local_end > old_len:
        edit_local_end = old_len
    if edit_local_start > edit_local_end:
        edit_local_start = edit_local_end
    let token_len = edit_local_end - edit_local_start
    if token_len == 0:
        return (render_unified_diff(
            source, path_rel, old_lines, new_lines, changed_index, 0, 0,
            old_text, new_text, old_changed_has_nl, new_changed_has_nl,
        ), true)

    var header_probe = render_unified_diff(
        source, path_rel, old_lines, new_lines, changed_index, 0, 0,
        "", "", false, false,
    )
    let fixed_overhead = header_probe.len()
    header_probe.release()
    var payload_budget: ptr_uint = if fixed_overhead + 420 < limit:
        limit - fixed_overhead - 420
    else:
        token_len + 2
    if payload_budget < token_len + 2:
        payload_budget = token_len + 2

    var guard: ptr_uint = 0
    while guard < 40:
        var fragment_start = if edit_local_start > (payload_budget - token_len) / 2:
            edit_local_start - (payload_budget - token_len) / 2
        else:
            0
        var fragment_end = fragment_start + payload_budget
        if fragment_end > old_len:
            fragment_end = old_len
        if fragment_end < edit_local_end:
            fragment_end = edit_local_end
        if fragment_end > old_len:
            fragment_end = old_len
        if fragment_end > new_len:
            fragment_end = new_len
        fragment_start = utf8_floor_boundary(old_text, fragment_start)
        fragment_end = utf8_floor_boundary(old_text, fragment_end)
        if fragment_start > edit_local_start:
            fragment_start = edit_local_start
        if fragment_end < edit_local_end:
            fragment_end = edit_local_end
        if fragment_end > old_len:
            fragment_end = old_len
        if fragment_end > new_len:
            fragment_end = new_len

        var old_piece = string.String.create()
        defer: old_piece.release()
        if fragment_start > 0:
            old_piece.append("...")
        old_piece.append(old_text.slice(fragment_start, fragment_end - fragment_start))
        if fragment_end < old_len:
            old_piece.append("...")
        var new_piece = string.String.create()
        defer: new_piece.release()
        if fragment_start > 0:
            new_piece.append("...")
        new_piece.append(new_text.slice(fragment_start, fragment_end - fragment_start))
        if fragment_end < new_len:
            new_piece.append("...")

        var old_display = string.String.create()
        defer: old_display.release()
        var old_marker = build_fragment_marker(
            changed_index + 1,
            old_line.start + fragment_start,
            old_line.start + fragment_end,
            old_line.start,
            old_line.start + old_len,
            old_line.start + edit_local_start,
            old_line.start + edit_local_end,
        )
        defer: old_marker.release()
        old_display.append(old_marker.as_str())
        old_display.append(old_piece.as_str())
        var new_display = string.String.create()
        defer: new_display.release()
        var new_marker = build_fragment_marker(
            changed_index + 1,
            new_line.start + fragment_start,
            new_line.start + fragment_end,
            new_line.start,
            new_line.start + new_len,
            new_line.start + edit_local_start,
            new_line.start + edit_local_end,
        )
        defer: new_marker.release()
        new_display.append(new_marker.as_str())
        new_display.append(new_piece.as_str())

        var diff = render_unified_diff(
            source, path_rel, old_lines, new_lines, changed_index, 0, 0,
            old_display.as_str(), new_display.as_str(),
            old_changed_has_nl, new_changed_has_nl,
        )
        if diff.len() <= limit:
            return (diff, true)
        diff.release()
        if payload_budget <= token_len + 2 and guard > 2:
            break
        if payload_budget > token_len + 2:
            payload_budget = payload_budget * 3 / 4
            if payload_budget < token_len + 2:
                payload_budget = token_len + 2
        guard += 1

    var minimal = string.String.create()
    minimal.append("--- a/")
    minimal.append(path_rel)
    minimal.push_byte(10)
    minimal.append("+++ b/")
    minimal.append(path_rel)
    minimal.push_byte(10)
    append_hunk_header(ref_of(minimal), changed_index + 1, 1)
    minimal.append("-")
    minimal.append(old_text.slice(edit_local_start, token_len))
    minimal.push_byte(10)
    minimal.append("+")
    minimal.append(new_text.slice(edit_local_start, token_len))
    minimal.push_byte(10)
    if minimal.len() > limit:
        let bounded = output_mod.truncate_utf8_with_ellipsis(
            minimal.as_str(), limit,
        )
        minimal.release()
        return (bounded, true)
    return (minimal, true)


public function build_diff(
    source: str,
    candidate: str,
    path_rel: str,
    changed_line_one_based: ptr_uint,
    edit_start_byte: ptr_uint,
    edit_end_byte: ptr_uint,
    limit: ptr_uint,
) -> (string.String, bool):
    var old_lines = vec.Vec[DiffLine].create()
    defer: old_lines.release()
    var new_lines = vec.Vec[DiffLine].create()
    defer: new_lines.release()
    split_diff_lines(source, ref_of(old_lines))
    split_diff_lines(candidate, ref_of(new_lines))
    if old_lines.len() == 0 and new_lines.len() == 0:
        return (string.String.create(), false)
    var changed_index: ptr_uint = if changed_line_one_based > 0: changed_line_one_based - 1 else: 0
    if changed_index >= old_lines.len():
        changed_index = if old_lines.len() > 0: old_lines.len() - 1 else: 0
    if changed_index >= new_lines.len():
        changed_index = if new_lines.len() > 0: new_lines.len() - 1 else: 0
    let old_line_ptr = old_lines.get(changed_index) else:
        return (string.String.create(), false)
    let new_line_ptr = new_lines.get(changed_index) else:
        return (string.String.create(), false)
    let old_line = unsafe: read(old_line_ptr)
    let new_line = unsafe: read(new_line_ptr)
    let old_text = source.slice(old_line.start, old_line.content_end - old_line.start)
    let new_text = candidate.slice(new_line.start, new_line.content_end - new_line.start)
    let old_has_nl = diff_line_has_newline(source, old_line)
    let new_has_nl = diff_line_has_newline(candidate, new_line)

    var before = if changed_index > DIFF_CONTEXT_LINES: DIFF_CONTEXT_LINES else: changed_index
    var after = DIFF_CONTEXT_LINES
    let available_after = old_lines.len() - changed_index - 1
    if after > available_after:
        after = available_after

    var diff = render_unified_diff(
        source, path_rel, ref_of(old_lines), ref_of(new_lines), changed_index,
        before, after, old_text, new_text, old_has_nl, new_has_nl,
    )
    if diff.len() <= limit:
        return (diff, false)

    # Remove the most distant context line first until the full changed lines
    # fit; hunk headers are recomputed for each bounded range.
    while before > 0 or after > 0:
        diff.release()
        if before >= after and before > 0:
            before -= 1
        else:
            after -= 1
        diff = render_unified_diff(
            source, path_rel, ref_of(old_lines), ref_of(new_lines), changed_index,
            before, after, old_text, new_text, old_has_nl, new_has_nl,
        )
        if diff.len() <= limit:
            return (diff, true)
    diff.release()
    return build_fragmented_diff(
        source, candidate, path_rel, ref_of(old_lines), ref_of(new_lines),
        changed_index, edit_start_byte, edit_end_byte, limit,
    )
