# Milk Tea Testing Guide

This guide documents the in-language testing surface: the `assert`/`expect`/`expect_eq`/`expect_ne` intrinsics, the `@[test]` attribute, and the `mtc test` runner. The assertion intrinsics are part of the built-in callable surface (see `language-manual.md` §7); there is no standard-library testing module to import.

## 1. Assertions

Four abort-based assertion intrinsics are available in every module, in both tests and ordinary code:

```mt
assert(condition, message?)            # runtime check
expect(condition, message?)            # always-on test assertion
expect_eq(actual, expected, message?)  # compares with the language `==`
expect_ne(actual, expected, message?)  # compares with `!=`
```

Rules:

- `condition` must be `bool`. `expect_eq`/`expect_ne` compare with the language `==`/`!=` operators, so they work for primitives, `str`, structs, variants, and arrays.
- `message` (when given) must be `str` or `cstr`; a `f"..."` format string flows straight in. When omitted, the compiler synthesizes a message carrying the source location.
- On failure the program aborts through the same path as `fatal`. The message is only evaluated on the failing path, so a `f"..."` message costs nothing while the assertion holds.
- `assert` defaults to always-on. `expect` is the test-flavored form and is always on.
- A literal-false `assert(false, ...)` or `expect(false, ...)` is treated as terminating control flow (like `static_assert(false, ...)`), so it satisfies contexts that require guaranteed exit, such as the `else:` block of a `let ... else:` guard.

## 2. Tests

Tests are ordinary functions annotated with `@[test]`. They take no parameters and return `void`; a failing assertion aborts the test.

```mt
function square(x: int) -> int:
    return x * x

@[test]
function test_square() -> void:
    expect_eq(square(3), 9)
    expect(square(4) > 0, "square must be positive")
```

Rules:

- A test file must not define `main`; `mtc test` synthesizes the entry point.
- A function annotated with `@[test] @[expect_fatal]` is a death test: it must abort (via `fatal`, a failed assertion, or a failed safety check) to pass.

## 3. Running Tests

```sh
mtc test PATH            # run @[test] functions in one file
mtc test DIR             # recursively run every test file under a directory
```

`mtc test` builds one runner binary per test file and runs each test in its own process, so an aborting assertion is isolated to its own test and cannot suppress the results of its siblings. Passing tests print `ok   - name`; failures print `FAIL - name: message`. The run is sandboxed with a wall-clock timeout (default 30s) and an address-space memory cap (default 1024 MB); the cap is applied with `prlimit --as=...` directly to the runner (no `bash -c 'ulimit -v ...'` wrapper), so a large inherited environment cannot make the wrapper fail before the runner starts.

Options:

- `--timeout SECONDS` — per-test wall-clock timeout
- `--mem MB` — per-test address-space memory cap
- `--jobs N` — run up to N test files concurrently in isolated worker processes; output order, filters, the summary and TAP/JUnit are unchanged (default 1, sequential)
- `-n SUBSTRING` — run only tests whose name contains SUBSTRING
- `--format tap|junit` — machine-readable results for CI
- `--sanitize` — build with AddressSanitizer/UBSan; any sanitizer error fails the run
- `--profile debug|release`, `--platform linux|windows|wasm|android`, `--cc COMPILER` — build controls, same as `mtc build` (`--platform android` is rejected by `mtc test`; use `mtc-tools android_smoke`, which covers console + native builds, multi-ABI APK/AAB packaging, release signing, clean/cache checks, live streaming/crash/asset-cache/platform-API, Phase 7 crypto/gzip/durable/SQLite/HTTPS, Phase 9 PCRE2/cJSON/std.json/Flecs/Box2D/Box3D/miniaudio binding checks, and native raylib window/texture/audio checks on-device, and runs in CI when the SDK/NDK are installed)

A file containing `# expect-error: <text>` is a compile-fail fixture: `mtc test` requires the compiler to reject it with a diagnostic containing that text, instead of running it. The canonical negative-diagnostic corpus is `test/mt/diagnostics/`, one fixture per rejected construct; the expected text is deliberately short enough to survive message wording changes.

