## Native regression tests for the M5.1 semantic rename engine
## (`mtc rename`, `mtc.rename.v1`): binding identity under shadowing, format
## string interpolation, Unicode context, lexical block ends, capture in both
## directions, collisions, target refusals, exact-plan apply, mode/CRLF/final
## newline preservation, stale and replayed plans, concurrent edits, linked
## targets and deterministic plan ids.
## Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.query.rename as rename_mod
import mtc.semantic.analyzer as analyzer_mod

## Normalized options key the in-process test helpers preview/apply under.
## The value only has to match between preview and apply; the empty roots
## span leaves workspace root discovery at its package default.
const TEST_RENAME_OPTIONS: str = "platform=linux-x86_64;mode=auto;roots="


function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


function remove_temp(root: ref[string.String]) -> void:
    match fs.remove_tree(root.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    root.release()


function write_in(root: str, rel: str, content: str) -> void:
    var path = path_ops.join(root, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("fixture dirs")
    fs.write_text(path.as_str(), content).expect("fixture write")


function read_in(root: str, rel: str) -> string.String:
    var path = path_ops.join(root, rel)
    defer: path.release()
    return fs.read_text(path.as_str()).expect("fixture read")


function make_package(prefix: str, source: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"scorelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(root.as_str(), "src/score.mt", source)
    return root


function inspect_at(
    root: str,
    rel: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
) -> rename_mod.RenamePlan:
    var path = path_ops.join(root, rel)
    defer: path.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    return rename_mod.inspect_file(
        path.as_str(), rel, root, line, column, new_name,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", roots.as_span(),
    )


function apply_at(
    root: str,
    rel: str,
    line: ptr_uint,
    column: ptr_uint,
    new_name: str,
    plan_id: str,
) -> rename_mod.RenameApplyResult:
    var path = path_ops.join(root, rel)
    defer: path.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    return rename_mod.apply_plan(
        path.as_str(), rel, root, line, column, new_name, plan_id,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", roots.as_span(),
    )


## The first diagnostic code of a refused plan.
function plan_code(plan: ref[rename_mod.RenamePlan]) -> string.String:
    let item = plan.diagnostics.get(0) else:
        return string.String.create()
    return string.String.from_str(unsafe: read(item).code.as_str())


## The first diagnostic code of a refused apply.
function apply_code(result: ref[rename_mod.RenameApplyResult]) -> string.String:
    let item = result.diagnostics.get(0) else:
        return string.String.create()
    return string.String.from_str(unsafe: read(item).code.as_str())


## The renamed occurrence lines, in order.
function edit_lines(plan: ref[rename_mod.RenamePlan]) -> vec.Vec[ptr_uint]:
    var lines = vec.Vec[ptr_uint].create()
    var index: ptr_uint = 0
    while index < plan.edits.len():
        let item = plan.edits.get(index) else:
            break
        lines.push(unsafe: read(item).line)
        index += 1
    return lines


function lines_text(lines: vec.Vec[ptr_uint]) -> string.String:
    var text = string.String.create()
    var index: ptr_uint = 0
    while index < lines.len():
        let item = lines.get(index) else:
            break
        if index > 0:
            text.push_byte(44)
        text.append_format(f"#{unsafe: read(item)}")
        index += 1
    return text


function expect_lines(actual: vec.Vec[ptr_uint], expected: str) -> void:
    var text = lines_text(actual)
    defer: text.release()
    var message = string.String.create()
    defer: message.release()
    message.append("renamed occurrence lines: expected ")
    message.append(expected)
    message.append(" got ")
    message.append(text.as_str())
    expect(text.as_str().equal(expected), message.as_str())

const SHADOW_SOURCE: str = "function f(flag: bool) -> int:\n    let x = 1\n    if flag:\n        let x = 2\n        return x\n    return x\n"


@[test]
function test_preview_shadowing_renames_only_one_binding() -> void:
    var root = make_package("mt-rename-shadow-", SHADOW_SOURCE)
    defer: remove_temp(ref_of(root))
    var outer = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: outer.release()
    expect(outer.ok, "outer binding rename must succeed")
    if not outer.ok:
        return
    var outer_lines = edit_lines(ref_of(outer))
    defer: outer_lines.release()
    expect_lines(outer_lines, "2,6")
    expect(outer.target_line == 2 and outer.target_column == 9, "target identity is the outer declaration")
    var inner = inspect_at(root.as_str(), "src/score.mt", 4, 13, "y")
    defer: inner.release()
    expect(inner.ok, "inner binding rename must succeed")
    if not inner.ok:
        return
    var inner_lines = edit_lines(ref_of(inner))
    defer: inner_lines.release()
    expect_lines(inner_lines, "4,5")

const WRITE_SOURCE: str = "function f() -> int:\n    var total = 1\n    total = total + 2\n    return total\n"


@[test]
function test_preview_includes_reads_and_writes() -> void:
    var root = make_package("mt-rename-writes-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "mutable local rename must succeed")
    if not plan.ok:
        return
    var lines = edit_lines(ref_of(plan))
    defer: lines.release()
    expect_lines(lines, "2,3,3,4")

const FSTRING_SOURCE: str = "function h() -> str:\n    let score = 10\n    let text = f\"điểm = #{score} 🍵\"\n    return text\n"


@[test]
function test_preview_renames_format_string_interpolation() -> void:
    var root = make_package("mt-rename-fstring-", FSTRING_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "total")
    defer: plan.release()
    expect(plan.ok, "fstring interpolation rename must succeed")
    if not plan.ok:
        return
    var lines = edit_lines(ref_of(plan))
    defer: lines.release()
    expect_lines(lines, "2,3")
    let plan_id = plan.plan_id.as_str()
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "total", plan_id)
    defer: result.release()
    expect(result.ok, "fstring rename apply must succeed")
    var updated = read_in(root.as_str(), "src/score.mt")
    defer: updated.release()
    expect(
        updated.as_str().equal(
            "function h() -> str:\n    let total = 10\n    let text = f\"điểm = #{total} 🍵\"\n    return text\n",
        ),
        "the bytes after #{} keep their Vietnamese and emoji context",
    )

const MULTILINE_SOURCE: str = "function f(flag: bool) -> int:\n    if flag:\n        let y = 1\n        let sum = (\n            y\n            + 1\n        )\n    let y = 2\n    return y\n"


@[test]
function test_preview_uses_lexical_block_end_for_multiline_statements() -> void:
    var root = make_package("mt-rename-multiline-", MULTILINE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 3, 13, "inner")
    defer: plan.release()
    expect(plan.ok, "inner rename must succeed")
    if not plan.ok:
        return
    var lines = edit_lines(ref_of(plan))
    defer: lines.release()
    expect_lines(lines, "3,5")

const CAPTURE_IN_SOURCE: str = "function f(flag: bool) -> int:\n    let x = 1\n    if flag:\n        let seen = bonus\n        let bonus = 2\n        seen = seen + bonus\n    return x\n"


@[test]
function test_preview_refuses_inward_capture() -> void:
    var root = make_package("mt-rename-capture-in-", CAPTURE_IN_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "bonus")
    defer: plan.release()
    expect(not plan.ok, "renaming over an earlier use of the new name must be refused")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/capture"), "refusal is a capture")

const CAPTURE_OUT_SOURCE: str = "function f(flag: bool) -> int:\n    let x = 1\n    if flag:\n        let bonus = 2\n        print(bonus)\n        print(x)\n    return x\n"


@[test]
function test_preview_refuses_outward_capture() -> void:
    var root = make_package("mt-rename-capture-out-", CAPTURE_OUT_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "bonus")
    defer: plan.release()
    expect(not plan.ok, "renaming a use into an inner binding must be refused")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/capture"), "refusal is a capture")

const SHADOW_OK_SOURCE: str = "function f(flag: bool) -> int:\n    let x = 1\n    if flag:\n        let bonus = 2\n        let seen = bonus\n    return x\n"


@[test]
function test_preview_allows_shadowing_that_captures_nothing() -> void:
    var root = make_package("mt-rename-shadow-ok-", SHADOW_OK_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "bonus")
    defer: plan.release()
    expect(plan.ok, "a fully shadowed new name with no renamed use inside its scope is safe")

const COLLISION_SOURCE: str = "function f(bonus: int) -> int:\n    let x = 1\n    return bonus + x\n"


@[test]
function test_preview_refuses_collision_with_binding_in_scope() -> void:
    var root = make_package("mt-rename-collision-", COLLISION_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "bonus")
    defer: plan.release()
    expect(not plan.ok, "renaming onto an in-scope binding must be refused")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/collision"), "refusal is a collision")

const FOR_SHADOW_SOURCE: str = "function f(parts: span[int]) -> int:\n    let x = 1\n    for x in parts:\n        let seen = x\n    return x\n"


@[test]
function test_preview_refuses_unprovable_loop_shadow() -> void:
    var root = make_package("mt-rename-for-", FOR_SHADOW_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(not plan.ok, "a loop binding shares the name and cannot be proven line by line")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/ambiguous-scope"), "refusal names the ambiguity")


function check_invalid_name(root: str, name: str) -> void:
    var plan = inspect_at(root, "src/score.mt", 2, 9, name)
    defer: plan.release()
    var message = string.String.create()
    defer: message.release()
    message.append("reserved or malformed name must be refused: ")
    message.append(name)
    expect(not plan.ok, message.as_str())
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/invalid-name"), "refusal is an invalid name")


@[test]
function test_preview_refuses_invalid_names_and_non_local_targets() -> void:
    var root = make_package("mt-rename-targets-", COLLISION_SOURCE)
    defer: remove_temp(ref_of(root))
    check_invalid_name(root.as_str(), "let")
    check_invalid_name(root.as_str(), "_")
    check_invalid_name(root.as_str(), "this")
    check_invalid_name(root.as_str(), "a b")
    check_invalid_name(root.as_str(), "1x")
    var parameter = inspect_at(root.as_str(), "src/score.mt", 1, 12, "renamed")
    defer: parameter.release()
    expect(not parameter.ok, "parameters are outside M5.1")
    var function_plan = inspect_at(root.as_str(), "src/score.mt", 1, 10, "renamed")
    defer: function_plan.release()
    expect(not function_plan.ok, "module-level declarations are outside M5.1")
    var same = inspect_at(root.as_str(), "src/score.mt", 2, 9, "x")
    defer: same.release()
    expect(not same.ok, "the same name is refused")
    var same_code = plan_code(ref_of(same))
    defer: same_code.release()
    expect(same_code.as_str().equal("rename/same-name"), "refusal is a same-name")

const MEMBER_SOURCE: str = "struct Point:\n    x: int\n\nfunction f(p: Point, x: int) -> int:\n    print(p.x, x = x)\n    return x\n"


@[test]
function test_preview_refuses_member_and_label_targets() -> void:
    var root = make_package("mt-rename-member-", MEMBER_SOURCE)
    defer: remove_temp(ref_of(root))
    var member = inspect_at(root.as_str(), "src/score.mt", 5, 12, "y")
    defer: member.release()
    expect(not member.ok, "a field name is not a local")
    var member_code = plan_code(ref_of(member))
    defer: member_code.release()
    expect(member_code.as_str().equal("rename/unsupported-target"), "member refusal is unsupported-target")
    var label = inspect_at(root.as_str(), "src/score.mt", 5, 17, "y")
    defer: label.release()
    expect(not label.ok, "a named-argument label is not a variable reference")

const LABEL_SOURCE: str = "function g(x: int) -> int:\n    return x\n\nfunction f(value: int) -> int:\n    let x = 1\n    return g(x = value) + x\n"


@[test]
function test_preview_skips_labels_and_fields_but_renames_real_uses() -> void:
    var root = make_package("mt-rename-label-", LABEL_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 5, 9, "y")
    defer: plan.release()
    expect(plan.ok, "the local itself is renameable")
    if not plan.ok:
        return
    var lines = edit_lines(ref_of(plan))
    defer: lines.release()
    expect_lines(lines, "5,6")
    let plan_id = plan.plan_id.as_str()
    var result = apply_at(root.as_str(), "src/score.mt", 5, 9, "y", plan_id)
    defer: result.release()
    expect(result.ok, "apply must succeed")
    var updated = read_in(root.as_str(), "src/score.mt")
    defer: updated.release()
    expect(
        updated.as_str().contains_substring("return g(x = value) + y\n"),
        "the named-argument label keeps its name",
    )

const CRLF_SOURCE: str = "function f() -> int:\r\n    let value = 1\r\n    return value\r\n"


@[test]
function test_apply_preserves_mode_crlf_and_final_newline() -> void:
    var root = make_package("mt-rename-crlf-", CRLF_SOURCE)
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    fs.set_permissions(path.as_str(), 416).expect("chmod 0640")
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "total")
    defer: plan.release()
    expect(plan.ok, "CRLF preview must succeed")
    if not plan.ok:
        return
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "total", plan_id.as_str())
    defer: result.release()
    expect(result.ok, "CRLF apply must succeed")
    var updated = read_in(root.as_str(), "src/score.mt")
    defer: updated.release()
    expect(
        updated.as_str().equal("function f() -> int:\r\n    let total = 1\r\n    return total\r\n"),
        "CRLF line endings and the final newline are preserved",
    )
    let metadata = fs.metadata(path.as_str()).expect("metadata after apply")
    expect_eq(int<-metadata.mode, 416)

const NO_FINAL_NEWLINE: str = "function f() -> int:\n    let value = 1\n    return value"


@[test]
function test_apply_preserves_missing_final_newline() -> void:
    var root = make_package("mt-rename-nonewline-", NO_FINAL_NEWLINE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "total")
    defer: plan.release()
    expect(plan.ok, "preview without a final newline must succeed")
    if not plan.ok:
        return
    var result = apply_at(
        root.as_str(), "src/score.mt", 2, 9, "total", plan.plan_id.as_str(),
    )
    defer: result.release()
    expect(result.ok, "apply must succeed")
    var updated = read_in(root.as_str(), "src/score.mt")
    defer: updated.release()
    expect(
        updated.as_str().equal("function f() -> int:\n    let total = 1\n    return total"),
        "the missing final newline is not added",
    )


@[test]
function test_apply_refuses_replayed_and_stale_plans() -> void:
    var root = make_package("mt-rename-plans-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "preview must succeed")
    if not plan.ok:
        return
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()
    var malformed = apply_at(root.as_str(), "src/score.mt", 2, 9, "sum", "not-a-plan")
    defer: malformed.release()
    expect(not malformed.ok, "a malformed plan id is refused")
    var malformed_code = apply_code(ref_of(malformed))
    defer: malformed_code.release()
    expect(malformed_code.as_str().equal("rename/invalid-plan"), "refusal is an invalid plan")
    var applied = apply_at(root.as_str(), "src/score.mt", 2, 9, "sum", plan_id.as_str())
    defer: applied.release()
    expect(applied.ok, "the exact plan applies")
    var replayed = apply_at(root.as_str(), "src/score.mt", 2, 9, "sum", plan_id.as_str())
    defer: replayed.release()
    expect(not replayed.ok, "a replayed plan is refused")
    var replayed_code = apply_code(ref_of(replayed))
    defer: replayed_code.release()
    expect(replayed_code.as_str().equal("rename/same-name"), "the replay lands on the new name")

    var fresh = inspect_at(root.as_str(), "src/score.mt", 2, 9, "count")
    defer: fresh.release()
    expect(fresh.ok, "second preview must succeed")
    if not fresh.ok:
        return
    var fresh_id = string.String.from_str(fresh.plan_id.as_str())
    defer: fresh_id.release()
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var current = fs.read_text(path.as_str()).expect("read before stale edit")
    var edited = string.String.create()
    defer: edited.release()
    edited.append(current.as_str())
    edited.append("\n# a later edit\n")
    current.release()
    fs.write_text(path.as_str(), edited.as_str()).expect("external edit")
    var stale = apply_at(root.as_str(), "src/score.mt", 2, 9, "count", fresh_id.as_str())
    defer: stale.release()
    expect(not stale.ok, "a stale plan is refused")
    var stale_code = apply_code(ref_of(stale))
    defer: stale_code.release()
    expect(stale_code.as_str().equal("rename/stale-plan"), "refusal is a stale plan")


@[test]
function test_apply_refuses_a_concurrent_edit_in_the_write_hook() -> void:
    var root = make_package("mt-rename-concurrent-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "preview must succeed")
    if not plan.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    let hook_path = path.as_str()
    let hook_text = "function f() -> int:\n    var total = 99\n    return total\n"
    let edit_hook = proc() -> void:
        match fs.write_text(hook_path, hook_text):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    var hook_roots = vec.Vec[str].create()
    defer: hook_roots.release()
    var result = rename_mod.apply_plan_with_hook(
        path.as_str(), "src/score.mt", root.as_str(), 2, 9, "sum",
        plan.plan_id.as_str(), edit_hook,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", hook_roots.as_span(),
    )
    defer: result.release()
    expect(not result.ok, "a concurrent writer during the hook is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/concurrent-edit"), "refusal is a concurrent edit")
    var current = read_in(root.as_str(), "src/score.mt")
    defer: current.release()
    expect(current.as_str().equal(hook_text), "the other writer's bytes are preserved")


@[test]
function test_apply_refuses_a_hard_linked_target() -> void:
    var root = make_package("mt-rename-linked-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var linked = path_ops.join(root.as_str(), "src/score-link.mt")
    defer: linked.release()
    fs.hardlink(path.as_str(), linked.as_str()).expect("hard link")
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "preview of a multiply linked file still succeeds")
    if not plan.ok:
        return
    var result = apply_at(
        root.as_str(), "src/score.mt", 2, 9, "sum", plan.plan_id.as_str(),
    )
    defer: result.release()
    expect(not result.ok, "a multiply linked target is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/write-failed"), "refusal is a write failure")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(WRITE_SOURCE), "the original bytes are untouched")


@[test]
function test_plan_id_is_deterministic_and_content_bound() -> void:
    var root = make_package("mt-rename-planid-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var first = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: first.release()
    var second = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: second.release()
    expect(first.ok and second.ok, "both previews succeed")
    if not first.ok or not second.ok:
        return
    expect(
        first.plan_id.as_str().equal(second.plan_id.as_str()),
        "the same bytes and options give the same plan id",
    )
    var other_name = inspect_at(root.as_str(), "src/score.mt", 2, 9, "count")
    defer: other_name.release()
    expect(other_name.ok, "the other-name preview succeeds")
    if not other_name.ok:
        return
    expect(
        not first.plan_id.as_str().equal(other_name.plan_id.as_str()),
        "a different new name gives a different plan id",
    )


@[test]
function test_preview_is_read_only() -> void:
    var root = make_package("mt-rename-readonly-", SHADOW_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok, "preview succeeds")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(SHADOW_SOURCE), "preview never writes")

const GUARDED_SOURCE: str = "function f(opt: Option[int], x: int) -> int:\n    let x = opt else:\n        return x\n    return x\n"


@[test]
function test_preview_refuses_guarded_let_else() -> void:
    var root = make_package("mt-rename-guarded-", GUARDED_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "renamed")
    defer: plan.release()
    expect(not plan.ok, "a guarded binding is refused: the else body shares its line range")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/ambiguous-scope"), "refusal names the ambiguity")

const INLINE_IF_SOURCE: str = "function f(c: bool) -> int:\n    let x = if c: 1 else: 2\n    return x\n"


@[test]
function test_preview_allows_inline_if_initializer_without_extra_occurrence() -> void:
    var root = make_package("mt-rename-inline-if-", INLINE_IF_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "choice")
    defer: plan.release()
    expect(plan.ok, "an inline if/else initializer that never names the binding is safe")

const INLINE_IF_SELF_SOURCE: str = "function f(c: bool, x: int) -> int:\n    let x = if c: x else: 0\n    return x\n"


@[test]
function test_preview_refuses_initializer_that_names_the_binding() -> void:
    var root = make_package("mt-rename-inline-self-", INLINE_IF_SELF_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "renamed")
    defer: plan.release()
    expect(not plan.ok, "an initializer occurrence is indistinguishable from the binding")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/ambiguous-scope"), "refusal names the ambiguity")

const BLOCK_IF_SOURCE: str = "function f(c: bool, x: int) -> int:\n    let x = if c:\n        x\n    else:\n        0\n    return x\n"


@[test]
function test_preview_refuses_block_opening_initializer() -> void:
    var root = make_package("mt-rename-block-if-", BLOCK_IF_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "renamed")
    defer: plan.release()
    expect(not plan.ok, "a block-opening initializer has no provable statement span")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/ambiguous-scope"), "refusal names the ambiguity")

## M5.1.1 semantic-rename regressions.
##
## The reviewed build renamed the label of a multiline named call
## (`g(\n x = x,\n)` -> `y = y`), silently retargeting the argument from the
## first parameter to the second and changing the program result 32 -> 13
## while validation still reported success.  These tests pin the corrected
## classification, scope extents, plan identity and independent validation.

const MULTILINE_CALL_LAST_SOURCE: str = "function main() -> int:\n    let x = 3\n    return g(\n        x = x,\n    )\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"
const MULTILINE_CALL_LAST_AFTER: str = "function main() -> int:\n    let y = 3\n    return g(\n        x = y,\n    )\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"
const MULTILINE_CALL_FIRST_SOURCE: str = "function g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n\nfunction main() -> int:\n    let x = 3\n    return g(\n        x = x,\n    )\n"
const MULTILINE_CALL_FIRST_AFTER: str = "function g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n\nfunction main() -> int:\n    let y = 3\n    return g(\n        x = y,\n    )\n"


## Byte offset of a 1-based line/column in LF source.
function test_line_offset(source: str, line: ptr_uint, col: ptr_uint) -> ptr_uint:
    var off: ptr_uint = 0
    var current: ptr_uint = 1
    while current < line:
        if source.byte_at(off) == 10:
            current += 1
        off += 1
    return off + (col - 1)


@[test]
function test_multiline_named_label_is_preserved() -> void:
    var root = make_package("mt-rename-label-", MULTILINE_CALL_LAST_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok, "the multiline call previews a local rename")
    expect(plan.edits.len() == 2, "only the declaration and value reference are edited")
    if not plan.ok:
        return
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "y", plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "the supported rename applies")
    var after = read_in(root.as_str(), "src/score.mt")
    defer: after.release()
    expect(
        after.as_str().equal(MULTILINE_CALL_LAST_AFTER),
        "the argument label stays x and only the local value becomes y",
    )


