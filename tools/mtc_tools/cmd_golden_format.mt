import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.json as json
import std.parse as parse_mod
import std.process as process_mod
import common as common_mod


struct FormatRow:
    relative: string.String
    digest: string.String
    is_error: bool
    value: string.String


struct ModeResult:
    mode: string.String
    rows: vec.Vec[FormatRow]


function usage() -> void:
    io.print_err_line("usage: mtc-tools golden_format [MODE...] [TARGET...] --expect FILE [options]")
    io.print_err_line("       mtc-tools golden_format [MODE...] [TARGET...] --record FILE [options]")
    io.print_err_line("  MODE      preserve | tidy | canonical | all (default: all)")
    io.print_err_line("  TARGET    files or directories (default: repository root)")
    io.print_err_line("  --self PATH      compiler binary (default: build/stage2/mtc)")
    io.print_err_line("  -j, --jobs N     parallel workers (default: min(cpus, 4))")
    io.print_err_line("  --timeout SEC    per-invocation timeout (default: 30)")
    io.print_err_line("  --mem-mb MB      virtual-memory cap (0 = off)")
    io.print_err_line("  --max-diffs N    differing files to detail (default: 20)")
    io.print_err_line("  --keep           keep generated outputs under tmp/golden-format")
    io.print_err_line("  --record FILE    record the per-mode output hashes to FILE")
    io.print_err_line("  --expect FILE    replay FILE and fail on any difference")
    io.print_err_line("  -q, --quiet      print only the summary")


function is_mode(value: str) -> bool:
    return value == "preserve" or value == "tidy" or value == "canonical"


function excluded_relative(relative: str) -> bool:
    if relative.starts_with("test/mt/diagnostics/") or relative.starts_with("bindings/vscode/"):
        return true
    let excluded = array[str, 7](".git", ".opencode", "build", "dist", "node_modules", "third_party", "tmp")
    let excluded_span = excluded.as_span()
    var start: ptr_uint = 0
    while start <= relative.len:
        var end = start
        while end < relative.len and relative.byte_at(end) != 47:
            end += 1
        let part = relative.slice(start, end - start)
        var index: ptr_uint = 0
        while index < 7:
            let candidate = unsafe: read(excluded_span.data + index)
            if part.equal(candidate):
                return true
            index += 1
        if end >= relative.len:
            break
        start = end + 1
    return false


function skip_path_for_root(root: str, path: str) -> bool:
    if path.starts_with(root) and path.len > root.len and path.byte_at(root.len) == 47:
        return excluded_relative(common_mod.relative_to_root(root, path))
    return false


function collect_directory_files(
    root: str,
    directory: str,
    files: ref[vec.Vec[string.String]],
) -> void:
    match fs.list_entries(directory):
        Result.success as payload:
            var entries = payload.value
            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as name:
                        var child = path_ops.join(directory, name.value)
                        if fs.is_directory(child.as_str()):
                            if not skip_path_for_root(root, child.as_str()):
                                collect_directory_files(root, child.as_str(), files)
                        else if child.as_str().ends_with(".mt") and not skip_path_for_root(root, child.as_str()):
                            if not common_mod.contains_list(files, child.as_str()):
                                files.push(string.String.from_str(child.as_str()))
                        child.release()
                    Option.none:
                        pass
                index += 1
            entries.release()
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 3](
                "error: cannot list ", directory, f": #{error.message.as_str()}"
            ))
            error.release()
            common_mod.die(1, message.as_str())


function expand_targets(root: str, targets: span[str]) -> vec.Vec[string.String]:
    var files = vec.Vec[string.String].create()
    var ti: ptr_uint = 0
    while ti < targets.len:
        let target = unsafe: read(targets.data + ti)
        var resolved = common_mod.resolve_path(root, target)
        if fs.is_directory(resolved.as_str()):
            collect_directory_files(root, resolved.as_str(), ref_of(files))
        else if fs.exists(resolved.as_str()):
            if not common_mod.contains_list(ref_of(files), resolved.as_str()):
                files.push(string.String.from_str(resolved.as_str()))
        else:
            var message = common_mod.build_message(array[str, 3]("warning: target does not exist: ", target, ""))
            io.print_err_line(message.as_str())
        resolved.release()
        ti += 1
    files.sort_by(proc(
        left: ptr[string.String],
        right: ptr[string.String]
    ) -> int: unsafe: read(left).as_str().compare(unsafe: read(right).as_str()))
    return files


