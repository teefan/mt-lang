# Milk Tea implementation handoff

## 0.51.0 release

- **Release:** version `0.51.0` (AI-first compiler-services gap closure and fail-closed contract completion, Sessions 398–399). Tag `v0.51.0` / GitHub release published after this commit is pushed.
- **Artifact:** `dist/mtc-0.51.0-linux-x86_64.tar.gz` (14,901,656 bytes, SHA-256 `c2ab1f92c7de19d5ed93016d17042b56e65bedfc3ee55973bc8cb6fc5655038a`, `mtc 0.51.0`, linux x86_64); clean-path release smoke, deterministic repackage (identical SHA-256), Ubuntu 24.04 and Arch container smokes, and local install to `~/.local/opt/mtc/0.51.0` passed.
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` (11,215,312 bytes, SHA-256 `620870276646c8ba78c6adb2d1c064821931322f792ce8dacdee554626149b2c`).
- **Contents:** ships the Session 399 gap closure on top of Session 398 dogfooding: shared allocation classifier/external-C policy (runtime/stdio/Clay + libc/raylib-raygui/cJSON/zstd/sqlite3/curl/pcre2), foreign `c.<target>` mapping unwrapping, source-available standard-library callback resolution and leaf-deduped memoized deterministic allocation paths, callable/field/parameter/event/dyn query resolution (references/callers 39/61→54/61, impact 22/61→47/61), structured `impact/base-error`/`impact/stale-snapshot` revision handling, full library-package `inspect` module sets, and fail-closed contracts/regressions for context budget/traversal, repair ambiguity, indirect update-loop `@[no_heap]`, and uncertain callback refactoring; includes `dyn[...]` interface declared-name canonicalization restoring golden diagnostics differ=0 and the reviewed ratchet baseline refresh (`duplicated_lines` 13354, `total_code` 232875).
- **Verification (0.51.0 seed/stage2):** full `tools/bootstrap.sh` fixed point (`stage2.c == stage3.c`, 38 test file(s), 0 failed); `test/mt` 265/0; conformance 103/103; LSP conformance 40/40; imported bindings 29 verified / changed 0 / new 0; strict-types 0; refactor guard strict/ratchet ok; golden CLI 323/323 (41 version-bearing rows re-recorded for 0.51.0, differ=0; version-only diff verified); golden diag/lint/format differ=0; `format_lint` 1101 files clean; `services_smoke` OK; inspect smoke OK; `docs_smoke` self=ok; `split_build` ok (full); `watch_smoke` 100 rebuilds OK; `reflection_review` 0/26; `tools_check` tools syntax ok; `guard_tests` 15/0; `dev_build` + `strict_c` `-Werror` ok; `git diff --check` clean. Hosted CI verification follows the release push.
- **Version hygiene:** bumped authored `cli_help.VERSION` and help banner, README/docs/Docker/skill/inspect version references, and re-recorded the 41 version-bearing golden CLI rows to `0.51.0`.

## Post-0.50.0 dogfooding (included in 0.51.0, Session 398)

- **Scope:** completed the AI-first compiler-services dogfooding pass across 33 Milk Tea packages in 20 sibling checkouts; no commit, tag, release, seed change or sibling-checkout edit by this session.
- **Fixes:** source fixes with regressions for `inspect` (library package resolution, bare user attributes, multiline ranges), build inputs (system headers), allocation explanations (synthesized-IR line attribution, foreign `c.<target>` classification), query references (receiver walking), `refactor move` (private member refusal, UTF-8 import scanning, moved-declaration alias shadowing), and tidy formatter UTF-8 byte/character width (examples and LSP files reformatted; reviewed golden format rows); refactor baseline refreshed (`duplicated_lines` 13041, `total_code` 229530).
- **Dogfood result:** 33/33 check/inspect/project/verify quick; 61 selected symbols across query/context/impact/explain; move/rename/repair apply verified on disposable copies; `@[no_heap]` proven on Boba `affine_transform_point` and correctly rejected on update-loop paths; honest remaining gaps documented in `docs/self-host-plan.md` Session 398.
- **Verification:** dev tests 38/0, bootstrap fixed point, `test/mt` 265/0, golden CLI 323/323 differ=0, golden diag/lint/format differ=0, format_lint 1101 clean, strict_c, services/inspect/docs smokes, strict/ratchet refactor guard, `git diff --check` clean.

## 0.50.0 release

- **Release:** version `0.50.0` (M7 behavioral contracts: `@[no_heap]` proof and `mtc explain contracts`). Tag `v0.50.0` / GitHub release published after this commit is pushed.
- **Artifact:** `dist/mtc-0.50.0-linux-x86_64.tar.gz` (14,822,909 bytes, SHA-256 `b75ca8cd0e13d479b253e676eb18cee1d67bec4786dcc97439816b7fef6a1633`, `mtc 0.50.0`, linux x86_64); clean-path release smoke, deterministic repackage (identical SHA-256), Ubuntu 24.04 and Arch container smokes, and local install to `~/.local/opt/mtc/0.50.0` passed.
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` (11,031,896 bytes, SHA-256 `dfcd3f05334f162e9a90b8815cada29bbc2ec4de85fc685d948f14c6ccb822ac`).
- **Contents:** ships the approved M7 behavioral-contracts design (`docs/behavioral-contracts-design.md`, Option A): `@[no_heap]` semantic validation/reflection/inspect metadata, a shared allocation-effect classifier backed by an audited runtime/support helper table covering sync, thread, fs, process, TLS, crypto, zlib, durable-fs, terminal, parallel/spawn and Clay (including error-path and conservative OpenSSL paths), fail-closed lowered-IR proof with deterministic bounded diagnostics and enforcement across `mtc check|build|run|test|lower|emit-c`, and read-only `mtc explain contracts` (`mtc.explain.v1`) JSON/human evidence. Includes `contract_test.mt` (11 tests), 16 conformance cases (103/103), 8 new golden CLI cases (323/323), expanded `services_smoke`, and docs updates; reviewed ratchet baseline refresh (`total_code` 226379→228837).
- **Verification (0.50.0 seed/stage2):** full `tools/bootstrap.sh` fixed point (`stage2.c == stage3.c`, 38 test file(s), 0 failed); `test/mt` 265/0; conformance 103/103; LSP conformance 40/40; strict-types 0; refactor guard ok; golden CLI 323/323 differ=0; golden diag/lint/format differ=0; docs_smoke self=ok; services_smoke OK; inspect smoke OK; imported bindings 29/0; reflection review 0/26; split_build full; watch_smoke 100 rebuilds OK; format_lint 1101 files clean; tools_check/guard_tests 15/0; `git diff --check` clean. Hosted CI verification follows the release push.
- **Version hygiene:** bumped authored `cli_help.VERSION` and help banner, README/docs/Docker/skill/inspect version references, and re-recorded the 40 version-bearing golden CLI rows to `0.50.0`.

