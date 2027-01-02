## End-to-end smoke for the AI-first compiler services (`mtc query`,
## `context`, `impact`, `verify`) over a disposable Git fixture, including
## intentional failure and recovery plus existing CLI regression checks.
##
##   mtc-tools services_smoke [--self PATH] [--verbose]

import std.env as env
import std.fs as fs
import std.json as json
import std.path as path_ops
import std.process as process_mod
import std.stdio as io
import std.str
import std.string as string
import std.time as time
import std.vec as vec
import common as common_mod
import smoke_http_support as smoke_http


struct ServicesFixture:
    root: string.String
    repo: string.String


function run_cli(root: str, self_bin: str, arguments: span[str]) -> process_mod.CaptureResult:
    var command = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(command), self_bin)
    var index: ptr_uint = 0
    while index < arguments.len:
        common_mod.push_arg(ref_of(command), unsafe: read(arguments.data + index))
        index += 1
    let result = common_mod.run_capture_strings(ref_of(command), root, 120, true)
    common_mod.release_arg_strings(ref_of(command))
    return result


function monotonic_ms() -> double:
    var ts = zero[time.TimeSpec]
    if time.monotonic(ref_of(ts)) != 0:
        return 0.0
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1000000.0


function build_cli_command(self_bin: str, arguments: span[str]) -> vec.Vec[string.String]:
    var command = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(command), self_bin)
    var index: ptr_uint = 0
    while index < arguments.len:
        common_mod.push_arg(ref_of(command), unsafe: read(arguments.data + index))
        index += 1
    return command


function spawn_cli_env(
    root: str,
    self_bin: str,
    arguments: span[str],
    extra_env: span[process_mod.EnvironmentEntry],
) -> process_mod.ChildProcess:
    var command = build_cli_command(self_bin, arguments)
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < command.len():
        let item = command.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    let spawned = process_mod.spawn_inheriting_env(
        views.as_span(), Option[str].some(value = root), extra_env,
    )
    views.release()
    common_mod.release_arg_strings(ref_of(command))
    match spawned:
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            var message = string.String.from_str("spawn failed: ")
            message.append(error.message.as_str())
            error.message.release()
            common_mod.die(1, message.as_str())
            return zero[process_mod.ChildProcess]


function collect_child(
    child: ref[process_mod.ChildProcess],
    timeout_ms: double,
    label: str,
) -> process_mod.CaptureResult:
    var stdout_buf = string.String.create()
    var stderr_buf = string.String.create()
    var stdout_open = true
    var stderr_open = true
    var deadline = monotonic_ms() + timeout_ms
    var finished = false
    var exit_code: long = -1
    var term_signal: int = 0
    while not finished:
        if monotonic_ms() >= deadline:
            let _ = child.kill(9)
            let _ = child.wait()
            child.release()
            common_mod.die(1, common_mod.build_message(array[str, 3](label, ": timed out", "")).as_str())
        var did_read = false
        if stdout_open:
            did_read = true
            match child.read_stdout(5):
                Result.success as payload:
                    var data = payload.value
                    if data.data.len > 0:
                        stdout_buf.append(data.data.as_str())
                    let closed = data.closed
                    data.release()
                    if closed:
                        stdout_open = false
                        let _ = child.close_stdout()
                Result.failure:
                    stdout_open = false
        if stderr_open:
            did_read = true
            match child.read_stderr(5):
                Result.success as payload:
                    var data = payload.value
                    if data.data.len > 0:
                        stderr_buf.append(data.data.as_str())
                    let closed = data.closed
                    data.release()
                    if closed:
                        stderr_open = false
                        let _ = child.close_stderr()
                Result.failure:
                    stderr_open = false
        if not stdout_open and not stderr_open:
            match child.try_wait():
                Result.success as status_option:
                    match status_option.value:
                        Option.some as status:
                            exit_code = status.value.exit_code
                            term_signal = status.value.term_signal
                            finished = true
                        Option.none:
                            time.sleep(time.milliseconds(2))
                Result.failure as wait_failure:
                    var wait_error = wait_failure.error
                    wait_error.release()
                    time.sleep(time.milliseconds(2))
        else if not did_read:
            time.sleep(time.milliseconds(2))
    child.release()
    return process_mod.CaptureResult(
        stdout = stdout_buf,
        stderr = stderr_buf,
        status = process_mod.ExitStatus(exit_code = exit_code, term_signal = term_signal),
    )


function wait_for_path(path: str, timeout_ms: double) -> bool:
    var deadline = monotonic_ms() + timeout_ms
    while monotonic_ms() < deadline:
        if fs.exists(path):
            return true
        time.sleep(time.milliseconds(5))
    return fs.exists(path)


function read_pid_file(path: str) -> string.String:
    var raw = common_mod.read_text_required(path)
    defer: raw.release()
    return string.String.from_str(raw.as_str().trim_ascii_whitespace())


function process_is_alive(pid_text: str) -> bool:
    var script = string.String.from_str("kill -0 ")
    defer: script.release()
    script.append(pid_text)
    var command = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(command), "/bin/sh")
    common_mod.push_arg(ref_of(command), "-c")
    common_mod.push_arg(ref_of(command), script.as_str())
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < command.len():
        let item = command.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    let result = process_mod.capture_in(views.as_span(), "/tmp")
    views.release()
    common_mod.release_arg_strings(ref_of(command))
    match result:
        Result.success as payload:
            var capture = payload.value
            let alive = capture.status.success()
            capture.release()
            return alive
        Result.failure as failure:
            var error = failure.error
            error.message.release()
            return false


function object_int(object: ptr[json.Object], key_name: str, label: str) -> int:
    return object_number_int(object, key_name, label)


function array_len(array: ptr[json.Array]) -> ptr_uint:
    return unsafe: read(array).len()


function array_string(array: ptr[json.Array], index: ptr_uint) -> string.String:
    match common_mod.json_array_string(array, index):
        Option.some as value:
            return string.String.from_str(value.value)
        Option.none:
            return string.String.create()


function stage_by_name(object: ptr[json.Object], wanted: str, label: str) -> ptr[json.Object]:
    let stages = object_array(object, "stages", label)
    var index: ptr_uint = 0
    while index < array_len(stages):
        let stage = common_mod.json_array_object(stages, index) else:
            index += 1
            continue
        match common_mod.json_string_field(stage, "name"):
            Option.some as name:
                if name.value.equal(wanted):
                    return stage
            Option.none:
                pass
        index += 1
    common_mod.die(1, common_mod.build_message(array[str, 4](label, ": missing stage ", wanted, "")).as_str())
    return zero[ptr[json.Object]]


function require_json_array_has_string(
    array: ptr[json.Array],
    wanted: str,
    label: str,
) -> void:
    if not array_has_string(array, wanted):
        common_mod.die(
            1,
            common_mod.build_message(array[str, 4](label, ": missing value ", wanted, "")).as_str(),
        )


function remove_repo_file(repo: str, rel: str) -> void:
    var path = path_ops.join(repo, rel)
    defer: path.release()
    match fs.remove(path.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()


function wait_process_dead(pid_text: str, timeout_ms: double) -> bool:
    var deadline = monotonic_ms() + timeout_ms
    while monotonic_ms() < deadline:
        if not process_is_alive(pid_text):
            return true
        time.sleep(time.milliseconds(10))
    return not process_is_alive(pid_text)


function require_rc(capture: ref[process_mod.CaptureResult], label: str, expected: int) -> void:
    if capture.status.term_signal == 0 and int<-capture.status.exit_code == expected:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": exit ")
    var code_text = smoke_http.exit_status_text(capture.status)
    message.append(code_text.as_str())
    code_text.release()
    message.append(", stdout=")
    message.append(capture.stdout.as_str().slice(0, min_uint(capture.stdout.len, 300)))
    message.append(", stderr=")
    message.append(capture.stderr.as_str().slice(0, min_uint(capture.stderr.len, 300)))
    common_mod.die(1, message.as_str())


function min_uint(left: ptr_uint, right: ptr_uint) -> ptr_uint:
    if left < right:
        return left
    return right


function require_one_json_line(text: str, label: str) -> void:
    if text.len == 0 or text.byte_at(text.len - 1) != 10:
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": missing trailing newline", "")).as_str())
    var newlines: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 10:
            newlines += 1
        index += 1
    if newlines != 1:
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": expected one JSON line", "")).as_str())


function parse_json_capture(
    capture: ref[process_mod.CaptureResult],
    label: str,
    expected_rc: int,
) -> json.Value:
    require_rc(ref_of(capture), label, expected_rc)
    require_one_json_line(capture.stdout.as_str(), label)
    let parsed = json.parse(capture.stdout.as_str()) else as error:
        var parse_error = error
        var message = string.String.create()
        message.append(label)
        message.append(": invalid JSON: ")
        message.append(parse_error.message.as_str())
        parse_error.release()
        common_mod.die(1, message.as_str())
        return zero[json.Value]
    return parsed


function require_object(value: json.Value, label: str) -> ptr[json.Object]:
    let object = value.object_value else:
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": expected JSON object", "")).as_str())
        return zero[ptr[json.Object]]
    return object


function object_string(object: ptr[json.Object], key_name: str, label: str) -> string.String:
    match common_mod.json_string_field(object, key_name):
        Option.some as value:
            return string.String.from_str(value.value)
        Option.none:
            common_mod.die(
                1, common_mod.build_message(array[str, 5](label, ": missing string field ", key_name, "", "")).as_str()
            )
            return string.String.create()


function object_bool(object: ptr[json.Object], key_name: str, label: str) -> bool:
    match common_mod.json_bool_field(object, key_name):
        Option.some as value:
            return value.value
        Option.none:
            common_mod.die(
                1, common_mod.build_message(array[str, 5](label, ": missing bool field ", key_name, "", "")).as_str()
            )
            return false


function object_object(object: ptr[json.Object], key_name: str, label: str) -> ptr[json.Object]:
    let field_object = common_mod.json_object_field(object, key_name) else:
        common_mod.die(
            1, common_mod.build_message(array[str, 5](label, ": missing object field ", key_name, "", "")).as_str()
        )
        return zero[ptr[json.Object]]
    return field_object


function object_array(object: ptr[json.Object], key_name: str, label: str) -> ptr[json.Array]:
    let field_array = common_mod.json_array_field(object, key_name) else:
        common_mod.die(
            1, common_mod.build_message(array[str, 5](label, ": missing array field ", key_name, "", "")).as_str()
        )
        return zero[ptr[json.Array]]
    return field_array


function object_number_int(object: ptr[json.Object], key_name: str, label: str) -> int:
    match common_mod.json_number_field(object, key_name):
        Option.some as value:
            return int<-value.value
        Option.none:
            common_mod.die(
                1, common_mod.build_message(array[str, 5](label, ": missing number field ", key_name, "", "")).as_str()
            )
            return 0


function array_has_string_field(array: ptr[json.Array], key_name: str, wanted: str) -> bool:
    var index: ptr_uint = 0
    let length = unsafe: read(array).len()
    while index < length:
        let item_ptr = common_mod.json_array_object(array, index) else:
            index += 1
            continue
        match common_mod.json_string_field(item_ptr, key_name):
            Option.some as value:
                if value.value.equal(wanted):
                    return true
            Option.none:
                pass
        index += 1
    return false


function array_has_string(array: ptr[json.Array], wanted: str) -> bool:
    var index: ptr_uint = 0
    let length = unsafe: read(array).len()
    while index < length:
        match common_mod.json_array_string(array, index):
            Option.some as value:
                if value.value.equal(wanted):
                    return true
            Option.none:
                pass
        index += 1
    return false


function release_cli_arg_strings(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function copy_retry_argv_strings(
    budget: ptr[json.Object],
    label: str,
) -> vec.Vec[string.String]:
    let retry = object_object(budget, "retry", label)
    var action = object_string(retry, "action", label)
    defer: action.release()
    var option = object_string(retry, "option", label)
    defer: option.release()
    if (
        not action.as_str().equal("replace")
        or not option.as_str().equal("--max-bytes")
    ):
        common_mod.die(1, common_mod.build_message(
            array[str, 3](label, ": invalid retry action/option", "")
        ).as_str())
    let tokens = object_array(retry, "argv", label)
    var args = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < array_len(tokens):
        match common_mod.json_array_string(tokens, index):
            Option.some as value:
                args.push(string.String.from_str(value.value))
            Option.none:
                release_cli_arg_strings(ref_of(args))
                common_mod.die(1, common_mod.build_message(
                    array[str, 3](label, ": retry argv must be a string array", "")
                ).as_str())
        index += 1
    return args


function require_retry_argv_tokens(
    budget: ptr[json.Object],
    expected_value: int,
    expected_tokens: span[str],
    label: str,
) -> void:
    let retry = object_object(budget, "retry", label)
    var action = object_string(retry, "action", label)
    defer: action.release()
    var option = object_string(retry, "option", label)
    defer: option.release()
    if (
        not action.as_str().equal("replace")
        or not option.as_str().equal("--max-bytes")
    ):
        common_mod.die(1, common_mod.build_message(
            array[str, 3](label, ": invalid retry action/option", "")
        ).as_str())
    if object_number_int(retry, "value", label) != expected_value:
        common_mod.die(1, common_mod.build_message(
            array[str, 3](label, ": retry value mismatch", "")
        ).as_str())
    let tokens = object_array(retry, "argv", label)
    if array_len(tokens) != expected_tokens.len:
        common_mod.die(1, common_mod.build_message(
            array[str, 3](label, ": retry argv length mismatch", "")
        ).as_str())
    var index: ptr_uint = 0
    while index < expected_tokens.len:
        match common_mod.json_array_string(tokens, index):
            Option.some as item:
                if not item.value.equal(expected_tokens[index]):
                    var message = string.String.create()
                    defer: message.release()
                    message.append(label)
                    message.append(": retry argv token mismatch at index ")
                    var index_text = common_mod.uint_string(index)
                    message.append(index_text.as_str())
                    index_text.release()
                    common_mod.die(1, message.as_str())
            Option.none:
                common_mod.die(1, common_mod.build_message(
                    array[str, 3](label, ": retry argv must be a string array", "")
                ).as_str())
        index += 1


function run_cli_owned_args(
    root: str,
    self_bin: str,
    args: ref[vec.Vec[string.String]],
) -> process_mod.CaptureResult:
    var views = vec.Vec[str].create()
    defer: views.release()
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    return run_cli(root, self_bin, views.as_span())


function follow_retry_until_untruncated(
    root: str,
    self_bin: str,
    initial_budget: ptr[json.Object],
    label: str,
) -> json.Value:
    var args = copy_retry_argv_strings(initial_budget, label)
    var step: ptr_uint = 0
    while step < 8:
        var capture = run_cli_owned_args(root, self_bin, ref_of(args))
        release_cli_arg_strings(ref_of(args))
        let value = parse_json_capture(ref_of(capture), label, 0)
        let obj = require_object(value, label)
        let budget = object_object(obj, "budget", label)
        let max_bytes = object_number_int(budget, "max_bytes", label)
        let violated = (
            int<-capture.stdout.len > max_bytes
            or capture.stdout.as_str().contains_substring(root)
            or not object_bool(obj, "ok", label)
        )
        common_mod.release_capture_result(ref_of(capture))
        if violated:
            json.release_value(value)
            common_mod.die(1, common_mod.build_message(
                array[str, 3](label, ": retry replay violated budget/ok/no-path contract", "")
            ).as_str())
        if not object_bool(budget, "truncated", label):
            return value
        args = copy_retry_argv_strings(budget, label)
        json.release_value(value)
        step += 1
    common_mod.die(1, common_mod.build_message(
        array[str, 3](label, ": retry replay did not converge", "")
    ).as_str())
    return json.null_value()


function follow_retry_and_require_gap(
    root: str,
    self_bin: str,
    budget: ptr[json.Object],
    expected_value: int,
    expected_argv: span[str],
    expected_complete: bool,
    expected_gap: str,
    label: str,
) -> json.Value:
    require_retry_argv_tokens(budget, expected_value, expected_argv, label)
    let final_value = follow_retry_until_untruncated(
        root, self_bin, budget, label,
    )
    let obj = require_object(final_value, label)
    let final_budget = object_object(obj, "budget", label)
    var wrong = (
        object_bool(final_budget, "truncated", label)
        or object_bool(obj, "complete", label) != expected_complete
    )
    if not wrong:
        let gaps = object_array(obj, "coverage_gaps", label)
        if expected_gap.len > 0:
            if not array_has_string_field(gaps, "code", expected_gap):
                wrong = true
        else:
            if array_len(gaps) != 0:
                wrong = true
    if wrong:
        json.release_value(final_value)
        common_mod.die(1, common_mod.build_message(
            array[str, 3](label, ": retry final completeness/gap mismatch", "")
        ).as_str())
    return final_value


function require_same_count(
    left: ptr[json.Object],
    right: ptr[json.Object],
    key_name: str,
    label: str,
) -> void:
    if object_number_int(left, key_name, label) != object_number_int(right, key_name, label):
        var message = string.String.create()
        defer: message.release()
        message.append(label)
        message.append(": count mismatch for ")
        message.append(key_name)
        common_mod.die(1, message.as_str())


function run_git(repo: str, arguments: span[str]) -> void:
    var command = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(command), "git")
    common_mod.push_arg(ref_of(command), "-C")
    common_mod.push_arg(ref_of(command), repo)
    var index: ptr_uint = 0
    while index < arguments.len:
        common_mod.push_arg(ref_of(command), unsafe: read(arguments.data + index))
        index += 1
    let capture = common_mod.run_capture_strings(ref_of(command), repo, 60, false)
    var capture_failed = capture.status.term_signal != 0 or int<-capture.status.exit_code != 0
    if capture_failed:
        var status_text = smoke_http.exit_status_text(capture.status)
        var message = string.String.from_str("git fixture command failed status=")
        message.append(status_text.as_str())
        status_text.release()
        message.append(" signal=")
        message.append(if capture.status.term_signal != 0: "yes" else: "no")
        message.append(" stderr=")
        message.append(capture.stderr.as_str())
        message.append(" stdout=")
        message.append(capture.stdout.as_str())
        message.append(" cmd=")
        var ci_message: ptr_uint = 0
        while ci_message < command.len():
            let ci_ptr = command.get(ci_message) else:
                break
            message.append(" ")
            message.append(unsafe: read(ci_ptr).as_str())
            ci_message += 1
        common_mod.release_arg_strings(ref_of(command))
        common_mod.release_capture_result(ref_of(capture))
        common_mod.die(1, message.as_str())
        message.release()
    common_mod.release_arg_strings(ref_of(command))
    common_mod.release_capture_result(ref_of(capture))


function write_repo_file(repo: str, rel: str, content: str) -> void:
    var path = path_ops.join(repo, rel)
    defer: path.release()
    common_mod.write_text_required(path.as_str(), content)


function write_fixture(root: str) -> ServicesFixture:
    var repo_path = path_ops.join(root, "inventory")
    var repo = string.String.from_str(repo_path.as_str())
    repo_path.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"inventory\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        repo.as_str(), "src/inventory.mt",
        "## Kho hàng.\n\n## Whether incoming fits.\npublic function can_add(current: int, incoming: int, limit: int) -> bool:\n    return current + incoming <= limit\n",
    )
    write_repo_file(
        repo.as_str(), "src/pickup.mt",
        "import inventory\n\n\n## Pickup wrapper.\npublic function try_pickup(current: int, incoming: int, limit: int) -> bool:\n    return inventory.can_add(current, incoming, limit)\n",
    )
    write_repo_file(
        repo.as_str(), "src/distractor.mt",
        "## Other module, same spelling.\npublic function can_add(value: int) -> bool:\n    return value > 0\n",
    )
    write_repo_file(
        repo.as_str(), "tests/inventory_test.mt",
        "import inventory\nimport pickup\n\n\n@[test]\nfunction test_exact_capacity() -> void:\n    expect(pickup.try_pickup(7, 3, 10))\n\n\n@[test]\nfunction test_over_capacity() -> void:\n    expect(not pickup.try_pickup(7, 4, 10))\n",
    )
    write_repo_file(
        repo.as_str(), "tests/unrelated_test.mt",
        "import distractor\n\n\n@[test]\nfunction test_distractor() -> void:\n    expect(distractor.can_add(2))\n",
    )
    write_repo_file(repo.as_str(), ".gitignore", "build/\nout/\n")
    run_git(repo.as_str(), array[str, 1]("init").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    return ServicesFixture(root = string.String.from_str(root), repo = repo)


function git_commit(repo: str) -> void:
    run_git(repo, array[str, 4]("commit", "-q", "-m", "baseline").as_span())


function exercise_help(root: str, self_bin: str) -> void:
    var help_capture = run_cli(root, self_bin, array[str, 1]("--help").as_span())
    defer: common_mod.release_capture_result(ref_of(help_capture))
    require_rc(ref_of(help_capture), "help", 0)
    let help_text = help_capture.stdout.as_str()
    let names = array[str, 4]("query", "context", "impact", "verify")
    var index: ptr_uint = 0
    while index < 4:
        if not help_text.contains_substring(names[index]):
            common_mod.die(1, "help: missing new command")
        index += 1
    var verify_help = run_cli(root, self_bin, array[str, 2]("help", "verify").as_span())
    defer: common_mod.release_capture_result(ref_of(verify_help))
    require_rc(ref_of(verify_help), "help verify", 0)
    if (
        not verify_help.stdout.as_str().contains_substring("--changed")
        or not verify_help.stdout.as_str().contains_substring("--quick")
    ):
        common_mod.die(1, "help verify: missing scope options")
    var query_help = run_cli(root, self_bin, array[str, 2]("help", "query").as_span())
    defer: common_mod.release_capture_result(ref_of(query_help))
    require_rc(ref_of(query_help), "help query", 0)
    if (
        not query_help.stdout.as_str().contains_substring("project")
        or not query_help.stdout.as_str().contains_substring("callers")
        or not query_help.stdout.as_str().contains_substring("callees")
        or not query_help.stdout.as_str().contains_substring("implementations")
        or not query_help.stdout.as_str().contains_substring("--max-bytes")
    ):
        common_mod.die(1, "help query: missing discovery syntax or option")
    var completions = run_cli(root, self_bin, array[str, 2]("completions", "bash").as_span())
    defer: common_mod.release_capture_result(ref_of(completions))
    require_rc(ref_of(completions), "completions bash", 0)
    var ci: ptr_uint = 0
    while ci < 4:
        if not completions.stdout.as_str().contains_substring(names[ci]):
            common_mod.die(1, "completions: missing new command")
        ci += 1


function exercise_query_and_context(root: str, self_bin: str, repo: str) -> void:
    var candidates_capture = run_cli(
        repo, self_bin, array[str, 5]("query", "symbol", "can_add", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(candidates_capture))
    let candidates_value = parse_json_capture(ref_of(candidates_capture), "query candidates", 0)
    defer: json.release_value(candidates_value)
    let candidates_object = require_object(candidates_value, "query candidates")
    if (
        not object_bool(candidates_object, "ok", "query candidates")
        or object_bool(candidates_object, "resolved", "query candidates")
    ):
        common_mod.die(1, "query candidates: expected unresolved ok result")
    let candidates_array = object_array(candidates_object, "candidates", "query candidates")
    if unsafe: read(candidates_array).len() != 2:
        common_mod.die(1, "query candidates: expected two candidates")
    let has_inventory = array_has_string_field(candidates_array, "qualified_name", "inventory.can_add")
    let has_distractor = array_has_string_field(candidates_array, "qualified_name", "distractor.can_add")
    if not has_inventory or not has_distractor:
        common_mod.die(1, "query candidates: missing qualified identities")

    var symbol_capture = run_cli(
        repo, self_bin, array[str, 5]("query", "symbol", "inventory.can_add", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(symbol_capture))
    let symbol_value = parse_json_capture(ref_of(symbol_capture), "query symbol", 0)
    defer: json.release_value(symbol_value)
    let symbol_object = require_object(symbol_value, "query symbol")
    let symbol_field = object_object(symbol_object, "symbol", "query symbol")
    let range_field = object_object(symbol_field, "range", "query symbol")
    let start_field = object_object(range_field, "start", "query symbol")
    let end_field = object_object(range_field, "end", "query symbol")
    let start_line_ok = object_number_int(start_field, "line", "query symbol") == 4
    let start_col_ok = object_number_int(start_field, "column", "query symbol") == 17
    let start_offset_ok = object_number_int(start_field, "offset", "query symbol") == 57
    if not start_line_ok or not start_col_ok or not start_offset_ok:
        common_mod.die(1, "query symbol: range start mismatch")
    let end_line_ok = object_number_int(end_field, "line", "query symbol") == 5
    let end_col_ok = object_number_int(end_field, "column", "query symbol") == 39
    if not end_line_ok or not end_col_ok:
        common_mod.die(1, "query symbol: range end mismatch")
    let scope_field = object_object(symbol_object, "scope", "query symbol")
    var scope_package = object_string(scope_field, "package", "query symbol")
    defer: scope_package.release()
    if not scope_package.as_str().equal("inventory"):
        common_mod.die(1, "query symbol: scope package mismatch")

    var inspect_capture = run_cli(
        repo, self_bin, array[str, 4]("inspect", "src/inventory.mt", "--format", "json").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(inspect_capture))
    require_rc(ref_of(inspect_capture), "inspect regression", 0)
    let inspect_name_ok = inspect_capture.stdout.as_str().contains_substring("\"qualified_name\":\"inventory.can_add\"")
    let inspect_offset_ok = inspect_capture.stdout.as_str().contains_substring("\"offset\":57")
    if not inspect_name_ok or not inspect_offset_ok:
        common_mod.die(1, "inspect regression: declaration identity or range missing")

    var refs_capture = run_cli(
        repo, self_bin, array[str, 5]("query", "references", "inventory.can_add", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(refs_capture))
    let refs_value = parse_json_capture(ref_of(refs_capture), "query references", 0)
    defer: json.release_value(refs_value)
    let refs_object = require_object(refs_value, "query references")
    let refs_array = object_array(refs_object, "references", "query references")
    if unsafe: read(refs_array).len() != 1:
        common_mod.die(1, "query references: expected one direct reference")
    if not array_has_string_field(refs_array, "from", "pickup.try_pickup"):
        common_mod.die(1, "query references: missing caller")

    var context_capture = run_cli(
        repo, self_bin,
        array[str, 8](
            "context", "inventory.can_add", "--depth", "2", "--max-bytes", "8192", "--format", "json"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(context_capture))
    let context_value = parse_json_capture(ref_of(context_capture), "context", 0)
    defer: json.release_value(context_value)
    let context_object = require_object(context_value, "context")
    let budget_field = object_object(context_object, "budget", "context")
    if object_number_int(budget_field, "minimum_bytes", "context") != 1536:
        common_mod.die(1, "context: minimum budget mismatch")
    let tests_field = object_array(context_object, "tests", "context")
    if unsafe: read(tests_field).len() < 2:
        common_mod.die(1, "context: expected transitive tests")
    let callers_field = object_array(context_object, "callers", "context")
    if unsafe: read(callers_field).len() == 0:
        common_mod.die(1, "context: expected direct callers")

    var min_fail = run_cli(
        repo, self_bin,
        array[str, 6]("context", "inventory.can_add", "--max-bytes", "1535", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(min_fail))
    let fail_value = parse_json_capture(ref_of(min_fail), "context small budget", 1)
    defer: json.release_value(fail_value)
    let fail_object = require_object(fail_value, "context small budget")
    if object_bool(fail_object, "ok", "context small budget"):
        common_mod.die(1, "context small budget: expected failure")
    let fail_diags = object_array(fail_object, "diagnostics", "context small budget")
    if not array_has_string_field(fail_diags, "code", "context/budget-too-small"):
        common_mod.die(1, "context small budget: missing reason code")

    var min_ok = run_cli(
        repo, self_bin,
        array[str, 6]("context", "inventory.can_add", "--max-bytes", "1536", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(min_ok))
    let min_value = parse_json_capture(ref_of(min_ok), "context min budget", 0)
    defer: json.release_value(min_value)
    if min_ok.stdout.len > 1536:
        common_mod.die(1, "context min budget: response exceeded --max-bytes")

    var markdown = run_cli(
        repo, self_bin,
        array[str, 6]("context", "inventory.can_add", "--max-bytes", "2048", "--format", "markdown").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(markdown))
    require_rc(ref_of(markdown), "context markdown", 0)
    let md_title_ok = markdown.stdout.as_str().contains_substring("# Context: inventory.can_add")
    let md_budget_ok = markdown.stdout.as_str().contains_substring("## Budget")
    let md_size_ok = markdown.stdout.len <= 2048
    if not md_title_ok or not md_budget_ok or not md_size_ok:
        common_mod.die(1, "context markdown: invalid bounded output")


function exercise_impact_verify(root: str, self_bin: str, repo: str) -> void:
    var impact_symbol = run_cli(
        repo, self_bin, array[str, 4]("impact", "inventory.can_add", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact_symbol))
    let impact_value = parse_json_capture(ref_of(impact_symbol), "impact symbol", 0)
    defer: json.release_value(impact_value)
    let impact_object = require_object(impact_value, "impact symbol")
    let selection_object = object_object(impact_object, "selection", "impact symbol")
    if object_bool(selection_object, "fallback_required", "impact symbol"):
        common_mod.die(1, "impact symbol: unexpected fallback")
    let affected_object = object_object(impact_object, "affected", "impact symbol")
    let files_array = object_array(affected_object, "files", "impact symbol")
    if not array_has_string(files_array, "src/pickup.mt"):
        common_mod.die(1, "impact symbol: missing affected caller file")

    var full_before = run_cli(repo, self_bin, array[str, 4]("verify", "--full", "--format", "json").as_span())
    defer: common_mod.release_capture_result(ref_of(full_before))
    let full_value = parse_json_capture(ref_of(full_before), "verify full baseline", 0)
    defer: json.release_value(full_value)
    let full_object = require_object(full_value, "verify full baseline")
    if not object_bool(full_object, "complete", "verify full baseline"):
        common_mod.die(1, "verify full baseline: expected complete success")
    let full_stages = object_array(full_object, "stages", "verify full baseline")
    if unsafe: read(full_stages).len() != 5:
        common_mod.die(1, "verify full baseline: expected five stages")

    var quick = run_cli(repo, self_bin, array[str, 4]("verify", "--quick", "--format", "json").as_span())
    defer: common_mod.release_capture_result(ref_of(quick))
    let quick_value = parse_json_capture(ref_of(quick), "verify quick", 0)
    defer: json.release_value(quick_value)
    let quick_object = require_object(quick_value, "verify quick")
    if not object_bool(quick_object, "ok", "verify quick"):
        common_mod.die(1, "verify quick: expected ok")

    var source_path = path_ops.join(repo, "src/inventory.mt")
    defer: source_path.release()
    var source_before = common_mod.read_text_required(source_path.as_str())
    defer: source_before.release()
    var broken_text = common_mod.replace_all_text(source_before.as_str(), "<= limit", "< limit")
    defer: broken_text.release()
    common_mod.write_text_required(source_path.as_str(), broken_text.as_str())

    var impact_mut = run_cli(
        repo, self_bin, array[str, 5]("impact", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact_mut))
    let mut_value = parse_json_capture(ref_of(impact_mut), "impact revision", 0)
    defer: json.release_value(mut_value)
    let mut_object = require_object(mut_value, "impact revision")
    let mut_changes = object_array(mut_object, "changes", "impact revision")
    if not array_has_string_field(mut_changes, "qualified_name", "inventory.can_add"):
        common_mod.die(1, "impact revision: missing changed symbol")
    let mut_selection = object_object(mut_object, "selection", "impact revision")
    if object_bool(mut_selection, "fallback_required", "impact revision"):
        common_mod.die(1, "impact revision: unexpected fallback")

    var changed_fail = run_cli(
        repo, self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(changed_fail))
    let cf_value = parse_json_capture(ref_of(changed_fail), "verify changed failure", 1)
    defer: json.release_value(cf_value)
    let cf_object = require_object(cf_value, "verify changed failure")
    if (
        object_bool(cf_object, "ok", "verify changed failure")
        or object_bool(cf_object, "complete", "verify changed failure")
    ):
        common_mod.die(1, "verify changed failure: promoted failed verification")
    let cf_selection = object_object(cf_object, "selection", "verify changed failure")
    let selected_files_ok = object_number_int(cf_selection, "selected_test_files", "verify changed failure") == 1
    let full_files_ok = object_number_int(cf_selection, "full_test_files", "verify changed failure") == 2
    if not selected_files_ok or not full_files_ok:
        common_mod.die(1, "verify changed failure: test selection mismatch")
    let cf_stages = object_array(cf_object, "stages", "verify changed failure")
    var found_test_failure = false
    var si: ptr_uint = 0
    while si < unsafe: read(cf_stages).len():
        let stage_ptr = common_mod.json_array_object(cf_stages, si) else:
            si += 1
            continue
        let stage = stage_ptr
        var stage_name = object_string(stage, "name", "verify changed failure")
        defer: stage_name.release()
        if stage_name.as_str().equal("test"):
            var stage_status = object_string(stage, "status", "verify changed failure")
            defer: stage_status.release()
            if stage_status.as_str().equal("failed"):
                let stage_tests = object_object(stage, "tests", "verify changed failure")
                if object_number_int(stage_tests, "failed", "verify changed failure") == 1:
                    found_test_failure = true
        si += 1
    if not found_test_failure:
        common_mod.die(1, "verify changed failure: missing failed test stage")

    var full_fail = run_cli(repo, self_bin, array[str, 4]("verify", "--full", "--format", "json").as_span())
    defer: common_mod.release_capture_result(ref_of(full_fail))
    let ff_value = parse_json_capture(ref_of(full_fail), "verify full failure", 1)
    json.release_value(ff_value)

    common_mod.write_text_required(source_path.as_str(), source_before.as_str())
    var recovered = run_cli(
        repo, self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(recovered))
    let rec_value = parse_json_capture(ref_of(recovered), "verify no changes", 0)
    defer: json.release_value(rec_value)
    let rec_object = require_object(rec_value, "verify no changes")
    let rec_selection = object_object(rec_object, "selection", "verify no changes")
    if object_bool(rec_selection, "has_changes", "verify no changes"):
        common_mod.die(1, "verify no changes: expected clean changed scope")

    var bad_base = run_cli(
        repo, self_bin, array[str, 5]("impact", "--since", "no-such-rev", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bad_base))
    let bb_value = parse_json_capture(ref_of(bad_base), "impact invalid base", 1)
    defer: json.release_value(bb_value)
    let bb_object = require_object(bb_value, "impact invalid base")
    let bb_diags = object_array(bb_object, "diagnostics", "impact invalid base")
    if not array_has_string_field(bb_diags, "code", "impact/invalid-base"):
        common_mod.die(1, "impact invalid base: missing reason code")

    var missing_symbol = run_cli(
        repo, self_bin, array[str, 5]("query", "symbol", "inventory.no_such", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(missing_symbol))
    let ms_value = parse_json_capture(ref_of(missing_symbol), "query missing", 1)
    defer: json.release_value(ms_value)
    let ms_object = require_object(ms_value, "query missing")
    let ms_diags = object_array(ms_object, "diagnostics", "query missing")
    if not array_has_string_field(ms_diags, "code", "query/target-not-found"):
        common_mod.die(1, "query missing: missing diagnostic code")

    var bad_option = run_cli(repo, self_bin, array[str, 3]("verify", "--bogus", "--format=json").as_span())
    defer: common_mod.release_capture_result(ref_of(bad_option))
    require_rc(ref_of(bad_option), "verify invalid option", 1)
    if bad_option.stdout.len != 0:
        common_mod.die(1, "verify invalid option: stdout should be empty")

    var check = run_cli(repo, self_bin, array[str, 2]("check", "src/inventory.mt").as_span())
    defer: common_mod.release_capture_result(ref_of(check))
    require_rc(ref_of(check), "check regression", 0)


function reset_repo(repo: str) -> void:
    run_git(repo, array[str, 3]("checkout", "--", ".").as_span())


function require_test_counters(
    test_stage: ptr[json.Object],
    label: str,
    expected_reported: int,
    expected_executed: int,
    expected_passed: int,
) -> void:
    let counters = object_object(test_stage, "tests", label)
    if (
        object_int(counters, "reported", label) != expected_reported
        or object_int(counters, "executed", label) != expected_executed
        or object_int(counters, "passed", label) != expected_passed
    ):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": test counters mismatch", ""))
            .as_str())


function check_asset_case(
    root: str,
    self_bin: str,
    repo: str,
    rel: str,
    action: str,
    content: str,
    expected_status: str,
    expected_executed: int,
) -> void:
    if action == "write" or action == "add":
        write_repo_file(repo, rel, content)
    else if action == "remove":
        remove_repo_file(repo, rel)
    let impact_capture = run_cli(
        repo, self_bin,
        array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact_capture))
    let impact_value = parse_json_capture(ref_of(impact_capture), "asset impact", 0)
    defer: json.release_value(impact_value)
    let impact_object = require_object(impact_value, "asset impact")
    let changes = object_array(impact_object, "file_changes", "asset impact")
    if array_len(changes) != 1:
        common_mod.die(1, "asset impact: expected exactly one file change")
    let change = common_mod.json_array_object(changes, 0) else:
        common_mod.die(1, "asset impact: missing file change")
        return
    let change_copy = change
    var change_path = object_string(change_copy, "path", "asset impact")
    defer: change_path.release()
    var change_status = object_string(change_copy, "status", "asset impact")
    defer: change_status.release()
    if not change_path.as_str().equal(rel) or not change_status.as_str().equal(expected_status):
        common_mod.die(1, "asset impact: path or status mismatch")
    let cats = object_array(change_copy, "categories", "asset impact")
    if array_len(cats) != 1:
        common_mod.die(1, "asset impact: expected exactly one category")
    var cat = array_string(cats, 0)
    defer: cat.release()
    if not cat.as_str().equal("asset"):
        common_mod.die(1, "asset impact: expected asset category")
    let selection = object_object(impact_object, "selection", "asset impact")
    if not object_bool(selection, "fallback_required", "asset impact"):
        common_mod.die(1, "asset impact: expected full fallback")
    let reasons = object_array(selection, "reason_codes", "asset impact")
    require_json_array_has_string(reasons, "asset-changed", "asset impact")
    var mode = object_string(selection, "mode", "asset impact")
    defer: mode.release()
    if not mode.as_str().equal("full"):
        common_mod.die(1, "asset impact: expected full selection mode")

    let changed_capture = run_cli(
        repo, self_bin,
        array[str, 8](
            "verify", "--changed", "--since", "HEAD", "--format", "json", "--", "."
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(changed_capture))
    let changed_value = parse_json_capture(ref_of(changed_capture), "asset changed verify", 0)
    defer: json.release_value(changed_value)
    let changed_object = require_object(changed_value, "asset changed verify")
    if (
        not object_bool(changed_object, "ok", "asset changed verify")
        or not object_bool(changed_object, "complete", "asset changed verify")
    ):
        common_mod.die(1, "asset changed verify: expected complete success")
    let changed_selection = object_object(changed_object, "selection", "asset changed verify")
    if not object_bool(changed_selection, "fallback_required", "asset changed verify"):
        common_mod.die(1, "asset changed verify: expected full fallback")
    let test_stage = stage_by_name(changed_object, "test", "asset changed verify")
    var test_status = object_string(test_stage, "status", "asset changed verify")
    defer: test_status.release()
    if not test_status.as_str().equal("passed"):
        common_mod.die(1, "asset changed verify: test stage did not pass")
    require_test_counters(test_stage, "asset changed verify", expected_executed, expected_executed, expected_executed)

    let full_capture = run_cli(
        repo, self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(full_capture))
    let full_value = parse_json_capture(ref_of(full_capture), "asset independent full", 0)
    defer: json.release_value(full_value)
    let full_object = require_object(full_value, "asset independent full")
    if (
        not object_bool(full_object, "ok", "asset independent full")
        or not object_bool(full_object, "complete", "asset independent full")
    ):
        common_mod.die(1, "asset independent full: expected complete success")
    let full_stage = stage_by_name(full_object, "test", "asset independent full")
    require_test_counters(full_stage, "asset independent full", expected_executed, expected_executed, expected_executed)

    if action == "add":
        remove_repo_file(repo, rel)
    reset_repo(repo)


function exercise_asset_inputs(root: str, self_bin: str) -> void:
    var repo_path = path_ops.join(root, "assetapp")
    defer: repo_path.release()
    var repo = string.String.from_str(repo_path.as_str())
    defer: repo.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"assets\", \"credits.txt\", \"data/game.db\"]\n",
    )
    write_repo_file(
        repo.as_str(), "src/main.mt",
        "import score\n\n\nfunction main() -> int:\n    return score.score()\n",
    )
    write_repo_file(repo.as_str(), "src/score.mt", "public function score() -> int:\n    return 1\n")
    write_repo_file(
        repo.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    write_repo_file(repo.as_str(), "assets/logo.txt", "alpha\n")
    write_repo_file(repo.as_str(), "credits.txt", "credits\n")
    write_repo_file(repo.as_str(), "data/game.db", "db\n")
    write_repo_file(repo.as_str(), "README.md", "unrelated docs\n")
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())

    let baseline_capture = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(baseline_capture))
    let baseline_value = parse_json_capture(ref_of(baseline_capture), "asset baseline full", 0)
    defer: json.release_value(baseline_value)
    let baseline_object = require_object(baseline_value, "asset baseline full")
    let baseline_stage = stage_by_name(baseline_object, "test", "asset baseline full")
    let baseline_tests = object_object(baseline_stage, "tests", "asset baseline full")
    let baseline_executed = object_int(baseline_tests, "executed", "asset baseline full")
    if baseline_executed != 1:
        common_mod.die(1, "asset baseline full: expected one executed test")

    check_asset_case(
        root, self_bin, repo.as_str(), "assets/logo.txt", "write", "alpha changed\n",
        "modified", 1,
    )
    check_asset_case(
        root, self_bin, repo.as_str(), "assets/new_asset.dat", "add", "new asset\n",
        "added", 1,
    )
    check_asset_case(
        root, self_bin, repo.as_str(), "assets/logo.txt", "remove", "", "deleted", 1,
    )
    check_asset_case(
        root, self_bin, repo.as_str(), "credits.txt", "write", "credits changed\n",
        "modified", 1,
    )
    check_asset_case(
        root, self_bin, repo.as_str(), "data/game.db", "write", "db changed\n",
        "modified", 1,
    )

    write_repo_file(repo.as_str(), "README.md", "docs changed\n")
    let readme_impact = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(readme_impact))
    let readme_value = parse_json_capture(ref_of(readme_impact), "readme impact", 0)
    defer: json.release_value(readme_value)
    let readme_object = require_object(readme_value, "readme impact")
    let readme_selection = object_object(readme_object, "selection", "readme impact")
    if object_bool(readme_selection, "fallback_required", "readme impact"):
        common_mod.die(1, "readme impact: known-irrelevant README must not force fallback")
    let readme_change = object_object(readme_object, "change", "readme impact")
    if object_bool(readme_change, "changed", "readme impact"):
        common_mod.die(1, "readme impact: README must not count as a relevant change")
    let readme_changes = object_array(readme_object, "file_changes", "readme impact")
    if array_len(readme_changes) != 1:
        common_mod.die(1, "readme impact: expected README file change record")
    let readme_verify = run_cli(
        repo.as_str(), self_bin,
        array[str, 7]("verify", "--changed", "--since", "HEAD", "--format", "json", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(readme_verify))
    let readme_verify_value = parse_json_capture(ref_of(readme_verify), "readme verify", 0)
    defer: json.release_value(readme_verify_value)
    let readme_verify_object = require_object(readme_verify_value, "readme verify")
    let readme_build_stage = stage_by_name(readme_verify_object, "build", "readme verify")
    var readme_build_status = object_string(readme_build_stage, "status", "readme verify")
    defer: readme_build_status.release()
    if not readme_build_status.as_str().equal("skipped"):
        common_mod.die(1, "readme verify: expected skipped build")
    let readme_build_reasons = object_array(readme_build_stage, "reason_codes", "readme verify")
    require_json_array_has_string(readme_build_reasons, "no-changes", "readme verify")
    reset_repo(repo.as_str())

    write_repo_file(repo.as_str(), "README.md", "docs changed again\n")
    var credits_path = path_ops.join(repo.as_str(), "credits.txt")
    defer: credits_path.release()
    fs.set_permissions(credits_path.as_str(), 0).expect("chmod credits unreadable")
    defer: fs.set_permissions(credits_path.as_str(), 420).expect("restore credits")
    let incomplete_impact = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(incomplete_impact))
    let incomplete_value = parse_json_capture(ref_of(incomplete_impact), "incomplete impact", 0)
    defer: json.release_value(incomplete_value)
    let incomplete_object = require_object(incomplete_value, "incomplete impact")
    let incomplete_selection = object_object(incomplete_object, "selection", "incomplete impact")
    if not object_bool(incomplete_selection, "fallback_required", "incomplete impact"):
        common_mod.die(1, "incomplete impact: expected conservative fallback")
    let incomplete_reasons = object_array(incomplete_selection, "reason_codes", "incomplete impact")
    require_json_array_has_string(incomplete_reasons, "build-inputs-incomplete", "incomplete impact")
    require_json_array_has_string(incomplete_reasons, "unclassified-build-input", "incomplete impact")
    let incomplete_verify = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(incomplete_verify))
    let incomplete_verify_value = parse_json_capture(ref_of(incomplete_verify), "incomplete verify", 1)
    defer: json.release_value(incomplete_verify_value)
    let incomplete_verify_object = require_object(incomplete_verify_value, "incomplete verify")
    if object_bool(incomplete_verify_object, "complete", "incomplete verify"):
        common_mod.die(1, "incomplete verify: must not claim complete verification")
    let incomplete_build = stage_by_name(incomplete_verify_object, "build", "incomplete verify")
    var incomplete_build_status = object_string(incomplete_build, "status", "incomplete verify")
    defer: incomplete_build_status.release()
    if not incomplete_build_status.as_str().equal("failed"):
        common_mod.die(1, "incomplete verify: expected failed build stage")
    let incomplete_build_reasons = object_array(incomplete_build, "reason_codes", "incomplete verify")
    require_json_array_has_string(incomplete_build_reasons, "build-input-unavailable", "incomplete verify")
    fs.set_permissions(credits_path.as_str(), 420).expect("restore credits early")
    reset_repo(repo.as_str())


function exercise_shared_dependency_inputs(root: str, self_bin: str) -> void:
    var repo_path = path_ops.join(root, "sharedrepo")
    defer: repo_path.release()
    var repo = string.String.from_str(repo_path.as_str())
    defer: repo.release()
    var app_path = path_ops.join(repo.as_str(), "app")
    defer: app_path.release()
    var shared_path = path_ops.join(repo.as_str(), "shared")
    defer: shared_path.release()
    write_repo_file(
        repo.as_str(), "app/package.toml",
        "[package]\nname = \"demo.app\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/demo/app/main.mt\"\ncompiler_flags = [\"-I../shared/src/demo/lib\"]\n\n[dependencies]\n\"demo.lib\" = { path = \"../shared\" }\n",
    )
    write_repo_file(
        repo.as_str(), "app/src/demo/app/main.mt",
        "import demo.lib.math\nimport demo.lib.raw\n\n\nfunction main() -> int:\n    return math.answer()\n",
    )
    write_repo_file(
        repo.as_str(), "app/tests/answer_test.mt",
        "import demo.lib.math\n\n\n@[test]\nfunction test_answer() -> void:\n    expect_eq(math.answer(), 1)\n",
    )
    write_repo_file(
        repo.as_str(), "shared/package.toml",
        "[package]\nname = \"demo.lib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        repo.as_str(), "shared/src/demo/lib/math.mt",
        "public function answer() -> int:\n    return 1\n",
    )
    write_repo_file(
        repo.as_str(), "shared/src/demo/lib/raw.mt",
        "external\n\ninclude \"shared.h\"\n\n\nexternal function mt_shared_probe() -> int\n",
    )
    write_repo_file(
        repo.as_str(), "shared/src/demo/lib/shared.h",
        "static inline int mt_shared_probe(void) { return 1; }\n",
    )
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())

    let baseline_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(baseline_capture))
    let baseline_value = parse_json_capture(ref_of(baseline_capture), "shared baseline", 0)
    defer: json.release_value(baseline_value)
    let baseline_object = require_object(baseline_value, "shared baseline")
    let baseline_test = stage_by_name(baseline_object, "test", "shared baseline")
    require_test_counters(baseline_test, "shared baseline", 1, 1, 1)

    write_repo_file(
        repo.as_str(), "shared/src/demo/lib/math.mt",
        "public function answer() -> int:\n    return 1 + 0\n",
    )
    let math_impact_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(math_impact_capture))
    let math_impact_value = parse_json_capture(ref_of(math_impact_capture), "shared math impact", 0)
    defer: json.release_value(math_impact_value)
    let math_impact_object = require_object(math_impact_value, "shared math impact")
    let math_changes = object_array(math_impact_object, "file_changes", "shared math impact")
    if array_len(math_changes) != 1:
        common_mod.die(1, "shared math impact: expected one file change")
    let math_change = common_mod.json_array_object(math_changes, 0) else:
        common_mod.die(1, "shared math impact: missing file change")
        return
    var math_path = object_string(math_change, "path", "shared math impact")
    defer: math_path.release()
    if not math_path.as_str().equal("../shared/src/demo/lib/math.mt"):
        common_mod.die(1, "shared math impact: wrong dependency path")
    let math_cats = object_array(math_change, "categories", "shared math impact")
    require_json_array_has_string(math_cats, "source", "shared math impact")
    let math_verify_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(math_verify_capture))
    let math_verify_value = parse_json_capture(ref_of(math_verify_capture), "shared math verify", 0)
    defer: json.release_value(math_verify_value)
    let math_verify_object = require_object(math_verify_value, "shared math verify")
    let math_test = stage_by_name(math_verify_object, "test", "shared math verify")
    require_test_counters(math_test, "shared math verify", 1, 1, 1)
    reset_repo(repo.as_str())

    write_repo_file(
        repo.as_str(), "shared/package.toml",
        "[package]\nname = \"demo.lib\"\nversion = \"0.1.1\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    let manifest_impact_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(manifest_impact_capture))
    let manifest_impact_value = parse_json_capture(ref_of(manifest_impact_capture), "shared manifest impact", 0)
    defer: json.release_value(manifest_impact_value)
    let manifest_impact_object = require_object(manifest_impact_value, "shared manifest impact")
    let manifest_changes = object_array(manifest_impact_object, "file_changes", "shared manifest impact")
    if array_len(manifest_changes) != 1:
        common_mod.die(1, "shared manifest impact: expected one file change")
    let manifest_change = common_mod.json_array_object(manifest_changes, 0) else:
        common_mod.die(1, "shared manifest impact: missing file change")
        return
    var manifest_path = object_string(manifest_change, "path", "shared manifest impact")
    defer: manifest_path.release()
    if not manifest_path.as_str().equal("../shared/package.toml"):
        common_mod.die(1, "shared manifest impact: wrong dependency path")
    let manifest_cats = object_array(manifest_change, "categories", "shared manifest impact")
    require_json_array_has_string(manifest_cats, "manifest", "shared manifest impact")
    let manifest_selection = object_object(manifest_impact_object, "selection", "shared manifest impact")
    if not object_bool(manifest_selection, "fallback_required", "shared manifest impact"):
        common_mod.die(1, "shared manifest impact: expected fallback")
    let manifest_reasons = object_array(manifest_selection, "reason_codes", "shared manifest impact")
    require_json_array_has_string(manifest_reasons, "manifest-changed", "shared manifest impact")
    let manifest_verify_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(manifest_verify_capture))
    let manifest_verify_value = parse_json_capture(ref_of(manifest_verify_capture), "shared manifest verify", 0)
    defer: json.release_value(manifest_verify_value)
    let manifest_test = stage_by_name(
        require_object(manifest_verify_value, "shared manifest verify"), "test", "shared manifest verify",
    )
    require_test_counters(manifest_test, "shared manifest verify", 1, 1, 1)
    reset_repo(repo.as_str())

    write_repo_file(
        repo.as_str(), "shared/src/demo/lib/shared.h",
        "static inline int mt_shared_probe(void) { return 2; }\n",
    )
    let header_impact_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(header_impact_capture))
    let header_impact_value = parse_json_capture(ref_of(header_impact_capture), "shared header impact", 0)
    defer: json.release_value(header_impact_value)
    let header_impact_object = require_object(header_impact_value, "shared header impact")
    let header_changes = object_array(header_impact_object, "file_changes", "shared header impact")
    if array_len(header_changes) != 1:
        common_mod.die(1, "shared header impact: expected one file change")
    let header_change = common_mod.json_array_object(header_changes, 0) else:
        common_mod.die(1, "shared header impact: missing file change")
        return
    var header_path = object_string(header_change, "path", "shared header impact")
    defer: header_path.release()
    if not header_path.as_str().equal("../shared/src/demo/lib/shared.h"):
        common_mod.die(1, "shared header impact: wrong dependency path")
    let header_cats = object_array(header_change, "categories", "shared header impact")
    require_json_array_has_string(header_cats, "native-source", "shared header impact")
    let header_selection = object_object(header_impact_object, "selection", "shared header impact")
    if not object_bool(header_selection, "fallback_required", "shared header impact"):
        common_mod.die(1, "shared header impact: expected fallback")
    let header_reasons = object_array(header_selection, "reason_codes", "shared header impact")
    require_json_array_has_string(header_reasons, "native-header-changed", "shared header impact")
    let header_verify_capture = run_cli(
        app_path.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(header_verify_capture))
    let header_verify_value = parse_json_capture(ref_of(header_verify_capture), "shared header verify", 0)
    defer: json.release_value(header_verify_value)
    let header_test = stage_by_name(
        require_object(header_verify_value, "shared header verify"), "test", "shared header verify",
    )
    require_test_counters(header_test, "shared header verify", 1, 1, 1)
    reset_repo(repo.as_str())


