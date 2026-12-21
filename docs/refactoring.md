# Refactoring the Self-Host Compiler

`projects/mtc` is ~200 files / ~185k lines. The recorded oracles and the
in-language suites prove observable behavior; they say nothing about shape.
This document is the refactoring safety suite: what is locked, what is
ratcheted, and the protocol for changing the self-host without changing what it
does.

The suite has two layers:

1. **Behavior lock** — the recorded oracles plus the in-language suites.  The
   `golden_cli`/`golden_diag`/`golden_lint`/`golden_format` replays and
   `test/mt` are hard: a diff stops the run.
2. **Structure ratchet** — `tools/mtc-tools refactor_guard` measures layering, naming,
   dead exports, duplication, size, markers, and test-tree counts, with a
   committed baseline and growth checks.

## 1. The one command

```sh
tools/gates.sh --areas refactor --run
```

Tier 1 (fast, per edit): dev build, the 24-file self-host suite, the structural
guard. Tier 2 (once per commit, on frozen sources): `test/mt` under stage2 and
the 259-case CLI golden. Logs land in `tmp/gates/`.  The other recorded oracles
are in the `oracles` area; run them when the shared compiler code moves.

Print the set without running it with `tools/gates.sh --areas refactor`.
Source-area diffs now automatically include `dev_tests` and `refactor_guard`.

## 2. The structural guard

`tools/mtc-tools refactor_guard` (implementation:
`tools/mtc_tools/refactor_guard.mt`) is textual and fast, so it is safe to run
on every edit.  The implementation is a native Milk Tea tool built by the
stage0 seed and does not load the compiler under test.

```sh
tools/mtc-tools refactor_guard                  # human report
tools/mtc-tools refactor_guard --check          # hard invariants (gate)
tools/mtc-tools refactor_guard --check --strict # + new dead exports
tools/mtc-tools refactor_guard --check --strict --ratchet  # + growth checks
tools/mtc-tools refactor_guard --write-baseline # refresh the committed baseline
tools/mtc-tools refactor_guard --json FILE      # full machine-readable report
```

### Layering

Every top-level area has a rank (0 foundational → 10 CLI). An import may target
an equal or lower rank; same-rank cycles are allowed (Milk Tea supports them).
An unclassified module or import target is a violation, so a new file must be
classified deliberately. The rank table lives in `LAYER_RANKS`; legitimate
upward edges would go in `ALLOWED_UPWARD` with a reason.

Current graph: **136 edges, 0 violations**. Notable same-rank peers:
`semantic`/`c_naming` (type-name mangling), `linter`/`formatter` (fix candidates
use tidy), `pretty_printer`/`ir` (the IR formatter), and
`imported_bindings`/`formatter`.  `strings` is the shared rank-0 text leaf; the
C backend's former `lowering.utils` dependency is gone.

### Naming

- files: `[a-z][a-z0-9_]*.mt`
- functions/events: `snake_case`
- `struct|enum|variant|type|interface`: `PascalCase`
- top-level `const`: `UPPER_SNAKE`

The current tree has **0 violations**.  The naming-foundation pass fixed the
13 baselined deviations (12 lowercase constants, `DeclarationTokenOf`) and
kept the rule strict afterwards.

### Import aliases

One effective alias per module: `semantic.types` is always `types`,
`lexer.token` always `token_mod`, and so on.  The guard derives the canonical
alias from the tree (majority; the longer alias breaks a tie), and `--check`
fails on a deviation, a duplicate import of the same module, or two targets
sharing one alias in a file.  `packages.source` is the single override
(`pkg_source`) because both `source` and `package_source` are common
locals/parameters in the files that use it.

Current state: **170 modules, 0 alias violations**.

### Operation vocabulary

One spelling per operation family: `create_*` constructs a value, `alloc_*`
allocates memory, `find_*` searches a collection/table, `resolve_*` resolves a
name/type, `render_*` produces text, `emit_*` writes C source, and compiler
nodes use the short `decl`/`expr` nouns already carried by their types.  The
retired spellings (`new_*`, `lookup_*`, `*_declaration`, `*_expression`) are a
hard, baseline-diffed guard violation, so a new inconsistency fails at the
gate.

