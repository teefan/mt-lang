## Pure span/offset/delta helpers for rename planning/verification.
## No workspace or LSP server dependency.
import std.vec as vec

public struct LineColByte:
    ok: bool
    offset: ptr_uint

public struct MappedPosition:
    ok: bool
    line: ptr_uint
    column: ptr_uint
    is_edited: bool

public struct DeltaEdit:
    start_byte: ptr_uint
    length: ptr_uint

public struct DocDeltaIndex:
    starts: vec.Vec[ptr_uint]
    ends: vec.Vec[ptr_uint]
    delta_before: vec.Vec[int]


public function release_doc_delta_index(idx: ref[DocDeltaIndex]) -> void:
    idx.starts.release()
    idx.ends.release()
    idx.delta_before.release()


public function line_col_to_byte_fast(
    starts: span[ptr_uint],
    src_len: ptr_uint,
    line0: ptr_uint,
    col0: ptr_uint,
) -> ptr_uint:
    if line0 >= starts.len:
        return src_len
    let start = unsafe: read(starts.data + line0)
    var line_end = src_len
    if line0 + 1 < starts.len:
        let next = unsafe: read(starts.data + (line0 + 1))
        line_end = if next > 0z: next - 1 else: 0z
    if line_end < start:
        line_end = start
    let line_len = line_end - start
    return start + (if col0 < line_len: col0 else: line_len)


public function byte_offset_to_line_col_fast(
    starts: span[ptr_uint],
    offset: ptr_uint,
    out_line: ref[ptr_uint],
    out_col: ref[ptr_uint],
) -> void:
    if starts.len == 0:
        read(out_line) = 1
        read(out_col) = offset + 1
        return
    var lo: ptr_uint = 0
    var hi: ptr_uint = starts.len - 1
    while lo < hi:
        let mid = lo + (hi - lo + 1) / 2
        if unsafe: read(starts.data + mid) <= offset:
            lo = mid
        else:
            hi = mid - 1
    let line_start = unsafe: read(starts.data + lo)
    read(out_line) = lo + 1
    read(out_col) = (offset - line_start) + 1


public function line_col_to_checked_byte(
    starts: span[ptr_uint],
    source: str,
    line: ptr_uint,
    column: ptr_uint,
) -> LineColByte:
    if line == 0 or column == 0 or line > starts.len:
        return LineColByte(ok = false, offset = 0)
    let line0 = line - 1
    let start = unsafe: read(starts.data + line0)
    if start > source.len:
        return LineColByte(ok = false, offset = 0)
    var logical_end = source.len
    if line0 + 1 < starts.len:
        logical_end = unsafe: read(starts.data + (line0 + 1))
        if logical_end > source.len:
            logical_end = source.len
        if logical_end > start and logical_end > 0 and source.byte_at(logical_end - 1) == '\n':
            logical_end = logical_end - 1
            if logical_end > start and logical_end > 0 and source.byte_at(logical_end - 1) == '\r':
                logical_end = logical_end - 1
    let col0 = column - 1
    let line_width = if logical_end >= start: logical_end - start else: 0
    if col0 > line_width:
        return LineColByte(ok = false, offset = 0)
    if col0 > source.len - start:
        return LineColByte(ok = false, offset = 0)
    let off = start + col0
    if off > source.len:
        return LineColByte(ok = false, offset = 0)
    return LineColByte(ok = true, offset = off)


public function build_doc_delta_index(edits: span[DeltaEdit], new_name_len: ptr_uint) -> DocDeltaIndex:
    var starts = vec.Vec[ptr_uint].create()
    var ends = vec.Vec[ptr_uint].create()
    var deltas = vec.Vec[int].create()
    var delta: int = 0
    var i: ptr_uint = 0
    while i < edits.len:
        let e = unsafe: read(edits.data + i)
        i += 1
        starts.push(e.start_byte)
        let endb = e.start_byte + e.length
        ends.push(endb)
        deltas.push(delta)
        if new_name_len >= e.length:
            delta += int<-(new_name_len - e.length)
        else:
            delta -= int<-(e.length - new_name_len)
    return DocDeltaIndex(starts = starts, ends = ends, delta_before = deltas)


public function map_orig_span_to_cand_indexed(
    orig_starts: span[ptr_uint],
    cand_starts: span[ptr_uint],
    orig_src: str,
    cand_src: str,
    new_name_len: ptr_uint,
    idx: ref[DocDeltaIndex],
    line: ptr_uint,
    column: ptr_uint,
) -> MappedPosition:
    var fail = MappedPosition(ok = false, line = 0, column = 0, is_edited = false)
    let pos = line_col_to_checked_byte(orig_starts, orig_src, line, column)
    if not pos.ok:
        return fail
    let off = pos.offset
    if off > orig_src.len:
        return fail
    var lo: ptr_uint = 0
    var hi: ptr_uint = idx.starts.len()
    while lo < hi:
        let mid = lo + ((hi - lo) / 2z)
        if unsafe: read(idx.starts.data + mid) <= off:
            lo = mid + 1
        else:
            hi = mid
    var is_edited = false
    var delta: int = 0
    if lo > 0:
        let j = lo - 1
        let s = unsafe: read(idx.starts.data + j)
        let eend = unsafe: read(idx.ends.data + j)
        let d_before = unsafe: read(idx.delta_before.data + j)
        if s == off:
            is_edited = true
            delta = d_before
        else if off < eend:
            return fail
        else:
            let old_len = eend - s
            var d_after = d_before
            if new_name_len >= old_len:
                d_after = d_before + int<-(new_name_len - old_len)
            else:
                d_after = d_before - int<-(old_len - new_name_len)
            delta = d_after
    var cand_off: ptr_uint = off
    if delta >= 0:
        let d = ptr_uint<-delta
        if off > cand_src.len or d > cand_src.len - off:
            return fail
        cand_off = off + d
    else:
        let sub = ptr_uint<-(0 - delta)
        if sub > off:
            return fail
        cand_off = off - sub
    if cand_off > cand_src.len:
        return fail
    var cl: ptr_uint = 0
    var cc: ptr_uint = 0
    byte_offset_to_line_col_fast(cand_starts, cand_off, ref_of(cl), ref_of(cc))
    return MappedPosition(ok = true, line = cl, column = cc, is_edited = is_edited)
