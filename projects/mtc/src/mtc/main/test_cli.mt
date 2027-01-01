## `mtc test` — the test runner, death tests, compile-fail fixtures, and the
## human/TAP/JUnit reporters.  Extracted from main.mt.

import std.fs as fs
import std.libuv as libuv
import std.mem.heap as heap_mod
import std.path as path_ops
import std.process as process
import std.str as str
import std.string as string
import std.stdio as stdio
import std.vec as vec

import mtc.build as build_driver
import mtc.debug_map as debug_map
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.parser.ast as ast
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.lexer.lexer as lexer_mod
import mtc.lexer.token as token_mod
import mtc.lowering.lowering as lowering
import mtc.lowering.driver as driver_mod
import mtc.lsp.debug_text as debug_text
import mtc.packages.lock as package_lock
import mtc.cli_help as cli_help
import mtc.main as main


## Machine-readable test output selection.
enum OutputFormat: ubyte
    human = 0
    tap = 1
    junit = 2


enum TestStatus: ubyte
    ok = 0
    skip = 1
    fail = 2


## Why a test file's run stopped.  `build_error` is distinct from a test
## failure: the host lets that exception escape the file (so a file operand
## renders one diagnostic line and emits no machine output, while a directory
## run reports the file-level `(build error)` row and continues).
enum TestFileOutcome: ubyte
    ok = 0
    test_failed = 1
    build_error = 2


## A single parsed test outcome for machine-readable (TAP/JUnit) emission.
struct TestResult:
    name: string.String
    status: TestStatus
    detail: string.String
    has_detail: bool


extending TestResult:
    editable function release() -> void:
        this.name.release()
        this.detail.release()


## Parse one runner output line (`ok   - name`, `skip - name: detail`,
## `FAIL - name: detail`) into a TestResult; none for unrelated lines.
function parse_runner_line(line: str) -> Option[TestResult]:
    var status = TestStatus.ok
    if line.starts_with("ok   - "):
        status = TestStatus.ok
    else if line.starts_with("skip - "):
        status = TestStatus.skip
    else if line.starts_with("FAIL - "):
        status = TestStatus.fail
    else:
        return Option[TestResult].none

    let rest = line.slice(7, line.len - 7)
    if status == TestStatus.ok:
        return Option[TestResult].some(value = TestResult(
            name = string.String.from_str(rest),
            status = status,
            detail = string.String.create(),
            has_detail = false,
        ))

    match rest.find_substring(": "):
        Option.some as idx:
            let name_text = rest.slice(0, idx.value)
            let detail_text = rest.slice(idx.value + 2, rest.len - idx.value - 2)
            return Option[TestResult].some(value = TestResult(
                name = string.String.from_str(name_text),
                status = status,
                detail = string.String.from_str(detail_text),
                has_detail = true,
            ))
        Option.none:
            return Option[TestResult].some(value = TestResult(
                name = string.String.from_str(rest),
                status = status,
                detail = string.String.create(),
                has_detail = false,
            ))


## Parse runner stdout, appending each `ok/skip/FAIL` line to `results`.
function collect_runner_results(output: str, results: ref[vec.Vec[TestResult]]) -> void:
    var start: ptr_uint = 0
    var pos: ptr_uint = 0
    while pos <= output.len:
        if pos == output.len or output.byte_at(pos) == 10:
            if pos > start:
                let line = output.slice(start, pos - start)
                match parse_runner_line(line):
                    Option.some as parsed:
                        results.push(parsed.value)
                    Option.none:
                        pass
            start = pos + 1
        pos += 1


## Escape the five XML metacharacters for JUnit attribute/text content.
function xml_escape(value: str) -> string.String:
    var result = string.String.with_capacity(value.len)
    var i: ptr_uint = 0
    while i < value.len:
        let b = value.byte_at(i)
        if b == '&':
            result.append("&amp;")
        else if b == '<':
            result.append("&lt;")
        else if b == '>':
            result.append("&gt;")
        else if b == '"':
            result.append("&quot;")
        else:
            result.push_byte(b)
        i += 1
    return result


function emit_tap(results: ref[vec.Vec[TestResult]]) -> void:
    stdio.print_line("TAP version 13")
    stdio.print_format(c"1..%d\n", int<-results.len())
    var i: ptr_uint = 0
    while i < results.len():
        let rp = results.get(i) else:
            break
        let number = int<-(i + 1)
        unsafe:
            let r = read(rp)
            let name = r.name.as_str()
            match r.status:
                TestStatus.ok:
                    stdio.print_format(c"ok %d - %.*s\n", number, int<-name.len, name.data)
                TestStatus.skip:
                    if r.has_detail:
                        let d = r.detail.as_str()
                        stdio.print_format(
                            c"ok %d - %.*s # SKIP %.*s\n",
                            number,
                            int<-name.len,
                            name.data,
                            int<-d.len,
                            d.data,
                        )
                    else:
                        stdio.print_format(c"ok %d - %.*s # SKIP\n", number, int<-name.len, name.data)
                TestStatus.fail:
                    stdio.print_format(c"not ok %d - %.*s\n", number, int<-name.len, name.data)
                    if r.has_detail:
                        let d = r.detail.as_str()
                        stdio.print_line("  ---")
                        stdio.print_format(c"  message: %.*s\n", int<-d.len, d.data)
                        stdio.print_line("  ...")
        i += 1


