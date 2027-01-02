# Native contract tests for the shared query/context/impact/verify analysis
# boundary, fact extraction, freshness, crash-only guards and process capture.
# Run with: mtc test projects/mtc

import std.env as env
import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.process as process_mod
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.main.query_cli as query_cli
import mtc.query.discovery as discovery_mod
import mtc.query.facts as facts_mod
import mtc.query.impact as impact_mod
import mtc.query.impact_git as impact_git
import mtc.query.inputs as inputs_mod
import mtc.query.output as output_mod
import mtc.query.process_runner as runner_mod
import mtc.query.project as project_mod
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols
import mtc.query.tap as tap_mod
import mtc.query.verify as verify_mod


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function write_in(root: str, rel: str, content: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("directories")
    fs.write_text(path.as_str(), content).expect("write fixture")


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function make_inventory_fixture(prefix: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"inventory\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/inventory.mt",
        "## Kho hàng tiếng Việt.\n\n## Whether incoming fits.\npublic function can_add(current: int, incoming: int, limit: int) -> bool:\n    let note = \"😀 can_add ```fence```\"\n    return current + incoming <= limit\n",
    )
    write_in(
        root.as_str(), "src/pickup.mt",
        "import inventory as inv\n\n\n## Wrapper.\npublic function try_pickup(current: int, incoming: int, limit: int) -> bool:\n    return inv.can_add(current, incoming, limit)\n",
    )
    write_in(
        root.as_str(), "src/distractor.mt",
        "## Same name, other module.\npublic function can_add(value: int) -> bool:\n    return value > 0\n",
    )
    write_in(
        root.as_str(), "src/shadow.mt",
        "public function shadowed() -> int:\n    let can_add = 4\n    return can_add + 1\n",
    )
    write_in(
        root.as_str(), "tests/inventory_test.mt",
        "import inventory\nimport pickup\n\n\n@[test]\nfunction test_exact() -> void:\n    expect(pickup.try_pickup(7, 3, 10))\n",
    )
    write_in(
        root.as_str(), "tests/unrelated_test.mt",
        "import distractor\n\n\n@[test]\nfunction test_distractor() -> void:\n    expect(distractor.can_add(2))\n",
    )
    return root


@[test]
function test_query_facts_identity_ranges_and_references() -> void:
    var root = make_inventory_fixture("mt-query-facts-")
    defer: remove_temp(ref_of(root))
    var target_opt = project_mod.resolve_target(
        Option[str].some(value = root.as_str()), span[str](),
        resolver.Platform.linux, true, false, false,
    ) else as error:
        defer: error.release()
        expect(false, error.as_str())
        return
    var target = target_opt
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect_eq(int<-snapshot.project_files.len(), 6)
    expect(not snapshot.has_errors())
    expect(snapshot.is_fresh())

    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()

    var candidates = resolve_mod.resolve_symbol(ref_of(facts), "can_add", Option[ptr_uint].none)
    defer: candidates.release()
    expect_eq(int<-candidates.candidates.len(), 2)
    let first_ptr = candidates.candidates.get(0) else:
        expect(false, "first candidate")
        return
    let second_ptr = candidates.candidates.get(1) else:
        expect(false, "second candidate")
        return
    let first_idx = unsafe: read(first_ptr)
    let second_idx = unsafe: read(second_ptr)
    let first_sym = facts.symbols.get(first_idx) else:
        expect(false, "first symbol")
        return
    let second_sym = facts.symbols.get(second_idx) else:
        expect(false, "second symbol")
        return
    let first_name = unsafe: read(first_sym).qualified_name.as_str()
    let second_name = unsafe: read(second_sym).qualified_name.as_str()
    expect(not first_name.equal(second_name))

    var selected = resolve_mod.resolve_symbol(
        ref_of(facts), "inventory.can_add", Option[ptr_uint].none,
    )
    defer: selected.release()
    let selected_idx = selected.selected else:
        expect(false, "qualified symbol resolved")
        return
    let sym_ptr = facts.symbols.get(selected_idx) else:
        expect(false, "symbol pointer")
        return
    let sym = unsafe: read(sym_ptr)
    expect(sym.line > 0)
    expect(sym.start_offset < sym.end_offset)
    let module_ptr = snapshot.find_module("inventory") else:
        expect(false, "inventory module")
        return
    let source_text = unsafe: read(module_ptr).source
    expect(source_text.slice(sym.start_offset, 4).equal("can_"))

    # No false reference from the string literal, comment, local shadow, or
    # prefix-named declaration.
    var references: ptr_uint = 0
    var index: ptr_uint = 0
    while index < facts.edges.len():
        let edge_ptr = facts.edges.get(index) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.target.as_str().equal("inventory.can_add") and edge.kind == "call":
            references += 1
        index += 1
    expect_eq(int<-references, 1)

    var impact_report = impact_mod.analyze_symbol_impact(
        ref_of(snapshot), ref_of(facts), selected_idx,
    )
    defer: impact_report.release()
    expect(not impact_report.fallback_required)
    expect_eq(int<-impact_report.selected_test_files, 1)
    expect_eq(int<-impact_report.full_test_files, 2)
    expect(impact_report.affected_files.len() >= 2)
    var rendered = impact_mod.render_impact_json(ref_of(impact_report), ref_of(snapshot))
    defer: rendered.release()
    expect(rendered.as_str().contains_substring("\"schema\":\"mtc.impact.v1\""))
    expect(rendered.as_str().contains_substring("\"fallback_required\":false"))
    expect(not rendered.as_str().contains_substring(root.as_str()))


@[test]
function test_snapshot_freshness_detects_edit_add_delete() -> void:
    var root = make_inventory_fixture("mt-query-fresh-")
    defer: remove_temp(ref_of(root))
    var target_opt = project_mod.resolve_target(
        Option[str].some(value = root.as_str()), span[str](),
        resolver.Platform.linux, true, false, false,
    ) else as error:
        defer: error.release()
        expect(false, error.as_str())
        return
    var target = target_opt
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(snapshot.is_fresh())
    write_in(
        root.as_str(), "src/pickup.mt",
        "import inventory as inv\n\n\n## Wrapper.\npublic function try_pickup(current: int, incoming: int, limit: int) -> bool:\n    return inv.can_add(current, incoming, limit + 0)\n",
    )
    expect(not snapshot.is_fresh())
    write_in(
        root.as_str(), "src/extra.mt",
        "public function extra() -> int:\n    return 1\n",
    )
    expect(not snapshot.is_fresh())


@[test]
function test_process_runner_sanitizes_truncates_and_times_out() -> void:
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("/bin/sh")
    command.push("-c")
    command.push("printf '\\377\\376hello\\n'")
    var capture = runner_mod.run_capture_limited(command, "/tmp", 5000.0, 256)
    defer: capture.release()
    expect(capture.started)
    expect(not capture.timed_out)
    expect(capture.exit_code == 0)
    let sanitized = capture.stdout.as_str()
    expect(sanitized.len >= 7)
    expect(sanitized.contains_substring("hello"))
    expect(sanitized.contains_substring("�"))

    var trunc_command = vec.Vec[str].create()
    defer: trunc_command.release()
    trunc_command.push("/bin/sh")
    trunc_command.push("-c")
    trunc_command.push("head -c 100000 /dev/zero | tr '\\000' 'x'")
    var truncated_capture = runner_mod.run_capture_limited(trunc_command, "/tmp", 5000.0, 256)
    defer: truncated_capture.release()
    expect(truncated_capture.started)
    expect(truncated_capture.truncated)
    expect(truncated_capture.stdout.len <= runner_mod.CHILD_CAPTURE_LIMIT)
    expect(truncated_capture.stdout_bytes >= 100000)

    var slow_command = vec.Vec[str].create()
    defer: slow_command.release()
    slow_command.push("/bin/sh")
    slow_command.push("-c")
    slow_command.push("sleep 5")
    var timed = runner_mod.run_capture_limited(slow_command, "/tmp", 150.0, 256)
    defer: timed.release()
    expect(timed.started)
    expect(timed.timed_out)


@[test]
function test_output_failure_documents_are_well_formed() -> void:
    var output = string.String.create()
    defer: output.release()
    output_mod.write_bare_failure_document(
        ref_of(output), "mtc.query.v1", "linux-x86_64", "query/target-error", "bad path",
    )
    let text = output.as_str()
    expect(text.starts_with("{\"schema\":\"mtc.query.v1\""))
    expect(text.contains_substring("\"diagnostics\":[{\"path\":\"\""))
    expect(text.ends_with("}]}"))


function release_test_strings(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function capture_owned_command(cwd: str, command: ref[vec.Vec[string.String]]) -> process_mod.CaptureResult:
    var views = vec.Vec[str].create()
    defer: views.release()
    var index: ptr_uint = 0
    while index < command.len():
        let item = command.get(index) else:
            break
        views.push(unsafe: read(item).as_str())
        index += 1
    return process_mod.capture_in(views.as_span(), cwd).expect("spawn helper command")


function git_capture(cwd: str, args: span[str]) -> process_mod.CaptureResult:
    var command = vec.Vec[string.String].create()
    defer: release_test_strings(ref_of(command))
    command.push(string.String.from_str("git"))
    command.push(string.String.from_str("-C"))
    command.push(string.String.from_str(cwd))
    var index: ptr_uint = 0
    while index < args.len:
        command.push(string.String.from_str(unsafe: read(args.data + index)))
        index += 1
    return capture_owned_command(cwd, ref_of(command))


function git_ok(cwd: str, args: span[str]) -> void:
    var capture = git_capture(cwd, args)
    defer: capture.stderr.release()
    defer: capture.stdout.release()
    if not capture.status.success():
        expect(false, capture.stderr.as_str())


function git_out(cwd: str, args: span[str]) -> string.String:
    var capture = git_capture(cwd, args)
    capture.stderr.release()
    if not capture.status.success():
        capture.stdout.release()
        expect(false, "git helper failed")
        return string.String.create()
    return capture.stdout


function git_commit(cwd: str, message: str) -> void:
    git_ok(cwd, array[str, 4]("commit", "-qm", message, "--allow-empty").as_span())


function target_for(root: str) -> project_mod.Target:
    return project_mod.resolve_target(
        Option[str].some(value = root), span[str](), resolver.Platform.linux, true, false, false,
    ).expect("resolve target fixture")


function write_bytes_file(root: str, rel: str, value: ubyte, count: ptr_uint) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("binary fixture dirs")
    var data = vec.Vec[ubyte].create()
    defer: data.release()
    var index: ptr_uint = 0
    while index < count:
        data.push(value)
        index += 1
    fs.write_bytes(path.as_str(), data.as_span()).expect("binary fixture write")


function snapshot_category(root: ref[snapshot_mod.Snapshot], path_rel: str, category: str) -> bool:
    var categories = vec.Vec[string.String].create()
    defer: release_test_strings(ref_of(categories))
    let _ = inputs_mod.classify_path(ref_of(root.build_inputs), path_rel, ref_of(categories))
    var index: ptr_uint = 0
    while index < categories.len():
        let item = categories.get(index) else:
            break
        if unsafe: read(item).as_str().equal(category):
            return true
        index += 1
    return false


function check_git_path_report(
    repo: str,
    package_root: str,
    expected_commit: str,
) -> void:
    var target = target_for(package_root)
    defer: target.release()
    var current_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: current_snapshot.release()
    var current_facts = facts_mod.build_facts(ref_of(current_snapshot))
    defer: current_facts.release()
    var base_checkout = impact_git.prepare_base_checkout(ref_of(target), "base").expect("base checkout")
    defer: base_checkout.release()
    expect_eq(base_checkout.revision.as_str(), "base")
    expect_eq(base_checkout.resolved_commit.as_str(), expected_commit)
    var base_operand = Option[str].some(value = base_checkout.base_root.as_str())
    var base_target = project_mod.resolve_target(
        base_operand, span[str](), resolver.Platform.linux, true, false, false,
    ).expect("base target")
    defer: base_target.release()
    var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
    defer: base_snapshot.release()
    expect(not base_snapshot.has_errors())
    var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
    defer: base_facts.release()
    var report = impact_mod.analyze_revision_impact(
        ref_of(base_checkout), ref_of(base_snapshot), ref_of(base_facts),
        ref_of(current_snapshot), ref_of(current_facts),
    )
    defer: report.release()
    expect_eq(report.base_revision.as_str(), "base")
    expect_eq(report.base_commit.as_str(), expected_commit)
    expect_eq(report.file_changes.len(), 7)
    let paths = array[str, 7](
        "assets/cờ.txt", "assets/space name.txt", "assets/removed.txt",
        "assets/đỏ.txt", "assets/tab new\tname.txt", "assets/staged added.txt",
        "assets/quote\"name.txt",
    )
    let statuses = array[str, 7](
        "modified", "modified", "deleted", "added", "added", "added", "modified",
    )
    var pi: ptr_uint = 0
    while pi < 7:
        var found = false
        var fi: ptr_uint = 0
        while fi < report.file_changes.len():
            let item = report.file_changes.get(fi) else:
                break
            let record = unsafe: read(item)
            if record.path_rel.as_str().equal(paths[pi]):
                expect_eq(record.status, statuses[pi])
                var has_asset = false
                var ci: ptr_uint = 0
                while ci < record.categories.len():
                    let cat = record.categories.get(ci) else:
                        break
                    if unsafe: read(cat).as_str().equal("asset"):
                        has_asset = true
                    ci += 1
                expect(has_asset, "changed asset is classified as asset")
                expect(record.relevant, "asset change is relevant")
                found = true
                break
            fi += 1
        expect(found, paths[pi])
        pi += 1
    expect(report.fallback_required)
    expect_eq(report.abi_impact, "none")
    var rendered = impact_mod.render_impact_json(ref_of(report), ref_of(current_snapshot))
    defer: rendered.release()
    expect(rendered.as_str().contains_substring("\"revision\":\"base\""))
    expect(rendered.as_str().contains_substring(expected_commit))
    expect(not rendered.as_str().contains_substring(repo))


function exercise_git_path_scenario(nested: bool) -> void:
    var repo = make_temp("mt-git-repo-")
    defer: remove_temp(ref_of(repo))
    var package_root = string.String.from_str(repo.as_str())
    defer: package_root.release()
    if nested:
        var joined = path_ops.join(repo.as_str(), "game")
        package_root.release()
        package_root = joined
        fs.create_directories(package_root.as_str()).expect("nested package dir")
    write_in(
        package_root.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n\n[build]\nassets = [\"assets\"]\n",
    )
    write_in(
        package_root.as_str(), "src/score.mt",
        "public function score() -> int:\n    return 1\n",
    )
    write_in(
        package_root.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    let tracked = array[str, 7](
        "assets/cờ.txt", "assets/space name.txt", "assets/tab\tname.txt",
        "assets/removed.txt", "assets/quote\"name.txt", "assets/giữ chỗ.txt",
        "assets/other.bin",
    )
    var ti: ptr_uint = 0
    while ti < 7:
        write_in(package_root.as_str(), tracked[ti], "before\n")
        ti += 1
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "base")
    git_ok(repo.as_str(), array[str, 3]("branch", "base", "HEAD").as_span())
    var commit_text = git_out(repo.as_str(), array[str, 2]("rev-parse", "base^{commit}").as_span())
    defer: commit_text.release()
    let expected_commit = commit_text.as_str().trim_ascii_whitespace()
    write_in(package_root.as_str(), "assets/cờ.txt", "after\n")
    write_in(package_root.as_str(), "assets/space name.txt", "after\n")
    write_in(package_root.as_str(), "assets/quote\"name.txt", "after\n")
    var removed_path = path_ops.join(package_root.as_str(), "assets/removed.txt")
    defer: removed_path.release()
    fs.remove(removed_path.as_str()).expect("remove tracked asset")
    write_in(package_root.as_str(), "assets/đỏ.txt", "new\n")
    write_in(package_root.as_str(), "assets/tab new\tname.txt", "new\n")
    write_in(package_root.as_str(), "assets/staged added.txt", "new\n")
    git_ok(
        package_root.as_str(),
        array[str, 3]("add", "assets/cờ.txt", "assets/staged added.txt").as_span(),
    )
    var quote_index = 0
    while quote_index < 2:
        let quote_value = if quote_index == 0: "true" else: "false"
        var config_args = array[str, 3]("config", "core.quotePath", quote_value)
        git_ok(repo.as_str(), config_args.as_span())
        check_git_path_report(repo.as_str(), package_root.as_str(), expected_commit)
        quote_index += 1


@[test]
function test_git_discovery_paths_root_and_nested() -> void:
    exercise_git_path_scenario(false)
    exercise_git_path_scenario(true)


@[test]
function test_git_discovery_failures_and_invalid_bytes() -> void:
    var repo = make_temp("mt-git-fail-")
    defer: remove_temp(ref_of(repo))
    write_in(
        repo.as_str(), "package.toml",
        "[package]\nname = \"p\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 1\n")
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "base")
    write_in(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 2\n")

    var fake_dir = make_temp("mt-fake-git-")
    defer: remove_temp(ref_of(fake_dir))
    var script = string.String.from_str("#!/bin/sh\n")
    defer: script.release()
    let real_git = if fs.is_file("/usr/bin/git"): "/usr/bin/git" else: "/bin/git"
    script.append("mode=\"$MT_TEST_GIT_MODE\"\n")
    script.append("if [ \"$3\" = \"diff\" ]; then\n")
    script.append("  case \"$mode\" in\n")
    script.append("    fail_diff) echo injected-diff >&2; exit 42;;\n")
    script.append("    malformed_diff) printf 'M\\0assets/x'; exit 0;;\n")
    script.append("    bad_status) printf 'Z\\0assets/x\\0'; exit 0;;\n")
    script.append("    invalid_utf8_diff) printf 'M\\0assets/bad\\377\\0'; exit 0;;\n")
    script.append("  esac\n")
    script.append("fi\n")
    script.append("if [ \"$3\" = \"ls-files\" ]; then\n")
    script.append("  case \"$mode\" in\n")
    script.append("    fail_ls) echo injected-ls >&2; exit 43;;\n")
    script.append("    malformed_ls) printf 'assets/x'; exit 0;;\n")
    script.append("    invalid_utf8_ls) printf 'assets/\\377\\0'; exit 0;;\n")
    script.append("  esac\n")
    script.append("fi\n")
    script.append("if [ \"$3\" = \"read-tree\" ]; then\n")
    script.append("  case \"$mode\" in\n")
    script.append("    fail_read_tree) echo injected-read-tree >&2; exit 44;;\n")
    script.append("  esac\n")
    script.append("fi\n")
    script.append("if [ \"$3\" = \"checkout-index\" ]; then\n")
    script.append("  case \"$mode\" in\n")
    script.append("    fail_checkout) echo injected-checkout >&2; exit 46;;\n")
    script.append("  esac\n")
    script.append("fi\n")
    script.append("exec ")
    script.append(real_git)
    script.append(" \"$@\"\n")
    var script_path = path_ops.join(fake_dir.as_str(), "git")
    defer: script_path.release()
    fs.write_text(script_path.as_str(), script.as_str()).expect("fake git script")
    fs.set_permissions(script_path.as_str(), 493).expect("fake git mode")

    var original_path = string.String.create()
    defer: original_path.release()
    match env.get("PATH"):
        Option.some as current:
            original_path.append(current.value)
        Option.none:
            pass
    defer:
        if original_path.as_str().len > 0:
            let _ = env.set("PATH", original_path.as_str(), 1)
        let _ = env.remove("MT_TEST_GIT_MODE")

    var target = target_for(repo.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var new_path = string.String.from_str(fake_dir.as_str())
    defer: new_path.release()
    new_path.push_byte(58)
    new_path.append(original_path.as_str())
    let _ = env.set("PATH", new_path.as_str(), 1)

    let modes = array[str, 9](
        "fail_diff", "fail_ls", "malformed_diff", "malformed_ls",
        "bad_status", "invalid_utf8_diff", "invalid_utf8_ls",
        "fail_read_tree", "fail_checkout",
    )
    var index: ptr_uint = 0
    while index < 9:
        let _ = env.set("MT_TEST_GIT_MODE", modes[index], 1)
        match impact_git.prepare_base_checkout(ref_of(target), "HEAD"):
            Result.success as payload:
                var checkout = payload.value
                checkout.release()
                expect(false, "git discovery failure must not return success")
            Result.failure as failure:
                var error = failure.error
                expect(error.as_str().contains_substring("git discovery failed"))
                error.release()
        index += 1
    let _ = env.set("MT_TEST_GIT_MODE", "none", 1)
    var good = impact_git.prepare_base_checkout(ref_of(target), "HEAD").expect("clean git discovery")
    defer: good.release()
    expect_eq(good.changed_files.len(), 1)
    let changed_ptr = good.changed_files.get(0) else:
        expect(false, "missing changed file")
        return
    expect_eq(unsafe: read(changed_ptr).path_rel.as_str(), "src/p.mt")


@[test]
function test_build_inputs_assets_binary_irrelevant_and_unreadable() -> void:
    var root = make_temp("mt-inputs-assets-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"assets\", \"credits.txt\", \"data/game.db\"]\n",
    )
    write_in(root.as_str(), "src/main.mt", "import score\n\n\nfunction main() -> int:\n    return score.score()\n")
    write_in(root.as_str(), "src/score.mt", "public function score() -> int:\n    return 1\n")
    write_in(
        root.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    write_in(root.as_str(), "assets/logo.txt", "alpha\n")
    write_in(root.as_str(), "credits.txt", "credits\n")
    write_in(root.as_str(), "data/game.db", "db\n")
    write_in(root.as_str(), "README.md", "unrelated docs\n")
    var target = target_for(root.as_str())
    defer: target.release()

    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(snapshot.build_inputs.complete, snapshot.build_inputs.error.as_str())
    expect(snapshot_category(ref_of(snapshot), "assets/logo.txt", "asset"))
    expect(snapshot_category(ref_of(snapshot), "credits.txt", "asset"))
    expect(snapshot_category(ref_of(snapshot), "data/game.db", "asset"))
    expect(snapshot_category(ref_of(snapshot), "src/score.mt", "source"))
    expect(not snapshot_category(ref_of(snapshot), "README.md", "asset"))
    expect(not snapshot_category(ref_of(snapshot), "README.md", "source"))
    expect(snapshot.is_fresh())

    write_bytes_file(root.as_str(), "assets/big.bin", 255, 131072)
    var binary_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: binary_snapshot.release()
    expect(binary_snapshot.build_inputs.complete, binary_snapshot.build_inputs.error.as_str())
    expect(snapshot_category(ref_of(binary_snapshot), "assets/big.bin", "asset"))
    expect(binary_snapshot.is_fresh())
    write_bytes_file(root.as_str(), "assets/big.bin", 0, 131072)
    expect(not binary_snapshot.is_fresh())
    write_in(root.as_str(), "assets/logo.txt", "beta\n")
    expect(not binary_snapshot.is_fresh())
    write_in(root.as_str(), "credits.txt", "credits 2\n")
    expect(not binary_snapshot.is_fresh())
    write_in(root.as_str(), "data/game.db", "db 2\n")
    expect(not binary_snapshot.is_fresh())
    write_in(root.as_str(), "assets/added.bin", "new\n")
    expect(not binary_snapshot.is_fresh())

    var fresh_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: fresh_snapshot.release()
    expect(fresh_snapshot.build_inputs.complete)
    expect(fresh_snapshot.is_fresh())
    var asset_dir = path_ops.join(root.as_str(), "assets")
    defer: asset_dir.release()
    fs.set_permissions(asset_dir.as_str(), 0).expect("chmod asset dir")
    defer: fs.set_permissions(asset_dir.as_str(), 493).expect("restore asset dir")
    var blocked_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: blocked_snapshot.release()
    expect(not blocked_snapshot.build_inputs.complete)
    expect(blocked_snapshot.build_inputs.error.as_str().len > 0)


@[test]
function test_build_inputs_headers_and_shared_dependency_freshness() -> void:
    var repo = make_temp("mt-inputs-deps-")
    defer: remove_temp(ref_of(repo))
    var app = path_ops.join(repo.as_str(), "app")
    defer: app.release()
    var shared = path_ops.join(repo.as_str(), "shared")
    defer: shared.release()
    write_in(
        app.as_str(), "package.toml",
        "[package]\nname = \"demo.app\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/demo/app/main.mt\"\n\n[dependencies]\n\"demo.lib\" = { path = \"../shared\" }\n",
    )
    write_in(
        app.as_str(), "src/demo/app/main.mt",
        "import demo.lib.math\nimport demo.lib.raw\n\n\nfunction main() -> int:\n    return math.answer()\n",
    )
    write_in(
        app.as_str(), "tests/answer_test.mt",
        "import demo.lib.math\n\n\n@[test]\nfunction test_answer() -> void:\n    expect_eq(math.answer(), 1)\n",
    )
    write_in(
        shared.as_str(), "package.toml",
        "[package]\nname = \"demo.lib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        shared.as_str(), "src/demo/lib/math.mt",
        "public function answer() -> int:\n    return 1\n",
    )
    write_in(
        shared.as_str(), "src/demo/lib/raw.mt",
        "external\n\ninclude \"shared.h\"\n\nexternal function shared_probe() -> int\n",
    )
    write_in(
        shared.as_str(), "src/demo/lib/shared.h",
        "static inline int mt_shared_probe(void) { return 1; }\n",
    )
    var target = target_for(app.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(snapshot.build_inputs.complete, snapshot.build_inputs.error.as_str())
    expect(snapshot_category(ref_of(snapshot), "../shared/package.toml", "manifest"))
    expect(snapshot_category(ref_of(snapshot), "../shared/src/demo/lib/math.mt", "source"))
    expect(snapshot_category(ref_of(snapshot), "../shared/src/demo/lib/shared.h", "native-source"))
    expect(snapshot.is_fresh())

    write_in(
        shared.as_str(), "src/demo/lib/math.mt",
        "public function answer() -> int:\n    return 1 + 0\n",
    )
    expect(not snapshot.is_fresh())
    var after_math = snapshot_mod.open_snapshot(ref_of(target))
    defer: after_math.release()
    expect(after_math.is_fresh())
    write_in(
        shared.as_str(), "package.toml",
        "[package]\nname = \"demo.lib\"\nversion = \"0.1.1\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    expect(not after_math.is_fresh())
    var after_manifest = snapshot_mod.open_snapshot(ref_of(target))
    defer: after_manifest.release()
    expect(after_manifest.is_fresh())
    write_in(
        shared.as_str(), "src/demo/lib/shared.h",
        "static inline int mt_shared_probe(void) { return 2; }\n",
    )
    expect(not after_manifest.is_fresh())
    var after_header = snapshot_mod.open_snapshot(ref_of(target))
    defer: after_header.release()
    expect(after_header.is_fresh())
    write_in(
        shared.as_str(), "src/demo/lib/extra.mt",
        "public function extra() -> int:\n    return 1\n",
    )
    expect(not after_header.is_fresh())


@[test]
function test_utf8_prefix_helper_boundaries_and_exact_fit() -> void:
    var chars = array[str, 3]("é", "ờ", "😀")
    var ci: ptr_uint = 0
    while ci < 3:
        let ch = chars[ci]
        var split: ptr_uint = 0
        while split <= ch.len:
            let prefix = output_mod.utf8_safe_prefix(ch, split)
            expect(prefix.is_valid_utf8())
            expect(prefix.len <= split)
            expect(prefix.len == 0 or prefix.len == ch.len)
            split += 1
        var buffer = string.String.create()
        defer: buffer.release()
        expect(not output_mod.append_utf8_prefix(ref_of(buffer), "", ch.len))
        expect_eq(buffer.len(), 0)
        var cut: ptr_uint = 0
        while cut < ch.len:
            var clipped = string.String.create()
            defer: clipped.release()
            expect(output_mod.append_utf8_prefix(ref_of(clipped), ch, cut))
            expect_eq(clipped.len(), 0)
            expect(clipped.as_str().is_valid_utf8())
            cut += 1
        var exact = string.String.with_capacity(ch.len)
        defer: exact.release()
        expect(not output_mod.append_utf8_prefix(ref_of(exact), ch, ch.len))
        expect_eq(exact.len(), ch.len)
        expect_eq(exact.as_str(), ch)
        expect(output_mod.append_utf8_prefix(ref_of(exact), "x", ch.len))
        expect_eq(exact.as_str(), ch)
        ci += 1

    var ascii_4095 = string.String.with_capacity(4095)
    defer: ascii_4095.release()
    var index: ptr_uint = 0
    while index < 4095:
        ascii_4095.push_byte(97)
        index += 1
    var stage = string.String.create()
    defer: stage.release()
    expect(not output_mod.append_utf8_prefix(ref_of(stage), ascii_4095.as_str(), 4096))
    expect(output_mod.append_utf8_prefix(ref_of(stage), "ờ", 4096))
    expect_eq(stage.len(), 4095)
    expect(stage.as_str().is_valid_utf8())
    var fitted = string.String.create()
    defer: fitted.release()
    var ascii_4094 = string.String.with_capacity(4094)
    defer: ascii_4094.release()
    index = 0
    while index < 4094:
        ascii_4094.push_byte(98)
        index += 1
    expect(not output_mod.append_utf8_prefix(ref_of(fitted), ascii_4094.as_str(), 4096))
    expect(not output_mod.append_utf8_prefix(ref_of(fitted), "é", 4096))
    expect_eq(fitted.len(), 4096)
    expect(fitted.as_str().ends_with("é"))
    expect(fitted.as_str().is_valid_utf8())


@[test]
function test_process_runner_report_capture_beyond_display_cap() -> void:
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("/bin/sh")
    command.push("-c")
    command.push("head -c 70000 /dev/zero | tr '\\000' 'x'")
    var capture = runner_mod.run_capture_limited_report(command, "/tmp", 5000.0, 256, 100000)
    defer: capture.release()
    expect(capture.started)
    expect(capture.truncated)
    expect(capture.stdout.len() <= runner_mod.CHILD_CAPTURE_LIMIT)
    expect(not capture.report_truncated)
    expect_eq(capture.report_stdout.len(), 70000)
    expect_eq(capture.stdout_bytes, 70000)

    var small = runner_mod.run_capture_limited_report(command, "/tmp", 5000.0, 256, 1000)
    defer: small.release()
    expect(small.report_truncated)
    expect(small.report_stdout.len() <= 1000)
    expect(small.report_stdout.as_str().is_valid_utf8())

    var malformed = vec.Vec[str].create()
    defer: malformed.release()
    malformed.push("/bin/sh")
    malformed.push("-c")
    malformed.push("printf '\\377\\376ok\\n'")
    var repaired = runner_mod.run_capture_limited_report(malformed, "/tmp", 5000.0, 256, 1000)
    defer: repaired.release()
    expect(not repaired.report_truncated)
    expect(repaired.report_stdout.as_str().is_valid_utf8())
    expect(repaired.report_stdout.as_str().contains_substring("ok"))


function tap_has_error(text: str, expected_code: str) -> void:
    var report = tap_mod.parse_tap(text)
    defer: report.release()
    expect(not report.valid, expected_code)
    expect_eq(report.error_code, expected_code)


@[test]
function test_tap_parser_coverage_counters_and_large_report() -> void:
    var report = tap_mod.parse_tap(
        "TAP version 13\n1..3\nok 1 - one\nok 2 - skipped one # SKIP reason\nnot ok 3 - failed one\n  ---\n  message: boom\n  ...\n",
    )
    defer: report.release()
    expect(report.valid)
    expect_eq(report.reported, 3)
    expect_eq(report.executed, 2)
    expect_eq(report.passed, 1)
    expect_eq(report.skipped, 1)
    expect_eq(report.failed, 1)

    var expected = vec.Vec[string.String].create()
    defer: release_test_strings(ref_of(expected))
    expected.push(string.String.from_str("one"))
    expected.push(string.String.from_str("skipped one"))
    expected.push(string.String.from_str("failed one"))
    var check = tap_mod.check_tap_coverage(ref_of(report), ref_of(expected))
    defer: check.release()
    expect(check.ok)
    expect(not check.ok or check.code.len == 0)

    var skipped_only = tap_mod.parse_tap("TAP version 13\n1..1\nok 1 - one # SKIP no platform\n")
    defer: skipped_only.release()
    expect(skipped_only.valid)
    var skip_expected = vec.Vec[string.String].create()
    defer: release_test_strings(ref_of(skip_expected))
    skip_expected.push(string.String.from_str("one"))
    var skip_check = tap_mod.check_tap_coverage(ref_of(skipped_only), ref_of(skip_expected))
    defer: skip_check.release()
    expect(not skip_check.ok)
    expect_eq(skip_check.code, "all-tests-skipped")
    expect_eq(skipped_only.reported, 1)
    expect_eq(skipped_only.skipped, 1)
    expect_eq(skipped_only.executed, 0)

    var death = tap_mod.parse_tap("TAP version 13\n1..1\nok 1 - test_death (expect_fatal)\n")
    defer: death.release()
    expect(death.valid)
    var death_expected = vec.Vec[string.String].create()
    defer: release_test_strings(ref_of(death_expected))
    death_expected.push(string.String.from_str("test_death"))
    var death_check = tap_mod.check_tap_coverage(ref_of(death), ref_of(death_expected))
    defer: death_check.release()
    expect(death_check.ok)

    var large_builder = string.String.from_str("TAP version 13\n1..2\nnot ok 1 - test_first\n  ---\n  message: ")
    defer: large_builder.release()
    var pad: ptr_uint = 0
    while pad < 70000:
        large_builder.push_byte(120)
        pad += 1
    large_builder.append("\n  ...\nnot ok 2 - test_second\n  ---\n  message: final boom\n  ...\n")
    var large = tap_mod.parse_tap(large_builder.as_str())
    defer: large.release()
    expect(large.valid)
    expect_eq(large.reported, 2)
    expect_eq(large.failed, 2)
    let second_ptr = large.rows.get(1) else:
        expect(false, "missing second TAP row")
        return
    let second_row = unsafe: read(second_ptr)
    expect_eq(second_row.name.as_str(), "test_second")
    expect_eq(second_row.detail.as_str(), "final boom")


@[test]
function test_tap_parser_rejects_malformed_missing_and_duplicates() -> void:
    tap_has_error("1..1\nok 1 - a\n", "test-report-missing-version")
    tap_has_error("TAP version 13\nok 1 - a\n", "test-report-missing-plan")
    tap_has_error("TAP version 13\nTAP version 13\n1..1\nok 1 - a\n", "test-report-duplicate-version")
    tap_has_error("TAP version 13\n1..1\n1..1\nok 1 - a\n", "test-report-duplicate-plan")
    tap_has_error("TAP version 13\n1..x\nok 1 - a\n", "test-report-invalid-plan")
    tap_has_error("TAP version 13\n1..2\nok 1 - a\n", "test-report-incomplete")
    tap_has_error("TAP version 13\n1..1\nok 1 - a\nok 1 - b\n", "test-report-duplicate-id")
    tap_has_error("TAP version 13\n1..1\nok 2 - a\n", "test-report-duplicate-id")
    tap_has_error("TAP version 13\n1..2\nok 1 - a\nok 2 - a\n", "test-report-duplicate-name")
    tap_has_error("TAP version 13\n1..1\nok x - a\n", "test-report-malformed")
    tap_has_error("TAP version 13\n1..1\ngarbage\n", "test-report-malformed")
    tap_has_error("TAP version 13\n1..1\n  message: early\nok 1 - a\n", "test-report-malformed")
    tap_has_error("TAP version 13\n1..1\nnot ok 1 - a # SKIP nope\n", "test-report-malformed")
    tap_has_error("TAP version 99\n1..1\nok 1 - a\n", "test-report-invalid-version")


@[test]
function test_git_discovery_resolves_branch_once_to_immutable_commit() -> void:
    var repo = make_temp("mt-git-moved-ref-")
    defer: remove_temp(ref_of(repo))
    write_in(
        repo.as_str(), "package.toml",
        "[package]\nname = \"p\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 1\n")
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "old")
    git_ok(repo.as_str(), array[str, 3]("branch", "moving", "HEAD").as_span())
    var old_commit_text = git_out(repo.as_str(), array[str, 2]("rev-parse", "moving^{commit}").as_span())
    defer: old_commit_text.release()
    let old_commit = old_commit_text.as_str().trim_ascii_whitespace()
    write_in(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 2\n")
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "new")

    var fake_dir = make_temp("mt-fake-move-")
    defer: remove_temp(ref_of(fake_dir))
    let real_git = if fs.is_file("/usr/bin/git"): "/usr/bin/git" else: "/bin/git"
    var script = string.String.from_str("#!/bin/sh\n")
    defer: script.release()
    script.append("if [ \"$3\" = \"rev-parse\" ] && [ \"$4\" = \"--verify\" ]; then\n")
    script.append("  out=$('")
    script.append(real_git)
    script.append("' \"$@\")\n")
    script.append("  status=$?\n")
    script.append("  if [ $status -eq 0 ]; then\n")
    script.append("    '")
    script.append(real_git)
    script.append("' -C \"$2\" branch -f moving HEAD >/dev/null 2>&1\n")
    script.append("  fi\n")
    script.append("  printf '%s\\n' \"$out\"\n")
    script.append("  exit $status\n")
    script.append("fi\nexec ")
    script.append(real_git)
    script.append(" \"$@\"\n")
    var script_path = path_ops.join(fake_dir.as_str(), "git")
    defer: script_path.release()
    fs.write_text(script_path.as_str(), script.as_str()).expect("fake moved-ref git")
    fs.set_permissions(script_path.as_str(), 493).expect("fake git executable")
    var original_path = string.String.create()
    defer: original_path.release()
    match env.get("PATH"):
        Option.some as current:
            original_path.append(current.value)
        Option.none:
            pass
    defer:
        if original_path.as_str().len > 0:
            let _ = env.set("PATH", original_path.as_str(), 1)
    var new_path = string.String.from_str(fake_dir.as_str())
    defer: new_path.release()
    new_path.push_byte(58)
    new_path.append(original_path.as_str())
    let _ = env.set("PATH", new_path.as_str(), 1)

    var target = target_for(repo.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    var checkout = impact_git.prepare_base_checkout(ref_of(target), "moving").expect("base checkout")
    defer: checkout.release()
    expect_eq(checkout.revision.as_str(), "moving")
    expect_eq(checkout.resolved_commit.as_str(), old_commit)
    var base_operand = Option[str].some(value = checkout.base_root.as_str())
    var base_target = project_mod.resolve_target(
        base_operand, span[str](), resolver.Platform.linux, true, false, false,
    ).expect("base target")
    defer: base_target.release()
    var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
    defer: base_snapshot.release()
    expect(not base_snapshot.has_errors())
    let base_module = base_snapshot.find_module("p") else:
        expect(false, "base module missing")
        return
    expect(unsafe: read(base_module).source.contains_substring("return 1"))
    var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
    defer: base_facts.release()
    var report = impact_mod.analyze_revision_impact(
        ref_of(checkout), ref_of(base_snapshot), ref_of(base_facts),
        ref_of(snapshot), ref_of(facts),
    )
    defer: report.release()
    expect_eq(report.base_commit.as_str(), old_commit)
    expect_eq(report.file_changes.len(), 1)
    let changed = report.file_changes.get(0) else:
        expect(false, "missing base-vs-worktree change")
        return
    expect_eq(unsafe: read(changed).path_rel.as_str(), "src/p.mt")
    expect_eq(unsafe: read(changed).status, "modified")


@[test]
function test_utf8_stage_append_headers_streams_and_repaired_child_bytes() -> void:
    var script = string.String.from_str("printf '\\377\\376'; i=0; while [ $i -lt 2500 ]; do printf 'ờ'; i=$((i+1)); done; echo; i=0; while [ $i -lt 2500 ]; do printf 'ờ' >&2; i=$((i+1)); done; echo >&2")
    defer: script.release()
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("/bin/sh")
    command.push("-c")
    command.push(script.as_str())
    var capture = runner_mod.run_capture_limited_report(command, "/tmp", 10000.0, 512, 100000)
    defer: capture.release()
    expect(capture.started)
    expect(capture.stdout.as_str().is_valid_utf8())
    expect(capture.stderr.as_str().is_valid_utf8())
    expect(capture.stdout.len() > 4096)
    expect(capture.stderr.len() > 4096)

    var stage = string.String.create()
    defer: stage.release()
    expect(not output_mod.append_utf8_prefix(ref_of(stage), "# test tests/t_test.mt\n", 4096))
    var truncated_stdout = output_mod.append_utf8_prefix(ref_of(stage), capture.stdout.as_str(), 4096)
    expect(truncated_stdout or capture.stdout.len() <= 4096)
    let original_len = stage.len()
    expect(output_mod.append_utf8_prefix(ref_of(stage), capture.stderr.as_str(), 4096))
    expect_eq(stage.len(), original_len)
    expect(stage.len() <= 4096)
    expect(stage.as_str().is_valid_utf8())

    var exact = string.String.with_capacity(4096)
    defer: exact.release()
    var ascii = string.String.with_capacity(4094)
    defer: ascii.release()
    var index: ptr_uint = 0
    while index < 4094:
        ascii.push_byte(99)
        index += 1
    expect(not output_mod.append_utf8_prefix(ref_of(exact), ascii.as_str(), 4096))
    expect(output_mod.append_utf8_prefix(ref_of(exact), "ờ", 4096))
    expect_eq(exact.len(), 4094)
    expect(not output_mod.append_utf8_prefix(ref_of(exact), "é", 4096))
    expect_eq(exact.len(), 4096)
    expect(exact.as_str().ends_with("é"))
    expect(exact.as_str().is_valid_utf8())
    expect(output_mod.append_utf8_prefix(ref_of(exact), "ờ", 4096))
    expect_eq(exact.len(), 4096)


function analyze_repo_revision(repo: str) -> impact_mod.ImpactReport:
    var target = target_for(repo)
    defer: target.release()
    var current_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: current_snapshot.release()
    var current_facts = facts_mod.build_facts(ref_of(current_snapshot))
    defer: current_facts.release()
    var checkout = impact_git.prepare_base_checkout(ref_of(target), "HEAD").expect("base checkout")
    defer: checkout.release()
    var base_operand = Option[str].some(value = checkout.base_root.as_str())
    var base_target = project_mod.resolve_target(
        base_operand, span[str](), resolver.Platform.linux, true, false, false,
    ).expect("base target")
    defer: base_target.release()
    var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
    defer: base_snapshot.release()
    expect(not base_snapshot.has_errors())
    var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
    defer: base_facts.release()
    return impact_mod.analyze_revision_impact(
        ref_of(checkout), ref_of(base_snapshot), ref_of(base_facts),
        ref_of(current_snapshot), ref_of(current_facts),
    )


function list_has_value(items: ref[vec.Vec[string.String]], value: str) -> bool:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        if unsafe: read(item).as_str().equal(value):
            return true
        index += 1
    return false


function repo_file_text(root: str, rel: str) -> string.String:
    var path = path_ops.join(root, rel)
    defer: path.release()
    return fs.read_text(path.as_str()).expect("read repo fixture")


@[test]
function test_git_base_restores_export_ignored_and_substituted_files() -> void:
    var repo = make_temp("mt-git-export-")
    defer: remove_temp(ref_of(repo))
    write_in(
        repo.as_str(), "package.toml",
        "[package]\nname = \"p\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(repo.as_str(), "src/p.mt", "public function f() -> int:\n    return 1\n")
    write_in(repo.as_str(), "credits.txt", "A\n")
    write_in(repo.as_str(), "sub.txt", "hello $Format:%H$\n")
    write_in(repo.as_str(), ".gitattributes", "credits.txt export-ignore\nsub.txt export-subst\n")
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "base")
    var target = target_for(repo.as_str())
    defer: target.release()
    var checkout = impact_git.prepare_base_checkout(ref_of(target), "HEAD").expect("base checkout")
    defer: checkout.release()
    var credits_path = path_ops.join(checkout.base_root.as_str(), "credits.txt")
    defer: credits_path.release()
    var credits = fs.read_text(credits_path.as_str()).expect("credits restored")
    defer: credits.release()
    expect_eq(credits.as_str(), "A\n")
    var sub_path = path_ops.join(checkout.base_root.as_str(), "sub.txt")
    defer: sub_path.release()
    var sub = fs.read_text(sub_path.as_str()).expect("subst restored")
    defer: sub.release()
    expect_eq(sub.as_str(), "hello $Format:%H$\n")


@[test]
function test_revision_impact_detects_raw_and_ignored_build_inputs() -> void:
    var repo = make_temp("mt-input-diff-")
    defer: remove_temp(ref_of(repo))
    write_in(
        repo.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"credits.txt\", \"assets\"]\n",
    )
    write_in(repo.as_str(), "src/main.mt", "import score\n\n\nfunction main() -> int:\n    return score.score()\n")
    write_in(repo.as_str(), "src/score.mt", "public function score() -> int:\n    return 1\n")
    write_in(
        repo.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    write_in(repo.as_str(), "credits.txt", "A\n")
    write_in(repo.as_str(), "assets/logo.txt", "alpha\n")
    write_in(repo.as_str(), "README.md", "docs\n")
    write_in(repo.as_str(), ".gitignore", "assets/*.local\n")
    write_in(repo.as_str(), ".gitattributes", "credits.txt text eol=lf\n")
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "base")

    var clean = analyze_repo_revision(repo.as_str())
    defer: clean.release()
    expect(not clean.has_changes)
    expect(not clean.fallback_required)
    expect(clean.complete)
    expect_eq(clean.file_changes.len(), 0)

    write_in(repo.as_str(), "credits.txt", "A\r\n")
    var diff_text = git_out(repo.as_str(), array[str, 3]("diff", "--name-only", "HEAD").as_span())
    defer: diff_text.release()
    expect_eq(diff_text.as_str().trim_ascii_whitespace(), "")
    var crlf_report = analyze_repo_revision(repo.as_str())
    defer: crlf_report.release()
    expect(crlf_report.has_changes)
    expect(crlf_report.fallback_required)
    expect(not crlf_report.complete)
    expect(list_has_value(ref_of(crlf_report.fallback_reasons), "asset-changed: asset input changed"))
    expect_eq(crlf_report.file_changes.len(), 1)
    let crlf_ptr = crlf_report.file_changes.get(0) else:
        expect(false, "missing crlf change")
        return
    let crlf_change = unsafe: read(crlf_ptr)
    expect_eq(crlf_change.path_rel.as_str(), "credits.txt")
    expect_eq(crlf_change.status, "modified")
    expect_eq(crlf_change.categories.len(), 1)
    let crlf_category_ptr = crlf_change.categories.get(0) else:
        expect(false, "missing category")
        return
    expect_eq(unsafe: read(crlf_category_ptr).as_str(), "asset")

    git_ok(repo.as_str(), array[str, 3]("checkout", "--", ".").as_span())
    write_in(repo.as_str(), "assets/level.local", "level\n")
    var others = git_out(
        repo.as_str(), array[str, 4]("ls-files", "--others", "--exclude-standard", "-z").as_span(),
    )
    defer: others.release()
    expect_eq(others.len(), 0)
    var ignored_report = analyze_repo_revision(repo.as_str())
    defer: ignored_report.release()
    expect(ignored_report.has_changes)
    expect(ignored_report.fallback_required)
    expect_eq(ignored_report.file_changes.len(), 1)
    let ignored_ptr = ignored_report.file_changes.get(0) else:
        expect(false, "missing ignored change")
        return
    let ignored_change = unsafe: read(ignored_ptr)
    expect_eq(ignored_change.path_rel.as_str(), "assets/level.local")
    expect_eq(ignored_change.status, "added")
    let ignored_category_ptr = ignored_change.categories.get(0) else:
        expect(false, "missing ignored category")
        return
    expect_eq(unsafe: read(ignored_category_ptr).as_str(), "asset")

    var ignored_path = path_ops.join(repo.as_str(), "assets/level.local")
    defer: ignored_path.release()
    fs.remove(ignored_path.as_str()).expect("remove ignored fixture")
    write_in(repo.as_str(), "README.md", "docs changed\n")
    var readme_report = analyze_repo_revision(repo.as_str())
    defer: readme_report.release()
    expect(not readme_report.has_changes)
    expect(not readme_report.fallback_required)
    expect_eq(readme_report.file_changes.len(), 1)
    let readme_ptr = readme_report.file_changes.get(0) else:
        expect(false, "missing readme change")
        return
    let readme_change = unsafe: read(readme_ptr)
    expect_eq(readme_change.path_rel.as_str(), "README.md")
    expect(not readme_change.relevant)
    expect_eq(readme_change.categories.len(), 0)

    git_ok(repo.as_str(), array[str, 4]("checkout", "HEAD", "--", "README.md").as_span())
    var logo_path = path_ops.join(repo.as_str(), "assets/logo.txt")
    defer: logo_path.release()
    fs.remove(logo_path.as_str()).expect("remove asset")
    var removed_report = analyze_repo_revision(repo.as_str())
    defer: removed_report.release()
    expect(removed_report.has_changes)
    expect(removed_report.fallback_required)
    expect_eq(removed_report.file_changes.len(), 1)
    let removed_ptr = removed_report.file_changes.get(0) else:
        expect(false, "missing removed asset")
        return
    let removed_change = unsafe: read(removed_ptr)
    expect_eq(removed_change.path_rel.as_str(), "assets/logo.txt")
    expect_eq(removed_change.status, "deleted")


@[test]
function test_changed_verify_decision_direct_without_git() -> void:
    var base = make_temp("mt-decision-base-")
    defer: remove_temp(ref_of(base))
    var current = make_temp("mt-decision-current-")
    defer: remove_temp(ref_of(current))
    var roots = array[string.String, 2](base, current)
    var ri: ptr_uint = 0
    while ri < 2:
        let root = roots[ri]
        write_in(
            root.as_str(), "package.toml",
            "[package]\nname = \"decapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\ncompiler_flags = [\"-Isrc\"]\n",
        )
        write_in(root.as_str(), "src/main.mt", "import raw\n\n\nfunction main() -> int:\n    return raw.mt_probe()\n")
        write_in(
            root.as_str(), "src/raw.mt",
            "external\n\ninclude \"local.h\"\n\n\nexternal function mt_probe() -> int\n",
        )
        write_in(
            root.as_str(), "tests/unit_test.mt",
            "@[test]\nfunction test_ok() -> void:\n    expect(true)\n",
        )
        ri += 1
    write_in(current.as_str(), "src/local.h", "static inline int mt_probe(void) { return 1; }\n")
    var base_target = target_for(base.as_str())
    defer: base_target.release()
    var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
    defer: base_snapshot.release()
    expect(not base_snapshot.has_errors())
    expect(not base_snapshot.build_inputs.complete)
    var current_target = target_for(current.as_str())
    defer: current_target.release()
    var current_snapshot = snapshot_mod.open_snapshot(ref_of(current_target))
    defer: current_snapshot.release()
    expect(not current_snapshot.has_errors())
    expect(current_snapshot.build_inputs.complete)
    var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
    defer: base_facts.release()
    var current_facts = facts_mod.build_facts(ref_of(current_snapshot))
    defer: current_facts.release()
    var checkout = impact_git.BaseCheckout(
        temp_dir = make_temp("mt-decision-stub-"),
        base_root = string.String.from_str(base.as_str()),
        git_root = string.String.from_str(base.as_str()),
        prefix = string.String.from_str("."),
        revision = string.String.from_str("base"),
        resolved_commit = string.String.from_str("0000000000000000000000000000000000000000"),
        changed_files = vec.Vec[impact_git.GitChangedFile].create(),
    )
    defer: checkout.release()
    var report = impact_mod.analyze_revision_impact(
        ref_of(checkout), ref_of(base_snapshot), ref_of(base_facts),
        ref_of(current_snapshot), ref_of(current_facts),
    )
    defer: report.release()
    expect(not report.has_changes)
    expect(report.fallback_required)
    expect(not report.complete)
    expect(list_has_value(
        ref_of(report.fallback_reasons),
        "build-inputs-incomplete: build input coverage is incomplete: local header not found: local.h",
    ))
    expect_eq(report.runner_files.len(), 1)
    let decision = verify_mod.changed_verify_decision_for(
        ref_of(report), current_snapshot.build_inputs.complete,
    )
    expect(not decision.skip_build_and_tests)
    expect(decision.full_scope)
    expect(decision.build_required)
    expect(decision.tests_required)
    expect(list_has_value(
        ref_of(report.fallback_reasons),
        "build-inputs-incomplete: build input coverage is incomplete: local header not found: local.h",
    ))

    let clean = verify_mod.changed_verify_decision(false, true, false, true, 0)
    expect(clean.skip_build_and_tests)
    expect(not clean.full_scope)
    expect(not clean.build_required)
    expect(not clean.tests_required)
    let selective = verify_mod.changed_verify_decision(true, true, false, true, 1)
    expect(not selective.skip_build_and_tests)
    expect(not selective.full_scope)
    expect(selective.build_required)
    expect(selective.tests_required)
    let selective_no_tests = verify_mod.changed_verify_decision(true, true, false, true, 0)
    expect(not selective_no_tests.tests_required)
    let fallback_one = verify_mod.changed_verify_decision(false, false, true, true, 1)
    expect(not fallback_one.skip_build_and_tests)
    expect(fallback_one.full_scope)
    expect(fallback_one.build_required)
    expect(fallback_one.tests_required)
    let missing_current = verify_mod.changed_verify_decision(false, false, true, false, 1)
    expect(not missing_current.skip_build_and_tests)
    expect(missing_current.full_scope)
    expect(missing_current.build_required)
    expect(missing_current.tests_required)


@[test]
function test_native_source_header_closure_freshness() -> void:
    var root = make_temp("mt-csource-headers-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"capp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nsources = [\"src/shim.c\"]\ncompiler_flags = [\"-Isrc\"]\n",
    )
    write_in(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_in(root.as_str(), "src/shim.c", "#include \"local.h\"\n\nint mt_shim(void) { return local_probe(); }\n")
    write_in(
        root.as_str(),
        "src/local.h",
        "#include \"nested/leaf.h\"\n\nstatic inline int local_probe(void) { return LEAF_VALUE; }\n",
    )
    write_in(root.as_str(), "src/nested/leaf.h", "#define LEAF_VALUE 1\n")
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(snapshot.build_inputs.complete, snapshot.build_inputs.error.as_str())
    expect(snapshot_category(ref_of(snapshot), "src/shim.c", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/local.h", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/nested/leaf.h", "native-source"))
    expect(snapshot.is_fresh())
    write_in(root.as_str(), "src/nested/leaf.h", "#define LEAF_VALUE 2\n")
    expect(not snapshot.is_fresh())
    var fresh = snapshot_mod.open_snapshot(ref_of(target))
    defer: fresh.release()
    expect(fresh.is_fresh())


@[test]
function test_query_symbol_declaration_facts_match_full_facts() -> void:
    var root = make_inventory_fixture("mt-query-decl-")
    defer: remove_temp(ref_of(root))
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors())
    var declarations = facts_mod.build_declaration_facts(ref_of(snapshot))
    defer: declarations.release()
    var full = facts_mod.build_facts(ref_of(snapshot))
    defer: full.release()
    expect_eq(declarations.symbols.len(), full.symbols.len())
    expect(declarations.edges.len() < full.edges.len())
    expect(full.edges.len() > 0)
    var queries = array[str, 5](
        "can_add", "inventory.can_add", "pickup.try_pickup", "missing_symbol", "inventory.can_add",
    )
    var qi: ptr_uint = 0
    while qi < 5:
        let query = queries[qi]
        var decl_result = resolve_mod.resolve_symbol(ref_of(declarations), query, Option[ptr_uint].none)
        defer: decl_result.release()
        var full_result = resolve_mod.resolve_symbol(ref_of(full), query, Option[ptr_uint].none)
        defer: full_result.release()
        expect_eq(decl_result.status, full_result.status)
        expect_eq(decl_result.candidates.len(), full_result.candidates.len())
        if not decl_result.status.equal("not-found") and not decl_result.status.equal("invalid-selection"):
            var decl_json = query_cli.render_query_symbol_json(
                query, ref_of(declarations), ref_of(snapshot), ref_of(decl_result)
            )
            defer: decl_json.release()
            var full_json = query_cli.render_query_symbol_json(
                query, ref_of(full), ref_of(snapshot), ref_of(full_result)
            )
            defer: full_json.release()
            expect_eq(decl_json.as_str(), full_json.as_str())
            expect(decl_json.as_str().is_valid_utf8())
            expect(decl_json.as_str().contains_substring("inventory.can_add") or decl_json.as_str().contains_substring("pickup.try_pickup"))
        qi += 1


function analyze_target_revision(
    target: ref[project_mod.Target],
    revision: str,
) -> impact_mod.ImpactReport:
    var current_snapshot = snapshot_mod.open_snapshot(target)
    defer: current_snapshot.release()
    var current_facts = facts_mod.build_facts(ref_of(current_snapshot))
    defer: current_facts.release()
    var checkout = impact_git.prepare_base_checkout(target, revision).expect("target base checkout")
    defer: checkout.release()
    var base_operand = Option[str].some(value = checkout.base_root.as_str())
    var base_target = project_mod.resolve_target(
        base_operand, span[str](), resolver.Platform.linux, true, false, false,
    ).expect("target base target")
    defer: base_target.release()
    var base_snapshot = snapshot_mod.open_snapshot(ref_of(base_target))
    defer: base_snapshot.release()
    expect(not base_snapshot.has_errors())
    var base_facts = facts_mod.build_facts(ref_of(base_snapshot))
    defer: base_facts.release()
    return impact_mod.analyze_revision_impact(
        ref_of(checkout), ref_of(base_snapshot), ref_of(base_facts),
        ref_of(current_snapshot), ref_of(current_facts),
    )


function report_has_file(
    report: ref[impact_mod.ImpactReport],
    path_rel: str,
) -> bool:
    var index: ptr_uint = 0
    while index < report.file_changes.len():
        let item = report.file_changes.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return true
        index += 1
    return false


function report_file_category(
    report: ref[impact_mod.ImpactReport],
    path_rel: str,
    category: str,
) -> bool:
    var index: ptr_uint = 0
    while index < report.file_changes.len():
        let item = report.file_changes.get(index) else:
            break
        let record = unsafe: read(item)
        if record.path_rel.as_str().equal(path_rel):
            var ci: ptr_uint = 0
            while ci < record.categories.len():
                let cat = record.categories.get(ci) else:
                    break
                if unsafe: read(cat).as_str().equal(category):
                    return true
                ci += 1
        index += 1
    return false


function write_native_leaf_fixture(root: str, include_name: str) -> void:
    write_in(
        root, "package.toml",
        "[package]\nname = \"csourceapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nsources = [\"src/shim.c\"]\ncompiler_flags = [\"-Isrc\"]\n",
    )
    write_in(root, "src/main.mt", "function main() -> int:\n    return 0\n")
    write_in(
        root, "src/shim.c",
        "#include \"local.h\"\n\nint mt_shim(void) { return local_probe(); }\n",
    )
    write_in(
        root, "src/local.h",
        "#include \"" + include_name + "\"\n\nstatic inline int local_probe(void) { return LEAF_VALUE; }\n",
    )
    write_in(
        root, "tests/unit_test.mt",
        "@[test]\nfunction test_ok() -> void:\n    expect(true)\n",
    )


@[test]
function test_native_inputs_cover_arbitrary_leaves_and_skip_artifacts() -> void:
    var root = make_temp("mt-native-leaves-")
    defer: remove_temp(ref_of(root))
    write_native_leaf_fixture(root.as_str(), "nested/leaf.inc")
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"csourceapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nsources = [\"src/shim.c\"]\ncompiler_flags = [\"-Isrc\"]\noutput = \"src/declared-out\"\n",
    )
    write_in(root.as_str(), "src/nested/leaf.h", "#define LEAF_VALUE 1\n")
    write_in(root.as_str(), "src/nested/leaf.inc", "#define LEAF_VALUE 1\n")
    write_in(root.as_str(), "src/nested/leaf", "#define LEAF_VALUE 1\n")
    write_in(root.as_str(), "src/.generated/leaf.inc", "#define HIDDEN_VALUE 1\n")
    write_in(root.as_str(), "src/out/generated.h", "#define GEN_VALUE 1\n")
    write_in(root.as_str(), "README.md", "unrelated docs\n")
    write_in(root.as_str(), "out/build-output", "compiler output\n")
    write_in(root.as_str(), "src/app.mtdbg.json", "{}\n")
    write_in(root.as_str(), "src/shim.o", "object\n")
    write_in(root.as_str(), "src/app", "binary\n")
    write_in(root.as_str(), "src/note.inc", "#define NOTE_VALUE 1\n")
    write_in(root.as_str(), "src/note.inc.mtdbg.json", "{}\n")
    write_in(root.as_str(), "src/declared-out", "binary\n")
    write_in(root.as_str(), ".git/config", "[core]\n")
    var app_path = path_ops.join(root.as_str(), "src/app")
    defer: app_path.release()
    fs.set_permissions(app_path.as_str(), 493).expect("executable output mode")
    var declared_path = path_ops.join(root.as_str(), "src/declared-out")
    defer: declared_path.release()
    fs.set_permissions(declared_path.as_str(), 493).expect("declared output mode")
    var exec_leaf_path = path_ops.join(root.as_str(), "src/nested/leaf.inc")
    defer: exec_leaf_path.release()
    fs.set_permissions(exec_leaf_path.as_str(), 493).expect("executable include mode")
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(snapshot.build_inputs.complete, snapshot.build_inputs.error.as_str())
    expect(snapshot_category(ref_of(snapshot), "src/nested/leaf.h", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/nested/leaf.inc", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/nested/leaf", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/.generated/leaf.inc", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/out/generated.h", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "README.md", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "out/build-output", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "src/app.mtdbg.json", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "src/shim.o", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "src/app", "native-source"))
    expect(snapshot_category(ref_of(snapshot), "src/note.inc", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "src/declared-out", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), ".git/config", "native-source"))
    expect(snapshot.is_fresh())

    write_in(root.as_str(), "src/nested/leaf.inc", "#define LEAF_VALUE 2\n")
    expect(not snapshot.is_fresh())
    write_in(root.as_str(), "src/nested/leaf.inc", "#define LEAF_VALUE 1\n")
    expect(snapshot.is_fresh())
    write_in(root.as_str(), "src/nested/leaf", "#define LEAF_VALUE 2\n")
    expect(not snapshot.is_fresh())
    write_in(root.as_str(), "src/nested/leaf", "#define LEAF_VALUE 1\n")
    write_in(root.as_str(), "src/.generated/leaf.inc", "#define HIDDEN_VALUE 2\n")
    expect(not snapshot.is_fresh())
    write_in(root.as_str(), "src/.generated/leaf.inc", "#define HIDDEN_VALUE 1\n")
    expect(snapshot.is_fresh())
    write_in(root.as_str(), ".git/config", "[core]\n\tfilemode = true\n")
    expect(snapshot.is_fresh())
    write_in(root.as_str(), "src/out/generated.h", "#define GEN_VALUE 2\n")
    expect(not snapshot.is_fresh())
    var generated_path = path_ops.join(root.as_str(), "src/out/generated.h")
    defer: generated_path.release()
    fs.remove(generated_path.as_str()).expect("delete generated header")
    expect(not snapshot.is_fresh())
    write_in(root.as_str(), "src/out/generated.h", "#define GEN_VALUE 1\n")
    expect(snapshot.is_fresh())

    var pure_root = make_temp("mt-pure-inputs-")
    defer: remove_temp(ref_of(pure_root))
    write_in(
        pure_root.as_str(), "package.toml",
        "[package]\nname = \"purelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(pure_root.as_str(), "src/purelib.mt", "public function value() -> int:\n    return 1\n")
    write_in(pure_root.as_str(), "notes.inc", "not a build input\n")
    var pure_target = target_for(pure_root.as_str())
    defer: pure_target.release()
    var pure_snapshot = snapshot_mod.open_snapshot(ref_of(pure_target))
    defer: pure_snapshot.release()
    expect(pure_snapshot.build_inputs.complete)
    expect(not snapshot_category(ref_of(pure_snapshot), "notes.inc", "native-source"))


@[test]
function test_builtin_type_constructors_and_dynamic_calls() -> void:
    var root = make_temp("mt-native-ctors-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"ctors\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/ctors.mt",
        "public function pair() -> array[int, 2]:\n    return array[int, 2](1, 2)\n\n\npublic function empty_view() -> str:\n    let data = array[char, 1](0)\n    return unsafe: str(data = ptr_of(data[0]), len = 0)\n",
    )
    write_in(
        root.as_str(), "tests/ctors_test.mt",
        "import ctors\n\n\n@[test]\nfunction test_pair() -> void:\n    let values = ctors.pair()\n    expect_eq(values[0], 1)\n",
    )
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors())
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    var unresolved = 0
    var ei: ptr_uint = 0
    while ei < facts.edges.len():
        let edge_ptr = facts.edges.get(ei) else:
            break
        let edge = unsafe: read(edge_ptr)
        if edge.certainty == "unresolved" and (edge.kind == "call" or edge.kind == "method_call"):
            unresolved += 1
        ei += 1
    expect_eq(int<-unresolved, 0)
    var pair_index: ptr_uint = 0
    match facts.find_qname("ctors.pair"):
        Option.some as found:
            pair_index = found.value
        Option.none:
            expect(false, "missing ctors.pair")
            return
    var report = impact_mod.analyze_symbol_impact(ref_of(snapshot), ref_of(facts), pair_index)
    defer: report.release()
    expect(not report.fallback_required)
    expect_eq(int<-report.selected_test_files, 1)
    expect_eq(int<-report.full_test_files, 1)

    write_in(
        root.as_str(), "src/dynamic.mt",
        "public type Step = fn() -> int\n\n\npublic function invoke(step: Step) -> int:\n    return step()\n",
    )
    var dynamic_snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: dynamic_snapshot.release()
    expect(not dynamic_snapshot.has_errors())
    var dynamic_facts = facts_mod.build_facts(ref_of(dynamic_snapshot))
    defer: dynamic_facts.release()
    var indirect = 0
    ei = 0
    while ei < dynamic_facts.edges.len():
        let edge_ptr = dynamic_facts.edges.get(ei) else:
            break
        let edge = unsafe: read(edge_ptr)
        if (
            edge.certainty == "unresolved" and edge.kind == "call"
            and edge.reason == "indirect-call"
            and edge.path_rel.as_str().equal("src/dynamic.mt")
        ):
            indirect += 1
        ei += 1
    expect_eq(int<-indirect, 1)
    var invoke_index: ptr_uint = 0
    match dynamic_facts.find_qname("dynamic.invoke"):
        Option.some as found:
            invoke_index = found.value
        Option.none:
            expect(false, "missing dynamic.invoke")
            return
    var dynamic_report = impact_mod.analyze_symbol_impact(
        ref_of(dynamic_snapshot), ref_of(dynamic_facts), invoke_index,
    )
    defer: dynamic_report.release()
    expect(dynamic_report.fallback_required)
    expect(list_has_value(
        ref_of(dynamic_report.fallback_reasons),
        "unresolved-call-edges: unresolved indirect or dynamic calls exist in the project",
    ))


@[test]
function test_native_leaf_variants_revision_impact_and_controls() -> void:
    var leaves = array[str, 3]("src/nested/leaf.h", "src/nested/leaf.inc", "src/nested/leaf")
    var reasons = array[str, 3]("native-header-changed", "native-source-changed", "native-source-changed")
    var index: ptr_uint = 0
    while index < 3:
        var repo = make_temp("mt-native-rev-")
        defer: remove_temp(ref_of(repo))
        let leaf = leaves[index]
        var include_name = leaf.slice(4, leaf.len - 4)
        write_native_leaf_fixture(repo.as_str(), include_name)
        write_in(repo.as_str(), leaf, "#define LEAF_VALUE 1\n")
        write_in(repo.as_str(), "README.md", "docs\n")
        git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
        git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
        git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
        git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
        git_commit(repo.as_str(), "base")
        write_in(repo.as_str(), leaf, "#error MT_REVIEW_LEAF_CHANGED\n#define LEAF_VALUE 2\n")
        var report = analyze_repo_revision(repo.as_str())
        defer: report.release()
        expect(report.has_changes)
        expect(report.fallback_required)
        expect(not report.complete)
        expect(report_has_file(ref_of(report), leaf))
        expect(report_file_category(ref_of(report), leaf, "native-source"))
        expect(list_has_value(ref_of(report.fallback_reasons), reasons[index] + ": " + (
            if index == 0: "native C header changed" else: "native C source or linker input changed"
        )))
        let _ = git_out(repo.as_str(), array[str, 4]("checkout", "HEAD", "--", leaf).as_span())
        write_in(repo.as_str(), "README.md", "docs changed\n")
        var readme_report = analyze_repo_revision(repo.as_str())
        defer: readme_report.release()
        expect(not readme_report.has_changes)
        expect(not readme_report.fallback_required)
        expect(readme_report.complete)
        expect(report_has_file(ref_of(readme_report), "README.md"))
        expect(not report_file_category(ref_of(readme_report), "README.md", "source"))
        index += 1


@[test]
function test_native_sibling_include_and_standard_headers() -> void:
    var repo = make_temp("mt-native-sibling-")
    defer: remove_temp(ref_of(repo))
    var app_path = path_ops.join(repo.as_str(), "app")
    defer: app_path.release()
    write_in(
        app_path.as_str(), "package.toml",
        "[package]\nname = \"csourceapp\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nsources = [\"src/shim.c\"]\ncompiler_flags = [\"-Isrc\", \"-I../include\"]\n",
    )
    write_in(app_path.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_in(
        app_path.as_str(), "src/shim.c",
        "#include \"local.h\"\n\nint mt_shim(void) { return local_probe(); }\n",
    )
    write_in(
        app_path.as_str(), "src/local.h",
        "#include \"sibling\"\n\nstatic inline int local_probe(void) { return SIBLING_VALUE; }\n",
    )
    write_in(app_path.as_str(), "src/nested/leaf", "#define LEAF_VALUE 1\n")
    write_in(
        app_path.as_str(), "tests/unit_test.mt",
        "@[test]\nfunction test_ok() -> void:\n    expect(true)\n",
    )
    write_in(repo.as_str(), "include/sibling", "#define SIBLING_VALUE 1\n")
    write_in(repo.as_str(), "include/README.md", "include docs\n")
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "base")
    var target = target_for(app_path.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(snapshot.build_inputs.complete, snapshot.build_inputs.error.as_str())
    expect(snapshot_category(ref_of(snapshot), "../include/sibling", "native-source"))
    expect(not snapshot_category(ref_of(snapshot), "../include/README.md", "native-source"))
    write_in(repo.as_str(), "include/sibling", "#define SIBLING_VALUE 2\n")
    var report = analyze_target_revision(ref_of(target), "HEAD")
    defer: report.release()
    expect(report.has_changes)
    expect(report.fallback_required)
    expect(report_has_file(ref_of(report), "../include/sibling"))
    expect(report_file_category(ref_of(report), "../include/sibling", "native-source"))

    var std_repo = make_temp("mt-native-std-")
    defer: remove_temp(ref_of(std_repo))
    write_in(
        std_repo.as_str(), "package.toml",
        "[package]\nname = \"stdconsumer\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    write_in(
        std_repo.as_str(), "src/main.mt",
        "import std.fs as fs\nimport std.libc as libc\n\n\nfunction main() -> int:\n    return 0\n",
    )
    var std_target = target_for(std_repo.as_str())
    defer: std_target.release()
    var std_snapshot = snapshot_mod.open_snapshot(ref_of(std_target))
    defer: std_snapshot.release()
    expect(std_snapshot.build_inputs.complete, std_snapshot.build_inputs.error.as_str())
    expect(not std_snapshot.has_errors())
    var entry_index: ptr_uint = 0
    while entry_index < std_snapshot.build_inputs.entries.len():
        let entry_ptr = std_snapshot.build_inputs.entries.get(entry_index) else:
            break
        let entry = unsafe: read(entry_ptr)
        expect(not entry.path_rel.as_str().contains_substring("/std/c/"))
        entry_index += 1


function base_text(checkout: ref[impact_git.BaseCheckout], rel: str) -> string.String:
    var path = path_ops.join(checkout.base_root.as_str(), rel)
    defer: path.release()
    return fs.read_text(path.as_str()).expect("read base file")


@[test]
function test_git_attributes_pinned_to_revision() -> void:
    var repo = make_temp("mt-git-attrs-")
    defer: remove_temp(ref_of(repo))
    write_in(
        repo.as_str(), "package.toml",
        "[package]\nname = \"game\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\nassets = [\"credits.txt\", \"sub.txt\", \"nested/override_on.txt\", \"nested/overridden.txt\"]\n",
    )
    write_in(repo.as_str(), "src/main.mt", "import score\n\n\nfunction main() -> int:\n    return score.score()\n")
    write_in(repo.as_str(), "src/score.mt", "public function score() -> int:\n    return 1\n")
    write_in(
        repo.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 1)\n",
    )
    write_in(repo.as_str(), "credits.txt", "build $Format:%H$\n")
    write_in(repo.as_str(), "sub.txt", "hello $Format:%H$\n")
    write_in(repo.as_str(), "nested/override_on.txt", "on $Format:%H$\n")
    write_in(repo.as_str(), "nested/overridden.txt", "off $Format:%H$\n")
    let active_root_attrs = "credits.txt text eol=lf\ncredits.txt export-subst\nsub.txt export-subst\nnested/overridden.txt export-subst\n"
    let active_nested_attrs = "override_on.txt export-subst\noverridden.txt -export-subst\n"
    write_in(repo.as_str(), ".gitattributes", active_root_attrs)
    write_in(repo.as_str(), "nested/.gitattributes", active_nested_attrs)
    git_ok(repo.as_str(), array[str, 2]("init", "-q").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.email", "fixture@example.invalid").as_span())
    git_ok(repo.as_str(), array[str, 3]("config", "user.name", "Fixture").as_span())
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "base")
    var target = target_for(repo.as_str())
    defer: target.release()

    var checkout = impact_git.prepare_base_checkout(ref_of(target), "HEAD").expect("attrs base")
    defer: checkout.release()
    var credits = base_text(ref_of(checkout), "credits.txt")
    defer: credits.release()
    expect_eq(credits.as_str(), "build $Format:%H$\n")
    var sub = base_text(ref_of(checkout), "sub.txt")
    defer: sub.release()
    expect_eq(sub.as_str(), "hello $Format:%H$\n")
    var override_on = base_text(ref_of(checkout), "nested/override_on.txt")
    defer: override_on.release()
    expect_eq(override_on.as_str(), "on $Format:%H$\n")
    var overridden = base_text(ref_of(checkout), "nested/overridden.txt")
    defer: overridden.release()
    expect_eq(overridden.as_str(), "off $Format:%H$\n")

    # Unstaged attribute changes must not change the pinned base bytes or
    # fabricate content edits for files whose working bytes are untouched.
    write_in(
        repo.as_str(), ".gitattributes",
        "credits.txt text eol=lf\ncredits.txt -export-subst\nsub.txt -export-subst\nnested/overridden.txt -export-subst\n",
    )
    write_in(
        repo.as_str(), "nested/.gitattributes",
        "override_on.txt -export-subst\noverridden.txt export-subst\n",
    )
    var unstaged_report = analyze_repo_revision(repo.as_str())
    defer: unstaged_report.release()
    expect(not report_has_file(ref_of(unstaged_report), "credits.txt"))
    expect(not report_has_file(ref_of(unstaged_report), "sub.txt"))
    expect(not report_has_file(ref_of(unstaged_report), "nested/override_on.txt"))
    expect(not report_has_file(ref_of(unstaged_report), "nested/overridden.txt"))
    expect(report_has_file(ref_of(unstaged_report), ".gitattributes"))
    expect(not unstaged_report.has_changes)
    expect(not unstaged_report.fallback_required)
    expect(unstaged_report.complete)

    git_ok(repo.as_str(), array[str, 3]("add", ".gitattributes", "nested/.gitattributes").as_span())
    var staged_report = analyze_repo_revision(repo.as_str())
    defer: staged_report.release()
    expect(not report_has_file(ref_of(staged_report), "credits.txt"))
    expect(not report_has_file(ref_of(staged_report), "sub.txt"))
    expect(not report_has_file(ref_of(staged_report), "nested/override_on.txt"))
    expect(report_has_file(ref_of(staged_report), ".gitattributes"))
    expect(not staged_report.has_changes)
    expect(not staged_report.fallback_required)
    expect(staged_report.complete)

    # Commit the reverse toggle: committed attributes are now inactive while
    # the working attributes are active.  HEAD~1 still pins the active set.
    write_in(
        repo.as_str(), ".gitattributes",
        "credits.txt text eol=lf\ncredits.txt -export-subst\nsub.txt -export-subst\nnested/overridden.txt -export-subst\n",
    )
    write_in(
        repo.as_str(), "nested/.gitattributes",
        "override_on.txt -export-subst\noverridden.txt export-subst\n",
    )
    git_ok(repo.as_str(), array[str, 2]("add", "-A").as_span())
    git_commit(repo.as_str(), "inactive attrs")
    var old_checkout = impact_git.prepare_base_checkout(ref_of(target), "HEAD~1").expect("older attrs base")
    defer: old_checkout.release()
    var old_credits = base_text(ref_of(old_checkout), "credits.txt")
    defer: old_credits.release()
    expect_eq(old_credits.as_str(), "build $Format:%H$\n")
    var old_override = base_text(ref_of(old_checkout), "nested/override_on.txt")
    defer: old_override.release()
    expect_eq(old_override.as_str(), "on $Format:%H$\n")
    var head_checkout = impact_git.prepare_base_checkout(ref_of(target), "HEAD").expect("reverse base")
    defer: head_checkout.release()
    var head_credits = base_text(ref_of(head_checkout), "credits.txt")
    defer: head_credits.release()
    expect_eq(head_credits.as_str(), "build $Format:%H$\n")

    write_in(
        repo.as_str(), ".gitattributes",
        "credits.txt text eol=lf\ncredits.txt export-subst\nsub.txt export-subst\nnested/overridden.txt export-subst\n",
    )
    write_in(repo.as_str(), "nested/.gitattributes", active_nested_attrs)
    write_in(repo.as_str(), "credits.txt", "build $Format:%H$ edited\n")
    var edited_report = analyze_repo_revision(repo.as_str())
    defer: edited_report.release()
    expect(edited_report.has_changes)
    expect(edited_report.fallback_required)
    expect(report_has_file(ref_of(edited_report), "credits.txt"))
    expect(report_file_category(ref_of(edited_report), "credits.txt", "asset"))
    expect(list_has_value(ref_of(edited_report.fallback_reasons), "asset-changed: asset input changed"))


function expect_discovery_text(
    rendered: Option[string.String],
    label: str,
    max_bytes: ptr_uint,
    required: str,
) -> void:
    match rendered:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= max_bytes, label)
            expect(text.value.as_str().contains_substring(required), label)
        Option.none:
            expect(false, label)


@[test]
function test_query_discovery_retry_metadata_and_safe_argv() -> void:
    let basic_args = array[str, 8](
        "query", "callers", "util.helper", "game", "-I", ".", "--format", "json"
    ).as_span()
    var output = string.String.create()
    defer: output.release()
    discovery_mod.write_budget_retry(ref_of(output), basic_args, true, 1536)
    expect_eq(
        output.as_str(),
        ",\"next\":\"mtc query callers util.helper game -I . --format json --max-bytes 3072\",\"retry\":{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":3072,\"argv\":[\"query\",\"callers\",\"util.helper\",\"game\",\"-I\",\".\",\"--format\",\"json\",\"--max-bytes\",\"3072\"]}",
    )

    ## Unicode and spaces are shell-quoted for the informational `next` while
    ## the structured argv preserves the original token exactly.
    let unicode_args = array[str, 6](
        "query", "callers", "util.helper", "packages/game u😀", "--format", "json"
    ).as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), unicode_args, true, 1536)
    expect(output.as_str().contains_substring(
        "\"next\":\"mtc query callers util.helper 'packages/game u😀' --format json --max-bytes 3072\""
    ))
    expect(output.as_str().contains_substring(
        "\"argv\":[\"query\",\"callers\",\"util.helper\",\"packages/game u😀\",\"--format\",\"json\",\"--max-bytes\",\"3072\"]"
    ))

    ## Option values are copied verbatim rather than mistaken for --max-bytes
    ## options; tokens after the positional separator are never rewritten.
    let option_args = array[str, 16](
        "query", "callers", "util.helper", "game", "--select", "2",
        "-I", "--max-bytes", "--path", "--select", "--format", "json",
        "--max-bytes", "1536", "--", "--max-bytes=9",
    ).as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), option_args, true, 1536)
    expect(output.as_str().contains_substring(
        "\"argv\":[\"query\",\"callers\",\"util.helper\",\"game\",\"--select\",\"2\",\"-I\",\"--max-bytes\",\"--path\",\"--select\",\"--format\",\"json\",\"--max-bytes\",\"3072\",\"--\",\"--max-bytes=9\"]"
    ))
    let separator_args = array[str, 8](
        "query", "callers", "util.helper", "game", "-I", ".", "--", "--max-bytes=1536"
    ).as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), separator_args, true, 1536)
    expect(output.as_str().contains_substring(
        "\"argv\":[\"query\",\"callers\",\"util.helper\",\"game\",\"-I\",\".\",\"--max-bytes\",\"3072\",\"--\",\"--max-bytes=1536\"]"
    ))
    let equals_args = array[str, 4](
        "query", "project", "--format=json", "--max-bytes=1536"
    ).as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), equals_args, true, 1536)
    expect(output.as_str().contains_substring(
        "\"argv\":[\"query\",\"project\",\"--format=json\",\"--max-bytes=3072\"]"
    ))

    ## Non-truncated responses carry explicit null retry fields; minimal
    ## envelopes may drop only the duplicate shell `next` command.
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), basic_args, false, 1536)
    expect_eq(output.as_str(), ",\"next\":null,\"retry\":null")
    output.clear()
    discovery_mod.write_budget_retry(
        ref_of(output), basic_args, true, 1536, discovery_mod.RetryDetail.no_next,
    )
    expect(output.as_str().contains_substring("\"next\":null"))
    expect(output.as_str().contains_substring(
        "\"argv\":[\"query\",\"callers\",\"util.helper\",\"game\",\"-I\",\".\",\"--format\",\"json\",\"--max-bytes\",\"3072\"]"
    ))
    output.clear()
    discovery_mod.write_budget_retry(
        ref_of(output), basic_args, true, 1536,
        discovery_mod.RetryDetail.instruction,
    )
    expect(output.as_str().contains_substring("\"next\":null"))
    expect(output.as_str().contains_substring(
        "\"argv\":null,\"instruction\":\"reuse the original argument vector and replace --max-bytes with 3072 (insert it before any -- separator if absent)\""
    ))
    expect(not output.as_str().contains_substring("util.helper"))

    ## Unsafe original tokens never leak into `next` or `argv`; the reuse
    ## instruction stays actionable instead.
    let unsafe_expected = "\"next\":null,\"retry\":{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":3072,\"argv\":null,\"instruction\":\"reuse the original argument vector and replace --max-bytes with 3072 (insert it before any -- separator if absent)\""
    let absolute_args = array[str, 3]("query", "project", "/tmp/private").as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), absolute_args, true, 1536)
    expect(output.as_str().contains_substring(unsafe_expected))
    expect(not output.as_str().contains_substring("/tmp/private"))
    let absolute_option_args = array[str, 3](
        "query", "project", "--path=/tmp/private"
    ).as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), absolute_option_args, true, 1536)
    expect(output.as_str().contains_substring(unsafe_expected))
    expect(not output.as_str().contains_substring("/tmp/private"))
    let control_args = array[str, 3]("query", "project", "bad\npath").as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), control_args, true, 1536)
    expect(output.as_str().contains_substring(unsafe_expected))
    let invalid_bytes = array[ubyte, 1](255)
    let invalid_text = unsafe: str(
        data = ptr[char]<-ptr_of(invalid_bytes[0]), len = 1,
    )
    let invalid_args = array[str, 1](invalid_text).as_span()
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), invalid_args, true, 1536)
    expect(output.as_str().contains_substring(unsafe_expected))
    output.clear()
    discovery_mod.write_budget_retry(ref_of(output), span[str](), true, 1536)
    expect(output.as_str().contains_substring(unsafe_expected))

    var human = string.String.create()
    defer: human.release()
    human.append("head")
    discovery_mod.append_budget_retry_human(ref_of(human), basic_args, true, 1536)
    expect_eq(
        human.as_str(),
        "head\nretry: mtc query callers util.helper game -I . --format json --max-bytes 3072",
    )
    human.clear()
    human.append("head")
    discovery_mod.append_budget_retry_human(ref_of(human), absolute_args, true, 1536)
    expect_eq(
        human.as_str(),
        "head\nretry: reuse the original argument vector and replace --max-bytes with 3072 (insert it before any -- separator if absent)",
    )
    human.clear()
    human.append("head")
    discovery_mod.append_budget_retry_human(ref_of(human), basic_args, false, 1536)
    expect_eq(human.as_str(), "head")


