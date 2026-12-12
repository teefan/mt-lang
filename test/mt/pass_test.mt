# In-language tests for the `pass` statement (migrated from
# test/std/std_pass_test.rb, run by `mtc test`).


@[test]
function test_pass_statements_are_no_ops() -> void:
    defer:
        pass

    if true:  # lint: ignore(constant-condition)
        pass
    else:
        expect(false, "if-true branch was skipped")

    while false:  # lint: ignore(constant-condition)
        pass

    match 2:
        1:
            expect(false, "match selected 1")
        2:
            pass
        _:
            expect(false, "match selected wildcard")


@[test]
function test_single_line_while_runs_at_runtime() -> void:
    var count: int = 0
    while count < 3: count += 1
    expect_eq(count, 3)
