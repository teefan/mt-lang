## Tests for the linter auto-fix engine (`mtc lint --fix`) and the
## `.mt-lint.yml` configuration parser.
## Run with: mtc test projects/mtc

import std.str
import std.string as string
import std.vec as vec

import mtc.linter.config as lint_config
import mtc.linter.fix_engine as fix_engine
import mtc.linter.linter as linter
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.semantic.analyzer as analyzer


## Run the fix engine over `source` with no select/ignore filters.
function fix_all(source: str) -> string.String:
    var options = linter.default_lint_options()
    options.max_line_length = 120
    options.respect_config = false
    return fix_engine.fix_source(source, "test.mt", options)


function expect_fixed(source: str, expected: str) -> void:
    var fixed = fix_all(source)
    defer: fixed.release()
    expect_eq(fixed.as_str(), expected)

# =============================================================================
#  prefer-let
# =============================================================================


@[test]
function test_fix_prefer_let() -> void:
    let source = <<-SRC
        function demo(a: int) -> int:
            var x = a
            return x
    SRC
    let expected = <<-SRC
        function demo(a: int) -> int:
            let x = a
            return x
    SRC
    expect_fixed(source, expected)


@[test]
function test_fix_prefer_let_keeps_reassigned_var() -> void:
    let source = <<-SRC
        function demo(a: int) -> int:
            var x = a
            x = x + 1
            return x
    SRC
    expect_fixed(source, source)

# =============================================================================
#  redundant-return
# =============================================================================


@[test]
function test_fix_redundant_return() -> void:
    let source = <<-SRC
        function demo() -> void:
            let _x = 1
            return
    SRC
    let expected = <<-SRC
        function demo() -> void:
            let _x = 1
    SRC
    expect_fixed(source, expected)

# =============================================================================
#  redundant-else
# =============================================================================


@[test]
function test_fix_redundant_else() -> void:
    let source = <<-SRC
        function demo(flag: bool) -> int:
            if flag:
                return 1
            else:
                return 2
    SRC
    let expected = <<-SRC
        function demo(flag: bool) -> int:
            if flag:
                return 1
            return 2
    SRC
    expect_fixed(source, expected)

# =============================================================================
#  trailing-list-comma
# =============================================================================


@[test]
function test_fix_trailing_comma() -> void:
    let source = <<-SRC
        function add(a: int, b: int) -> int:
            return a + b

        function demo() -> int:
            return add(1, 2,)
    SRC
    let expected = <<-SRC
        function add(a: int, b: int) -> int:
            return a + b

        function demo() -> int:
            return add(1, 2)
    SRC
    expect_fixed(source, expected)

# =============================================================================
#  redundant-cast
# =============================================================================


@[test]
function test_fix_redundant_cast() -> void:
    let source = <<-SRC
        function demo(n: int) -> int:
            var total: int = n
            total = int<-total
            return total
    SRC
    let expected = <<-SRC
        function demo(n: int) -> int:
            var total: int = n
            total = total
            return total
    SRC
    expect_fixed(source, expected)


@[test]
function test_fix_redundant_cast_unwraps_unsafe() -> void:
    let source = <<-SRC
        function demo(n: int) -> int:
            var total: int = n
            let mirrored = unsafe: int<-total
            return mirrored
    SRC
    # prefer-let also fires here: `total` is never reassigned.
    let expected = <<-SRC
        function demo(n: int) -> int:
            let total: int = n
            let mirrored = total
            return mirrored
    SRC
    expect_fixed(source, expected)

# =============================================================================
#  redundant-bool-compare
# =============================================================================


@[test]
function test_fix_bool_compare_true() -> void:
    let source = <<-SRC
        function demo(flag: bool) -> int:
            if flag == true:
                return 1
            return 0
    SRC
    let expected = <<-SRC
        function demo(flag: bool) -> int:
            if flag:
                return 1
            return 0
    SRC
    expect_fixed(source, expected)


@[test]
function test_fix_bool_compare_false_inverts() -> void:
    let source = <<-SRC
        function demo(flag: bool) -> int:
            if flag == false:
                return 1
            return 0
    SRC
    let expected = <<-SRC
        function demo(flag: bool) -> int:
            if not flag:
                return 1
            return 0
    SRC
    expect_fixed(source, expected)


@[test]
function test_fix_bool_compare_literal_first_untouched() -> void:
    let source = <<-SRC
        function demo(flag: bool) -> int:
            if true == flag:
                return 1
            return 0
    SRC
    expect_fixed(source, source)

# =============================================================================
#  redundant-type-annotation
# =============================================================================


@[test]
function test_fix_redundant_type_annotation() -> void:
    let source = <<-SRC
        function demo() -> int:
            let count: int = 5
            return count
    SRC
    let expected = <<-SRC
        function demo() -> int:
            let count = 5
            return count
    SRC
    expect_fixed(source, expected)

