## Structural guard for the self-host compiler tree, ported from the Ruby
## It measures module layering, naming, dead
## exports, duplication, size, and marker hygiene over `projects/mtc`.
##
## Textual by design: declarations and imports are scanned manually with the
## same anchored rules as the original regexes so the report and baseline
## stay byte-compatible, including the SHA-1 duplication fingerprints.

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec
import std.map as map_mod
import std.parse as parse_mod
import std.json as json
import std.fmt as fmt
import std.mem.heap as heap

public const BASELINE_VERSION: int = 1
public const DEFAULT_WINDOW: ptr_uint = 12
public const DIFFICULTY_FUNCTION_LINES: ptr_uint = 200
public const DIFFICULTY_FILE_CODE_LINES: ptr_uint = 2000
public const SOURCE_ROOT: str = "projects/mtc/src"

const LAYER_RANK_COUNT: ptr_uint = 44
const MARKER_WORD_COUNT: ptr_uint = 4

const MARKER_WORDS: array[str, 4] = array[str, 4]("TODO", "FIXME", "XXX", "HACK")

const EXCLUDED_MARKER_PATHS: array[str, 1] = array[str, 1](
    "tools/mtc_tools/refactor_guard.mt",
)

public struct RankEntry:
    area: str
    rank: int

public const LAYER_RANKS: array[RankEntry, 44] = array[RankEntry, 44](
    RankEntry(area = "float_text", rank = 0),
    RankEntry(area = "http_util", rank = 0),
    RankEntry(area = "strings", rank = 0),
    RankEntry(area = "profile", rank = 0),
    RankEntry(area = "version_info", rank = 0),
    RankEntry(area = "target", rank = 0),
    RankEntry(area = "cli_help", rank = 0),
    RankEntry(area = "std_catalog", rank = 0),
    RankEntry(area = "browser", rank = 0),
    RankEntry(area = "wasm_shell", rank = 0),
    RankEntry(area = "android_pack", rank = 0),
    RankEntry(area = "docs_public", rank = 0),
    RankEntry(area = "pack", rank = 0),
    RankEntry(area = "safe_write", rank = 0),
    RankEntry(area = "lexer", rank = 1),
    RankEntry(area = "parser", rank = 2),
    RankEntry(area = "c_naming", rank = 3),
    RankEntry(area = "semantic", rank = 3),
    RankEntry(area = "loader", rank = 5),
    RankEntry(area = "packages", rank = 4),
    RankEntry(area = "linter", rank = 5),
    RankEntry(area = "formatter", rank = 5),
    RankEntry(area = "pretty_printer", rank = 5),
    RankEntry(area = "imported_bindings", rank = 5),
    RankEntry(area = "ir", rank = 5),
    RankEntry(area = "ir_verify", rank = 5),
    RankEntry(area = "lowering", rank = 6),
    RankEntry(area = "sexpr", rank = 6),
    RankEntry(area = "debug_map", rank = 6),
    RankEntry(area = "c_backend", rank = 7),
    RankEntry(area = "upstream_sources", rank = 7),
    RankEntry(area = "build", rank = 8),
    RankEntry(area = "build_cache", rank = 8),
    RankEntry(area = "bindgen", rank = 8),
    RankEntry(area = "inspect", rank = 8),
    RankEntry(area = "query", rank = 10),
    RankEntry(area = "lsp", rank = 9),
    RankEntry(area = "dap", rank = 9),
    RankEntry(area = "main", rank = 10),
    RankEntry(area = "docs_app", rank = 10),
    RankEntry(area = "docs_cli", rank = 10),
    RankEntry(area = "wasm_preview", rank = 10),
    RankEntry(area = "toolchain_cli", rank = 10),
    RankEntry(area = "toolchain_bindings", rank = 10),
)

public struct Violation:
    path: str
    line: ptr_uint
    name: str
    expected: str

public struct Declaration:
    path: str
    module_name: str
    kind: str
    name: str
    line: ptr_uint

public struct Marker:
    path: string.String
    line: ptr_uint
    marker: str

public struct AliasEntry:
    target: str
    alias: str

public struct AliasReport:
    canon: vec.Vec[AliasEntry]
    violations: vec.Vec[string.String]

public struct LayerReport:
    edges: vec.Vec[string.String]
    violations: vec.Vec[string.String]
    exceptions: vec.Vec[string.String]

public struct DeadExports:
    unused: vec.Vec[Declaration]
    test_only: vec.Vec[Declaration]

public struct Occurrence:
    path: str
    function_name: str
    line: ptr_uint

public struct Cluster:
    digest: string.String
    first: Occurrence
    occurrences: vec.Vec[Occurrence]

public struct DuplicationReport:
    window: ptr_uint
    functions: ptr_uint
    windows: ptr_uint
    duplicated_lines: ptr_uint
    fingerprints: vec.Vec[string.String]
    clusters: vec.Vec[Cluster]

public struct FileStats:
    lines: ptr_uint
    code: ptr_uint
    max_line: ptr_uint
    max_function: ptr_uint

public struct SizeFile:
    path: str
    stats: FileStats

public struct FunctionSize:
    path: str
    name: str
    line: ptr_uint
    length: ptr_uint

public struct LargestFile:
    path: str
    stats: FileStats

public struct SizeReport:
    files: vec.Vec[SizeFile]
    total_code: ptr_uint
    functions_over_limit: ptr_uint
    files_over_limit: ptr_uint
    longest_functions: vec.Vec[FunctionSize]
    largest_files: vec.Vec[LargestFile]

public struct TestReport:
    projects: ptr_uint
    test_mt: ptr_uint

public struct Report:
    version: int
    source_files: ptr_uint
    source_lines: ptr_uint
    layers: LayerReport
    naming: vec.Vec[Violation]
    vocabulary: vec.Vec[Violation]
    aliases: AliasReport
    dead_exports: DeadExports
    duplication: DuplicationReport
    sizes: SizeReport
    markers: vec.Vec[Marker]
    tests: TestReport

public struct CheckResult:
    ok: bool
    failures: vec.Vec[string.String]


struct LineSpan:
    start: ptr_uint
    len: ptr_uint


struct FileEntry:
    path: string.String
    path_view: str
    relative: str
    area: str
    content: string.String
    text: str
    lines: vec.Vec[LineSpan]


struct ImportEntry:
    target: str
    alias: str
    line: ptr_uint


struct FunctionInfo:
    name: str
    line: ptr_uint
    indent: ptr_uint
    end_line: ptr_uint


struct LineMatch:
    kind: str
    name: str
    indent: ptr_uint


struct RawDecl:
    kind: str
    name: str
    line: ptr_uint


struct ImportMatch:
    target: str
    alias: str


struct ImportUse:
    target: str
    alias: str
    path: str
    line: ptr_uint


struct AliasForm:
    alias: str
    count: ptr_uint


struct TargetForm:
    target: str


struct OccurrencePair:
    path: str
    function_name: str


struct WindowOccurrence:
    path: str
    function_name: str
    line: ptr_uint
    next: ptr_uint


struct DigestRecord:
    digest: string.String
    head: ptr_uint


struct LineKeySlot:
    used: bool
    hash: uint
    path: str
    function_name: str
    line: ptr_uint


struct LineKeySet:
    slots: vec.Vec[LineKeySlot]
    count: ptr_uint
    capacity: ptr_uint


struct Baseline:
    loaded: bool
    naming: vec.Vec[string.String]
    vocabulary: vec.Vec[string.String]
    markers: vec.Vec[string.String]
    unused: vec.Vec[string.String]
    test_only: vec.Vec[string.String]
    total_code: int
    functions_over_limit: int
    files_over_limit: int
    duplicated_lines: int
    tests_projects: int
    tests_test_mt: int


struct Sha1State:
    h0: uint
    h1: uint
    h2: uint
    h3: uint
    h4: uint
    buffer: array[ubyte, 64]
    buffered: ptr_uint
    total_bytes: ulong

public struct Guard:
    root: string.String
    baseline_path: string.String
    window: ptr_uint
    tolerance: int
    private root_text: str
    private entries: vec.Vec[FileEntry]

# =============================================================================
#  Text helpers
# =============================================================================

function concat_parts(parts: span[str]) -> string.String:
    var output = string.String.create()
    var index: ptr_uint = 0
    while index < parts.len:
        output.append(unsafe: read(parts.data + index))
        index += 1
    return output


function append_uint_text(output: ref[string.String], value: ptr_uint) -> void:
    fmt.append_ptr_uint(output, value)


function append_int_text(output: ref[string.String], value: int) -> void:
    fmt.append_int(output, value)


function string_byte(value: string.String, index: ptr_uint) -> ubyte:
    let data = value.data else:
        return 0
    unsafe:
        return read(data + index)


function is_ruby_space(value: ubyte) -> bool:
    return (
        value == 32
        or value == 9
        or value == 10
        or value == 11
        or value == 12
        or value == 13
    )


function is_trim_space(value: ubyte) -> bool:
    return is_ruby_space(value) or value == 0


function is_digit_byte(value: ubyte) -> bool:
    return value >= 48 and value <= 57


function is_ident_start(value: ubyte) -> bool:
    return (
        (value >= 65 and value <= 90)
        or (value >= 97 and value <= 122)
        or value == 95
    )


function is_ident_continue(value: ubyte) -> bool:
    return is_ident_start(value) or is_digit_byte(value)


function is_word_byte(value: ubyte) -> bool:
    return is_ident_continue(value)


function trim_both(value: str) -> str:
    var start: ptr_uint = 0
    while start < value.len and is_trim_space(value.byte_at(start)):
        start += 1
    var stop = value.len
    while stop > start and is_trim_space(value.byte_at(stop - 1)):
        stop -= 1
    return value.slice(start, stop - start)


function trim_right(value: str) -> str:
    var stop = value.len
    while stop > 0 and is_trim_space(value.byte_at(stop - 1)):
        stop -= 1
    return value.slice(0, stop)


function leading_indent_len(value: str) -> ptr_uint:
    var index: ptr_uint = 0
    while index < value.len:
        let b = value.byte_at(index)
        if b == 32 or b == 9:
            index += 1
        else:
            break
    return index


function utf8_length(value: str) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < value.len:
        let b = value.byte_at(index)
        if (b & 0xC0) != 0x80:
            count += 1
        index += 1
    return count


function min_ptr_uint(left: ptr_uint, right: ptr_uint) -> ptr_uint:
    if left < right:
        return left
    return right


function base_name(path: str) -> str:
    var index = path.len
    while index > 0:
        if path.byte_at(index - 1) == 47:
            return path.slice(index, path.len - index)
        index -= 1
    return path


function strip_mt_suffix(name: str) -> str:
    if (
        name.len >= 3
        and name.byte_at(name.len - 3) == 46
        and name.byte_at(name.len - 2) == 109
        and name.byte_at(name.len - 1) == 116
    ):
        return name.slice(0, name.len - 3)
    return name


function relative_from_root(root: str, path: str) -> str:
    if path.len > root.len and path.starts_with(root) and path.byte_at(root.len) == 47:
        return path.slice(root.len + 1, path.len - root.len - 1)
    return path


public function expand_path(base: str, value: str) -> string.String:
    var raw = string.String.create()
    if value.len == 0:
        raw.append(base)
    else if path_ops.is_absolute(value):
        raw.append(value)
    else:
        raw.append(base)
        if raw.len() > 0 and string_byte(raw, raw.len() - 1) != 47:
            raw.push_byte(47)
        raw.append(value)

    let raw_text = raw.as_str()
    var result = string.String.create()
    let absolute = raw_text.len > 0 and raw_text.byte_at(0) == 47
    if absolute:
        result.push_byte(47)

    var index: ptr_uint = 0
    while index <= raw_text.len:
        let at_end = index == raw_text.len
        let separator = not at_end and raw_text.byte_at(index) == 47
        if at_end or separator:
            var segment_len: ptr_uint = 0
            if index > 0:
                var start = index
                while start > 0 and raw_text.byte_at(start - 1) != 47:
                    start -= 1
                segment_len = index - start
                if segment_len > 0:
                    let segment = raw_text.slice(start, segment_len)
                    let is_dot = segment.len == 1 and segment.byte_at(0) == 46
                    let is_dots = (
                        segment.len == 2
                        and segment.byte_at(0) == 46
                        and segment.byte_at(1) == 46
                    )
                    if is_dot:
                        pass
                    else if is_dots:
                        var cut = result.len()
                        while cut > 0 and string_byte(result, cut - 1) != 47:
                            cut -= 1
                        if cut > 1:
                            result.truncate(cut - 1)
                        else if cut == 1:
                            result.truncate(1)
                    else:
                        if result.len() > 0 and string_byte(result, result.len() - 1) != 47:
                            result.push_byte(47)
                        result.append(segment)
            if at_end:
                break
            index += 1
        else:
            index += 1

    if result.len() == 0:
        result.append(".")
    raw.release()
    return result


function base_name_starts_runner(path: str) -> bool:
    let name = base_name(path)
    return name.starts_with("__mt_test_runner_")

# =============================================================================
#  Line splitting and file helpers
# =============================================================================

function split_lines(text_value: str) -> vec.Vec[LineSpan]:
    var lines = vec.Vec[LineSpan].create()
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text_value.len:
        if text_value.byte_at(index) == 10:
            var stop = index
            if stop > start and text_value.byte_at(stop - 1) == 13:
                stop -= 1
            lines.push(LineSpan(start = start, len = stop - start))
            start = index + 1
        index += 1
    if start < text_value.len:
        var stop = text_value.len
        if stop > start and text_value.byte_at(stop - 1) == 13:
            stop -= 1
        lines.push(LineSpan(start = start, len = stop - start))
    return lines


function line_at(entry: FileEntry, index: ptr_uint) -> str:
    let span_ptr = entry.lines.get(index) else:
        return ""
    let span = unsafe: read(span_ptr)
    return entry.text.slice(span.start, span.len)


