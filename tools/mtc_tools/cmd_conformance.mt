import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.json as json
import common as common_mod
import diags as diags_mod


struct Failure:
    name: string.String
    message: string.String


function remove_temp_directory(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function has_spec_citation(source: str) -> bool:
    var position: ptr_uint = 0
    while position <= source.len:
        if source.starts_with_at(position, "# Spec: "):
            return true
        let remaining = source.slice(position, source.len - position)
        let newline = remaining.find_byte(10) else:
            return false
        position += newline + 1
    return false


function expectation_path(source: str) -> string.String:
    var path = string.String.create()
    if source.ends_with(".mt"):
        path.append(source.slice(0, source.len - 3))
    else:
        path.append(source)
    path.append(".json")
    return path


function case_name(relative: str) -> string.String:
    if relative.ends_with(".mt"):
        return string.String.from_str(relative.slice(0, relative.len - 3))
    return string.String.from_str(relative)


function failure_message(message: str) -> Option[string.String]:
    return Option[string.String].some(value = string.String.from_str(message))


function combined_tail_failure(prefix: str, stdout: str, stderr: str) -> Option[string.String]:
    var combined = string.String.create()
    combined.append(stdout)
    combined.append(stderr)
    var tail = common_mod.last_lines(combined.as_str(), 12)
    combined.release()
    var message = string.String.create()
    message.append(prefix)
    message.append("\n")
    message.append(tail.as_str())
    tail.release()
    return Option[string.String].some(value = message)


function check_stderr_contains(spec: ptr[json.Object], stderr: str) -> Option[string.String]:
    let needles = common_mod.json_array_field(spec, "stderr_contains") else:
        return Option[string.String].none
    var index: ptr_uint = 0
    let length = unsafe: read(needles).len()
    while index < length:
        match common_mod.json_array_string(needles, index):
            Option.some as needle:
                if not stderr.contains_substring(needle.value):
                    var message = string.String.create()
                    message.append("stderr does not contain ")
                    message.append(needle.value)
                    return Option[string.String].some(value = message)
            Option.none:
                pass
        index += 1
    return Option[string.String].none


function evaluate_verify_ir(
    root: str,
    self_bin: str,
    source: str,
    spec: ptr[json.Object],
) -> Option[string.String]:
    var args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "lower")
    common_mod.push_arg(ref_of(args), source)
    common_mod.push_arg(ref_of(args), "-I")
    common_mod.push_arg(ref_of(args), root)
    common_mod.push_arg(ref_of(args), "--verify-ir")
    var capture = common_mod.run_capture_strings(ref_of(args), root, 0, false)
    common_mod.release_arg_strings(ref_of(args))
    if capture.status.exit_code != 0 or capture.status.term_signal != 0:
        var result = combined_tail_failure("verify-ir failed:", capture.stdout.as_str(), capture.stderr.as_str())
        common_mod.release_capture_result(ref_of(capture))
        return result
    var failure = check_stderr_contains(spec, capture.stderr.as_str())
    var result = Option[string.String].none
    match failure:
        Option.some as failed:
            result = Option[string.String].some(value = string.String.from_str(failed.value.as_str()))
        Option.none:
            pass
    common_mod.release_capture_result(ref_of(capture))
    return result


