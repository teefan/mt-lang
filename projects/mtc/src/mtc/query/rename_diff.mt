## Deterministic diff construction for semantic rename previews.
import std.string as string
import std.vec as vec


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


function append_hunk_header(output: ref[string.String], start: ptr_uint, end: ptr_uint) -> void:
    output.append("@@ -")
    output.append_format(f"#{start + 1},#{end - start + 1}")
    output.append(" +")
    output.append_format(f"#{start + 1},#{end - start + 1}")
    output.append(" @@")
    output.push_byte(10)


## Unified diff with two context lines.  Identifier replacement never changes
## the line count, so old and new lines compare index by index; each run of
## changed lines emits all removals before all additions.
public function build_rename_diff(source: str, candidate: str, path_rel: str) -> string.String:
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
        if not line_at(ref_of(old_lines), scan).equal(line_at(ref_of(new_lines), scan)):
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
            if line_at(ref_of(old_lines), line_index).equal(line_at(ref_of(new_lines), line_index)):
                diff.push_byte(32)
                diff.append(line_at(ref_of(old_lines), line_index))
                diff.push_byte(10)
                line_index += 1
                continue
            var run_end = line_index
            while (
                run_end <= hunk_end
                and not line_at(ref_of(old_lines), run_end).equal(line_at(ref_of(new_lines), run_end))
            ):
                run_end += 1
            var removal = line_index
            while removal < run_end:
                diff.push_byte(45)
                diff.append(line_at(ref_of(old_lines), removal))
                diff.push_byte(10)
                removal += 1
            var addition = line_index
            while addition < run_end:
                diff.push_byte(43)
                diff.append(line_at(ref_of(new_lines), addition))
                diff.push_byte(10)
                addition += 1
            line_index = run_end
        group_start_index = next
    return diff
