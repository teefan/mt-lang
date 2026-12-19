## Native structural guard unit tests.
## Uses real temporary fixtures (no minitest); exits 0 when every test passes.

import std.stdio as io
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec
import std.fmt as fmt
import common as common_mod
import refactor_guard as guard_mod


struct TestRun:
    runs: ptr_uint
    failures: ptr_uint
    messages: vec.Vec[string.String]


struct Fixture:
    root: string.String


function record_failure(run: ref[TestRun], test_name: str, detail: str) -> void:
    run.failures += 1
    var message = string.String.create()
    message.append(test_name)
    message.append(": ")
    message.append(detail)
    run.messages.push(message)


function check_true(run: ref[TestRun], test_name: str, condition: bool, detail: str) -> void:
    if not condition:
        record_failure(run, test_name, detail)


function check_uint(
    run: ref[TestRun],
    test_name: str,
    actual: ptr_uint,
    expected: ptr_uint,
    label: str,
) -> void:
    if actual != expected:
        var detail = string.String.create()
        detail.append(label)
        detail.append(": got ")
        fmt.append_ptr_uint(ref_of(detail), actual)
        detail.append(", expected ")
        fmt.append_ptr_uint(ref_of(detail), expected)
        record_failure(run, test_name, detail.as_str())
        detail.release()


function create_fixture() -> Fixture:
    match fs.create_temporary_directory_in_system_temp("milk-tea-refactor-guard"):
        Result.success as payload:
            return Fixture(root = payload.value)
        Result.failure as failure:
            var failure_error = failure.error
            failure_error.release()
            return Fixture(root = string.String.create())


function remove_fixture(fixture: ref[Fixture]) -> void:
    match fs.remove_tree(fixture.root.as_str()):
        Result.failure as failure:
            var failure_error = failure.error
            failure_error.release()
        Result.success:
            pass
    fixture.root.release()


function fixture_write(
    run: ref[TestRun],
    test_name: str,
    root: str,
    relative: str,
    content: str,
) -> bool:
    var path = path_ops.join(root, relative)
    let directory = path_ops.dirname(path.as_str())
    var ok = true
    if not fs.is_directory(directory):
        match fs.create_directories(directory):
            Result.failure as failure:
                var failure_error = failure.error
                failure_error.release()
                ok = false
            Result.success:
                pass
    if ok:
        match fs.write_text(path.as_str(), content):
            Result.failure as failure:
                var failure_error = failure.error
                failure_error.release()
                ok = false
            Result.success:
                pass
    if not ok:
        record_failure(run, test_name, "cannot write fixture file")
    path.release()
    return ok


function make_guard(root: str, window: ptr_uint) -> guard_mod.Guard:
    var baseline_path = path_ops.join(root, "baseline.json")
    let guard = guard_mod.create_guard(root, baseline_path.as_str(), window, 0)
    baseline_path.release()
    return guard


function vec_has_owned(values: vec.Vec[string.String], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).as_str().equal(needle):
            return true
        index += 1
    return false


function vec_has_substring_owned(values: vec.Vec[string.String], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).as_str().contains_substring(needle):
            return true
        index += 1
    return false


function vec_has_prefix_owned(values: vec.Vec[string.String], prefix: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).as_str().starts_with(prefix):
            return true
        index += 1
    return false


function vec_has_both_substrings_owned(
    values: vec.Vec[string.String],
    first: str,
    second: str,
) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        let text_value = unsafe: read(item).as_str()
        if text_value.contains_substring(first) and text_value.contains_substring(second):
            return true
        index += 1
    return false


function compare_owned_strings_local(left: ptr[string.String], right: ptr[string.String]) -> int:
    unsafe:
        return read(left).as_str().compare(read(right).as_str())


function violations_have_name(violations: vec.Vec[guard_mod.Violation], name: str) -> bool:
    var index: ptr_uint = 0
    while index < violations.len():
        let item = violations.get(index) else:
            break
        if unsafe: read(item).name.equal(name):
            return true
        index += 1
    return false


