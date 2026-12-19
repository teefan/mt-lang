#!/usr/bin/env ruby
# frozen_string_literal: true
#
# split_build — prove that multi-TU `--split` emission is behaviorally identical
# to the single-file build and that the split-built compiler still passes both
# in-language suites.
#
# Usage:
#   tools/split_build.rb [--self PATH] [--quick] [--jobs N]
#
# --quick runs only the sample builds (used by CI); the default also split-builds
# the compiler and runs `test projects/mtc` and `test/mt` with it.
# --jobs N bounds the split object compile and the test-file workers
# (default: CPU count, capped at 4).

require "fileutils"
require "open3"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
self_bin = File.join(ROOT, "build/stage2/mtc")
source_version = File.read(File.join(ROOT, "projects/mtc/src/mtc/cli_help.mt"))[/^public const VERSION: str = "([^"]+)"/, 1]
self_test_count = Dir[File.join(ROOT, "projects/mtc/test/*.mt")].length
main_test_count = Dir[File.join(ROOT, "test/mt/**/*.mt")]
  .reject { |path| path.include?("/fixtures/") }
  .length
quick = false
jobs = [[`nproc 2>/dev/null`.to_i, 4].min, 1].max

argv = ARGV.dup
until argv.empty?
  arg = argv.shift
  case arg
  when "--self"
    self_bin = File.expand_path(argv.shift.to_s, ROOT)
  when "--quick"
    quick = true
  when "--jobs"
    jobs = argv.shift.to_i
  when "-h", "--help"
    puts "usage: tools/split_build.rb [--self PATH] [--quick] [--jobs N]"
    exit 0
  else
    warn "error: unknown argument #{arg}"
    exit 2
  end
end
jobs = 1 if jobs < 1
jobs = 4 if jobs > 4

unless File.executable?(self_bin)
  warn "error: compiler not executable: #{self_bin}"
  exit 2
end

failures = []

def capture(*argv)
  Open3.capture3({ "MILK_TEA_MODULE_ROOT" => ROOT }, *argv, chdir: ROOT)
end

def report_failure(failures, name, message)
  failures << "#{name}: #{message}"
end

def run_case(failures, bin, name, source)
  Dir.mktmpdir("mtc-split-gate-") do |dir|
    single = File.join(dir, "single")
    split = File.join(dir, "split")
    out, err, status = capture(bin, "build", "--single-file", source, "-I", ROOT, "-o", single, "--no-cache")
    unless status.success?
      report_failure(failures, "#{name}-single-build", (out + err).lines.last(8).join)
      return
    end
    out, err, status = capture(bin, "build", "--split", source, "-I", ROOT, "-o", split, "--no-cache")
    unless status.success?
      report_failure(failures, "#{name}-split-build", (out + err).lines.last(8).join)
      return
    end
    single_out, single_err, single_status = capture(single)
    split_out, split_err, split_status = capture(split)
    unless single_out == split_out && single_status.exitstatus == split_status.exitstatus
      report_failure(
        failures,
        name,
        "single stdout/exit #{single_out.inspect}/#{single_status.exitstatus} != " \
        "split #{split_out.inspect}/#{split_status.exitstatus}; stderr=#{split_err.inspect}"
      )
    end
  end
end

def stats(out)
  match = out.match(/split: (\d+) object\(s\) reused, (\d+) compiled/)
  return nil unless match
  [match[1].to_i, match[2].to_i]
end

def plan_lines(text)
  text.lines.map(&:chomp).select { |line| line.start_with?("plan: ") }
end

def expect_plan(failures, name, output, expected)
  actual = plan_lines(output)
  return if actual == expected

  report_failure(
    failures,
    name,
    "plan mismatch\nexpected:\n#{expected.join("\n")}\nactual:\n#{actual.join("\n")}\n#{output.lines.last(8).join}"
  )
end