@[test]
function test_multiline_label_cursor_refuses_value_matches_declaration() -> void:
    var root = make_package("mt-rename-cursor-", MULTILINE_CALL_LAST_SOURCE)
    defer: remove_temp(ref_of(root))
    var label = inspect_at(root.as_str(), "src/score.mt", 4, 9, "y")
    defer: label.release()
    expect(not label.ok, "clicking the named-argument label is not a local binding")
    var label_code = plan_code(ref_of(label))
    defer: label_code.release()
    expect(
        label_code.as_str().equal("rename/unsupported-target"),
        "the label cursor refuses as an unsupported target",
    )
    var decl = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: decl.release()
    var value = inspect_at(root.as_str(), "src/score.mt", 4, 13, "y")
    defer: value.release()
    expect(decl.ok and value.ok, "declaration and value cursors both resolve the local")
    if not decl.ok or not value.ok:
        return
    expect(
        value.plan_id.as_str().equal(decl.plan_id.as_str()),
        "the value cursor proposes the same plan as the declaration",
    )
    expect(value.edits.len() == decl.edits.len(), "the same edit set is proposed")


@[test]
function test_helper_first_multiline_call_has_no_false_collision() -> void:
    var root = make_package("mt-rename-order-", MULTILINE_CALL_FIRST_SOURCE)
    defer: remove_temp(ref_of(root))
    var label = inspect_at(root.as_str(), "src/score.mt", 7, 9, "y")
    defer: label.release()
    expect(not label.ok, "the helper-first label cursor is not a renameable local")
    var label_code = plan_code(ref_of(label))
    defer: label_code.release()
    expect(
        label_code.as_str().equal("rename/unsupported-target"),
        "the label is unsupported, not a false collision",
    )
    var plan = inspect_at(root.as_str(), "src/score.mt", 5, 9, "y")
    defer: plan.release()
    expect(plan.ok, "g defined before main does not falsely collide with g's parameter")
    expect(plan.edits.len() == 2, "declaration and value reference are edited")
    if not plan.ok:
        return
    var result = apply_at(root.as_str(), "src/score.mt", 5, 9, "y", plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "the helper-first rename applies")
    var after = read_in(root.as_str(), "src/score.mt")
    defer: after.release()
    expect(
        after.as_str().equal(MULTILINE_CALL_FIRST_AFTER),
        "helper-first label preserved and local value renamed",
    )