function emit_junit(results: ref[vec.Vec[TestResult]]) -> void:
    var failures: ptr_uint = 0
    var skipped: ptr_uint = 0
    var ci: ptr_uint = 0
    while ci < results.len():
        let rp = results.get(ci) else:
            break
        unsafe:
            match read(rp).status:
                TestStatus.fail:
                    failures += 1
                TestStatus.skip:
                    skipped += 1
                TestStatus.ok:
                    pass
        ci += 1

    let total = int<-results.len()
    stdio.print_line("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
    stdio.print_format(
        c"<testsuites tests=\"%d\" failures=\"%d\" skipped=\"%d\">\n",
        total,
        int<-failures,
        int<-skipped,
    )
    stdio.print_format(
        c"  <testsuite name=\"mtc test\" tests=\"%d\" failures=\"%d\" skipped=\"%d\">\n",
        total,
        int<-failures,
        int<-skipped,
    )
    var i: ptr_uint = 0
    while i < results.len():
        let rp = results.get(i) else:
            break
        unsafe:
            let r = read(rp)
            var name_escaped = xml_escape(r.name.as_str())
            let name = name_escaped.as_str()
            match r.status:
                TestStatus.ok:
                    stdio.print_format(c"    <testcase name=\"%.*s\"/>\n", int<-name.len, name.data)
                TestStatus.skip:
                    stdio.print_format(
                        c"    <testcase name=\"%.*s\"><skipped/></testcase>\n",
                        int<-name.len,
                        name.data,
                    )
                TestStatus.fail:
                    var detail_escaped = if r.has_detail: xml_escape(r.detail.as_str()) else: string.String.from_str("failed")
                    let detail = detail_escaped.as_str()
                    stdio.print_format(
                        c"    <testcase name=\"%.*s\"><failure message=\"%.*s\"/></testcase>\n",
                        int<-name.len, name.data,
                        int<-detail.len, detail.data,
                    )
                    detail_escaped.release()
            name_escaped.release()
        i += 1
    stdio.print_line("  </testsuite>")
    stdio.print_line("</testsuites>")


## Parse one `# expect-error: <text>` directive line, returning the expected
## diagnostic substring (a borrowed slice of the line).  None for other lines.
function parse_expect_error_line(line: str) -> Option[str]:
    let trimmed = line.trim_ascii_whitespace()
    if not trimmed.starts_with("#"):
        return Option[str].none
    let after_hash = trimmed.slice(1, trimmed.len - 1).trim_ascii_whitespace()
    if not after_hash.starts_with("expect-error:"):
        return Option[str].none
    let marker_len = 13z
    return Option[str].some(value = after_hash.slice(marker_len, after_hash.len - marker_len).trim_ascii_whitespace())


## Collect every `# expect-error:` expectation in `source` into `out` (borrowed
## slices of `source`).  The presence of any expectation marks a compile-fail
## fixture.
function collect_expect_errors(source: str, sink: ref[vec.Vec[str]]) -> void:
    var start: ptr_uint = 0
    var pos: ptr_uint = 0
    while pos <= source.len:
        if pos == source.len or source.byte_at(pos) == 10:
            if pos > start:
                let line = source.slice(start, pos - start)
                match parse_expect_error_line(line):
                    Option.some as expected:
                        sink.push(expected.value)
                    Option.none:
                        pass
            start = pos + 1
        pos += 1


function is_compile_fail_fixture(source: str) -> bool:
    var expectations = vec.Vec[str].create()
    defer: expectations.release()
    collect_expect_errors(source, ref_of(expectations))
    return expectations.len() > 0


## Run a compile-fail fixture: type-check the file and verify every
## `# expect-error:` substring appears in some error diagnostic.  Returns 0 when
## the expectations are satisfied and 1 otherwise.
function run_compile_fail_file(
    file_path: str,
    source_text: str,
    options: TestRunOptions,
    results: ref[vec.Vec[TestResult]],
) -> int:
    var expected = vec.Vec[str].create()
    defer: expected.release()
    collect_expect_errors(source_text, ref_of(expected))

    var eff_roots = vec.Vec[str].create()
    defer: eff_roots.release()
    var eff_owned = vec.Vec[string.String].create()
    defer: eff_owned.release()
    var ri: ptr_uint = 0
    while ri < options.roots.len:
        unsafe:
            eff_roots.push(read(options.roots.data + ri))
        ri += 1

    # A compile-fail fixture resolves imports exactly like a test runner: the
    # explicit roots, the project/package roots, and the compiler's own `std`
    # root. Without this, a fixture that imports `std.*` reports `module not
    # found` and never reaches the diagnostic it expects.
    main.add_module_roots(file_path, ref_of(eff_roots), ref_of(eff_owned))
    match fs.current_directory():
        Result.success as cwd_payload:
            var cwd = cwd_payload.value
            main.add_module_roots(cwd.as_str(), ref_of(eff_roots), ref_of(eff_owned))
            cwd.release()
        Result.failure as cwd_failure:
            var cwd_error = cwd_failure.error
            cwd_error.release()

    eff_roots.push(path_ops.dirname(file_path))

    # Fixture files run one after another, so the whole check is region-scoped:
    # the program's AST, analyses and diagnostics are reclaimed before the next
    # fixture instead of accumulating for the length of the run.  A single-file
    # run keeps the plain heap: a region's bump allocation is a net loss there.
    if options.scoped:
        var fixture_region = heap_mod.create_region()
        let previous_region = heap_mod.begin_region(ptr_of(fixture_region))
        let verdict = check_compile_fail_expectations(
            file_path,
            expected.as_span(),
            eff_roots.as_span(),
            options.platform,
        )
        heap_mod.end_region(previous_region)
        fixture_region.release_all()
        return report_compile_fail_verdict(file_path, expected.as_span(), verdict, options, results)
    let verdict = check_compile_fail_expectations(file_path, expected.as_span(), eff_roots.as_span(), options.platform)
    return report_compile_fail_verdict(file_path, expected.as_span(), verdict, options, results)


## Print or record one compile-fail fixture's verdict.  The reason is rebuilt
## here from `unmatched_index`, outside any per-file region, so nothing points
## into freed memory.
function report_compile_fail_verdict(
    file_path: str,
    expected: span[str],
    verdict: CompileFailVerdict,
    options: TestRunOptions,
    results: ref[vec.Vec[TestResult]],
) -> int:
    let passed = verdict.outcome == CompileFailOutcome.passed
    var fail_reason = string.String.create()
    defer: fail_reason.release()
    match verdict.outcome:
        CompileFailOutcome.passed:
            pass
        CompileFailOutcome.compiled_cleanly:
            fail_reason.append("expected a compile error, but it compiled cleanly")
        CompileFailOutcome.unmatched:
            let exp = unsafe: read(expected.data + verdict.unmatched_index)
            fail_reason.append("no diagnostic matched ")
            var inspected = debug_text.ruby_inspect(exp)
            fail_reason.append(inspected.as_str())
            inspected.release()

    let machine = options.format != OutputFormat.human
    if machine:
        var name = string.String.from_str(file_path)
        name.append(" (compile-fail)")
        if passed:
            results.push(TestResult(
                name = name,
                status = TestStatus.ok,
                detail = string.String.create(),
                has_detail = false,
            ))
        else:
            results.push(TestResult(
                name = name,
                status = TestStatus.fail,
                detail = string.String.from_str(fail_reason.as_str()),
                has_detail = true,
            ))
    else:
        if passed:
            stdio.print_format(c"ok   - %.*s (compile-fail)\n", int<-file_path.len, file_path.data)
        else:
            let reason = fail_reason.as_str()
            stdio.print_format(
                c"FAIL - %.*s (compile-fail): %.*s\n",
                int<-file_path.len, file_path.data,
                int<-reason.len, reason.data,
            )

    if passed:
        return 0
    return 1


## One compile-fail fixture's verdict.  It carries no borrowed text: the reason
## is rebuilt by the caller from `unmatched_index`, so nothing points into the
## per-file region that is freed before the caller reads it.
enum CompileFailOutcome: ubyte
    passed = 0
    compiled_cleanly = 1
    unmatched = 2


struct CompileFailVerdict:
    outcome: CompileFailOutcome
    unmatched_index: ptr_uint


## Type-check one fixture and compare its error diagnostics against the
## fixture's `# expect-error:` list.  Runs inside the caller's region, so the
## loaded program is reclaimed with it; only the outcome crosses the boundary.
function check_compile_fail_expectations(
    file_path: str,
    expected: span[str],
    eff_roots: span[str],
    platform: resolver.Platform,
) -> CompileFailVerdict:
    var program = loader.check_program(file_path, eff_roots, platform)
    defer: program.release()

    var error_msgs = vec.Vec[str].create()
    defer: error_msgs.release()
    var di: ptr_uint = 0
    while di < program.diagnostics.len():
        let dp = program.diagnostics.get(di) else:
            break
        unsafe:
            if read(dp).severity == "error":
                error_msgs.push(read(dp).message.as_str())
        di += 1

    if error_msgs.len() == 0:
        let lowering_outcome = driver_mod.lower_checked(program)
        if lowering_outcome.failed:
            let diag_count = lowering.outcome_diagnostic_count(lowering_outcome)
            if diag_count > 0:
                var ldi: ptr_uint = 0
                while ldi < diag_count:
                    error_msgs.push(lowering.outcome_diagnostic_message(lowering_outcome, ldi))
                    ldi += 1
            else:
                error_msgs.push(lowering_outcome.error.message)

    if error_msgs.len() == 0:
        return CompileFailVerdict(outcome = CompileFailOutcome.compiled_cleanly, unmatched_index = 0)
    var ei: ptr_uint = 0
    while ei < expected.len:
        let exp = unsafe: read(expected.data + ei)
        var found = false
        var mi: ptr_uint = 0
        while mi < error_msgs.len():
            let mp = error_msgs.get(mi) else:
                break
            if unsafe: read(mp).contains_substring(exp):
                found = true
                break
            mi += 1
        if not found:
            return CompileFailVerdict(outcome = CompileFailOutcome.unmatched, unmatched_index = ei)
        ei += 1
    return CompileFailVerdict(outcome = CompileFailOutcome.passed, unmatched_index = 0)


## Runner settings shared by the directory and single-file paths.
struct TestRunOptions:
    roots: span[str]
    name_filter: Option[str]
    timeout_seconds: ptr_uint
    memory_mb: ptr_uint
    jobs: ptr_uint
    sanitize: bool
    format: OutputFormat
    cc: str
    profile: str
    platform: resolver.Platform
    locked: bool
    ## True when the run covers more than one file: compile-fail fixtures then
    ## compile inside a per-file heap region (a single-file run keeps the plain
    ## heap, where a region's bump allocation only inflates the peak).
    scoped: bool


## How a discovered test file runs (`TestFileKind.lex_error` aborts the run:
## the host's discovery rescues parse errors but lets a LexError escape).
enum TestFileKind: ubyte
    none = 0
    test = 1
    compile_fail = 2
    lex_error = 3
    parse_error = 4


## Test-limit flags extracted before the build-option pass.
struct TestLimitFlags:
    name_filter: Option[str]
    timeout_seconds: ptr_uint
    memory_mb: ptr_uint
    jobs: ptr_uint
    format: OutputFormat
    sanitize: bool
    ## Internal: a worker shard manifest written by the parent of a parallel
    ## run (`mtc test --jobs N`).  Not documented and not intended for users;
    ## it makes the worker run exactly the listed files with directory-run
    ## semantics.
    worker_manifest: Option[str]


## Build-pass flags consumed by the test runner.
struct TestBuildFlags:
    cc: str
    profile: str
    platform: resolver.Platform
    locked: bool
    frozen: bool


## The host extracts the test-limit flags first (`extract_test_limit_flags!`),
## so an invalid --timeout/--mem/--jobs/-n/--format is reported before an
## unknown build option even when it appears later on the command line.
function parse_test_limit_flags(args: span[str], remaining: ref[vec.Vec[str]]) -> Option[TestLimitFlags]:
    var parsed = TestLimitFlags(
        name_filter = Option[str].none,
        timeout_seconds = 30,
        memory_mb = 1024,
        jobs = 1,
        format = OutputFormat.human,
        sanitize = false,
        worker_manifest = Option[str].none,
    )
    var ai: ptr_uint = 1
    while ai < args.len:
        let arg = args[ai]
        if arg == "-n" or arg == "--name":
            if ai + 1 >= args.len:
                main.eprint_line("-n requires a name substring")
                return Option[TestLimitFlags].none
            parsed.name_filter = Option[str].some(value = args[ai + 1])
            ai += 2
            continue
        if arg == "--timeout":
            if ai + 1 >= args.len:
                main.eprint_line("--timeout requires a positive integer (seconds)")
                return Option[TestLimitFlags].none
            let seconds = main.parse_positive_int(args[ai + 1]) else:
                main.eprint_line("--timeout requires a positive integer (seconds)")
                return Option[TestLimitFlags].none
            parsed.timeout_seconds = seconds
            ai += 2
            continue
        if arg == "--mem":
            if ai + 1 >= args.len:
                main.eprint_line("--mem requires a positive integer (megabytes)")
                return Option[TestLimitFlags].none
            let megabytes = main.parse_positive_int(args[ai + 1]) else:
                main.eprint_line("--mem requires a positive integer (megabytes)")
                return Option[TestLimitFlags].none
            parsed.memory_mb = megabytes
            ai += 2
            continue
        if arg == "--jobs":
            if ai + 1 >= args.len:
                main.eprint_line("--jobs requires a positive integer")
                return Option[TestLimitFlags].none
            let count = main.parse_positive_int(args[ai + 1]) else:
                main.eprint_line("--jobs requires a positive integer")
                return Option[TestLimitFlags].none
            parsed.jobs = count
            ai += 2
            continue
        if arg == "--worker-manifest":
            # Internal shard protocol (`--jobs N` re-exec); never in the help.
            if ai + 1 >= args.len:
                main.eprint_line("--worker-manifest requires a path")
                return Option[TestLimitFlags].none
            parsed.worker_manifest = Option[str].some(value = args[ai + 1])
            ai += 2
            continue
        if arg == "--format":
            if ai + 1 >= args.len:
                main.eprint_line("--format must be human, tap, or junit")
                return Option[TestLimitFlags].none
            let fmt_name = args[ai + 1]
            if fmt_name == "human":
                parsed.format = OutputFormat.human
            else if fmt_name == "tap":
                parsed.format = OutputFormat.tap
            else if fmt_name == "junit":
                parsed.format = OutputFormat.junit
            else:
                main.eprint_line("--format must be human, tap, or junit")
                return Option[TestLimitFlags].none
            ai += 2
            continue
        if arg == "--sanitize":
            parsed.sanitize = true
            ai += 1
            continue
        if arg == "--":
            var rest = ai
            while rest < args.len:
                read(remaining).push(args[rest])
                rest += 1
            break
        read(remaining).push(arg)
        ai += 1
    return Option[TestLimitFlags].some(value = parsed)


## Parse the remaining test arguments: module roots, positional operands, and
## the build-pass flags the host accepts for a test build.
function parse_test_build_flags(
    remaining: ref[vec.Vec[str]],
    roots: ref[vec.Vec[str]],
    positional: ref[vec.Vec[str]],
) -> Option[TestBuildFlags]:
    var parsed = TestBuildFlags(
        cc = "cc",
        profile = "debug",
        platform = resolver.Platform.linux,
        locked = false,
        frozen = false,
    )
    var bi: ptr_uint = 0
    while bi < read(remaining).len():
        let arg_ptr = read(remaining).get(bi) else:
            break
        let arg = unsafe: read(arg_ptr)
        if arg == "-I" or arg == "--include-path":
            if bi + 1 >= read(remaining).len():
                main.eprint_line("missing value for -I")
                bi += 1
                continue
            let value_ptr = read(remaining).get(bi + 1) else:
                main.eprint_line("missing value for -I")
                break
            read(roots).push(unsafe: read(value_ptr))
            bi += 2
            continue
        if arg == "--":
            var rest = bi + 1
            while rest < read(remaining).len():
                let rest_ptr = read(remaining).get(rest) else:
                    break
                read(positional).push(unsafe: read(rest_ptr))
                rest += 1
            break
        if (
            arg == "-o"
            or arg == "--output"
            or arg == "--keep-c"
            or arg == "--cc"
            or arg == "--profile"
            or arg == "--platform"
        ):
            if bi + 1 >= read(remaining).len():
                eprint_missing_option_value(arg)
                return Option[TestBuildFlags].none
            let value_ptr = read(remaining).get(bi + 1) else:
                eprint_missing_option_value(arg)
                return Option[TestBuildFlags].none
            let value = unsafe: read(value_ptr)
            if arg == "--cc":
                parsed.cc = value
            else if arg == "--profile":
                if not value == "debug" and not value == "release":
                    var bad_profile = string.String.create()
                    defer: bad_profile.release()
                    bad_profile.append("unknown profile ")
                    bad_profile.append(value)
                    bad_profile.append("; expected debug|release")
                    main.eprint_line(bad_profile.as_str())
                    return Option[TestBuildFlags].none
                parsed.profile = value
            else if arg == "--platform":
                if value == "linux":
                    parsed.platform = resolver.Platform.linux
                else if value == "windows":
                    parsed.platform = resolver.Platform.windows
                else if value == "wasm":
                    parsed.platform = resolver.Platform.wasm
                else if value == "android":
                    main.eprint_line("mtc test does not support --platform android")
                    return Option[TestBuildFlags].none
                else:
                    var bad_platform = string.String.create()
                    defer: bad_platform.release()
                    bad_platform.append("unknown platform ")
                    bad_platform.append(value)
                    bad_platform.append("; expected linux|windows|wasm|android")
                    main.eprint_line(bad_platform.as_str())
                    return Option[TestBuildFlags].none
            bi += 2
            continue
        if arg == "--kind":
            if bi + 1 >= read(remaining).len():
                eprint_missing_option_value(arg)
                return Option[TestBuildFlags].none
            let kind_ptr = read(remaining).get(bi + 1) else:
                eprint_missing_option_value(arg)
                return Option[TestBuildFlags].none
            let kind_name = unsafe: read(kind_ptr)
            if not is_known_build_kind(kind_name):
                var bad_kind = string.String.create()
                defer: bad_kind.release()
                bad_kind.append("unknown build kind ")
                bad_kind.append(kind_name)
                bad_kind.append("; expected executable|static|shared")
                main.eprint_line(bad_kind.as_str())
                cli_help.print_usage(true)
                return Option[TestBuildFlags].none
            bi += 2
            continue
        if arg == "--locked":
            parsed.locked = true
            bi += 1
            continue
        if arg == "--frozen":
            parsed.locked = true
            parsed.frozen = true
            bi += 1
            continue
        if (
            arg == "--bundle"
            or arg == "--archive"
            or arg == "--no-cache"
            or arg == "--timings"
            or arg == "--debug-guards"
            or arg == "--no-debug-guards"
        ):
            bi += 1
            continue
        if arg.starts_with("-"):
            var unknown_opt = string.String.create()
            defer: unknown_opt.release()
            unknown_opt.append("unknown build option ")
            unknown_opt.append(arg)
            main.eprint_line(unknown_opt.as_str())
            cli_help.print_usage(true)
            return Option[TestBuildFlags].none
        read(positional).push(arg)
        bi += 1
    return Option[TestBuildFlags].some(value = parsed)


## Discover and run @[test] functions from a file or directory.  Scans all .mt
## files, synthesizes a runner per file, builds and runs it in-process under a
## timeout/memory sandbox.  With --format tap|junit the per-test outcomes are
## re-emitted in the machine-readable format instead of the human summary.
## `--jobs N` runs contiguous shards of files in isolated worker processes; the
## parent owns discovery, file order, the summary and the TAP/JUnit document.
public function test_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positional = vec.Vec[str].create()
    defer: positional.release()
    var remaining = vec.Vec[str].create()
    defer: remaining.release()

    let limit_flags = parse_test_limit_flags(args, ref_of(remaining)) else:
        return 1
    let build_flags = parse_test_build_flags(ref_of(remaining), ref_of(roots), ref_of(positional)) else:
        return 1

    # Internal shard worker: the manifest is the discovered file list, and every
    # entry runs with directory-run semantics (`scoped`, build errors folded into
    # the file's row).  The parent owns discovery, output order and the summary.
    match limit_flags.worker_manifest:
        Option.some as manifest:
            let worker_options = TestRunOptions(
                roots = roots.as_span(),
                name_filter = limit_flags.name_filter,
                timeout_seconds = limit_flags.timeout_seconds,
                memory_mb = limit_flags.memory_mb,
                jobs = 1,
                sanitize = limit_flags.sanitize,
                format = limit_flags.format,
                cc = build_flags.cc,
                profile = build_flags.profile,
                platform = build_flags.platform,
                locked = build_flags.locked,
                scoped = true,
            )
            return run_test_manifest(manifest.value, worker_options)
        Option.none:
            pass

    var cwd_owner = string.String.create()
    defer: cwd_owner.release()
    var path: str = ""
    let first_positional = positional.get(0)
    if first_positional != null:
        path = unsafe: read(first_positional)
    else:
        match fs.current_directory():
            Result.success as cwd_payload:
                var package_path = path_ops.join(cwd_payload.value.as_str(), "package.toml")
                let has_package = fs.exists(package_path.as_str())
                package_path.release()
                if has_package:
                    cwd_owner.append(cwd_payload.value.as_str())
                    path = cwd_owner.as_str()
                else:
                    cwd_payload.value.release()
            Result.failure:
                pass
        if path.len == 0:
            main.eprint_line("missing source file path")
            cli_help.print_usage(true)
            return 1

    if build_flags.frozen:
        match package_lock.ensure_current(path, true):
            Result.failure as check_failure:
                var message = check_failure.error
                main.eprint_line(message.as_str())
                message.release()
                return 1
            Result.success:
                pass

    let options = TestRunOptions(
        roots = roots.as_span(),
        name_filter = limit_flags.name_filter,
        timeout_seconds = limit_flags.timeout_seconds,
        memory_mb = limit_flags.memory_mb,
        jobs = limit_flags.jobs,
        sanitize = limit_flags.sanitize,
        format = limit_flags.format,
        cc = build_flags.cc,
        profile = build_flags.profile,
        platform = build_flags.platform,
        locked = build_flags.locked,
        scoped = fs.is_directory(path),
    )

    if fs.is_directory(path):
        return run_test_directory(path, options)
    if fs.exists(path):
        return run_test_file_path(path, options)

    var not_found = string.String.create()
    defer: not_found.release()
    not_found.append("mtc test: not a file or directory: ")
    not_found.append(path)
    main.eprint_line(not_found.as_str())
    return 1


## One file operand: the host's `dispatch_test_run` file branch.  A compile-fail
## fixture runs alone; a normal file must lex and parse before its tests run.
function run_test_file_path(path: str, options: TestRunOptions) -> int:
    match fs.read_text(path):
        Result.failure:
            var cannot_read = string.String.create()
            defer: cannot_read.release()
            cannot_read.append("error: cannot read '")
            cannot_read.append(path)
            cannot_read.append("'")
            main.eprint_line(cannot_read.as_str())
            return 1
        Result.success as content_payload:
            var source = content_payload.value
            defer: source.release()
            let source_text = source.as_str()
            var rc: int = 0
            if is_compile_fail_fixture(source_text):
                var results = vec.Vec[TestResult].create()
                defer: release_test_results(ref_of(results))
                rc = run_compile_fail_file(path, source_text, options, ref_of(results))
                emit_machine_output(options.format, ref_of(results))
                return rc

            var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
            defer: lex_diags.release()
            let _tokens = lexer_mod.lex_reporting(source_text, ref_of(lex_diags))
            if lex_diags.len() > 0:
                main.print_lex_diagnostics(path, source_text, lex_diags.as_span())
                return 1

            var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
            defer: parse_diags.release()
            let _file = parser.parse_source(source_text, ref_of(parse_diags))
            if parse_diags.len() > 0:
                main.print_parse_diagnostics(path, source_text, parse_diags.as_span())
                return 1

            var results = vec.Vec[TestResult].create()
            defer: release_test_results(ref_of(results))
            let outcome = run_tests_from_source(path, source_text, options, false, ref_of(results))
            # The host lets a build failure escape the file operand: no machine
            # report is emitted, only the one diagnostic line.
            if outcome == TestFileOutcome.build_error:
                return 1
            emit_machine_output(options.format, ref_of(results))
            if outcome == TestFileOutcome.test_failed:
                return 1
            return 0


## Emit TAP/JUnit for a completed run; human mode prints nothing extra.
function emit_machine_output(format: OutputFormat, results: ref[vec.Vec[TestResult]]) -> void:
    if format == OutputFormat.tap:
        emit_tap(results)
    else if format == OutputFormat.junit:
        emit_junit(results)


## Discover every test file (the host's `discover_test_files`) and only then
## run them, so a lex error anywhere in the tree aborts before any file's
## output, as the host's discovery pass does.
## True for a file this command generates: `<dir>/__mt_test_runner_<pid>[.mt]`.
##
## Checked by basename so a directory operand that contains the generator's output
## cannot feed it back in as an input.
function is_generated_runner(path: str) -> bool:
    let base = path_ops.basename(path)
    if not base.starts_with("__mt_test_runner_"):
        return false
    return true


## Run one discovered file with directory-run semantics: a compile-fail
## fixture gets its expectation check, a test file gets a synthesized runner.
## The caller owns the human-mode header; machine mode records rows in
## `results`.  Returns 0 on success, 1 when the file failed.
function run_discovered_file(
    entry_name: str,
    kind: TestFileKind,
    options: TestRunOptions,
    results: ref[vec.Vec[TestResult]],
) -> int:
    match fs.read_text(entry_name):
        Result.success as content:
            var source = content.value
            defer: source.release()
            # The header precedes the file's results, and a file that fails
            # validation still shows it (the old directory loop printed it after
            # a successful read, before running the file).
            if options.format == OutputFormat.human:
                stdio.print_format(c"# %.*s\n", int<-entry_name.len, entry_name.data)
            if kind == TestFileKind.compile_fail:
                return run_compile_fail_file(entry_name, source.as_str(), options, results)
            let outcome = run_tests_from_source(
                entry_name,
                source.as_str(),
                options,
                true,
                results,
            )
            return if outcome == TestFileOutcome.ok: 0 else: 1
        Result.failure as read_err:
            var em = read_err.error
            em.release()
            return 1


## The sequential directory loop.  Returns the number of failed files.  Human
## headers are printed here, before the file runs, so a file that fails
## validation still shows its header.
function run_discovered_serial(
    entries: ref[fs.Entries],
    discovered: ref[vec.Vec[ptr_uint]],
    kinds: ref[vec.Vec[TestFileKind]],
    options: TestRunOptions,
    results: ref[vec.Vec[TestResult]],
) -> ptr_uint:
    var failed: ptr_uint = 0
    var run_index: ptr_uint = 0
    while run_index < discovered.len():
        let discovered_ptr = discovered.get(run_index) else:
            break
        let entry_index = unsafe: read(discovered_ptr)
        let entry_name = entries.get(entry_index) else:
            break
        let kind_ptr = kinds.get(run_index) else:
            break
        let kind = unsafe: read(kind_ptr)
        if run_discovered_file(entry_name, kind, options, results) != 0:
            failed += 1
        run_index += 1
    return failed


## `tap`/`junit`/`human` as the CLI spells it (`--format` takes these names).
function format_option_name(format: OutputFormat) -> str:
    match format:
        OutputFormat.tap:
            return "tap"
        OutputFormat.junit:
            return "junit"
        _:
            return "human"


## The running compiler (`/proc/self/exe`), or `mtc` from PATH when the link is
## unavailable.  Worker shards must run the same binary as the parent.
function self_executable() -> string.String:
    match fs.canonicalize("/proc/self/exe"):
        Result.success as exe:
            return exe.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            return string.String.from_str("mtc")


## Escape a worker-protocol field: backslash, tab, CR and LF.  Names are
## identifiers or paths and details are first lines, but stderr text can carry
## any of them.
function append_worker_escaped(buf: ref[string.String], text: str) -> void:
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if b == 92:
            read(buf).append("\\\\")
        else if b == 9:
            read(buf).append("\\t")
        else if b == 10:
            read(buf).append("\\n")
        else if b == 13:
            read(buf).append("\\r")
        else:
            read(buf).push_byte(b)
        i += 1


## Inverse of [[append_worker_escaped]]; the caller owns the result.
function unescape_worker_text(text: str) -> string.String:
    var buf = string.String.with_capacity(text.len)
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if b == 92 and i + 1 < text.len:
            i += 1
            let escaped = text.byte_at(i)
            if escaped == 't':
                buf.push_byte(9)
            else if escaped == 'n':
                buf.push_byte(10)
            else if escaped == 'r':
                buf.push_byte(13)
            else:
                buf.push_byte(escaped)
        else:
            buf.push_byte(b)
        i += 1
    return buf


## One `@mtc-test-row` line per parsed result.  The parent decodes these into
## `TestResult` and emits the requested TAP/JUnit document exactly once.
function emit_worker_rows(results: ref[vec.Vec[TestResult]]) -> void:
    var i: ptr_uint = 0
    while i < results.len():
        let result_ptr = results.get(i) else:
            break
        unsafe:
            let result = read(result_ptr)
            var line = string.String.create()
            line.append("@mtc-test-row\t")
            match result.status:
                TestStatus.ok:
                    line.push_byte('0')
                TestStatus.skip:
                    line.push_byte('1')
                TestStatus.fail:
                    line.push_byte('2')
            line.push_byte('\t')
            append_worker_escaped(ref_of(line), result.name.as_str())
            line.push_byte('\t')
            if result.has_detail:
                append_worker_escaped(ref_of(line), result.detail.as_str())
            line.push_byte('\n')
            stdio.print_format(c"%.*s", int<-line.len, line.data)
            line.release()
        i += 1


## Decimal worker count, including zero.  `parse_positive_int` rejects 0, and a
## shard's `failed` count is legitimately zero.
function parse_worker_count(text: str) -> ptr_uint:
    var value: ptr_uint = 0
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if b < 48 or b > 57:
            return 0
        value = value * 10 + ptr_uint<-(int<-b - 48)
        i += 1
    return value


## Find the shard trailer line and return its two counts.  False when the worker
## died before printing it.
function parse_worker_totals(stdout: str, files: ref[ptr_uint], failed: ref[ptr_uint]) -> bool:
    var start: ptr_uint = 0
    var pos: ptr_uint = 0
    while pos <= stdout.len:
        if pos == stdout.len or stdout.byte_at(pos) == 10:
            let line = stdout.slice(start, pos - start)
            if line.starts_with("@mtc-test-shard\t"):
                let rest = line.slice(16, line.len - 16)
                match rest.find_substring("\t"):
                    Option.some as tab:
                        let files_text = rest.slice(0, tab.value)
                        let failed_text = rest.slice(tab.value + 1, rest.len - tab.value - 1)
                        read(files) = parse_worker_count(files_text)
                        read(failed) = parse_worker_count(failed_text)
                        return true
                    Option.none:
                        return false
            start = pos + 1
        pos += 1
    return false


## Decode `@mtc-test-row` lines into `results`, in worker (and therefore file)
## order.
function append_worker_rows(stdout: str, results: ref[vec.Vec[TestResult]]) -> void:
    var start: ptr_uint = 0
    var pos: ptr_uint = 0
    while pos <= stdout.len:
        if pos == stdout.len or stdout.byte_at(pos) == 10:
            let line = stdout.slice(start, pos - start)
            if line.starts_with("@mtc-test-row\t"):
                append_one_worker_row(line, results)
            start = pos + 1
        pos += 1


function append_one_worker_row(line: str, results: ref[vec.Vec[TestResult]]) -> void:
    # `@mtc-test-row\t<status>\t<name>\t<detail>`
    let rest = line.slice(14, line.len - 14)
    if rest.len < 3:
        return
    let status_byte = rest.byte_at(0)
    if rest.byte_at(1) != 9:
        return
    let fields = rest.slice(2, rest.len - 2)
    var name_text: str = fields
    var detail_text: str = ""
    match fields.find_substring("\t"):
        Option.some as tab:
            name_text = fields.slice(0, tab.value)
            detail_text = fields.slice(tab.value + 1, fields.len - tab.value - 1)
        Option.none:
            pass
    var status = TestStatus.fail
    if status_byte == '0':
        status = TestStatus.ok
    else if status_byte == '1':
        status = TestStatus.skip
    var name = unescape_worker_text(name_text)
    var detail = unescape_worker_text(detail_text)
    read(results).push(TestResult(
        name = name,
        status = status,
        detail = detail,
        has_detail = detail_text.len > 0,
    ))


## The bytes a human-mode worker printed before its trailer line.  The trailer
## is the last line and carries the parent's file/failure counts only.
function strip_worker_trailer(stdout: str) -> str:
    match stdout.find_substring("@mtc-test-shard\t"):
        Option.some as marker:
            if marker.value == 0:
                return ""
            # The marker starts its own line; the preceding byte is the newline
            # that ends the last visible line.
            return stdout.slice(0, marker.value)
        Option.none:
            return stdout


## Emit the machine document or the human summary, then choose the exit status.
function finish_test_directory(
    directory: str,
    file_count: ptr_uint,
    failed: ptr_uint,
    options: TestRunOptions,
    results: ref[vec.Vec[TestResult]],
) -> int:
    if options.format != OutputFormat.human:
        emit_machine_output(options.format, results)
        if failed > 0:
            return 1
        return 0

    if file_count == 0:
        match options.name_filter:
            Option.some as needle:
                stdio.print_format(
                    c"no tests matched -n '%.*s' under %.*s\n",
                    int<-needle.value.len, needle.value.data,
                    int<-directory.len, directory.data,
                )
            Option.none:
                stdio.print_format(
                    c"no @[test] functions or # expect-error: fixtures found under %.*s\n",
                    int<-directory.len, directory.data,
                )
        return 0

    stdio.print_line("")
    stdio.print_format(c"%d test file(s), %d failed\n", int<-file_count, int<-failed)
    if failed > 0:
        return 1
    return 0


## Run the discovered files in `jobs` contiguous shards, one isolated compiler
## process per shard.  Shards are contiguous so concatenating their output (and
## appending their decoded machine rows) preserves the sequential file order.
## Each worker runs the same binary with the parent's options; the parent owns
## discovery, the summary and the machine document.
function run_test_directory_parallel(
    entries: ref[fs.Entries],
    discovered: ref[vec.Vec[ptr_uint]],
    kinds: ref[vec.Vec[TestFileKind]],
    directory: str,
    options: TestRunOptions,
    results: ref[vec.Vec[TestResult]],
) -> int:
    let file_count = discovered.len()
    let machine = options.format != OutputFormat.human

    match fs.create_temporary_directory_in_system_temp("mtc-test-shards-"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            # A missing temp dir is not a test failure; fall back to the
            # sequential path rather than losing the run.
            let fallback_failed = run_discovered_serial(entries, discovered, kinds, options, results)
            return finish_test_directory(directory, file_count, fallback_failed, options, results)
        Result.success as dir_payload:
            var shard_dir = dir_payload.value
            defer: shard_dir.release()
            defer:
                match fs.remove_tree(shard_dir.as_str()):
                    Result.success:
                        pass
                    Result.failure:
                        pass

            var shard_count = options.jobs
            if shard_count > file_count:
                shard_count = file_count
            var base = file_count / shard_count
            var remainder = file_count % shard_count

            var manifests = vec.Vec[string.String].create()
            defer:
                var mi: ptr_uint = 0
                while mi < manifests.len():
                    let mp = manifests.get(mi) else:
                        break
                    unsafe: read(mp).release()
                    mi += 1
                manifests.release()
            var shard_sizes = vec.Vec[ptr_uint].create()
            defer: shard_sizes.release()

            var self_bin = self_executable()
            defer: self_bin.release()

            var command_sets = vec.Vec[vec.Vec[str]].create()
            defer:
                var ci: ptr_uint = 0
                while ci < command_sets.len():
                    let cp = command_sets.get(ci) else:
                        break
                    unsafe: read(cp).release()
                    ci += 1
                command_sets.release()
            var batch = vec.Vec[process.BatchCommand].create()
            defer: batch.release()

            var start_index: ptr_uint = 0
            var shard_index: ptr_uint = 0
            while shard_index < shard_count:
                var size = base
                if shard_index < remainder:
                    size += 1
                var manifest_text = string.String.create()
                var fi: ptr_uint = 0
                while fi < size:
                    let list_index = start_index + fi
                    let discovered_ptr = discovered.get(list_index) else:
                        break
                    let entry_index = unsafe: read(discovered_ptr)
                    let entry_name = entries.get(entry_index) else:
                        break
                    let kind_ptr = kinds.get(list_index) else:
                        break
                    let kind = unsafe: read(kind_ptr)
                    if kind == TestFileKind.compile_fail:
                        manifest_text.push_byte('c')
                    else:
                        manifest_text.push_byte('t')
                    manifest_text.push_byte('\t')
                    manifest_text.append(entry_name)
                    manifest_text.push_byte('\n')
                    fi += 1

                var manifest_path = path_ops.join(shard_dir.as_str(), "shard-")
                var index_text = main.ptr_uint_to_str(shard_index)
                manifest_path.append(index_text)
                match fs.write_text(manifest_path.as_str(), manifest_text.as_str()):
                    Result.success:
                        pass
                    Result.failure as write_failure:
                        var write_error = write_failure.error
                        write_error.release()
                        manifest_text.release()
                        manifest_path.release()
                        var fallback = run_discovered_serial(entries, discovered, kinds, options, results)
                        return if fallback > 0: 1 else: 0
                manifest_text.release()

                var command = vec.Vec[str].create()
                command.push(self_bin.as_str())
                command.push("test")
                command.push("--worker-manifest")
                command.push(manifest_path.as_str())
                command.push("--jobs")
                command.push("1")
                command.push("--timeout")
                command.push(main.ptr_uint_to_str(options.timeout_seconds))
                command.push("--mem")
                command.push(main.ptr_uint_to_str(options.memory_mb))
                command.push("--format")
                command.push(format_option_name(options.format))
                command.push("--cc")
                command.push(options.cc)
                command.push("--profile")
                command.push(options.profile)
                command.push("--platform")
                command.push(main.platform_label(options.platform))
                if options.locked:
                    command.push("--locked")
                if options.sanitize:
                    command.push("--sanitize")
                var ri: ptr_uint = 0
                while ri < options.roots.len:
                    command.push("-I")
                    unsafe: command.push(read(options.roots.data + ri))
                    ri += 1
                command_sets.push(command)
                batch.push(process.BatchCommand(command = command.as_span(), cwd = Option[str].none))
                manifests.push(manifest_path)
                shard_sizes.push(size)
                start_index += size
                shard_index += 1

            match process.capture_batch(batch.as_span(), shard_count):
                Result.failure as capture_failure:
                    var capture_error = capture_failure.error
                    main.eprint_message(capture_error.message.as_str())
                    capture_error.release()
                    return 1
                Result.success as payload:
                    var captured = payload.value
                    defer: release_worker_captures(ref_of(captured))
                    var total_failed: ptr_uint = 0
                    var si: ptr_uint = 0
                    while si < captured.len():
                        let result_ptr = captured.get(si) else:
                            break
                        let captured_result = unsafe: read(result_ptr)
                        let shard_stdout = captured_result.stdout.as_str()
                        let shard_stderr = captured_result.stderr.as_str()
                        if machine:
                            append_worker_rows(shard_stdout, results)
                        else:
                            let visible = strip_worker_trailer(shard_stdout)
                            stdio.print_format(c"%.*s", int<-visible.len, visible.data)
                        if shard_stderr.len > 0:
                            main.eprint_message(shard_stderr)
                        var shard_files: ptr_uint = 0
                        var shard_failed: ptr_uint = 0
                        if parse_worker_totals(shard_stdout, ref_of(shard_files), ref_of(shard_failed)):
                            total_failed += shard_failed
                        else:
                            # The worker died before its trailer; every file in
                            # its shard is unaccounted for, so fail the run.
                            let size_ptr = shard_sizes.get(si) else:
                                break
                            total_failed += unsafe: read(size_ptr)
                            var worker_error = string.String.create()
                            var shard_text = main.ptr_uint_to_str(si)
                            worker_error.append("test worker ")
                            worker_error.append(shard_text)
                            worker_error.append(" crashed before reporting")
                            main.eprint_message(worker_error.as_str())
                            worker_error.release()
                        si += 1
                    return finish_test_directory(directory, file_count, total_failed, options, results)


function run_test_directory(directory: str, options: TestRunOptions) -> int:
    var results = vec.Vec[TestResult].create()
    defer: release_test_results(ref_of(results))

    match fs.list_files_recursive(directory):
        Result.success as entries_payload:
            var entries = entries_payload.value
            defer: entries.release()

            var discovered = vec.Vec[ptr_uint].create()
            defer: discovered.release()
            var kinds = vec.Vec[TestFileKind].create()
            defer: kinds.release()

            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.some as name_payload:
                        let entry_name = name_payload.value
                        # Skip this command's own generated runner.  A run that
                        # crashes before its cleanup leaves one behind, and
                        # discovering it would make every later run report a
                        # spurious failure ("a test file must not define 'main'").
                        if entry_name.ends_with(".mt") and not is_generated_runner(entry_name):
                            match fs.read_text(entry_name):
                                Result.success as content:
                                    var source = content.value
                                    let kind = classify_test_file(entry_name, source.as_str(), options.name_filter)
                                    source.release()
                                    if kind == TestFileKind.lex_error or kind == TestFileKind.parse_error:
                                        return 1
                                    if kind != TestFileKind.none:
                                        discovered.push(index)
                                        kinds.push(kind)
                                Result.failure as read_err:
                                    var em = read_err.error
                                    em.release()
                    Option.none:
                        pass
                index += 1

            let file_count = discovered.len()
            if options.jobs > 1 and file_count > 1:
                return run_test_directory_parallel(
                    ref_of(entries),
                    ref_of(discovered),
                    ref_of(kinds),
                    directory,
                    options,
                    ref_of(results),
                )

            let failed = run_discovered_serial(
                ref_of(entries), ref_of(discovered), ref_of(kinds), options, ref_of(results)
            )
            return finish_test_directory(directory, file_count, failed, options, ref_of(results))
        Result.failure as failure_payload:
            var err = failure_payload.error
            defer: err.release()
            stdio.print_format(c"error: cannot list directory %.*s\n", int<-directory.len, directory.data)
            return 1


## Internal worker: run the files in a shard manifest exactly as the directory
## loop would, with directory-run semantics.  Machine mode prints rows for the
## parent to re-emit; both modes end with a counts trailer the parent strips.
function run_test_manifest(manifest_path: str, options: TestRunOptions) -> int:
    match fs.read_text(manifest_path):
        Result.failure as failure:
            var error = failure.error
            error.release()
            main.eprint_line("mtc test: cannot read the worker manifest")
            return 1
        Result.success as content_payload:
            var content = content_payload.value
            defer: content.release()

            var paths = vec.Vec[string.String].create()
            defer:
                var pi: ptr_uint = 0
                while pi < paths.len():
                    let pp = paths.get(pi) else:
                        break
                    unsafe: read(pp).release()
                    pi += 1
                paths.release()
            var kinds = vec.Vec[TestFileKind].create()
            defer: kinds.release()

            var pos: ptr_uint = 0
            var start: ptr_uint = 0
            let text = content.as_str()
            while pos <= text.len:
                if pos == text.len or text.byte_at(pos) == 10:
                    let line = text.slice(start, pos - start)
                    if line.len >= 3 and line.byte_at(1) == 9:
                        let kind = if line.byte_at(0) == 'c': TestFileKind.compile_fail else: TestFileKind.test
                        paths.push(string.String.from_str(line.slice(2, line.len - 2)))
                        kinds.push(kind)
                    start = pos + 1
                pos += 1

            var results = vec.Vec[TestResult].create()
            defer: release_test_results(ref_of(results))
            let machine = options.format != OutputFormat.human
            var failed: ptr_uint = 0
            var i: ptr_uint = 0
            while i < paths.len():
                let path_ptr = paths.get(i) else:
                    break
                let path = unsafe: read(path_ptr).as_str()
                let kind_ptr = kinds.get(i) else:
                    break
                let kind = unsafe: read(kind_ptr)
                if run_discovered_file(path, kind, options, ref_of(results)) != 0:
                    failed += 1
                i += 1

            if machine:
                emit_worker_rows(ref_of(results))
            stdio.print_format(
                c"@mtc-test-shard\t%d\t%d\n",
                int<-paths.len(),
                int<-failed,
            )
            if failed > 0:
                return 1
            return 0


## The host's `classify_test_file`: a `# expect-error:` fixture (basename
## matches the filter) or a parseable file declaring a matching @[test]
## function.  Lex and parse errors are printed and abort the run.
function classify_test_file(path: str, source: str, name_filter: Option[str]) -> TestFileKind:
    if is_compile_fail_fixture(source):
        if matches_name_filter(basename_without_mt(path), name_filter):
            return TestFileKind.compile_fail
        return TestFileKind.none

    var lex_diags = vec.Vec[token_mod.LexDiagnostic].create()
    defer: lex_diags.release()
    let _tokens = lexer_mod.lex_reporting(source, ref_of(lex_diags))
    if lex_diags.len() > 0:
        main.print_lex_diagnostics(path, source, lex_diags.as_span())
        return TestFileKind.lex_error

    var diags = vec.Vec[pstate.ParseDiagnostic].create()
    defer: diags.release()
    let file = parser.parse_source(source, ref_of(diags))
    if diags.len() > 0:
        main.print_parse_diagnostics(path, source, diags.as_span())
        return TestFileKind.parse_error

    var di: ptr_uint = 0
    while di < file.declarations.len:
        unsafe:
            match read(file.declarations.data + di):
                ast.Decl.decl_function as fun:
                    if has_test_attribute(fun.attributes) and matches_name_filter(fun.name, name_filter):
                        return TestFileKind.test
                _:
                    pass
        di += 1
    return TestFileKind.none


function basename_without_mt(path: str) -> str:
    let name = path_ops.basename(path)
    if name.ends_with(".mt"):
        return name.slice(0, name.len - 3)
    return name


## True when the attribute list carries an `@[test]` application.
function has_test_attribute(attributes: span[ast.AttributeApplication]) -> bool:
    var ai: ptr_uint = 0
    while ai < attributes.len:
        let attr = unsafe: read(attributes.data + ai)
        if attr.name.parts.len == 1:
            let an = unsafe: read(attr.name.parts.data + 0)
            if an == "test":
                return true
        ai += 1
    return false


## Run the @[test]/@[expect_fatal] functions of an already-read source.  The
## host's `run_test_file`: a file may not define `main`, filtered tests must
## take no parameters, and a file with no tests reports (file operands only).
## `directory` selects the host's channel/error shape: the directory loop guards
## a build failure into the file's `(build error)` row, while a file operand
## lets it escape.
function run_tests_from_source(
    file_path: str,
    source: str,
    options: TestRunOptions,
    directory: bool,
    results: ref[vec.Vec[TestResult]],
) -> TestFileOutcome:
    var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
    defer: parse_diags.release()
    let file = parser.parse_source(source, ref_of(parse_diags))

    var has_main = false
    var invalid_name = ""
    var all_test_count: ptr_uint = 0
    var test_names = vec.Vec[str].create()
    defer: test_names.release()
    var death_names = vec.Vec[str].create()
    defer: death_names.release()
    var di: ptr_uint = 0
    while di < file.declarations.len:
        unsafe:
            match read(file.declarations.data + di):
                ast.Decl.decl_function as fun:
                    if fun.name == "main":
                        has_main = true
                    var is_test = false
                    var is_fatal = false
                    var ai: ptr_uint = 0
                    while ai < fun.attributes.len:
                        let attr = read(fun.attributes.data + ai)
                        if attr.name.parts.len == 1:
                            let an = read(attr.name.parts.data + 0)
                            if an == "test":
                                is_test = true
                            else if an == "expect_fatal":
                                is_fatal = true
                        ai += 1
                    if is_test:
                        all_test_count += 1
                        if matches_name_filter(fun.name, options.name_filter):
                            if fun.method_params.len > 0 and invalid_name.len == 0:
                                invalid_name = fun.name
                            if is_fatal:
                                death_names.push(fun.name)
                            else:
                                test_names.push(fun.name)
                _:
                    pass
        di += 1

    let machine = options.format != OutputFormat.human
    if has_main:
        if not machine:
            var main_error = string.String.create()
            defer: main_error.release()
            main_error.append("a test file must not define 'main': ")
            main_error.append(file_path)
            main.eprint_line(main_error.as_str())
        return TestFileOutcome.test_failed

    if all_test_count == 0:
        if not directory and not machine:
            stdio.print_format(c"no @[test] functions found in %.*s\n", int<-file_path.len, file_path.data)
        return TestFileOutcome.ok

    if test_names.len() == 0 and death_names.len() == 0:
        return TestFileOutcome.ok

    if invalid_name.len > 0:
        if not machine:
            var param_error = string.String.create()
            defer: param_error.release()
            param_error.append("@[test] function '")
            param_error.append(invalid_name)
            param_error.append("' must take no parameters")
            main.eprint_line(param_error.as_str())
        return TestFileOutcome.test_failed

    var file_failed = false
    if test_names.len() > 0:
        let outcome = run_normal_test_runner(file_path, source, ref_of(test_names), options, directory, results)
        if outcome == TestFileOutcome.build_error:
            return TestFileOutcome.build_error
        if outcome == TestFileOutcome.test_failed:
            file_failed = true

    var dj: ptr_uint = 0
    while dj < death_names.len():
        let dn_ptr = death_names.get(dj) else:
            break
        let outcome = run_death_test(file_path, source, unsafe: read(dn_ptr), options, directory, results)
        if outcome == TestFileOutcome.build_error:
            return TestFileOutcome.build_error
        if outcome == TestFileOutcome.test_failed:
            file_failed = true
        dj += 1
    if file_failed:
        return TestFileOutcome.test_failed
    return TestFileOutcome.ok


## Release each captured worker's output, then the vector.
function release_worker_captures(results: ref[vec.Vec[process.CaptureResult]]) -> void:
    var i: ptr_uint = 0
    while i < results.len():
        let result_ptr = results.get(i) else:
            break
        unsafe:
            read(result_ptr).stdout.release()
            read(result_ptr).stderr.release()
        i += 1
    results.release()


## Release every parsed result row, then the vector.
function release_test_results(results: ref[vec.Vec[TestResult]]) -> void:
    var i: ptr_uint = 0
    while i < results.len():
        let rp = results.get(i) else:
            break
        unsafe:
            read(rp).release()
        i += 1
    results.release()


## `missing value for <option>` plus the usage block, the host's
## `reject_missing_option_value`.
public function eprint_missing_option_value(option: str) -> void:
    var text = string.String.create()
    defer: text.release()
    text.append("missing value for ")
    text.append(option)
    main.eprint_line(text.as_str())
    cli_help.print_usage(true)


## The `--kind` names the host accepts (aliases included).
public function is_known_build_kind(name: str) -> bool:
    return (
        name == "executable" or name == "exe" or name == "bin"
        or name == "static" or name == "staticlib"
        or name == "shared" or name == "dylib" or name == "dll" or name == "so"
    )


## True when `name` should run under the active `-n` filter: no filter matches
## everything, otherwise the test name must contain the filter substring.
function matches_name_filter(name: str, name_filter: Option[str]) -> bool:
    match name_filter:
        Option.some as needle:
            return name.contains_substring(needle.value)
        Option.none:
            return true


## Count @[test] / @[expect_fatal] annotations in a .mt file.
function count_tests_in_file(file_path: str) -> int:
    match fs.read_text(file_path):
        Result.success as content_payload:
            var source = content_payload.value
            defer: source.release()
            var diags = vec.Vec[pstate.ParseDiagnostic].create()
            defer: diags.release()
            let file = parser.parse_source(source.as_str(), ref_of(diags))
            var count: int = 0
            var di: ptr_uint = 0
            while di < file.declarations.len:
                unsafe:
                    let d = read(file.declarations.data + di)
                    match d:
                        ast.Decl.decl_function as fun:
                            var ai: ptr_uint = 0
                            while ai < fun.attributes.len:
                                let attr = read(fun.attributes.data + ai)
                                if attr.name.parts.len == 1:
                                    let an = read(attr.name.parts.data + 0)
                                    if an == "test" or an == "expect_fatal":
                                        count += 1
                                        break
                                ai += 1
                        _:
                            pass
                di += 1
            return count
        Result.failure:
            return 0


function compiler_module_root_env() -> string.String:
    var joined = string.String.create()
    var candidates = resolver.compiler_root_candidates()
    defer:
        var ri: ptr_uint = 0
        while ri < candidates.len():
            let entry = candidates.get(ri) else:
                break
            unsafe: read(entry).release()
            ri += 1
        candidates.release()
    var i: ptr_uint = 0
    while i < candidates.len():
        let entry = candidates.get(i) else:
            break
        if i > 0:
            joined.push_byte(':')
        joined.append(unsafe: read(entry).as_str())
        i += 1
    return joined


## Run `binary_path` under a sandbox: `timeout <sec> prlimit --as=<bytes>`,
## capturing output.  `timeout` reports exit 124 on expiry and `prlimit` bounds
## virtual memory so a hung/runaway binary cannot stall or exhaust the host.
## Applying the limit from `prlimit` (instead of a `bash -c 'ulimit -v ...;
## exec'` wrapper) keeps the child's failure independent of the inherited
## environment size: a large environment can make bash fail its own allocation
## before it ever `exec`s the runner.
function run_sandboxed(
    binary_path: str,
    timeout_seconds: ptr_uint,
    memory_mb: ptr_uint,
    sanitize: bool,
    extra_arg: Option[str],
) -> Result[process.CaptureResult, process.ProcessError]:
    var limit_option = string.String.create()
    defer: limit_option.release()
    var run_cmd = vec.Vec[str].create()
    defer: run_cmd.release()
    run_cmd.push("timeout")
    run_cmd.push(main.ptr_uint_to_str(timeout_seconds))
    if sanitize:
        # ASan reserves a huge shadow address space, so the address-space cap
        # must be skipped for sanitized runs (mirrors Ruby's spawn_sandboxed,
        # which omits :rlimit_as when @test_sanitize is set).
        run_cmd.push(binary_path)
    else:
        limit_option.append("--as=")
        limit_option.append(main.ptr_uint_to_str(memory_mb * 1024z * 1024z))
        run_cmd.push("prlimit")
        run_cmd.push(limit_option.as_str())
        run_cmd.push(binary_path)
    match extra_arg:
        Option.some as extra:
            run_cmd.push(extra.value)
        Option.none:
            pass
    var module_roots = compiler_module_root_env()
    defer: module_roots.release()
    var env_entries = vec.Vec[process.EnvironmentEntry].create()
    defer: env_entries.release()
    if module_roots.len() > 0:
        env_entries.push(process.EnvironmentEntry(
            name = "MILK_TEA_MODULE_ROOT",
            value = module_roots.as_str(),
        ))
    return process.capture_inheriting_env(run_cmd.as_span(), Option[str].none, env_entries.as_span())


## Build a runner .mt source file in-process using the self-host compiler.
## Module roots mirror the host's `module_roots_for` for the test source: the
## explicit `-I` roots, the discovered project root, the enclosing package's
## source root and the compiler's own roots, plus the cwd's ambient roots.
## `origin_path` is the user's test file (for module/package roots);
## `runner_source_path` is the synthesized runner in its temp directory.
## A build failure returns the host's single diagnostic line.
function build_runner_file(
    origin_path: str,
    runner_source_path: str,
    options: TestRunOptions,
    output_path: str,
) -> Result[bool, string.String]:
    var runner_roots = vec.Vec[str].create()
    defer: runner_roots.release()
    var owned_roots = vec.Vec[string.String].create()
    defer: owned_roots.release()
    var ri: ptr_uint = 0
    while ri < options.roots.len:
        unsafe:
            runner_roots.push(read(options.roots.data + ri))
        ri += 1

    main.add_module_roots(origin_path, ref_of(runner_roots), ref_of(owned_roots))
    match fs.current_directory():
        Result.success as cwd_payload:
            var cwd = cwd_payload.value
            main.add_module_roots(cwd.as_str(), ref_of(runner_roots), ref_of(owned_roots))
            cwd.release()
        Result.failure as cwd_failure:
            var cwd_error = cwd_failure.error
            cwd_error.release()

    # The host resolves the package graph per test file (`module_roots_for` +
    # `package_graph_for`), so a dependency or lock failure is that file's
    # build error rather than a command-level message.  Resolve unconditionally
    # so a directory operand inside a package resolves its `[dependencies]`.
    match main.apply_package_resolution_result(
        origin_path, options.locked, false, ref_of(runner_roots), ref_of(owned_roots)
    ):
        Result.failure as resolution_failure:
            return Result[bool, string.String].failure(error = resolution_failure.error)
        Result.success:
            pass

    # Compile the runner inside a heap region: the parser/AST, analyzer,
    # lowering IR, and C backend allocations for this one runner are reclaimed
    # in one step.  Without it, each in-process test build retained its AST,
    # analysis, and IR until process exit (measured ~0.4-0.7 GB per file).
    var build_region = heap_mod.create_region()
    let previous_region = heap_mod.begin_region(ptr_of(build_region))
    var program = loader.check_program(runner_source_path, runner_roots.as_span(), options.platform)

    if program.diagnostic_error_count() > 0:
        let first = main.first_error_line(ref_of(program))
        # The diagnostic is region-owned; copy it out before freeing the region.
        heap_mod.end_region(previous_region)
        let message = string.String.from_str(first.as_str())
        build_region.release_all()
        return Result[bool, string.String].failure(error = message)

    let lowering_outcome = driver_mod.lower_checked_for_platform(program, options.platform)
    if lowering_outcome.failed:
        heap_mod.end_region(previous_region)
        var failure_text = lowering.lowering_error_text(lowering_outcome.error)
        let diag_count = lowering.outcome_diagnostic_count(lowering_outcome)
        if diag_count > 0:
            failure_text = lowering.contract_diagnostic_line(
                lowering.outcome_diagnostic_code(lowering_outcome, 0),
                lowering.outcome_diagnostic_message(lowering_outcome, 0),
                lowering.outcome_diagnostic_path(lowering_outcome, 0),
                lowering.outcome_diagnostic_line(lowering_outcome, 0),
                lowering.outcome_diagnostic_column(lowering_outcome, 0),
            )
        let message = string.String.from_str(failure_text)
        build_region.release_all()
        return Result[bool, string.String].failure(error = message)
    let ir_program = lowering_outcome.program

    # The host forces guards off for synthesized test runners, regardless of
    # the debug profile.
    let native_options = build_driver.NativeBuildOptions(
        freestanding = false,
        target = Option[str].none,
        linker_script = Option[str].none,
        extra_sources = span[string.String](),
        compiler_flags = span[string.String](),
        android_min_sdk = 28,
        android_abi = "arm64-v8a",
        android_activity = "auto",
    )
    match build_driver.build(
        program, ir_program, output_path, options.cc, runner_roots.as_span(), options.sanitize, options.profile,
        Option[bool].some(value = false), build_driver.BuildKind.executable, options.platform, native_options,
        Option[str].none, span[string.String](), Option[str].none, false, false, false, 0, false,
        build_driver.empty_unit_cache_config(), false,
    ):
        Result.success:
            heap_mod.end_region(previous_region)
            build_region.release_all()
            return Result[bool, string.String].success(value = true)
        Result.failure as failure:
            let error_text = failure.error.as_str()
            heap_mod.end_region(previous_region)
            let message = string.String.from_str(error_text)
            build_region.release_all()
            return Result[bool, string.String].failure(error = message)


## The host's runner source path: `<source dir>/__mt_test_runner_<pid><suffix>`.
## The pid keeps a concurrent `mtc test` (and the discovery rule that ignores
## `__mt_test_runner_` files) from colliding with another process's runner.
## The host builds the binary in `Dir.tmpdir`; the self keeps it beside the
## runner source so the self-host runtime's own `compiler_root_candidates`
## (which walks up from the running executable to the enclosing `std/`) keeps
## working inside a test process.
function test_runner_path(dirname: str, suffix: str) -> string.String:
    var path = string.String.from_str(dirname)
    path.append("/__mt_test_runner_")
    path.append_format(f"#{libuv.os_getpid()}")
    path.append(suffix)
    return path


function create_test_runner_dir() -> Option[string.String]:
    match fs.create_temporary_directory_in_system_temp("mtc-test-runner-"):
        Result.success as dir_payload:
            return Option[string.String].some(value = dir_payload.value)
        Result.failure as failure:
            var err = failure.error
            err.release()
            return Option[string.String].none


## Remove a runner's source, binary and debug-map sidecar.  The build writes a
## `<binary>.mtdbg.json` next to the binary; without removing it every test file
## left one behind (they piled up untracked in the source tree).
function remove_test_runner(runner_source: str, runner_binary: str) -> void:
    let _source = fs.remove(runner_source)
    let _binary = fs.remove(runner_binary)
    var sidecar = debug_map.sidecar_path_for(runner_binary)
    defer: sidecar.release()
    let _map = fs.remove(sidecar.as_str())


## The generated runner source is the test file followed by a synthetic main, so
## its line numbers already match the original.  Compiler/assertion diagnostics
## name the runner file; rewrite that path back to the user's test file.
public function rewrite_runner_source_name(
    line: str,
    runner_path: str,
    file_path: str,
) -> string.String:
    let runner_name = path_ops.basename(runner_path)
    let source_name = path_ops.basename(file_path)
    if runner_path.len == 0 or file_path.len == 0:
        return string.String.from_str(line)
    var absolute_file = loader.absolute_path(file_path)
    defer: absolute_file.release()
    var full_changed = false
    var rewritten = rewrite_name_occurrences(
        line,
        runner_path,
        absolute_file.as_str(),
        ref_of(full_changed),
    )
    if full_changed:
        return rewritten
    rewritten.release()
    if runner_name.len == 0 or source_name.len == 0 or runner_name == source_name:
        return string.String.from_str(line)
    var base_changed = false
    return rewrite_name_occurrences(line, runner_name, source_name, ref_of(base_changed))


function rewrite_name_occurrences(
    line: str,
    needle: str,
    replacement: str,
    changed: ref[bool],
) -> string.String:
    var result = string.String.create()
    var start: ptr_uint = 0
    var pos: ptr_uint = 0
    while pos + needle.len <= line.len:
        if line.starts_with_at(pos, needle):
            if pos > start:
                result.append(line.slice(start, pos - start))
            result.append(replacement)
            pos += needle.len
            start = pos
            read(changed) = true
        else:
            pos += 1
    if start < line.len:
        result.append(line.slice(start, line.len - start))
    return result


## The first non-blank line of `text`, trimmed (the host's `first_fail_message`).
## The `timeout` wrapper's core-dump notice is not the child's output and is
## skipped: this coreutils ships no `--quiet`, and the host's direct spawn has
## no wrapper to report through.
function first_nonblank_line(text: str) -> str:
    var start: ptr_uint = 0
    var pos: ptr_uint = 0
    while pos <= text.len:
        if pos == text.len or text.byte_at(pos) == 10:
            let line = text.slice(start, pos - start).trim_ascii_whitespace()
            if line.len > 0 and not line.starts_with("timeout: the monitored command"):
                return line
            start = pos + 1
        pos += 1
    return ""


## Render a runner build failure the way the host's guard/exception split does:
## a directory run in machine mode records the file's `(build error)` row and
## drops the message (the host buffers it); a directory human run prints the
## FAILED header and the message on stderr; a file operand always prints the
## message on stderr and never emits machine output.
function report_runner_build_error(
    file_path: str,
    message: str,
    options: TestRunOptions,
    directory: bool,
    results: ref[vec.Vec[TestResult]],
) -> void:
    let machine = options.format != OutputFormat.human
    if directory and machine:
        var name = string.String.from_str(file_path)
        name.append(" (build error)")
        results.push(TestResult(
            name = name,
            status = TestStatus.fail,
            detail = string.String.from_str("build error"),
            has_detail = true,
        ))
        return
    if directory:
        var marker = string.String.create()
        defer: marker.release()
        marker.append("FAILED - ")
        marker.append(file_path)
        marker.append(" (build error)")
        main.eprint_line(marker.as_str())
    if message.len > 0:
        main.eprint_message(message)


## Build one runner binary whose `main(args)` dispatches to a single @[test]
## function selected by `args[1]`, then run it once per test in its own process
## so an aborting assertion is isolated to that test.
function run_normal_test_runner(
    file_path: str,
    source_text: str,
    test_names: ref[vec.Vec[str]],
    options: TestRunOptions,
    directory: bool,
    results: ref[vec.Vec[TestResult]],
) -> TestFileOutcome:
    var runner_source = string.String.create()
    defer: runner_source.release()
    runner_source.append(source_text)
    runner_source.append("\n\nfunction main(args: span[str]) -> int:\n")
    runner_source.append("    let which = if args.len > 1: args[1] else: \"\"\n")
    runner_source.append("    match which:\n")
    var ti: ptr_uint = 0
    while ti < test_names.len():
        let tn_ptr = test_names.get(ti) else:
            break
        let tn = unsafe: read(tn_ptr)
        runner_source.append("        \"")
        runner_source.append(tn)
        runner_source.append("\":\n            ")
        runner_source.append(tn)
        runner_source.append("()\n")
        ti += 1
    runner_source.append("        _:\n            return 2\n")
    runner_source.append("    return 0\n")

    var runner_dir = create_test_runner_dir() else:
        return TestFileOutcome.build_error
    defer: runner_dir.release()
    defer:
        match fs.remove_tree(runner_dir.as_str()):
            Result.success:
                pass
            Result.failure as tree_failure:
                var tree_error = tree_failure.error
                tree_error.release()
    var runner_path_str = test_runner_path(runner_dir.as_str(), ".mt")
    defer: runner_path_str.release()

    match fs.write_text(runner_path_str.as_str(), runner_source.as_str()):
        Result.success:
            pass
        Result.failure:
            return TestFileOutcome.build_error

    var runner_bin_str = test_runner_path(runner_dir.as_str(), "")
    defer: runner_bin_str.release()

    match build_runner_file(file_path, runner_path_str.as_str(), options, runner_bin_str.as_str()):
        Result.failure as build_err:
            var message = build_err.error
            var mapped = rewrite_runner_source_name(
                message.as_str(), runner_path_str.as_str(), file_path
            )
            report_runner_build_error(file_path, mapped.as_str(), options, directory, results)
            mapped.release()
            message.release()
            remove_test_runner(runner_path_str.as_str(), runner_bin_str.as_str())
            return TestFileOutcome.build_error
        Result.success:
            pass

    let machine = options.format != OutputFormat.human
    var any_failed = false
    var ti2: ptr_uint = 0
    while ti2 < test_names.len():
        let tn_ptr = test_names.get(ti2) else:
            break
        let tn = unsafe: read(tn_ptr)
        match run_sandboxed(
            runner_bin_str.as_str(),
            options.timeout_seconds,
            options.memory_mb,
            options.sanitize,
            Option[str].some(value = tn),
        ):
            Result.success as run_result:
                var capture_result = run_result.value
                let code = capture_result.status.normalized_code()
                if code == 0:
                    if machine:
                        results.push(TestResult(
                            name = string.String.from_str(tn),
                            status = TestStatus.ok,
                            detail = string.String.create(),
                            has_detail = false,
                        ))
                    else:
                        stdio.print_format(c"ok   - %.*s\n", int<-tn.len, tn.data)
                else:
                    any_failed = true
                    var detail = string.String.create()
                    if code == 124:
                        detail.append("timed out")
                    else:
                        match capture_result.stderr_text():
                            Option.some as et:
                                let line = first_nonblank_line(et.value)
                                if line.len > 0:
                                    var mapped = rewrite_runner_source_name(
                                        line, runner_path_str.as_str(), file_path
                                    )
                                    detail.append(mapped.as_str())
                                    mapped.release()
                            Option.none:
                                pass
                        if detail.len() == 0:
                            match capture_result.stdout_text():
                                Option.some as ot:
                                    let line = first_nonblank_line(ot.value)
                                    if line.len > 0:
                                        var mapped = rewrite_runner_source_name(
                                            line, runner_path_str.as_str(), file_path
                                        )
                                        detail.append(mapped.as_str())
                                        mapped.release()
                                Option.none:
                                    pass
                        if detail.len() == 0:
                            detail.append("test aborted")
                    if machine:
                        results.push(TestResult(
                            name = string.String.from_str(tn),
                            status = TestStatus.fail,
                            detail = detail,
                            has_detail = true,
                        ))
                    else:
                        let detail_text = detail.as_str()
                        stdio.print_format(
                            c"FAIL - %.*s: %.*s\n",
                            int<-tn.len,
                            tn.data,
                            int<-detail_text.len,
                            detail_text.data,
                        )
                        detail.release()
                capture_result.release()
            Result.failure:
                any_failed = true
                if machine:
                    results.push(TestResult(
                        name = string.String.from_str(tn),
                        status = TestStatus.fail,
                        detail = string.String.from_str("runner crashed"),
                        has_detail = true,
                    ))
                else:
                    stdio.print_format(c"FAIL - %.*s: runner crashed\n", int<-tn.len, tn.data)
        ti2 += 1

    remove_test_runner(runner_path_str.as_str(), runner_bin_str.as_str())
    if any_failed:
        return TestFileOutcome.test_failed
    return TestFileOutcome.ok


## Run a single @[expect_fatal] death test in its own binary.  The synthesized
## main calls the test and returns 0 on either outcome, exactly as the host's
## `death_test_runner_main`; the test passes only if the process aborts (fatal /
## failed safety check) instead of returning or timing out.
function run_death_test(
    file_path: str,
    source_text: str,
    test_name: str,
    options: TestRunOptions,
    directory: bool,
    results: ref[vec.Vec[TestResult]],
) -> TestFileOutcome:
    var runner_source = string.String.create()
    defer: runner_source.release()
    runner_source.append(source_text)
    runner_source.append("\n\nfunction main() -> int:\n    ")
    runner_source.append(test_name)
    runner_source.append("()\n    return 0\n")

    var runner_dir = create_test_runner_dir() else:
        return TestFileOutcome.build_error
    defer: runner_dir.release()
    defer:
        match fs.remove_tree(runner_dir.as_str()):
            Result.success:
                pass
            Result.failure as tree_failure:
                var tree_error = tree_failure.error
                tree_error.release()
    var runner_path_str = test_runner_path(runner_dir.as_str(), ".mt")
    defer: runner_path_str.release()

    match fs.write_text(runner_path_str.as_str(), runner_source.as_str()):
        Result.success:
            pass
        Result.failure:
            return TestFileOutcome.build_error

    var runner_bin_str = test_runner_path(runner_dir.as_str(), "")
    defer: runner_bin_str.release()

    match build_runner_file(file_path, runner_path_str.as_str(), options, runner_bin_str.as_str()):
        Result.failure as build_err:
            var message = build_err.error
            var mapped = rewrite_runner_source_name(
                message.as_str(), runner_path_str.as_str(), file_path
            )
            report_runner_build_error(file_path, mapped.as_str(), options, directory, results)
            mapped.release()
            message.release()
            remove_test_runner(runner_path_str.as_str(), runner_bin_str.as_str())
            return TestFileOutcome.build_error
        Result.success:
            pass

    var passed = false
    var reason = "expected a fatal abort, but the test returned"
    match run_sandboxed(
        runner_bin_str.as_str(),
        options.timeout_seconds,
        options.memory_mb,
        options.sanitize,
        Option[str].none,
    ):
        Result.success as run_result:
            var capture_result = run_result.value
            defer: capture_result.release()
            let code = capture_result.status.normalized_code()
            if code == 124:
                reason = "timed out"
            else if code == 0:
                reason = "expected a fatal abort, but the test returned"
            else:
                passed = true
        Result.failure:
            reason = "runner crashed"

    remove_test_runner(runner_path_str.as_str(), runner_bin_str.as_str())

    let machine = options.format != OutputFormat.human
    if machine:
        var name = string.String.from_str(test_name)
        name.append(" (expect_fatal)")
        if passed:
            results.push(TestResult(
                name = name,
                status = TestStatus.ok,
                detail = string.String.create(),
                has_detail = false,
            ))
        else:
            results.push(TestResult(
                name = name,
                status = TestStatus.fail,
                detail = string.String.from_str(reason),
                has_detail = true,
            ))
    else:
        if passed:
            stdio.print_format(c"ok   - %.*s (expect_fatal)\n", int<-test_name.len, test_name.data)
        else:
            stdio.print_format(
                c"FAIL - %.*s (expect_fatal): %.*s\n",
                int<-test_name.len, test_name.data,
                int<-reason.len, reason.data,
            )
    if passed:
        return TestFileOutcome.ok
    return TestFileOutcome.test_failed
