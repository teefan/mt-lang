import std.stdio as io
import std.fs as fs
import std.string as string
import std.vec as vec
import std.parse as parse_mod
import common as common_mod


struct MessageCount:
    message: string.String
    count: ptr_uint


struct TargetCount:
    target: string.String
    count: ptr_uint


function usage() -> void:
    io.print_err_line("usage: mtc-tools strict-types-census [options]")
    io.print_err_line("  --self PATH          compiler binary (default: build/stage2/mtc)")
    io.print_err_line("  --targets LIST       comma-separated paths (default: std,examples,projects/mtc/src)")
    io.print_err_line("  --fail-on-warning    exit 1 when any strict warning remains")
    io.print_err_line("  --jobs N             parallel check processes (default 4, capped at 4)")
    io.print_err_line("  -q, --quiet          print only the pair table")


function add_target_count(targets: ref[vec.Vec[TargetCount]], target: str) -> void:
    var index: ptr_uint = 0
    while index < targets.len():
        let item = targets.get(index) else:
            break
        unsafe:
            if read(item).target.as_str().equal(target):
                read(item).count += 1
                return
        index += 1
    targets.push(TargetCount(target = string.String.from_str(target), count = 1))


function add_message_count(counts: ref[vec.Vec[MessageCount]], message: str) -> void:
    var index: ptr_uint = 0
    while index < counts.len():
        let item = counts.get(index) else:
            break
        unsafe:
            if read(item).message.as_str().equal(message):
                read(item).count += 1
                return
        index += 1
    counts.push(MessageCount(message = string.String.from_str(message), count = 1))


function has_seen(seen: ref[vec.Vec[string.String]], line: str) -> bool:
    return common_mod.contains_list(seen, line)


function consume_warning_lines(
    text: str,
    target: str,
    seen: ref[vec.Vec[string.String]],
    counts: ref[vec.Vec[MessageCount]],
    per_target: ref[vec.Vec[TargetCount]],
) -> void:
    let prefix = "warning[strict-types]: "
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text.len:
        let at_end = index == text.len
        let newline = not at_end and text.byte_at(index) == 10
        if at_end or newline:
            if index > start or newline:
                var end = index
                if end > start and text.byte_at(end - 1) == 13:
                    end -= 1
                let line = text.slice(start, end - start)
                if line.starts_with(prefix) and not has_seen(ref_of(seen), line):
                    seen.push(string.String.from_str(line))
                    var body = line.slice(prefix.len, line.len - prefix.len)
                    var message = body
                    match body.find_substring(" -- "):
                        Option.some as divider:
                            message = body.slice(0, divider.value)
                        Option.none:
                            pass
                    add_message_count(ref_of(counts), message)
                    add_target_count(ref_of(per_target), target)
            if at_end:
                break
            start = index + 1
        index += 1


function shard_command(
    self_bin: str,
    root: str,
    files: ref[vec.Vec[string.String]],
    start: ptr_uint,
    end: ptr_uint,
) -> common_mod.RunPlan:
    var args = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(args), self_bin)
    common_mod.push_arg(ref_of(args), "check")
    common_mod.push_arg(ref_of(args), "--strict-types")
    var index = start
    while index < end:
        let item = files.get(index) else:
            break
        common_mod.push_arg(ref_of(args), unsafe: read(item).as_str())
        index += 1
    common_mod.push_arg(ref_of(args), "-I")
    common_mod.push_arg(ref_of(args), root)
    let plan = common_mod.make_run_plan_strings(ref_of(args), 0, false)
    common_mod.release_arg_strings(ref_of(args))
    return plan


function run_target_checks(
    self_bin: str,
    root: str,
    files: ref[vec.Vec[string.String]],
    job_count: ptr_uint,
    out_text: ref[string.String],
    out_exit: ref[int],
) -> void:
    if files.len() == 0:
        read(out_exit) = 0
        return
    var shard_count: ptr_uint = 1
    if job_count > 1 and files.len() > 1:
        shard_count = job_count
        if shard_count > files.len():
            shard_count = files.len()
    var shard_size = (files.len() + shard_count - 1) / shard_count
    var plans = vec.Vec[common_mod.RunPlan].create()
    var start: ptr_uint = 0
    while start < files.len():
        var end = start + shard_size
        if end > files.len():
            end = files.len()
        plans.push(shard_command(self_bin, root, files, start, end))
        start = end
    var results = common_mod.run_plans(ref_of(plans), root, shard_count)
    common_mod.release_run_plans(ref_of(plans))
    var exit_status = 0
    var ri: ptr_uint = 0
    while ri < results.len():
        let item = results.get(ri) else:
            break
        unsafe:
            var capture = read(item)
            out_text.append(capture.stdout.as_str())
            out_text.append(capture.stderr.as_str())
            if exit_status == 0 and capture.status.exit_code != 0:
                exit_status = int<-capture.status.exit_code
            capture.stdout.release()
            capture.stderr.release()
        ri += 1
    results.release()
    read(out_exit) = exit_status


function sort_message_counts(counts: ref[vec.Vec[MessageCount]]) -> void:
    var index: ptr_uint = 1
    while index < counts.len():
        var inner = index
        while inner > 0:
            let left = counts.get(inner - 1) else:
                break
            let right = counts.get(inner) else:
                break
            let left_count = unsafe: read(left).count
            let right_count = unsafe: read(right).count
            var ordered = left_count > right_count
            if left_count == right_count:
                ordered = unsafe: read(left).message.as_str().compare(read(right).message.as_str()) <= 0
            if ordered:
                break
            counts.swap(inner - 1, inner)
            inner -= 1
        index += 1


