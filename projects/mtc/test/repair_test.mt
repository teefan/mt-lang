## Native regression tests for the compiler-verified repair workflow
## (`mtc repair`): exact token edits, validation, refusal codes, stale and
## concurrent edits, locations and safe write preservation.
## Run with: mtc test projects/mtc

import std.crypto as crypto
import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec

import mtc.linter.fix_engine as fix_engine
import mtc.linter.linter as linter_mod
import mtc.loader.path_resolver as resolver
import mtc.query.project as project_mod
import mtc.query.repair as repair_mod
import mtc.query.snapshot as snapshot_mod

const BEFORE_SOURCE: str = "public function score() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points\n"
const EXPECTED_SOURCE: str = "public function score() -> int:\n    # Điểm thưởng 🍵\n    let points = 7\n    return points\n"


struct RepairFixture:
    target: project_mod.Target
    snapshot: snapshot_mod.Snapshot
    inspection: repair_mod.RepairInspection


extending RepairFixture:
    public editable function release() -> void:
        this.inspection.release()
        this.snapshot.release()
        this.target.release()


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


function make_package(prefix: str, score_source: str) -> string.String:
    var root = make_temp(prefix)
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"scorelib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(root.as_str(), "src/score.mt", score_source)
    write_in(
        root.as_str(), "tests/score_test.mt",
        "import score\n\n\n@[test]\nfunction test_score() -> void:\n    expect_eq(score.score(), 7)\n",
    )
    return root


function open_repair(root: str, rel: str) -> RepairFixture:
    var target = project_mod.resolve_target(
        Option[str].some(value = root), span[str](),
        resolver.Platform.linux, true, false, false,
    ).expect("resolve repair target")
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    var inspection = repair_mod.inspect_target(ref_of(target), ref_of(snapshot), rel)
    return RepairFixture(target = target, snapshot = snapshot, inspection = inspection)


function first_plan(fixture: ref[RepairFixture]) -> ptr[repair_mod.RepairPlan]:
    let plan = fixture.inspection.candidates.get(0) else:
        fatal(c"repair test: missing candidate")
    return plan


function first_diag_code(result: ref[repair_mod.RepairApplyResult]) -> str:
    let diag = result.diagnostics.get(0) else:
        return ""
    return unsafe: read(diag).code.as_str()


function diagnostic_code(result: ref[repair_mod.RepairApplyResult]) -> string.String:
    return string.String.from_str(first_diag_code(result))


@[test]
function test_repair_preview_exact_token_target_and_bounded_diff() -> void:
    var root = make_package("mt-repair-preview-", BEFORE_SOURCE)
    defer: remove_temp(ref_of(root))
    var fixture = open_repair(root.as_str(), "src/score.mt")
    defer: fixture.release()
    expect(fixture.inspection.ok, "repair inspection must succeed")
    if not fixture.inspection.ok:
        return
    expect_eq(int<-fixture.inspection.candidates.len(), 1)
    if fixture.inspection.candidates.len() != 1:
        return
    let plan_ptr = first_plan(ref_of(fixture))
    let plan = unsafe: read(plan_ptr)
    expect_eq(plan.rule, "prefer-let")
    expect_eq(plan.applicability, "safe")
    expect_eq(plan.target_name.as_str(), "points")
    expect_eq(plan.module_name.as_str(), "score")
    expect_eq(int<-plan.target_line, 3)
    expect_eq(int<-plan.target_column, 9)
    expect_eq(int<-plan.target_length, 6)
    expect_eq(plan.path_rel.as_str(), "src/score.mt")
    expect_eq(plan.expected.as_str(), "var")
    expect_eq(plan.replacement.as_str(), "let")
    expect(plan.plan_id.as_str().len == 64, "plan id is SHA-256 hex")
    var before_sha = crypto.sha256_to_str(text_ops.as_byte_span(BEFORE_SOURCE))
    defer: before_sha.release()
    expect_eq(plan.original_sha256.as_str(), before_sha.as_str())
    let source = fixture.inspection.source.as_str()
    let var_pos = source.find_substring("var") else:
        expect(false, "var token present")
        return
    expect_eq(int<-plan.start_byte, int<-var_pos)
    expect_eq(int<-plan.end_byte, int<-var_pos + 3)
    expect_eq(
        source.slice(plan.start_byte, plan.end_byte - plan.start_byte), "var",
    )
    expect(plan.diff.as_str().contains_substring("--- a/src/score.mt"))
    expect(plan.diff.as_str().contains_substring("-    var points = 7"))
    expect(plan.diff.as_str().contains_substring("+    let points = 7"))
    expect(plan.diff.as_str().len <= repair_mod.REPAIR_DIFF_LIMIT, "bounded diff")
    expect(not plan.diff_truncated)
    expect(plan.validation.all_ok(), "preview candidate validates")
    expect(plan.validation.performed, "validation performed")
    expect_eq(int<-plan.validation.errors_before, 0)
    expect_eq(int<-plan.validation.errors_after, 0)
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), BEFORE_SOURCE)


