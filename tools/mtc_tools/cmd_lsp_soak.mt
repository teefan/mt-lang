import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str as text
import std.vec as vec
import std.json as json
import std.parse as parse_mod
import std.fmt as fmt
import std.time as time_mod
import std.process as process_mod
import common as common_mod
import lsp_snapshot_json as jh
import lsp_snapshot_client as lsp_client


struct RssSample:
    cycle: int
    rss: int
    peak: int


struct RssPair:
    rss: int
    peak: int


function usage() -> void:
    io.print_err_line(
        "usage: lsp_soak [--bin BIN] [--cycles N] [--mode full|tokens|diag|refs] [--workspace DIR] [--file REL] [--label NAME] [--quiet]"
    )


function path_to_uri(path: str) -> string.String:
    var result = string.String.with_capacity(path.len + 8)
    result.append("file://")
    var index: ptr_uint = 0
    while index < path.len:
        let value = path.byte_at(index)
        if value == 47:
            result.push_byte(47)
        else if ascii_uri_safe(value):
            result.push_byte(value)
        else:
            result.push_byte(37)
            result.push_byte(hex_upper(value >> 4))
            result.push_byte(hex_upper(value & 0x0F))
        index += 1
    return result


function hex_upper(value: ubyte) -> ubyte:
    if value < 10:
        return 48 + value
    return 55 + value


function ascii_uri_safe(value: ubyte) -> bool:
    if value >= 48 and value <= 57:
        return true
    if value >= 65 and value <= 90:
        return true
    if value >= 97 and value <= 122:
        return true
    return value == 45 or value == 46 or value == 95 or value == 126


function generate_workspace(workspace: str) -> void:
    var main_path = path_ops.join(workspace, "main.mt")
    defer: main_path.release()
    if fs.exists(main_path.as_str()):
        return
    match fs.create_directories(workspace):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    var lib_a = string.String.with_capacity(8192)
    lib_a.append("public struct Point:\n    x: int\n    y: int\n\n")
    var lib_b = string.String.with_capacity(8192)
    lib_b.append("public const SCALE: int = 3\n\n")
    var index: int = 0
    while index < 120:
        lib_a.append_format(
            f"public function helper_#{index}(p: Point) -> int:\n    return p.x + p.y + #{index}\n\n"
        )
        lib_b.append_format(
            f"public function scale_#{index}(v: int) -> int:\n    return v * #{index}\n\n"
        )
        index += 1
    var lib_a_path = path_ops.join(workspace, "lib_a.mt")
    defer: lib_a_path.release()
    var lib_b_path = path_ops.join(workspace, "lib_b.mt")
    defer: lib_b_path.release()
    common_mod.write_text_required(lib_a_path.as_str(), lib_a.as_str())
    common_mod.write_text_required(lib_b_path.as_str(), lib_b.as_str())
    lib_a.release()
    lib_b.release()

    var main_source = string.String.with_capacity(32768)
    main_source.append("import lib_a\nimport lib_b\n\n")
    index = 0
    while index < 220:
        let helper = index % 120
        main_source.append_format(
            f"function use_#{index}(p: lib_a.Point, v: int) -> int:\n    let a = lib_a.helper_#{helper}(p)\n    let b = lib_b.scale_#{helper}(v)\n    return a + b\n\n"
        )
        index += 1
    main_source.append(
        "function main() -> int:\n    let p = lib_a.Point(x = 1, y = 2)\n    return use_0(p, lib_b.SCALE)\n"
    )
    common_mod.write_text_required(main_path.as_str(), main_source.as_str())
    main_source.release()


function build_change_text(base: str, even_cycle: bool) -> string.String:
    var value = string.String.with_capacity(base.len + 8)
    value.append(base)
    if even_cycle:
        value.append("\n# soak\n")
    return value