def cache_case(failures, bin)
  Dir.mktmpdir("mtc-split-cache-") do |dir|
    lib = File.join(dir, "lib.mt")
    main = File.join(dir, "main.mt")
    nonce = "#{Process.pid}_#{Time.now.to_i}"
    File.write(lib, <<~MT)
      public function value_#{nonce}() -> int:
          return 1
    MT
    File.write(main, <<~MT)
      import lib

      function main() -> int:
          return lib.value_#{nonce}()
    MT
    output = File.join(dir, "app")
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--explain")
    first = stats(out + err)
    unless status.success? && first == [0, 2]
      report_failure(failures, "object-cache-first", "status=#{status.exitstatus} stats=#{first.inspect} #{(out + err).lines.last(6).join}")
      next
    end
    expect_plan(
      failures, "object-cache-first-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
      ]
    )
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--explain")
    second = stats(out + err)
    unless status.success? && second == [2, 0]
      report_failure(failures, "object-cache-hit", "status=#{status.exitstatus} stats=#{second.inspect} #{(out + err).lines.last(6).join}")
      next
    end
    expect_plan(
      failures, "object-cache-hit-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
      ]
    )
    File.write(lib, <<~MT)
      public function value_#{nonce}() -> int:
          return 2
    MT
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--explain")
    third = stats(out + err)
    unless status.success? && third == [1, 1]
      report_failure(failures, "object-cache-edit", "status=#{status.exitstatus} stats=#{third.inspect} #{(out + err).lines.last(6).join}")
      next
    end
    expect_plan(
      failures, "object-cache-edit-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit main frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=1 compiled=1",
      ]
    )
    _out, _err, run_status = capture(output)
    unless run_status.exitstatus == 2
      report_failure(failures, "object-cache-run", "exit #{run_status.exitstatus} != 2")
    end
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--no-cache", "--explain")
    unless status.success?
      report_failure(failures, "explain-no-cache-build", "status=#{status.exitstatus} #{(out + err).lines.last(6).join}")
      next
    end
    expect_plan(
      failures, "explain-no-cache-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=off object-cache=off",
        "plan: unit main frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit lib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
      ]
    )
    single_output = File.join(dir, "single")
    out, err, status = capture(bin, "build", "--single-file", main, "-I", dir, "-o", single_output, "--explain")
    unless status.success?
      report_failure(failures, "explain-single-build", "status=#{status.exitstatus} #{(out + err).lines.last(6).join}")
      next
    end
    expect_plan(failures, "explain-single-miss-plan", out + err, ["plan: mode=single-file kind=executable binary-cache=miss"])
    out, err, status = capture(bin, "build", "--single-file", main, "-I", dir, "-o", single_output, "--explain")
    unless status.success?
      report_failure(failures, "explain-single-hit-build", "status=#{status.exitstatus} #{(out + err).lines.last(6).join}")
      next
    end
    expect_plan(failures, "explain-single-hit-plan", out + err, ["plan: mode=single-file kind=executable binary-cache=hit"])
  end
end