@[test]
function test_repair_apply_matches_expected_lint_fix_and_replay() -> void:
    var root = make_package("mt-repair-apply-", BEFORE_SOURCE)
    defer: remove_temp(ref_of(root))
    var score_path = path_ops.join(root.as_str(), "src/score.mt")
    defer: score_path.release()
    fs.set_permissions(score_path.as_str(), 416).expect("0640 mode")
    var fixture = open_repair(root.as_str(), "src/score.mt")
    defer: fixture.release()
    if not fixture.inspection.ok or fixture.inspection.candidates.len() != 1:
        expect(false, "expected one repair candidate")
        return
    let plan_ptr = first_plan(ref_of(fixture))
    let plan = unsafe: read(plan_ptr)
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()
    var old_sha = string.String.from_str(plan.original_sha256.as_str())
    defer: old_sha.release()
    var result = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
    )
    defer: result.release()
    expect(result.ok, "apply succeeds")
    expect_eq(result.status, "applied")
    expect(result.validation.all_ok(), "apply validation passes")
    expect_eq(result.new_sha256.as_str().len == 64, true)
    expect(not result.new_sha256.as_str().equal(old_sha.as_str()))
    var applied = read_in(root.as_str(), "src/score.mt")
    defer: applied.release()
    expect_eq(applied.as_str(), EXPECTED_SOURCE)
    var applied_sha = crypto.sha256_to_str(text_ops.as_byte_span(EXPECTED_SOURCE))
    defer: applied_sha.release()
    expect_eq(result.new_sha256.as_str(), applied_sha.as_str())
    let metadata = fs.metadata(score_path.as_str()).expect("applied metadata")
    expect_eq(int<-metadata.mode, 416)

    # Existing lint --fix on an independent copy produces identical bytes.
    var options = linter_mod.default_lint_options()
    options.max_line_length = 120
    options.respect_config = false
    var fixed = fix_engine.fix_source(BEFORE_SOURCE, "src/score.mt", options)
    defer: fixed.release()
    expect_eq(fixed.as_str(), applied.as_str())

    # Second preview has no proposed changes; replaying the old plan fails.
    var second = open_repair(root.as_str(), "src/score.mt")
    defer: second.release()
    expect(second.inspection.ok, "second preview ok")
    expect_eq(int<-second.inspection.candidates.len(), 0)
    var replay = repair_mod.apply_plan(
        ref_of(second.snapshot), ref_of(second.inspection), plan_id.as_str(),
    )
    defer: replay.release()
    expect(not replay.ok)
    expect_eq(replay.status, "refused")
    var code = diagnostic_code(ref_of(replay))
    defer: code.release()
    expect_eq(code.as_str(), "repair/stale-plan")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), EXPECTED_SOURCE)