@[test]
function test_query_project_callers_callees_and_budget() -> void:
    var root = make_inventory_fixture("mt-query-discovery-")
    defer: remove_temp(ref_of(root))
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors())
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let project_retry_args = array[str, 6](
        "query", "project", "-I", ".", "--format", "json"
    ).as_span()

    var full_project = discovery_mod.render_project(
        true, ref_of(snapshot), 32768, project_retry_args,
    )
    match full_project:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().is_valid_utf8())
            expect(text.value.as_str().contains_substring("\"next\":null,\"retry\":null"))
            expect(text.value.as_str().contains_substring("\"query\":\"project\""))
            expect(text.value.as_str().contains_substring("\"package\":\"inventory\""))
            expect(text.value.as_str().contains_substring("\"active_modules\""))
            expect(text.value.as_str().contains_substring("\"src/inventory.mt\""))
            expect(text.value.as_str().contains_substring("\"tests/inventory_test.mt\""))
            expect(text.value.as_str().contains_substring("\"build_inputs_complete\":true"))
            expect(not text.value.as_str().contains_substring(root.as_str()))
            expect(text.value.as_str().len + 1 > discovery_mod.MIN_QUERY_BYTES)
        Option.none:
            expect(false, "full project metadata")
    expect_discovery_text(
        discovery_mod.render_project(
            true, ref_of(snapshot), discovery_mod.MIN_QUERY_BYTES, project_retry_args,
        ),
        "bounded project metadata", discovery_mod.MIN_QUERY_BYTES,
        "\"truncated\":true",
    )
    let bounded_project = discovery_mod.render_project(
        true, ref_of(snapshot), discovery_mod.MIN_QUERY_BYTES, project_retry_args,
    )
    match bounded_project:
        Option.some as text:
            defer: text.value.release()
            expect(not text.value.as_str().contains_substring(root.as_str()))
            expect(text.value.as_str().contains_substring("\"complete\":false"))
            expect(text.value.as_str().contains_substring(
                "\"next\":\"mtc query project -I . --format json --max-bytes 3072\""
            ))
            expect(text.value.as_str().contains_substring(
                "\"retry\":{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":3072,\"argv\":[\"query\",\"project\",\"-I\",\".\",\"--format\",\"json\",\"--max-bytes\",\"3072\"]}"
            ))
        Option.none:
            expect(false, "bounded project")
    let human_project = discovery_mod.render_project(false, ref_of(snapshot), 32768)
    match human_project:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().contains_substring("project: inventory [library]"))
            expect(text.value.as_str().contains_substring("active modules (6):"))
            expect(text.value.as_str().contains_substring("coverage gap") == false)
            expect(not text.value.as_str().contains_substring(root.as_str()))
        Option.none:
            expect(false, "human project metadata")

    var selected = resolve_mod.resolve_symbol(
        ref_of(facts), "inventory.can_add", Option[ptr_uint].none,
    )
    defer: selected.release()
    let selected_idx = selected.selected else:
        expect(false, "selected can_add")
        return
    expect_discovery_text(
        discovery_mod.render_relation(
            "callers", "inventory.can_add", true, ref_of(snapshot), ref_of(facts),
            selected_idx, 32768,
        ),
        "callers can_add", 32768,
        "\"caller\":\"pickup.try_pickup\"",
    )
    let callers_text = discovery_mod.render_relation(
        "callers", "inventory.can_add", true, ref_of(snapshot), ref_of(facts),
        selected_idx, 32768,
    )
    match callers_text:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().contains_substring("\"callee\":\"inventory.can_add\""))
            expect(text.value.as_str().contains_substring("\"kind\":\"call\""))
            expect(text.value.as_str().contains_substring("\"certainty\":\"proven\""))
            expect(text.value.as_str().contains_substring("\"reason\":\"imported-alias\""))
            expect(text.value.as_str().contains_substring("\"origin\":{\"path\":\"src/pickup.mt\""))
            expect(text.value.as_str().contains_substring("\"matched\":1"))
            expect(text.value.as_str().contains_substring("\"complete\":true"))
            expect(not text.value.as_str().contains_substring(root.as_str()))
        Option.none:
            expect(false, "callers json")
    var pickup = resolve_mod.resolve_symbol(
        ref_of(facts), "pickup.try_pickup", Option[ptr_uint].none,
    )
    defer: pickup.release()
    let pickup_idx = pickup.selected else:
        expect(false, "selected pickup")
        return
    expect_discovery_text(
        discovery_mod.render_relation(
            "callees", "pickup.try_pickup", true, ref_of(snapshot), ref_of(facts),
            pickup_idx, 32768,
        ),
        "callees pickup", 32768,
        "\"callee\":\"inventory.can_add\"",
    )
    let no_callees = discovery_mod.render_relation(
        "callees", "inventory.can_add", true, ref_of(snapshot), ref_of(facts),
        selected_idx, 32768,
    )
    expect_discovery_text(no_callees, "no callees", 32768, "\"matched\":0")
    let human_callers = discovery_mod.render_relation(
        "callers", "inventory.can_add", false, ref_of(snapshot), ref_of(facts),
        selected_idx, 32768,
    )
    expect_discovery_text(human_callers, "human callers", 32768, "callers of inventory.can_add")