@[test]
function test_apply_refuses_options_context_mismatch() -> void:
    var root = make_package("mt-rename-ctx-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "preview under the default context succeeds")
    if not plan.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var result = rename_mod.apply_plan(
        path.as_str(), "src/score.mt", root.as_str(), 2, 9, "sum",
        plan.plan_id.as_str(),
        "platform=linux-x86_64;mode=locked;roots=",
        resolver.Platform.linux, "auto", roots.as_span(),
    )
    defer: result.release()
    expect(not result.ok, "a preview id cannot be applied under different options")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "the context mismatch is a stale plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(WRITE_SOURCE), "a stale apply leaves the bytes unchanged")

const DEP_TOOLS_V1: str = "public function add(a: int) -> int:\n    return a + 1\n"
const DEP_TOOLS_V2: str = "public function add(a: int, b: int = 3) -> int:\n    return a + b\n"
const DEP_SCORE_SOURCE: str = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"


@[test]
function test_dependency_signature_change_invalidates_plan() -> void:
    var root = make_package("mt-rename-dep-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with the one-parameter dependency succeeds")
    if not before.ok:
        return
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V2)
    var applied = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", before.plan_id.as_str())
    defer: applied.release()
    expect(not applied.ok, "the old plan is refused after the dependency signature changes")
    var code = apply_code(ref_of(applied))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "dependency staleness is reported as a stale plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "the stale apply does not write score.mt")
    var after = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: after.release()
    expect(after.ok, "a fresh preview against the changed dependency succeeds")
    expect(
        not after.plan_id.as_str().equal(before.plan_id.as_str()),
        "the dependency signature snapshot is bound into the plan id",
    )