## 0.49.0 release

- **Release:** version `0.49.0` (M6 compiler explanations and M5.3–M5.5 multi-file semantic refactoring). Tag `v0.49.0` / GitHub release published after this commit is pushed.
- **Artifact:** `dist/mtc-0.49.0-linux-x86_64.tar.gz` (14,749,631 bytes, SHA-256 `df861d063194af2c698d097cae2dc30ccea947ae25ff1cabcaa2068549921160`, `mtc 0.49.0`, linux x86_64); clean-path release smoke, deterministic repackage (identical SHA-256), Ubuntu 24.04 and Arch container smokes, and local install to `~/.local/opt/mtc/0.49.0` passed.
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` (10,903,616 bytes, SHA-256 `0a2b739aa361e779db7d61cf3251b1d70e126133b0225b8021a53f5d0be1d6d4`).
- **Contents:** ships M6 `mtc explain allocations|ownership|dispatch|lowering` (`mtc.explain.v1`, contract `docs/compiler-services.md` §8) and M5.3–M5.5 `mtc refactor move` / `mtc refactor change-signature` on the shared multi-file transaction layer (`mtc.refactor.v1`, contract §9), with native tests (`explain_test.mt`, `refactor_test.mt`), 315 golden CLI cases, service docs, and a reviewed ratchet baseline refresh. Includes Boba/Workshop explanation dogfood fixes for async-`__resume` and primitive/`str` extension-method linkage. M6 persistent service remains intentionally deferred; M7 behavioral contracts was not started pending a separate language design review and approval.
- **Version hygiene:** bumped authored `cli_help.VERSION` and help banner, README/docs/Docker/skill/inspect version references, and re-recorded the version-bearing golden CLI rows to `0.49.0`.

## 0.48.1 release

- **Release:** version `0.48.1` (M5.3A.3 binding-query/flow cubic fixes on top of merged M5.2 local rename origins and M5.3A shared read-only local binding discovery). Tag `v0.48.1` at `8c545b74`.
- **Artifact:** `dist/mtc-0.48.1-linux-x86_64.tar.gz` (14,602,627 bytes, SHA-256 `e4f2581da0c9ad6d2b5a658676b04ad4931541f9143c29fdb701cbb5ef7d1b39`, linux x86_64).
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` (10,520,104 bytes, SHA-256 `e1d870413766e5e40a16bdb2d40e901f9ef8965b01784d2209d35bb13358ca49`).
- **Contents:** ships the M5.3A shared local-binding discovery proof and M5.3A.3 cubic-path/flow fixes (`d7d5f104`, `8c545b74`) together with the M5.2 local rename origins work (`2678c115`) merged after `0.48.0`; `mtc query` remains unchanged as the public surface and binding query remains internal. Session evidence and qualification records are in `docs/self-host-plan.md` sessions 389+.
- **Post-release follow-up (shipped in 0.49.0):** M6 compiler explanations (`mtc explain allocations|ownership|dispatch|lowering`, schema `mtc.explain.v1`, contract in `docs/compiler-services.md` §8) were added on `main` after the `v0.48.1` tag and are not part of that release artifact. Dogfooded against Boba Engine runtime and the Workshop game; fixed missed async-`__resume` and primitive/`str` extension-method IR matching with native regressions. M5.3/M5.4/M5.5 multi-file refactoring (`mtc refactor move` and `mtc refactor change-signature`, schema `mtc.refactor.v1`, contract in `docs/compiler-services.md` §9) was also added after the tag; both shipped in `0.49.0`.

## 0.48.0 release

- **Release:** version `0.48.0` (M5.1 semantic rename). Tag `v0.48.0` / GitHub release to be published after this commit is pushed.
- **Artifact:** `dist/mtc-0.48.0-linux-x86_64.tar.gz` (14,535,881 bytes, SHA-256 `c490e0e66857e23586c5a0c65eaa5fec7f989354b3a161277cf0b0a2f5d11576`, `mtc 0.48.0`, linux x86_64); clean-path release smoke passed (`tools/release.sh --version 0.48.0 --refresh-seed --out dist`).
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` (10,434,176 bytes, SHA-256 `9cfa81ace6d032981c3214799e517641ed86aec9728f492585ce98b6b5076ed9`).
- **Contents:** merged M5.1 semantic rename (`mtc rename` single-file local rename + LSP `textDocument/rename`/`prepareRename` over the shared in-memory service, identity/capture/refusal guards, B7 closeout fixes) into `main` (approved tip `529c3885...` fast-forwarded; implementation SHA `86c0715f...`). Post-merge CI fixes: formatted M5.1 rename source/tool files for `format_lint`, added `libxss-dev` to CI setup for vendored SDL3 XSCRNSAVER dependency.
- **Verification:** release build+package+smoke passed (this session); strict refactor guard `ok` on the release tree; CI fix pushed (`f62575e2`) with CI re-run in progress.

## 0.47.0 release

- **Release:** version `0.47.0`, tag `v0.47.0`, pushed to `origin` and published as a GitHub release with `mtc-0.47.0-linux-x86_64.tar.gz` and its `.sha256` sidecar.
- **Artifact:** `dist/mtc-0.47.0-linux-x86_64.tar.gz` (14,345,044 bytes, SHA-256 `a0d689a192aac9dbeb0ed84116008cc304aa5d52da3c56ef52d9a052a6720a76`, `mtc 0.47.0`, linux x86_64); clean-path release smoke and local install to `~/.local/opt/mtc/0.47.0` passed.
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` (10,131,816 bytes, SHA-256 `55d39d75cea94ff378abfe2e57b8afa1a9b9507aa4f9673230ce65489298c271`).
- **Contents:** merged the vendored Clay layout library, `std.clay`, raylib/SDL3 renderers, examples and headless/visual gates; reflection target-identity and constructed-generic identity fixes; post-0.46 LSP leak and query-retry fixes; release hygiene commit `7f1ed26a` (canonical formatting, reviewed Clay CLI golden output, narrow lint suppressions/oracle exclusions, and reviewed strict ratchet baseline refresh).
- **Verification:** format/lint 1064 clean; golden CLI 300/0; `refactor_guard --check --strict --ratchet` ok; compiler tests 33/0; reflection aggregate 114 checks (round 8 runner 26/26); bootstrap fixed point `stage2.c == stage3.c` and self-host suite 33/0; `test/mt` 265/0; examples 325/0; strict C rc=0; release smoke ok.
- **Ratchet note:** baseline moved to duplicated_lines 11541 / total_code 207885 after the reviewed Clay/reflection growth; no layering, alias, dead-export, naming, marker, golden, format, or lint failure remains.