function write_discovery_fixture(root: str) -> void:
    write_in(
        root, "package.toml",
        "[package]\nname = \"demo\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root, "src/util.mt",
        "## Ghi chú: ờ 😀.\npublic function helper(value: int) -> int:\n    return value + 1\n",
    )
    write_in(
        root, "src/app.mt",
        "import util as u\n\ninterface Greeter:\n    function greet(name: str) -> str\n\ninterface Unused:\n    function unused() -> int\n\nstruct En:\n    prefix: str\n\nextending En:\n    public function greet(name: str) -> str:\n        return \"en\"\n\nstruct Fr implements Greeter:\n    prefix: str\n\nextending Fr:\n    public function greet(name: str) -> str:\n        return \"fr\"\n\nfunction id_value[T](value: T) -> T:\n    return value\n\npublic function direct() -> int:\n    return u.helper(1) + u.helper(2)\n\npublic function generic_call() -> int:\n    return id_value[int](7)\n\npublic function recurse(n: int) -> int:\n    if n <= 1:\n        return 1\n    return recurse(n - 1)\n\nfunction callable_target() -> int:\n    return 3\n\npublic function callable_value_use() -> int:\n    let callback: fn () -> int = callable_target\n    return callback()\n\npublic function dyn_call(g: dyn[Greeter]) -> str:\n    return g.greet(\"x\")\n",
    )
    write_in(
        root, "tests/app_test.mt",
        "import app\n\n\n@[test]\nfunction test_direct() -> void:\n    expect_eq(app.direct(), 5)\n",
    )
    var many = string.String.create()
    defer: many.release()
    many.append("import util as u\n\n\npublic function many() -> int:\n    return ")
    var index: ptr_uint = 0
    while index < 24:
        if index > 0:
            many.append(" + ")
        many.append("u.helper(1)")
        index += 1
    many.append("\n")
    write_in(root, "src/many.mt", many.as_str())


