## split_build — native Milk Tea split-build gate.
##
## Proves that multi-TU `--split` emission is behaviorally identical to the
## single-file build and that the split-built compiler still passes both
## in-language suites.  Invoked through a subcommand wrapper: index 2 starts
## the option scan (args[0] is the executable, args[1] the dummy token).
##
## Usage:
##   mtc-tools split_build [--self PATH] [--quick] [--jobs N]

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.parse as parse_mod
import std.process as process_mod
import std.time as time
import common as common_mod
import split_build_sys as sys_ops


struct FailureList:
    items: vec.Vec[string.String]


struct Stats:
    found: bool
    reused: ptr_uint
    compiled: ptr_uint


struct ParsedNumber:
    value: ptr_uint
    next: ptr_uint


struct BuildResult:
    success: bool
    exit_code: long
    term_signal: int
    output: string.String


function failures_create() -> FailureList:
    return FailureList(items = vec.Vec[string.String].create())


function print_stdout_ruby_line(value: str) -> void:
    if value.len == 0:
        io.print_line("")
        return
    io.print(value)
    if value.byte_at(value.len - 1) != 10:
        io.print("\n")


function failure_add(failures: ref[FailureList], name: str, message: str) -> void:
    var line = string.String.create()
    line.append(name)
    line.append(": ")
    line.append(message)
    failures.items.push(line)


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


function append_uint_array_inspect(buffer: ref[string.String], values: ref[vec.Vec[string.String]]) -> void:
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


function append_view_array_inspect(buffer: ref[string.String], values: ref[vec.Vec[str]]) -> void:
    buffer.push_byte(91)
    var index: ptr_uint = 0
    while index < values.len():
        if index > 0:
            buffer.append(", ")
        let item = values.get(index) else:
            break
        append_inspect(buffer, unsafe: read(item))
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


function parse_stats(text_value: str) -> Stats:
    let prefix = "split: "
    let middle = " object(s) reused, "
    let suffix = " compiled"
    var offset: ptr_uint = 0
    while true:
        let found = find_from(text_value, prefix, offset) else:
            break
        let index = found
        var cursor = index + prefix.len
        let reused = parse_digits_at(text_value, cursor) else:
            offset = index + 1
            continue
        cursor = reused.next
        if not text_value.starts_with_at(cursor, middle):
            offset = index + 1
            continue
        cursor += middle.len
        let compiled = parse_digits_at(text_value, cursor) else:
            offset = index + 1
            continue
        cursor = compiled.next
        if not text_value.starts_with_at(cursor, suffix):
            offset = index + 1
            continue
        return Stats(found = true, reused = reused.value, compiled = compiled.value)
    return Stats(found = false, reused = 0, compiled = 0)


function log_has_split_line(text_value: str, compiled: ptr_uint) -> bool:
    let prefix = "split: "
    let middle = " object(s) reused, "
    let suffix = " compiled"
    var offset: ptr_uint = 0
    while true:
        let found = find_from(text_value, prefix, offset) else:
            break
        let index = found
        var cursor = index + prefix.len
        let reused = parse_digits_at(text_value, cursor) else:
            offset = index + 1
            continue
        cursor = reused.next
        if not text_value.starts_with_at(cursor, middle):
            offset = index + 1
            continue
        cursor += middle.len
        let compiled_count = parse_digits_at(text_value, cursor) else:
            offset = index + 1
            continue
        cursor = compiled_count.next
        if not text_value.starts_with_at(cursor, suffix):
            offset = index + 1
            continue
        if compiled_count.value == compiled:
            return true
        offset = index + 1
    return false


function append_stats_text(buffer: ref[string.String], stats: Stats) -> void:
    if not stats.found:
        buffer.append("nil")
        return
    buffer.append("[")
    append_uint_value(buffer, stats.reused)
    buffer.append(", ")
    append_uint_value(buffer, stats.compiled)
    buffer.append("]")


function append_exit_status(buffer: ref[string.String], exit_code: long, term_signal: int) -> void:
    if term_signal == 0:
        append_int_value(buffer, int<-exit_code)


function append_status_field(buffer: ref[string.String], exit_code: long, term_signal: int) -> void:
    buffer.append("status=")
    append_exit_status(buffer, exit_code, term_signal)


function append_tail_text(buffer: ref[string.String], output: str, line_count: ptr_uint) -> void:
    var tail = common_mod.last_lines(output, line_count)
    buffer.append(tail.as_str())
    tail.release()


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


function plan_views_equal(actual: ref[vec.Vec[str]], expected: span[str]) -> bool:
    if actual.len() != expected.len:
        return false
    var index: ptr_uint = 0
    while index < expected.len:
        let actual_item = actual.get(index) else:
            return false
        if not unsafe: read(actual_item).equal(unsafe: read(expected.data + index)):
            return false
        index += 1
    return true


function check_plan(failures: ref[FailureList], name: str, output: str, expected: span[str]) -> void:
    var actual = collect_plan_views(output)
    if plan_views_equal(ref_of(actual), expected):
        actual.release()
        return
    var message = string.String.create()
    message.append("plan mismatch\nexpected:\n")
    var index: ptr_uint = 0
    while index < expected.len:
        if index > 0:
            message.push_byte(10)
        message.append(unsafe: read(expected.data + index))
        index += 1
    message.append("\nactual:\n")
    index = 0
    while index < actual.len():
        if index > 0:
            message.push_byte(10)
        let item = actual.get(index) else:
            break
        message.append(unsafe: read(item))
        index += 1
    message.push_byte(10)
    append_tail_text(ref_of(message), output, 8)
    failure_add(failures, name, message.as_str())
    message.release()
    actual.release()


function capture_command(root: str, cwd: str, command: span[str]) -> process_mod.CaptureResult:
    let environment = array[process_mod.EnvironmentEntry, 1](process_mod.EnvironmentEntry(
        name = "MILK_TEA_MODULE_ROOT",
        value = root,
    ))
    match process_mod.capture_inheriting_env(command, Option[str].some(value = cwd), environment.as_span()):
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


function run_build(root: str, command: span[str]) -> BuildResult:
    var capture = capture_command(root, root, command)
    var combined = string.String.create()
    combined.append(capture.stdout.as_str())
    combined.append(capture.stderr.as_str())
    let result = BuildResult(
        success = capture.status.exit_code == 0 and capture.status.term_signal == 0,
        exit_code = capture.status.exit_code,
        term_signal = capture.status.term_signal,
        output = combined,
    )
    capture.stdout.release()
    capture.stderr.release()
    return result


function build_release(build: ref[BuildResult]) -> void:
    build.output.release()


function same_exit_status(
    left_code: long,
    left_signal: int,
    right_code: long,
    right_signal: int,
) -> bool:
    if left_signal != 0 or right_signal != 0:
        return left_signal != 0 and right_signal != 0
    return left_code == right_code


function build_stats_failure(
    failures: ref[FailureList],
    name: str,
    build: BuildResult,
    stats: Stats,
    with_status: bool,
    tail_lines: ptr_uint,
) -> void:
    var message = string.String.create()
    if with_status:
        append_status_field(ref_of(message), build.exit_code, build.term_signal)
        message.append(" ")
    message.append("stats=")
    append_stats_text(ref_of(message), stats)
    if tail_lines > 0:
        message.append(" ")
        append_tail_text(ref_of(message), build.output.as_str(), tail_lines)
    failure_add(failures, name, message.as_str())
    message.release()


function stats_match(stats: Stats, reused: ptr_uint, compiled: ptr_uint) -> bool:
    return stats.found and stats.reused == reused and stats.compiled == compiled


function run_case(
    root: str,
    self_bin: str,
    name: str,
    source: str,
    failures: ref[FailureList],
) -> void:
    var dir = create_temp_dir_or_die("mtc-split-gate-")
    defer: remove_temp_directory(dir.as_str())
    var single = path_ops.join(dir.as_str(), "single")
    defer: single.release()
    var split = path_ops.join(dir.as_str(), "split")
    defer: split.release()
    let single_command = array[str, 9](
        self_bin, "build", "--single-file", source, "-I", root, "-o", single.as_str(), "--no-cache"
    )
    var single_build = run_build(root, single_command.as_span())
    if not single_build.success:
        var full_name = string.String.create()
        full_name.append(name)
        full_name.append("-single-build")
        var message = string.String.create()
        append_tail_text(ref_of(message), single_build.output.as_str(), 8)
        failure_add(failures, full_name.as_str(), message.as_str())
        message.release()
        full_name.release()
        build_release(ref_of(single_build))
        return
    build_release(ref_of(single_build))
    let split_command = array[str, 9](
        self_bin, "build", "--split", source, "-I", root, "-o", split.as_str(), "--no-cache"
    )
    var split_build = run_build(root, split_command.as_span())
    if not split_build.success:
        var full_name = string.String.create()
        full_name.append(name)
        full_name.append("-split-build")
        var message = string.String.create()
        append_tail_text(ref_of(message), split_build.output.as_str(), 8)
        failure_add(failures, full_name.as_str(), message.as_str())
        message.release()
        full_name.release()
        build_release(ref_of(split_build))
        return
    build_release(ref_of(split_build))
    let single_run_command = array[str, 1](single.as_str())
    let split_run_command = array[str, 1](split.as_str())
    var single_run = capture_command(root, root, single_run_command.as_span())
    var split_run = capture_command(root, root, split_run_command.as_span())
    if (
        not single_run.stdout.as_str().equal(split_run.stdout.as_str())
        or not same_exit_status(
            single_run.status.exit_code,
            single_run.status.term_signal,
            split_run.status.exit_code,
            split_run.status.term_signal,
        )
    ):
        var message = string.String.create()
        message.append("single stdout/exit ")
        append_inspect(ref_of(message), single_run.stdout.as_str())
        message.push_byte(47)
        append_exit_status(ref_of(message), single_run.status.exit_code, single_run.status.term_signal)
        message.append(" != split ")
        append_inspect(ref_of(message), split_run.stdout.as_str())
        message.push_byte(47)
        append_exit_status(ref_of(message), split_run.status.exit_code, split_run.status.term_signal)
        message.append("; stderr=")
        append_inspect(ref_of(message), split_run.stderr.as_str())
        failure_add(failures, name, message.as_str())
        message.release()
    capture_release(ref_of(single_run))
    capture_release(ref_of(split_run))