### Dead exports

Top-level `public` declarations are indexed against every identifier in
`projects/mtc/src` and both test trees. `unused` = no reference anywhere;
`test_only` = referenced only by tests. It is a candidate list, not a proof:
textual counting cannot see aliasing or dynamic dispatch, and names are matched
globally (two modules exporting the same name can mask each other). Existing
candidates are frozen; a **new** one fails `--strict`.

Current baseline after session 272: **0 unused, 7 intentionally test-only**:
`linter/fix_engine.is_fixable`, `linter.lint_source`, `parser.parse_reporting`,
`pretty_printer/ir_formatter.format_program`,
`semantic/control_flow/graph.flow_create`, `semantic/types.nominal_key`, and
`sexpr.dump_ir`.  Each is a test/embedding surface, not dead code. Historical
candidates were: `c_backend.CBackendError`, `lowering.LoweringError`,
`lowering/async.mt` type helpers, `lsp/navigation.mt
analysis_for_document`/`ast_for_document`, `ir.TypeId`, and the `packages/*`
helpers.

### Duplication

Normalized 12-line windows (comments/blanks stripped, literals replaced with
`S`/`N`) hashed across all functions. Overlapping windows make the cluster count
large; `duplicated_lines` is the ratcheted metric. Current baseline:
**9,334 duplicated lines in 1,407 window clusters**.  The session-165 tidy
formatting pass mechanically raised this count: wrapped lines repeat the same
emission/frame windows more often (see §6); it is layout, not a behavior
regression.  Session 125 fixed the
function-end scan for multi-line signatures, so this baseline includes bodies
the earlier metric skipped; session 126's splits also shifted a few window
boundaries, session 131's completion/diagnostic feature growth added two
windows, and session 132's format-string context added one shared
parameter-loop window.  Sessions 149–154's memory and cache work added the
boxed `Type`-payload deref idiom (`let x_bp = unsafe: read(x.payload)`) and the
LSP cache-release helpers (+55 duplicated lines, −11 clusters).  Session 155's
static-libuv and version/help work removed ten duplicated lines, and session
156's outline change removed the duplicated type-parameter emission (16 more
lines, 3 clusters).  None is a duplication regression.  Use the clusters as pointers to repeated
emission/frame boilerplate, not as an absolute quality score.

### Area inference

`tools/gates.sh` infers areas from `git diff` and maps each to a gate set.  A
path with no case used to land in `other`, whose gate list is empty — a change
to `lexer/`, `main/`, `bindgen/` or a top-level file such as `ir.mt` planned
**zero** gates and exited 0.  Those now map to `parser`, `cli`, `bindings` and
`compiler_core` respectively, and an unclassified path is a hard error naming
the file.  CI does not use area inference (it runs a fixed list), so this hole
affected the local loop only.

### Size, markers, tests

- **151,284 code lines**; **42 functions ≥ 200 lines** (the tidy pass wraps
  long signatures/expressions, so raw spans grew; the three pre-format
  functions were `binding_at` 385, `collect_binding_flags` 211, and
  `resolve_cursor` 200); **15 files ≥ 2,000 code lines**. The ratchet counts
  these, so a refactor cannot trade one long function for another.
- **0 marker comments** (`TODO`/`FIXME`/`XXX`/`HACK`); any new one fails.
- Test trees: **24** files in `projects/mtc/test`, **190** in `test/mt`. The
  ratchet fails if either count drops (silent-skip protection).

## 3. The refactor protocol

1. **Baseline first.**
   ```sh
   tools/gates.sh --areas refactor --run
   ```
   It must be green before you start. If the baseline is stale, refresh it in a
   separate commit and explain why.

2. **Iterate cheap.**
   ```sh
   "$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev   # ~25 s
   tmp/mtc-dev test projects/mtc -I . --timeout 120                        # 24 files
   tools/mtc-tools refactor_guard --check
   ```
   Then the recorded golden for the class you touched
   (`tools/gates.sh --areas oracles --run`). Count the test files, not just
   `0 failed` — `mtc test` silently skips a file that fails to lex/parse.

