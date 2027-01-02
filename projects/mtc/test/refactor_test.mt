# Native contract tests for M5.3/M5.4/M5.5 multi-file refactorings.
# Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.query.facts as facts_mod
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.refactor_move as move_mod
import mtc.query.refactor_signature as signature_mod
import mtc.query.refactor_transaction as transaction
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


function read_in(root: str, rel: str) -> string.String:
    var path = path_ops.join(root, rel)
    defer: path.release()
    return fs.read_text(path.as_str()).expect("read fixture")


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function release_edit_vec(edits: ref[vec.Vec[transaction.RefactorEdit]]) -> void:
    var index: ptr_uint = 0
    while index < edits.len():
        let item = edits.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    edits.release()


function open_refactor_target(root: ref[string.String]) -> Option[project_mod.Target]:
    match project_mod.resolve_target(
        Option[str].some(value = root.as_str()), span[str](),
        resolver.Platform.linux, true, false, false,
    ):
        Result.failure as failure:
            var error = failure.error
            expect(false, error.as_str())
            error.release()
            return Option[project_mod.Target].none()
        Result.success as success:
            return Option[project_mod.Target].some(value = success.value)


function selected_symbol(
    facts: ref[symbols.FactSet],
    qualified_name: str,
) -> Option[ptr_uint]:
    var resolved = resolve_mod.resolve_symbol(
        ref_of(facts), qualified_name, Option[ptr_uint].none,
    )
    defer: resolved.release()
    match resolved.selected:
        Option.none:
            return Option[ptr_uint].none()
        Option.some as selected:
            return Option[ptr_uint].some(value = selected.value)


function diagnostic_code_present(
    diagnostics: vec.Vec[output_mod.Diagnostic],
    code: str,
) -> bool:
    var index: ptr_uint = 0
    while index < diagnostics.len():
        let item = diagnostics.get(index) else:
            break
        if unsafe: read(item).code.as_str().equal(code):
            return true
        index += 1
    return false


function make_move_fixture(prefix: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"mover\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/inventory.mt",
        "## Whether incoming fits.\npublic function can_add(current: int, incoming: int, limit: int) -> bool:\n    return current + incoming <= limit\n\n\npublic function local_use() -> bool:\n    return can_add(1, 2, 3)\n",
    )
    write_in(
        root.as_str(), "src/inventory/rules.mt",
        "import inventory as inv\n\n\npublic function rules_check() -> bool:\n    return inv.can_add(1, 2, 3)\n",
    )
    write_in(
        root.as_str(), "src/pickup.mt",
        "import inventory as inv\n\n\npublic function pickup() -> bool:\n    return inv.can_add(current = 1, incoming = 2, limit = 3)\n",
    )
    write_in(
        root.as_str(), "src/other/consumer.mt",
        "import inventory\n\n\npublic function consume() -> bool:\n    return inventory.can_add(4, 5, 10)\n",
    )
    return root


@[test]
function test_refactor_move_cross_module_preview_apply() -> void:
    var root = make_move_fixture("mt-refactor-move-")
    defer: remove_temp(ref_of(root))
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "inventory.can_add") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "inventory.rules", "test",
        4096, target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(plan.ok, "move preview succeeds")
    expect(plan.complete, "move preview complete")
    expect_eq(plan.plan_id.as_str().len, 64)
    expect_eq(int<-plan.references_updated, 4)
    expect_eq(int<-plan.files.len(), 4)
    var unchanged = read_in(root.as_str(), "src/inventory.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().contains_substring("public function can_add"), "preview is read-only")
    var result = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "move apply succeeds")
    expect_eq(result.status.as_str(), "applied")
    var source = read_in(root.as_str(), "src/inventory.mt")
    defer: source.release()
    expect(not source.as_str().contains_substring("public function can_add"), "declaration removed")
    expect(source.as_str().contains_substring("import inventory.rules as rules"), "source imports destination")
    expect(source.as_str().contains_substring("return rules.can_add(1, 2, 3)"), "local call rewritten")
    var destination = read_in(root.as_str(), "src/inventory/rules.mt")
    defer: destination.release()
    expect(destination.as_str().contains_substring("## Whether incoming fits."), "doc moved")
    expect(destination.as_str().contains_substring("public function can_add"), "declaration moved")
    expect(destination.as_str().contains_substring("return can_add(1, 2, 3)"), "destination call unqualified")
    expect(not destination.as_str().contains_substring("import inventory as inv"), "old import removed")
    var pickup = read_in(root.as_str(), "src/pickup.mt")
    defer: pickup.release()
    expect(pickup.as_str().contains_substring("import inventory.rules as rules"), "caller import updated")
    expect(not pickup.as_str().contains_substring("import inventory as inv"), "caller old import removed")
    expect(
        pickup.as_str().contains_substring("rules.can_add(current = 1, incoming = 2, limit = 3)"),
        "named arguments preserved",
    )
    var consumer = read_in(root.as_str(), "src/other/consumer.mt")
    defer: consumer.release()
    expect(consumer.as_str().contains_substring("import inventory.rules as rules"), "default import replaced")
    expect(not consumer.as_str().contains_substring("import inventory\n"), "default old import removed")
    var applied = snapshot_mod.open_snapshot(ref_of(target))
    defer: applied.release()
    expect(not applied.has_errors(), "applied package checks cleanly")
    var applied_facts = facts_mod.build_facts(ref_of(applied))
    defer: applied_facts.release()
    expect(selected_symbol(ref_of(applied_facts), "inventory.can_add").is_none(), "old qname removed")
    expect(selected_symbol(ref_of(applied_facts), "inventory.rules.can_add").is_some(), "new qname resolves")
    var replay = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: replay.release()
    expect(not replay.ok, "replayed plan refused")
    expect(
        diagnostic_code_present(replay.diagnostics, "refactor/stale-plan"),
        "replayed plan reports stale-plan",
    )