function exercise_utf8_cli_output_cap(root: str, self_bin: str) -> void:
    var pkg_path = path_ops.join(root, "utf8pkg")
    defer: pkg_path.release()
    var pkg = string.String.from_str(pkg_path.as_str())
    defer: pkg.release()
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"fix3b\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(pkg.as_str(), "src/lib.mt", "public function f() -> int:\n    return 1\n")
    write_repo_file(
        pkg.as_str(), "tests/t_test.mt",
        "import std.string as string\n\n\n@[test]\nfunction test_bad() -> void:\n    var buf = string.String.create()\n    defer: buf.release()\n    var index: ptr_uint = 0\n    while index < 4096:\n        buf.append(\"ờ\")\n        index += 1\n    expect(false, buf.as_str())\n",
    )
    let capture = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(capture))
    let value = parse_json_capture(ref_of(capture), "utf8 verify", 1)
    defer: json.release_value(value)
    let object = require_object(value, "utf8 verify")
    if object_bool(object, "ok", "utf8 verify"):
        common_mod.die(1, "utf8 verify: expected failure")
    let test_stage = stage_by_name(object, "test", "utf8 verify")
    let output_truncated = object_bool(test_stage, "output_truncated", "utf8 verify")
    if not output_truncated:
        common_mod.die(1, "utf8 verify: expected truncated stage output")
    var output = object_string(test_stage, "output", "utf8 verify")
    defer: output.release()
    if output.len() == 0 or output.len() > 4096:
        common_mod.die(1, "utf8 verify: stage output exceeded the 4096-byte cap")
    let diagnostics = object_array(test_stage, "diagnostics", "utf8 verify")
    if array_len(diagnostics) == 0:
        common_mod.die(1, "utf8 verify: expected failure diagnostics")
    var test_status = object_string(test_stage, "status", "utf8 verify")
    defer: test_status.release()
    if not test_status.as_str().equal("failed"):
        common_mod.die(1, "utf8 verify: expected failed test stage")


function diagnostics_have_text(stage: ptr[json.Object], needle: str, label: str) -> bool:
    let diagnostics = object_array(stage, "diagnostics", label)
    var index: ptr_uint = 0
    while index < array_len(diagnostics):
        let diag = common_mod.json_array_object(diagnostics, index) else:
            index += 1
            continue
        match common_mod.json_string_field(diag, "message"):
            Option.some as message:
                if message.value.contains_substring(needle):
                    return true
            Option.none:
                pass
        index += 1
    return false


function check_stage_zero_failures(object: ptr[json.Object], label: str) -> void:
    let stage = stage_by_name(object, "test", label)
    let counters = object_object(stage, "tests", label)
    if (
        object_int(counters, "failed", label) != 0
        or object_int(counters, "skipped", label) != 0
        or object_int(counters, "timed_out", label) != 0
    ):
        common_mod.die(
            1, common_mod.build_message(array[str, 3](label, ": expected no failed/skipped tests", "")).as_str()
        )


function exercise_tap_cli_cases(root: str, self_bin: str) -> void:
    var fixture_pkg_path = path_ops.join(root, "tapfix")
    defer: fixture_pkg_path.release()
    var fixture_pkg = string.String.from_str(fixture_pkg_path.as_str())
    defer: fixture_pkg.release()
    write_repo_file(
        fixture_pkg.as_str(), "package.toml",
        "[package]\nname = \"tapfix\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(fixture_pkg.as_str(), "src/lib.mt", "public function f() -> int:\n    return 1\n")
    write_repo_file(
        fixture_pkg.as_str(), "tests/fixture_test.mt",
        "# expect-error: unknown name\npublic function nope() -> int:\n    return missing_name + 1\n",
    )
    let fixture_capture = run_cli(
        fixture_pkg.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(fixture_capture))
    let fixture_value = parse_json_capture(ref_of(fixture_capture), "fixture-only verify", 0)
    defer: json.release_value(fixture_value)
    let fixture_object = require_object(fixture_value, "fixture-only verify")
    if (
        not object_bool(fixture_object, "ok", "fixture-only verify")
        or not object_bool(fixture_object, "complete", "fixture-only verify")
    ):
        common_mod.die(1, "fixture-only verify: expected complete success")
    let fixture_stage = stage_by_name(fixture_object, "test", "fixture-only verify")
    let fixture_tests = object_object(fixture_stage, "tests", "fixture-only verify")
    if (
        object_int(fixture_tests, "discovered", "fixture-only verify") != 1
        or object_int(fixture_tests, "selected", "fixture-only verify") != 1
    ):
        common_mod.die(1, "fixture-only verify: fixture not counted as case")
    require_test_counters(fixture_stage, "fixture-only verify", 1, 1, 1)
    check_stage_zero_failures(fixture_object, "fixture-only verify")

    var mixed_pkg_path = path_ops.join(root, "tapmix")
    defer: mixed_pkg_path.release()
    var mixed_pkg = string.String.from_str(mixed_pkg_path.as_str())
    defer: mixed_pkg.release()
    write_repo_file(
        mixed_pkg.as_str(), "package.toml",
        "[package]\nname = \"tapmix\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(mixed_pkg.as_str(), "src/lib.mt", "public function f() -> int:\n    return 1\n")
    write_repo_file(
        mixed_pkg.as_str(), "tests/unit_test.mt",
        "import lib\n\n\n@[test]\nfunction test_unit() -> void:\n    expect_eq(lib.f(), 1)\n",
    )
    write_repo_file(
        mixed_pkg.as_str(), "tests/fixture_test.mt",
        "# expect-error: unknown name\npublic function nope() -> int:\n    return missing_name + 1\n",
    )
    let mixed_capture = run_cli(
        mixed_pkg.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(mixed_capture))
    let mixed_value = parse_json_capture(ref_of(mixed_capture), "mixed verify", 0)
    defer: json.release_value(mixed_value)
    let mixed_object = require_object(mixed_value, "mixed verify")
    if (
        not object_bool(mixed_object, "ok", "mixed verify")
        or not object_bool(mixed_object, "complete", "mixed verify")
    ):
        common_mod.die(1, "mixed verify: expected complete success")
    let mixed_stage = stage_by_name(mixed_object, "test", "mixed verify")
    let mixed_tests = object_object(mixed_stage, "tests", "mixed verify")
    if (
        object_int(mixed_tests, "discovered", "mixed verify") != 2
        or object_int(mixed_tests, "selected", "mixed verify") != 2
    ):
        common_mod.die(1, "mixed verify: mixed cases not counted")
    require_test_counters(mixed_stage, "mixed verify", 2, 2, 2)
    check_stage_zero_failures(mixed_object, "mixed verify")

    var large_pkg_path = path_ops.join(root, "taplarge")
    defer: large_pkg_path.release()
    var large_pkg = string.String.from_str(large_pkg_path.as_str())
    defer: large_pkg.release()
    write_repo_file(
        large_pkg.as_str(), "package.toml",
        "[package]\nname = \"taplarge\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(large_pkg.as_str(), "src/lib.mt", "public function f() -> int:\n    return 1\n")
    write_repo_file(
        large_pkg.as_str(), "tests/two_test.mt",
        "import std.string as string\n\n\n@[test]\nfunction test_first() -> void:\n    var buf = string.String.create()\n    defer: buf.release()\n    var index: ptr_uint = 0\n    while index < 70000:\n        buf.push_byte(120)\n        index += 1\n    expect(false, buf.as_str())\n\n\n@[test]\nfunction test_second() -> void:\n    expect(false, \"final boom\")\n",
    )
    let large_capture = run_cli(
        large_pkg.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(large_capture))
    let large_value = parse_json_capture(ref_of(large_capture), "large tap verify", 1)
    defer: json.release_value(large_value)
    let large_object = require_object(large_value, "large tap verify")
    let large_stage = stage_by_name(large_object, "test", "large tap verify")
    let large_tests = object_object(large_stage, "tests", "large tap verify")
    if (
        object_int(large_tests, "reported", "large tap verify") != 2
        or object_int(large_tests, "executed", "large tap verify") != 2
        or object_int(large_tests, "failed", "large tap verify") != 2
        or object_int(large_tests, "passed", "large tap verify") != 0
    ):
        common_mod.die(1, "large tap verify: incorrect final counters")
    if not object_bool(large_stage, "output_truncated", "large tap verify"):
        common_mod.die(1, "large tap verify: expected truncated display output")
    var large_output = object_string(large_stage, "output", "large tap verify")
    defer: large_output.release()
    if large_output.len() > 4096:
        common_mod.die(1, "large tap verify: display output exceeded 4096 bytes")
    if large_output.as_str().contains_substring("test_second"):
        common_mod.die(1, "large tap verify: final failure unexpectedly inside displayed prefix")
    if (
        not diagnostics_have_text(large_stage, "test_second", "large tap verify")
        or not diagnostics_have_text(large_stage, "final boom", "large tap verify")
    ):
        common_mod.die(1, "large tap verify: final failure after displayed prefix was lost")

    var fail_pkg_path = path_ops.join(root, "tapfail")
    defer: fail_pkg_path.release()
    var fail_pkg = string.String.from_str(fail_pkg_path.as_str())
    defer: fail_pkg.release()
    write_repo_file(
        fail_pkg.as_str(), "package.toml",
        "[package]\nname = \"tapfail\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(fail_pkg.as_str(), "src/lib.mt", "public function f() -> int:\n    return 1\n")
    write_repo_file(
        fail_pkg.as_str(), "tests/fixture_test.mt",
        "# expect-error: does-not-match\npublic function nope() -> int:\n    return missing_name + 1\n",
    )
    let fail_capture = run_cli(
        fail_pkg.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(fail_capture))
    let fail_value = parse_json_capture(ref_of(fail_capture), "fixture failure verify", 1)
    defer: json.release_value(fail_value)
    let fail_object = require_object(fail_value, "fixture failure verify")
    let fail_stage = stage_by_name(fail_object, "test", "fixture failure verify")
    let fail_tests = object_object(fail_stage, "tests", "fixture failure verify")
    if (
        object_int(fail_tests, "reported", "fixture failure verify") != 1
        or object_int(fail_tests, "executed", "fixture failure verify") != 1
        or object_int(fail_tests, "failed", "fixture failure verify") != 1
        or object_int(fail_tests, "passed", "fixture failure verify") != 0
    ):
        common_mod.die(1, "fixture failure verify: incorrect counters")
    if not diagnostics_have_text(fail_stage, "compile-fail", "fixture failure verify"):
        common_mod.die(1, "fixture failure verify: missing fixture diagnostic")


function exercise_git_failure_cli(root: str, self_bin: str) -> void:
    var repo_path = path_ops.join(root, "gitfail")
    defer: repo_path.release()
    var repo = string.String.from_str(repo_path.as_str())
    defer: repo.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"gitfail\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 1\n")
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())
    write_repo_file(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 2\n")
    var fake_dir_path = path_ops.join(root, "gitfail-bin")
    defer: fake_dir_path.release()
    var fake_dir = string.String.from_str(fake_dir_path.as_str())
    defer: fake_dir.release()
    fs.create_directories(fake_dir.as_str()).expect("fake git dir")
    let real_git = if fs.is_file("/usr/bin/git"): "/usr/bin/git" else: "/bin/git"
    var script = string.String.from_str("#!/bin/sh\nmode=\"$MT_TEST_GIT_MODE\"\n")
    defer: script.release()
    script.append("if [ \"$3\" = \"diff\" ]; then\n")
    script.append("  case \"$mode\" in\n")
    script.append("    fail_diff) echo injected-diff >&2; exit 42;;\n")
    script.append("    malformed_diff) printf 'M\\0assets/x'; exit 0;;\n")
    script.append("  esac\nfi\n")
    script.append("if [ \"$3\" = \"ls-files\" ]; then\n")
    script.append("  case \"$mode\" in\n")
    script.append("    fail_ls) echo injected-ls >&2; exit 43;;\n")
    script.append("    malformed_ls) printf 'assets/x'; exit 0;;\n")
    script.append("  esac\nfi\nexec ")
    script.append(real_git)
    script.append(" \"$@\"\n")
    var script_path = path_ops.join(fake_dir.as_str(), "git")
    defer: script_path.release()
    common_mod.write_text_required(script_path.as_str(), script.as_str())
    fs.set_permissions(script_path.as_str(), 493).expect("fake git executable")
    var original_path = string.String.from_str("")
    defer: original_path.release()
    match env.get("PATH"):
        Option.some as current:
            original_path.append(current.value)
        Option.none:
            pass
    var new_path = string.String.from_str(fake_dir.as_str())
    defer: new_path.release()
    new_path.push_byte(58)
    new_path.append(original_path.as_str())
    let modes = array[str, 4]("fail_diff", "malformed_diff", "fail_ls", "malformed_ls")
    var index: ptr_uint = 0
    while index < 4:
        var env_entries = array[process_mod.EnvironmentEntry, 2](
            process_mod.EnvironmentEntry(name = "PATH", value = new_path.as_str()),
            process_mod.EnvironmentEntry(name = "MT_TEST_GIT_MODE", value = modes[index]),
        )
        var actual_args = array[str, 5]("impact", "--since", "HEAD", "--format", "json")
        var child = spawn_cli_env(repo.as_str(), self_bin, actual_args.as_span(), env_entries.as_span())
        let capture = collect_child(ref_of(child), 20000.0, "git failure")
        defer: common_mod.release_capture_result(ref_of(capture))
        let value = parse_json_capture(ref_of(capture), "git failure", 1)
        defer: json.release_value(value)
        let object = require_object(value, "git failure")
        if object_bool(object, "ok", "git failure"):
            common_mod.die(1, "git failure: expected ok false")
        let diagnostics = object_array(object, "diagnostics", "git failure")
        if not array_has_string_field(diagnostics, "code", "impact/git-discovery-failed"):
            common_mod.die(1, "git failure: missing git discovery diagnostic code")
        index += 1


function exercise_stale_edit_detection(root: str, self_bin: str) -> void:
    var pkg_path = path_ops.join(root, "staleapp")
    defer: pkg_path.release()
    var pkg = string.String.from_str(pkg_path.as_str())
    defer: pkg.release()
    var markers_path = path_ops.join(root, "stale-markers")
    defer: markers_path.release()
    var markers = string.String.from_str(markers_path.as_str())
    defer: markers.release()
    fs.create_directories(markers.as_str()).expect("stale marker dir")
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"staleapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"assets\"]\ncompiler_flags = [\"-Isrc\"]\n",
    )
    write_repo_file(
        pkg.as_str(), "src/main.mt",
        "import raw\n\n\nfunction main() -> int:\n    return raw.mt_local_probe()\n",
    )
    write_repo_file(
        pkg.as_str(), "src/raw.mt",
        "external\n\ninclude \"local.h\"\n\n\nexternal function mt_local_probe() -> int\n",
    )
    write_repo_file(pkg.as_str(), "src/local.h", "static inline int mt_local_probe(void) { return 1; }\n")
    write_repo_file(pkg.as_str(), "assets/logo.txt", "alpha\n")
    write_repo_file(
        pkg.as_str(), "tests/unit_test.mt",
        "@[test]\nfunction test_unit() -> void:\n    expect(true)\n",
    )
    run_git(pkg.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(pkg.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(pkg.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(pkg.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(pkg.as_str())
    let real_cc = if fs.is_file("/usr/bin/cc"): "/usr/bin/cc" else: "/usr/bin/gcc"
    var script = string.String.from_str("#!/bin/sh\ntouch '")
    defer: script.release()
    script.append(markers.as_str())
    script.append("/ready'\nwhile [ ! -f '")
    script.append(markers.as_str())
    script.append("/release' ]; do sleep 0.02; done\nexec ")
    script.append(real_cc)
    script.append(" \"$@\"\n")
    var script_path = path_ops.join(markers.as_str(), "stale_cc.sh")
    defer: script_path.release()
    common_mod.write_text_required(script_path.as_str(), script.as_str())
    fs.set_permissions(script_path.as_str(), 493).expect("stale cc executable")
    var ready_path = path_ops.join(markers.as_str(), "ready")
    defer: ready_path.release()
    var release_path = path_ops.join(markers.as_str(), "release")
    defer: release_path.release()

    var run_index = 0
    while run_index < 2:
        remove_repo_file(markers.as_str(), "ready")
        remove_repo_file(markers.as_str(), "release")
        var actual_args = array[str, 7](
            "verify", "--full", "--format", "json", "--cc", script_path.as_str(), "."
        )
        var child = spawn_cli_env(
            pkg.as_str(), self_bin, actual_args.as_span(), span[process_mod.EnvironmentEntry](),
        )
        if not wait_for_path(ready_path.as_str(), 15000.0):
            common_mod.die(1, "stale edit: verifier did not reach build handshake")
        if run_index == 0:
            write_repo_file(pkg.as_str(), "assets/logo.txt", "beta\n")
        else:
            write_repo_file(pkg.as_str(), "src/local.h", "static inline int mt_local_probe(void) { return 2; }\n")
        common_mod.write_text_required(release_path.as_str(), "go\n")
        let capture = collect_child(ref_of(child), 60000.0, "stale edit verify")
        defer: common_mod.release_capture_result(ref_of(capture))
        let value = parse_json_capture(ref_of(capture), "stale edit verify", 1)
        defer: json.release_value(value)
        let object = require_object(value, "stale edit verify")
        if (
            object_bool(object, "ok", "stale edit verify")
            or object_bool(object, "complete", "stale edit verify")
        ):
            common_mod.die(1, "stale edit verify: verification certified a stale tree")
        let diagnostics = object_array(object, "diagnostics", "stale edit verify")
        if not array_has_string_field(diagnostics, "code", "verify/stale-snapshot"):
            common_mod.die(1, "stale edit verify: missing verify/stale-snapshot diagnostic")
        reset_repo(pkg.as_str())
        run_index += 1


function exercise_interrupt_cancellation(root: str, self_bin: str) -> void:
    var pkg_path = path_ops.join(root, "intapp")
    defer: pkg_path.release()
    var pkg = string.String.from_str(pkg_path.as_str())
    defer: pkg.release()
    var markers_path = path_ops.join(root, "int-markers")
    defer: markers_path.release()
    var markers = string.String.from_str(markers_path.as_str())
    defer: markers.release()
    var scope_path = path_ops.join(root, "int-scope")
    defer: scope_path.release()
    var scope = string.String.from_str(scope_path.as_str())
    defer: scope.release()
    fs.create_directories(markers.as_str()).expect("interrupt marker dir")
    fs.create_directories(scope.as_str()).expect("interrupt temp scope")
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"intapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    write_repo_file(pkg.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_repo_file(
        pkg.as_str(), "tests/unit_test.mt",
        "@[test]\nfunction test_unit() -> void:\n    expect(true)\n",
    )
    run_git(pkg.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(pkg.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(pkg.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(pkg.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(pkg.as_str())
    var script = string.String.from_str("#!/bin/sh\necho $$ > '")
    defer: script.release()
    script.append(markers.as_str())
    script.append("/cc.pid'\nsleep 30 &\necho $! > '")
    script.append(markers.as_str())
    script.append("/desc.pid'\ntouch '")
    script.append(markers.as_str())
    script.append("/ready'\nwait\n")
    var script_path = path_ops.join(markers.as_str(), "cc_int.sh")
    defer: script_path.release()
    common_mod.write_text_required(script_path.as_str(), script.as_str())
    fs.set_permissions(script_path.as_str(), 493).expect("interrupt cc executable")
    var ready_path = path_ops.join(markers.as_str(), "ready")
    defer: ready_path.release()
    var cc_pid_path = path_ops.join(markers.as_str(), "cc.pid")
    defer: cc_pid_path.release()
    var desc_pid_path = path_ops.join(markers.as_str(), "desc.pid")
    defer: desc_pid_path.release()

    var env_entries = array[process_mod.EnvironmentEntry, 1](
        process_mod.EnvironmentEntry(name = "TMPDIR", value = scope.as_str()),
    )
    var actual_args = array[str, 7](
        "verify", "--full", "--format", "json", "--cc", script_path.as_str(), "."
    )
    let unrelated_result = process_mod.spawn_in(array[str, 2]("/bin/sleep", "30").as_span(), root)
    var unrelated = unrelated_result.expect("spawn unrelated process")
    defer:
        match unrelated.kill(9):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        let _ = unrelated.wait()
        unrelated.release()
    var child = spawn_cli_env(pkg.as_str(), self_bin, actual_args.as_span(), env_entries.as_span())
    if not wait_for_path(ready_path.as_str(), 15000.0):
        common_mod.die(1, "interrupt: verifier did not reach active child handshake")
    var cc_pid = read_pid_file(cc_pid_path.as_str())
    defer: cc_pid.release()
    var desc_pid = read_pid_file(desc_pid_path.as_str())
    defer: desc_pid.release()
    match child.kill(2):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
            common_mod.die(1, "interrupt: failed to send SIGINT")
    let capture = collect_child(ref_of(child), 20000.0, "interrupt verify")
    defer: common_mod.release_capture_result(ref_of(capture))
    let value = parse_json_capture(ref_of(capture), "interrupt verify", 130)
    defer: json.release_value(value)
    let object = require_object(value, "interrupt verify")
    if (
        object_bool(object, "ok", "interrupt verify")
        or object_bool(object, "complete", "interrupt verify")
    ):
        common_mod.die(1, "interrupt verify: cancelled verification was reported successful")
    let stages = object_array(object, "stages", "interrupt verify")
    var found_cancelled = false
    var stage_index: ptr_uint = 0
    while stage_index < array_len(stages):
        let stage = common_mod.json_array_object(stages, stage_index) else:
            stage_index += 1
            continue
        match common_mod.json_string_field(stage, "status"):
            Option.some as status:
                if status.value.equal("cancelled"):
                    found_cancelled = true
                    let reasons = object_array(stage, "reason_codes", "interrupt verify")
                    require_json_array_has_string(reasons, "cancelled", "interrupt verify")
            Option.none:
                pass
        stage_index += 1
    if not found_cancelled:
        common_mod.die(1, "interrupt verify: no cancelled stage was reported")
    if not wait_process_dead(cc_pid.as_str(), 3000.0):
        common_mod.die(1, "interrupt verify: active child survived cancellation")
    if not wait_process_dead(desc_pid.as_str(), 3000.0):
        common_mod.die(1, "interrupt verify: descendant survived cancellation")
    var unrelated_alive = false
    match unrelated.try_wait():
        Result.success as option:
            match option.value:
                Option.some:
                    unrelated_alive = false
                Option.none:
                    unrelated_alive = true
        Result.failure as failure:
            var error = failure.error
            error.release()
    if not unrelated_alive:
        common_mod.die(1, "interrupt verify: unrelated process was signalled")
    match fs.list_entries(scope.as_str()):
        Result.success as entries_payload:
            var entries = entries_payload.value
            let leftover_count = entries.len()
            entries.release()
            if leftover_count != 0:
                common_mod.die(1, "interrupt verify: temporary outputs were not cleaned")
        Result.failure as failure:
            var error = failure.error
            error.release()
            common_mod.die(1, "interrupt verify: cannot inspect temporary scope")


function exercise_query_symbol_cases(root: str, self_bin: str) -> void:
    var pkg_path = path_ops.join(root, "qsymbol")
    defer: pkg_path.release()
    var pkg = string.String.from_str(pkg_path.as_str())
    defer: pkg.release()
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"qsymbol\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        pkg.as_str(), "src/shop/inventory.mt",
        "## Kho hàng — ờ 😀.\npublic function can_add(current: int, incoming: int, limit: int) -> bool:\n    return current + incoming <= limit\n",
    )
    write_repo_file(
        pkg.as_str(), "src/shop/other.mt",
        "## Other spelling.\npublic function can_add(value: int) -> bool:\n    return value > 0\n",
    )
    write_repo_file(
        pkg.as_str(), "src/shop/pickup.mt",
        "import shop.inventory as inv\n\n\npublic function try_pickup(current: int, incoming: int, limit: int) -> bool:\n    return inv.can_add(current, incoming, limit)\n",
    )
    write_repo_file(
        pkg.as_str(), "src/shop/unicode.mt",
        "## Ghi chú: ờ 😀.\npublic function take_unicode() -> int:\n    return 1\n",
    )
    var first = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "symbol", "can_add", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(first))
    let first_value = parse_json_capture(ref_of(first), "query symbol candidates", 0)
    defer: json.release_value(first_value)
    let first_object = require_object(first_value, "query symbol candidates")
    if object_bool(first_object, "resolved", "query symbol candidates"):
        common_mod.die(1, "query symbol candidates: expected unresolved candidate list")
    let candidates = object_array(first_object, "candidates", "query symbol candidates")
    if array_len(candidates) != 2:
        common_mod.die(1, "query symbol candidates: expected two candidates")
    let candidate_zero = common_mod.json_array_object(candidates, 0) else:
        common_mod.die(1, "query symbol candidates: missing first candidate")
        return
    let candidate_one = common_mod.json_array_object(candidates, 1) else:
        common_mod.die(1, "query symbol candidates: missing second candidate")
        return
    var zero_name = object_string(candidate_zero, "qualified_name", "query symbol candidates")
    defer: zero_name.release()
    var one_name = object_string(candidate_one, "qualified_name", "query symbol candidates")
    defer: one_name.release()
    if (
        not zero_name.as_str().equal("shop.inventory.can_add")
        or not one_name.as_str().equal("shop.other.can_add")
    ):
        common_mod.die(1, "query symbol candidates: unstable ordering")
    var second = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "symbol", "can_add", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(second))
    require_rc(ref_of(second), "query symbol stable", 0)
    if (
        first.stdout.len != second.stdout.len
        or not first.stdout.as_str().equal(second.stdout.as_str())
    ):
        common_mod.die(1, "query symbol candidates: JSON is not stable")
    var unicode = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "symbol", "shop.unicode.take_unicode", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(unicode))
    let unicode_value = parse_json_capture(ref_of(unicode), "query symbol unicode", 0)
    defer: json.release_value(unicode_value)
    let unicode_object = require_object(unicode_value, "query symbol unicode")
    let unicode_symbol = object_object(unicode_object, "symbol", "query symbol unicode")
    var unicode_doc = object_string(unicode_symbol, "doc", "query symbol unicode")
    defer: unicode_doc.release()
    if not unicode.stdout.as_str().is_valid_utf8() or not unicode_doc.as_str().contains_substring("ờ 😀"):
        common_mod.die(1, "query symbol unicode: lost UTF-8 content")

    var broken_path = path_ops.join(root, "qsymbol-broken")
    defer: broken_path.release()
    var broken = string.String.from_str(broken_path.as_str())
    defer: broken.release()
    write_repo_file(
        broken.as_str(), "package.toml",
        "[package]\nname = \"qbroken\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(broken.as_str(), "src/broken.mt", "public function broken( ->\n")
    var broken_one = run_cli(
        broken.as_str(), self_bin,
        array[str, 5]("query", "symbol", "broken", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(broken_one))
    let broken_value = parse_json_capture(ref_of(broken_one), "query symbol broken", 1)
    defer: json.release_value(broken_value)
    let broken_object = require_object(broken_value, "query symbol broken")
    let broken_diags = object_array(broken_object, "diagnostics", "query symbol broken")
    if array_len(broken_diags) == 0:
        common_mod.die(1, "query symbol broken: missing diagnostics")
    var broken_two = run_cli(
        broken.as_str(), self_bin,
        array[str, 5]("query", "symbol", "broken", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(broken_two))
    require_rc(ref_of(broken_two), "query symbol broken stable", 1)
    if (
        broken_one.stdout.len != broken_two.stdout.len
        or not broken_one.stdout.as_str().equal(broken_two.stdout.as_str())
    ):
        common_mod.die(1, "query symbol broken: diagnostics JSON is not stable")


function create_decision_repo(
    root: str,
    name: str,
    test_body: str,
    with_tests: bool,
    header_present: bool,
) -> string.String:
    var pkg_path = path_ops.join(root, name)
    defer: pkg_path.release()
    var repo = string.String.from_str(pkg_path.as_str())
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"decapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\ncompiler_flags = [\"-Isrc\"]\n",
    )
    write_repo_file(
        repo.as_str(), "src/main.mt",
        "import raw\n\n\nfunction main() -> int:\n    return raw.mt_probe()\n",
    )
    write_repo_file(
        repo.as_str(), "src/raw.mt",
        "external\n\ninclude \"local.h\"\n\n\nexternal function mt_probe() -> int\n",
    )
    write_repo_file(repo.as_str(), ".gitignore", "src/local.h\n")
    if with_tests:
        write_repo_file(
            repo.as_str(), "tests/unit_test.mt",
            common_mod.build_message(array[str, 4](
                "@[test]\nfunction test_decision() -> void:\n    ", test_body, "\n", ""
            )).as_str(),
        )
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())
    if header_present:
        write_repo_file(
            repo.as_str(), "src/local.h",
            "static inline int mt_probe(void) { return 1; }\n",
        )
    return repo


function require_clean_skip(object: ptr[json.Object], label: str) -> void:
    if not object_bool(object, "ok", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": expected ok", "")).as_str())
    if not object_bool(object, "complete", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": expected complete", "")).as_str())
    let selection = object_object(object, "selection", label)
    if object_bool(selection, "fallback_required", label) or object_bool(selection, "has_changes", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": expected clean selection", "")).as_str())
    let build_stage = stage_by_name(object, "build", label)
    if object_bool(build_stage, "required", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": build must not be required", "")).as_str())
    var build_status = object_string(build_stage, "status", label)
    defer: build_status.release()
    if not build_status.as_str().equal("skipped"):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": build must be skipped", "")).as_str())
    let build_reasons = object_array(build_stage, "reason_codes", label)
    require_json_array_has_string(build_reasons, "no-changes", label)
    let test_stage = stage_by_name(object, "test", label)
    if object_bool(test_stage, "required", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": test must not be required", "")).as_str())
    var test_status = object_string(test_stage, "status", label)
    defer: test_status.release()
    if not test_status.as_str().equal("skipped"):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": test must be skipped", "")).as_str())
    let test_reasons = object_array(test_stage, "reason_codes", label)
    require_json_array_has_string(test_reasons, "no-changes", label)


