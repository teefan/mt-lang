## In-language tests for the CST-backed formatter modes (`:tidy`, `:preserve`).
## Run with: `mtc test projects/mtc`.
##
## Every expected string in this file is the Ruby host's output
## (`MilkTea::Formatter.check_source(..., mode: :tidy | :preserve)`) for the
## same input, so these tests pin the self-host to host behaviour, including
## the host's quirks (continuation newlines dropped by the CST reconstruct,
## multi-byte lines measured in characters).

import std.str
import std.string as string
import std.vec as vec

import mtc.formatter.cst as cst
import mtc.formatter.tidy as tidy
import mtc.lexer.token as tok


## `:tidy` with the default maximum line length.
function format_tidy(source: str) -> string.String:
    let formatted = tidy.format_tidy(source, "test.mt", 120, null) else:
        return string.String.from_str("FAIL: tidy refused to format")
    return formatted


## `:tidy` with an explicit maximum line length.
function format_tidy_at(source: str, max_line_length: ptr_uint) -> string.String:
    let formatted = tidy.format_tidy(source, "test.mt", max_line_length, null) else:
        return string.String.from_str("FAIL: tidy refused to format")
    return formatted


## `:preserve` (CST reconstruct).
function format_preserve(source: str) -> string.String:
    let formatted = tidy.format_preserve(source, null) else:
        return string.String.from_str("FAIL: preserve refused to format")
    return formatted

# =============================================================================
#  Blank-line rules, comments and space normalization
# =============================================================================


@[test]
function test_tidy_blank_lines_and_comments() -> void:
    var source = string.String.from_str(
        "import std.vec as vec\n\n\n## Doc comment.\nstruct  Sample:\n    x:int\n    y:int\nstruct Other:\n    z:int\nextending Sample:\n    function sum() -> int:\n        return this.x + this.y\nfunction main() -> int:\n    # inline comment\n    return 0\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "import std.vec as vec\n\n\n## Doc comment.\nstruct Sample:\n    x: int\n    y: int\n\n\nstruct Other:\n    z: int\n\n\nextending Sample:\n    function sum() -> int:\n        return this.x + this.y\n\n\nfunction main() -> int:\n    # inline comment\n    return 0\n",
    )