function line_index_at(text_value: str, lines: vec.Vec[LineSpan], index: ptr_uint) -> str:
    let span_ptr = lines.get(index) else:
        return ""
    let span = unsafe: read(span_ptr)
    return text_value.slice(span.start, span.len)


function read_text_or_fail(path: str) -> string.String:
    match fs.read_text(path):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var failure_error = failure.error
            failure_error.release()
            fatal(c"refactor_guard: cannot read file")
            return string.String.create()


function write_text_file_required(path: str, content: str) -> void:
    let directory = path_ops.dirname(path)
    if directory.len > 0 and not fs.is_directory(directory):
        match fs.create_directories(directory):
            Result.failure as failure:
                var failure_error = failure.error
                failure_error.release()
                fatal(c"refactor_guard: cannot create output directory")
            Result.success:
                pass
    match fs.write_text(path, content):
        Result.failure as failure:
            var failure_error = failure.error
            failure_error.release()
            fatal(c"refactor_guard: cannot write output file")
        Result.success:
            pass


function release_owned_texts(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        var value = unsafe: read(item)
        value.release()
        index += 1
    values.release()


function add_unique_path(paths: ref[vec.Vec[string.String]], candidate: str) -> void:
    var index: ptr_uint = 0
    while index < paths.len():
        let item = paths.get(index) else:
            break
        if unsafe: read(item).as_str().equal(candidate):
            return
        index += 1
    paths.push(string.String.from_str(candidate))


function sort_path_vec(paths: ref[vec.Vec[string.String]]) -> void:
    paths.sort_by(compare_owned_strings)


function sorted_unique_owned(values: ref[vec.Vec[string.String]]) -> vec.Vec[string.String]:
    values.sort_by(compare_owned_strings)
    var output = vec.Vec[string.String].create()
    var has_last = false
    var last_text = ""
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        let current = unsafe: read(item).as_str()
        var keep = true
        if has_last and current.equal(last_text):
            keep = false
        if keep:
            output.push(string.String.from_str(current))
            last_text = current
            has_last = true
        index += 1
    release_owned_texts(values)
    return output


function collect_recursive_paths(
    root: str,
    relative_root: str,
    suffix: str,
    skip_runner: bool,
) -> vec.Vec[string.String]:
    var paths = vec.Vec[string.String].create()
    var directory = path_ops.join(root, relative_root)
    if fs.is_directory(directory.as_str()):
        match fs.list_files_recursive(directory.as_str()):
            Result.success as payload:
                var entries = payload.value
                var index: ptr_uint = 0
                while index < entries.values.len():
                    let item = entries.values.get(index) else:
                        break
                    let full = unsafe: read(item).as_str()
                    if full.ends_with(suffix):
                        if not (skip_runner and base_name_starts_runner(full)):
                            add_unique_path(ref_of(paths), full)
                    index += 1
                entries.release()
            Result.failure as failure:
                var failure_error = failure.error
                failure_error.release()
                fatal(c"refactor_guard: cannot list directory")
    else:
        pass
    directory.release()
    sort_path_vec(ref_of(paths))
    return paths


function collect_direct_paths(
    root: str,
    relative_root: str,
    suffix: str,
    skip_runner: bool,
) -> vec.Vec[string.String]:
    var paths = vec.Vec[string.String].create()
    var directory = path_ops.join(root, relative_root)
    if fs.is_directory(directory.as_str()):
        match fs.list_entries(directory.as_str()):
            Result.success as payload:
                var entries = payload.value
                var index: ptr_uint = 0
                while index < entries.values.len():
                    let item = entries.values.get(index) else:
                        break
                    let name = unsafe: read(item).as_str()
                    if name.ends_with(suffix):
                        var candidate = path_ops.join(directory.as_str(), name)
                        if fs.is_file(candidate.as_str()):
                            if not (skip_runner and base_name_starts_runner(candidate.as_str())):
                                add_unique_path(ref_of(paths), candidate.as_str())
                        candidate.release()
                    index += 1
                entries.release()
            Result.failure as failure:
                var failure_error = failure.error
                failure_error.release()
                fatal(c"refactor_guard: cannot list directory")
    else:
        pass
    directory.release()
    sort_path_vec(ref_of(paths))
    return paths


function collect_test_paths(root: str) -> vec.Vec[string.String]:
    var paths = vec.Vec[string.String].create()
    var projects = collect_recursive_paths(root, "projects/mtc/test", ".mt", true)
    var index: ptr_uint = 0
    while index < projects.len():
        let item = projects.get(index) else:
            break
        add_unique_path(ref_of(paths), unsafe: read(item).as_str())
        index += 1
    release_owned_texts(ref_of(projects))
    var test_mt = collect_recursive_paths(root, "test/mt", ".mt", true)
    index = 0
    while index < test_mt.len():
        let item = test_mt.get(index) else:
            break
        add_unique_path(ref_of(paths), unsafe: read(item).as_str())
        index += 1
    release_owned_texts(ref_of(test_mt))
    sort_path_vec(ref_of(paths))
    return paths


function collect_marker_paths(root: str) -> vec.Vec[string.String]:
    var paths = vec.Vec[string.String].create()
    append_collected(ref_of(paths), collect_recursive_paths(root, "projects/mtc/src", ".mt", false))
    append_collected(ref_of(paths), collect_direct_paths(root, "projects/mtc/test", ".mt", false))
    append_collected(ref_of(paths), collect_direct_paths(root, "test/mt", ".mt", false))
    append_collected(ref_of(paths), collect_direct_paths(root, "tools", ".sh", false))
    sort_path_vec(ref_of(paths))
    return paths


function append_collected(target: ref[vec.Vec[string.String]], incoming: vec.Vec[string.String]) -> void:
    var mutable = incoming
    var index: ptr_uint = 0
    while index < mutable.len():
        let item = mutable.get(index) else:
            break
        add_unique_path(target, unsafe: read(item).as_str())
        index += 1
    release_owned_texts(ref_of(mutable))


function sorted_unique_paths(paths: ref[vec.Vec[string.String]]) -> void:
    sort_path_vec(paths)

# =============================================================================
#  Guard construction and source entries
# =============================================================================

function read_paths_into_entries(root: str) -> vec.Vec[FileEntry]:
    var entries = vec.Vec[FileEntry].create()
    var prefix = string.String.from_str(root)
    if prefix.len() == 0 or string_byte(prefix, prefix.len() - 1) != 47:
        prefix.push_byte(47)
    prefix.append("projects/mtc/src/mtc/")
    let prefix_text = prefix.as_str()
    var paths = collect_recursive_paths(root, SOURCE_ROOT, ".mt", false)
    var index: ptr_uint = 0
    while index < paths.len():
        let item = paths.get(index) else:
            break
        let path_s = unsafe: read(item).as_str()
        var path_owned = string.String.from_str(path_s)
        let path_view = path_owned.as_str()
        var content = read_text_or_fail(path_s)
        let content_view = content.as_str()
        let relative = relative_from_root(root, path_view)
        let area = area_from_prefix(prefix_text, path_view)
        var lines = split_lines(content_view)
        entries.push(FileEntry(
            path = path_owned,
            path_view = path_view,
            relative = relative,
            area = area,
            content = content,
            text = content_view,
            lines = lines,
        ))
        index += 1
    release_owned_texts(ref_of(paths))
    prefix.release()
    return entries


function area_from_prefix(prefix_text: str, path: str) -> str:
    if path.starts_with(prefix_text) and path.len >= prefix_text.len:
        let rest = path.slice(prefix_text.len, path.len - prefix_text.len)
        match rest.find_byte(47):
            Option.some as slash:
                return rest.slice(0, slash.value)
            Option.none:
                return strip_mt_suffix(rest)
    if path.len > 0 and path.byte_at(0) == 47:
        return path.slice(0, 0)
    match path.find_byte(47):
        Option.some as slash:
            return path.slice(0, slash.value)
        Option.none:
            return strip_mt_suffix(path)


function normalize_root(root: str) -> string.String:
    if path_ops.is_absolute(root):
        return expand_path(root, "")
    var cwd = fs.current_directory() else:
        fatal(c"refactor_guard: cannot read current directory")
        return string.String.create()
    var expanded = expand_path(cwd.as_str(), root)
    cwd.release()
    return expanded


public function create_guard(
    root: str,
    baseline_path: str,
    window: ptr_uint,
    tolerance: int,
) -> Guard:
    var root_owned = normalize_root(root)
    let root_text = root_owned.as_str()
    var baseline_owned = string.String.create()
    if baseline_path.len == 0:
        baseline_owned.append(root_text)
        if baseline_owned.len() > 0 and string_byte(baseline_owned, baseline_owned.len() - 1) != 47:
            baseline_owned.push_byte(47)
        baseline_owned.append("tools/refactor_baseline.json")
    else:
        let expanded = expand_path(root_text, baseline_path)
        baseline_owned = expanded
    var entries = read_paths_into_entries(root_text)
    return Guard(
        root = root_owned,
        baseline_path = baseline_owned,
        window = window,
        tolerance = tolerance,
        root_text = root_text,
        entries = entries,
    )

# =============================================================================
#  Scanner rules (anchored manual equivalents of the original regexes)
# =============================================================================

function skip_optional_public(line: str, start: ptr_uint) -> ptr_uint:
    if not line.starts_with_at(start, "public"):
        return start
    var position = start + 6
    let ws_start = position
    while position < line.len and is_ruby_space(line.byte_at(position)):
        position += 1
    if position > ws_start:
        return position
    return start


function parse_identifier_at(line: str, position: ptr_uint) -> Option[str]:
    if position >= line.len:
        return Option[str].none
    if not is_ident_start(line.byte_at(position)):
        return Option[str].none
    var stop = position + 1
    while stop < line.len and is_ident_continue(line.byte_at(stop)):
        stop += 1
    return Option[str].some(value = line.slice(position, stop - position))


function parse_after_keyword(line: str, position: ptr_uint, keyword: str) -> Option[str]:
    if not line.starts_with_at(position, keyword):
        return Option[str].none
    var cursor = position + keyword.len
    let ws_start = cursor
    while cursor < line.len and is_ruby_space(line.byte_at(cursor)):
        cursor += 1
    if cursor == ws_start:
        return Option[str].none
    return parse_identifier_at(line, cursor)


function match_function_line(line: str) -> Option[LineMatch]:
    let indent = leading_indent_len(line)
    var position = skip_optional_public(line, indent)
    let name = parse_after_keyword(line, position, "function") else:
        return Option[LineMatch].none
    return Option[LineMatch].some(value = LineMatch(kind = "function", name = name, indent = indent))


function match_type_line(line: str) -> Option[LineMatch]:
    let indent = leading_indent_len(line)
    let position = skip_optional_public(line, indent)
    let keywords = array[str, 5]("struct", "enum", "variant", "type", "interface")
    var index: ptr_uint = 0
    while index < 5:
        let keyword = keywords[index]
        if line.starts_with_at(position, keyword):
            let keyword_end = position + keyword.len
            if keyword_end < line.len and is_ruby_space(line.byte_at(keyword_end)):
                let name = parse_after_keyword(line, position, keyword) else:
                    return Option[LineMatch].none
                return Option[LineMatch].some(value = LineMatch(kind = keyword, name = name, indent = indent))
        index += 1
    return Option[LineMatch].none


function match_event_line(line: str) -> Option[LineMatch]:
    let indent = leading_indent_len(line)
    let position = skip_optional_public(line, indent)
    let name = parse_after_keyword(line, position, "event") else:
        return Option[LineMatch].none
    return Option[LineMatch].some(value = LineMatch(kind = "event", name = name, indent = indent))


function match_const_line(line: str) -> Option[LineMatch]:
    let position = skip_optional_public(line, 0)
    let name = parse_after_keyword(line, position, "const") else:
        return Option[LineMatch].none
    return Option[LineMatch].some(value = LineMatch(kind = "const", name = name, indent = 0))


function match_public_decl_line(line: str) -> Option[LineMatch]:
    if not line.starts_with_at(0, "public"):
        return Option[LineMatch].none
    var position: ptr_uint = 6
    let ws_start = position
    while position < line.len and is_ruby_space(line.byte_at(position)):
        position += 1
    if position == ws_start:
        return Option[LineMatch].none
    let keywords = array[str, 8](
        "function",
        "struct",
        "enum",
        "variant",
        "type",
        "const",
        "event",
        "interface",
    )
    var index: ptr_uint = 0
    while index < 8:
        let keyword = keywords[index]
        if line.starts_with_at(position, keyword):
            let keyword_end = position + keyword.len
            if keyword_end < line.len and is_ruby_space(line.byte_at(keyword_end)):
                let name = parse_after_keyword(line, position, keyword) else:
                    return Option[LineMatch].none
                return Option[LineMatch].some(value = LineMatch(kind = keyword, name = name, indent = 0))
        index += 1
    return Option[LineMatch].none


function last_dot_segment(value: str) -> str:
    var end = value.len
    while end > 0 and value.byte_at(end - 1) == 46:
        end -= 1
    var index = end
    while index > 0 and value.byte_at(index - 1) != 46:
        index -= 1
    return value.slice(index, end - index)


function first_dot_segment(value: str) -> str:
    match value.find_byte(46):
        Option.some as dot:
            return value.slice(0, dot.value)
        Option.none:
            return value


function match_import_line(line: str) -> Option[ImportMatch]:
    var position: ptr_uint = 0
    while position < line.len and is_ruby_space(line.byte_at(position)):
        position += 1
    if not line.starts_with_at(position, "import"):
        return Option[ImportMatch].none
    position += 6
    let ws_start = position
    while position < line.len and is_ruby_space(line.byte_at(position)):
        position += 1
    if position == ws_start:
        return Option[ImportMatch].none
    if not line.starts_with_at(position, "mtc."):
        return Option[ImportMatch].none
    position += 4
    let target_start = position
    while position < line.len:
        let b = line.byte_at(position)
        if is_ident_continue(b) or b == 46:
            position += 1
        else:
            break
    if position == target_start:
        return Option[ImportMatch].none
    let target = line.slice(target_start, position - target_start)
    var alias = last_dot_segment(target)
    var cursor = position
    let alias_ws_start = cursor
    while cursor < line.len and is_ruby_space(line.byte_at(cursor)):
        cursor += 1
    if cursor > alias_ws_start and line.starts_with_at(cursor, "as"):
        var name_pos = cursor + 2
        let name_ws_start = name_pos
        while name_pos < line.len and is_ruby_space(line.byte_at(name_pos)):
            name_pos += 1
        if name_pos > name_ws_start:
            match parse_identifier_at(line, name_pos):
                Option.some as parsed:
                    alias = parsed.value
                Option.none:
                    pass
    return Option[ImportMatch].some(value = ImportMatch(target = target, alias = alias))


function identify_word_boundary_before(text: str, index: ptr_uint) -> bool:
    if index == 0:
        return true
    return not is_word_byte(text.byte_at(index - 1))


function identify_word_boundary_after(text: str, index: ptr_uint) -> bool:
    if index >= text.len:
        return true
    return not is_word_byte(text.byte_at(index))


function match_marker_line(line: str) -> Option[str]:
    var index: ptr_uint = 0
    while index < line.len:
        let b = line.byte_at(index)
        let candidate_first = b == 84 or b == 70 or b == 88 or b == 72
        if candidate_first and identify_word_boundary_before(line, index):
            var word_index: ptr_uint = 0
            while word_index < MARKER_WORD_COUNT:
                let word = MARKER_WORDS[word_index]
                if line.starts_with_at(index, word):
                    let end_index = index + word.len
                    if identify_word_boundary_after(line, end_index):
                        return Option[str].some(value = word)
                word_index += 1
        index += 1
    return Option[str].none


function match_dotted_identifier(name: str) -> bool:
    if name.len == 0:
        return false
    let first = name.byte_at(0)
    if first < 97 or first > 122:
        return false
    var index: ptr_uint = 1
    while index < name.len:
        let b = name.byte_at(index)
        if not ((b >= 97 and b <= 122) or is_digit_byte(b) or b == 95):
            return false
        index += 1
    return true


function match_pascal_type(name: str) -> bool:
    if name.len == 0:
        return false
    let first = name.byte_at(0)
    if first < 65 or first > 90:
        return false
    var index: ptr_uint = 1
    while index < name.len:
        let b = name.byte_at(index)
        if not ((b >= 65 and b <= 90) or (b >= 97 and b <= 122) or is_digit_byte(b)):
            return false
        index += 1
    return true


function match_upper_snake(name: str) -> bool:
    if name.len == 0:
        return false
    let first = name.byte_at(0)
    if first < 65 or first > 90:
        return false
    var index: ptr_uint = 1
    while index < name.len:
        let b = name.byte_at(index)
        if not ((b >= 65 and b <= 90) or is_digit_byte(b) or b == 95):
            return false
        index += 1
    return true

# =============================================================================
#  SHA-1 (the standard library has SHA-256 only; the duplication fingerprints
#  stay SHA-1 so the committed baseline remains compatible)
# =============================================================================

function sha1_init(state: ref[Sha1State]) -> void:
    state.h0 = 0x67452301u
    state.h1 = 0xEFCDAB89u
    state.h2 = 0x98BADCFEu
    state.h3 = 0x10325476u
    state.h4 = 0xC3D2E1F0u
    state.buffered = 0
    state.total_bytes = 0ul


function rotl32(value: uint, bits: uint) -> uint:
    if bits == 0:
        return value
    return (value << bits) | (value >> (32u - bits))


function sha1_process_block(state: ref[Sha1State]) -> void:
    var w: array[uint, 80]
    var index: ptr_uint = 0
    while index < 16:
        let offset = index * 4
        let b0: uint = uint<-state.buffer[offset]
        let b1: uint = uint<-state.buffer[offset + 1]
        let b2: uint = uint<-state.buffer[offset + 2]
        let b3: uint = uint<-state.buffer[offset + 3]
        w[index] = (b0 << uint<-24) | (b1 << uint<-16) | (b2 << uint<-8) | b3
        index += 1
    index = 16
    while index < 80:
        w[index] = rotl32(
            w[index - 3] ^ w[index - 8] ^ w[index - 14] ^ w[index - 16],
            1u,
        )
        index += 1

    var a = state.h0
    var b = state.h1
    var c = state.h2
    var d = state.h3
    var e = state.h4
    index = 0
    while index < 80:
        var f: uint
        var k: uint
        if index < 20:
            f = (b & c) | ((~b) & d)
            k = 0x5A827999u
        else if index < 40:
            f = b ^ c ^ d
            k = 0x6ED9EBA1u
        else if index < 60:
            f = (b & c) | (b & d) | (c & d)
            k = 0x8F1BBCDCu
        else:
            f = b ^ c ^ d
            k = 0xCA62C1D6u
        let temp: uint = rotl32(a, 5u) + f + e + k + w[index]
        e = d
        d = c
        c = rotl32(b, 30u)
        b = a
        a = temp
        index += 1

    state.h0 += a
    state.h1 += b
    state.h2 += c
    state.h3 += d
    state.h4 += e


function sha1_update_str(state: ref[Sha1State], data: str) -> void:
    var offset: ptr_uint = 0
    while offset < data.len:
        let space = 64 - state.buffered
        var take = data.len - offset
        if take > space:
            take = space
        var index: ptr_uint = 0
        while index < take:
            state.buffer[state.buffered + index] = data.byte_at(offset + index)
            index += 1
        state.buffered += take
        state.total_bytes += ulong<-take
        offset += take
        if state.buffered == 64:
            sha1_process_block(state)
            state.buffered = 0


function sha1_final(state: ref[Sha1State]) -> void:
    let total_bits: ulong = state.total_bytes * 8ul
    state.buffer[state.buffered] = 128
    state.buffered += 1
    if state.buffered > 56:
        var fill = state.buffered
        while fill < 64:
            state.buffer[fill] = 0
            fill += 1
        sha1_process_block(state)
        state.buffered = 0
    var fill = state.buffered
    while fill < 56:
        state.buffer[fill] = 0
        fill += 1
    var byte_index: ptr_uint = 0
    while byte_index < 8:
        let shift: ulong = ulong<-((7 - byte_index) * 8)
        state.buffer[56 + byte_index] = ubyte<-((total_bits >> shift) & 255ul)
        byte_index += 1
    sha1_process_block(state)
    state.buffered = 0


function hex_digit_byte(nibble: ubyte) -> ubyte:
    if nibble < 10:
        return 48 + nibble
    return 87 + nibble


function append_hex_word(output: ref[string.String], value: uint) -> void:
    var remaining: ptr_uint = 8
    while remaining > 0:
        remaining -= 1
        let shift = uint<-(remaining * 4)
        let nibble = ubyte<-((value >> shift) & 0xFu)
        output.push_byte(hex_digit_byte(nibble))


function sha1_append_hex(state: ref[Sha1State], output: ref[string.String]) -> void:
    output.clear()
    append_hex_word(output, state.h0)
    append_hex_word(output, state.h1)
    append_hex_word(output, state.h2)
    append_hex_word(output, state.h3)
    append_hex_word(output, state.h4)

# =============================================================================
#  Duplication line normalization (string/number/space scrubbing)
# =============================================================================

function string_literal_end(text_value: str, start: ptr_uint) -> Option[ptr_uint]:
    var index = start + 1
    while index < text_value.len:
        let b = text_value.byte_at(index)
        if b == 92:
            if index + 1 >= text_value.len:
                return Option[ptr_uint].none
            index += 2
        else if b == 34:
            return Option[ptr_uint].some(value = index + 1)
        else:
            index += 1
    return Option[ptr_uint].none


function normalize_line_append(
    line: str,
    output: ref[string.String],
    scratch: ref[string.String],
) -> Option[LineSpan]:
    let trimmed = trim_both(line)
    if trimmed.len == 0 or trimmed.byte_at(0) == 35:
        return Option[LineSpan].none

    scratch.clear()
    var index: ptr_uint = 0
    while index < trimmed.len:
        let b = trimmed.byte_at(index)
        if b == 34:
            match string_literal_end(trimmed, index):
                Option.some as end_payload:
                    scratch.append("\"S\"")
                    index = end_payload.value
                    continue
                Option.none:
                    pass
        scratch.push_byte(b)
        index += 1

    let start_len = output.len()
    let stage_one = scratch.as_str()
    index = 0
    while index < stage_one.len:
        let b = stage_one.byte_at(index)
        if is_digit_byte(b) and identify_word_boundary_before(stage_one, index):
            var digit_end = index + 1
            while digit_end < stage_one.len and is_digit_byte(stage_one.byte_at(digit_end)):
                digit_end += 1
            var matched = false
            var chosen = digit_end
            if (
                digit_end + 1 < stage_one.len
                and stage_one.byte_at(digit_end) == 46
                and is_digit_byte(stage_one.byte_at(digit_end + 1))
            ):
                var fraction_end = digit_end + 2
                while fraction_end < stage_one.len and is_digit_byte(stage_one.byte_at(fraction_end)):
                    fraction_end += 1
                if identify_word_boundary_after(stage_one, fraction_end):
                    matched = true
                    chosen = fraction_end
            if not matched and identify_word_boundary_after(stage_one, digit_end):
                matched = true
                chosen = digit_end
            if matched:
                output.push_byte(78)
                index = chosen
                continue
        if is_ruby_space(b):
            output.push_byte(32)
            var next_index = index + 1
            while next_index < stage_one.len and is_ruby_space(stage_one.byte_at(next_index)):
                next_index += 1
            index = next_index
            continue
        output.push_byte(b)
        index += 1

    let end_len = output.len()
    return Option[LineSpan].some(value = LineSpan(start = start_len, len = end_len - start_len))

# =============================================================================
#  Imports, declarations, functions
# =============================================================================

function collect_imports(entry: FileEntry) -> vec.Vec[ImportEntry]:
    var imports = vec.Vec[ImportEntry].create()
    var index: ptr_uint = 0
    while index < entry.lines.len():
        let line = line_at(entry, index)
        match match_import_line(line):
            Option.some as matched:
                imports.push(ImportEntry(
                    target = matched.value.target,
                    alias = matched.value.alias,
                    line = index + 1,
                ))
            Option.none:
                pass
        index += 1
    return imports


function classify_declaration_line(line: str) -> Option[LineMatch]:
    match match_function_line(line):
        Option.some as matched:
            return Option[LineMatch].some(value = matched.value)
        Option.none:
            pass
    match match_type_line(line):
        Option.some as matched:
            return Option[LineMatch].some(value = matched.value)
        Option.none:
            pass
    match match_event_line(line):
        Option.some as matched:
            return Option[LineMatch].some(value = matched.value)
        Option.none:
            pass
    return match_const_line(line)


function collect_declarations(entry: FileEntry) -> vec.Vec[RawDecl]:
    var declarations = vec.Vec[RawDecl].create()
    var index: ptr_uint = 0
    while index < entry.lines.len():
        let line = line_at(entry, index)
        match classify_declaration_line(line):
            Option.some as matched:
                let declaration = matched.value
                declarations.push(RawDecl(
                    kind = declaration.kind,
                    name = declaration.name,
                    line = index + 1,
                ))
            Option.none:
                pass
        index += 1
    return declarations


function text_ends_with_colon(value: str) -> bool:
    if value.len == 0:
        return false
    return value.byte_at(value.len - 1) == 58


function function_end(entry: FileEntry, start_index: ptr_uint, indent: ptr_uint) -> ptr_uint:
    var last = start_index
    var index = start_index + 1
    let start_line = line_at(entry, start_index)
    if not text_ends_with_colon(trim_right(start_line)):
        while index < entry.lines.len():
            let raw = line_at(entry, index)
            let stripped = trim_both(raw)
            if text_ends_with_colon(stripped):
                last = index
                break
            let current_indent = leading_indent_len(raw)
            if (
                stripped.len != 0
                and not stripped.starts_with("#")
                and current_indent <= indent
                and not stripped.starts_with(")")
            ):
                return start_index + 1
            index += 1
        if last == start_index:
            return start_index + 1
    index = last + 1
    while index < entry.lines.len():
        let raw = line_at(entry, index)
        let stripped = trim_both(raw)
        if stripped.len == 0 or stripped.starts_with("#"):
            index += 1
            continue
        let current_indent = leading_indent_len(raw)
        if current_indent <= indent:
            break
        last = index
        index += 1
    return last + 1


function collect_functions(entry: FileEntry) -> vec.Vec[FunctionInfo]:
    var functions = vec.Vec[FunctionInfo].create()
    var index: ptr_uint = 0
    while index < entry.lines.len():
        let line = line_at(entry, index)
        match match_function_line(line):
            Option.some as matched:
                let function_line = matched.value
                let end_line = function_end(entry, index, function_line.indent)
                functions.push(FunctionInfo(
                    name = function_line.name,
                    line = index + 1,
                    indent = function_line.indent,
                    end_line = end_line,
                ))
            Option.none:
                pass
        index += 1
    return functions

# =============================================================================
#  Comparators for the sorted report views
# =============================================================================

function compare_owned_strings(left: ptr[string.String], right: ptr[string.String]) -> int:
    unsafe:
        return read(left).as_str().compare(read(right).as_str())


function compare_str_ptrs(left: ptr[str], right: ptr[str]) -> int:
    unsafe:
        return read(left).compare(read(right))


function compare_alias_entry(left: ptr[AliasEntry], right: ptr[AliasEntry]) -> int:
    unsafe:
        return read(left).target.compare(read(right).target)


function compare_rank_entry(left: ptr[RankEntry], right: ptr[RankEntry]) -> int:
    unsafe:
        return read(left).area.compare(read(right).area)


function compare_violation(left: ptr[Violation], right: ptr[Violation]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    let path_cmp = l.path.compare(r.path)
    if path_cmp != 0:
        return path_cmp
    if l.line < r.line:
        return -1
    if l.line > r.line:
        return 1
    return l.name.compare(r.name)


function compare_declaration(left: ptr[Declaration], right: ptr[Declaration]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    let path_cmp = l.path.compare(r.path)
    if path_cmp != 0:
        return path_cmp
    if l.line < r.line:
        return -1
    if l.line > r.line:
        return 1
    return l.name.compare(r.name)


function compare_marker(left: ptr[Marker], right: ptr[Marker]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    let path_cmp = l.path.as_str().compare(r.path.as_str())
    if path_cmp != 0:
        return path_cmp
    if l.line < r.line:
        return -1
    if l.line > r.line:
        return 1
    return l.marker.compare(r.marker)


function compare_occurrence(left: ptr[Occurrence], right: ptr[Occurrence]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    let path_cmp = l.path.compare(r.path)
    if path_cmp != 0:
        return path_cmp
    if l.line < r.line:
        return -1
    if l.line > r.line:
        return 1
    return 0


function compare_cluster(left: ptr[Cluster], right: ptr[Cluster]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    let left_count = l.occurrences.len()
    let right_count = r.occurrences.len()
    if left_count > right_count:
        return -1
    if left_count < right_count:
        return 1
    let path_cmp = l.first.path.compare(r.first.path)
    if path_cmp != 0:
        return path_cmp
    if l.first.line < r.first.line:
        return -1
    if l.first.line > r.first.line:
        return 1
    return 0


function compare_function_size(left: ptr[FunctionSize], right: ptr[FunctionSize]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    if l.length > r.length:
        return -1
    if l.length < r.length:
        return 1
    let path_cmp = l.path.compare(r.path)
    if path_cmp != 0:
        return path_cmp
    if l.line < r.line:
        return -1
    if l.line > r.line:
        return 1
    return 0


function compare_largest_file(left: ptr[LargestFile], right: ptr[LargestFile]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    if l.stats.code > r.stats.code:
        return -1
    if l.stats.code < r.stats.code:
        return 1
    return l.path.compare(r.path)


function compare_size_file(left: ptr[SizeFile], right: ptr[SizeFile]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    return l.path.compare(r.path)


function vec_str_contains(values: vec.Vec[str], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).equal(needle):
            return true
        index += 1
    return false


function lookup_layer_rank(area: str) -> Option[int]:
    var index: ptr_uint = 0
    while index < LAYER_RANK_COUNT:
        let entry = LAYER_RANKS[index]
        if entry.area.equal(area):
            return Option[int].some(value = entry.rank)
        index += 1
    return Option[int].none


function allowed_upward(edge: str) -> bool:
    let _ = edge
    return false


function naming_expected_for(kind: str) -> str:
    if kind.equal("function"):
        return "function name snake_case"
    if kind.equal("const"):
        return "const name UPPER_SNAKE"
    if kind.equal("event"):
        return "event name PascalCase"
    if kind.equal("struct"):
        return "struct name PascalCase"
    if kind.equal("enum"):
        return "enum name PascalCase"
    if kind.equal("variant"):
        return "variant name PascalCase"
    if kind.equal("type"):
        return "type name PascalCase"
    if kind.equal("interface"):
        return "interface name PascalCase"
    return ""


function naming_matches(kind: str, name: str) -> bool:
    if kind.equal("function") or kind.equal("event"):
        return match_dotted_identifier(name)
    if (
        kind.equal("struct")
        or kind.equal("enum")
        or kind.equal("variant")
        or kind.equal("type")
        or kind.equal("interface")
    ):
        return match_pascal_type(name)
    if kind.equal("const"):
        return match_upper_snake(name)
    return true


function word_count(counts: ref[map_mod.Map[str, ptr_uint]], word: str) -> ptr_uint:
    let slot = counts.get(word) else:
        return 0
    unsafe:
        return read(slot)


function count_words_in_text(counts: ref[map_mod.Map[str, ptr_uint]], text_value: str) -> void:
    var line_start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text_value.len:
        let at_end = index == text_value.len
        let newline = not at_end and text_value.byte_at(index) == 10
        if at_end or newline:
            let line = text_value.slice(line_start, index - line_start)
            let stripped = trim_both(line)
            if stripped.len == 0 or stripped.byte_at(0) != 35:
                var position: ptr_uint = 0
                while position < line.len:
                    if is_ident_start(line.byte_at(position)):
                        let word_start = position
                        position += 1
                        while position < line.len and is_ident_continue(line.byte_at(position)):
                            position += 1
                        let word = line.slice(word_start, position - word_start)
                        let slot = counts.get_or_insert(word, 0)
                        unsafe:
                            read(slot) += 1
                    else:
                        position += 1
            if at_end:
                break
            line_start = index + 1
        index += 1


function is_excluded_marker_path(relative: str) -> bool:
    var index: ptr_uint = 0
    while index < 1:
        if relative.equal(EXCLUDED_MARKER_PATHS[index]):
            return true
        index += 1
    return false


function line_key_hash(path: str, function_name: str, line: ptr_uint) -> uint:
    let fnv_offset: uint = 0x811C9DC5u
    let prime: uint = 0x01000193u
    var hash: uint = fnv_offset
    var index: ptr_uint = 0
    while index < path.len:
        hash = (hash ^ uint<-path.byte_at(index)) * prime
        index += 1
    hash = (hash ^ uint<-0u) * prime
    index = 0
    while index < function_name.len:
        hash = (hash ^ uint<-function_name.byte_at(index)) * prime
        index += 1
    var remaining: ptr_uint = line
    var byte_index: ptr_uint = 0
    while byte_index < 8:
        let byte_value = ubyte<-(remaining & 255)
        hash = (hash ^ uint<-byte_value) * prime
        remaining = remaining >> 8
        byte_index += 1
    return hash


function make_line_key_slots(capacity: ptr_uint) -> vec.Vec[LineKeySlot]:
    var slots = vec.Vec[LineKeySlot].with_capacity(capacity)
    var index: ptr_uint = 0
    while index < capacity:
        slots.push(LineKeySlot(
            used = false,
            hash = 0,
            path = "",
            function_name = "",
            line = 0,
        ))
        index += 1
    return slots


function line_key_place(
    slots: ref[vec.Vec[LineKeySlot]],
    capacity: ptr_uint,
    hash: uint,
    path: str,
    function_name: str,
    line: ptr_uint,
) -> bool:
    let mask = capacity - 1
    var slot_index = ptr_uint<-(hash & uint<-mask)
    while true:
        let slot_ptr = slots.get(slot_index) else:
            return false
        let slot = unsafe: read(slot_ptr)
        if not slot.used:
            unsafe:
                read(slot_ptr).used = true
                read(slot_ptr).hash = hash
                read(slot_ptr).path = path
                read(slot_ptr).function_name = function_name
                read(slot_ptr).line = line
            return true
        if (
            slot.hash == hash
            and slot.line == line
            and slot.path.equal(path)
            and slot.function_name.equal(function_name)
        ):
            return false
        slot_index = (slot_index + 1) & mask


function make_line_key_set() -> LineKeySet:
    let capacity: ptr_uint = 1024
    return LineKeySet(slots = make_line_key_slots(capacity), count = 0, capacity = capacity)


function grow_line_key_set(set: ref[LineKeySet]) -> void:
    let old_capacity = set.capacity
    let new_capacity = old_capacity * 2
    var new_slots = make_line_key_slots(new_capacity)
    var old_slots = set.slots
    var index: ptr_uint = 0
    while index < old_capacity:
        let slot_ptr = old_slots.get(index) else:
            break
        let slot = unsafe: read(slot_ptr)
        if slot.used:
            let inserted = line_key_place(
                ref_of(new_slots),
                new_capacity,
                slot.hash,
                slot.path,
                slot.function_name,
                slot.line,
            )
            if not inserted:
                fatal(c"refactor_guard: line key rehash failed")
        index += 1
    old_slots.release()
    set.slots = new_slots
    set.capacity = new_capacity


function line_key_insert(set: ref[LineKeySet], path: str, function_name: str, line: ptr_uint) -> bool:
    if set.count + 1 > (set.capacity * 3) / 4:
        grow_line_key_set(set)
    let hash = line_key_hash(path, function_name, line)
    let inserted = line_key_place(ref_of(set.slots), set.capacity, hash, path, function_name, line)
    if inserted:
        set.count += 1
    return inserted


function format_violation_owned(violation: Violation) -> string.String:
    var output = string.String.create()
    output.append(violation.path)
    output.append(":")
    append_uint_text(ref_of(output), violation.line)
    output.append(":")
    output.append(violation.name)
    output.append(":")
    output.append(violation.expected)
    return output


function format_declaration_owned(declaration: Declaration) -> string.String:
    var output = string.String.create()
    output.append(declaration.path)
    output.append(":")
    append_uint_text(ref_of(output), declaration.line)
    output.append(":")
    output.append(declaration.kind)
    output.append(":")
    output.append(declaration.name)
    return output


function format_marker_owned(marker: Marker) -> string.String:
    var output = string.String.create()
    output.append(marker.path.as_str())
    output.append(":")
    append_uint_text(ref_of(output), marker.line)
    output.append(":")
    output.append(marker.marker)
    return output


function format_violations_list(violations: vec.Vec[Violation]) -> vec.Vec[string.String]:
    var output = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < violations.len():
        let item = violations.get(index) else:
            break
        output.push(format_violation_owned(unsafe: read(item)))
        index += 1
    return output


function format_declarations_list(declarations: vec.Vec[Declaration]) -> vec.Vec[string.String]:
    var output = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < declarations.len():
        let item = declarations.get(index) else:
            break
        output.push(format_declaration_owned(unsafe: read(item)))
        index += 1
    return output


function format_markers_list(markers: vec.Vec[Marker]) -> vec.Vec[string.String]:
    var output = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < markers.len():
        let item = markers.get(index) else:
            break
        output.push(format_marker_owned(unsafe: read(item)))
        index += 1
    return output


extending Guard:
    public function layer_report() -> LayerReport:
        var edges = vec.Vec[string.String].create()
        var violations = vec.Vec[string.String].create()

        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)

            var source_rank: int = 0
            var has_source_rank = false
            match lookup_layer_rank(entry.area):
                Option.some as rank_payload:
                    has_source_rank = true
                    source_rank = rank_payload.value
                Option.none:
                    pass
            if not has_source_rank:
                var message = string.String.create()
                message.append(entry.relative)
                message.append(": unclassified module area '")
                message.append(entry.area)
                message.append("'")
                violations.push(message)
                entry_index += 1
                continue

            var imports = collect_imports(entry)
            var seen_targets = vec.Vec[str].create()
            var import_index: ptr_uint = 0
            while import_index < imports.len():
                let import_item = imports.get(import_index) else:
                    break
                let use = unsafe: read(import_item)
                if vec_str_contains(seen_targets, use.target):
                    import_index += 1
                    continue
                seen_targets.push(use.target)

                let target = use.target
                let target_area = first_dot_segment(target)
                var target_rank: int = 0
                var has_target_rank = false
                match lookup_layer_rank(target_area):
                    Option.some as target_payload:
                        has_target_rank = true
                        target_rank = target_payload.value
                    Option.none:
                        pass
                if not has_target_rank:
                    var message = string.String.create()
                    message.append(entry.relative)
                    message.append(": unclassified import target '")
                    message.append(target)
                    message.append("'")
                    violations.push(message)
                    import_index += 1
                    continue

                var edge = string.String.create()
                edge.append(entry.area)
                edge.append(" -> ")
                edge.append(target_area)
                edges.push(edge)

                if target_rank > source_rank:
                    var is_allowed = false
                    if allowed_upward(edge.as_str()):
                        is_allowed = true
                    if not is_allowed:
                        var message = string.String.create()
                        message.append(entry.relative)
                        message.append(":")
                        append_uint_text(ref_of(message), use.line)
                        message.append(": upward layer edge ")
                        message.append(entry.area)
                        message.append(" -> ")
                        message.append(target_area)
                        message.append(" (")
                        message.append(entry.area)
                        message.append(" rank ")
                        append_int_text(ref_of(message), source_rank)
                        message.append(" -> ")
                        message.append(target_area)
                        message.append(" rank ")
                        append_int_text(ref_of(message), target_rank)
                        message.append(")")
                        violations.push(message)
                import_index += 1
            imports.release()
            seen_targets.release()
            entry_index += 1

        var empty_exceptions = vec.Vec[string.String].create()
        return LayerReport(
            edges = sorted_unique_owned(ref_of(edges)),
            violations = sorted_unique_owned(ref_of(violations)),
            exceptions = empty_exceptions,
        )

    public function naming_violations() -> vec.Vec[Violation]:
        var violations = vec.Vec[Violation].create()

        var file_index: ptr_uint = 0
        while file_index < this.entries.len():
            let entry_ptr = this.entries.get(file_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            let name = strip_mt_suffix(base_name(entry.path_view))
            if not match_dotted_identifier(name):
                violations.push(Violation(
                    path = entry.relative,
                    line = 0,
                    name = name,
                    expected = "file name snake_case",
                ))
            file_index += 1

        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            var declarations = collect_declarations(entry)
            var declaration_index: ptr_uint = 0
            while declaration_index < declarations.len():
                let item = declarations.get(declaration_index) else:
                    break
                let declaration = unsafe: read(item)
                let expected = naming_expected_for(declaration.kind)
                if expected.len > 0 and not naming_matches(declaration.kind, declaration.name):
                    violations.push(Violation(
                        path = entry.relative,
                        line = declaration.line,
                        name = declaration.name,
                        expected = expected,
                    ))
                declaration_index += 1
            declarations.release()
            entry_index += 1

        violations.sort_by(compare_violation)
        return violations

    public function vocabulary_violations() -> vec.Vec[Violation]:
        var violations = vec.Vec[Violation].create()
        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            var declarations = collect_declarations(entry)
            var declaration_index: ptr_uint = 0
            while declaration_index < declarations.len():
                let item = declarations.get(declaration_index) else:
                    break
                let declaration = unsafe: read(item)
                if declaration.kind.equal("function"):
                    let name = declaration.name
                    if name.starts_with("new_"):
                        violations.push(Violation(
                            path = entry.relative,
                            line = declaration.line,
                            name = name,
                            expected = "retired prefix new_ (use create_ (or alloc_))",
                        ))
                    else if name.starts_with("lookup_"):
                        violations.push(Violation(
                            path = entry.relative,
                            line = declaration.line,
                            name = name,
                            expected = "retired prefix lookup_ (use find_ (or resolve_))",
                        ))
                    else if name.ends_with("_declaration"):
                        violations.push(Violation(
                            path = entry.relative,
                            line = declaration.line,
                            name = name,
                            expected = "retired suffix _declaration (use _decl)",
                        ))
                    else if name.ends_with("_expression"):
                        violations.push(Violation(
                            path = entry.relative,
                            line = declaration.line,
                            name = name,
                            expected = "retired suffix _expression (use _expr)",
                        ))
                declaration_index += 1
            declarations.release()
            entry_index += 1
        violations.sort_by(compare_violation)
        return violations

    public function test_report() -> TestReport:
        var projects = collect_recursive_paths(this.root_text, "projects/mtc/test", ".mt", true)
        var test_mt = collect_recursive_paths(this.root_text, "test/mt", ".mt", true)
        let report = TestReport(projects = projects.len(), test_mt = test_mt.len())
        release_owned_texts(ref_of(projects))
        release_owned_texts(ref_of(test_mt))
        return report

    public function alias_report() -> AliasReport:
        var uses = vec.Vec[ImportUse].create()
        var violations = vec.Vec[string.String].create()

        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            var imports = collect_imports(entry)

            var import_index: ptr_uint = 0
            while import_index < imports.len():
                let item = imports.get(import_index) else:
                    break
                let use = unsafe: read(item)

                var appeared_before = false
                var last_line: ptr_uint = 0
                var scan_index: ptr_uint = 0
                while scan_index < import_index:
                    let previous = imports.get(scan_index) else:
                        break
                    if unsafe: read(previous).target.equal(use.target):
                        appeared_before = true
                        break
                    scan_index += 1
                if not appeared_before:
                    var count: ptr_uint = 0
                    scan_index = import_index
                    while scan_index < imports.len():
                        let current = imports.get(scan_index) else:
                            break
                        let current_use = unsafe: read(current)
                        if current_use.target.equal(use.target):
                            count += 1
                            last_line = current_use.line
                        scan_index += 1
                    if count >= 2:
                        var message = string.String.create()
                        message.append(entry.relative)
                        message.append(":")
                        append_uint_text(ref_of(message), last_line)
                        message.append(": duplicate import of ")
                        message.append(use.target)
                        violations.push(message)

                appeared_before = false
                scan_index = 0
                while scan_index < import_index:
                    let previous = imports.get(scan_index) else:
                        break
                    if unsafe: read(previous).alias.equal(use.alias):
                        appeared_before = true
                        break
                    scan_index += 1
                if not appeared_before:
                    var targets = vec.Vec[str].create()
                    last_line = 0
                    scan_index = import_index
                    while scan_index < imports.len():
                        let current = imports.get(scan_index) else:
                            break
                        let current_use = unsafe: read(current)
                        if current_use.alias.equal(use.alias):
                            last_line = current_use.line
                            if not vec_str_contains(targets, current_use.target):
                                targets.push(current_use.target)
                        scan_index += 1
                    if targets.len() >= 2:
                        var message = string.String.create()
                        message.append(entry.relative)
                        message.append(":")
                        append_uint_text(ref_of(message), last_line)
                        message.append(": alias ")
                        message.append(use.alias)
                        message.append(" used for ")
                        append_str_list(ref_of(message), targets, ", ")
                        violations.push(message)
                    targets.release()
                import_index += 1

            import_index = 0
            while import_index < imports.len():
                let item = imports.get(import_index) else:
                    break
                let use = unsafe: read(item)
                uses.push(ImportUse(
                    target = use.target,
                    alias = use.alias,
                    path = entry.relative,
                    line = use.line,
                ))
                import_index += 1
            imports.release()
            entry_index += 1

        var targets = vec.Vec[str].create()
        var use_index: ptr_uint = 0
        while use_index < uses.len():
            let item = uses.get(use_index) else:
                break
            let use = unsafe: read(item)
            if not vec_str_contains(targets, use.target):
                targets.push(use.target)
            use_index += 1

        var canon = vec.Vec[AliasEntry].create()
        var target_index: ptr_uint = 0
        while target_index < targets.len():
            let target_ptr = targets.get(target_index) else:
                break
            let target = unsafe: read(target_ptr)

            var alias_forms = vec.Vec[AliasForm].create()
            use_index = 0
            while use_index < uses.len():
                let item = uses.get(use_index) else:
                    break
                let use = unsafe: read(item)
                if use.target.equal(target):
                    var found = false
                    var form_index: ptr_uint = 0
                    while form_index < alias_forms.len():
                        let form_ptr = alias_forms.get(form_index) else:
                            break
                        unsafe:
                            if read(form_ptr).alias.equal(use.alias):
                                read(form_ptr).count += 1
                                found = true
                                break
                        form_index += 1
                    if not found:
                        alias_forms.push(AliasForm(alias = use.alias, count = 1))
                use_index += 1

            var max_count: ptr_uint = 0
            var form_index: ptr_uint = 0
            while form_index < alias_forms.len():
                let form_ptr = alias_forms.get(form_index) else:
                    break
                let form = unsafe: read(form_ptr)
                if form.count > max_count:
                    max_count = form.count
                form_index += 1

            var winners = vec.Vec[str].create()
            form_index = 0
            while form_index < alias_forms.len():
                let form_ptr = alias_forms.get(form_index) else:
                    break
                let form = unsafe: read(form_ptr)
                if form.count == max_count:
                    winners.push(form.alias)
                form_index += 1
            winners.sort_by(compare_str_ptrs)

            var canonical = target
            if winners.len() > 0:
                let best_ptr = winners.get(0) else:
                    break
                canonical = unsafe: read(best_ptr)
            var is_override = false
            if target.equal("packages.source"):
                canonical = "pkg_source"
                is_override = true
            else if winners.len() > 0:
                var best_length = utf8_length(canonical)
                var winner_index: ptr_uint = 1
                while winner_index < winners.len():
                    let winner_ptr = winners.get(winner_index) else:
                        break
                    let winner = unsafe: read(winner_ptr)
                    let winner_length = utf8_length(winner)
                    let comparison = winner.compare(canonical)
                    if winner_length > best_length or (winner_length == best_length and comparison > 0):
                        canonical = winner
                        best_length = winner_length
                    winner_index += 1

            canon.push(AliasEntry(target = target, alias = canonical))

            if winners.len() > 1 and not is_override:
                var message = string.String.create()
                message.append(target)
                message.append(": ambiguous alias ")
                append_str_list(ref_of(message), winners, " / ")
                violations.push(message)

            form_index = 0
            while form_index < alias_forms.len():
                let form_ptr = alias_forms.get(form_index) else:
                    break
                let form = unsafe: read(form_ptr)
                if not form.alias.equal(canonical):
                    use_index = 0
                    while use_index < uses.len():
                        let item = uses.get(use_index) else:
                            break
                        let use = unsafe: read(item)
                        if use.target.equal(target) and use.alias.equal(form.alias):
                            var message = string.String.create()
                            message.append(use.path)
                            message.append(":")
                            append_uint_text(ref_of(message), use.line)
                            message.append(": ")
                            message.append(target)
                            message.append(" as ")
                            message.append(form.alias)
                            message.append(" (canonical ")
                            message.append(canonical)
                            message.append(")")
                            violations.push(message)
                        use_index += 1
                form_index += 1
            alias_forms.release()
            winners.release()
            target_index += 1

        targets.release()
        uses.release()
        canon.sort_by(compare_alias_entry)
        return AliasReport(
            canon = canon,
            violations = sorted_unique_owned(ref_of(violations)),
        )

    public function dead_exports() -> DeadExports:
        var source_counts = map_mod.Map[str, ptr_uint].create()
        source_counts.reserve(16384)
        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            count_words_in_text(ref_of(source_counts), entry.text)
            entry_index += 1

        var test_paths = collect_test_paths(this.root_text)
        var test_contents = vec.Vec[string.String].create()
        var path_index: ptr_uint = 0
        while path_index < test_paths.len():
            let item = test_paths.get(path_index) else:
                break
            let path_s = unsafe: read(item).as_str()
            test_contents.push(read_text_or_fail(path_s))
            path_index += 1
        release_owned_texts(ref_of(test_paths))

        var test_counts = map_mod.Map[str, ptr_uint].create()
        test_counts.reserve(8192)
        var content_index: ptr_uint = 0
        while content_index < test_contents.len():
            let item = test_contents.get(content_index) else:
                break
            let content_text = unsafe: read(item).as_str()
            count_words_in_text(ref_of(test_counts), content_text)
            content_index += 1

        var declarations = vec.Vec[Declaration].create()
        entry_index = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            var line_index: ptr_uint = 0
            while line_index < entry.lines.len():
                let line = line_at(entry, line_index)
                match match_public_decl_line(line):
                    Option.some as matched:
                        let declaration_line = matched.value
                        declarations.push(Declaration(
                            path = entry.relative,
                            module_name = entry.area,
                            kind = declaration_line.kind,
                            name = declaration_line.name,
                            line = line_index + 1,
                        ))
                    Option.none:
                        pass
                line_index += 1
            entry_index += 1

        var unused = vec.Vec[Declaration].create()
        var test_only = vec.Vec[Declaration].create()
        var declaration_index: ptr_uint = 0
        while declaration_index < declarations.len():
            let item = declarations.get(declaration_index) else:
                break
            let declaration = unsafe: read(item)
            if declaration.name.equal("main"):
                declaration_index += 1
                continue
            let total_source = word_count(ref_of(source_counts), declaration.name)
            var source_references: ptr_uint = 0
            if total_source > 0:
                source_references = total_source - 1
            let test_references = word_count(ref_of(test_counts), declaration.name)
            if source_references == 0:
                if test_references > 0:
                    test_only.push(declaration)
                else:
                    unused.push(declaration)
            declaration_index += 1

        unused.sort_by(compare_declaration)
        test_only.sort_by(compare_declaration)
        declarations.release()
        source_counts.release()
        test_counts.release()
        release_owned_texts(ref_of(test_contents))
        return DeadExports(unused = unused, test_only = test_only)

    public function duplication_report() -> DuplicationReport:
        let none_index: ptr_uint = heap.ptr_uint_max
        var total_functions: ptr_uint = 0
        var records = vec.Vec[DigestRecord].create()
        var occurrences = vec.Vec[WindowOccurrence].create()
        var table = map_mod.Map[str, ptr_uint].create()
        table.reserve(65536)
        var norm_buffer = string.String.create()
        var scratch = string.String.create()
        var spans = vec.Vec[LineSpan].create()
        var hash_state: Sha1State
        var digest_scratch = string.String.create()

        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            var functions = collect_functions(entry)
            var function_index: ptr_uint = 0
            while function_index < functions.len():
                let function_ptr = functions.get(function_index) else:
                    break
                let fn_info = unsafe: read(function_ptr)
                total_functions += 1

                norm_buffer.clear()
                spans.clear()
                var line_index = fn_info.line
                while line_index < fn_info.end_line:
                    let line = line_at(entry, line_index)
                    match normalize_line_append(line, ref_of(norm_buffer), ref_of(scratch)):
                        Option.some as span_payload:
                            spans.push(span_payload.value)
                        Option.none:
                            pass
                    line_index += 1

                if spans.len() >= this.window:
                    let normalized_text = norm_buffer.as_str()
                    var offset: ptr_uint = 0
                    while offset <= spans.len() - this.window:
                        sha1_init(ref_of(hash_state))
                        var window_index: ptr_uint = 0
                        while window_index < this.window:
                            if window_index > 0:
                                sha1_update_str(ref_of(hash_state), "\n")
                            let span_ptr = spans.get(offset + window_index) else:
                                break
                            let span = unsafe: read(span_ptr)
                            sha1_update_str(
                                ref_of(hash_state),
                                normalized_text.slice(span.start, span.len),
                            )
                            window_index += 1
                        sha1_final(ref_of(hash_state))
                        sha1_append_hex(ref_of(hash_state), ref_of(digest_scratch))
                        let key = digest_scratch.as_str()
                        var record_index: ptr_uint = 0
                        let existing = table.get(key)
                        if existing == null:
                            var owned_digest = string.String.from_str(key)
                            let digest_view = owned_digest.as_str()
                            record_index = records.len()
                            records.push(DigestRecord(digest = owned_digest, head = none_index))
                            table.set(digest_view, record_index)
                        else:
                            record_index = unsafe: read(existing)

                        let record_ptr = records.get(record_index) else:
                            break
                        let old_head = unsafe: read(record_ptr).head
                        let occurrence_index = occurrences.len()
                        occurrences.push(WindowOccurrence(
                            path = entry.relative,
                            function_name = fn_info.name,
                            line = fn_info.line + offset,
                            next = old_head,
                        ))
                        unsafe:
                            read(record_ptr).head = occurrence_index
                        offset += 1
                function_index += 1
            functions.release()
            entry_index += 1

        var clusters = vec.Vec[Cluster].create()
        var line_keys = make_line_key_set()
        var record_index: ptr_uint = 0
        while record_index < records.len():
            let record_ptr = records.get(record_index) else:
                break
            let record = unsafe: read(record_ptr)
            var occurrence_list = vec.Vec[Occurrence].create()
            var head = record.head
            while head != none_index:
                let occurrence_ptr = occurrences.get(head) else:
                    break
                let occurrence = unsafe: read(occurrence_ptr)
                occurrence_list.push(Occurrence(
                    path = occurrence.path,
                    function_name = occurrence.function_name,
                    line = occurrence.line,
                ))
                head = occurrence.next

            var pairs = vec.Vec[OccurrencePair].create()
            var list_index: ptr_uint = 0
            while list_index < occurrence_list.len():
                let item = occurrence_list.get(list_index) else:
                    break
                let occurrence = unsafe: read(item)
                var found = false
                var pair_index: ptr_uint = 0
                while pair_index < pairs.len():
                    let pair_ptr = pairs.get(pair_index) else:
                        break
                    let pair = unsafe: read(pair_ptr)
                    if pair.path.equal(occurrence.path) and pair.function_name.equal(occurrence.function_name):
                        found = true
                        break
                    pair_index += 1
                if not found:
                    pairs.push(OccurrencePair(
                        path = occurrence.path,
                        function_name = occurrence.function_name,
                    ))
                list_index += 1
            let duplicated = pairs.len() > 1
            pairs.release()

            if duplicated:
                list_index = 0
                while list_index < occurrence_list.len():
                    let item = occurrence_list.get(list_index) else:
                        break
                    let occurrence = unsafe: read(item)
                    var window_offset: ptr_uint = 0
                    while window_offset < this.window:
                        let _ = line_key_insert(
                            ref_of(line_keys),
                            occurrence.path,
                            occurrence.function_name,
                            occurrence.line + window_offset,
                        )
                        window_offset += 1
                    list_index += 1
                occurrence_list.sort_by(compare_occurrence)
                let first_ptr = occurrence_list.get(0) else:
                    occurrence_list.release()
                    record_index += 1
                    continue
                let digest = string.String.from_str(record.digest.as_str())
                clusters.push(Cluster(
                    digest = digest,
                    first = unsafe: read(first_ptr),
                    occurrences = occurrence_list,
                ))
            else:
                occurrence_list.release()
            record_index += 1

        var fingerprints = vec.Vec[string.String].create()
        var cluster_index: ptr_uint = 0
        while cluster_index < clusters.len():
            let cluster_ptr = clusters.get(cluster_index) else:
                break
            let cluster = unsafe: read(cluster_ptr)
            fingerprints.push(string.String.from_str(cluster.digest.as_str()))
            cluster_index += 1
        fingerprints.sort_by(compare_owned_strings)

        let window_count = clusters.len()
        let duplicated_lines = line_keys.count
        clusters.sort_by(compare_cluster)
        var limited = vec.Vec[Cluster].create()
        let limit = min_ptr_uint(15, clusters.len())
        cluster_index = 0
        while cluster_index < limit:
            let cluster_ptr = clusters.get(cluster_index) else:
                break
            limited.push(unsafe: read(cluster_ptr))
            cluster_index += 1
        clusters.release()

        var line_slots = line_keys.slots
        line_slots.release()
        occurrences.release()
        table.release()
        var cleanup_index: ptr_uint = 0
        while cleanup_index < records.len():
            let item = records.get(cleanup_index) else:
                break
            unsafe:
                var digest = read(item).digest
                digest.release()
            cleanup_index += 1
        records.release()
        norm_buffer.release()
        scratch.release()
        spans.release()
        digest_scratch.release()

        return DuplicationReport(
            window = this.window,
            functions = total_functions,
            windows = window_count,
            duplicated_lines = duplicated_lines,
            fingerprints = fingerprints,
            clusters = limited,
        )

    public function size_report() -> SizeReport:
        var files = vec.Vec[SizeFile].create()
        var functions = vec.Vec[FunctionSize].create()
        var total_code: ptr_uint = 0
        var functions_over_limit: ptr_uint = 0
        var files_over_limit: ptr_uint = 0

        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let entry_ptr = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(entry_ptr)
            var entry_functions = collect_functions(entry)
            var max_function: ptr_uint = 0
            var function_index: ptr_uint = 0
            while function_index < entry_functions.len():
                let item = entry_functions.get(function_index) else:
                    break
                let function_info = unsafe: read(item)
                let length = function_info.end_line - function_info.line + 1
                functions.push(FunctionSize(
                    path = entry.relative,
                    name = function_info.name,
                    line = function_info.line,
                    length = length,
                ))
                if length > max_function:
                    max_function = length
                if length >= DIFFICULTY_FUNCTION_LINES:
                    functions_over_limit += 1
                function_index += 1
            entry_functions.release()

            var code: ptr_uint = 0
            var max_line: ptr_uint = 0
            var line_index: ptr_uint = 0
            while line_index < entry.lines.len():
                let line = line_at(entry, line_index)
                let stripped = trim_both(line)
                if stripped.len != 0 and stripped.byte_at(0) != 35:
                    code += 1
                let line_length = utf8_length(line)
                if line_length > max_line:
                    max_line = line_length
                line_index += 1
            total_code += code
            if code >= DIFFICULTY_FILE_CODE_LINES:
                files_over_limit += 1
            files.push(SizeFile(
                path = entry.relative,
                stats = FileStats(
                    lines = entry.lines.len(),
                    code = code,
                    max_line = max_line,
                    max_function = max_function,
                ),
            ))
            entry_index += 1

        files.sort_by(compare_size_file)
        functions.sort_by(compare_function_size)
        var longest = vec.Vec[FunctionSize].create()
        let function_limit = min_ptr_uint(15, functions.len())
        var function_index: ptr_uint = 0
        while function_index < function_limit:
            let item = functions.get(function_index) else:
                break
            longest.push(unsafe: read(item))
            function_index += 1
        functions.release()

        var sorted_files = vec.Vec[SizeFile].create()
        var sorted_index: ptr_uint = 0
        while sorted_index < files.len():
            let item = files.get(sorted_index) else:
                break
            sorted_files.push(unsafe: read(item))
            sorted_index += 1
        sorted_files.sort_by(compare_file_by_code)
        var largest = vec.Vec[LargestFile].create()
        let file_limit = min_ptr_uint(15, sorted_files.len())
        var file_index: ptr_uint = 0
        while file_index < file_limit:
            let item = sorted_files.get(file_index) else:
                break
            let size_file = unsafe: read(item)
            largest.push(LargestFile(path = size_file.path, stats = size_file.stats))
            file_index += 1
        sorted_files.release()

        return SizeReport(
            files = files,
            total_code = total_code,
            functions_over_limit = functions_over_limit,
            files_over_limit = files_over_limit,
            longest_functions = longest,
            largest_files = largest,
        )

    public function marker_report() -> vec.Vec[Marker]:
        var files = collect_marker_paths(this.root_text)
        var markers = vec.Vec[Marker].create()
        var file_index: ptr_uint = 0
        while file_index < files.len():
            let item = files.get(file_index) else:
                break
            let path_s = unsafe: read(item).as_str()
            let relative = relative_from_root(this.root_text, path_s)
            if not is_excluded_marker_path(relative):
                var content = read_text_or_fail(path_s)
                let content_text = content.as_str()
                var lines = split_lines(content_text)
                var line_index: ptr_uint = 0
                while line_index < lines.len():
                    let span_ptr = lines.get(line_index) else:
                        break
                    let span = unsafe: read(span_ptr)
                    let line = content_text.slice(span.start, span.len)
                    match match_marker_line(line):
                        Option.some as marker_payload:
                            markers.push(Marker(
                                path = string.String.from_str(relative),
                                line = line_index + 1,
                                marker = marker_payload.value,
                            ))
                        Option.none:
                            pass
                    line_index += 1
                lines.release()
                content.release()
            file_index += 1
        release_owned_texts(ref_of(files))
        markers.sort_by(compare_marker)
        return markers

    public function build_report() -> Report:
        var source_lines: ptr_uint = 0
        var entry_index: ptr_uint = 0
        while entry_index < this.entries.len():
            let item = this.entries.get(entry_index) else:
                break
            let entry = unsafe: read(item)
            source_lines += entry.lines.len()
            entry_index += 1
        let layers = this.layer_report()
        let naming = this.naming_violations()
        let vocabulary = this.vocabulary_violations()
        let aliases = this.alias_report()
        let dead = this.dead_exports()
        let duplication = this.duplication_report()
        let sizes = this.size_report()
        let markers = this.marker_report()
        let tests = this.test_report()
        return Report(
            version = BASELINE_VERSION,
            source_files = this.entries.len(),
            source_lines = source_lines,
            layers = layers,
            naming = naming,
            vocabulary = vocabulary,
            aliases = aliases,
            dead_exports = dead,
            duplication = duplication,
            sizes = sizes,
            markers = markers,
            tests = tests,
        )

    public function write_baseline() -> string.String:
        let report = this.build_report()
        var rendered = render_baseline_json(report)
        rendered.append("\n")
        write_text_file_required(this.baseline_path.as_str(), rendered.as_str())
        rendered.release()
        return string.String.from_str(this.baseline_path.as_str())

    public function check(strict: bool, ratchet: bool) -> CheckResult:
        let report = this.build_report()
        let baseline = load_baseline(this.baseline_path.as_str())
        if (strict or ratchet) and not baseline.loaded:
            var failures = vec.Vec[string.String].create()
            var message = string.String.create()
            message.append("baseline missing: ")
            let relative = relative_from_root(this.root_text, this.baseline_path.as_str())
            message.append(relative)
            message.append(" (run tools/mtc-tools refactor_guard --write-baseline)")
            failures.push(message)
            return CheckResult(ok = false, failures = failures)

        var failures = vec.Vec[string.String].create()
        push_copy_strings(ref_of(failures), report.layers.violations)
        push_copy_strings(ref_of(failures), report.aliases.violations)

        var current_naming = format_violations_list(report.naming)
        append_difference(ref_of(failures), "naming: ", current_naming, baseline.naming)
        release_owned_texts(ref_of(current_naming))

        var current_vocabulary = format_violations_list(report.vocabulary)
        append_difference(ref_of(failures), "vocabulary: ", current_vocabulary, baseline.vocabulary)
        release_owned_texts(ref_of(current_vocabulary))

        var current_markers = format_markers_list(report.markers)
        append_difference(ref_of(failures), "marker: ", current_markers, baseline.markers)
        release_owned_texts(ref_of(current_markers))

        if strict:
            var current_unused = format_declarations_list(report.dead_exports.unused)
            append_difference(ref_of(failures), "dead-export (unused): ", current_unused, baseline.unused)
            release_owned_texts(ref_of(current_unused))
            var current_test_only = format_declarations_list(report.dead_exports.test_only)
            append_difference(ref_of(failures), "dead-export (test_only): ", current_test_only, baseline.test_only)
            release_owned_texts(ref_of(current_test_only))

        if ratchet:
            var ratchet_failures = build_ratchet_failures(report, baseline, this.tolerance)
            var index: ptr_uint = 0
            while index < ratchet_failures.len():
                let item = ratchet_failures.get(index) else:
                    break
                failures.push(string.String.from_str(unsafe: read(item).as_str()))
                index += 1
            release_owned_texts(ref_of(ratchet_failures))

        let final_failures = sorted_unique_owned(ref_of(failures))
        return CheckResult(ok = final_failures.len() == 0, failures = final_failures)

# =============================================================================
#  Check helpers
# =============================================================================

function compare_file_by_code(left: ptr[SizeFile], right: ptr[SizeFile]) -> int:
    let l = unsafe: read(left)
    let r = unsafe: read(right)
    if l.stats.code > r.stats.code:
        return -1
    if l.stats.code < r.stats.code:
        return 1
    return l.path.compare(r.path)


function append_str_list(output: ref[string.String], values: vec.Vec[str], separator: str) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if index > 0:
            output.append(separator)
        output.append(unsafe: read(item))
        index += 1


function push_copy_strings(target: ref[vec.Vec[string.String]], values: vec.Vec[string.String]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        target.push(string.String.from_str(unsafe: read(item).as_str()))
        index += 1


function owned_vec_contains(values: vec.Vec[string.String], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).as_str().equal(needle):
            return true
        index += 1
    return false


function append_difference(
    failures: ref[vec.Vec[string.String]],
    prefix: str,
    current: vec.Vec[string.String],
    baseline: vec.Vec[string.String],
) -> void:
    var index: ptr_uint = 0
    while index < current.len():
        let item = current.get(index) else:
            break
        let text_value = unsafe: read(item).as_str()
        if not owned_vec_contains(baseline, text_value):
            var message = string.String.create()
            message.append(prefix)
            message.append(text_value)
            failures.push(message)
        index += 1


function extract_baseline_strings(
    object: ptr[json.Object],
    key: str,
    output: ref[vec.Vec[string.String]],
) -> void:
    let array_ptr = unsafe: read(object).get_array(key) else:
        return
    var index: ptr_uint = 0
    while index < unsafe: read(array_ptr).len():
        match unsafe: read(array_ptr).get_string(index):
            Option.some as item:
                output.push(string.String.from_str(item.value))
            Option.none:
                output.push(string.String.create())
        index += 1


function baseline_get_int(object: ptr[json.Object], key: str) -> int:
    match unsafe: read(object).get_number(key):
        Option.some as number:
            return int<-number.value
        Option.none:
            return 0


function baseline_get_sub_int(object: ptr[json.Object], sub_key: str, key: str) -> int:
    let sub_object = unsafe: read(object).get_object(sub_key) else:
        return 0
    return baseline_get_int(sub_object, key)


function load_baseline(path: str) -> Baseline:
    var empty_naming = vec.Vec[string.String].create()
    var empty_vocabulary = vec.Vec[string.String].create()
    var empty_markers = vec.Vec[string.String].create()
    var empty_unused = vec.Vec[string.String].create()
    var empty_test_only = vec.Vec[string.String].create()
    var baseline = Baseline(
        loaded = false,
        naming = empty_naming,
        vocabulary = empty_vocabulary,
        markers = empty_markers,
        unused = empty_unused,
        test_only = empty_test_only,
        total_code = 0,
        functions_over_limit = 0,
        files_over_limit = 0,
        duplicated_lines = 0,
        tests_projects = 0,
        tests_test_mt = 0,
    )
    if not fs.is_file(path):
        return baseline
    var raw = string.String.create()
    match fs.read_text(path):
        Result.success as payload:
            raw = payload.value
        Result.failure as failure:
            var failure_error = failure.error
            failure_error.release()
            return baseline
    let parsed = json.parse(raw.as_str())
    raw.release()
    match parsed:
        Result.failure as failure:
            var parse_error = failure.error
            parse_error.release()
            return baseline
        Result.success as payload:
            let root_value = payload.value
            if root_value.kind != json.ValueKind.object_:
                json.release_value(root_value)
                return baseline
            let object = root_value.object_value else:
                json.release_value(root_value)
                return baseline
            baseline.loaded = true
            extract_baseline_strings(object, "naming", ref_of(baseline.naming))
            extract_baseline_strings(object, "vocabulary", ref_of(baseline.vocabulary))
            extract_baseline_strings(object, "markers", ref_of(baseline.markers))
            let dead_object = unsafe: read(object).get_object("dead_exports")
            if dead_object != null:
                extract_baseline_strings(dead_object, "unused", ref_of(baseline.unused))
                extract_baseline_strings(dead_object, "test_only", ref_of(baseline.test_only))
            baseline.total_code = baseline_get_sub_int(object, "sizes", "total_code")
            baseline.functions_over_limit = baseline_get_sub_int(object, "sizes", "functions_over_limit")
            baseline.files_over_limit = baseline_get_sub_int(object, "sizes", "files_over_limit")
            baseline.duplicated_lines = baseline_get_sub_int(object, "duplication", "duplicated_lines")
            baseline.tests_projects = baseline_get_sub_int(object, "tests", "projects")
            baseline.tests_test_mt = baseline_get_sub_int(object, "tests", "test_mt")
            json.release_value(root_value)
            return baseline


function build_ratchet_failures(report: Report, baseline: Baseline, tolerance: int) -> vec.Vec[string.String]:
    var failures = vec.Vec[string.String].create()
    let current_code = int<-report.sizes.total_code
    if current_code > baseline.total_code + tolerance:
        var message = string.String.create()
        message.append("ratchet: total code lines ")
        append_int_text(ref_of(message), current_code)
        message.append(" > baseline ")
        append_int_text(ref_of(message), baseline.total_code)
        message.append(" + ")
        append_int_text(ref_of(message), tolerance)
        failures.push(message)
    let current_functions = int<-report.sizes.functions_over_limit
    if current_functions > baseline.functions_over_limit:
        var message = string.String.create()
        message.append("ratchet: functions >= ")
        append_uint_text(ref_of(message), DIFFICULTY_FUNCTION_LINES)
        message.append(" lines ")
        append_int_text(ref_of(message), current_functions)
        message.append(" > baseline ")
        append_int_text(ref_of(message), baseline.functions_over_limit)
        failures.push(message)
    let current_files = int<-report.sizes.files_over_limit
    if current_files > baseline.files_over_limit:
        var message = string.String.create()
        message.append("ratchet: files >= ")
        append_uint_text(ref_of(message), DIFFICULTY_FILE_CODE_LINES)
        message.append(" code lines ")
        append_int_text(ref_of(message), current_files)
        message.append(" > baseline ")
        append_int_text(ref_of(message), baseline.files_over_limit)
        failures.push(message)
    let current_duplicated = int<-report.duplication.duplicated_lines
    if current_duplicated > baseline.duplicated_lines:
        var message = string.String.create()
        message.append("ratchet: duplicated lines ")
        append_int_text(ref_of(message), current_duplicated)
        message.append(" > baseline ")
        append_int_text(ref_of(message), baseline.duplicated_lines)
        failures.push(message)
    let current_projects = int<-report.tests.projects
    if current_projects < baseline.tests_projects:
        var message = string.String.create()
        message.append("ratchet: projects/mtc test files ")
        append_int_text(ref_of(message), current_projects)
        message.append(" < baseline ")
        append_int_text(ref_of(message), baseline.tests_projects)
        failures.push(message)
    let current_test_mt = int<-report.tests.test_mt
    if current_test_mt < baseline.tests_test_mt:
        var message = string.String.create()
        message.append("ratchet: test/mt files ")
        append_int_text(ref_of(message), current_test_mt)
        message.append(" < baseline ")
        append_int_text(ref_of(message), baseline.tests_test_mt)
        failures.push(message)
    return failures

# =============================================================================
#  JSON rendering (matches Ruby JSON.pretty_generate: two-space indent, empty
#  containers inline, no trailing newline)
# =============================================================================

function json_write_indent(output: ref[string.String], level: ptr_uint) -> void:
    var index: ptr_uint = 0
    while index < level:
        output.append("  ")
        index += 1


function json_write_string(output: ref[string.String], value: str) -> void:
    output.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let b = value.byte_at(index)
        if b == 34:
            output.append("\\\"")
        else if b == 92:
            output.append("\\\\")
        else if b == 8:
            output.append("\\b")
        else if b == 12:
            output.append("\\f")
        else if b == 10:
            output.append("\\n")
        else if b == 13:
            output.append("\\r")
        else if b == 9:
            output.append("\\t")
        else if b < 32:
            output.append("\\u00")
            output.push_byte(hex_digit_byte(ubyte<-(b >> 4)))
            output.push_byte(hex_digit_byte(ubyte<-(b & 15)))
        else:
            output.push_byte(b)
        index += 1
    output.push_byte(34)


function write_owned_string_array(
    output: ref[string.String],
    values: vec.Vec[string.String],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        json_write_indent(output, level + 1)
        json_write_string(output, unsafe: read(item).as_str())
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_violation_object(output: ref[string.String], violation: Violation, level: ptr_uint) -> void:
    output.append("{\n")
    json_write_indent(output, level + 1)
    output.append("\"path\": ")
    json_write_string(output, violation.path)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"line\": ")
    append_uint_text(output, violation.line)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"name\": ")
    json_write_string(output, violation.name)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"expected\": ")
    json_write_string(output, violation.expected)
    output.append("\n")
    json_write_indent(output, level)
    output.append("}")


function write_violation_array(
    output: ref[string.String],
    values: vec.Vec[Violation],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        json_write_indent(output, level + 1)
        write_violation_object(output, unsafe: read(item), level + 1)
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_alias_canon_object(
    output: ref[string.String],
    canon: vec.Vec[AliasEntry],
    level: ptr_uint,
) -> void:
    if canon.len() == 0:
        output.append("{}")
        return
    output.append("{\n")
    var index: ptr_uint = 0
    while index < canon.len():
        let item = canon.get(index) else:
            break
        let entry = unsafe: read(item)
        json_write_indent(output, level + 1)
        json_write_string(output, entry.target)
        output.append(": ")
        json_write_string(output, entry.alias)
        if index + 1 < canon.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("}")


function write_declaration_object(output: ref[string.String], declaration: Declaration, level: ptr_uint) -> void:
    output.append("{\n")
    json_write_indent(output, level + 1)
    output.append("\"path\": ")
    json_write_string(output, declaration.path)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"module\": ")
    json_write_string(output, declaration.module_name)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"kind\": ")
    json_write_string(output, declaration.kind)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"name\": ")
    json_write_string(output, declaration.name)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"line\": ")
    append_uint_text(output, declaration.line)
    output.append("\n")
    json_write_indent(output, level)
    output.append("}")


function write_declaration_array(
    output: ref[string.String],
    values: vec.Vec[Declaration],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        json_write_indent(output, level + 1)
        write_declaration_object(output, unsafe: read(item), level + 1)
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_occurrence_object(output: ref[string.String], occurrence: Occurrence, level: ptr_uint) -> void:
    output.append("{\n")
    json_write_indent(output, level + 1)
    output.append("\"path\": ")
    json_write_string(output, occurrence.path)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"function\": ")
    json_write_string(output, occurrence.function_name)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"line\": ")
    append_uint_text(output, occurrence.line)
    output.append("\n")
    json_write_indent(output, level)
    output.append("}")


function write_occurrence_array(
    output: ref[string.String],
    values: vec.Vec[Occurrence],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        json_write_indent(output, level + 1)
        write_occurrence_object(output, unsafe: read(item), level + 1)
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_cluster_object(output: ref[string.String], cluster: Cluster, level: ptr_uint) -> void:
    output.append("{\n")
    json_write_indent(output, level + 1)
    output.append("\"digest\": ")
    json_write_string(output, cluster.digest.as_str())
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"first\": ")
    write_occurrence_object(output, cluster.first, level + 1)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"occurrences\": ")
    write_occurrence_array(output, cluster.occurrences, level + 1)
    output.append("\n")
    json_write_indent(output, level)
    output.append("}")


function write_cluster_array(
    output: ref[string.String],
    values: vec.Vec[Cluster],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        json_write_indent(output, level + 1)
        write_cluster_object(output, unsafe: read(item), level + 1)
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_stats_object(output: ref[string.String], stats: FileStats, level: ptr_uint) -> void:
    output.append("{\n")
    json_write_indent(output, level + 1)
    output.append("\"lines\": ")
    append_uint_text(output, stats.lines)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"code\": ")
    append_uint_text(output, stats.code)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"max_line\": ")
    append_uint_text(output, stats.max_line)
    output.append(",\n")
    json_write_indent(output, level + 1)
    output.append("\"max_function\": ")
    append_uint_text(output, stats.max_function)
    output.append("\n")
    json_write_indent(output, level)
    output.append("}")


function write_files_object(
    output: ref[string.String],
    files: vec.Vec[SizeFile],
    level: ptr_uint,
) -> void:
    if files.len() == 0:
        output.append("{}")
        return
    output.append("{\n")
    var index: ptr_uint = 0
    while index < files.len():
        let item = files.get(index) else:
            break
        let file = unsafe: read(item)
        json_write_indent(output, level + 1)
        json_write_string(output, file.path)
        output.append(": ")
        write_stats_object(output, file.stats, level + 1)
        if index + 1 < files.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("}")


function write_longest_functions_array(
    output: ref[string.String],
    values: vec.Vec[FunctionSize],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        let function_size = unsafe: read(item)
        json_write_indent(output, level + 1)
        output.append("{\n")
        json_write_indent(output, level + 2)
        output.append("\"path\": ")
        json_write_string(output, function_size.path)
        output.append(",\n")
        json_write_indent(output, level + 2)
        output.append("\"name\": ")
        json_write_string(output, function_size.name)
        output.append(",\n")
        json_write_indent(output, level + 2)
        output.append("\"line\": ")
        append_uint_text(output, function_size.line)
        output.append(",\n")
        json_write_indent(output, level + 2)
        output.append("\"length\": ")
        append_uint_text(output, function_size.length)
        output.append("\n")
        json_write_indent(output, level + 1)
        output.append("}")
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_largest_files_array(
    output: ref[string.String],
    values: vec.Vec[LargestFile],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        let file = unsafe: read(item)
        json_write_indent(output, level + 1)
        output.append("[\n")
        json_write_indent(output, level + 2)
        json_write_string(output, file.path)
        output.append(",\n")
        json_write_indent(output, level + 2)
        write_stats_object(output, file.stats, level + 2)
        output.append("\n")
        json_write_indent(output, level + 1)
        output.append("]")
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_marker_array(
    output: ref[string.String],
    values: vec.Vec[Marker],
    level: ptr_uint,
) -> void:
    if values.len() == 0:
        output.append("[]")
        return
    output.append("[\n")
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        let marker = unsafe: read(item)
        json_write_indent(output, level + 1)
        output.append("{\n")
        json_write_indent(output, level + 2)
        output.append("\"path\": ")
        json_write_string(output, marker.path.as_str())
        output.append(",\n")
        json_write_indent(output, level + 2)
        output.append("\"line\": ")
        append_uint_text(output, marker.line)
        output.append(",\n")
        json_write_indent(output, level + 2)
        output.append("\"marker\": ")
        json_write_string(output, marker.marker)
        output.append("\n")
        json_write_indent(output, level + 1)
        output.append("}")
        if index + 1 < values.len():
            output.append(",")
        output.append("\n")
        index += 1
    json_write_indent(output, level)
    output.append("]")


function write_report_json(output: ref[string.String], report: Report) -> void:
    output.append("{\n")
    json_write_indent(output, 1)
    output.append("\"version\": ")
    fmt.append_int(output, report.version)
    output.append(",\n")

    json_write_indent(output, 1)
    output.append("\"source\": {\n")
    json_write_indent(output, 2)
    output.append("\"files\": ")
    append_uint_text(output, report.source_files)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"lines\": ")
    append_uint_text(output, report.source_lines)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"layers\": {\n")
    json_write_indent(output, 2)
    output.append("\"ranks\": {\n")
    var rank_index: ptr_uint = 0
    while rank_index < LAYER_RANK_COUNT:
        let rank_entry = LAYER_RANKS[rank_index]
        json_write_indent(output, 3)
        json_write_string(output, rank_entry.area)
        output.append(": ")
        fmt.append_int(output, rank_entry.rank)
        if rank_index + 1 < LAYER_RANK_COUNT:
            output.append(",")
        output.append("\n")
        rank_index += 1
    json_write_indent(output, 2)
    output.append("},\n")
    json_write_indent(output, 2)
    output.append("\"edges\": ")
    write_owned_string_array(output, report.layers.edges, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"violations\": ")
    write_owned_string_array(output, report.layers.violations, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"exceptions\": ")
    write_owned_string_array(output, report.layers.exceptions, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"naming\": {\n")
    json_write_indent(output, 2)
    output.append("\"violations\": ")
    write_violation_array(output, report.naming, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"vocabulary\": {\n")
    json_write_indent(output, 2)
    output.append("\"violations\": ")
    write_violation_array(output, report.vocabulary, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"aliases\": {\n")
    json_write_indent(output, 2)
    output.append("\"canon\": ")
    write_alias_canon_object(output, report.aliases.canon, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"violations\": ")
    write_owned_string_array(output, report.aliases.violations, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"dead_exports\": {\n")
    json_write_indent(output, 2)
    output.append("\"unused\": ")
    write_declaration_array(output, report.dead_exports.unused, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"test_only\": ")
    write_declaration_array(output, report.dead_exports.test_only, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"duplication\": {\n")
    json_write_indent(output, 2)
    output.append("\"window\": ")
    append_uint_text(output, report.duplication.window)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"functions\": ")
    append_uint_text(output, report.duplication.functions)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"windows\": ")
    append_uint_text(output, report.duplication.windows)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"duplicated_lines\": ")
    append_uint_text(output, report.duplication.duplicated_lines)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"fingerprints\": ")
    write_owned_string_array(output, report.duplication.fingerprints, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"clusters\": ")
    write_cluster_array(output, report.duplication.clusters, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"sizes\": {\n")
    json_write_indent(output, 2)
    output.append("\"files\": ")
    write_files_object(output, report.sizes.files, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"total_code\": ")
    append_uint_text(output, report.sizes.total_code)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"functions_over_limit\": ")
    append_uint_text(output, report.sizes.functions_over_limit)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"files_over_limit\": ")
    append_uint_text(output, report.sizes.files_over_limit)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"longest_functions\": ")
    write_longest_functions_array(output, report.sizes.longest_functions, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"largest_files\": ")
    write_largest_files_array(output, report.sizes.largest_files, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"markers\": ")
    write_marker_array(output, report.markers, 1)
    output.append(",\n")

    json_write_indent(output, 1)
    output.append("\"tests\": {\n")
    json_write_indent(output, 2)
    output.append("\"projects\": ")
    append_uint_text(output, report.tests.projects)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"test_mt\": ")
    append_uint_text(output, report.tests.test_mt)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("}\n")
    output.append("}")