@[test]
function test_dependency_changes_inside_apply_hook() -> void:
    var root = make_package("mt-rename-dep-hook-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with the one-parameter dependency succeeds")
    if not before.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var dep_path = path_ops.join(root.as_str(), "src/tools.mt")
    defer: dep_path.release()
    let hook_dep_path = dep_path.as_str()
    let hook_dep_text = DEP_TOOLS_V2
    let change_dep = proc() -> void:
        match fs.write_text(hook_dep_path, hook_dep_text):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    var hook_roots = vec.Vec[str].create()
    defer: hook_roots.release()
    var result = rename_mod.apply_plan_with_hook(
        path.as_str(), "src/score.mt", root.as_str(), 4, 9, "sum",
        before.plan_id.as_str(), change_dep,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", hook_roots.as_span(),
    )
    defer: result.release()
    var dep_after = read_in(root.as_str(), "src/tools.mt")
    defer: dep_after.release()
    expect(
        dep_after.as_str().equal(DEP_TOOLS_V2),
        "the hook actually changed the dependency on disk",
    )
    expect(not result.ok, "a dependency change inside the apply hook is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "dependency drift is reported as a stale plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "the stale apply does not write score.mt")
    expect(
        dep_after.as_str().equal(DEP_TOOLS_V2),
        "the external dependency change is preserved",
    )


