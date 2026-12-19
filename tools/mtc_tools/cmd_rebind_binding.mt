import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.json as json
import std.parse as parse_mod
import std.process as process_mod
import common as common_mod


function usage() -> void:
    io.print_err_line("usage: mtc-tools rebind_binding NAME|--all [--check|--write] [--self PATH] [--header PATH]")


function remove_temp(path: str) -> void:
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function json_escape_path(value: str) -> string.String:
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34 or byte_value == 92:
            result.append("\\")
        result.push_byte(byte_value)
        index += 1
    return result


function print_first_lines(stream: str, count: ptr_uint) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    var printed: ptr_uint = 0
    while index <= stream.len and printed < count:
        let at_end = index == stream.len
        let newline = not at_end and stream.byte_at(index) == 10
        if at_end or newline:
            if printed < count:
                let line = stream.slice(start, index - start)
                io.print_err_line(line)
            printed += 1
            if at_end:
                break
            start = index + 1
        index += 1


function line_views(text_value: str) -> vec.Vec[str]:
    var rows = vec.Vec[str].create()
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text_value.len:
        let at_end = index == text_value.len
        let newline = not at_end and text_value.byte_at(index) == 10
        if at_end or newline:
            if at_end and index == start and text_value.len > 0:
                break
            var end = index
            if newline:
                end += 1
            rows.push(text_value.slice(start, end - start))
            if at_end:
                break
            start = index + 1
        index += 1
    return rows


function first_difference(expected: str, actual: str, limit: int) -> void:
    var expected_lines = line_views(expected)
    var actual_lines = line_views(actual)
    var index: ptr_uint = 0
    while index < expected_lines.len() and index < actual_lines.len():
        let expected_line = expected_lines.get(index) else:
            break
        let actual_line = actual_lines.get(index) else:
            break
        let lines_equal = unsafe: read(expected_line).equal(unsafe: read(actual_line))
        if not lines_equal:
            break
        index += 1
    var line = common_mod.build_message(array[str, 5](
        "first difference at line ", common_mod.uint_string(index + 1).as_str(), "", "", ""
    ))
    io.print_line(line.as_str())
    if index < expected_lines.len():
        let expected_line = expected_lines.get(index) else:
            return
        var expected_view = unsafe: read(expected_line)
        var row = common_mod.build_message(array[str, 3]("  expected: ", expected_view, ""))
        io.print_line(row.as_str())
    if index < actual_lines.len():
        let actual_line = actual_lines.get(index) else:
            return
        var actual_view = unsafe: read(actual_line)
        var row = common_mod.build_message(array[str, 3]("  actual:   ", actual_view, ""))
        io.print_line(row.as_str())
    var shown: ptr_uint = 0
    var expected_index = index
    while expected_index < expected_lines.len() and shown < ptr_uint<-limit:
        let entry = expected_lines.get(expected_index) else:
            break
        var view = unsafe: read(entry).trim_ascii_whitespace()
        var row = common_mod.build_message(array[str, 4](
            "  -", common_mod.uint_string(expected_index + 1).as_str(), ": ", view
        ))
        io.print_line(row.as_str())
        expected_index += 1
        shown += 1
    shown = 0
    var actual_index = index
    while actual_index < actual_lines.len() and shown < ptr_uint<-limit:
        let entry = actual_lines.get(actual_index) else:
            break
        var view = unsafe: read(entry).trim_ascii_whitespace()
        var row = common_mod.build_message(array[str, 4](
            "  +", common_mod.uint_string(actual_index + 1).as_str(), ": ", view
        ))
        io.print_line(row.as_str())
        actual_index += 1
        shown += 1
    expected_lines.release()
    actual_lines.release()


function read_optional_text(path: str) -> string.String:
    match fs.read_text(path):
        Result.success as payload:
            return payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            return string.String.create()


