## End-to-end smoke for the AI-first compiler services (`mtc query`,
## `context`, `impact`, `verify`) over a disposable Git fixture, including
## intentional failure and recovery plus existing CLI regression checks.
##
##   mtc-tools services_smoke [--self PATH] [--verbose]

import std.fs as fs
import std.json as json
import std.path as path_ops
import std.process as process_mod
import std.stdio as io
import std.str
import std.string as string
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
    exercise_query_and_context(root.as_str(), self_path.as_str(), fixture.repo.as_str())
    exercise_impact_verify(root.as_str(), self_path.as_str(), fixture.repo.as_str())
    io.print_line("services smoke OK")
    return 0