@[test]
function test_apply_target_drift_before_accept_preserves_external_bytes() -> void:
    var root = make_package("mt-rename-accept-target-", WRITE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "preview must succeed")
    if not plan.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var marker = path_ops.join(root.as_str(), "hook-ran.txt")
    defer: marker.release()
    let hook_path = path.as_str()
    let marker_path = marker.as_str()
    let outside = "function f() -> int:\n    var sum = 77\n    return sum\n"
    let mutate = proc() -> void:
        match fs.write_text(marker_path, "ran"):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        match fs.write_text(hook_path, outside):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    var hook_roots = vec.Vec[str].create()
    defer: hook_roots.release()
    let noop = proc() -> void:
        return
    var result = rename_mod.apply_plan_with_hooks(
        path.as_str(), "src/score.mt", root.as_str(), 2, 9, "sum",
        plan.plan_id.as_str(),
        noop,
        mutate,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", hook_roots.as_span(),
    )
    defer: result.release()
    expect(fs.exists(marker.as_str()), "before_accept hook executed")
    expect(not result.ok, "target drift before acceptance is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/concurrent-edit"), "target drift is concurrent-edit")
    var current = read_in(root.as_str(), "src/score.mt")
    defer: current.release()
    expect(current.as_str().equal(outside), "external target bytes are preserved")


@[test]
function test_apply_dependency_only_drift_before_accept_restores_original() -> void:
    var root = make_package("mt-rename-accept-dep-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with the one-parameter dependency succeeds")
    if not before.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var dep_path = path_ops.join(root.as_str(), "src/tools.mt")
    defer: dep_path.release()
    var marker = path_ops.join(root.as_str(), "hook-ran.txt")
    defer: marker.release()
    let hook_dep_path = dep_path.as_str()
    let marker_path = marker.as_str()
    let hook_dep_text = DEP_TOOLS_V2
    let mutate_dep = proc() -> void:
        match fs.write_text(marker_path, "ran"):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        match fs.write_text(hook_dep_path, hook_dep_text):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    var hook_roots = vec.Vec[str].create()
    defer: hook_roots.release()
    let noop = proc() -> void:
        return
    var result = rename_mod.apply_plan_with_hooks(
        path.as_str(), "src/score.mt", root.as_str(), 4, 9, "sum",
        before.plan_id.as_str(),
        noop,
        mutate_dep,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", hook_roots.as_span(),
    )
    defer: result.release()
    expect(fs.exists(marker.as_str()), "before_accept hook executed")
    expect(not result.ok, "dependency-only drift before acceptance is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "dependency drift is stale-plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "original target bytes are restored")
    var dep_after = read_in(root.as_str(), "src/tools.mt")
    defer: dep_after.release()
    expect(dep_after.as_str().equal(DEP_TOOLS_V2), "dependency drift is preserved")


@[test]
function test_apply_simultaneous_drift_before_accept_preserves_external_target() -> void:
    var root = make_package("mt-rename-accept-both-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with the one-parameter dependency succeeds")
    if not before.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var dep_path = path_ops.join(root.as_str(), "src/tools.mt")
    defer: dep_path.release()
    var marker = path_ops.join(root.as_str(), "hook-ran.txt")
    defer: marker.release()
    let hook_path = path.as_str()
    let hook_dep_path = dep_path.as_str()
    let marker_path = marker.as_str()
    let external_target = "import tools as t\n\nfunction main() -> int:\n    let sum = 999\n    return sum\n"
    let hook_dep_text = DEP_TOOLS_V2
    let mutate_both = proc() -> void:
        match fs.write_text(marker_path, "ran"):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        match fs.write_text(hook_path, external_target):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        match fs.write_text(hook_dep_path, hook_dep_text):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    var hook_roots = vec.Vec[str].create()
    defer: hook_roots.release()
    let noop = proc() -> void:
        return
    var result = rename_mod.apply_plan_with_hooks(
        path.as_str(), "src/score.mt", root.as_str(), 4, 9, "sum",
        before.plan_id.as_str(),
        noop,
        mutate_both,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", hook_roots.as_span(),
    )
    defer: result.release()
    expect(fs.exists(marker.as_str()), "before_accept hook executed")
    expect(not result.ok, "simultaneous drift before acceptance is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(code.as_str().equal("rename/concurrent-edit"), "target drift wins over dependency drift")
    var current = read_in(root.as_str(), "src/score.mt")
    defer: current.release()
    expect(current.as_str().equal(external_target), "external target bytes are preserved")
    var dep_after = read_in(root.as_str(), "src/tools.mt")
    defer: dep_after.release()
    expect(dep_after.as_str().equal(DEP_TOOLS_V2), "external dependency bytes are preserved")


@[test]
function test_dependency_body_same_length_change_invalidates_plan() -> void:
    var root = make_package("mt-rename-dep-body-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    var dep_v1_body2 = string.String.from_str("public function add(a: int) -> int:\n    return a + 2\n")
    defer: dep_v1_body2.release()
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with dependency succeeds")
    if not before.ok:
        return
    write_in(root.as_str(), "src/tools.mt", dep_v1_body2.as_str())
    var applied = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", before.plan_id.as_str())
    defer: applied.release()
    expect(not applied.ok, "same-length dependency body change is refused")
    var code = apply_code(ref_of(applied))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "body drift is a stale plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "target bytes preserved on body drift")


@[test]
function test_dependency_removal_invalidates_plan() -> void:
    var root = make_package("mt-rename-dep-rm-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with dependency succeeds")
    if not before.ok:
        return
    var dep_path = path_ops.join(root.as_str(), "src/tools.mt")
    defer: dep_path.release()
    match fs.remove(dep_path.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var err = failure.error
            err.release()
    var applied = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", before.plan_id.as_str())
    defer: applied.release()
    expect(not applied.ok, "removed dependency invalidates the plan")
    var code = apply_code(ref_of(applied))
    defer: code.release()
    expect(code.as_str().equal("rename/incomplete-graph"), "removal makes dependency graph incomplete")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "target bytes preserved on dependency removal")


@[test]
function test_dependency_invalid_source_invalidates_plan() -> void:
    var root = make_package("mt-rename-dep-bad-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with dependency succeeds")
    if not before.ok:
        return
    write_in(root.as_str(), "src/tools.mt", "public function add(a: int ->\n")
    var applied = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", before.plan_id.as_str())
    defer: applied.release()
    expect(not applied.ok, "invalid dependency source invalidates the plan")
    var code = apply_code(ref_of(applied))
    defer: code.release()
    expect(code.as_str().equal("rename/malformed-dependency"), "invalid dependency is a malformed dependency refusal")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "target bytes preserved on invalid dependency")


@[test]
function test_dependency_change_then_fresh_repreview_applies() -> void:
    var root = make_package("mt-rename-dep-repreview-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with dependency succeeds")
    if not before.ok:
        return
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V2)
    var stale = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", before.plan_id.as_str())
    defer: stale.release()
    expect(not stale.ok, "stale apply is refused")
    var fresh = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: fresh.release()
    expect(fresh.ok, "fresh re-preview succeeds")
    if not fresh.ok:
        return
    var applied = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", fresh.plan_id.as_str())
    defer: applied.release()
    expect(applied.ok, "fresh plan applies after dependency change")
    var updated = read_in(root.as_str(), "src/score.mt")
    defer: updated.release()
    expect(updated.as_str().contains_substring("let sum = t.add(1)"), "fresh apply renamed the target")