@[test]
function test_query_relationships_implementations_and_coverage() -> void:
    var root = make_temp("mt-query-relations-")
    defer: remove_temp(ref_of(root))
    write_discovery_fixture(root.as_str())
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors())
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()

    var helper = resolve_mod.resolve_symbol(
        ref_of(facts), "util.helper", Option[ptr_uint].none,
    )
    defer: helper.release()
    let helper_idx = helper.selected else:
        expect(false, "selected helper")
        return
    let retry_callers_args = array[str, 5](
        "query", "callers", "util.helper", "--format", "json"
    ).as_span()
    var all_callers = discovery_mod.render_relation(
        "callers", "util.helper", true, ref_of(snapshot), ref_of(facts),
        helper_idx, 32768,
    )
    match all_callers:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().is_valid_utf8())
            expect(text.value.as_str().contains_substring("\"matched\":26"))
            expect(text.value.as_str().contains_substring("ờ 😀"))
            expect(text.value.as_str().contains_substring("\"caller\":\"app.direct\""))
            expect(text.value.as_str().contains_substring("\"reason\":\"imported-alias\""))
            expect(text.value.as_str().contains_substring("\"path\":\"src/app.mt\""))
        Option.none:
            expect(false, "all callers")
    var bounded_callers = discovery_mod.render_relation(
        "callers", "util.helper", true, ref_of(snapshot), ref_of(facts),
        helper_idx, discovery_mod.MIN_QUERY_BYTES, retry_callers_args,
    )
    match bounded_callers:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("\"matched\":26"))
            expect(text.value.as_str().contains_substring("\"truncated\":true"))
            expect(text.value.as_str().contains_substring("\"complete\":false"))
            expect(text.value.as_str().contains_substring("\"omitted\":{"))
            expect(text.value.as_str().contains_substring(
                "\"next\":\"mtc query callers util.helper --format json --max-bytes 3072\""
            ))
            expect(text.value.as_str().contains_substring(
                "\"retry\":{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":3072,\"argv\":[\"query\",\"callers\",\"util.helper\",\"--format\",\"json\",\"--max-bytes\",\"3072\"]}"
            ))
        Option.none:
            expect(false, "bounded callers")
    let bounded_human = discovery_mod.render_relation(
        "callers", "util.helper", false, ref_of(snapshot), ref_of(facts),
        helper_idx, discovery_mod.MIN_QUERY_BYTES, retry_callers_args,
    )
    match bounded_human:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("omitted "))
            expect(text.value.as_str().contains_substring(
                "retry: mtc query callers util.helper --format json --max-bytes 3072"
            ))
        Option.none:
            expect(false, "bounded human callers")

    var generic_call = resolve_mod.resolve_symbol(
        ref_of(facts), "app.generic_call", Option[ptr_uint].none,
    )
    defer: generic_call.release()
    let generic_idx = generic_call.selected else:
        expect(false, "selected generic call")
        return
    let generic = discovery_mod.render_relation(
        "callees", "app.generic_call", true, ref_of(snapshot), ref_of(facts),
        generic_idx, 32768,
    )
    expect_discovery_text(generic, "generic callee", 32768, "\"reason\":\"specialized-direct-call\"")
    var recurse = resolve_mod.resolve_symbol(
        ref_of(facts), "app.recurse", Option[ptr_uint].none,
    )
    defer: recurse.release()
    let recurse_idx = recurse.selected else:
        expect(false, "selected recurse")
        return
    let recursive = discovery_mod.render_relation(
        "callers", "app.recurse", true, ref_of(snapshot), ref_of(facts),
        recurse_idx, 32768,
    )
    expect_discovery_text(recursive, "recursive caller", 32768, "\"caller\":\"app.recurse\"")

    var target_fn = resolve_mod.resolve_symbol(
        ref_of(facts), "app.callable_target", Option[ptr_uint].none,
    )
    defer: target_fn.release()
    let target_fn_idx = target_fn.selected else:
        expect(false, "selected callable target")
        return
    let indirect_callers = discovery_mod.render_relation(
        "callers", "app.callable_target", true, ref_of(snapshot), ref_of(facts),
        target_fn_idx, 32768,
    )
    match indirect_callers:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().contains_substring("\"complete\":true"))
            expect(text.value.as_str().contains_substring("\"caller\":\"app.callable_value_use\""))
            expect(text.value.as_str().contains_substring("\"reason\":\"callable-local\""))
        Option.none:
            expect(false, "indirect callers")
    var user_fn = resolve_mod.resolve_symbol(
        ref_of(facts), "app.callable_value_use", Option[ptr_uint].none,
    )
    defer: user_fn.release()
    let user_fn_idx = user_fn.selected else:
        expect(false, "selected callable user")
        return
    let unresolved_callees = discovery_mod.render_relation(
        "callees", "app.callable_value_use", true, ref_of(snapshot), ref_of(facts),
        user_fn_idx, 32768,
    )
    match unresolved_callees:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().contains_substring("\"callee\":\"app.callable_target\""))
            expect(text.value.as_str().contains_substring("\"certainty\":\"possible\""))
            expect(text.value.as_str().contains_substring("\"reason\":\"callable-local\""))
            expect(not text.value.as_str().contains_substring("query/unresolved-callees"))
        Option.none:
            expect(false, "unresolved callees")
    var dyn_fn = resolve_mod.resolve_symbol(
        ref_of(facts), "app.dyn_call", Option[ptr_uint].none,
    )
    defer: dyn_fn.release()
    let dyn_idx = dyn_fn.selected else:
        expect(false, "selected dyn call")
        return
    let dyn_callees = discovery_mod.render_relation(
        "callees", "app.dyn_call", true, ref_of(snapshot), ref_of(facts),
        dyn_idx, 32768,
    )
    expect_discovery_text(dyn_callees, "dynamic callee", 32768, "\"callee\":\"app.Greeter.greet\"")
    let dyn_callees_more = discovery_mod.render_relation(
        "callees", "app.dyn_call", true, ref_of(snapshot), ref_of(facts),
        dyn_idx, 32768,
    )
    match dyn_callees_more:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().contains_substring("\"certainty\":\"possible\""))
            expect(text.value.as_str().contains_substring("\"reason\":\"dynamic-dispatch\""))
            expect(text.value.as_str().contains_substring("\"callee\":\"app.Fr.greet\""))
            expect(not text.value.as_str().contains_substring("query/unresolved-callees"))
        Option.none:
            expect(false, "dynamic callee detail")

    var iface = resolve_mod.resolve_symbol(
        ref_of(facts), "app.Greeter", Option[ptr_uint].none,
    )
    defer: iface.release()
    let iface_idx = iface.selected else:
        expect(false, "selected interface")
        return
    let retry_impl_args = array[str, 5](
        "query", "implementations", "app.Greeter", "--format", "json"
    ).as_span()
    let implementations = discovery_mod.render_implementations(
        "app.Greeter", true, ref_of(snapshot), ref_of(facts), iface_idx, 32768,
    )
    match implementations:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().is_valid_utf8())
            expect(text.value.as_str().contains_substring("\"query\":\"app.Greeter\""))
            expect(text.value.as_str().contains_substring("\"qualified_name\":\"app.Fr\""))
            expect(text.value.as_str().contains_substring("\"qualified_name\":\"app.Fr.greet\""))
            expect(text.value.as_str().contains_substring("\"qualified_name\":\"app.Greeter.greet\""))
            expect(text.value.as_str().contains_substring("\"container\":\"app.dyn_call\""))
            expect(text.value.as_str().contains_substring("query/dynamic-dispatch-unknown"))
            expect(text.value.as_str().contains_substring("\"complete\":false"))
            expect(text.value.as_str().contains_substring("\"implementations\":1"))
            expect(text.value.as_str().contains_substring("\"unknown_dispatch\":1"))
        Option.none:
            expect(false, "implementations json")
    var iface_method = resolve_mod.resolve_symbol(
        ref_of(facts), "app.Greeter.greet", Option[ptr_uint].none,
    )
    defer: iface_method.release()
    let iface_method_idx = iface_method.selected else:
        expect(false, "selected interface method")
        return
    let method_impls = discovery_mod.render_implementations(
        "app.Greeter.greet", true, ref_of(snapshot), ref_of(facts),
        iface_method_idx, 32768,
    )
    expect_discovery_text(method_impls, "interface method implementations", 32768, "\"kind\":\"interface_method\"")
    var unused = resolve_mod.resolve_symbol(
        ref_of(facts), "app.Unused", Option[ptr_uint].none,
    )
    defer: unused.release()
    let unused_idx = unused.selected else:
        expect(false, "selected unused interface")
        return
    let no_impls = discovery_mod.render_implementations(
        "app.Unused", true, ref_of(snapshot), ref_of(facts), unused_idx, 32768,
    )
    match no_impls:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().contains_substring("\"complete\":true"))
            expect(text.value.as_str().contains_substring("\"implementors\":[]"))
            expect(text.value.as_str().contains_substring("\"implementations\":[]"))
        Option.none:
            expect(false, "empty implementations")
    let bounded_impls = discovery_mod.render_implementations(
        "app.Greeter", true, ref_of(snapshot), ref_of(facts), iface_idx,
        discovery_mod.MIN_QUERY_BYTES, retry_impl_args,
    )
    match bounded_impls:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("\"truncated\":true"))
            expect(text.value.as_str().contains_substring("\"complete\":false"))
            expect(text.value.as_str().contains_substring("\"omitted\":{"))
            expect(text.value.as_str().contains_substring("\"implementors\":1"))
            expect(text.value.as_str().contains_substring(
                "\"retry\":{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":3072,\"argv\":[\"query\",\"implementations\",\"app.Greeter\",\"--format\",\"json\",\"--max-bytes\",\"3072\"]}"
            ))
        Option.none:
            expect(false, "bounded implementations")
    let human_impls = discovery_mod.render_implementations(
        "app.Greeter", false, ref_of(snapshot), ref_of(facts), iface_idx, 32768,
    )
    expect_discovery_text(human_impls, "human implementations", 32768, "implementations of app.Greeter")
    let human_impls_retry = discovery_mod.render_implementations(
        "app.Greeter", false, ref_of(snapshot), ref_of(facts), iface_idx,
        discovery_mod.MIN_QUERY_BYTES, retry_impl_args,
    )
    match human_impls_retry:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("implementations of app.Greeter"))
            expect(not text.value.as_str().contains_substring("retry:"))
        Option.none:
            expect(false, "human implementations retry args")
    expect(discovery_mod.symbol_supports_implementations("interface"))
    expect(not discovery_mod.symbol_supports_implementations("struct"))