@[test]
function test_tidy_keeps_doc_comment_attached_to_function() -> void:
    ## `##` docs attach to the next declaration only with no blank line; the
    ## blank-line pass must not insert one between the docs and the function.
    var source = string.String.from_str(
        "## Documentation.\nfunction main() -> void:\n    pass\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect(formatted.as_str().contains_substring("## Documentation.\nfunction main"))
    expect(not formatted.as_str().contains_substring("## Documentation.\n\nfunction main"))

    var again = format_tidy(formatted.as_str())
    defer: again.release()
    expect_eq(again.as_str(), formatted.as_str())


@[test]
function test_tidy_keeps_doc_comment_attached_after_a_function() -> void:
    ## The insertion bug appeared when the previous content was a bodyful
    ## function: the docs themselves were separated from the next declaration.
    var source = string.String.from_str(
        "function first() -> void:\n    pass\n\n\n## Documentation.\nfunction second() -> void:\n    pass\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect(formatted.as_str().contains_substring("## Documentation.\nfunction second"))
    expect(not formatted.as_str().contains_substring("## Documentation.\n\nfunction second"))


@[test]
function test_tidy_preserves_blank_separating_doc_comment() -> void:
    ## A blank line between docs and the declaration is the author's explicit
    ## choice to detach them; the pass keeps one blank.
    var source = string.String.from_str(
        "## Not attached.\n\nfunction main() -> void:\n    pass\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect(formatted.as_str().contains_substring("## Not attached.\n\nfunction main"))


@[test]
function test_tidy_methods_get_one_blank_line() -> void:
    var source = string.String.from_str(
        "extending Sample:\n    function a() -> void:\n        pass\n    function b() -> void:\n        pass\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "extending Sample:\n    function a() -> void:\n        pass\n\n    function b() -> void:\n        pass\n",
    )


@[test]
function test_tidy_two_blanks_between_type_declarations() -> void:
    var source = string.String.from_str(
        "struct Alpha:\n    x: int\nstruct Beta:\n    y: int\nenum Color:\n    red = 0\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "struct Alpha:\n    x: int\n\n\nstruct Beta:\n    y: int\n\n\nenum Color:\n    red = 0\n",
    )


@[test]
function test_tidy_normalizes_colon_spacing() -> void:
    var source = string.String.from_str(
        "struct Sample:\n    x:int\n    y : int\nfunction pick(value:int) -> int:\n    match value:\n        0:1\n        _:2\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "struct Sample:\n    x: int\n    y: int\n\n\nfunction pick(value: int) -> int:\n    match value:\n        0: 1\n        _: 2\n",
    )


@[test]
function test_tidy_normalizes_comment_spacing() -> void:
    var source = string.String.from_str(
        "function main() -> void:\n    #comment\n    var x = 1 # inline\n    var y = 2  #  already\n    ##doc\n    var s = \"a: b # c\"\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> void:\n    # comment\n    var x = 1  # inline\n    var y = 2  #  already\n    ##doc\n    var s = \"a: b # c\"\n",
    )


@[test]
function test_tidy_normalizes_operator_spacing() -> void:
    var source = string.String.from_str(
        "function main() -> int:\n    var x=1\n    let y=x+1\n    if x==2:\n        x=x*2\n    return x+y\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> int:\n    var x = 1\n    let y = x + 1\n    if x == 2:\n        x = x * 2\n    return x + y\n",
    )


@[test]
function test_tidy_preserves_cast_range_and_index_spacing() -> void:
    var source = string.String.from_str(
        "function main() -> void:\n    let a=int<-x\n    let b=0..n\n    let c=f( 1 , 2 )\n    let d=-x + +y\n    let e=foo [ 0 ]\n    let f=float<-(x + 1)\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> void:\n    let a = int<-x\n    let b = 0..n\n    let c = f(1, 2)\n    let d = -x + +y\n    let e = foo[0]\n    let f = float<-(x + 1)\n",
    )

# =============================================================================
#  Long-line wrapping
# =============================================================================


@[test]
function test_tidy_wraps_argument_lists() -> void:
    var source = string.String.from_str(
        "function main() -> int:\n    return call_alpha(argument_one, argument_two, argument_three, argument_four, argument_five, argument_six, argument_seven, argument_eight)\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> int:\n    return call_alpha(\n        argument_one,\n        argument_two,\n        argument_three,\n        argument_four,\n        argument_five,\n        argument_six,\n        argument_seven,\n        argument_eight,\n    )\n",
    )


@[test]
function test_tidy_compact_call_keeps_arguments_on_one_line() -> void:
    var source = string.String.from_str(
        "function main() -> int:\n    return call_alpha(1000000, 2000000, 3000000, 4000000)\n",
    )
    defer: source.release()

    var formatted = format_tidy_at(source.as_str(), 50)
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> int:\n    return call_alpha(\n        1000000, 2000000, 3000000, 4000000\n    )\n",
    )


@[test]
function test_tidy_wraps_control_header_before_an_inner_call() -> void:
    ## The whole `and` chain is the condition; wrapping the nested call left
    ## the first and last condition segments on unrelated lines.
    var source = string.String.from_str(
        "function main() -> void:\n    if alpha > 0 and model.holds_center(state, side) and beta > 0 and gamma > 0 and delta > 0:\n        pass\n",
    )
    defer: source.release()

    var formatted = format_tidy_at(source.as_str(), 80)
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> void:\n    if (\n        alpha > 0\n        and model.holds_center(state, side)\n        and beta > 0\n        and gamma > 0\n        and delta > 0\n    ):\n        pass\n",
    )


@[test]
function test_tidy_wraps_logical_chains() -> void:
    var source = string.String.from_str(
        "function main() -> bool:\n    if alpha_condition_one and alpha_condition_two and alpha_condition_three and alpha_condition_four and alpha_condition_five and alpha_condition_six:\n        return true\n    return false\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> bool:\n    if (\n        alpha_condition_one\n        and alpha_condition_two\n        and alpha_condition_three\n        and alpha_condition_four\n        and alpha_condition_five\n        and alpha_condition_six\n    ):\n        return true\n    return false\n",
    )


@[test]
function test_tidy_wraps_chain_of_equal_width_groups() -> void:
    ## Equal-width candidates keep source order (the host's `sort_by` is stable
    ## for the small candidate lists a line produces), so the middle call wraps.
    var source = string.String.from_str(
        "function main() -> bool:\n    if a and b:\n        if c:\n            if d:\n                return expr_calls(cond.condition, name) or expr_calls(cond.then_expression, name) or expr_calls(cond.else_expression, name)\n    return false\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> bool:\n    if a and b:\n        if c:\n            if d:\n                return expr_calls(cond.condition, name) or expr_calls(\n                    cond.then_expression, name\n                ) or expr_calls(cond.else_expression, name)\n    return false\n",
    )


@[test]
function test_tidy_preserves_literal_brace_format_string() -> void:
    ## Tidy must keep a multi-line literal-brace f-string with escaped quotes
    ## intact and stable across a second pass.
    var source = string.String.from_str(
        "function render(size: int, wasted: int) -> str:\n    var text = \"\"\n    var index = 0\n    while index < 2:\n        text = text + f\"{{\\\"bytes\\\":#{size},\\\"wasted\\\":#{wasted},\\\"hash\\\":\"\n        index += 1\n    return text\n"
    )
    defer: source.release()

    var first = format_tidy(source.as_str())
    defer: first.release()
    expect(first.as_str().contains_substring("f\"{{\\\"bytes\\\":#{size},\\\"wasted\\\":#{wasted},\\\"hash\\\":\""))
    expect(not first.as_str().contains_substring("FAIL: tidy refused to format"))
    var second = format_tidy(first.as_str())
    defer: second.release()
    expect_eq(second.as_str(), first.as_str())


@[test]
function test_tidy_preserves_heredoc_literal() -> void:
    ## A heredoc is one multi-line token, not layout.  Its body must be copied
    ## verbatim: the blank-line pass used to see its `function` line as a
    ## top-level declaration and insert blank lines into the literal.
    var source = string.String.from_str(
        "function main() -> void:\n    var text = <<-TXT\n        function inner() -> int:\n            return 1\n    TXT\n    expect(text.len > 0)\n"
    )
    defer: source.release()

    var first = format_tidy(source.as_str())
    defer: first.release()
    expect(first.as_str().contains_substring("<<-TXT\n        function inner() -> int:\n            return 1\n    TXT"))
    expect(not first.as_str().contains_substring("<<-TXT\n\n"))
    var second = format_tidy(first.as_str())
    defer: second.release()
    expect_eq(second.as_str(), first.as_str())


@[test]
function test_tidy_two_blanks_between_imports_and_commented_function() -> void:
    ## PEP 8 / Black / ruff: two blank lines after the import block precede a
    ## top-level function's comment block, and the block stays attached.
    var source = string.String.from_str(
        "import std.vec as vec\n\n## Docs for main.\nfunction main() -> void:\n    pass\n"
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()
    expect(formatted.as_str().contains_substring("import std.vec as vec\n\n\n## Docs for main.\nfunction main"))


@[test]
function test_tidy_two_blanks_before_comment_block_on_function() -> void:
    ## A top-level comment block introducing a function belongs to it, so the
    ## two-blank-line function separator goes before the block (PEP 8 / ruff).
    var source = string.String.from_str(
        "function first() -> void:\n    pass\n\n## Docs for second.\nfunction second() -> void:\n    pass\n"
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()
    expect(formatted.as_str().contains_substring("pass\n\n\n## Docs for second.\nfunction second"))


@[test]
function test_tidy_removes_blank_after_block_opener() -> void:
    ## Legacy formatter output left a blank immediately inside every block;
    ## Black/ruff do not require one, and this codebase does not want it.
    var source = string.String.from_str("function main() -> int:\n\n    var x = 1\n\n    return x\n")
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()
    expect(formatted.as_str().contains_substring("function main() -> int:\n    var x = 1"))
    # A blank between sibling statements is still the author's grouping.
    expect(formatted.as_str().contains_substring("var x = 1\n\n    return x"))


@[test]
function test_tidy_removes_blank_before_else() -> void:
    ## A blank between a branch body and `else` is legacy formatter noise.
    var source = string.String.from_str("function main(a: bool) -> int:\n    if a:\n        return 1\n\n    else:\n        return 0\n")
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()
    expect(formatted.as_str().contains_substring("return 1\n    else:"))


@[test]
function test_tidy_preserves_continuation_newlines() -> void:
    ## The CST's trivia omits a newline after a continuation operator.  Tidy
    ## must keep the source gap: its own wrap pass emits those newlines, so
    ## dropping them made a second tidy pass undo the first.
    var source = string.String.from_str("function main() -> int:\n    let x = 1 +\n        2\n    return x\n")
    defer: source.release()

    var first = format_tidy(source.as_str())
    defer: first.release()
    expect(first.as_str().contains_substring("let x = 1 +\n        2"))
    var second = format_tidy(first.as_str())
    defer: second.release()
    expect_eq(second.as_str(), first.as_str())


@[test]
function test_tidy_preserves_leading_pipe_pattern_lines() -> void:
    ## A hand-wrapped or-pattern may continue with `|` at the start of the
    ## next line.  Tidy has no match-pattern wrap or collapse pass, so it must
    ## leave that continuation exactly as written.
    var source = string.String.from_str(
        "function classify(n: int) -> int:\n    return match n:\n        0 | 1\n        | 2: 7\n        _: 0\n",
    )
    defer: source.release()

    var first = format_tidy(source.as_str())
    defer: first.release()
    expect(first.as_str().contains_substring("0 | 1\n        | 2: 7"))
    var second = format_tidy(first.as_str())
    defer: second.release()
    expect_eq(second.as_str(), first.as_str())


@[test]
function test_tidy_wraps_more_than_100_long_lines_in_one_pass() -> void:
    ## The wrap-fix budget must scale with the file: a fixed 100 left the
    ## remaining long lines for the next `format` invocation, so a file with
    ## more than 100 of them was not idempotent.
    var source = string.String.create()
    defer: source.release()
    source.append("function main() -> void:\n")
    var i: ptr_uint = 0
    while i < 120:
        source.append("    let value = call_alpha(argument_one, argument_two, argument_three, argument_four, argument_five, argument_six, argument_seven)\n")
        i += 1

    var first = format_tidy(source.as_str())
    defer: first.release()
    var second = format_tidy(first.as_str())
    defer: second.release()

    expect_eq(second.as_str(), first.as_str())


@[test]
function test_tidy_measures_multibyte_lines_in_characters() -> void:
    ## 73 characters, 79 bytes: under the 120 limit, so nothing wraps — the
    ## host measures `String#length` (characters), not bytes.
    var source = string.String.from_str(
        "function main() -> int:\n    let message = \"Falsches \u00dcben von Xylophonmusik qu\u00e4lt jeden gr\u00f6\u00dferen Zwerg\"\n    return message.len\n",
    )
    defer: source.release()

    var formatted = format_tidy(source.as_str())
    defer: formatted.release()

    expect_eq(
        formatted.as_str(),
        "function main() -> int:\n    let message = \"Falsches \u00dcben von Xylophonmusik qu\u00e4lt jeden gr\u00f6\u00dferen Zwerg\"\n    return message.len\n",
    )


@[test]
function test_tidy_wrap_preserves_tokens_after_multibyte_text() -> void:
    let source = "function draw(ctx: int, rs_name: str, re_name: str, route_cost: int) -> void:\n    ui.text(ctx, f\"#{rs_name} -> #{re_name}: #{route_cost} đoạn đường bộ\", clay_text(15, ROUTE_CYAN))\n"
    var formatted = format_tidy_at(source, 80)
    defer: formatted.release()
    expect(formatted.as_str().contains_substring("ROUTE_CYAN"), formatted.as_str())
    expect(not formatted.as_str().contains_substring("ROUT("), formatted.as_str())
    expect(tidy.regenerated_source_is_valid(formatted.as_str()))
    var second = format_tidy_at(formatted.as_str(), 80)
    defer: second.release()
    expect_eq(second.as_str(), formatted.as_str())


@[test]
function test_tidy_capsule_wrap_is_idempotent_at_71_72_73_and_neighbors() -> void:
    ## Derived from `examples/box3d/capsule_stack.mt`: a broad constructor
    ## spanning a trailing-comma wrap boundary.  Before the pending-comma
    ## width accounting fix, width 72 needed an extra pass (242 -> 264 bytes
    ## on the reduced fixture).  Adjacent widths and the default must reach a
    ## fixed point in one pass, keep comments and remain parseable.  The
    ## documented `--preserve` continuation exception is tested separately.
    let source = "## Derived from examples/box3d/capsule_stack.mt.\nfunction capsule_stack_create(world_id: int) -> int:\n    # Keep this comment across wrap passes.\n    let capsule = b3.Capsule(\n        center1 = b3.Vec3(x = -1.0, y = 0.0, z = 0.0), center2 = b3.Vec3(x = 1.0, y = 0.0, z = 0.0), radius = radius\n    )\n    return 0\n"
    let widths = array[ptr_uint, 5](70, 71, 72, 73, 74)
    var wi: ptr_uint = 0
    while wi < 5:
        let width = widths[wi]
        var first = format_tidy_at(source, width)
        defer: first.release()
        var second = format_tidy_at(first.as_str(), width)
        defer: second.release()
        if not second.as_str().equal(first.as_str()):
            fatal(c"tidy capsule wrap: F(F(x)) != F(x)")
        if not first.as_str().contains_substring("## Derived from examples/box3d/capsule_stack.mt."):
            fatal(c"tidy capsule wrap: doc comment lost")
        if not first.as_str().contains_substring("    # Keep this comment across wrap passes."):
            fatal(c"tidy capsule wrap: inline comment lost")
        if not first.as_str().contains_substring("let capsule = b3.Capsule("):
            fatal(c"tidy capsule wrap: semantic expression changed")
        if not tidy.regenerated_source_is_valid(first.as_str()):
            fatal(c"tidy capsule wrap: formatted output is not parseable")
        wi += 1

    var narrow = format_tidy_at(source, 70)
    defer: narrow.release()
    var wider = format_tidy_at(source, 73)
    defer: wider.release()
    if wider.as_str().equal(narrow.as_str()):
        fatal(c"tidy capsule wrap: width option ignored (hardcoded width?)")

    var default_first = format_tidy(source)
    defer: default_first.release()
    var default_second = format_tidy(default_first.as_str())
    defer: default_second.release()
    if not default_second.as_str().equal(default_first.as_str()):
        fatal(c"tidy capsule wrap: default width not idempotent")
    if not default_first.as_str().contains_substring("# Keep this comment across wrap passes."):
        fatal(c"tidy capsule wrap: default width lost comment")
    if not tidy.regenerated_source_is_valid(default_first.as_str()):
        fatal(c"tidy capsule wrap: default width output not parseable")

# =============================================================================
#  Preserve (CST reconstruct)
# =============================================================================


@[test]
function test_preserve_is_verbatim() -> void:
    var source = string.String.from_str("struct  Sample:\n    x:int\n\n\n# a comment\nfunction main() -> int:\n    return 0\n")
    defer: source.release()

    var formatted = format_preserve(source.as_str())
    defer: formatted.release()

    expect_eq(formatted.as_str(), source.as_str())


@[test]
function test_preserve_drops_continuation_newlines() -> void:
    ## Host quirk: a newline after a line-continuation operator is not part of
    ## the CST (neither a token nor trivia), so the reconstruct joins the lines.
    var source = string.String.from_str("function main() -> int:\n    let x = 1 +\n        2\n    return x\n")
    defer: source.release()

    var formatted = format_preserve(source.as_str())
    defer: formatted.release()

    expect_eq(formatted.as_str(), "function main() -> int:\n    let x = 1 +        2\n    return x\n")

# =============================================================================
#  CST building directly
# =============================================================================


@[test]
function test_cst_reconstruct_normalized_collapses_only_interior_spaces() -> void:
    ## Indentation, comments and blank lines survive; interior runs collapse.
    var source = string.String.from_str("function  main()  ->  int:\n    # keep    me\n    return  0\n")
    defer: source.release()

    var diags = vec.Vec[tok.LexDiagnostic].create()
    defer: diags.release()
    var tree = cst.build_cst(source.as_str(), ref_of(diags))
    defer: cst.release_cst(ref_of(tree))

    expect_eq(diags.len(), 0)

    var normalized = cst.reconstruct_normalized(tree)
    defer: normalized.release()
    expect_eq(normalized.as_str(), "function main() -> int:\n    # keep    me\n    return 0\n")

    var verbatim = cst.reconstruct(tree)
    defer: verbatim.release()
    expect_eq(verbatim.as_str(), source.as_str())

# =============================================================================
#  Canonical formatter: singleton expression lists, heredocs and validation
# =============================================================================

function format_canonical(source: str) -> string.String:
    let formatted = tidy.format_source(
        source, "test.mt", tidy.FormatMode.canonical, 120,
    ) else:
        return string.String.from_str("FAIL: canonical refused to format")
    return formatted


@[test]
function test_canonical_singleton_and_multi_expression_lists() -> void:
    let source = "function main() -> int:\n    let single: array[int, 1] = (7,)\n    let many: array[int, 3] = (1, 2, 3)\n    let _ = (1,)\n    let _ = (1 + 2)\n    return single[0]\n"
    var once = format_canonical(source)
    defer: once.release()
    expect(once.as_str().contains_substring("let single: array[int, 1] = (7,)"))
    expect(once.as_str().contains_substring("let many: array[int, 3] = (1, 2, 3)"))
    expect(once.as_str().contains_substring("let _ = (1,)"))
    var twice = format_canonical(once.as_str())
    defer: twice.release()
    expect_eq(twice.as_str(), once.as_str())
    expect(tidy.regenerated_source_is_valid(once.as_str()))


@[test]
function test_canonical_heredoc_keeps_terminator_and_legal_closing_line() -> void:
    let source = "function main() -> int:\n    unsafe: asm(<<-ASM\n        nop\n    ASM\n    )\n    return 0\n"
    var once = format_canonical(source)
    defer: once.release()
    expect(once.as_str().contains_substring("    ASM\n    )"))
    expect(not once.as_str().contains_substring("ASM)"))
    var twice = format_canonical(once.as_str())
    defer: twice.release()
    expect_eq(twice.as_str(), once.as_str())
    expect(tidy.regenerated_source_is_valid(once.as_str()))


@[test]
function test_canonical_heredoc_preserves_literal_contents_nested_calls_and_crlf() -> void:
    let nested = "function take(first: str, second: str) -> int:\n    return first.len + second.len\n\nfunction main() -> int:\n    let value = take(<<-A\n        # not a comment\n        function fake() -> int:\n    A\n    , <<-B\n        body\n    B\n    )\n    return value\n"
    var nested_once = format_canonical(nested)
    defer: nested_once.release()
    expect(nested_once.as_str().contains_substring("# not a comment"))
    expect(nested_once.as_str().contains_substring("function fake() -> int:"))
    expect(nested_once.as_str().contains_substring("    A\n    , <<-B"))
    expect(nested_once.as_str().contains_substring("    B\n    )"))
    var nested_twice = format_canonical(nested_once.as_str())
    defer: nested_twice.release()
    expect_eq(nested_twice.as_str(), nested_once.as_str())
    expect(tidy.regenerated_source_is_valid(nested_once.as_str()))

    let source_crlf = "function main() -> int:\r\n    let text = <<-MSG\r\n        line\r\n    MSG\r\n    let _ = text\r\n    return 0\r\n"
    var crlf_once = format_canonical(source_crlf)
    defer: crlf_once.release()
    expect(crlf_once.as_str().contains_substring("MSG"))
    expect(tidy.regenerated_source_is_valid(crlf_once.as_str()))
    var crlf_twice = format_canonical(crlf_once.as_str())
    defer: crlf_twice.release()
    expect_eq(crlf_twice.as_str(), crlf_once.as_str())


@[test]
function test_canonical_malformed_input_and_regenerated_validation_fail_bounded() -> void:
    let malformed_closer = "function main() -> int:\n    unsafe: asm(<<-ASM\n        nop\n    ASM)\n    return 0\n"
    expect(tidy.format_source(
        malformed_closer, "test.mt", tidy.FormatMode.canonical, 120,
    ).is_none())
    let unterminated = "function main() -> int:\n    let text = <<-MSG\n        never closed\n"
    expect(tidy.format_source(
        unterminated, "test.mt", tidy.FormatMode.canonical, 120,
    ).is_none())
    expect(not tidy.regenerated_source_is_valid("function broken(\n"))
    expect(tidy.regenerated_source_is_valid("function main() -> int:\n    return 0\n"))
    expect(tidy.regenerated_source_is_valid("function main() -> int:\n    unsafe: asm(<<-ASM\n        nop\n    ASM\n    )\n    return 0\n"))
