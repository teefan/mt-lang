# Milk Tea implementation handoff

- **Base:** `9f8aeba5` (`main`) plus merge commit `be3bcc04` merging
  `feat/ai-first-query-m4.2` (the linear M3 compiler services → M4.1 repair
  stabilization → M4.2 discovery stack through `ae2d9e7b`) with zero conflicts.
- **Release:** version `0.46.0`, tag `v0.46.0` at `53b719c9`, pushed to
  `origin` and published as GitHub release `v0.46.0` with
  `mtc-0.46.0-linux-x86_64.tar.gz` and its `.sha256` sidecar. `main` has since
  moved ahead with post-tag fixes (below); the tag was not moved.
- **Candidate executable:** release artifact
  `dist/mtc-0.46.0-linux-x86_64.tar.gz` (14,226,849 bytes, SHA-256
  `964591f6ee2e830b69b69c2e2835b6fc7620e6da5520141b0e9cfbfa4fcdaa06`, `mtc 0.46.0`, linux x86_64); seed
  `vendor/bootstrap/linux-x86_64/mtc` (10,084,264 bytes, SHA-256
  `8f249ebcf366a229013b0a32caed6bd64e3d8d478a571d682a6b7b90edc91c16`),
  matching `std/` at the release commit (bootstrap fixed point:
  `build/stage2.c == build/stage3.c`). Installed locally as `~/.local/bin/mtc`
  (`mtc 0.46.0`).
- **Release verification:** deterministic repackaging checksum matched;
  clean-path release smoke passed; Ubuntu 24.04 and Arch container release
  smokes passed; bootstrap fixed point holds with the refreshed seed;
  `test/mt` 250/250; `projects/mtc/test` 33 test files / 0 failed;
  conformance 87/87; LSP conformance 40/40; strict-types 0;
  `tools/inspect_smoke.sh` OK; golden CLI 300/300 (28 version-bearing rows
  re-recorded for 0.46.0); golden diag/lint/format differ=0; format_lint 1046
  clean; docs_smoke OK; services_smoke OK; split_build full OK; strict/ratchet
  refactor guard OK and guard tests 15/0; soak 200 cycles 14.7 s, peak
  74,540 KiB. At the tag, `valgrind_lsp` was the known pre-existing failure
  (0 memory errors, 512,544 bytes definitely lost against the unchanged
  16 KiB budget); it is fixed by post-tag commits, listed below, not by the
  release.
- **Post-tag work on `main` (not part of the v0.46.0 release or tag):**
  - `5caa4e31` `fix: scope formatter and interface arenas to stop LSP leaks`
  - `e9fe0d24` `lsp: own rendered type text and scope lint temporaries`
  - `b337e11` `gates: make the valgrind_lsp verdict trustworthy`
  - Independent matching stage-1 builds (same seed
    `8f249ebc…`, Linux, identical Valgrind options and stress snapshot) now
    measure v0.46.0 at 509,432 bytes definitely lost vs `main` at 1,720, both
    with 0 memory errors; soak is 250.0 KB/cycle (peak 75,892 KiB) at the tag
    vs a flat ~41,296 KiB peak on `main`. The later query-retry and M5.1 work
    is recorded in `docs/self-host-plan.md`.
- **Merge documentation:** at the release merge, `docs/index.html` was
  preserved byte-identically from `main` (SHA-256
  `4b7e50f2de014f73a334946882d5f037fd9b088aed7f39bf7e9d86d541190e28`);
  its display version strings were intentionally not rewritten then. It has
  since been updated to 0.46.0 in both locales as post-tag documentation.

## 0.46.0 summary

- **Compiler services:** `mtc query` (`symbol`, `references`, `project`,
  `callers`, `callees`, `implementations`), `mtc context`, `mtc impact`
  (symbol or `--since REV`) and `mtc verify`
  (`--quick|--changed [--since REV]|--full`) share one package snapshot with
  deterministic `mtc.query.v1`/`mtc.context.v1`/`mtc.impact.v1`/
  `mtc.verify.v1` JSON or human output, bounded UTF-8 byte budgets with honest
  omissions and replayable structured retry `argv`, relative paths, staleness
  detection, conservative build-input fingerprinting and explicit coverage
  gaps. `verify` runs read-only format/check/lint stages before opt-in
  build/tests and never mixes child output with JSON.