public function render_report_json(report: Report) -> string.String:
    var output = string.String.create()
    write_report_json(ref_of(output), report)
    return output


function write_baseline_json(output: ref[string.String], report: Report) -> void:
    output.append("{\n")
    json_write_indent(output, 1)
    output.append("\"version\": ")
    fmt.append_int(output, BASELINE_VERSION)
    output.append(",\n")

    json_write_indent(output, 1)
    output.append("\"layers\": {\n")
    json_write_indent(output, 2)
    output.append("\"ranks\": {\n")
    var ranks = vec.Vec[RankEntry].with_capacity(LAYER_RANK_COUNT)
    var rank_index: ptr_uint = 0
    while rank_index < LAYER_RANK_COUNT:
        ranks.push(LAYER_RANKS[rank_index])
        rank_index += 1
    ranks.sort_by(compare_rank_entry)
    rank_index = 0
    while rank_index < ranks.len():
        let rank_ptr = ranks.get(rank_index) else:
            break
        let rank_entry = unsafe: read(rank_ptr)
        json_write_indent(output, 3)
        json_write_string(output, rank_entry.area)
        output.append(": ")
        fmt.append_int(output, rank_entry.rank)
        if rank_index + 1 < ranks.len():
            output.append(",")
        output.append("\n")
        rank_index += 1
    ranks.release()
    json_write_indent(output, 2)
    output.append("},\n")
    json_write_indent(output, 2)
    output.append("\"edges\": ")
    write_owned_string_array(output, report.layers.edges, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"exceptions\": ")
    write_owned_string_array(output, report.layers.exceptions, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    var naming_values = format_violations_list(report.naming)
    naming_values.sort_by(compare_owned_strings)
    json_write_indent(output, 1)
    output.append("\"naming\": ")
    write_owned_string_array(output, naming_values, 1)
    output.append(",\n")
    release_owned_texts(ref_of(naming_values))

    var vocabulary_values = format_violations_list(report.vocabulary)
    vocabulary_values.sort_by(compare_owned_strings)
    json_write_indent(output, 1)
    output.append("\"vocabulary\": ")
    write_owned_string_array(output, vocabulary_values, 1)
    output.append(",\n")
    release_owned_texts(ref_of(vocabulary_values))

    json_write_indent(output, 1)
    output.append("\"aliases\": ")
    var canon_sorted = vec.Vec[AliasEntry].create()
    var canon_index: ptr_uint = 0
    while canon_index < report.aliases.canon.len():
        let canon_ptr = report.aliases.canon.get(canon_index) else:
            break
        canon_sorted.push(unsafe: read(canon_ptr))
        canon_index += 1
    canon_sorted.sort_by(compare_alias_entry)
    write_alias_canon_object(output, canon_sorted, 1)
    canon_sorted.release()
    output.append(",\n")

    var unused_values = format_declarations_list(report.dead_exports.unused)
    unused_values.sort_by(compare_owned_strings)
    var test_only_values = format_declarations_list(report.dead_exports.test_only)
    test_only_values.sort_by(compare_owned_strings)
    json_write_indent(output, 1)
    output.append("\"dead_exports\": {\n")
    json_write_indent(output, 2)
    output.append("\"unused\": ")
    write_owned_string_array(output, unused_values, 2)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"test_only\": ")
    write_owned_string_array(output, test_only_values, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")
    release_owned_texts(ref_of(unused_values))
    release_owned_texts(ref_of(test_only_values))

    json_write_indent(output, 1)
    output.append("\"duplication\": {\n")
    json_write_indent(output, 2)
    output.append("\"window\": ")
    append_uint_text(output, report.duplication.window)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"windows\": ")
    append_uint_text(output, report.duplication.windows)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"duplicated_lines\": ")
    append_uint_text(output, report.duplication.duplicated_lines)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"fingerprints\": ")
    var fingerprints_sorted = vec.Vec[string.String].create()
    var fp_index: ptr_uint = 0
    while fp_index < report.duplication.fingerprints.len():
        let fp_ptr = report.duplication.fingerprints.get(fp_index) else:
            break
        fingerprints_sorted.push(string.String.from_str(unsafe: read(fp_ptr).as_str()))
        fp_index += 1
    fingerprints_sorted.sort_by(compare_owned_strings)
    write_owned_string_array(output, fingerprints_sorted, 2)
    release_owned_texts(ref_of(fingerprints_sorted))
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    json_write_indent(output, 1)
    output.append("\"sizes\": {\n")
    json_write_indent(output, 2)
    output.append("\"total_code\": ")
    append_uint_text(output, report.sizes.total_code)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"functions_over_limit\": ")
    append_uint_text(output, report.sizes.functions_over_limit)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"files_over_limit\": ")
    append_uint_text(output, report.sizes.files_over_limit)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"files\": ")
    write_files_object(output, report.sizes.files, 2)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("},\n")

    var marker_values = format_markers_list(report.markers)
    marker_values.sort_by(compare_owned_strings)
    json_write_indent(output, 1)
    output.append("\"markers\": ")
    write_owned_string_array(output, marker_values, 1)
    output.append(",\n")
    release_owned_texts(ref_of(marker_values))

    json_write_indent(output, 1)
    output.append("\"tests\": {\n")
    json_write_indent(output, 2)
    output.append("\"projects\": ")
    append_uint_text(output, report.tests.projects)
    output.append(",\n")
    json_write_indent(output, 2)
    output.append("\"test_mt\": ")
    append_uint_text(output, report.tests.test_mt)
    output.append("\n")
    json_write_indent(output, 1)
    output.append("}\n")
    output.append("}")