function cache_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-cache-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "lib.mt")
    defer: lib.release()
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var output = path_ops.join(dir.as_str(), "app")
    defer: output.release()
    var nonce = string.String.create()
    defer: nonce.release()
    let pid_value = sys_ops.getpid()
    let seconds = int<-time.now()
    nonce.append_format(f"#{pid_value}_#{seconds}")
    var lib_source = string.String.create()
    defer: lib_source.release()
    lib_source.append("public function value_")
    lib_source.append(nonce.as_str())
    lib_source.append("() -> int:\n    return 1\n")
    var main_source = string.String.create()
    defer: main_source.release()
    main_source.append("import lib\n\nfunction main() -> int:\n    return lib.value_")
    main_source.append(nonce.as_str())
    main_source.append("()\n")
    common_mod.write_text_required(lib.as_str(), lib_source.as_str())
    common_mod.write_text_required(main.as_str(), main_source.as_str())
    let explain_command = array[str, 9](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", output.as_str(), "--explain"
    )
    var first_build = run_build(root, explain_command.as_span())
    let first_stats = parse_stats(first_build.output.as_str())
    if not (first_build.success and stats_match(first_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "object-cache-first", first_build, first_stats, true, 6)
        build_release(ref_of(first_build))
        return
    let first_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    check_plan(failures, "object-cache-first-plan", first_build.output.as_str(), first_plan.as_span())
    build_release(ref_of(first_build))

    var second_build = run_build(root, explain_command.as_span())
    let second_stats = parse_stats(second_build.output.as_str())
    if not (second_build.success and stats_match(second_stats, 2, 0)):
        build_stats_failure(ref_of(failures), "object-cache-hit", second_build, second_stats, true, 6)
        build_release(ref_of(second_build))
        return
    let second_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
    )
    check_plan(failures, "object-cache-hit-plan", second_build.output.as_str(), second_plan.as_span())
    build_release(ref_of(second_build))

    var edited_lib = string.String.create()
    defer: edited_lib.release()
    edited_lib.append("public function value_")
    edited_lib.append(nonce.as_str())
    edited_lib.append("() -> int:\n    return 2\n")
    common_mod.write_text_required(lib.as_str(), edited_lib.as_str())

    var third_build = run_build(root, explain_command.as_span())
    let third_stats = parse_stats(third_build.output.as_str())
    if not (third_build.success and stats_match(third_stats, 1, 1)):
        build_stats_failure(ref_of(failures), "object-cache-edit", third_build, third_stats, true, 6)
        build_release(ref_of(third_build))
        return
    let third_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=1 compiled=1",
    )
    check_plan(failures, "object-cache-edit-plan", third_build.output.as_str(), third_plan.as_span())
    build_release(ref_of(third_build))

    let run_command = array[str, 1](output.as_str())
    var run_capture = capture_command(root, root, run_command.as_span())
    if not (run_capture.status.term_signal == 0 and run_capture.status.exit_code == 2):
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != 2")
        failure_add(failures, "object-cache-run", message.as_str())
        message.release()
    capture_release(ref_of(run_capture))

    let no_cache_command = array[str, 10](
        self_bin,
        "build",
        "--split",
        main.as_str(),
        "-I",
        dir.as_str(),
        "-o",
        output.as_str(),
        "--no-cache",
        "--explain",
    )
    var no_cache_build = run_build(root, no_cache_command.as_span())
    if not no_cache_build.success:
        var message = string.String.create()
        append_status_field(ref_of(message), no_cache_build.exit_code, no_cache_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), no_cache_build.output.as_str(), 6)
        failure_add(failures, "explain-no-cache-build", message.as_str())
        message.release()
        build_release(ref_of(no_cache_build))
        return
    let no_cache_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=off object-cache=off",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    check_plan(failures, "explain-no-cache-plan", no_cache_build.output.as_str(), no_cache_plan.as_span())
    build_release(ref_of(no_cache_build))

    var single_output = path_ops.join(dir.as_str(), "single")
    defer: single_output.release()
    let single_command = array[str, 9](
        self_bin,
        "build",
        "--single-file",
        main.as_str(),
        "-I",
        dir.as_str(),
        "-o",
        single_output.as_str(),
        "--explain",
    )
    var single_build = run_build(root, single_command.as_span())
    if not single_build.success:
        var message = string.String.create()
        append_status_field(ref_of(message), single_build.exit_code, single_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), single_build.output.as_str(), 6)
        failure_add(failures, "explain-single-build", message.as_str())
        message.release()
        build_release(ref_of(single_build))
        return
    let single_miss_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=miss")
    check_plan(
        failures, "explain-single-miss-plan", single_build.output.as_str(), single_miss_plan.as_span()
    )
    build_release(ref_of(single_build))

    var single_build_two = run_build(root, single_command.as_span())
    if not single_build_two.success:
        var message = string.String.create()
        append_status_field(ref_of(message), single_build_two.exit_code, single_build_two.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), single_build_two.output.as_str(), 6)
        failure_add(failures, "explain-single-hit-build", message.as_str())
        message.release()
        build_release(ref_of(single_build_two))
        return
    let single_hit_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=hit")
    check_plan(failures, "explain-single-hit-plan", single_build_two.output.as_str(), single_hit_plan.as_span())
    build_release(ref_of(single_build_two))


function expect_program_exit(
    root: str,
    program_path: str,
    expected: long,
    name: str,
    failures: ref[FailureList],
) -> void:
    let run_command = array[str, 1](program_path)
    var run_capture = capture_command(root, root, run_command.as_span())
    if run_capture.status.term_signal != 0 or run_capture.status.exit_code != expected:
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != ")
        append_int_value(ref_of(message), int<-expected)
        if run_capture.stderr.len > 0:
            message.append(" stderr=")
            append_inspect(ref_of(message), run_capture.stderr.as_str())
        failure_add(failures, name, message.as_str())
        message.release()
    capture_release(ref_of(run_capture))


function check_keep_c_contains(
    root: str,
    keep_dir: str,
    name: str,
    needle: str,
    present: bool,
    failures: ref[FailureList],
) -> void:
    var path = path_ops.join(keep_dir, "unit_0.c")
    defer: path.release()
    if not fs.is_file(path.as_str()):
        failure_add(failures, name, "missing unit_0.c")
        return
    var text = common_mod.read_text_required(path.as_str())
    defer: text.release()
    let found = text.as_str().contains_substring(needle)
    if found != present:
        var message = string.String.create()
        message.append("root unit C ")
        if present:
            message.append("missing ")
        else:
            message.append("still contains ")
        append_inspect(ref_of(message), needle)
        failure_add(failures, name, message.as_str())
        message.release()


## Scratch-runtime requirement changes (add then remove) in a dependency body
## must invalidate the cached root unit's runtime surface in split builds and
## the binary cache in single-file builds, matching clean builds both ways.
function shutdown_nonzero_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-shutdown-nonzero-")
    defer: remove_temp_directory(dir.as_str())
    var output = path_ops.join(dir.as_str(), "app")
    defer: output.release()
    var source = path_ops.join(root, "test/mt/fixtures/scratch_shutdown_nonzero.mt")
    defer: source.release()
    let build_command = array[str, 9](
        self_bin, "build", "--split", source.as_str(), "-I", root, "-o", output.as_str(), "--no-cache"
    )
    var built = run_build(root, build_command.as_span())
    if not built.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), built.output.as_str(), 8)
        failure_add(failures, "shutdown-nonzero-build", message.as_str())
        message.release()
        build_release(ref_of(built))
        return
    build_release(ref_of(built))
    let run_command = array[str, 1](output.as_str())
    var run_capture = capture_command(root, root, run_command.as_span())
    if run_capture.status.term_signal != 0 or run_capture.status.exit_code != 7:
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != 7")
        failure_add(failures, "shutdown-nonzero-exit", message.as_str())
        message.release()
    if not run_capture.stdout.as_str().contains_substring(
        "SCRATCH_TEARDOWN used=0 reserved=0 compiler_used=0 compiler_reserved=0"
    ):
        var message = string.String.create()
        message.append("missing zero teardown probe: ")
        append_inspect(ref_of(message), run_capture.stdout.as_str())
        failure_add(failures, "shutdown-nonzero-teardown", message.as_str())
        message.release()
    capture_release(ref_of(run_capture))


