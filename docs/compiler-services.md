# Compiler services — `query`, `context`, `impact`, `verify` and `repair`

`mtc` exposes compiler services over the same package resolution, platform
selection, include roots, dependency graph, parser, analyzer and symbol facts
used by `mtc check`, `mtc build`, `mtc test` and `mtc inspect`.  `query`,
`context` and `impact` are read-only; `verify` runs read-only checks and then
child build/tests; `repair` previews a compiler-verified edit read-only and can
apply exactly one explicitly selected plan through a safe atomic replacement.
They are available on every build without an editor, daemon or network
connection.

```sh
mtc query symbol inventory.can_add --format json
mtc query references inventory.can_add --format json
mtc context inventory.can_add --depth 2 --max-bytes 8192 --format json
mtc context inventory.can_add --depth 2 --max-bytes 8192 --format markdown
mtc impact inventory.can_add --format json
mtc impact --since HEAD --format json
mtc verify --quick --format json
mtc verify --changed --since HEAD --format json
mtc verify --full --format json
mtc repair src/score.mt --format json
mtc repair src/score.mt --format json --apply PLAN_ID
```

Every command accepts a positional path/package or `--path PATH` and `-I PATH`
(repeatable), `--platform linux|windows|wasm|android`, `--locked` and
`--frozen`.  From a package root the path operand may be omitted.  `query`,
`context`, `impact` and `repair` preview never execute project code or write
project files.  `verify` runs read-only format/check/lint stages first and only
then builds/tests in child processes.  `repair --apply PLAN_ID` writes one file
only after compiler validation and safe-write preconditions pass.

## 1. Process contract

- JSON mode emits **exactly one UTF-8 JSON object followed by one LF** on
  stdout, including for analysis or verification failure.  Progress, raw child
  stdout/stderr and human diagnostics never share stdout with JSON.  Invalid
  command syntax fails on stderr with empty stdout.  Exit code is 0 when the
  requested operation was fulfilled (including a `query symbol` name lookup
  that returns candidates), nonzero for errors, ambiguity, invalid budgets or
  failed/blocked/timed-out verification.
- Canonical facts contain root-relative paths with `/`, 1-based lines,
  1-based **UTF-8 byte columns**, 0-based byte offsets, half-open ranges and
  deterministic relevance/identity/path/offset ordering.  No absolute host
  path, timestamp, transient pointer or build-machine detail is emitted in
  successful results.  Error messages are scrubbed of the package-root prefix
  where an anchor is known.
- Source coordinates match `mtc.inspect` and the LSP UTF-16 conversion
  boundary (`line`/`column` bytes; convert UTF-8 byte columns to UTF-16 code
  units before sending LSP positions).  Unicode text and CRLF bytes are
  preserved in JSON excerpts; declaration ranges end before a trailing CR/LF.
- Each request uses one snapshot of all active `.mt` files under the package
  root (skipping hidden/generated/build/dist/out/tmp/target/node_modules
  trees, nested packages and non-selected platform variants).  A virtual
  in-memory import root loads every active module (including test files and
  sibling library modules outside the build entry graph) without writing to
  the project tree.  `expect-error` fixtures are excluded from analysis and
  executed as compile-fail tests by `verify`.
- The snapshot also resolves the selected target's **build inputs**: the
  manifest and lockfile, active project sources, all `build.sources` entries,
  `build.assets` files and recursively expanded directory membership,
  `build.html_template`, `build.linker_script`, compiler-flag include
  directories and forced headers, every quoted local header reachable through
  the checked program, and local dependency manifests, lockfiles, `.mt` roots
  and headers outside the package subtree.  When `build.sources` declares
  native C inputs, the services do not implement a second preprocessor or
  rely on a filename-suffix allowlist: every local regular file under the
  package root and compiler-flag include roots (including nested generated
  headers such as `src/out/*.h`, `.inc` files and extensionless leaves) is
  conservatively covered as a possible `#include` leaf, and local dependency
  package roots are covered the same way.  Execute mode bits and general
  hidden-path components do not exclude possible inputs: tracked executable
  headers (including `.inc` and extensionless files) and nested hidden source
  directories such as `src/.generated/` are fingerprinted like ordinary
  inputs.  Known unrelated controls are not classified as native inputs:
  package-root `README`/`README.md`, `.git` internals, top-level
  `build`/`dist`/`out`/`tmp`/`target`/`node_modules` output trees, common
  compiler artifact suffixes (`.o`, `.a`, `.so`, `.mtdbg.json`, `.idsig`,
  ...), the manifest-declared `build.output` path, executable files carrying
  a matching compiler sidecar (`.mtdbg.json` or `.idsig`) as actual-output
  evidence, and paths already covered by source/manifest/lockfile/asset
  rules keep their existing category.  Executable files without declared
  output or sidecar evidence are conservatively hashed as possible inputs;
  a mode bit alone never proves an output, and a non-executable file is not
  excluded merely because a same-named sidecar exists.  The package's own
  `std`/compiler-standard library headers and unresolved quoted
  system headers from standard-library raw modules are external toolchain
  inputs, not project-relative build inputs (so base/current logical paths
  stay stable and no host path leaks into results).  Ordinary pure-Milk-Tea
  packages with no declared `build.sources` skip this broad scan and remain
  cheap.  Files are fingerprinted as raw bytes with streaming SHA-256 (never
  decoded as UTF-8), so large binary assets are handled safely.  An unreadable
  or unresolvable required input marks coverage incomplete rather than being
  ignored.  The builder stages declared asset directories recursively, so
  ignored files inside a declared asset directory are still consumed and
  compared; ignored files outside declared inputs are excluded.