## 0.46.0 release record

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
- The golden CLI snapshot needs an unrelated Clay/tool-list refresh from the
  base `main` commits; it was not re-recorded in this reflection change.

## Fourth independent review rework (round 4)

- **Review archive:** `/home/teefan/Downloads/Milk-Tea-Reflection-Review-8ac0eb3b.zip`
  (`AGENT-PROMPT.md`, `observed.txt`, `run.sh`, 12 cases).
- **Reviewed commit:** `8ac0eb3b2192822795c9bf4ee44d777d1e2cbae9` on
  `fix/reflection-target-identity`.
- **Implementation commit:** `02f9c61fdb67d61a741c4b66e2a0fadeec34ea4f`
  (parent `8ac0eb3b`), pushed to `origin/fix/reflection-target-identity`;
  not merged, tagged, or released.
- **Merge base with `main`:** `3977a74b5f66afe6b8251103f8858cbdaba91dbe`.

### Reproduction before implementation

```sh
KIT=/tmp/review4/round4
bash "$KIT/run.sh" tmp/mtc-dev
# 9 / 12 checks failed
```

The failing programs were `outer`, `local`, `name_scope`, `true_scope`,
`cast`, `and`, `or`, `or_first`, and `mixed`; `name`, `chain`, and
`known_first` already passed.

### Architectural repairs

1. **Folded branches retain lexical blocks.**
   A selected constant-true branch and the final `else` body are now lowered
   once with the normal `lower_block` helper and emitted as a single
   `ir.Stmt.stmt_block`, matching inline-for iterations. This preserves C
   brace scope, ordinary local shadowing, defer/cleanup flushing, flow
   refinements, and source locations. Empty blocks are omitted only when
   `lower_block` produced no statements. No colliding variable is renamed.
   Residual runtime chains still use `control_flow.lower_if_chain_at`, whose
   IR `if`/`else` arms already carry scoped lowered blocks.

2. **Explicit numeric casts are not discarded.**
   `inline_for_eval_const` no longer returns the operand of a prefix cast
   unchanged. It recursively evaluates the reflection-aware operand, resolves
   the target primitive, and applies the existing width/signedness conversion
   via `lowering.wrap_int_value`; bool/integer conversions are handled in the
   same typed path. If the target or operand cannot be folded, evaluation
   declines and ordinary lowering preserves the actual residual cast. This
   makes `ubyte<-257` wrap to the same value as the explicit `ubyte<-1`
   comparison inside and outside an inline-for body.

3. **Mixed compile-time/runtime conditions are partially evaluated.**
   `simplify_inline_condition` replaces fully known condition leaves with
   bool literals and reconstructs residual boolean AST without mutating the
   shared source AST. Left short-circuit rules are preserved:
   `false AND x` and `true OR x` fold without evaluating `x`; `true AND x`
   and `false OR x` retain `x`. When the left side is runtime-unknown,
   right-known `x AND false` and `x OR true` keep a residual binary so `x` is
   evaluated exactly once with normal short-circuit, hoisted setup, cleanup,
   and flow-refinement handling; `x AND true` becomes `x`, and `x OR false`
   becomes `x`. The remaining branch conditions are copied into an owned
   `ast.IfBranch` vector and handed to `lower_if_chain_at` from the residual
   index, recursively covering `else if` and `else` arms. Compile-time-only
   `field.type` leaves are bool literals before runtime lowering, so no type
   handle is materialized.

4. **Permanent coverage and gates.**
   The supplied 12 cases are committed under
   `test/reflection_review/round4/`, plus `else_shadow`, `nested_scope`,
   `defer_order`, and `effect_short_circuit`. The round runner now reports
   `0 / 16 checks failed`; `test/reflection_review/run_all.sh` includes round
   4, and `tools/gates.sh` labels and plans the hard `reflection_review` gate
   for lowering/codegen and test changes.

### Verification on the final tree

```sh
# All permanent reflection rounds, dev compiler
test/reflection_review/run_all.sh tmp/mtc-dev
# round 1: 0 / 11 checks failed
# round 2: 0 failures; negative selector check PASS
# round 3: 0 / 8 output failures; 0 / 2 ambiguity policy failures
# round 4: 0 / 16 checks failed

# Compiler self-host suite
tmp/mtc-dev test projects/mtc -I . --timeout 120
# 33 test file(s), 0 failed

# Bootstrap fixed point
tools/bootstrap.sh
# exit 0; stage1/stage2/stage3 artifacts emitted; self-host suite 33/0
cmp build/stage2.c build/stage3.c
# identical
sha256sum build/stage2/mtc build/stage3/mtc
# a16e66657a98f68ae84cf3a0cfba2ac19881aecfb5bfbb9d2c5201d29b89a480  both binaries

# Language suite and full reflection gate with stage2
build/stage2/mtc test test/mt -I . --jobs 4
# 265 test file(s), 0 failed
test/reflection_review/run_all.sh build/stage2/mtc
# round 4: 0 / 16 checks failed; all earlier rounds and negatives pass

# Structural guard
tools/mtc-tools refactor_guard --check
# refactor_guard: ok

# Recorded oracles
tools/mtc-tools golden_diag check std examples --expect tools/golden/diag.json -q
# files=415 changed=111 unrecorded=38 differ=0
tools/mtc-tools golden_lint --expect tools/golden/lint.json -q
# files=519 changed=211 unrecorded=84 differ=0
tools/mtc-tools golden_format all -j 4 --expect tools/golden/format.json -q
# modes=3 files=727 changed=233 unrecorded=253 differ=0
```

### Golden CLI merge-base check

At `8ac0eb3b`, `tools/mtc-tools golden_cli --expect tools/golden/cli.json -q`
reports `cases=300 golden=300 differ=3` for:

- `std-list-json.stdout`
- `std-list.stdout`
- `toolchain-doctor.stdout`

To establish that these are not caused by the reflection branch, I created an
isolated worktree at the unchanged merge base:

```sh
git worktree add --detach /tmp/mt-mb-3977 3977a74b5f66afe6b8251103f8858cbdaba91dbe
ln -s /home/teefan/Projects/MilkTea/MTLang/third_party /tmp/mt-mb-3977/third_party
cd /tmp/mt-mb-3977
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev
tools/mtc-tools golden_cli --expect tools/golden/cli.json --self tmp/mtc-dev -q
# exit=1; cases=300 golden=300 differ=3
# same three diff names: std-list-json.stdout, std-list.stdout,
# toolchain-doctor.stdout
```

The merge-base replay log was `/tmp/mb-golden-cli.log`; the temporary worktree
was removed afterward (`git worktree remove --force /tmp/mt-mb-3977`). The
Clay doctor/list entries therefore reproduce on unchanged `main` base
`3977a74b`; no CLI oracle was re-recorded.