function incremental_scratch_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-inc-scratch-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "lib.mt")
    defer: lib.release()
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var split_out = path_ops.join(dir.as_str(), "split_app")
    defer: split_out.release()
    var split_clean = path_ops.join(dir.as_str(), "split_clean")
    defer: split_clean.release()
    var keep_add = path_ops.join(dir.as_str(), "keep_add")
    defer: keep_add.release()
    var keep_add_noop = path_ops.join(dir.as_str(), "keep_add_noop")
    defer: keep_add_noop.release()
    var keep_remove = path_ops.join(dir.as_str(), "keep_remove")
    defer: keep_remove.release()
    var single_out = path_ops.join(dir.as_str(), "single_app")
    defer: single_out.release()
    var single_clean = path_ops.join(dir.as_str(), "single_clean")
    defer: single_clean.release()

    let lib_plain = "public function value() -> int:\n    return 11\n"
    let lib_scratch = (
        "public function value() -> int:\n"
        + "    let label = \"ab\" + \"cd\"\n"
        + "    return int<-label.len + 8\n"
    )
    let lib_after = "public function value() -> int:\n    return 13\n"
    common_mod.write_text_required(lib.as_str(), lib_plain)
    common_mod.write_text_required(
        main.as_str(), "import lib\n\nfunction main() -> int:\n    return lib.value()\n"
    )

    let split_command = array[str, 9](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(), "--explain"
    )
    var first = run_build(root, split_command.as_span())
    let first_stats = parse_stats(first.output.as_str())
    if not (first.success and stats_match(first_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "inc-scratch-first", first, first_stats, true, 6)
        build_release(ref_of(first))
        return
    let first_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    check_plan(failures, "inc-scratch-first-plan", first.output.as_str(), first_plan.as_span())
    build_release(ref_of(first))
    expect_program_exit(root, split_out.as_str(), 11, "inc-scratch-first-run", ref_of(failures))

    var first_noop = run_build(root, split_command.as_span())
    let first_noop_stats = parse_stats(first_noop.output.as_str())
    if not (first_noop.success and stats_match(first_noop_stats, 2, 0)):
        build_stats_failure(ref_of(failures), "inc-scratch-first-noop", first_noop, first_noop_stats, true, 6)
        build_release(ref_of(first_noop))
        return
    let hit_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
    )
    check_plan(failures, "inc-scratch-first-noop-plan", first_noop.output.as_str(), hit_plan.as_span())
    build_release(ref_of(first_noop))

    common_mod.write_text_required(lib.as_str(), lib_scratch)
    let add_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_add.as_str(),
    )
    var added = run_build(root, add_command.as_span())
    let added_stats = parse_stats(added.output.as_str())
    if not (added.success and stats_match(added_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "inc-scratch-add", added, added_stats, true, 6)
        build_release(ref_of(added))
        return
    let source_miss_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    check_plan(failures, "inc-scratch-add-plan", added.output.as_str(), source_miss_plan.as_span())
    build_release(ref_of(added))
    expect_program_exit(root, split_out.as_str(), 12, "inc-scratch-add-run", ref_of(failures))
    check_keep_c_contains(
        root, keep_add.as_str(), "inc-scratch-add-runtime", "MT_SCRATCH_DEFAULT_BLOCK_SIZE", true, ref_of(failures)
    )
    check_keep_c_contains(
        root, keep_add.as_str(), "inc-scratch-add-helper", "mt_scratch_alloc", true, ref_of(failures)
    )

    let add_noop_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_add_noop.as_str(),
    )
    var added_noop = run_build(root, add_noop_command.as_span())
    let added_noop_stats = parse_stats(added_noop.output.as_str())
    if not (added_noop.success and stats_match(added_noop_stats, 2, 0)):
        build_stats_failure(ref_of(failures), "inc-scratch-add-noop", added_noop, added_noop_stats, true, 6)
        build_release(ref_of(added_noop))
        return
    check_plan(failures, "inc-scratch-add-noop-plan", added_noop.output.as_str(), hit_plan.as_span())
    build_release(ref_of(added_noop))
    check_keep_c_contains(
        root, keep_add_noop.as_str(), "inc-scratch-add-noop-runtime", "MT_SCRATCH_DEFAULT_BLOCK_SIZE", true, ref_of(failures)
    )

    let clean_add_command = array[str, 10](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_clean.as_str(),
        "--no-cache", "--explain",
    )
    var clean_added = run_build(root, clean_add_command.as_span())
    if not clean_added.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), clean_added.output.as_str(), 6)
        failure_add(failures, "inc-scratch-add-clean", message.as_str())
        message.release()
        build_release(ref_of(clean_added))
        return
    build_release(ref_of(clean_added))
    expect_program_exit(root, split_clean.as_str(), 12, "inc-scratch-add-clean-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_after)
    let remove_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_remove.as_str(),
    )
    var removed = run_build(root, remove_command.as_span())
    let removed_stats = parse_stats(removed.output.as_str())
    if not (removed.success and stats_match(removed_stats, 1, 1)):
        build_stats_failure(ref_of(failures), "inc-scratch-remove", removed, removed_stats, true, 6)
        build_release(ref_of(removed))
        return
    let remove_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=hit",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=1 compiled=1",
    )
    check_plan(failures, "inc-scratch-remove-plan", removed.output.as_str(), remove_plan.as_span())
    build_release(ref_of(removed))
    expect_program_exit(root, split_out.as_str(), 13, "inc-scratch-remove-run", ref_of(failures))
    check_keep_c_contains(
        root, keep_remove.as_str(), "inc-scratch-remove-runtime", "mt_scratch_alloc", false, ref_of(failures)
    )
    check_keep_c_contains(
        root, keep_remove.as_str(), "inc-scratch-remove-marker", "MT_SCRATCH_DEFAULT_BLOCK_SIZE", false, ref_of(failures)
    )

    var removed_noop = run_build(root, split_command.as_span())
    let removed_noop_stats = parse_stats(removed_noop.output.as_str())
    if not (removed_noop.success and stats_match(removed_noop_stats, 2, 0)):
        build_stats_failure(ref_of(failures), "inc-scratch-remove-noop", removed_noop, removed_noop_stats, true, 6)
        build_release(ref_of(removed_noop))
        return
    check_plan(failures, "inc-scratch-remove-noop-plan", removed_noop.output.as_str(), hit_plan.as_span())
    build_release(ref_of(removed_noop))
    expect_program_exit(root, split_out.as_str(), 13, "inc-scratch-remove-noop-run", ref_of(failures))

    let clean_remove_command = array[str, 10](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_clean.as_str(),
        "--no-cache", "--explain",
    )
    var clean_removed = run_build(root, clean_remove_command.as_span())
    if not clean_removed.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), clean_removed.output.as_str(), 6)
        failure_add(failures, "inc-scratch-remove-clean", message.as_str())
        message.release()
        build_release(ref_of(clean_removed))
        return
    build_release(ref_of(clean_removed))
    expect_program_exit(root, split_clean.as_str(), 13, "inc-scratch-remove-clean-run", ref_of(failures))

    # Single-file builds use the whole-program binary cache instead.
    common_mod.write_text_required(lib.as_str(), lib_plain)
    let single_command = array[str, 9](
        self_bin, "build", "--single-file", main.as_str(), "-I", dir.as_str(), "-o", single_out.as_str(), "--explain"
    )
    let single_miss_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=miss")
    let single_hit_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=hit")
    let single_off_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=off")
    var single_first = run_build(root, single_command.as_span())
    if not (single_first.success and single_first.output.as_str().contains_substring("binary-cache=miss")):
        var message = string.String.create()
        append_tail_text(ref_of(message), single_first.output.as_str(), 6)
        failure_add(failures, "inc-scratch-single-first", message.as_str())
        message.release()
        build_release(ref_of(single_first))
        return
    check_plan(failures, "inc-scratch-single-first-plan", single_first.output.as_str(), single_miss_plan.as_span())
    build_release(ref_of(single_first))
    expect_program_exit(root, single_out.as_str(), 11, "inc-scratch-single-first-run", ref_of(failures))

    var single_noop = run_build(root, single_command.as_span())
    if not single_noop.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_noop.output.as_str(), 6)
        failure_add(failures, "inc-scratch-single-noop", message.as_str())
        message.release()
        build_release(ref_of(single_noop))
        return
    check_plan(failures, "inc-scratch-single-noop-plan", single_noop.output.as_str(), single_hit_plan.as_span())
    build_release(ref_of(single_noop))

    common_mod.write_text_required(lib.as_str(), lib_scratch)
    var single_add = run_build(root, single_command.as_span())
    if not single_add.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_add.output.as_str(), 6)
        failure_add(failures, "inc-scratch-single-add", message.as_str())
        message.release()
        build_release(ref_of(single_add))
        return
    check_plan(failures, "inc-scratch-single-add-plan", single_add.output.as_str(), single_miss_plan.as_span())
    build_release(ref_of(single_add))
    expect_program_exit(root, single_out.as_str(), 12, "inc-scratch-single-add-run", ref_of(failures))

    let single_clean_command = array[str, 10](
        self_bin, "build", "--single-file", main.as_str(), "-I", dir.as_str(), "-o", single_clean.as_str(),
        "--no-cache", "--explain",
    )
    var single_clean_add = run_build(root, single_clean_command.as_span())
    if not single_clean_add.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_clean_add.output.as_str(), 6)
        failure_add(failures, "inc-scratch-single-add-clean", message.as_str())
        message.release()
        build_release(ref_of(single_clean_add))
        return
    check_plan(
        failures, "inc-scratch-single-add-clean-plan", single_clean_add.output.as_str(), single_off_plan.as_span()
    )
    build_release(ref_of(single_clean_add))
    expect_program_exit(root, single_clean.as_str(), 12, "inc-scratch-single-add-clean-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_after)
    var single_remove = run_build(root, single_command.as_span())
    if not single_remove.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_remove.output.as_str(), 6)
        failure_add(failures, "inc-scratch-single-remove", message.as_str())
        message.release()
        build_release(ref_of(single_remove))
        return
    check_plan(failures, "inc-scratch-single-remove-plan", single_remove.output.as_str(), single_miss_plan.as_span())
    build_release(ref_of(single_remove))
    expect_program_exit(root, single_out.as_str(), 13, "inc-scratch-single-remove-run", ref_of(failures))

    var single_clean_remove = run_build(root, single_clean_command.as_span())
    if not single_clean_remove.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_clean_remove.output.as_str(), 6)
        failure_add(failures, "inc-scratch-single-remove-clean", message.as_str())
        message.release()
        build_release(ref_of(single_clean_remove))
        return
    check_plan(
        failures, "inc-scratch-single-remove-clean-plan", single_clean_remove.output.as_str(), single_off_plan.as_span()
    )
    build_release(ref_of(single_clean_remove))
    expect_program_exit(root, single_clean.as_str(), 13, "inc-scratch-single-remove-clean-run", ref_of(failures))