- If source, build input, dependency manifest/lockfile or local-header bytes
  change between snapshot load and output, the command detects staleness by
  rescanning files, directory membership and hashes, retries once for
  query/context/impact, or returns an explicit `*/stale-snapshot` failure
  (verify never certifies a newer tree with older test results).

### Common document fields

```json
{
  "schema": "mtc.query.v1",
  "ok": true,
  "complete": true,
  "compiler": {"version": "0.45.0", "commit": "unknown", "target": "linux-x86_64"},
  "scope": {
    "package": "inventory",
    "package_kind": "library",
    "entry": "src/inventory.mt",
    "root_module": "inventory",
    "source_root": "src",
    "platform": "linux",
    "target": "linux-x86_64",
    "dependencies": []
  },
  "diagnostics": []
}
```

`ok` says the operation fulfilled its request.  `complete` says coverage is
complete (for `query references` unresolved/callable dispatch can make it
false; for `context` budget omissions or coverage gaps make it false; for
`verify` it is true only when every required stage passed).  `scope` identifies
the selected package/source root, logical root module, platform/target and
loaded non-project dependency module names.  Diagnostics use the canonical
`path`, `line`, `column`, `length`, `severity`, `code`, `message` fields;
machine-readable failure reasons are diagnostic `code`s and stage
`reason_codes`.

---

## 2. `mtc query` (`mtc.query.v1`)

`mtc query symbol NAME` resolves a bare or qualified name.  Exact qualified
identities win; dotted suffixes match `name.` boundaries; bare names match the
declaration's `name` exactly.  A bare name with multiple identities succeeds
with `"resolved":false` and a deterministic `candidates` array (non-external
first, function/method, type, member, value, qualified name, path, location).
`--select N` (1-based) chooses an identity without inventing a module string.
`mtc query references NAME` requires one unique identity (or `--select N`) and
returns typed edges:

```json
{
  "schema": "mtc.query.v1", "ok": true, "complete": true,
  "compiler": {}, "scope": {},
  "query": "inventory.can_add",
  "resolved": true,
  "symbol": {"qualified_name": "inventory.can_add", "name": "can_add",
    "kind": "function", "module": "inventory", "path": "src/inventory.mt",
    "range": {"start": {"line": 4, "column": 17, "offset": 57},
              "end": {"line": 5, "column": 39, "offset": 153}},
    "signature": "public function can_add(current: int, incoming: int, limit: int) -> bool",
    "doc": "Whether incoming fits.", "visibility": "public",
    "external": false, "is_test": false, "has_body": true},
  "references": [
    {"from": "pickup.try_pickup", "to": "inventory.can_add", "kind": "call",
     "certainty": "proven", "reason": "imported-alias", "module": "pickup",
     "path": "src/pickup.mt",
     "range": {"start": {"line": 6, "column": 22, "offset": 172},
               "end": {"line": 6, "column": 29, "offset": 179}}}
  ],
  "counts": {"references": 2, "calls": 2, "value_references": 0,
    "type_references": 0, "member_accesses": 0, "constructions": 0},
  "coverage_gaps": [],
  "diagnostics": []
}
```

Edge kinds: `call`, `method_call`, `value_reference`, `type_reference`,
`member_access`, `construction`, plus declaration-link `member` edges used in
context/impact.  Certainty is `proven`, `possible` or `unresolved`.  Reasons
name the evidence (`direct-call`, `imported-alias`, `specialized-direct-call`,
`method-call`, `callable-value`, `dynamic-dispatch`, `callable-field`,
`unknown-callee`, etc.).  Comments, string literals, prefix-named identifiers
and shadowed locals never create edges.  Compiler builtin type-construction
syntax (`array[T, N](...)`, `str(data = ..., len = ...)`, and other builtin
type constructors) is not treated as an unresolved call edge, while genuine
indirect calls, callable fields and dynamic dispatch remain unresolved.
Unresolved indirect calls or callable value uses keep `coverage_gaps`
non-empty and `complete:false`; method references also remain incomplete
while unresolved dynamic/callable dispatch exists in the project.  Same-named
methods are keyed by owner type (`module.Type.method`), aliases resolve
through the importing module, and generic specialization calls resolve to the
generic declaration with a `specialized-*` reason (no synthetic backend symbol is exposed).