### Remaining limitations

- Whole-repo `tools/format_lint.sh` is not clean at this commit: it reports
  already-tracked stale files outside this round's diff, including Clay
  std/examples and earlier reflection fixtures. The files changed or added
  here pass `build/stage2/mtc format --check` (`all 17 file(s) already
  formatted`); I did not mass-format unrelated files.
- The golden CLI snapshot still needs an unrelated base-`main` refresh for
  the merged Clay/tool-list output; the merge-base replay proves the three
  diffs pre-exist this reflection work.
- Selector diagnostics remain use-site/call-span located rather than
  exact-identifier sub-span located.

## Fifth independent review rework (round 5)

- **Review archive:** `/home/teefan/Downloads/Milk-Tea-Reflection-Review-86293c34.zip`
  (`AGENT-PROMPT.md`, `results.txt`, `previous.txt`, `run.sh`, 12 cases).
- **Reviewed base:** `86293c34` on `fix/reflection-target-identity`.
- **Implementation commit:** `f37801ecb437ddf96d421d5ebab3dcded377e501`,
  pushed to `origin/fix/reflection-target-identity` for independent review.
  The branch was not merged, tagged, or released.

### Reproduction before implementation

```sh
KIT=/tmp/review5/round5
bash "$KIT/run.sh" tmp/mtc-dev
# 7 / 12 checks failed
```

The failing cases were `dead`, `tail`, `rhs`, `wrapped`, `by_name`,
`by_doc`, and `tick_dead`. `control`, `lhs`, `effect`, `skip`, and `negate`
already passed. The failures were lowering errors from dead attribute-read
bodies and compile-time-only `field.type` nested inside an ordinary call
argument.

### Architectural repairs

1. **Conditional-chain specialization.**
   `lower_inline_for_if_fold` no longer hands the remaining source chain to
   ordinary lowering with only simplified conditions. Each predicate is
   classified as pure known, runtime-unknown, effectful-known-false, or
   effectful-known-true:
   - a pure false arm is skipped and its dead source body is not lowered;
   - a pure true arm supplies its scoped body as the final continuation and
     later arms/else are not lowered;
   - an effectful false residual such as `x AND false` keeps the runtime
     condition so `x` and its short-circuit effects evaluate once, while the
     impossible then-body is replaced by an empty block;
   - an effectful true residual such as `x OR true` keeps the reachable then
     body and replaces the impossible false continuation with an empty block;
   - unknown runtime arms retain normal `lower_if_chain_at` lowering, including
     setup, cleanup, defer ordering, lexical blocks, flow refinements, and the
     recursively specialized false continuation.

2. **Reflection predicates and nested runtime expressions.**
   Direct `has_attribute(target, selector)` calls now fold through the shared
   `comptime_has_attribute` resolver in `inline_for_eval_const`; resolver
   absence is not converted into a default result. A reachable invalid
   `attribute_arg` read still fails lowering. `field.name`, `field.type`,
   equality, negation, `and`, and `or` use the same predicate path. Ordinary
   call arguments are recursively rewritten by `simplify_inline_call`, and
   bool local initializers under an inline-for body use the same expression
   simplifier before normal typed lowering. This fixes `accept(f.type == int)`
   without an `accept`-specific case, a full AST rescan, or materializing a
   runtime type value.

3. **Permanent coverage.**
   The supplied 12 cases are committed under
   `test/reflection_review/round5/cases/`, plus `local_init` and
   `nested_call` controls and `negative/missing_doc.mt`. The round runner
   reports `0 / 14 checks failed`; `check-negative.sh` requires the reachable
   unannotated `Pair.h` read to fail with `cannot fold attribute_arg` and a
   located diagnostic. `run_all.sh` and the `tools/gates.sh` reflection label
   now include round 5.

### Verification on the final formatted tree

```sh
# Fresh no-cache compiler build
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev

# Supplied fifth kit after the fix
bash /tmp/review5/round5/run.sh tmp/mtc-dev
# 0 / 12 checks failed

# All permanent reflection rounds, dev and stage2 compilers
test/reflection_review/run_all.sh tmp/mtc-dev
test/reflection_review/run_all.sh build/stage2/mtc
# round 1: 0 / 11; round 2: 0 failures + negative PASS;
# round 3: 0 / 8 output failures + 2 ambiguity policy failures;
# round 4: 0 / 16; round 5: 0 / 14 + missing_doc negative PASS

# Compiler self-host suite
tmp/mtc-dev test projects/mtc -I . --timeout 120
# 33 test file(s), 0 failed

# Bootstrap fixed point and language suite
tools/bootstrap.sh
# rc=0; stage1/stage2/stage3 artifacts emitted; 33 test file(s), 0 failed
cmp build/stage2.c build/stage3.c
cmp build/stage2/mtc build/stage3/mtc
sha256sum build/stage2.c build/stage3.c
# 83e2c173c4e2604aa9957bc249366215e8f75ae7791b480ec9ef1555cb38f9b9 both C files
sha256sum build/stage2/mtc build/stage3/mtc
# 0a2a6d5d7611e4facf97e3a265d0ea3a261d53f853f5d9d797934aac68e1ddea both binaries
build/stage2/mtc test test/mt -I .
# 265 test file(s), 0 failed

# Later repository gates reached by id after the unrelated ratchet stop
tools/gates.sh --only tools_check,guard_tests --run
# rc=0; tools syntax ok; refactor_guard tests: 15 runs, 0 failures
tools/gates.sh --only strict_c --run
# rc=0; strict-c compiler self-build under -Werror ok
```

The 17 `.mt` files changed or added by this round were formatted with
`build/stage2/mtc format --write`; the targeted `format --check` rerun reports
all 17 already formatted. No unrelated Clay or older reflection files were
mass-formatted.

### Strict ratchet baseline mismatch

`tools/gates.sh --run` selected `codegen tests tools`. It passed
`dev_build` (`rc=0`) and `dev_tests` (`33/0`), then stopped at the hard
`refactor_guard` gate:

```text
tools/mtc-tools refactor_guard --check --strict --ratchet
# refactor_guard: FAIL (2)
#   ratchet: duplicated lines 11541 > baseline 11471
#   ratchet: total code lines 207817 > baseline 206505 + 0
```

The non-strict invariant remains green:

```text
tools/mtc-tools refactor_guard --check
# refactor_guard: ok
```

To check whether this was caused by round 5, I ran the strict guard in a clean
detached worktree at the pushed parent `86293c34`:

```sh
git worktree add --detach /tmp/mtl-head-86293c34 86293c34
(cd /tmp/mtl-head-86293c34 && \
  /home/teefan/Projects/MilkTea/MTLang/tools/mtc-tools \
  refactor_guard --check --strict --ratchet)
# refactor_guard: FAIL (2)
#   duplicated lines 11541 > baseline 11471
#   total code lines 207577 > baseline 206505 + 0
git worktree remove --force /tmp/mtl-head-86293c34
```

Thus the duplication count was already identical at `86293c34`, and total code
was already `1072` lines over the December 23 baseline (`e9fe0d24`, before the
reflection rounds and Clay merge). Round 5 adds `240` counted code lines but no
new duplication against that already-stale strict baseline. I did not run
`refactor_guard --write-baseline` or re-record any golden oracle; a reviewed
repo-wide ratchet baseline refresh should be a separate snapshot change. The
round-4 merge-base evidence for the three unrelated `golden_cli` differences
(`std-list`, `std-list-json`, `toolchain-doctor`) at unchanged base
`3977a74b` remains valid; this round does not touch CLI output.

### Remaining limitations

- The strict ratchet baseline needs a separate reviewed refresh; it was not
  silently updated in this reflection fix.
- Whole-repository formatting/lint still has pre-existing unrelated stale
  files; only this round's changed files were formatted.
- Attribute selector diagnostics remain use-site/call-span located rather
  than exact-identifier sub-span located.
- The branch is pushed for independent review only; it was not merged, tagged,
  or released.

## Sixth independent review rework (round 6)

- **Review archive:** `/home/teefan/Downloads/Milk-Tea-Reflection-Review-2bcc6f30.zip`
  (`AGENT-PROMPT.md`, `current.txt`, `previous.txt`, `run.sh`, 12 cases).
- **Reviewed parent:** `2bcc6f30` on `fix/reflection-target-identity`.
- **Actual main merge base:** `3977a74b5f66afe6b8251103f8858cbdaba91dbe`.
- **Implementation commit:** `b4c739e5`; this docs follow-up records the
  verification evidence. The branch is pushed for independent review only; it
  was not merged, tagged, or released.

### Reproduction and target behavior

The archived `current.txt` for `2bcc6f30` records `8 / 12 checks failed`:

- `init`, `control`, `not`, and `effects` already passed.
- `assign`, `call`, `compare`, `reverse`, `unequal`, `compare_call`,
  `compare_local`, and `return` failed with
  `lowering: field.type is compile-time only`.

`previous.txt` at `86293c34` shows that `compare`, `reverse`, and `unequal`
previously passed while `init`, `control`, and `effects` failed. Round 6
restores the three comparison/operand-order regressions without losing the
round-5 improvements to initializers, effectful short-circuit pruning, or
missing-attribute diagnostics.

After the implementation, the supplied kit reports:

```sh
bash /tmp/review6/round6/run.sh tmp/mtc-dev
# 0 / 12 checks failed
```

### Shared expression-boundary evaluation

The fix is not another location-specific AST rewrite. `inline.mt` now exposes
`inline_for_try_lower_pure_bool`, and `lower_expr` calls it at the common
expression-lowering boundary only while `ctx.reflection_depth > 0`.

- It reuses `inline_for_eval_bool`, the same side-effect-free lexical binding,
  substitution, type, equality, `has_attribute`, logical, and negation
  evaluator used by inline-for branch selection.
- A proven compile-time bool is emitted as an IR boolean literal with the
  normal `ctx.bool_ty`; the original AST expression remains the source of the
  result. There is no fabricated runtime `field.type`, default `false`,
  textual substitution, or evaluator-to-lowering cycle.
- Unknown or runtime-dependent expressions return no folded IR and continue
  through ordinary typed lowering, preserving evaluation order, conversions,
  diagnostics, cleanup, and short-circuit behavior. Runtime children are
  lowered by the normal recursive descent; each enclosing expression is tried
  once, and nested static comparisons are folded when ordinary lowering
  reaches them.
- Reachability and required effects remain with the inline-if specializer.
  `classify_inline_pred`, `classify_inline_logical`, and
  `lower_inline_for_if_fold` still decide which arms are unreachable, which
  residual runtime conditions/effects must execute, and how `else if`/`else`
  continuations are lowered through `lower_if_chain_at`.

The superseded expression-location rewrites were removed:

- `simplify_inline_expr`
- `simplify_inline_call`
- `simplify_inline_local_stmt`
- the local-statement pre-rewrite hook in `lower_local_stmt`

The call arm of `classify_inline_pred` now leaves the original call expression
as its unknown residual; ordinary call-argument lowering reaches the shared
fold hook. This covers assignments, returns, standalone call arguments, local
initialisers, nested calls/comparisons, and either comparison operand order.

### Permanent round-6 coverage

The supplied 12 cases are committed under
`test/reflection_review/round6/cases/`. Two general controls and one negative
runner were added:

- `cases/typed_init.mt`: explicit `let expected: bool = f.type == int`, plus
  the existing inferred `init` and assigned-local `assign` controls.
- `cases/flag_getter.mt`: an effectful `get_flag(value)` used in the outer
  comparison for both `true` and `false` flags. Expected output is
  `flag,A,flag,B,flag,B,flag,A`, proving one getter evaluation per
  field/flag combination and normal comparison/branch lowering.
- `negative/raw_type.mt` plus `check-negative.sh`: a reachable raw
  `let handle = f.type` value position must fail with
  `field.type is compile-time only`, a source location, and a non-timeout
  exit status.

`test/reflection_review/round6/run.sh` reports `0 / 14 checks failed`;
`run_all.sh` includes round 6 and its negative runner, and
`tools/gates.sh` now labels the reflection gate as rounds 2-6. The full
permanent gate remains green on both `tmp/mtc-dev` and `build/stage2/mtc`,
including rounds 2-5, their negatives, round 4's 16 checks, round 5's 14
checks, and round 6's 14 checks plus raw-type negative.

### Verification on the final tree