function incremental_retention_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-inc-retention-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "lib.mt")
    defer: lib.release()
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var split_out = path_ops.join(dir.as_str(), "split_app")
    defer: split_out.release()
    var split_clean = path_ops.join(dir.as_str(), "split_clean")
    defer: split_clean.release()
    var keep_retaining = path_ops.join(dir.as_str(), "keep_retaining")
    defer: keep_retaining.release()
    var keep_consuming = path_ops.join(dir.as_str(), "keep_consuming")
    defer: keep_consuming.release()
    var single_out = path_ops.join(dir.as_str(), "single_app")
    defer: single_out.release()
    var single_clean = path_ops.join(dir.as_str(), "single_clean")
    defer: single_clean.release()

    let lib_consuming = (
        "var saved: str = \"alpha 111\"\n\n"
        + "public function consume(s: str) -> int:\n"
        + "    return int<-s.len\n\n"
        + "public function scratchy(s: str) -> int:\n"
        + "    return int<-s.len\n\n"
        + "public function verify() -> int:\n"
        + "    if saved == \"alpha 111\":\n"
        + "        return 1\n"
        + "    return 0\n"
    )
    let lib_retaining = (
        "var saved: str = \"alpha 111\"\n\n"
        + "public function consume(s: str) -> int:\n"
        + "    saved = s\n"
        + "    return int<-s.len\n\n"
        + "public function scratchy(s: str) -> int:\n"
        + "    return int<-s.len\n\n"
        + "public function verify() -> int:\n"
        + "    if saved == \"alpha 111\":\n"
        + "        return 1\n"
        + "    return 0\n"
    )
    let lib_consuming_again = (
        "var saved: str = \"alpha 111\"\n\n"
        + "public function consume(s: str) -> int:\n"
        + "    return int<-s.len + 0\n\n"
        + "public function scratchy(s: str) -> int:\n"
        + "    return int<-s.len\n\n"
        + "public function verify() -> int:\n"
        + "    if saved == \"alpha 111\":\n"
        + "        return 1\n"
        + "    return 0\n"
    )
    let main_source = (
        "import lib\n\n"
        + "function main() -> int:\n"
        + "    let first = lib.consume(f\"alpha #{111}\")\n"
        + "    let second = lib.scratchy(f\"other #{999}\")\n"
        + "    if lib.verify() != 1:\n"
        + "        return 99\n"
        + "    return first + second\n"
    )
    common_mod.write_text_required(lib.as_str(), lib_consuming)
    common_mod.write_text_required(main.as_str(), main_source)

    let split_command = array[str, 9](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(), "--explain"
    )
    let source_miss_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    let hit_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=source lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
    )
    var first = run_build(root, split_command.as_span())
    let first_stats = parse_stats(first.output.as_str())
    if not (first.success and stats_match(first_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "inc-retention-first", first, first_stats, true, 6)
        build_release(ref_of(first))
        return
    check_plan(failures, "inc-retention-first-plan", first.output.as_str(), source_miss_plan.as_span())
    build_release(ref_of(first))
    expect_program_exit(root, split_out.as_str(), 18, "inc-retention-first-run", ref_of(failures))

    var first_noop = run_build(root, split_command.as_span())
    let first_noop_stats = parse_stats(first_noop.output.as_str())
    if not (first_noop.success and stats_match(first_noop_stats, 2, 0)):
        build_stats_failure(ref_of(failures), "inc-retention-first-noop", first_noop, first_noop_stats, true, 6)
        build_release(ref_of(first_noop))
        return
    check_plan(failures, "inc-retention-first-noop-plan", first_noop.output.as_str(), hit_plan.as_span())
    build_release(ref_of(first_noop))

    common_mod.write_text_required(lib.as_str(), lib_retaining)
    let retaining_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_retaining.as_str(),
    )
    var retaining = run_build(root, retaining_command.as_span())
    let retaining_stats = parse_stats(retaining.output.as_str())
    if not (retaining.success and stats_match(retaining_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "inc-retention-retaining", retaining, retaining_stats, true, 6)
        build_release(ref_of(retaining))
        return
    check_plan(failures, "inc-retention-retaining-plan", retaining.output.as_str(), source_miss_plan.as_span())
    build_release(ref_of(retaining))
    expect_program_exit(root, split_out.as_str(), 18, "inc-retention-retaining-run", ref_of(failures))
    check_keep_c_contains(
        root, keep_retaining.as_str(), "inc-retention-retaining-public",
        "mt_format_str_make_scratch(__fmt_first", true, ref_of(failures),
    )
    check_keep_c_contains(
        root, keep_retaining.as_str(), "inc-retention-retaining-no-compiler",
        "mt_format_str_make_compiler_temp(__fmt_first", false, ref_of(failures),
    )

    let clean_command = array[str, 10](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_clean.as_str(),
        "--no-cache", "--explain",
    )
    var retaining_clean = run_build(root, clean_command.as_span())
    if not retaining_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), retaining_clean.output.as_str(), 6)
        failure_add(failures, "inc-retention-retaining-clean", message.as_str())
        message.release()
        build_release(ref_of(retaining_clean))
        return
    build_release(ref_of(retaining_clean))
    expect_program_exit(root, split_clean.as_str(), 18, "inc-retention-retaining-clean-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_consuming_again)
    let consuming_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_consuming.as_str(),
    )
    var consuming_build = run_build(root, consuming_command.as_span())
    let consuming_stats = parse_stats(consuming_build.output.as_str())
    if not (consuming_build.success and stats_match(consuming_stats, 1, 1)):
        build_stats_failure(ref_of(failures), "inc-retention-consuming", consuming_build, consuming_stats, true, 6)
        build_release(ref_of(consuming_build))
        return
    let consuming_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=hit",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=1 compiled=1",
    )
    check_plan(failures, "inc-retention-consuming-plan", consuming_build.output.as_str(), consuming_plan.as_span())
    build_release(ref_of(consuming_build))
    expect_program_exit(root, split_out.as_str(), 18, "inc-retention-consuming-run", ref_of(failures))
    check_keep_c_contains(
        root, keep_consuming.as_str(), "inc-retention-consuming-compiler",
        "mt_format_str_make_compiler_temp(__fmt_first", true, ref_of(failures),
    )

    var consuming_clean = run_build(root, clean_command.as_span())
    if not consuming_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), consuming_clean.output.as_str(), 6)
        failure_add(failures, "inc-retention-consuming-clean", message.as_str())
        message.release()
        build_release(ref_of(consuming_clean))
        return
    build_release(ref_of(consuming_clean))
    expect_program_exit(root, split_clean.as_str(), 18, "inc-retention-consuming-clean-run", ref_of(failures))

    # Single-file warm vs clean across the same consuming<->retaining edits.
    common_mod.write_text_required(lib.as_str(), lib_consuming)
    let single_command = array[str, 9](
        self_bin, "build", "--single-file", main.as_str(), "-I", dir.as_str(), "-o", single_out.as_str(), "--explain"
    )
    let single_clean_command = array[str, 10](
        self_bin, "build", "--single-file", main.as_str(), "-I", dir.as_str(), "-o", single_clean.as_str(),
        "--no-cache", "--explain",
    )
    let single_miss_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=miss")
    let single_off_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=off")
    var single_first = run_build(root, single_command.as_span())
    if not single_first.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_first.output.as_str(), 6)
        failure_add(failures, "inc-retention-single-first", message.as_str())
        message.release()
        build_release(ref_of(single_first))
        return
    check_plan(failures, "inc-retention-single-first-plan", single_first.output.as_str(), single_miss_plan.as_span())
    build_release(ref_of(single_first))
    expect_program_exit(root, single_out.as_str(), 18, "inc-retention-single-first-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_retaining)
    var single_retaining = run_build(root, single_command.as_span())
    if not single_retaining.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_retaining.output.as_str(), 6)
        failure_add(failures, "inc-retention-single-retaining", message.as_str())
        message.release()
        build_release(ref_of(single_retaining))
        return
    check_plan(
        failures, "inc-retention-single-retaining-plan", single_retaining.output.as_str(), single_miss_plan.as_span()
    )
    build_release(ref_of(single_retaining))
    expect_program_exit(root, single_out.as_str(), 18, "inc-retention-single-retaining-run", ref_of(failures))

    var single_retaining_clean = run_build(root, single_clean_command.as_span())
    if not single_retaining_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_retaining_clean.output.as_str(), 6)
        failure_add(failures, "inc-retention-single-retaining-clean", message.as_str())
        message.release()
        build_release(ref_of(single_retaining_clean))
        return
    check_plan(
        failures, "inc-retention-single-retaining-clean-plan",
        single_retaining_clean.output.as_str(), single_off_plan.as_span(),
    )
    build_release(ref_of(single_retaining_clean))
    expect_program_exit(root, single_clean.as_str(), 18, "inc-retention-single-retaining-clean-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_consuming_again)
    var single_consuming = run_build(root, single_command.as_span())
    if not single_consuming.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_consuming.output.as_str(), 6)
        failure_add(failures, "inc-retention-single-consuming", message.as_str())
        message.release()
        build_release(ref_of(single_consuming))
        return
    check_plan(
        failures, "inc-retention-single-consuming-plan", single_consuming.output.as_str(), single_miss_plan.as_span()
    )
    build_release(ref_of(single_consuming))
    expect_program_exit(root, single_out.as_str(), 18, "inc-retention-single-consuming-run", ref_of(failures))

    var single_consuming_clean = run_build(root, single_clean_command.as_span())
    if not single_consuming_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_consuming_clean.output.as_str(), 6)
        failure_add(failures, "inc-retention-single-consuming-clean", message.as_str())
        message.release()
        build_release(ref_of(single_consuming_clean))
        return
    build_release(ref_of(single_consuming_clean))
    expect_program_exit(root, single_clean.as_str(), 18, "inc-retention-single-consuming-clean-run", ref_of(failures))