3. **Measure before and after.**
   ```sh
   tools/mtc-tools refactor_guard --json tmp/refactor-before.json
   # ... refactor ...
   tools/mtc-tools refactor_guard --json tmp/refactor-after.json
   ```
   Compare code lines, long-function count, file-size count, and
   `duplicated_lines`. A refactor should not grow any of them.

4. **Prove on frozen sources.**
   ```sh
   tools/gates.sh --areas refactor --run
   ```
   No source edits while a gate runs (`bootstrap.sh` compiles the working tree).

5. **Land one mechanical change per commit**, with its FIXTURE/test update and
   this file's baseline refresh when the structure intentionally changed.

## 4. Body-local dead code

The guard is module-level. For function-local dead code, run the linter's
dead-code subset and compare the count with the previous pass:

```sh
tmp/mtc-dev lint projects/mtc/src \
  --select unused-local,unused-param,dead-assignment,unreachable-code,useless-expression,self-assignment,duplicate-if-condition
```

`mtc lint` exits 1 on any warning (including hints), so record the warning count
rather than gating on the exit status. Do not run the full 42-rule lint: the
tree has ~2,900 long lines and known hint noise, and `lint` is not a cleanliness
gate here.

## 5. Baseline policy

`tools/refactor_baseline.json` is committed. Refresh it **only** when a change
deliberately alters the structure:

- a new module/area (classify it in `LAYER_RANKS` first),
- a new public API that is legitimately unreferenced at landing time,
- a refactor that removes duplication, shortens functions, or renames a
  baselined identifier.

Review the baseline diff like code: it should shrink or be explained. Never
refresh it to silence a check. The invariants (layering, naming, markers) do
not depend on line counts, so ordinary feature commits do not need a refresh.

## 6. Current baseline (0.26 line, 2026-12-05)

| Metric | Value |
| --- | --- |
| source files / lines / code lines | 199 / 183,768 / 150,319 |
| layering edges / violations | 123 / 0 |
| naming violations | 0 |
| vocabulary violations | 0 |
| alias violations | 0 (199 modules) |
| dead exports (unused / test-only) | 0 / 7 |
| duplication (windows / duplicated lines) | 1,268 / 8,695 (window 12) |
| functions ≥ 200 lines | 44 |
| files ≥ 2,000 code lines | 15 |
| markers | 0 |
| test files (projects/mtc / test/mt) | 23 / 126 |

The 0.26 line is 0.18.0 plus the explicit leak/UB fixes. The reviewed
format-local escape analysis adds `lowering/format_escape.mt` (403 code
lines), four long functions, and four layering edges; the remaining delta is
small lowering/statement changes and removal of one dead diagnostic.

Session 170 refreshed the baseline after Wave 0: the B3 strict-assignability
closure (the remaining strict pairs and imported-generic invariance), callable
inference/member-call fixes, explicit tuple/array/span literals,
match-expression exhaustiveness/wildcard checks, and the 22-case conformance
seed.  Code lines 145,942 → 146,700 (+758); total source lines 178,497 →
179,427; long functions 36 → 39; duplicated lines 8,272 → 8,369; test files
86 → 106; two newly dead exports (`poison_stmt`,
`types_compatible_external_with_consts`) were removed, leaving 28 unused / 7
test-only.  The conformance `.mt` cases live outside `projects/mtc` and do not
enter the source metrics.  The strict ratchet is now the gate command
(`--check --strict --ratchet`), not just the invariant check.

## 6a. Current baseline (0.28.0 line, 2026-12-09)

> **Removed in session 283:** the 2D framework modules and games described in
> this section were removed from the tree.  The live baseline is
> `tools/refactor_baseline.json`; the table below is the historical 0.28.0
> record.