@[test]
function test_repair_negative_mutation_reference_shadow_and_two_bindings() -> void:
    var root = make_temp("mt-repair-negative-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"neg\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        root.as_str(), "src/mutated.mt",
        "public function mutated() -> int:\n    var points = 7\n    points += 1\n    return points\n",
    )
    write_in(
        root.as_str(), "src/refalias.mt",
        "function bump(target: ref[int]) -> void:\n    read(target) = 1\n\npublic function refalias() -> int:\n    var points = 7\n    let alias = ref_of(points)\n    bump(alias)\n    return points\n",
    )
    write_in(
        root.as_str(), "src/refparam.mt",
        "function bump(target: ref[int]) -> void:\n    read(target) = 1\n\npublic function refparam() -> int:\n    var points = 7\n    bump(points)\n    return points\n",
    )
    write_in(
        root.as_str(), "src/spanview.mt",
        "public function spanview() -> int:\n    var arr = array[int, 2](1, 2)\n    var s = span[int]<-arr.as_span()\n    s[0] = 9\n    return arr[0]\n",
    )
    write_in(
        root.as_str(), "src/shadow.mt",
        "public function shadow(flag: bool) -> int:\n    var points = 7\n    if flag:\n        var points = 9\n        return points\n    return points\n",
    )
    write_in(
        root.as_str(), "src/two.mt",
        "public function two(a: int) -> int:\n    var first = a\n    var second = 7\n    return first + second\n",
    )
    var fixture = open_repair(root.as_str(), "src/mutated.mt")
    defer: fixture.release()
    expect(fixture.inspection.ok)
    expect_eq(int<-fixture.inspection.candidates.len(), 0)
    fixture.inspection.release()
    fixture.inspection = repair_mod.inspect_target(
        ref_of(fixture.target), ref_of(fixture.snapshot), "src/refalias.mt",
    )
    expect_eq(int<-fixture.inspection.candidates.len(), 0)
    fixture.inspection.release()
    fixture.inspection = repair_mod.inspect_target(
        ref_of(fixture.target), ref_of(fixture.snapshot), "src/refparam.mt",
    )
    expect_eq(int<-fixture.inspection.candidates.len(), 0)
    fixture.inspection.release()
    fixture.inspection = repair_mod.inspect_target(
        ref_of(fixture.target), ref_of(fixture.snapshot), "src/spanview.mt",
    )
    expect_eq(int<-fixture.inspection.candidates.len(), 0)

    fixture.inspection.release()
    fixture.inspection = repair_mod.inspect_target(
        ref_of(fixture.target), ref_of(fixture.snapshot), "src/shadow.mt",
    )
    expect(fixture.inspection.ok)
    expect_eq(int<-fixture.inspection.candidates.len(), 2)
    let shadow_first = first_plan(ref_of(fixture))
    let shadow_second_ptr = fixture.inspection.candidates.get(1) else:
        fatal(c"missing second candidate")
    let shadow_second = unsafe: read(shadow_second_ptr)
    let shadow_first_plan = unsafe: read(shadow_first)
    expect_eq(int<-shadow_first_plan.target_line, 2)
    expect_eq(int<-shadow_second.target_line, 4)
    var shadow_plan_id = string.String.from_str(shadow_second.plan_id.as_str())
    defer: shadow_plan_id.release()
    var shadow_apply = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), shadow_plan_id.as_str(),
    )
    defer: shadow_apply.release()
    expect(shadow_apply.ok)
    var shadow_text = read_in(root.as_str(), "src/shadow.mt")
    defer: shadow_text.release()
    expect(shadow_text.as_str().contains_substring("    var points = 7\n"))
    expect(shadow_text.as_str().contains_substring("        let points = 9\n"))

    fixture.release()
    fixture = open_repair(root.as_str(), "src/two.mt")
    expect(fixture.inspection.ok)
    expect_eq(int<-fixture.inspection.candidates.len(), 2)
    let two_second_ptr = fixture.inspection.candidates.get(1) else:
        fatal(c"missing two second candidate")
    let two_second = unsafe: read(two_second_ptr)
    var two_plan_id = string.String.from_str(two_second.plan_id.as_str())
    defer: two_plan_id.release()
    var two_apply = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), two_plan_id.as_str(),
    )
    defer: two_apply.release()
    expect(two_apply.ok)
    var two_text = read_in(root.as_str(), "src/two.mt")
    defer: two_text.release()
    expect(two_text.as_str().contains_substring("    var first = a\n"))
    expect(two_text.as_str().contains_substring("    let second = 7\n"))


