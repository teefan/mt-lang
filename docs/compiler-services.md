# Compiler services — `query`, `context`, `impact`, `verify`, `repair`, `rename`, `explain` and `refactor`

`mtc` exposes compiler services over the same package resolution, platform
selection, include roots, dependency graph, parser, analyzer and symbol facts
used by `mtc check`, `mtc build`, `mtc test` and `mtc inspect`.  `query`,
`context`, `impact` and `explain` are read-only; `verify` runs read-only checks
and then child build/tests; `repair` previews a compiler-verified edit
read-only and can apply exactly one explicitly selected plan through a safe
atomic replacement; `refactor` previews multi-file semantic changes read-only
and applies exactly one transaction plan through the shared safe writer.  They
are available on every build without an editor, daemon or network connection.

```sh
mtc query symbol inventory.can_add --format json
mtc query references inventory.can_add --format json
mtc query project --format json
mtc query callers inventory.can_add --format json
mtc query callees pickup.try_pickup --max-bytes 8192 --format json
mtc query implementations app.Greeter --format json
mtc context inventory.can_add --depth 2 --max-bytes 8192 --format json
mtc context inventory.can_add --depth 2 --max-bytes 8192 --format markdown
mtc impact inventory.can_add --format json
mtc impact --since HEAD --format json
mtc verify --quick --format json
mtc verify --changed --since HEAD --format json
mtc verify --full --format json
mtc repair src/score.mt --format json
mtc repair src/score.mt --format json --apply PLAN_ID
mtc explain allocations inventory.refresh --format json
mtc explain ownership inventory.add_item --format json
mtc explain dispatch entity.draw --format json
mtc explain lowering physics.integrate
mtc explain contracts inventory.refresh --format json
mtc refactor move inventory.can_add --to inventory.rules --format json
mtc refactor change-signature inventory.add_item --rename-param item=entry --format json
```

Every command accepts a positional path/package or `--path PATH` and `-I PATH`
(repeatable), `--platform linux|windows|wasm|android`, `--locked` and
`--frozen`.  From a package root the path operand may be omitted.  `query`,
`context`, `impact`, `explain`, `repair` and `refactor` previews never execute
project code or write project files.  `verify` runs read-only format/check/lint
stages first and only then builds/tests in child processes.  `repair --apply
PLAN_ID` writes one file only after compiler validation and safe-write
preconditions pass; `refactor --apply PLAN_ID` writes only the exact previewed
multi-file transaction and restores already-written files when any later write,
readback or validation fails.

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
  `std`/compiler-standard library headers and unresolved quoted headers that
  resolve in compiler `std` or platform system/toolchain include directories
  (or are included by standard-library raw modules) are external toolchain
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
  "compiler": {"version": "0.51.0", "commit": "unknown", "target": "linux-x86_64"},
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
false; `query project`, `callers`, `callees` and `implementations` report
explicit coverage gaps or budget omissions with `complete:false`; for `context`
budget omissions or coverage gaps make it false; for `verify` it is true only
when every required stage passed).  `scope` identifies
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
Statically tracked callable values, callable struct fields, event
subscriptions, parameter transfers and interface/`dyn` dispatch produce
`possible` edges with reasons such as `callable-local`, `callable-field`,
`callable-argument`, `event-dispatch`, `dynamic-dispatch` and
`method-candidates`; callees responses still report `query/possible-callees`
for possible-only edges, while callers no longer report an unresolved gap when
every observed assignment is closed.  Unresolved indirect/callable edges stay
fail-closed when a callback parameter has no project call sites, a callable
field has no observed assignment or its owner type is tainted, or an external
plugin boundary cannot be enumerated.  Unresolved project call edges keep
method/interface-method callers incomplete (`query/indirect-callers-possible`)
and force impact fallback (`unresolved-call-edges`).  Query/context/impact
facts walk non-external project modules plus external declaration symbols;
source-available standard-library bodies are not walked there, so standard
library internals do not fan out project-wide gaps (allocation explanations
load external-source facts separately; see §8).  Same-named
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

### Project and relationship discovery syntax

```sh
mtc query project [PATH_OR_PACKAGE] [options]
mtc query callers NAME [PATH_OR_PACKAGE] [options]
mtc query callees NAME [PATH_OR_PACKAGE] [options]
mtc query implementations NAME [PATH_OR_PACKAGE] [options]
```

`options` are `--format human|json`, `--max-bytes N` (discovery subcommands
only: minimum **1536**, default **32768**), `--path PATH`, `--select N`
(relationship/implementation symbol lookup; rejected for `project`),
`--platform linux|windows|wasm|android`, `--locked`, `--frozen` and repeatable
`-I PATH`.  `project` takes no symbol operand; the other subcommands require
`NAME`.  The path may be positional or `--path`, never both.  All four
subcommands reuse the same target/snapshot/freshness/disambiguation rules as
`symbol`/`references` and never execute project code, fetch dependencies,
write files or modify the Git index/worktree.  `project` reads the snapshot and
project metadata without building the full edge graph; the relationship
queries materialize the shared resolved fact edges.

For `project`, `query` in JSON is `"project"`; for the symbol-based
subcommands it echoes the requested `NAME` operand (the resolved identity is
in `symbol`/`declaration`), matching `symbol`/`references`.  Paths are relative
to the resolved target root (`path_root`, normally the package root); loaded
dependency module paths may contain `../` segments relative to that root and
absolute host paths are never emitted.  Output is deterministic UTF-8; list
orders follow sorted active project files, dependency module names, or sorted
fact edges (module, path, byte offset, kind, target, source, reason,
certainty).  `--max-bytes N` is a hard cap on the complete UTF-8 success
response, including escaping and the trailing LF, for both human and JSON
output.  The response carries (examples below abbreviate common
`compiler`/`scope` and repeated nested symbol/range objects):

```json
"budget": {
  "max_bytes": 1536,
  "minimum_bytes": 1536,
  "truncated": true,
  "omitted": {"edges": 24},
  "next": "mtc query callers util.helper --format json --max-bytes 3072",
  "retry": {
    "action": "replace", "option": "--max-bytes", "value": 3072,
    "argv": ["query", "callers", "util.helper", "--format", "json",
             "--max-bytes", "3072"]
  }
}
```

One limit `K` is applied to every list in a response (`edges` for relations;
`active_modules`, `dependencies`, `source_roots`, `test_files` for project;
`implementors`, `implementations`, `unknown_dispatch` for implementations), so
the reported omission counts equal the items not rendered.  `next` and `retry`
are null when not truncated.  When truncated, `retry` carries
`action:"replace"`, `option:"--max-bytes"`, the doubled `value`, and a complete
`argv` preserving the subcommand, operand, target (positional, `--path` or
package), `--format`, `--select`, `-I`, platform, lock modes, `--` separator
and option order, with only the budget replaced or inserted before `--`.
Clients replay `[the same mtc executable, *retry.argv]` from the original
working directory without shell evaluation.  `next` is a POSIX-single-quoted
informational rendering (`mtc ...`) for clients that display a command; do not
execute it as a shell string.  If any original argument is an absolute path,
contains a control byte or is not valid UTF-8, `next` and `retry.argv` are null
and `retry.instruction` explains how to reuse the original argument vector and
replace `--max-bytes` (inserting it before any `--` separator when absent).
Absolute host paths are never emitted.  These fields count against the exact
byte cap together with the response.