| Metric | Value |
| --- | --- |
| source files / lines / code lines | 200 / 185,226 / 151,284 |
| layering edges / violations | 123 / 0 |
| naming / vocabulary / alias violations | 0 / 0 / 0 |
| dead exports (unused / test-only) | 0 / 7 |
| duplication (windows / duplicated lines) | 1,263 / 8,619 (window 12) |
| functions ≥ 200 lines | 42 |
| files ≥ 2,000 code lines | 15 |
| markers | 0 |
| test files (projects/mtc / test/mt) | 23 / 169 |

Session 280 (specialization-time checking) refreshed this baseline: the new
`semantic/specializations.mt` plus the analyzer and lowering support add 791
code lines (150,416 → 151,207) and 26 duplicated lines (8,593 → 8,619).  The
new module is 132 code lines; no new over-limit function or file, no layering
violation, and the one added `test/mt` fixture moves the test count to 169.
The duplication delta is the repeated record/check prologue in the analyzer and
member-call paths, reviewed and accepted rather than hidden.

Phase D3 (settings persistence) adds `std/world/settings.mt` and
`test/mt/settings_test.mt`.  The compiler-source metrics are unchanged — the
guard's source scan is `projects/mtc/src` — and the raw `test/mt` count moves to
170; no new over-limit function, file, layering violation or dead export.

Phase D2 (input replay) adds `std/replay.mt` and `test/mt/replay_test.mt`,
moving the raw `test/mt` count to 171; again no compiler-source metric, layering
or dead-export change.

Phase D1 (tile-grid navigation) adds `std/motion/nav.mt` and
`test/mt/nav_test.mt`, moving the raw `test/mt` count to 172.  `std/graph.mt`'s
A* heuristic parameter widens from `fn` to `proc`; the graph tests are unchanged.

The Phase D review closed a nested-aggregate equality defect: the equality
emitter and the `c_backend` predicate add **66 code lines** (151,207 → 151,273,
185,214 source lines) with no duplication, layering or over-limit change.

The AI-helper row adopts `fsm`/`blackboard`/`steering` in the showcase guard and
prunes `behavior_tree`/`goap`/`htn` with their three tests.  The compiler's
`std_catalog` loses the three entries (**12 code lines**, 151,273 → 151,261;
185,214 → 185,202 source lines), and the raw `test/mt` count moves to 169.  No
duplication, layering, over-limit or dead-export change.

The first maintainability slice extracts the binary operand/type harmonization
from `lower_binary_expr` into `harmonize_binary_operand_types`; the dispatcher
drops from 215 to under 200 lines and the helper is under 200.  Over-limit
functions move **44 → 43**; total code rises **12 lines** (the helper
signature/doc/call) and source lines 7, with duplication, layering and dead
exports unchanged.  The baseline was refreshed for this reviewed shape change.

The second slice splits the whole-program C driver: `merge_program_structs` and
`create_emitter` leave `generate_c_impl` at under 200 lines (272 → 198).
Over-limit functions move **43 → 42**; total code rises **11 lines** (helper
signatures/doc/calls) and source lines 17.  Duplication, layering and dead
exports are unchanged; the baseline was refreshed again for this reviewed shape
change.

A further span-type helper extraction from `emit_program_types` was trialled
and **reverted**: the compiler gates passed, but the showcase 3600 tier failed
code 9 (`ramp_steps == 0`), so it is not part of this baseline.  The two
committed slices above are the landed maintenance work; the remaining debt is
parked at 42 over-limit functions, 15 large files and 8,619 duplicated lines.

Session 172 refreshed the baseline after C3 per-TU object caching: split
builds now compile one `cc -c` object per unit, key each object by source +
header + compiler identity/flags, store exact key material and an object-content
hash beside the `.o`, and evict oldest entries at a 512 MiB cap that includes the
key sidecars.  Code lines 147,288 → 147,736 (+448), one new ≥200-line function
(`evict_objects`), duplication unchanged at 8,433, tests unchanged at 22/106.
The split-built compiler and cache edit-one-module test remain green.