`query symbol` uses a declaration-only fact build with the same snapshot
semantic checks, declarations, identities, docs, ordering and JSON fields as
the full fact implementation, while avoiding reference-edge materialization
and global edge sorting; `query references` and context/impact consumers keep
full facts.  Failure envelopes set `ok:false`, `complete:false`, a diagnostic
code such as `query/target-not-found`, `query/ambiguous-target`,
`query/invalid-selection`, `query/target-error` or `query/stale-snapshot`,
and include `candidates` when relevant.  Human output goes to stdout;
diagnostics and usage errors go to stderr.  The `human` format prints
candidate lists or the resolved declaration and references; `--format json`
is for automation.

---

## 3. `mtc context` (`mtc.context.v1`)

`mtc context NAME` resolves one unique identity (or `--select N`) and builds a
bounded bidirectional evidence graph: declaration/signature/docs, source
excerpt, nearby control flow (`return`, `branch`, `loop`, `match`, `assertion`,
`guard`, `cleanup`, `unsafe`), callers/callees, direct references, directly and
transitively associated tests with evidence chains, related symbols, type
declarations, and coverage gaps.  Traversal uses visited symbol identities,
a depth bound (default 2, max 16) and a node bound (512).

Ordering prioritizes the target, then direct callers/callees/tests/types,
control flow, and deeper related nodes.  Source excerpts are restricted to
files in the snapshot and are never read via links outside allowed roots.

### Budget contract

`--max-bytes N` is a hard cap on the complete UTF-8 **success** response,
including JSON escaping and the trailing LF, for `json`, `markdown` and
`human`.  The minimum supported budget is **1536 bytes**; below that the
command fails with `context/budget-too-small` and an actionable message.  A
target/signature that cannot fit even with all optional evidence removed
also fails explicitly instead of emitting truncated JSON.  The renderer
reserves omission metadata, shrinks evidence categories progressively
(excerpt full -> 8-line excerpt -> no excerpt, halves lists, reduces nodes)
and reports:

```json
"budget": {
  "max_bytes": 1536,
  "minimum_bytes": 1536,
  "truncated": true,
  "omitted": {"related": 1, "edges": 4, "callers": 2, "callees": 0,
    "references": 2, "tests": 3, "types": 0, "control_flow": 1,
    "excerpt_lines": 2},
  "next": "mtc context inventory.can_add --depth 3 --max-bytes 3072"
}
```

`omitted` counts are separate from semantic `coverage_gaps` (for example
`context/unresolved-call`, `context/indirect-callers-possible`,
`context/possible-dynamic-dispatch`, `context/missing-body`,
`context/traversal-limit`).  A truncated or gap-bearing response still has
`ok:true` but `complete:false`; failed budget requests use `ok:false`.  Long
functions are excerpted at line boundaries with `truncated`/`omitted_lines`,
never mid-token.  The default between human and Markdown is a concise report;
Markdown uses dynamic backtick fence lengths longer than any backtick run in
the source (so quoted fences stay structurally valid), quotes doc comments as
blockquotes and selects code-span delimiters dynamically.

---

## 4. `mtc impact` (`mtc.impact.v1`)

### Symbol mode

`mtc impact SYMBOL` predicts possible consequences of changing one symbol
without editing files.  It records a hypothetical change (calls/methods:
`body`, `signature`, public API; types/fields: `type-layout`; constants/enum
members: `compile-time-value`), walks reverse call/type/reference edges with
visited cycles and bounded expansion, and maps tests to their actual
file-level `mtc test <path>` runner with evidence chains.  Public ABI impact is
reported separately as `proven` (public layout or signature change), `possible`
(body/value/attribute change or public-facing uncertainty) or `none`.
`selection.fallback_required` becomes true and selection expands to all
discovered test files / project files when coverage cannot be proven.

### Revision mode

`mtc impact --since REV` compares a Git revision with the **working tree**
(staged + unstaged + untracked non-ignored files).  The revision is resolved
once with `rev-parse --verify REV^{commit}`; the same immutable commit is used
for base checkout and `git diff --name-status --no-renames -z`.  Both base and
current snapshots go through the same package/platform/include resolution and
build-input discovery; base sources are materialized without modifying the
real worktree or index by populating an isolated temporary index (`git
read-tree <commit>` with `GIT_INDEX_FILE`) and running `git checkout-index -a
-f` into an empty temporary worktree (`GIT_WORK_TREE`), then removed on every
exit path.  Reading attributes only from the immutable commit/index matters
when the working `.gitattributes` is staged or unstaged differently: pinned
committed attributes drive line-ending conversion and filters, so the base
never acquires phantom content edits from another revision's attributes.  No
whole-repository tar is written or buffered and no `cat-file` raw-blob
fallback is needed; Git streams tracked blobs directly into the destination
tree once.  `export-ignore` files are materialized normally and `export-subst`
content remains the raw committed marker (checkout does not substitute it),
so clean export/subst repositories stay genuine clean results.  The temporary
index commands (`read-tree`/`checkout-index`) are supported across older Git
releases without requiring newer `check-attr --source` support; unsupported
invocation errors remain explicit discovery failures.  Old project code is
never executed.  Renames are not inferred from names: `--no-renames` makes an
old path a removal and a new path an addition.

