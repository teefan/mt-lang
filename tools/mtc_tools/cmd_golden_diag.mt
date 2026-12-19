import std.stdio as io
import std.fs as fs
import std.string as string
import std.vec as vec
import std.parse as parse_mod
import std.json as json
import common as common_mod
import diags as diags_mod


struct DiagRow:
    relative: string.String
    digest: string.String
    rc: int
    diags: vec.Vec[diags_mod.Diag]


function usage() -> void:
    io.print_err_line("usage: mtc-tools golden-diag [parse|check] [TARGET...] --expect FILE [options]")
    io.print_err_line("       mtc-tools golden-diag [parse|check] [TARGET...] --record FILE [options]")
    io.print_err_line("  TARGET           files or directories (default: std examples projects/mtc/src)")
    io.print_err_line("  --self PATH      compiler binary (default: build/stage2/mtc)")
    io.print_err_line("  -j N             parallel workers (default: 4, hard-capped)")
    io.print_err_line("  --timeout SEC    per-invocation timeout (default: 120)")
    io.print_err_line("  --max-files N    print at most N differing files (default: 10)")
    io.print_err_line("  -q, --quiet      print only the summary")
    io.print_err_line("  --record FILE    record the compiler's diagnostics to FILE")
    io.print_err_line("  --expect FILE    replay FILE and fail on any difference")


function expected_row_matches(row: DiagRow, expected_object: ptr[json.Object]) -> bool:
    match unsafe: read(expected_object).get_number("rc"):
        Option.some as rc_value:
            if int<-rc_value.value != row.rc:
                return false
        Option.none:
            return false
    let expected_diags_ptr = unsafe: read(expected_object).get_array("diags") else:
        return false
    unsafe:
        if read(expected_diags_ptr).len() != row.diags.len():
            return false
        var index: ptr_uint = 0
        while index < row.diags.len():
            let expected_entry = read(expected_diags_ptr).get(index) else:
                return false
            let entry_array = read(expected_entry).array_value else:
                return false
            if read(entry_array).len() != 4:
                return false
            let actual_diag_ptr = row.diags.get(index) else:
                return false
            let actual_diag = read(actual_diag_ptr)
            match read(entry_array).get_string(0):
                Option.some as code_value:
                    if not code_value.value.equal(actual_diag.code.as_str()):
                        return false
                Option.none:
                    return false
            match read(entry_array).get_string(1):
                Option.some as message_value:
                    if not message_value.value.equal(actual_diag.message.as_str()):
                        return false
                Option.none:
                    return false
            match read(entry_array).get_number(2):
                Option.some as line_value:
                    if int<-line_value.value != actual_diag.line:
                        return false
                Option.none:
                    return false
            match read(entry_array).get_number(3):
                Option.some as column_value:
                    if int<-column_value.value != actual_diag.column:
                        return false
                Option.none:
                    return false
            index += 1
    return true


function build_diag_row_json(row: ptr[DiagRow]) -> json.Value:
    var row_value = json.create_object_value()
    let row_object = row_value.object_value else:
        fatal(c"golden_diag missing row object")
    unsafe:
        read(row_object).set("digest", json.string_from_str(read(row).digest.as_str()))
        read(row_object).set("rc", json.number_value(double<-read(row).rc))
    var diags_value = json.create_array_value()
    let diags_array = diags_value.array_value else:
        fatal(c"golden_diag missing diags array")
    var index: ptr_uint = 0
    let diag_count = unsafe: read(row).diags.len()
    while index < diag_count:
        let diag = unsafe: read(row).diags.get(index) else:
            break
        var entry_value = json.create_array_value()
        let entry_array = entry_value.array_value else:
            fatal(c"golden_diag missing diag entry array")
        unsafe:
            read(entry_array).push(json.string_from_str(read(diag).code.as_str()))
            read(entry_array).push(json.string_from_str(read(diag).message.as_str()))
            read(entry_array).push(json.number_value(double<-read(diag).line))
            read(entry_array).push(json.number_value(double<-read(diag).column))
            read(diags_array).push(entry_value)
        index += 1
    unsafe:
        read(row_object).set("diags", diags_value)
    return row_value