public function run(args: span[str]) -> int:
    var self_arg = "build/stage2/mtc"
    var quiet = false
    var fail_on_warning = false
    var jobs = 4
    var targets = vec.Vec[string.String].create()
    let default_targets = array[str, 3]("std", "examples", "projects/mtc/src")
    let default_span = default_targets.as_span()
    var ti: ptr_uint = 0
    while ti < default_span.len:
        common_mod.push_arg(ref_of(targets), unsafe: read(default_span.data + ti))
        ti += 1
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
        else if argument == "--targets":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --targets")
                return 2
            let list = unsafe: read(args.data + index)
            index += 1
            common_mod.release_owned_texts(ref_of(targets))
            targets = vec.Vec[string.String].create()
            var split_source = string.String.from_str(list)
            var split = split_source.split(",")
            var si: ptr_uint = 0
            while si < split.len():
                let piece = split.get(si) else:
                    break
                let piece_str = unsafe: read(piece).as_str()
                if piece_str.len > 0:
                    common_mod.push_arg(ref_of(targets), piece_str)
                si += 1
            split.release()
            split_source.release()
        else if argument == "-q" or argument == "--quiet":
            quiet = true
        else if argument == "--fail-on-warning":
            fail_on_warning = true
        else if argument == "--jobs":
            if index >= args.len:
                common_mod.die(2, "error: missing value for --jobs")
                return 2
            jobs = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "-h" or argument == "--help":
            usage()
            common_mod.release_owned_texts(ref_of(targets))
            return 0
        else:
            var message = common_mod.build_message(array[str, 3]("error: unknown argument ", argument, ""))
            common_mod.release_owned_texts(ref_of(targets))
            common_mod.die(2, message.as_str())
            return 2
    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = common_mod.resolve_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not fs.is_file(self_path.as_str()):
        common_mod.release_owned_texts(ref_of(targets))
        common_mod.die(2, "error: compiler not executable")
        return 2
    if targets.len() == 0:
        common_mod.release_owned_texts(ref_of(targets))
        common_mod.die(2, "error: no targets")
        return 2
    var job_count: ptr_uint = 4
    if jobs < 1:
        job_count = 1
    else if jobs < 4:
        job_count = ptr_uint<-jobs
    var counts = vec.Vec[MessageCount].create()
    var per_target = vec.Vec[TargetCount].create()
    var seen = vec.Vec[string.String].create()
    var target_index: ptr_uint = 0
    while target_index < targets.len():
        let target_item = targets.get(target_index) else:
            break
        let target_name = unsafe: read(target_item).as_str()
        var resolved = common_mod.resolve_path(root.as_str(), target_name)
        if not fs.exists(resolved.as_str()):
            var message = common_mod.build_message(array[str, 3]("warning: target not found: ", target_name, ""))
            io.print_err_line(message.as_str())
            resolved.release()
            target_index += 1
            continue
        if not quiet:
            var line = common_mod.build_message(array[str, 2]("scanning ", target_name))
            io.print_line(line.as_str())
        let target_array = array[str, 1](resolved.as_str())
        var files = common_mod.collect_mt_files(root.as_str(), target_array.as_span(), false)
        var text = string.String.create()
        var exit_status = 0
        run_target_checks(
            self_path.as_str(),
            root.as_str(),
            ref_of(files),
            job_count,
            ref_of(text),
            ref_of(exit_status),
        )
        consume_warning_lines(text.as_str(), target_name, ref_of(seen), ref_of(counts), ref_of(per_target))
        if not quiet and exit_status != 0:
            var line = common_mod.build_message(array[str, 5](
                "  ",
                target_name,
                ": check exited ",
                common_mod.int_string(exit_status).as_str(),
                "",
            ))
            io.print_line(line.as_str())
        text.release()
        common_mod.release_owned_texts(ref_of(files))
        resolved.release()
        target_index += 1
    var total: ptr_uint = 0
    var ci: ptr_uint = 0
    while ci < counts.len():
        let item = counts.get(ci) else:
            break
        total += unsafe: read(item).count
        ci += 1
    io.print_line("")
    var overall = common_mod.build_message(array[str, 7](
        "strict-types census: ",
        common_mod.uint_string(total).as_str(),
        " unique warning(s), ",
        common_mod.uint_string(counts.len()).as_str(),
        " distinct pair(s)",
        "",
        "",
    ))
    io.print_line(overall.as_str())
    var ti2: ptr_uint = 0
    while ti2 < per_target.len():
        let item = per_target.get(ti2) else:
            break
        unsafe:
            var line = common_mod.build_message(array[str, 6](
                "  ",
                read(item).target.as_str(),
                ": ",
                common_mod.uint_string(read(item).count).as_str(),
                " warning(s)",
                "",
            ))
            io.print_line(line.as_str())
        ti2 += 1
    io.print_line("")
    sort_message_counts(ref_of(counts))
    var ci2: ptr_uint = 0
    while ci2 < counts.len():
        let item = counts.get(ci2) else:
            break
        unsafe:
            var line = common_mod.build_message(array[str, 5](
                common_mod.uint_string(read(item).count).as_str(),
                "\t",
                read(item).message.as_str(),
                "",
                "",
            ))
            io.print_line(line.as_str())
        ci2 += 1
    let status = if fail_on_warning and total > 0: 1 else: 0
    var cleanup_index: ptr_uint = 0
    while cleanup_index < counts.len():
        let item = counts.get(cleanup_index) else:
            break
        unsafe:
            read(item).message.release()
        cleanup_index += 1
    counts.release()
    var pt_index: ptr_uint = 0
    while pt_index < per_target.len():
        let item = per_target.get(pt_index) else:
            break
        unsafe:
            read(item).target.release()
        pt_index += 1
    per_target.release()
    common_mod.release_owned_texts(ref_of(seen))
    common_mod.release_owned_texts(ref_of(targets))
    return status