function violations_have_expected(violations: vec.Vec[guard_mod.Violation], expected: str) -> bool:
    var index: ptr_uint = 0
    while index < violations.len():
        let item = violations.get(index) else:
            break
        if unsafe: read(item).expected.equal(expected):
            return true
        index += 1
    return false


function declarations_have_name(declarations: vec.Vec[guard_mod.Declaration], name: str) -> bool:
    var index: ptr_uint = 0
    while index < declarations.len():
        let item = declarations.get(index) else:
            break
        if unsafe: read(item).name.equal(name):
            return true
        index += 1
    return false


function test_extracts_module_imports_and_edges(run: ref[TestRun]) -> void:
    let name = "extracts_module_imports_and_edges"
    var fixture = create_fixture()
    let parser_content = <<-MT
        import std.vec as vec
        import mtc.lexer.lexer as lexer

        function parse() -> void:
            pass
    MT
    var ok = true
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/parser.mt", parser_content):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/loader/loader.mt",
        "import mtc.semantic.types as types\nimport mtc.parser.parser as parser\n",
    ):
        ok = false
    if not fixture_write(
        run, name, fixture.root.as_str(), "projects/mtc/src/mtc/lexer/lexer.mt", "function lex() -> void:\n    pass\n"
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/semantic/types.mt",
        "function kind() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let report = guard.layer_report()
        check_true(run, name, vec_has_owned(report.edges, "parser -> lexer"), "missing parser -> lexer edge")
        check_true(run, name, vec_has_owned(report.edges, "loader -> semantic"), "missing loader -> semantic edge")
        check_true(run, name, vec_has_owned(report.edges, "loader -> parser"), "missing loader -> parser edge")
        check_uint(run, name, report.violations.len(), 0, "layer violations")
    remove_fixture(ref_of(fixture))


function test_flags_upward_layer_edge(run: ref[TestRun]) -> void:
    let name = "flags_upward_layer_edge"
    var fixture = create_fixture()
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/lexer/lexer.mt",
        "import mtc.lowering.lowering as lowering\n",
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/lowering/lowering.mt",
        "function lower() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let report = guard.layer_report()
        check_uint(run, name, report.violations.len(), 1, "layer violations")
        check_true(
            run,
            name,
            vec_has_substring_owned(report.violations, "upward layer edge lexer -> lowering"),
            "missing upward edge message",
        )
    remove_fixture(ref_of(fixture))


function test_allows_downward_and_same_rank_edges(run: ref[TestRun]) -> void:
    let name = "allows_downward_and_same_rank_edges"
    var fixture = create_fixture()
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/loader/loader.mt",
        "import mtc.semantic.types as types\nimport mtc.loader.cache as cache\n",
    ):
        ok = false
    if not fixture_write(
        run, name, fixture.root.as_str(), "projects/mtc/src/mtc/loader/cache.mt", "function hit() -> void:\n    pass\n"
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/semantic/types.mt",
        "function kind() -> void:\n    pass\n",
    ):
        ok = false
    if not fixture_write(
        run, name, fixture.root.as_str(), "projects/mtc/src/mtc/linter/linter.mt", "import mtc.formatter.tidy as tidy\n"
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/formatter/tidy.mt",
        "import mtc.linter.linter as linter\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let report = guard.layer_report()
        check_uint(run, name, report.violations.len(), 0, "layer violations")
    remove_fixture(ref_of(fixture))


function test_unclassified_module_is_a_violation(run: ref[TestRun]) -> void:
    let name = "unclassified_module_is_a_violation"
    var fixture = create_fixture()
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/new_area/thing.mt",
        "function thing() -> void:\n    pass\n",
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/parser/parser.mt",
        "import mtc.new_area.thing as thing\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let report = guard.layer_report()
        check_true(
            run,
            name,
            vec_has_substring_owned(report.violations, "unclassified import target 'new_area.thing'"),
            "missing unclassified import violation",
        )
    remove_fixture(ref_of(fixture))


function test_naming_rules(run: ref[TestRun]) -> void:
    let name = "naming_rules"
    var fixture = create_fixture()
    let content = <<-MT
        public function BadName() -> void:
            pass

        struct lower_name:
            value: int

        const lower_const: int = 1
    MT
    var ok = true
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/parser.mt", content):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let violations = guard.naming_violations()
        check_true(run, name, violations_have_name(violations, "BadName"), "missing BadName violation")
        check_true(run, name, violations_have_name(violations, "lower_name"), "missing lower_name violation")
        check_true(run, name, violations_have_name(violations, "lower_const"), "missing lower_const violation")
        check_true(
            run,
            name,
            violations_have_expected(violations, "function name snake_case"),
            "missing snake_case expectation",
        )
        check_true(
            run,
            name,
            violations_have_expected(violations, "struct name PascalCase"),
            "missing struct PascalCase expectation",
        )
        check_true(
            run,
            name,
            violations_have_expected(violations, "const name UPPER_SNAKE"),
            "missing const UPPER_SNAKE expectation",
        )
    remove_fixture(ref_of(fixture))


function test_alias_consistency(run: ref[TestRun]) -> void:
    let name = "alias_consistency"
    var fixture = create_fixture()
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/parser/parser.mt",
        "import mtc.semantic.types as types\n",
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/loader/loader.mt",
        "import mtc.semantic.types as types_mod\n",
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/semantic/types.mt",
        "function kind() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let report = guard.alias_report()
        check_true(
            run,
            name,
            vec_has_substring_owned(report.violations, "semantic.types as types (canonical types_mod)"),
            "missing alias canonical violation",
        )
    remove_fixture(ref_of(fixture))


function test_duplicate_import_and_alias_collision(run: ref[TestRun]) -> void:
    let name = "duplicate_import_and_alias_collision"
    var fixture = create_fixture()
    let content = <<-MT
        import mtc.parser.ast as ast
        import mtc.parser.ast as ast
        import mtc.semantic.types as ast
    MT
    var ok = true
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/parser.mt", content):
        ok = false
    if not fixture_write(
        run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/ast.mt", "function node() -> void:\n    pass\n"
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/semantic/types.mt",
        "function kind() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let report = guard.alias_report()
        check_true(
            run,
            name,
            vec_has_substring_owned(report.violations, "duplicate import of parser.ast"),
            "missing duplicate import violation",
        )
        check_true(
            run,
            name,
            vec_has_substring_owned(report.violations, "alias ast used for"),
            "missing alias collision violation",
        )
    remove_fixture(ref_of(fixture))


function test_vocabulary_rules(run: ref[TestRun]) -> void:
    let name = "vocabulary_rules"
    var fixture = create_fixture()
    let content = <<-MT
        function new_thing() -> void:
            pass

        function lookup_thing() -> void:
            pass

        function parse_declaration() -> void:
            pass

        function render_expression() -> void:
            pass

        function create_thing() -> void:
            pass

        function find_thing() -> void:
            pass

        function parse_decl() -> void:
            pass

        function render_expr() -> void:
            pass
    MT
    var ok = true
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/parser.mt", content):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let violations = guard.vocabulary_violations()
        var names = vec.Vec[string.String].create()
        var index: ptr_uint = 0
        while index < violations.len():
            let item = violations.get(index) else:
                break
            let violation = unsafe: read(item)
            names.push(string.String.from_str(violation.name))
            index += 1
        names.sort_by(compare_owned_strings_local)
        check_uint(run, name, names.len(), 4, "vocabulary violation count")
        let expected = array[str, 4](
            "lookup_thing",
            "new_thing",
            "parse_declaration",
            "render_expression",
        )
        var expected_index: ptr_uint = 0
        while expected_index < 4:
            let item = names.get(expected_index) else:
                break
            check_true(
                run,
                name,
                unsafe: read(item).as_str().equal(expected[expected_index]),
                "unexpected vocabulary name",
            )
            expected_index += 1
        var cleanup: ptr_uint = 0
        while cleanup < names.len():
            let item = names.get(cleanup) else:
                break
            unsafe:
                var value = read(item)
                value.release()
            cleanup += 1
        names.release()
    remove_fixture(ref_of(fixture))


function test_dead_export_classification(run: ref[TestRun]) -> void:
    let name = "dead_export_classification"
    var fixture = create_fixture()
    let parser_content = <<-MT
        public function used_elsewhere() -> void:
            pass

        public function dead_export() -> void:
            pass

        public function test_only_export() -> void:
            pass
    MT
    let consumer_content = <<-MT
        import mtc.parser.parser as parser

        function consume() -> void:
            parser.used_elsewhere()
    MT
    let test_content = <<-MT
        @[test]
        function test_dead() -> void:
            test_only_export()
    MT
    var ok = true
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/parser.mt", parser_content):
        ok = false
    if not fixture_write(
        run, name, fixture.root.as_str(), "projects/mtc/src/mtc/semantic/consumer.mt", consumer_content
    ):
        ok = false
    if not fixture_write(run, name, fixture.root.as_str(), "test/mt/parser_test.mt", test_content):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let exports = guard.dead_exports()
        check_true(
            run,
            name,
            declarations_have_name(exports.unused, "dead_export"),
            "missing dead_export in unused",
        )
        check_true(
            run,
            name,
            not declarations_have_name(exports.unused, "used_elsewhere"),
            "used_elsewhere should not be unused",
        )
        check_true(
            run,
            name,
            declarations_have_name(exports.test_only, "test_only_export"),
            "missing test_only_export in test_only",
        )
    remove_fixture(ref_of(fixture))


function test_duplicate_window_detection(run: ref[TestRun]) -> void:
    let name = "duplicate_window_detection"
    var fixture = create_fixture()
    var body = string.String.create()
    var index: ptr_uint = 1
    while index <= 14:
        body.append("    value_")
        fmt.append_ptr_uint(ref_of(body), index)
        body.append("()\n")
        index += 1
    var content_a = string.String.create()
    content_a.append("function alpha() -> void:\n")
    content_a.append(body.as_str())
    var content_b = string.String.create()
    content_b.append("function beta() -> void:\n")
    content_b.append(body.as_str())
    var ok = true
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/a.mt", content_a.as_str()):
        ok = false
    if not fixture_write(run, name, fixture.root.as_str(), "projects/mtc/src/mtc/parser/b.mt", content_b.as_str()):
        ok = false
    content_a.release()
    content_b.release()
    body.release()
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let duplication = guard.duplication_report()
        check_true(run, name, duplication.windows >= 1, "expected at least one duplicated window")
        check_true(run, name, duplication.duplicated_lines > 0, "expected duplicated lines > 0")
        let wide_guard = make_guard(fixture.root.as_str(), 40)
        let wide = wide_guard.duplication_report()
        check_uint(run, name, wide.windows, 0, "windows with window 40")
    remove_fixture(ref_of(fixture))


function test_baseline_round_trip_and_strict_failures(run: ref[TestRun]) -> void:
    let name = "baseline_round_trip_and_strict_failures"
    var fixture = create_fixture()
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/parser/parser.mt",
        "public function dead_export() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let _ = guard.write_baseline()
        let result = guard.check(true, true)
        check_true(run, name, result.ok, "fresh baseline check should pass")
        check_uint(run, name, result.failures.len(), 0, "fresh baseline failures")

        let base_content = <<-MT
            public function dead_export() -> void:
                pass

            public function new_dead_export() -> void:
                pass

        MT
        var updated = string.String.create()
        updated.append(base_content)
        updated.append("# TO")
        updated.append("DO: remove this fixture marker\n")
        let wrote_updated = fixture_write(
            run,
            name,
            fixture.root.as_str(),
            "projects/mtc/src/mtc/parser/parser.mt",
            updated.as_str(),
        )
        updated.release()
        if wrote_updated:
            let next_guard = make_guard(fixture.root.as_str(), 12)
            let next_result = next_guard.check(true, false)
            check_true(run, name, not next_result.ok, "strict check should fail after new dead export")
            check_true(
                run,
                name,
                vec_has_both_substrings_owned(
                    next_result.failures,
                    "dead-export (unused):",
                    "new_dead_export",
                ),
                "missing dead-export (unused) failure for new_dead_export",
            )
            check_true(
                run,
                name,
                vec_has_prefix_owned(next_result.failures, "marker:"),
                "missing marker failure",
            )
    remove_fixture(ref_of(fixture))


function test_ratchet_detects_growth(run: ref[TestRun]) -> void:
    let name = "ratchet_detects_growth"
    var fixture = create_fixture()
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/parser/parser.mt",
        "function parse() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let _ = guard.write_baseline()
        let result = guard.check(false, true)
        check_true(run, name, result.ok, "fresh baseline ratchet check should pass")
        check_uint(run, name, result.failures.len(), 0, "fresh baseline ratchet failures")

        let grown_content = <<-MT
            function parse() -> void:
                pass
                first()
                second()
                third()
        MT
        let grew = fixture_write(
            run,
            name,
            fixture.root.as_str(),
            "projects/mtc/src/mtc/parser/parser.mt",
            grown_content,
        )
        if grew:
            let next_guard = make_guard(fixture.root.as_str(), 12)
            let next_result = next_guard.check(false, true)
            check_true(run, name, not next_result.ok, "ratchet check should fail after growth")
            check_true(
                run,
                name,
                vec_has_prefix_owned(next_result.failures, "ratchet: total code lines"),
                "missing ratchet total code lines failure",
            )
    remove_fixture(ref_of(fixture))


function test_size_metrics_and_test_counts(run: ref[TestRun]) -> void:
    let name = "size_metrics_and_test_counts"
    var fixture = create_fixture()
    var body = string.String.create()
    var index: ptr_uint = 1
    while index <= 20:
        body.append("    step_")
        fmt.append_ptr_uint(ref_of(body), index)
        body.append("()\n")
        index += 1
    var parser_content = string.String.create()
    parser_content.append("function parse() -> void:\n")
    parser_content.append(body.as_str())
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/parser/parser.mt",
        parser_content.as_str(),
    ):
        ok = false
    parser_content.release()
    body.release()
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/test/one_test.mt",
        "function test_one() -> void:\n    pass\n",
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "test/mt/two_test.mt",
        "function test_two() -> void:\n    pass\n",
    ):
        ok = false
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/test/__mt_test_runner_1.mt",
        "function main() -> void:\n    pass\n",
    ):
        ok = false
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let sizes = guard.size_report()
        check_uint(run, name, sizes.files.len(), 1, "size file count")
        let first_item = sizes.longest_functions.get(0)
        if first_item == null:
            check_true(run, name, false, "missing longest function")
        else:
            let first_length = unsafe: read(first_item).length
            check_true(run, name, first_length >= 20, "longest function should be >= 20 lines")
        let counts = guard.test_report()
        check_uint(run, name, counts.projects, 1, "projects test count")
        check_uint(run, name, counts.test_mt, 1, "test_mt count")
    remove_fixture(ref_of(fixture))