Git output is consumed as NUL-delimited bytes, preserving whitespace, tabs,
quotes and UTF-8 paths without `quotePath` escaping; malformed records,
invalid UTF-8 path bytes, non-repository-relative paths, failed `diff`,
`ls-files`, `read-tree` or `checkout-index` commands, and unrunnable Git all
produce one nonzero JSON `impact/git-discovery-failed` diagnostic instead of
an inferred empty change set.  Resolved base and current build inputs are
compared by stable logical path and raw SHA-256 fingerprint, covering
additions, removals, CRLF-only edits Git's clean filter hides, and ignored
files consumed by declared asset directories.  Git evidence is deduplicated
and sorted with these input changes; both incomplete coverage and unresolved
raw equality force conservative fallback or explicit failure, never an
assumed equality.  Paths outside the package subtree (local dependency
sources, manifests and shared headers) are emitted root-relative with `../`
segments; unrelated repository files are excluded.  File-level changes carry
categories:
`source`, `manifest` (`package.toml`), `lockfile` (`package.lock`),
`native-source` (declared native inputs, `.h/.hpp/.c/.cc/.cpp/...` and local
headers), `asset` (manifest-declared `build.assets` entries including
arbitrary extensions and directory members), `platform` (`.linux.mt`, ...),
`test-fixture`.  A known unrelated file such as a package-root `README.md`
remains in `file_changes` with empty categories but is not relevant, does not
affect `change.changed`, and does not trigger fallback or build/test work.

The report contains `mode`, `base` (`revision`, resolved `commit`),
`change` (summary categories), `changes` (symbol records with `status`,
`visibility`, `categories`, optional `previous_path`), `file_changes`,
`affected` (`files`, `symbols`, `tests`, `abi`), `test_plan` (discovery rule,
ordered file runners, selected/full counts), `selection` (`mode` `selective` or
`full`, `fallback_required`, `reason_codes`, `reasons`), `scope_note` and
`diagnostics`.

Fallback reasons are stable: `manifest-changed`, `lockfile-changed`,
`native-header-changed`, `native-source-changed`, `asset-changed`,
`platform-file-changed`, `unclassified-source-change`,
`build-inputs-incomplete`, `unclassified-build-input`, `callable-value`,
`unresolved-call-edges`, `external-missing-body`,
`external-interface-changed`, `attribute-changed`, `traversal-limit`.  When
exact build-input coverage cannot be established (unreadable asset, missing
local header, unlistable directory, or unreadable manifest/lock), the report
adds `build-inputs-incomplete` and conservatively marks any unclassified
changed path with `unclassified-build-input`, forcing full fallback and
`complete:false`; `verify` fails its build stage with
`verify/build-input-unavailable` rather than claiming completion.  A full
fallback clears selective affected symbols/tests and selects every discovered
runner file and project file, while preserving the reason chain.  Public
changes always note in `scope_note` that external consumers outside this
checkout can be affected.  Outside Git, symbol mode still works and revision
mode returns `impact/not-a-git-repository` (JSON failure envelope, exit 1);
invalid revisions return `impact/invalid-base`.

Analysis is strictly read-only with respect to project files, Git index and
worktree.  Package resolution for these services never fetches or materializes
remote dependencies: local path dependencies work offline, while Git/registry
dependencies require an existing lock/cache and fail explicitly with guidance
to run `mtc deps lock` or use `--locked`/`--frozen`.  Errors are diagnostic
codes such as `impact/target-error`, `impact/base-error`,
`impact/base-target-error`, `impact/stale-snapshot`.

---

## 5. `mtc verify` (`mtc.verify.v1`)

```sh
mtc verify --quick --format json                  # read-only format/check/lint
mtc verify --changed --since HEAD --format json   # impact + selected build/tests
mtc verify --full --format json                   # full project/tests (default)
```

Options: `--since REV` (changed only; default `HEAD`), `--format human|json`,
`--path PATH`, `--profile debug|release`, `--platform`, `--locked`, `--frozen`,
`--cc COMPILER`, `--jobs N`, `--timeout SECONDS` (per-test, default 30),
`--mem MB` (child address-space cap via `prlimit`, default 2048), `--no-cache`
(accepted; verification builds fresh), `-Werror`, `--strict-types` /
`--permissive-types` and `-I PATH`.

The report always has five stages in order: `format`, `check`, `lint`, `build`
and `test`.  Each stage carries `name`, `status`, `required`, `target`,
`selected_inputs` (root-relative), `summary`, `reason_codes`, `reasons`,
`diagnostics`, `output_truncated` and `output` capped at 4096 UTF-8 bytes; the
`test` stage also carries `tests` counts (`discovered`, `selected`,
`reported`, `executed`, `passed`, `failed`, `skipped`, `timed_out`).
`reported` counts every TAP result row (including skipped rows), `executed` is
`passed + failed` (not skipped), `passed` excludes skipped rows, and
`discovered`/`selected` count `@[test]` cases plus one case per compile-fail
fixture.  Stage statuses are `passed`, `failed`, `blocked`, `skipped`,
`timed-out` or `cancelled`.  Required skipped stages make `ok:false` and
`complete:false`.