# =============================================================================
#  unused-import must never be auto-fixed
# =============================================================================


@[test]
function test_fix_keeps_unused_import() -> void:
    let source = <<-SRC
        import std.hash

        function demo() -> int:
            return 1
    SRC
    expect_fixed(source, source)

# =============================================================================
#  select / ignore filters
# =============================================================================


@[test]
function test_fix_respects_ignore() -> void:
    let source = <<-SRC
        function demo(a: int) -> int:
            var x = a
            return x
    SRC
    var options = linter.default_lint_options()
    options.max_line_length = 120
    options.respect_config = false
    var ignore = vec.Vec[str].create()
    defer: ignore.release()
    ignore.push("prefer-let")
    options.ignore = ignore.as_span()
    var fixed = fix_engine.fix_source(source, "test.mt", options)
    defer: fixed.release()
    expect_eq(fixed.as_str(), source)


@[test]
function test_fix_respects_select() -> void:
    let source = <<-SRC
        function demo(a: int) -> void:
            var _x = a
            return
    SRC
    let expected = <<-SRC
        function demo(a: int) -> void:
            var _x = a
    SRC
    var options = linter.default_lint_options()
    options.max_line_length = 120
    options.respect_config = false
    var select = vec.Vec[str].create()
    defer: select.release()
    select.push("redundant-return")
    options.select = select.as_span()
    var fixed = fix_engine.fix_source(source, "test.mt", options)
    defer: fixed.release()
    expect_eq(fixed.as_str(), expected)

# =============================================================================
#  is_fixable
# =============================================================================


@[test]
function test_is_fixable_codes() -> void:
    if not fix_engine.is_fixable("prefer-let"):
        expect(false)
    if fix_engine.is_fixable("unused-import"):
        expect(false)
    expect(fix_engine.is_fixable("trailing-list-comma"))

# =============================================================================
#  .mt-lint.yml parsing
# =============================================================================


@[test]
function test_config_block_lists() -> void:
    let source = <<-CFG
        # comment
        select:
          - prefer-let
          - redundant-else
        max_line_length: 100
    CFG
    var cfg = lint_config.parse_config(source)
    defer: cfg.release()
    if not cfg.has_select:
        expect(false)
    if cfg.select.len() != 2:
        expect_eq(int<-cfg.select.len(), 2)
    let first = cfg.select.get(0) else:
        expect(false)
    unsafe:
        if not read(first).as_str().equal("prefer-let"):
            expect(false)
    expect_eq(int<-cfg.max_line_length, 100)


@[test]
function test_config_inline_list() -> void:
    let source = "ignore: [line-too-long, doc-tag]\n"
    var cfg = lint_config.parse_config(source)
    defer: cfg.release()
    if not cfg.has_ignore:
        expect(false)
    if cfg.ignore.len() != 2:
        expect_eq(int<-cfg.ignore.len(), 2)
    let second = cfg.ignore.get(1) else:
        expect(false)
    unsafe:
        expect_eq(read(second).as_str(), "doc-tag")


@[test]
function test_config_empty_when_missing_keys() -> void:
    var cfg = lint_config.parse_config("other_key: value\n")
    defer: cfg.release()
    if cfg.has_select or cfg.has_ignore:
        expect(false)
    expect_eq(int<-cfg.max_line_length, 0)

# =============================================================================
#  Selected-rule fix helper
# =============================================================================

## Run the fix engine over `source` with a single selected rule.
function expect_fixed_select(source: str, expected: str, code: str) -> void:
    var options = linter.default_lint_options()
    options.max_line_length = 120
    options.respect_config = false
    var select = vec.Vec[str].create()
    defer: select.release()
    select.push(code)
    options.select = select.as_span()
    var fixed = fix_engine.fix_source(source, "test.mt", options)
    defer: fixed.release()
    expect_eq(fixed.as_str(), expected)

# =============================================================================
#  reserved-primitive-name
# =============================================================================


@[test]
function test_fix_reserved_name_renames_every_use() -> void:
    let source = <<-SRC
        function int(a: int, b: int) -> int:
            return a + b

        function main() -> int:
            let x = int(1, 2)
            let y = int(3, 4)
            return x + y
    SRC
    let expected = <<-SRC
        function int_fn(a: int, b: int) -> int:
            return a + b

        function main() -> int:
            let x = int_fn(1, 2)
            let y = int_fn(3, 4)
            return x + y
    SRC
    expect_fixed_select(source, expected, "reserved-primitive-name")