function evaluate_check(
    root: str,
    self_bin: str,
    source: str,
    spec: ptr[json.Object],
    strict: bool,
    strict_inference: bool,
) -> Option[string.String]:
    var args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "check")
    common_mod.push_arg(ref_of(args), source)
    common_mod.push_arg(ref_of(args), "-I")
    common_mod.push_arg(ref_of(args), root)
    if strict:
        common_mod.push_arg(ref_of(args), "--strict-types")
    if strict_inference:
        common_mod.push_arg(ref_of(args), "--strict-inference")
    var capture = common_mod.run_capture_strings(ref_of(args), root, 0, false)
    common_mod.release_arg_strings(ref_of(args))
    var actual = diags_mod.parse_check_errors(capture.stdout.as_str(), capture.stderr.as_str())
    common_mod.release_capture_result(ref_of(capture))
    let expected_field = common_mod.json_array_field(spec, "errors")
    var expected_length: ptr_uint = 0
    match expected_field:
        Option.some as array:
            expected_length = unsafe: read(array.value).len()
        Option.none:
            pass
    if actual.len() != expected_length:
        var message = string.String.create()
        message.append("expected ")
        var expected_text = common_mod.uint_string(expected_length)
        message.append(expected_text.as_str())
        expected_text.release()
        message.append(" error(s), got ")
        var actual_text = common_mod.uint_string(actual.len())
        message.append(actual_text.as_str())
        actual_text.release()
        diags_mod.release_diags(ref_of(actual))
        return Option[string.String].some(value = message)
    match expected_field:
        Option.some as array:
            var index: ptr_uint = 0
            while index < expected_length:
                let expected_object = common_mod.json_array_object(array.value, index) else:
                    diags_mod.release_diags(ref_of(actual))
                    return failure_message("malformed expected error entry")
                let got_ptr = actual.get(index) else:
                    diags_mod.release_diags(ref_of(actual))
                    return failure_message("missing actual error")
                let got_code = unsafe: read(got_ptr).code.as_str()
                let got_message = unsafe: read(got_ptr).message.as_str()
                let got_line = unsafe: read(got_ptr).line
                let got_column = unsafe: read(got_ptr).column
                var code_ok = false
                match common_mod.json_string_field(expected_object, "code"):
                    Option.some as wanted_code:
                        code_ok = got_code.equal(wanted_code.value)
                    Option.none:
                        pass
                if not code_ok:
                    var message = string.String.create()
                    message.append("error ")
                    var number_text = common_mod.uint_string(index + 1)
                    message.append(number_text.as_str())
                    number_text.release()
                    message.append(" code mismatch")
                    diags_mod.release_diags(ref_of(actual))
                    return Option[string.String].some(value = message)
                match common_mod.json_number_field(expected_object, "line"):
                    Option.some as line_value:
                        if int<-line_value.value != got_line:
                            diags_mod.release_diags(ref_of(actual))
                            return failure_message("error line mismatch")
                    Option.none:
                        pass
                match common_mod.json_number_field(expected_object, "column"):
                    Option.some as column_value:
                        if int<-column_value.value != got_column:
                            diags_mod.release_diags(ref_of(actual))
                            return failure_message("error column mismatch")
                    Option.none:
                        pass
                match common_mod.json_string_field(expected_object, "message_contains"):
                    Option.some as needle:
                        if not got_message.contains_substring(needle.value):
                            diags_mod.release_diags(ref_of(actual))
                            return failure_message("error message mismatch")
                    Option.none:
                        pass
                index += 1
        Option.none:
            pass
    diags_mod.release_diags(ref_of(actual))
    return Option[string.String].none