- **format** checks every active non-fixture project file against the tidy
  formatter; **check** reports analyzer diagnostics (respecting `-Werror`);
  **lint** reports linter diagnostics/parse blocks (respecting `-Werror`).
- **build** for a library package runs `mtc build <root> --kind static` once
  per active `src` root (never forcing an executable on a library); for an
  application it builds the package entry to a temp output, sanitized and
  removed afterwards.  `--profile`, `--platform`, `-I`, `--cc`, `--jobs`,
  strict/permissive types and lock flags are forwarded.  Build and test child
  processes run under the compiler's own subprocess runner with wall timeout,
  `prlimit --as`, captured/sanitized bounded stdout/stderr, process-group
  cleanup on timeout and no inherited stdout stream.
- **build** fails with `build-input-unavailable` (never `complete:true`) when
  any required build input could not be read or resolved; changed mode with
  no detected changes still applies this check instead of skipping silently.
- **test** discovers every active `.mt` project file with `@[test]`
  declarations plus `# expect-error:` fixtures.  Full runs every discovered
  test file.  Changed uses the impact `runner_files`; if there are no changes,
  build/test are `skipped` with `required:false` and reason `no-changes`; if
  changed scope has changes but no affected tests, test is skipped with
  `no-affected-tests` and `required:false`; if impact requested fallback, full
  scope is required.  Each file runs as an independent `mtc test <path>
  --format tap` child from the verifier's invocation working directory (the
  same cwd contract as running `mtc test` directly, so monorepo tests can
  resolve repository-relative assets); package-local invocations keep the
  package root as cwd.  The complete TAP report is parsed separately from the
  64 KiB display capture (up to a 4 MiB parse budget; larger reports fail
  explicitly with `test-report-too-large`, never inferred from a prefix), and
  validation requires a TAP version line, a valid plan, sequential unique
  IDs, unique names, exact plan/row/expected-name coverage, and at least one
  executed non-skipped test when required.  Ordinary files expect one row per
  `@[test]` function (with ` (expect_fatal)` for death tests); `# expect-error:`
  fixtures use their own contract of exactly one row named `<absolute path>
  (compile-fail)` with plan 1 and passing evidence.  All-skipped required
  runs fail with `all-tests-skipped`; malformed, missing, duplicate, oversized
  or mismatched reports expose exact `test-report-*` / `all-tests-skipped` /
  `no-executed-tests` reason codes and `verify/<code>` diagnostics.  Zero
  tests in full/changed required scope yields a required `skipped` test stage
  and failure, never evidence of testing.  Android (unsupported by `mtc test`)
  with required tests is `blocked`.  Missing tools/`--cc`, signals, nonzero
  child exit status, invalid/incomplete TAP, assertion failures, crashes and
  timeouts cannot yield success.  Child output is repaired to valid UTF-8,
  capped at 64 KiB per stream for display, and the stage output is capped at
  4 KiB with a shared UTF-8-safe prefix helper (never splitting a scalar);
  truncation is reported in `output_truncated`; diagnostic messages are
  clipped on UTF-8 boundaries with their ellipsis included in the byte cap.
- **quick** runs only the three read-only stages; build/test are skipped
  `required:false` (`not-requested-quick`).  `requested_scope`/`actual_scope`
  document the limited coverage; a pass is not a full verification.
- **changed** first runs the same quick stages over project scope, then the
  impact analysis against `--since`; `selection` records selective/full
  fallback, reasons, changed symbol count, selected/full test file counts and
  affected files.  One decision drives runner selection, stage requirements,
  status, selection reporting and exit code: build/test stages are skipped
  only when impact is complete, current input coverage is complete and no
  fallback is required.  A required fallback (including incomplete base
  coverage with no Git-visible changes) runs full build and required full
  tests; a failing test fails the command, a zero-test required target fails
  with `no-tests-discovered`, and incomplete current inputs still fail
  `build-input-unavailable`.  Impact completeness remains distinct from an
  executed full verification result.  Quick-check failure blocks build and
  test; build failure blocks test.
- **full** runs all stages and every discovered test file for the selected
  target.  It covers the declared project scope and discovered tests, not
  undeclared targets, external consumers or unsupported platforms.  Changed
  verification builds current facts once and reuses them across impact and
  quick-check/test stages; base facts are released after impact analysis.
- If source, build input, asset, local header or dependency-manifest bytes
  change during verification, the command returns an explicit
  `verify/stale-snapshot` failure with the current scope and exit 1.