Bounded discovery failures are an additive improvement over the success-only
budget guarantee: for `project`, `callers`, `callees` and `implementations`,
if a resolution failure's full candidate list would exceed `--max-bytes`
(including `query/ambiguous-target`, `query/invalid-selection` and
`query/target-not-found`), the JSON failure envelope remains `ok:false`,
`complete:false` with the same diagnostic `code` and exit 1, and includes a
candidate prefix, `counts` (`matched`, `returned`, `omitted`), and `budget`
(`max_bytes`, `minimum_bytes`, `truncated`, `omitted.candidates`, `next`,
`retry`) with actionable ambiguity/selection guidance in the diagnostic.  If
the full envelope fits, it is unchanged; if even the zero-candidate bounded
envelope cannot fit, the legacy unbounded failure envelope is emitted for
compatibility.  Human discovery failures shorten an overlong diagnostic line
to the same actionable guidance while preserving stderr and exit status.

A truncated or gap-bearing response is successful (`ok:true`, exit 0) but
`complete:false`; `budget.omitted` counts are separate from semantic
`coverage_gaps`.  If even the empty-list envelope cannot fit, or N is below
1536, JSON/human returns exit 1 with `query/budget-too-small` (JSON failure
envelope on stdout; human diagnostic on stderr).  Successful project/relation/
implementation responses exit 0; symbol resolution errors (`target-not-found`,
`ambiguous-target`, `invalid-selection`), unsupported implementations, target
resolution errors and stale snapshots exit 1.  Semantic failures in JSON mode
emit one JSON object on stdout with a diagnostic code; malformed command
syntax prints a usage error on stderr with empty stdout as for the other
services.  `human` writes reports to stdout and failures to stderr; truncated
human reports append a `retry:` line with the same safe argv rendering or
reuse instruction.

### Project discovery (`query project`)

`query project` describes the resolved target without dumping the source tree.
It reports `query:"project"`, `resolved:true`, and a `project` object with
`package` (null for a package-less file), `package_kind` (`application`,
`library` or `none`), `has_package`, `entry`, `root_module`, `platform`,
`target`, `source_root`, `source_roots` (root-relative module roots inside the
target root), `lockfile` (`"package.lock"` when present, otherwise null),
`active_modules`, `dependencies`, `build` and `tests`.  Each active module is
`{name, path, kind, has_tests}` where `kind` is `"source"` or
`"expect-error"`; `has_tests` reflects `@[test]` declarations in that module
(expect-error fixtures are reported by `tests.expect_error_files`/`tests.files`
rather than as `has_tests`).  `tests.discovery` states the rule
(`active project modules with @[test] declarations plus expect-error fixtures`);
`tests.files` lists matching paths and `expect_error_files` counts compile-fail
fixtures.  `dependencies` lists loaded non-project dependency module identities
as `{module, path}` (`scope.dependencies` carries the same module names; std
modules and project files are excluded).  `build` reports declared build scope
and completeness (`package_build`, `kind`, `profile_default`,
`declared_assets`, `declared_sources`, `compiler_flags`, `has_html_template`,
`has_linker_script`, `build_inputs`, `build_inputs_complete`).  Top-level
`counts` summarizes module/dependency/source-root/test/build-input totals and
`budget.omitted` reports truncation by category.  `coverage_gaps` reports
`query/file-target` for a single source-file target outside a package and
`query/build-inputs-incomplete` when required build inputs cannot be resolved;
either keeps `ok:true` with `complete:false`.  Package-less single files use
the same existing target rules as the other queries (with `-I` supplying their
source root when needed).  Nested packages resolve from their own nearest
`package.toml` with paths relative to that package root.  No source tree walk
is emitted and no target code is executed:

```json
{
  "schema": "mtc.query.v1", "ok": true, "complete": true,
  "compiler": {}, "scope": {},
  "query": "project", "resolved": true,
  "project": {
    "package": "demo", "package_kind": "library", "has_package": true,
    "entry": "src/app.mt", "root_module": "app",
    "platform": "linux", "target": "linux-x86_64",
    "source_root": "src", "source_roots": [".", "src"], "lockfile": null,
    "active_modules": [
      {"name": "app", "path": "src/app.mt", "kind": "source", "has_tests": false},
      {"name": "tests.app_test", "path": "tests/app_test.mt", "kind": "source", "has_tests": true}
    ],
    "dependencies": [],
    "build": {"package_build": true, "kind": "library", "profile_default": "debug",
      "declared_assets": 0, "declared_sources": 0, "compiler_flags": 0,
      "has_html_template": false, "has_linker_script": false,
      "build_inputs": 1, "build_inputs_complete": true},
    "tests": {"discovery": "active project modules with @[test] declarations plus expect-error fixtures",
      "expect_error_files": 0, "files": ["tests/app_test.mt"]}
  },
  "counts": {"active_modules": 2, "dependencies": 0, "source_roots": 2,
    "test_files": 1, "expect_error_files": 0, "build_inputs": 1},
  "budget": {"max_bytes": 32768, "minimum_bytes": 1536, "truncated": false,
    "omitted": {"active_modules": 0, "dependencies": 0, "source_roots": 0, "test_files": 0},
    "next": null, "retry": null},
  "coverage_gaps": [], "diagnostics": []
}
```

### Direct callers and callees (`query callers|callees`)

`query callers NAME` and `query callees NAME` require a symbol resolvable to
one identity (or `--select N`) and report **per-call-site** direct
`call`/`method_call` fact edges, never name matches.  Each edge has:

```json
{
  "caller": "app.direct", "callee": "util.helper",
  "kind": "call", "certainty": "proven", "reason": "imported-alias",
  "module": "app",
  "origin": {"path": "src/app.mt",
    "range": {"start": {"line": 27, "column": 14, "offset": 459},
              "end": {"line": 27, "column": 20, "offset": 465}}}
}
```

`caller`/`callee` are qualified symbol identities (`callee` is null for an
unresolved call such as a dynamic receiver or callable value); `kind` is `call`
or `method_call`; `certainty` is `proven`, `possible` or `unresolved`; `reason`
is the existing fact reason (`direct-call`, `imported-alias`,
`specialized-direct-call`, `method-call`, `callable-field`,
`dynamic-dispatch`, `indirect-call`, `unknown-receiver`, etc.); `module` is
the caller module; `origin.path`/`origin.range` locate the call token with
relative path and UTF-8 byte columns.  Multiple call sites stay separate,
including recursion and generic specialization calls.  The response carries
`query` (the requested operand), `resolved:true`, `symbol`, `counts`
(`matched`, `returned`, `omitted`, `proven`, `possible`, `unresolved`), the
`callers` or `callees` array in deterministic edge order, `coverage_gaps` and
diagnostics.  A tight budget retains the first `K` edges and records the rest
as omitted:

```json
{
  "schema": "mtc.query.v1", "ok": true, "complete": false,
  "query": "util.helper", "resolved": true, "symbol": {},
  "counts": {"matched": 26, "returned": 2, "omitted": 24,
    "proven": 26, "possible": 0, "unresolved": 0},
  "budget": {"max_bytes": 1536, "minimum_bytes": 1536, "truncated": true,
    "omitted": {"edges": 24},
    "next": "mtc query callers util.helper --format json --max-bytes 3072",
    "retry": {"action": "replace", "option": "--max-bytes", "value": 3072,
      "argv": ["query", "callers", "util.helper", "--format", "json",
               "--max-bytes", "3072"]}},
  "callers": [
    {"caller": "app.direct", "callee": "util.helper", "kind": "call",
     "certainty": "proven", "reason": "imported-alias", "module": "app",
     "origin": {"path": "src/app.mt", "range": {"start": {"line": 27, "column": 14,
       "offset": 459}, "end": {"line": 27, "column": 20, "offset": 465}}}},
    {"caller": "app.direct", "callee": "util.helper", "kind": "call",
     "certainty": "proven", "reason": "imported-alias", "module": "app",
     "origin": {"path": "src/app.mt", "range": {"start": {"line": 27, "column": 28,
       "offset": 473}, "end": {"line": 27, "column": 34, "offset": 479}}}}
  ], "coverage_gaps": [], "diagnostics": []
}
```

`callers`/`callees` on a non-callable symbol succeed with no result and
`query/not-callable-symbol` (`complete:false`).  `callers` adds
`query/indirect-callers-possible` when the symbol is used as a callable value;
methods/interface methods also add it while any unresolved call edge exists in
the project.  `callees` preserves unresolved/possible edges verbatim and adds
`query/unresolved-callees` or `query/possible-callees`; a declaration with no
body adds `query/no-body`.  Gaps or truncation set `complete:false` but keep
`ok:true`; result counts always describe the full matched set, independent of
the returned prefix.  `human` prints the header (`callers of NAME [kind]
(path:line:column) — matched/returned/omitted`), one line per site, an
`omitted ... rerun with a larger budget` line when truncated, a `retry:` line
with the complete safe invocation or reuse instruction, and gap lines.

### Implementations (`query implementations`)

`query implementations NAME` supports only `interface` and
`interface_method` targets.  An interface query maps the interface's methods;
an interface-method query maps just that declared method while still showing
the interface's implementors and dynamic-dispatch sites.  Any other target
kind is an explicit failure: `ok:false`, `complete:false`, exit 1, diagnostic
`query/implementations-unsupported` (`query` echoes the operand).  No results
is distinct: a supported interface with no implementors and no dynamic
dispatch returns `ok:true`, `complete:true`, empty `implementors`/
`implementations`/`unknown_dispatch` arrays and exit 0.  Proven mappings come
from resolved `type_reference` `implementation` edges plus the concrete method
owned by the implementing type (`module.Type.method`); `implementors` carries
each type and clause evidence, `implementations` carries `{implementor,
interface_method, implementation, evidence}`, and `unknown_dispatch` carries
each `dyn[Interface]` type-reference site as `{container, evidence}` (container
may be null).  The declaration is in `declaration`; `counts` reports
`implementors`, `implementations`, `unknown_dispatch` and
`unresolved_implementations`; `budget.omitted` reports the same three list
categories.  Dynamic uses add `query/dynamic-dispatch-unknown`; unresolved
mappings/clauses add `query/unresolved-implementation`; an external interface
adds `query/external-interface-boundary` and a missing declaration adds
`query/interface-declaration-missing`.  Any gap keeps `ok:true` with
`complete:false`.  Example with one proven implementation and one unknown
dynamic-dispatch site:

```json
{
  "schema": "mtc.query.v1", "ok": true, "complete": false,
  "query": "app.Greeter", "resolved": true, "declaration": {},
  "counts": {"implementors": 1, "implementations": 1,
    "unknown_dispatch": 1, "unresolved_implementations": 0},
  "budget": {"max_bytes": 32768, "minimum_bytes": 1536, "truncated": false,
    "omitted": {"implementors": 0, "implementations": 0, "unknown_dispatch": 0},
    "next": null, "retry": null},
  "implementors": [{"type": {"qualified_name": "app.Fr"},
    "evidence": {"path": "src/app.mt", "range": {}}}],
  "implementations": [{"implementor": {"qualified_name": "app.Fr"},
    "interface_method": {"qualified_name": "app.Greeter.greet"},
    "implementation": {"qualified_name": "app.Fr.greet"},
    "evidence": {"path": "src/app.mt", "range": {}}}],
  "unknown_dispatch": [{"container": "app.dyn_call",
    "evidence": {"path": "src/app.mt", "range": {}}}],
  "coverage_gaps": [{"code": "query/dynamic-dispatch-unknown",
    "message": "dyn[Interface] uses exist; runtime receiver types are not inferred"}],
  "diagnostics": []
}
```

Unsupported target refusal:

```json
{
  "schema": "mtc.query.v1", "ok": false, "complete": false,
  "query": "app.En", "diagnostics": [{
    "path": "", "line": 0, "column": 0, "length": 0,
    "severity": "error", "code": "query/implementations-unsupported",
    "message": "implementations query supports interface or interface_method symbols, not struct: app.En"
  }]
}
```