public function run(args: span[str]) -> int:
    var self_arg = "build/stage2/mtc"
    var check = true
    var process_all = false
    var header_override = ""
    var max_diff = 12
    var names = vec.Vec[string.String].create()
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(2, "rebind: missing value for --self")
                return 2
            self_arg = unsafe: read(args.data + index)
            index += 1
        else if argument == "--header":
            if index >= args.len:
                common_mod.die(2, "rebind: missing value for --header")
                return 2
            header_override = unsafe: read(args.data + index)
            index += 1
        else if argument == "--check":
            check = true
        else if argument == "--write":
            check = false
        else if argument == "--all":
            process_all = true
        else if argument == "--max-diff":
            if index >= args.len:
                common_mod.die(2, "rebind: missing value for --max-diff")
                return 2
            max_diff = parse_mod.parse_int(unsafe: read(args.data + index), 10)
            index += 1
        else if argument == "-h" or argument == "--help":
            usage()
            common_mod.release_owned_texts(ref_of(names))
            return 0
        else if argument.starts_with("-"):
            var message = common_mod.build_message(array[str, 3]("rebind: unknown option ", argument, ""))
            common_mod.release_owned_texts(ref_of(names))
            common_mod.die(2, message.as_str())
            return 2
        else:
            names.push(string.String.from_str(argument))
    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = common_mod.resolve_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not fs.is_file(self_path.as_str()):
        var message = common_mod.build_message(array[str, 3]("rebind: compiler not found: ", self_path.as_str(), ""))
        common_mod.release_owned_texts(ref_of(names))
        common_mod.die(2, message.as_str())
        return 2
    if process_all:
        var raw_dir = common_mod.resolve_path(root.as_str(), "bindings/raw")
        if fs.is_directory(raw_dir.as_str()):
            match fs.list_entries(raw_dir.as_str()):
                Result.success as payload:
                    var entries = payload.value
                    var names_index: ptr_uint = 0
                    while names_index < entries.len():
                        match entries.get(names_index):
                            Option.some as entry:
                                if entry.value.ends_with(".json"):
                                    names.push(string.String.from_str(entry.value.slice(0, entry.value.len - 5)))
                            Option.none:
                                pass
                        names_index += 1
                    entries.release()
                Result.failure as failure:
                    var error = failure.error
                    error.release()
        raw_dir.release()
        names.sort_by(proc(
            left: ptr[string.String], right: ptr[string.String]
        ) -> int: unsafe: read(left).as_str().compare(unsafe: read(right).as_str()))
    if names.len() == 0:
        common_mod.die(2, "rebind: name or --all required")
        return 2
    var failures: ptr_uint = 0
    var changed: ptr_uint = 0
    var checked: ptr_uint = 0
    var ni: ptr_uint = 0
    while ni < names.len():
        let name_ptr = names.get(ni) else:
            break
        let name = unsafe: read(name_ptr).as_str()
        var table_path = common_mod.resolve_path(root.as_str(), "bindings/raw")
        var table_file = path_ops.join(table_path.as_str(), name)
        table_path.release()
        var full_table_file = string.String.create()
        full_table_file.append(table_file.as_str())
        full_table_file.append(".json")
        table_file.release()
        if not fs.is_file(full_table_file.as_str()):
            var message = common_mod.build_message(array[str, 5](
                name, ": no option table at bindings/raw/", name, ".json", ""
            ))
            io.print_err_line(message.as_str())
            failures += 1
            full_table_file.release()
            ni += 1
            continue
        var raw_table = common_mod.read_text_required(full_table_file.as_str())
        full_table_file.release()
        var table_root = json.null_value()
        match json.parse(raw_table.as_str()):
            Result.success as parsed:
                table_root = parsed.value
            Result.failure as failure:
                var error = failure.error
                error.release()
                io.print_err_line("rebind: invalid option table JSON")
                raw_table.release()
                failures += 1
                ni += 1
                continue
        let table_object = table_root.object_value else:
            io.print_err_line("rebind: option table is not an object")
            json.release_value(table_root)
            raw_table.release()
            failures += 1
            ni += 1
            continue
        var custom = false
        match common_mod.json_bool_field(table_object, "custom"):
            Option.some as value:
                custom = value.value
            Option.none:
                pass
        if custom:
            var message = common_mod.build_message(array[str, 3](name, ": custom binding, skipped", ""))
            io.print_line(message.as_str())
            json.release_value(table_root)
            raw_table.release()
            ni += 1
            continue
        var module_name = common_mod.json_require_string(table_object, "module_name")
        var header_path = common_mod.json_require_string(table_object, "header_path")
        var header_source = header_path.as_str()
        if header_override.len > 0:
            header_source = header_override
        var header = common_mod.resolve_path(root.as_str(), header_source)
        header_path.release()
        if not fs.is_file(header.as_str()):
            var message = common_mod.build_message(array[str, 6](
                name, ": header not found: ", header.as_str(), "", "", ""
            ))
            io.print_err_line(message.as_str())
            header.release()
            module_name.release()
            json.release_value(table_root)
            raw_table.release()
            failures += 1
            ni += 1
            continue
        var raw_module = common_mod.resolve_path(root.as_str(), "std/c")
        var raw_file = path_ops.join(raw_module.as_str(), name)
        raw_module.release()
        var raw_path = string.String.create()
        raw_path.append(raw_file.as_str())
        raw_path.append(".mt")
        raw_file.release()
        if not fs.is_file(raw_path.as_str()):
            var message = common_mod.build_message(array[str, 5](name, ": no raw module at std/c/", name, ".mt", ""))
            io.print_err_line(message.as_str())
            raw_path.release()
            header.release()
            module_name.release()
            json.release_value(table_root)
            raw_table.release()
            failures += 1
            ni += 1
            continue
        var temp_dir = string.String.create()
        match fs.create_temporary_directory_in_system_temp("mtc-rebind-"):
            Result.success as payload:
                temp_dir = payload.value
            Result.failure as failure:
                var error = failure.error
                error.release()
                io.print_err_line("rebind: cannot create temporary directory")
                raw_path.release()
                header.release()
                module_name.release()
                json.release_value(table_root)
                raw_table.release()
                failures += 1
                ni += 1
                continue
        var escaped_root = json_escape_path(root.as_str())
        var expanded = common_mod.replace_all_text(raw_table.as_str(), "$ROOT", escaped_root.as_str())
        escaped_root.release()
        var options_path = path_ops.join(temp_dir.as_str(), "options.json")
        common_mod.write_text_required(options_path.as_str(), expanded.as_str())
        expanded.release()
        var output_path = string.String.create()
        if check:
            var output_join = path_ops.join(temp_dir.as_str(), "out.mt")
            output_path = output_join
        else:
            output_path = string.String.from_str(raw_path.as_str())
        var command = vec.Vec[string.String].create()
        common_mod.push_arg(ref_of(command), self_path.as_str())
        common_mod.push_arg(ref_of(command), "bindgen")
        common_mod.push_arg(ref_of(command), module_name.as_str())
        common_mod.push_arg(ref_of(command), header.as_str())
        common_mod.push_arg(ref_of(command), "--options-json")
        common_mod.push_arg(ref_of(command), options_path.as_str())
        common_mod.push_arg(ref_of(command), "-o")
        common_mod.push_arg(ref_of(command), output_path.as_str())
        var policy_path = common_mod.resolve_path(root.as_str(), "bindings/nullable")
        var policy_file = path_ops.join(policy_path.as_str(), name)
        policy_path.release()
        var policy = string.String.create()
        policy.append(policy_file.as_str())
        policy.append(".json")
        policy_file.release()
        if fs.is_file(policy.as_str()):
            common_mod.push_arg(ref_of(command), "--nullable-policy")
            common_mod.push_arg(ref_of(command), policy.as_str())
        var capture = common_mod.run_capture_strings(ref_of(command), root.as_str(), 0, false)
        common_mod.release_arg_strings(ref_of(command))
        options_path.release()
        policy.release()
        if capture.status.exit_code != 0 or capture.status.term_signal != 0:
            var message = common_mod.build_message(array[str, 3](name, ": FAIL", ""))
            io.print_err_line(message.as_str())
            if not capture.stderr.is_empty():
                print_first_lines(capture.stderr.as_str(), 5)
            else:
                print_first_lines(capture.stdout.as_str(), 5)
            failures += 1
        else if check:
            var expected = common_mod.read_text_required(raw_path.as_str())
            var actual = read_optional_text(output_path.as_str())
            checked += 1
            if expected.as_str().equal(actual.as_str()):
                var message = common_mod.build_message(array[str, 3](name, ": OK", ""))
                io.print_line(message.as_str())
            else:
                changed += 1
                var message = common_mod.build_message(array[str, 3](name, ": DIFF", ""))
                io.print_line(message.as_str())
                first_difference(expected.as_str(), actual.as_str(), max_diff)
            expected.release()
            actual.release()
        else:
            var message = common_mod.build_message(array[str, 5](name, ": wrote std/c/", name, ".mt", ""))
            io.print_line(message.as_str())
        capture.stdout.release()
        capture.stderr.release()
        output_path.release()
        remove_temp(temp_dir.as_str())
        temp_dir.release()
        raw_path.release()
        header.release()
        module_name.release()
        json.release_value(table_root)
        raw_table.release()
        ni += 1

    var summary = common_mod.build_message(array[str, 8](
        "rebind: checked=",
        common_mod.uint_string(checked).as_str(),
        " changed=",
        common_mod.uint_string(changed).as_str(),
        " failed=",
        common_mod.uint_string(failures).as_str(),
        "",
        "",
    ))
    io.print_line(summary.as_str())
    var status = if failures == 0 and (if check: changed == 0 else: true): 0 else: 1
    common_mod.release_owned_texts(ref_of(names))
    return status