A file that does not parse is reported with its parse diagnostics and fails the run (non-zero exit), so a syntax error cannot silently reduce the suite. Compare the `N test file(s)` count against `ls DIR/*.mt` if you are unsure whether discovery found every file.

## 4. Example

```mt
# tests/vec_test.mt
import std.vec as vec

@[test]
function test_vec_push_and_len() -> void:
    var values = vec.Vec[int].create()
    defer: values.release()
    values.push(1)
    values.push(2)
    expect_eq(values.len(), 2)

@[test]
@[expect_fatal]
function test_vec_oob_aborts() -> void:
    var values = vec.Vec[int].create()
    defer: values.release()
    values.push(1)
    values.at(5)
```

```sh
mtc test tests
```

See the `mtc test --help` text for the current full option list.

## 5. Conformance suite

`conformance/` is a small, **spec-derived** suite separate from `test/mt`.
Each case cites a manual/README section in a leading `# Spec:` line, and its
sibling JSON expectation is checked in and reviewed; `tools/mtc-tools conformance`
has no record or update mode.

- Run cases compare exact stdout, exit status, and optional stderr substrings.
- Check cases compare the exact number of `error[...]` diagnostics plus code,
  message substring, and (when present) line/column.
- Strict assignability is default-on. Cases that set `"strict": true` use
  `--strict-types` explicitly; strict warnings are never silently accepted as
  expected output.
- The suite is a fast hard gate: `tools/gates.sh --areas conformance --run`.
  CI runs it after bootstrap alongside the zero-warning strict-types census.

```sh
tools/mtc-tools conformance --self build/stage2/mtc
```

## 6. Watch loop

`tools/mtc-tools watch_smoke` starts `mtc watch` over a three-module project and checks
the leaf, core, and no-op save paths. It asserts that the ModuleCache counters
advance for real edits, stay fixed for a no-op save, that the split build
recompiles one object for a leaf/core edit and zero for a no-op, and that a
100-cycle soak leaves RSS and FD counts flat (4 MiB / 4 FDs). The watcher keeps
parse/analysis in-process and forks the lowering/C/link child, so per-build IR
memory is released by process exit.

The same harness also runs an asset-change check and a supervised `--run
--restart` scenario: it starts marker A, edits to B while A is alive, injects a
compile error and verifies B survives, repairs to C and verifies B stops and C
starts once, triggers rebuilds via an asset edit, an `-I` include-root edit, and
fast consecutive edits, then sends SIGINT and verifies no managed child remains.
Default outputs are asserted under `build/`.

```sh
tools/mtc-tools watch_smoke --self build/stage2/mtc --soak 100
```

Native regression files for the compiler/std fixes include
`test/mt/json_strict_test.mt`, `test/mt/json_codec_test.mt`,
`test/mt/type_comparison_test.mt`, `test/mt/attribute_test.mt`,
`projects/mtc/test/packages_test.mt` (portable schema-3 lock paths, moved and
simultaneous clones, legacy migration, absolute external paths and pins), and
`projects/mtc/test/scaffold_test.mt` (name normalization, templates, refusal
rules, init preservation and injected rollback).

## 7. IR verification

`--verify-ir` runs `ir_verify.mt` after lowering for `build`, `run`, `lower`,
and `emit-c`.  The dev gate builds the compiler with the seed and then runs
`tmp/mtc-dev lower --verify-ir projects/mtc/src/mtc/main.mt -I .`, so lowering
changes are checked against the full compiler IR.  `projects/mtc/test/ir_verify_test.mt`
constructs invalid programs directly and covers each rejection path; it is part
of the 23-file self-host suite.

## 6. Compiler service tests and gates

The AI-first services (`mtc query`, `context`, `impact`, `verify`) are covered
at three levels:

- `projects/mtc/test/query_services_test.mt` (run by `mtc test projects/mtc`):
  native contract tests for shared snapshot facts, UTF-8/byte ranges, candidate
  disambiguation, comment/string/shadow filtering, symbol impact selection,
  snapshot freshness across edits/additions, process-runner UTF-8 repair,
  truncation/timeout cleanup, and failure-envelope well-formedness.  Review
  regressions add root/nested Git `-z` path discovery (Vietnamese, whitespace,
  tabs, quotes, staged/unstaged, untracked, removals, quotePath, moved branch
  refs), injected failed/malformed/invalid-byte Git discovery (including
  `read-tree`/`checkout-index`), declared `build.assets`/directory/binary/
  header/shared-dependency freshness and incomplete-input coverage, UTF-8
  split/fit/two-stream/malformed-child boundaries, report capture beyond the
  display cap, and structured TAP parser coverage (malformed, missing,
  duplicate, skipped, mixed, fixture, >64 KiB).  M3.2 adds native
  export-ignore/export-subst restoration, raw revision input reconciliation
  (CRLF, ignored declared assets, README irrelevance, removal), direct
  changed-verification decision matrix without Git, C-source header leaf
  freshness and query-symbol declaration-vs-full JSON parity.  M3.3 adds
  conservative native-input coverage for arbitrary `.inc`/extensionless
  leaves, nested `src/out` generated headers and sibling include roots, with
  deletion/restore freshness, README/artifact/declared-output/compiler-sidecar
  negative controls and pure-Milk-Tea no-scan behavior; pinned revision
  attribute coverage (base bytes, unstaged/staged nested overrides, reverse
  toggle, older `--since`, real edit) with isolated temporary-index checkout
  and fake-git read-tree/checkout-index failures; compiler `std`/system header
  exclusion; and invocation-cwd test runner evidence.  M3.3.1 adds executable
  `.inc`, hidden `.generated` leaf and `.git`-internals coverage, actual
  `build.output` and executable-sidecar output controls (a sidecar on a
  non-executable file does not suppress it), builtin `array`/`str` constructor
  non-edges versus genuine indirect-call fallback, and the two-module
  selective verification contract.  M4.2 adds native project/relationship
  discovery tests: full/bounded/human project metadata with active-module and
  test/expect-error scope and root-relative paths, single/multiple callers and
  callees (imported alias, methods, generic specialization, recursion,
  unresolved callable/dynamic call gaps and no-callee empty results), proven
  interface/interface-method implementations, no-results versus dynamic
  dispatch coverage, unsupported-kind helper and UTF-8 bounded output.  The
  M4.2 review follow-up adds structured retry metadata coverage across all
  four discovery subcommands: complete retry argv for monorepo-root and
  nested-cwd targets, package-less files with `-I`, Unicode/spaces operands,
  `--select`, explicit platforms, lock modes and positional `--` separators;
  replay from the original cwd with the same query/symbol identity, unchanged
  full counts, increasing coverage and final completeness (while preserving
  dynamic-dispatch gaps); unsafe absolute tokens yield null argv/next plus an
  explicit reuse instruction; bounded ambiguous/invalid-selection/target
  failures carry exact matched/returned/omitted counts, bounded candidate
  prefixes and actionable diagnostics while retaining failure codes and exit
  status.