Session 171 refreshed the baseline after C2 multi-TU emission: IR source
ownership, the split header/data/unit renderer, `emit-c --split DIR`, and
`build --split` with `--keep-c` tree output.  Against the session-170
provenance baseline, code lines 146,774 → 147,288 (+514), duplicated lines
8,431 → 8,433, one new ≥200-line function (`build_split`), and `build.mt`
crossed 2,000 code lines (13 → 14 files).  Tests remain 22 / 106; dead exports
remain 28 / 7.  The split renderer is opt-in; single-file output is
byte-identical and remains the default.

Session 165 formatted `projects/mtc/src` and `projects/mtc/test` with
`mtc format --tidy` (192 files, idempotent on a second pass).  The tidy rules
wrap long signatures/expressions and carry declaration comment blocks, so the
raw source-line, duplicated-window and ≥200-line-function counts rose
mechanically (128,970 → 145,934 code lines; 3 → 36 long functions).  This is a
layout change, not a behavior change; the baseline was refreshed only after the
full gate run (fixed point, 22/0, `test/mt` 86/0, re-recorded oracles) and is
the new ratchet floor.

Session 166 attached 86 descriptive comment blocks directly to their following
functions (94 detached prose blocks plus four paragraph-split groups were
reviewed; 90 blank lines and one stale `comptime.mt` doc line were removed, and
the formatter re-added 81 required separator blanks before the blocks).
Eight stale, section, or indented comments remain detached deliberately.
Code-line, duplication and function-size metrics are unchanged; total lines
178,958 → 178,948.

Session 167 removed the legacy formatter's blank lines inside blocks: the tidy
rule now drops a blank after any block opener and before `else`/`else if`.
The tree lost 175 opener blanks (172 `c_backend`), 5 pre-`else` blanks, and
282 code-to-code blanks in `c_backend`'s dense region (blanks adjacent to
comments are preserved; same-indent blanks there fell 155 → 17).  Two orphaned
`lowering.mt` docs moved to `lower()` and `specialization_key()`.  Code lines
145,934 → 145,942 (the rule and moved docs); duplication, long-function and
dead-export metrics are unchanged; total lines 178,497.

Session 161 **shrank** the baseline: the inert interning layer (`TypeStore`,
`type_hash`/`type_identical`/`types_identical`, `TypeId`, `ir.Program.type_table`
and the `type_store` threading through five lowering signatures) is removed
(−577 code lines, −110 duplicated lines), and the duplicated `fnv1a_hash`,
`split_lines`, `uint_to_str` and DAP `absolute_path` are collapsed onto
`mtc.strings`/`utilities` (dead exports 30 → 29).  Four new edges are all
downward.  The `examples` gate also grew from 78 to 311 files.

Session 160 refreshed the baseline for the imported-module member check (+38
code lines: `report_module_member`, `module_exports_type`, the two call sites
and the message builder), plus the new compile-fail fixture (test/mt 85 → 86).

Session 159 refreshed the baseline for the audit fixes (+54 code lines): the
dynamic scope store in `linter/scope_tracking.mt` (the fixed 32×128 window is
gone), the LSP platform plumbing (`Workspace.platform` plus
`resolver.platform_from_label`, one new `main -> debug_map` edge, a legal
downward import), and `mtc test`'s debug-map sidecar cleanup.  Duplication,
function/file sizes and test counts are unchanged.

Session 158 refreshed the baseline for the Box2D migration's compiler fixes:
C keywords used as struct/union/SoA/variant fields are escaped in declarations,
member accesses, aggregate designators and equality guards; aggregate equality
registers the external layout for either operand (checked-index element and
parameter forms); and the equality pre-scan now descends blocks, `for` init/post
and `static_assert`.  The change added 13 code lines and raised the long-function
count to 3 (`binding_at` 385, `collect_binding_flags` 211, `resolve_cursor` 200).

Session 156 removed the `documentSymbol` type-parameter children and their
two helpers (−74 code lines, −16 duplicated lines, −3 clusters), then added the
reproducible temp-C naming, the OpenSSL 3 wrapper and the `$CC` forwarding in
the bootstrap (+78 code lines); no layering, alias or vocabulary invariant
moved.