```sh
# Fresh no-cache dev compiler
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev

# Supplied sixth kit and full permanent reflection gate
bash /tmp/review6/round6/run.sh tmp/mtc-dev
# 0 / 12 checks failed
bash test/reflection_review/run_all.sh tmp/mtc-dev
# rc=0; all rounds and negative runners pass

# Compiler self-host suite
tmp/mtc-dev test projects/mtc -I . --timeout 120
# 33 test file(s), 0 failed

# Bootstrap fixed point
tools/bootstrap.sh
# rc=0; stage1/stage2/stage3 artifacts emitted; self-host suite 33/0
sha256sum build/stage2.c build/stage3.c
# 1edff6cb23181918892a03b4167e54e3a94d08b556d1ace4a81a1f5a0b1ab1cb  both C files
sha256sum build/stage2/mtc build/stage3/mtc
# c61a7b4631ef9703e1ab653d5e1abb043e9a13d209cd8b9850a8dc68d906bc18  both binaries

# Language suite and reflection replay with stage2
build/stage2/mtc test test/mt -I .
# 265 test file(s), 0 failed
bash test/reflection_review/run_all.sh build/stage2/mtc
# rc=0; round 6 0 / 14 + raw-type negative PASS; all earlier rounds pass

# Codegen/repository gates
JOBS=4 tools/gates.sh --only strict_c,reflection_review,split_build,watch_smoke,examples --run
# rc=0
# strict_c: compiler self-build under -Werror ok
# reflection_review: rc=0
# split_build: ok (full)
# watch_smoke: initial + leaf + core + no-op + 100 rebuilds OK
# examples: ok=325 failed=0

tools/gates.sh --only tools_check,guard_tests --run
# rc=0; tools syntax ok; refactor_guard tests: 15 runs, 0 failures

# Recorded oracles against stage2
tools/mtc-tools golden_diag check std examples --expect tools/golden/diag.json -q
# files=415 changed=111 unrecorded=38 differ=0
tools/mtc-tools golden_lint --expect tools/golden/lint.json -q
# files=519 changed=211 unrecorded=84 differ=0
tools/mtc-tools golden_format all -j 4 --expect tools/golden/format.json -q
# modes=3 files=727 changed=233 unrecorded=283 differ=0
tools/mtc-tools golden_cli --expect tools/golden/cli.json -q
# cases=300 golden=300 differ=3
```

The three CLI oracle differences are the same pre-existing base-`main`
`std-list`, `std-list-json`, and `toolchain-doctor` Clay/list/doctor outputs
documented in the round-4 merge-base replay at unchanged `3977a74b`. No CLI
oracle was re-recorded.

Running the whole oracle wrapper under an outer `ulimit -v 20000000` produced
two extra `test-sanitize.rc` / `test-sanitize.stdout` differences because ASan
could not reserve its large shadow region under `RLIMIT_AS`. Re-running the
standard `golden_cli` gate with a timeout but without that outer virtual-memory
cap returned to `differ=3`; the sanitizer cases then matched. The extra pair
was therefore an ASan/resource-cap harness conflict, not a compiler or oracle
regression.

### Strict ratchet at merge base, parent, and final tree

The same current guard binary and baseline were used for all three roots:

- tool: `build/tools/mtc-tools`, sha256
  `f5e416606ea41dd46c437078a022a63c6a48b82718f1e4c47e9529d7ee0628a1`
- baseline: `tools/refactor_baseline.json`, sha256
  `4f47b8fa0773c84b7624af4948271d724f4cf5a8314c50a2cfe376202829fd1e`
- baseline thresholds: total code `206505`, duplicated lines `11471`

| root | total code | duplicated lines | code vs baseline | dup vs baseline | code vs merge base |
| --- | ---: | ---: | ---: | ---: | ---: |
| merge base `3977a74b` | 206838 | 11494 | +333 | +23 | 0 |
| parent `2bcc6f30` | 207817 | 11541 | +1312 | +70 | +979 |
| final code tree `b4c739e5` | 207776 | 11541 | +1271 | +70 | +938 |

Each strict command was:

```sh
tools/mtc-tools refactor_guard \
  --root <root> \
  --baseline /home/teefan/Projects/MilkTea/MTLang/tools/refactor_baseline.json \
  --check --strict --ratchet
```

All three report the same two ratchet failures, so the strict baseline was
already red at the actual branch merge base:

```text
refactor_guard: FAIL (2)
  ratchet: duplicated lines 11494 > baseline 11471
  ratchet: total code lines 206838 > baseline 206505 + 0
```

At parent `2bcc6f30` the counts are `207817` / `11541`; the reflection branch
had added `979` code lines and `47` duplicated lines over the already-drifty
merge base. Round 6 reduces counted compiler code by `41` lines versus parent
and adds no duplication: final counts are `207776` / `11541`. The non-strict
invariant remains green:

```sh
tools/mtc-tools refactor_guard --check
# refactor_guard: ok
```

The baseline was not updated or re-recorded. A reviewed repository-wide
ratchet refresh remains a separate snapshot change.

### Formatting and unrelated hygiene debt

The 18 `.mt` files changed or added by round 6 pass:

```sh
build/stage2/mtc format --check \
  projects/mtc/src/mtc/lowering/expressions.mt \
  projects/mtc/src/mtc/lowering/inline.mt \
  projects/mtc/src/mtc/lowering/statements.mt \
  test/reflection_review/round6/cases/*.mt \
  test/reflection_review/round6/negative/*.mt
# all 18 file(s) already formatted
```

`tools/gates.sh --only format_lint --run` remains red on pre-existing stale
paths outside this round, including Clay examples/std, parser/semantic
sources, older reflection probes, and round2/round3 review fixtures. The log
contains no round6 path and none of the three changed lowering sources. I did
not mass-format unrelated files or weaken the hygiene gate.

No reflection diagnostic or regression assertion was weakened: the reachable
missing-attribute negative from round 5 and the raw type-handle negative from
round 6 both still fail with located lowering diagnostics. The branch is
pushed for independent review only; it was not merged, tagged, or released.

## Round 7 — lexical value identity and imported qualified types

Review archive:
`/home/teefan/Downloads/Milk-Tea-Reflection-Review-d670b051.zip`, extracted to
`/tmp/review7/round7`. The independent review of `d670b051` (implementation
`b4c739e5`) reported 75 permanent reflection checks and 16 targeted files
passing, plus six silent miscompilations and one imported-type lowering
failure. A fresh reproduction before the fix matched `current.txt`:

```text
9 / 11 positive checks failed
reserved built-in negative PASS
```

The failing positive cases were `collision`, `lowercase`, `reverse`, `branch`,
`local`, `param`, `effects`, `or`, and `modules/main`; `control`, `positive`,
and the reserved negative were already green.

### Root cause and shared-boundary fix

`inline_for_eval_const` resolved a bare identifier through
`comptime_identifier_type` by spelling before checking whether that spelling
was an ordinary local or parameter. A runtime value named `Marker` or
`marker` therefore became `cv_type(Marker)`, compared unequal to `7`, and the
shared expression hook folded the wrong branch. For `!=`, the same false
equality produced the wrong true result; in `and`/`or` predicates the fold
also removed required `tick()` evaluation. Imported `m.Item` field types were
not resolved by the inline member evaluator, so `f.type == m.Item` did not fold
and ordinary member lowering reached the compile-time-only `field.type`
diagnostic.

The fix stays at the common expression/inline-evaluation boundary:

- `comptime_identifier_type` now receives the source expression node. It first
  prefers the analyzer's resolved identifier binding and binding type. A
  non-`type` binding is an ordinary runtime value and declines type resolution;
  `ty_type_meta` remains a genuine type/type-alias value.