@[test]
function test_transitive_dependency_change_invalidates_plan() -> void:
    var root = make_package(
        "mt-rename-dep-trans-",
        "import mid as m\n\nfunction main() -> int:\n    let total = m.add(1)\n    return total\n",
    )
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "src/mid.mt", "import leaf as l\n\npublic function add(a: int) -> int:\n    return l.bump(a)\n"
    )
    write_in(root.as_str(), "src/leaf.mt", "public function bump(a: int) -> int:\n    return a + 1\n")
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with transitive dependency succeeds")
    if not before.ok:
        return
    write_in(root.as_str(), "src/leaf.mt", "public function bump(a: int) -> int:\n    return a + 2\n")
    var applied = apply_at(root.as_str(), "src/score.mt", 4, 9, "sum", before.plan_id.as_str())
    defer: applied.release()
    expect(not applied.ok, "transitive dependency change is refused")
    var code = apply_code(ref_of(applied))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "transitive drift is a stale plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().contains_substring("let total = m.add(1)"), "target preserved on transitive drift")


@[test]
function test_simultaneous_target_and_dependency_edit_is_refused() -> void:
    var root = make_package("mt-rename-both-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/tools.mt", DEP_TOOLS_V1)
    var before = inspect_at(root.as_str(), "src/score.mt", 4, 9, "sum")
    defer: before.release()
    expect(before.ok, "preview with dependency succeeds")
    if not before.ok:
        return
    var path = path_ops.join(root.as_str(), "src/score.mt")
    defer: path.release()
    var dep_path = path_ops.join(root.as_str(), "src/tools.mt")
    defer: dep_path.release()
    let hook_target_path = path.as_str()
    let hook_dep_path = dep_path.as_str()
    let hook_dep_text = DEP_TOOLS_V2
    let hook_target_text = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(99)\n    return total\n"
    let mutate_both = proc() -> void:
        match fs.write_text(hook_dep_path, hook_dep_text):
            Result.success:
                pass
            Result.failure as failure:
                var err = failure.error
                err.release()
        match fs.write_text(hook_target_path, hook_target_text):
            Result.success:
                pass
            Result.failure as failure:
                var err = failure.error
                err.release()
    var hook_roots = vec.Vec[str].create()
    defer: hook_roots.release()
    var result = rename_mod.apply_plan_with_hook(
        path.as_str(), "src/score.mt", root.as_str(), 4, 9, "sum",
        before.plan_id.as_str(), mutate_both,
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", hook_roots.as_span(),
    )
    defer: result.release()
    expect(not result.ok, "simultaneous target+dependency edit is refused")
    var code = apply_code(ref_of(result))
    defer: code.release()
    expect(
        code.as_str().equal("rename/concurrent-edit") or code.as_str().equal("rename/stale-plan"),
        "simultaneous edit is refused",
    )
    var score_after = read_in(root.as_str(), "src/score.mt")
    defer: score_after.release()
    var dep_after = read_in(root.as_str(), "src/tools.mt")
    defer: dep_after.release()
    expect(score_after.as_str().equal(hook_target_text), "external target change preserved")
    expect(dep_after.as_str().equal(DEP_TOOLS_V2), "external dependency change preserved")


@[test]
function test_standalone_source_rename_applies() -> void:
    var root = make_temp("mt-rename-standalone-")
    defer: remove_temp(ref_of(root))
    var source = string.String.from_str("function main() -> int:\n    let total = 1\n    return total\n")
    defer: source.release()
    write_in(root.as_str(), "score.mt", source.as_str())
    var plan = inspect_at(root.as_str(), "score.mt", 2, 9, "sum")
    defer: plan.release()
    expect(plan.ok, "standalone preview succeeds")
    if not plan.ok:
        return
    var applied = apply_at(root.as_str(), "score.mt", 2, 9, "sum", plan.plan_id.as_str())
    defer: applied.release()
    expect(applied.ok, "standalone apply succeeds")
    var updated = read_in(root.as_str(), "score.mt")
    defer: updated.release()
    expect(updated.as_str().contains_substring("let sum = 1"), "standalone rename applied")