- **Repair and lint/format hardening:** `mtc repair` previews and applies one
  selected `prefer-let` edit with analyzer binding evidence, paired diagnostic
  removal, original/replacement byte spans, bounded diffs, stale-plan
  validation and safe atomic replacement; `mtc lint --fix`, canonical/tidy
  formatting and `mtc repair --apply` share the safe writer that refuses
  symlinks/special files, multiply linked files and read-only targets before
  modification; canonical formatter output validates regenerated syntax and
  width-72 trailing-comma wrapping converges; nested `.mt-lint.yml` lookup is
  normalized across paths.
- **Project and relationship discovery:** `mtc query project`, `callers`,
  `callees` and `implementations` expose active modules/tests, source roots,
  build inputs, call-site facts and proven interface implementations with
  deterministic ordering, explicit dynamic/indirect/unresolved gaps, and
  bounded JSON/human failure envelopes that keep exact counts and exit-status
  semantics.

## Exact build, test and reproduction commands

```sh
# Release and compiler gates
tools/release.sh --version 0.46.0 --refresh-seed --install
tools/release.sh --version 0.46.0 --skip-build
tools/release_container_smoke.sh dist/mtc-0.46.0-linux-x86_64.tar.gz 0.46.0
tools/bootstrap.sh
build/stage2/mtc test test/mt -I . --jobs 4
tools/mtc-tools golden_cli --self build/stage2/mtc --expect tools/golden/cli.json -q
tools/mtc-tools conformance --self build/stage2/mtc
tools/mtc-tools lsp_conformance --bin build/stage2/mtc
tools/mtc-tools strict_types_census --self build/stage2/mtc --fail-on-warning -q --jobs 4
tools/mtc-tools refactor_guard --check --strict --ratchet
tools/format_lint.sh
tools/inspect_smoke.sh
```

## Open issues and follow-up

- **Meter status after post-tag fixes:** `valgrind_lsp` passes on `main` with
  0 memory errors and 1,720 bytes definitely lost against the unchanged
  16 KiB budget (the v0.46.0 tag measured 509–512 KiB); scratch arenas are
  scoped, `render_type` has an owned entry point, and the gate now rejects
  truncated or stale logs.  The remainder is mostly `debug_info` rendering
  temporaries plus small code-action/completion buffers.
- **Patch-release advice:** a `0.46.1` patch release is reasonable after the
  query-retry fix and the M5.1 branch are reviewed and the full gate set is
  rerun; do not retag or replace `v0.46.0`.
- **Out of scope for 0.46.0:** persistent indices/caches, semantic rename,
  multi-file repair/writes, runtime flow narrowing, new repair rules, and
  resolution/guessing of dynamic or indirect calls (reported as explicit gaps).
- **Hosted CI:** triggered by the `v0.46.0` main push (not awaited locally).

## Reflection target identity implementation

- **Branch:** `fix/reflection-target-identity` at `7815d08372062ef9feb20ca1568dab1e350a7623` (not merged).
- **Base:** `3977a74b` (`main`).
- **Changes:** Added owner/module identity to `ComptimeElement` (`ce_struct_field`, `ce_attribute`), module-aware lookup in `comptime.mt`, const-eval resolution through generic substitutions and inline-for loop elements, F4 reserved `out` diagnostic, const initializer location preservation, and reflection test coverage.
- **Verification:** `tools/bootstrap.sh` fixed point (`stage2.c == stage3.c`) passed; `test/mt` 265 files / 0 failed; bootstrap self-host suite 33 files / 0 failed.

## Independent review rework (commit a13c424)

- **Before:** review probes 2/11 passed; seven incorrect outputs and two import-resolution failures.
- **After:** `bash probes/run.sh tmp/mtc-dev` reports `0 / 11 checks failed`.
- **Architecture changes:**
  - Replaced single `inline_for_element` assumption with lexically scoped `reflection_scopes` frames keyed by binder name; push/pop on every inline-for exit.
  - Resolution now uses `comptime.reflection_binding` instead of current-loop-variable name comparison.
  - Module-aware target resolution for direct qualified and imported types.
  - Attribute parameter resolution anchored to the declaring module, with target-module fallback.
  - Imported attributes exported as module members and referenceable by bare or qualified name.
- **Verification commands:**
  - `tmp/mtc-dev test test/mt -I . --timeout 120` -> 265 files / 0 failed.
  - `tools/bootstrap.sh` -> fixed point `stage2.c == stage3.c`, self-host suite 33 files / 0 failed.
  - `bash /tmp/review-eb435f2/probes/run.sh tmp/mtc-dev` -> 0 / 11 failed.
- **Commit:** `a13c424` (branch `fix/reflection-target-identity`).

## Second independent review rework (code commit a75b04f)