@[test]
function test_fix_reserved_name_bumps_a_conflict() -> void:
    let source = <<-SRC
        function int() -> int:
            return 1

        function int_fn() -> int:
            return 2

        function main() -> int:
            return int() + int_fn()
    SRC
    let expected = <<-SRC
        function int_fn_2() -> int:
            return 1

        function int_fn() -> int:
            return 2

        function main() -> int:
            return int_fn_2() + int_fn()
    SRC
    expect_fixed_select(source, expected, "reserved-primitive-name")


@[test]
function test_fix_reserved_name_shadowed_use_is_the_locals() -> void:
    let source = <<-SRC
        function int() -> int:
            return 1

        function main() -> int:
            let int = 5
            return int
    SRC
    let expected = <<-SRC
        function int_fn() -> int:
            return 1

        function main() -> int:
            let int_value = 5
            return int_value
    SRC
    expect_fixed_select(source, expected, "reserved-primitive-name")


@[test]
function test_fix_temp_string_escape_literal_concat_bound() -> void:
    let source = <<-SRC
        function consume(text: str) -> void:
            return

        function demo(value: int) -> void:
            let joined = "a" + "b"
            consume(joined)
            let _ = value
    SRC
    let expected = <<-SRC
        function consume(text: str) -> void:
            return

        function demo(value: int) -> void:
            let joined = "ab"
            consume(joined)
            let _ = value
    SRC
    expect_fixed_select(source, expected, "temp-string-escape")


@[test]
function test_fix_temp_string_escape_literal_concat_global() -> void:
    let source = <<-SRC
        var global_msg: str = "a" + "b"
    SRC
    let expected = <<-SRC
        var global_msg: str = "ab"
    SRC
    expect_fixed_select(source, expected, "temp-string-escape")

# =============================================================================
#  redundant-bool-compare: token-anchored correctness and LSP parity
# =============================================================================

function expect_bool_compare_fixed(source: str, expected: str) -> void:
    expect_fixed_select(source, expected, "redundant-bool-compare")


@[test]
function test_bool_compare_operator_variants_and_idempotence() -> void:
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return flag == true\n",
        "function demo(flag: bool) -> bool:\n    return flag\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return flag == false\n",
        "function demo(flag: bool) -> bool:\n    return not flag\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return flag != true\n",
        "function demo(flag: bool) -> bool:\n    return not flag\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return flag != false\n",
        "function demo(flag: bool) -> bool:\n    return flag\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return true == flag\n",
        "function demo(flag: bool) -> bool:\n    return true == flag\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool, other: bool) -> bool:\n    return flag == true and other == false\n",
        "function demo(flag: bool, other: bool) -> bool:\n    return flag and not other\n",
    )
    let source = "function demo(flag: bool) -> bool:\n    return flag == false\n"
    var once = fix_engine.fix_source(source, "test.mt", bool_compare_options())
    defer: once.release()
    var twice = fix_engine.fix_source(once.as_str(), "test.mt", bool_compare_options())
    defer: twice.release()
    expect_eq(twice.as_str(), once.as_str())


function bool_compare_options() -> linter.LintOptions:
    var options = linter.default_lint_options()
    options.max_line_length = 120
    options.respect_config = false
    var select = vec.Vec[str].create()
    select.push("redundant-bool-compare")
    options.select = select.as_span()
    return options


@[test]
function test_bool_compare_strings_comments_escapes_unicode_and_suppression() -> void:
    expect_bool_compare_fixed(
        "function clean(flag: bool) -> bool:\n    return \"x == true\" == \"x\" or flag == true\n",
        "function clean(flag: bool) -> bool:\n    return \"x == true\" == \"x\" or flag\n",
    )
    expect_bool_compare_fixed(
        "public function sample(flag: bool) -> bool:\n    return true == flag  # x == true\n",
        "public function sample(flag: bool) -> bool:\n    return true == flag  # x == true\n",
    )
    expect_bool_compare_fixed(
        "function clean(flag: bool) -> bool:\n    return \"flag == true\" == \"x\" or flag == true\n",
        "function clean(flag: bool) -> bool:\n    return \"flag == true\" == \"x\" or flag\n",
    )
    expect_bool_compare_fixed(
        "function clean(flag: bool) -> bool:\n    return \"🍵\\n\" == \"🍵\\n\" and flag == true\n",
        "function clean(flag: bool) -> bool:\n    return \"🍵\\n\" == \"🍵\\n\" and flag\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return flag == true  # lint: ignore(redundant-bool-compare)\n",
        "function demo(flag: bool) -> bool:\n    return flag == true  # lint: ignore(redundant-bool-compare)\n",
    )
    expect_bool_compare_fixed(
        "function demo(flag: bool) -> bool:\n    return f\"#{flag == true}\" == \"true\"\n",
        "function demo(flag: bool) -> bool:\n    return f\"#{flag}\" == \"true\"\n",
    )