function test_multiline_signature_measures_the_whole_function(run: ref[TestRun]) -> void:
    let name = "multiline_signature_measures_the_whole_function"
    var fixture = create_fixture()
    var content = string.String.create()
    content.append("function parse(\n")
    content.append("    first: int,\n")
    content.append("    second: int,\n")
    content.append(") -> void:\n")
    var index: ptr_uint = 1
    while index <= 20:
        content.append("    step_")
        fmt.append_ptr_uint(ref_of(content), index)
        content.append("()\n")
        index += 1
    content.append("function next_one() -> void:\n")
    content.append("    pass\n")
    var ok = true
    if not fixture_write(
        run,
        name,
        fixture.root.as_str(),
        "projects/mtc/src/mtc/parser/parser.mt",
        content.as_str(),
    ):
        ok = false
    content.release()
    if ok:
        let guard = make_guard(fixture.root.as_str(), 12)
        let sizes = guard.size_report()
        var found = false
        var parse_length: ptr_uint = 0
        var index2: ptr_uint = 0
        while index2 < sizes.longest_functions.len():
            let item = sizes.longest_functions.get(index2) else:
                break
            let function_size = unsafe: read(item)
            if function_size.name.equal("parse"):
                found = true
                parse_length = function_size.length
                break
            index2 += 1
        check_true(run, name, found, "parse not found in longest functions")
        if found:
            check_uint(run, name, parse_length, 24, "parse length")
    remove_fixture(ref_of(fixture))