- It then resolves the nearest lexical binding with
  `type_helpers.find_local_binding`. An ordinary local/parameter or reflection
  binder shadows a same-named type in value position; absent binding
  information falls back to module value types, where non-type-meta values
  also block type-name fallback. Generic substitutions, primitives, type
  aliases, and real type declarations still resolve.
- `comptime_type_expr` is shared with qualified member expressions. It refuses
  a qualified type whose first segment is shadowed by a local/reflection
  binding and otherwise resolves `m.Item` through the normal
  `lowering.resolve_type_ref` path, preserving canonical module identity and
  import qualifiers. The inline member evaluator tries this only after
  reflection field/member substitution.
- Equality folding now requires matching constant-value kinds through
  `const_values_comparable`. Unknown, runtime-dependent, unresolved, or
  cross-kind operands decline folding and continue through ordinary typed
  lowering, preserving short-circuit evaluation, exactly-once effects,
  cleanup, and diagnostics. No statement-specific AST rewrite, casing rule,
  shadow rejection, or manual effect insertion was added.

### Permanent round-7 coverage

The supplied suite is committed under `test/reflection_review/round7/`:

- 10 positive cases in `cases/`, including local/parameter/type collisions,
  both operand orders, branch/local initializers, effectful `and`/`or`, the
  lowercase same-name control, and the direct `f.type == int` argument.
- `modules/main.mt` and `modules/model.mt` for imported `m.Item` comparison.
- `negative/reserved.mt` plus `check-negative.sh` for the reserved built-in
  type-name value binding diagnostic.
- `modules/other.mt` and `modules/identity.mt` add the requested unrelated
  same-name imported type. `Pair` contains `m.Item`, `o.Item`, and `int`
  fields; the expected output is `m`, `o`, `int`, proving `m.Item` and
  `o.Item` retain distinct canonical identities.

`test/reflection_review/round7/run.sh` reports `0 / 12 positive checks failed`;
`check-negative.sh` passes. `run_all.sh`, the README, and the gate label now
include round 7. The imported fixtures were formatted with the stage2
formatter; the three changed compiler sources were already formatted.

### Verification

```sh
# Supplied seventh kit after the fix
bash /tmp/review7/round7/run.sh tmp/mtc-dev
# 0 / 11 positive checks failed
# reserved built-in negative PASS

# Permanent round 7 and all reflection rounds
bash test/reflection_review/round7/run.sh tmp/mtc-dev
# 0 / 12 positive checks failed
bash test/reflection_review/round7/check-negative.sh tmp/mtc-dev
# PASS: reserved built-in type names remain illegal value bindings.
bash test/reflection_review/run_all.sh tmp/mtc-dev
# rc=0; rounds 2-7 and all negative runners pass

# Compiler self-host suite
tmp/mtc-dev test projects/mtc -I . --timeout 120
# 33 test file(s), 0 failed

# Bootstrap fixed point
tools/bootstrap.sh
# rc=0; stage1/stage2/stage3 built; bootstrap self-host suite 33/0
sha256sum build/stage2.c build/stage3.c
# 7c7616eb0ac8e11d3c6d3fb54ab7a84891287b35cc34aa8178285b590826021d both C files
sha256sum build/stage2/mtc build/stage3/mtc
# b0177012ef4414a464bd2c0dd44cfef5f7056f1939ad40ab78bd3277cc7a91c2 both binaries

# Language suite and stage2 reflection gate
build/stage2/mtc test test/mt -I .
# 265 test file(s), 0 failed
tools/gates.sh --only reflection_review --run --quiet
# reflection_review rc=0
```

The remaining standard gate sweep used the same stage2/tree:

```text
reflection_review rc=0
strict_c         rc=0  strict-c: compiler self-build under -Werror ok
split_build      rc=0  split_build: ok (full)
watch_smoke      rc=0  initial + leaf + core + no-op + 100 rebuilds OK
examples         rc=0  examples ok=325 failed=0
format_lint      rc=1  42 stale files; no round7 or changed lowering path
golden_diag      differ=0
golden_lint      differ=0
golden_format    differ=0
golden_cli       differ=3
```

The `format_lint` failures are inherited stale formatting in Clay
examples/std/test files, `parser/declarations.mt`, `parser/statements.mt`,
`semantic/analyzer.mt`, older `test/mt/reflection_*` probes, and round2/round3
review fixtures. The log contains no `round7`, `comptime.mt`,
`const_eval.mt`, or `inline.mt` match. I did not mass-format unrelated files.
The three CLI oracle differences are the same pre-existing
`std-list.stdout`, `std-list-json.stdout`, and `toolchain-doctor.stdout`
Clay/list/doctor snapshot drift; no oracle was re-recorded.

### Strict ratchet deltas

The same current guard binary and baseline were used for the historical
roots and final working tree:

- tool: `build/tools/mtc-tools`, sha256
  `f5e416606ea41dd46c437078a022a63c6a48b82718f1e4c47e9529d7ee0628a1`
- baseline: `tools/refactor_baseline.json`, sha256
  `4f47b8fa0773c84b7624af4948271d724f4cf5a8314c50a2cfe376202829fd1e`
- baseline thresholds: total code `206505`, duplicated lines `11471`, large
  files `21`

| root | total code | duplicated lines | code vs baseline | dup vs baseline | code vs merge base |
| --- | ---: | ---: | ---: | ---: | ---: |
| merge base `3977a74b` | 206838 | 11494 | +333 | +23 | 0 |
| HEAD `d670b051` | 207776 | 11541 | +1271 | +70 | +938 |
| round-7 working tree | 207858 | 11541 | +1353 | +70 | +1020 |

The merge base already failed the strict ratchet with `+333` code and `+23`
duplication. The committed branch through `d670b051` added `+938` code and
`+47` duplication over that inherited drift. The round-7 working change adds
`+82` counted code lines and `+0` duplication versus `d670b051`; strict output
also reports one additional large-file threshold (`files >= 2000 code lines
22 > baseline 21`) that the merge-base and HEAD runs did not report. The
non-strict structural invariant remains green:

```sh
tools/mtc-tools refactor_guard --check
# refactor_guard: ok
```

The baseline was not updated, and no unrelated snapshot was rewritten. The
branch is pushed for independent review only; it was not merged, tagged, or
released.

## Round 8 — constructed generic type identity

Review archive:
`/home/teefan/Downloads/Milk-Tea-Reflection-Review-8e2474df.zip`, extracted to
`/tmp/review8/round8`. The archive accepted the round-7 lexical/value checks and
reported 88 permanent reflection checks plus 16 targeted repository files
passing, with eight remaining failures. `previous.txt` records 11/22 passing at
parent `d670b051`; `current.txt` records 14/22 at `8e2474df`.