@[test]
function test_refactor_move_refusals_and_shadow_capture() -> void:
    var root = make_temp("mt-refactor-refuse-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"refuser\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/base.mt",
        "public function can_add(x: int) -> int:\n    return x + 1\n\n\nfunction private_add(x: int) -> int:\n    return x + 2\n",
    )
    write_in(
        root.as_str(), "src/target.mt",
        "import base as b\n\n\npublic function use() -> int:\n    let can_add = 3\n    return b.can_add(can_add)\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let public_index = selected_symbol(ref_of(facts), "base.can_add") else:
        expect(false, "public symbol selected")
        return
    var collision_plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), public_index, "base", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: collision_plan.release()
    expect(not collision_plan.ok, "same module refused")
    expect(diagnostic_code_present(collision_plan.diagnostics, "refactor/same-module"), "same-module code")
    let private_index = selected_symbol(ref_of(facts), "base.private_add") else:
        expect(false, "private symbol selected")
        return
    var private_plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), private_index, "target", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: private_plan.release()
    expect(not private_plan.ok, "private move refused")
    expect(diagnostic_code_present(private_plan.diagnostics, "refactor/visibility"), "visibility code")
    var shadow_plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), public_index, "target", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: shadow_plan.release()
    expect(shadow_plan.ok, "shadowed destination uses self import")
    var shadow_result = transaction.apply_file_plans(
        shadow_plan.files.as_span(), shadow_plan.plan_id.as_str(),
    )
    defer: shadow_result.release()
    expect(shadow_result.ok, "shadow move applied")
    var target_text = read_in(root.as_str(), "src/target.mt")
    defer: target_text.release()
    expect(target_text.as_str().contains_substring("import target as target"), "self import added")
    expect(
        target_text.as_str().contains_substring("return target.can_add(can_add)"),
        "shadowed destination call stays qualified",
    )
    var after = snapshot_mod.open_snapshot(ref_of(target))
    defer: after.release()
    expect(not after.has_errors(), "shadow move checks cleanly")