@[test]
function test_repair_utf8_crlf_no_final_newline_and_dry_run_execution_agree() -> void:
    var root = make_temp("mt-repair-locations-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"loc\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    let unicode_source = "public function uni() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points\n"
    let unicode_expected = "public function uni() -> int:\n    # Điểm thưởng 🍵\n    let points = 7\n    return points\n"
    let crlf_source = "public function crlf() -> int:\r\n    # Điểm thưởng 🍵\r\n    var points = 7\r\n    return points\r\n"
    let crlf_expected = "public function crlf() -> int:\r\n    # Điểm thưởng 🍵\r\n    let points = 7\r\n    return points\r\n"
    let nofinal_source = "public function nofinal() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points"
    let nofinal_expected = "public function nofinal() -> int:\n    # Điểm thưởng 🍵\n    let points = 7\n    return points"
    write_in(root.as_str(), "src/unicode.mt", unicode_source)
    write_in(root.as_str(), "src/crlf.mt", crlf_source)
    write_in(root.as_str(), "src/nofinal.mt", nofinal_source)
    var nofinal_path = path_ops.join(root.as_str(), "src/nofinal.mt")
    defer: nofinal_path.release()
    fs.set_permissions(nofinal_path.as_str(), 416).expect("0640 mode")

    let cases = array[str, 3]("src/unicode.mt", "src/crlf.mt", "src/nofinal.mt")
    let expected = array[str, 3](unicode_expected, crlf_expected, nofinal_expected)
    let sources = array[str, 3](unicode_source, crlf_source, nofinal_source)
    var i: ptr_uint = 0
    while i < 3:
        let rel = cases[i]
        let source = sources[i]
        var fixture = open_repair(root.as_str(), rel)
        expect(fixture.inspection.ok, "location inspection ok")
        expect_eq(int<-fixture.inspection.candidates.len(), 1)
        if fixture.inspection.candidates.len() == 1:
            let plan_ptr = first_plan(ref_of(fixture))
            let plan = unsafe: read(plan_ptr)
            let var_pos = source.find_substring("var") else:
                expect(false, "location var present")
                fixture.release()
                break
            expect_eq(int<-plan.start_byte, int<-var_pos)
            expect_eq(int<-plan.end_byte, int<-var_pos + 3)
            var plan_id = string.String.from_str(plan.plan_id.as_str())
            var result = repair_mod.apply_plan(
                ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
            )
            if fixture.inspection.ok:
                expect(result.ok, "location apply ok")
            var actual = read_in(root.as_str(), rel)
            expect_eq(actual.as_str(), expected[i])
            actual.release()
            result.release()
            plan_id.release()
        fixture.release()
        i += 1
    let metadata = fs.metadata(nofinal_path.as_str()).expect("nofinal metadata")
    expect_eq(int<-metadata.mode, 416)


@[test]
function test_repair_preserves_preexisting_uncommitted_on_disk_edit() -> void:
    var root = make_temp("mt-repair-preexisting-")
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "package.toml",
        "[package]\nname = \"preexisting\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    var edited = string.String.create()
    defer: edited.release()
    edited.append(BEFORE_SOURCE)
    edited.append("# pre-existing unsaved-on-disk edit\n")
    var expected = string.String.create()
    defer: expected.release()
    expected.append(EXPECTED_SOURCE)
    expected.append("# pre-existing unsaved-on-disk edit\n")
    write_in(root.as_str(), "src/score.mt", edited.as_str())
    var fixture = open_repair(root.as_str(), "src/score.mt")
    defer: fixture.release()
    expect(fixture.inspection.ok)
    if fixture.inspection.candidates.len() != 1:
        expect(false, "expected one candidate on edited file")
        return
    let plan_ptr = first_plan(ref_of(fixture))
    let plan = unsafe: read(plan_ptr)
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()
    var result = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
    )
    defer: result.release()
    expect(result.ok, "apply preserves unrelated pre-existing edit")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), expected.as_str())