- SIGINT installs a cancellation handler: the active child process group and
  its descendants are terminated, the stage becomes `cancelled` with reason
  `cancelled` (and a `verify/cancelled` diagnostic when the child is active),
  owned temporary outputs (including child temp trees under the verifier's
  TMPDIR scope) are removed, unrelated processes are never signalled, JSON is
  still emitted when feasible, and the command exits `130` to preserve the
  interrupt outcome.

Failures that occur before resolution (missing project, invalid base,
unsupported package) emit a minimal snapshot-less failure envelope with
`target-error`/`base-error`/`not-a-git-repository`/`git-discovery-failed`
codes; program failures carry canonical diagnostics with relative paths and
locations.

---

## 6. `mtc repair` (`mtc.repair.v1`)

`mtc repair` is the first compiler-verified repair workflow: one file, one
proven local `prefer-let` edit.  It reuses the linter's `prefer-let` diagnostic,
the fix engine's token edit and the checked snapshot facts; it does not fork
the linter, add a parser or invent syntax.  It never auto-removes unused
imports or applies other auto-fixable lint rules, and `mtc lint --fix` keeps
its existing multi-rule in-place behavior.

```sh
mtc repair src/score.mt --format json
mtc repair src/score.mt --format json --apply PLAN_ID
mtc repair src/score.mt --format json --select 2
```

Options: `[PATH_OR_PACKAGE]` (or `--path PATH`), `--format human|json`
(default human), `--select N` (1-based candidate index for preview
disambiguation), `--apply PLAN_ID`, `--platform linux|windows|wasm|android`,
`--locked`, `--frozen`, and `-I PATH`.  `--select` and `--apply` are mutually
exclusive, and each may be passed at most once: duplicate `--select` or
`--apply` options (including mixed `--flag value` / `--flag=value` forms, or
an invalid value followed by a valid one) are rejected as command-syntax
errors before the target is inspected or any file is touched; the last
conflicting argument is never silently used.  A target is one active project
source file (the package entry when a package/directory operand is given).
Compile-fail fixtures, generated directories and hidden/non-project files are
refused with `repair/target-error`; parse/lex errors are `repair/parse-error`;
unresolved imports are `repair/unresolved-imports`.

**Preview is the default and is strictly read-only.**  It reports at most one
eligible compiler-authorized edit.  Multiple eligible bindings (including a
shadowed pair or two independent `var` bindings) are an explicit ambiguity:
preview exits 1 with `ok:false`, `status:"ambiguous"`,
`diagnostics[0].code = "repair/ambiguous-target"` and a deterministic
`candidates` array of `{index, explanation, target, path, range, expected,
replacement, diff, diff_truncated}` records; the caller chooses
`--select INDEX`.  An out-of-range selection is `repair/invalid-selection`.
No candidate output contains a plan identifier until one candidate is selected.

A proposed preview document is deterministic and versioned:

```json
{
  "schema": "mtc.repair.v1",
  "ok": true,
  "complete": true,
  "compiler": {"version": "0.45.0", "commit": "unknown", "target": "linux-x86_64"},
  "scope": {"package": "scorelib", "package_kind": "library", "entry": "src/score.mt",
    "root_module": "score", "source_root": "src", "platform": "linux",
    "target": "linux-x86_64", "dependencies": []},
  "mode": "preview",
  "status": "change-proposed",
  "rule": "prefer-let",
  "explanation": "variable 'points' is never reassigned, prefer 'let'",
  "applicability": "safe",
  "target": {"kind": "local-binding", "name": "points", "module": "score",
    "path": "src/score.mt", "line": 3, "column": 9, "length": 6},
  "path": "src/score.mt",
  "original_sha256": "282681fec1acab2cc243686c65d67f6158b720c6f37d0b1bd2988c84bdc722a3",
  "range": {"start_byte": 65, "end_byte": 68},
  "expected": "var",
  "replacement": "let",
  "diff": "--- a/src/score.mt\n+++ b/src/score.mt\n@@ -1,4 +1,4 @@\n public function score() -> int:\n     # Điểm thưởng 🍵\n-    var points = 7\n+    let points = 7\n     return points\n",
  "diff_truncated": false,
  "plan_id": "76c2fbae67b0d0696576ff77960ee4ebd806078c5d80b5f544c8d35d5290df20",
  "validation": {"performed": true, "syntax": "passed", "semantics": "passed",
    "target_diagnostic_removed": true, "errors_before": 0, "errors_after": 0,
    "tests_run": false,
    "coverage": "target-file lex/parse, semantic reanalysis against original import facts, and selected prefer-let lint; project build/tests are not run",
    "detail": "syntax clean; no new semantic errors; selected prefer-let diagnostic removed"},
  "diagnostics": []
}
```

Units and boundaries:

- `path` and `target.path` are stable project-relative `/` paths; no absolute
  host path, timestamp or source dump is emitted.
- `target` identity names the local binding and declaration: 1-based `line`
  and UTF-8 byte `column`, byte `length`, module name, kind `local-binding`.
- `original_sha256` is lowercase hex SHA-256 of the exact original file bytes.
- `range` is the **zero-based half-open UTF-8 byte range** in the original
  file bytes: `[start_byte, end_byte)`.  It covers only the selected `var`
  token (`expected`, three bytes); `replacement` is `let`.