### Before
- Round 2 review: 5 byte-output failures plus `selectors/direct.mt` incorrectly accepted.
- Reproduced with:
  - `bash /tmp/review2/round2/run.sh tmp/mtc-dev` -> `5 failures`
  - `bash /tmp/review2/round2/check-negative.sh tmp/mtc-dev` -> `FAIL: expected rejection, executable printed`

### Architecture changes
1. **Lexical reflection bindings**
   - Removed the single `inline_for_element` slot.
   - Added `reflection_scopes` (name -> `ComptimeElement` frames) and `reflection_element_stack` for current-element fallback.
   - `inline_for_member_subst`, `inline_for_type_subst`, `inline_for_eval_const`, field-type guards, `has_attribute`, `attributes_of`, `attribute_of`, and `attribute_arg` now resolve the referenced binder through `comptime.reflection_binding`.
   - Ordinary locals mask same-spelled reflection binders; unresolved receivers fall through to ordinary member lowering.
2. **Canonical attribute declaration identity**
   - Added `AttributeApplication.resolved_module`, populated once during semantic analysis in the declaring module via `resolve_attr_app_module`.
   - Lowering/constant evaluation read `app.resolved_module`; the consumer-context alias scan and target-module spelling override were removed.
   - Parameter indices are read only from the resolved declaring module.
3. **Selector identity**
   - Qualified selectors (`red.tool`, `blue.tool`) resolve in the query module and are compared against the stored application module for `has_attribute`, `attributes_of`, `attribute_of`, and argument reads.
   - Bare selectors remain unqualified to preserve established unambiguous cross-module behavior; ambiguous bare names are not globally first-match scanned.
   - Wrong-module qualified selectors produce a located lowering diagnostic; `selectors/direct.mt` is rejected.

### Permanent coverage
- Both review rounds are preserved under `test/reflection_review/round2/` (including `previous/` round 1, `run.sh`, `check-negative.sh`, and all import roots).
- Negative assertion: `check-negative.sh` requires non-zero compilation and a diagnostic matching `attribute|blue.tool`.

### Verification (final binary `tmp/mtc-dev`)
- `bash test/reflection_review/round2/previous/run.sh tmp/mtc-dev` -> `0 / 11 checks failed`
- `bash test/reflection_review/round2/run.sh tmp/mtc-dev` -> `0 failures`
- `bash test/reflection_review/round2/check-negative.sh tmp/mtc-dev` -> rejects with `lowering: cannot fold attribute_arg` at `selectors/direct.mt:10`
- `tmp/mtc-dev test test/mt -I . --timeout 120` -> `265 test file(s), 0 failed`
- `tools/bootstrap.sh` -> `stage2.c == stage3.c (fixed point holds)`, self-host suite `33 test file(s), 0 failed`

### Remaining limitations
- Bare attribute selectors are intentionally not module-qualified; explicit qualification is required to disambiguate same-spelled imported attributes.
- The negative diagnostic span is the attribute-arg call site (`10:0`), not the exact selector sub-span; precise sub-expression spans remain a separate diagnostic-quality task.

## Third independent review rework (round 3)

### Before

Review archive `/home/teefan/Downloads/Milk-Tea-Reflection-Review-26603c6c.zip`
reported 5 runtime output failures and 2 ambiguity-policy failures at
`26603c6c`. Reproduced before implementation with:

```sh
KIT=/tmp/review3/round3
bash "$KIT/run.sh" tmp/mtc-dev
# scope/literal, scope/nested, scope/guard, scope/otherwise, scope/shadow failed
# both/reversed were incorrectly accepted as ambiguous bare selectors
```

### Architecture changes

1. **Lexical binding identity is now stored on the local.**
   `lowering.LocalBinding` has an optional `reflection: ComptimeElement` field.
   Inline-for binders push `Some(element)`; every ordinary local constructor
   pushes `none`. `comptime.reflection_binding` scans `ctx.locals` from the
   nearest binding outward and returns that binding's reflection element. An
   ordinary local with the same spelling as a reflection binder returns
   `none` and stops the search, so normal lowering/shadowing applies instead
   of finding an older reflection frame.

2. **Removed the old reflection-only stacks.**
   `reflection_scopes` and `reflection_element_stack` were deleted; a tree-wide
   grep finds no remaining uses. `reflection_depth` is only an inline-for
   enable flag for statement if-folding; it carries no element metadata and no
   consumer reads the "innermost element" by default. All reflection metadata
   comes from the resolved lexical local.

3. **Offset handles resolve by binder name.**
   `expr_offsetof` resolves `off.field` through `reflection_binding`. When the
   operand is a field binder it uses that handle's canonical field name; a
   literal field such as `a` has no reflection binding and is preserved. This
   fixes constant operands plus outer/inner nested binders without comparing
   loop-variable spellings.