function evaluate_run(
    root: str,
    self_bin: str,
    source: str,
    spec: ptr[json.Object],
    strict: bool,
    strict_inference: bool,
) -> Option[string.String]:
    var temp_dir = string.String.create()
    match fs.create_temporary_directory_in_system_temp("mtc-conformance-"):
        Result.success as payload:
            temp_dir = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            return failure_message("cannot create temporary directory")
    defer: remove_temp_directory(temp_dir.as_str())
    var binary = path_ops.join(temp_dir.as_str(), "case")
    var args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "build")
    common_mod.push_arg(ref_of(args), source)
    common_mod.push_arg(ref_of(args), "-I")
    common_mod.push_arg(ref_of(args), root)
    common_mod.push_arg(ref_of(args), "-o")
    common_mod.push_arg(ref_of(args), binary.as_str())
    common_mod.push_arg(ref_of(args), "--no-cache")
    if strict:
        common_mod.push_arg(ref_of(args), "--strict-types")
    if strict_inference:
        common_mod.push_arg(ref_of(args), "--strict-inference")
    match common_mod.json_array_field(spec, "build_args"):
        Option.some as build_array:
            var extra_index: ptr_uint = 0
            let extra_len = unsafe: read(build_array.value).len()
            while extra_index < extra_len:
                match common_mod.json_array_string(build_array.value, extra_index):
                    Option.some as extra:
                        common_mod.push_arg(ref_of(args), extra.value)
                    Option.none:
                        pass
                extra_index += 1
        Option.none:
            pass
    var build_capture = common_mod.run_capture_strings(ref_of(args), root, 0, false)
    common_mod.release_arg_strings(ref_of(args))
    if build_capture.status.exit_code != 0 or build_capture.status.term_signal != 0:
        var failed = combined_tail_failure(
            "build failed:", build_capture.stdout.as_str(), build_capture.stderr.as_str()
        )
        common_mod.release_capture_result(ref_of(build_capture))
        binary.release()
        return failed
    common_mod.release_capture_result(ref_of(build_capture))
    var timeout_s = 20
    match common_mod.json_number_field(spec, "timeout"):
        Option.some as timeout_value:
            timeout_s = int<-timeout_value.value
        Option.none:
            pass
    var run_args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(run_args), binary.as_str())
    var run_capture = common_mod.run_capture_strings(ref_of(run_args), root, timeout_s, true)
    common_mod.release_arg_strings(ref_of(run_args))
    if run_capture.status.exit_code == 124 or run_capture.status.term_signal != 0:
        common_mod.release_capture_result(ref_of(run_capture))
        var message = string.String.create()
        message.append("run timed out after ")
        var timeout_text = common_mod.int_string(timeout_s)
        message.append(timeout_text.as_str())
        timeout_text.release()
        message.append("s")
        binary.release()
        return Option[string.String].some(value = message)
    match common_mod.json_string_field(spec, "stdout"):
        Option.some as stdout_value:
            if not run_capture.stdout.as_str().equal(stdout_value.value):
                common_mod.release_capture_result(ref_of(run_capture))
                var message = string.String.create()
                message.append("stdout mismatch")
                binary.release()
                return Option[string.String].some(value = message)
        Option.none:
            if not run_capture.stdout.is_empty():
                common_mod.release_capture_result(ref_of(run_capture))
                binary.release()
                return failure_message("stdout mismatch")
    var want_exit = 0
    match common_mod.json_number_field(spec, "exit"):
        Option.some as exit_value:
            want_exit = int<-exit_value.value
        Option.none:
            pass
    if run_capture.status.exit_code != long<-want_exit or run_capture.status.term_signal != 0:
        common_mod.release_capture_result(ref_of(run_capture))
        binary.release()
        return failure_message("exit mismatch")
    var stderr_failure = check_stderr_contains(spec, run_capture.stderr.as_str())
    var result = Option[string.String].none
    match stderr_failure:
        Option.some as failed:
            result = Option[string.String].some(value = string.String.from_str(failed.value.as_str()))
        Option.none:
            pass
    common_mod.release_capture_result(ref_of(run_capture))
    binary.release()
    return result


function evaluate_case(
    root: str,
    self_bin: str,
    source: str,
    spec: ptr[json.Object],
) -> Option[string.String]:
    var mode = "run"
    match common_mod.json_string_field(spec, "mode"):
        Option.some as value:
            mode = value.value
        Option.none:
            pass
    var strict = false
    match common_mod.json_bool_field(spec, "strict"):
        Option.some as value:
            strict = value.value
        Option.none:
            pass
    var strict_inference = false
    match common_mod.json_bool_field(spec, "strict_inference"):
        Option.some as value:
            strict_inference = value.value
        Option.none:
            pass
    if mode == "verify-ir":
        return evaluate_verify_ir(root, self_bin, source, spec)
    if mode == "check":
        return evaluate_check(root, self_bin, source, spec, strict, strict_inference)
    if mode == "run":
        return evaluate_run(root, self_bin, source, spec, strict, strict_inference)
    return failure_message("unknown mode")


