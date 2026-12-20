import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str as text
import std.vec as vec
import std.mem.heap as heap
import std.mem.scratch as scratch
import std.process as process_mod
import std.json as json
import std.crypto as crypto
import std.bytes as bytes
import std.parse as parse_mod
import std.fmt as fmt
import std.libc as libc

public const JOB_LIMIT: ptr_uint = 4
public const MEM_CAP_KIB: ptr_uint = 20000000


public function die(code: int, message: str) -> void:
    io.print_err_line(message)
    libc.exit_process(code)


public function build_message(parts: span[str]) -> string.String:
    var buffer = string.String.create()
    var index: ptr_uint = 0
    while index < parts.len:
        buffer.append(unsafe: read(parts.data + index))
        index += 1
    return buffer


public function int_string(value: int) -> string.String:
    var buffer = string.String.create()
    fmt.append_int(ref_of(buffer), value)
    return buffer


public function uint_string(value: ptr_uint) -> string.String:
    var buffer = string.String.create()
    fmt.append_ptr_uint(ref_of(buffer), value)
    return buffer


public function repo_root() -> string.String:
    match fs.current_directory():
        Result.failure as failure:
            var error = failure.error
            error.release()
            die(2, "error: cannot read current directory")
            return string.String.create()
        Result.success as payload:
            var cwd = payload.value
            match fs.canonicalize(cwd.as_str()):
                Result.success as canonical:
                    cwd.release()
                    cwd = canonical.value
                Result.failure as canonical_error:
                    var error = canonical_error.error
                    error.release()
            match fs.find_ancestor_containing(cwd.as_str(), "projects"):
                Option.some as root:
                    cwd.release()
                    return root.value
                Option.none:
                    return cwd


public function resolve_path(root: str, value: str) -> string.String:
    if path_ops.is_absolute(value):
        return string.String.from_str(value)
    return path_ops.join(root, value)


public function relative_to_root(root: str, path: str) -> str:
    if path.starts_with(root) and path.len > root.len and path.byte_at(root.len) == 47:
        return path.slice(root.len + 1, path.len - root.len - 1)
    return path


public function read_text_required(path: str) -> string.String:
    match fs.read_text(path):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            var message = build_message(array[str, 3]("error: cannot read ", path, f": #{error.message.as_str()}"))
            error.release()
            die(1, message.as_str())
            return string.String.create()


public function write_text_required(path: str, content: str) -> void:
    let directory = path_ops.dirname(path)
    if directory.len > 0 and not fs.is_directory(directory):
        match fs.create_directories(directory):
            Result.failure as failure:
                var error = failure.error
                var message = build_message(array[str, 3](
                    "error: cannot create directory ", directory, f": #{error.message.as_str()}"
                ))
                error.release()
                die(1, message.as_str())
                return
            Result.success:
                pass
    match fs.write_text(path, content):
        Result.failure as failure:
            var error = failure.error
            var message = build_message(array[str, 3]("error: cannot write ", path, f": #{error.message.as_str()}"))
            error.release()
            die(1, message.as_str())
        Result.success:
            pass


public function sha256_text(value: str) -> string.String:
    return crypto.sha256_to_str(text.as_byte_span(value))


public function replace_all_text(input: str, old: str, replacement: str) -> string.String:
    var buffer = string.String.from_str(input)
    let result = buffer.replace(old, replacement)
    buffer.release()
    return result


public function first_line_trimmed(value: str) -> string.String:
    var end: ptr_uint = 0
    while end < value.len and value.byte_at(end) != 10:
        end += 1
    return string.String.from_str(value.slice(0, end).trim_ascii_whitespace())


public function sha256_file(path: str) -> string.String:
    match fs.read_bytes(path):
        Result.success as payload:
            var data = payload.value
            let digest = crypto.sha256_to_str(data.as_span())
            data.release()
            return digest
        Result.failure as failure:
            var error = failure.error
            var message = build_message(array[str, 3]("error: cannot digest ", path, f": #{error.message.as_str()}"))
            error.release()
            die(1, message.as_str())
            return string.String.create()


public function clamp_jobs(requested: int) -> ptr_uint:
    if requested > int<-JOB_LIMIT:
        var message = build_message(array[str, 4](
            "warning: --jobs ",
            int_string(requested).as_str(),
            " capped at 4 (each compiler process can peak several GiB)",
            "",
        ))
        io.print_err_line(message.as_str())
        return JOB_LIMIT
    if requested < 1:
        return 1
    return ptr_uint<-requested


public function push_arg(arguments: ref[vec.Vec[string.String]], value: str) -> void:
    arguments.push(string.String.from_str(value))