@[test]
function test_repair_stale_comment_mutation_target_and_preservation() -> void:
    var root = make_package("mt-repair-stale-", BEFORE_SOURCE)
    defer: remove_temp(ref_of(root))
    write_in(
        root.as_str(), "src/other.mt",
        "public function other() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points\n",
    )
    var fixture = open_repair(root.as_str(), "src/score.mt")
    let plan_ptr = first_plan(ref_of(fixture))
    let plan = unsafe: read(plan_ptr)
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()
    fixture.release()

    # Comment-only edit after preview refuses and preserves the comment.
    let comment_source = "public function score() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points\n# new comment\n"
    write_in(root.as_str(), "src/score.mt", comment_source)
    var after_comment = open_repair(root.as_str(), "src/score.mt")
    defer: after_comment.release()
    var comment_apply = repair_mod.apply_plan(
        ref_of(after_comment.snapshot), ref_of(after_comment.inspection), plan_id.as_str(),
    )
    defer: comment_apply.release()
    expect(not comment_apply.ok)
    var comment_code = diagnostic_code(ref_of(comment_apply))
    defer: comment_code.release()
    expect_eq(comment_code.as_str(), "repair/stale-plan")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), comment_source)

    # Adding a mutation removes authorization; stale plan is refused.
    let mutated_source = "public function score() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    points += 1\n    return points\n"
    write_in(root.as_str(), "src/score.mt", mutated_source)
    var after_mutation = open_repair(root.as_str(), "src/score.mt")
    defer: after_mutation.release()
    expect_eq(int<-after_mutation.inspection.candidates.len(), 0)
    var mutation_apply = repair_mod.apply_plan(
        ref_of(after_mutation.snapshot), ref_of(after_mutation.inspection), plan_id.as_str(),
    )
    defer: mutation_apply.release()
    expect(not mutation_apply.ok)
    var mutation_code = diagnostic_code(ref_of(mutation_apply))
    defer: mutation_code.release()
    expect_eq(mutation_code.as_str(), "repair/stale-plan")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), mutated_source)

    # Applying to a different target refuses without modifying it.
    write_in(root.as_str(), "src/score.mt", BEFORE_SOURCE)
    var other_before = read_in(root.as_str(), "src/other.mt")
    defer: other_before.release()
    var other_fixture = open_repair(root.as_str(), "src/other.mt")
    defer: other_fixture.release()
    var target_apply = repair_mod.apply_plan(
        ref_of(other_fixture.snapshot), ref_of(other_fixture.inspection), plan_id.as_str(),
    )
    defer: target_apply.release()
    expect(not target_apply.ok)
    var target_code = diagnostic_code(ref_of(target_apply))
    defer: target_code.release()
    expect_eq(target_code.as_str(), "repair/stale-plan")
    expect_eq(read_in(root.as_str(), "src/other.mt").as_str(), other_before.as_str())

    # Malformed and wrong identifiers are machine-readable refusals.
    var invalid_apply = repair_mod.apply_plan(
        ref_of(other_fixture.snapshot), ref_of(other_fixture.inspection), "not-a-plan",
    )
    defer: invalid_apply.release()
    var invalid_code = diagnostic_code(ref_of(invalid_apply))
    defer: invalid_code.release()
    expect_eq(invalid_code.as_str(), "repair/invalid-plan")
    var wrong_id = string.String.create()
    defer: wrong_id.release()
    var wi: ptr_uint = 0
    while wi < 64:
        wrong_id.push_byte(48)
        wi += 1
    var wrong_apply = repair_mod.apply_plan(
        ref_of(other_fixture.snapshot), ref_of(other_fixture.inspection), wrong_id.as_str(),
    )
    defer: wrong_apply.release()
    var wrong_code = diagnostic_code(ref_of(wrong_apply))
    defer: wrong_code.release()
    expect_eq(wrong_code.as_str(), "repair/stale-plan")
    expect_eq(read_in(root.as_str(), "src/other.mt").as_str(), other_before.as_str())