function test_repository_invariants_pass(run: ref[TestRun]) -> void:
    let name = "repository_invariants_pass"
    var root = common_mod.repo_root()
    let guard = guard_mod.create_guard(root.as_str(), "", 12, 0)
    let result = guard.check(false, false)
    check_true(run, name, result.ok, "repository invariants should pass")
    if not result.ok:
        var detail = "repository invariants failed"
        if result.failures.len() > 0:
            let failure_ptr = result.failures.get(0) else:
                record_failure(run, name, "missing failure text")
                root.release()
                return
            detail = unsafe: read(failure_ptr).as_str()
        record_failure(run, name, detail)
    root.release()


public function run(args: span[str]) -> int:
    let _ = args
    var state = TestRun(
        runs = 0,
        failures = 0,
        messages = vec.Vec[string.String].create(),
    )

    state.runs += 1
    test_extracts_module_imports_and_edges(ref_of(state))
    state.runs += 1
    test_flags_upward_layer_edge(ref_of(state))
    state.runs += 1
    test_allows_downward_and_same_rank_edges(ref_of(state))
    state.runs += 1
    test_unclassified_module_is_a_violation(ref_of(state))
    state.runs += 1
    test_naming_rules(ref_of(state))
    state.runs += 1
    test_alias_consistency(ref_of(state))
    state.runs += 1
    test_duplicate_import_and_alias_collision(ref_of(state))
    state.runs += 1
    test_vocabulary_rules(ref_of(state))
    state.runs += 1
    test_dead_export_classification(ref_of(state))
    state.runs += 1
    test_duplicate_window_detection(ref_of(state))
    state.runs += 1
    test_baseline_round_trip_and_strict_failures(ref_of(state))
    state.runs += 1
    test_ratchet_detects_growth(ref_of(state))
    state.runs += 1
    test_size_metrics_and_test_counts(ref_of(state))
    state.runs += 1
    test_multiline_signature_measures_the_whole_function(ref_of(state))
    state.runs += 1
    test_repository_invariants_pass(ref_of(state))

    var message_index: ptr_uint = 0
    while message_index < state.messages.len():
        let item = state.messages.get(message_index) else:
            break
        io.print_err_line(unsafe: read(item).as_str())
        message_index += 1

    var summary = string.String.create()
    summary.append("refactor_guard tests: ")
    fmt.append_ptr_uint(ref_of(summary), state.runs)
    summary.append(" runs, ")
    fmt.append_ptr_uint(ref_of(summary), state.failures)
    summary.append(" failures")
    io.print_line(summary.as_str())
    summary.release()
    if state.failures == 0:
        return 0
    return 1