public function run(args: span[str]) -> int:
    var self_arg = "build/stage2/mtc"
    var filter = ""
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(2, "missing value for --self")
                return 2
            self_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--filter":
            if index >= args.len:
                common_mod.die(2, "missing value for --filter")
                return 2
            filter = unsafe: read(args.data + index)
            index += 1
        else if argument == "-q" or argument == "--quiet":
            pass
        else if argument == "-h" or argument == "--help":
            io.print_line("usage: mtc-tools conformance [--self PATH] [--filter SUBSTRING] [-q]")
            return 0
        else:
            var message = common_mod.build_message(array[str, 3]("error: unknown argument ", argument, ""))
            common_mod.die(2, message.as_str())
            return 2
    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = common_mod.resolve_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not fs.is_file(self_path.as_str()):
        common_mod.die(2, "error: compiler not executable")
        return 2
    var directory = common_mod.resolve_path(root.as_str(), "conformance")
    let target_array = array[str, 1](directory.as_str())
    var all_files = common_mod.collect_mt_files(root.as_str(), target_array.as_span(), false)
    directory.release()
    var cases = vec.Vec[string.String].create()
    var fi: ptr_uint = 0
    while fi < all_files.len():
        let item = all_files.get(fi) else:
            break
        let value = unsafe: read(item).as_str()
        if filter.len == 0 or value.contains_substring(filter):
            cases.push(string.String.from_str(value))
        fi += 1
    common_mod.release_owned_texts(ref_of(all_files))
    if cases.len() == 0:
        common_mod.release_owned_texts(ref_of(cases))
        common_mod.die(2, "error: no conformance cases")
        return 2
    var failures = vec.Vec[Failure].create()
    var ci: ptr_uint = 0
    while ci < cases.len():
        let source_ptr = cases.get(ci) else:
            break
        let source = unsafe: read(source_ptr)
        let relative = common_mod.relative_to_root(root.as_str(), source.as_str())
        var name = case_name(relative)
        var expected_file = expectation_path(source.as_str())
        var failed: Option[string.String] = Option[string.String].none
        if not fs.is_file(expected_file.as_str()):
            failed = failure_message("missing expectation")
        else:
            var source_text = common_mod.read_text_required(source.as_str())
            let citation_ok = has_spec_citation(source_text.as_str())
            source_text.release()
            if not citation_ok:
                failed = failure_message("missing '# Spec: <section>' citation")
            else:
                var expectation_root = common_mod.load_json_required(expected_file.as_str())
                var spec_pointer = expectation_root.object_value
                if spec_pointer == null:
                    failed = failure_message("invalid expectation JSON")
                else:
                    failed = evaluate_case(root.as_str(), self_path.as_str(), source.as_str(), spec_pointer)
                json.release_value(expectation_root)
        expected_file.release()
        match failed:
            Option.some as message:
                failures.push(Failure(name = name, message = message.value))
            Option.none:
                name.release()
        ci += 1
    var failure_index: ptr_uint = 0
    while failure_index < failures.len():
        let item = failures.get(failure_index) else:
            break
        unsafe:
            var line = common_mod.build_message(array[str, 5](
                "FAIL - ",
                read(item).name.as_str(),
                ": ",
                read(item).message.as_str(),
                "",
            ))
            io.print_line(line.as_str())
        failure_index += 1
    var summary = common_mod.build_message(array[str, 7](
        "conformance: ",
        common_mod.uint_string(cases.len() - failures.len()).as_str(),
        " passed, ",
        common_mod.uint_string(failures.len()).as_str(),
        " failed of ",
        common_mod.uint_string(cases.len()).as_str(),
        "",
    ))
    io.print_line(summary.as_str())
    let status = if failures.len() == 0: 0 else: 1
    var fdi: ptr_uint = 0
    while fdi < failures.len():
        let item = failures.get(fdi) else:
            break
        unsafe:
            var value = read(item)
            value.name.release()
            value.message.release()
        fdi += 1
    failures.release()
    common_mod.release_owned_texts(ref_of(cases))
    return status