function mode_lock_path(root: str) -> string.String:
    var result = path_ops.join(root, "tmp")
    var next = path_ops.join(result.as_str(), "golden-format")
    result.release()
    return next


function mode_self_dir(root: str, mode: str) -> string.String:
    var base = mode_lock_path(root)
    var mode_path = path_ops.join(base.as_str(), mode)
    base.release()
    var self_dir = path_ops.join(mode_path.as_str(), "self")
    mode_path.release()
    return self_dir


function write_keep_output(self_dir: str, index: ptr_uint, suffix: str, content: str) -> void:
    var number = common_mod.uint_string(index)
    var filename = string.String.create()
    filename.append(number.as_str())
    number.release()
    filename.append(suffix)
    var path = path_ops.join(self_dir, filename.as_str())
    filename.release()
    common_mod.write_text_required(path.as_str(), content)
    path.release()


function remove_tree_if_present(path: str) -> void:
    if fs.is_directory(path):
        match fs.remove_tree(path):
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass


function build_payload(mode_results: ref[vec.Vec[ModeResult]]) -> json.Value:
    var root_value = json.create_object_value()
    let root_object = root_value.object_value else:
        fatal(c"golden_format missing root object")
    unsafe:
        read(root_object).set("format", json.number_value(1.0))
        read(root_object).set("gate", json.string_from_str("golden_format"))
    var data_value = json.create_object_value()
    let data_object = data_value.object_value else:
        fatal(c"golden_format missing data object")
    var modes_value = json.create_array_value()
    let modes_array = modes_value.array_value else:
        fatal(c"golden_format missing modes array")
    var files_value = json.create_object_value()
    let files_object = files_value.object_value else:
        fatal(c"golden_format missing files object")
    var mi: ptr_uint = 0
    while mi < mode_results.len():
        let mode_result = mode_results.get(mi) else:
            break
        unsafe:
            read(modes_array).push(json.string_from_str(read(mode_result).mode.as_str()))
        var mode_files = json.create_object_value()
        let mode_files_object = mode_files.object_value else:
            fatal(c"golden_format missing mode files object")
        var ri: ptr_uint = 0
        let row_count = unsafe: read(mode_result).rows.len()
        while ri < row_count:
            let row = unsafe: read(mode_result).rows.get(ri) else:
                break
            var row_value = json.create_object_value()
            let row_object = row_value.object_value else:
                fatal(c"golden_format missing row object")
            unsafe:
                read(row_object).set("digest", json.string_from_str(read(row).digest.as_str()))
                if read(row).is_error:
                    read(row_object).set("error", json.string_from_str(read(row).value.as_str()))
                else:
                    read(row_object).set("sha256", json.string_from_str(read(row).value.as_str()))
                read(mode_files_object).set(read(row).relative.as_str(), row_value)
            ri += 1
        unsafe:
            read(files_object).set(read(mode_result).mode.as_str(), mode_files)
        mi += 1
    unsafe:
        read(data_object).set("modes", modes_value)
        read(data_object).set("files", files_value)
        read(root_object).set("data", data_value)
    return root_value


