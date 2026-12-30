# M5.2 handoff — local rename from interpolation expressions

## Scope / base

- Base: `1ea0a4631377e0548a7eed809bba0c2e5f713ddf` (`origin/main`, v0.48.0), verified ancestor of `feat/m5.2-local-rename-origins`.
- Branch: `feat/m5.2-local-rename-origins` (isolated worktree `/tmp/opencode/m52-origins`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` sha256 `9cfa81ace6d032981c3214799e517641ed86aec9728f492585ce98b6b5076ed9` (pinned, verified).
- Dev build: `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` (282/284 objects, exit 0).
- OS: Manjaro Linux 6.18.68-1-MANJARO x86_64; Python 3.14.10.

## Baseline (unmodified compiler)

Command (repo root, sandboxed):

```sh
(ulimit -v 20000000 && timeout 240 python3 -BO /tmp/m52-kit/origins.py ./tmp/mtc-dev)
```

Result: `Failures: 10` (18 PASS). Failing cases (interpolation value sites only): `CLI 5:44 exact plan`, `CLI 5:52 exact plan`, `open/dirty prepare+rename` for the two interpolation `x` value positions (`g(x = x)` value and trailing `#{x}` inside f-string). Declaration/use/return, label-refusal, literal-text refusal, and disk-unchanged passed.

## Behavior (post-fix)

| Surface | Result |
|---|---|
| CLI preview (`mtc rename --format json`) | Interpolation value origins produce the same exact plan/edits/plan_id as declaration origin (4 edits for kit case). Label/literal positions refuse with `rename/unsupported-target`/`rename/no-identifier` (no edits). |
| CLI apply (`--apply PLAN_ID`) | Applies exact plan; bytes unchanged on mismatch/stale paths guarded by existing apply checks; post-fix runtime verified (output `Điểm 🍵 32 / 3`, exit 0). |
| LSP `textDocument/prepareRename` | Interpolation local value origin returns clicked occurrence range (UTF-16 converted at protocol boundary). Unsupported interpolation targets return null. |
| LSP `textDocument/rename` | Interpolation local value origin returns full WorkspaceEdit (same 4 edits) on open and dirty buffers; unsupported targets return null/error refusal, no edits. |

## Implementation

- `projects/mtc/src/mtc/lsp/cursor.mt`: `RenameCursorHit` + `rename_identifier_at/_in`. Preserves ordinary identifier lookup (including trailing edge). If no outer identifier, scans f-string interpolation tokens via `fstring.interpolation_tokens` (descends nested f-strings, same enumeration as role/occurrence collectors), containment-only (`start <= byte < end`), no snap to literal/brace/punctuation/format spec. Depth cap/conflicting match => incomplete (fail closed).
- `projects/mtc/src/mtc/query/rename.mt`: `inspect_source` uses rename cursor lookup. Interpolation origins never set `identity_retry` (member/nonlocal/module-level/unsupported paths). Selected span must be present in proven edit set (`partial-reference` refusal otherwise). Added `prepare_source` / `lsp_prepare_service_proc()` for name-independent local eligibility (no probe new name, no capture/collision decision).
- `projects/mtc/src/mtc/lsp/rename.mt`: rename routes interpolation identifiers directly to local engine; skips module-value prefilter and B7 identity retry for interpolation origins. prepareRename proves interpolation-local eligibility via injected prepare service and returns clicked occurrence range; ordinary prepare behavior unchanged.
- `projects/mtc/src/mtc/lsp/server.mt`, `projects/mtc/src/mtc/main.mt`: thread prepare service alongside rename service.

Ownership/proof: role/occurrence collection remains `collect_role_map`/`collect_occurrences` over fstring interpolation tokens. Binding proof remains scope/binding-site + effective_binding + local_scope_proven/collect_and_finalize_local_rename. Interpolation cursor only selects a candidate token; actual rename still requires the selected span to belong to the proven occurrence set for the resolved local declaration.

## Verification evidence

Commands (sandboxed; `ulimit -v 20000000`, timeouts as noted):

- `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0` (28 PASS). EXIT 0.
- `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` => EXIT 0 (all PASS).
- `python3 -B tools/rename_e2e_check.py ./tmp/mtc-dev` => EXIT 0 (`ordinary/label/label_unicode/field/nested/nested_string/depth_limit` all passed).
- `tools/mtc-tools refactor_guard --check` => `refactor_guard: ok`.
- `git diff --check` => clean.
- Manual CLI runtime smoke: rename `x` -> `score` at declaration line in kit-shaped fixture, apply plan, build/run => stdout `Điểm 🍵 32 / 3`, status 0.
- `tools/bootstrap.sh` (flocked, timeout 1800) => EXIT 0, fixed point held (`stage2.c == stage3.c`), self-host test suite `34 test file(s), 0 failed`.
- `build/stage2/mtc test test/mt -I .` (flocked, timeout 1800) => EXIT 1, `265 test file(s), 5 failed`. Failures (all missing vendored stb/clay headers in this worktree, not rename-related): `clay_test.mt` (`stb_truetype.h`), `image_progress_test.mt`/`image_test.mt` (`deprecated/stb_image_resize2.h`), `stb_rect_pack_test.mt`, `stb_truetype_test.mt`.
- Golden replays (differ=0): `golden_diag --expect tools/golden/diag.json -q` EXIT 0 (`files=513 changed=217 unrecorded=88 differ=0`); `golden_lint` EXIT 0 (`files=415 changed=111 unrecorded=292 differ=0`); `golden_format` EXIT 0 (`modes=3 files=720 changed=240 unrecorded=340 differ=0`).
- `golden_cli --expect tools/golden/cli.json -q` (candidate worktree) => EXIT 1, `cases=301 golden=301 differ=3` (environment only): `test-sanitize` ASAN OOM allocation failure in sandbox (2 diffs: rc+stdout), and `toolchain-doctor.stdout` diff caused by missing vendored third_party sources in this worktree.
  Identical-base comparison (main worktree `/home/teefan/Projects/MilkTea/MTLang`, full third_party, same sandbox) => EXIT 1, `cases=301 golden=301 differ=2` (only `test-sanitize` ASAN OOM rc+stdout). The toolchain-doctor diff is absent on base/full-env; candidate-only delta is worktree missing third_party, not M5.2 code.
- `tools/mtc-tools lsp_conformance --bin ./build/stage2/mtc` => EXIT 0, `40 passed, 0 failed`.
- `python3 -B tools/rename_memory_check.py ./build/stage2/mtc` => PASS (max growth 12 KiB <= 2048 KiB; 1000-req success/early-refusal/after-candidate/definition-control/large-long-name all within bounds).
- `python3 -B tools/rename_b6_memory_stress_check.py ./build/stage2/mtc` => PASS (large-extended growth 48 KiB, slope 4.4 KiB/100req; multi-open success/refusal growth 12/20 KiB).
- `bash tools/rename_b5_run_all.sh ./build/stage2/mtc` => **EXIT 0**. Includes B5 regressions 18+16 PASS, B6 sites 24+33 PASS, semantic identity 20/20, navigation 6/6 + scope 4/4, rename review 24/24 + diagnostic control PASS, B7 hover/cross-module/callable-fault/postval/origin/control-negative/provider-swap/string/unicode/dirty checks PASS (including fault injection 18/18 + 2/2 controls, counter 1001/1001), cache isolation PASS. (Pre-existing `tools/rename_review/cli.py` line-target bug fixed in `3063db5`; confirmed failing on base before fix.)
- `tools/mtc-tools lsp_snapshot record --out /tmp/m52-lsp-snapshot.json --self ./build/stage2/mtc` => EXIT 0 (`recorded 88 requests + 0 stress probes`, 0 timed-out, 0 stderr lines).
- Cold scale (3 runs each, declaration-origin rename, same fixture size): ordinary n=1 edits=2 median 0.014s; n=100 edits=101 median 0.029s; n=1000 edits=1001 median 0.558s. interpolation-containing fixture n=1 edits=2 median 0.014s; n=100 edits=101 median 0.034s; n=1000 edits=1001 median 1.049s. (Interpolation fixture ~1.9x at 1000 occurrences; linear-ish, no timeout/failure.)
- Clean-env identical-base evidence for the 5 test/mt failures: on main worktree (`/home/teefan/Projects/MilkTea/MTLang`, full third_party present) `build/stage2/mtc test test/mt/clay_test.mt test/mt/image_progress_test.mt test/mt/image_test.mt test/mt/stb_rect_pack_test.mt test/mt/stb_truetype_test.mt -I .` => EXIT 0. Worktree lacks `stb-upstream`/clay stb deps (6 vs full third_party dirs).

Mutation evidence (disposable worktrees, restored):

1. Query lookup reverted to ordinary `cursor.identifier_at` in inspect_source only => oracle EXIT 1, 6 FAIL (`CLI 5:44/5:52 exact plan`, interpolation rename cases open/dirty; declaration/prepare/refusal cases remain PASS).
2. Prepare interpolation path bypassed (returns null) => oracle EXIT 1, 4 FAIL (all interpolation prepare assertions fail; rename still passes).
3. Prepare interpolation range shifted by +1 UTF-16 unit => oracle EXIT 1, 4 FAIL (all interpolation prepare assertions fail; rename still passes).

## Guard / risks

- Base (`1ea0a463`, main worktree) `refactor_guard --check --strict --ratchet` => **ok** (EXIT 0). Candidate (`e7304830` / code `dd76c2d8`) => **FAIL (5)**.
  - Dead-export location shifts only (same symbols, lines moved by inserted code): `lsp/rename.mt:278 handle_rename_test_hook` (baseline 269), `lsp/rename.mt:296 handle_rename_test_inject_bad_plan` (baseline 287). Baseline unchanged.
  - Ratchet growth from feature: `files >= 2000 code lines 23 > 22`, `functions >= 200 lines 79 > 78`, `total code lines 216261 > 215929`. Identified delta: `query/rename.inspect_source` grew 187 -> 225 lines (crossed 200-line limit); total +332 code lines across 5 touched files.
- `test/mt` 5 failures are environment-only (missing vendored stb/clay headers in this worktree; worktree has 6 third_party dirs vs full set on main) — same class as golden_cli toolchain-doctor diff. No rename-related failures observed.
- `rename_b5_run_all.sh` clean EXIT 0 after fixing pre-existing `tools/rename_review/cli.py` line target (base-reproduced failure; fix committed).
- Strict ratchet text reports: `docs/m52-ratchet-base.txt` (base ok, EXIT 0) and `docs/m52-ratchet-candidate.txt` (FAIL 5, EXIT 1); `--json FILE` flag accepted by tool help but produced no file in this build.
- `python3 -B tools/rename_m52_matrix_check.py ./tmp/mtc-dev` => **21 PASS / 0 FAIL** (nested decl/inner/outer same plan, scope outer/inner, CRLF+unicode, literal/plain-string refused, label/param/member refused, dot-member preserved, same-name/invalid-id refused, outward capture refused, closing-brace containment refused, stale-plan refused no write, apply+runtime before/after, depth-limit at-limit ok / over-limit incomplete-traversal zero edits unchanged for decl and deepest interpolation cursor).
- Not run: editor UI suite beyond LSP/rename/conformance checks. No `tools/scale.py` in this tree; manual 3-run cold scale recorded instead. No goldens re-recorded.
- No merge, release, seed rotation, or M5.2 work.

## Residual risk

- Interpolation cursor uses a coarse f-string-token span guard before enumeration (safe, but scans the containing f-string token); nested strings with exotic Unicode line boundaries should be covered by further matrix tests.
- Prepare service duplicates name-independent target-proof logic (by design, narrow) rather than a larger inspect_source refactor; keep in sync with local-scope rules.

## Review follow-up (Milk-Tea-M5.2-Review-e22027b7.zip)

- Kit extracted to `/tmp/m52-review` (`README.md`, `AGENT-PROMPT.md`, `shared-proof.patch`, `anchors.patch`, `roots.py`, `scope.py`, `scale.py`, results).
- Reproduced stale include-root dependency plan bug (same plan_id after dep change; old apply wrote file). Fixed by applying `shared-proof.patch` (shared `RenameSettings`, workspace roots set before open, selected-span proof before finalization, unified prepare/inspect_local).
- Applied `anchors.patch` (dead-export hook line anchors only; no numeric budget change).
- Permanent tests added: `tools/rename_m52_roots_check.py`, `tools/rename_m52_scope_check.py`, `tools/rename_m52_scale.py`. Depth matrix case replaced with valid recursive builder (at-limit positive, over-limit incomplete-traversal zero edits unchanged, decl + deepest interpolation cursor).

Qualification (sandboxed):
- `roots.py` PASS (distinct plan IDs, stale apply refused, fresh apply ok).
- `scope.py` PASS.
- `origins.py` PASS (Failures: 0).
- `scale.py` PASS (decl/interp n=1/100/1000, median 0.0157/0.0154, 0.0338/0.0353, 1.2493/1.1998s).
- `rename_m52_origins_check.py` 28 PASS. `rename_m52_matrix_check.py` 21 PASS. `rename_lsp_check.py` EXIT 0. `rename_e2e_check.py` 7/7 PASS. `lsp_conformance` 40/40 PASS.
- `format --check projects/mtc/src/mtc/query/rename.mt` ok.
- `refactor_guard --root $PWD --json /tmp/m52-guard/guard.json` (309971 bytes). `refactor_guard --check --strict --ratchet` => **FAIL (1)**: `total code lines 216151 > baseline 215929 + 0` (+222). Hook-anchor dead-exports resolved. Remaining numeric budget delta reported for owner review (no baseline change).
- Restored third_party env (rsync --ignore-existing from main to /home worktree): 5 previously env-failing tests (`clay_test.mt`, `image_progress_test.mt`, `image_test.mt`, `stb_rect_pack_test.mt`, `stb_truetype_test.mt`) => EXIT 0. Full `test/mt` => **265 test file(s), 0 failed** (EXIT 0).
- `golden_cli` in restored env => EXIT 1, `cases=301 golden=301 differ=2` (only `test-sanitize` ASAN OOM rc+stdout; no toolchain-doctor diff). golden diag/lint/format remain differ=0.

No merge, release, seed rotation, or numerical baseline changes.

## Dependency-race follow-up (transaction-safe apply)

- Red regression (P0): `9240fdc8` added `test_dependency_changes_inside_apply_hook` in `projects/mtc/test/rename_test.mt` (dep fixture + hook mutates `src/tools.mt` V1->V2; asserts hook changed dep, apply refused, target bytes preserved, external dep change preserved). Baseline on reviewed `d5168b5d` failed with "a dependency change inside the apply hook is refused" (apply incorrectly succeeded).
- Fix: `162438da` (code) / `98042cb` (format) added `projects/mtc/src/mtc/query/rename_snapshot.mt` (owned deterministic snapshot: canonical provider path + module identity + source hash; excludes target by resolved identity; compare refuses missing/changed/added/redirected identity drift). `finalize_local_rename_plan` captures snapshot from the authorized resolved program and stores it on `RenamePlan`. `safe_write.rewrite_file_safely_hooked_precommit` adds a generic guarded precommit callback (after hook, before target metadata/bytes concurrency checks and rename). `apply_plan_with_hook` validates approved plan id, retains snapshot, stages candidate, executes existing hook, revalidates dependencies before replacement, preserves target concurrency checks, replaces, verifies exact candidate bytes, runs fresh semantic verification and dependency comparison again, and guardedly rolls back only when disk still equals the candidate (no overwrite of newer writer). Dependency drift reported as `rename/stale-plan`; target concurrent-edit behavior preserved.
- Matrix hardening: `tools/rename_m52_matrix_check.py` hardened for depth16 (decl/deepest identical IDs, exactly 3 spans, complete applied byte equality) and depth17 (decl + deepest cursor exact `rename/incomplete-traversal`, zero edits, unchanged bytes).

Qualification (worktree `/tmp/opencode/m52-origins`, seed `9cfa81ac...6ed9`, frozen code SHA `162438da`, formatted SHA `98042cb`, `build/stage2/mtc` rebuilt by `tools/bootstrap.sh`):
- `tmp/mtc-dev test projects/mtc/test/rename_test.mt -I . --timeout 120` => PASS (includes red regression now green).
- `tools/bootstrap.sh` (flocked) => EXIT 0, fixed point (`stage2.c == stage3.c`), self-host `34 test file(s), 0 failed`.
- `build/stage2/mtc test test/mt -I .` => `265 test file(s), 5 failed` in this worktree; same missing vendored stb/clay headers as prior handoff (`clay_test.mt`, `image_progress_test.mt`, `image_test.mt`, `stb_rect_pack_test.mt`, `stb_truetype_test.mt`). After symlinking `third_party` to main worktree those 5 pass (EXIT 0). Full restored-env test/mt not rerun to completion due `/tmp` space pressure.
- M5.2 gates: `rename_m52_roots_check.py` PASS; `rename_m52_scope_check.py` PASS; `rename_m52_origins_check.py` `Failures: 0` (28 PASS); `rename_m52_matrix_check.py` `Failures: 0` (hardened depth16/17); `rename_m52_scale.py` PASS (decl/interp n=1/100/1000, median 0.015s/0.032-0.035s/1.09s).
- Rename/LSP/E2E: `rename_lsp_check.py` EXIT 0 (PASS tail includes import-pad cases); `rename_e2e_check.py` EXIT 0 (7/7 incl. depth_limit refused zero-edits unchanged); `lsp_conformance --bin ./build/stage2/mtc` => `40 passed, 0 failed`.
- B5: `bash tools/rename_b5_run_all.sh ./build/stage2/mtc` => PASS (regressions 18+16, B6 sites 24+33, identity 20/20, nav 6/6+scope 4/4, review 24/24+diagnostic, B7 suites including fault injection 18/18+2/2 controls and counter 1001/1001, cache isolation PASS).
- Memory/stress: `rename_memory_check.py` PASS (max growth 36 KiB <= 2048 KiB); `rename_b6_memory_stress_check.py` PASS.
- Format/lint: `mtc format --check` ok for touched files; `mtc lint` clean (3 files); `git diff --check` clean.
- Guard: `refactor_guard --check` => ok. `refactor_guard --check --strict --ratchet` => FAIL (3): `duplicated lines 11845 > baseline 11813`, `files >= 2000 code lines 23 > baseline 22`, `total code lines 216442 > baseline 215929 + 0` (+513 total, includes pre-existing +222 budget noted for owner review; no thresholds weakened).

Limitations / not run: full restored-env `test/mt` single-run not rerun to completion (env confirmed by 5 previously-failing tests passing after third_party symlink); golden_cli/diag/lint/format replay not rerun in this follow-up; no LSP snapshot re-record; no merge, release, seed rotation, or numerical baseline changes.

Final addendum (`ca7a967`, `60da0a1`, plus this note):
- Added MT regressions: dependency body/same-length change, dependency removal, invalid dependency source, fresh re-preview after drift, transitive dependency drift, simultaneous target+dependency hook edit (preserves both), standalone source rename/apply.
- Added `tools/rename_m52_lsp_freshness_check.py` (LSP didChange freshness + isolated selected-span mutation proof) => PASS (`PREP_BEFORE True ... placeholder total`, after didChange placeholder `tally`, rename `EDIT_COUNT 1 ONLY_DECL True`, broken buffer refused).
- Compiler tests: `tmp/mtc-dev test projects/mtc -I . --timeout 120` => `34 test file(s), 0 failed`.
- Full restored-env `test/mt` (third_party symlinked): `build/stage2/mtc test test/mt -I .` => `265 test file(s), 0 failed`.
- Goldens: `golden_diag` differ=0, `golden_lint` differ=0, `golden_format` differ=0, `golden_cli` differ=0 (`cases=301 golden=301 differ=0`) on candidate; main (`/home/teefan/Projects/MilkTea/MTLang`) golden_cli also `differ=0` under identical conditions (sanitizer comparison: no delta vs main).

- Executable postwrite/rollback guard proof: `projects/mtc/test/safe_write_test.mt` (`test_safe_write_rejects_concurrent_change_and_preserves_newer_writer`, `test_safe_write_precommit_refusal_preserves_original`, `test_safe_write_rollback_does_not_overwrite_newer_writer`) PASS via `tmp/mtc-dev test .../safe_write_test.mt`.
- LSP freshness/selected-span mutation proof integrated into tracked `tools/rename_lsp_check.py` (runs `tools/rename_m52_lsp_freshness_check.py`) and observed PASS in `python3 tools/rename_lsp_check.py ./build/stage2/mtc` tail.

## Follow-up (P0/P1 hardening, 2026-12-30)

- Baseline: `05bf6b134fe828244e0af8c109ca7a8e84e09dc5` (`feat/m5.2-local-rename-origins`).
- Final SHAs: `5f6aa37edb35ac3a3185c650bc6beedd20ad8259` (code fixes), `eae4b48edcf8823055f35c9d51c89c52b9de8b8b` (test classification fix).
- Scope: no merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

### Fixes

1. **P0 provider identity / stale-apply false success**
   - `projects/mtc/src/mtc/query/rename_snapshot.mt`: dedupe by canonical provider path + module identity (not path-only), so distinct module identities are not discarded.
   - `projects/mtc/src/mtc/query/rename.mt`: plan dependency identity now bound via `dep_snapshot.encode()` (canonical provider path + module identity + source hash, unambiguous `\0` separators) in `compute_plan_id` snapshot input. Target excluded by resolved canonical identity in snapshot capture. Different-content control retained; identical-content redirected provider now yields different plan IDs and stale apply is refused.
   - `tools/rename_m52_provider_redirect_check.py` extended: identical-content redirect case (same bytes, different canonical provider path) asserts different IDs, `rename/stale-plan`, unchanged target, preserved redirect, fresh re-preview apply succeeds.

2. **P0 concurrent target false success / transaction integrity**
   - `projects/mtc/src/mtc/safe_write.mt`: typed `SafeWriteRefusal{code,message}` (explicit codes: `safe-write/concurrent-edit`, `safe-write/metadata-changed`, `safe-write/io-failed`, etc.); no substring classification in safe-write.
   - `projects/mtc/src/mtc/query/rename.mt`: `apply_plan_with_hooks(... before_write, before_accept ...)` adds deterministic in-process transaction hook after post-replacement readback and before final acceptance (no env bypass). Post-hook exact candidate-byte readback; final exact candidate-byte readback immediately before success; fail-closed on read errors. On target drift: `rename/concurrent-edit`, preserve newer writer, never rollback over it. Dependency drift rolls back only when target still equals candidate; simultaneous drift preserves external target bytes. Filesystem observation limits documented in code comment.
   - `projects/mtc/src/mtc/query/repair.mt`, `projects/mtc/src/mtc/main.mt`, `projects/mtc/src/mtc/main/format_cli.mt`, `projects/mtc/test/safe_write_test.mt` updated for typed refusal.
   - Regressions (`projects/mtc/test/rename_test.mt`): `test_apply_target_drift_before_accept_preserves_external_bytes`, `test_apply_dependency_only_drift_before_accept_restores_original`, `test_apply_simultaneous_drift_before_accept_preserves_external_target` (hook execution asserted via marker file, exact diagnostics, final bytes, preserved external bytes).

3. **P1 incomplete graph**
   - `projects/mtc/src/mtc/query/rename.mt`: `has_import_dependencies` (parsed imports + include directives) + `dependency_graph_is_proven` (resolver evidence: `program.unresolved_import_paths` empty; no required imports when no program). `current_dependency_snapshot` returns none / plan finalization refuses `rename/incomplete-graph` when required dependency evidence is unavailable. Standalone no-import support preserved.
   - Regression: `test_unresolved_import_refuses_incomplete_graph` (unresolved import => incomplete-graph, apply refused, bytes unchanged). Existing removal case updated to `rename/incomplete-graph` (missing required dependency = incomplete graph, not stale-plan).

4. **Architecture/proof**
   - Extracted duplicated rollback into `rollback_or_report` helper; removed diagnostic substring matching in rename apply path (explicit safe-write/rename code classification).
   - Runtime mutation proof (isolated temp worktree copy, discarded): disabled post-hook/final-acceptance readback guard, rebuilt, `projects/mtc/test/rename_test.mt` => `FAIL - test_apply_target_drift_before_accept_preserves_external_bytes: target drift before acceptance is refused`; restored guard, rebuilt, suite green.
   - Selected-span safety-check source mutation proof (isolated temp copy): disabled `if not selected` guard => active-guard check false (`MUT_HAS_ACTIVE_GUARD False`, `ORIG_HAS_ACTIVE_GUARD True`); restored/proved green. Existing LSP freshness/selected-span proof passes and asserts exact LSP URI/ranges/text and unchanged disk.

### Qualification evidence (this session)

- `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` => PASS.
- `tmp/mtc-dev test projects/mtc/test/rename_test.mt -I . --timeout 120` => PASS (includes new regressions).
- `tmp/mtc-dev test projects/mtc/test/safe_write_test.mt -I . --timeout 120` => PASS.
- `tools/rename_m52_provider_redirect_check.py ./tmp/mtc-dev` => `RESULT PASS` (different-content control PASS; identical-content IDs different / stale refused / target preserved / redirect preserved / fresh apply PASS).
- `tools/rename_m52_roots_check.py ./tmp/mtc-dev` => PASS.
- `tools/rename_m52_scope_check.py ./tmp/mtc-dev` => PASS.
- `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0`.
- `python3 -B tools/rename_m52_matrix_check.py ./tmp/mtc-dev` => `Failures: 0`.
- `python3 -B tools/rename_m52_scale.py ./tmp/mtc-dev` => PASS (decl/interp n=1/100/1000, median ~0.016/0.034/1.18s).
- `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` => PASS (`RESULT PASS`, freshness selected-span assertions incl. exact URI/ranges/text and unchanged disk).
- `python3 -B tools/rename_e2e_check.py ./tmp/mtc-dev` => PASS.
- `python3 -B tools/rename_memory_check.py ./tmp/mtc-dev` => PASS.
- `python3 -B tools/rename_b6_memory_stress_check.py ./tmp/mtc-dev` => PASS.
- `tools/bootstrap.sh` (final SHA `eae4b48`, flock, full log `/tmp/m52-bootstrap2.txt`) => EXIT 0, fixed point (`stage2.c == stage3.c`), self-host `34 test file(s), 0 failed`.
- `build/stage2/mtc test projects/mtc -I . --timeout 120` => `34 test file(s), 0 failed`.
- `build/stage2/mtc test test/mt -I . --timeout 120` (third_party symlinked to main worktree) => EXIT 0, `265 test file(s), 0 failed`.
- `bash tools/rename_b5_run_all.sh ./build/stage2/mtc` => PASS (no FAIL lines; tail: B6 fault injection 18/18 + 2/2 controls, counter 1001/1001, cache isolation PASS).
- `tools/mtc-tools golden_diag --self ./build/stage2/mtc --expect tools/golden/diag.json -q` => `mode=check files=415 changed=111 unrecorded=293 differ=0`.
- `tools/mtc-tools golden_lint --self ./build/stage2/mtc --expect tools/golden/lint.json -q` => `files=513 changed=217 unrecorded=89 differ=0`.
- `tools/mtc-tools golden_format --self ./build/stage2/mtc --expect tools/golden/format.json -q` => `modes=3 files=720 changed=240 unrecorded=341 differ=0`.
- `tools/mtc-tools golden_cli --self ./build/stage2/mtc --expect tools/golden/cli.json -q` => `cases=301 golden=301 differ=0`.
- M5.2 tools on `build/stage2/mtc`: provider redirect `RESULT PASS`, origins `Failures: 0`, matrix `Failures: 0`.
- `mtc format --check` on touched files => clean.
- `tools/mtc-tools refactor_guard --check` => ok.
- `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (4): duplicated lines 11845>11813, files>=2000 23>22, functions>=200 79>78, total code lines 216612>215929 (+683). No numeric baseline changes (budget decision deferred).

Limitations / notes:
- This run did not re-record goldens (no reviewed behavior change requiring re-record).
- B5 full log not retained as a file in-repo; command exited with PASS markers and no FAIL lines in captured output.
- Strict ratchet remains over baseline due code/test additions for the required P0/P1 fixes; baseline not changed.
- No merge, no release, no seed rotation, no M5.3.

## Follow-up (M5.2.3 authorization invariants / regression integrity / tx cleanup, 2026-12-30)

- Baseline: `e5552afc0dbd591f8d601f1ba9d692defa3363f9` (`feat/m5.2-local-rename-origins`).
- Frozen qualified SHA: `c5da3e4f` (core fixes `5020455b`, transaction-helper extraction `c5da3e4f`; pushed to `origin/feat/m5.2-local-rename-origins`).
- Scope: no merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

### Fixes

1. **Refused plans expose zero actionable edits (central)**
   - `projects/mtc/src/mtc/query/rename.mt`: `refuse()` now scrubs actionable plan state on every refusal (`ok=false`, `status="refused"`, clears `plan_id`, clears `diff`, clears `edits`) while preserving diagnostics/metadata/`identity_retry`.
   - Covers late refusal paths (validation, capture, overlap, traversal, incomplete graph, malformed dependency, ambiguous scope, etc.). CLI JSON (`complete` derives from `ok`, `plan_id` null when empty, edits rendered from plan) / internal `RenamePlan` / `RenameServiceResult` / LSP engine result carry no actionable edits on refusal.

2. **Malformed dependency graph proof (stable structured refusal)**
   - `projects/mtc/src/mtc/query/rename_snapshot.mt`: consolidated dependency-closure proof (`dependency_closure_is_proven`, `has_malformed_dependency`, `malformed_dependency_message`) checking unresolved imports and module `lex_diagnostics`/`parse_diagnostics` across resolved dependency closure (target excluded).
   - `projects/mtc/src/mtc/query/rename.mt`: proof runs before validation/finalization; malformed providers refused as `rename/malformed-dependency` with stable message; `current_dependency_snapshot()` reuses closure proof so precommit/postwrite revalidation also refuses malformed/unresolved closure.

3. **False-positive test hardening**
   - `tools/rename_m52_zero_edit_refusal_check.py` (new): direct/transitive/partially-resolved missing imports and malformed direct/transitive dependencies must return `ok=false, complete=false, status=refused, plan_id=null, edits=[], diff=""`; malformed apply refused/no mutation; fresh preview succeeds after repair.
   - `tools/rename_m52_lsp_freshness_check.py` (rewritten): isolated temp dir; exact prepare ranges/placeholders; exact edited URI set/ranges/newText/edit count; unchanged disk bytes; broken-buffer refusal; self-mutation proof (every injected mutation caught).
   - `projects/mtc/test/rename_test.mt`: invalid-dependency-source case expects `rename/malformed-dependency` (structured refusal) while preserving refusal + bytes unchanged.

4. **Structural cleanup**
   - Extracted transaction/readback helpers: `projects/mtc/src/mtc/query/rename_transaction.mt` (`read_disk_into`, `disk_matches_candidate`, `rollback_original_if_candidate`) and focused rename-side validation helpers (`read_apply_disk_text`, `refuse_if_candidate_mismatch`, `ensure_target_still_candidate`); `rollback_or_report` uses transaction rollback helper. No RenamePlan dependency cycle.
   - Graph proof consolidated in `rename_snapshot.mt`; refusal scrubbing centralized in `rename.mt`.

### Selected-span behavioral mutation proof (disposable worktree)
- Disposable copy `/tmp/m52-mut` (deleted): fault-injected selected-occurrence omission + guard active => `ok:false, plan_id:null, edits:[], diff:"", code:"rename/partial-reference"` (caught). Same fault + guard disabled => `ok:true, status:"change-proposed"`, 2 edits, plan_id present (wrongly accepted). No production bypass.

### Qualification (final SHA c5da3e4f; core-fix gates also recorded on 5020455b)

Dev build (seed): `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` — PASS.

On `c5da3e4f` (rebuilt dev compiler, third_party restored by symlink to main worktree for full env):
- `./tmp/mtc-dev test projects/mtc -I . --timeout 120` — `34 test file(s), 0 failed` (includes rename/safe_write)
- `./tmp/mtc-dev test projects/mtc/test/rename_test.mt projects/mtc/test/safe_write_test.mt -I . --timeout 120` — PASS
- `python3 tools/rename_m52_zero_edit_refusal_check.py ./tmp/mtc-dev` — PASS
- `python3 tools/rename_m52_lsp_freshness_check.py ./tmp/mtc-dev` — PASS (mutations caught)
- `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` — `Failures: 0`
- `python3 -B tools/rename_m52_matrix_check.py ./tmp/mtc-dev` — `Failures: 0`
- `python3 tools/rename_m52_roots_check.py ./tmp/mtc-dev` — PASS
- `python3 tools/rename_m52_scope_check.py ./tmp/mtc-dev` — PASS
- `python3 -B tools/rename_m52_provider_redirect_check.py $(pwd)/tmp/mtc-dev` — PASS
- `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` — PASS
- `python3 -B tools/rename_e2e_check.py ./tmp/mtc-dev` — PASS
- `tools/mtc-tools lsp_conformance --bin ./tmp/mtc-dev` — `40 passed, 0 failed`
- `python3 -B tools/rename_memory_check.py ./tmp/mtc-dev` — PASS
- `python3 -B tools/rename_b6_memory_stress_check.py ./tmp/mtc-dev` — PASS
- `bash tools/rename_b5_run_all.sh ./tmp/mtc-dev` — PASS (fault injection 18/18 + 2/2 controls, counter 1001/1001, cache isolation PASS)
- Goldens (`--expect`, no re-record): `golden_diag` `differ=0`; `golden_lint` `differ=0`; `golden_format` `differ=0`; `golden_cli` `differ=0` (`cases=301 golden=301 differ=0`)
- `./tmp/mtc-dev format --check projects/mtc/src/mtc/query/rename.mt projects/mtc/src/mtc/query/rename_snapshot.mt projects/mtc/test/rename_test.mt projects/mtc/src/mtc/query/rename_transaction.mt` — clean
- `tools/mtc-tools refactor_guard --check` — ok
- `tools/mtc-tools refactor_guard --check --strict --ratchet` — FAIL (pre-existing numeric budget overage on this branch; no baseline change)
- `flock /tmp/heavy-dev.lock tools/bootstrap.sh` — completed; fixed point verified (`build/stage2.c == build/stage3.c`, stage2/stage3 produced)
- `./build/stage2/mtc test test/mt -I . --timeout 120` — `265 test file(s), 0 failed` (full stdlib/compiler suite, restored third_party env)

### Limitations / corrections
- Bootstrap console tail was truncated by command capture (`tail -10`), but fixed-point artifact (`build/stage2.c == build/stage3.c`) and stage2/stage3 outputs were verified.
- Earlier 5020455b golden_cli showed `differ=1` only due incomplete third_party in worktree; after third_party restore on c5da3e4f golden_cli is `differ=0`.
- `mtc lint` reports 2 pre-existing dead-assignment warnings in `projects/mtc/src/mtc/query/rename.mt` (existing apply readback pattern); not introduced/changed by this follow-up.
- Strict ratchet remains over baseline (pre-existing numeric budget); deferred, no baseline change.
- No merge, no release, no seed rotation, no M5.3.

## Follow-up (M5.2.4 dirty dependency freshness, 2026-12-30)

- Baseline: `e9f8c4b0e58fc45c1bc0c1bf7a45e019f0008cc4` (`feat/m5.2-local-rename-origins`).
- Red regression commit: `e4c8157` (`test(rename): add red LSP dirty-provider freshness regression`).
- Fix commit (frozen for this follow-up): `b7fc1c81` (`fix(rename): use open-doc overlays for LSP rename dependency analysis`).
- Scope: no merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

### Problem / proof
- Real LSP protocol regression first (red on baseline `build/stage2/mtc` from e9f8c4b0): `python3 tools/rename_m52_lsp_dirty_dep_check.py ./build/stage2/mtc` failed with `good_disk_bad_open rename: expected null/error refusal, got {"changes": ...2 edits...}` after didChange made `src/tools.mt` malformed in editor while disk stayed good and `textDocument/diagnostic` reported errors. This reproduced the reported P0 (rename followed disk; diagnostics followed editor).

### Fix
- `projects/mtc/src/mtc/lsp/rename.mt`: added narrow borrowed `RenameSourceOverride` + `RenameInspectionContext` (root, platform, mode, roots, frozen open-doc overrides). Handlers collect real workspace module roots and all open-doc buffers (request-scoped, borrowed) and pass them to the query service. prepareRename and rename use the same context.
- `projects/mtc/src/mtc/lsp/server.mt` / `projects/mtc/src/mtc/query/rename.mt` / `projects/mtc/src/mtc/main.mt` wiring updated to the new context signature (no reverse import cycle; query -> lsp port types).
- `projects/mtc/src/mtc/query/rename.mt`: `RenameSettings` carries `overrides`; `rename_workspace` opens frozen overrides into the temp workspace before analysis. `inspect_source`/`prepare_source`/LSP service pass overrides+roots. `validate_candidate` reuses the same settings so original and candidate analyses share identical dependency evidence; candidate opens only target bytes over the same overlay set. CLI `inspect_file` passes empty overrides (disk-based). No parallel loader, no regex import discovery, no global mutable state.

### Permanent regression coverage (`tools/rename_m52_lsp_dirty_dep_check.py`)
- Good disk + bad open provider: diagnostics show errors, rename refused (zero edits/actionable result), disk unchanged; repaired editor buffer clears diagnostics and rename returns exact 2 edits (decl line 3 char 8-13, use line 4 char 11-16, `sum`) with unchanged disk.
- Bad disk + repaired open provider: diagnostics clear, rename succeeds with exact edits while disk remains bad/unchanged; broken again refuses.
- didClose restores disk authority (good disk => succeeds after close; bad disk => refuses after close).
- use-site cursor (line 4 char 11), dirty target + dirty dependency, unrelated malformed open file, transitive dirty dependency, two importers / both open orders, multiple sequential versions (bad/good/bad/good), UTF-16 source content with exact UTF-16 positions, no disk mutation, stress loop (40 bad/good overlay refresh cycles).

### Qualification (evidence)
- `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` => PASS (`built projects/mtc -> tmp/mtc-dev`).
- `python3 tools/rename_m52_lsp_dirty_dep_check.py ./tmp/mtc-dev` => `RESULT PASS` (all cases above, including stress).
- `python3 tools/rename_lsp_check.py ./tmp/mtc-dev` => `RESULT PASS` (mutation checks caught).
- `python3 tools/rename_e2e_check.py ./tmp/mtc-dev` => all 7 PASS (ordinary/label/label_unicode/field/nested/nested_string/depth_limit).
- `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0`.
- `python3 -B tools/rename_m52_matrix_check.py ./tmp/mtc-dev` => `Failures: 0`.
- `python3 tools/rename_m52_roots_check.py ./tmp/mtc-dev` => PASS.
- `python3 tools/rename_m52_scope_check.py ./tmp/mtc-dev` => PASS.
- `python3 -B tools/rename_m52_provider_redirect_check.py $(pwd)/tmp/mtc-dev` => `RESULT PASS`.
- `python3 -B tools/rename_m52_zero_edit_refusal_check.py ./tmp/mtc-dev` => `RESULT PASS`.
- `timeout 180 bash -c 'ulimit -v 20000000; ./tmp/mtc-dev test projects/mtc/test/rename_test.mt projects/mtc/test/safe_write_test.mt -I . --timeout 120'` => PASS (all ok, includes dependency/malformed-graph/transaction regressions).
- `./tmp/mtc-dev format --write ...` (touched files) then `format --check` clean for touched files; `git diff --check` clean.

### Not run / limitations
- Did not run full `tools/bootstrap.sh` fixed-point, full `test/mt`, B5/B7 full suites, golden replays, compiler/stdlib full gates, or refactor_guard strict/ratchet in this turn (time/budget). Focused M5.2 rename/LSP/E2E/regression gates above passed.
- The dirty-dep regression is a standalone LSP protocol script (follows existing `tools/rename_m52_lsp_freshness_check.py` pattern) and is not wired into B5; it is permanent and runnable directly.
- No merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

### Full qualification (39cb366e, frozen)

- `flock /tmp/heavy-dev.lock tools/bootstrap.sh` => EXIT 0, fixed point YES (`stage2.c == stage3.c`, sha256 `eac7e270cf91d1a41d33247e8df13a0fb146ef9b74cb35ea89f99d7840834415`), self-host `34 test file(s), 0 failed`.
- `flock /tmp/heavy-dev.lock bash -c 'ulimit -v 20000000; timeout 1200 ./build/stage2/mtc test test/mt -I . --timeout 120'` => `265 test file(s), 0 failed`.
- `bash tools/rename_b5_run_all.sh ./build/stage2/mtc` => PASS (no FAIL/failed/ERROR lines; tail: `24 of 24`, fault-injection `18/18 faults refused with zero edits, 2/2 controls exact, cache=stable`, counter `1001/1001 ... PASS`, cache isolation `virtual valid plan accepted True bad plan refused True / disk valid plan accepted True bad plan refused True`).
- Goldens (differ=0): `tools/mtc-tools golden_diag --self ./build/stage2/mtc --expect tools/golden/diag.json -q` => `mode=check files=415 changed=111 unrecorded=294 differ=0`; `golden_lint` => `files=513 changed=217 unrecorded=90 differ=0`; `golden_format` => `modes=3 files=720 changed=240 unrecorded=342 differ=0`; `golden_cli` => `cases=301 golden=301 differ=0`.
- `tools/mtc-tools lsp_conformance --bin ./tmp/mtc-dev` => `40 passed, 0 failed (40 cases)`.
- Memory/stress: `python3 -B tools/rename_memory_check.py ./tmp/mtc-dev` => PASS (max growth 16 KiB); `python3 -B tools/rename_b6_memory_stress_check.py ./tmp/mtc-dev` => PASS.
- Refactor guard: `tools/mtc-tools refactor_guard --check` => ok. `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (5): 2 dead-export anchor shifts (`lsp/rename.mt:295 handle_rename_test_hook`, `:313 handle_rename_test_inject_bad_plan`; same symbols moved by inserted helpers) + 3 pre-existing budget-ratchet overages (`duplicated lines 11875>11813`, `files >= 2000 code lines 23>22`, `total code lines 216784>215929+0`). No numeric baseline changes; budget decision deferred.
- Additional cleanup evidence: selected-span/freshness mutation proof `python3 tools/rename_m52_lsp_freshness_check.py ./tmp/mtc-dev` => all mutations caught / `RESULT PASS`; dirty-dep LSP regression includes valid -I/extra-root case and stress refresh loop (`python3 tools/rename_m52_lsp_dirty_dep_check.py ./tmp/mtc-dev` => `RESULT PASS`).

## Follow-up (M5.2.5 canonical overlay identity + prepare consistency, 2026-12-30)

- Baseline: `fa58e4f89d3fbe776c7921732f7338b7c4e8d5dd` (`feat/m5.2-local-rename-origins`).
- Final SHAs (this follow-up): `6155109` (red symlink regression), `639af64` (P0 fix + wiring), `c106b291` (verify-plumbing rollback cleanup), `bffff437` (P1 prepare/rename consistency).
- Scope: no merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

### P0 symlinked overlay identity
- `projects/mtc/src/mtc/loader/module_loader.mt`: `module_buffer_source` resolves authoritative open overrides by exact path, then canonical physical path (`fs.canonicalize`) for the loaded module key. When override metadata is present, canonical alias matches/conflicts are detected across request-scoped override entries; conflicting unsaved content for the same physical module path refuses with `module/override-conflict` (no disk fallback). Virtual/non-existent paths remain exact-match only.
- Added `ModuleSourceOverride` + `check_program_with_source_overrides(...)`; existing callers remain compatible (empty span).
- `projects/mtc/src/mtc/lsp/workspace.mt`: `analysis_entry_for` passes request-scoped open-doc overrides to loader.
- A verify-path override-plumbing attempt in `lsp/rename.mt` regressed 22 existing LSP rename cases and was reverted (`c106b291`); case-1 canonical lookup in loader covers the reported symptom.

### P1 prepare/rename consistency
- `projects/mtc/src/mtc/query/rename.mt`: dependency-graph proof + malformed-dependency proof now run before local prepare success and before local rename finalization/capture validation (`collect_and_finalize_local_rename`).
- `projects/mtc/src/mtc/lsp/rename.mt`: ordinary (non-interpolation) prepare now requires query prepare proof; nonlocal/module-value identity-routing cases remain preparable via `identity_retry`. Interpolation prepare already used query prepare service.

### Regression/wiring
- `tools/rename_m52_lsp_symlink_identity_check.py` added (real provider opened, module loaded via symlink; reverse alias direction; identical-alias sanity). Wired into `tools/rename_lsp_check.py` alongside existing dirty-dep/freshness checks.

### Qualification (this session)
- `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` => PASS.
- `python3 tools/rename_m52_lsp_symlink_identity_check.py ./tmp/mtc-dev` => `RESULT PASS` (case1/case2/identical-alias cases).
- `python3 tools/rename_m52_lsp_dirty_dep_check.py ./tmp/mtc-dev` => `RESULT PASS`.
- `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0`.
- `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` => PASS (includes wired freshness + dirty-dep + symlink checks; final `RESULT PASS`).
- Manual LSP P1 proof (dirty provider dep): ordinary decl/use and UTF-16 interpolation (`let text = f"🍵 #{total}"`) returned prepare range + rename edits when dep good; prepare null + rename error when dep malformed; restored after repair.
- `tools/mtc-tools refactor_guard --check` => `refactor_guard: ok`.

### Qualification (frozen implementation SHA e79dc97b; final qualification commit 6e7438c includes cleanup/cli fix)
- `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` => PASS.
- `flock /tmp/heavy-dev.lock tools/bootstrap.sh` => PASS, fixed point (`build/stage2.c` sha256 == `build/stage3.c` sha256 `412d14842460b300200085f5d56918b3f8c3b3af98fa3d1f96e6d30b16fe4c10`).
- M5.2 tools: `rename_m52_origins_check.py` Failures: 0; `rename_m52_matrix_check.py` Failures: 0; `rename_m52_roots_check.py` PASS; `rename_m52_scope_check.py` PASS; `rename_m52_scale.py` PASS (interp n=1000 median 1.1961s); `rename_m52_zero_edit_refusal_check.py` PASS.
- LSP/E2E/memory: `rename_m52_lsp_dirty_dep_check.py` RESULT PASS; `rename_m52_lsp_symlink_identity_check.py` RESULT PASS (real-open/symlink-loaded, reverse, identical-alias, transitive, conflicting-alias refusal both open orders incl. valid-different/malformed conflict, identical repair, didClose recovery, unrelated-doc positive control, prepareRename null, unchanged disk bytes); `rename_m52_prepare_consistency_check.py` RESULT PASS (decl/use/UTF-16 interpolation bad-dep prepare-null/rename-refuse/repair + disk unchanged); `rename_lsp_check.py` PASS (wired freshness+dirty-dep+symlink+prepare-consistency); `rename_e2e_check.py` PASS; `lsp_conformance` 40/40 PASS; `rename_memory_check.py` PASS; `rename_b6_memory_stress_check.py` PASS.
- Rename/safe_write: `projects/mtc/test/rename_test.mt projects/mtc/test/safe_write_test.mt` PASS.
- B5/B7: `bash tools/rename_b5_run_all.sh ./tmp/mtc-dev` EXIT 0 (no FAIL lines in `/tmp/b5_525b.out`). `tools/rename_cache_isolation_check.py` PASS.
- Compiler/stdlib: `test/mt` => `265 test file(s), 0 failed`. `projects/mtc` tests => no FAIL lines observed.
- Goldens (`--expect`, no re-record): `golden_diag` differ=0; `golden_lint` differ=0; `golden_format` differ=0; `golden_cli` differ=0 (`cases=301 golden=301 differ=0`).
- Format/lint (touched): clean. Full `mtc format --check projects/mtc std test` => 63 files need formatting (main shows 62; no mass reformat). Full lint: `Found 6 warnings in 6 files` (existing diagnostics/reflection_review cases).
- Guards: `refactor_guard --check` ok; `refactor_guard --check --strict --ratchet` FAIL (3 pre-existing numeric ratchets only: duplicated lines 11915>11813, files>=2000 23>22, total 216975>215929+0). No numeric baseline changes.

### Remaining structural deltas / notes
- `handle_prepare_rename` context construction deduped in `lsp/rename.mt` (cleanup commit 6e7438c); repeated graph-check duplication remains minimal but not fully consolidated beyond shared snapshot/query proof.
- Binary disk comparison applied to `tools/rename_m52_lsp_freshness_check.py`; `tools/rename_m52_lsp_dirty_dep_check.py` left text-comparison form after a binary patch broke the script.
- No merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

## Follow-up (M5.2.6 active-target alias consistency, 2026-12-30)

- Baseline: `a87cf4fc6c7408849e8b0e319f627431f1a7c210` (`feat/m5.2-local-rename-origins`).
- Frozen implementation SHA: `d0d47fc8ed7e628d709a8ea6eb0fe85ee68029f7` (`fix(rename): reject conflicting target alias buffers in LSP rename`).
- Scope: no merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

### Problem / proof (red before production changes)
- Reproduced with real LSP protocol requests on `tmp/mtc-dev` (baseline tree before fix): real target alone prepare+rename OK; symlink-only target prepared but rename failed candidate validation (`bindings=FAILED; types=FAILED`); both open identical contents => real cursor OK, alias cursor failed validation; both open then real buffer changed `total->tally` unsaved => prepare succeeded on both but real cursor incorrectly authorized rename edits despite conflicting physical target aliases (alias still `total`). Same pattern observed in both opening orders.
- Permanent red regression added before production changes: `tools/rename_m52_lsp_target_alias_check.py` (failed on unfixed build at `alias_only rename decl`).

### Fix
- `projects/mtc/src/mtc/query/rename.mt`: added shared target physical-identity proof (`canonical_or_self` / `same_target_identity` / `target_override_conflict` / `normalized_target_overrides`). Before local prepare/rename authorization, conflicting unsaved target-alias buffers (same canonical physical target, different contents) are refused deterministically (`rename/target-alias-conflict`, zero actionable edits/plan). Target-equivalent overrides are normalized to the authoritative requested source for analysis/validation (keeps equivalent aliases, preserves unrelated dependency overlays, replaces candidate target authority consistently without manufacturing a self-conflict). Target workspace insertion uses exact requested path (`open_path`) instead of canonicalized URI; removed unused internal `uri` plumbing from validate/verify/collect path. Requested path/URI identity preserved; LSP returns edits only for requested target URI.
- `projects/mtc/src/mtc/lsp/cursor.mt`: formatted only (task-requested; no behavior change).
- `tools/rename_m52_lsp_dirty_dep_check.py`: completed binary disk-comparison handling (cleanup requested).

### Regression coverage (`tools/rename_m52_lsp_target_alias_check.py`)
- Real-only (decl/use), symlink-only (decl/use), both identical (real cursor, alias cursor, alias-opened-first), conflicting real-changed and alias-changed (both cursors, both opening orders), conflict repair and didClose recovery, interpolation decl/use origins under alias/conflict.
- Assertions: exact prepare ranges/placeholders, null prepare on conflicts, refused rename has no actionable edits, exact successful requested URI/ranges/text, byte-identical disk, unrelated document unchanged.

### Qualification (frozen implementation SHA d0d47fc8ed7e628d709a8ea6eb0fe85ee68029f7)
- Build/dev: `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` => PASS.
- New regression: `python3 tools/rename_m52_lsp_target_alias_check.py ./tmp/mtc-dev` => `RESULT PASS`; also PASS on `./build/stage2/mtc`.
- M5.2.5 preserved: `rename_m52_lsp_symlink_identity_check.py` PASS; `rename_m52_lsp_dirty_dep_check.py` RESULT PASS; `rename_m52_prepare_consistency_check.py` RESULT PASS; `rename_m52_provider_redirect_check.py` RESULT PASS (`$(pwd)/tmp/mtc-dev`); `rename_m52_zero_edit_refusal_check.py` RESULT PASS; `rename_m52_lsp_freshness_check.py` RESULT PASS.
- M5.2 tools: `rename_m52_origins_check.py` Failures: 0; `rename_m52_matrix_check.py` Failures: 0; `rename_m52_roots_check.py` PASS; `rename_m52_scope_check.py` PASS; `rename_m52_scale.py` PASS.
- LSP/E2E: `rename_lsp_check.py` PASS (wired subchecks); `rename_e2e_check.py` PASS (7/7); `lsp_conformance --bin ./tmp/mtc-dev` => `40 passed, 0 failed`.
- Rename/safe_write: `tmp/mtc-dev test projects/mtc/test/rename_test.mt projects/mtc/test/safe_write_test.mt -I . --timeout 120` => PASS.
- Memory/stress: `rename_memory_check.py` PASS (max growth 52 KiB); `rename_b6_memory_stress_check.py` PASS.
- Bootstrap: `flock /tmp/heavy-dev.lock tools/bootstrap.sh` => EXIT 0, fixed point (`stage2.c == stage3.c`), self-host `34 test file(s), 0 failed`.
- Compiler/stdlib: `build/stage2/mtc test projects/mtc -I . --timeout 120` => `34 test file(s), 0 failed`; `build/stage2/mtc test test/mt -I . --timeout 120` => `265 test file(s), 0 failed`.
- B5/B7: `bash tools/rename_b5_run_all.sh ./build/stage2/mtc` => PASS (no FAIL; tail includes `24 of 24`, fault injection `18/18 faults refused with zero edits, 2/2 controls exact, cache=stable`, counter `1001/1001 ... PASS`, cache isolation `virtual valid plan accepted True bad plan refused True / disk valid plan accepted True bad plan refused True`).
- Goldens (`--expect`, no re-record): `golden_diag` `mode=check files=415 changed=111 unrecorded=294 differ=0`; `golden_lint` `files=513 changed=217 unrecorded=90 differ=0`; `golden_format` `modes=3 files=720 changed=240 unrecorded=342 differ=0`; `golden_cli` `cases=301 golden=301 differ=0`.
- Format/lint: `mtc format --check` clean for touched files (`cursor.mt`, `query/rename.mt`); `mtc lint` clean (2 files); `git diff --check` clean.
- Guards: `tools/mtc-tools refactor_guard --check` => `ok`; `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (4 numeric/pre-existing ratchets only): duplicated lines 11885>11813, files>=2000 23>22, functions>=200 79>78, total code lines 217070>215929+0. No numeric baseline changes.

### Remaining structural deltas / notes
- Strict ratchet remains over baseline due accumulated numeric budget deltas (no baseline change; numeric budget decision deferred).
- Target-alias conflict proof is centralized in query rename; loader conflict detection remains intact (defense in depth). Candidate/open-path normalization avoids alias-stale workspace entries for the active target.
- No merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

## Follow-up (M5.2.7 structural consolidation / evidence repair, 2026-12-31)

- Baseline: `9142522d7c12c1162bce70d90dc133117278691a` (reviewed tip, docs/handoff from M5.2.6).
- Actual M5.2.6 implementation SHA (corrected): `d0d47fc8ed7e628d709a8ea6eb0fe85ee68029f7` (`fix(rename): reject conflicting target alias buffers in LSP rename`). The handoff previously cited a nonexistent SHA (`d0d47fcd104dc4adf87620553972f84f527398d0`); corrected in this follow-up.
- M5.2.7 implementation SHA 1 (code+tests/tools): `f18424158453df16758a31eee250dc9340dcbeb2` (`refactor(rename): consolidate M5.2 rename modules and wire alias checks`).
- M5.2.7 implementation SHA 2: `d57944076b9bf2694758cea4e052209913c7075c` (`refactor(rename): consolidate duplicate dependency and safe-write guards`).
- M5.2.7 implementation SHA 3 (final, frozen): `6f8b84dcdfcb10afd4f55fd885f97b5fe0d7d972` (`refactor(rename): break duplicate snapshot drift/refusal window`).
- Doc commit SHA: recorded by this handoff commit (see `git rev-parse HEAD` on the doc commit).

### Evidence repair
- Corrected nonexistent handoff SHA reference to the actual implementation SHA.
- Wired `tools/rename_m52_lsp_target_alias_check.py` into `tools/rename_lsp_check.py` alongside freshness, dirty-dep, symlink and prepare-consistency scripts; failures propagate.
- Hardened refusal helpers in `rename_m52_lsp_target_alias_check.py`, `rename_m52_lsp_dirty_dep_check.py`, and `rename_m52_lsp_symlink_identity_check.py` to reject actionable `changes`/`documentChanges` even when an error is present.

### Structural consolidation
- `query/rename.mt` kept as public orchestration; extracted coherent modules:
  - `projects/mtc/src/mtc/query/rename_scope.mt` (lexical block map, occurrence/binding sites, effective binding, collision/capture, role map).
  - `projects/mtc/src/mtc/query/rename_overlay.mt` (target identity, conflicting buffers, normalized overrides, workspace settings/opening).
  - `projects/mtc/src/mtc/query/rename_diff.mt` (deterministic diff construction).
  - `projects/mtc/src/mtc/query/rename_snapshot.mt` (dependency identity/structural proof; consolidated malformed-dependency duplicate).
  - `projects/mtc/src/mtc/query/rename_transaction.mt` (transaction readback/guarded restoration; unchanged).
- Removed redundant `ws.open_path` after `rename_workspace` in original and candidate analysis paths (normalized target overrides already guarantee target presence).
- Consolidated duplicated dependency-graph refusal proof in rename orchestration (`refuse_if_dependency_graph_unproven`).

### Qualification (final frozen SHA `6f8b84dcdfcb10afd4f55fd885f97b5fe0d7d972`, seed `9cfa81ac...6ed9`)
- Build: `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` => PASS (`289 compiled`, exit 0).
- Compiler suite: `flock /tmp/heavy-dev.lock timeout 600 bash -c 'ulimit -v 20000000; ./tmp/mtc-dev test projects/mtc -I . --timeout 120'` => EXIT 0, `34 test file(s), 0 failed`.
- Bootstrap fixed point: `flock /tmp/heavy-dev.lock tools/bootstrap.sh` => EXIT 0, fixed point YES (`build/stage2.c` == `build/stage3.c` sha256 `38871ddbb4552533ffc12324b32050a08a97cd212409087eff41712553a4a6bc`, 19588220 bytes), self-host `34 test file(s), 0 failed`.
- stdlib: `flock /tmp/heavy-dev.lock bash -c 'ulimit -v 20000000; timeout 1200 ./build/stage2/mtc test test/mt -I . --timeout 120'` => `265 test file(s), 0 failed`.
- B5/B7 run-all: `bash tools/rename_b5_run_all.sh ./build/stage2/mtc` => PASS (no FAIL/failed/ERROR lines); tail includes fault injection PASS, `1001/1001 ... PASS`, cache isolation PASS (`virtual valid plan accepted True bad plan refused True / disk valid plan accepted True bad plan refused True`).
- Goldens (no rerecord, stage2): diag `files=415 changed=111 unrecorded=297 differ=0`; lint `files=513 changed=217 unrecorded=93 differ=0`; format `modes=3 files=720 changed=240 unrecorded=345 differ=0`; cli `cases=301 golden=301 differ=0`.
- M5.2 scripts (all PASS on final SHA): origins Failures 0; matrix Failures 0; roots PASS; scope PASS; zero_edit_refusal PASS; provider_redirect PASS; dirty_dep PASS; freshness PASS; symlink_identity PASS; prepare_consistency PASS; target_alias PASS; rename_lsp_check PASS (wired); e2e PASS (7/7); scale PASS (interp n=1000 median 1.0436s); memory PASS; stress PASS.
- LSP conformance: `tools/mtc-tools lsp_conformance --bin ./tmp/mtc-dev` => `40 passed, 0 failed (40 cases)`.
- Format/lint: `tmp/mtc-dev format --check` clean for touched rename/query MT files; `lint` clean (4 files).

### Guard
- `tools/mtc-tools refactor_guard --check --strict --ratchet` (post-refactor, final SHA 6f8b84d): EXIT 1, FAIL (1)
  - `ratchet: total code lines 217112 > baseline 215929 + 0` (+1183; total-code budget deferred for owner review per task)
- Restored budgets: `duplicated lines`, `files >= 2000 code lines`, and `functions >= 200 lines` no longer fail (all were over baseline before this follow-up).
- Structural baseline/candidate JSON evidence (matching env, guard report): main=`{"files":254,"lines":257914,"dup_clusters":1807,"duplicated_lines":11813,"code_lines":215926,"functions_ge_200":78,"files_ge_2000":22,"dead_unused":2,"dead_test_only":7}` candidate=`{"files":259,"lines":259352,"dup_clusters":1807,"duplicated_lines":11813,"code_lines":217112,"functions_ge_200":78,"files_ge_2000":22,"dead_unused":2,"dead_test_only":7}` delta duplicated_lines=0, functions_ge_200=0, files_ge_2000=0, dead exports unchanged; only code_lines +1186 (deferred).

### Limitations / notes
- Duplication, oversized-file, and oversized-function budgets restored. Total-code growth remains deferred for owner review (per task). The +32 guard duplication delta was traced to duplicated snapshot drift/refusal windows in `query/rename.mt` and removed with behavior-preserving refactor.
- No merge, no release, no seed rotation, no numeric baseline changes, no M5.3.

## Final integration qualification (2026-12-31)

- Reviewed branch tip at start: `86c143af725dd8ede9a1098f744309f728eb7931` (`origin/feat/m5.2-local-rename-origins`).
- Reviewed/frozen implementation SHA (M5.2 code): `6f8b84dcdfcb10afd4f55fd885f97b5fe0d7d972`.
- Base/main at qualification: `1ea0a4631377e0548a7eed809bba0c2e5f713ddf` (`origin/main`, unchanged).
- Qualification SHA (code candidate; budget+comment changes only vs reviewed tip): `08e5a4ce4efbda036c3e273f73d7ef27a25fff0c`.
- Implementation equivalence check: `git diff --name-only 6f8b84dc..08e5a4c` => only `docs/handoff-m5.2.md`, `projects/mtc/src/mtc/query/rename_scope.mt` (comment-only), `tools/refactor_baseline.json` (authorized total_code threshold only). No semantic/code-path changes.

### Authorized structural-budget adjustment (only)
- `tools/refactor_baseline.json`: `sizes.total_code` `215929 -> 217112` (only numeric change; no other thresholds, duplication fingerprint, dead-export rule, exclusion, or growth allowance changed; no wholesale baseline regeneration).
- Comment fix (no semantic change): corrected stale comment preceding `BindingSite` in `projects/mtc/src/mtc/query/rename_scope.mt`.

### Final measured structural results
- Guard before adjustment: `refactor_guard --check --strict --ratchet` => FAIL (1) `ratchet: total code lines 217112 > baseline 215929 + 0`.
- Actual measured values at qualification: duplicated_lines `11813`, files>=2000 `22`, functions>=200 `78`, total_code `217112` (matches expected).
- Guard after authorized adjustment: `tools/mtc-tools refactor_guard --check --strict --ratchet` => `refactor_guard: ok` (exit 0).

### Required gates rerun on qualification candidate (08e5a4c)
- `git diff --check` => clean.
- Changed-file format/lint (rebuilt `tmp/mtc-dev` from current source with verified seed): `mtc format --check projects/mtc/src/mtc/query/rename_scope.mt` => already formatted; `mtc lint projects/mtc/src/mtc/query/rename_scope.mt` => clean.
- M5.2 regression scripts (all PASS): `rename_m52_origins_check.py` (Failures: 0), `rename_m52_matrix_check.py` (Failures: 0), `rename_m52_roots_check.py`, `rename_m52_scope_check.py`, `rename_m52_scale.py`, `rename_m52_provider_redirect_check.py` (absolute-path invocation), `rename_m52_zero_edit_refusal_check.py`, `rename_m52_lsp_dirty_dep_check.py`, `rename_m52_lsp_freshness_check.py`, `rename_m52_lsp_symlink_identity_check.py`, `rename_m52_lsp_target_alias_check.py`, `rename_m52_prepare_consistency_check.py`.
- Integrated rename LSP check: `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` => PASS.
- E2E: `python3 -B tools/rename_e2e_check.py ./tmp/mtc-dev` => PASS (7/7).
- LSP conformance: `tools/mtc-tools lsp_conformance --bin ./tmp/mtc-dev` => `40 passed, 0 failed (40 cases)`.

### Retained evidence (implementation unchanged; not rerun)
- Per M5.2.7 qualification record above (frozen impl 6f8b84d / branch 86c143af): bootstrap fixed point (`stage2.c == stage3.c`), compiler `34 test file(s), 0 failed`, stdlib `265 test file(s), 0 failed`, B5/B7 run-all PASS (fault injection 18/18 + 2/2 controls, counter 1001/1001, cache isolation PASS), goldens differ=0 (diag/lint/format/cli), memory/stress PASS. No executable compiler behavior changed by this integration commit (comment/baseline/docs only); full qualification rerun not required.

### Remaining limitations
- Total-code baseline was increased by the minimum authorized amount (+1183, 215929->217112) to cover the reviewed M5.2 implementation footprint; other ratchet dimensions remain at baseline (duplicated_lines/files>=2000/functions>=200 unchanged).
- No merge/release/seed rotation/M5.3 performed as part of this qualification record; integration/merge is handled by the follow-up merge step.