@[test]
function test_repair_tampered_plan_range_overlap_and_concurrent_edit() -> void:
    var root = make_package("mt-repair-refuse-", BEFORE_SOURCE)
    defer: remove_temp(ref_of(root))
    var fixture = open_repair(root.as_str(), "src/score.mt")
    let plan_ptr = first_plan(ref_of(fixture))
    let plan = unsafe: read(plan_ptr)
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()
    let original_start = plan.start_byte
    let original_end = plan.end_byte

    # Invalid byte range: start >= end.
    unsafe:
        read(plan_ptr).start_byte = original_end
        read(plan_ptr).end_byte = original_start
    var bad_range_apply = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
    )
    defer: bad_range_apply.release()
    expect(not bad_range_apply.ok)
    var bad_range_code = diagnostic_code(ref_of(bad_range_apply))
    defer: bad_range_code.release()
    expect_eq(bad_range_code.as_str(), "repair/invalid-range")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), BEFORE_SOURCE)

    # Expected text mismatch with same length and valid bounds.
    unsafe:
        read(plan_ptr).start_byte = original_start + 4
        read(plan_ptr).end_byte = original_start + 7
    var mismatch_apply = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
    )
    defer: mismatch_apply.release()
    expect(not mismatch_apply.ok)
    var mismatch_code = diagnostic_code(ref_of(mismatch_apply))
    defer: mismatch_code.release()
    expect_eq(mismatch_code.as_str(), "repair/expected-mismatch")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), BEFORE_SOURCE)

    # Tampered scope field changes the recomputed plan identifier.
    unsafe:
        read(plan_ptr).start_byte = original_start
        read(plan_ptr).end_byte = original_end
        read(plan_ptr).scope_key.release()
        read(plan_ptr).scope_key = string.String.from_str("tampered-scope")
    var tampered_apply = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
    )
    defer: tampered_apply.release()
    expect(not tampered_apply.ok)
    var tampered_code = diagnostic_code(ref_of(tampered_apply))
    defer: tampered_code.release()
    expect_eq(tampered_code.as_str(), "repair/plan-mismatch")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), BEFORE_SOURCE)
    fixture.release()

    # Overlapping discovered edit is refused without modifying the file.
    var overlap_root = make_temp("mt-repair-overlap-")
    defer: remove_temp(ref_of(overlap_root))
    write_in(
        overlap_root.as_str(), "package.toml",
        "[package]\nname = \"overlap\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_in(
        overlap_root.as_str(), "src/two.mt",
        "public function two(a: int) -> int:\n    var first = a\n    var second = 7\n    return first + second\n",
    )
    var overlap_fixture = open_repair(overlap_root.as_str(), "src/two.mt")
    defer: overlap_fixture.release()
    if overlap_fixture.inspection.candidates.len() != 2:
        expect(false, "expected two candidates")
        return
    let first_ptr = overlap_fixture.inspection.candidates.get(0) else:
        return
    let second_ptr = overlap_fixture.inspection.candidates.get(1) else:
        return
    let first_plan = unsafe: read(first_ptr)
    var overlap_plan_id = string.String.from_str(first_plan.plan_id.as_str())
    defer: overlap_plan_id.release()
    let second_plan = unsafe: read(second_ptr)
    unsafe:
        read(second_ptr).start_byte = first_plan.start_byte
        read(second_ptr).end_byte = first_plan.end_byte
    var overlap_apply = repair_mod.apply_plan(
        ref_of(overlap_fixture.snapshot), ref_of(overlap_fixture.inspection),
        overlap_plan_id.as_str(),
    )
    defer: overlap_apply.release()
    expect(not overlap_apply.ok)
    var overlap_code = diagnostic_code(ref_of(overlap_apply))
    defer: overlap_code.release()
    expect_eq(overlap_code.as_str(), "repair/overlapping-edits")
    var two_text = read_in(overlap_root.as_str(), "src/two.mt")
    defer: two_text.release()
    expect(two_text.as_str().contains_substring("    var first = a\n"))

    # Concurrent on-disk edit between inspection and apply is never discarded.
    var concurrent_root = make_package("mt-repair-concurrent-", BEFORE_SOURCE)
    defer: remove_temp(ref_of(concurrent_root))
    var concurrent_fixture = open_repair(concurrent_root.as_str(), "src/score.mt")
    defer: concurrent_fixture.release()
    let c_plan_ptr = first_plan(ref_of(concurrent_fixture))
    let c_plan = unsafe: read(c_plan_ptr)
    var c_plan_id = string.String.from_str(c_plan.plan_id.as_str())
    defer: c_plan_id.release()
    let concurrent_source = "public function score() -> int:\n    # Điểm thưởng 🍵\n    var points = 7\n    return points\n# concurrent edit\n"
    write_in(concurrent_root.as_str(), "src/score.mt", concurrent_source)
    var concurrent_apply = repair_mod.apply_plan(
        ref_of(concurrent_fixture.snapshot), ref_of(concurrent_fixture.inspection),
        c_plan_id.as_str(),
    )
    defer: concurrent_apply.release()
    expect(not concurrent_apply.ok)
    var concurrent_code = diagnostic_code(ref_of(concurrent_apply))
    defer: concurrent_code.release()
    expect_eq(concurrent_code.as_str(), "repair/concurrent-edit")
    expect_eq(
        read_in(concurrent_root.as_str(), "src/score.mt").as_str(), concurrent_source,
    )