- `diff` is a bounded unified diff with up to three context lines
  (`--- a/PATH`, `+++ b/PATH`, one hunk), at most 4096 UTF-8 bytes.  When the
  complete diff does not fit, the most distant context lines are removed first
  and the hunk header is recomputed for the retained range; if the changed
  line itself is too long, `diff` is a clearly marked non-applicable fragment
  of the original/candidate line centered on the edit with the original file
  byte coordinates in a `[fragment line L bytes A..B of line S..E; edit X..Y]`
  marker and `...` elision at clipped edges.  UTF-8 code-point boundaries are
  never split.  `diff_truncated` is true whenever context or changed lines
  were bounded, while `range`, `expected` and `replacement` always remain the
  full machine-applicable values.  CRLF files display LF-normalized review
  lines while `range` remains exact original byte offsets; a missing final
  newline is marked in the diff.
- `plan_id` is a 64-character lowercase SHA-256 binding schema, rule,
  explanation, applicability, stable path, module, target identity fields,
  original file SHA-256, range, expected/replacement text, snapshot scope
  (compiler version, target, package/kind/entry/root module/source root), a
  semantic key for the selected binding (its resolved binding type and
  conservative eligibility facts), and the effective config ignore list.  It
  is a selection capability, never an authority for client-supplied replacement
  text or byte ranges.  Apply re-resolves and re-inspects with fresh compiler
  facts before matching; changed target bytes, nearby target identity, a
  relevant config ignore change, or a dependency change that alters the
  binding's mutability/type refuses reuse as stale rather than trusting the
  old plan.  Unrelated workspace changes that leave the target facts
  equivalent do not invalidate an otherwise current plan.
- `validation` reports the exact coverage: candidate lex/parse, semantic
  reanalysis with the original imported module facts (no new error diagnostic
  signatures; existing semantic errors are counted from the snapshot's
  per-module program diagnostics), and the selected `prefer-let` lint recheck
  proving the target diagnostic is gone.  It always reports `tests_run:false`;
  preview never runs project builds/tests or writes files.  Use
  `mtc verify --full` separately after applying when project verification is
  needed.

**Eligibility is conservative and binding-specific.**  The candidate must be
a linter `prefer-let` diagnostic (respecting `# lint: ignore` suppressions and
configured ignore rules).  Repair resolves the declaration's semantic binding
id from the analyzer and walks the parsed module AST with the analyzer's
identifier-binding facts, following local alias initializers/assignments and
respecting shadowing.  It declines when that binding (or a proven alias) is
used as the receiver of `.as_span()` in any spelling/grouping/spacing or is
passed to an implicit `ref[T]`/mutable `span[T]` call argument.  Comments,
strings, same-suffix identifiers and distinct/shadowed bindings with the same
spelling do not affect eligibility.  Explicit `ref_of`/`ptr_of`, mutable
`span[T]` arguments, editable-method receiver mutation and FFI `out`/`inout`
mutation remain handled by the existing linter analysis.  The token edit is
anchored to the selected declaration name and the actual `var` keyword token
(first non-indent token, only horizontal whitespace before the binding name)
and must be exactly three original UTF-8 bytes.  If the linter emits no
eligible candidate, preview returns `ok:true`, `status:"no-changes"`,
`applicability:"none"`, null target/range/expected/replacement/plan_id/
validation, empty `diff` and the current `original_sha256`; this read-only
no-op (exit 0) is distinct from a stale plan replay.  A valid `--select N`
with zero current candidates is `status:"invalid-selection"` /
`repair/invalid-selection` (exit 1) rather than a silent no-op.

**Apply requires `--apply PLAN_ID`.**  It re-resolves the target, opens fresh
compiler facts, rediscovers the exact authorized candidate, and requires one
unique plan-id match.  It rechecks the on-disk bytes against
`original_sha256`, validates the target identity, range, expected text,
replacement, rule/applicability, overlap against other candidates, and reruns
candidate validation before writing.  Target file policy is enforced at
preview and apply: symbolic links/special files (lstat is not a regular file),
multiply linked files (`st_nlink > 1`), read-only targets with no write
permission bits, and platforms that cannot establish the link count are
declined with actionable diagnostics; repair never alters permissions or
follows an unintended target to make a write succeed.  Refusals leave every
file byte-identical and return `ok:false`, `complete:false`,
`status:"refused"`, `applied:false`, `new_sha256:null` and an actionable
diagnostic: `repair/stale-plan` (file, target, config or semantic facts changed
or replay after success; `plan_id` shown is the requested id),
`repair/invalid-plan`, `repair/plan-mismatch`, `repair/invalid-range`,
`repair/expected-mismatch`, `repair/target-mismatch`,
`repair/unsupported-edit`, `repair/overlapping-edits`,
`repair/concurrent-edit`, `repair/validation-failed`, `repair/write-failed`, or
the target/io/parse codes above including `repair/target-error` for target
policy refusals.  On success the shared safe writer stages the candidate bytes
in a sibling temporary file, copies the original permission mode, revalidates
target metadata and bytes immediately before the atomic rename (and invokes the
test hook at that synchronized point), then rereads the target and hashes the
bytes on disk before reporting `mode:"apply"`, `status:"applied"`,
`applied:true`, `new_sha256` and the same validation coverage.  If another
writer changes the target before or after the rename, apply refuses without
restoring over that edit.  Only the selected `var` token range changes:
unrelated bytes, comments, CRLF/LF line endings, a missing final newline, file
permissions and any pre-existing on-disk edits are preserved; editor buffers
are never touched.  A second preview after success returns
`status:"no-changes"` (exit 0), while replaying the old plan returns
`repair/stale-plan` (exit 1) without writing.

