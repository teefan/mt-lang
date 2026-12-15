## In-language tests for `mtc test` runner-diagnostic helpers.
## Run with: mtc test projects/mtc

import mtc.main.test_cli as test_cli


@[test]
function test_rewrite_runner_source_name_handles_utf8_diagnostics() -> void:
    let line = "fake.cc: error: ‘foo’ __mt_test_runner_123.mt:7 “bar”"
    var rewritten = test_cli.rewrite_runner_source_name(
        line,
        "/tmp/mtc-test-runner-x/__mt_test_runner_123.mt",
        "/proj/tests/sample_test.mt",
    )
    defer: rewritten.release()
    expect_eq(rewritten.as_str(), "fake.cc: error: ‘foo’ sample_test.mt:7 “bar”")


@[test]
function test_rewrite_runner_source_name_rewrites_full_temp_path() -> void:
    let line = "/tmp/mtc-test-runner-abc/__mt_test_runner_7.mt:9: error: boom"
    var rewritten = test_cli.rewrite_runner_source_name(
        line,
        "/tmp/mtc-test-runner-abc/__mt_test_runner_7.mt",
        "/proj/tests/sample_test.mt",
    )
    defer: rewritten.release()
    expect_eq(rewritten.as_str(), "/proj/tests/sample_test.mt:9: error: boom")


@[test]
function test_rewrite_runner_source_name_leaves_other_names_alone() -> void:
    let line = "plain line with no runner reference"
    var rewritten = test_cli.rewrite_runner_source_name(
        line,
        "/tmp/mtc-test-runner-x/__mt_test_runner_99.mt",
        "/proj/tests/sample_test.mt",
    )
    defer: rewritten.release()
    expect_eq(rewritten.as_str(), line)
