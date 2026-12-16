#!/usr/bin/env ruby
# frozen_string_literal: true
#
# cli_parity — replay the checked-in self-host CLI oracle: stdout, stderr and
# exit status for every case's argv in its working directory.
#
# The fixture in tools/golden/cli.json was recorded from the native compiler.
# `--expect` re-runs the same cases and fails on any difference, so the CLI
# surface is pinned without a reference implementation.
#
# Usage:
#   tools/cli_parity.rb --expect FILE [options]
#   tools/cli_parity.rb --record FILE [options]
#
# Options:
#   --self PATH      compiler binary           (default: build/stage2/mtc)
#   --max-diffs N    failing cases to detail    (default: 25)
#   -q, --quiet      print only the summary
#   -f, --filter RE  only run cases whose name matches RE (expect mode only)
#   --record FILE    record the compiler's normalized results to FILE
#   --expect FILE    replay FILE and fail on any difference
#   -h, --help       show this message
#
# Exit status: 0 when every comparable case matches, 1 otherwise.

require "fileutils"
require "tmpdir"
require_relative "lib/golden"

ROOT = File.expand_path("..", __dir__)

self_bin = nil
max_diffs = 25
quiet = false
filter = nil
record_path = nil
expect_path = nil

argv = ARGV.dup
until argv.empty?
  a = argv.shift
  case a
  when "--self"      then self_bin = argv.shift
  when "--max-diffs" then max_diffs = argv.shift.to_i
  when "-q", "--quiet" then quiet = true
  when "-f", "--filter" then filter = argv.shift
  when "--record" then record_path = argv.shift
  when "--expect" then expect_path = argv.shift
  when "-h", "--help"
    puts File.read(__FILE__).lines.drop(2).take_while { |l| l.start_with?("#") }
             .map { |l| l.sub(/\A# ?/, "") }.join
    exit 0
  else
    warn "unknown option: #{a}"
    exit 1
  end
end

self_bin ||= File.join(ROOT, "build", "stage2", "mtc")
self_bin = File.expand_path(self_bin)
unless File.executable?(self_bin)
  warn "error: compiler not found or not executable: #{self_bin}"
  warn "       build it with tools/bootstrap.sh"
  exit 1
end

record_path = File.expand_path(record_path, ROOT) if record_path
expect_path = File.expand_path(expect_path, ROOT) if expect_path
if record_path && expect_path
  warn "error: --record and --expect are mutually exclusive"
  exit 1
end
unless record_path || expect_path
  warn "error: pass --expect FILE to replay the oracle or --record FILE to refresh it"
  exit 1
end
if record_path && filter
  warn "error: --record cannot be combined with --filter (it would truncate the fixture)"
  exit 1
end

newest_src = Dir.glob(File.join(ROOT, "projects", "mtc", "src", "**", "*.mt")).map { |f| File.mtime(f) }.max
warn "warning: #{self_bin} is older than the newest self-host source — rebuild it for accurate parity." if newest_src && File.mtime(self_bin) < newest_src

# ── fixtures ────────────────────────────────────────────────────────────────

FIXROOT = File.join(ROOT, "tmp", "cli-parity", "fixtures")

FIXTURES = {
  # A normal application package (with runtime assets for bundle/archive).
  "pkg/package.toml" => <<~TOML,
    [package]
    name = "pkg"
    version = "0.1.0"
    source_root = "src"

    [build]
    entry = "src/main.mt"
    assets = ["assets"]
  TOML
  "pkg/src/main.mt" => <<~'MT',
    import std.stdio as stdio

    public function add(a: int, b: int) -> int:
        return a + b

    function main() -> int:
        stdio.print_line(f"#{add(2, 3)}")
        return 0
    MT
  "pkg/src/unit.mt" => <<~'MT',
    @[test]
    function test_pkg_unit() -> void:
        expect(true)
    MT
  "pkg/assets/hello.txt" => "hello\n",
  "pkg/src/platform_info.linux.mt" => "public const PLATFORM: str = \"linux\"\n",
  "pkg/src/platform_info.windows.mt" => "public const PLATFORM: str = \"windows\"\n",

  # A package whose entry does not exist (manifest error path).
  "broken/package.toml" => <<~TOML,
    [package]
    name = "broken"
    source_root = "src"

    [build]
    entry = "src/nope.mt"
  TOML
  "broken/src/main.mt" => "function main() -> int:\n    return 0\n",

  # A package whose tests/ subdirectory must resolve the enclosing package
  # manifest and source root (`mtc test tests`).
  "pkgtests/package.toml" => <<~TOML,
    [package]
    name = "pkgtests"
    version = "0.1.0"
    source_root = "src"
  TOML
  "pkgtests/src/calc.mt" => "public function triple(x: int) -> int:\n    return x * 3\n",
  "pkgtests/tests/nested_test.mt" => <<~'MT',
    import calc

    @[test]
    function test_nested_uses_package_source() -> void:
        expect_eq(calc.triple(4), 12)
    MT

  # A library package (no entry point).
  "libpkg/package.toml" => <<~TOML,
    [package]
    name = "libpkg"
    kind = "library"
    source_root = "src"
  TOML
  "libpkg/src/helper.mt" => "public function twice(x: int) -> int:\n    return x * 2\n",

  # Standalone files.
  "standalone/clean.mt" => <<~MT,
    function helper(x: int) -> int:
        return x + 1


    function main() -> int:
        print(helper(41))
        return 0
    MT
  "standalone/warns.mt" => <<~MT,
    function main() -> int:
        let unused = 5
        var counter = 0
        counter = 1
        print(counter)
        return 0
    MT
  "standalone/lints.mt" => <<~MT,
    function main() -> int:
        var x = 1
        x = x
        return 0
    MT
  "standalone/syntax_error.mt" => "function main() -> int:\n    let x = (\n    return 0\n",
  "standalone/unicode.mt" => "## Café — a documented helper.\nfunction main() -> int:\n    return 0\n",
  "standalone/sema_error.mt" => "function main() -> int:\n    let x: int = \"not an int\"\n    print(x)\n    return 0\n",
  "standalone/no_main.mt" => "public function lib_fn(x: int) -> int:\n    return x\n",
  "standalone/external_bindings.mt" => <<~MT,
    external function puts(s: cstr) -> int

    public function say(message: str) -> void:
        puts(message as cstr)
  MT
  "standalone/uses_import.mt" => <<~MT,
    import std.vec as vec

    function main() -> int:
        var items = vec.Vec[int].create()
        items.push(7)
        let total = items.get(0) else:
            return 1
        print(total)
        items.release()
        return 0
    MT

  # A directory of source files (directory-operand expansion).
  "multi/a.mt" => "public function a() -> int:\n    return 1\n",
  "multi/b.mt" => "public function b() -> int:\n    return 2\n",
  "multi/empty/.keep" => "",
  # A module imported by an operand and also checked as its own operand: its
  # error must print once, not once per root.
  "multidup/main.mt" => "import broken\n\npublic function main() -> int:\n    return broken.f()\n",
  "multidup/broken.mt" => "public function f() -> int:\n    return \"bad\"\n",

  # `mtc test` fixtures: passing/failing tests, a compile-fail fixture, death
  # tests (one aborts, one returns and must fail), the validation-error shapes,
  # and a helper-only file.
  "testtree/pass.mt" => <<~'MT',
    @[test]
    function test_add() -> void:
        expect_eq(1 + 1, 2)

    @[test]
    function test_bool() -> void:
        expect(true)
    MT
  "testtree/fail.mt" => <<~'MT',
    @[test]
    function test_alpha() -> void:
        expect(false, "alpha <failed> & bad")

    @[test]
    function test_beta() -> void:
        expect_eq(1, 2)
    MT
  "testtree/compile_fail.mt" => <<~'MT',
    # expect-error: return type mismatch
    function bad_return() -> int:
        return "not an int"
    MT
  "testtree/death.mt" => <<~'MT',
    @[test]
    @[expect_fatal]
    function test_aborts() -> void:
        fatal("boom")

    @[test]
    @[expect_fatal]
    function test_returns() -> void:
        expect(true)
    MT
  "testtree/main_error.mt" => <<~'MT',
    @[test]
    function test_ok() -> void:
        expect(true)

    function main() -> int:
        return 0
    MT
  "testtree/param_error.mt" => <<~'MT',
    @[test]
    function test_param(x: int) -> void:
        expect(true)
    MT
  "testtree/sema_error.mt" => <<~'MT',
    @[test]
    function test_sema() -> void:
        let x: int = "not an int"
        expect(x == 0)
    MT
  "testtree/helper.mt" => "public function helper() -> int:\n    return 1\n",
  "parseerr/good.mt" => <<~'MT',
    @[test]
    function test_ok() -> void:
        expect(true)
    MT
  "parseerr/bad.mt" => <<~'MT',
    function broken(x: int) -> int:
        match x:
            1:
        return 0
    MT
  "testjobs/alpha.mt" => <<~'MT',
    @[test]
    function test_alpha() -> void:
        expect(true)
    MT
  "testjobs/beta.mt" => <<~'MT',
    @[test]
    function test_beta() -> void:
        expect(false, "beta")
    MT
  "testslow/slow.mt" => <<~'MT',
    import std.thread as thread

    @[test]
    function test_slow() -> void:
        thread.sleep_ms(1500)
        expect(true)
    MT

  # A tree whose discovery pass hits a lex error (the host lets it escape).
  "badlex/ok.mt" => <<~'MT',
    @[test]
    function test_ok() -> void:
        expect(true)
    MT
  "badlex/broken.mt" => "function broken( -> int:\n    return 0\n",

  # A C header for the bindgen CLI surface.
  "bindgen/probe.h" => <<~'H',
    #ifndef PROBE_H
    #define PROBE_H
    #define PROBE_VERSION 7
    typedef struct ProbePoint { int x; int y; } ProbePoint;
    typedef enum { PROBE_A = 0, PROBE_B = 1 } ProbeKind;
    int probe_add(int a, int b);
    unsigned long probe_count(const char *name);
    void probe_reset(void);
    #endif
  H

  # Empty directory for `lint --init` (the host writes `.mt-lint.yml` here).
  "initdir/.keep" => "",
}.freeze

def materialize_fixtures
  FileUtils.rm_rf(FIXROOT)
  FIXTURES.each do |rel, content|
    path = File.join(FIXROOT, rel)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end
end

# Cases that mutate their working directory (`lint --init`, future `deps`
# writes) run host and self against the same pristine cwd: snapshot before the
# host, restore before the self, so each implementation sees the same state.
def snapshot_dir(path)
  backup = Dir.mktmpdir("cli-parity-case-")
  FileUtils.cp_r(File.join(path, "."), backup)
  backup
end

def restore_dir(path, backup)
  FileUtils.rm_rf(path)
  FileUtils.mkdir_p(path)
  FileUtils.cp_r(File.join(backup, "."), path)
end

# ── cases ───────────────────────────────────────────────────────────────────

def case_entry(name, argv, cwd: nil, isolate: false, ignore_rc: false)
  { name:, argv:, cwd: cwd || FIXROOT, isolate:, ignore_rc: }
end

def build_cases
  cases = []
  add = ->(name, argv, cwd: nil, isolate: false, ignore_rc: false) { cases << case_entry(name, argv, cwd:, isolate:, ignore_rc:) }
  pkg = File.join(FIXROOT, "pkg")

  # Version / help / dispatch
  add.call("version", ["version"])
  add.call("version-long", ["--version"])
  add.call("version-short", ["-V"])
  add.call("no-args", [])
  add.call("help", ["help"])
  add.call("help-long", ["--help"])
  add.call("help-short", ["-h"])
  add.call("help-topic", ["help", "build"])
  add.call("help-unknown-topic", ["help", "bogus"])
  add.call("help-topic-watch", ["help", "watch"])
  add.call("help-topic-docs", ["help", "docs"])
  add.call("help-topic-std", ["help", "std"])
  add.call("help-topic-examples", ["help", "examples"])
  add.call("help-json", ["help", "--json"])
  add.call("help-json-topic", ["help", "build", "--json"])
  add.call("help-json-flag-first", ["help", "--json", "docs"])
  add.call("help-json-unknown", ["help", "bogus", "--json"])
  add.call("help-unknown-option", ["help", "--bogus"])
  add.call("watch-help", ["watch", "--help"])
  add.call("watch-missing-source", ["watch"])
  add.call("unknown-command", ["bogus"])
  add.call("global-color-invalid", ["--color", "rainbow", "version"])
  add.call("include-path-toolchain", ["-I", ".", "toolchain", "doctor"])
  add.call("include-path-missing-value", ["-I"])

  # lex / parse / lower / emit-c on a standalone file
  add.call("lex", ["lex", "standalone/clean.mt"])
  add.call("lex-missing-file", ["lex", "standalone/nope.mt"])
  add.call("lex-directory", ["lex", "standalone"])
  add.call("parse", ["parse", "standalone/clean.mt"])
  add.call("parse-no-path", ["parse"])
  add.call("parse-syntax-error", ["parse", "standalone/syntax_error.mt"])
  add.call("parse-multiple", ["parse", "multi/a.mt", "multi/b.mt"])
  add.call("parse-directory", ["parse", "multi"])
  add.call("lower", ["lower", "standalone/clean.mt", "-I", FIXROOT])
  add.call("lower-verify-ir", ["lower", "--verify-ir", "standalone/clean.mt", "-I", FIXROOT])
  add.call("emit-c", ["emit-c", "standalone/clean.mt", "-I", FIXROOT])
  add.call("emit-c-external", ["emit-c", "standalone/external_bindings.mt", "-I", FIXROOT])
  add.call("emit-c-multiple", ["emit-c", "multi/a.mt", "multi/b.mt", "-I", FIXROOT])
  add.call("emit-c-directory", ["emit-c", "multi", "-I", FIXROOT])
  add.call("lower-directory", ["lower", "multi"])

  # check / lint / format / debug
  add.call("check-clean", ["check", "standalone/clean.mt"])
  add.call("check-sema-error", ["check", "standalone/sema_error.mt"])
  add.call("check-werror", ["check", "-Werror", "standalone/warns.mt"])
  add.call("check-platform", ["check", "--platform", "wasm", "standalone/clean.mt"])
  add.call("check-root", ["check", "--root", FIXROOT, "standalone/clean.mt"])
  add.call("check-json-clean", ["check", "--format", "json", "standalone/unicode.mt"])
  add.call("check-json-lint", ["check", "--format", "json", "standalone/lints.mt"])
  add.call("check-json-werror", ["check", "--format", "json", "-Werror", "standalone/lints.mt"])
  add.call("check-json-sema-error", ["check", "--format", "json", "standalone/sema_error.mt"])
  add.call("check-json-missing", ["check", "--format", "json", "standalone/nope.mt"])
  add.call("check-json-equals", ["check", "--format=json", "standalone/unicode.mt"])
  add.call("check-format-invalid", ["check", "--format", "bogus", "standalone/unicode.mt"])
  add.call("check-format-missing", ["check", "standalone/unicode.mt", "--format"])
  add.call("lint-warns", ["lint", "standalone/warns.mt"])
  add.call("lint-clean", ["lint", "standalone/clean.mt"])
  add.call("lint-select", ["lint", "--select", "unused-local", "standalone/warns.mt"])
  add.call("lint-timings", ["lint", "--timings", "standalone/clean.mt"])
  add.call("lint-init", ["lint", "--init"], cwd: File.join(FIXROOT, "initdir"), isolate: true)
  add.call("lint-unknown-flag", ["lint", "--bogus", "standalone/clean.mt"])
  add.call("format-check", ["format", "--check", "standalone/clean.mt"])
  add.call("format-conflict", ["format", "--check", "--write", "standalone/clean.mt"])
  add.call("format-preserve", ["format", "--preserve", "standalone/warns.mt"])
  add.call("format-tidy", ["format", "--tidy", "standalone/warns.mt"])
  add.call("format-max-line-length", ["format", "--max-line-length", "20", "standalone/warns.mt"])
  add.call("format-directory-check", ["format", "--check", "multi"])
  add.call("format-multiple", ["format", "--check", "multi/a.mt", "multi/b.mt"])
  add.call("format-multiple-no-check", ["format", "multi/a.mt", "multi/b.mt"])
  add.call("format-directory-no-check", ["format", "multi"])
  add.call("format-parse-error", ["format", "standalone/syntax_error.mt"])
  add.call("format-unicode", ["format", "--canonical", "standalone/unicode.mt"])
  add.call("debug-missing-file", ["debug", "standalone/nope.mt"])
  add.call("debug", ["debug", "standalone/clean.mt", "-I", FIXROOT])

  # Package targets
  add.call("build-package", ["build", "pkg", "-I", FIXROOT, "--no-cache"])
  add.call("build-package-bundle", ["build", "pkg", "-I", FIXROOT, "--bundle", "--no-cache"])
  add.call("build-package-archive", ["build", "pkg", "-I", FIXROOT, "--archive", "--no-cache"])
  add.call("build-bundle-non-package", ["build", "standalone/clean.mt", "-I", FIXROOT, "--bundle"])
  add.call("build-package-clean", ["build", "pkg", "-I", FIXROOT, "--clean"])
  add.call("build-package-from-root", ["build", "."], cwd: File.join(FIXROOT, "pkg"))
  add.call("build-no-operand-package", ["build"], cwd: File.join(FIXROOT, "pkg"))
  add.call("build-no-operand-no-package", ["build"], cwd: FIXROOT)
  add.call("build-standalone", ["build", "standalone/clean.mt", "-I", FIXROOT, "--no-cache"])
  add.call("build-no-main", ["build", "standalone/no_main.mt", "-I", FIXROOT, "--no-cache"])
  add.call("build-no-package-toml", ["build", "standalone", "-I", FIXROOT])
  add.call("build-broken-entry", ["build", "broken", "-I", FIXROOT])
  add.call("build-library", ["build", "libpkg", "-I", FIXROOT])
  add.call("build-with-import", ["build", "standalone/uses_import.mt", "-I", FIXROOT, "--no-cache"])
  add.call("build-unknown-option", ["build", "standalone/clean.mt", "--bogus"])
  add.call("build-missing-value", ["build", "standalone/clean.mt", "--cc"])
  add.call("build-kind-bogus", ["build", "standalone/clean.mt", "--kind", "bogus"])
  add.call("build-locked", ["build", "pkg", "-I", FIXROOT, "--locked", "--no-cache"])
  add.call("build-frozen", ["build", "pkg", "-I", FIXROOT, "--frozen", "--no-cache"])
  add.call("build-wasm", ["build", "pkg", "-I", FIXROOT, "--platform", "wasm", "--no-cache"])
  add.call("run-package", ["run", "pkg", "-I", FIXROOT, "--no-cache"])
  add.call("run-standalone", ["run", "standalone/clean.mt", "-I", FIXROOT, "--no-cache"])
  add.call(
    "run-output-bare-name",
    ["run", "pkg", "-I", FIXROOT, "-o", "bare_run_probe", "--no-cache"],
    isolate: true
  )
  add.call("run-no-operand-no-package", ["run"], cwd: FIXROOT)
  add.call("run-no-operand-package", ["run", "-I", FIXROOT], cwd: File.join(FIXROOT, "pkg"))
  add.call("run-no-operand-bare-package", ["run"], cwd: File.join(FIXROOT, "pkg"))
  add.call("run-module-missing", ["run-module", "nope.module", "-I", FIXROOT])
  add.call("run-bundle", ["run", "pkg", "-I", FIXROOT, "--bundle", "--no-cache"])
  add.call("run-archive", ["run", "pkg", "-I", FIXROOT, "--archive", "--no-cache"])
  add.call("new-missing-name", ["new"])
  add.call("new-existing-dir", ["new", "pkg"], cwd: FIXROOT)
  add.call("completions-bogus", ["completions", "powershell"])
  add.call("test-missing-operand", ["test"])
  # `mtc test`: file/directory operands, machine formats, filters, death tests,
  # validation errors and the build-error shapes.
  add.call("test-file-pass", ["test", "testtree/pass.mt"])
  add.call("test-file-fail", ["test", "testtree/fail.mt"])
  add.call("test-file-fail-tap", ["test", "testtree/fail.mt", "--format", "tap"])
  add.call("test-file-fail-junit", ["test", "testtree/fail.mt", "--format", "junit"])
  add.call("test-compile-fail-file", ["test", "testtree/compile_fail.mt"])
  add.call("test-compile-fail-tap", ["test", "testtree/compile_fail.mt", "--format", "tap"])
  add.call("test-file-name-filter", ["test", "testtree/pass.mt", "-n", "test_add"])
  add.call("test-file-name-filter-none", ["test", "testtree/pass.mt", "-n", "zzz"])
  add.call("test-no-tests-file", ["test", "testtree/helper.mt"])
  add.call("test-two-operands", ["test", "testtree/pass.mt", "testtree/helper.mt"])
  add.call("test-dashdash", ["test", "--", "testtree/pass.mt"])
  add.call("test-main-error-human", ["test", "testtree/main_error.mt"])
  add.call("test-main-error-tap", ["test", "testtree/main_error.mt", "--format", "tap"])
  add.call("test-param-error-tap", ["test", "testtree/param_error.mt", "--format", "tap"])
  add.call("test-sema-error-human", ["test", "testtree/sema_error.mt"])
  add.call("test-sema-error-tap", ["test", "testtree/sema_error.mt", "--format", "tap"])
  add.call("test-death-human", ["test", "testtree/death.mt"])
  add.call("test-death-tap", ["test", "testtree/death.mt", "--format", "tap"])
  add.call("test-death-junit", ["test", "testtree/death.mt", "--format", "junit"])
  add.call("test-dir-human", ["test", "testtree"])
  add.call("test-dir-tap", ["test", "testtree", "--format", "tap"])
  add.call("test-dir-junit", ["test", "testtree", "--format", "junit"])
  add.call("test-dir-name-filter", ["test", "testtree", "-n", "test_add"])
  add.call("test-dir-name-filter-none", ["test", "testtree", "-n", "zzz"])
  add.call("test-dir-filter-compile-fail", ["test", "testtree", "-n", "compile_fail"])
  add.call("test-lex-error-dir", ["test", "badlex"])
  add.call("test-lex-error-dir-tap", ["test", "badlex", "--format", "tap"])
  add.call("test-parse-error-dir", ["test", "parseerr"])
  add.call("test-parse-error-dir-tap", ["test", "parseerr", "--format", "tap"])
  add.call("test-jobs-two", ["test", "testjobs", "--jobs", "2"])
  add.call("test-jobs-two-tap", ["test", "testjobs", "--jobs", "2", "--format", "tap"])
  add.call("test-jobs-two-junit", ["test", "testjobs", "--jobs", "2", "--format", "junit"])
  # Worker-shard equivalence: the same directory with --jobs must produce the
  # same bytes as the sequential run (the runner pid is normalized).
  add.call("test-dir-jobs", ["test", "testtree", "--jobs", "3"])
  add.call("test-dir-jobs-tap", ["test", "testtree", "--jobs", "3", "--format", "tap"])
  add.call("test-dir-jobs-junit", ["test", "testtree", "--jobs", "3", "--format", "junit"])
  add.call("test-timeout", ["test", "testslow", "--timeout", "1"])
  add.call("test-mem-cap", ["test", "testtree/pass.mt", "-n", "test_add", "--mem", "1"])
  add.call("test-sanitize", ["test", "testtree/pass.mt", "-n", "test_add", "--sanitize"])
  add.call("test-timeout-zero", ["test", "testtree/pass.mt", "--timeout", "0"])
  add.call("test-mem-zero", ["test", "testtree/pass.mt", "--mem", "0"])
  add.call("test-jobs-zero", ["test", "testtree/pass.mt", "--jobs", "0"])
  add.call("test-name-missing-value", ["test", "testtree/pass.mt", "-n"])
  add.call("test-format-invalid", ["test", "testtree/pass.mt", "--format", "bogus"])
  add.call("test-flag-precedence", ["test", "--bogus", "--timeout", "0", "testtree/pass.mt"])
  add.call("test-frozen-non-package", ["test", "--frozen", "testtree/pass.mt"])
  add.call("test-frozen-package", ["test", "--frozen"], cwd: pkg)
  add.call("test-locked-package", ["test", "--locked"], cwd: pkg)
  add.call("test-package-no-operand", ["test"], cwd: pkg)
  add.call("test-tests-dir-package", ["test", "tests"], cwd: File.join(FIXROOT, "pkgtests"))
  add.call("std-list", ["std", "list"])
  add.call("std-search-wrapped", ["std", "search", "init_window"])
  add.call("std-doc-private-symbol", ["std", "doc", "base64", "lookup"])
  add.call("std-doc-struct-fields", ["std", "doc", "process", "ExitStatus"])
  add.call("std-show-missing", ["std", "show", "no.such.module"])
  add.call("std-unknown-sub", ["std", "bogus"])
  add.call("cache-status", ["cache", "status"])
  add.call("toolchain-no-sub", ["toolchain"])
  # `doctor` reports the machine (system headers, built vendored prefixes), so
  # its exit status reflects environment state; the oracle pins the output shape.
  add.call("toolchain-doctor", ["toolchain", "doctor"], ignore_rc: true)
  add.call("deps-no-sub", ["deps"])
  add.call("deps-unknown-sub", ["deps", "bogus"])
  add.call("deps-tree", ["deps", "tree"], cwd: pkg)
  add.call("deps-lock-check", ["deps", "lock", "--check"], cwd: pkg)
  add.call("deps-fetch", ["deps", "fetch"], cwd: pkg)
  add.call("snapshot-no-arg", ["snapshot"])

  # Session-73 second batch: global extraction, resolution flags, per-command
  # operand models, empty/missing operands, and the remaining command surfaces.
  add.call("global-color-missing", ["--color"])
  add.call("global-color-before-command", ["--color", "version"])
  add.call("global-include-long-missing", ["--include-path"])
  add.call("global-include-before-global", ["-I", "-q", "lex", "standalone/clean.mt"])
  add.call("global-include-long-before-global", ["--include-path", "-q", "lex", "standalone/clean.mt"])

  add.call("lex-sexpr", ["lex", "standalone/clean.mt", "--sexpr"])
  add.call("lex-two-operands", ["lex", "standalone/clean.mt", "standalone/warns.mt"])
  add.call("lex-option-as-path", ["lex", "--bogus"])
  add.call("lex-dashdash", ["lex", "--", "standalone/clean.mt"])

  add.call("parse-locked", ["parse", "standalone/clean.mt", "--locked"])
  add.call("parse-frozen-file", ["parse", "standalone/clean.mt", "--frozen"])
  add.call("parse-werror", ["parse", "-Werror", "standalone/clean.mt"])
  add.call("parse-unexpected-flag", ["parse", "--bogus", "standalone/clean.mt"])
  add.call("parse-missing-file", ["parse", "standalone/nope.mt"])
  add.call("parse-root-flag", ["parse", "--root", ".", "standalone/clean.mt"])

  add.call("lower-locked", ["lower", "standalone/clean.mt", "--locked"])
  add.call("lower-frozen-file", ["lower", "standalone/clean.mt", "--frozen"])
  add.call("lower-werror", ["lower", "-Werror", "standalone/clean.mt"])
  add.call("lower-multiple", ["lower", "multi/a.mt", "multi/b.mt"])
  add.call("lower-unexpected-flag", ["lower", "--bogus", "standalone/clean.mt"])
  add.call("lower-missing-file", ["lower", "standalone/nope.mt"])
  add.call("lower-empty-dir", ["lower", "multi/empty"])

  add.call("emit-c-locked", ["emit-c", "standalone/clean.mt", "--locked"])
  add.call("emit-c-frozen-file", ["emit-c", "standalone/clean.mt", "--frozen"])
  add.call("emit-c-werror", ["emit-c", "-Werror", "standalone/clean.mt"])
  add.call("emit-c-missing-file", ["emit-c", "standalone/nope.mt"])

  add.call("check-frozen-file", ["check", "standalone/clean.mt", "--frozen"])
  add.call("check-frozen-package", ["check", "--frozen"], cwd: pkg)
  add.call("check-locked-package", ["check", "--locked"], cwd: pkg)
  add.call("check-empty-dir", ["check", "multi/empty"])
  add.call("check-multi-dedup", ["check", "multidup"])
  add.call("check-multi-dedup-json", ["check", "multidup", "--format", "json"])
  add.call("check-missing-file", ["check", "standalone/nope.mt"])

  add.call("lint-frozen-file", ["lint", "standalone/clean.mt", "--frozen"])
  add.call("lint-frozen-package", ["lint", "--frozen"], cwd: pkg)
  add.call("lint-locked-package", ["lint", "--locked"], cwd: pkg)
  add.call("lint-empty-dir", ["lint", "multi/empty"])
  add.call("lint-missing-file", ["lint", "standalone/nope.mt"])

  add.call("debug-werror", ["debug", "-Werror", "standalone/clean.mt"])
  add.call("debug-extra-operand", ["debug", "standalone/clean.mt", "standalone/warns.mt"])
  add.call("debug-empty-dir", ["debug", "multi/empty"])
  add.call("debug-dashdash", ["debug", "--", "standalone/clean.mt"])

  add.call("build-profile-missing", ["build", "standalone/clean.mt", "--profile"])
  add.call("build-output-missing", ["build", "standalone/clean.mt", "-o"])
  add.call("build-keep-c-missing", ["build", "standalone/clean.mt", "--keep-c"])
  add.call("build-platform-missing", ["build", "standalone/clean.mt", "--platform"])
  add.call("build-profile-invalid", ["build", "standalone/clean.mt", "--profile", "bogus"])
  add.call("build-clean-no-package", ["build", "--clean"])
  add.call("run-profile-missing", ["run", "standalone/clean.mt", "--profile"])
  add.call("run-profile-invalid", ["run", "standalone/clean.mt", "--profile", "bogus"])
  add.call("run-missing-file", ["run", "standalone/nope.mt"])
  add.call("run-module-no-name", ["run-module"])
  add.call("run-module-not-found", ["run-module", "nope.module"])
  add.call("run-module-unknown-option", ["run-module", "--bogus"])
  add.call("run-module-dashdash", ["run-module", "--", "nope.module"])

  add.call("completions-bash", ["completions", "bash"])
  add.call("completions-zsh", ["completions", "zsh"])
  add.call("completions-fish", ["completions", "fish"])

  add.call("std-list-json", ["std", "list", "--json"])
  add.call("std-show-arena", ["std", "show", "mem.arena"])
  add.call("std-list-unknown-option", ["std", "list", "--bogus"])
  add.call("std-no-sub", ["std"])
  add.call("std-doc-no-module", ["std", "doc"])
  add.call("std-doc-unknown-option", ["std", "doc", "vec", "--bogus"])
  add.call("std-search-missing-query", ["std", "search"])
  add.call("std-search-unknown-option", ["std", "search", "push", "--bogus"])

  add.call("docs-mode-conflict", ["docs", "--list", "--print", "match"])
  add.call("docs-print-unknown", ["docs", "--print", "no-such-topic"])
  add.call("docs-json-without-list", ["docs", "--print", "match", "--json"])
  add.call("docs-search-missing-query", ["docs", "--search"])
  add.call("docs-search-mode-conflict", ["docs", "--search", "atomic", "--all"])

  add.call("examples-no-sub", ["examples"])
  add.call("examples-unknown-sub", ["examples", "bogus"])
  add.call("examples-show-unknown", ["examples", "show", "no-such-section"])

  add.call("snapshot-theme-missing", ["snapshot", "standalone/clean.mt", "--theme", "nope.json"])
  add.call("snapshot-missing-input", ["snapshot", "standalone/nope.mt"])
  add.call("snapshot-theme-no-value", ["snapshot", "standalone/clean.mt", "--theme"])
  add.call("snapshot-output-no-value", ["snapshot", "standalone/clean.mt", "-o"])

  add.call("cache-no-sub", ["cache"])
  add.call("cache-unknown-sub", ["cache", "bogus"])
  add.call("cache-status-extra", ["cache", "status", "extra"])

  add.call("lsp-invalid-log-level", ["lsp", "--log-level", "bogus"])
  add.call("lsp-missing-log-level", ["lsp", "--log-level"])
  add.call("lsp-unknown-option", ["lsp", "--bogus"])
  add.call("lsp-unexpected-arg", ["lsp", "extra"])
  add.call("lsp-equals-invalid", ["lsp", "--log-level=bogus"])

  add.call("dap-adapter-not-found", ["dap", "--adapter-path", "nope.rb"])
  add.call("dap-adapter-no-value", ["dap", "--adapter-path"])
  add.call("dap-unknown-option", ["dap", "--bogus"])
  add.call("dap-unexpected-arg", ["dap", "extra"])

  add.call("bindgen-stdout", ["bindgen", "probe", "bindgen/probe.h"])
  add.call("bindgen-link", ["bindgen", "probe", "bindgen/probe.h", "--link", "probe"])
  add.call("bindgen-include", ["bindgen", "probe", "bindgen/probe.h", "--include", "stdio.h"])
  add.call("bindgen-missing-args", ["bindgen"])
  add.call("bindgen-missing-header", ["bindgen", "probe"])
  add.call("bindgen-unknown-option", ["bindgen", "probe", "bindgen/probe.h", "--bogus"])
  add.call("bindgen-output-missing-value", ["bindgen", "probe", "bindgen/probe.h", "-o"])
  add.call("bindgen-clang-missing", ["bindgen", "probe", "bindgen/probe.h", "--clang", "/nonexistent/clang"])

  add.call("deps-add-missing-path", ["deps", "add"], cwd: FIXROOT)
  add.call("deps-add-missing-name", ["deps", "add"], cwd: pkg)
  add.call("deps-remove-missing-name", ["deps", "remove"], cwd: pkg)
  add.call("deps-remove-extra", ["deps", "remove", "foo", "extra"], cwd: pkg)
  add.call("deps-fetch-unknown-option", ["deps", "fetch", "--bogus"])
  add.call("deps-update-missing-path", ["deps", "update"], cwd: FIXROOT)

  cases
end

# ── comparison ──────────────────────────────────────────────────────────────

# Normalize machine- and fixture-specific text so a real divergence is not
# hidden behind temp paths.  Deliberately conservative: anything not listed here
# must match byte for byte (that includes the version string and help text).
def normalize(text, self_bin:)
  text = text.dup
  text = text.gsub(FIXROOT, "<FIXTURE>")
  text = text.gsub(ROOT, "<ROOT>")
  text = text.gsub(self_bin, "<SELF>")
  text = text.gsub(%r{/tmp/mtc_build_[A-Za-z0-9_.]+\.c}, "<TMPC>")
  text = text.gsub(%r{/tmp/[A-Za-z0-9_.-]*mtc[A-Za-z0-9_.-]*}, "<TMP>")
  # `mtc test` synthesizes `<source dir>/__mt_test_runner_<pid>.mt` plus its
  # binary.  The pid is process-local, and the binary's directory is not part
  # of the contract (the host builds it in `Dir.tmpdir`, the self beside the
  # source, which is visible only in a spawn-failure message); the failure
  # text, streams and status still compare.
  text = text.gsub(%r{\S*/__mt_test_runner_\d+}, "<RUNNER>")
  text = text.gsub(/^built .*\[cached\]$/, "built <TARGET> [cached]")
  text = text.gsub(/^split: \d+ object\(s\) reused, \d+ compiled$/, "split: <SPLIT>")
  # `mtc run` prints a `[cached]` status line on a warm binary cache; whether it
  # appears depends on prior cases, so keep only the program output.
  text = text.gsub(/^\[cached\]\n/, "")
  # `cache status` counts depend on earlier cases in the same run (and on the
  # checkout's build history); pin the report shape, not the population.
  text = text.gsub(
    /^(cache\s+)\d+ programs, \d+ binaries(?:, \d+ objects)?/,
    '\\1<N> programs, <N> binaries, <N> objects'
  )
  text = text.gsub(/^(cache\s+<N> programs, <N> binaries, <N> objects)\s+\([^)]*\)$/, '\\1 (<SIZE>)')
  # pcre2's binding header lives under the per-checkout vendored build prefix,
  # which `toolchain tools` creates; the doctor row is environment state.
  text = text.gsub(/^(?:ok|fail) (binding\/pcre2): .*$/, 'binding/pcre2: <BUILD>')
  # `--timings` values (and phase breakdowns) are wall-clock measurements and
  # differ between any two runs; compare the report's structure only.
  text = text.gsub(/^(\s+\S+: )[\d.]+ms(?:\s+\(.*\))?$/, '\1<MS>')
  text = text.gsub(/^Total: [\d.]+ms$/, 'Total: <MS>')
  # `debug`'s bindings section keys its site rows by Ruby `object_id` (the
  # loader's node identities) — process-local allocation addresses with no
  # cross-implementation meaning.  The binding ids and the row order, which are
  # the observable resolution, still compare.
  text = text.gsub(/^(\s+obj )\d+( → binding_id: \d+)$/, '\1<NODE>\2')
  text
end

materialize_fixtures

cases = build_cases
cases = cases.select { |c| c[:name].match?(Regexp.new(filter)) } if filter

## Spawn a case and return `[stdout, stderr, status]`.  A spawn/wait capture,
## not Open3: Open3's reader threads trip a Ruby 4.0 VM teardown segfault on a
## long sweep (the same reason diag_parity/lint_parity use spawn).
def capture_case(env, binary, argv, chdir, root)
  out_path = File.join(root, "tmp", "cli-parity", "stdout")
  err_path = File.join(root, "tmp", "cli-parity", "stderr")
  FileUtils.rm_f([out_path, err_path])
  pid = Process.spawn(env, binary, *argv, chdir: chdir, out: out_path, err: err_path)
  _pid, status = Process.wait2(pid)
  [File.binread(out_path).force_encoding(Encoding::UTF_8),
   File.binread(err_path).force_encoding(Encoding::UTF_8),
   status]
end

# The fixture is the compiler's own recorded behavior: the Ruby host is gone,
# so there is no live comparison mode.
# Build cases report `[cached]` on a warm cache, so record and replay both
# need the same cache history.  An empty per-run root makes every run cold
# and keeps the user's real cache untouched.
cache_root = File.join(ROOT, "tmp", "cli-parity", "cache")
FileUtils.rm_rf(cache_root)
FileUtils.mkdir_p(cache_root)

actual = {}
cases.each do |c|
  isolate_backup = c[:isolate] ? snapshot_dir(c[:cwd]) : nil
  sout, serr, status = capture_case({ "XDG_CACHE_HOME" => cache_root }, self_bin, c[:argv], c[:cwd], ROOT)
  restore_dir(c[:cwd], isolate_backup) if isolate_backup
  FileUtils.rm_rf(isolate_backup) if isolate_backup
  # Whether a build reports `[cached]` depends on artifacts left by earlier
  # cases in the sequence, so it is not a stable golden property.  Collapse the
  # whole line.  `cache status` counts and sizes are normalized in `normalize`.
  recorded_stdout = normalize(sout, self_bin: self_bin)
                      .gsub(/^built .*$/, "built <TARGET>")
  actual[c[:name]] = {
    "stdout" => recorded_stdout,
    "stderr" => normalize(serr, self_bin: self_bin),
    "rc" => c[:ignore_rc] ? 0 : (status.exitstatus || (128 + status.termsig.to_i)),
  }
end

if record_path
  Golden.write(record_path, "cli_parity", actual)
  puts "recorded #{actual.length} case(s) -> #{record_path}" unless quiet
  exit 0
end

expected = Golden.read(expect_path, "cli_parity")
expected = expected.select { |name, _| actual.key?(name) } if filter
diffs = Golden.diff(expected, actual)
puts format("cases=%d golden=%d differ=%d", actual.length, expected.length, diffs.length)
diffs.first(max_diffs).each { |line| puts "  #{line}" }
exit(diffs.empty? ? 0 : 1)