function exercise_changed_verify_decision(root: str, self_bin: str) -> void:
    var clean_path = path_ops.join(root, "decision-clean")
    defer: clean_path.release()
    var clean = string.String.from_str(clean_path.as_str())
    defer: clean.release()
    write_repo_file(
        clean.as_str(), "package.toml",
        "[package]\nname = \"cleanapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    write_repo_file(clean.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_repo_file(
        clean.as_str(), "tests/unit_test.mt",
        "@[test]\nfunction test_ok() -> void:\n    expect(true)\n",
    )
    run_git(clean.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(clean.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(clean.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(clean.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(clean.as_str())
    let clean_capture = run_cli(
        clean.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(clean_capture))
    let clean_value = parse_json_capture(ref_of(clean_capture), "changed clean target", 0)
    defer: json.release_value(clean_value)
    require_clean_skip(require_object(clean_value, "changed clean target"), "changed clean target")

    var fallback = create_decision_repo(
        root, "decision-fallback", "expect(true)", true, true,
    )
    defer: fallback.release()
    let fallback_capture = run_cli(
        fallback.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(fallback_capture))
    let fallback_value = parse_json_capture(ref_of(fallback_capture), "changed fallback pass", 0)
    defer: json.release_value(fallback_value)
    let fallback_object = require_object(fallback_value, "changed fallback pass")
    if (
        not object_bool(fallback_object, "ok", "changed fallback pass")
        or not object_bool(fallback_object, "complete", "changed fallback pass")
    ):
        common_mod.die(1, "changed fallback pass: expected complete success")
    let fallback_selection = object_object(fallback_object, "selection", "changed fallback pass")
    if (
        not object_bool(fallback_selection, "fallback_required", "changed fallback pass")
        or object_bool(fallback_selection, "has_changes", "changed fallback pass")
    ):
        common_mod.die(1, "changed fallback pass: expected fallback with no Git changes")
    let fallback_reasons = object_array(fallback_selection, "reason_codes", "changed fallback pass")
    require_json_array_has_string(fallback_reasons, "build-inputs-incomplete", "changed fallback pass")
    let fallback_build = stage_by_name(fallback_object, "build", "changed fallback pass")
    if not object_bool(fallback_build, "required", "changed fallback pass"):
        common_mod.die(1, "changed fallback pass: build required mismatch")
    var fallback_build_status = object_string(fallback_build, "status", "changed fallback pass")
    defer: fallback_build_status.release()
    if not fallback_build_status.as_str().equal("passed"):
        common_mod.die(1, "changed fallback pass: build did not run and pass")
    let fallback_test = stage_by_name(fallback_object, "test", "changed fallback pass")
    if not object_bool(fallback_test, "required", "changed fallback pass"):
        common_mod.die(1, "changed fallback pass: test must be required")
    require_test_counters(fallback_test, "changed fallback pass", 1, 1, 1)

    var fallback_full = create_decision_repo(
        root, "decision-fallback-full", "expect(true)", true, true,
    )
    defer: fallback_full.release()
    let full_capture = run_cli(
        fallback_full.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(full_capture))
    let full_value = parse_json_capture(ref_of(full_capture), "full parity decision", 0)
    defer: json.release_value(full_value)
    let full_object = require_object(full_value, "full parity decision")
    let full_test = stage_by_name(full_object, "test", "full parity decision")
    require_test_counters(full_test, "full parity decision", 1, 1, 1)

    var fail_repo = create_decision_repo(
        root, "decision-fail", "expect(false, \"boom\")", true, true,
    )
    defer: fail_repo.release()
    let fail_capture = run_cli(
        fail_repo.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(fail_capture))
    let fail_value = parse_json_capture(ref_of(fail_capture), "changed fallback failure", 1)
    defer: json.release_value(fail_value)
    let fail_object = require_object(fail_value, "changed fallback failure")
    if (
        object_bool(fail_object, "ok", "changed fallback failure")
        or object_bool(fail_object, "complete", "changed fallback failure")
    ):
        common_mod.die(1, "changed fallback failure: promoted failing test")
    let fail_test = stage_by_name(fail_object, "test", "changed fallback failure")
    require_test_counters(fail_test, "changed fallback failure", 1, 1, 0)
    let fail_counters = object_object(fail_test, "tests", "changed fallback failure")
    if object_int(fail_counters, "failed", "changed fallback failure") != 1:
        common_mod.die(1, "changed fallback failure: failed test count mismatch")

    var missing_repo = create_decision_repo(
        root, "decision-missing", "expect(true)", true, false,
    )
    defer: missing_repo.release()
    let missing_capture = run_cli(
        missing_repo.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(missing_capture))
    let missing_value = parse_json_capture(ref_of(missing_capture), "changed missing input", 1)
    defer: json.release_value(missing_value)
    let missing_object = require_object(missing_value, "changed missing input")
    let missing_selection = object_object(missing_object, "selection", "changed missing input")
    let missing_reasons = object_array(missing_selection, "reason_codes", "changed missing input")
    require_json_array_has_string(missing_reasons, "build-inputs-incomplete", "changed missing input")
    let missing_build = stage_by_name(missing_object, "build", "changed missing input")
    if not object_bool(missing_build, "required", "changed missing input"):
        common_mod.die(1, "changed missing input: build must be required")
    let missing_build_reasons = object_array(missing_build, "reason_codes", "changed missing input")
    require_json_array_has_string(missing_build_reasons, "build-input-unavailable", "changed missing input")
    let missing_diags = object_array(missing_build, "diagnostics", "changed missing input")
    if not array_has_string_field(missing_diags, "code", "verify/build-input-unavailable"):
        common_mod.die(1, "changed missing input: missing build-input-unavailable diagnostic")
    let missing_test = stage_by_name(missing_object, "test", "changed missing input")
    if not object_bool(missing_test, "required", "changed missing input"):
        common_mod.die(1, "changed missing input: blocked test must be required")

    var zero_repo = create_decision_repo(
        root, "decision-zero", "", false, true,
    )
    defer: zero_repo.release()
    let zero_capture = run_cli(
        zero_repo.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(zero_capture))
    let zero_value = parse_json_capture(ref_of(zero_capture), "changed zero tests", 1)
    defer: json.release_value(zero_value)
    let zero_object = require_object(zero_value, "changed zero tests")
    let zero_build = stage_by_name(zero_object, "build", "changed zero tests")
    var zero_build_status = object_string(zero_build, "status", "changed zero tests")
    defer: zero_build_status.release()
    if not zero_build_status.as_str().equal("passed"):
        common_mod.die(1, "changed zero tests: expected build pass before zero-test failure")
    let zero_test = stage_by_name(zero_object, "test", "changed zero tests")
    if not object_bool(zero_test, "required", "changed zero tests"):
        common_mod.die(1, "changed zero tests: test stage must be required")
    let zero_reasons = object_array(zero_test, "reason_codes", "changed zero tests")
    require_json_array_has_string(zero_reasons, "no-tests-discovered", "changed zero tests")


function create_probe_repo(root: str, case: str) -> string.String:
    var repo_path = path_ops.join(root, case)
    defer: repo_path.release()
    var repo = string.String.from_str(repo_path.as_str())
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"credits.txt\", \"assets\", \"sub.txt\"]\n",
    )
    write_repo_file(
        repo.as_str(), "src/main.mt", "import score\n\n\nfunction main() -> int:\n    return score.score()\n"
    )
    write_repo_file(repo.as_str(), "src/score.mt", "public function score() -> int:\n    return 1\n")
    write_repo_file(
        repo.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    write_repo_file(repo.as_str(), "assets/logo.txt", "alpha\n")
    write_repo_file(repo.as_str(), "credits.txt", "A\n")
    write_repo_file(repo.as_str(), "sub.txt", "hello $Format:%H$\n")
    write_repo_file(repo.as_str(), ".gitignore", "assets/*.local\n")
    var attrs = string.String.from_str("credits.txt ")
    defer: attrs.release()
    if case.equal("export"):
        attrs.append("export-ignore\n")
    else:
        attrs.append("text eol=lf\n")
    if case.equal("exportsubst"):
        attrs.append("sub.txt export-subst\n")
    write_repo_file(repo.as_str(), ".gitattributes", attrs.as_str())
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())
    if case.equal("ordinary"):
        write_repo_file(repo.as_str(), "credits.txt", "B\n")
    else if case.equal("crlf"):
        write_repo_file(repo.as_str(), "credits.txt", "A\r\n")
    else if case.equal("ignored"):
        write_repo_file(repo.as_str(), "assets/level.local", "level\n")
    return repo


function exercise_export_and_raw_inputs(root: str, self_bin: str) -> void:
    let clean_cases = array[str, 3]("clean", "export", "exportsubst")
    var ci: ptr_uint = 0
    while ci < 3:
        let case = clean_cases[ci]
        var repo = create_probe_repo(root, case)
        defer: repo.release()
        let impact = run_cli(
            repo.as_str(), self_bin,
            array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(impact))
        let impact_value = parse_json_capture(ref_of(impact), "clean impact", 0)
        defer: json.release_value(impact_value)
        let impact_object = require_object(impact_value, "clean impact")
        if not object_bool(impact_object, "complete", "clean impact"):
            common_mod.die(1, "clean impact: expected complete coverage")
        let impact_changes = object_array(impact_object, "file_changes", "clean impact")
        if array_len(impact_changes) != 0:
            common_mod.die(1, "clean impact: unexpected file change")
        let verify = run_cli(
            repo.as_str(), self_bin,
            array[str, 8](
                "verify", "--changed", "--since", "HEAD", "--format", "json", "--", "."
            ).as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(verify))
        let verify_value = parse_json_capture(ref_of(verify), "clean changed verify", 0)
        defer: json.release_value(verify_value)
        require_clean_skip(require_object(verify_value, "clean changed verify"), "clean changed verify")
        ci += 1

    let change_cases = array[str, 3]("ordinary", "crlf", "ignored")
    var xi: ptr_uint = 0
    while xi < 3:
        let case = change_cases[xi]
        var repo = create_probe_repo(root, case)
        defer: repo.release()
        var expected_path = "credits.txt"
        var expected_status = "modified"
        if case.equal("ignored"):
            expected_path = "assets/level.local"
            expected_status = "added"
        let impact = run_cli(
            repo.as_str(), self_bin,
            array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(impact))
        let impact_value = parse_json_capture(ref_of(impact), "raw impact", 0)
        defer: json.release_value(impact_value)
        let impact_object = require_object(impact_value, "raw impact")
        if object_bool(impact_object, "complete", "raw impact"):
            common_mod.die(1, "raw impact: expected complete false")
        let changes = object_array(impact_object, "file_changes", "raw impact")
        if array_len(changes) != 1:
            common_mod.die(1, "raw impact: expected exactly one file change")
        let change = common_mod.json_array_object(changes, 0) else:
            common_mod.die(1, "raw impact: missing file change")
            return
        var change_path = object_string(change, "path", "raw impact")
        defer: change_path.release()
        var change_status = object_string(change, "status", "raw impact")
        defer: change_status.release()
        if (
            not change_path.as_str().equal(expected_path)
            or not change_status.as_str().equal(expected_status)
        ):
            common_mod.die(1, "raw impact: path or status mismatch")
        let categories = object_array(change, "categories", "raw impact")
        if array_len(categories) != 1:
            common_mod.die(1, "raw impact: expected one category")
        var category = array_string(categories, 0)
        defer: category.release()
        if not category.as_str().equal("asset"):
            common_mod.die(1, "raw impact: expected asset category")
        let selection = object_object(impact_object, "selection", "raw impact")
        if not object_bool(selection, "fallback_required", "raw impact"):
            common_mod.die(1, "raw impact: expected fallback")
        let reasons = object_array(selection, "reason_codes", "raw impact")
        require_json_array_has_string(reasons, "asset-changed", "raw impact")

        let changed = run_cli(
            repo.as_str(), self_bin,
            array[str, 8](
                "verify", "--changed", "--since", "HEAD", "--format", "json", "--", "."
            ).as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(changed))
        let changed_value = parse_json_capture(ref_of(changed), "raw changed verify", 0)
        defer: json.release_value(changed_value)
        let changed_object = require_object(changed_value, "raw changed verify")
        if (
            not object_bool(changed_object, "ok", "raw changed verify")
            or not object_bool(changed_object, "complete", "raw changed verify")
        ):
            common_mod.die(1, "raw changed verify: expected complete success")
        let changed_selection = object_object(changed_object, "selection", "raw changed verify")
        if not object_bool(changed_selection, "fallback_required", "raw changed verify"):
            common_mod.die(1, "raw changed verify: expected full fallback")
        let changed_test = stage_by_name(changed_object, "test", "raw changed verify")
        require_test_counters(changed_test, "raw changed verify", 1, 1, 1)
        let changed_reasons = object_array(changed_selection, "reason_codes", "raw changed verify")
        require_json_array_has_string(changed_reasons, "asset-changed", "raw changed verify")

        let full = run_cli(
            repo.as_str(), self_bin,
            array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(full))
        let full_value = parse_json_capture(ref_of(full), "raw full parity", 0)
        defer: json.release_value(full_value)
        let full_test = stage_by_name(require_object(full_value, "raw full parity"), "test", "raw full parity")
        require_test_counters(full_test, "raw full parity", 1, 1, 1)

        if case.equal("crlf") or case.equal("ignored"):
            var out_dir = path_ops.join(root, "out-" + case)
            defer: out_dir.release()
            var out_bin = path_ops.join(out_dir.as_str(), "game")
            defer: out_bin.release()
            let build_capture = run_cli(
                repo.as_str(), self_bin,
                array[str, 5]("build", ".", "--no-cache", "-o", out_bin.as_str()).as_span(),
            )
            defer: common_mod.release_capture_result(ref_of(build_capture))
            require_rc(ref_of(build_capture), "raw build packaging", 0)
            if case.equal("crlf"):
                var staged = path_ops.join(out_dir.as_str(), "credits.txt")
                defer: staged.release()
                var staged_bytes = common_mod.read_text_required(staged.as_str())
                defer: staged_bytes.release()
                if not staged_bytes.as_str().equal("A\r\n"):
                    common_mod.die(1, "raw build packaging: CRLF asset bytes mismatch")
            else:
                var staged = path_ops.join(out_dir.as_str(), "assets/level.local")
                defer: staged.release()
                var staged_bytes = common_mod.read_text_required(staged.as_str())
                defer: staged_bytes.release()
                if not staged_bytes.as_str().equal("level\n"):
                    common_mod.die(1, "raw build packaging: ignored asset bytes mismatch")
        xi += 1


function exercise_nested_dependency_parity(root: str, self_bin: str) -> void:
    var repo_path = path_ops.join(root, "nestedrepo")
    defer: repo_path.release()
    var repo = string.String.from_str(repo_path.as_str())
    defer: repo.release()
    var app_path = path_ops.join(repo.as_str(), "app")
    defer: app_path.release()
    var app = string.String.from_str(app_path.as_str())
    defer: app.release()
    var shared_path = path_ops.join(repo.as_str(), "shared")
    defer: shared_path.release()
    var shared = string.String.from_str(shared_path.as_str())
    defer: shared.release()
    write_repo_file(
        app.as_str(), "package.toml",
        "[package]\nname = \"nested.app\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/nested/app/main.mt\"\nassets = [\"assets\", \"credits.txt\"]\ncompiler_flags = [\"-Isrc\", \"-I../shared/src/demo/lib\"]\n\n[dependencies]\n\"demo.lib\" = { path = \"../shared\" }\n",
    )
    write_repo_file(
        app.as_str(), "src/nested/app/main.mt",
        "import demo.lib.math\nimport demo.lib.raw\n\n\nfunction main() -> int:\n    return math.answer()\n",
    )
    write_repo_file(
        app.as_str(), "tests/answer_test.mt",
        "import demo.lib.math\n\n\n@[test]\nfunction test_answer() -> void:\n    expect_eq(math.answer(), 1)\n",
    )
    write_repo_file(app.as_str(), "assets/logo.txt", "alpha\n")
    write_repo_file(app.as_str(), "credits.txt", "credits\n")
    write_repo_file(
        shared.as_str(), "package.toml",
        "[package]\nname = \"demo.lib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(shared.as_str(), "src/demo/lib/math.mt", "public function answer() -> int:\n    return 1\n")
    write_repo_file(
        shared.as_str(), "src/demo/lib/raw.mt",
        "external\n\ninclude \"shared.h\"\n\n\nexternal function mt_shared_probe() -> int\n",
    )
    write_repo_file(
        shared.as_str(), "src/demo/lib/shared.h",
        "static inline int mt_shared_probe(void) { return 1; }\n",
    )
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())
    let baseline = run_cli(
        app.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(baseline))
    let baseline_value = parse_json_capture(ref_of(baseline), "nested baseline", 0)
    defer: json.release_value(baseline_value)
    let baseline_test = stage_by_name(require_object(baseline_value, "nested baseline"), "test", "nested baseline")
    require_test_counters(baseline_test, "nested baseline", 1, 1, 1)

    write_repo_file(shared.as_str(), "src/demo/lib/math.mt", "public function answer() -> int:\n    return 1 + 0\n")
    let impact = run_cli(
        app.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact))
    let impact_value = parse_json_capture(ref_of(impact), "nested dependency impact", 0)
    defer: json.release_value(impact_value)
    let impact_object = require_object(impact_value, "nested dependency impact")
    let impact_changes = object_array(impact_object, "file_changes", "nested dependency impact")
    if array_len(impact_changes) != 1:
        common_mod.die(1, "nested dependency impact: expected one file change")
    let impact_change = common_mod.json_array_object(impact_changes, 0) else:
        common_mod.die(1, "nested dependency impact: missing change")
        return
    var impact_path = object_string(impact_change, "path", "nested dependency impact")
    defer: impact_path.release()
    var impact_status = object_string(impact_change, "status", "nested dependency impact")
    defer: impact_status.release()
    if (
        not impact_path.as_str().equal("../shared/src/demo/lib/math.mt")
        or not impact_status.as_str().equal("modified")
    ):
        common_mod.die(1, "nested dependency impact: wrong path or status")
    let impact_categories = object_array(impact_change, "categories", "nested dependency impact")
    if array_len(impact_categories) != 1:
        common_mod.die(1, "nested dependency impact: expected one category")
    var impact_category = array_string(impact_categories, 0)
    defer: impact_category.release()
    if not impact_category.as_str().equal("source"):
        common_mod.die(1, "nested dependency impact: expected source category")
    let impact_selection = object_object(impact_object, "selection", "nested dependency impact")
    if object_bool(impact_selection, "fallback_required", "nested dependency impact"):
        common_mod.die(1, "nested dependency impact: unexpected fallback")
    let impact_change_summary = object_object(impact_object, "change", "nested dependency impact")
    let impact_change_cats = object_array(impact_change_summary, "categories", "nested dependency impact")
    require_json_array_has_string(impact_change_cats, "body", "nested dependency impact")

    var copy_path = path_ops.join(root, "nestedrepo-full")
    defer: copy_path.release()
    var copy = string.String.from_str(copy_path.as_str())
    defer: copy.release()
    fs.copy_entry(repo.as_str(), copy.as_str()).expect("copy nested fixture")
    var copy_app_path = path_ops.join(copy.as_str(), "app")
    defer: copy_app_path.release()

    let changed = run_cli(
        app.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(changed))
    let changed_value = parse_json_capture(ref_of(changed), "nested changed verify", 0)
    defer: json.release_value(changed_value)
    let changed_object = require_object(changed_value, "nested changed verify")
    if (
        not object_bool(changed_object, "ok", "nested changed verify")
        or not object_bool(changed_object, "complete", "nested changed verify")
    ):
        common_mod.die(1, "nested changed verify: expected complete success")
    let changed_selection = object_object(changed_object, "selection", "nested changed verify")
    if object_bool(changed_selection, "fallback_required", "nested changed verify"):
        common_mod.die(1, "nested changed verify: unexpected fallback")
    let affected = object_array(changed_selection, "affected_files", "nested changed verify")
    if not array_has_string(affected, "../shared/src/demo/lib/math.mt"):
        common_mod.die(1, "nested changed verify: missing dependency affected file")
    if not array_has_string(affected, "tests/answer_test.mt"):
        common_mod.die(1, "nested changed verify: missing affected test file")
    let changed_test = stage_by_name(changed_object, "test", "nested changed verify")
    require_test_counters(changed_test, "nested changed verify", 1, 1, 1)

    let full = run_cli(
        copy_app_path.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(full))
    let full_value = parse_json_capture(ref_of(full), "nested full parity", 0)
    defer: json.release_value(full_value)
    let full_object = require_object(full_value, "nested full parity")
    if (
        not object_bool(full_object, "ok", "nested full parity")
        or not object_bool(full_object, "complete", "nested full parity")
    ):
        common_mod.die(1, "nested full parity: expected complete success")
    let full_test = stage_by_name(full_object, "test", "nested full parity")
    require_test_counters(full_test, "nested full parity", 1, 1, 1)
    var changed_test_status = object_string(changed_test, "status", "nested changed verify")
    defer: changed_test_status.release()
    var full_test_status = object_string(full_test, "status", "nested full parity")
    defer: full_test_status.release()
    if not changed_test_status.as_str().equal(full_test_status.as_str()):
        common_mod.die(1, "nested parity: test stage status mismatch")

    run_git(repo.as_str(), array[str, 4]("checkout", "HEAD", "--", ".").as_span())
    write_repo_file(
        app.as_str(), "tests/answer_test.mt",
        "import demo.lib.math\n\n\n@[test]\nfunction test_answer() -> void:\n    expect_eq(math.answer(), 2)\n",
    )
    let failing = run_cli(
        app.as_str(), self_bin,
        array[str, 6]("verify", "--changed", "--since", "HEAD", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(failing))
    let failing_value = parse_json_capture(ref_of(failing), "nested failing test", 1)
    defer: json.release_value(failing_value)
    let failing_object = require_object(failing_value, "nested failing test")
    if object_bool(failing_object, "ok", "nested failing test"):
        common_mod.die(1, "nested failing test: promoted failing test")
    let failing_test = stage_by_name(failing_object, "test", "nested failing test")
    require_test_counters(failing_test, "nested failing test", 1, 1, 0)
    let failing_counters = object_object(failing_test, "tests", "nested failing test")
    if object_int(failing_counters, "failed", "nested failing test") != 1:
        common_mod.die(1, "nested failing test: failed counter mismatch")


function exercise_csource_leaf_staleness(root: str, self_bin: str) -> void:
    var pkg_path = path_ops.join(root, "csourceleaf")
    defer: pkg_path.release()
    var pkg = string.String.from_str(pkg_path.as_str())
    defer: pkg.release()
    var markers_path = path_ops.join(root, "csource-markers")
    defer: markers_path.release()
    var markers = string.String.from_str(markers_path.as_str())
    defer: markers.release()
    fs.create_directories(markers.as_str()).expect("csource marker dir")
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"csourceapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nsources = [\"src/shim.c\"]\ncompiler_flags = [\"-Isrc\"]\n",
    )
    write_repo_file(pkg.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_repo_file(
        pkg.as_str(), "src/shim.c",
        "#include \"local.h\"\n\nint mt_shim(void) { return local_probe(); }\n",
    )
    write_repo_file(
        pkg.as_str(), "src/local.h",
        "#include \"nested/leaf.h\"\n\nstatic inline int local_probe(void) { return LEAF_VALUE; }\n",
    )
    write_repo_file(pkg.as_str(), "src/nested/leaf.h", "#define LEAF_VALUE 1\n")
    write_repo_file(
        pkg.as_str(), "tests/unit_test.mt",
        "@[test]\nfunction test_ok() -> void:\n    expect(true)\n",
    )
    run_git(pkg.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(pkg.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(pkg.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(pkg.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(pkg.as_str())
    let baseline = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("verify", "--full", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(baseline))
    let baseline_value = parse_json_capture(ref_of(baseline), "csource baseline", 0)
    defer: json.release_value(baseline_value)
    let baseline_test = stage_by_name(require_object(baseline_value, "csource baseline"), "test", "csource baseline")
    require_test_counters(baseline_test, "csource baseline", 1, 1, 1)

    let real_cc = if fs.is_file("/usr/bin/cc"): "/usr/bin/cc" else: "/usr/bin/gcc"
    var script = string.String.from_str("#!/bin/sh\ntouch '")
    defer: script.release()
    script.append(markers.as_str())
    script.append("/ready'\nwhile [ ! -f '")
    script.append(markers.as_str())
    script.append("/release' ]; do sleep 0.02; done\nexec ")
    script.append(real_cc)
    script.append(" \"$@\"\n")
    var script_path = path_ops.join(markers.as_str(), "csource_cc.sh")
    defer: script_path.release()
    common_mod.write_text_required(script_path.as_str(), script.as_str())
    fs.set_permissions(script_path.as_str(), 493).expect("csource cc executable")
    var ready_path = path_ops.join(markers.as_str(), "ready")
    defer: ready_path.release()
    var release_path = path_ops.join(markers.as_str(), "release")
    defer: release_path.release()
    var child = spawn_cli_env(
        pkg.as_str(), self_bin,
        array[str, 7](
            "verify", "--full", "--format", "json", "--cc", script_path.as_str(), "."
        ).as_span(),
        span[process_mod.EnvironmentEntry](),
    )
    if not wait_for_path(ready_path.as_str(), 15000.0):
        common_mod.die(1, "csource leaf: verifier did not reach C compiler handshake")
    write_repo_file(pkg.as_str(), "src/nested/leaf.h", "#define LEAF_VALUE 2\n")
    common_mod.write_text_required(release_path.as_str(), "go\n")
    let capture = collect_child(ref_of(child), 60000.0, "csource leaf verify")
    defer: common_mod.release_capture_result(ref_of(capture))
    let value = parse_json_capture(ref_of(capture), "csource leaf verify", 1)
    defer: json.release_value(value)
    let object = require_object(value, "csource leaf verify")
    if object_bool(object, "ok", "csource leaf verify") or object_bool(object, "complete", "csource leaf verify"):
        common_mod.die(1, "csource leaf verify: certified stale verification")
    let diagnostics = object_array(object, "diagnostics", "csource leaf verify")
    if not array_has_string_field(diagnostics, "code", "verify/stale-snapshot"):
        common_mod.die(1, "csource leaf verify: missing stale-snapshot diagnostic")


function assert_attr_change_not_phantom(
    repo: str,
    self_bin: str,
    label: str,
    since_rev: str,
) -> void:
    let impact = run_cli(
        repo, self_bin,
        array[str, 7]("impact", "--since", since_rev, "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact))
    let impact_value = parse_json_capture(ref_of(impact), label, 0)
    defer: json.release_value(impact_value)
    let impact_object = require_object(impact_value, label)
    if not object_bool(impact_object, "complete", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": expected complete impact", "")).as_str())
    let selection = object_object(impact_object, "selection", label)
    if object_bool(selection, "fallback_required", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": unexpected fallback", "")).as_str())
    if object_has_file_path(impact_object, "credits.txt", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": phantom credits.txt edit", "")).as_str())
    if object_has_file_path(impact_object, "sub.txt", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": phantom sub.txt edit", "")).as_str())
    if object_has_file_path(impact_object, "nested/override_on.txt", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": phantom override_on edit", "")).as_str())
    if object_has_file_path(impact_object, "nested/overridden.txt", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": phantom overridden edit", "")).as_str())
    var verify_args = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(verify_args))
    common_mod.push_arg(ref_of(verify_args), "verify")
    common_mod.push_arg(ref_of(verify_args), "--changed")
    common_mod.push_arg(ref_of(verify_args), "--since")
    common_mod.push_arg(ref_of(verify_args), since_rev)
    common_mod.push_arg(ref_of(verify_args), "--format")
    common_mod.push_arg(ref_of(verify_args), "json")
    common_mod.push_arg(ref_of(verify_args), "--")
    common_mod.push_arg(ref_of(verify_args), ".")
    var views = vec.Vec[str].create()
    defer: views.release()
    var vi: ptr_uint = 0
    while vi < verify_args.len():
        let item = verify_args.get(vi) else:
            break
        views.push(unsafe: read(item).as_str())
        vi += 1
    let verify = run_cli(repo, self_bin, views.as_span())
    defer: common_mod.release_capture_result(ref_of(verify))
    let verify_value = parse_json_capture(ref_of(verify), label, 0)
    defer: json.release_value(verify_value)
    require_clean_skip(require_object(verify_value, label), label)