@[test]
function test_unresolved_import_refuses_incomplete_graph() -> void:
    var root = make_temp("mt-rename-unresolved-")
    defer: remove_temp(ref_of(root))
    let source = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
    write_in(root.as_str(), "score.mt", source)
    var path = path_ops.join(root.as_str(), "score.mt")
    defer: path.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var plan = rename_mod.inspect_file(
        path.as_str(), "score.mt", root.as_str(), 4, 9, "sum",
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", roots.as_span(),
    )
    defer: plan.release()
    expect(not plan.ok, "unresolved import dependency graph is not proven")
    var code = plan_code(ref_of(plan))
    defer: code.release()
    expect(code.as_str().equal("rename/incomplete-graph"), "unresolved import is incomplete graph")
    var applied = rename_mod.apply_plan(
        path.as_str(), "score.mt", root.as_str(), 4, 9, "sum", "0000000000000000000000000000000000000000000000000000000000000000",
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", roots.as_span(),
    )
    defer: applied.release()
    expect(not applied.ok, "apply must not succeed when graph is incomplete")
    var unchanged = read_in(root.as_str(), "score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(source), "target unchanged on incomplete graph")


@[test]
function test_include_root_dependency_change_invalidates_plan() -> void:
    var root = make_package("mt-rename-iroot-", DEP_SCORE_SOURCE)
    defer: remove_temp(ref_of(root))
    var dep_root = make_temp("mt-rename-iroot-dep-")
    defer: remove_temp(ref_of(dep_root))
    write_in(dep_root.as_str(), "tools.mt", DEP_TOOLS_V1)
    var dep_dir = path_ops.join(dep_root.as_str(), ".")
    defer: dep_dir.release()
    var roots = vec.Vec[str].create()
    defer: roots.release()
    roots.push(dep_root.as_str())
    var score_path = path_ops.join(root.as_str(), "src/score.mt")
    defer: score_path.release()
    var before = rename_mod.inspect_file(
        score_path.as_str(), "src/score.mt", root.as_str(), 4, 9, "sum",
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", roots.as_span(),
    )
    defer: before.release()
    expect(before.ok, "preview with -I dependency succeeds")
    if not before.ok:
        return
    write_in(dep_root.as_str(), "tools.mt", DEP_TOOLS_V2)
    var applied = rename_mod.apply_plan(
        score_path.as_str(), "src/score.mt", root.as_str(), 4, 9, "sum", before.plan_id.as_str(),
        TEST_RENAME_OPTIONS, resolver.Platform.linux, "auto", roots.as_span(),
    )
    defer: applied.release()
    expect(not applied.ok, "-I dependency change is refused")
    var code = apply_code(ref_of(applied))
    defer: code.release()
    expect(code.as_str().equal("rename/stale-plan"), "-I dependency drift is a stale plan")
    var unchanged = read_in(root.as_str(), "src/score.mt")
    defer: unchanged.release()
    expect(unchanged.as_str().equal(DEP_SCORE_SOURCE), "target preserved on -I dependency drift")


@[test]
function test_wrong_label_edit_is_rejected_by_role_gate() -> void:
    var root = make_package("mt-rename-gate-", MULTILINE_CALL_LAST_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok and plan.edits.len() == 2, "the correct plan edits declaration and value only")
    if not plan.ok:
        return
    var correct_candidate = rename_mod.apply_edits(plan.source.as_str(), plan.edits.as_span(), plan.new_name.as_str())
    defer: correct_candidate.release()
    expect(
        rename_mod.candidate_semantics_preserved(plan.source.as_str(), correct_candidate.as_str()),
        "engine-produced edits preserve argument labels and members",
    )
    var label_off = test_line_offset(plan.source.as_str(), 4, 9)
    var label_edit = rename_mod.RenameEdit(
        start_byte = label_off,
        end_byte = label_off + 1,
        line = 4,
        column = 9,
    )
    var wrong_candidate = rename_mod.apply_edits(
        plan.source.as_str(), array[rename_mod.RenameEdit, 1](label_edit).as_span(), "y"
    )
    defer: wrong_candidate.release()
    expect(
        not rename_mod.candidate_semantics_preserved(plan.source.as_str(), wrong_candidate.as_str()),
        "an edit renaming the call label is rejected even though y = y still type-checks",
    )

## M5.1.2 interpolated-expression regressions.
##
## The M5.1.1 role map walked only outer lexer tokens and skipped fstring
## literals, so a named-argument label or member name inside `#{...}` defaulted
## to an ordinary reference and was renamed: `g(x = x)` -> `g(y = y)` (32 -> 13)
## and `p.x` -> `p.y` (4 3 -> 9 3), every run exiting zero with validation
## "ok".  These pin interpolation-aware role classification, the independent
## before/after semantic gate, and the exact applied source.

const INTERP_LABEL_SOURCE: str = "function main() -> str:\n    let x = 3\n    let text = f\"#{g(x = x)}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"
const INTERP_LABEL_AFTER: str = "function main() -> str:\n    let y = 3\n    let text = f\"#{g(x = y)}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"


@[test]
function test_interpolated_named_argument_label_is_preserved() -> void:
    var root = make_package("mt-rename-interp-label-", INTERP_LABEL_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok, "an interpolated named call previews a local rename")
    expect(plan.edits.len() == 2, "only the declaration and the value reference are edited")
    if not plan.ok:
        return
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "y", plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "the interpolated rename applies")
    var after = read_in(root.as_str(), "src/score.mt")
    defer: after.release()
    expect(
        after.as_str().equal(INTERP_LABEL_AFTER),
        "the interpolated argument label stays x and only the local value becomes y",
    )

const INTERP_UNICODE_SOURCE: str = "function main() -> str:\n    let x = 3\n    let text = f\"Điểm 🍵 #{g(x = x)} / #{x}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"
const INTERP_UNICODE_AFTER: str = "function main() -> str:\n    let y = 3\n    let text = f\"Điểm 🍵 #{g(x = y)} / #{y}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"


@[test]
function test_interpolated_unicode_and_two_expressions_are_preserved() -> void:
    var root = make_package("mt-rename-interp-unicode-", INTERP_UNICODE_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok, "a Unicode fstring with two interpolations previews a rename")
    expect(plan.edits.len() == 3, "declaration, call value and second interpolation are edited")
    if not plan.ok:
        return
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "y", plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "the Unicode interpolated rename applies")
    var after = read_in(root.as_str(), "src/score.mt")
    defer: after.release()
    expect(
        after.as_str().equal(INTERP_UNICODE_AFTER),
        "UTF-8 before the references and the second interpolation survive, label preserved",
    )

const INTERP_FIELD_SOURCE: str = "function main() -> str:\n    let x = 3\n    let p = Point(x = 4, y = 9)\n    let text = f\"#{p.x} #{x}\"\n    return text\n\nstruct Point:\n    x: int\n    y: int\n"
const INTERP_FIELD_AFTER: str = "function main() -> str:\n    let y = 3\n    let p = Point(x = 4, y = 9)\n    let text = f\"#{p.x} #{y}\"\n    return text\n\nstruct Point:\n    x: int\n    y: int\n"


@[test]
function test_interpolated_member_name_is_preserved() -> void:
    var root = make_package("mt-rename-interp-field-", INTERP_FIELD_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok, "an interpolated member/local pair previews a rename")
    expect(plan.edits.len() == 2, "only the declaration and the ordinary local use are edited")
    if not plan.ok:
        return
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "y", plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "the field/local rename applies")
    var after = read_in(root.as_str(), "src/score.mt")
    defer: after.release()
    expect(
        after.as_str().equal(INTERP_FIELD_AFTER),
        "the member p.x and constructor labels are preserved; only the local x becomes y",
    )

const INTERP_NESTED_SOURCE: str = "function main() -> str:\n    let x = 3\n    let text = f\"#{g(x = g(x = x))}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"
const INTERP_NESTED_AFTER: str = "function main() -> str:\n    let y = 3\n    let text = f\"#{g(x = g(x = y))}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"


@[test]
function test_interpolated_nested_call_labels_are_preserved() -> void:
    var root = make_package("mt-rename-interp-nested-", INTERP_NESTED_SOURCE)
    defer: remove_temp(ref_of(root))
    var plan = inspect_at(root.as_str(), "src/score.mt", 2, 9, "y")
    defer: plan.release()
    expect(plan.ok, "nested interpolated calls preview a local rename")
    expect(plan.edits.len() == 2, "declaration and innermost value only; both labels preserved")
    if not plan.ok:
        return
    var result = apply_at(root.as_str(), "src/score.mt", 2, 9, "y", plan.plan_id.as_str())
    defer: result.release()
    expect(result.ok, "the nested interpolated rename applies")
    var after = read_in(root.as_str(), "src/score.mt")
    defer: after.release()
    expect(
        after.as_str().equal(INTERP_NESTED_AFTER),
        "outer and inner argument labels stay x; only the innermost value becomes y",
    )

const WRONG_LABEL_CANDIDATE: str = "function main() -> str:\n    let y = 3\n    let text = f\"#{g(y = y)}\"\n    return text\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n"
const WRONG_FIELD_CANDIDATE: str = "function main() -> str:\n    let y = 3\n    let p = Point(x = 4, y = 9)\n    let text = f\"#{p.y} #{y}\"\n    return text\n\nstruct Point:\n    x: int\n    y: int\n"