### Reproduction and candidate audit

A fresh no-cache dev compiler reproduced the current result before patching:

```text
special_ne, special_reverse, special_when, specialized, vec_specialized,
ordinary, direct_inside, no_field: FAIL
8 / 22 checks failed
```

The six wrong-result cases selected the `other` branch instead of `int`;
`specialized` and `vec_specialized` also reached the compile-time-only
`field.type` lowering diagnostic. `git apply --check` succeeded, and after
applying `candidate.patch` the supplied kit reported `0 / 22 checks failed`.

The candidate is a two-hunk shared-boundary fix:

- `comptime_type_expr` returns `lowering.qualify_type(ctx, ty)`, putting
  resolved generic type expressions in the same canonical module/argument
  representation as reflected field types and generic substitutions.
- `inline_for_eval_const` recognizes `ast.Expr.expr_specialization` and resolves
  it through that same type-expression path. Generic function calls, runtime
  indexing, ordinary values, and unresolved/unknown expressions do not produce
  a type value and continue through normal lowering.

I audited the qualification side effects. `qualify_type` can ensure generic
struct/variant declarations and instance metadata, but this is the same
canonicalization already used for field handles and ordinary generic lowering;
concrete instance/name checks make repeated qualification idempotent. The new
specialization arm only runs after the existing local-binding, value-kind, and
known-type-name gates, so a generic function specialization such as
`check[T]` or a runtime index such as `values[0]` is not speculative
monomorphization. The round-7 lexical/shadowing and cross-kind comparison
rules remain unchanged.

### Permanent coverage and extraction

The supplied 22 positive cases are committed under
`test/reflection_review/round8/` (`values/`, `types/`, and the supplied
`model.mt`/`other.mt` dependencies). The prompt, patch, and review logs were not
copied into the repository.

Four permanent controls were added in `round8/extra/`:

- `nested_generic.mt` — `Wrap[Box[int]]` versus `Wrap[Box[ubyte]]`, including
  nested generic argument qualification.
- `generic_identity.mt` plus `gmodel.mt`/`gother.mt` — same-spelled generic
  `Box[int]` from two modules must retain distinct canonical identities.
- `runtime_index.mt` — array indexing in a reflection predicate remains runtime
  evaluation and short-circuiting.
- `generic_call.mt` — an explicit generic function call in a runtime predicate
  is not folded as a type specialization.

The supplied suite already covers same-constructor/different-argument
specialization, imported `vec.Vec[int]`, both operand orders, `==`/`!=`, and
`if`/`when`. The permanent runner now reports `0 / 26 checks failed`;
`run_all.sh` and the reflection README include round 8. The existing
unannotated-metadata, raw-type-handle, and reserved-name negatives remain in
place and pass.

To resolve the newly crossed large-file threshold, the compile-time type
resolution helpers moved from `comptime.mt` into a cohesive leaf module,
`projects/mtc/src/mtc/lowering/comptime_type_resolution.mt`. `inline.mt` and
`const_eval.mt` call that module directly; no expression-location-specific
fallback was added. `comptime.mt` dropped from 2336 to 2095 total lines, and the
strict guard no longer reports the large-file threshold. The non-strict
structural guard remains green.

### Verification

```sh
# Unpatched reproduction, then candidate
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev
bash /tmp/review8/round8/run.sh tmp/mtc-dev
# 8 / 22 checks failed
git apply --check /tmp/review8/round8/candidate.patch
git apply /tmp/review8/round8/candidate.patch
bash /tmp/review8/round8/run.sh tmp/mtc-dev
# 0 / 22 checks failed

# Permanent round 8 and all reflection rounds, dev and stage2
bash test/reflection_review/round8/run.sh tmp/mtc-dev
# 0 / 26 checks failed
bash test/reflection_review/run_all.sh tmp/mtc-dev
# rc=0; rounds 2-8 and all negative runners pass
bash test/reflection_review/run_all.sh build/stage2/mtc
# rc=0 on the bootstrapped compiler

# Compiler and language suites
tmp/mtc-dev test projects/mtc -I . --timeout 120
# 33 test file(s), 0 failed
tmp/mtc-dev test test/mt/type_comparison_test.mt -I . --timeout 120
# 2/2 passed
build/stage2/mtc test test/mt -I .
# 265 test file(s), 0 failed

# Bootstrap fixed point
tools/bootstrap.sh
# rc=0; bootstrap self-host suite 33/0
sha256sum build/stage2.c build/stage3.c
# bcb77508befd0910ea70529afb2fd2d48e706e63cd295f537fa5985f4136853c both C files
sha256sum build/stage2/mtc build/stage3/mtc
# 931bf87b93c978a65012520ab5103484e399c04275eaaa228b028b4826b7dce9 both binaries
```

Repository gates:

```text
refactor_guard --check rc=0
strict_c               rc=0  compiler self-build under -Werror ok
split_build            rc=0  split_build: ok (full)
watch_smoke            rc=0  initial + leaf + core + no-op + 100 rebuilds OK
examples               rc=0  examples ok=325 failed=0
golden_diag            differ=0
golden_lint            differ=0
golden_format          differ=0
golden_cli             differ=3
format_lint            rc=1  inherited stale files; no round8/changed path match
```

The three CLI differences are the same pre-existing Clay/list/doctor snapshot
drift documented in round 7. `format_lint` remains red on older round2/round3
fixtures and unrelated repository hygiene; the log contains no `round8`,
`comptime_type_resolution.mt`, `comptime.mt`, `inline.mt`, or `const_eval.mt`
match. I did not mass-format unrelated files or re-record any oracle.

### Strict ratchet

The same guard binary and baseline were used. Baseline thresholds remain total
code `206505`, duplicated lines `11471`, and large files `21`; the baseline was
not refreshed.

| root | total code | duplicated lines | code vs baseline | dup vs baseline |
| --- | ---: | ---: | ---: | ---: |
| merge base `3977a74b` (round-7 measurement) | 206838 | 11494 | +333 | +23 |
| `8e2474df` / round-7 measured tree | 207858 | 11541 | +1353 | +70 |
| round-8 working tree | 207871 | 11541 | +1366 | +70 |

Strict output is still:

```text
refactor_guard: FAIL (2)
  ratchet: duplicated lines 11541 > baseline 11471
  ratchet: total code lines 207871 > baseline 206505 + 0
```

The merge base already carried `+333` code and `+23` duplication of inherited
drift. Round 8 adds `+13` counted code lines versus the round-7 measured tree,
adds no duplication, and removes the large-file threshold failure through the
type-resolution extraction. The non-strict invariant is green:

```sh
tools/mtc-tools refactor_guard --check
# refactor_guard: ok
```

The branch is pushed for independent review only; it was not merged, tagged, or
released.
