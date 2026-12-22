# Native contract tests for the shared query/context/impact/verify analysis
# boundary, fact extraction, freshness, crash-only guards and process capture.
# Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.query.facts as facts_mod
import mtc.query.impact as impact_mod
import mtc.query.output as output_mod
import mtc.query.process_runner as runner_mod
import mtc.query.project as project_mod
import mtc.query.resolve as resolve_mod
import mtc.query.snapshot as snapshot_mod
import mtc.query.symbols as symbols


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