public function run(args: span[str]) -> int:
    var self_arg = "build/stage2/mtc"
    var cpu_count = int<-process_mod.cpu_count()
    var jobs = cpu_count
    if jobs > 4:
        jobs = 4
    if jobs < 1:
        jobs = 1
    var timeout_s = 30
    var mem_mb = 0
    var max_diffs = 20
    var keep = false
    var quiet = false
    var record_arg = ""
    var expect_arg = ""
    var modes = vec.Vec[str].create()
    var targets = vec.Vec[str].create()
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --self")
                return 2
            self_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "-j" or argument == "--jobs":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --jobs")
                return 2
            jobs = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--timeout":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --timeout")
                return 2
            timeout_s = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--mem-mb":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --mem-mb")
                return 2
            mem_mb = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--max-diffs":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --max-diffs")
                return 2
            max_diffs = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--keep":
            keep = true
        else if argument == "-q" or argument == "--quiet":
            quiet = true
        else if argument == "--record":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --record")
                return 2
            record_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--expect":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --expect")
                return 2
            expect_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "-h" or argument == "--help":
            usage()
            modes.release()
            targets.release()
            return 0
        else if is_mode(argument):
            var present = false
            var mi: ptr_uint = 0
            while mi < modes.len():
                let entry = modes.get(mi) else:
                    break
                unsafe:
                    if read(entry).equal(argument):
                        present = true
                mi += 1
            if not present:
                modes.push(argument)
        else if argument == "all":
            modes.release()
            modes = vec.Vec[str].create()
            let all_modes = array[str, 3]("preserve", "tidy", "canonical")
            let all_span = all_modes.as_span()
            var ai: ptr_uint = 0
            while ai < all_span.len:
                modes.push(unsafe: read(all_span.data + ai))
                ai += 1
        else:
            targets.push(argument)
    if modes.len() == 0:
        let all_modes = array[str, 3]("preserve", "tidy", "canonical")
        let all_span = all_modes.as_span()
        var ai: ptr_uint = 0
        while ai < all_span.len:
            modes.push(unsafe: read(all_span.data + ai))
            ai += 1
    let job_count = common_mod.clamp_jobs(jobs)
    var root = common_mod.repo_root()
    defer: root.release()
    defer: modes.release()
    defer: targets.release()
    var self_path = common_mod.resolve_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not fs.is_file(self_path.as_str()):
        common_mod.die(1, "error: compiler not found or not executable")
        return 1
    if record_arg.len > 0 and expect_arg.len > 0:
        common_mod.die(1, "error: --record and --expect are mutually exclusive")
        return 1
    if record_arg.len == 0 and expect_arg.len == 0:
        common_mod.die(1, "error: pass --expect FILE to replay the oracle or --record FILE to refresh it")
        return 1
    if not quiet:
        var line = common_mod.build_message(array[str, 2]("self: ", self_path.as_str()))
        io.print_line(line.as_str())
    if targets.len() == 0:
        targets.push(root.as_str())

    var has_expected = false
    var expected_root = json.null_value()
    var expected_files: ptr[json.Object]?= null
    var first_mode_object: ptr[json.Object]?= null
    if expect_arg.len > 0:
        var expect_path = common_mod.resolve_path(root.as_str(), expect_arg)
        expected_root = common_mod.load_golden_root(expect_path.as_str(), "golden_format")
        expect_path.release()
        has_expected = true
        let expected_object = expected_root.object_value else:
            json.release_value(expected_root)
            common_mod.die(1, "error: golden fixture is not an object")
            return 1
        let data_object = common_mod.json_require_object(expected_object, "data")
        expected_files = common_mod.json_require_object(data_object, "files")
        let files_object = expected_files else:
            json.release_value(expected_root)
            common_mod.die(1, "error: missing expected files table")
            return 1
        let first_entry = unsafe: read(files_object).entries.get(0) else:
            json.release_value(expected_root)
            common_mod.die(1, "error: empty expected files table")
            return 1
        let first_value = unsafe: read(first_entry).value
        first_mode_object = first_value.object_value
        if first_mode_object == null:
            json.release_value(expected_root)
            common_mod.die(1, "error: malformed expected mode table")
            return 1

    var files = expand_targets(root.as_str(), targets.as_span())
    if files.len() == 0:
        common_mod.release_owned_texts(ref_of(files))
        common_mod.die(1, "error: no .mt files found")
        return 1
    var changed_inputs: ptr_uint = 0
    var unrecorded_inputs: ptr_uint = 0
    if has_expected:
        var selected = vec.Vec[string.String].create()
        let first_object = first_mode_object else:
            common_mod.die(1, "error: missing expected mode table")
            return 1
        var fi: ptr_uint = 0
        while fi < files.len():
            let file = files.get(fi) else:
                break
            let file_str = unsafe: read(file).as_str()
            let relative = common_mod.relative_to_root(root.as_str(), file_str)
            var digest = common_mod.sha256_file(file_str)
            var select = false
            let row_ptr = unsafe: read(first_object).get(relative) else:
                unrecorded_inputs += 1
                digest.release()
                fi += 1
                continue
            let row_object = unsafe: read(row_ptr).object_value else:
                unrecorded_inputs += 1
                digest.release()
                fi += 1
                continue
            match unsafe: read(row_object).get_string("digest"):
                Option.some as stored:
                    if stored.value.equal(digest.as_str()):
                        select = true
                    else:
                        changed_inputs += 1
                Option.none:
                    changed_inputs += 1
            if select:
                selected.push(string.String.from_str(file_str))
            digest.release()
            fi += 1
        common_mod.release_owned_texts(ref_of(files))
        files = selected

    var mem_kib: ptr_uint = 0
    if mem_mb > 0:
        let mem_value = ptr_uint<-mem_mb
        mem_kib = mem_value * 1024
    var mode_results = vec.Vec[ModeResult].create()
    var mi: ptr_uint = 0
    while mi < modes.len():
        let mode_ptr = modes.get(mi) else:
            break
        let mode = unsafe: read(mode_ptr)
        var mode_flag = string.String.create()
        mode_flag.append("--")
        mode_flag.append(mode)
        var plans = vec.Vec[common_mod.RunPlan].create()
        var fi: ptr_uint = 0
        while fi < files.len():
            let file = files.get(fi) else:
                break
            var command = vec.Vec[str].create()
            command.push(self_path.as_str())
            command.push("format")
            command.push(mode_flag.as_str())
            command.push(unsafe: read(file).as_str())
            plans.push(common_mod.make_run_plan_mem(command.as_span(), timeout_s, mem_kib))
            command.release()
            fi += 1
        mode_flag.release()
        var self_dir = string.String.create()
        if keep:
            self_dir = mode_self_dir(root.as_str(), mode)
            remove_tree_if_present(self_dir.as_str())
            match fs.create_directories(self_dir.as_str()):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                Result.success:
                    pass
        var results = common_mod.run_plans(ref_of(plans), root.as_str(), job_count)
        common_mod.release_run_plans(ref_of(plans))
        var rows = vec.Vec[FormatRow].create()
        var ri: ptr_uint = 0
        while ri < results.len():
            let result_ptr = results.get(ri) else:
                break
            var capture = unsafe: read(result_ptr)
            let file_ptr = files.get(ri) else:
                break
            let file_str = unsafe: read(file_ptr).as_str()
            var rc = int<-capture.status.exit_code
            if capture.status.term_signal != 0:
                rc = 128 + capture.status.term_signal
            let relative = common_mod.relative_to_root(root.as_str(), file_str)
            var digest = common_mod.sha256_file(file_str)
            if rc == 0:
                var sha = common_mod.sha256_text(capture.stdout.as_str())
                if keep:
                    write_keep_output(self_dir.as_str(), ri, ".out", capture.stdout.as_str())
                rows.push(FormatRow(
                    relative = string.String.from_str(relative),
                    digest = digest,
                    is_error = false,
                    value = sha,
                ))
            else:
                var failure_line = common_mod.first_line_trimmed(capture.stderr.as_str())
                var normalized_root = failure_line.replace(root.as_str(), "<ROOT>")
                failure_line.release()
                var normalized_self = normalized_root.replace(self_path.as_str(), "<SELF>")
                normalized_root.release()
                if keep:
                    var mixed = string.String.create()
                    mixed.append(capture.stderr.as_str())
                    mixed.append("\n(exit ")
                    var rc_text = common_mod.int_string(rc)
                    mixed.append(rc_text.as_str())
                    rc_text.release()
                    mixed.append(")")
                    write_keep_output(self_dir.as_str(), ri, ".err", mixed.as_str())
                    mixed.release()
                rows.push(FormatRow(
                    relative = string.String.from_str(relative),
                    digest = digest,
                    is_error = true,
                    value = normalized_self,
                ))
            capture.stdout.release()
            capture.stderr.release()
            ri += 1
        results.release()
        mode_results.push(ModeResult(mode = string.String.from_str(mode), rows = rows))
        if not quiet:
            var line = common_mod.build_message(array[str, 5](
                mode,
                " ",
                common_mod.uint_string(files.len()).as_str(),
                " file(s) recorded",
                "",
            ))
            io.print_line(line.as_str())
        self_dir.release()
        mi += 1

    if record_arg.len > 0:
        var record_path = common_mod.resolve_path(root.as_str(), record_arg)
        var payload = build_payload(ref_of(mode_results))
        match json.render_pretty(payload):
            Result.success as rendered:
                var content = rendered.value
                content.append("\n")
                common_mod.write_text_required(record_path.as_str(), content.as_str())
                content.release()
            Result.failure as failure:
                var error = failure.error
                var message = common_mod.build_message(array[str, 3](
                    "error: cannot render golden fixture: ", error.message.as_str(), ""
                ))
                error.message.release()
                common_mod.die(1, message.as_str())
        json.release_value(payload)
        record_path.release()
        if not quiet:
            var line = common_mod.build_message(array[str, 8](
                "recorded ",
                common_mod.uint_string(mode_results.len()).as_str(),
                " mode(s) over ",
                common_mod.uint_string(files.len()).as_str(),
                " file(s) -> ",
                record_arg,
                "",
                "",
            ))
            io.print_line(line.as_str())
        release_mode_results(ref_of(mode_results))
        common_mod.release_owned_texts(ref_of(files))
        if has_expected:
            json.release_value(expected_root)
        return 0

    var differ_count: ptr_uint = 0
    var diff_lines = vec.Vec[string.String].create()
    let diff_limit = ptr_uint<-max_diffs * 2
    if has_expected:
        let files_object = expected_files else:
            common_mod.die(1, "error: missing expected files table")
            return 1
        var mi_check: ptr_uint = 0
        while mi_check < mode_results.len():
            let mode_result = mode_results.get(mi_check) else:
                break
            let expected_mode = unsafe: read(files_object).get_object(unsafe: read(mode_result).mode.as_str()) else:
                common_mod.die(1, "error: missing expected mode table")
                return 1
            var ri: ptr_uint = 0
            let row_count = unsafe: read(mode_result).rows.len()
            while ri < row_count:
                let row = unsafe: read(mode_result).rows.get(ri) else:
                    break
                let row_relative = unsafe: read(row).relative.as_str()
                let expected_row = unsafe: read(expected_mode).get(row_relative) else:
                    differ_count += 1
                    ri += 1
                    continue
                let expected_object = unsafe: read(expected_row).object_value else:
                    differ_count += 1
                    ri += 1
                    continue
                var matches = false
                if unsafe: read(row).is_error:
                    match unsafe: read(expected_object).get_string("error"):
                        Option.some as expected_value:
                            if expected_value.value.equal(unsafe: read(row).value.as_str()):
                                matches = true
                        Option.none:
                            pass
                else:
                    match unsafe: read(expected_object).get_string("sha256"):
                        Option.some as expected_value:
                            if expected_value.value.equal(unsafe: read(row).value.as_str()):
                                matches = true
                        Option.none:
                            pass
                if not matches:
                    differ_count += 1
                    if diff_lines.len() < diff_limit:
                        var line = common_mod.build_message(array[str, 5](
                            unsafe: read(mode_result).mode.as_str(),
                            ".",
                            row_relative,
                            ": output differs",
                            "",
                        ))
                        diff_lines.push(line)
                ri += 1
            mi_check += 1
    var summary = common_mod.build_message(array[str, 10](
        "modes=",
        common_mod.uint_string(mode_results.len()).as_str(),
        " files=",
        common_mod.uint_string(files.len()).as_str(),
        " changed=",
        common_mod.uint_string(changed_inputs).as_str(),
        " unrecorded=",
        common_mod.uint_string(unrecorded_inputs).as_str(),
        " differ=",
        common_mod.uint_string(differ_count).as_str(),
    ))
    io.print_line(summary.as_str())
    var di: ptr_uint = 0
    while di < diff_lines.len():
        let line = diff_lines.get(di) else:
            break
        unsafe:
            var prefixed = common_mod.build_message(array[str, 3]("  ", read(line).as_str(), ""))
            io.print_line(prefixed.as_str())
        di += 1
    var output_root = mode_lock_path(root.as_str())
    if keep:
        var line = common_mod.build_message(array[str, 2]("outputs kept under ", output_root.as_str()))
        io.print_line(line.as_str())
    else:
        remove_tree_if_present(output_root.as_str())
    output_root.release()
    let status = if differ_count == 0: 0 else: 1
    release_mode_results(ref_of(mode_results))
    common_mod.release_owned_texts(ref_of(files))
    if has_expected:
        json.release_value(expected_root)
    diff_lines.release()
    return status


function release_mode_results(mode_results: ref[vec.Vec[ModeResult]]) -> void:
    var mi: ptr_uint = 0
    while mi < mode_results.len():
        let item = mode_results.get(mi) else:
            break
        unsafe:
            var value = read(item)
            value.mode.release()
            var ri: ptr_uint = 0
            while ri < value.rows.len():
                let row = value.rows.get(ri) else:
                    break
                var entry = read(row)
                entry.relative.release()
                entry.digest.release()
                entry.value.release()
                ri += 1
            value.rows.release()
        mi += 1
    mode_results.release()