- `tools/mtc-tools services_smoke --self build/stage2/mtc`: end-to-end CLI
  smoke over disposable Git package fixtures.  It checks help/completions,
  candidate lookup and `--select`, references/context JSON/Markdown and
  `--max-bytes` (minimum−1 failure, minimum success, 2048, 8192), impact
  symbol/revision selection, failing and repaired `verify` runs, no-change
  behavior, invalid-base/missing-symbol failure JSON, invalid-option stderr
  behavior, and existing `inspect`/`check` regression behavior.  Review
  coverage adds real application `build.assets` cases (modified, added and
  removed files), README irrelevance vs incomplete/unclassifiable input,
  shared local dependency manifest/source/header inputs, UTF-8-safe CLI output
  truncation, TAP fixture-only/mixed/large/final-failure accounting, Git
  discovery failure JSON, synchronized asset/header stale-edit detection,
  and SIGINT cancellation with process-group/descendant/temp-output cleanup.
  M3.2 smoke adds query-symbol Unicode/broken/stable-JSON cases, direct
  changed-verification fallback pass/fail/missing-input/zero-test/clean cases,
  clean/export/export-subst/CRLF/ignored build-input fixtures with packaged
  asset byte checks, nested sibling-dependency parity with full verification,
  and synchronized C-source leaf-header staleness detection.  M3.3 smoke adds
  separate-working-tree `.h`/`.inc`/extensionless impact/changed/full matrix,
  value-only execution with real test counters, synchronized stale detection
  for generated `src/out` and sibling include leaves, deletion/restore,
  README/compiler-output/physical sidecar negative controls, pinned attribute
  no-phantom checks across unstaged/staged/nested/reverse/older revisions and
  real edits, std.libc system-header coverage and invocation-cwd test reads.
  M3.3.1 smoke adds executable `nested/leaf.inc` (mode 100755) and hidden
  `.generated/leaf.inc` fixtures without explicit `-I`, baseline full passes
  before injection, value-only/synchronized-stale hidden cases, and a
  two-independent-module/two-runner `verify --changed` matrix proving exact
  one-runner selection and executed failure for either module, selective pass,
  and full fallback for a genuine indirect callable call.  M4.2 smoke adds
  end-to-end `query project`/`callers`/`callees`/`implementations` fixture
  checks: package/nested-package resolution, standalone file-target gap with
  `-I`, test/expect-error `has_tests` distinction, UTF-8 docs/valid JSON,
  same-output relocation and deterministic repeats, direct callers with
  multiple sites/imported aliases, method/generic/recursive/unresolved callee
  edges and indirect-caller coverage gaps, proven implementation mappings with
  unknown dynamic dispatch, no-results success versus unsupported-target JSON
  failure, minimum-budget and truncation omissions in JSON/human, ambiguous/
  missing targets, unknown-subcommand and legacy `--max-bytes` syntax
  rejection, plus same-snapshot cross-checks against references, context and
  impact.  The review follow-up smoke adds structured retry replay from the
  original cwd across project lock modes/platform/counts, callers with
  Unicode/space package, monorepo root, `--path` option values,
  implementations dynamic gaps, nested cwd `..`, package-less `-I`, `--`
  separator and unsafe absolute tokens; bounded ambiguous-target errors with
  counts/diagnostic/retry and `--select` resolution; human retry guidance;
  single/batch `format --write` safe-writer policy (regular bytes/mode/output/
  no-op/cleanup, read-only refusal preserving bytes/mode, read-only `--check`
  allowed, symlink/hardlink refusal preserving peers, mixed-batch continuation
  and `formatted N of M file(s)` nonzero status, read-only parent failure with
  no temp leftovers); and width 70-74 CLI/config fixed points plus default
  width on the capsule fixture with comment preservation.  It is wired as the hard `services_smoke` gate in `tools/gates.sh`
  and runs through the `services` area.
- `projects/mtc/test/repair_test.mt` adds native contracts for the
  compiler-verified repair slice: exact `var` byte range/target identity and
  bounded unified diff, apply bytes matching `expected.mt` and the existing
  `fix_engine.fix_source` output, mode preservation, replay refusal, mutated
  and implicit/explicit reference-mutation rejection, `.as_span()` view
  rejection, shadowing and two-binding disambiguation, UTF-8 (Vietnamese and
  emoji), CRLF and no-final-newline locations, stale comment/mutation/target
  plans, malformed/tampered plans, invalid byte ranges, expected mismatch,
  overlapping candidates, concurrent-edit preservation, validation refusals
  (syntax, semantics, diagnostic still present), and safe-write failure with
  the original intact.