## Dependency body edit from reading `value.len` to storing through a caller
## ref's `dst.text` (same signature) and back again.  Warm split and single-file
## builds must match clean builds in output and generated arena choice.
function incremental_field_store_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-inc-field-store-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "lib.mt")
    defer: lib.release()
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var split_out = path_ops.join(dir.as_str(), "split_app")
    defer: split_out.release()
    var split_clean = path_ops.join(dir.as_str(), "split_clean")
    defer: split_clean.release()
    var keep_storing = path_ops.join(dir.as_str(), "keep_storing")
    defer: keep_storing.release()
    var keep_reading_again = path_ops.join(dir.as_str(), "keep_reading_again")
    defer: keep_reading_again.release()
    var single_out = path_ops.join(dir.as_str(), "single_app")
    defer: single_out.release()
    var single_clean = path_ops.join(dir.as_str(), "single_clean")
    defer: single_clean.release()

    let lib_reading = (
        "public struct SavedLine:\n"
        + "    text: str\n\n"
        + "public function transform(line: ref[SavedLine], value: str) -> int:\n"
        + "    return int<-value.len\n\n"
        + "public function digest(value: str) -> int:\n"
        + "    var total = 0\n"
        + "    var i = 0\n"
        + "    while i < value.len:\n"
        + "        total = total * 31 + int<-value[i]\n"
        + "        i += 1\n"
        + "    return total\n"
    )
    let lib_storing = (
        "public struct SavedLine:\n"
        + "    text: str\n\n"
        + "public function transform(line: ref[SavedLine], value: str) -> int:\n"
        + "    line.text = value\n"
        + "    return int<-value.len\n\n"
        + "public function digest(value: str) -> int:\n"
        + "    var total = 0\n"
        + "    var i = 0\n"
        + "    while i < value.len:\n"
        + "        total = total * 31 + int<-value[i]\n"
        + "        i += 1\n"
        + "    return total\n"
    )
    let lib_reading_again = (
        "public struct SavedLine:\n"
        + "    text: str\n\n"
        + "public function transform(line: ref[SavedLine], value: str) -> int:\n"
        + "    return int<-value.len + 0\n\n"
        + "public function digest(value: str) -> int:\n"
        + "    var total = 0\n"
        + "    var i = 0\n"
        + "    while i < value.len:\n"
        + "        total = total * 31 + int<-value[i]\n"
        + "        i += 1\n"
        + "    return total\n"
    )
    let main_source = (
        "import lib\n\n"
        + "function main() -> int:\n"
        + "    var line = lib.SavedLine(text = \"alpha 111\")\n"
        + "    let written = lib.transform(ref_of(line), f\"beta #{222}\")\n"
        + "    var checksum: ptr_uint = 0\n"
        + "    var i = 0\n"
        + "    while i < 32:\n"
        + "        checksum += ptr_uint<-lib.digest(f\"reuse #{i}:#{i * 3}\")\n"
        + "        i += 1\n"
        + "    if written != 8 or checksum == 0:\n"
        + "        return 98\n"
        + "    if line.text == \"beta 222\":\n"
        + "        return 116\n"
        + "    if line.text == \"alpha 111\":\n"
        + "        return 117\n"
        + "    return 99\n"
    )
    common_mod.write_text_required(lib.as_str(), lib_reading)
    common_mod.write_text_required(main.as_str(), main_source)

    let split_command = array[str, 9](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(), "--explain"
    )
    let clean_command = array[str, 10](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_clean.as_str(),
        "--no-cache", "--explain",
    )
    let source_miss_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    let hit_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=source lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
    )
    var first = run_build(root, split_command.as_span())
    let first_stats = parse_stats(first.output.as_str())
    if not (first.success and stats_match(first_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "inc-field-first", first, first_stats, true, 6)
        build_release(ref_of(first))
        return
    check_plan(failures, "inc-field-first-plan", first.output.as_str(), source_miss_plan.as_span())
    build_release(ref_of(first))
    expect_program_exit(root, split_out.as_str(), 117, "inc-field-first-run", ref_of(failures))

    var first_noop = run_build(root, split_command.as_span())
    let first_noop_stats = parse_stats(first_noop.output.as_str())
    if not (first_noop.success and stats_match(first_noop_stats, 2, 0)):
        build_stats_failure(ref_of(failures), "inc-field-first-noop", first_noop, first_noop_stats, true, 6)
        build_release(ref_of(first_noop))
        return
    check_plan(failures, "inc-field-first-noop-plan", first_noop.output.as_str(), hit_plan.as_span())
    build_release(ref_of(first_noop))
    expect_program_exit(root, split_out.as_str(), 117, "inc-field-first-noop-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_storing)
    let storing_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_storing.as_str(),
    )
    var storing = run_build(root, storing_command.as_span())
    let storing_stats = parse_stats(storing.output.as_str())
    if not (storing.success and stats_match(storing_stats, 0, 2)):
        build_stats_failure(ref_of(failures), "inc-field-storing", storing, storing_stats, true, 6)
        build_release(ref_of(storing))
        return
    check_plan(failures, "inc-field-storing-plan", storing.output.as_str(), source_miss_plan.as_span())
    build_release(ref_of(storing))
    expect_program_exit(root, split_out.as_str(), 116, "inc-field-storing-run", ref_of(failures))
    check_keep_c_contains(
        root, keep_storing.as_str(), "inc-field-storing-public",
        "mt_format_str_make_scratch(__fmt_written", true, ref_of(failures),
    )
    check_keep_c_contains(
        root, keep_storing.as_str(), "inc-field-storing-no-compiler",
        "mt_format_str_make_compiler_temp(__fmt_written", false, ref_of(failures),
    )

    var storing_clean = run_build(root, clean_command.as_span())
    if not storing_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), storing_clean.output.as_str(), 6)
        failure_add(failures, "inc-field-storing-clean", message.as_str())
        message.release()
        build_release(ref_of(storing_clean))
        return
    build_release(ref_of(storing_clean))
    expect_program_exit(root, split_clean.as_str(), 116, "inc-field-storing-clean-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_reading_again)
    let reading_again_command = array[str, 11](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", split_out.as_str(),
        "--explain", "--keep-c", keep_reading_again.as_str(),
    )
    var reading_again = run_build(root, reading_again_command.as_span())
    let reading_again_stats = parse_stats(reading_again.output.as_str())
    if not (reading_again.success and stats_match(reading_again_stats, 1, 1)):
        build_stats_failure(ref_of(failures), "inc-field-reading-again", reading_again, reading_again_stats, true, 6)
        build_release(ref_of(reading_again))
        return
    let reading_again_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=hit",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=1 compiled=1",
    )
    check_plan(
        failures, "inc-field-reading-again-plan", reading_again.output.as_str(), reading_again_plan.as_span()
    )
    build_release(ref_of(reading_again))
    expect_program_exit(root, split_out.as_str(), 117, "inc-field-reading-again-run", ref_of(failures))
    check_keep_c_contains(
        root, keep_reading_again.as_str(), "inc-field-reading-again-compiler",
        "mt_format_str_make_compiler_temp(__fmt_written", true, ref_of(failures),
    )
    check_keep_c_contains(
        root, keep_reading_again.as_str(), "inc-field-reading-again-no-public",
        "mt_format_str_make_scratch(__fmt_written", false, ref_of(failures),
    )

    var reading_clean = run_build(root, clean_command.as_span())
    if not reading_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), reading_clean.output.as_str(), 6)
        failure_add(failures, "inc-field-reading-again-clean", message.as_str())
        message.release()
        build_release(ref_of(reading_clean))
        return
    build_release(ref_of(reading_clean))
    expect_program_exit(root, split_clean.as_str(), 117, "inc-field-reading-again-clean-run", ref_of(failures))

    # Single-file (ordinary) builds across the same both-direction edits.
    common_mod.write_text_required(lib.as_str(), lib_reading)
    let single_command = array[str, 9](
        self_bin, "build", "--single-file", main.as_str(), "-I", dir.as_str(), "-o", single_out.as_str(), "--explain"
    )
    let single_clean_command = array[str, 10](
        self_bin, "build", "--single-file", main.as_str(), "-I", dir.as_str(), "-o", single_clean.as_str(),
        "--no-cache", "--explain",
    )
    let single_miss_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=miss")
    let single_hit_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=hit")
    let single_off_plan = array[str, 1]("plan: mode=single-file kind=executable binary-cache=off")
    var single_first = run_build(root, single_command.as_span())
    if not single_first.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_first.output.as_str(), 6)
        failure_add(failures, "inc-field-single-first", message.as_str())
        message.release()
        build_release(ref_of(single_first))
        return
    check_plan(failures, "inc-field-single-first-plan", single_first.output.as_str(), single_miss_plan.as_span())
    build_release(ref_of(single_first))
    expect_program_exit(root, single_out.as_str(), 117, "inc-field-single-first-run", ref_of(failures))

    var single_noop = run_build(root, single_command.as_span())
    if not single_noop.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_noop.output.as_str(), 6)
        failure_add(failures, "inc-field-single-noop", message.as_str())
        message.release()
        build_release(ref_of(single_noop))
        return
    check_plan(failures, "inc-field-single-noop-plan", single_noop.output.as_str(), single_hit_plan.as_span())
    build_release(ref_of(single_noop))

    common_mod.write_text_required(lib.as_str(), lib_storing)
    var single_storing = run_build(root, single_command.as_span())
    if not single_storing.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_storing.output.as_str(), 6)
        failure_add(failures, "inc-field-single-storing", message.as_str())
        message.release()
        build_release(ref_of(single_storing))
        return
    check_plan(failures, "inc-field-single-storing-plan", single_storing.output.as_str(), single_miss_plan.as_span())
    build_release(ref_of(single_storing))
    expect_program_exit(root, single_out.as_str(), 116, "inc-field-single-storing-run", ref_of(failures))

    var single_storing_clean = run_build(root, single_clean_command.as_span())
    if not single_storing_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_storing_clean.output.as_str(), 6)
        failure_add(failures, "inc-field-single-storing-clean", message.as_str())
        message.release()
        build_release(ref_of(single_storing_clean))
        return
    check_plan(
        failures, "inc-field-single-storing-clean-plan",
        single_storing_clean.output.as_str(), single_off_plan.as_span(),
    )
    build_release(ref_of(single_storing_clean))
    expect_program_exit(root, single_clean.as_str(), 116, "inc-field-single-storing-clean-run", ref_of(failures))

    common_mod.write_text_required(lib.as_str(), lib_reading_again)
    var single_reading_again = run_build(root, single_command.as_span())
    if not single_reading_again.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_reading_again.output.as_str(), 6)
        failure_add(failures, "inc-field-single-reading-again", message.as_str())
        message.release()
        build_release(ref_of(single_reading_again))
        return
    check_plan(
        failures, "inc-field-single-reading-again-plan",
        single_reading_again.output.as_str(), single_miss_plan.as_span(),
    )
    build_release(ref_of(single_reading_again))
    expect_program_exit(root, single_out.as_str(), 117, "inc-field-single-reading-again-run", ref_of(failures))

    var single_reading_clean = run_build(root, single_clean_command.as_span())
    if not single_reading_clean.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), single_reading_clean.output.as_str(), 6)
        failure_add(failures, "inc-field-single-reading-again-clean", message.as_str())
        message.release()
        build_release(ref_of(single_reading_clean))
        return
    build_release(ref_of(single_reading_clean))
    expect_program_exit(root, single_clean.as_str(), 117, "inc-field-single-reading-again-clean-run", ref_of(failures))