Budget refusal uses the same failure envelope with
`query/budget-too-small` (for example `--max-bytes 1200` reports
`--max-bytes 1200 is below the minimum supported budget 1536`).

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
`human`.  Budget truncation is an intentional deterministic output bound, not
a semantic gap: it keeps priority order (target, direct callers/callees/tests,
types, control flow, deeper related nodes), reserves omission metadata,
shrinks evidence categories progressively (excerpt full -> 8-line excerpt ->
no excerpt, halves lists, reduces nodes), sets `complete:false` with
`budget.truncated:true` and `budget.omitted` counts while `coverage_gaps` may
remain empty.  The minimum supported budget is **1536 bytes**; below that the
command fails with `context/budget-too-small` and an actionable message.  A
target/signature that cannot fit even with all optional evidence removed
also fails explicitly instead of emitting truncated JSON.  The renderer
reports:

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
`ok:true` but `complete:false`; failed budget requests use `ok:false`.  The
fixed traversal node bound (512) and depth bound (default 2, max 16) are
fail-closed limits: hitting the node bound emits `context/traversal-limit` and
`complete:false` rather than silently omitting remaining graph nodes.  Long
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
`external-interface-changed`, `attribute-changed`, `traversal-limit`.
Statically resolved callable/local/field/event/`dyn` call edges are `possible`
edges and do not trigger `unresolved-call-edges`; truly unknown indirect
calls, unobserved callable fields, uncalled callback parameters and external
plugin callback surfaces remain conservative fallback triggers.  Project
query facts intentionally do not walk standard-library source bodies, so
library-internal placeholder edges do not cause project-wide fallbacks.  When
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
to run `mtc deps lock` or use `--locked`/`--frozen`.  When the base revision
cannot be analyzed by the current compiler (for example an old sibling HEAD
uses a now-unknown attribute or a temporary-string rule that is now an error),
revision mode fails closed with one predictable structured result: exit 1,
JSON `ok:false`,`complete:false` with the normal schema/scope/compiler
envelope and a `diagnostics` array whose first entry is synthetic
`impact/base-error` ("base revision could not be analyzed by the current
compiler; see the base diagnostics below") followed by the base snapshot's
compiler diagnostics (project-relative paths, no absolute paths); human mode
prints those diagnostics and exits 1.  Unreadable/stale base or current
snapshots yield `impact/stale-snapshot`, and `verify --changed --since REV`
applies the same base-error preflight (`impact/base-error` plus base
diagnostics) before running stages.  Other errors are diagnostic codes such
as `impact/target-error`, `impact/base-error`, `impact/base-target-error`,
`impact/stale-snapshot`.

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
  "compiler": {"version": "0.51.0", "commit": "unknown", "target": "linux-x86_64"},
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

## 7. `mtc rename` (`mtc.rename.v1`)

`mtc rename` is the semantic rename workflow: one file, one ordinary
function-local `let`/`var` binding, renamed by binding identity.  It reuses the
LSP's scope walk (`mtc.lsp.scope`), its format-string interpolation mapping
(`mtc.lsp.fstring`), the workspace document/analysis pipeline
(`mtc.lsp.workspace`) and the shared safe writer (`mtc.safe_write`); it does not
fork the parser or add grammar.

```sh
mtc rename src/score.mt 6 9 total --format json
mtc rename src/score.mt 6 9 total --format json --apply PLAN_ID
mtc rename 6 9 total --path src/score.mt
```

Options: `PATH LINE COLUMN NEW_NAME` (or `--path PATH` with `LINE COLUMN
NEW_NAME`), `--format human|json` (default human), `--apply PLAN_ID`,
`--platform linux|windows|wasm|android`, `--locked`, `--frozen` and `-I PATH`.
`LINE` and `COLUMN` are 1-based; `COLUMN` is a UTF-8 **byte** column (the
compiler's diagnostic column unit), so a line containing Vietnamese text or
emoji before the identifier needs the byte offset.  The position may be
anywhere on an occurrence or on the declaration itself.

The supported target is a binding declared by a plain top-of-line `let NAME` /
`var NAME` statement in the same file.  Parameters, module-level declarations,
destructuring, `for` and match-arm bindings, inline declarations, member names
and named-argument labels are refused with `rename/unsupported-target`.
Labels and member names are recognized from lexer token roles — the parser's
own `name =` argument grammar and the `.member` form — using exact byte spans;
classification crosses newlines, comments and CRLF, so a label on its own line
after an opening paren (`g(\n        x = x,\n    )`) is still a label, not the
local value.  References include reads, writes and identifiers inside `#{...}`
format-string interpolations; same-named bindings in other scopes keep their
name.  Scope identity is the lexer's block structure applied to the scope
walk's binding lines, not a line-only approximation: a use inside a multi-line
statement still belongs to its binding's block, and parameters are bounded by
their enclosing declaration region so a callee defined before the caller does
not leak a parameter scope over the caller's local.

A proposed preview document is deterministic and versioned:

```json
{
  "schema": "mtc.rename.v1",
  "ok": true,
  "complete": true,
  "mode": "preview",
  "status": "change-proposed",
  "compiler": {"version": "0.46.0", "target": "linux-x86_64"},
  "target": {"kind": "local-binding", "name": "total", "module": "score",
    "path": "src/score.mt", "line": 6, "column": 9, "length": 5},
  "new_name": "extra",
  "original_sha256": "dee037fcf1069f96618ef7925f40f0d7ff47ac14b86ea58902598758e95d8140",
  "plan_id": "10ee01039007e7aa9ef18261ad1b0342e9c7ea92ac08ed701d881f93730d1f44",
  "edits": [
    {"start_byte": 106, "end_byte": 111, "line": 6, "column": 9},
    {"start_byte": 134, "end_byte": 139, "line": 7, "column": 8}
  ],
  "diff": "--- a/src/score.mt\n+++ b/src/score.mt\n@@ -4,10 +4,10 @@\n ...",
  "evidence": [
    "target: function-local binding at 6:9",
    "references: 7 renamed, 0 same-name occurrences left unchanged",
    "parse=ok; bindings=ok; types=ok; diagnostics=ok (0 parse/lex before, 0 after)"
  ],
  "validation": {"performed": true, "parse": "passed", "bindings": "passed",
    "types": "passed", "diagnostics": "passed",
    "detail": "parse=ok; bindings=ok; types=ok; diagnostics=ok (0 parse/lex before, 0 after)"},
  "diagnostics": []
}
```

Units and boundaries:

- `path` and `target.path` are stable project-relative `/` paths; no absolute
  host path, timestamp or source dump is emitted.
- `target` identity names the local binding and its declaration: 1-based
  `line`, 1-based UTF-8 byte `column`, byte `length`, module name and kind
  `local-binding`.
- `original_sha256` is lowercase hex SHA-256 of the exact original bytes.
- `edits` are **zero-based half-open UTF-8 byte ranges** in the original file,
  in source order, each with its 1-based source `line`/`column`.  They are
  strictly ordered and non-overlapping; a partial or overlapping reference set
  is refused before any output.
- `diff` is a bounded unified diff (`--- a/PATH`, `+++ b/PATH`) with two
  context lines, at most 4096 UTF-8 bytes, truncated on a UTF-8 boundary with
  an ellipsis when needed.
- `plan_id` is the SHA-256 of a canonical record of the schema, path, original
  SHA-256, target declaration (`line:column:name`), new name, every edit range,
  the normalized effective options (platform, dependency-resolution mode and
  include roots — relative and host-path-free) and a content snapshot of the
  resolved import closure (module names and source hashes).  It binds the exact
  bytes, options and dependency context of the decision, so a source, target,
  platform/mode/root or imported-dependency change produces a different id;
  apply rechecks this before writing and refuses `rename/stale-plan` on mismatch
  with the source bytes unchanged.

**Validation.**  The proposed bytes are reanalyzed in memory before the plan is
emitted: parse/lex diagnostics must be clean and unchanged; a fresh lexical
scope rebuild must map every renamed occurrence back to the renamed
declaration; the renamed declaration's rendered hover type (with the new name
normalized to the old one) must be unchanged; and semantic diagnostics must
match in position, severity and code (a diagnostic column on a renamed line may
move with the name).  In addition, no edit may rewrite a named-argument label,
callee or member name: the argument-to-parameter mapping, resolved field and
unrelated bindings must be unchanged.  Protected references and roles come
from one traversal that includes the expression parts inside `#{...}`
interpolations, each classified as its own token group so context never joins
across the `}` / `#{` boundary.  Validation then runs an independent
before/after semantic comparison, `candidate_semantics_preserved`: the ordered
label/member facts of the original source are compared against those of the
fully re-parsed candidate, alongside the resolved-binding, hover-type and
diagnostic checks.  This is not a second edit-overlap role scan — a candidate
that retargets a named argument (`g(x = x)` -> `g(y = y)`, 32 -> 13) or a field
(`p.x` -> `p.y`, 4 3 -> 9 3) changes those facts and is refused even when
parse, bindings, types and diagnostics are all clean.  A clean parse alone is
never accepted, and a binding, type, semantic-fact or diagnostic change is
`rename/validation-failed`; post-write verification applies the same
before/after fact comparison to the bytes on disk.

**Apply.**  `--apply PLAN_ID` requires exactly the previewed id.  Apply
re-inspects and revalidates the file, refuses when the id no longer matches
(`rename/stale-plan`), and writes through the shared safe writer, which
revalidates target bytes and metadata immediately before and after the atomic
replacement and preserves file mode.  Replaying an applied plan, a concurrent
edit, a multiply linked or read-only target, or a failed write is refused
without clobbering the other bytes (`rename/concurrent-edit`,
`rename/write-failed`).  The written file is re-read, reanalyzed and checked
again; if that post-write verification fails, the original bytes are restored
when the target still matches (`rename/rolled-back` or
`rename/rollback-failed`).  CRLF/LF line endings, a missing final newline and
unrelated bytes are preserved by construction (only identifier ranges are
replaced).  The apply document is the same schema with `mode:"apply"`,
`status:"applied"`, `plan_id`, `new_sha256`, `validation` and `diagnostics`.

**Deliberate limits.**  One file, one ordinary local binding: no multi-file or
project-wide rename, no moves, no signature or type changes, no parameters,
destructuring, loop or arm bindings, and no inline declarations.  The scope
model is line/block based: a declaration statement that contains another
occurrence of the name (a self-referencing initializer, an inline branch) or a
guarded `let ... else:` binding is refused (`rename/ambiguous-scope`) instead
of guessed.

**Editor behavior.** The LSP handler uses the same in-memory inspection
service as the CLI for ordinary locals. It analyzes the current editor
buffer, including unsaved changes. A grouped expression spanning multiple
lines can receive a complete edit set when the binding is proven. The
server converts edits to the negotiated position encoding, including UTF-16.
If it cannot prove a complete rename, it refuses the request without a
partial WorkspaceEdit. Supported cross-document LSP operations use
additional checks and do not expand the single-file CLI contract.

Named-argument
labels and member names inside `#{...}` format-string interpolations are
classified and preserved like outer code.  Ordinary local references inside
interpolations are also direct rename targets (declaration, ordinary use, or
interpolation use produce the same plan/edits) when the selected token is a
proven local `let`/`var` value identifier; labels/members/literals and
unsupported non-local origins inside interpolations refuse with no edits.
Nested f-strings use the same bounded traversal as role/occurrence
collection (depth-cap/conflict is `rename/incomplete-traversal`).  No build
or test suite is run automatically; the caller decides what to verify
afterwards.

Example (1-based UTF-8 byte column; `x` value inside interpolation is
column 44 on the `io.print_format` line, the label `x =` is column 40):

```sh
mtc rename main.mt 4 9 score --format json          # declaration
mtc rename main.mt 5 44 score --format json         # interpolation value
mtc rename main.mt 5 40 score --format json         # label -> unsupported-target, no edits
```

Exit codes: `0` for a proposed preview or an applied plan; `1` for every
refusal or failure.  JSON mode emits exactly one UTF-8 object followed by one
LF on stdout, including failures (diagnostics inside the document); malformed
command syntax prints usage diagnostics on stderr with empty stdout.  Human
mode prints the plan, diff and apply hint (or apply summary) on stdout and
refused diagnostics on stderr.

---

## 8. `mtc explain` (`mtc.explain.v1`)

`mtc explain` answers compiler-level questions about one project callable
(`function` or `method` with a body):

```sh
mtc explain allocations NAME [PATH_OR_PACKAGE] [options]
mtc explain ownership NAME [PATH_OR_PACKAGE] [options]
mtc explain dispatch NAME [PATH_OR_PACKAGE] [options]
mtc explain lowering NAME [PATH_OR_PACKAGE] [options]
mtc explain contracts NAME [PATH_OR_PACKAGE] [options]
```

Options match the other services: `--format human|json`, `--select N`,
`--path PATH`, `--platform linux|windows|wasm|android`, `--locked`, `--frozen`
and repeatable `-I PATH`.  The default topic output is human-readable; JSON
emits one deterministic `mtc.explain.v1` object with the common envelope
fields (`schema`, `ok`, `complete`, `compiler`, `scope`), then `topic`, `query`,
`resolved`, `symbol`, `explanation`, `coverage_gaps` and `diagnostics`.
Externally declared symbols (standard library or raw bindings), non-callable
symbols and bodies without lowering are refused with
`explain/unsupported-target` or `explain/no-lowered-instance`; target
resolution failures reuse the query candidate/retry envelope with
`explain/target-not-found`, `explain/ambiguous-target` or
`explain/invalid-selection`.  Staleness, snapshot diagnostics and target setup
failures follow the shared process contract.  Nothing writes project files,
executes project code, starts a daemon or accesses the network.

The five topics are projections over one request snapshot and existing
compiler facts — there is no second analyzer.  Contract enforcement shares the
same one-shot lowering pass: `mtc check` lowers and proves automatically only
when the checked program contains contract declarations (contract-free checks
keep their quick path), while `mtc build`, `mtc run`, `mtc test`, `mtc lower`
and `mtc emit-c` refuse contract failures before C emission or execution.
Contract keys use the stable `contract/*` codes: `contract/target`,
`contract/arguments`, `contract/duplicate`, `contract/reserved-name`,
`contract/unsupported-generic`, `contract/no-heap`, `contract/unknown-effect`,
`contract/coverage` and `contract/proof-limit`.  `mtc inspect` validates and
serializes contract attributes as built-in metadata but does not lower or
certify proof; interface-only/serialized `mti` bodies are never accepted as
proof.  `mtc check --format json` carries the contract diagnostics through the
existing `mtc.check.v1` diagnostics array.

- **`allocations`** lowers the platform-selected program through the real
  lowering driver and matches the symbol's declarations, generic instances,
  primitive/`str` extension methods (bare `<type>_<method>` linkage) and async
  `__resume` functions to IR.  Synthetic resume functions without a module
  stamp infer their source module from the linkage prefix.  Direct allocation sites come from lowered
  IR calls to the compiler/runtime allocation primitives (`mt_format_str_make`,
  `mt_format_str_make_scratch`, `mt_format_str_make_compiler_temp`,
  `mt_str_concat`, `mt_async_alloc`, `mt_detach_run`,
  `mt_entry_argv_to_span_str`, `mt_foreign_str_to_cstr_temp`,
  `mt_scratch_alloc`, `mt_compiler_temp_alloc`, the `mt_heap_*` gateway and
  C allocator externs, plus the audited runtime-handle helpers such as
  `mt_atomic_uint_create` and worker-thread startup helpers).  The classifier
  is closed-world and shared with contract proof: an unclassified `mt_*` call
  is an unknown effect (never silently treated as allocation-free), while an
  explicit audited allocation-free compiler/runtime primitive contributes no
  allocation.  The audited runtime/support table covers fs, process, terminal,
  durable-fs, TLS, zlib, SHA/random, atomics/sync/threads, stdio helpers and
  Clay create/open/text vs allocation-free config/element/state/layout/query
  helpers.  Libc stdio/time is audited: `time`/`strftime`/`clock`/`difftime`
  are allocation-free queries while libc stdio and timezone-initializing
  `localtime`/`gmtime`/`mktime` may allocate.  Foreign functions bound through
  simple or inline `c.<target>` mappings are classified by that C binding
  target (`foreign_mapping_target` unwraps call-like mapping expressions such
  as `std.raygui.set_style`'s `= c.GuiSetStyle(...)`, alongside `std.math.atan2`
  lowering to audited `mt_math_atan2`), matching lowered-IR classification.
  The external-C library policy is explicit in `lowering/allocation_effect.mt`:
  raylib/raygui (heap `Load*`, `GenImage*`, image copy/resize/export/clipboard
  and memory helpers; allocation-free draw/begin/end/clear/set/get/measure/
  camera/wait/color/text and non-`GuiLoad*` raygui widgets/state queries),
  cJSON (parse/print/create/duplicate/add/replace/insert/set may allocate;
  get/has/is/delete/detach/compare/version/minify free), zstd (create/
  compress/decompress/init/CCtx/DCtx/flush/endstream may allocate; free/error/
  size/bound/param/version/capacity helpers free), sqlite3 (open/exec/prepare/
  step/bind-text/blob/column-text/blob/expanded-sql/mprintf/snprintf/malloc/
  realloc/get_table/module/config/serialize may allocate; version/close/
  finalize/reset/clear/free/error/rowid/changes/interrupt/busy/authorizer/
  bind-scalar/column-scalar/sql/readonly/limit/vfs queries free), curl
  (global/easy/multi/share init, setopt/perform, escape/unescape, add_handle,
  slist_append, formadd, mime/url construction may allocate; cleanup/getinfo/
  strerror/reset/pause/remove_handle/info_read/fdset/timeout/free/version/url/
  mime accessors free), and pcre2 (compile/match/jit/context/match-data/
  serialization/substring/pattern-conversion/maketables/duplicate may
  allocate; free/error-message/ovector/pattern-info/config/getter accessors
  free).  Unlisted external C symbols and unclassified `mt_*` helpers remain
  unknown and fail closed.  Each allocation has a kind (`heap`, `scratch` or
  `compiler-temp`), operation, detail, path and source line; lowering retains
  line granularity for synthesized sites.  `paths` list semantic call chains
  whose steps carry symbol identity plus the exact canonical query call-edge
  `call_site` (path and range) where one exists, ending at either a project
  direct allocation or a standard-library/external boundary summarized by
  walking its lowered IR call graph.  Allocation explanations load
  source-available external facts (`facts.build_facts_with_external_sources`)
  so statically tracked callbacks forwarded through standard-library source
  implementations (for example a project comparator passed to
  `std.vec.Vec.sort_by`) resolve to `possible` call edges and do not leave a
  false `explain/allocation-unknown`; external parameters with no observed
  project callable value resolve closed-world with no target, while tainted or
  observed callbacks propagate targets.  `paths` are deduplicated by
  allocation-leaf identity (kind/operation/detail/path/line), so distinct call
  chains reaching the same allocation site report one deterministic canonical
  path, and function expansion is memoized per symbol so shared call DAGs stay
  linear.  The explanation carries `instances` (matched linkage names),
  `direct_allocations`, `paths`, and a `summary` (`direct_allocation`,
  `may_allocate`, `allocation_kinds`).  `complete` is false when a reachable
  call is unresolved, a callee cannot be classified, or an IR summary reaches
  an indirect, unclassified runtime or non-runtime external call; gaps carry
  `explain/unresolved-call`, `explain/allocation-unclassified` or
  `explain/allocation-unknown`.  Paths, direct sites, depth, unknown entries
  and gaps are bounded (`1024` paths, `128` direct sites, depth `16`, `64` gaps,
  `64` unknown entries) and truncation sets `complete:false` with
  `explain/allocation-path-limit`, `explain/allocation-direct-limit`,
  `explain/allocation-depth-limit` or the corresponding limit gap; exceeding
  real distinct leaf/allocation counts beyond a bound remains explicitly
  fail-closed.  A function with no reachable allocation reports an empty direct
  list and no paths with `complete:true` when coverage is closed.  This topic
  is an explanation, not a contract proof; contract proof is independent of
  report limits and remains fail-closed for indirect calls (see `contracts`
  below).
- **`ownership`** reports parameter and receiver roles (`owned`,
  `borrowed-reference`, `borrowed-span`, `borrowed-text-view`,
  `borrowed-c-string`, `borrowed-interface`, `owned-text`, `value`), local and
  loop bindings with canonical identifier ranges, mutable state, analyzer moves
  (`own_move_exprs`), raw-pointer/manual ownership transfers
  (`own_transfer_names`), implicit mutable borrows (`borrow_argument_sites`),
  and returned identifier views/values.  Binding state is `in-scope`, `moved` or
  `transferred-to-raw`; escaped returned views are classified separately from
  returned owners/values.  `escapes.can_reference_outlive_owner` is always
  `false` for a clean snapshot with the basis `checked ownership rules; the
  snapshot has no ownership diagnostics`.  Destructured locals are not
  enumerated and report `explain/ownership-destructuring` with
  `complete:false`.  Ranges use the identifier token start and the identifier's
  UTF-8 byte length, with 1-based line/column and 0-based offsets.  Each
  ownership collection is capped at 128 rows with an `explain/ownership-limit`
  gap and `complete:false` when truncated.
- **`dispatch`** classifies every `call`/`method_call` query edge whose source
  is the requested symbol: `mode` is `static`, `dynamic` or `unknown`;
  `mechanism` is `direct-function`, `imported-function`, `instance-method`,
  `static-method`, `interface-dispatch`, `indirect-callable`, `callable-field`
  or `unresolved`; `specialized` records specialized calls; `reason`,
  `certainty`, `callee` (null when unresolved), `edge_kind`, `path` and the
  canonical edge `range` are preserved.  `summary` counts calls by mode.
  Unresolved static calls are documented gaps `explain/dispatch-unknown` and
  set `complete:false`; dynamic interface/indirect dispatch is reported as a
  dynamic mode without guessing a runtime target.  Call rows are capped at 256
  with an `explain/dispatch-limit` gap and `complete:false` when truncated.
- **`lowering`** renders the matched lowered IR instances with the shared IR
  formatter (`linkage_name`, `name`, `module`, `truncated`, `lowered_ir`, plus
  `omitted_instances`).  Output is bounded to 8 instances and 24,576 UTF-8 bytes
  per instance using UTF-8-safe truncation; truncation or omission adds
  `explain/lowering-truncated` / `explain/lowering-instance-limit` gaps and
  sets `complete:false`.  Human mode prints the same IR blocks with a header
  per instance when there is more than one.
- **`contracts`** reports declared behavioral contracts on the resolved
  callable.  It reuses the same one-shot snapshot and lowering driver proof
  result and adds `contracts` entries with `name`, `status` (`proven`,
  `violated` or `unknown`), `allocation_kinds`, deterministic bounded
  `witness_paths` (`kind`, `operation`, `detail`, path chain, module and line),
  `unknown_reasons`, `coverage` and a `proof` object (`code`, `message`,
  `evidence_truncated`, `total_allocations`, `total_unknowns`).  A violated
  target still returns `ok:true` (the explanation was produced); an unknown
  proof status sets `complete:false` with an `explain/contract-unknown` gap.
  Witness evidence is bounded (`8` witnessed sites and `8` unknown/coverage
  reasons); truncation sets `evidence_truncated:true`, adds
  `explain/contract-limit`, and sets `complete:false` without changing the
  unbounded proof verdict.  Targets without a contract return an empty
  `contracts` array.  Unsupported/no-body/external targets and file writes
  follow the common refusal and read-only process rules.

The optional persistent compiler service discussed for M6 is not introduced:
all services remain one-shot snapshot processes that can share the existing
analysis and lowering machinery without a daemon lifetime, invalidation
protocol, memory residency or client-isolation surface.  That decision can be
revisited only when measurements demonstrate a concrete latency win over the
stateless CLI.

## 9. `mtc refactor` (`mtc.refactor.v1`)

`mtc refactor` implements the M5.3/M5.4 multi-file refactoring milestone on
the M5.5 shared transaction layer.  It previews (default, read-only) or applies
one compiler-authorized refactoring:

```sh
mtc refactor move SYMBOL --to MODULE [PATH_OR_PACKAGE] [options]
mtc refactor change-signature SYMBOL [PATH_OR_PACKAGE] [options]
mtc refactor change-signature SYMBOL --rename-param OLD=NEW --add-param "NAME: TYPE = DEFAULT" --set-default NAME=EXPR [options]
```

Both operations accept `--format human|json`, `--select N`, `--path PATH`,
`--platform linux|windows|wasm|android`, `--locked`, `--frozen`, repeatable
`-I PATH`, `--preview` (explicit default) and `--apply PLAN_ID`.  JSON mode
emits exactly one `mtc.refactor.v1` object with the shared compiler/scope
envelope plus:

- `mode` (`preview` or `apply`), `status` (`preview`, `applied`, `refused` or
  `failed`), `operation` (`move` or `change-signature`), `plan_id` (64 lowercase
  hex characters, or null when refused before a plan exists).
- `target`: `move` reports `name`, `qualified_name`, `new_qualified_name`,
  `from_module`, `to_module`, `source_path` and `destination_path`;
  `change-signature` reports `name`, `qualified_name`, `module`, `path` and
  `signature_before`.
- `summary` (`files_changed`, `references_updated` for move;
  `files_changed`, `call_sites_updated`, `changes` for change-signature).
- `changes` (change-signature): ordered `{kind, name, detail}` entries for
  `rename-parameter`, `add-parameter` and `set-default`.
- `files`: deterministic path-sorted entries `{path, old_sha256, new_sha256,
  edits, diff}` where hashes are SHA-256 of the exact original/candidate bytes
  and each `diff` is a bounded unified hunk (4,096 UTF-8 bytes, truncated with
  `... diff truncated ...`).
- `validation` (apply): `{performed, parse, bindings, detail}`.
- `diagnostics`: the shared diagnostic array; refused previews and failures
  exit nonzero, successful preview/apply exit zero.

### 9.1 `move`

`move` relocates one **public top-level function with a body** to another
module in the same package (`--to MODULE` is required and the destination must
be a loaded non-external module).  The preview:

- removes the declaration, its attached contiguous `##` documentation and the
  separating blank lines from the source module, inserting the same block at
  the end of the destination with canonical two-blank-line separation;
- rewrites references inside the moved declaration to source-module types,
  values and functions, imported module aliases and destination-module
  symbols, adding the required destination imports with deterministic
  collision-free aliases (avoiding destination imports and identifiers used
  by the moved declaration) and keeping recursive self-references local;
- rewrites every proven `call`, `method_call` or `value_reference` edge that
  targets the declaration to a qualified reference through the destination
  module's import alias, adding `import <destination> as <alias>` wherever the
  caller does not already import it and choosing a deterministic collision-free
  alias when the default last path segment is occupied;
- removes an old source-module import once no identifier outside import lines
  uses it (and trims orphaned blank lines when no replacement import shares the
  offset);
- strips the qualifier for destination-module call sites unless the
  destination source contains a same-named identifier outside the rewritten
  reference ranges (a possible capture), in which case it adds a self import
  and keeps destination calls qualified to preserve binding identity.

Refusals are explicit and edit-free: universal target resolution codes
(`refactor/target-not-found`, `refactor/ambiguous-target`,
`refactor/invalid-selection`), `refactor/unsupported-declaration` (non-function,
nested/method/type/value, external or test, no body),
`refactor/visibility` (private move), `refactor/same-module`,
`refactor/unknown-module`, `refactor/collision` (destination already declares
the name in any namespace), `refactor/unsupported-reference` (unsupported edge
kind, uncertain reference, or private source-module dependency including
private member methods), `refactor/edit-conflict`,
`refactor/validation-failed` and `refactor/invalid-plan`/`stale-plan`.
Preview is read-only and validated through the workspace overlay.

### 9.2 `change-signature`

`change-signature` changes one ordinary project function or extending
function/method signature with repeatable options:

- `--rename-param OLD=NEW` renames a declared parameter, rewrites references
  bound to that parameter inside the function body and parameter default
  expressions (using the existing scope-binding table so shadowed locals are
  left unchanged), and rewrites named-argument labels (`OLD = value`) at every
  proven call site that resolves to this declaration.
- `--add-param "NAME: TYPE = DEFAULT"` appends a trailing parameter with a
  required default expression; existing call sites stay valid because omitted
  arguments inline the default.  Declaration layout is handled for single-line
  lists and multiline lists (including trailing-comma style).
- `--set-default NAME=EXPR` sets or replaces an existing parameter's default
  expression in the declaration.

Parameter names are validated as single Milk Tea identifiers, duplicate final
names and duplicate rename/default targets are refused, and
`--rename-param` requires a different new name.  A preview with no change
options is a valid no-op plan (zero files/changes) so callers can inspect the
current signature target.  Refusals include `refactor/invalid-change`,
`refactor/unsupported-declaration`, `refactor/unsupported-reference` (an
uncertain or unproven call/reference edge), `refactor/edit-conflict`,
`refactor/validation-failed`, target-resolution and plan-id codes.  No
non-defaulted parameter removal, return-type change, external/interface
declaration rewrite, automatic formatting or call-argument synthesis is
performed; candidate validation through the analyzer refuses whole-package
errors such as broken interface implementations.

### 9.3 Shared transaction (M5.5)

Both commands produce per-file replacement edits in original-file byte offsets
and derive candidates in memory through the shared `refactor_transaction`
layer.  The deterministic `plan_id` is SHA-256 over schema, operation, target,
canonical detail/options key and path-sorted `{path, old_sha256, new_sha256}`
entries, so it binds the exact original and candidate bytes of every file.
Preview runs `validate_candidates` by opening all candidate buffers in the
existing LSP workspace overlay and analyzing each changed file without touching
disk; any error-severity candidate diagnostic refuses the plan.

Apply requires the exact 64-hex `plan_id`, re-derives the current preview (a
missing/moved target or changed bytes reports `refactor/stale-plan`), checks
that every file still equals its original SHA-bound text before any write, and
writes in deterministic path order through the shared safe atomic writer.  If
a write fails after earlier files changed, or any post-replacement exact
readback differs from the candidate, every already-written file is restored
through the safe writer (only when it still equals the candidate this
transaction wrote) and `refactor/rolled-back`/`refactor/rollback-failed` is
reported.  The transaction never overwrites a newer external writer, refuses
symlinks/multiply-linked/read-only targets via the shared safe-writer policy,
and reports `refactor/concurrent-edit`, `refactor/write-failed`,
`refactor/read-failed`/`readback-failed` and `refactor/rolled-back`.

### 9.4 Boundaries

`move` is limited to public top-level functions in one package; moving types,
values, struct methods, external/test declarations, or across packages is not
implemented.  `change-signature` covers ordinary project functions and
extending methods; it does not remove parameters, change return types, rewrite
external/foreign declarations, infer new call arguments, or update callers
outside the analyzed package snapshot.  Neither command reformats unrelated
code, resolves merge conflicts, or runs project tests/builds (use `mtc verify`
after apply).  The implementation introduces no persistent daemon, separate
semantic analyzer, network access or language-grammar change.

## 10. Reuse and deliberate boundaries

The services reuse the loader's package/platform/include/dependency resolution,
the parser AST, analyzer types/resolutions, `mtc inspect`'s source-coordinate
and documentation helpers, the linter/fix engine/formatter, the build CLI and
the `mtc test` TAP runner.  `mtc repair` additionally reuses the fix engine's
`prefer-let` producer (a token-level `var`→`let` edit on top of the same
engine) and compiler analysis; it records implicit `ref[T]`/mutable `span[T]`
borrow sites as an analysis fact without changing existing linter diagnostics
or `mtc lint --fix`.  `mtc explain` reuses the same snapshot, query facts and
call edges, the analyzer's ownership maps and AST, the lowering driver for the
target platform, the shared allocation-effect classifier and exhaustive IR
scanner, and the shared IR formatter; the contract proof lives in the lowering
layer beside that classifier and `mtc explain contracts` projects its result.
It adds projections over those facts rather than a new semantic analysis pass.  `mtc refactor` reuses the same
snapshot, query facts/call edges, parser AST and `mtc.lsp.scope` binding table,
the existing workspace candidate overlay, the safe atomic writer and the
rename transaction's exact-byte readback/restore helpers; it derives edits and
plan hashes rather than introducing another analyzer or editor service.  The services do not introduce
a second semantic analyzer, a persistent daemon, a language model or a network
call.  The only intentional read-only adaptation is package resolution without
source materialization for remote dependencies.  `mtc inspect`, `mtc.check.v1`,
`mtc test` and existing lint fix contracts are preserved unchanged.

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
proven `prefer-let` local edit; it does not offer semantic rename (that is
`mtc rename`, §7), arbitrary edits, multi-file edits, automatic test/build
validation or automatic conflict resolution, and its plan binding covers the target snapshot/scope and
effective ignore configuration rather than the entire repository history.
Project description, callers/callees and implementation-query slices are
implemented in §2; they remain read-only snapshot projections and do not add
persistent caching/indexing, semantic rename, multi-file writes or new repair
rules.  Static interface/dynamic dispatch and indirect calls are reported as
unresolved/unknown rather than guessed, unknown dispatch is not narrowed by
runtime flow analysis, project dependencies describe loaded non-project
modules rather than a resolved manifest version graph, and the project file
target is a single active source module outside a package (not a recursive
subtree).

## 11. Troubleshooting

- **Ambiguous symbol**: run `mtc query symbol NAME --format json`, then pass a
  qualified `module.name` or `--select N`.  `references` and `context` require
  one unique identity.
- **Budget error**: increase `--max-bytes` above the reported minimum (1536);
  check the `next` suggestion on truncated context or query discovery results.
- **Discovery query gaps**: `query project` reports `query/file-target` for a
  single source-file target and `query/build-inputs-incomplete` when any
  required build input is unresolved; `callers`/`callees` report indirect,
  unresolved or no-body gaps, and `implementations` reports dynamic dispatch
  and unresolved clauses.  Use `--format json` and inspect
  `coverage_gaps`/`budget.omitted`; these are deliberate coverage facts, not
  successful proof of completeness.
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
- **Explain gaps**: `explain allocations` reports `explain/unresolved-call`,
  `explain/allocation-unclassified`, `explain/allocation-unknown` or limit gaps
  when allocation reachability cannot be closed (including unclassified `mt_*`
  runtime calls); `explain ownership` reports
  `explain/ownership-destructuring` for destructured locals; `explain dispatch`
  reports `explain/dispatch-unknown` for unresolved calls and keeps dynamic
  interface/indirect calls as dynamic modes; `explain lowering` truncates IR
  at the documented byte/instance limits; `explain contracts` reports
  `explain/contract-unknown` for unproven effects and
  `explain/contract-limit` when witness evidence is truncated.  External
  symbols are not explained directly; start from a project callable that calls
  them.
- **Refactor refusals**: `refactor/stale-plan` means bytes, target or options
  changed after preview (or the plan was already applied); rerun preview and
  use the new `plan_id`.  `refactor/concurrent-edit` means a file changed
  between validation/writes and nothing was overwritten.  `refactor/collision`,
  `refactor/visibility`, `refactor/same-module`, `refactor/unknown-module`,
  `refactor/unsupported-declaration` and `refactor/unsupported-reference` are
  deterministic scope refusals; `refactor/validation-failed` reports the
  analyzer error that blocked the candidate overlay.  For `change-signature`,
  an uncertain/unproven call edge is refused rather than partially rewritten;
  run `mtc query symbol NAME` to qualify the target or `--select N` to pick one
  of multiple candidates.