function exercise_export_attribute_pinning(root: str, self_bin: str) -> void:
    var repo_dir = path_ops.join(root, "attrsapp")
    defer: repo_dir.release()
    var repo = string.String.from_str(repo_dir.as_str())
    defer: repo.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"credits.txt\", \"sub.txt\", \"nested/override_on.txt\", \"nested/overridden.txt\"]\n",
    )
    write_repo_file(
        repo.as_str(), "src/main.mt", "import score\n\n\nfunction main() -> int:\n    return score.score()\n"
    )
    write_repo_file(repo.as_str(), "src/score.mt", "public function score() -> int:\n    return 1\n")
    write_repo_file(
        repo.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    write_repo_file(repo.as_str(), "credits.txt", "build $Format:%H$\n")
    write_repo_file(repo.as_str(), "sub.txt", "hello $Format:%H$\n")
    write_repo_file(repo.as_str(), "nested/override_on.txt", "on $Format:%H$\n")
    write_repo_file(repo.as_str(), "nested/overridden.txt", "off $Format:%H$\n")
    write_repo_file(
        repo.as_str(), ".gitattributes",
        "credits.txt text eol=lf\ncredits.txt export-subst\nsub.txt export-subst\nnested/overridden.txt export-subst\n",
    )
    write_repo_file(
        repo.as_str(), "nested/.gitattributes",
        "override_on.txt export-subst\noverridden.txt -export-subst\n",
    )
    init_smoke_git(repo.as_str())
    write_repo_file(
        repo.as_str(), ".gitattributes",
        "credits.txt text eol=lf\ncredits.txt -export-subst\nsub.txt -export-subst\nnested/overridden.txt -export-subst\n",
    )
    write_repo_file(
        repo.as_str(), "nested/.gitattributes",
        "override_on.txt -export-subst\noverridden.txt export-subst\n",
    )
    assert_attr_change_not_phantom(repo.as_str(), self_bin, "attrs unstaged", "HEAD")
    run_git(repo.as_str(), array[str, 3]("add", ".gitattributes", "nested/.gitattributes").as_span())
    assert_attr_change_not_phantom(repo.as_str(), self_bin, "attrs staged", "HEAD")
    run_git(repo.as_str(), array[str, 4]("commit", "-q", "-m", "inactive attrs").as_span())
    write_repo_file(
        repo.as_str(), ".gitattributes",
        "credits.txt text eol=lf\ncredits.txt export-subst\nsub.txt export-subst\nnested/overridden.txt export-subst\n",
    )
    write_repo_file(
        repo.as_str(), "nested/.gitattributes",
        "override_on.txt export-subst\noverridden.txt -export-subst\n",
    )
    assert_attr_change_not_phantom(repo.as_str(), self_bin, "attrs reverse", "HEAD")
    run_git(repo.as_str(), array[str, 5]("checkout", "HEAD", "--", ".gitattributes", "nested/.gitattributes").as_span())
    assert_attr_change_not_phantom(repo.as_str(), self_bin, "attrs older since", "HEAD~1")

    write_repo_file(repo.as_str(), "credits.txt", "build $Format:%H$ edited\n")
    let impact = run_cli(
        repo.as_str(), self_bin,
        array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact))
    let impact_value = parse_json_capture(ref_of(impact), "attrs real edit impact", 0)
    defer: json.release_value(impact_value)
    let impact_object = require_object(impact_value, "attrs real edit impact")
    require_file_change(
        impact_object, "attrs real edit impact", "credits.txt", "modified", "asset", true,
    )
    let selection = object_object(impact_object, "selection", "attrs real edit impact")
    if not object_bool(selection, "fallback_required", "attrs real edit impact"):
        common_mod.die(1, "attrs real edit impact: expected fallback")
    let reason_codes = object_array(selection, "reason_codes", "attrs real edit impact")
    require_json_array_has_string(reason_codes, "asset-changed", "attrs real edit impact")
    let verify = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(verify))
    let verify_value = parse_json_capture(ref_of(verify), "attrs real edit verify", 0)
    defer: json.release_value(verify_value)
    let verify_object = require_object(verify_value, "attrs real edit verify")
    if (
        not object_bool(verify_object, "ok", "attrs real edit verify")
        or not object_bool(verify_object, "complete", "attrs real edit verify")
    ):
        common_mod.die(1, "attrs real edit verify: expected complete success")
    let verify_selection = object_object(verify_object, "selection", "attrs real edit verify")
    let verify_reasons = object_array(verify_selection, "reason_codes", "attrs real edit verify")
    require_json_array_has_string(verify_reasons, "asset-changed", "attrs real edit verify")
    let verify_test = stage_by_name(verify_object, "test", "attrs real edit verify")
    require_test_counters(verify_test, "attrs real edit verify", 1, 1, 1)


function exercise_verify_invocation_cwd(root: str, self_bin: str) -> void:
    var repo_dir = path_ops.join(root, "cwdrepo")
    defer: repo_dir.release()
    var repo = string.String.from_str(repo_dir.as_str())
    defer: repo.release()
    var app_dir = path_ops.join(repo.as_str(), "app")
    defer: app_dir.release()
    var app = string.String.from_str(app_dir.as_str())
    defer: app.release()
    write_repo_file(
        app.as_str(), "package.toml",
        "[package]\nname = \"cwdapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    write_repo_file(
        app.as_str(), "src/main.mt",
        "import std.libc as libc\n\n\nfunction main() -> int:\n    let _ = libc.abs_int(-1)\n    return 0\n",
    )
    write_repo_file(app.as_str(), "data.txt", "value\n")
    write_repo_file(
        app.as_str(), "tests/unit_test.mt",
        "import std.fs as fs\n\n\n@[test]\nfunction test_cwd_read() -> void:\n    var text = fs.read_text(\"app/data.txt\") else as failure:\n        expect(false, failure.message.as_str())\n        failure.release()\n        return\n    defer: text.release()\n    expect_eq(text.as_str(), \"value\\n\")\n",
    )
    let capture = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", "app").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(capture))
    let value = parse_json_capture(ref_of(capture), "invocation cwd verify", 0)
    defer: json.release_value(value)
    let object = require_object(value, "invocation cwd verify")
    if (
        not object_bool(object, "ok", "invocation cwd verify")
        or not object_bool(object, "complete", "invocation cwd verify")
    ):
        common_mod.die(1, "invocation cwd verify: expected complete success")
    let test_stage = stage_by_name(object, "test", "invocation cwd verify")
    require_test_counters(test_stage, "invocation cwd verify", 1, 1, 1)


function write_csource_fixture(pkg: str, include_name: str, flag_json: str) -> void:
    write_repo_file(
        pkg, "package.toml",
        "[package]\nname = \"csourceapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nsources = [\"src/shim.c\"]\ncompiler_flags = " + flag_json + "\n",
    )
    write_repo_file(pkg, "src/main.mt", "function main() -> int:\n    return 0\n")
    write_repo_file(
        pkg, "src/shim.c",
        "#include \"local.h\"\n\nint mt_shim(void) { return local_probe(); }\n",
    )
    write_repo_file(
        pkg, "src/local.h",
        "#include \"" + include_name + "\"\n\nstatic inline int local_probe(void) { return LEAF_VALUE; }\n",
    )
    write_repo_file(
        pkg, "tests/unit_test.mt",
        "@[test]\nfunction test_ok() -> void:\n    expect(true)\n",
    )
    write_repo_file(pkg, "README.md", "unrelated docs\n")


function init_smoke_git(repo: str) -> void:
    run_git(repo, array[str, 2]("init", "-q").as_span())
    run_git(repo, array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo, array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo, array[str, 4]("config", "commit.gpgsign", "false").as_span())
    run_git(repo, array[str, 2]("add", "-A").as_span())
    git_commit(repo)


function require_file_change(
    object: ptr[json.Object],
    label: str,
    path_rel: str,
    expected_status: str,
    expected_category: str,
    require_present: bool,
) -> void:
    let changes = object_array(object, "file_changes", label)
    var found = false
    var index: ptr_uint = 0
    while index < array_len(changes):
        let item = common_mod.json_array_object(changes, index) else:
            index += 1
            continue
        index += 1
        let path_opt = common_mod.json_string_field(item, "path")
        let item_path = path_opt else:
            continue
        if not item_path.equal(path_rel):
            continue
        found = true
        let status_opt = common_mod.json_string_field(item, "status")
        match status_opt:
            Option.some as status:
                if not status.value.equal(expected_status):
                    common_mod.die(1, "file change: wrong status for " + path_rel)
            Option.none:
                common_mod.die(1, "file change: missing status for " + path_rel)
        let cats = object_array(item, "categories", label)
        if expected_category.len > 0:
            if not array_has_string(cats, expected_category):
                common_mod.die(1, "file change: missing category " + expected_category + " for " + path_rel)
        else:
            if array_len(cats) != 0:
                common_mod.die(1, "file change: expected empty categories for " + path_rel)
        return
    if require_present:
        common_mod.die(1, "file change: missing " + path_rel)


function object_has_file_path(object: ptr[json.Object], path_rel: str, label: str) -> bool:
    let changes = object_array(object, "file_changes", label)
    var index: ptr_uint = 0
    while index < array_len(changes):
        let item = common_mod.json_array_object(changes, index) else:
            index += 1
            continue
        index += 1
        let path_opt = common_mod.json_string_field(item, "path")
        let item_path = path_opt else:
            continue
        if item_path.equal(path_rel):
            return true
    return false


function exercise_native_leaf_matrix(root: str, self_bin: str) -> void:
    let leaves = array[str, 5](
        "nested/leaf.h", "nested/leaf.inc", "nested/leaf.inc", "nested/leaf", ".generated/leaf.inc"
    )
    let include_names = array[str, 5](
        "nested/leaf.h", "nested/leaf.inc", "nested/leaf.inc", "nested/leaf", ".generated/leaf.inc"
    )
    let reasons = array[str, 5](
        "native-header-changed", "native-source-changed", "native-source-changed",
        "native-source-changed", "native-source-changed",
    )
    let flag_values = array[str, 5]("[\"-Isrc\"]", "[\"-Isrc\"]", "[]", "[\"-Isrc\"]", "[]")
    var index: ptr_uint = 0
    while index < 5:
        var name = string.String.create()
        if index == 0:
            name.append("native-matrix-h")
        else if index == 1:
            name.append("native-matrix-inc")
        else if index == 2:
            name.append("native-matrix-inc-exec")
        else if index == 3:
            name.append("native-matrix-noext")
        else:
            name.append("native-matrix-hidden")
        var base_dir = path_ops.join(root, name.as_str())
        defer: base_dir.release()
        var base = string.String.from_str(base_dir.as_str())
        defer: base.release()
        let leaf = leaves[index]
        write_csource_fixture(base.as_str(), include_names[index], flag_values[index])
        write_repo_file(base.as_str(), "src/" + leaf, "#define LEAF_VALUE 1\n")
        if index == 2:
            var exec_path = path_ops.join(base.as_str(), "src/" + leaf)
            defer: exec_path.release()
            fs.set_permissions(exec_path.as_str(), 493).expect("native matrix executable leaf")
        init_smoke_git(base.as_str())

        let base_full = run_cli(
            base.as_str(), self_bin,
            array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(base_full))
        let base_value = parse_json_capture(ref_of(base_full), "native matrix baseline", 0)
        defer: json.release_value(base_value)
        let base_object = require_object(base_value, "native matrix baseline")
        if (
            not object_bool(base_object, "ok", "native matrix baseline")
            or not object_bool(base_object, "complete", "native matrix baseline")
        ):
            common_mod.die(1, "native matrix baseline: expected complete full pass")
        let base_test = stage_by_name(base_object, "test", "native matrix baseline")
        require_test_counters(base_test, "native matrix baseline", 1, 1, 1)

        let modes = array[str, 3]("impact", "changed", "full")
        var mi: ptr_uint = 0
        while mi < 3:
            var copy_name = string.String.from_str(name.as_str())
            defer: copy_name.release()
            copy_name.push_byte('-')
            copy_name.append(modes[mi])
            var copy_dir = path_ops.join(root, copy_name.as_str())
            defer: copy_dir.release()
            var copy = string.String.from_str(copy_dir.as_str())
            defer: copy.release()
            fs.copy_entry(base.as_str(), copy.as_str()).expect("copy native fixture")
            write_repo_file(
                copy.as_str(), "src/" + leaf,
                "#error MT_REVIEW_LEAF_CHANGED\n#define LEAF_VALUE 2\n",
            )
            if modes[mi].equal("impact"):
                let capture = run_cli(
                    copy.as_str(), self_bin,
                    array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
                )
                defer: common_mod.release_capture_result(ref_of(capture))
                let value = parse_json_capture(ref_of(capture), "native leaf impact", 0)
                defer: json.release_value(value)
                let object = require_object(value, "native leaf impact")
                if object_bool(object, "complete", "native leaf impact"):
                    common_mod.die(1, "native leaf impact: expected incomplete coverage")
                let selection = object_object(object, "selection", "native leaf impact")
                if not object_bool(selection, "fallback_required", "native leaf impact"):
                    common_mod.die(1, "native leaf impact: expected fallback")
                let reason_codes = object_array(selection, "reason_codes", "native leaf impact")
                require_json_array_has_string(reason_codes, reasons[index], "native leaf impact")
                require_file_change(
                    object, "native leaf impact", "src/" + leaf, "modified", "native-source", true,
                )
            else:
                var verify_args = vec.Vec[string.String].create()
                defer: common_mod.release_arg_strings(ref_of(verify_args))
                common_mod.push_arg(ref_of(verify_args), "verify")
                if modes[mi].equal("changed"):
                    common_mod.push_arg(ref_of(verify_args), "--changed")
                    common_mod.push_arg(ref_of(verify_args), "--since")
                    common_mod.push_arg(ref_of(verify_args), "HEAD")
                else:
                    common_mod.push_arg(ref_of(verify_args), "--full")
                common_mod.push_arg(ref_of(verify_args), "--format")
                common_mod.push_arg(ref_of(verify_args), "json")
                common_mod.push_arg(ref_of(verify_args), "--")
                common_mod.push_arg(ref_of(verify_args), ".")
                var verify_views = vec.Vec[str].create()
                defer: verify_views.release()
                var vvi: ptr_uint = 0
                while vvi < verify_args.len():
                    let vv_item = verify_args.get(vvi) else:
                        break
                    verify_views.push(unsafe: read(vv_item).as_str())
                    vvi += 1
                let capture = run_cli(copy.as_str(), self_bin, verify_views.as_span())
                defer: common_mod.release_capture_result(ref_of(capture))
                let value = parse_json_capture(ref_of(capture), "native leaf verify", 1)
                defer: json.release_value(value)
                let object = require_object(value, "native leaf verify")
                if (
                    object_bool(object, "ok", "native leaf verify")
                    or object_bool(object, "complete", "native leaf verify")
                ):
                    common_mod.die(1, "native leaf verify: false success")
                if modes[mi].equal("changed"):
                    let selection = object_object(object, "selection", "native leaf verify")
                    let reason_codes = object_array(selection, "reason_codes", "native leaf verify")
                    require_json_array_has_string(reason_codes, reasons[index], "native leaf verify")
                let build_stage = stage_by_name(object, "build", "native leaf verify")
                var build_status = object_string(build_stage, "status", "native leaf verify")
                defer: build_status.release()
                if not build_status.as_str().equal("failed"):
                    common_mod.die(1, "native leaf verify: expected failed build")
                let test_stage = stage_by_name(object, "test", "native leaf verify")
                var test_status = object_string(test_stage, "status", "native leaf verify")
                defer: test_status.release()
                if not test_status.as_str().equal("blocked"):
                    common_mod.die(1, "native leaf verify: expected blocked test")
            mi += 1
        name.release()
        index += 1

    var value_dir = path_ops.join(root, "native-value")
    defer: value_dir.release()
    var value_repo = string.String.from_str(value_dir.as_str())
    defer: value_repo.release()
    write_csource_fixture(value_repo.as_str(), "nested/leaf", "[\"-Isrc\"]")
    write_repo_file(value_repo.as_str(), "src/nested/leaf", "#define LEAF_VALUE 1\n")
    init_smoke_git(value_repo.as_str())
    write_repo_file(value_repo.as_str(), "src/nested/leaf", "#define LEAF_VALUE 2\n")
    let value_capture = run_cli(
        value_repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(value_capture))
    let value_json = parse_json_capture(ref_of(value_capture), "native value verify", 0)
    defer: json.release_value(value_json)
    let value_object = require_object(value_json, "native value verify")
    if (
        not object_bool(value_object, "ok", "native value verify")
        or not object_bool(value_object, "complete", "native value verify")
    ):
        common_mod.die(1, "native value verify: expected success")
    let value_selection = object_object(value_object, "selection", "native value verify")
    let value_reasons = object_array(value_selection, "reason_codes", "native value verify")
    require_json_array_has_string(value_reasons, "native-source-changed", "native value verify")
    let value_build = stage_by_name(value_object, "build", "native value verify")
    if not object_bool(value_build, "required", "native value verify"):
        common_mod.die(1, "native value verify: build must be required")
    let value_test = stage_by_name(value_object, "test", "native value verify")
    if not object_bool(value_test, "required", "native value verify"):
        common_mod.die(1, "native value verify: test must be required")
    require_test_counters(value_test, "native value verify", 1, 1, 1)

    var hidden_value_dir = path_ops.join(root, "native-value-hidden")
    defer: hidden_value_dir.release()
    var hidden_value_repo = string.String.from_str(hidden_value_dir.as_str())
    defer: hidden_value_repo.release()
    write_csource_fixture(hidden_value_repo.as_str(), ".generated/leaf.inc", "[]")
    write_repo_file(hidden_value_repo.as_str(), "src/.generated/leaf.inc", "#define LEAF_VALUE 1\n")
    init_smoke_git(hidden_value_repo.as_str())
    write_repo_file(hidden_value_repo.as_str(), "src/.generated/leaf.inc", "#define LEAF_VALUE 2\n")
    let hidden_value_capture = run_cli(
        hidden_value_repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(hidden_value_capture))
    let hidden_value_json = parse_json_capture(ref_of(hidden_value_capture), "native hidden value verify", 0)
    defer: json.release_value(hidden_value_json)
    let hidden_value_object = require_object(hidden_value_json, "native hidden value verify")
    if (
        not object_bool(hidden_value_object, "ok", "native hidden value verify")
        or not object_bool(hidden_value_object, "complete", "native hidden value verify")
    ):
        common_mod.die(1, "native hidden value verify: expected success")
    let hidden_value_selection = object_object(hidden_value_object, "selection", "native hidden value verify")
    let hidden_value_reasons = object_array(hidden_value_selection, "reason_codes", "native hidden value verify")
    require_json_array_has_string(hidden_value_reasons, "native-source-changed", "native hidden value verify")
    let hidden_value_build = stage_by_name(hidden_value_object, "build", "native hidden value verify")
    if not object_bool(hidden_value_build, "required", "native hidden value verify"):
        common_mod.die(1, "native hidden value verify: build must be required")
    let hidden_value_test = stage_by_name(hidden_value_object, "test", "native hidden value verify")
    if not object_bool(hidden_value_test, "required", "native hidden value verify"):
        common_mod.die(1, "native hidden value verify: test must be required")
    require_test_counters(hidden_value_test, "native hidden value verify", 1, 1, 1)


function barrier_cc_child(
    pkg: str,
    self_bin: str,
    markers: str,
    extra_args: span[str],
) -> process_mod.ChildProcess:
    fs.create_directories(markers).expect("barrier markers")
    let real_cc = if fs.is_file("/usr/bin/cc"): "/usr/bin/cc" else: "/usr/bin/gcc"
    var script = string.String.from_str("#!/bin/sh\ntouch '")
    defer: script.release()
    script.append(markers)
    script.append("/ready'\nwhile [ ! -f '")
    script.append(markers)
    script.append("/release' ]; do sleep 0.02; done\nexec ")
    script.append(real_cc)
    script.append(" \"$@\"\n")
    var script_path = path_ops.join(markers, "cc.sh")
    defer: script_path.release()
    common_mod.write_text_required(script_path.as_str(), script.as_str())
    fs.set_permissions(script_path.as_str(), 493).expect("barrier cc executable")
    var args = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(args))
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "verify")
    var ai: ptr_uint = 0
    while ai < extra_args.len:
        common_mod.push_arg(ref_of(args), unsafe: read(extra_args.data + ai))
        ai += 1
    common_mod.push_arg(ref_of(args), "--format")
    common_mod.push_arg(ref_of(args), "json")
    common_mod.push_arg(ref_of(args), "--cc")
    common_mod.push_arg(ref_of(args), script_path.as_str())
    common_mod.push_arg(ref_of(args), ".")
    var views = vec.Vec[str].create()
    defer: views.release()
    var vi: ptr_uint = 0
    while vi < args.len():
        let item = args.get(vi) else:
            break
        views.push(unsafe: read(item).as_str())
        vi += 1
    let spawned = process_mod.spawn_in(views.as_span(), pkg)
    match spawned:
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            error.message.release()
            common_mod.die(1, "barrier verify: spawn failed")
            return zero[process_mod.ChildProcess]


function require_stale_capture(capture: ref[process_mod.CaptureResult], label: str) -> void:
    let value = parse_json_capture(ref_of(capture), label, 1)
    defer: json.release_value(value)
    let object = require_object(value, label)
    if object_bool(object, "ok", label) or object_bool(object, "complete", label):
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": certified stale verification", "")).as_str())
    let diagnostics = object_array(object, "diagnostics", label)
    if not array_has_string_field(diagnostics, "code", "verify/stale-snapshot"):
        common_mod.die(
            1, common_mod.build_message(array[str, 3](label, ": missing stale-snapshot diagnostic", "")).as_str()
        )


function exercise_native_sync_and_controls(root: str, self_bin: str) -> void:
    var out_dir = path_ops.join(root, "native-sync-out")
    defer: out_dir.release()
    var out_pkg = string.String.from_str(out_dir.as_str())
    defer: out_pkg.release()
    write_csource_fixture(out_pkg.as_str(), "out/generated.h", "[\"-Isrc\"]")
    write_repo_file(out_pkg.as_str(), "src/out/generated.h", "#define LEAF_VALUE 1\n")
    init_smoke_git(out_pkg.as_str())
    var markers_dir = path_ops.join(root, "native-out-markers")
    defer: markers_dir.release()
    var markers = string.String.from_str(markers_dir.as_str())
    defer: markers.release()
    var child = barrier_cc_child(out_pkg.as_str(), self_bin, markers.as_str(), array[str, 1]("--full").as_span())
    var ready = path_ops.join(markers.as_str(), "ready")
    defer: ready.release()
    if not wait_for_path(ready.as_str(), 15000.0):
        common_mod.die(1, "native out sync: verifier did not reach cc handshake")
    write_repo_file(out_pkg.as_str(), "src/out/generated.h", "#define LEAF_VALUE 2\n")
    var out_release = path_ops.join(markers.as_str(), "release")
    defer: out_release.release()
    common_mod.write_text_required(out_release.as_str(), "go\n")
    let capture = collect_child(ref_of(child), 60000.0, "native out sync")
    defer: common_mod.release_capture_result(ref_of(capture))
    require_stale_capture(ref_of(capture), "native out sync")
    run_git(out_pkg.as_str(), array[str, 4]("checkout", "HEAD", "--", "src/out/generated.h").as_span())
    let cleaned = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(cleaned))
    let clean_value = parse_json_capture(ref_of(cleaned), "native out restored verify", 0)
    defer: json.release_value(clean_value)
    require_clean_skip(require_object(clean_value, "native out restored verify"), "native out restored verify")

    remove_repo_file(out_pkg.as_str(), "src/out/generated.h")
    let deleted_impact = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(deleted_impact))
    let deleted_value = parse_json_capture(ref_of(deleted_impact), "native out delete impact", 0)
    defer: json.release_value(deleted_value)
    let deleted_object = require_object(deleted_value, "native out delete impact")
    require_file_change(
        deleted_object, "native out delete impact", "src/out/generated.h", "deleted", "native-source", true,
    )
    let deleted_verify = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(deleted_verify))
    let deleted_json = parse_json_capture(ref_of(deleted_verify), "native out delete verify", 1)
    defer: json.release_value(deleted_json)
    let deleted_build = stage_by_name(
        require_object(deleted_json, "native out delete verify"), "build", "native out delete verify"
    )
    var deleted_status = object_string(deleted_build, "status", "native out delete verify")
    defer: deleted_status.release()
    if not deleted_status.as_str().equal("failed"):
        common_mod.die(1, "native out delete verify: expected failed build")
    run_git(out_pkg.as_str(), array[str, 4]("checkout", "HEAD", "--", "src/out/generated.h").as_span())

    write_repo_file(out_pkg.as_str(), "README.md", "unrelated changed docs\n")
    let readme_impact = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(readme_impact))
    let readme_value = parse_json_capture(ref_of(readme_impact), "native README impact", 0)
    defer: json.release_value(readme_value)
    let readme_object = require_object(readme_value, "native README impact")
    if object_bool(readme_object, "complete", "native README impact") == false:
        common_mod.die(1, "native README impact: expected complete")
    let readme_selection = object_object(readme_object, "selection", "native README impact")
    if object_bool(readme_selection, "fallback_required", "native README impact"):
        common_mod.die(1, "native README impact: README must not require fallback")
    require_file_change(readme_object, "native README impact", "README.md", "modified", "", false)
    let readme_verify = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(readme_verify))
    let readme_json = parse_json_capture(ref_of(readme_verify), "native README verify", 0)
    defer: json.release_value(readme_json)
    require_clean_skip(require_object(readme_json, "native README verify"), "native README verify")
    run_git(out_pkg.as_str(), array[str, 4]("checkout", "HEAD", "--", "README.md").as_span())

    var out_bin = path_ops.join(out_pkg.as_str(), "appgame")
    defer: out_bin.release()
    let build_capture = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 5]("build", ".", "--no-cache", "-o", out_bin.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(build_capture))
    require_rc(ref_of(build_capture), "native compiler output build", 0)
    let output_impact = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 7]("impact", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(output_impact))
    let output_value = parse_json_capture(ref_of(output_impact), "native compiler output impact", 0)
    defer: json.release_value(output_value)
    let output_object = require_object(output_value, "native compiler output impact")
    let output_selection = object_object(output_object, "selection", "native compiler output impact")
    if object_bool(output_selection, "fallback_required", "native compiler output impact"):
        common_mod.die(1, "native compiler output impact: outputs must not require fallback")
    require_file_change(output_object, "native compiler output impact", "appgame", "added", "", false)
    require_file_change(output_object, "native compiler output impact", "appgame.mtdbg.json", "added", "", false)
    let output_verify = run_cli(
        out_pkg.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(output_verify))
    let output_json = parse_json_capture(ref_of(output_verify), "native compiler output verify", 0)
    defer: json.release_value(output_json)
    require_clean_skip(require_object(output_json, "native compiler output verify"), "native compiler output verify")
    fs.remove(out_bin.as_str()).expect("remove built app")
    var sidecar = path_ops.join(out_pkg.as_str(), "appgame.mtdbg.json")
    defer: sidecar.release()
    match fs.remove(sidecar.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()

    var sib_root_dir = path_ops.join(root, "native-sync-sibling")
    defer: sib_root_dir.release()
    var sib_root = string.String.from_str(sib_root_dir.as_str())
    defer: sib_root.release()
    var sib_app_dir = path_ops.join(sib_root.as_str(), "app")
    defer: sib_app_dir.release()
    var sib_app = string.String.from_str(sib_app_dir.as_str())
    defer: sib_app.release()
    write_csource_fixture(sib_app.as_str(), "sibling", "[\"-Isrc\", \"-I../include\"]")
    write_repo_file(sib_root.as_str(), "include/sibling", "#define LEAF_VALUE 1\n")
    init_smoke_git(sib_root.as_str())
    var sib_markers_dir = path_ops.join(root, "native-sibling-markers")
    defer: sib_markers_dir.release()
    var sib_markers = string.String.from_str(sib_markers_dir.as_str())
    defer: sib_markers.release()
    var sib_child = barrier_cc_child(
        sib_app.as_str(), self_bin, sib_markers.as_str(), array[str, 1]("--full").as_span()
    )
    var sib_ready = path_ops.join(sib_markers.as_str(), "ready")
    defer: sib_ready.release()
    if not wait_for_path(sib_ready.as_str(), 15000.0):
        common_mod.die(1, "native sibling sync: verifier did not reach cc handshake")
    write_repo_file(sib_root.as_str(), "include/sibling", "#define LEAF_VALUE 2\n")
    var sib_release = path_ops.join(sib_markers.as_str(), "release")
    defer: sib_release.release()
    common_mod.write_text_required(sib_release.as_str(), "go\n")
    let sib_capture = collect_child(ref_of(sib_child), 60000.0, "native sibling sync")
    defer: common_mod.release_capture_result(ref_of(sib_capture))
    require_stale_capture(ref_of(sib_capture), "native sibling sync")
    run_git(sib_root.as_str(), array[str, 4]("checkout", "HEAD", "--", "include/sibling").as_span())
    let sib_clean = run_cli(
        sib_app.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(sib_clean))
    let sib_value = parse_json_capture(ref_of(sib_clean), "native sibling restored verify", 0)
    defer: json.release_value(sib_value)
    require_clean_skip(require_object(sib_value, "native sibling restored verify"), "native sibling restored verify")

    var hidden_sync_dir = path_ops.join(root, "native-sync-hidden")
    defer: hidden_sync_dir.release()
    var hidden_sync = string.String.from_str(hidden_sync_dir.as_str())
    defer: hidden_sync.release()
    write_csource_fixture(hidden_sync.as_str(), ".generated/leaf.inc", "[]")
    write_repo_file(hidden_sync.as_str(), "src/.generated/leaf.inc", "#define LEAF_VALUE 1\n")
    init_smoke_git(hidden_sync.as_str())
    var hidden_markers_path = path_ops.join(root, "native-hidden-markers")
    defer: hidden_markers_path.release()
    var hidden_child = barrier_cc_child(
        hidden_sync.as_str(), self_bin, hidden_markers_path.as_str(), array[str, 1]("--full").as_span()
    )
    var hidden_ready = path_ops.join(hidden_markers_path.as_str(), "ready")
    defer: hidden_ready.release()
    if not wait_for_path(hidden_ready.as_str(), 15000.0):
        common_mod.die(1, "native hidden sync: verifier did not reach cc handshake")
    write_repo_file(hidden_sync.as_str(), "src/.generated/leaf.inc", "#define LEAF_VALUE 2\n")
    var hidden_release = path_ops.join(hidden_markers_path.as_str(), "release")
    defer: hidden_release.release()
    common_mod.write_text_required(hidden_release.as_str(), "go\n")
    let hidden_capture = collect_child(ref_of(hidden_child), 60000.0, "native hidden sync")
    defer: common_mod.release_capture_result(ref_of(hidden_capture))
    require_stale_capture(ref_of(hidden_capture), "native hidden sync")
    run_git(hidden_sync.as_str(), array[str, 4]("checkout", "HEAD", "--", "src/.generated/leaf.inc").as_span())
    let hidden_clean = run_cli(
        hidden_sync.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(hidden_clean))
    let hidden_clean_value = parse_json_capture(ref_of(hidden_clean), "native hidden restored verify", 0)
    defer: json.release_value(hidden_clean_value)
    require_clean_skip(
        require_object(hidden_clean_value, "native hidden restored verify"), "native hidden restored verify"
    )


function exercise_selective_test_execution(root: str, self_bin: str) -> void:
    var repo_dir = path_ops.join(root, "selective-tests")
    defer: repo_dir.release()
    var repo = string.String.from_str(repo_dir.as_str())
    defer: repo.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"selectapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    write_repo_file(
        repo.as_str(), "src/main.mt",
        "import alpha\nimport beta\n\n\nfunction main() -> int:\n    return alpha.value() + beta.value()\n",
    )
    write_repo_file(repo.as_str(), "src/alpha.mt", "public function value() -> int:\n    return 1\n")
    write_repo_file(repo.as_str(), "src/beta.mt", "public function value() -> int:\n    return 2\n")
    write_repo_file(
        repo.as_str(), "tests/alpha_test.mt",
        "import alpha\n\n\n@[test]\nfunction test_alpha_value() -> void:\n    expect_eq(alpha.value(), 1)\n",
    )
    write_repo_file(
        repo.as_str(), "tests/beta_test.mt",
        "import beta\n\n\n@[test]\nfunction test_beta_value() -> void:\n    expect_eq(beta.value(), 2)\n",
    )
    init_smoke_git(repo.as_str())

    let baseline = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(baseline))
    let baseline_value = parse_json_capture(ref_of(baseline), "selective baseline full", 0)
    defer: json.release_value(baseline_value)
    let baseline_object = require_object(baseline_value, "selective baseline full")
    if (
        not object_bool(baseline_object, "ok", "selective baseline full")
        or not object_bool(baseline_object, "complete", "selective baseline full")
    ):
        common_mod.die(1, "selective baseline full: expected complete success")
    let baseline_test = stage_by_name(baseline_object, "test", "selective baseline full")
    require_test_counters(baseline_test, "selective baseline full", 2, 2, 2)
    let baseline_counters = object_object(baseline_test, "tests", "selective baseline full")
    if (
        object_int(baseline_counters, "discovered", "selective baseline full") != 2
        or object_int(baseline_counters, "failed", "selective baseline full") != 0
    ):
        common_mod.die(1, "selective baseline full: wrong discovered/failed counters")

    let clean_capture = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(clean_capture))
    let clean_value = parse_json_capture(ref_of(clean_capture), "selective clean skip", 0)
    defer: json.release_value(clean_value)
    require_clean_skip(require_object(clean_value, "selective clean skip"), "selective clean skip")

    write_repo_file(repo.as_str(), "src/beta.mt", "public function value() -> int:\n    return 3\n")
    let beta_changed = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(beta_changed))
    let beta_value = parse_json_capture(ref_of(beta_changed), "selective beta changed failure", 1)
    defer: json.release_value(beta_value)
    let beta_object = require_object(beta_value, "selective beta changed failure")
    let beta_selection = object_object(beta_object, "selection", "selective beta changed failure")
    if (
        object_bool(beta_selection, "fallback_required", "selective beta changed failure")
        or not object_bool(beta_selection, "has_changes", "selective beta changed failure")
        or object_number_int(beta_selection, "selected_test_files", "selective beta changed failure") != 1
        or object_number_int(beta_selection, "full_test_files", "selective beta changed failure") != 2
    ):
        common_mod.die(1, "selective beta changed failure: expected one selected of two runners")
    let beta_affected = object_array(beta_selection, "affected_files", "selective beta changed failure")
    if (
        not array_has_string(beta_affected, "tests/beta_test.mt")
        or array_has_string(beta_affected, "tests/alpha_test.mt")
    ):
        common_mod.die(1, "selective beta changed failure: wrong affected runner")
    let beta_test = stage_by_name(beta_object, "test", "selective beta changed failure")
    require_test_counters(beta_test, "selective beta changed failure", 1, 1, 0)
    let beta_counters = object_object(beta_test, "tests", "selective beta changed failure")
    if (
        object_int(beta_counters, "discovered", "selective beta changed failure") != 2
        or object_int(beta_counters, "selected", "selective beta changed failure") != 1
        or object_int(beta_counters, "failed", "selective beta changed failure") != 1
    ):
        common_mod.die(1, "selective beta changed failure: wrong execution counters")

    let beta_full = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(beta_full))
    let beta_full_value = parse_json_capture(ref_of(beta_full), "selective beta full failure", 1)
    defer: json.release_value(beta_full_value)
    let beta_full_test = stage_by_name(
        require_object(beta_full_value, "selective beta full failure"), "test", "selective beta full failure"
    )
    require_test_counters(beta_full_test, "selective beta full failure", 2, 2, 1)
    let beta_full_counters = object_object(beta_full_test, "tests", "selective beta full failure")
    if object_int(beta_full_counters, "failed", "selective beta full failure") != 1:
        common_mod.die(1, "selective beta full failure: wrong failed counter")
    run_git(repo.as_str(), array[str, 4]("checkout", "HEAD", "--", "src/beta.mt").as_span())

    write_repo_file(repo.as_str(), "src/alpha.mt", "public function value() -> int:\n    return 4\n")
    let alpha_changed = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(alpha_changed))
    let alpha_value = parse_json_capture(ref_of(alpha_changed), "selective alpha changed failure", 1)
    defer: json.release_value(alpha_value)
    let alpha_object = require_object(alpha_value, "selective alpha changed failure")
    let alpha_selection = object_object(alpha_object, "selection", "selective alpha changed failure")
    if (
        object_bool(alpha_selection, "fallback_required", "selective alpha changed failure")
        or object_number_int(alpha_selection, "selected_test_files", "selective alpha changed failure") != 1
        or object_number_int(alpha_selection, "full_test_files", "selective alpha changed failure") != 2
    ):
        common_mod.die(1, "selective alpha changed failure: expected one selected of two runners")
    let alpha_affected = object_array(alpha_selection, "affected_files", "selective alpha changed failure")
    if (
        not array_has_string(alpha_affected, "tests/alpha_test.mt")
        or array_has_string(alpha_affected, "tests/beta_test.mt")
    ):
        common_mod.die(1, "selective alpha changed failure: wrong affected runner")
    let alpha_test = stage_by_name(alpha_object, "test", "selective alpha changed failure")
    require_test_counters(alpha_test, "selective alpha changed failure", 1, 1, 0)
    let alpha_counters = object_object(alpha_test, "tests", "selective alpha changed failure")
    if object_int(alpha_counters, "failed", "selective alpha changed failure") != 1:
        common_mod.die(1, "selective alpha changed failure: wrong failed counter")

    let alpha_full = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(alpha_full))
    let alpha_full_value = parse_json_capture(ref_of(alpha_full), "selective alpha full failure", 1)
    defer: json.release_value(alpha_full_value)
    let alpha_full_test = stage_by_name(
        require_object(alpha_full_value, "selective alpha full failure"), "test", "selective alpha full failure"
    )
    require_test_counters(alpha_full_test, "selective alpha full failure", 2, 2, 1)
    run_git(repo.as_str(), array[str, 4]("checkout", "HEAD", "--", "src/alpha.mt").as_span())

    write_repo_file(repo.as_str(), "src/alpha.mt", "public function value() -> int:\n    return 1 + 0\n")
    let pass_changed = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(pass_changed))
    let pass_value = parse_json_capture(ref_of(pass_changed), "selective passing changed", 0)
    defer: json.release_value(pass_value)
    let pass_object = require_object(pass_value, "selective passing changed")
    if (
        not object_bool(pass_object, "ok", "selective passing changed")
        or not object_bool(pass_object, "complete", "selective passing changed")
    ):
        common_mod.die(1, "selective passing changed: expected complete success")
    let pass_selection = object_object(pass_object, "selection", "selective passing changed")
    if (
        object_bool(pass_selection, "fallback_required", "selective passing changed")
        or object_number_int(pass_selection, "selected_test_files", "selective passing changed") != 1
        or object_number_int(pass_selection, "full_test_files", "selective passing changed") != 2
    ):
        common_mod.die(1, "selective passing changed: expected one selected of two runners")
    let pass_test = stage_by_name(pass_object, "test", "selective passing changed")
    require_test_counters(pass_test, "selective passing changed", 1, 1, 1)
    let pass_full = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(pass_full))
    let pass_full_value = parse_json_capture(ref_of(pass_full), "selective passing full", 0)
    defer: json.release_value(pass_full_value)
    let pass_full_test = stage_by_name(
        require_object(pass_full_value, "selective passing full"), "test", "selective passing full"
    )
    require_test_counters(pass_full_test, "selective passing full", 2, 2, 2)
    run_git(repo.as_str(), array[str, 4]("checkout", "HEAD", "--", "src/alpha.mt").as_span())

    write_repo_file(
        repo.as_str(), "src/alpha.mt",
        "function helper() -> int:\n    return 1\n\n\nfunction invoke(callback: fn() -> int) -> int:\n    return callback()\n\n\npublic function value() -> int:\n    return invoke(helper)\n",
    )
    let ambiguous = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ambiguous))
    let ambiguous_value = parse_json_capture(ref_of(ambiguous), "selective ambiguous call fallback", 0)
    defer: json.release_value(ambiguous_value)
    let ambiguous_object = require_object(ambiguous_value, "selective ambiguous call fallback")
    let ambiguous_selection = object_object(ambiguous_object, "selection", "selective ambiguous call fallback")
    let ambiguous_reasons = object_array(ambiguous_selection, "reason_codes", "selective ambiguous call fallback")
    if (
        object_bool(ambiguous_selection, "fallback_required", "selective ambiguous call fallback")
        or array_has_string(ambiguous_reasons, "unresolved-call-edges")
        or object_number_int(ambiguous_selection, "selected_test_files", "selective ambiguous call fallback") != 1
        or object_number_int(ambiguous_selection, "full_test_files", "selective ambiguous call fallback") != 2
    ):
        common_mod.die(1, "selective ambiguous call fallback: expected resolved callback selection")
    let ambiguous_test = stage_by_name(ambiguous_object, "test", "selective ambiguous call fallback")
    require_test_counters(ambiguous_test, "selective ambiguous call fallback", 1, 1, 1)