function late_module_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-late-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "latelib.mt")
    defer: lib.release()
    var main = path_ops.join(dir.as_str(), "latemain.mt")
    defer: main.release()
    var output = path_ops.join(dir.as_str(), "app")
    defer: output.release()
    common_mod.write_text_required(lib.as_str(), "public function value() -> int:\n    return 7\n")
    common_mod.write_text_required(
        main.as_str(), "import latelib\n\nfunction main() -> int:\n    return 0\n"
    )
    let explain_command = array[str, 9](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", output.as_str(), "--explain"
    )
    var first_build = run_build(root, explain_command.as_span())
    if not first_build.success:
        var message = string.String.create()
        append_status_field(ref_of(message), first_build.exit_code, first_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), first_build.output.as_str(), 8)
        failure_add(failures, "late-module-first", message.as_str())
        message.release()
        build_release(ref_of(first_build))
        return
    let first_plan = array[str, 3](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit latemain frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=1 reused=0 compiled=1",
    )
    check_plan(failures, "late-module-first-plan", first_build.output.as_str(), first_plan.as_span())
    build_release(ref_of(first_build))

    common_mod.write_text_required(
        main.as_str(),
        "import latelib\n\nfunction main() -> int:\n    return latelib.value()\n",
    )
    var retry_build = run_build(root, explain_command.as_span())
    if not retry_build.success:
        var message = string.String.create()
        append_status_field(ref_of(message), retry_build.exit_code, retry_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), retry_build.output.as_str(), 8)
        failure_add(failures, "late-module-retry", message.as_str())
        message.release()
        build_release(ref_of(retry_build))
        return
    let retry_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit latemain frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit latelib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
    )
    check_plan(failures, "late-module-retry-plan", retry_build.output.as_str(), retry_plan.as_span())
    build_release(ref_of(retry_build))

    let run_command = array[str, 1](output.as_str())
    var run_capture = capture_command(root, root, run_command.as_span())
    if not (run_capture.status.term_signal == 0 and run_capture.status.exit_code == 7):
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != 7")
        failure_add(failures, "late-module-run", message.as_str())
        message.release()
    capture_release(ref_of(run_capture))

    var warm_build = run_build(root, explain_command.as_span())
    if not warm_build.success:
        var message = string.String.create()
        append_status_field(ref_of(message), warm_build.exit_code, warm_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), warm_build.output.as_str(), 8)
        failure_add(failures, "late-module-warm", message.as_str())
        message.release()
        build_release(ref_of(warm_build))
        return
    let warm_plan = array[str, 4](
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit latemain frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit latelib frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
    )
    check_plan(failures, "late-module-warm-plan", warm_build.output.as_str(), warm_plan.as_span())
    build_release(ref_of(warm_build))


function isolation_lib_base() -> string.String:
    return string.String.from_str(<<-MT
        public struct Point:
            x: int
            y: int

        struct Secret:
            a: int
            b: int

        function secret_value(s: Secret) -> int:
            return s.a + s.b

        public function point_sum(p: Point) -> int:
            return p.x + p.y

        public function hidden_sum() -> int:
            let s = Secret(a = 4, b = 6)
            return secret_value(s)
    MT
    )


function isolation_lib_private() -> string.String:
    return string.String.from_str(<<-MT
        public struct Point:
            x: int
            y: int

        struct Secret:
            a: int
            b: int

        function secret_value(s: Secret) -> int:
            return s.a + s.b + 1

        public function point_sum(p: Point) -> int:
            return p.x + p.y

        public function hidden_sum() -> int:
            let s = Secret(a = 4, b = 6)
            return secret_value(s)
    MT
    )


function isolation_lib_layout() -> string.String:
    return string.String.from_str(<<-MT
        public struct Point:
            x: int
            y: int
            z: int

        struct Secret:
            a: int
            b: int

        function secret_value(s: Secret) -> int:
            return s.a + s.b + 1

        public function point_sum(p: Point) -> int:
            return p.x + p.y + p.z

        public function hidden_sum() -> int:
            let s = Secret(a = 4, b = 6)
            return secret_value(s)
    MT
    )


function isolation_main_plain() -> string.String:
    return string.String.from_str(<<-MT
        import lib
        import other

        function main() -> int:
            let p = lib.Point(x = 1, y = 2)
            return lib.point_sum(p) + lib.hidden_sum() + other.base()
    MT
    )


function isolation_main_layout() -> string.String:
    return string.String.from_str(<<-MT
        import lib
        import other

        function main() -> int:
            let p = lib.Point(x = 1, y = 2, z = 3)
            return lib.point_sum(p) + lib.hidden_sum() + other.base()
    MT
    )


function isolation_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-isolation-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "lib.mt")
    defer: lib.release()
    var other = path_ops.join(dir.as_str(), "other.mt")
    defer: other.release()
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var output = path_ops.join(dir.as_str(), "app")
    defer: output.release()

    var lib_text = isolation_lib_base()
    defer: lib_text.release()
    common_mod.write_text_required(lib.as_str(), lib_text.as_str())
    common_mod.write_text_required(other.as_str(), "public function base() -> int:\n    return 10\n")
    var main_text = isolation_main_plain()
    defer: main_text.release()
    common_mod.write_text_required(main.as_str(), main_text.as_str())

    let build_command = array[str, 8](
        self_bin, "build", "--split", main.as_str(), "-I", dir.as_str(), "-o", output.as_str()
    )
    var first_build = run_build(root, build_command.as_span())
    let first_stats = parse_stats(first_build.output.as_str())
    if not (first_build.success and stats_match(first_stats, 0, 3)):
        build_stats_failure(ref_of(failures), "isolation-first", first_build, first_stats, true, 6)
        build_release(ref_of(first_build))
        return
    build_release(ref_of(first_build))

    var hit_build = run_build(root, build_command.as_span())
    let hit_stats = parse_stats(hit_build.output.as_str())
    if not (hit_build.success and stats_match(hit_stats, 3, 0)):
        build_stats_failure(ref_of(failures), "isolation-hit", hit_build, hit_stats, true, 0)
        build_release(ref_of(hit_build))
        return
    build_release(ref_of(hit_build))

    common_mod.write_text_required(other.as_str(), "public function base() -> int:\n    return 20\n")
    var other_build = run_build(root, build_command.as_span())
    let other_stats = parse_stats(other_build.output.as_str())
    if not (other_build.success and stats_match(other_stats, 2, 1)):
        build_stats_failure(ref_of(failures), "isolation-other-body", other_build, other_stats, false, 6)
        build_release(ref_of(other_build))
        return
    build_release(ref_of(other_build))

    let run_command = array[str, 1](output.as_str())
    var run_capture = capture_command(root, root, run_command.as_span())
    if not (run_capture.status.term_signal == 0 and run_capture.status.exit_code == 33):
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != 33")
        failure_add(failures, "isolation-other-run", message.as_str())
        message.release()
    capture_release(ref_of(run_capture))

    var private_text = isolation_lib_private()
    defer: private_text.release()
    common_mod.write_text_required(lib.as_str(), private_text.as_str())
    var private_build = run_build(root, build_command.as_span())
    let private_stats = parse_stats(private_build.output.as_str())
    if not (private_build.success and stats_match(private_stats, 2, 1)):
        var message = string.String.create()
        message.append("private helper change stats=")
        append_stats_text(ref_of(message), private_stats)
        message.append(" expected [2, 1] ")
        append_tail_text(ref_of(message), private_build.output.as_str(), 6)
        failure_add(failures, "isolation-private-change", message.as_str())
        message.release()
        build_release(ref_of(private_build))
        return
    build_release(ref_of(private_build))

    var layout_text = isolation_lib_layout()
    defer: layout_text.release()
    common_mod.write_text_required(lib.as_str(), layout_text.as_str())
    var layout_main_text = isolation_main_layout()
    defer: layout_main_text.release()
    common_mod.write_text_required(main.as_str(), layout_main_text.as_str())
    var layout_build = run_build(root, build_command.as_span())
    let layout_stats = parse_stats(layout_build.output.as_str())
    if not (layout_build.success and stats_match(layout_stats, 1, 2)):
        var message = string.String.create()
        message.append("public layout change stats=")
        append_stats_text(ref_of(message), layout_stats)
        message.append(" expected [1, 2] ")
        append_tail_text(ref_of(message), layout_build.output.as_str(), 6)
        failure_add(failures, "isolation-layout-change", message.as_str())
        message.release()
        build_release(ref_of(layout_build))
        return
    build_release(ref_of(layout_build))

    var layout_run = capture_command(root, root, run_command.as_span())
    if not (layout_run.status.term_signal == 0 and layout_run.status.exit_code == 37):
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), layout_run.status.exit_code, layout_run.status.term_signal)
        message.append(" != 37")
        failure_add(failures, "isolation-layout-run", message.as_str())
        message.release()
    capture_release(ref_of(layout_run))


function archive_lib_source() -> string.String:
    return string.String.from_str(<<-MT
        public const ANSWER: uint = 7

        const SECRET: uint = 3

        public var counter: uint = 1

        var secret_counter: uint = 2

        function private_helper() -> int:
            return int<-SECRET + int<-secret_counter

        public function used() -> int:
            return private_helper()

        public function exported_only() -> int:
            return 42
    MT
    )


function line_ends_with(text_value: str, suffix: str) -> bool:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text_value.len:
        if index == text_value.len or text_value.byte_at(index) == 10:
            var end = index
            if end > start and text_value.byte_at(end - 1) == 13:
                end -= 1
            let line = text_value.slice(start, end - start)
            if line.ends_with(suffix):
                return true
            start = index + 1
        index += 1
    return false


function count_line_ends_with(text_value: str, suffix: str) -> ptr_uint:
    var count: ptr_uint = 0
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text_value.len:
        if index == text_value.len or text_value.byte_at(index) == 10:
            var end = index
            if end > start and text_value.byte_at(end - 1) == 13:
                end -= 1
            let line = text_value.slice(start, end - start)
            if line.ends_with(suffix):
                count += 1
            start = index + 1
        index += 1
    return count


function line_count(text_value: str) -> ptr_uint:
    if text_value.len == 0:
        return 0
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text_value.len:
        if text_value.byte_at(index) == 10:
            count += 1
        index += 1
    if text_value.byte_at(text_value.len - 1) != 10:
        count += 1
    return count


function append_grep_lines(
    buffer: ref[string.String],
    text_value: str,
    needle: str,
) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text_value.len:
        if index == text_value.len or text_value.byte_at(index) == 10:
            let stop = if index < text_value.len: index + 1 else: index
            let line = text_value.slice(start, stop - start)
            if line.contains_substring(needle):
                buffer.append(line)
            start = index + 1
        index += 1


