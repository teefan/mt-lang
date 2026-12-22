# Compiler services — `query`, `context`, `impact` and `verify`

`mtc` exposes four read-mostly compiler services over the same package
resolution, platform selection, include roots, dependency graph, parser,
analyzer and symbol facts used by `mtc check`, `mtc build`, `mtc test` and
`mtc inspect`.  They are available on every build without an editor, daemon or
network connection.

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
```

Every command accepts a positional path/package or `--path PATH` and `-I PATH`
(repeatable), `--platform linux|windows|wasm|android`, `--locked` and
`--frozen`.  From a package root the path operand may be omitted.  `query`,
`context` and `impact` are read-only and never execute project code.  `verify`
runs read-only format/check/lint stages first and only then builds/tests in
child processes.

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
- If source, dependency, manifest or lockfile bytes change between snapshot
  load and output, the command detects staleness by rescanning selected files
  and hashes, retries once for query/context/impact, or returns an explicit
  `*/stale-snapshot` failure (verify never certifies a newer tree with older
  test results).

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
and shadowed locals never create edges.  Unresolved indirect calls or callable
value uses keep `coverage_gaps` non-empty and `complete:false`; method
references also remain incomplete while unresolved dynamic/callable dispatch
exists in the project.  Same-named methods are keyed by owner type
(`module.Type.method`), aliases resolve through the importing module, and
generic specialization calls resolve to the generic declaration with a
`specialized-*` reason (no synthetic backend symbol is exposed).

Failure envelopes set `ok:false`, `complete:false`, a diagnostic code such as
`query/target-not-found`, `query/ambiguous-target`, `query/invalid-selection`,
`query/target-error` or `query/stale-snapshot`, and include `candidates` when
relevant.  Human output goes to stdout; diagnostics and usage errors go to
stderr.  The `human` format prints candidate lists or the resolved declaration
and references; `--format json` is for automation.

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
(staged + unstaged + untracked non-ignored files).  Base sources are read
without modifying the worktree or index by archiving the base tree into a
system temp directory (removed after use); old project code is never executed.
The base and current snapshots both go through the same package/platform/
include resolution.  Renames are not inferred from names: Git diff uses
`--no-renames`, so an old path is a removal and a new path an addition.
Changed symbols are compared by qualified identity, declaration hash,
signature, visibility, attributes and path; old edges are used for removals
and new edges for additions.  File-level changes carry categories:
`source`, `manifest` (`package.toml`), `lockfile` (`package.lock`),
`native-source` (`.h/.hpp/.c/.cpp/...`), `asset`, `platform`
(`.linux.mt`, ...), `test-fixture`.

The report contains `mode`, `base` (`revision`, resolved `commit`),
`change` (summary categories), `changes` (symbol records with `status`,
`visibility`, `categories`, optional `previous_path`), `file_changes`,
`affected` (`files`, `symbols`, `tests`, `abi`), `test_plan` (discovery rule,
ordered file runners, selected/full counts), `selection` (`mode` `selective` or
`full`, `fallback_required`, `reason_codes`, `reasons`), `scope_note` and
`diagnostics`.

Fallback reasons are stable: `manifest-changed`, `lockfile-changed`,
`native-header-changed`, `native-source-changed`, `asset-changed`,
`platform-file-changed`, `unclassified-source-change`, `callable-value`,
`unresolved-call-edges`, `external-missing-body`,
`external-interface-changed`, `attribute-changed`, `traversal-limit`.  A full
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
`diagnostics`, `output_truncated`, capped `output` (4096 bytes), and for
`test`: `tests` counts (`discovered`, `selected`, `executed`, `passed`,
`failed`, `skipped`, `timed_out`).  Stage statuses are `passed`, `failed`,
`blocked`, `skipped` or `timed-out` (`cancelled` is reserved for a future
signal-cancellation hook; no current mode emits it).  Required skipped stages
make `ok:false` and `complete:false`.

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
- **test** discovers every active `.mt` project file with `@[test]`
  declarations plus `# expect-error:` fixtures.  Full runs every discovered
  test file.  Changed uses the impact `runner_files`; if there are no changes,
  build/test are `skipped` with `required:false` and reason `no-changes`; if
  changed scope has changes but no affected tests, test is skipped with
  `no-affected-tests` and `required:false`; if impact requested fallback, full
  scope is required.  Each file runs as an independent `mtc test <path>
  --format tap` child; TAP is parsed independently from stdout, with plan,
  test count, failure/skip/timeout validation.  Zero tests in full/changed
  required scope yields a required `skipped` test stage and failure, never
  evidence of testing.  Android (unsupported by `mtc test`) with required
  tests is `blocked`.  Missing tools/`--cc`, signals, invalid/incomplete TAP,
  assertion failures, crashes and timeouts cannot yield success.  Child
  output is repaired to valid UTF-8, capped at 64 KiB per stream (then the
  stage output is capped at 4 KiB), and truncation is reported in
  `output_truncated`; diagnostic messages are clipped on UTF-8 boundaries.
- **quick** runs only the three read-only stages; build/test are skipped
  `required:false` (`not-requested-quick`).  `requested_scope`/`actual_scope`
  document the limited coverage; a pass is not a full verification.
- **changed** first runs the same quick stages over project scope, then the
  impact analysis against `--since`; `selection` records selective/full
  fallback, reasons, changed symbol count, selected/full test file counts and
  affected files.  Quick-check failure blocks build and test; build failure
  blocks test.
- **full** runs all stages and every discovered test file for the selected
  target.  It covers the declared project scope and discovered tests, not
  undeclared targets, external consumers or unsupported platforms.
- If source changes during verification, the command returns an explicit
  `verify/stale-snapshot` failure with the current scope and exit 1.

Failures that occur before resolution (missing project, invalid base,
unsupported package) emit a minimal snapshot-less failure envelope with
`target-error`/`base-error`/`not-a-git-repository` codes; program failures
carry canonical diagnostics with relative paths and locations.

---

## 6. Reuse and deliberate boundaries

The services reuse the loader's package/platform/include/dependency resolution,
the parser AST, analyzer types/resolutions, `mtc inspect`'s source-coordinate
and documentation helpers, the linter/formatter, the build CLI and the
`mtc test` TAP runner.  They do not introduce a second semantic analyzer, a
persistent daemon, a language model or a network call.  The only intentional
read-only adaptation is package resolution without source materialization for
remote dependencies.  `mtc inspect`, `mtc.check.v1` and `mtc test` output
contracts are preserved unchanged.

Known boundaries: static interface/dynamic dispatch and indirect calls are
reported as unresolved rather than guessed; attribute or manifest/native/asset
changes force conservative full fallback; generic instantiations project to
their generic declaration; verify does not install tools or fetch packages;
and full verification records only the selected target/platform.

## 7. Troubleshooting

- **Ambiguous symbol**: run `mtc query symbol NAME --format json`, then pass a
  qualified `module.name` or `--select N`.  `references` and `context` require
  one unique identity.
- **Budget error**: increase `--max-bytes` above the reported minimum (1536);
  check the `next` suggestion on truncated context.
- **Stale snapshot**: let builds/editors finish and rerun; verification never
  certifies results collected across a source edit.
- **Unresolved gap**: inspect the `coverage_gaps`/`diagnostics` and fallback
  reasons; dynamic dispatch, callable values, missing bodies and remote
  dependencies are intentionally not guessed.
- **Offline dependency failure**: run `mtc deps lock` (when sources are
  available) or use an existing `package.lock` with `--locked`/`--frozen`;
  these services never silently clone or update packages.