@[test]
function test_independent_semantic_gate_rejects_retargeted_candidates() -> void:
    expect(
        not rename_mod.candidate_semantics_preserved(INTERP_LABEL_SOURCE, WRONG_LABEL_CANDIDATE),
        "an injected g(y = y) candidate that retargets the argument label is refused",
    )
    expect(
        rename_mod.candidate_semantics_preserved(INTERP_LABEL_SOURCE, INTERP_LABEL_AFTER),
        "the correct g(x = y) candidate preserves argument labels",
    )
    expect(
        not rename_mod.candidate_semantics_preserved(INTERP_FIELD_SOURCE, WRONG_FIELD_CANDIDATE),
        "an injected p.y candidate that retargets the resolved field is refused",
    )
    expect(
        rename_mod.candidate_semantics_preserved(INTERP_FIELD_SOURCE, INTERP_FIELD_AFTER),
        "the correct p.x / local-y candidate preserves member names",
    )


function make_diag(line: ptr_uint, column: ptr_uint, severity: str, code: str) -> analyzer_mod.SemanticDiagnostic:
    return analyzer_mod.SemanticDiagnostic(
        line = line,
        column = column,
        length = 1,
        severity = severity,
        code = code,
        message = "demo",
    )


function stable_diag_case(
    diag_col: ptr_uint,
    after_col: ptr_uint,
    old_len: ptr_uint,
    new_len: ptr_uint,
) -> bool:
    let left = rename_mod.RenameEdit(start_byte = 2, end_byte = 2 + old_len, line = 1, column = 3)
    let right = rename_mod.RenameEdit(start_byte = 10, end_byte = 10 + old_len, line = 1, column = 11)
    var before = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: before.release()
    var after = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: after.release()
    before.push(make_diag(1, diag_col, "error", "demo"))
    after.push(make_diag(1, after_col, "error", "demo"))
    var edits = vec.Vec[rename_mod.RenameEdit].create()
    defer: edits.release()
    edits.push(left)
    edits.push(right)
    return rename_mod.semantic_diagnostics_stable(
        before.as_span(),
        after.as_span(),
        edits.as_span(),
        old_len,
        new_len,
    )


@[test]
function test_semantic_diagnostics_map_exact_columns_across_edits() -> void:
    let max_size: ptr_uint = 0 - 1
    expect(stable_diag_case(max_size - 4, max_size, 3, 5), "exact pointer-width limit")
    expect(not stable_diag_case(max_size - 3, 0, 3, 5), "second shift must not wrap to zero")
    expect(stable_diag_case(max_size, max_size - 4, 5, 3), "pointer-width shrink")
    expect(stable_diag_case(11, 13, 3, 5), "second start shifts by first edit only")
    expect(not stable_diag_case(12, 14, 3, 5), "second interior cannot shift by first edit only")

    # Growing: two 3-byte tokens become 5 bytes at columns 3 and 11.
    expect(stable_diag_case(1, 1, 3, 5), "before first edit stays put")
    expect(stable_diag_case(3, 3, 3, 5), "start of first edit stays put")
    expect(stable_diag_case(6, 8, 3, 5), "exclusive end of first edit shifts by growth")
    expect(stable_diag_case(8, 10, 3, 5), "column between edits maps by first edit growth")
    expect(stable_diag_case(14, 18, 3, 5), "after second edit maps by both growths")
    expect(not stable_diag_case(8, 12, 3, 5), "wrong nonzero shift is rejected")
    expect(not stable_diag_case(8, 9, 3, 5), "off-by-one mapped column is rejected")
    expect(not stable_diag_case(4, 6, 3, 5), "interior position cannot claim shifted column")
    expect(not stable_diag_case(4, 4, 3, 5), "interior position is unprovable even when unchanged")
    expect(not stable_diag_case(8, 8, 3, 5), "stale between-edits column is rejected when it must shift")

    # Shrinking: two 5-byte tokens become 3 bytes.
    expect(stable_diag_case(1, 1, 5, 3), "shrinking: before first edit stays put")
    expect(stable_diag_case(3, 3, 5, 3), "shrinking: start of first edit stays put")
    expect(stable_diag_case(8, 6, 5, 3), "shrinking: exclusive end maps back")
    expect(stable_diag_case(9, 7, 5, 3), "shrinking: between edits maps back")
    expect(stable_diag_case(16, 12, 5, 3), "shrinking: after second edit maps back by both")
    expect(not stable_diag_case(9, 9, 5, 3), "shrinking: stale between-edits column is rejected")
    expect(not stable_diag_case(5, 5, 5, 3), "shrinking: interior is unprovable")

    # Unchanged length: no shift anywhere outside interior.
    expect(stable_diag_case(1, 1, 3, 3), "same-length: before stays")
    expect(stable_diag_case(8, 8, 3, 3), "same-length: between stays")
    expect(stable_diag_case(14, 14, 3, 3), "same-length: after stays")
    expect(not stable_diag_case(4, 4, 3, 3), "same-length: interior still unprovable")

    # Unrelated line is unaffected.
    let line2_edit = rename_mod.RenameEdit(start_byte = 2, end_byte = 5, line = 2, column = 3)
    var before_other = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: before_other.release()
    var after_other = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: after_other.release()
    before_other.push(make_diag(1, 8, "error", "demo"))
    after_other.push(make_diag(1, 8, "error", "demo"))
    var edits_other = vec.Vec[rename_mod.RenameEdit].create()
    defer: edits_other.release()
    edits_other.push(line2_edit)
    expect(
        rename_mod.semantic_diagnostics_stable(
            before_other.as_span(), after_other.as_span(), edits_other.as_span(), 3, 5
        ),
        "edit on a different line does not shift diagnostics",
    )

    # Code/severity changes are rejected even at mapped position.
    var before_code = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: before_code.release()
    var after_code = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: after_code.release()
    before_code.push(make_diag(1, 8, "error", "demo"))
    after_code.push(make_diag(1, 10, "warning", "demo"))
    var edits_code = vec.Vec[rename_mod.RenameEdit].create()
    defer: edits_code.release()
    edits_code.push(rename_mod.RenameEdit(start_byte = 2, end_byte = 5, line = 1, column = 3))
    edits_code.push(rename_mod.RenameEdit(start_byte = 10, end_byte = 13, line = 1, column = 11))
    expect(
        not rename_mod.semantic_diagnostics_stable(
            before_code.as_span(), after_code.as_span(), edits_code.as_span(), 3, 5
        ),
        "severity change is rejected",
    )
    var after_code2 = vec.Vec[analyzer_mod.SemanticDiagnostic].create()
    defer: after_code2.release()
    after_code2.push(make_diag(1, 10, "error", "other"))
    expect(
        not rename_mod.semantic_diagnostics_stable(
            before_code.as_span(), after_code2.as_span(), edits_code.as_span(), 3, 5
        ),
        "code change is rejected",
    )