function archive_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-archive-")
    defer: remove_temp_directory(dir.as_str())
    var lib = path_ops.join(dir.as_str(), "libonly.mt")
    defer: lib.release()
    var archive = path_ops.join(dir.as_str(), "libonly.a")
    defer: archive.release()
    var lib_text = archive_lib_source()
    defer: lib_text.release()
    common_mod.write_text_required(lib.as_str(), lib_text.as_str())

    let archive_command = array[str, 11](
        self_bin,
        "build",
        "--split",
        lib.as_str(),
        "-I",
        dir.as_str(),
        "--kind",
        "static",
        "--no-cache",
        "-o",
        archive.as_str(),
    )
    var archive_build = run_build(root, archive_command.as_span())
    if not (archive_build.success and fs.is_file(archive.as_str())):
        var message = string.String.create()
        append_status_field(ref_of(message), archive_build.exit_code, archive_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), archive_build.output.as_str(), 8)
        failure_add(failures, "archive-build", message.as_str())
        message.release()
        build_release(ref_of(archive_build))
        return
    build_release(ref_of(archive_build))

    let members_command = array[str, 3]("ar", "t", archive.as_str())
    var members_capture = capture_command(root, root, members_command.as_span())
    if not (
        members_capture.status.term_signal == 0
        and members_capture.status.exit_code == 0
        and line_count(members_capture.stdout.as_str()) >= 1
    ):
        var message = string.String.create()
        message.append("ar t failed: ")
        append_inspect(ref_of(message), members_capture.stdout.as_str())
        failure_add(failures, "archive-members", message.as_str())
        message.release()
        capture_release(ref_of(members_capture))
        return
    capture_release(ref_of(members_capture))

    let symbols_command = array[str, 2]("nm", archive.as_str())
    var symbols_capture = capture_command(root, root, symbols_command.as_span())
    let symbols_ok = (
        symbols_capture.status.term_signal == 0
        and symbols_capture.status.exit_code == 0
        and line_ends_with(symbols_capture.stdout.as_str(), " T libonly_exported_only")
        and line_ends_with(symbols_capture.stdout.as_str(), " T libonly_used")
    )
    if not symbols_ok:
        failure_add(failures, "archive-public-retention", "missing exported public functions in archive")
        capture_release(ref_of(symbols_capture))
        return
    if not line_ends_with(symbols_capture.stdout.as_str(), " R libonly_ANSWER"):
        failure_add(failures, "archive-public-const", "missing external public constant in archive")
    capture_release(ref_of(symbols_capture))

    var shared = path_ops.join(dir.as_str(), "libonly.so")
    defer: shared.release()
    let shared_command = array[str, 11](
        self_bin,
        "build",
        "--split",
        lib.as_str(),
        "-I",
        dir.as_str(),
        "--kind",
        "shared",
        "--no-cache",
        "-o",
        shared.as_str(),
    )
    var shared_build = run_build(root, shared_command.as_span())
    if not (shared_build.success and fs.is_file(shared.as_str())):
        var message = string.String.create()
        append_status_field(ref_of(message), shared_build.exit_code, shared_build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), shared_build.output.as_str(), 8)
        failure_add(failures, "shared-build", message.as_str())
        message.release()
        build_release(ref_of(shared_build))
        return
    build_release(ref_of(shared_build))

    let dynamic_command = array[str, 4]("nm", "-D", "--defined-only", shared.as_str())
    var dynamic_capture = capture_command(root, root, dynamic_command.as_span())
    let dynamic_text = dynamic_capture.stdout.as_str()
    let dynamic_ok = (
        dynamic_capture.status.term_signal == 0
        and dynamic_capture.status.exit_code == 0
        and line_ends_with(dynamic_text, " T libonly_exported_only")
        and line_ends_with(dynamic_text, " R libonly_ANSWER")
        and line_ends_with(dynamic_text, " D libonly_counter")
    )
    if not dynamic_ok:
        var message = string.String.create()
        message.append("missing public symbols in shared object: ")
        append_grep_lines(ref_of(message), dynamic_text, "libonly")
        failure_add(failures, "shared-public-api", message.as_str())
        message.release()
    if (
        dynamic_text.contains_substring("libonly_private_helper")
        or dynamic_text.contains_substring("libonly_SECRET")
        or dynamic_text.contains_substring("libonly_secret_counter")
    ):
        failure_add(failures, "shared-hidden-private", "private symbols leaked into shared dynamic table")
    capture_release(ref_of(dynamic_capture))


function shared_runtime_core_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-shared-runtime-")
    defer: remove_temp_directory(dir.as_str())
    var main = path_ops.join(dir.as_str(), "main.mt")
    defer: main.release()
    var keep = path_ops.join(dir.as_str(), "keep")
    defer: keep.release()
    var output = path_ops.join(dir.as_str(), "app")
    defer: output.release()
    common_mod.write_text_required(main.as_str(), <<-MT
        function main() -> int:
            let s = "abc"
            var i = 1
            return int<-s[i] - 97
    MT
    )

    let build_command = array[str, 12](
        self_bin,
        "build",
        main.as_str(),
        "-I",
        dir.as_str(),
        "--no-cache",
        "--shared-runtime",
        "--explain",
        "--keep-c",
        keep.as_str(),
        "-o",
        output.as_str(),
    )
    var build = run_build(root, build_command.as_span())
    if not (build.success and fs.is_file(output.as_str())):
        var message = string.String.create()
        append_status_field(ref_of(message), build.exit_code, build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), build.output.as_str(), 8)
        failure_add(failures, "shared-runtime-build", message.as_str())
        message.release()
        build_release(ref_of(build))
        return

    var plan = collect_plan_views(build.output.as_str())
    var plan_ok = view_list_contains(
        ref_of(plan), "plan: mode=split kind=executable runtime=on unit-cache=off object-cache=off"
    )
    if plan_ok:
        plan_ok = view_list_contains(ref_of(plan), "plan: runtime object=miss")
    if plan_ok:
        plan_ok = view_list_contains(ref_of(plan), "plan: totals objects=2 reused=0 compiled=2")
    if not plan_ok:
        var message = string.String.create()
        message.append("unexpected plan: ")
        append_view_array_inspect(ref_of(message), ref_of(plan))
        failure_add(failures, "shared-runtime-explain", message.as_str())
        message.release()
    plan.release()
    build_release(ref_of(build))

    let run_command = array[str, 1](output.as_str())
    var run_capture = capture_command(root, root, run_command.as_span())
    if not (run_capture.status.term_signal == 0 and run_capture.status.exit_code == 1):
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != 1")
        failure_add(failures, "shared-runtime-run", message.as_str())
        message.release()
        capture_release(ref_of(run_capture))
        return
    capture_release(ref_of(run_capture))

    var runtime_c = path_ops.join(keep.as_str(), "runtime.c")
    defer: runtime_c.release()
    var unit_c = path_ops.join(keep.as_str(), "unit_0.c")
    defer: unit_c.release()
    if not (fs.is_file(runtime_c.as_str()) and fs.is_file(unit_c.as_str())):
        failure_add(failures, "shared-runtime-files", "missing runtime.c or unit_0.c")
        return
    var runtime_text = common_mod.read_text_required(runtime_c.as_str())
    defer: runtime_text.release()
    var unit_text = common_mod.read_text_required(unit_c.as_str())
    defer: unit_text.release()
    let runtime_view = runtime_text.as_str()
    let unit_view = unit_text.as_str()
    if not (
        runtime_view.contains_substring("uint8_t mt_str_index(mt_str text, uintptr_t index) {")
        and runtime_view.contains_substring("_Noreturn void mt_fatal(const char* message) {")
    ):
        failure_add(failures, "shared-runtime-definitions", "runtime.c lacks external helper definitions")
    if (
        unit_view.contains_substring("uint8_t mt_str_index(mt_str text, uintptr_t index) {")
        or unit_view.contains_substring("static _Noreturn void mt_fatal(const char* message) {")
    ):
        failure_add(failures, "shared-runtime-unit-duplicate", "module unit still defines shared helpers")
    if not (
        unit_view.contains_substring("uint8_t mt_str_index(mt_str text, uintptr_t index);")
        and unit_view.contains_substring("_Noreturn void mt_fatal(const char* message);")
    ):
        failure_add(failures, "shared-runtime-prototypes", "module unit lacks external helper prototypes")

    let nm_command = array[str, 2]("nm", output.as_str())
    var nm_capture = capture_command(root, root, nm_command.as_span())
    if (
        nm_capture.status.term_signal == 0
        and nm_capture.status.exit_code == 0
        and count_line_ends_with(nm_capture.stdout.as_str(), " T mt_fatal") != 1
    ):
        failure_add(failures, "shared-runtime-symbol-count", "mt_fatal not emitted exactly once")
    capture_release(ref_of(nm_capture))

    if not (
        runtime_view.contains_substring("mt_str mt_format_str_make(uintptr_t len) {")
        and runtime_view.contains_substring("mt_str mt_str_slice(mt_str text, uintptr_t start, uintptr_t stop) {")
        and runtime_view.contains_substring("bool mt_str_equal(mt_str left, mt_str right) {")
        and runtime_view.contains_substring("void* mt_async_alloc(uintptr_t size) {")
        and runtime_view.contains_substring("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {")
        and runtime_view.contains_substring("mt_str mt_format_str_make_scratch(uintptr_t len) {")
    ):
        failure_add(failures, "shared-runtime-extended-helpers", "runtime.c lacks extended shared helper definitions")
    if runtime_view.contains_substring("static mt_str mt_format_str_make("):
        failure_add(failures, "shared-runtime-format-static", "format helper still static in runtime.c")
    if unit_view.contains_substring("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {"):
        failure_add(failures, "shared-runtime-scratch-duplicate", "module unit defines the scratch allocator")


function view_list_contains(values: ref[vec.Vec[str]], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).equal(needle):
            return true
        index += 1
    return false