public function release_arg_strings(arguments: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < arguments.len():
        let item = arguments.get(index) else:
            break
        var value = unsafe: read(item)
        value.release()
        index += 1
    arguments.release()

public struct RunPlan:
    owned: vec.Vec[string.String]
    argv: vec.Vec[str]


function append_plan_arg(plan: ref[RunPlan], value: str) -> void:
    plan.owned.push(string.String.from_str(value))
    let last = plan.owned.get(plan.owned.len() - 1) else:
        fatal(c"tool run plan missing argument")
    unsafe:
        plan.argv.push(read(last).as_str())


public function make_run_plan_mem(args: span[str], timeout_s: int, mem_kib: ptr_uint) -> RunPlan:
    var plan = RunPlan(
        owned = vec.Vec[string.String].create(),
        argv = vec.Vec[str].create(),
    )
    if mem_kib > 0:
        append_plan_arg(ref_of(plan), "bash")
        append_plan_arg(ref_of(plan), "-c")
        var script = string.String.create()
        script.append("ulimit -v ")
        var limit_text = uint_string(mem_kib)
        script.append(limit_text.as_str())
        limit_text.release()
        script.append("; exec \"$@\"")
        append_plan_arg(ref_of(plan), script.as_str())
        script.release()
        append_plan_arg(ref_of(plan), "bash")
    if timeout_s > 0:
        append_plan_arg(ref_of(plan), "timeout")
        var timeout_text = int_string(timeout_s)
        append_plan_arg(ref_of(plan), timeout_text.as_str())
        timeout_text.release()
    var index: ptr_uint = 0
    while index < args.len:
        append_plan_arg(ref_of(plan), unsafe: read(args.data + index))
        index += 1
    return plan


public function make_run_plan(args: span[str], timeout_s: int, limit_mem: bool) -> RunPlan:
    let mem_kib = if limit_mem: MEM_CAP_KIB else: 0
    return make_run_plan_mem(args, timeout_s, mem_kib)


public function release_run_plan(plan: ref[RunPlan]) -> void:
    var index: ptr_uint = 0
    while index < plan.owned.len():
        let item = plan.owned.get(index) else:
            break
        var value = unsafe: read(item)
        value.release()
        index += 1
    plan.owned.release()
    plan.argv.release()


public function release_run_plans(plans: ref[vec.Vec[RunPlan]]) -> void:
    var index: ptr_uint = 0
    while index < plans.len():
        let plan = plans.get(index) else:
            break
        unsafe:
            var owned = read(plan).owned
            var oi: ptr_uint = 0
            while oi < owned.len():
                let item = owned.get(oi) else:
                    break
                var value = read(item)
                value.release()
                oi += 1
            owned.release()
            var argv = read(plan).argv
            argv.release()
        index += 1
    plans.release()


public function run_capture(
    args: span[str],
    cwd: str,
    timeout_s: int,
    limit_mem: bool,
) -> process_mod.CaptureResult:
    var plan = make_run_plan(args, timeout_s, limit_mem)
    var result: process_mod.CaptureResult
    match process_mod.capture_in(plan.argv.as_span(), cwd):
        Result.success as payload:
            result = payload.value
        Result.failure as failure:
            var error = failure.error
            var message = build_message(array[str, 3]("error: command failed: ", error.message.as_str(), ""))
            error.release()
            release_run_plan(ref_of(plan))
            die(1, message.as_str())
            result = process_mod.CaptureResult(
                stdout = string.String.create(),
                stderr = string.String.create(),
                status = process_mod.ExitStatus(exit_code = -1, term_signal = 0),
            )
    release_run_plan(ref_of(plan))
    return result


public function make_run_plan_strings(
    args: ref[vec.Vec[string.String]],
    timeout_s: int,
    limit_mem: bool,
) -> RunPlan:
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    let plan = make_run_plan(views.as_span(), timeout_s, limit_mem)
    views.release()
    return plan


public function run_capture_strings(
    args: ref[vec.Vec[string.String]],
    cwd: str,
    timeout_s: int,
    limit_mem: bool,
) -> process_mod.CaptureResult:
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    let result = run_capture(views.as_span(), cwd, timeout_s, limit_mem)
    views.release()
    return result


public function release_capture_result(result: ref[process_mod.CaptureResult]) -> void:
    result.stdout.release()
    result.stderr.release()


public function run_plans(
    plans: ref[vec.Vec[RunPlan]],
    cwd: str,
    jobs: ptr_uint,
) -> vec.Vec[process_mod.CaptureResult]:
    var commands = vec.Vec[process_mod.BatchCommand].create()
    var index: ptr_uint = 0
    while index < plans.len():
        let plan = plans.get(index) else:
            break
        commands.push(process_mod.BatchCommand(
            command = unsafe: read(plan).argv.as_span(),
            cwd = Option[str].some(value = cwd),
        ))
        index += 1
    var results: vec.Vec[process_mod.CaptureResult]
    match process_mod.capture_batch(commands.as_span(), jobs):
        Result.success as payload:
            results = payload.value
        Result.failure as failure:
            var error = failure.error
            var message = build_message(array[str, 3]("error: batch failed: ", error.message.as_str(), ""))
            error.release()
            commands.release()
            die(1, message.as_str())
            results = vec.Vec[process_mod.CaptureResult].create()
    commands.release()
    return results


public function release_capture_results(results: ref[vec.Vec[process_mod.CaptureResult]]) -> void:
    var index: ptr_uint = 0
    while index < results.len():
        let entry = results.get(index) else:
            break
        unsafe:
            var value = read(entry)
            value.stdout.release()
            value.stderr.release()
        index += 1
    results.release()


public function contains_list(values: ref[vec.Vec[string.String]], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe:
            if read(item).as_str().equal(needle):
                return true
        index += 1
    return false


public function collect_mt_files(
    root: str,
    targets: span[str],
    skip_generated: bool,
) -> vec.Vec[string.String]:
    var files = vec.Vec[string.String].create()
    var ti: ptr_uint = 0
    while ti < targets.len:
        let scratch_mark = scratch.mark()
        defer: scratch.reset(scratch_mark)
        let target = unsafe: read(targets.data + ti)
        var resolved = resolve_path(root, target)
        if fs.is_directory(resolved.as_str()):
            match fs.list_files_recursive(resolved.as_str()):
                Result.success as payload:
                    var entries = payload.value
                    var ei: ptr_uint = 0
                    while ei < entries.values.len():
                        let value = entries.values.get(ei) else:
                            break
                        let value_str = unsafe: read(value).as_str()
                        let base = path_ops.basename(value_str)
                        let skip = skip_generated and base.starts_with("__mt_test_runner_")
                        if value_str.ends_with(".mt") and not skip and not contains_list(ref_of(files), value_str):
                            files.push(string.String.from_str(value_str))
                        ei += 1
                    var released = entries
                    released.release()
                Result.failure as failure:
                    var error = failure.error
                    var message = build_message(array[str, 3](
                        "error: cannot list ", resolved.as_str(), f": #{error.message.as_str()}"
                    ))
                    error.release()
                    resolved.release()
                    die(1, message.as_str())
        else:
            if not contains_list(ref_of(files), resolved.as_str()):
                files.push(string.String.from_str(resolved.as_str()))
        resolved.release()
        ti += 1
    return files


public function release_owned_texts(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        var value = unsafe: read(item)
        value.release()
        index += 1
    values.release()


public function last_lines(text_value: str, count: ptr_uint) -> string.String:
    var total_lines: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text_value.len:
        if text_value.byte_at(index) == 10:
            total_lines += 1
        index += 1
    if text_value.len > 0 and text_value.byte_at(text_value.len - 1) != 10:
        total_lines += 1
    if total_lines <= count:
        return string.String.from_str(text_value)
    let skip = total_lines - count
    var current_line: ptr_uint = 0
    var start: ptr_uint = 0
    index = 0
    while index < text_value.len:
        if text_value.byte_at(index) == 10:
            current_line += 1
            if current_line == skip:
                start = index + 1
                break
        index += 1
    return string.String.from_str(text_value.slice(start, text_value.len - start))


public function load_json_required(path: str) -> json.Value:
    var raw = read_text_required(path)
    match json.parse(raw.as_str()):
        Result.success as payload:
            raw.release()
            return payload.value
        Result.failure as failure:
            var error = failure.error
            var message = build_message(array[str, 4]("error: invalid JSON in ", path, ": ", error.message.as_str()))
            error.message.release()
            raw.release()
            die(1, message.as_str())
            return json.null_value()


public function load_golden_root(path: str, gate: str) -> json.Value:
    var root_value = load_json_required(path)
    let object = root_value.object_value else:
        json.release_value(root_value)
        die(1, "error: golden fixture is not an object")
        return json.null_value()
    var ok = true
    match unsafe: read(object).get_number("format"):
        Option.some as number:
            if number.value != 1.0:
                ok = false
        Option.none:
            ok = false
    match unsafe: read(object).get_string("gate"):
        Option.some as text_value:
            if not text_value.value.equal(gate):
                ok = false
        Option.none:
            ok = false
    if not ok:
        json.release_value(root_value)
        die(1, "error: golden fixture format/gate mismatch")
        return json.null_value()
    return root_value


public function json_require_object(object: ptr[json.Object], key: str) -> ptr[json.Object]:
    let value = unsafe: read(object).get_object(key) else:
        die(1, "error: missing JSON object field")
        return zero[ptr[json.Object]]
    return value


public function json_require_array(object: ptr[json.Object], key: str) -> ptr[json.Array]:
    let value = unsafe: read(object).get_array(key) else:
        die(1, "error: missing JSON array field")
        return zero[ptr[json.Array]]
    return value


public function json_require_string(object: ptr[json.Object], key: str) -> string.String:
    match unsafe: read(object).get_string(key):
        Option.some as value:
            return string.String.from_str(value.value)
        Option.none:
            die(1, "error: missing JSON string field")
            return string.String.create()


public function json_string_field(object: ptr[json.Object], key: str) -> Option[str]:
    return unsafe: read(object).get_string(key)


public function json_number_field(object: ptr[json.Object], key: str) -> Option[double]:
    return unsafe: read(object).get_number(key)


public function json_bool_field(object: ptr[json.Object], key: str) -> Option[bool]:
    return unsafe: read(object).get_boolean(key)


public function json_object_field(object: ptr[json.Object], key: str) -> Option[ptr[json.Object]]:
    let value = unsafe: read(object).get_object(key) else:
        return Option[ptr[json.Object]].none
    return Option[ptr[json.Object]].some(value = value)


public function json_array_field(object: ptr[json.Object], key: str) -> Option[ptr[json.Array]]:
    let value = unsafe: read(object).get_array(key) else:
        return Option[ptr[json.Array]].none
    return Option[ptr[json.Array]].some(value = value)


public function json_array_string(array: ptr[json.Array], index: ptr_uint) -> Option[str]:
    return unsafe: read(array).get_string(index)


public function json_array_object(array: ptr[json.Array], index: ptr_uint) -> ptr[json.Object]?:
    return unsafe: read(array).get_object(index)


public function json_array_number(array: ptr[json.Array], index: ptr_uint) -> Option[double]:
    return unsafe: read(array).get_number(index)


public function json_value_equal(left: json.Value, right: json.Value) -> bool:
    if left.kind != right.kind:
        return false
    match left.kind:
        json.ValueKind.null_:
            return true
        json.ValueKind.boolean:
            return left.boolean_value == right.boolean_value
        json.ValueKind.number:
            return left.number_value == right.number_value
        json.ValueKind.string_:
            return left.string_value.as_str().equal(right.string_value.as_str())
        json.ValueKind.array_:
            let left_array = left.array_value else:
                return right.array_value == null
            let right_array = right.array_value else:
                return false
            unsafe:
                if read(left_array).len() != read(right_array).len():
                    return false
                var index: ptr_uint = 0
                while index < read(left_array).len():
                    let lv = read(left_array).get(index) else:
                        return false
                    let rv = read(right_array).get(index) else:
                        return false
                    if not json_value_equal(read(lv), read(rv)):
                        return false
                    index += 1
                return true
        json.ValueKind.object_:
            let left_object = left.object_value else:
                return right.object_value == null
            let right_object = right.object_value else:
                return false
            unsafe:
                if read(left_object).len() != read(right_object).len():
                    return false
                var index: ptr_uint = 0
                while index < read(left_object).len():
                    let entry = read(left_object).entries.get(index) else:
                        return false
                    let key = read(entry).key.as_str()
                    let rv = read(right_object).get(key) else:
                        return false
                    if not json_value_equal(read(entry).value, read(rv)):
                        return false
                    index += 1
                return true
    return false


public function json_value_description(value: json.Value) -> string.String:
    match value.kind:
        json.ValueKind.null_:
            return string.String.from_str("null")
        json.ValueKind.boolean:
            return string.String.from_str(if value.boolean_value: "true" else: "false")
        json.ValueKind.number:
            var buffer = string.String.create()
            fmt.append_double(ref_of(buffer), value.number_value)
            return buffer
        json.ValueKind.string_:
            var buffer = string.String.create()
            buffer.append("\"")
            buffer.append(value.string_value.as_str())
            buffer.append("\"")
            return buffer
        json.ValueKind.array_:
            return string.String.from_str("[...]")
        json.ValueKind.object_:
            return string.String.from_str("{...}")
    return string.String.from_str("?")