function build_payload(mode: str, rows: ref[vec.Vec[DiagRow]]) -> json.Value:
    var root_value = json.create_object_value()
    let root_object = root_value.object_value else:
        fatal(c"golden_diag missing root object")
    unsafe:
        read(root_object).set("format", json.number_value(1.0))
        read(root_object).set("gate", json.string_from_str("golden_diag"))
    var data_value = json.create_object_value()
    let data_object = data_value.object_value else:
        fatal(c"golden_diag missing data object")
    unsafe:
        read(data_object).set("mode", json.string_from_str(mode))
    var files_value = json.create_object_value()
    let files_object = files_value.object_value else:
        fatal(c"golden_diag missing files object")
    var index: ptr_uint = 0
    while index < rows.len():
        let row = rows.get(index) else:
            break
        let row_value = build_diag_row_json(row)
        unsafe:
            read(files_object).set(read(row).relative.as_str(), row_value)
        index += 1
    unsafe:
        read(data_object).set("files", files_value)
        read(root_object).set("data", data_value)
    return root_value


function sort_rows(rows: ref[vec.Vec[DiagRow]]) -> void:
    var index: ptr_uint = 1
    while index < rows.len():
        var inner = index
        while inner > 0:
            let left = rows.get(inner - 1) else:
                break
            let right = rows.get(inner) else:
                break
            if unsafe: read(left).relative.as_str().compare(read(right).relative.as_str()) <= 0:
                break
            rows.swap(inner - 1, inner)
            inner -= 1
        index += 1


function release_rows(rows: ref[vec.Vec[DiagRow]]) -> void:
    var index: ptr_uint = 0
    while index < rows.len():
        let row = rows.get(index) else:
            break
        unsafe:
            var value = read(row)
            value.relative.release()
            value.digest.release()
            var diag_vec = value.diags
            diags_mod.release_diags(ref_of(diag_vec))
        index += 1
    rows.release()