4. **One condition evaluator and real branch preservation.**
   The field-specific `lower_inline_field_type_guard` /
   `extract_field_type_compare` shortcut was removed. Inline-for `if` chains
   all go through `inline_for_eval_bool` /
   `lower_inline_for_if_fold`, which resolves the actual receiver handle,
   evaluates `==`/`!=`, `size_of`, `and`/`or`/`not`, and lowers only the
   selected branch. Unknown conditions preserve runtime control flow, and
   `else`/`elif` bodies and branch-local scopes are retained.

5. **Ambiguous bare attribute selectors are rejected.**
   Singular bare lookup collects matching applications on the resolved target
   and compares distinct `resolved_module` declaration identities. Multiple
   identities fail with both qualified alternatives and the use-site
   location. A unique bare application still works; qualified selectors and
   `attributes_of(T, module.name)` filters remain unchanged. Missing qualified
   selectors now fail with the selector/application name instead of only the
   generic cannot-fold message.

### Permanent coverage and gate integration

- Round 3 cases are committed under `test/reflection_review/round3/`
  (`scope/`, `selectors/`, `run.sh`).
- `test/reflection_review/run_all.sh` runs round 1 (`round2/previous`),
  round 2, the round-2 negative selector check, and round 3 against one
  compiler path.
- `tools/gates.sh` has a hard `reflection_review` gate
  (`test/reflection_review/run_all.sh build/stage2/mtc`) and includes it in
  the `compiler_core` area.
- `test/reflection_review/README.md` replaces the historical agent prompt
  and stale failure transcript; the old `round2/AGENT-PROMPT.md` and
  `round2/observed.txt` were removed.
- Negative scripts assert both cause and location:
  `direct.mt:10:<col>` for the missing qualified application, and
  `both.mt`/`reversed.mt` plus `red.tool`/`blue.tool` for ambiguity.
- The language manual now documents the accepted ambiguity rule and a
  compiled qualified-selector example.

### Verification

Commands and observed results on the final tree:

```sh
# Focused independent reviews, dev compiler
test/reflection_review/run_all.sh tmp/mtc-dev
# round 1: 0 / 11 checks failed
# round 2: 0 failures; negative direct.mt rejected at 10:0
# round 3: 0 / 8 output failures; both/reversed rejected as ambiguous

# Compiler self-host tests
tmp/mtc-dev test projects/mtc -I . --timeout 120
# 33 test file(s), 0 failed

# Language suite, dev compiler
tmp/mtc-dev test test/mt -I . --jobs 4
# 265 test file(s), 0 failed

# Bootstrap fixed point and self-host suite
tools/bootstrap.sh
# BOOTSTRAP_EXIT=0; stage2.c == stage3.c; 33 test file(s), 0 failed

# Language suite and review gate with bootstrapped stage2
build/stage2/mtc test test/mt -I . --jobs 4
# 265 test file(s), 0 failed
test/reflection_review/run_all.sh build/stage2/mtc
# 11/11, round2 7/7 + negative, round3 8/8 + 2/2 policy

# Structural guard
tools/mtc-tools refactor_guard --check
# refactor_guard: ok

# Recorded oracles
tools/mtc-tools golden_diag check std examples --expect tools/golden/diag.json -q
# files=415 changed=111 unrecorded=38 differ=0
tools/mtc-tools golden_lint --expect tools/golden/lint.json -q
# files=519 changed=211 unrecorded=84 differ=0
tools/mtc-tools golden_format all -j 4 --expect tools/golden/format.json -q
# modes=3 files=727 changed=233 unrecorded=237 differ=0
```

`tools/gates.sh --areas oracles --run` also rebuilt the dev compiler and
passed `tools_check`, but stopped at the pre-existing unrelated
`golden_cli` mismatch: 3 `toolchain-doctor.stdout` rows differ only because
the current tree includes the already-merged Clay source/binding entries
(`third_party/clay-upstream`, `std.c.clay` / `mt_clay.h`) that the recorded
CLI snapshot lacks. No reflection, selector, offset, or control-flow output
appears in that diff; the reflection-related diag/lint/format oracles all
report `differ=0`.

### Remaining limitations

- Diagnostics point at the attribute-arg/use-site call span (for example
  `both.mt:11:0`), not the exact selector identifier sub-span.
- The golden CLI snapshot needs an unrelated Clay toolchain-doctor refresh
  from the base `main` commits; it was not re-recorded in this reflection
  change.