- `tools/mtc_tools/cmd_services_smoke.mt` adds the end-to-end CLI repair
  workflow over a real Git package fixture: two byte-identical read-only JSON
  previews, no host paths/writes, expected-field checks, human preview output,
  existing `mtc lint --select prefer-let --fix` byte comparison on an
  independent copy, exact `--apply` token replacement with permission mode
  preservation, `mtc verify --full` and `--changed` both passing with one
  executed test, second-preview `no-changes` versus stale-plan replay refusal,
  malformed plan refusal, mutated/ref-parameter no-changes, ambiguous
  two-candidate preview with `--select` applying only the chosen binding,
  comment-stale plan byte preservation, and CRLF range/apply byte agreement.
- `tools/golden/cli.json` records help/completion output changes alongside the
  existing CLI oracle.  The M4.1 refresh changes only help/usage/completion
  cases for the new `repair` command (34 cases; no existing lint/check/diagnostic
  behavior changed).  Stabilization leaves those 300 rows unchanged: the
  materialized CLI fixture root now carries a default `.mt-lint.yml` so the
  repaired path-normalized ancestor-config lookup does not inherit this
  repository's enclosing lint selection.  M4.2 re-records only the 33
  help/usage/completion rows whose `query` summary/help text gained the new
  subcommands and `--max-bytes` contract; existing query symbol/references
  fixtures remain unchanged.

- `projects/mtc/test/fix_engine_test.mt`, `linter_test.mt` and
  `tidy_formatter_test.mt` add the M4.1 stabilization regressions:
  token-anchored `redundant-bool-compare` fixes for `==`/`!=`, true/false,
  literal-first refusal, multiple operands on one line, nested calls, field
  access/side effects, string/comment/escape/interpolation lookalikes, Unicode,
  CRLF, no final newline, inline suppression, type gating, idempotence and the
  LSP edit path; exact warning ranges/columns and suppression controls; config
  empty-list parsing; `prefer_let_token_edit` declaration/keyword anchoring;
  canonical singleton expression-list commas, heredoc terminator/closing-line
  layout, nested heredoc calls, CRLF, literal preservation, malformed-input
  bounded refusal and regenerated-source syntax validation.  The existing
  preserve continuation-newline decision test remains pinned (see manual
  §12.5).
- `projects/mtc/test/safe_write_test.mt` pins the shared source-writer
  contract independent of lint rules: regular replacement preserving mode and
  removing temp files, symlink/hard-link/read-only refusal without byte or
  topology changes, synchronized-hook concurrent content and metadata
  revalidation with cleanup, and parent-directory write failure preserving
  bytes and cleaning staged files.  `tidy_formatter_test.mt` also gains the
  `capsule_stack.mt`-derived width 70-74 and default-width fixed-point test
  (`F(F(x)) == F(x)`), comment/semantic preservation and parse validity, while
  the separate `--preserve` continuation exception remains pinned.
- `projects/mtc/test/repair_test.mt` extends the M4.1 repair contracts with
  binding-specific eligibility evidence (comments/strings/same-suffix names,
  parentheses/spacing/grouped `.as_span()`, local alias views, shadowed
  bindings, mutable `span[T]` parameters, editable-method receivers and FFI
  `out` targets), target file policy refusals for read-only, hard-linked and
  symbolic-link files, synchronized-hook concurrent-edit refusal and temp
  cleanup, plan scope across config ignore/dependency mutability/type changes
  and unrelated workspace edits, bounded long-context/long-line diff fragments
  with UTF-8/hunk checks, and accurate validation counts with pre-existing
  semantic errors.
- `tools/mtc_tools/cmd_services_smoke.mt` adds CLI stabilization coverage:
  executable boolean-fix behavior before/after for both literal values with
  string/comment preservation and idempotence; singleton and heredoc canonical
  execution/stability and malformed canonical write refusal preserving bytes;
  ancestor/nested config resolution across relative, `./`, absolute,
  parent-relative and directory operands plus explicit-flag override;
  validated `--select`/`--ignore` rejection before writes; read-only file and
  read-only-directory lint `--fix` failure status/path/bytes/permissions and
  mixed-batch changed/failed reporting; duplicate repair `--select`/`--apply`
  rejection, `--select` on zero candidates, read-only repair policy and bounded
  human/JSON long-line diff output.