@[test]
function test_repair_write_failure_and_validation_refusals_preserve_original() -> void:
    var root = make_package("mt-repair-refuse2-", BEFORE_SOURCE)
    defer: remove_temp(ref_of(root))
    var fixture = open_repair(root.as_str(), "src/score.mt")
    defer: fixture.release()
    let plan_ptr = first_plan(ref_of(fixture))
    let plan = unsafe: read(plan_ptr)
    var plan_id = string.String.from_str(plan.plan_id.as_str())
    defer: plan_id.release()

    # Validation refuses syntactically invalid, semantically invalid and
    # unchanged candidates; no file is written by validation.
    let module_ptr = fixture.snapshot.find_module("score") else:
        fatal(c"repair test: missing score module")
    let analysis_ptr = unsafe: read(module_ptr).analysis
    var abs_path = path_ops.join(root.as_str(), "src/score.mt")
    defer: abs_path.release()
    var syntax_bad = repair_mod.validate_candidate_text(
        ref_of(fixture.snapshot), abs_path.as_str(), analysis_ptr,
        3, 9, "public function broken(\n",
    )
    defer: syntax_bad.release()
    expect(syntax_bad.performed)
    expect(not syntax_bad.syntax_ok)
    expect(not syntax_bad.all_ok())
    var semantic_bad = repair_mod.validate_candidate_text(
        ref_of(fixture.snapshot), abs_path.as_str(), analysis_ptr,
        3, 9, "public function score() -> int:\n    # Điểm thưởng 🍵\n    let points: int = \"bad\"\n    return points\n",
    )
    defer: semantic_bad.release()
    expect(semantic_bad.syntax_ok)
    expect(semantic_bad.semantics_checked)
    expect(not semantic_bad.semantics_ok)
    expect(not semantic_bad.all_ok())
    var unchanged = repair_mod.validate_candidate_text(
        ref_of(fixture.snapshot), abs_path.as_str(), analysis_ptr,
        3, 9, BEFORE_SOURCE,
    )
    defer: unchanged.release()
    expect(unchanged.syntax_ok)
    expect(unchanged.semantics_ok)
    expect(not unchanged.target_diagnostic_removed)
    expect(not unchanged.all_ok())
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), BEFORE_SOURCE)

    # Read-only parent directory makes the safe sibling temp write fail.
    var src_dir = path_ops.join(root.as_str(), "src")
    defer: src_dir.release()
    fs.set_permissions(src_dir.as_str(), 365).expect("chmod read-only src")
    var write_result = repair_mod.apply_plan(
        ref_of(fixture.snapshot), ref_of(fixture.inspection), plan_id.as_str(),
    )
    defer: write_result.release()
    fs.set_permissions(src_dir.as_str(), 493).expect("restore src mode")
    expect(not write_result.ok)
    var write_code = diagnostic_code(ref_of(write_result))
    defer: write_code.release()
    expect_eq(write_code.as_str(), "repair/write-failed")
    expect_eq(read_in(root.as_str(), "src/score.mt").as_str(), BEFORE_SOURCE)