def late_module_case(failures, bin)
  Dir.mktmpdir("mtc-split-late-") do |dir|
    lib = File.join(dir, "latelib.mt")
    main = File.join(dir, "latemain.mt")
    output = File.join(dir, "app")
    File.write(lib, "public function value() -> int:\n    return 7\n")
    File.write(main, "import latelib\n\nfunction main() -> int:\n    return 0\n")
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--explain")
    unless status.success?
      report_failure(failures, "late-module-first", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    expect_plan(
      failures, "late-module-first-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit latemain frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=1 reused=0 compiled=1",
      ]
    )
    # A body-only edit now reaches latelib.value(), which had no unit in the
    # first build; the interface-loaded module must trigger a full-source retry.
    File.write(main, "import latelib\n\nfunction main() -> int:\n    return latelib.value()\n")
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--explain")
    unless status.success?
      report_failure(failures, "late-module-retry", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    expect_plan(
      failures, "late-module-retry-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit latemain frontend=source lowering=full unit-c=miss object=miss",
        "plan: unit latelib frontend=source lowering=full unit-c=miss object=miss",
        "plan: totals objects=2 reused=0 compiled=2",
      ]
    )
    _o, _e, run_status = capture(output)
    unless run_status.exitstatus == 7
      report_failure(failures, "late-module-run", "exit #{run_status.exitstatus} != 7")
    end
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output, "--explain")
    unless status.success?
      report_failure(failures, "late-module-warm", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    expect_plan(
      failures, "late-module-warm-plan", out + err,
      [
        "plan: mode=split kind=executable runtime=off unit-cache=on object-cache=on",
        "plan: unit latemain frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: unit latelib frontend=mti lowering=interface unit-c=hit object=hit",
        "plan: totals objects=2 reused=2 compiled=0",
      ]
    )
  end
end


def isolation_case(failures, bin)
  Dir.mktmpdir("mtc-split-isolation-") do |dir|
    lib = File.join(dir, "lib.mt")
    other = File.join(dir, "other.mt")
    main = File.join(dir, "main.mt")
    output = File.join(dir, "app")
    File.write(lib, <<~MT)
      public struct Point:
          x: int
          y: int

      struct Secret:
          a: int
          b: int

      function secret_value(s: Secret) -> int:
          return s.a + s.b

      public function point_sum(p: Point) -> int:
          return p.x + p.y

      public function hidden_sum() -> int:
          let s = Secret(a = 4, b = 6)
          return secret_value(s)
    MT
    File.write(other, "public function base() -> int:\n    return 10\n")
    File.write(main, <<~MT)
      import lib
      import other

      function main() -> int:
          let p = lib.Point(x = 1, y = 2)
          return lib.point_sum(p) + lib.hidden_sum() + other.base()
    MT

    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output)
    first = stats(out + err)
    unless status.success? && first == [0, 3]
      report_failure(failures, "isolation-first", "status=#{status.exitstatus} stats=#{first.inspect} #{(out + err).lines.last(6).join}")
      next
    end
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output)
    hit = stats(out + err)
    unless status.success? && hit == [3, 0]
      report_failure(failures, "isolation-hit", "status=#{status.exitstatus} stats=#{hit.inspect}")
      next
    end
    File.write(other, "public function base() -> int:\n    return 20\n")
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output)
    other_edit = stats(out + err)
    unless status.success? && other_edit == [2, 1]
      report_failure(failures, "isolation-other-body", "stats=#{other_edit.inspect} #{(out + err).lines.last(6).join}")
      next
    end
    _o, _e, run_status = capture(output)
    unless run_status.exitstatus == 33
      report_failure(failures, "isolation-other-run", "exit #{run_status.exitstatus} != 33")
    end
    File.write(lib, <<~MT)
      public struct Point:
          x: int
          y: int

      struct Secret:
          a: int
          b: int

      function secret_value(s: Secret) -> int:
          return s.a + s.b + 1

      public function point_sum(p: Point) -> int:
          return p.x + p.y

      public function hidden_sum() -> int:
          let s = Secret(a = 4, b = 6)
          return secret_value(s)
    MT
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output)
    private_edit = stats(out + err)
    unless status.success? && private_edit == [2, 1]
      report_failure(
        failures,
        "isolation-private-change",
        "private helper change stats=#{private_edit.inspect} expected [2, 1] #{(out + err).lines.last(6).join}"
      )
      next
    end
    File.write(lib, <<~MT)
      public struct Point:
          x: int
          y: int
          z: int

      struct Secret:
          a: int
          b: int

      function secret_value(s: Secret) -> int:
          return s.a + s.b + 1

      public function point_sum(p: Point) -> int:
          return p.x + p.y + p.z

      public function hidden_sum() -> int:
          let s = Secret(a = 4, b = 6)
          return secret_value(s)
    MT
    File.write(main, <<~MT)
      import lib
      import other

      function main() -> int:
          let p = lib.Point(x = 1, y = 2, z = 3)
          return lib.point_sum(p) + lib.hidden_sum() + other.base()
    MT
    out, err, status = capture(bin, "build", "--split", main, "-I", dir, "-o", output)
    layout_edit = stats(out + err)
    unless status.success? && layout_edit == [1, 2]
      report_failure(
        failures,
        "isolation-layout-change",
        "public layout change stats=#{layout_edit.inspect} expected [1, 2] #{(out + err).lines.last(6).join}"
      )
      next
    end
    _o, _e, run_status = capture(output)
    unless run_status.exitstatus == 37
      report_failure(failures, "isolation-layout-run", "exit #{run_status.exitstatus} != 37")
    end
  end
end