## A relative operand of exactly `length` printable bytes (no separators,
## quotes or absolute prefix) for exercising retry metadata against a budget.
function relative_operand(length: ptr_uint) -> string.String:
    var text = string.String.create()
    text.append("game")
    while text.len < length:
        text.push_byte('x')
    return text


## Numeric rank so enum results can be compared with expect_eq.
function retry_detail_rank(detail: discovery_mod.RetryDetail) -> int:
    match detail:
        discovery_mod.RetryDetail.full:
            return 0
        discovery_mod.RetryDetail.no_next:
            return 1
        discovery_mod.RetryDetail.instruction:
            return 2


function write_ambiguous_fixture(root: str) -> void:
    write_in(
        root, "package.toml",
        "[package]\nname = \"ambiguous\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    var index: ptr_uint = 0
    while index < 12:
        var rel = string.String.create()
        rel.append("src/unit")
        fmt.append_ptr_uint(ref_of(rel), index)
        rel.append(".mt")
        write_in(root, rel.as_str(), "public function other() -> int:\n    return 0\n")
        rel.release()
        index += 1


@[test]
function test_query_budget_retry_ladder_and_long_relative_operands() -> void:
    ## The shared ladder is deterministic and ends at the instruction contract.
    let first = discovery_mod.compact_retry_detail(discovery_mod.RetryDetail.full)
    expect_eq(retry_detail_rank(first.unwrap()), 1)
    let second = discovery_mod.compact_retry_detail(discovery_mod.RetryDetail.no_next)
    expect_eq(retry_detail_rank(second.unwrap()), 2)
    expect(discovery_mod.compact_retry_detail(discovery_mod.RetryDetail.instruction).is_none())

    var root = make_temp("mt-query-budget-")
    defer: remove_temp(ref_of(root))
    write_discovery_fixture(root.as_str())
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors())
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()

    var long_operand = relative_operand(815)
    defer: long_operand.release()
    let project_args = array[str, 5](
        "query", "project", long_operand.as_str(), "--format", "json"
    ).as_span()
    var bounded_project = discovery_mod.render_project(
        true, ref_of(snapshot), discovery_mod.MIN_QUERY_BYTES, project_args,
    )
    var project_len: ptr_uint = 0
    match bounded_project:
        Option.some as text:
            defer: text.value.release()
            project_len = text.value.as_str().len + 1
            expect(project_len <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("\"truncated\":true"))
            expect(text.value.as_str().contains_substring(
                "\"retry\":{\"action\":\"replace\",\"option\":\"--max-bytes\",\"value\":3072"
            ))
            expect(text.value.as_str().contains_substring(
                "\"argv\":null,\"instruction\":\"reuse the original argument vector"
            ))
            expect(not text.value.as_str().contains_substring(long_operand.as_str()))
        Option.none:
            expect(false, "bounded project with a long relative operand")

    var helper = resolve_mod.resolve_symbol(
        ref_of(facts), "util.helper", Option[ptr_uint].none,
    )
    defer: helper.release()
    let helper_idx = helper.selected else:
        expect(false, "selected helper")
        return
    let callers_args = array[str, 6](
        "query", "callers", "util.helper", long_operand.as_str(), "--format", "json"
    ).as_span()
    var bounded_callers = discovery_mod.render_relation(
        "callers", "util.helper", true, ref_of(snapshot), ref_of(facts),
        helper_idx, discovery_mod.MIN_QUERY_BYTES, callers_args,
    )
    match bounded_callers:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("\"matched\":26"))
            expect(text.value.as_str().contains_substring("\"argv\":null,\"instruction\":"))
        Option.none:
            expect(false, "bounded callers with a long relative operand")

    var iface = resolve_mod.resolve_symbol(
        ref_of(facts), "app.Greeter", Option[ptr_uint].none,
    )
    defer: iface.release()
    let iface_idx = iface.selected else:
        expect(false, "selected interface")
        return
    let impls_args = array[str, 6](
        "query", "implementations", "app.Greeter", long_operand.as_str(),
        "--format", "json",
    ).as_span()
    var bounded_impls = discovery_mod.render_implementations(
        "app.Greeter", true, ref_of(snapshot), ref_of(facts), iface_idx,
        discovery_mod.MIN_QUERY_BYTES, impls_args,
    )
    match bounded_impls:
        Option.some as text:
            defer: text.value.release()
            expect(text.value.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
            expect(text.value.as_str().contains_substring("\"truncated\":true"))
            expect(text.value.as_str().contains_substring("\"argv\":null,\"instruction\":"))
        Option.none:
            expect(false, "bounded implementations with a long relative operand")

    ## Near-boundary invariant: the reported size fits at exactly that cap and
    ## a one-byte-smaller cap never yields an oversized document.
    let exact = project_len
    if exact > 0:
        var at_exact = discovery_mod.render_project(
            true, ref_of(snapshot), exact, project_args,
        )
        match at_exact:
            Option.some as text:
                defer: text.value.release()
                expect(text.value.as_str().len + 1 <= exact)
            Option.none:
                pass
        var below_exact = discovery_mod.render_project(
            true, ref_of(snapshot), exact - 1, project_args,
        )
        match below_exact:
            Option.some as text:
                defer: text.value.release()
                expect(text.value.as_str().len + 1 <= exact - 1)
            Option.none:
                pass

    ## Bounded target diagnostics: a 12-candidate ambiguity with a long
    ## relative operand stays a bounded v1 envelope with honest counts.
    var ambiguous_root = make_temp("mt-query-ambiguous-")
    defer: remove_temp(ref_of(ambiguous_root))
    write_ambiguous_fixture(ambiguous_root.as_str())
    var ambiguous_target = target_for(ambiguous_root.as_str())
    defer: ambiguous_target.release()
    var ambiguous_snapshot = snapshot_mod.open_snapshot(ref_of(ambiguous_target))
    defer: ambiguous_snapshot.release()
    expect(not ambiguous_snapshot.has_errors())
    var ambiguous_facts = facts_mod.build_facts(ref_of(ambiguous_snapshot))
    defer: ambiguous_facts.release()
    var ambiguous = resolve_mod.resolve_symbol(
        ref_of(ambiguous_facts), "other", Option[ptr_uint].none,
    )
    defer: ambiguous.release()
    expect_eq(int<-ambiguous.candidates.len(), 12)
    let target_args = array[str, 6](
        "query", "callers", "other", long_operand.as_str(), "--format", "json"
    ).as_span()
    var rendered = query_cli.render_target_failure(
        query_cli.QUERY_SCHEMA, "other", "query/ambiguous-target",
        "ambiguous symbol other (12 candidates); pass a qualified name or --select INDEX",
        ambiguous.candidates, ref_of(ambiguous_facts), ref_of(ambiguous_snapshot),
        discovery_mod.MIN_QUERY_BYTES, target_args,
    )
    defer: rendered.release()
    expect(rendered.as_str().len + 1 <= discovery_mod.MIN_QUERY_BYTES)
    expect(rendered.as_str().contains_substring("\"counts\":{\"matched\":12"))
    expect(rendered.as_str().contains_substring("\"truncated\":true"))
    expect(rendered.as_str().contains_substring("\"omitted\":{\"candidates\":"))
    expect(rendered.as_str().contains_substring("query/ambiguous-target"))
    expect(rendered.as_str().contains_substring("\"argv\":null,\"instruction\":"))
    expect(not rendered.as_str().contains_substring(ambiguous_root.as_str()))
    ## Replaying with a larger budget reaches all 12 candidates, still as an
    ## ambiguity (the renderer never auto-selects one).
    var replayed = query_cli.render_target_failure(
        query_cli.QUERY_SCHEMA, "other", "query/ambiguous-target",
        "ambiguous symbol other (12 candidates); pass a qualified name or --select INDEX",
        ambiguous.candidates, ref_of(ambiguous_facts), ref_of(ambiguous_snapshot),
        32768, target_args,
    )
    defer: replayed.release()
    expect(replayed.as_str().contains_substring("unit0.other"))
    expect(replayed.as_str().contains_substring("unit11.other"))
    expect(not replayed.as_str().contains_substring("\"selected\""))


@[test]
function test_build_inputs_classify_system_headers_as_external() -> void:
    var root = make_temp("mt-system-headers-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"syshdr\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\ncompiler_flags = [\"-Isrc\"]\n",
    )
    write_in(
        root.as_str(), "src/main.mt",
        "import raw\n\n\nfunction main() -> int:\n    return raw.mt_probe()\n",
    )
    write_in(
        root.as_str(), "src/raw.mt",
        "external\n\ninclude \"unistd.h\"\n\n\nexternal function mt_probe() -> int\n",
    )
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors())
    expect(snapshot.build_inputs.complete, snapshot.build_inputs.error.as_str())


function fixture_symbol_index(facts: ref[symbols.FactSet], name: str) -> ptr_uint:
    var resolved = resolve_mod.resolve_symbol(ref_of(facts), name, Option[ptr_uint].none)
    defer: resolved.release()
    match resolved.selected:
        Option.some as found:
            return found.value
        Option.none:
            expect(false, "missing fixture symbol")
            return 0


@[test]
function test_query_callbacks_fields_params_events_and_dynamic_dispatch() -> void:
    var root = make_temp("mt-query-callbacks-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"cbapp\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/cbapp.mt",
        "interface Greeter:\n"
        "    function greet() -> int\n\n"
        "struct Fr implements Greeter:\n"
        "    prefix: int\n\n"
        "extending Fr:\n"
        "    public function greet() -> int:\n"
        "        return this.prefix\n\n"
        "event ticked[4](int)\n\n"
        "function twice(x: int) -> int:\n"
        "    return x * 2\n\n"
        "function on_ticked(value: int) -> void:\n"
        "    let _ = value\n\n"
        "struct CallbackBox:\n"
        "    apply: fn(x: int) -> int\n\n"
        "public function invoke_box(x: int) -> int:\n"
        "    let box = CallbackBox(apply = twice)\n"
        "    return box.apply(x)\n\n"
        "public function invoke_param(cb: fn(x: int) -> int, x: int) -> int:\n"
        "    return cb(x)\n\n"
        "public function pass_callback(x: int) -> int:\n"
        "    return invoke_param(twice, x)\n\n"
        "public function use_event(value: int) -> bool:\n"
        "    let sub = ticked.subscribe(on_ticked) else:\n"
        "        return false\n"
        "    ticked.emit(value)\n"
        "    let _ = sub\n"
        "    return true\n\n"
        "public function dyn_call(g: dyn[Greeter]) -> int:\n"
        "    return g.greet()\n",
    )
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "callback fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()

    let twice_idx = fixture_symbol_index(ref_of(facts), "cbapp.twice")
    var twice_callers = discovery_mod.render_relation(
        "callers", "cbapp.twice", true, ref_of(snapshot), ref_of(facts),
        twice_idx, 32768,
    )
    match twice_callers:
        Option.some as text:
            defer: text.value.release()
            let rendered = text.value.as_str()
            expect(rendered.contains_substring("\"complete\":true"), rendered)
            expect(rendered.contains_substring("\"caller\":\"cbapp.invoke_box\""), rendered)
            expect(rendered.contains_substring("\"reason\":\"callable-field\""), rendered)
            expect(rendered.contains_substring("\"caller\":\"cbapp.invoke_param\""), rendered)
            expect(rendered.contains_substring("\"reason\":\"callable-local\""), rendered)
            expect(not rendered.contains_substring("query/indirect-callers-possible"), rendered)
        Option.none:
            expect(false, "twice callers")

    let box_idx = fixture_symbol_index(ref_of(facts), "cbapp.invoke_box")
    let box_callees = discovery_mod.render_relation(
        "callees", "cbapp.invoke_box", true, ref_of(snapshot), ref_of(facts),
        box_idx, 32768,
    )
    match box_callees:
        Option.some as text:
            defer: text.value.release()
            let rendered = text.value.as_str()
            expect(rendered.contains_substring("\"callee\":\"cbapp.twice\""), rendered)
            expect(rendered.contains_substring("\"certainty\":\"possible\""), rendered)
            expect(rendered.contains_substring("\"reason\":\"callable-field\""), rendered)
            expect(rendered.contains_substring("query/possible-callees"), rendered)
            expect(not rendered.contains_substring("query/unresolved-callees"), rendered)
        Option.none:
            expect(false, "invoke_box callees")

    let param_idx = fixture_symbol_index(ref_of(facts), "cbapp.invoke_param")
    let param_callees = discovery_mod.render_relation(
        "callees", "cbapp.invoke_param", true, ref_of(snapshot), ref_of(facts),
        param_idx, 32768,
    )
    match param_callees:
        Option.some as text:
            defer: text.value.release()
            let rendered = text.value.as_str()
            expect(rendered.contains_substring("\"callee\":\"cbapp.twice\""), rendered)
            expect(rendered.contains_substring("\"reason\":\"callable-local\""), rendered)
            expect(not rendered.contains_substring("query/unresolved-callees"), rendered)
        Option.none:
            expect(false, "invoke_param callees")

    let event_fn_idx = fixture_symbol_index(ref_of(facts), "cbapp.on_ticked")
    let event_callers = discovery_mod.render_relation(
        "callers", "cbapp.on_ticked", true, ref_of(snapshot), ref_of(facts),
        event_fn_idx, 32768,
    )
    match event_callers:
        Option.some as text:
            defer: text.value.release()
            let rendered = text.value.as_str()
            expect(rendered.contains_substring("\"complete\":true"), rendered)
            expect(rendered.contains_substring("\"caller\":\"cbapp.use_event\""), rendered)
            expect(rendered.contains_substring("\"reason\":\"event-dispatch\""), rendered)
        Option.none:
            expect(false, "event callers")

    let greet_idx = fixture_symbol_index(ref_of(facts), "cbapp.Fr.greet")
    let greet_callers = discovery_mod.render_relation(
        "callers", "cbapp.Fr.greet", true, ref_of(snapshot), ref_of(facts),
        greet_idx, 32768,
    )
    match greet_callers:
        Option.some as text:
            defer: text.value.release()
            let rendered = text.value.as_str()
            expect(rendered.contains_substring("\"complete\":true"), rendered)
            expect(rendered.contains_substring("\"caller\":\"cbapp.dyn_call\""), rendered)
            expect(rendered.contains_substring("\"reason\":\"dynamic-dispatch\""), rendered)
        Option.none:
            expect(false, "dynamic caller")


@[test]
function test_query_unobserved_callable_field_fails_closed() -> void:
    var root = make_temp("mt-query-unknown-field-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"unknowncb\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/unknowncb.mt",
        "struct UnobservedBox:\n"
        "    apply: fn(x: int) -> int\n\n"
        "public function unknown_field(x: int) -> int:\n"
        "    let box: UnobservedBox = zero[UnobservedBox]\n"
        "    return box.apply(x)\n",
    )
    var target = target_for(root.as_str())
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "unknown field fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let unknown_idx = fixture_symbol_index(ref_of(facts), "unknowncb.unknown_field")
    let unknown_callees = discovery_mod.render_relation(
        "callees", "unknowncb.unknown_field", true, ref_of(snapshot), ref_of(facts),
        unknown_idx, 32768,
    )
    match unknown_callees:
        Option.some as text:
            defer: text.value.release()
            let rendered = text.value.as_str()
            expect(rendered.contains_substring("\"callee\":null"), rendered)
            expect(rendered.contains_substring("\"reason\":\"callable-field\""), rendered)
            expect(rendered.contains_substring("query/unresolved-callees"), rendered)
        Option.none:
            expect(false, "unknown field callees")