@[test]
function test_bool_compare_nested_calls_fields_side_effects_and_type_gate() -> void:
    let nested_source = "function consume(value: bool) -> bool:\n    return value\n\nfunction demo(flag: bool) -> bool:\n    return consume(flag == true)\n"
    expect_bool_compare_fixed(
        nested_source,
        "function consume(value: bool) -> bool:\n    return value\n\nfunction demo(flag: bool) -> bool:\n    return consume(flag)\n",
    )
    let field_source = "struct Box:\n    flag: bool\n\nfunction demo(box: Box) -> bool:\n    return box.flag == true\n"
    expect_bool_compare_fixed(field_source, field_source)
    let side_source = "function side() -> bool:\n    return true\n\nfunction demo() -> bool:\n    return side() == true\n"
    expect_bool_compare_fixed(side_source, side_source)
    let type_source = "function demo(n: int) -> bool:\n    return n == true\n"
    expect_bool_compare_fixed(type_source, type_source)


@[test]
function test_bool_compare_crlf_and_no_final_newline() -> void:
    let crlf = "function demo(flag: bool) -> bool:\r\n    return flag == true\r\n"
    expect_bool_compare_fixed(
        crlf, "function demo(flag: bool) -> bool:\r\n    return flag\r\n",
    )
    let no_final = "function demo(flag: bool) -> bool:\n    return flag == false"
    expect_bool_compare_fixed(
        no_final, "function demo(flag: bool) -> bool:\n    return not flag",
    )


@[test]
function test_bool_compare_lsp_edit_uses_parsed_token_range() -> void:
    let source = "function demo(flag: bool) -> bool:\n    return flag == true\n"
    var diags = vec.Vec[pstate.ParseDiagnostic].create()
    defer: diags.release()
    let file = parser.parse_source(source, ref_of(diags))
    var analysis = analyzer.check_source_file(file)
    var options = linter.default_lint_options()
    options.analysis = ptr_of(analysis)
    options.respect_config = false
    var warns = linter.lint_source_with(file, source, "test.mt", options)
    defer: warns.release()
    var warning: linter.Warning = linter.Warning(
        path = "", line = 0, column = 0, length = 0, code = "", message = "",
        severity = "", repair_line = 0, repair_column = 0, repair_length = 0,
        repair_text = "",
    )
    var found = false
    var i: ptr_uint = 0
    while i < warns.len():
        let wp = warns.get(i) else:
            break
        unsafe:
            if read(wp).code.equal("redundant-bool-compare"):
                warning = read(wp)
                found = true
        i += 1
    expect(found, "expected redundant-bool-compare warning")
    if not found:
        return
    expect_eq(int<-warning.line, 2)
    expect_eq(int<-warning.length, 2)
    match fix_engine.lsp_edit_for_warning(
        source, warning.code, warning.line, warning.column, warning.message,
    ):
        Option.some as edit_opt:
            var edit = edit_opt.value
            defer: edit.new_text.release()
            expect_eq(edit.new_text.as_str(), "flag")
            expect_eq(int<-edit.start_line, 1)
            expect_eq(int<-edit.start_char, 11)
            expect_eq(int<-edit.end_line, 1)
            expect_eq(int<-edit.end_char, 23)
        Option.none:
            expect(false, "expected LSP boolean comparison edit")


@[test]
function test_config_empty_lists_are_preserved() -> void:
    var cfg = lint_config.parse_config("select: []\nignore: []\nmax_line_length: 40\n")
    defer: cfg.release()
    expect(cfg.has_select, "empty select list key present")
    expect(cfg.has_ignore, "empty ignore list key present")
    expect_eq(int<-cfg.select.len(), 0)
    expect_eq(int<-cfg.ignore.len(), 0)
    expect_eq(int<-cfg.max_line_length, 40)


@[test]
function test_prefer_let_token_edit_anchors_to_declaration_keyword() -> void:
    let source = "    var points = 7  # var other\n"
    match fix_engine.prefer_let_token_edit(source, 1, 9, "points"):
        Option.some as edit_opt:
            var edit = edit_opt.value
            defer: edit.new_text.release()
            expect_eq(int<-edit.start_line, 0)
            expect_eq(int<-edit.start_char, 4)
            expect_eq(int<-edit.end_char, 7)
            expect_eq(edit.new_text.as_str(), "let")
        Option.none:
            expect(false, "expected exact declaration var token")
    expect(fix_engine.prefer_let_token_edit(source, 1, 9, "other").is_none())
    expect(fix_engine.prefer_let_token_edit(source, 1, 5, "points").is_none())
    expect(fix_engine.prefer_let_token_edit("    let points = 7\n", 1, 9, "points").is_none())