function json_first_diag_code(value: json.Value, label: str) -> string.String:
    let object = require_object(value, label)
    let diags = object_array(object, "diagnostics", label)
    if array_len(diags) == 0:
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": missing diagnostic", "")).as_str())
    let first = common_mod.json_array_object(diags, 0) else:
        common_mod.die(1, common_mod.build_message(array[str, 3](label, ": missing first diagnostic", "")).as_str())
        return string.String.create()
    return object_string(first, "code", label)


function exercise_repair_workflow(root: str, self_bin: str) -> void:
    let before = "public function score() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points\n"
    let expected = "public function score() -> int:\n    # Điểm thưởng 🍵\n    let points = 7\n    return points\n"
    var repo_dir = path_ops.join(root, "repair-workflow")
    defer: repo_dir.release()
    var repo = string.String.from_str(repo_dir.as_str())
    defer: repo.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"scorelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(repo.as_str(), "src/score.mt", before)
    write_repo_file(
        repo.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 7)\n",
    )
    var score_abs = path_ops.join(repo.as_str(), "src/score.mt")
    defer: score_abs.release()
    fs.set_permissions(score_abs.as_str(), 416).expect("repair fixture mode")
    init_smoke_git(repo.as_str())

    # Preview twice: identical deterministic JSON, exact token range, no writes.
    let preview1 = run_cli(
        repo.as_str(), self_bin,
        array[str, 4]("repair", "src/score.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(preview1))
    let preview1_value = parse_json_capture(ref_of(preview1), "repair preview 1", 0)
    defer: json.release_value(preview1_value)
    let preview1_object = require_object(preview1_value, "repair preview 1")
    if (
        not object_bool(preview1_object, "ok", "repair preview 1")
        or not object_bool(preview1_object, "complete", "repair preview 1")
    ):
        common_mod.die(1, "repair preview 1: expected ok/complete true")
    var preview1_text = string.String.from_str(preview1.stdout.as_str())
    defer: preview1_text.release()
    if preview1_text.as_str().contains_substring(repo.as_str()):
        common_mod.die(1, "repair preview: absolute host path leaked in JSON")
    var mode = object_string(preview1_object, "mode", "repair preview 1")
    defer: mode.release()
    var status = object_string(preview1_object, "status", "repair preview 1")
    defer: status.release()
    if not mode.as_str().equal("preview") or not status.as_str().equal("change-proposed"):
        common_mod.die(1, "repair preview 1: expected preview change-proposed")
    var rule = object_string(preview1_object, "rule", "repair preview 1")
    defer: rule.release()
    var applicability = object_string(preview1_object, "applicability", "repair preview 1")
    defer: applicability.release()
    if not rule.as_str().equal("prefer-let") or not applicability.as_str().equal("safe"):
        common_mod.die(1, "repair preview 1: wrong rule/applicability")
    var path_text = object_string(preview1_object, "path", "repair preview 1")
    defer: path_text.release()
    if not path_text.as_str().equal("src/score.mt"):
        common_mod.die(1, "repair preview 1: expected project-relative path")
    var original_sha = object_string(preview1_object, "original_sha256", "repair preview 1")
    defer: original_sha.release()
    var before_sha = common_mod.sha256_text(before)
    defer: before_sha.release()
    if not original_sha.as_str().equal(before_sha.as_str()):
        common_mod.die(1, "repair preview 1: original SHA-256 mismatch")
    let target_obj = object_object(preview1_object, "target", "repair preview 1")
    var target_name = object_string(target_obj, "name", "repair preview 1")
    defer: target_name.release()
    var target_path = object_string(target_obj, "path", "repair preview 1")
    defer: target_path.release()
    if (
        not target_name.as_str().equal("points")
        or not target_path.as_str().equal("src/score.mt")
        or object_number_int(target_obj, "line", "repair preview 1") != 3
        or object_number_int(target_obj, "column", "repair preview 1") != 9
    ):
        common_mod.die(1, "repair preview 1: target identity mismatch")
    let range_obj = object_object(preview1_object, "range", "repair preview 1")
    if (
        object_number_int(range_obj, "start_byte", "repair preview 1") != 65
        or object_number_int(range_obj, "end_byte", "repair preview 1") != 68
    ):
        common_mod.die(1, "repair preview 1: expected byte range [65,68)")
    var expected_text = object_string(preview1_object, "expected", "repair preview 1")
    defer: expected_text.release()
    var replacement_text = object_string(preview1_object, "replacement", "repair preview 1")
    defer: replacement_text.release()
    if not expected_text.as_str().equal("var") or not replacement_text.as_str().equal("let"):
        common_mod.die(1, "repair preview 1: expected var -> let")
    var diff_text = object_string(preview1_object, "diff", "repair preview 1")
    defer: diff_text.release()
    if (
        not diff_text.as_str().contains_substring("--- a/src/score.mt")
        or not diff_text.as_str().contains_substring("-    var points = 7")
        or not diff_text.as_str().contains_substring("+    let points = 7")
    ):
        common_mod.die(1, "repair preview 1: missing reviewable diff")
    var plan_id = object_string(preview1_object, "plan_id", "repair preview 1")
    defer: plan_id.release()
    if plan_id.as_str().len != 64:
        common_mod.die(1, "repair preview 1: expected 64-char plan id")
    let validation_obj = object_object(preview1_object, "validation", "repair preview 1")
    if (
        not object_bool(validation_obj, "performed", "repair preview 1")
        or object_bool(validation_obj, "tests_run", "repair preview 1")
        or not object_string(validation_obj, "syntax", "repair preview 1").as_str().equal("passed")
    ):
        common_mod.die(1, "repair preview 1: unexpected validation coverage")

    let preview2 = run_cli(
        repo.as_str(), self_bin,
        array[str, 4]("repair", "src/score.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(preview2))
    let preview2_value = parse_json_capture(ref_of(preview2), "repair preview 2", 0)
    defer: json.release_value(preview2_value)
    if not preview1.stdout.as_str().equal(preview2.stdout.as_str()):
        common_mod.die(1, "repair preview: repeated output is not byte-identical")
    var current_before = common_mod.read_text_required(score_abs.as_str())
    defer: current_before.release()
    if not current_before.as_str().equal(before):
        common_mod.die(1, "repair preview: read-only preview changed the source")

    # Existing lint --fix on an independent copy produces the same bytes.
    var lint_copy_path = path_ops.join(root, "repair-lint-copy.mt")
    defer: lint_copy_path.release()
    common_mod.write_text_required(lint_copy_path.as_str(), before)
    let lint_fix = run_cli(
        root, self_bin,
        array[str, 5]("lint", "--select", "prefer-let", "--fix", lint_copy_path.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(lint_fix))
    require_rc(ref_of(lint_fix), "repair lint-fix comparison", 0)
    var lint_fixed = common_mod.read_text_required(lint_copy_path.as_str())
    defer: lint_fixed.release()
    if not lint_fixed.as_str().equal(expected):
        common_mod.die(1, "repair: existing lint --fix bytes differ from expected.mt")

    # Human preview output (separate package to keep this package's scope stable).
    var human_dir = path_ops.join(root, "repair-human")
    defer: human_dir.release()
    var human_repo = string.String.from_str(human_dir.as_str())
    defer: human_repo.release()
    write_repo_file(
        human_repo.as_str(), "package.toml",
        "[package]\nname = \"human\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        human_repo.as_str(), "src/human.mt",
        "public function human() -> int:\n    var value = 1\n    return value\n",
    )
    let human_preview = run_cli(
        human_repo.as_str(), self_bin,
        array[str, 2]("repair", "src/human.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(human_preview))
    require_rc(ref_of(human_preview), "repair human preview", 0)
    if (
        not human_preview.stdout.as_str().contains_substring("prefer-let src/human.mt:")
        or not human_preview.stdout.as_str().contains_substring("--- a/src/human.mt")
    ):
        common_mod.die(1, "repair human preview: missing plan or diff")

    # Apply only the selected var token.
    let apply = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/score.mt", "--format", "json", "--apply", plan_id.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(apply))
    let apply_value = parse_json_capture(ref_of(apply), "repair apply", 0)
    defer: json.release_value(apply_value)
    let apply_object = require_object(apply_value, "repair apply")
    var apply_status = object_string(apply_object, "status", "repair apply")
    defer: apply_status.release()
    if (
        not object_bool(apply_object, "ok", "repair apply")
        or not object_bool(apply_object, "applied", "repair apply")
        or not apply_status.as_str().equal("applied")
    ):
        common_mod.die(1, "repair apply: expected applied ok")
    var new_sha = object_string(apply_object, "new_sha256", "repair apply")
    defer: new_sha.release()
    var expected_sha = common_mod.sha256_text(expected)
    defer: expected_sha.release()
    if not new_sha.as_str().equal(expected_sha.as_str()):
        common_mod.die(1, "repair apply: new_sha256 mismatch")
    var applied_text = common_mod.read_text_required(score_abs.as_str())
    defer: applied_text.release()
    if not applied_text.as_str().equal(expected):
        common_mod.die(1, "repair apply: applied bytes differ from expected.mt")
    let applied_meta = fs.metadata(score_abs.as_str()).expect("repair applied metadata")
    if int<-applied_meta.mode != 416:
        common_mod.die(1, "repair apply: file mode was not preserved")

    # verify --full and changed mode on the applied fixture.
    let full_verify = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("verify", "--full", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(full_verify))
    let full_value = parse_json_capture(ref_of(full_verify), "repair verify full", 0)
    defer: json.release_value(full_value)
    let full_object = require_object(full_value, "repair verify full")
    if (
        not object_bool(full_object, "ok", "repair verify full")
        or not object_bool(full_object, "complete", "repair verify full")
    ):
        common_mod.die(1, "repair verify full: expected complete success")
    let full_test = stage_by_name(full_object, "test", "repair verify full")
    require_test_counters(full_test, "repair verify full", 1, 1, 1)
    let changed_verify = run_cli(
        repo.as_str(), self_bin,
        array[str, 8]("verify", "--changed", "--since", "HEAD", "--format", "json", "--", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(changed_verify))
    let changed_value = parse_json_capture(ref_of(changed_verify), "repair verify changed", 0)
    defer: json.release_value(changed_value)
    let changed_object = require_object(changed_value, "repair verify changed")
    if (
        not object_bool(changed_object, "ok", "repair verify changed")
        or not object_bool(changed_object, "complete", "repair verify changed")
    ):
        common_mod.die(1, "repair verify changed: expected complete success")
    let changed_test = stage_by_name(changed_object, "test", "repair verify changed")
    require_test_counters(changed_test, "repair verify changed", 1, 1, 1)

    # Second preview returns no proposed changes; replaying the plan is stale.
    let nochange = run_cli(
        repo.as_str(), self_bin,
        array[str, 4]("repair", "src/score.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nochange))
    let nochange_value = parse_json_capture(ref_of(nochange), "repair no-changes", 0)
    defer: json.release_value(nochange_value)
    let nochange_object = require_object(nochange_value, "repair no-changes")
    var nochange_status = object_string(nochange_object, "status", "repair no-changes")
    defer: nochange_status.release()
    if (
        not object_bool(nochange_object, "ok", "repair no-changes")
        or not nochange_status.as_str().equal("no-changes")
        or not nochange.stdout.as_str().contains_substring("\"plan_id\":null")
    ):
        common_mod.die(1, "repair no-changes: expected no proposed changes")
    let replay = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/score.mt", "--format", "json", "--apply", plan_id.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(replay))
    let replay_value = parse_json_capture(ref_of(replay), "repair stale replay", 1)
    defer: json.release_value(replay_value)
    var replay_code = json_first_diag_code(replay_value, "repair stale replay")
    defer: replay_code.release()
    if not replay_code.as_str().equal("repair/stale-plan"):
        common_mod.die(1, "repair stale replay: expected repair/stale-plan")
    var after_replay = common_mod.read_text_required(score_abs.as_str())
    defer: after_replay.release()
    if not after_replay.as_str().equal(expected):
        common_mod.die(1, "repair stale replay: file changed")

    # Malformed / wrong plan identifiers refuse without writing.
    let bad_plan = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/score.mt", "--format", "json", "--apply", "not-a-plan").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bad_plan))
    let bad_plan_value = parse_json_capture(ref_of(bad_plan), "repair invalid plan", 1)
    defer: json.release_value(bad_plan_value)
    var bad_code = json_first_diag_code(bad_plan_value, "repair invalid plan")
    defer: bad_code.release()
    if not bad_code.as_str().equal("repair/invalid-plan"):
        common_mod.die(1, "repair invalid plan: expected repair/invalid-plan")

    # Mutated and implicit ref-parameter bindings never propose let.
    write_repo_file(
        repo.as_str(), "src/mutated.mt",
        "public function mutated() -> int:\n    var points = 7\n    points += 1\n    return points\n",
    )
    write_repo_file(
        repo.as_str(), "src/refparam.mt",
        "function bump(target: ref[int]) -> void:\n    read(target) = 1\n\npublic function refparam() -> int:\n    var points = 7\n    bump(points)\n    return points\n",
    )
    var negative_files = array[str, 2]("src/mutated.mt", "src/refparam.mt")
    var ni: ptr_uint = 0
    while ni < 2:
        let neg_path = negative_files[ni]
        let neg_capture = run_cli(
            repo.as_str(), self_bin,
            array[str, 4]("repair", neg_path, "--format", "json").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(neg_capture))
        let neg_value = parse_json_capture(ref_of(neg_capture), "repair negative", 0)
        defer: json.release_value(neg_value)
        let neg_object = require_object(neg_value, "repair negative")
        var neg_status = object_string(neg_object, "status", "repair negative")
        defer: neg_status.release()
        if not neg_status.as_str().equal("no-changes"):
            common_mod.die(
                1,
                common_mod.build_message(array[str, 3](
                    "repair negative: expected no-changes for ", neg_path, ""
                )).as_str(),
            )
        ni += 1

    # Ambiguous multi-candidate preview requires disambiguation; --select
    # applies only the selected binding.
    write_repo_file(
        repo.as_str(), "src/two.mt",
        "public function two(a: int) -> int:\n    var first = a\n    var second = 7\n    return first + second\n",
    )
    let ambiguous = run_cli(
        repo.as_str(), self_bin,
        array[str, 4]("repair", "src/two.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ambiguous))
    let ambiguous_value = parse_json_capture(ref_of(ambiguous), "repair ambiguous", 1)
    defer: json.release_value(ambiguous_value)
    let ambiguous_object = require_object(ambiguous_value, "repair ambiguous")
    var ambiguous_status = object_string(ambiguous_object, "status", "repair ambiguous")
    defer: ambiguous_status.release()
    let ambiguous_candidates = object_array(ambiguous_object, "candidates", "repair ambiguous")
    if (
        not ambiguous_status.as_str().equal("ambiguous")
        or array_len(ambiguous_candidates) != 2
        or not json_first_diag_code(ambiguous_value, "repair ambiguous").as_str().equal("repair/ambiguous-target")
    ):
        common_mod.die(1, "repair ambiguous: expected two candidates and repair/ambiguous-target")
    let invalid_select = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/two.mt", "--format", "json", "--select", "9").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(invalid_select))
    let invalid_select_value = parse_json_capture(
        ref_of(invalid_select), "repair invalid select", 1,
    )
    defer: json.release_value(invalid_select_value)
    var invalid_select_code = json_first_diag_code(
        invalid_select_value, "repair invalid select",
    )
    defer: invalid_select_code.release()
    if not invalid_select_code.as_str().equal("repair/invalid-selection"):
        common_mod.die(1, "repair invalid select: expected repair/invalid-selection")
    let select2 = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/two.mt", "--format", "json", "--select", "2").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(select2))
    let select2_value = parse_json_capture(ref_of(select2), "repair select 2", 0)
    defer: json.release_value(select2_value)
    let select2_object = require_object(select2_value, "repair select 2")
    var select2_plan = object_string(select2_object, "plan_id", "repair select 2")
    defer: select2_plan.release()
    let select2_apply = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/two.mt", "--format", "json", "--apply", select2_plan.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(select2_apply))
    let select2_apply_value = parse_json_capture(ref_of(select2_apply), "repair select 2 apply", 0)
    defer: json.release_value(select2_apply_value)
    var two_after = common_mod.read_text_required(
        path_ops.join(repo.as_str(), "src/two.mt").as_str(),
    )
    defer: two_after.release()
    if (
        not two_after.as_str().contains_substring("    var first = a\n")
        or not two_after.as_str().contains_substring("    let second = 7\n")
    ):
        common_mod.die(1, "repair select 2: applied the wrong binding")

    # Stale comment edit refuses and preserves bytes.
    write_repo_file(
        repo.as_str(), "src/stale.mt",
        "public function stale() -> int:\n    var points = 7\n    return points\n",
    )
    let stale_preview = run_cli(
        repo.as_str(), self_bin,
        array[str, 4]("repair", "src/stale.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(stale_preview))
    let stale_preview_value = parse_json_capture(ref_of(stale_preview), "repair stale preview", 0)
    defer: json.release_value(stale_preview_value)
    var stale_plan = object_string(
        require_object(stale_preview_value, "repair stale preview"),
        "plan_id", "repair stale preview",
    )
    defer: stale_plan.release()
    let stale_edited = "public function stale() -> int:\n    var points = 7\n    return points\n# comment after preview\n"
    write_repo_file(repo.as_str(), "src/stale.mt", stale_edited)
    var stale_path = path_ops.join(repo.as_str(), "src/stale.mt")
    defer: stale_path.release()
    let stale_apply = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/stale.mt", "--format", "json", "--apply", stale_plan.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(stale_apply))
    let stale_apply_value = parse_json_capture(ref_of(stale_apply), "repair stale apply", 1)
    defer: json.release_value(stale_apply_value)
    if not json_first_diag_code(stale_apply_value, "repair stale apply").as_str().equal("repair/stale-plan"):
        common_mod.die(1, "repair stale apply: expected repair/stale-plan")
    var stale_after = common_mod.read_text_required(stale_path.as_str())
    defer: stale_after.release()
    if not stale_after.as_str().equal(stale_edited):
        common_mod.die(1, "repair stale apply: comment edit was discarded")

    # CRLF dry-run and execution range agreement.
    let crlf_before = "public function crlf() -> int:\r\n    # Điểm thưởng 🍵\r\n    var points = 7\r\n    return points\r\n"
    let crlf_expected = "public function crlf() -> int:\r\n    # Điểm thưởng 🍵\r\n    let points = 7\r\n    return points\r\n"
    write_repo_file(repo.as_str(), "src/crlf.mt", crlf_before)
    let crlf_preview = run_cli(
        repo.as_str(), self_bin,
        array[str, 4]("repair", "src/crlf.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(crlf_preview))
    let crlf_value = parse_json_capture(ref_of(crlf_preview), "repair crlf preview", 0)
    defer: json.release_value(crlf_value)
    let crlf_object = require_object(crlf_value, "repair crlf preview")
    let crlf_range = object_object(crlf_object, "range", "repair crlf preview")
    if (
        object_number_int(crlf_range, "start_byte", "repair crlf preview") != 66
        or object_number_int(crlf_range, "end_byte", "repair crlf preview") != 69
    ):
        common_mod.die(1, "repair crlf preview: expected byte range [66,69)")
    var crlf_plan = object_string(crlf_object, "plan_id", "repair crlf preview")
    defer: crlf_plan.release()
    let crlf_apply = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("repair", "src/crlf.mt", "--format", "json", "--apply", crlf_plan.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(crlf_apply))
    let crlf_apply_value = parse_json_capture(ref_of(crlf_apply), "repair crlf apply", 0)
    defer: json.release_value(crlf_apply_value)
    var crlf_after = common_mod.read_text_required(
        path_ops.join(repo.as_str(), "src/crlf.mt").as_str(),
    )
    defer: crlf_after.release()
    if not crlf_after.as_str().equal(crlf_expected):
        common_mod.die(1, "repair crlf apply: bytes or CRLF not preserved")


function require_lint_selector_rejected(
    dir: str,
    self_bin: str,
    args: span[str],
    file_path: str,
    expected: str,
    label: str,
) -> void:
    let capture = run_cli(dir, self_bin, args)
    defer: common_mod.release_capture_result(ref_of(capture))
    require_rc(ref_of(capture), label, 1)
    if capture.stderr.as_str().len == 0:
        common_mod.die(1, "invalid selector: missing stderr diagnostic")
    var current = common_mod.read_text_required(file_path)
    defer: current.release()
    if not current.as_str().equal(expected):
        common_mod.die(1, "invalid selector: file was modified")


function require_repair_option_rejected(
    dir: str,
    self_bin: str,
    args: span[str],
    file_path: str,
    expected: str,
    label: str,
) -> void:
    let capture = run_cli(dir, self_bin, args)
    defer: common_mod.release_capture_result(ref_of(capture))
    require_rc(ref_of(capture), label, 1)
    if capture.stdout.as_str().len != 0 or capture.stderr.as_str().len == 0:
        common_mod.die(1, "duplicate repair option: expected stderr-only failure")
    var current = common_mod.read_text_required(file_path)
    defer: current.release()
    if not current.as_str().equal(expected):
        common_mod.die(1, "duplicate repair option: file was modified")


function exercise_stabilization_workflow(root: str, self_bin: str) -> void:
    var base = path_ops.join(root, "stabilization")
    defer: base.release()
    fs.create_directories(base.as_str()).expect("stabilization fixture dir")

    # --- Boolean auto-fix: executable behavior, strings/comments, idempotence.
    write_repo_file(
        base.as_str(), "bool_false.mt",
        "function clean(flag: bool) -> bool:\n    return \"x == true\" == \"x\" or flag == true\n\nfunction main() -> int:\n    if clean(false):\n        return 7\n    return 0\n",
    )
    var bool_false_path = path_ops.join(base.as_str(), "bool_false.mt")
    defer: bool_false_path.release()
    var bool_false_before = common_mod.read_text_required(bool_false_path.as_str())
    defer: bool_false_before.release()
    let before_run = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "bool_false.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(before_run))
    require_rc(ref_of(before_run), "bool fix before run", 0)
    let bool_fix = run_cli(
        base.as_str(), self_bin,
        array[str, 5]("lint", "--fix", "--select", "redundant-bool-compare", "bool_false.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_fix))
    require_rc(ref_of(bool_fix), "bool fix lint", 0)
    var bool_false_after = common_mod.read_text_required(bool_false_path.as_str())
    defer: bool_false_after.release()
    if (
        not bool_false_after.as_str().contains_substring("\"x == true\"")
        or not bool_false_after.as_str().contains_substring("or flag\n")
    ):
        common_mod.die(1, "bool fix: string literal was corrupted or comparison not simplified")
    let after_run = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "bool_false.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(after_run))
    require_rc(ref_of(after_run), "bool fix after run", 0)
    let bool_second = run_cli(
        base.as_str(), self_bin,
        array[str, 5]("lint", "--fix", "--select", "redundant-bool-compare", "bool_false.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_second))
    require_rc(ref_of(bool_second), "bool fix idempotent", 0)
    var bool_second_text = common_mod.read_text_required(bool_false_path.as_str())
    defer: bool_second_text.release()
    if not bool_second_text.as_str().equal(bool_false_after.as_str()):
        common_mod.die(1, "bool fix: second run changed bytes")

    write_repo_file(
        base.as_str(), "bool_true.mt",
        "function clean(flag: bool) -> bool:\n    return \"x == true\" == \"x\" or flag == true\n\nfunction main() -> int:\n    if clean(true):\n        return 7\n    return 0\n",
    )
    let bool_true_before = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "bool_true.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_true_before))
    require_rc(ref_of(bool_true_before), "bool true before run", 7)
    let bool_true_fix = run_cli(
        base.as_str(), self_bin,
        array[str, 5]("lint", "--fix", "--select", "redundant-bool-compare", "bool_true.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_true_fix))
    require_rc(ref_of(bool_true_fix), "bool true fix", 0)
    let bool_true_after = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "bool_true.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_true_after))
    require_rc(ref_of(bool_true_after), "bool true after run", 7)

    write_repo_file(
        base.as_str(), "bool_comment.mt",
        "public function sample(flag: bool) -> bool:\n    return true == flag  # x == true\n",
    )
    var bool_comment_path = path_ops.join(base.as_str(), "bool_comment.mt")
    defer: bool_comment_path.release()
    var bool_comment_before = common_mod.read_text_required(bool_comment_path.as_str())
    defer: bool_comment_before.release()
    let bool_comment_fix = run_cli(
        base.as_str(), self_bin,
        array[str, 5]("lint", "--fix", "--select", "redundant-bool-compare", "bool_comment.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_comment_fix))
    require_rc(ref_of(bool_comment_fix), "bool comment fix", 0)
    var bool_comment_after = common_mod.read_text_required(bool_comment_path.as_str())
    defer: bool_comment_after.release()
    if not bool_comment_after.as_str().equal(bool_comment_before.as_str()):
        common_mod.die(1, "bool comment: literal-first comment fixture changed")

    write_repo_file(
        base.as_str(), "bool_real_comment.mt",
        "public function sample(flag: bool) -> bool:\n    return flag == true  # x == true\n",
    )
    let bool_real_fix = run_cli(
        base.as_str(), self_bin,
        array[str, 5]("lint", "--fix", "--select", "redundant-bool-compare", "bool_real_comment.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bool_real_fix))
    require_rc(ref_of(bool_real_fix), "bool real comment fix", 0)
    var bool_real_path = path_ops.join(base.as_str(), "bool_real_comment.mt")
    defer: bool_real_path.release()
    var bool_real_after = common_mod.read_text_required(bool_real_path.as_str())
    defer: bool_real_after.release()
    if not bool_real_after.as_str().equal("public function sample(flag: bool) -> bool:\n    return flag  # x == true\n"):
        common_mod.die(1, "bool real comment: code changed incorrectly or comment lost")

    # --- Canonical formatter: singleton execution and heredoc valid output.
    write_repo_file(
        base.as_str(), "singleton.mt",
        "function main() -> int:\n    let a: array[int, 1] = (7,)\n    return a[0]\n",
    )
    var single_path = path_ops.join(base.as_str(), "singleton.mt")
    defer: single_path.release()
    let single_before = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "singleton.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(single_before))
    require_rc(ref_of(single_before), "singleton before", 7)
    let single_fmt = run_cli(
        base.as_str(), self_bin,
        array[str, 4]("format", "--canonical", "--write", "singleton.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(single_fmt))
    require_rc(ref_of(single_fmt), "singleton canonical write", 0)
    var single_text = common_mod.read_text_required(single_path.as_str())
    defer: single_text.release()
    if not single_text.as_str().contains_substring("(7,)"):
        common_mod.die(1, "singleton canonical: removed required trailing comma")
    let single_after = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "singleton.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(single_after))
    require_rc(ref_of(single_after), "singleton after", 7)
    let single_check = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("format", "--canonical", "singleton.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(single_check))
    require_rc(ref_of(single_check), "singleton canonical stable", 0)
    if not single_check.stdout.as_str().equal(single_text.as_str()):
        common_mod.die(1, "singleton canonical: second pass not stable")

    write_repo_file(
        base.as_str(), "heredoc.mt",
        "function main() -> int:\n    unsafe: asm(<<-ASM\n        nop\n    ASM\n    )\n    return 0\n",
    )
    var heredoc_path = path_ops.join(base.as_str(), "heredoc.mt")
    defer: heredoc_path.release()
    let heredoc_fmt = run_cli(
        base.as_str(), self_bin,
        array[str, 4]("format", "--canonical", "--write", "heredoc.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(heredoc_fmt))
    require_rc(ref_of(heredoc_fmt), "heredoc canonical write", 0)
    var heredoc_text = common_mod.read_text_required(heredoc_path.as_str())
    defer: heredoc_text.release()
    if (
        not heredoc_text.as_str().contains_substring("    ASM\n    )")
        or heredoc_text.as_str().contains_substring("ASM)")
    ):
        common_mod.die(1, "heredoc canonical: terminator/closing punctuation layout invalid")
    let heredoc_run = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("run", "heredoc.mt", "--no-cache").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(heredoc_run))
    require_rc(ref_of(heredoc_run), "heredoc canonical executable", 0)
    let heredoc_check = run_cli(
        base.as_str(), self_bin,
        array[str, 3]("format", "--canonical", "heredoc.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(heredoc_check))
    require_rc(ref_of(heredoc_check), "heredoc canonical stable", 0)
    if not heredoc_check.stdout.as_str().equal(heredoc_text.as_str()):
        common_mod.die(1, "heredoc canonical: second pass not stable")

    let malformed = "function main() -> int:\n    unsafe: asm(<<-ASM\n        nop\n    ASM)\n    return 0\n"
    write_repo_file(base.as_str(), "malformed.mt", malformed)
    var malformed_path = path_ops.join(base.as_str(), "malformed.mt")
    defer: malformed_path.release()
    let malformed_fmt = run_cli(
        base.as_str(), self_bin,
        array[str, 4]("format", "--canonical", "--write", "malformed.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(malformed_fmt))
    require_rc(ref_of(malformed_fmt), "malformed canonical refusal", 1)
    var malformed_after = common_mod.read_text_required(malformed_path.as_str())
    defer: malformed_after.release()
    if not malformed_after.as_str().equal(malformed):
        common_mod.die(1, "malformed canonical: bytes changed on failure")

    # --- Hierarchical config resolution across path spellings and cwd.
    var cfg_root = path_ops.join(base.as_str(), "cfg")
    defer: cfg_root.release()
    var cfg_nested = path_ops.join(cfg_root.as_str(), "nested")
    defer: cfg_nested.release()
    write_repo_file(
        cfg_root.as_str(), ".mt-lint.yml",
        "max_line_length: 40\nignore:\n  - prefer-let\n",
    )
    let cfg_source = "public function add(first: int, second: int, third: int) -> int:\n    var total = first + second + third\n    return total\n"
    write_repo_file(cfg_nested.as_str(), "sample.mt", cfg_source)
    var cfg_file_abs = path_ops.join(cfg_nested.as_str(), "sample.mt")
    defer: cfg_file_abs.release()
    var lint_paths = array[str, 5]("sample.mt", "./sample.mt", cfg_file_abs.as_str(), "../nested/sample.mt", ".")
    var lpi: ptr_uint = 0
    while lpi < 5:
        let target = lint_paths[lpi]
        let cap = run_cli(
            cfg_nested.as_str(), self_bin,
            array[str, 5]("lint", "--select", "prefer-let", "--fix", target).as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(cap))
        require_rc(ref_of(cap), "ancestor config lint", 0)
        var unchanged = common_mod.read_text_required(cfg_file_abs.as_str())
        defer: unchanged.release()
        if not unchanged.as_str().equal(cfg_source):
            common_mod.die(1, "ancestor config lint: ignore rule not applied across path spellings")
        lpi += 1
    var fmt_paths = array[str, 4]("sample.mt", "./sample.mt", cfg_file_abs.as_str(), "../nested/sample.mt")
    var fmt_expected = string.String.create()
    defer: fmt_expected.release()
    var fpi: ptr_uint = 0
    while fpi < 4:
        let cap = run_cli(
            cfg_nested.as_str(), self_bin,
            array[str, 2]("format", fmt_paths[fpi]).as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(cap))
        require_rc(ref_of(cap), "ancestor config format", 0)
        if not cap.stdout.as_str().contains_substring("public function add(\n"):
            common_mod.die(1, "ancestor config format: max_line_length config not applied")
        if fpi == 0:
            fmt_expected.append(cap.stdout.as_str())
        else if not cap.stdout.as_str().equal(fmt_expected.as_str()):
            common_mod.die(1, "ancestor config format: path spelling changed output")
        fpi += 1

    write_repo_file(
        cfg_nested.as_str(), ".mt-lint.yml",
        "max_line_length: 200\nignore: []\n",
    )
    let nearest_fmt = run_cli(
        cfg_nested.as_str(), self_bin,
        array[str, 2]("format", "sample.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nearest_fmt))
    require_rc(ref_of(nearest_fmt), "nearest nested config format", 0)
    if not nearest_fmt.stdout.as_str().contains_substring("public function add(first: int, second: int, third: int) -> int:"):
        common_mod.die(1, "nearest nested config: parent width was used instead of nested config")
    let nearest_lint = run_cli(
        cfg_nested.as_str(), self_bin,
        array[str, 4]("lint", "--select", "prefer-let", "sample.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nearest_lint))
    require_rc(ref_of(nearest_lint), "nearest nested config lint", 1)
    if not nearest_lint.stdout.as_str().contains_substring("prefer-let"):
        common_mod.die(1, "nearest nested config lint: expected prefer-let warning")
    fs.remove(path_ops.join(cfg_nested.as_str(), ".mt-lint.yml").as_str()).expect("remove nested config")
    let explicit_lint = run_cli(
        cfg_nested.as_str(), self_bin,
        array[str, 7]("lint", "--select", "prefer-let", "--ignore", "shadow", "sample.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(explicit_lint))
    require_rc(ref_of(explicit_lint), "explicit flag overrides config ignore", 1)
    if not explicit_lint.stdout.as_str().contains_substring("prefer-let"):
        common_mod.die(1, "explicit flag: expected prefer-let warning despite config ignore")

    var nocfg = path_ops.join(base.as_str(), "nocfg")
    defer: nocfg.release()
    write_repo_file(
        nocfg.as_str(), "clean.mt",
        "public function clean() -> int:\n    var points = 7\n    return points\n",
    )
    let nocfg_fix = run_cli(
        nocfg.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-let", "--fix", "clean.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nocfg_fix))
    require_rc(ref_of(nocfg_fix), "no config lint fix", 0)
    var nocfg_path = path_ops.join(nocfg.as_str(), "clean.mt")
    defer: nocfg_path.release()
    var nocfg_after = common_mod.read_text_required(nocfg_path.as_str())
    defer: nocfg_after.release()
    if not nocfg_after.as_str().contains_substring("let points"):
        common_mod.die(1, "no config lint fix: file not fixed")

    # --- Explicit selector validation before writes.
    var sel_dir = path_ops.join(base.as_str(), "selectors")
    defer: sel_dir.release()
    let sel_source = "public function score() -> int:\n    var points = 7\n    return points\n"
    write_repo_file(sel_dir.as_str(), "selector.mt", sel_source)
    var sel_path = path_ops.join(sel_dir.as_str(), "selector.mt")
    defer: sel_path.release()
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 4]("lint", "--select", "prefer-lett", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "unknown selector lint",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-lett", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "unknown selector fix",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "empty selector fix",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "   ", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "whitespace selector fix",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", ",", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "comma-only selector fix",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-let,prefer-lett", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "mixed selector fix",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-lett,prefer-let", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "mixed reverse selector fix",
    )
    require_lint_selector_rejected(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--ignore", "prefer-lett", "--fix", "selector.mt").as_span(),
        sel_path.as_str(), sel_source, "unknown ignore fix",
    )
    let sel_fix = run_cli(
        sel_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-let", "--fix", "selector.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(sel_fix))
    require_rc(ref_of(sel_fix), "valid selector fix", 0)
    var sel_after = common_mod.read_text_required(sel_path.as_str())
    defer: sel_after.release()
    if not sel_after.as_str().contains_substring("let points"):
        common_mod.die(1, "valid selector fix: missing edit")

    # --- Lint --fix write failure propagation and mixed batch.
    var batch_dir = path_ops.join(base.as_str(), "writebatch")
    defer: batch_dir.release()
    let batch_source = "public function value() -> int:\n    var points = 7\n    return points\n"
    write_repo_file(batch_dir.as_str(), "writable.mt", batch_source)
    write_repo_file(batch_dir.as_str(), "readonly.mt", batch_source)
    var writable_path = path_ops.join(batch_dir.as_str(), "writable.mt")
    defer: writable_path.release()
    var readonly_path = path_ops.join(batch_dir.as_str(), "readonly.mt")
    defer: readonly_path.release()
    fs.set_permissions(readonly_path.as_str(), 292).expect("readonly mode")
    let mixed = run_cli(
        batch_dir.as_str(), self_bin,
        array[str, 6]("lint", "--select", "prefer-let", "--fix", "writable.mt", "readonly.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(mixed))
    require_rc(ref_of(mixed), "mixed batch write failure", 1)
    var writable_after = common_mod.read_text_required(writable_path.as_str())
    defer: writable_after.release()
    var readonly_after = common_mod.read_text_required(readonly_path.as_str())
    defer: readonly_after.release()
    if (
        not writable_after.as_str().contains_substring("let points")
        or not readonly_after.as_str().equal(batch_source)
    ):
        common_mod.die(1, "mixed batch write failure: wrong changed/unchanged file state")
    let ro_meta = fs.metadata(readonly_path.as_str()).expect("readonly metadata")
    if int<-ro_meta.mode != 292:
        common_mod.die(1, "mixed batch write failure: readonly mode changed")
    var combined = string.String.from_str(mixed.stdout.as_str())
    defer: combined.release()
    combined.append(mixed.stderr.as_str())
    if (
        not combined.as_str().contains_substring("error: cannot write")
        or not combined.as_str().contains_substring("readonly.mt")
        or not combined.as_str().contains_substring("changed writable.mt")
        or not combined.as_str().contains_substring("failed readonly.mt")
    ):
        common_mod.die(1, "mixed batch write failure: missing path/reason status")
    fs.set_permissions(readonly_path.as_str(), 416).expect("restore readonly mode")

    var rodir = path_ops.join(base.as_str(), "readonly-dir")
    defer: rodir.release()
    write_repo_file(rodir.as_str(), "locked.mt", batch_source)
    var locked_path = path_ops.join(rodir.as_str(), "locked.mt")
    defer: locked_path.release()
    fs.set_permissions(rodir.as_str(), 365).expect("readonly parent dir")
    let locked = run_cli(
        base.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-let", "--fix", "readonly-dir/locked.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(locked))
    fs.set_permissions(rodir.as_str(), 493).expect("restore parent dir")
    require_rc(ref_of(locked), "readonly parent write failure", 1)
    var locked_after = common_mod.read_text_required(locked_path.as_str())
    defer: locked_after.release()
    if not locked_after.as_str().equal(batch_source):
        common_mod.die(1, "readonly parent write failure: original bytes changed")
    var locked_message = string.String.from_str(locked.stdout.as_str())
    defer: locked_message.release()
    locked_message.append(locked.stderr.as_str())
    if (
        not locked_message.as_str().contains_substring("locked.mt")
        or not locked_message.as_str().contains_substring("cannot write")
    ):
        common_mod.die(1, "readonly parent write failure: missing path/reason")

    var mode_dir = path_ops.join(base.as_str(), "mode")
    defer: mode_dir.release()
    write_repo_file(mode_dir.as_str(), "mode.mt", batch_source)
    var mode_path = path_ops.join(mode_dir.as_str(), "mode.mt")
    defer: mode_path.release()
    fs.set_permissions(mode_path.as_str(), 416).expect("mode 0640")
    let mode_fix = run_cli(
        mode_dir.as_str(), self_bin,
        array[str, 5]("lint", "--select", "prefer-let", "--fix", "mode.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(mode_fix))
    require_rc(ref_of(mode_fix), "lint fix mode preserve", 0)
    let mode_meta = fs.metadata(mode_path.as_str()).expect("mode metadata")
    if int<-mode_meta.mode != 416:
        common_mod.die(1, "lint fix mode preserve: permissions changed")
    var mode_after = common_mod.read_text_required(mode_path.as_str())
    defer: mode_after.release()
    if not mode_after.as_str().contains_substring("let points"):
        common_mod.die(1, "lint fix mode preserve: edit missing")


function exercise_repair_cli_guards(root: str, self_bin: str) -> void:
    var repo_dir = path_ops.join(root, "repair-guards")
    defer: repo_dir.release()
    write_repo_file(
        repo_dir.as_str(), "package.toml",
        "[package]\nname = \"guard\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    let source = "public function score() -> int:\n    var points = 7\n    return points\n"
    write_repo_file(repo_dir.as_str(), "src/guard.mt", source)
    write_repo_file(
        repo_dir.as_str(), "src/clean.mt", "public function clean() -> int:\n    let value = 1\n    return value\n"
    )
    var guard_path = path_ops.join(repo_dir.as_str(), "src/guard.mt")
    defer: guard_path.release()
    var clean_path = path_ops.join(repo_dir.as_str(), "src/clean.mt")
    defer: clean_path.release()

    let preview = run_cli(
        repo_dir.as_str(), self_bin,
        array[str, 4]("repair", "src/guard.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(preview))
    let preview_value = parse_json_capture(ref_of(preview), "repair guard preview", 0)
    defer: json.release_value(preview_value)
    let preview_object = require_object(preview_value, "repair guard preview")
    var plan_id = object_string(preview_object, "plan_id", "repair guard preview")
    defer: plan_id.release()

    var original = common_mod.read_text_required(guard_path.as_str())
    defer: original.release()
    require_repair_option_rejected(
        repo_dir.as_str(), self_bin,
        array[str, 8](
            "repair", "src/guard.mt", "--format", "json", "--apply", "bad", "--apply", plan_id.as_str()
        ).as_span(),
        guard_path.as_str(), original.as_str(), "duplicate repair apply invalid then valid",
    )
    require_repair_option_rejected(
        repo_dir.as_str(), self_bin,
        array[str, 8](
            "repair", "src/guard.mt", "--format", "json", "--apply", plan_id.as_str(), "--apply", "bad"
        ).as_span(),
        guard_path.as_str(), original.as_str(), "duplicate repair apply valid then invalid",
    )
    require_repair_option_rejected(
        repo_dir.as_str(), self_bin,
        array[str, 5]("repair", "src/guard.mt", "--apply=bad", "--apply", plan_id.as_str()).as_span(),
        guard_path.as_str(), original.as_str(), "duplicate repair apply mixed forms",
    )
    require_repair_option_rejected(
        repo_dir.as_str(), self_bin,
        array[str, 6]("repair", "src/guard.mt", "--select", "1", "--select", "2").as_span(),
        guard_path.as_str(), original.as_str(), "duplicate repair select",
    )
    require_repair_option_rejected(
        repo_dir.as_str(), self_bin,
        array[str, 5]("repair", "src/guard.mt", "--select=1", "--select", "2").as_span(),
        guard_path.as_str(), original.as_str(), "duplicate repair select mixed forms",
    )

    let zero_select = run_cli(
        repo_dir.as_str(), self_bin,
        array[str, 6]("repair", "src/clean.mt", "--format", "json", "--select", "1").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(zero_select))
    let zero_value = parse_json_capture(ref_of(zero_select), "repair select zero candidates", 1)
    defer: json.release_value(zero_value)
    let zero_object = require_object(zero_value, "repair select zero candidates")
    if (
        not object_string(zero_object, "status", "repair select zero candidates").as_str().equal("invalid-selection")
        or not json_first_diag_code(
            zero_value, "repair select zero candidates"
        ).as_str().equal("repair/invalid-selection")
    ):
        common_mod.die(1, "repair select zero candidates: expected invalid-selection diagnostic")
    let plain_clean = run_cli(
        repo_dir.as_str(), self_bin,
        array[str, 4]("repair", "src/clean.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(plain_clean))
    let plain_value = parse_json_capture(ref_of(plain_clean), "repair clean no-changes", 0)
    defer: json.release_value(plain_value)
    if not object_string(
        require_object(plain_value, "repair clean no-changes"),
        "status", "repair clean no-changes",
    ).as_str().equal("no-changes"):
        common_mod.die(1, "repair clean no-changes: expected no-changes")

    # Read-only target policy applies to preview and captured-plan apply.
    fs.set_permissions(guard_path.as_str(), 292).expect("guard readonly mode")
    let readonly_preview = run_cli(
        repo_dir.as_str(), self_bin,
        array[str, 4]("repair", "src/guard.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(readonly_preview))
    let ro_value = parse_json_capture(ref_of(readonly_preview), "repair readonly preview", 1)
    defer: json.release_value(ro_value)
    if (
        not json_first_diag_code(ro_value, "repair readonly preview").as_str().equal("repair/target-error")
        or not readonly_preview.stdout.as_str().contains_substring("read-only")
    ):
        common_mod.die(1, "repair readonly preview: expected read-only refusal")
    let readonly_apply = run_cli(
        repo_dir.as_str(), self_bin,
        array[str, 6]("repair", "src/guard.mt", "--format", "json", "--apply", plan_id.as_str()).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(readonly_apply))
    let ro_apply_value = parse_json_capture(ref_of(readonly_apply), "repair readonly apply", 1)
    defer: json.release_value(ro_apply_value)
    if not json_first_diag_code(ro_apply_value, "repair readonly apply").as_str().equal("repair/target-error"):
        common_mod.die(1, "repair readonly apply: expected target-error")
    var ro_text = common_mod.read_text_required(guard_path.as_str())
    defer: ro_text.release()
    if not ro_text.as_str().equal(original.as_str()):
        common_mod.die(1, "repair readonly apply: file changed")
    fs.set_permissions(guard_path.as_str(), 416).expect("restore guard mode")

    # Long preceding context and long changed line stay bounded and reviewable.
    var long_dir = path_ops.join(root, "repair-long-cli")
    defer: long_dir.release()
    write_repo_file(
        long_dir.as_str(), "package.toml",
        "[package]\nname = \"longcli\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    var long_source = string.String.from_str("public function long() -> ptr_uint:\n    # ")
    defer: long_source.release()
    var li: ptr_uint = 0
    while li < 1100:
        long_source.append("🍵")
        li += 1
    long_source.append("\n    var points = 7\n    return ptr_uint<-points\n")
    write_repo_file(long_dir.as_str(), "src/long.mt", long_source.as_str())
    var long_human = run_cli(
        long_dir.as_str(), self_bin,
        array[str, 2]("repair", "src/long.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(long_human))
    require_rc(ref_of(long_human), "repair long human preview", 0)
    if (
        long_human.stdout.len > 6000
        or not long_human.stdout.as_str().contains_substring("-    var points = 7")
        or not long_human.stdout.as_str().contains_substring("+    let points = 7")
    ):
        common_mod.die(1, "repair long human preview: changed lines clipped or output unbounded")
    let long_json = run_cli(
        long_dir.as_str(), self_bin,
        array[str, 4]("repair", "src/long.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(long_json))
    let long_value = parse_json_capture(ref_of(long_json), "repair long json preview", 0)
    defer: json.release_value(long_value)
    let long_object = require_object(long_value, "repair long json preview")
    var long_diff = object_string(long_object, "diff", "repair long json preview")
    defer: long_diff.release()
    if (
        long_diff.as_str().len > 4096
        or not object_bool(long_object, "diff_truncated", "repair long json preview")
        or not long_diff.as_str().contains_substring("-    var points = 7")
        or not long_diff.as_str().contains_substring("+    let points = 7")
    ):
        common_mod.die(1, "repair long json preview: diff unbounded or missing changed lines")

    var long_line_dir = path_ops.join(root, "repair-long-line-cli")
    defer: long_line_dir.release()
    write_repo_file(
        long_line_dir.as_str(), "package.toml",
        "[package]\nname = \"longlinecli\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    var long_line_src = string.String.from_str("public function longline() -> ptr_uint:\n    var points = \"")
    defer: long_line_src.release()
    var lli: ptr_uint = 0
    while lli < 800:
        long_line_src.append("🍵")
        lli += 1
    long_line_src.append("\"\n    let _ = points\n    return 0\n")
    write_repo_file(long_line_dir.as_str(), "src/ll.mt", long_line_src.as_str())
    var ll_human = run_cli(
        long_line_dir.as_str(), self_bin,
        array[str, 2]("repair", "src/ll.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ll_human))
    require_rc(ref_of(ll_human), "repair long-line human preview", 0)
    if (
        ll_human.stdout.len > 6000
        or not ll_human.stdout.as_str().contains_substring("fragment line 2 bytes ")
        or not ll_human.stdout.as_str().contains_substring("var points")
        or not ll_human.stdout.as_str().contains_substring("let points")
    ):
        common_mod.die(1, "repair long-line human preview: fragment marker or changed token missing")
    let ll_json = run_cli(
        long_line_dir.as_str(), self_bin,
        array[str, 4]("repair", "src/ll.mt", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ll_json))
    let ll_value = parse_json_capture(ref_of(ll_json), "repair long-line json preview", 0)
    defer: json.release_value(ll_value)
    let ll_object = require_object(ll_value, "repair long-line json preview")
    var ll_diff = object_string(ll_object, "diff", "repair long-line json preview")
    defer: ll_diff.release()
    if (
        ll_diff.as_str().len > 4096
        or not object_bool(ll_object, "diff_truncated", "repair long-line json preview")
        or not ll_diff.as_str().contains_substring("fragment line 2 bytes ")
        or not ll_diff.as_str().contains_substring("; edit ")
        or not ll_diff.as_str().contains_substring("var points")
        or not ll_diff.as_str().contains_substring("let points")
    ):
        common_mod.die(1, "repair long-line json preview: fragment marker or bounded diff missing")


function exercise_query_discovery_cases(root: str, self_bin: str) -> void:
    var pkg_path = path_ops.join(root, "qdiscovery")
    defer: pkg_path.release()
    var pkg = string.String.from_str(pkg_path.as_str())
    defer: pkg.release()
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"demo\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        pkg.as_str(), "src/util.mt",
        "## Ghi chú: ờ 😀.\npublic function helper(value: int) -> int:\n    return value + 1\n",
    )
    write_repo_file(
        pkg.as_str(), "src/other.mt",
        "public function helper(value: int) -> int:\n    return value\n",
    )
    write_repo_file(
        pkg.as_str(), "src/app.mt",
        "import util as u\n\ninterface Greeter:\n    function greet(name: str) -> str\n\ninterface Unused:\n    function unused() -> int\n\nstruct En:\n    prefix: str\n\nextending En:\n    public function greet(name: str) -> str:\n        return \"en\"\n\nstruct Fr implements Greeter:\n    prefix: str\n\nextending Fr:\n    public function greet(name: str) -> str:\n        return \"fr\"\n\nfunction id_value[T](value: T) -> T:\n    return value\n\npublic function direct() -> int:\n    return u.helper(1) + u.helper(2)\n\npublic function call_method(e: ref[En]) -> str:\n    return e.greet(\"e\")\n\npublic function generic_call() -> int:\n    return id_value[int](7)\n\npublic function recurse(n: int) -> int:\n    if n <= 1:\n        return 1\n    return recurse(n - 1)\n\nfunction callable_target() -> int:\n    return 3\n\npublic function callable_value_use() -> int:\n    let callback: fn () -> int = callable_target\n    return callback()\n\npublic function dyn_call(g: dyn[Greeter]) -> str:\n    return g.greet(\"x\")\n",
    )
    write_repo_file(
        pkg.as_str(), "packages/subpkg/package.toml",
        "[package]\nname = \"subpkg\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        pkg.as_str(), "packages/subpkg/src/sub.mt",
        "public function sub_value() -> int:\n    return 1\n",
    )
    write_repo_file(
        root, "standalone.mt",
        "public function standalone_value() -> int:\n    return 1\n",
    )
    write_repo_file(
        pkg.as_str(), "tests/app_test.mt",
        "import app\n\n\n@[test]\nfunction test_direct() -> void:\n    expect_eq(app.direct(), 5)\n",
    )
    write_repo_file(pkg.as_str(), "tests/reject.mt", "# expect-error: parse error\nfunction broken( ->\n")
    var many = string.String.create()
    defer: many.release()
    many.append("import util as u\n\n\npublic function many() -> int:\n    return ")
    var mi: ptr_uint = 0
    while mi < 24:
        if mi > 0:
            many.append(" + ")
        many.append("u.helper(1)")
        mi += 1
    many.append("\n")
    write_repo_file(pkg.as_str(), "src/many.mt", many.as_str())

    # Project discovery: relocation-independent, stable paths and explicit
    # file-target/budget gaps.
    let project_parent = run_cli(
        root, self_bin, array[str, 5]("query", "project", "qdiscovery", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(project_parent))
    let project_value = parse_json_capture(ref_of(project_parent), "query project", 0)
    defer: json.release_value(project_value)
    let project_object = require_object(project_value, "query project")
    if (
        not object_bool(project_object, "ok", "query project")
        or not object_bool(project_object, "complete", "query project")
    ):
        common_mod.die(1, "query project: expected complete success")
    let project_field = object_object(project_object, "project", "query project")
    var project_package = object_string(project_field, "package", "query project")
    defer: project_package.release()
    if not project_package.as_str().equal("demo"):
        common_mod.die(1, "query project: wrong package")
    let active_modules = object_array(project_field, "active_modules", "query project")
    if not array_has_string_field(active_modules, "path", "src/app.mt"):
        common_mod.die(1, "query project: missing active module")
    let tests_field = object_object(project_field, "tests", "query project")
    let test_files = object_array(tests_field, "files", "query project")
    if (
        not array_has_string(test_files, "tests/app_test.mt")
        or not array_has_string(test_files, "tests/reject.mt")
        or object_number_int(tests_field, "expect_error_files", "query project") != 1
        or not project_parent.stdout.as_str().contains_substring(
            "\"path\":\"tests/app_test.mt\",\"kind\":\"source\",\"has_tests\":true"
        )
        or not project_parent.stdout.as_str().contains_substring(
            "\"path\":\"tests/reject.mt\",\"kind\":\"expect-error\",\"has_tests\":false"
        )
    ):
        common_mod.die(1, "query project: test/expect-error scope mismatch")
    let project_build = object_object(project_field, "build", "query project")
    if not object_bool(project_build, "build_inputs_complete", "query project"):
        common_mod.die(1, "query project: build input coverage incomplete")
    if (
        project_parent.stdout.as_str().contains_substring(root)
        or not project_parent.stdout.as_str().is_valid_utf8()
    ):
        common_mod.die(1, "query project: host path leaked or invalid UTF-8")
    let project_local = run_cli(
        pkg.as_str(), self_bin, array[str, 4]("query", "project", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(project_local))
    require_rc(ref_of(project_local), "query project relative cwd", 0)
    if (
        project_parent.stdout.len != project_local.stdout.len
        or not project_parent.stdout.as_str().equal(project_local.stdout.as_str())
    ):
        common_mod.die(1, "query project: relocation changed output")
    let project_bounded = run_cli(
        pkg.as_str(), self_bin,
        array[str, 6]("query", "project", "--max-bytes", "1536", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(project_bounded))
    let pb_value = parse_json_capture(ref_of(project_bounded), "query project bounded", 0)
    defer: json.release_value(pb_value)
    let pb_object = require_object(pb_value, "query project bounded")
    let pb_budget = object_object(pb_object, "budget", "query project bounded")
    if project_bounded.stdout.len > 1536 or not object_bool(pb_budget, "truncated", "query project bounded"):
        common_mod.die(1, "query project bounded: budget contract failed")
    let project_small = run_cli(
        pkg.as_str(), self_bin,
        array[str, 6]("query", "project", "--max-bytes", "1200", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(project_small))
    let ps_value = parse_json_capture(ref_of(project_small), "query project min budget", 1)
    defer: json.release_value(ps_value)
    let ps_object = require_object(ps_value, "query project min budget")
    let ps_diags = object_array(ps_object, "diagnostics", "query project min budget")
    if not array_has_string_field(ps_diags, "code", "query/budget-too-small"):
        common_mod.die(1, "query project min budget: missing diagnostic")
    let nested_project = run_cli(
        root, self_bin,
        array[str, 5]("query", "project", "qdiscovery/packages/subpkg", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nested_project))
    let np_value = parse_json_capture(ref_of(nested_project), "query nested project", 0)
    defer: json.release_value(np_value)
    let np_object = require_object(np_value, "query nested project")
    let np_scope = object_object(np_object, "scope", "query nested project")
    var np_package = object_string(np_scope, "package", "query nested project")
    defer: np_package.release()
    let np_project = object_object(np_object, "project", "query nested project")
    let np_modules = object_array(np_project, "active_modules", "query nested project")
    if (
        not np_package.as_str().equal("subpkg")
        or not array_has_string_field(np_modules, "path", "src/sub.mt")
        or nested_project.stdout.as_str().contains_substring(root)
    ):
        common_mod.die(1, "query nested project: nested package resolution mismatch")
    let standalone_project = run_cli(
        root, self_bin,
        array[str, 7](
            "query", "project", "standalone.mt", "-I", ".", "--format", "json"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(standalone_project))
    let sp_value = parse_json_capture(ref_of(standalone_project), "query standalone project", 0)
    defer: json.release_value(sp_value)
    let sp_object = require_object(sp_value, "query standalone project")
    let sp_gaps = object_array(sp_object, "coverage_gaps", "query standalone project")
    if (
        not object_bool(sp_object, "ok", "query standalone project")
        or object_bool(sp_object, "complete", "query standalone project")
        or not array_has_string_field(sp_gaps, "code", "query/file-target")
        or not standalone_project.stdout.as_str().contains_substring("\"package\":null")
        or standalone_project.stdout.as_str().contains_substring(root)
        or not standalone_project.stdout.as_str().is_valid_utf8()
    ):
        common_mod.die(1, "query standalone project: explicit file-target gap contract failed")
    let standalone_human = run_cli(
        root, self_bin,
        array[str, 7]("query", "project", "standalone.mt", "-I", ".", "--format", "human").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(standalone_human))
    require_rc(ref_of(standalone_human), "query standalone project human", 0)
    if not standalone_human.stdout.as_str().contains_substring("coverage gap [query/file-target]"):
        common_mod.die(1, "query standalone project human: missing file-target gap")

    # Direct caller/callee edges and cross-check with references.
    let callers_capture = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callers", "util.helper", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_capture))
    let callers_value = parse_json_capture(ref_of(callers_capture), "query callers", 0)
    defer: json.release_value(callers_value)
    let callers_object = require_object(callers_value, "query callers")
    let callers_array = object_array(callers_object, "callers", "query callers")
    let callers_counts = object_object(callers_object, "counts", "query callers")
    if (
        array_len(callers_array) != 26
        or object_number_int(callers_counts, "matched", "query callers") != 26
        or not array_has_string_field(callers_array, "caller", "app.direct")
        or not array_has_string_field(callers_array, "callee", "util.helper")
        or not array_has_string_field(callers_array, "reason", "imported-alias")
        or not array_has_string_field(callers_array, "kind", "call")
        or not array_has_string_field(callers_array, "certainty", "proven")
        or not callers_capture.stdout.as_str().contains_substring("\"origin\":{\"path\":\"src/app.mt\"")
        or not callers_capture.stdout.as_str().contains_substring("ờ 😀")
        or not callers_capture.stdout.as_str().is_valid_utf8()
        or callers_capture.stdout.as_str().contains_substring(root)
    ):
        common_mod.die(1, "query callers: edge contract mismatch")
    let callers_relocated = run_cli(
        root, self_bin,
        array[str, 6](
            "query", "callers", "util.helper", "qdiscovery", "--format", "json"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_relocated))
    require_rc(ref_of(callers_relocated), "query callers relocated", 0)
    if (
        callers_relocated.stdout.len != callers_capture.stdout.len
        or not callers_relocated.stdout.as_str().equal(callers_capture.stdout.as_str())
    ):
        common_mod.die(1, "query callers: relocation changed output")
    let callers_repeat = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callers", "util.helper", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_repeat))
    require_rc(ref_of(callers_repeat), "query callers repeat", 0)
    if (
        callers_repeat.stdout.len != callers_capture.stdout.len
        or not callers_repeat.stdout.as_str().equal(callers_capture.stdout.as_str())
    ):
        common_mod.die(1, "query callers: repeated output is not deterministic")
    let refs_capture = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "references", "util.helper", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(refs_capture))
    let refs_value = parse_json_capture(ref_of(refs_capture), "query references cross-check", 0)
    defer: json.release_value(refs_value)
    let refs_object = require_object(refs_value, "query references cross-check")
    let refs_counts = object_object(refs_object, "counts", "query references cross-check")
    if object_number_int(refs_counts, "calls", "query references cross-check") != 26:
        common_mod.die(1, "query callers: disagrees with references call count")
    let callers_bounded = run_cli(
        pkg.as_str(), self_bin,
        array[str, 7](
            "query", "callers", "util.helper", "--max-bytes", "1536", "--format", "json"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_bounded))
    let cb_value = parse_json_capture(ref_of(callers_bounded), "query callers bounded", 0)
    defer: json.release_value(cb_value)
    let cb_object = require_object(cb_value, "query callers bounded")
    let cb_budget = object_object(cb_object, "budget", "query callers bounded")
    let cb_counts = object_object(cb_object, "counts", "query callers bounded")
    if (
        callers_bounded.stdout.len > 1536
        or not object_bool(cb_budget, "truncated", "query callers bounded")
        or object_bool(cb_object, "complete", "query callers bounded")
        or object_number_int(cb_counts, "returned", "query callers bounded") >= 26
    ):
        common_mod.die(1, "query callers bounded: truncation contract failed")
    let callers_human = run_cli(
        pkg.as_str(), self_bin,
        array[str, 3]("query", "callers", "util.helper").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_human))
    require_rc(ref_of(callers_human), "query callers human", 0)
    if not callers_human.stdout.as_str().contains_substring("callers of util.helper"):
        common_mod.die(1, "query callers human: missing header")
    let callers_human_bounded = run_cli(
        pkg.as_str(), self_bin,
        array[str, 7](
            "query", "callers", "util.helper", "--max-bytes", "1536", "--format", "human"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_human_bounded))
    require_rc(ref_of(callers_human_bounded), "query callers human bounded", 0)
    if (
        callers_human_bounded.stdout.len > 1536
        or not callers_human_bounded.stdout.as_str().is_valid_utf8()
        or not callers_human_bounded.stdout.as_str().contains_substring("omitted ")
        or not callers_human_bounded.stdout.as_str().contains_substring("rerun with a larger budget")
    ):
        common_mod.die(1, "query callers human bounded: omission contract failed")
    let ambiguous = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callers", "helper", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ambiguous))
    let amb_value = parse_json_capture(ref_of(ambiguous), "query callers ambiguous", 1)
    defer: json.release_value(amb_value)
    let amb_object = require_object(amb_value, "query callers ambiguous")
    let amb_diags = object_array(amb_object, "diagnostics", "query callers ambiguous")
    if not array_has_string_field(amb_diags, "code", "query/ambiguous-target"):
        common_mod.die(1, "query callers ambiguous: missing diagnostic")
    let callees_direct = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callees", "app.direct", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callees_direct))
    let cd_value = parse_json_capture(ref_of(callees_direct), "query callees direct", 0)
    defer: json.release_value(cd_value)
    let cd_object = require_object(cd_value, "query callees direct")
    let cd_array = object_array(cd_object, "callees", "query callees direct")
    if array_len(cd_array) != 2 or not object_bool(cd_object, "complete", "query callees direct"):
        common_mod.die(1, "query callees direct: edge count or completeness mismatch")
    let callees_method = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callees", "app.call_method", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callees_method))
    let cm_value = parse_json_capture(ref_of(callees_method), "query callees method", 0)
    defer: json.release_value(cm_value)
    let cm_object = require_object(cm_value, "query callees method")
    let cm_array = object_array(cm_object, "callees", "query callees method")
    if (
        array_len(cm_array) != 1
        or not array_has_string_field(cm_array, "reason", "method-call")
        or not array_has_string_field(cm_array, "callee", "app.En.greet")
    ):
        common_mod.die(1, "query callees method: method edge mismatch")
    let callees_generic = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callees", "app.generic_call", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callees_generic))
    let cg_value = parse_json_capture(ref_of(callees_generic), "query callees generic", 0)
    defer: json.release_value(cg_value)
    let cg_object = require_object(cg_value, "query callees generic")
    let cg_array = object_array(cg_object, "callees", "query callees generic")
    if not array_has_string_field(cg_array, "reason", "specialized-direct-call"):
        common_mod.die(1, "query callees generic: specialization edge mismatch")
    let callers_recursive = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callers", "app.recurse", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_recursive))
    let cr_value = parse_json_capture(ref_of(callers_recursive), "query callers recursive", 0)
    defer: json.release_value(cr_value)
    let cr_object = require_object(cr_value, "query callers recursive")
    let cr_array = object_array(cr_object, "callers", "query callers recursive")
    if array_len(cr_array) != 1 or not array_has_string_field(cr_array, "caller", "app.recurse"):
        common_mod.die(1, "query callers recursive: recursion edge mismatch")
    let callees_unresolved = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callees", "app.callable_value_use", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callees_unresolved))
    let cu_value = parse_json_capture(ref_of(callees_unresolved), "query callees unresolved", 0)
    defer: json.release_value(cu_value)
    let cu_object = require_object(cu_value, "query callees unresolved")
    let cu_array = object_array(cu_object, "callees", "query callees unresolved")
    let cu_gaps = object_array(cu_object, "coverage_gaps", "query callees unresolved")
    if (
        object_bool(cu_object, "complete", "query callees unresolved")
        or array_len(cu_array) != 1
        or not array_has_string_field(cu_array, "certainty", "possible")
        or not array_has_string_field(cu_array, "reason", "callable-local")
        or not array_has_string_field(cu_array, "callee", "app.callable_target")
        or not array_has_string_field(cu_gaps, "code", "query/possible-callees")
        or array_has_string_field(cu_gaps, "code", "query/unresolved-callees")
    ):
        common_mod.die(1, "query callees unresolved: resolved callback contract failed")
    let callers_value_use = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callers", "app.callable_target", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_value_use))
    let cv_value = parse_json_capture(ref_of(callers_value_use), "query callers value", 0)
    defer: json.release_value(cv_value)
    let cv_object = require_object(cv_value, "query callers value")
    let cv_array = object_array(cv_object, "callers", "query callers value")
    let cv_gaps = object_array(cv_object, "coverage_gaps", "query callers value")
    if (
        not object_bool(cv_object, "complete", "query callers value")
        or array_len(cv_array) != 1
        or not array_has_string_field(cv_array, "caller", "app.callable_value_use")
        or not array_has_string_field(cv_array, "certainty", "possible")
        or not array_has_string_field(cv_array, "reason", "callable-local")
        or array_len(cv_gaps) != 0
    ):
        common_mod.die(1, "query callers value: resolved callback caller contract failed")

    # Implementations: proven mappings, unknown dispatch, no-results,
    # unsupported target and negative lookup.
    let impl_capture = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "implementations", "app.Greeter", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_capture))
    let impl_value = parse_json_capture(ref_of(impl_capture), "query implementations", 0)
    defer: json.release_value(impl_value)
    let impl_object = require_object(impl_value, "query implementations")
    let impl_counts = object_object(impl_object, "counts", "query implementations")
    let impl_array = object_array(impl_object, "implementations", "query implementations")
    let unknown_array = object_array(impl_object, "unknown_dispatch", "query implementations")
    let impl_gaps = object_array(impl_object, "coverage_gaps", "query implementations")
    if (
        object_bool(impl_object, "complete", "query implementations")
        or object_number_int(impl_counts, "implementors", "query implementations") != 1
        or object_number_int(impl_counts, "implementations", "query implementations") != 1
        or object_number_int(impl_counts, "unknown_dispatch", "query implementations") != 1
        or array_len(impl_array) != 1
        or array_len(unknown_array) != 1
        or not array_has_string_field(impl_gaps, "code", "query/dynamic-dispatch-unknown")
        or not impl_capture.stdout.as_str().contains_substring("\"qualified_name\":\"app.Fr.greet\"")
        or not impl_capture.stdout.as_str().contains_substring("\"container\":\"app.dyn_call\"")
    ):
        common_mod.die(1, "query implementations: mapping or unknown-dispatch contract failed")
    let impl_method = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "implementations", "app.Greeter.greet", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_method))
    let im_value = parse_json_capture(ref_of(impl_method), "query implementations method", 0)
    defer: json.release_value(im_value)
    let im_object = require_object(im_value, "query implementations method")
    let im_counts = object_object(im_object, "counts", "query implementations method")
    if object_number_int(im_counts, "implementations", "query implementations method") != 1:
        common_mod.die(1, "query implementations method: mapping missing")
    let impl_unused = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "implementations", "app.Unused", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_unused))
    let iu_value = parse_json_capture(ref_of(impl_unused), "query implementations no-results", 0)
    defer: json.release_value(iu_value)
    let iu_object = require_object(iu_value, "query implementations no-results")
    let iu_counts = object_object(iu_object, "counts", "query implementations no-results")
    if (
        not object_bool(iu_object, "complete", "query implementations no-results")
        or object_number_int(iu_counts, "implementors", "query implementations no-results") != 0
    ):
        common_mod.die(1, "query implementations no-results: expected distinct empty success")
    let impl_unsupported = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "implementations", "app.En", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_unsupported))
    let ius_value = parse_json_capture(ref_of(impl_unsupported), "query implementations unsupported", 1)
    defer: json.release_value(ius_value)
    let ius_object = require_object(ius_value, "query implementations unsupported")
    let ius_diags = object_array(ius_object, "diagnostics", "query implementations unsupported")
    if not array_has_string_field(ius_diags, "code", "query/implementations-unsupported"):
        common_mod.die(1, "query implementations unsupported: missing diagnostic")
    let impl_human = run_cli(
        pkg.as_str(), self_bin,
        array[str, 3]("query", "implementations", "app.Greeter").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_human))
    require_rc(ref_of(impl_human), "query implementations human", 0)
    if not impl_human.stdout.as_str().contains_substring("implementations of app.Greeter"):
        common_mod.die(1, "query implementations human: missing header")
    let impl_bounded = run_cli(
        pkg.as_str(), self_bin,
        array[str, 7](
            "query", "implementations", "app.Greeter", "--max-bytes", "1536", "--format", "json"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_bounded))
    let ib_value = parse_json_capture(ref_of(impl_bounded), "query implementations bounded", 0)
    defer: json.release_value(ib_value)
    let ib_object = require_object(ib_value, "query implementations bounded")
    let ib_budget = object_object(ib_object, "budget", "query implementations bounded")
    let ib_omitted = object_object(ib_budget, "omitted", "query implementations bounded")
    if (
        impl_bounded.stdout.len > 1536
        or not object_bool(ib_budget, "truncated", "query implementations bounded")
        or object_bool(ib_object, "complete", "query implementations bounded")
        or (
            object_number_int(ib_omitted, "implementors", "query implementations bounded") == 0
            and object_number_int(ib_omitted, "implementations", "query implementations bounded") == 0
            and object_number_int(ib_omitted, "unknown_dispatch", "query implementations bounded") == 0
        )
    ):
        common_mod.die(1, "query implementations bounded: truncation contract failed")
    let impl_missing = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "callers", "app.missing", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_missing))
    let ims_value = parse_json_capture(ref_of(impl_missing), "query callers missing", 1)
    defer: json.release_value(ims_value)
    let ims_object = require_object(ims_value, "query callers missing")
    let ims_diags = object_array(ims_object, "diagnostics", "query callers missing")
    if not array_has_string_field(ims_diags, "code", "query/target-not-found"):
        common_mod.die(1, "query callers missing: missing diagnostic")
    let max_old = run_cli(
        pkg.as_str(), self_bin,
        array[str, 7]("query", "symbol", "app.direct", "--max-bytes", "2000", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(max_old))
    require_rc(ref_of(max_old), "query symbol max-bytes rejected", 1)
    if max_old.stdout.len != 0 or max_old.stderr.as_str().len == 0:
        common_mod.die(1, "query symbol max-bytes: expected syntax error on stderr")
    let unknown_sub = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("query", "bogus", "app.direct", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(unknown_sub))
    require_rc(ref_of(unknown_sub), "query unknown subcommand rejected", 1)
    if unknown_sub.stdout.len != 0 or unknown_sub.stderr.as_str().len == 0:
        common_mod.die(1, "query unknown subcommand: expected syntax error on stderr")

    # Cross-check against existing services on the same snapshot.
    let context_check = run_cli(
        pkg.as_str(), self_bin,
        array[str, 8](
            "context", "app.direct", "--depth", "2", "--max-bytes", "32768", "--format", "json"
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(context_check))
    let cx_value = parse_json_capture(ref_of(context_check), "query discovery context check", 0)
    defer: json.release_value(cx_value)
    let cx_object = require_object(cx_value, "query discovery context check")
    let cx_callees = object_array(cx_object, "callees", "query discovery context check")
    if array_len(cx_callees) != 2:
        common_mod.die(1, "query discovery context check: callee count disagrees with query")
    let impact_check = run_cli(
        pkg.as_str(), self_bin,
        array[str, 4]("impact", "util.helper", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact_check))
    let ic_value = parse_json_capture(ref_of(impact_check), "query discovery impact check", 0)
    defer: json.release_value(ic_value)
    let ic_object = require_object(ic_value, "query discovery impact check")
    let ic_affected = object_object(ic_object, "affected", "query discovery impact check")
    let ic_files = object_array(ic_affected, "files", "query discovery impact check")
    if not array_has_string(ic_files, "src/app.mt"):
        common_mod.die(1, "query discovery impact check: missing caller file")


function append_repeated_calls(
    target: ref[string.String],
    expression: str,
    count: ptr_uint,
) -> void:
    var index: ptr_uint = 0
    while index < count:
        if index > 0:
            target.append(" + ")
        target.append(expression)
        index += 1


function write_retry_query_fixture(base: str) -> void:
    write_repo_file(
        base, "mono/package.toml",
        "[package]\nname = \"mono\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    var root_calls = string.String.create()
    defer: root_calls.release()
    append_repeated_calls(ref_of(root_calls), "root_target()", 24)
    var root_source = string.String.create()
    defer: root_source.release()
    root_source.append(
        "public function root_target() -> int:\n    return 1\n\npublic function root_many() -> int:\n    return ",
    )
    root_source.append(root_calls.as_str())
    root_source.append("\n")
    write_repo_file(base, "mono/src/root.mt", root_source.as_str())

    var standalone_calls = string.String.create()
    defer: standalone_calls.release()
    append_repeated_calls(ref_of(standalone_calls), "standalone_target()", 24)
    var standalone_source = string.String.create()
    defer: standalone_source.release()
    standalone_source.append(
        "public function standalone_target() -> int:\n    return 1\n\npublic function standalone_many() -> int:\n    return ",
    )
    standalone_source.append(standalone_calls.as_str())
    standalone_source.append("\n")
    write_repo_file(base, "standalone.mt", standalone_source.as_str())

    write_repo_file(
        base, "mono/packages/game/package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        base, "mono/packages/game/package.lock",
        "schema_version = 3\nroot_package = \"game\"\nroot_package_id = \"0a1ee89d4605098d81146de094734b405dc6da9cbf48edaf42230c2b430c6778\"\n\n[[package]]\nname = \"game\"\nkind = \"library\"\nversion = \"0.1.0\"\ninstance_id = \"0a1ee89d4605098d81146de094734b405dc6da9cbf48edaf42230c2b430c6778\"\nsource_kind = \"path\"\nsource_path = \".\"\nmanifest_path = \"package.toml\"\nsource_root = \"src\"\ndependencies = []\ndependency_ids = []\n",
    )
    write_repo_file(
        base, "mono/packages/game/src/util.mt",
        "## Ghi chú: ờ 😀.\npublic function helper(value: int) -> int:\n    return value + 1\n",
    )
    var helper_calls = string.String.create()
    defer: helper_calls.release()
    append_repeated_calls(ref_of(helper_calls), "u.helper(0)", 24)
    var many_source = string.String.create()
    defer: many_source.release()
    many_source.append("import util as u\n\n\npublic function many() -> int:\n    return ")
    many_source.append(helper_calls.as_str())
    many_source.append("\n")
    write_repo_file(base, "mono/packages/game/src/many.mt", many_source.as_str())

    var app_source = string.String.create()
    defer: app_source.release()
    app_source.append(
        "import util as u\n\n\ninterface Greeter:\n    function greet(name: str) -> str\n\n",
    )
    let struct_names = array[str, 10](
        "G0", "G1", "G2", "G3", "G4", "G5", "G6", "G7", "G8", "G9",
    )
    var si: ptr_uint = 0
    while si < 10:
        let struct_name = struct_names[si]
        app_source.append("struct ")
        app_source.append(struct_name)
        app_source.append(" implements Greeter:\n    x: int\n\nextending ")
        app_source.append(struct_name)
        app_source.append(":\n    public function greet(name: str) -> str:\n        return \"x\"\n\n")
        si += 1
    app_source.append(
        "public function direct() -> int:\n    return u.helper(1) + u.helper(2)\n\npublic function dyn_call(g: dyn[Greeter]) -> str:\n    return g.greet(\"x\")\n\npublic function dyn_many(g: dyn[Greeter]) -> str:\n    let a = g.greet(\"x\")\n    let b = g.greet(\"y\")\n    return a + b\n",
    )
    write_repo_file(base, "mono/packages/game/src/app.mt", app_source.as_str())

    var other_calls = string.String.create()
    defer: other_calls.release()
    append_repeated_calls(ref_of(other_calls), "other()", 24)
    var unit_source = string.String.create()
    defer: unit_source.release()
    unit_source.append(
        "public function other() -> int:\n    return 0\n\npublic function use_other() -> int:\n    return ",
    )
    unit_source.append(other_calls.as_str())
    unit_source.append("\n")
    let unit_paths = array[str, 12](
        "mono/packages/game/src/unit0.mt", "mono/packages/game/src/unit1.mt",
        "mono/packages/game/src/unit2.mt", "mono/packages/game/src/unit3.mt",
        "mono/packages/game/src/unit4.mt", "mono/packages/game/src/unit5.mt",
        "mono/packages/game/src/unit6.mt", "mono/packages/game/src/unit7.mt",
        "mono/packages/game/src/unit8.mt", "mono/packages/game/src/unit9.mt",
        "mono/packages/game/src/unit10.mt", "mono/packages/game/src/unit11.mt",
    )
    var ui: ptr_uint = 0
    while ui < 12:
        write_repo_file(base, unit_paths[ui], unit_source.as_str())
        ui += 1

    write_repo_file(
        base, "mono/packages/game u😀/package.toml",
        "[package]\nname = \"spacey\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_repo_file(
        base, "mono/packages/game u😀/src/helper.mt",
        "public function helper(value: int) -> int:\n    return value + 1\n",
    )
    var space_calls = string.String.create()
    defer: space_calls.release()
    append_repeated_calls(ref_of(space_calls), "h.helper(0)", 24)
    var space_main = string.String.create()
    defer: space_main.release()
    space_main.append("import helper as h\n\n\npublic function main() -> int:\n    return ")
    space_main.append(space_calls.as_str())
    space_main.append("\n")
    write_repo_file(base, "mono/packages/game u😀/src/main.mt", space_main.as_str())


function exercise_query_retry_and_bounded_errors(root: str, self_bin: str) -> void:
    var base_path = path_ops.join(root, "retryquery")
    defer: base_path.release()
    var base = string.String.from_str(base_path.as_str())
    defer: base.release()
    write_retry_query_fixture(base.as_str())

    var game_path = path_ops.join(base.as_str(), "mono/packages/game")
    defer: game_path.release()
    var game_src_path = path_ops.join(game_path.as_str(), "src")
    defer: game_src_path.release()

    # Project discovery with lock modes and explicit platform: bounded output
    # retains full counts, complete argv and replays to complete.
    var project_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 9](
            "query", "project", "mono/packages/game", "--format", "json",
            "--locked", "--frozen", "--platform", "linux",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(project_full_cap))
    let project_full_val = parse_json_capture(
        ref_of(project_full_cap), "project full", 0,
    )
    defer: json.release_value(project_full_val)
    let project_full_obj = require_object(project_full_val, "project full")
    if not object_bool(project_full_obj, "complete", "project full"):
        common_mod.die(1, "project full: expected complete result")
    let project_full_counts = object_object(project_full_obj, "counts", "project full")
    if object_number_int(project_full_counts, "active_modules", "project full") != 15:
        common_mod.die(1, "project full: expected 15 active modules")

    var project_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 11](
            "query", "project", "mono/packages/game", "--format", "json",
            "--max-bytes", "1536", "--locked", "--frozen", "--platform", "linux",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(project_bounded_cap))
    let project_bounded_val = parse_json_capture(
        ref_of(project_bounded_cap), "project bounded", 0,
    )
    let project_bounded_obj = require_object(project_bounded_val, "project bounded")
    let project_bounded_budget = object_object(
        project_bounded_obj, "budget", "project bounded",
    )
    let project_bounded_counts = object_object(
        project_bounded_obj, "counts", "project bounded",
    )
    if (
        project_bounded_cap.stdout.len > 1536
        or project_bounded_cap.stdout.as_str().contains_substring(root)
        or object_bool(project_bounded_obj, "complete", "project bounded")
        or not object_bool(project_bounded_budget, "truncated", "project bounded")
    ):
        common_mod.die(1, "project bounded: budget/count contract failed")
    require_same_count(
        project_full_counts, project_bounded_counts, "active_modules", "project bounded",
    )
    require_same_count(
        project_full_counts, project_bounded_counts, "dependencies", "project bounded",
    )
    require_same_count(
        project_full_counts, project_bounded_counts, "source_roots", "project bounded",
    )
    require_same_count(
        project_full_counts, project_bounded_counts, "test_files", "project bounded",
    )
    require_same_count(
        project_full_counts, project_bounded_counts, "build_inputs", "project bounded",
    )
    let project_bounded_omitted = object_object(
        project_bounded_budget, "omitted", "project bounded",
    )
    if object_number_int(project_bounded_omitted, "active_modules", "project bounded") == 0:
        common_mod.die(1, "project bounded: expected omitted active modules")
    let project_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, project_bounded_budget, 3072,
        array[str, 11](
            "query", "project", "mono/packages/game", "--format", "json",
            "--max-bytes", "3072", "--locked", "--frozen", "--platform", "linux",
        ).as_span(),
        true, "", "project retry",
    )
    defer: json.release_value(project_final_val)
    let project_final_obj = require_object(project_final_val, "project retry")
    let project_final_counts = object_object(project_final_obj, "counts", "project retry")
    require_same_count(
        project_full_counts, project_final_counts, "active_modules", "project retry",
    )
    require_same_count(
        project_full_counts, project_final_counts, "build_inputs", "project retry",
    )
    json.release_value(project_bounded_val)

    # Callers: Unicode/space-safe shell next, structured argv and growth to
    # final completeness with unchanged full counts.
    var callers_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 6](
            "query", "callers", "util.helper", "mono/packages/game", "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_full_cap))
    let callers_full_val = parse_json_capture(ref_of(callers_full_cap), "callers full", 0)
    defer: json.release_value(callers_full_val)
    let callers_full_obj = require_object(callers_full_val, "callers full")
    let callers_full_counts = object_object(callers_full_obj, "counts", "callers full")
    if (
        not callers_full_cap.stdout.as_str().is_valid_utf8()
        or not callers_full_cap.stdout.as_str().contains_substring("ờ 😀")
        or callers_full_cap.stdout.as_str().contains_substring(root)
        or not object_bool(callers_full_obj, "complete", "callers full")
    ):
        common_mod.die(1, "callers full: UTF-8/path/complete contract failed")

    var callers_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "util.helper", "mono/packages/game",
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callers_bounded_cap))
    let callers_bounded_val = parse_json_capture(
        ref_of(callers_bounded_cap), "callers bounded", 0,
    )
    let callers_bounded_obj = require_object(callers_bounded_val, "callers bounded")
    let callers_bounded_budget = object_object(
        callers_bounded_obj, "budget", "callers bounded",
    )
    let callers_bounded_counts = object_object(
        callers_bounded_obj, "counts", "callers bounded",
    )
    if (
        callers_bounded_cap.stdout.len > 1536
        or not callers_bounded_cap.stdout.as_str().is_valid_utf8()
        or callers_bounded_cap.stdout.as_str().contains_substring(root)
        or object_bool(callers_bounded_obj, "complete", "callers bounded")
        or not object_bool(callers_bounded_budget, "truncated", "callers bounded")
    ):
        common_mod.die(1, "callers bounded: byte/UTF-8/complete contract failed")
    var callers_next = object_string(callers_bounded_budget, "next", "callers bounded")
    defer: callers_next.release()
    if not callers_next.as_str().equal(
        "mtc query callers util.helper mono/packages/game --format json --max-bytes 3072"
    ):
        common_mod.die(1, "callers bounded: shell next hint mismatch")
    require_same_count(
        callers_full_counts, callers_bounded_counts, "matched", "callers bounded",
    )
    require_same_count(
        callers_full_counts, callers_bounded_counts, "proven", "callers bounded",
    )
    let callers_bounded_returned = object_number_int(
        callers_bounded_counts, "returned", "callers bounded",
    )
    let callers_bounded_omitted = object_number_int(
        callers_bounded_counts, "omitted", "callers bounded",
    )
    if (
        callers_bounded_returned <= 0
        or callers_bounded_omitted <= 0
        or callers_bounded_returned + callers_bounded_omitted
        != object_number_int(callers_full_counts, "matched", "callers bounded")
    ):
        common_mod.die(1, "callers bounded: returned/omitted counts inconsistent")
    let callers_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, callers_bounded_budget, 3072,
        array[str, 8](
            "query", "callers", "util.helper", "mono/packages/game",
            "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        true, "", "callers retry",
    )
    defer: json.release_value(callers_final_val)
    let callers_final_obj = require_object(callers_final_val, "callers retry")
    let callers_final_counts = object_object(callers_final_obj, "counts", "callers retry")
    require_same_count(
        callers_full_counts, callers_final_counts, "matched", "callers retry",
    )
    require_same_count(
        callers_full_counts, callers_final_counts, "proven", "callers retry",
    )
    if (
        object_number_int(callers_final_counts, "returned", "callers retry")
        != object_number_int(callers_full_counts, "matched", "callers retry")
        or object_number_int(callers_final_counts, "omitted", "callers retry") != 0
    ):
        common_mod.die(1, "callers retry: final response not complete")
    json.release_value(callers_bounded_val)

    # Monorepo-root package operand.
    var root_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 6](
            "query", "callers", "root.root_target", "mono", "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(root_full_cap))
    let root_full_val = parse_json_capture(ref_of(root_full_cap), "mono-root full", 0)
    defer: json.release_value(root_full_val)
    let root_full_obj = require_object(root_full_val, "mono-root full")
    let root_full_counts = object_object(root_full_obj, "counts", "mono-root full")
    if not object_bool(root_full_obj, "complete", "mono-root full"):
        common_mod.die(1, "mono-root full: expected complete result")
    var root_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "root.root_target", "mono",
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(root_bounded_cap))
    let root_bounded_val = parse_json_capture(ref_of(root_bounded_cap), "mono-root bounded", 0)
    let root_bounded_obj = require_object(root_bounded_val, "mono-root bounded")
    let root_bounded_budget = object_object(root_bounded_obj, "budget", "mono-root bounded")
    let root_bounded_counts = object_object(root_bounded_obj, "counts", "mono-root bounded")
    if (
        root_bounded_cap.stdout.len > 1536
        or not object_bool(root_bounded_budget, "truncated", "mono-root bounded")
    ):
        common_mod.die(1, "mono-root bounded: truncation contract failed")
    require_same_count(root_full_counts, root_bounded_counts, "matched", "mono-root bounded")
    let root_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, root_bounded_budget, 3072,
        array[str, 8](
            "query", "callers", "root.root_target", "mono",
            "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        true, "", "mono-root retry",
    )
    defer: json.release_value(root_final_val)
    let root_final_obj = require_object(root_final_val, "mono-root retry")
    let root_final_counts = object_object(root_final_obj, "counts", "mono-root retry")
    require_same_count(root_full_counts, root_final_counts, "matched", "mono-root retry")
    json.release_value(root_bounded_val)

    # Callees with `--path` option preserved verbatim, including its value.
    var callees_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 7](
            "query", "callees", "many.many", "--path", "mono/packages/game",
            "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callees_full_cap))
    let callees_full_val = parse_json_capture(ref_of(callees_full_cap), "callees full", 0)
    defer: json.release_value(callees_full_val)
    let callees_full_obj = require_object(callees_full_val, "callees full")
    let callees_full_counts = object_object(callees_full_obj, "counts", "callees full")
    if not object_bool(callees_full_obj, "complete", "callees full"):
        common_mod.die(1, "callees full: expected complete result")
    var callees_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 9](
            "query", "callees", "many.many", "--path", "mono/packages/game",
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(callees_bounded_cap))
    let callees_bounded_val = parse_json_capture(ref_of(callees_bounded_cap), "callees bounded", 0)
    let callees_bounded_obj = require_object(callees_bounded_val, "callees bounded")
    let callees_bounded_budget = object_object(callees_bounded_obj, "budget", "callees bounded")
    let callees_bounded_counts = object_object(callees_bounded_obj, "counts", "callees bounded")
    if (
        callees_bounded_cap.stdout.len > 1536
        or not object_bool(callees_bounded_budget, "truncated", "callees bounded")
    ):
        common_mod.die(1, "callees bounded: truncation contract failed")
    require_same_count(callees_full_counts, callees_bounded_counts, "matched", "callees bounded")
    let callees_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, callees_bounded_budget, 3072,
        array[str, 9](
            "query", "callees", "many.many", "--path", "mono/packages/game",
            "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        true, "", "callees retry",
    )
    defer: json.release_value(callees_final_val)
    let callees_final_obj = require_object(callees_final_val, "callees retry")
    let callees_final_counts = object_object(callees_final_obj, "counts", "callees retry")
    require_same_count(callees_full_counts, callees_final_counts, "matched", "callees retry")
    json.release_value(callees_bounded_val)

    # Implementations: truncation resolves, while dynamic dispatch coverage
    # remains an explicit gap and complete stays false.
    var impl_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 6](
            "query", "implementations", "app.Greeter", "mono/packages/game",
            "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_full_cap))
    let impl_full_val = parse_json_capture(ref_of(impl_full_cap), "impl full", 0)
    defer: json.release_value(impl_full_val)
    let impl_full_obj = require_object(impl_full_val, "impl full")
    let impl_full_counts = object_object(impl_full_obj, "counts", "impl full")
    let impl_full_budget = object_object(impl_full_obj, "budget", "impl full")
    if (
        object_bool(impl_full_obj, "complete", "impl full")
        or object_bool(impl_full_budget, "truncated", "impl full")
        or object_number_int(impl_full_counts, "implementors", "impl full") != 10
        or not array_has_string_field(
            object_array(impl_full_obj, "coverage_gaps", "impl full"),
            "code", "query/dynamic-dispatch-unknown",
        )
    ):
        common_mod.die(1, "impl full: dynamic coverage contract failed")
    var impl_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "implementations", "app.Greeter", "mono/packages/game",
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impl_bounded_cap))
    let impl_bounded_val = parse_json_capture(ref_of(impl_bounded_cap), "impl bounded", 0)
    let impl_bounded_obj = require_object(impl_bounded_val, "impl bounded")
    let impl_bounded_budget = object_object(impl_bounded_obj, "budget", "impl bounded")
    let impl_bounded_counts = object_object(impl_bounded_obj, "counts", "impl bounded")
    if (
        impl_bounded_cap.stdout.len > 1536
        or not object_bool(impl_bounded_budget, "truncated", "impl bounded")
        or object_bool(impl_bounded_obj, "complete", "impl bounded")
    ):
        common_mod.die(1, "impl bounded: truncation/gap contract failed")
    require_same_count(impl_full_counts, impl_bounded_counts, "implementors", "impl bounded")
    require_same_count(impl_full_counts, impl_bounded_counts, "implementations", "impl bounded")
    require_same_count(impl_full_counts, impl_bounded_counts, "unknown_dispatch", "impl bounded")
    let impl_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, impl_bounded_budget, 3072,
        array[str, 8](
            "query", "implementations", "app.Greeter", "mono/packages/game",
            "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        false, "query/dynamic-dispatch-unknown", "impl retry",
    )
    defer: json.release_value(impl_final_val)
    let impl_final_obj = require_object(impl_final_val, "impl retry")
    let impl_final_counts = object_object(impl_final_obj, "counts", "impl retry")
    let impl_final_budget = object_object(impl_final_obj, "budget", "impl retry")
    let impl_final_omitted = object_object(impl_final_budget, "omitted", "impl retry")
    require_same_count(impl_full_counts, impl_final_counts, "implementors", "impl retry")
    require_same_count(impl_full_counts, impl_final_counts, "implementations", "impl retry")
    require_same_count(impl_full_counts, impl_final_counts, "unknown_dispatch", "impl retry")
    if (
        object_number_int(impl_final_omitted, "implementors", "impl retry") != 0
        or object_number_int(impl_final_omitted, "implementations", "impl retry") != 0
        or object_number_int(impl_final_omitted, "unknown_dispatch", "impl retry") != 0
    ):
        common_mod.die(1, "impl retry: final omissions not zero")
    json.release_value(impl_bounded_val)

    # Bounded ambiguous-target error: exact cap, truthful counts, actionable
    # diagnostic and structured retry argv; `--select 2` disambiguates.
    var amb_error_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "other", "mono/packages/game",
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(amb_error_cap))
    let amb_error_val = parse_json_capture(ref_of(amb_error_cap), "ambiguous bounded", 1)
    defer: json.release_value(amb_error_val)
    let amb_error_obj = require_object(amb_error_val, "ambiguous bounded")
    let amb_error_budget = object_object(amb_error_obj, "budget", "ambiguous bounded")
    let amb_error_counts = object_object(amb_error_obj, "counts", "ambiguous bounded")
    let amb_error_omitted = object_object(amb_error_budget, "omitted", "ambiguous bounded")
    if (
        amb_error_cap.stdout.len > 1536
        or not amb_error_cap.stdout.as_str().is_valid_utf8()
        or amb_error_cap.stdout.as_str().contains_substring(root)
        or not amb_error_cap.stdout.as_str().contains_substring("--select INDEX")
        or not array_has_string_field(
            object_array(amb_error_obj, "diagnostics", "ambiguous bounded"),
            "code", "query/ambiguous-target",
        )
    ):
        common_mod.die(1, "ambiguous bounded: error envelope contract failed")
    let amb_matched = object_number_int(amb_error_counts, "matched", "ambiguous bounded")
    let amb_returned = object_number_int(amb_error_counts, "returned", "ambiguous bounded")
    let amb_omitted = object_number_int(amb_error_counts, "omitted", "ambiguous bounded")
    if (
        amb_matched != 12
        or amb_returned <= 0
        or amb_omitted <= 0
        or amb_returned + amb_omitted != amb_matched
        or array_len(object_array(amb_error_obj, "candidates", "ambiguous bounded"))
        != ptr_uint<-amb_returned
        or object_number_int(amb_error_omitted, "candidates", "ambiguous bounded")
        != amb_omitted
    ):
        common_mod.die(1, "ambiguous bounded: candidate counts inconsistent")
    require_retry_argv_tokens(
        amb_error_budget, 3072,
        array[str, 8](
            "query", "callers", "other", "mono/packages/game",
            "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        "ambiguous bounded",
    )

    var select_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "other", "mono/packages/game",
            "--select", "2", "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(select_full_cap))
    let select_full_val = parse_json_capture(ref_of(select_full_cap), "select full", 0)
    defer: json.release_value(select_full_val)
    let select_full_obj = require_object(select_full_val, "select full")
    let select_full_counts = object_object(select_full_obj, "counts", "select full")
    var select_name_full = object_string(
        object_object(select_full_obj, "symbol", "select full"),
        "qualified_name", "select full",
    )
    defer: select_name_full.release()
    if not select_name_full.as_str().equal("unit1.other"):
        common_mod.die(1, "select full: unexpected selected symbol")
    var select_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 10](
            "query", "callers", "other", "mono/packages/game",
            "--select", "2", "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(select_bounded_cap))
    let select_bounded_val = parse_json_capture(ref_of(select_bounded_cap), "select bounded", 0)
    let select_bounded_obj = require_object(select_bounded_val, "select bounded")
    let select_bounded_budget = object_object(select_bounded_obj, "budget", "select bounded")
    let select_bounded_counts = object_object(select_bounded_obj, "counts", "select bounded")
    if (
        select_bounded_cap.stdout.len > 1536
        or not object_bool(select_bounded_budget, "truncated", "select bounded")
    ):
        common_mod.die(1, "select bounded: truncation contract failed")
    require_same_count(select_full_counts, select_bounded_counts, "matched", "select bounded")
    var select_bounded_name = object_string(
        object_object(select_bounded_obj, "symbol", "select bounded"),
        "qualified_name", "select bounded",
    )
    defer: select_bounded_name.release()
    if not select_bounded_name.as_str().equal(select_name_full.as_str()):
        common_mod.die(1, "select bounded: selected symbol identity changed")
    let select_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, select_bounded_budget, 3072,
        array[str, 10](
            "query", "callers", "other", "mono/packages/game",
            "--select", "2", "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        true, "", "select retry",
    )
    defer: json.release_value(select_final_val)
    let select_final_obj = require_object(select_final_val, "select retry")
    let select_final_counts = object_object(select_final_obj, "counts", "select retry")
    var select_final_name = object_string(
        object_object(select_final_obj, "symbol", "select retry"),
        "qualified_name", "select retry",
    )
    defer: select_final_name.release()
    require_same_count(select_full_counts, select_final_counts, "matched", "select retry")
    if not select_final_name.as_str().equal(select_name_full.as_str()):
        common_mod.die(1, "select retry: selected symbol identity changed")
    json.release_value(select_bounded_val)

    # Nested cwd must replay relative `..` from that same original cwd.
    var nested_full_cap = run_cli(
        game_src_path.as_str(), self_bin,
        array[str, 6](
            "query", "callers", "util.helper", "..", "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nested_full_cap))
    let nested_full_val = parse_json_capture(ref_of(nested_full_cap), "nested full", 0)
    defer: json.release_value(nested_full_val)
    let nested_full_obj = require_object(nested_full_val, "nested full")
    let nested_full_counts = object_object(nested_full_obj, "counts", "nested full")
    if not object_bool(nested_full_obj, "complete", "nested full"):
        common_mod.die(1, "nested full: expected complete result")
    var nested_bounded_cap = run_cli(
        game_src_path.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "util.helper", "..", "--format", "json",
            "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(nested_bounded_cap))
    let nested_bounded_val = parse_json_capture(ref_of(nested_bounded_cap), "nested bounded", 0)
    let nested_bounded_obj = require_object(nested_bounded_val, "nested bounded")
    let nested_bounded_budget = object_object(nested_bounded_obj, "budget", "nested bounded")
    let nested_bounded_counts = object_object(nested_bounded_obj, "counts", "nested bounded")
    if (
        nested_bounded_cap.stdout.len > 1536
        or not object_bool(nested_bounded_budget, "truncated", "nested bounded")
    ):
        common_mod.die(1, "nested bounded: truncation contract failed")
    require_same_count(nested_full_counts, nested_bounded_counts, "matched", "nested bounded")
    let nested_final_val = follow_retry_and_require_gap(
        game_src_path.as_str(), self_bin, nested_bounded_budget, 3072,
        array[str, 8](
            "query", "callers", "util.helper", "..", "--format", "json",
            "--max-bytes", "3072",
        ).as_span(),
        true, "", "nested retry",
    )
    defer: json.release_value(nested_final_val)
    let nested_final_obj = require_object(nested_final_val, "nested retry")
    let nested_final_counts = object_object(nested_final_obj, "counts", "nested retry")
    require_same_count(nested_full_counts, nested_final_counts, "matched", "nested retry")
    json.release_value(nested_bounded_val)

    # Package-less single file: project keeps its file-target gap with null
    # retry when complete; callers retry preserves `-I` and the file operand.
    var standalone_project_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 9](
            "query", "project", "standalone.mt", "-I", ".", "--format", "json",
            "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(standalone_project_cap))
    let standalone_project_val = parse_json_capture(
        ref_of(standalone_project_cap), "standalone project", 0,
    )
    defer: json.release_value(standalone_project_val)
    let standalone_project_obj = require_object(
        standalone_project_val, "standalone project",
    )
    let standalone_project_budget = object_object(
        standalone_project_obj, "budget", "standalone project",
    )
    if (
        standalone_project_cap.stdout.len > 1536
        or standalone_project_cap.stdout.as_str().contains_substring(root)
        or object_bool(standalone_project_budget, "truncated", "standalone project")
        or not standalone_project_cap.stdout.as_str().contains_substring("\"retry\":null")
        or not array_has_string_field(
            object_array(standalone_project_obj, "coverage_gaps", "standalone project"),
            "code", "query/file-target",
        )
    ):
        common_mod.die(1, "standalone project: file-target/null-retry contract failed")
    var standalone_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "standalone.standalone_target", "standalone.mt",
            "-I", ".", "--format", "json",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(standalone_full_cap))
    let standalone_full_val = parse_json_capture(
        ref_of(standalone_full_cap), "standalone callers full", 0,
    )
    defer: json.release_value(standalone_full_val)
    let standalone_full_obj = require_object(standalone_full_val, "standalone callers full")
    let standalone_full_counts = object_object(
        standalone_full_obj, "counts", "standalone callers full",
    )
    var standalone_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 10](
            "query", "callers", "standalone.standalone_target", "standalone.mt",
            "-I", ".", "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(standalone_bounded_cap))
    let standalone_bounded_val = parse_json_capture(
        ref_of(standalone_bounded_cap), "standalone callers bounded", 0,
    )
    let standalone_bounded_obj = require_object(
        standalone_bounded_val, "standalone callers bounded",
    )
    let standalone_bounded_budget = object_object(
        standalone_bounded_obj, "budget", "standalone callers bounded",
    )
    let standalone_bounded_counts = object_object(
        standalone_bounded_obj, "counts", "standalone callers bounded",
    )
    if (
        standalone_bounded_cap.stdout.len > 1536
        or not object_bool(standalone_bounded_budget, "truncated", "standalone callers bounded")
    ):
        common_mod.die(1, "standalone callers bounded: truncation contract failed")
    require_same_count(
        standalone_full_counts, standalone_bounded_counts, "matched",
        "standalone callers bounded",
    )
    let standalone_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, standalone_bounded_budget, 3072,
        array[str, 10](
            "query", "-I", ".", "callers", "standalone.standalone_target",
            "standalone.mt", "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        true, "", "standalone callers retry",
    )
    defer: json.release_value(standalone_final_val)
    let standalone_final_obj = require_object(
        standalone_final_val, "standalone callers retry",
    )
    let standalone_final_counts = object_object(
        standalone_final_obj, "counts", "standalone callers retry",
    )
    require_same_count(
        standalone_full_counts, standalone_final_counts, "matched",
        "standalone callers retry",
    )
    json.release_value(standalone_bounded_val)

    # Unicode/space package path preserved as one token and replayable.
    var space_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "helper.helper", "mono/packages/game u😀",
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(space_bounded_cap))
    let space_bounded_val = parse_json_capture(
        ref_of(space_bounded_cap), "space bounded", 0,
    )
    let space_bounded_obj = require_object(space_bounded_val, "space bounded")
    let space_bounded_budget = object_object(space_bounded_obj, "budget", "space bounded")
    if (
        space_bounded_cap.stdout.len > 1536
        or not space_bounded_cap.stdout.as_str().is_valid_utf8()
        or space_bounded_cap.stdout.as_str().contains_substring(root)
        or not object_bool(space_bounded_budget, "truncated", "space bounded")
    ):
        common_mod.die(1, "space bounded: UTF-8/truncation contract failed")
    let space_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, space_bounded_budget, 3072,
        array[str, 8](
            "query", "callers", "helper.helper", "mono/packages/game u😀",
            "--format", "json", "--max-bytes", "3072",
        ).as_span(),
        true, "", "space retry",
    )
    defer: json.release_value(space_final_val)
    json.release_value(space_bounded_val)

    # Positional separator: retry replaces `--max-bytes` before `--` and keeps
    # the operand after it untouched.
    var sep_full_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 7](
            "query", "callers", "util.helper", "--format", "json",
            "--", "mono/packages/game",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(sep_full_cap))
    let sep_full_val = parse_json_capture(ref_of(sep_full_cap), "separator full", 0)
    defer: json.release_value(sep_full_val)
    let sep_full_obj = require_object(sep_full_val, "separator full")
    let sep_full_counts = object_object(sep_full_obj, "counts", "separator full")
    if not object_bool(sep_full_obj, "complete", "separator full"):
        common_mod.die(1, "separator full: expected complete result")
    var sep_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 9](
            "query", "callers", "util.helper", "--format", "json",
            "--max-bytes", "1536", "--", "mono/packages/game",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(sep_bounded_cap))
    let sep_bounded_val = parse_json_capture(ref_of(sep_bounded_cap), "separator bounded", 0)
    let sep_bounded_obj = require_object(sep_bounded_val, "separator bounded")
    let sep_bounded_budget = object_object(sep_bounded_obj, "budget", "separator bounded")
    let sep_bounded_counts = object_object(sep_bounded_obj, "counts", "separator bounded")
    if (
        sep_bounded_cap.stdout.len > 1536
        or not object_bool(sep_bounded_budget, "truncated", "separator bounded")
    ):
        common_mod.die(1, "separator bounded: truncation contract failed")
    require_same_count(sep_full_counts, sep_bounded_counts, "matched", "separator bounded")
    let sep_final_val = follow_retry_and_require_gap(
        base.as_str(), self_bin, sep_bounded_budget, 3072,
        array[str, 9](
            "query", "callers", "util.helper", "--format", "json",
            "--max-bytes", "3072", "--", "mono/packages/game",
        ).as_span(),
        true, "", "separator retry",
    )
    defer: json.release_value(sep_final_val)
    let sep_final_obj = require_object(sep_final_val, "separator retry")
    require_same_count(
        sep_full_counts, object_object(sep_final_obj, "counts", "separator retry"),
        "matched", "separator retry",
    )
    json.release_value(sep_bounded_val)

    # Absolute host path token suppresses next/argv and leaves a reuse
    # instruction; the path itself never appears in the response.
    var absolute_game = path_ops.join(base.as_str(), "mono/packages/game")
    defer: absolute_game.release()
    var absolute_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "util.helper", absolute_game.as_str(),
            "--format", "json", "--max-bytes", "1536",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(absolute_cap))
    let absolute_val = parse_json_capture(ref_of(absolute_cap), "absolute retry", 0)
    defer: json.release_value(absolute_val)
    let absolute_obj = require_object(absolute_val, "absolute retry")
    let absolute_budget = object_object(absolute_obj, "budget", "absolute retry")
    let absolute_retry = object_object(absolute_budget, "retry", "absolute retry")
    var absolute_instruction = object_string(
        absolute_retry, "instruction", "absolute retry",
    )
    defer: absolute_instruction.release()
    if (
        absolute_cap.stdout.len > 1536
        or not absolute_cap.stdout.as_str().is_valid_utf8()
        or absolute_cap.stdout.as_str().contains_substring(root)
        or absolute_cap.stdout.as_str().contains_substring(absolute_game.as_str())
        or not absolute_cap.stdout.as_str().contains_substring("\"argv\":null")
        or not absolute_cap.stdout.as_str().contains_substring("\"next\":null")
        or not absolute_instruction.as_str().contains_substring(
            "reuse the original argument vector"
        )
        or object_number_int(absolute_retry, "value", "absolute retry") != 3072
    ):
        common_mod.die(1, "absolute retry: unsafe token fallback contract failed")

    # Human retry line uses the same safe argument construction.
    var human_bounded_cap = run_cli(
        base.as_str(), self_bin,
        array[str, 8](
            "query", "callers", "util.helper", "mono/packages/game",
            "--max-bytes", "1536", "--format", "human",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(human_bounded_cap))
    if (
        human_bounded_cap.stdout.len > 1536
        or not human_bounded_cap.stdout.as_str().is_valid_utf8()
        or human_bounded_cap.stdout.as_str().contains_substring(root)
        or not human_bounded_cap.stdout.as_str().contains_substring("omitted ")
        or not human_bounded_cap.stdout.as_str().contains_substring(
            "retry: mtc query callers util.helper mono/packages/game --max-bytes 3072 --format human"
        )
    ):
        common_mod.die(1, "human bounded: retry line contract failed")


function require_dir_entry_count(dir_path: str, expected: ptr_uint, label: str) -> void:
    match fs.list_entries(dir_path):
        Result.success as payload:
            var entries = payload.value
            let count = entries.len()
            entries.release()
            if count != expected:
                var message = string.String.create()
                defer: message.release()
                message.append(label)
                message.append(": unexpected directory entry count")
                common_mod.die(1, message.as_str())
        Result.failure as failure:
            var error = failure.error
            error.release()
            common_mod.die(1, common_mod.build_message(
                array[str, 3](label, ": cannot list directory", "")
            ).as_str())


function create_symlink_for_test(target: str, link_path: str, label: str) -> void:
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("ln")
    command.push("-s")
    command.push(target)
    command.push(link_path)
    match process_mod.capture(command.as_span()):
        Result.success as captured:
            var done = captured.value
            done.release()
        Result.failure as failure:
            var error = failure.error
            error.release()
            common_mod.die(1, common_mod.build_message(
                array[str, 3](label, ": ln -s failed", "")
            ).as_str())


function require_exact_output(capture: ref[process_mod.CaptureResult], expected: str, label: str) -> void:
    if not capture.stdout.as_str().equal(expected):
        var message = string.String.create()
        defer: message.release()
        message.append(label)
        message.append(": unexpected stdout: ")
        message.append(capture.stdout.as_str())
        message.append(" stderr: ")
        message.append(capture.stderr.as_str())
        common_mod.die(1, message.as_str())


function exercise_format_safe_write_and_width_contract(root: str, self_bin: str) -> void:
    var base = path_ops.join(root, "format-contract")
    defer: base.release()
    let unformatted = "public function value()->int:\n    return 1\n"
    let formatted = "public function value() -> int:\n    return 1\n"

    # Regular single-file write preserves mode/bytes and exact no-op output.
    var regular_dir = path_ops.join(base.as_str(), "regular")
    defer: regular_dir.release()
    write_repo_file(regular_dir.as_str(), "regular.mt", unformatted)
    var regular_path = path_ops.join(regular_dir.as_str(), "regular.mt")
    defer: regular_path.release()
    fs.set_permissions(regular_path.as_str(), 416).expect("format regular mode 0640")
    var regular_write = run_cli(
        regular_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "regular.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(regular_write))
    require_rc(ref_of(regular_write), "format regular write", 0)
    require_exact_output(ref_of(regular_write), "formatted regular.mt\n", "format regular write")
    var regular_after = common_mod.read_text_required(regular_path.as_str())
    defer: regular_after.release()
    if not regular_after.as_str().equal(formatted):
        common_mod.die(1, "format regular write: formatted bytes mismatch")
    if int<-fs.metadata(regular_path.as_str()).expect("format regular metadata").mode != 416:
        common_mod.die(1, "format regular write: mode not preserved")
    require_dir_entry_count(regular_dir.as_str(), 1, "format regular write cleanup")
    var regular_repeat = run_cli(
        regular_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "regular.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(regular_repeat))
    require_rc(ref_of(regular_repeat), "format regular repeat write", 0)
    require_exact_output(
        ref_of(regular_repeat), "already formatted regular.mt\n", "format regular repeat write",
    )
    var regular_check = run_cli(
        regular_dir.as_str(), self_bin,
        array[str, 3]("format", "--check", "regular.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(regular_check))
    require_rc(ref_of(regular_check), "format regular check", 0)
    require_exact_output(
        ref_of(regular_check), "already formatted regular.mt\n", "format regular check",
    )
    require_dir_entry_count(regular_dir.as_str(), 1, "format regular repeat cleanup")

    # Read-only targets: --write refuses without changing bytes/mode; --check
    # remains a read-only operation and reports formatting need normally.
    var readonly_dir = path_ops.join(base.as_str(), "readonly")
    defer: readonly_dir.release()
    write_repo_file(readonly_dir.as_str(), "ro.mt", unformatted)
    write_repo_file(readonly_dir.as_str(), "rofmt.mt", formatted)
    var ro_path = path_ops.join(readonly_dir.as_str(), "ro.mt")
    defer: ro_path.release()
    var rofmt_path = path_ops.join(readonly_dir.as_str(), "rofmt.mt")
    defer: rofmt_path.release()
    fs.set_permissions(ro_path.as_str(), 292).expect("format ro mode 0444")
    fs.set_permissions(rofmt_path.as_str(), 292).expect("format rofmt mode 0444")
    var ro_write = run_cli(
        readonly_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "ro.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ro_write))
    require_rc(ref_of(ro_write), "format readonly write refusal", 1)
    require_exact_output(
        ref_of(ro_write),
        "error: cannot write ro.mt: target is read-only (no write permission bits); refusing to replace it\n",
        "format readonly write refusal",
    )
    var ro_after = common_mod.read_text_required(ro_path.as_str())
    defer: ro_after.release()
    if not ro_after.as_str().equal(unformatted):
        common_mod.die(1, "format readonly write refusal: bytes changed")
    if int<-fs.metadata(ro_path.as_str()).expect("format ro metadata").mode != 292:
        common_mod.die(1, "format readonly write refusal: mode changed")
    var ro_check = run_cli(
        readonly_dir.as_str(), self_bin,
        array[str, 3]("format", "--check", "ro.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(ro_check))
    require_rc(ref_of(ro_check), "format readonly check", 1)
    require_exact_output(ref_of(ro_check), "needs formatting ro.mt\n", "format readonly check")
    var rofmt_check = run_cli(
        readonly_dir.as_str(), self_bin,
        array[str, 3]("format", "--check", "rofmt.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(rofmt_check))
    require_rc(ref_of(rofmt_check), "format readonly formatted check", 0)
    require_exact_output(
        ref_of(rofmt_check), "already formatted rofmt.mt\n", "format readonly formatted check",
    )
    var rofmt_noop = run_cli(
        readonly_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "rofmt.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(rofmt_noop))
    require_rc(ref_of(rofmt_noop), "format readonly noop write", 0)
    require_exact_output(
        ref_of(rofmt_noop), "already formatted rofmt.mt\n", "format readonly noop write",
    )
    fs.set_permissions(ro_path.as_str(), 420).expect("restore ro mode")
    fs.set_permissions(rofmt_path.as_str(), 420).expect("restore rofmt mode")

    # Symlink and hard-link targets are refused before replacement; peers
    # and link topology remain intact.
    var links_dir = path_ops.join(base.as_str(), "links")
    defer: links_dir.release()
    write_repo_file(links_dir.as_str(), "template.mt", unformatted)
    var link_path = path_ops.join(links_dir.as_str(), "link.mt")
    defer: link_path.release()
    create_symlink_for_test("template.mt", link_path.as_str(), "format symlink fixture")
    var link_write = run_cli(
        links_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "link.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(link_write))
    require_rc(ref_of(link_write), "format symlink write refusal", 1)
    require_exact_output(
        ref_of(link_write),
        "error: cannot write link.mt: target is not a regular file (symbolic links, directories and special files are refused)\n",
        "format symlink write refusal",
    )
    var link_template_path = path_ops.join(links_dir.as_str(), "template.mt")
    defer: link_template_path.release()
    var link_template_after = common_mod.read_text_required(link_template_path.as_str())
    defer: link_template_after.release()
    if not link_template_after.as_str().equal(unformatted):
        common_mod.die(1, "format symlink write refusal: template changed")
    if fs.metadata(link_path.as_str()).expect("format symlink metadata").is_file():
        common_mod.die(1, "format symlink write refusal: symlink was replaced")
    require_dir_entry_count(links_dir.as_str(), 2, "format symlink write cleanup")

    write_repo_file(links_dir.as_str(), "hpeer.mt", unformatted)
    var hard_path = path_ops.join(links_dir.as_str(), "hard.mt")
    defer: hard_path.release()
    var hpeer_path = path_ops.join(links_dir.as_str(), "hpeer.mt")
    defer: hpeer_path.release()
    fs.hardlink(hpeer_path.as_str(), hard_path.as_str()).expect("format hardlink fixture")
    var hard_write = run_cli(
        links_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "hard.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(hard_write))
    require_rc(ref_of(hard_write), "format hardlink write refusal", 1)
    require_exact_output(
        ref_of(hard_write),
        "error: cannot write hard.mt: target has multiple hard links; refusing to replace a multiply linked file\n",
        "format hardlink write refusal",
    )
    var hard_after = common_mod.read_text_required(hard_path.as_str())
    defer: hard_after.release()
    var hpeer_after = common_mod.read_text_required(hpeer_path.as_str())
    defer: hpeer_after.release()
    if not hard_after.as_str().equal(unformatted) or not hpeer_after.as_str().equal(unformatted):
        common_mod.die(1, "format hardlink write refusal: content changed")
    if fs.metadata(hard_path.as_str()).expect("format hardlink metadata").link_count != 2:
        common_mod.die(1, "format hardlink write refusal: link topology changed")
    require_dir_entry_count(links_dir.as_str(), 4, "format hardlink write cleanup")

    # Mixed batch: refusal is reported per file, remaining files continue,
    # summary counts only changed files and exit is nonzero.
    var batch_dir = path_ops.join(base.as_str(), "batch")
    defer: batch_dir.release()
    write_repo_file(batch_dir.as_str(), "change.mt", unformatted)
    write_repo_file(batch_dir.as_str(), "readonly.mt", unformatted)
    write_repo_file(batch_dir.as_str(), "link_template.mt", unformatted)
    write_repo_file(batch_dir.as_str(), "late.mt", unformatted)
    write_repo_file(batch_dir.as_str(), "noop.mt", formatted)
    write_repo_file(batch_dir.as_str(), "hpeer.mt", unformatted)
    var batch_change = path_ops.join(batch_dir.as_str(), "change.mt")
    defer: batch_change.release()
    var batch_readonly = path_ops.join(batch_dir.as_str(), "readonly.mt")
    defer: batch_readonly.release()
    var batch_late = path_ops.join(batch_dir.as_str(), "late.mt")
    defer: batch_late.release()
    var batch_noop = path_ops.join(batch_dir.as_str(), "noop.mt")
    defer: batch_noop.release()
    var batch_hard = path_ops.join(batch_dir.as_str(), "hard.mt")
    defer: batch_hard.release()
    var batch_link = path_ops.join(batch_dir.as_str(), "link.mt")
    defer: batch_link.release()
    fs.set_permissions(batch_change.as_str(), 416).expect("batch change mode")
    fs.set_permissions(batch_readonly.as_str(), 292).expect("batch readonly mode")
    fs.set_permissions(batch_late.as_str(), 416).expect("batch late mode")
    create_symlink_for_test("link_template.mt", batch_link.as_str(), "batch symlink fixture")
    var batch_hpeer = path_ops.join(batch_dir.as_str(), "hpeer.mt")
    defer: batch_hpeer.release()
    fs.hardlink(batch_hpeer.as_str(), batch_hard.as_str()).expect("batch hardlink fixture")
    var batch_write = run_cli(
        batch_dir.as_str(), self_bin,
        array[str, 8](
            "format", "--write", "change.mt", "readonly.mt", "link.mt",
            "hard.mt", "late.mt", "noop.mt",
        ).as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(batch_write))
    require_rc(ref_of(batch_write), "format mixed batch write", 1)
    require_exact_output(
        ref_of(batch_write),
        "formatted change.mt\n"
        + "error: cannot write readonly.mt: target is read-only (no write permission bits); refusing to replace it\n"
        + "error: cannot write link.mt: target is not a regular file (symbolic links, directories and special files are refused)\n"
        + "error: cannot write hard.mt: target has multiple hard links; refusing to replace a multiply linked file\n"
        + "formatted late.mt\n"
        + "formatted 2 of 6 file(s)\n",
        "format mixed batch write",
    )
    var batch_change_after = common_mod.read_text_required(batch_change.as_str())
    defer: batch_change_after.release()
    var batch_late_after = common_mod.read_text_required(batch_late.as_str())
    defer: batch_late_after.release()
    var batch_readonly_after = common_mod.read_text_required(batch_readonly.as_str())
    defer: batch_readonly_after.release()
    var batch_noop_after = common_mod.read_text_required(batch_noop.as_str())
    defer: batch_noop_after.release()
    if (
        not batch_change_after.as_str().equal(formatted)
        or not batch_late_after.as_str().equal(formatted)
        or not batch_readonly_after.as_str().equal(unformatted)
        or not batch_noop_after.as_str().equal(formatted)
    ):
        common_mod.die(1, "format mixed batch write: changed/unchanged file state mismatch")
    if (
        int<-fs.metadata(batch_change.as_str()).expect("batch change metadata").mode != 416
        or int<-fs.metadata(batch_late.as_str()).expect("batch late metadata").mode != 416
        or int<-fs.metadata(batch_readonly.as_str()).expect("batch readonly metadata").mode != 292
    ):
        common_mod.die(1, "format mixed batch write: modes not preserved")
    require_dir_entry_count(batch_dir.as_str(), 8, "format mixed batch cleanup")
    fs.set_permissions(batch_readonly.as_str(), 420).expect("restore batch readonly mode")

    # Read-only parent directory: write failure is refused without temp
    # leftovers; --check on the same unformatted file is still allowed.
    var parent_dir = path_ops.join(base.as_str(), "parent")
    defer: parent_dir.release()
    var locked_dir = path_ops.join(parent_dir.as_str(), "ro")
    defer: locked_dir.release()
    write_repo_file(locked_dir.as_str(), "locked.mt", unformatted)
    var locked_path = path_ops.join(locked_dir.as_str(), "locked.mt")
    defer: locked_path.release()
    fs.set_permissions(locked_dir.as_str(), 365).expect("format readonly parent")
    var locked_write = run_cli(
        parent_dir.as_str(), self_bin,
        array[str, 3]("format", "--write", "ro/locked.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(locked_write))
    require_rc(ref_of(locked_write), "format readonly parent write", 1)
    if (
        not locked_write.stdout.as_str().contains_substring("error: cannot write ro/locked.mt:")
        or locked_write.stdout.as_str().contains_substring("formatted")
    ):
        common_mod.die(1, "format readonly parent write: missing actionable refusal")
    var locked_check = run_cli(
        parent_dir.as_str(), self_bin,
        array[str, 3]("format", "--check", "ro/locked.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(locked_check))
    require_rc(ref_of(locked_check), "format readonly parent check", 1)
    require_exact_output(
        ref_of(locked_check), "needs formatting ro/locked.mt\n", "format readonly parent check",
    )
    fs.set_permissions(locked_dir.as_str(), 493).expect("restore format parent mode")
    var locked_after = common_mod.read_text_required(locked_path.as_str())
    defer: locked_after.release()
    if not locked_after.as_str().equal(unformatted):
        common_mod.die(1, "format readonly parent write: bytes changed")
    require_dir_entry_count(locked_dir.as_str(), 1, "format readonly parent cleanup")

    # Width 72 wrap fixed point (fixture derived from box3d capsule_stack.mt),
    # through both CLI `--max-line-length` and nearest `.mt-lint.yml` config.
    let capsule_source = "## Derived from examples/box3d/capsule_stack.mt.\nfunction capsule_stack_create(world_id: int) -> int:\n    # Keep this comment across wrap passes.\n    let capsule = b3.Capsule(\n        center1 = b3.Vec3(x = -1.0, y = 0.0, z = 0.0), center2 = b3.Vec3(x = 1.0, y = 0.0, z = 0.0), radius = radius\n    )\n    return 0\n"
    var width_dir = path_ops.join(base.as_str(), "width")
    defer: width_dir.release()
    let widths = array[ptr_uint, 5](70, 71, 72, 73, 74)
    var wi: ptr_uint = 0
    while wi < 5:
        var width_text = common_mod.uint_string(widths[wi])
        defer: width_text.release()
        write_repo_file(width_dir.as_str(), "cli.mt", capsule_source)
        var cli_args = vec.Vec[string.String].create()
        defer: cli_args.release()
        cli_args.push(string.String.from_str("format"))
        cli_args.push(string.String.from_str("--max-line-length"))
        cli_args.push(string.String.from_str(width_text.as_str()))
        cli_args.push(string.String.from_str("cli.mt"))
        var cli_first = run_cli_owned_args(width_dir.as_str(), self_bin, ref_of(cli_args))
        defer: common_mod.release_capture_result(ref_of(cli_first))
        require_rc(ref_of(cli_first), "format width cli first", 0)
        write_repo_file(width_dir.as_str(), "cli.mt", cli_first.stdout.as_str())
        var cli_second = run_cli_owned_args(width_dir.as_str(), self_bin, ref_of(cli_args))
        defer: common_mod.release_capture_result(ref_of(cli_second))
        require_rc(ref_of(cli_second), "format width cli second", 0)
        if not cli_second.stdout.as_str().equal(cli_first.stdout.as_str()):
            common_mod.die(1, "format width cli: F(F(x)) != F(x)")
        if (
            not cli_first.stdout.as_str().contains_substring("## Derived from examples/box3d/capsule_stack.mt.")
            or not cli_first.stdout.as_str().contains_substring("    # Keep this comment across wrap passes.")
            or not cli_first.stdout.as_str().contains_substring("let capsule = b3.Capsule(")
        ):
            common_mod.die(1, "format width cli: comment or semantic content lost")

        var cfg_text = string.String.from_str("max_line_length: ")
        defer: cfg_text.release()
        cfg_text.append(width_text.as_str())
        cfg_text.append("\n")
        write_repo_file(width_dir.as_str(), ".mt-lint.yml", cfg_text.as_str())
        write_repo_file(width_dir.as_str(), "cfg.mt", capsule_source)
        var cfg_first = run_cli(
            width_dir.as_str(), self_bin,
            array[str, 2]("format", "cfg.mt").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(cfg_first))
        require_rc(ref_of(cfg_first), "format width config first", 0)
        write_repo_file(width_dir.as_str(), "cfg.mt", cfg_first.stdout.as_str())
        var cfg_second = run_cli(
            width_dir.as_str(), self_bin,
            array[str, 2]("format", "cfg.mt").as_span(),
        )
        defer: common_mod.release_capture_result(ref_of(cfg_second))
        require_rc(ref_of(cfg_second), "format width config second", 0)
        if not cfg_second.stdout.as_str().equal(cfg_first.stdout.as_str()):
            common_mod.die(1, "format width config: F(F(x)) != F(x)")
        if not cfg_first.stdout.as_str().equal(cli_first.stdout.as_str()):
            common_mod.die(1, "format width config: output differs from CLI width")
        wi += 1

    # Default width (no config/parent override) remains stable and independent.
    var default_dir = path_ops.join(base.as_str(), "width-default")
    defer: default_dir.release()
    write_repo_file(default_dir.as_str(), "default.mt", capsule_source)
    var default_first = run_cli(
        default_dir.as_str(), self_bin,
        array[str, 2]("format", "default.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(default_first))
    require_rc(ref_of(default_first), "format default width first", 0)
    write_repo_file(default_dir.as_str(), "default.mt", default_first.stdout.as_str())
    var default_second = run_cli(
        default_dir.as_str(), self_bin,
        array[str, 2]("format", "default.mt").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(default_second))
    require_rc(ref_of(default_second), "format default width second", 0)
    if not default_second.stdout.as_str().equal(default_first.stdout.as_str()):
        common_mod.die(1, "format default width: F(F(x)) != F(x)")
    if not default_first.stdout.as_str().contains_substring("    # Keep this comment across wrap passes."):
        common_mod.die(1, "format default width: comment lost")


function count_tree_files(root: str) -> ptr_uint:
    match fs.list_files_recursive(root):
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            return entries.len()
        Result.failure as failure:
            var error = failure.error
            error.release()
            return 0


function exercise_explain_contracts(base: str, self_bin: str) -> void:
    var pkg = path_ops.join(base, "explain_contracts")
    defer: pkg.release()
    write_repo_file(
        pkg.as_str(), "package.toml",
        "[package]\nname = \"explain_contracts\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    var source = string.String.create()
    defer: source.release()
    source.append("external function malloc(size: ptr_uint) -> ptr[void]?\n")
    source.append("\n@[no_heap]\npublic function clean(a: int, b: int) -> int:\n    return a + b\n")
    source.append("\n@[no_heap]\npublic function bad() -> ptr[void]?:\n    return malloc(1)\n")
    source.append("\n@[no_heap]\npublic function calls_callback(cb: proc(x: int) -> int) -> int:\n    return cb(1)\n")
    source.append("\n@[no_heap]\npublic function many() -> ptr[void]?:\n")
    source.append("    let p0 = malloc(1)\n    let p1 = malloc(1)\n    let p2 = malloc(1)\n")
    source.append("    let p3 = malloc(1)\n    let p4 = malloc(1)\n    let p5 = malloc(1)\n")
    source.append("    let p6 = malloc(1)\n    let p7 = malloc(1)\n    let p8 = malloc(1)\n")
    source.append("    return p8\n")
    write_repo_file(pkg.as_str(), "src/contracts.mt", source.as_str())
    var before_sha = common_mod.sha256_text(source.as_str())
    defer: before_sha.release()
    let before_files = count_tree_files(pkg.as_str())

    let clean = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("explain", "contracts", "contracts.clean", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(clean))
    let clean_value = parse_json_capture(ref_of(clean), "explain contracts clean", 0)
    defer: json.release_value(clean_value)
    let clean_object = require_object(clean_value, "explain contracts clean")
    if (
        not object_bool(clean_object, "ok", "explain contracts clean")
        or not object_bool(clean_object, "complete", "explain contracts clean")
        or not clean.stdout.as_str().contains_substring("\"topic\":\"contracts\"")
        or not clean.stdout.as_str().contains_substring("\"status\":\"proven\"")
    ):
        common_mod.die(1, "explain contracts: clean target was not proven")

    let bad = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("explain", "contracts", "contracts.bad", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(bad))
    let bad_value = parse_json_capture(ref_of(bad), "explain contracts bad", 0)
    defer: json.release_value(bad_value)
    let bad_object = require_object(bad_value, "explain contracts bad")
    if (
        not object_bool(bad_object, "ok", "explain contracts bad")
        or not object_bool(bad_object, "complete", "explain contracts bad")
        or not bad.stdout.as_str().contains_substring("\"status\":\"violated\"")
        or not bad.stdout.as_str().contains_substring("\"allocation_kinds\":[\"heap\"]")
        or not bad.stdout.as_str().contains_substring("\"code\":\"contract/no-heap\"")
    ):
        common_mod.die(1, "explain contracts: violated target verdict mismatch")

    let unknown = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("explain", "contracts", "contracts.calls_callback", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(unknown))
    let unknown_value = parse_json_capture(ref_of(unknown), "explain contracts callback", 0)
    defer: json.release_value(unknown_value)
    let unknown_object = require_object(unknown_value, "explain contracts callback")
    if (
        object_bool(unknown_object, "complete", "explain contracts callback")
        or not unknown.stdout.as_str().contains_substring("\"status\":\"unknown\"")
        or not unknown.stdout.as_str().contains_substring("\"code\":\"explain/contract-unknown\"")
        or not unknown.stdout.as_str().contains_substring("indirect or callback call")
    ):
        common_mod.die(1, "explain contracts: callback target was not refused as unknown")

    let many = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("explain", "contracts", "contracts.many", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(many))
    let many_value = parse_json_capture(ref_of(many), "explain contracts many", 0)
    defer: json.release_value(many_value)
    let many_object = require_object(many_value, "explain contracts many")
    if (
        object_bool(many_object, "complete", "explain contracts many")
        or not many.stdout.as_str().contains_substring("\"evidence_truncated\":true")
        or not many.stdout.as_str().contains_substring("\"code\":\"explain/contract-limit\"")
    ):
        common_mod.die(1, "explain contracts: report bound was not reported incomplete")

    let human = run_cli(
        pkg.as_str(), self_bin,
        array[str, 3]("explain", "contracts", "contracts.bad").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(human))
    require_rc(ref_of(human), "explain contracts human", 0)
    if (
        not human.stdout.as_str().contains_substring("no_heap — violated")
        or not human.stdout.as_str().contains_substring("Witness:")
    ):
        common_mod.die(1, "explain contracts human: missing verdict or witness")

    let missing = run_cli(
        pkg.as_str(), self_bin,
        array[str, 5]("explain", "contracts", "contracts.missing", "--format", "json").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(missing))
    require_rc(ref_of(missing), "explain contracts missing target", 1)
    if (
        missing.stdout.as_str().len == 0
        or not missing.stdout.as_str().contains_substring("explain/target-not-found")
    ):
        common_mod.die(1, "explain contracts missing: expected target failure envelope")

    var after_sha = common_mod.sha256_text(source.as_str())
    defer: after_sha.release()
    if not before_sha.as_str().equal(after_sha.as_str()):
        common_mod.die(1, "explain contracts: read-only query changed source")
    if count_tree_files(pkg.as_str()) != before_files:
        common_mod.die(1, "explain contracts: read-only query changed project files")


function exercise_impact_base_compile_error(root: str, self_bin: str) -> void:
    var repo_path = path_ops.join(root, "basebroken")
    var repo = string.String.from_str(repo_path.as_str())
    repo_path.release()
    defer: repo.release()
    write_repo_file(
        repo.as_str(), "package.toml",
        "[package]\nname = \"brokenapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    write_repo_file(
        repo.as_str(), "src/main.mt",
        "@[serializable]\npublic struct Thing:\n    value: int\n\n\nfunction main() -> int:\n    return 0\n",
    )
    run_git(repo.as_str(), array[str, 2]("init", "-q").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.email", "smoke@example.invalid").as_span())
    run_git(repo.as_str(), array[str, 3]("config", "user.name", "Smoke").as_span())
    run_git(repo.as_str(), array[str, 2]("add", ".").as_span())
    git_commit(repo.as_str())
    write_repo_file(
        repo.as_str(), "src/main.mt",
        "public struct Thing:\n    value: int\n\n\nfunction main() -> int:\n    return 0\n",
    )
    var impact_capture = run_cli(
        repo.as_str(), self_bin,
        array[str, 6]("impact", "--since", "HEAD", "--format", "json", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(impact_capture))
    let impact_value = parse_json_capture(ref_of(impact_capture), "impact base compile error", 1)
    defer: json.release_value(impact_value)
    let impact_object = require_object(impact_value, "impact base compile error")
    if object_bool(impact_object, "ok", "impact base compile error"):
        common_mod.die(1, "impact base compile error: expected failure envelope")
    let impact_diags = object_array(impact_object, "diagnostics", "impact base compile error")
    if not array_has_string_field(impact_diags, "code", "impact/base-error"):
        common_mod.die(1, "impact base compile error: missing impact/base-error")
    if not array_has_string_field(impact_diags, "code", "sema/error"):
        common_mod.die(1, "impact base compile error: missing base sema/error")
    if impact_capture.stdout.as_str().contains_substring(root):
        common_mod.die(1, "impact base compile error: absolute temp path leaked")
    var verify_capture = run_cli(
        repo.as_str(), self_bin,
        array[str, 7]("verify", "--changed", "--since", "HEAD", "--format", "json", ".").as_span(),
    )
    defer: common_mod.release_capture_result(ref_of(verify_capture))
    let verify_value = parse_json_capture(ref_of(verify_capture), "verify base compile error", 1)
    defer: json.release_value(verify_value)
    let verify_object = require_object(verify_value, "verify base compile error")
    let verify_diags = object_array(verify_object, "diagnostics", "verify base compile error")
    if not array_has_string_field(verify_diags, "code", "impact/base-error"):
        common_mod.die(1, "verify base compile error: missing impact/base-error")


public function run(args: span[str]) -> int:
    var self_arg: Option[str] = Option[str].none
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(2, "missing value for --self")
            self_arg = Option[str].some(value = unsafe: read(args.data + index))
            index += 1
        else if argument == "--verbose":
            pass
        else:
            common_mod.die(2, "services_smoke: unknown argument")
    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = smoke_http.resolve_self_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not smoke_http.is_executable_file(self_path.as_str()):
        io.print_err_line("services_smoke: compiler binary not found")
        return 1
    var temp = fs.create_temporary_directory_in_system_temp("mtc-services-smoke-").expect("temp")
    defer:
        match fs.remove_tree(temp.as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        temp.release()
    var fixture = write_fixture(temp.as_str())
    defer: fixture.root.release()
    defer: fixture.repo.release()
    git_commit(fixture.repo.as_str())
    exercise_help(root.as_str(), self_path.as_str())
    exercise_explain_contracts(temp.as_str(), self_path.as_str())
    exercise_impact_base_compile_error(temp.as_str(), self_path.as_str())
    exercise_query_and_context(root.as_str(), self_path.as_str(), fixture.repo.as_str())
    exercise_impact_verify(root.as_str(), self_path.as_str(), fixture.repo.as_str())
    exercise_asset_inputs(temp.as_str(), self_path.as_str())
    exercise_shared_dependency_inputs(temp.as_str(), self_path.as_str())
    exercise_utf8_cli_output_cap(temp.as_str(), self_path.as_str())
    exercise_tap_cli_cases(temp.as_str(), self_path.as_str())
    exercise_git_failure_cli(temp.as_str(), self_path.as_str())
    exercise_stale_edit_detection(temp.as_str(), self_path.as_str())
    exercise_interrupt_cancellation(temp.as_str(), self_path.as_str())
    exercise_query_symbol_cases(temp.as_str(), self_path.as_str())
    exercise_query_discovery_cases(temp.as_str(), self_path.as_str())
    exercise_query_retry_and_bounded_errors(temp.as_str(), self_path.as_str())
    exercise_changed_verify_decision(temp.as_str(), self_path.as_str())
    exercise_export_and_raw_inputs(temp.as_str(), self_path.as_str())
    exercise_nested_dependency_parity(temp.as_str(), self_path.as_str())
    exercise_csource_leaf_staleness(temp.as_str(), self_path.as_str())
    exercise_native_leaf_matrix(temp.as_str(), self_path.as_str())
    exercise_native_sync_and_controls(temp.as_str(), self_path.as_str())
    exercise_export_attribute_pinning(temp.as_str(), self_path.as_str())
    exercise_verify_invocation_cwd(temp.as_str(), self_path.as_str())
    exercise_selective_test_execution(temp.as_str(), self_path.as_str())
    exercise_repair_workflow(temp.as_str(), self_path.as_str())
    exercise_stabilization_workflow(temp.as_str(), self_path.as_str())
    exercise_repair_cli_guards(temp.as_str(), self_path.as_str())
    exercise_format_safe_write_and_width_contract(temp.as_str(), self_path.as_str())
    io.print_line("services smoke OK")
    return 0
