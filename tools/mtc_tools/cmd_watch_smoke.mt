## watch_smoke — native Milk Tea watch-loop gate.
##
## Proves the watch loop reuses ModuleCache analysis, compiles only the changed
## module object (default cc-style mode), handles leaf/core/no-op edits, and
## does not accumulate RSS or descriptors across a soak.  Invoked through a
## subcommand wrapper: index 2 starts the option scan (args[0] is the
## executable, args[1] the dummy token).
##
## Usage:
##   mtc-tools watch_smoke [--self PATH] [--soak N]

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.parse as parse_mod
import std.process as process_mod
import std.time as time
import std.libc as libc
import common as common_mod
import watch_smoke_sys as sys_ops

const SIGTERM: int = 15
const SIGKILL: int = 9
const WAIT_TIMEOUT_MS: int = 30000
const POLL_INTERVAL_MS: ptr_uint = 50
const WATCH_GROUP_WAIT_MS: ptr_uint = 5000


struct FailureList:
    items: vec.Vec[string.String]


struct CacheCounts:
    found: bool
    parse: ptr_uint
    analysis: ptr_uint


struct LeafLatency:
    set: bool
    value: int


struct ParsedNumber:
    value: ptr_uint
    next: ptr_uint


function failures_create() -> FailureList:
    return FailureList(items = vec.Vec[string.String].create())


function print_stderr_ruby_line(value: str) -> void:
    if value.len == 0:
        io.print_err("\n")
        return
    io.print_err(value)
    if value.byte_at(value.len - 1) != 10:
        io.print_err("\n")


function failure_add(failures: ref[FailureList], message: str) -> void:
    failures.items.push(string.String.from_str(message))


function failures_release(failures: ref[FailureList]) -> void:
    var index: ptr_uint = 0
    while index < failures.items.len():
        let item = failures.items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    failures.items.release()


