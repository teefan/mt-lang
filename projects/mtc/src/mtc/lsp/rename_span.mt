## Pure span/offset helpers for rename planning/verification.
## No workspace or LSP server dependency.

public struct LineColByte:
    ok: bool
    offset: ptr_uint

public function line_col_to_byte_fast(starts: span[ptr_uint], src_len: ptr_uint, line0: ptr_uint, col0: ptr_uint) -> ptr_uint:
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