public function run(args: span[str]) -> int:
    var mode = "check"
    var self_arg = "build/stage2/mtc"
    var jobs = 4
    var timeout_s = 120
    var quiet = false
    var max_files = 10
    var record_arg = ""
    var expect_arg = ""
    var targets = vec.Vec[str].create()
    var index: ptr_uint = 2
    if index < args.len:
        let first = unsafe: read(args.data + index)
        if first == "parse" or first == "check":
            mode = first
            index += 1
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(2, "missing value for --self")
                return 2
            self_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "-j":
            if index >= args.len:
                common_mod.die(2, "missing value for -j")
                return 2
            jobs = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--timeout":
            if index >= args.len:
                common_mod.die(2, "missing value for --timeout")
                return 2
            timeout_s = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "-q" or argument == "--quiet":
            quiet = true
        else if argument == "--max-files":
            if index >= args.len:
                common_mod.die(2, "missing value for --max-files")
                return 2
            max_files = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--record":
            if index >= args.len:
                common_mod.die(2, "missing value for --record")
                return 2
            record_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--expect":
            if index >= args.len:
                common_mod.die(2, "missing value for --expect")
                return 2
            expect_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "-h" or argument == "--help":
            usage()
            targets.release()
            return 0
        else if argument.starts_with("-"):
            var message = common_mod.build_message(array[str, 3]("error: unknown option ", argument, ""))
            targets.release()
            common_mod.die(2, message.as_str())
            return 2
        else:
            targets.push(argument)
    let job_count = common_mod.clamp_jobs(jobs)
    if record_arg.len > 0 and expect_arg.len > 0:
        targets.release()
        common_mod.die(1, "error: --record and --expect are mutually exclusive")
        return 1
    if record_arg.len == 0 and expect_arg.len == 0:
        targets.release()
        common_mod.die(1, "error: pass --expect FILE to replay the oracle or --record FILE to refresh it")
        return 1

    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = common_mod.resolve_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not fs.is_file(self_path.as_str()):
        targets.release()
        var message = common_mod.build_message(array[str, 3]("error: compiler not found: ", self_path.as_str(), ""))
        common_mod.die(1, message.as_str())
        return 1

    let default_targets = array[str, 3]("std", "examples", "projects/mtc/src")
    let target_span = if targets.len() > 0: targets.as_span() else: default_targets.as_span()
    var files = common_mod.collect_mt_files(root.as_str(), target_span, true)
    targets.release()

    var has_expected = false
    var expected_root = json.null_value()
    var expected_files: ptr[json.Object]?= null
    var changed_inputs: ptr_uint = 0
    var unrecorded_inputs: ptr_uint = 0
    if expect_arg.len > 0:
        var expect_path = common_mod.resolve_path(root.as_str(), expect_arg)
        expected_root = common_mod.load_golden_root(expect_path.as_str(), "golden_diag")
        expect_path.release()
        has_expected = true
        let expected_object = expected_root.object_value else:
            json.release_value(expected_root)
            common_mod.die(1, "error: golden fixture is not an object")
            return 1
        let data_object = common_mod.json_require_object(expected_object, "data")
        var fixture_mode = common_mod.json_require_string(data_object, "mode")
        let mode_equal = fixture_mode.as_str().equal(mode)
        fixture_mode.release()
        if not mode_equal:
            json.release_value(expected_root)
            common_mod.die(1, "error: fixture mode does not match requested mode")
            return 1
        expected_files = common_mod.json_require_object(data_object, "files")
        var selected = vec.Vec[string.String].create()
        var fi: ptr_uint = 0
        while fi < files.len():
            let file = files.get(fi) else:
                break
            let file_str = unsafe: read(file).as_str()
            let relative = common_mod.relative_to_root(root.as_str(), file_str)
            var digest = common_mod.sha256_file(file_str)
            var select = false
            let files_object = expected_files else:
                common_mod.die(1, "error: missing expected files table")
                return 1
            let row_ptr = unsafe: read(files_object).get(relative) else:
                unrecorded_inputs += 1
                digest.release()
                fi += 1
                continue
            let row_object = unsafe: read(row_ptr).object_value else:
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

    var plans = vec.Vec[common_mod.RunPlan].create()
    var fi: ptr_uint = 0
    while fi < files.len():
        let file = files.get(fi) else:
            break
        let file_str = unsafe: read(file).as_str()
        var command = vec.Vec[str].create()
        command.push(self_path.as_str())
        command.push(mode)
        command.push(file_str)
        plans.push(common_mod.make_run_plan(command.as_span(), timeout_s, true))
        command.release()
        fi += 1
    var results = common_mod.run_plans(ref_of(plans), root.as_str(), job_count)
    common_mod.release_run_plans(ref_of(plans))

    var rows = vec.Vec[DiagRow].create()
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
        var parsed = diags_mod.parse_diagnostics(capture.stdout.as_str(), capture.stderr.as_str())
        capture.stdout.release()
        capture.stderr.release()
        let relative = common_mod.relative_to_root(root.as_str(), file_str)
        var digest = common_mod.sha256_file(file_str)
        rows.push(DiagRow(
            relative = string.String.from_str(relative),
            digest = digest,
            rc = rc,
            diags = parsed,
        ))
        ri += 1
    results.release()
    sort_rows(ref_of(rows))

    var differ_count: ptr_uint = 0
    var diff_lines = vec.Vec[string.String].create()
    let diff_limit = ptr_uint<-max_files * 4
    if has_expected:
        let files_object = expected_files else:
            common_mod.die(1, "error: missing expected files table")
            return 1
        var row_index: ptr_uint = 0
        while row_index < rows.len():
            let row = rows.get(row_index) else:
                break
            let expected_row = unsafe: read(files_object).get(unsafe: read(row).relative.as_str()) else:
                common_mod.die(1, "error: golden fixture changed during replay")
                return 1
            let expected_object = unsafe: read(expected_row).object_value else:
                common_mod.die(1, "error: malformed golden row")
                return 1
            if not expected_row_matches(unsafe: read(row), expected_object):
                differ_count += 1
                if diff_lines.len() < diff_limit:
                    var line = common_mod.build_message(array[str, 3](
                        unsafe: read(row).relative.as_str(),
                        ": diagnostic row differs",
                        "",
                    ))
                    diff_lines.push(line)
            row_index += 1

    if record_arg.len > 0:
        var record_path = common_mod.resolve_path(root.as_str(), record_arg)
        var payload = build_payload(mode, ref_of(rows))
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
            var line = common_mod.build_message(array[str, 5](
                "recorded ",
                common_mod.uint_string(rows.len()).as_str(),
                " file(s) -> ",
                record_arg,
                "",
            ))
            io.print_line(line.as_str())
        release_rows(ref_of(rows))
        common_mod.release_owned_texts(ref_of(files))
        if has_expected:
            json.release_value(expected_root)
        diff_lines.release()
        return 0

    var summary = common_mod.build_message(array[str, 10](
        "mode=",
        mode,
        " files=",
        common_mod.uint_string(rows.len()).as_str(),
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
        io.print_line(unsafe: read(line).as_str())
        di += 1
    let status = if differ_count == 0: 0 else: 1
    release_rows(ref_of(rows))
    common_mod.release_owned_texts(ref_of(files))
    if has_expected:
        json.release_value(expected_root)
    diff_lines.release()
    return status