function shared_runtime_format_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    var dir = create_temp_dir_or_die("mtc-split-shared-format-")
    defer: remove_temp_directory(dir.as_str())
    var format_src = common_mod.resolve_path(root, "conformance/stdlib/format_spec.mt")
    defer: format_src.release()
    var keep = path_ops.join(dir.as_str(), "keep")
    defer: keep.release()
    var output = path_ops.join(dir.as_str(), "app")
    defer: output.release()
    let build_command = array[str, 11](
        self_bin,
        "build",
        format_src.as_str(),
        "-I",
        root,
        "--no-cache",
        "--shared-runtime",
        "--keep-c",
        keep.as_str(),
        "-o",
        output.as_str(),
    )
    var build = run_build(root, build_command.as_span())
    if not (build.success and fs.is_file(output.as_str())):
        var message = string.String.create()
        append_status_field(ref_of(message), build.exit_code, build.term_signal)
        message.append(" ")
        append_tail_text(ref_of(message), build.output.as_str(), 8)
        failure_add(failures, "shared-runtime-format-build", message.as_str())
        message.release()
        build_release(ref_of(build))
        return
    build_release(ref_of(build))

    let run_command = array[str, 1](output.as_str())
    var run_capture = capture_command(root, root, run_command.as_span())
    if not (run_capture.status.term_signal == 0 and run_capture.status.exit_code == 0):
        var message = string.String.create()
        message.append("exit ")
        append_exit_status(ref_of(message), run_capture.status.exit_code, run_capture.status.term_signal)
        message.append(" != 0")
        failure_add(failures, "shared-runtime-format-run", message.as_str())
        message.release()
    capture_release(ref_of(run_capture))

    var runtime_c = path_ops.join(keep.as_str(), "runtime.c")
    defer: runtime_c.release()
    var unit_c = path_ops.join(keep.as_str(), "unit_0.c")
    defer: unit_c.release()
    if not (fs.is_file(runtime_c.as_str()) and fs.is_file(unit_c.as_str())):
        failure_add(failures, "shared-runtime-format-files", "missing runtime.c or unit_0.c")
        return
    var runtime_text = common_mod.read_text_required(runtime_c.as_str())
    defer: runtime_text.release()
    var unit_text = common_mod.read_text_required(unit_c.as_str())
    defer: unit_text.release()
    let runtime_view = runtime_text.as_str()
    let unit_view = unit_text.as_str()
    if not (
        unit_view.contains_substring("mt_str mt_format_str_make(uintptr_t len);")
        and unit_view.contains_substring("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment);")
        and not unit_view.contains_substring("mt_str mt_format_str_make(uintptr_t len) {")
    ):
        failure_add(
            failures, "shared-runtime-format-prototype", "module unit lacks shared format helper prototype"
        )
    if not (
        runtime_view.contains_substring("mt_str mt_format_str_make(uintptr_t len) {")
        and runtime_view.contains_substring("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {")
    ):
        failure_add(
            failures, "shared-runtime-format-def", "runtime.c missing non-static format helper definition"
        )


function shared_runtime_case(root: str, self_bin: str, failures: ref[FailureList]) -> void:
    shared_runtime_core_case(root, self_bin, failures)
    shared_runtime_format_case(root, self_bin, failures)


function self_test_count(root: str) -> ptr_uint:
    var directory = path_ops.join(root, "projects/mtc/test")
    defer: directory.release()
    var count: ptr_uint = 0
    match fs.list_entries(directory.as_str()):
        Result.success as payload:
            var entries = payload.value
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as name:
                        if name.value.ends_with(".mt") and (name.value.len == 0 or name.value.byte_at(0) != 46):
                            count += 1
                    Option.none:
                        pass
                index += 1
            entries.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
    return count


function main_test_count(root: str) -> ptr_uint:
    var directory = path_ops.join(root, "test/mt")
    defer: directory.release()
    var count: ptr_uint = 0
    match fs.list_files_recursive(directory.as_str()):
        Result.success as payload:
            var entries = payload.value
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as path:
                        if path.value.ends_with(".mt") and not path.value.contains_substring("/fixtures/"):
                            count += 1
                    Option.none:
                        pass
                index += 1
            entries.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
    return count


function read_source_version(root: str) -> Option[string.String]:
    var help_path = path_ops.join(root, "projects/mtc/src/mtc/cli_help.mt")
    defer: help_path.release()
    match fs.read_text(help_path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            let text_value = content.as_str()
            let prefix = "public const VERSION: str = \""
            var line_start: ptr_uint = 0
            var index: ptr_uint = 0
            while index <= text_value.len:
                if index == text_value.len or text_value.byte_at(index) == 10:
                    let line = text_value.slice(line_start, index - line_start)
                    if line.starts_with(prefix):
                        let start = prefix.len
                        var cursor = start
                        while cursor < line.len and line.byte_at(cursor) != 34:
                            cursor += 1
                        if cursor > start and cursor < line.len:
                            return Option[string.String].some(
                                value = string.String.from_str(line.slice(start, cursor - start))
                            )
                    line_start = index + 1
                index += 1
            return Option[string.String].none


function run_full_suite(
    root: str,
    self_bin: str,
    jobs: int,
    failures: ref[FailureList],
) -> void:
    var version = read_source_version(root)
    var version_found = false
    var version_text = string.String.create()
    defer: version_text.release()
    match version:
        Option.some as found:
            version_text = found.value
            version_found = true
        Option.none:
            pass
    var counts_jobs = common_mod.int_string(jobs)
    defer: counts_jobs.release()
    let self_count = self_test_count(root)
    let main_count = main_test_count(root)
    var dir = create_temp_dir_or_die("mtc-split-self-")
    defer: remove_temp_directory(dir.as_str())
    var compiler = path_ops.join(dir.as_str(), "mtc-split")
    defer: compiler.release()
    let build_command = array[str, 10](
        self_bin,
        "build",
        "--split",
        "projects/mtc",
        "-I",
        root,
        "-o",
        compiler.as_str(),
        "--jobs",
        counts_jobs.as_str(),
    )
    var build = run_build(root, build_command.as_span())
    if not build.success:
        var message = string.String.create()
        append_tail_text(ref_of(message), build.output.as_str(), 12)
        failure_add(failures, "compiler-split-build", message.as_str())
        message.release()
        build_release(ref_of(build))
        return
    build_release(ref_of(build))

    let version_command = array[str, 2](compiler.as_str(), "version")
    var version_capture = capture_command(root, root, version_command.as_span())
    var version_combined = string.String.create()
    version_combined.append(version_capture.stdout.as_str())
    version_combined.append(version_capture.stderr.as_str())
    if not (
        version_capture.status.term_signal == 0
        and version_capture.status.exit_code == 0
        and version_found
        and version_capture.stdout.as_str().contains_substring(version_text.as_str())
    ):
        var message = string.String.create()
        append_tail_text(ref_of(message), version_combined.as_str(), 4)
        failure_add(failures, "compiler-split-version", message.as_str())
        message.release()
    version_combined.release()
    capture_release(ref_of(version_capture))

    let self_test_command = array[str, 9](
        compiler.as_str(),
        "test",
        "projects/mtc",
        "-I",
        root,
        "--timeout",
        "120",
        "--jobs",
        counts_jobs.as_str(),
    )
    var self_test = capture_command(root, root, self_test_command.as_span())
    var self_needle = string.String.create()
    defer: self_needle.release()
    let self_count_int = int<-self_count
    self_needle.append_format(f"#{self_count_int} test file(s), 0 failed")
    if not (
        self_test.status.term_signal == 0
        and self_test.status.exit_code == 0
        and self_test.stdout.as_str().contains_substring(self_needle.as_str())
    ):
        var combined = string.String.create()
        combined.append(self_test.stdout.as_str())
        combined.append(self_test.stderr.as_str())
        var message = string.String.create()
        append_tail_text(ref_of(message), combined.as_str(), 6)
        failure_add(failures, "compiler-split-self", message.as_str())
        message.release()
        combined.release()
    capture_release(ref_of(self_test))

    let main_test_command = array[str, 9](
        compiler.as_str(),
        "test",
        "test/mt",
        "-I",
        root,
        "--timeout",
        "120",
        "--jobs",
        counts_jobs.as_str(),
    )
    var main_test = capture_command(root, root, main_test_command.as_span())
    var main_needle = string.String.create()
    defer: main_needle.release()
    let main_count_int = int<-main_count
    main_needle.append_format(f"#{main_count_int} test file(s), 0 failed")
    if not (
        main_test.status.term_signal == 0
        and main_test.status.exit_code == 0
        and main_test.stdout.as_str().contains_substring(main_needle.as_str())
    ):
        var combined = string.String.create()
        combined.append(main_test.stdout.as_str())
        combined.append(main_test.stderr.as_str())
        var message = string.String.create()
        append_tail_text(ref_of(message), combined.as_str(), 6)
        failure_add(failures, "compiler-split-test-mt", message.as_str())
        message.release()
        combined.release()
    capture_release(ref_of(main_test))


function default_jobs() -> int:
    var count = int<-process_mod.cpu_count()
    if count > 4:
        count = 4
    if count < 1:
        count = 1
    return count


function usage() -> void:
    io.print_line("usage: mtc-tools split_build [--self PATH] [--quick] [--jobs N]")


public function run(args: span[str]) -> int:
    var self_arg = "build/stage2/mtc"
    var quick = false
    var jobs = default_jobs()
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
        else if argument == "--quick":
            quick = true
        else if argument == "--jobs":
            if index < args.len:
                jobs = parse_mod.parse_int(unsafe: read(args.data + index), 10)
                index += 1
            else:
                jobs = 0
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
    if jobs < 1:
        jobs = 1
    if jobs > 4:
        jobs = 4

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
    shared_runtime_case(root.as_str(), self_path.as_str(), ref_of(failures))
    run_case(
        root.as_str(), self_path.as_str(), "array_to_span", "conformance/memory/array_to_span.mt", ref_of(failures)
    )
    run_case(
        root.as_str(), self_path.as_str(), "string_builder", "conformance/stdlib/string_builder.mt", ref_of(failures)
    )
    run_case(root.as_str(), self_path.as_str(), "defer_order", "conformance/control/defer_order.mt", ref_of(failures))
    run_case(
        root.as_str(), self_path.as_str(), "tuple_literal", "conformance/types/tuple_array_literal.mt", ref_of(failures)
    )
    cache_case(root.as_str(), self_path.as_str(), ref_of(failures))
    shutdown_nonzero_case(root.as_str(), self_path.as_str(), ref_of(failures))
    incremental_scratch_case(root.as_str(), self_path.as_str(), ref_of(failures))
    incremental_retention_case(root.as_str(), self_path.as_str(), ref_of(failures))
    incremental_field_store_case(root.as_str(), self_path.as_str(), ref_of(failures))
    late_module_case(root.as_str(), self_path.as_str(), ref_of(failures))
    isolation_case(root.as_str(), self_path.as_str(), ref_of(failures))
    archive_case(root.as_str(), self_path.as_str(), ref_of(failures))
    if not quick:
        run_full_suite(root.as_str(), self_path.as_str(), jobs, ref_of(failures))

    var failure_index: ptr_uint = 0
    while failure_index < failures.items.len():
        let item = failures.items.get(failure_index) else:
            break
        var line = string.String.create()
        line.append("FAIL - ")
        line.append(unsafe: read(item).as_str())
        print_stdout_ruby_line(line.as_str())
        line.release()
        failure_index += 1
    let status_word = if failures.items.len() == 0: "ok" else: "failed"
    let mode_word = if quick: "quick" else: "full"
    var summary = string.String.create()
    summary.append("split_build: ")
    summary.append(status_word)
    summary.append(" (")
    summary.append(mode_word)
    summary.append(")")
    io.print_line(summary.as_str())
    summary.release()
    return if failures.items.len() == 0: 0 else: 1