function open_params(uri: str, content: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    let document_object = jh.object_ptr(document)
    jh.set_string(document_object, "uri", uri)
    jh.set_string(document_object, "languageId", "milk-tea")
    jh.set_int(document_object, "version", 1)
    jh.set_string(document_object, "text", content)
    jh.set_value(object, "textDocument", document)
    return value


function did_change_params(uri: str, version: int, content: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    let document_object = jh.object_ptr(document)
    jh.set_string(document_object, "uri", uri)
    jh.set_int(document_object, "version", version)
    jh.set_value(object, "textDocument", document)
    var changes = jh.new_array()
    let array = jh.array_ptr(changes)
    var change = jh.new_object()
    jh.set_string(jh.object_ptr(change), "text", content)
    jh.push_value(array, change)
    jh.set_value(object, "contentChanges", changes)
    return value


function text_document_params(uri: str) -> json.Value:
    var value = jh.new_object()
    let object = jh.object_ptr(value)
    var document = jh.new_object()
    jh.set_string(jh.object_ptr(document), "uri", uri)
    jh.set_value(object, "textDocument", document)
    return value


function position_params(uri: str, line: int, character: int) -> json.Value:
    var value = text_document_params(uri)
    let object = jh.object_ptr(value)
    var position = jh.new_object()
    let position_object = jh.object_ptr(position)
    jh.set_int(position_object, "line", line)
    jh.set_int(position_object, "character", character)
    jh.set_value(object, "position", position)
    return value


function references_params(uri: str, line: int, character: int) -> json.Value:
    var value = position_params(uri, line, character)
    let object = jh.object_ptr(value)
    var context = jh.new_object()
    jh.set_bool(jh.object_ptr(context), "includeDeclaration", true)
    jh.set_value(object, "context", context)
    return value


function find_status_number(status: str, field: str) -> int:
    match status.find_substring(field):
        Option.some as position:
            var index = position.value + field.len
            while index < status.len:
                let byte_value = status.byte_at(index)
                if byte_value != 32 and byte_value != 9:
                    break
                index += 1
            var result: int = 0
            var digits = false
            while index < status.len:
                let byte_value = status.byte_at(index)
                if byte_value < 48 or byte_value > 57:
                    break
                result = result * 10 + int<-(byte_value - 48)
                index += 1
                digits = true
            if digits:
                return result
            return 0
        Option.none:
            return 0


function rss_kb(pid: int) -> RssPair:
    var path = string.String.create()
    path.append_format(f"/proc/#{pid}/status")
    let path_view = path.as_str()
    match fs.read_text(path_view):
        Result.failure as failure:
            var error = failure.error
            error.release()
            path.release()
            return RssPair(rss = 0, peak = 0)
        Result.success as payload:
            var content = payload.value
            let status = content.as_str()
            let rss = find_status_number(status, "VmRSS:")
            let peak = find_status_number(status, "VmHWM:")
            content.release()
            path.release()
            return RssPair(rss = rss, peak = peak)


function least_squares_slope(samples: ref[vec.Vec[RssSample]]) -> double:
    if samples.len() < 3:
        return 0.0
    let count = double<-(samples.len() - 1)
    var sum_x: double = 0.0
    var sum_y: double = 0.0
    var index: ptr_uint = 1
    while index < samples.len():
        let sample = samples.get(index) else:
            break
        sum_x += double<-unsafe: read(sample).cycle
        sum_y += double<-unsafe: read(sample).rss
        index += 1
    let mean_x = sum_x / count
    let mean_y = sum_y / count
    var numerator: double = 0.0
    var denominator: double = 0.0
    index = 1
    while index < samples.len():
        let sample = samples.get(index) else:
            break
        let dx = double<-unsafe: read(sample).cycle - mean_x
        let dy = double<-unsafe: read(sample).rss - mean_y
        numerator += dx * dy
        denominator += dx * dx
        index += 1
    if denominator == 0.0:
        return 0.0
    return numerator / denominator


function raw_view_of_string(value: string.String) -> str:
    if value.len == 0:
        return ""
    let pointer = value.data else:
        return ""
    unsafe:
        return str(data = ptr[char]<-pointer, len = value.len)


function write_err_file(path: str, content: string.String) -> void:
    let view = raw_view_of_string(content)
    let bytes = text.as_byte_span(view)
    match fs.write_bytes(path, bytes):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function soak_request(client: ref[lsp_client.Client], method: str, params: json.Value) -> void:
    let response = lsp_client.client_request(client, method, params)
    json.release_value(response)
    lsp_client.client_drain_stderr(client)


public function run(args: span[str]) -> int:
    var bin_arg: str = ""
    var cycles: int = 200
    var label_arg: str = ""
    var has_label = false
    var workspace_arg: str = ""
    var file_arg: str = "main.mt"
    var quiet = false
    var mode: str = "full"
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--bin":
            if index >= args.len:
                common_mod.die(1, "missing value for --bin")
                return 1
            bin_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--cycles":
            if index >= args.len:
                common_mod.die(1, "missing value for --cycles")
                return 1
            cycles = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "--label":
            if index >= args.len:
                common_mod.die(1, "missing value for --label")
                return 1
            label_arg = unsafe: read(args.data + index)
            has_label = true
            index += 1
        else if argument == "--workspace":
            if index >= args.len:
                common_mod.die(1, "missing value for --workspace")
                return 1
            workspace_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--file":
            if index >= args.len:
                common_mod.die(1, "missing value for --file")
                return 1
            file_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--quiet":
            quiet = true
        else if argument == "--mode":
            if index >= args.len:
                common_mod.die(1, "missing value for --mode")
                return 1
            mode = unsafe: read(args.data + index)
            index += 1
        else if argument == "-h" or argument == "--help":
            usage()
            return 0
        else:
            var message = common_mod.build_message(array[str, 3]("unknown option ", argument, ""))
            common_mod.die(1, message.as_str())
            return 1

    let mode_ok = mode == "full" or mode == "tokens" or mode == "diag" or mode == "refs" or
        mode == "steady"
    if not mode_ok:
        var message = common_mod.build_message(array[str, 3]("unknown mode ", mode, ""))
        common_mod.die(1, message.as_str())
        return 1

    var root = common_mod.repo_root()
    defer: root.release()

    var bin_value: string.String
    if bin_arg.len > 0:
        bin_value = string.String.from_str(bin_arg)
    else:
        bin_value = path_ops.join(root.as_str(), "build/stage2/mtc")
    defer: bin_value.release()

    var workspace: string.String
    if workspace_arg.len > 0:
        workspace = common_mod.resolve_path(root.as_str(), workspace_arg)
    else:
        workspace = path_ops.join(root.as_str(), "tmp/soak-ws")
    defer: workspace.release()

    generate_workspace(workspace.as_str())

    var full_path = path_ops.join(workspace.as_str(), file_arg)
    defer: full_path.release()
    var base_content = common_mod.read_text_required(full_path.as_str())
    defer: base_content.release()

    var err_name = string.String.create()
    err_name.append("lsp-soak-")
    if has_label:
        err_name.append(label_arg)
    else:
        err_name.append("run")
    err_name.append(".err")
    var tmp_dir = path_ops.join(root.as_str(), "tmp")
    match fs.create_directories(tmp_dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass
    var err_path = path_ops.join(tmp_dir.as_str(), err_name.as_str())
    err_name.release()
    tmp_dir.release()
    defer: err_path.release()
    common_mod.write_text_required(err_path.as_str(), "")

    var command = vec.Vec[str].create()
    command.push(bin_value.as_str())
    command.push("lsp")
    let spawn_result = process_mod.spawn_in(command.as_span(), root.as_str())
    command.release()
    var child: process_mod.ChildProcess
    match spawn_result:
        Result.failure as failure:
            var error = failure.error
            var message = common_mod.build_message(array[str, 4](
                "error: cannot spawn ", bin_value.as_str(), ": ", error.message.as_str()
            ))
            error.release()
            common_mod.die(1, message.as_str())
            return 1
        Result.success as payload:
            child = payload.value

    var client = lsp_client.client_create(child, 180, root.as_str())
    lsp_client.client_set_envelope_only(ref_of(client), true)
    var uri = path_to_uri(full_path.as_str())
    defer: uri.release()
    var workspace_uri = path_to_uri(workspace.as_str())
    defer: workspace_uri.release()
    let uri_view = uri.as_str()

    var init_params = jh.new_object()
    let init_object = jh.object_ptr(init_params)
    jh.set_int(init_object, "processId", 0)
    jh.set_string(init_object, "rootUri", workspace_uri.as_str())
    jh.set_value(init_object, "capabilities", jh.new_object())
    let init_response = lsp_client.client_request(client, "initialize", init_params)
    json.release_value(init_response)
    lsp_client.client_drain_stderr(ref_of(client))
    if client.failed:
        common_mod.die(1, lsp_client.client_failure_message(client))
        return 1
    lsp_client.client_notify(client, "initialized", jh.new_object())
    lsp_client.client_notify(
        client, "textDocument/didOpen", open_params(uri_view, base_content.as_str())
    )
    lsp_client.client_drain_stderr(ref_of(client))

    var samples = vec.Vec[RssSample].create()
    defer: samples.release()
    let started = lsp_client.monotonic_ns()
    var cycle_index: int = 0
    while cycle_index < cycles:
        if mode != "steady":
            var change_text = build_change_text(
                base_content.as_str(), cycle_index % 2 == 0
            )
            let change_view = change_text.as_str()
            let change_params = did_change_params(uri_view, cycle_index + 2, change_view)
            change_text.release()
            lsp_client.client_notify(client, "textDocument/didChange", change_params)
        if mode == "steady" or mode == "full" or mode == "tokens":
            soak_request(
                ref_of(client), "textDocument/semanticTokens/full",
                text_document_params(uri_view),
            )
        if mode == "steady" or mode == "full" or mode == "diag":
            soak_request(
                ref_of(client), "textDocument/diagnostic", text_document_params(uri_view)
            )
        if mode == "steady" or mode == "full" or mode == "refs":
            soak_request(
                ref_of(client), "textDocument/references",
                references_params(uri_view, 3, 10),
            )
        if mode == "steady" or (mode == "full" and cycle_index % 10 == 0):
            soak_request(
                ref_of(client), "textDocument/hover", position_params(uri_view, 3, 10)
            )
        lsp_client.client_drain_stderr(ref_of(client))
        if cycle_index % 50 == 0:
            let sample = rss_kb(client.child.pid)
            samples.push(RssSample(
                cycle = cycle_index, rss = sample.rss, peak = sample.peak
            ))
            if not quiet:
                var progress = string.String.create()
                progress.append_format(
                    f"cycle #{cycle_index}: rss=#{sample.rss}KB peak=#{sample.peak}KB"
                )
                io.print_err_line(progress.as_str())
                progress.release()
        cycle_index += 1

    let final_rss = rss_kb(client.child.pid)
    let elapsed = double<-(lsp_client.monotonic_ns() - started) / 1000000000.0
    var has_cycle_sample = false
    if samples.len() > 0:
        let last_ptr = samples.get(samples.len() - 1) else:
            fatal(c"soak missing last sample")
        has_cycle_sample = unsafe: read(last_ptr).cycle == cycles
    if not has_cycle_sample:
        samples.push(RssSample(cycle = cycles, rss = final_rss.rss, peak = final_rss.peak))

    lsp_client.client_drain_stderr(ref_of(client))
    write_err_file(err_path.as_str(), client.stderr_buffer)
    lsp_client.client_shutdown(ref_of(client))
    lsp_client.client_release(ref_of(client))

    var baseline_rss = final_rss.rss
    if samples.len() > 0:
        let first_ptr = samples.get(0) else:
            fatal(c"soak missing first sample")
        baseline_rss = unsafe: read(first_ptr).rss
    var raw_slope: double = 0.0
    if cycles > 0:
        raw_slope = double<-(final_rss.rss - baseline_rss) / double<-cycles
    let ls_slope = least_squares_slope(ref_of(samples))

    var summary = string.String.create()
    summary.append("label=")
    if has_label:
        summary.append(label_arg)
    else:
        summary.append(bin_value.as_str())
    summary.append(" mode=")
    summary.append(mode)
    summary.append_format(f" cycles=#{cycles} elapsed=")
    fmt.append_double_precision(ref_of(summary), elapsed, 1)
    summary.append("s final_rss=")
    fmt.append_int(ref_of(summary), final_rss.rss)
    summary.append("KB peak_rss=")
    fmt.append_int(ref_of(summary), final_rss.peak)
    summary.append("KB slope=")
    fmt.append_double_precision(ref_of(summary), raw_slope, 1)
    summary.append("KB/cycle slope_ls=")
    fmt.append_double_precision(ref_of(summary), ls_slope, 1)
    summary.append("KB/cycle")
    io.print_line(summary.as_str())
    summary.release()

    if not quiet:
        var sample_index: ptr_uint = 0
        while sample_index < samples.len():
            let sample = samples.get(sample_index) else:
                break
            var line = string.String.create()
            line.append_format(
                f"  cycle #{unsafe: read(sample).cycle}: rss=#{unsafe: read(sample).rss}KB peak=#{unsafe: read(sample).peak}KB"
            )
            io.print_line(line.as_str())
            line.release()
            sample_index += 1
    return 0