function remove_temp_directory(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function create_temp_dir_or_die(prefix: str) -> string.String:
    match fs.create_temporary_directory_in_system_temp(prefix):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("error: cannot create temporary directory: ")
            message.append(error.message.as_str())
            error.release()
            common_mod.die(1, message.as_str())
            message.release()
            return string.String.create()


function ensure_directory(path: str) -> void:
    if fs.is_directory(path):
        return
    match fs.create_directories(path):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("error: cannot create directory: ")
            message.append(path)
            error.release()
            common_mod.die(1, message.as_str())
            message.release()


function file_executable(path: str) -> bool:
    if not fs.is_file(path):
        return false
    match fs.metadata(path):
        Result.success as payload:
            let mode = payload.value.mode
            return (mode & 73) != 0
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function expand_path(root: str, value: str) -> string.String:
    if value.len == 0:
        return string.String.from_str(root)
    var combined = string.String.create()
    if path_ops.is_absolute(value):
        combined.append(value)
    else:
        combined.append(root)
        if root.len == 0 or root.byte_at(root.len - 1) != 47:
            combined.push_byte(47)
        combined.append(value)
    var segments = vec.Vec[str].create()
    let combined_view = combined.as_str()
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= combined_view.len:
        if index == combined_view.len or combined_view.byte_at(index) == 47:
            let segment = combined_view.slice(start, index - start)
            if segment.len > 0 and not segment.equal("."):
                if segment.equal(".."):
                    let _ = segments.pop()
                else:
                    segments.push(segment)
            start = index + 1
        index += 1
    var result = string.String.with_capacity(combined.len)
    if segments.len() == 0:
        result.push_byte(47)
    else:
        var si: ptr_uint = 0
        while si < segments.len():
            let segment_ptr = segments.get(si) else:
                break
            result.push_byte(47)
            result.append(unsafe: read(segment_ptr))
            si += 1
    segments.release()
    combined.release()
    return result


function append_uint_value(buffer: ref[string.String], value: ptr_uint) -> void:
    var digits = common_mod.uint_string(value)
    buffer.append(digits.as_str())
    digits.release()


function append_int_value(buffer: ref[string.String], value: int) -> void:
    var digits = common_mod.int_string(value)
    buffer.append(digits.as_str())
    digits.release()


function append_inspect(buffer: ref[string.String], value: str) -> void:
    buffer.push_byte(34)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34:
            buffer.append("\\\"")
        else if byte_value == 92:
            buffer.append("\\\\")
        else if byte_value == 10:
            buffer.append("\\n")
        else if byte_value == 13:
            buffer.append("\\r")
        else if byte_value == 9:
            buffer.append("\\t")
        else if byte_value == 8:
            buffer.append("\\b")
        else if byte_value == 12:
            buffer.append("\\f")
        else if byte_value == 11:
            buffer.append("\\v")
        else if byte_value == 7:
            buffer.append("\\a")
        else if byte_value == 27:
            buffer.append("\\e")
        else if byte_value < 32 or byte_value == 127:
            buffer.append("\\x")
            let high = byte_value >> 4
            let low = byte_value & 15
            buffer.push_byte(if high < 10: ubyte<-48 + high else: ubyte<-87 + high)
            buffer.push_byte(if low < 10: ubyte<-48 + low else: ubyte<-87 + low)
        else:
            buffer.push_byte(byte_value)
        index += 1
    buffer.push_byte(34)


function append_exit_status(buffer: ref[string.String], exit_code: long, term_signal: int) -> void:
    if term_signal == 0:
        append_int_value(buffer, int<-exit_code)


function append_string_array_inspect(buffer: ref[string.String], values: ref[vec.Vec[string.String]]) -> void:
    buffer.push_byte(91)
    var index: ptr_uint = 0
    while index < values.len():
        if index > 0:
            buffer.append(", ")
        let item = values.get(index) else:
            break
        append_inspect(buffer, unsafe: read(item).as_str())
        index += 1
    buffer.push_byte(93)


function find_from(text_value: str, needle: str, from: ptr_uint) -> Option[ptr_uint]:
    if from > text_value.len:
        return Option[ptr_uint].none
    if needle.len == 0:
        return Option[ptr_uint].some(value = from)
    if needle.len > text_value.len - from:
        return Option[ptr_uint].none
    let limit = text_value.len - needle.len
    var offset = from
    while offset <= limit:
        var matched = true
        var index: ptr_uint = 0
        while index < needle.len:
            if text_value.byte_at(offset + index) != needle.byte_at(index):
                matched = false
                break
            index += 1
        if matched:
            return Option[ptr_uint].some(value = offset)
        offset += 1
    return Option[ptr_uint].none


function parse_digits_at(text_value: str, from: ptr_uint) -> Option[ParsedNumber]:
    var position = from
    var value: ptr_uint = 0
    var digits: ptr_uint = 0
    while position < text_value.len:
        let byte_value = text_value.byte_at(position)
        if byte_value < 48 or byte_value > 57:
            break
        let digit = int<-byte_value - 48
        value = value * 10 + ptr_uint<-digit
        position += 1
        digits += 1
    if digits == 0:
        return Option[ParsedNumber].none
    return Option[ParsedNumber].some(value = ParsedNumber(value = value, next = position))


function count_substring(text_value: str, needle: str) -> ptr_uint:
    if needle.len == 0:
        return 0
    var count: ptr_uint = 0
    var offset: ptr_uint = 0
    while offset <= text_value.len:
        let found = find_from(text_value, needle, offset) else:
            break
        count += 1
        offset = found + needle.len
    return count


function last_cache_counts(log_text: str) -> CacheCounts:
    let prefix = "watch: cache parse="
    let middle = " analysis="
    var result = CacheCounts(found = false, parse = 0, analysis = 0)
    var offset: ptr_uint = 0
    while true:
        let found = find_from(log_text, prefix, offset) else:
            break
        let index = found
        var cursor = index + prefix.len
        let parse_value = parse_digits_at(log_text, cursor) else:
            offset = index + 1
            continue
        cursor = parse_value.next
        if not log_text.starts_with_at(cursor, middle):
            offset = index + 1
            continue
        cursor += middle.len
        let analysis_value = parse_digits_at(log_text, cursor) else:
            offset = index + 1
            continue
        result = CacheCounts(
            found = true,
            parse = parse_value.value,
            analysis = analysis_value.value,
        )
        offset = analysis_value.next
    return result


function append_cache_inspect(buffer: ref[string.String], counts: CacheCounts) -> void:
    if not counts.found:
        buffer.append("nil")
        return
    buffer.append("[")
    append_uint_value(buffer, counts.parse)
    buffer.append(", ")
    append_uint_value(buffer, counts.analysis)
    buffer.append("]")


function log_has_split_compiled(log_text: str, compiled: ptr_uint) -> bool:
    let prefix = "split: "
    let middle = " object(s) reused, "
    let suffix = " compiled"
    var offset: ptr_uint = 0
    while true:
        let found = find_from(log_text, prefix, offset) else:
            break
        let index = found
        var cursor = index + prefix.len
        let reused = parse_digits_at(log_text, cursor) else:
            offset = index + 1
            continue
        cursor = reused.next
        if not log_text.starts_with_at(cursor, middle):
            offset = index + 1
            continue
        cursor += middle.len
        let compiled_count = parse_digits_at(log_text, cursor) else:
            offset = index + 1
            continue
        cursor = compiled_count.next
        if not log_text.starts_with_at(cursor, suffix):
            offset = index + 1
            continue
        if compiled_count.value == compiled:
            return true
        offset = index + 1
    return false


function last_split_line_inspect(log_text: str) -> string.String:
    var last_start: ptr_uint = 0
    var last_length: ptr_uint = 0
    var has_line = false
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < log_text.len:
        if log_text.byte_at(index) == 10:
            let line = log_text.slice(start, index + 1 - start)
            if line.contains_substring("split:"):
                last_start = start
                last_length = index + 1 - start
                has_line = true
            start = index + 1
        index += 1
    if start < log_text.len:
        let line = log_text.slice(start, log_text.len - start)
        if line.contains_substring("split:"):
            last_start = start
            last_length = log_text.len - start
            has_line = true
    var result = string.String.create()
    if has_line:
        append_inspect(ref_of(result), log_text.slice(last_start, last_length))
    else:
        result.append("nil")
    return result


function collect_plan_views(text_value: str) -> vec.Vec[str]:
    var rows = vec.Vec[str].create()
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text_value.len:
        if text_value.byte_at(index) == 10:
            var end = index
            if end > start and text_value.byte_at(end - 1) == 13:
                end -= 1
            let line = text_value.slice(start, end - start)
            if line.starts_with("plan: "):
                rows.push(line)
            start = index + 1
        index += 1
    if start < text_value.len:
        var end = text_value.len
        if end > start and text_value.byte_at(end - 1) == 13:
            end -= 1
        let line = text_value.slice(start, end - start)
        if line.starts_with("plan: "):
            rows.push(line)
    return rows


function last_plan_block(log_text: str) -> vec.Vec[string.String]:
    var views = collect_plan_views(log_text)
    var has_start = false
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index < views.len():
        let item = views.get(index) else:
            break
        if unsafe: read(item).starts_with("plan: mode="):
            has_start = true
            start = index
        index += 1
    var result = vec.Vec[string.String].create()
    if has_start:
        var si = start
        while si < views.len():
            let item = views.get(si) else:
                break
            result.push(string.String.from_str(unsafe: read(item)))
            si += 1
    views.release()
    return result


function plan_contains(lines: ref[vec.Vec[string.String]], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < lines.len():
        let item = lines.get(index) else:
            break
        if unsafe: read(item).as_str().equal(needle):
            return true
        index += 1
    return false


function append_plan_inspect(buffer: ref[string.String], lines: ref[vec.Vec[string.String]]) -> void:
    append_string_array_inspect(buffer, lines)


function release_string_list(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    values.release()


function read_log(path: str) -> string.String:
    match fs.read_text(path):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            return string.String.create()


function monotonic_ms() -> double:
    var ts = zero[time.TimeSpec]
    let rc = time.monotonic(ref_of(ts))
    if rc != 0:
        return 0.0
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1000000.0


function round_ms(value: double) -> int:
    return int<-(value + 0.5)


function wait_for_watch_started(log_path: str, app: str, timeout_ms: int) -> bool:
    let deadline = monotonic_ms() + double<-timeout_ms
    while monotonic_ms() < deadline:
        var log_text = read_log(log_path)
        let ready = log_text.as_str().contains_substring("watching") and file_executable(app)
        log_text.release()
        if ready:
            return true
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
    return false


function wait_for_log_markers(
    log_path: str,
    first: str,
    second: str,
    timeout_ms: int,
) -> bool:
    let deadline = monotonic_ms() + double<-timeout_ms
    while monotonic_ms() < deadline:
        var log_text = read_log(log_path)
        var ready = log_text.as_str().contains_substring(first)
        if ready and second.len > 0:
            ready = log_text.as_str().contains_substring(second)
        log_text.release()
        if ready:
            return true
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
    return false


function wait_for_ready_count(log_path: str, wanted: ptr_uint, timeout_ms: int) -> bool:
    let deadline = monotonic_ms() + double<-timeout_ms
    while monotonic_ms() < deadline:
        var log_text = read_log(log_path)
        let count = count_substring(log_text.as_str(), "watch: ready")
        log_text.release()
        if count >= wanted:
            return true
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
    return false


function proc_metric(pid: int, name: str) -> int:
    var path = string.String.create()
    defer: path.release()
    path.append_format(f"/proc/#{pid}/status")
    match fs.read_text(path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return 0
        Result.success as payload:
            var text_value = payload.value
            defer: text_value.release()
            let content = text_value.as_str()
            var line_start: ptr_uint = 0
            var index: ptr_uint = 0
            while index <= content.len:
                let at_end = index == content.len
                let newline = not at_end and content.byte_at(index) == 10
                if at_end or newline:
                    var stop = index
                    if stop > line_start and content.byte_at(stop - 1) == 13:
                        stop -= 1
                    let line = content.slice(line_start, stop - line_start)
                    if line.starts_with(name) and line.len > name.len and line.byte_at(name.len) == 58:
                        var position = name.len + 1
                        let whitespace_start = position
                        while position < line.len and (
                            line.byte_at(position) == 32 or line.byte_at(position) == 9
                        ):
                            position += 1
                        if position > whitespace_start:
                            var value: int = 0
                            var digits: ptr_uint = 0
                            while position < line.len:
                                let byte_value = line.byte_at(position)
                                if byte_value < 48 or byte_value > 57:
                                    break
                                let digit = int<-byte_value - 48
                                value = value * 10 + digit
                                position += 1
                                digits += 1
                            if digits > 0:
                                return value
                    if at_end:
                        break
                    line_start = index + 1
                index += 1
            return 0


function fd_count(pid: int) -> int:
    var path = string.String.create()
    defer: path.release()
    path.append_format(f"/proc/#{pid}/fd")
    match fs.list_entries(path.as_str()):
        Result.success as payload:
            var entries = payload.value
            let count = int<-entries.len()
            entries.release()
            return count
        Result.failure as failure:
            var error = failure.error
            error.release()
            return 0


function is_numeric_str(value: str) -> bool:
    if value.len == 0:
        return false
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value < 48 or byte_value > 57:
            return false
        index += 1
    return true


function proc_cmdline_has_arg(data: span[ubyte], path: str) -> bool:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= data.len:
        let at_end = index == data.len
        let separator = not at_end and (unsafe: read(data.data + index)) == 0
        if at_end or separator:
            let segment_length = index - start
            if segment_length == path.len:
                var matched = true
                var offset: ptr_uint = 0
                while offset < segment_length:
                    if (unsafe: read(data.data + start + offset)) != path.byte_at(offset):
                        matched = false
                        break
                    offset += 1
                if matched:
                    return true
            if at_end:
                return false
            start = index + 1
        index += 1
    return false


function live_watchers(path: str) -> vec.Vec[string.String]:
    var result = vec.Vec[string.String].create()
    var self_text = common_mod.int_string(sys_ops.getpid())
    defer: self_text.release()
    match fs.list_entries("/proc"):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success as payload:
            var entries = payload.value
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as name:
                        let name_text = name.value
                        if is_numeric_str(name_text) and not name_text.equal(self_text.as_str()):
                            var cmd_path = string.String.create()
                            cmd_path.append("/proc/")
                            cmd_path.append(name_text)
                            cmd_path.append("/cmdline")
                            match fs.read_bytes(cmd_path.as_str()):
                                Result.success as bytes_payload:
                                    var data = bytes_payload.value
                                    if proc_cmdline_has_arg(data.as_span(), path):
                                        result.push(string.String.from_str(cmd_path.as_str()))
                                    data.release()
                                Result.failure as read_failure:
                                    var read_error = read_failure.error
                                    read_error.release()
                            cmd_path.release()
                    Option.none:
                        pass
                index += 1
            entries.release()
    result.sort_by(proc(
        left: ptr[string.String], right: ptr[string.String]
    ) -> int: unsafe: read(left).as_str().compare(unsafe: read(right).as_str()))
    return result


function run_binary(path: str) -> process_mod.CaptureResult:
    let command = array[str, 1](path)
    match process_mod.capture(command.as_span()):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("error: command failed: ")
            message.append(error.message.as_str())
            error.release()
            return process_mod.CaptureResult(
                stdout = string.String.create(),
                stderr = message,
                status = process_mod.ExitStatus(exit_code = -1, term_signal = 0),
            )


function capture_release(capture: ref[process_mod.CaptureResult]) -> void:
    capture.stdout.release()
    capture.stderr.release()


function matched_exit(capture: process_mod.CaptureResult, expected: int) -> bool:
    return capture.status.term_signal == 0 and capture.status.exit_code == long<-expected


function append_run_failure(
    buffer: ref[string.String],
    label: str,
    capture: process_mod.CaptureResult,
    expected: int,
) -> void:
    buffer.append(label)
    buffer.append(" ")
    append_inspect(buffer, capture.stdout.as_str())
    buffer.push_byte(47)
    append_exit_status(buffer, capture.status.exit_code, capture.status.term_signal)
    buffer.append(" expected ")
    append_int_value(buffer, expected)
    buffer.append(" (stderr=")
    append_inspect(buffer, capture.stderr.as_str())
    buffer.push_byte(41)


function spawn_watcher(
    root: str,
    self_bin: str,
    main: str,
    app: str,
    include_dir: str,
    explain: bool,
    log_path: str,
) -> int:
    var args = vec.Vec[string.String].create()
    args.push(string.String.from_str("bash"))
    args.push(string.String.from_str("-c"))
    args.push(string.String.from_str(
        "log=\"$1\"; shift; exec >\"$log\" 2>&1; exec \"$@\""
    ))
    args.push(string.String.from_str("bash"))
    args.push(string.String.from_str(log_path))
    args.push(string.String.from_str(self_bin))
    args.push(string.String.from_str("watch"))
    args.push(string.String.from_str(main))
    args.push(string.String.from_str("--interval"))
    args.push(string.String.from_str("50"))
    args.push(string.String.from_str("-o"))
    args.push(string.String.from_str(app))
    args.push(string.String.from_str("-I"))
    args.push(string.String.from_str(include_dir))
    if explain:
        args.push(string.String.from_str("--explain"))
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    var pid: int = -1
    match process_mod.spawn_detached_in(views.as_span(), root):
        Result.success as payload:
            pid = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
    views.release()
    common_mod.release_arg_strings(ref_of(args))
    return pid


function terminate_watcher(pid: int) -> void:
    if pid <= 0:
        return
    let _ = sys_ops.kill(-pid, SIGTERM)
    var status: int = 0
    var waited: ptr_uint = 0
    while waited < WATCH_GROUP_WAIT_MS:
        let result = libc.wait_process(pid, ptr_of(status), 1)
        if result != 0:
            return
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
        waited += POLL_INTERVAL_MS
    let _ = sys_ops.kill(-pid, SIGKILL)
    var final_status: int = 0
    let _ = libc.wait_process(pid, ptr_of(final_status), 0)


function run_watch_gate(
    root: str,
    self_bin: str,
    soak: int,
    failures: ref[FailureList],
    leaf: ref[LeafLatency],
) -> void:
    var dir = create_temp_dir_or_die("mtc-watch-gate-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "lib.mt")
    defer: lib.release()
    var core = path_ops.join(dir.as_str(), "core.mt")
    defer: core.release()
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var app = path_ops.join(dir.as_str(), "app")
    defer: app.release()
    var log_path = path_ops.join(dir.as_str(), "watch.log")
    defer: log_path.release()
    common_mod.write_text_required(lib.as_str(), "public function value() -> int:\n    return 1\n")
    common_mod.write_text_required(core.as_str(), "public function base() -> int:\n    return 10\n")
    common_mod.write_text_required(
        main.as_str(),
        "import lib\nimport core\n\nfunction main() -> int:\n    return lib.value() + core.base()\n",
    )
    common_mod.write_text_required(log_path.as_str(), "")

    let pid = spawn_watcher(
        root, self_bin, main.as_str(), app.as_str(), dir.as_str(), true, log_path.as_str()
    )
    if pid < 0:
        failure_add(failures, "failed to spawn watcher")
        return

    var timed_out = false
    var initial_cache = CacheCounts(found = false, parse = 0, analysis = 0)
    var leaf_cache = CacheCounts(found = false, parse = 0, analysis = 0)
    var core_cache = CacheCounts(found = false, parse = 0, analysis = 0)
    var baseline_rss: int = 0
    var baseline_fds: int = 0

    if not wait_for_watch_started(log_path.as_str(), app.as_str(), WAIT_TIMEOUT_MS):
        failure_add(failures, "timed out waiting for initial build")
        timed_out = true

    if not timed_out:
        var run = run_binary(app.as_str())
        if not (run.stdout.is_empty() and matched_exit(run, 11)):
            var message = string.String.create()
            append_run_failure(ref_of(message), "initial run", run, 11)
            failure_add(failures, message.as_str())
            message.release()
        capture_release(ref_of(run))
        var log_text = read_log(log_path.as_str())
        initial_cache = last_cache_counts(log_text.as_str())
        log_text.release()
        if not initial_cache.found:
            failure_add(failures, "initial build did not report ModuleCache counters")
        baseline_rss = proc_metric(pid, "VmRSS")
        baseline_fds = fd_count(pid)

        # Leaf edit: only lib and its dependent main re-analyze.
        let started_ms = monotonic_ms()
        common_mod.write_text_required(lib.as_str(), "public function value() -> int:\n    return 2\n")
        if not wait_for_ready_count(log_path.as_str(), 2, WAIT_TIMEOUT_MS):
            failure_add(failures, "timed out waiting for leaf rebuild")
            timed_out = true
        if not timed_out:
            let elapsed_ms = monotonic_ms() - started_ms
            leaf.set = true
            leaf.value = round_ms(elapsed_ms)
            var leaf_run = run_binary(app.as_str())
            if not (leaf_run.stdout.is_empty() and matched_exit(leaf_run, 12)):
                var message = string.String.create()
                append_run_failure(ref_of(message), "leaf run", leaf_run, 12)
                failure_add(failures, message.as_str())
                message.release()
            capture_release(ref_of(leaf_run))
            var leaf_log = read_log(log_path.as_str())
            leaf_cache = last_cache_counts(leaf_log.as_str())
            if (
                initial_cache.found and leaf_cache.found
                and not (
                    leaf_cache.parse > initial_cache.parse
                    and leaf_cache.analysis > initial_cache.analysis
                )
            ):
                var message = string.String.create()
                message.append("leaf edit did not advance ModuleCache counters: ")
                append_cache_inspect(ref_of(message), initial_cache)
                message.append(" -> ")
                append_cache_inspect(ref_of(message), leaf_cache)
                failure_add(failures, message.as_str())
                message.release()
            if not log_has_split_compiled(leaf_log.as_str(), 1):
                var message = string.String.create()
                message.append("leaf edit did not compile exactly one object: ")
                var split_line = last_split_line_inspect(leaf_log.as_str())
                message.append(split_line.as_str())
                split_line.release()
                failure_add(failures, message.as_str())
                message.release()
            var plan = last_plan_block(leaf_log.as_str())
            let plan_ok = (
                plan_contains(
                    ref_of(plan), "plan: unit main frontend=source lowering=interface unit-c=hit object=hit"
                )
                and plan_contains(
                    ref_of(plan), "plan: unit lib frontend=source lowering=full unit-c=miss object=miss"
                )
                and plan_contains(
                    ref_of(plan),
                    "plan: unit core frontend=source lowering=interface unit-c=hit object=hit",
                )
            )
            if not plan_ok:
                var message = string.String.create()
                message.append("leaf explain plan missing interface reuse/regeneration: ")
                append_plan_inspect(ref_of(message), ref_of(plan))
                failure_add(failures, message.as_str())
                message.release()
            release_string_list(ref_of(plan))
            leaf_log.release()

    if not timed_out:
        # Core edit: an imported module outside the leaf changes.
        common_mod.write_text_required(core.as_str(), "public function base() -> int:\n    return 20\n")
        if not wait_for_ready_count(log_path.as_str(), 3, WAIT_TIMEOUT_MS):
            failure_add(failures, "timed out waiting for core rebuild")
            timed_out = true
        if not timed_out:
            var core_run = run_binary(app.as_str())
            if not (core_run.stdout.is_empty() and matched_exit(core_run, 22)):
                var message = string.String.create()
                append_run_failure(ref_of(message), "core run", core_run, 22)
                failure_add(failures, message.as_str())
                message.release()
            capture_release(ref_of(core_run))
            var core_log = read_log(log_path.as_str())
            core_cache = last_cache_counts(core_log.as_str())
            core_log.release()
            if (
                leaf_cache.found and core_cache.found
                and not (
                    core_cache.parse > leaf_cache.parse
                    and core_cache.analysis > leaf_cache.analysis
                )
            ):
                var message = string.String.create()
                message.append("core edit did not advance ModuleCache counters: ")
                append_cache_inspect(ref_of(message), leaf_cache)
                message.append(" -> ")
                append_cache_inspect(ref_of(message), core_cache)
                failure_add(failures, message.as_str())
                message.release()

    if not timed_out:
        # No-op save: metadata changes, content does not.  The cache must not
        # re-parse or re-analyze, and every object must come from object cache.
        common_mod.write_text_required(lib.as_str(), "public function value() -> int:\n    return 2\n")
        if not wait_for_ready_count(log_path.as_str(), 4, WAIT_TIMEOUT_MS):
            failure_add(failures, "timed out waiting for no-op rebuild")
            timed_out = true
        if not timed_out:
            var noop_run = run_binary(app.as_str())
            if not (noop_run.stdout.is_empty() and matched_exit(noop_run, 22)):
                var message = string.String.create()
                append_run_failure(ref_of(message), "no-op run", noop_run, 22)
                failure_add(failures, message.as_str())
                message.release()
            capture_release(ref_of(noop_run))
            var noop_log = read_log(log_path.as_str())
            let noop_cache = last_cache_counts(noop_log.as_str())
            if (
                core_cache.found and noop_cache.found
                and (
                    noop_cache.parse != core_cache.parse
                    or noop_cache.analysis != core_cache.analysis
                )
            ):
                var message = string.String.create()
                message.append("no-op save re-parsed/re-analyzed: ")
                append_cache_inspect(ref_of(message), core_cache)
                message.append(" -> ")
                append_cache_inspect(ref_of(message), noop_cache)
                failure_add(failures, message.as_str())
                message.release()
            if not log_has_split_compiled(noop_log.as_str(), 0):
                var message = string.String.create()
                message.append("no-op save did not reuse all objects: ")
                var split_line = last_split_line_inspect(noop_log.as_str())
                message.append(split_line.as_str())
                split_line.release()
                failure_add(failures, message.as_str())
                message.release()
            noop_log.release()

    if not timed_out:
        var iteration: int = 0
        while iteration < soak:
            let value = iteration + 3
            var lib_source = string.String.create()
            lib_source.append_format(f"public function value() -> int:\n    return #{value}\n")
            common_mod.write_text_required(lib.as_str(), lib_source.as_str())
            lib_source.release()
            var matched = false
            var matched_out_empty = true
            var matched_out = string.String.create()
            var matched_err = string.String.create()
            let deadline = monotonic_ms() + double<-WAIT_TIMEOUT_MS
            while monotonic_ms() < deadline:
                var run = run_binary(app.as_str())
                if matched_exit(run, 20 + value):
                    matched = true
                    matched_out_empty = run.stdout.is_empty()
                    if not matched_out_empty:
                        matched_out.release()
                        matched_out = string.String.from_str(run.stdout.as_str())
                    matched_err.release()
                    matched_err = string.String.from_str(run.stderr.as_str())
                    capture_release(ref_of(run))
                    break
                capture_release(ref_of(run))
                let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
            if not matched:
                var message = string.String.create()
                message.append("timed out waiting for soak rebuild ")
                append_int_value(ref_of(message), iteration + 1)
                failure_add(failures, message.as_str())
                message.release()
                matched_out.release()
                matched_err.release()
                timed_out = true
                break
            if not matched_out_empty:
                var message = string.String.create()
                message.append("soak ")
                append_int_value(ref_of(message), iteration + 1)
                message.push_byte(32)
                append_inspect(ref_of(message), matched_out.as_str())
                message.push_byte(47)
                append_int_value(ref_of(message), 20 + value)
                message.append(" expected ")
                append_int_value(ref_of(message), 20 + value)
                message.append(" (stderr=")
                append_inspect(ref_of(message), matched_err.as_str())
                message.push_byte(41)
                failure_add(failures, message.as_str())
                message.release()
                matched_out.release()
                matched_err.release()
                break
            matched_out.release()
            matched_err.release()
            iteration += 1

    if not timed_out:
        let final_rss = proc_metric(pid, "VmRSS")
        let final_fds = fd_count(pid)
        if final_rss > baseline_rss + 4096:
            var message = string.String.create()
            message.append("watcher RSS grew ")
            append_int_value(ref_of(message), final_rss - baseline_rss)
            message.append(" KiB across ")
            append_int_value(ref_of(message), soak)
            message.append(" rebuilds")
            failure_add(failures, message.as_str())
            message.release()
        if final_fds > baseline_fds + 4:
            var message = string.String.create()
            message.append("watcher FD count grew ")
            append_int_value(ref_of(message), final_fds - baseline_fds)
            message.append(" across ")
            append_int_value(ref_of(message), soak)
            message.append(" rebuilds")
            failure_add(failures, message.as_str())
            message.release()
        if leaf.value > 20000:
            var message = string.String.create()
            message.append("leaf edit-to-build latency was ")
            append_int_value(ref_of(message), leaf.value)
            message.append(" ms")
            failure_add(failures, message.as_str())
            message.release()

    terminate_watcher(pid)
    var stale = live_watchers(main.as_str())
    if stale.len() > 0:
        var message = string.String.create()
        message.append("stale watcher/build process remains: ")
        append_string_array_inspect(ref_of(message), ref_of(stale))
        failure_add(failures, message.as_str())
        message.release()
    release_string_list(ref_of(stale))
    if failures.items.len() > 0:
        var log_text = read_log(log_path.as_str())
        print_stderr_ruby_line(log_text.as_str())
        log_text.release()
        var path_message = string.String.create()
        path_message.append("watch log: ")
        path_message.append(log_path.as_str())
        io.print_err_line(path_message.as_str())
        path_message.release()


function run_asset_gate(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-watch-assets-")
    defer: remove_temp_directory(dir.as_str())
    var src = path_ops.join(dir.as_str(), "src")
    defer: src.release()
    var assets = path_ops.join(dir.as_str(), "assets")
    defer: assets.release()
    ensure_directory(src.as_str())
    ensure_directory(assets.as_str())
    var main = path_ops.join(src.as_str(), "main.mt")
    defer: main.release()
    var asset = path_ops.join(assets.as_str(), "data.txt")
    defer: asset.release()
    var app = path_ops.join(dir.as_str(), "app")
    defer: app.release()
    var log_path = path_ops.join(dir.as_str(), "watch.log")
    defer: log_path.release()
    var package_path = path_ops.join(dir.as_str(), "package.toml")
    defer: package_path.release()
    common_mod.write_text_required(package_path.as_str(), <<-TOML
        [package]
        name = "watch_assets"
        version = "0.1.0"
        source_root = "src"

        [build]
        entry = "src/main.mt"
        assets = "assets"
    TOML
    )
    common_mod.write_text_required(main.as_str(), "function main() -> int:\n    return 0\n")
    common_mod.write_text_required(asset.as_str(), "one\n")
    common_mod.write_text_required(log_path.as_str(), "")

    let pid = spawn_watcher(
        root, self_bin, main.as_str(), app.as_str(), dir.as_str(), false, log_path.as_str()
    )
    if pid < 0:
        failure_add(failures, "asset watch: failed to spawn watcher")
        return

    var timed_out = false
    if not wait_for_log_markers(
        log_path.as_str(), "source/asset file(s)", "watch: ready", WAIT_TIMEOUT_MS
    ):
        failure_add(failures, "asset watch: timed out waiting for asset watch initial build")
        timed_out = true
    if not timed_out:
        common_mod.write_text_required(asset.as_str(), "two\n")
        if not wait_for_ready_count(log_path.as_str(), 2, WAIT_TIMEOUT_MS):
            failure_add(failures, "asset watch: timed out waiting for asset-triggered rebuild")
            timed_out = true
        if not timed_out:
            var log_text = read_log(log_path.as_str())
            if not log_text.as_str().contains_substring("change detected; rebuilding"):
                failure_add(failures, "asset edit did not report a change")
            log_text.release()
    terminate_watcher(pid)
    if failures.items.len() > 0:
        var log_text = read_log(log_path.as_str())
        var message = string.String.create()
        message.append("asset watch log:\n")
        message.append(log_text.as_str())
        failure_add(failures, message.as_str())
        message.release()
        log_text.release()


function spawn_supervision_watcher(
    root: str,
    self_bin: str,
    include_dir: str,
    log_path: str,
) -> int:
    var args = vec.Vec[string.String].create()
    args.push(string.String.from_str("bash"))
    args.push(string.String.from_str("-c"))
    args.push(string.String.from_str("log=\"$1\"; shift; exec >\"$log\" 2>&1; exec \"$@\""))
    args.push(string.String.from_str("bash"))
    args.push(string.String.from_str(log_path))
    args.push(string.String.from_str(self_bin))
    args.push(string.String.from_str("watch"))
    args.push(string.String.from_str("--run"))
    args.push(string.String.from_str("--restart"))
    args.push(string.String.from_str("--interval"))
    args.push(string.String.from_str("50"))
    args.push(string.String.from_str("-I"))
    args.push(string.String.from_str(include_dir))
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    var pid: int = -1
    match process_mod.spawn_detached_in(views.as_span(), root):
        Result.success as payload:
            pid = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
    views.release()
    common_mod.release_arg_strings(ref_of(args))
    return pid


function interrupt_watcher(pid: int) -> bool:
    let _ = sys_ops.kill(pid, 2)
    var status: int = 0
    var waited: ptr_uint = 0
    while waited < 6000:
        let result = libc.wait_process(pid, ptr_of(status), 1)
        if result != 0:
            return true
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
        waited += POLL_INTERVAL_MS
    let _ = sys_ops.kill(pid, SIGKILL)
    var final_status: int = 0
    let _ = libc.wait_process(pid, ptr_of(final_status), 0)
    return false


function write_marker_source(path: str, marker: str) -> void:
    var source = string.String.create()
    defer: source.release()
    source.append("import std.stdio as stdio\nimport std.time as time\n\n\n")
    source.append("function main() -> int:\n")
    source.append("    stdio.print_line(\"START_")
    source.append(marker)
    source.append("\")\n    let _ = stdio.file_flush(null)\n")
    source.append("    var frame: ptr_uint = 0\n")
    source.append("    while frame < 10000:\n")
    source.append("        stdio.print_line(\"TICK_")
    source.append(marker)
    source.append("\")\n        let _ = stdio.file_flush(null)\n")
    source.append("        time.sleep_milliseconds(100)\n        frame += 1\n")
    source.append("    return 0\n")
    common_mod.write_text_required(path, source.as_str())


function wait_for_log_count(log_path: str, needle: str, wanted: ptr_uint, timeout_ms: int) -> bool:
    let deadline = monotonic_ms() + double<-timeout_ms
    while monotonic_ms() < deadline:
        var log_text = read_log(log_path)
        let count = count_substring(log_text.as_str(), needle)
        log_text.release()
        if count >= wanted:
            return true
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
    return false


function log_count_now(log_path: str, needle: str) -> ptr_uint:
    var log_text = read_log(log_path)
    let count = count_substring(log_text.as_str(), needle)
    log_text.release()
    return count


function wait_for_executable(path: str, timeout_ms: int) -> bool:
    let deadline = monotonic_ms() + double<-timeout_ms
    while monotonic_ms() < deadline:
        if file_executable(path):
            return true
        let _ = time.sleep_milliseconds(POLL_INTERVAL_MS)
    return false


function run_supervision_gate(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-watch-supervision-")
    defer: remove_temp_directory(dir.as_str())
    var src = path_ops.join(dir.as_str(), "src")
    defer: src.release()
    var assets = path_ops.join(dir.as_str(), "assets")
    defer: assets.release()
    var include_dir = path_ops.join(dir.as_str(), "include_dir")
    defer: include_dir.release()
    ensure_directory(src.as_str())
    ensure_directory(assets.as_str())
    ensure_directory(include_dir.as_str())
    var main_path = path_ops.join(src.as_str(), "main.mt")
    defer: main_path.release()
    var asset_path = path_ops.join(assets.as_str(), "data.txt")
    defer: asset_path.release()
    var include_path = path_ops.join(include_dir.as_str(), "extra.mt")
    defer: include_path.release()
    var package_path = path_ops.join(dir.as_str(), "package.toml")
    defer: package_path.release()
    var output_path = path_ops.join(dir.as_str(), "build/bin/linux/debug/watch_supervision")
    defer: output_path.release()
    var log_path = path_ops.join(dir.as_str(), "watch.log")
    defer: log_path.release()
    common_mod.write_text_required(package_path.as_str(), <<-TOML
        [package]
        name = "watch_supervision"
        version = "0.1.0"
        source_root = "src"

        [build]
        entry = "src/main.mt"
        assets = "assets"
    TOML
    )
    common_mod.write_text_required(asset_path.as_str(), "one\n")
    common_mod.write_text_required(include_path.as_str(), "public function extra() -> int:\n    return 1\n")
    write_marker_source(main_path.as_str(), "A")
    common_mod.write_text_required(log_path.as_str(), "")

    let pid = spawn_supervision_watcher(dir.as_str(), self_bin, include_dir.as_str(), log_path.as_str())
    if pid < 0:
        failure_add(failures, "watch supervision: failed to spawn watcher")
        return
    var timed_out = false
    if not wait_for_executable(output_path.as_str(), WAIT_TIMEOUT_MS):
        failure_add(failures, "watch supervision: timed out waiting for default build output under build/")
        timed_out = true
    if not timed_out and not wait_for_log_count(log_path.as_str(), "START_A", 1, WAIT_TIMEOUT_MS):
        failure_add(failures, "watch supervision: initial child START_A not observed")
        timed_out = true
    if not timed_out:
        let a_ticks_before = log_count_now(log_path.as_str(), "TICK_A")
        if a_ticks_before == 0:
            failure_add(failures, "watch supervision: initial child produced no ticks")
        # Edit while A is alive; restarted watcher must replace A with B once.
        write_marker_source(main_path.as_str(), "B")
        if not wait_for_log_count(log_path.as_str(), "START_B", 1, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: START_B not observed after edit")
            timed_out = true
    if not timed_out:
        let _ = time.sleep_milliseconds(300)
        let a_count = log_count_now(log_path.as_str(), "TICK_A")
        let _ = time.sleep_milliseconds(300)
        let a_count_later = log_count_now(log_path.as_str(), "TICK_A")
        if a_count_later != a_count:
            failure_add(failures, "watch supervision: old child A kept running after restart")
        if log_count_now(log_path.as_str(), "START_B") != 1:
            failure_add(failures, "watch supervision: B started more than once")
        # Compile error: previous child B must stay alive.
        common_mod.write_text_required(main_path.as_str(), "function main() -> int:\n    return \"bad\"\n")
        if not wait_for_log_count(log_path.as_str(), "error[sema/error]", 1, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: compile error not reported")
            timed_out = true
    if not timed_out:
        let b_before = log_count_now(log_path.as_str(), "TICK_B")
        let _ = time.sleep_milliseconds(500)
        let b_after = log_count_now(log_path.as_str(), "TICK_B")
        if b_after <= b_before:
            failure_add(failures, "watch supervision: previous child did not survive compile failure")
        if log_count_now(log_path.as_str(), "START_B") != 1:
            failure_add(failures, "watch supervision: B restarted during compile failure")
        # Repair to C: B must stop and C start exactly once.
        write_marker_source(main_path.as_str(), "C")
        if not wait_for_log_count(log_path.as_str(), "START_C", 1, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: START_C not observed after repair")
            timed_out = true
    if not timed_out:
        let _ = time.sleep_milliseconds(300)
        let b_count = log_count_now(log_path.as_str(), "TICK_B")
        let _ = time.sleep_milliseconds(300)
        let b_count_later = log_count_now(log_path.as_str(), "TICK_B")
        if b_count_later != b_count:
            failure_add(failures, "watch supervision: B kept running after repair to C")
        if log_count_now(log_path.as_str(), "START_C") != 1:
            failure_add(failures, "watch supervision: C started more than once")
        # Asset change rebuilds and restarts the child once.
        let ready_before_asset = log_count_now(log_path.as_str(), "watch: ready")
        common_mod.write_text_required(asset_path.as_str(), "two\n")
        if not wait_for_log_count(log_path.as_str(), "watch: ready", ready_before_asset + 1, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: asset change did not rebuild")
        if not wait_for_log_count(log_path.as_str(), "START_C", 2, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: asset rebuild did not restart child")
        # Include-root edit triggers a rebuild too.
        let ready_before_include = log_count_now(log_path.as_str(), "watch: ready")
        common_mod.write_text_required(include_path.as_str(), "public function extra() -> int:\n    return 2\n")
        if not wait_for_log_count(log_path.as_str(), "watch: ready", ready_before_include + 1, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: include-root edit did not rebuild")
        # Fast consecutive edits settle on the last version.
        write_marker_source(main_path.as_str(), "D")
        write_marker_source(main_path.as_str(), "E")
        if not wait_for_log_count(log_path.as_str(), "START_E", 1, WAIT_TIMEOUT_MS):
            failure_add(failures, "watch supervision: fast edit did not settle on E")
        else:
            let e_count = log_count_now(log_path.as_str(), "TICK_E")
            let _ = time.sleep_milliseconds(300)
            if log_count_now(log_path.as_str(), "TICK_E") <= e_count:
                failure_add(failures, "watch supervision: final child E not ticking")
        if log_count_now(log_path.as_str(), "START_D") > 1:
            failure_add(failures, "watch supervision: fast edit restarted D repeatedly")
    if not interrupt_watcher(pid):
        failure_add(failures, "watch supervision: watcher did not exit on SIGINT")
    let _ = time.sleep_milliseconds(200)
    var stale = live_watchers(output_path.as_str())
    if stale.len() > 0:
        failure_add(failures, "watch supervision: managed child remained after interrupt")
    release_string_list(ref_of(stale))
    if failures.items.len() > 0:
        var log_text = read_log(log_path.as_str())
        var message = string.String.create()
        message.append("watch supervision log (tail):\n")
        let tail_start = if log_text.as_str().len > 3000: log_text.as_str().len - 3000 else: 0
        message.append(log_text.as_str().slice(tail_start, log_text.as_str().len - tail_start))
        failure_add(failures, message.as_str())
        message.release()
        log_text.release()


function default_self_bin() -> str:
    return "build/stage2/mtc"


function is_strict_int_str(value: str) -> bool:
    if value.len == 0:
        return false
    var index: ptr_uint = 0
    if value.byte_at(0) == 43 or value.byte_at(0) == 45:
        index = 1
    if index >= value.len:
        return false
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value < 48 or byte_value > 57:
            return false
        index += 1
    return true


function usage() -> void:
    io.print_line("usage: mtc-tools watch_smoke [--self PATH] [--soak N]")


public function run(args: span[str]) -> int:
    var self_arg: str = default_self_bin()
    var soak = 0
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index < args.len:
                self_arg = unsafe: read(args.data + index)
                index += 1
            else:
                self_arg = ""
        else if argument == "--soak":
            if index >= args.len:
                io.print_err_line("error: missing value for --soak")
                return 1
            let soak_text = unsafe: read(args.data + index)
            if not is_strict_int_str(soak_text):
                io.print_err_line("error: invalid value for --soak")
                return 1
            soak = parse_mod.parse_int(soak_text, 10)
            index += 1
        else if argument == "-h" or argument == "--help":
            usage()
            return 0
        else:
            var message = string.String.create()
            message.append("error: unknown argument ")
            message.append(argument)
            io.print_err_line(message.as_str())
            message.release()
            return 2

    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = expand_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not file_executable(self_path.as_str()):
        var message = string.String.create()
        message.append("error: compiler not executable: ")
        message.append(self_path.as_str())
        io.print_err_line(message.as_str())
        message.release()
        return 2

    var failures = failures_create()
    defer: failures_release(ref_of(failures))
    var leaf = LeafLatency(set = false, value = 0)
    run_watch_gate(root.as_str(), self_path.as_str(), soak, ref_of(failures), ref_of(leaf))
    run_asset_gate(root.as_str(), self_path.as_str(), ref_of(failures))
    run_supervision_gate(root.as_str(), self_path.as_str(), ref_of(failures))
    if failures.items.len() == 0:
        var summary = string.String.create()
        summary.append("watch smoke: initial + leaf + core + no-op + ")
        append_int_value(ref_of(summary), soak)
        summary.append(" rebuilds OK (leaf ")
        append_int_value(ref_of(summary), leaf.value)
        summary.append(" ms)")
        io.print_line(summary.as_str())
        summary.release()
        return 0
    var failure_index: ptr_uint = 0
    while failure_index < failures.items.len():
        let item = failures.items.get(failure_index) else:
            break
        var line = string.String.create()
        line.append("FAIL: ")
        line.append(unsafe: read(item).as_str())
        print_stderr_ruby_line(line.as_str())
        line.release()
        failure_index += 1
    return 1