def archive_case(failures, bin)
  Dir.mktmpdir("mtc-split-archive-") do |dir|
    lib = File.join(dir, "libonly.mt")
    archive = File.join(dir, "libonly.a")
    File.write(lib, <<~MT)
      public const ANSWER: uint = 7

      const SECRET: uint = 3

      public var counter: uint = 1

      var secret_counter: uint = 2

      function private_helper() -> int:
          return int<-SECRET + int<-secret_counter

      public function used() -> int:
          return private_helper()

      public function exported_only() -> int:
          return 42
    MT
    out, err, status = capture(bin, "build", "--split", lib, "-I", dir, "--kind", "static", "--no-cache", "-o", archive)
    unless status.success? && File.file?(archive)
      report_failure(failures, "archive-build", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    members, _merr, mstatus = capture("ar", "t", archive)
    unless mstatus.success? && members.lines.length >= 1
      report_failure(failures, "archive-members", "ar t failed: #{members.inspect}")
      next
    end
    symbols, _serr, sstatus = capture("nm", archive)
    unless sstatus.success? && symbols.match?(/ T libonly_exported_only$/m) && symbols.match?(/ T libonly_used$/m)
      report_failure(failures, "archive-public-retention", "missing exported public functions in archive")
      next
    end
    unless symbols.match?(/ R libonly_ANSWER$/m)
      report_failure(failures, "archive-public-const", "missing external public constant in archive")
    end
    shared = File.join(dir, "libonly.so")
    out, err, status = capture(bin, "build", "--split", lib, "-I", dir, "--kind", "shared", "--no-cache", "-o", shared)
    unless status.success? && File.file?(shared)
      report_failure(failures, "shared-build", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    dynamic_symbols, _der, dstatus = capture("nm", "-D", "--defined-only", shared)
    unless dstatus.success? && dynamic_symbols.match?(/ T libonly_exported_only$/m) &&
           dynamic_symbols.match?(/ R libonly_ANSWER$/m) && dynamic_symbols.match?(/ D libonly_counter$/m)
      report_failure(failures, "shared-public-api", "missing public symbols in shared object: #{dynamic_symbols.lines.grep(/libonly/).join}")
    end
    if dynamic_symbols.match?(/libonly_private_helper|libonly_SECRET|libonly_secret_counter/)
      report_failure(failures, "shared-hidden-private", "private symbols leaked into shared dynamic table")
    end
  end
end

def shared_runtime_case(failures, bin)
  Dir.mktmpdir("mtc-split-shared-runtime-") do |dir|
    main = File.join(dir, "main.mt")
    keep = File.join(dir, "keep")
    output = File.join(dir, "app")
    File.write(main, <<~MT)
      function main() -> int:
          let s = "abc"
          var i = 1
          return int<-s[i] - 97
    MT
    out, err, status = capture(
      bin, "build", main, "-I", dir, "--no-cache", "--shared-runtime", "--explain",
      "--keep-c", keep, "-o", output
    )
    unless status.success? && File.file?(output)
      report_failure(failures, "shared-runtime-build", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    shared_plan = plan_lines(out + err)
    unless shared_plan.include?("plan: mode=split kind=executable runtime=on unit-cache=off object-cache=off") &&
           shared_plan.include?("plan: runtime object=miss") &&
           shared_plan.include?("plan: totals objects=2 reused=0 compiled=2")
      report_failure(failures, "shared-runtime-explain", "unexpected plan: #{shared_plan.inspect}")
    end
    _rout, _rerr, run_status = capture(output)
    unless run_status.exitstatus == 1
      report_failure(failures, "shared-runtime-run", "exit #{run_status.exitstatus} != 1")
      next
    end
    runtime_c = File.join(keep, "runtime.c")
    unit_c = File.join(keep, "unit_0.c")
    unless File.file?(runtime_c) && File.file?(unit_c)
      report_failure(failures, "shared-runtime-files", "missing runtime.c or unit_0.c")
      next
    end
    runtime_text = File.read(runtime_c)
    unit_text = File.read(unit_c)
    unless runtime_text.include?("uint8_t mt_str_index(mt_str text, uintptr_t index) {") &&
           runtime_text.include?("_Noreturn void mt_fatal(const char* message) {")
      report_failure(failures, "shared-runtime-definitions", "runtime.c lacks external helper definitions")
    end
    if unit_text.include?("uint8_t mt_str_index(mt_str text, uintptr_t index) {") ||
       unit_text.include?("static _Noreturn void mt_fatal(const char* message) {")
      report_failure(failures, "shared-runtime-unit-duplicate", "module unit still defines shared helpers")
    end
    unless unit_text.include?("uint8_t mt_str_index(mt_str text, uintptr_t index);") &&
           unit_text.include?("_Noreturn void mt_fatal(const char* message);")
      report_failure(failures, "shared-runtime-prototypes", "module unit lacks external helper prototypes")
    end
    symbols, _serr, sstatus = capture("nm", output)
    if sstatus.success? && symbols.scan(/ T mt_fatal$/).length != 1
      report_failure(failures, "shared-runtime-symbol-count", "mt_fatal not emitted exactly once")
    end

    # Extended helper families (format/slice/string-equality/async/builtin)
    # live once in runtime.c with external linkage.
    unless runtime_text.include?("mt_str mt_format_str_make(uintptr_t len) {") &&
           runtime_text.include?("mt_str mt_str_slice(mt_str text, uintptr_t start, uintptr_t stop) {") &&
           runtime_text.include?("bool mt_str_equal(mt_str left, mt_str right) {") &&
           runtime_text.include?("void* mt_async_alloc(uintptr_t size) {") &&
           runtime_text.include?("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {") &&
           runtime_text.include?("mt_str mt_format_str_make_scratch(uintptr_t len) {")
      report_failure(failures, "shared-runtime-extended-helpers", "runtime.c lacks extended shared helper definitions")
    end
    if runtime_text.include?("static mt_str mt_format_str_make(")
      report_failure(failures, "shared-runtime-format-static", "format helper still static in runtime.c")
    end
    if unit_text.include?("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {")
      report_failure(failures, "shared-runtime-scratch-duplicate", "module unit defines the scratch allocator")
    end
  end
  Dir.mktmpdir("mtc-split-shared-format-") do |dir|
    format_src = File.join(ROOT, "conformance/stdlib/format_spec.mt")
    keep = File.join(dir, "keep")
    output = File.join(dir, "app")
    out, err, status = capture(
      bin, "build", format_src, "-I", ROOT, "--no-cache", "--shared-runtime",
      "--keep-c", keep, "-o", output
    )
    unless status.success? && File.file?(output)
      report_failure(failures, "shared-runtime-format-build", "status=#{status.exitstatus} #{(out + err).lines.last(8).join}")
      next
    end
    _rout, _rerr, run_status = capture(output)
    unless run_status.exitstatus == 0
      report_failure(failures, "shared-runtime-format-run", "exit #{run_status.exitstatus} != 0")
    end
    runtime_c = File.join(keep, "runtime.c")
    unit_c = File.join(keep, "unit_0.c")
    unless File.file?(runtime_c) && File.file?(unit_c)
      report_failure(failures, "shared-runtime-format-files", "missing runtime.c or unit_0.c")
      next
    end
    runtime_text = File.read(runtime_c)
    unit_text = File.read(unit_c)
    unless unit_text.include?("mt_str mt_format_str_make(uintptr_t len);") &&
           unit_text.include?("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment);") &&
           !unit_text.include?("mt_str mt_format_str_make(uintptr_t len) {")
      report_failure(failures, "shared-runtime-format-prototype", "module unit lacks shared format helper prototype")
    end
    unless runtime_text.include?("mt_str mt_format_str_make(uintptr_t len) {") &&
           runtime_text.include?("void* mt_scratch_alloc(uintptr_t size, uintptr_t alignment) {")
      report_failure(failures, "shared-runtime-format-def", "runtime.c missing non-static format helper definition")
    end
  end
end

shared_runtime_case(failures, self_bin)
run_case(failures, self_bin, "array_to_span", "conformance/memory/array_to_span.mt")
run_case(failures, self_bin, "string_builder", "conformance/stdlib/string_builder.mt")
run_case(failures, self_bin, "defer_order", "conformance/control/defer_order.mt")
run_case(failures, self_bin, "tuple_literal", "conformance/types/tuple_array_literal.mt")
cache_case(failures, self_bin)
late_module_case(failures, self_bin)
isolation_case(failures, self_bin)
archive_case(failures, self_bin)

unless quick
  Dir.mktmpdir("mtc-split-self-") do |dir|
    compiler = File.join(dir, "mtc-split")
    out, err, status = capture(
      self_bin, "build", "--split", "projects/mtc", "-I", ROOT, "-o", compiler, "--jobs", jobs.to_s
    )
    unless status.success?
      report_failure(failures, "compiler-split-build", (out + err).lines.last(12).join)
      next
    end
    out, err, status = capture(compiler, "version")
    unless status.success? && source_version && out.include?(source_version)
      report_failure(failures, "compiler-split-version", (out + err).lines.last(4).join)
    end
    out, err, status = capture(compiler, "test", "projects/mtc", "-I", ROOT, "--timeout", "120", "--jobs", jobs.to_s)
    unless status.success? && out.include?("#{self_test_count} test file(s), 0 failed")
      report_failure(failures, "compiler-split-self", (out + err).lines.last(6).join)
    end
    out, err, status = capture(compiler, "test", "test/mt", "-I", ROOT, "--timeout", "120", "--jobs", jobs.to_s)
    unless status.success? && out.include?("#{main_test_count} test file(s), 0 failed")
      report_failure(failures, "compiler-split-test-mt", (out + err).lines.last(6).join)
    end
  end
end

failures.each { |failure| puts "FAIL - #{failure}" }
puts "split_build: #{failures.empty? ? "ok" : "failed"} (#{quick ? "quick" : "full"})"
exit(failures.empty? ? 0 : 1)