Session 155 refreshed the baseline for the static-libuv link-order fix and
stale-prefix cleanup (+26 code lines) and the 0.5.0 version/help text; the
later libuv support-path fix (the fs/process/sync test-runner include and link
paths) added 10 more.  The comment churn left the duplication scan ten lines
shorter.  The version move does not change the layering, alias or vocabulary
invariants.

Session 154 refreshed the baseline for the LSP per-document cache eviction and
the map-key release (+56 code lines).  Session 153 added the `generate_c`
emitter release (+43).  Session 152 added the per-file region gate and
`reserve_exact` (129,337 code lines).  Sessions 149–151 added the memory
program's boxing (`Type` 72 → 24 B; the `payload` deref idiom accounts for most
of the growth) and the IR formatter's append-only emitters (session 151, +273).
The long-function count was 2 at session 154: `binding_at` (385, excluded) and
`resolve_cursor` (200, exactly at the boundary); session 158 added
`collect_binding_flags` (211).  The baseline records all three.

Session 148 refreshed the baseline for the aliased enum-member hover (+108
code lines: the alias target resolution, the program-analysis lookup, the
declaring-module scan, and the conformance case's harness-only code excluded
from this count).  Duplication, sizes and test counts are unchanged.
Session 147 refreshed the baseline for the non-text receiver completion
extension (+69 code lines: the parser's empty-name member recovery, the
analyzer's incomplete-access fact, and the completion fallback/helper split).
Duplication, sizes and test counts are unchanged.
Session 146 refreshed the baseline for the warning-anchor work (+30 code
lines: the five position emitters, the null-check condition carry, and the
unreachable statement-column fallback; the shifted baseline key for the
pre-existing `reserved_name_fixes` export).  Duplication, sizes and test counts
are unchanged.
Session 145 refreshed the baseline for the LSP position-encoding work (+253
code lines: negotiated UTF-8/UTF-16 boundaries, the per-document line-start
map, and the emitter audit; +106 duplicated lines from the per-module
conversion pattern; `position_to_byte` renamed to the two explicit decoders).
Phase 2 added the completion-resolve declaration scan, lifecycle/version state
and the semantic-token cache key fix (+188 code lines, +1 layering edge
`lsp -> cli_help`; duplication unchanged).  Phase 3 added multi-root state, the
`willRenameFiles` import rewrite, the watched-file registration and the
workspace-folder notification handler (+396 code lines; edges and duplication
unchanged).  Phase 4 added the workspace-wide diagnostic report and dependent
refresh requests (+82 code lines, +2 duplication clusters / 26 duplicated
lines).  Phase 5 added rangesFormatting, the shared refresh module and
progress/partial-result transport (+201 code lines, one new file; the
formatting helpers removed 10 duplication clusters / 7 duplicated lines).
Session 141 added the semantic conformance port (+522 code lines: condition
enforcement, named-argument canonicalization and lowering, extern/foreign
checks, imported/method specialization checks, and the exact-base nullable
rule; +2 duplicated lines).  Session 140 refreshed the baseline for the
per-document text cache, receiver facts and match dispatch (+244 code lines).
Session 139 added the call-argument compatibility port (+249 code lines:
per-parameter expected-type inference, the table-free literal fold, the
substituted-specialization check, and the array/span construction hints;
duplication unchanged).  Session 131 added the completion/diagnostic feature set (+296 code lines, +2
duplication windows, +1 test file); dead exports dropped from 35 to 33 as the
superseded cursor helpers were removed.  Session 132 added the format-string
completion context (+185 code lines, +1 shared parameter-loop window); the
`enclosing_function_for` scan is shared by the global bucket and the new
context, and the last parse-error hover bail was removed.  Session 133's audit
fixes removed the dead O(file²) hover scan (−30 lines), shared the hierarchy
item-field reader across the two hierarchy modules (−48 duplicated lines,
−13 windows), and added the imported enum member source line, the
hierarchy follow-up unwrapping and the specialization registration order.
The remaining function over the limit is the excluded `binding_at` (385).

Session 134 added the shared `lsp/fstring.mt` splitter (moved out of
`semantic_tokens`), the shared type-field lookup (moved from completion to
navigation), and the one-document token/binding caches (+413 code lines, −28
duplicated lines, −3 windows).  The caches are deliberately one-document: the
hover path only holds a span within the helper that fetched it, and the handoff
notes the multi-entry change any cross-file span would require.  Session 135's
chained-hover audit added file-scoped module resolution
(`resolve_module_source_path_for`), match-arm payload-field hover, the `str`
type key/builtin fields, and the self-better imported-variant-arm hover (+160
code lines, −12 duplicated lines, −6 windows).

Session 337 removed `std.engine` from `std` and the engine-only
`std.shadercross` binding/toolchain/vendored wiring.  The compiler-side
changes were the 23 removed `std_catalog.mt` entries, the restored two-level
`std list` walk in `std_cli.mt`, the shadercross removal from `build.mt`,
`toolchain_bindings.mt`, `upstream_sources.mt`, and `config/upstream_versions.yml`,
and retained correctness fixes (cross-module default-enum lowering in
`lowering/member_access.mt`, the `stb_vorbis` root-unit implementation flag,
and the `cgltf` implementation flag).  The baseline was refreshed:
`total_code` 166981 -> 166692 and `test_mt` 223 (down from 241 in the
engine-period baseline); no layering, naming, marker, or dead-export changes.

Session 339 added `linter/temp_string_escape.mt` for the
`temp-string-escape` rule and registered the `linter.temp_string_escape`
alias.  The rule shares a `push_binding` helper and local/assignment walkers
to stay below the 200-line function threshold.  The baseline was refreshed:
`total_code` 166692 -> 167593, `duplicated_lines` 9155 -> 9302 (windows 1382
-> 1403), `functions_over_limit` 55 and `files_over_limit` 17 unchanged, and
dead exports unchanged at 0 unused / 7 test-only (`lint_source` shifted to
line 202).  No layering, naming, vocabulary, or marker violations.

Session 342 added the `pack` area for `mtc pack` (`pack/ignore.mt`,
`pack/guard.mt`, `pack/collect.mt`, `pack/output.mt`) and
`main/pack_cli.mt`.  `pack` is a rank-0 area that imports `std` and
`strings` only, and adds the three edges `main -> pack`, `pack -> pack`, and
`pack -> strings`.  The baseline was refreshed: `total_code` 167593 ->
168816, `duplicated_lines` 9302 -> 9334 (windows 1403 -> 1407; the new help
block's `emit_line` runs match the existing help blocks once literals are
normalized away), `functions_over_limit` 55 and `files_over_limit` 17
unchanged, dead exports unchanged, test files 27 -> 28 (`projects`) and
224 -> 225 (`test/mt`).  No layering, naming, vocabulary, or marker
violations.

Session 343 added `lsp/package_resolution.mt` and dependency source-root
resolution across `workspace`, `workspace_index`, `workspace_notifications`,
and `diagnostics`, but did not refresh the baseline.  Session 344 removed the
three obsolete no-mode wrappers in `lsp/workspace_index.mt` and refreshed it:
`total_code` 168816 -> 169283, `duplicated_lines` 9334 -> 9376 (windows 1407
-> 1409), `functions_over_limit` 55 and `files_over_limit` 17 unchanged, dead
exports unchanged at 0 unused / 7 test-only; new `lsp -> packages` edge and
`lsp.package_resolution` alias.  No layering, naming, vocabulary, or marker
violations.

Session 355 added the fast closed-file workspace diagnostic path
(`collect_diagnostics_fast` and cached lex/parse diagnostics in
`ParseCacheEntry`) and the generated-directory index exclusions from Session
353.  The baseline was refreshed: `total_code` 173908 -> 174037 (the Session
353 `workspace_index.mt` change had already pushed it 1 line over),
`duplicated_lines` 9530 (windows 1406), `functions_over_limit` 57,
`files_over_limit` 18, dead exports 0 unused / 7 test-only, and test files 28
(`projects`) / 257 (`test/mt`) all unchanged.  No layering, naming,
vocabulary, or marker violations.