public function render_baseline_json(report: Report) -> string.String:
    var output = string.String.create()
    write_baseline_json(ref_of(output), report)
    return output

# =============================================================================
#  Human report
# =============================================================================

function print_owned_line(line: ref[string.String]) -> void:
    io.print_line(line.as_str())
    line.release()


public function render_report(report: Report, top: ptr_uint) -> void:
    var line = string.String.create()
    line.append("refactor guard: ")
    line.append(SOURCE_ROOT)
    line.append(" (")
    append_uint_text(ref_of(line), report.source_files)
    line.append(" files, ")
    append_uint_text(ref_of(line), report.source_lines)
    line.append(" lines)")
    print_owned_line(ref_of(line))

    line = string.String.create()
    line.append("layers: ")
    append_uint_text(ref_of(line), report.layers.edges.len())
    line.append(" edges, ")
    append_uint_text(ref_of(line), report.layers.violations.len())
    line.append(" violations")
    print_owned_line(ref_of(line))
    var limit = min_ptr_uint(top, report.layers.violations.len())
    var index: ptr_uint = 0
    while index < limit:
        let item = report.layers.violations.get(index) else:
            break
        line = string.String.create()
        line.append("  ")
        line.append(unsafe: read(item).as_str())
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("aliases: ")
    append_uint_text(ref_of(line), report.aliases.canon.len())
    line.append(" modules, ")
    append_uint_text(ref_of(line), report.aliases.violations.len())
    line.append(" violations")
    print_owned_line(ref_of(line))
    limit = min_ptr_uint(top, report.aliases.violations.len())
    index = 0
    while index < limit:
        let item = report.aliases.violations.get(index) else:
            break
        line = string.String.create()
        line.append("  ")
        line.append(unsafe: read(item).as_str())
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("vocabulary: ")
    append_uint_text(ref_of(line), report.vocabulary.len())
    line.append(" violations")
    print_owned_line(ref_of(line))
    limit = min_ptr_uint(top, report.vocabulary.len())
    index = 0
    while index < limit:
        let item = report.vocabulary.get(index) else:
            break
        let violation = unsafe: read(item)
        line = string.String.create()
        line.append("  ")
        line.append(violation.path)
        line.append(":")
        append_uint_text(ref_of(line), violation.line)
        line.append(": ")
        line.append(violation.name)
        line.append(" (")
        line.append(violation.expected)
        line.append(")")
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("naming: ")
    append_uint_text(ref_of(line), report.naming.len())
    line.append(" violations")
    print_owned_line(ref_of(line))
    limit = min_ptr_uint(top, report.naming.len())
    index = 0
    while index < limit:
        let item = report.naming.get(index) else:
            break
        let violation = unsafe: read(item)
        line = string.String.create()
        line.append("  ")
        line.append(violation.path)
        line.append(":")
        append_uint_text(ref_of(line), violation.line)
        line.append(": ")
        line.append(violation.name)
        line.append(" (")
        line.append(violation.expected)
        line.append(")")
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("dead exports: ")
    append_uint_text(ref_of(line), report.dead_exports.unused.len())
    line.append(" unused, ")
    append_uint_text(ref_of(line), report.dead_exports.test_only.len())
    line.append(" test-only")
    print_owned_line(ref_of(line))
    limit = min_ptr_uint(top, report.dead_exports.unused.len())
    index = 0
    while index < limit:
        let item = report.dead_exports.unused.get(index) else:
            break
        let declaration = unsafe: read(item)
        line = string.String.create()
        line.append("  ")
        line.append(declaration.path)
        line.append(":")
        append_uint_text(ref_of(line), declaration.line)
        line.append(": ")
        line.append(declaration.kind)
        line.append(" ")
        line.append(declaration.name)
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("duplication: ")
    append_uint_text(ref_of(line), report.duplication.windows)
    line.append(" clusters, ")
    append_uint_text(ref_of(line), report.duplication.duplicated_lines)
    line.append(" duplicated lines (window ")
    append_uint_text(ref_of(line), report.duplication.window)
    line.append(")")
    print_owned_line(ref_of(line))
    var cluster_limit = min_ptr_uint(3, report.duplication.clusters.len())
    index = 0
    while index < cluster_limit:
        let item = report.duplication.clusters.get(index) else:
            break
        let cluster = unsafe: read(item)
        line = string.String.create()
        line.append("  ")
        append_uint_text(ref_of(line), cluster.occurrences.len())
        line.append("x ")
        var occurrence_limit = min_ptr_uint(3, cluster.occurrences.len())
        var occurrence_index: ptr_uint = 0
        while occurrence_index < occurrence_limit:
            let occurrence_ptr = cluster.occurrences.get(occurrence_index) else:
                break
            let occurrence = unsafe: read(occurrence_ptr)
            if occurrence_index > 0:
                line.append(" ")
            line.append(occurrence.path)
            line.append(":")
            append_uint_text(ref_of(line), occurrence.line)
            occurrence_index += 1
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("size: ")
    append_uint_text(ref_of(line), report.sizes.total_code)
    line.append(" code lines; ")
    append_uint_text(ref_of(line), report.sizes.functions_over_limit)
    line.append(" functions >= ")
    append_uint_text(ref_of(line), DIFFICULTY_FUNCTION_LINES)
    line.append(" lines; ")
    append_uint_text(ref_of(line), report.sizes.files_over_limit)
    line.append(" files >= ")
    append_uint_text(ref_of(line), DIFFICULTY_FILE_CODE_LINES)
    line.append(" code lines")
    print_owned_line(ref_of(line))
    var function_limit = min_ptr_uint(5, report.sizes.longest_functions.len())
    index = 0
    while index < function_limit:
        let item = report.sizes.longest_functions.get(index) else:
            break
        let function_size = unsafe: read(item)
        line = string.String.create()
        line.append("  ")
        line.append(function_size.path)
        line.append(":")
        append_uint_text(ref_of(line), function_size.line)
        line.append(" ")
        line.append(function_size.name)
        line.append(" (")
        append_uint_text(ref_of(line), function_size.length)
        line.append(" lines)")
        print_owned_line(ref_of(line))
        index += 1
    var file_limit = min_ptr_uint(5, report.sizes.largest_files.len())
    index = 0
    while index < file_limit:
        let item = report.sizes.largest_files.get(index) else:
            break
        let file = unsafe: read(item)
        line = string.String.create()
        line.append("  ")
        line.append(file.path)
        line.append(" (")
        append_uint_text(ref_of(line), file.stats.code)
        line.append(" code lines)")
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("markers: ")
    append_uint_text(ref_of(line), report.markers.len())
    print_owned_line(ref_of(line))
    limit = min_ptr_uint(top, report.markers.len())
    index = 0
    while index < limit:
        let item = report.markers.get(index) else:
            break
        var formatted = format_marker_owned(unsafe: read(item))
        line = string.String.create()
        line.append("  ")
        line.append(formatted.as_str())
        formatted.release()
        print_owned_line(ref_of(line))
        index += 1

    line = string.String.create()
    line.append("tests: projects/mtc ")
    append_uint_text(ref_of(line), report.tests.projects)
    line.append(", test/mt ")
    append_uint_text(ref_of(line), report.tests.test_mt)
    print_owned_line(ref_of(line))