@[test]
function test_refactor_move_collision_refusal() -> void:
    var root = make_temp("mt-refactor-collide-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"collide\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/source.mt",
        "public function can_add() -> int:\n    return 1\n",
    )
    write_in(
        root.as_str(), "src/destination.mt",
        "public function can_add() -> int:\n    return 2\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "source.can_add") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "destination", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(not plan.ok, "collision refused")
    expect(diagnostic_code_present(plan.diagnostics, "refactor/collision"), "collision code")
    expect_eq(int<-plan.files.len(), 0)
    var renamed = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "missing.module", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: renamed.release()
    expect(not renamed.ok, "unknown module refused")
    expect(diagnostic_code_present(renamed.diagnostics, "refactor/unknown-module"), "unknown-module code")


function make_signature_fixture(prefix: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"sigfixture\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/calc.mt",
        "public function calculate(base: int, extra: int = base) -> int:\n    let total = base + extra\n    if total > 0:\n        let base = 100\n        return base + total\n    return total\n\n\npublic function use() -> int:\n    let positional = calculate(1, 2)\n    let named = calculate(base = 1, extra = 2)\n    return positional + named\n",
    )
    return root


@[test]
function test_refactor_signature_rename_default_and_shadow() -> void:
    var root = make_signature_fixture("mt-refactor-sig-")
    defer: remove_temp(ref_of(root))
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "signature fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "calc.calculate") else:
        expect(false, "symbol selected")
        return
    var renames = vec.Vec[str].create()
    defer: renames.release()
    renames.push("base=value")
    var plan = signature_mod.preview_signature(
        ref_of(snapshot), ref_of(facts), symbol_index,
        renames.as_span(), span[str](), span[str](), "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(plan.ok, "rename preview succeeds")
    expect_eq(int<-plan.call_sites_updated, 1)
    expect_eq(int<-plan.changes.len(), 1)
    let diff = plan.files.get(0) else:
        expect(false, "file plan")
        return
    let diff_text = unsafe: read(diff).diff.as_str()
    expect(
        diff_text.contains_substring("public function calculate(value: int, extra: int = value)"), "declaration renamed"
    )
    expect(diff_text.contains_substring("let total = value + extra"), "body reference rewritten")
    expect(diff_text.contains_substring("let base = 100"), "shadow declaration preserved")
    expect(diff_text.contains_substring("return base + total"), "shadow reference preserved")
    expect(diff_text.contains_substring("calculate(value = 1, extra = 2)"), "named label rewritten")
    expect(diff_text.contains_substring("calculate(1, 2)"), "positional call unchanged")
    var result = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "signature apply succeeds")
    var text = read_in(root.as_str(), "src/calc.mt")
    defer: text.release()
    expect(
        text.as_str().contains_substring("public function calculate(value: int, extra: int = value)"),
        "applied declaration",
    )
    expect(text.as_str().contains_substring("let base = 100"), "applied shadow")
    var after = snapshot_mod.open_snapshot(ref_of(target))
    defer: after.release()
    expect(not after.has_errors(), "applied signature checks cleanly")


@[test]
function test_refactor_signature_add_parameter_set_default_and_method() -> void:
    var root = make_temp("mt-refactor-sig2-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"sigmethod\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/calc.mt",
        "public struct Calc:\n    base: int\n\n\nextending Calc:\n    public function total(x: int) -> int:\n        return this.base + x\n\n\npublic function use(calc: Calc) -> int:\n    return calc.total(x = 4)\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "calc.Calc.total") else:
        expect(false, "method symbol selected")
        return
    var renames = vec.Vec[str].create()
    defer: renames.release()
    renames.push("x=delta")
    var adds = vec.Vec[str].create()
    defer: adds.release()
    adds.push("bonus: int = 1")
    var defaults = vec.Vec[str].create()
    defer: defaults.release()
    defaults.push("x=5")
    var plan = signature_mod.preview_signature(
        ref_of(snapshot), ref_of(facts), symbol_index,
        renames.as_span(), adds.as_span(), defaults.as_span(), "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(plan.ok, "method signature preview succeeds")
    expect_eq(int<-plan.call_sites_updated, 1)
    expect_eq(int<-plan.changes.len(), 3)
    var result = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "method signature apply succeeds")
    var text = read_in(root.as_str(), "src/calc.mt")
    defer: text.release()
    expect(
        text.as_str().contains_substring("public function total(delta: int = 5, bonus: int = 1) -> int:"),
        "method signature updated",
    )
    expect(text.as_str().contains_substring("return this.base + delta"), "method body updated")
    expect(text.as_str().contains_substring("calc.total(delta = 4)"), "method call label updated")
    var after = snapshot_mod.open_snapshot(ref_of(target))
    defer: after.release()
    expect(not after.has_errors(), "method signature candidate checks cleanly")
    var no_op = signature_mod.preview_signature(
        ref_of(snapshot), ref_of(facts), symbol_index,
        span[str](), span[str](), span[str](), "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: no_op.release()
    expect(no_op.ok, "no-op preview succeeds")
    expect_eq(int<-no_op.files.len(), 0)
    expect_eq(no_op.plan_id.as_str().len, 64)


@[test]
function test_refactor_transaction_conflict_stale_and_rollback() -> void:
    var root = make_temp("mt-refactor-tx-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "a.mt", "alpha\n")
    write_in(root.as_str(), "sub/b.mt", "beta\n")
    var path_a = path_ops.join(root.as_str(), "a.mt")
    defer: path_a.release()
    var path_b = path_ops.join(root.as_str(), "sub/b.mt")
    defer: path_b.release()
    var path_sub = path_ops.join(root.as_str(), "sub")
    defer: path_sub.release()
    var bad_edits = vec.Vec[transaction.RefactorEdit].create()
    defer: release_edit_vec(ref_of(bad_edits))
    bad_edits.push(transaction.make_edit(0, 3, "ALP", 1, 1))
    bad_edits.push(transaction.make_edit(2, 5, "PHA", 1, 3))
    match transaction.make_file_plan(
        path_a.as_str(), "a.mt", "alpha\n", bad_edits.as_span(), 4096,
    ):
        Result.failure as failure:
            var error = failure.error
            expect(error.as_str().contains_substring("overlap"), "overlapping edits rejected")
            error.release()
        Result.success as success:
            var leaked = success.value
            leaked.release()
            expect(false, "overlapping edits must fail")
    var edits_a = vec.Vec[transaction.RefactorEdit].create()
    defer: release_edit_vec(ref_of(edits_a))
    edits_a.push(transaction.make_edit(0, 5, "ALPHA", 1, 1))
    var edits_b = vec.Vec[transaction.RefactorEdit].create()
    defer: release_edit_vec(ref_of(edits_b))
    edits_b.push(transaction.make_edit(0, 4, "BETA", 1, 1))
    var plan_a_opt = transaction.make_file_plan(
        path_a.as_str(), "a.mt", "alpha\n", edits_a.as_span(), 4096,
    ) else as first_error:
        defer: first_error.release()
        expect(false, "plan a")
        return
    var plan_b_opt = transaction.make_file_plan(
        path_b.as_str(), "sub/b.mt", "beta\n", edits_b.as_span(), 4096,
    ) else as second_error:
        defer: second_error.release()
        expect(false, "plan b")
        return
    var files = vec.Vec[transaction.RefactorFilePlan].create()
    defer:
        var files_release_index: ptr_uint = 0
        while files_release_index < files.len():
            let item = files.get(files_release_index) else:
                break
            unsafe: read(item).release()
            files_release_index += 1
        files.release()
    files.push(plan_a_opt)
    files.push(plan_b_opt)
    fs.write_text(path_a.as_str(), "other\n").expect("simulate external edit")
    var stale = transaction.apply_file_plans(files.as_span(), "stale")
    defer: stale.release()
    expect(not stale.ok, "stale plan refused")
    expect(diagnostic_code_present(stale.diagnostics, "refactor/concurrent-edit"), "concurrent-edit code")
    var untouched_b = read_in(root.as_str(), "sub/b.mt")
    defer: untouched_b.release()
    expect_eq(untouched_b.as_str(), "beta\n")
    fs.write_text(path_a.as_str(), "alpha\n").expect("restore a")
    var fresh_a_opt = transaction.make_file_plan(
        path_a.as_str(), "a.mt", "alpha\n", edits_a.as_span(), 4096,
    ) else as third_error:
        defer: third_error.release()
        expect(false, "fresh plan a")
        return
    var fresh_b_opt = transaction.make_file_plan(
        path_b.as_str(), "sub/b.mt", "beta\n", edits_b.as_span(), 4096,
    ) else as fourth_error:
        defer: fourth_error.release()
        expect(false, "fresh plan b")
        return
    var fresh = vec.Vec[transaction.RefactorFilePlan].create()
    defer:
        var fresh_release_index: ptr_uint = 0
        while fresh_release_index < fresh.len():
            let item = fresh.get(fresh_release_index) else:
                break
            unsafe: read(item).release()
            fresh_release_index += 1
        fresh.release()
    fresh.push(fresh_a_opt)
    fresh.push(fresh_b_opt)
    fs.set_permissions(path_sub.as_str(), 365).expect("chmod read-only dir")
    var failed = transaction.apply_file_plans(fresh.as_span(), "rollback")
    let restored = fs.set_permissions(path_sub.as_str(), 493)
    restored.expect("chmod writable dir")
    defer: failed.release()
    expect(not failed.ok, "write failure refused")
    expect(diagnostic_code_present(failed.diagnostics, "refactor/write-failed"), "write-failed code")
    var restored_a = read_in(root.as_str(), "a.mt")
    defer: restored_a.release()
    expect_eq(restored_a.as_str(), "alpha\n")
    var restored_b = read_in(root.as_str(), "sub/b.mt")
    defer: restored_b.release()
    expect_eq(restored_b.as_str(), "beta\n")


@[test]
function test_refactor_move_rewrites_moved_body_dependencies_and_multiline_signature() -> void:
    var root = make_temp("mt-refactor-move-deps-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"movedeps\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/source.mt",
        "import std.vec as vec\n\n"
        "public const LIMIT: int = 3\n\n"
        "public struct Item:\n"
        "    value: int\n\n"
        "public function helper(x: int) -> int:\n"
        "    return x + LIMIT\n\n"
        "## Builds item totals.\n"
        "public function build(\n"
        "    count: int,\n"
        ") -> int:\n"
        "    var local = vec.Vec[Item].create()\n"
        "    local.push(Item(value = helper(count)))\n"
        "    return count + LIMIT\n",
    )
    write_in(
        root.as_str(), "src/vec.mt",
        "public const SHADOW: int = 1\n",
    )
    write_in(
        root.as_str(), "src/destination.mt",
        "import vec as vec\n\n"
        "public const BASE: int = 0\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "dependency move fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "source.build") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "destination", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    if not plan.ok:
        if plan.diagnostics.len() > 0:
            let first = plan.diagnostics.get(0) else:
                expect(false, "dependency move preview failed")
                return
            expect(false, unsafe: read(first).message.as_str())
        expect(false, "dependency move preview failed")
        return
    expect(plan.ok, "dependency move preview succeeds")
    expect(plan.complete, "dependency move preview complete")
    var result = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "dependency move apply succeeds")
    var source = read_in(root.as_str(), "src/source.mt")
    defer: source.release()
    expect(not source.as_str().contains_substring("public function build"), "moved declaration removed")
    var destination = read_in(root.as_str(), "src/destination.mt")
    defer: destination.release()
    expect(destination.as_str().contains_substring("import source as source"), "source module imported")
    expect(
        destination.as_str().contains_substring("import std.vec as vec_refactor"),
        "conflicting vec alias renamed",
    )
    expect(
        destination.as_str().contains_substring(
            "public function build(\n    count: int,\n) -> int:\n"
            "    var local = vec_refactor.Vec[source.Item].create()\n"
            "    local.push(source.Item(value = source.helper(count)))\n"
            "    return count + source.LIMIT\n",
        ),
        destination.as_str(),
    )
    var applied = snapshot_mod.open_snapshot(ref_of(target))
    defer: applied.release()
    expect(not applied.has_errors(), "dependency move checks cleanly")


@[test]
function test_refactor_move_handles_non_ascii_lines_during_import_cleanup() -> void:
    var root = make_temp("mt-refactor-move-utf8-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"moveutf8\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/source.mt",
        "public function moved() -> int:\n"
        "    return 1\n",
    )
    write_in(
        root.as_str(), "src/target.mt",
        "public const BASE: int = 0\n",
    )
    write_in(
        root.as_str(), "src/caller.mt",
        "import source as source\n\n"
        "public function use() -> int:\n"
        "    var m = \"\"\n"
        "    m = \"Đợi\"\n"
        "    if m.len > 0:\n"
        "        return source.moved()\n"
        "    return 0\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "utf8 move fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "source.moved") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "target", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(plan.ok, "utf8 move preview succeeds")
    var result = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "utf8 move apply succeeds")
    var caller = read_in(root.as_str(), "src/caller.mt")
    defer: caller.release()
    expect(caller.as_str().contains_substring("m = \"Đợi\""), "non-ASCII source preserved")
    expect(caller.as_str().contains_substring("target.moved()"), "call rewritten")
    expect(not caller.as_str().contains_substring("import source as source"), "old import removed")
    var applied = snapshot_mod.open_snapshot(ref_of(target))
    defer: applied.release()
    expect(not applied.has_errors(), "utf8 move checks cleanly")


@[test]
function test_refactor_move_refuses_private_source_dependencies() -> void:
    var root = make_temp("mt-refactor-move-private-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"moveprivate\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/source.mt",
        "function hidden() -> int:\n"
        "    return 1\n\n\n"
        "public function exposed() -> int:\n"
        "    return hidden()\n",
    )
    write_in(
        root.as_str(), "src/target.mt",
        "public const BASE: int = 0\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "private dependency fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "source.exposed") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "target", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(not plan.ok, "private dependency refused")
    expect(
        diagnostic_code_present(plan.diagnostics, "refactor/unsupported-reference"),
        "private dependency reports unsupported-reference",
    )


@[test]
function test_refactor_move_refuses_private_method_source_dependencies() -> void:
    var root = make_temp("mt-refactor-move-private-method-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"moveprivmethod\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/source.mt",
        "public struct Counter:\n"
        "    value: int\n\n\n"
        "extending Counter:\n"
        "    function bump() -> int:\n"
        "        return this.value + 1\n\n\n"
        "public function measure(counter: ref[Counter]) -> int:\n"
        "    return counter.bump()\n",
    )
    write_in(
        root.as_str(), "src/target.mt",
        "public const BASE: int = 0\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "private method dependency fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "source.measure") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "target", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(not plan.ok, "private method dependency refused")
    expect(
        diagnostic_code_present(plan.diagnostics, "refactor/unsupported-reference"),
        "private method dependency reports unsupported-reference",
    )


@[test]
function test_refactor_move_import_alias_avoids_moved_parameter_shadowing() -> void:
    var root = make_temp("mt-refactor-move-alias-shadow-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"movealiasshadow\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/source.mt",
        "public struct Item:\n"
        "    value: int\n\n\n"
        "extending Item:\n"
        "    public editable function get() -> int:\n"
        "        return this.value\n\n\n"
        "public function wrap(source: ref[Item]) -> Item:\n"
        "    return Item(value = source.get())\n",
    )
    write_in(
        root.as_str(), "src/target.mt",
        "public const BASE: int = 0\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "alias shadow fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "source.wrap") else:
        expect(false, "symbol selected")
        return
    var plan = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "target", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    if not plan.ok:
        if plan.diagnostics.len() > 0:
            let first = plan.diagnostics.get(0) else:
                expect(false, "alias shadow move preview failed")
                return
            expect(false, unsafe: read(first).message.as_str())
        expect(false, "alias shadow move preview failed")
        return
    expect(plan.ok, "alias shadow move preview succeeds")
    var result = transaction.apply_file_plans(plan.files.as_span(), plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "alias shadow move apply succeeds")
    var destination = read_in(root.as_str(), "src/target.mt")
    defer: destination.release()
    expect(
        destination.as_str().contains_substring("import source as source_refactor"),
        destination.as_str(),
    )
    expect(
        destination.as_str().contains_substring(
            "public function wrap(source: ref[source_refactor.Item]) -> source_refactor.Item:\n"
            "    return source_refactor.Item(value = source.get())\n",
        ),
        destination.as_str(),
    )
    var applied = snapshot_mod.open_snapshot(ref_of(target))
    defer: applied.release()
    expect(not applied.has_errors(), "alias shadow move checks cleanly")


@[test]
function test_refactor_signature_and_move_refuse_uncertain_callbacks() -> void:
    var root = make_temp("mt-refactor-uncertain-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"uncertain\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/entry.mt",
        "public function target(value: int) -> int:\n"
        "    return value\n\n\n"
        "function invoke(cb: fn(value: int) -> int, x: int) -> int:\n"
        "    return cb(x)\n\n\n"
        "public function use(x: int) -> int:\n"
        "    return invoke(target, x)\n",
    )
    write_in(
        root.as_str(), "src/dest.mt",
        "public function placeholder() -> int:\n    return 0\n",
    )
    let target_opt = open_refactor_target(ref_of(root))
    var target = target_opt else:
        expect(false, "target resolved")
        return
    defer: target.release()
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    defer: snapshot.release()
    expect(not snapshot.has_errors(), "uncertain fixture checks cleanly")
    var facts = facts_mod.build_facts(ref_of(snapshot))
    defer: facts.release()
    let symbol_index = selected_symbol(ref_of(facts), "entry.target") else:
        expect(false, "target selected")
        return
    var renames = vec.Vec[str].create()
    defer: renames.release()
    renames.push("value=item")
    var plan = signature_mod.preview_signature(
        ref_of(snapshot), ref_of(facts), symbol_index,
        renames.as_span(), span[str](), span[str](), "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: plan.release()
    expect(not plan.ok, "possible callback call refuses signature rewrite")
    expect(diagnostic_code_present(plan.diagnostics, "refactor/unsupported-reference"), "signature uncertain code")
    expect_eq(int<-plan.files.len(), 0)
    var moved = move_mod.preview_move(
        ref_of(snapshot), ref_of(facts), symbol_index, "dest", "test", 4096,
        target.package_root.as_str(), target.platform, "auto", target.roots_span(),
    )
    defer: moved.release()
    expect(not moved.ok, "possible callback call refuses move")
    expect(diagnostic_code_present(moved.diagnostics, "refactor/unsupported-reference"), "move uncertain code")
    expect_eq(int<-moved.files.len(), 0)