Exit codes: `0` for a proposed/no-change preview or applied plan; `1` for
ambiguity, invalid selection, target/parse/io errors, refused or failed
validation/write.  JSON mode emits exactly one UTF-8 object followed by one LF
on stdout, including failures (diagnostics inside the document); malformed
command syntax prints usage diagnostics on stderr with empty stdout as for the
other compiler services.  Human mode prints the plan/diff or apply summary on
stdout, and refused diagnostics on stderr.

---

## 7. Reuse and deliberate boundaries

The services reuse the loader's package/platform/include/dependency resolution,
the parser AST, analyzer types/resolutions, `mtc inspect`'s source-coordinate
and documentation helpers, the linter/fix engine/formatter, the build CLI and
the `mtc test` TAP runner.  `mtc repair` additionally reuses the fix engine's
`prefer-let` producer (a token-level `var`→`let` edit on top of the same
engine) and compiler analysis; it records implicit `ref[T]`/mutable `span[T]`
borrow sites as an analysis fact without changing existing linter diagnostics
or `mtc lint --fix`.  They do not introduce a second semantic analyzer, a
persistent daemon, a language model or a network call.  The only intentional
read-only adaptation is package resolution without source materialization for
remote dependencies.  `mtc inspect`, `mtc.check.v1`, `mtc test` and existing
lint fix contracts are preserved unchanged.

Known boundaries: static interface/dynamic dispatch and indirect calls are
reported as unresolved rather than guessed; attribute or manifest/native/asset
changes force conservative full fallback; generic instantiations project to
their generic declaration; revision-mode base checkout still materializes the
base tree into an isolated temporary directory through a temporary index (it
does not read Git objects virtually); C-source native input coverage is a
conservative heuristic over local package/include/dependency roots rather than
preprocessor-accurate, including for files classified as generated artifacts by
declared output/sidecar evidence (unknown outputs are conservatively covered as
possible inputs; unrelated local file edits there may force full fallback, and
an unsupported native macro/conditional include outside those roots is a
limitation of the conservative model); compiler `std`/system headers are
external toolchain inputs and not fingerprinted; verify does not install tools
or fetch packages; and full verification records only the selected
target/platform.  `mtc repair` deliberately covers only one file and a single
proven `prefer-let` local edit; it does not offer semantic rename, arbitrary
edits, multi-file edits, automatic test/build validation or automatic
conflict resolution, and its plan binding covers the target snapshot/scope and
effective ignore configuration rather than the entire repository history.
Project description, callers/callees and implementation-query slices remain
separate future work.

## 8. Troubleshooting

- **Ambiguous symbol**: run `mtc query symbol NAME --format json`, then pass a
  qualified `module.name` or `--select N`.  `references` and `context` require
  one unique identity.
- **Budget error**: increase `--max-bytes` above the reported minimum (1536);
  check the `next` suggestion on truncated context.
- **Stale snapshot**: let builds/editors finish and rerun; verification never
  certifies results collected across a source edit.  For declared C
  `build.sources`, any local file under the package/include roots is covered
  conservatively, so generated headers under source subtrees and sibling
  include directories are included; compiler `std`/system headers are
  external.
- **Test working directory**: verification test children run from the cwd
  where you invoked `mtc verify` (like `mtc test`); run from the repository
  root for monorepo fixtures whose tests read repository-relative assets, or
  from the package root for package-relative tests.
- **Unresolved gap**: inspect the `coverage_gaps`/`diagnostics` and fallback
  reasons; dynamic dispatch, callable values, missing bodies and remote
  dependencies are intentionally not guessed.
- **Offline dependency failure**: run `mtc deps lock` (when sources are
  available) or use an existing `package.lock` with `--locked`/`--frozen`;
  these services never silently clone or update packages.
- **Repair stale or ambiguous**: rerun `mtc repair PATH --format json` after
  any edit.  `repair/ambiguous-target` lists candidates; pass `--select N` and
  apply the returned `plan_id` with `--apply PLAN_ID`.  `repair/stale-plan`
  means the file or target changed, the candidate disappeared, or the plan was
  already applied; never reuse an old plan id.  `no-changes` with exit 0 means
  there is no eligible compiler-authorized repair right now.
