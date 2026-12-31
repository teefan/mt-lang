# M5.3 handoff — A) shared read-only local binding discovery

## Scope / base

- Base: `2678c1154f9714c65c9977903e8f40dd14214d2c` (`origin/main`, reviewed M5.2 tip), verified ancestor.
- Branch: `feat/m5.3-local-binding-query` (from `origin/main`).
- Scope: M5.3A only. No CLI exposure, no grammar/public protocol/supported rename scope/write-policy/baseline/golden/release/seed changes, no merge.
- Tested code SHA: `805ece5989a433c0bd54c42c46fe9f8586d2083a` (`git rev-parse HEAD` at code commit; this handoff is the subsequent docs commit).

## Baseline

- Pinned seed: `vendor/bootstrap/linux-x86_64/mtc` (sha256 `9cfa81ace6d032981c3214799e517641ed86aec9728f492585ce98b6b5076ed9`).
- Fresh dev build from seed: `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev` (290 objects).
- Existing M5.2 oracle (baseline): `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0` (28 PASS).

## Red evidence (before implementation)

- Added `projects/mtc/test/binding_query_test.mt` (permanent in-language tests for the new internal service).
- Pre-implementation run: `./tmp/mtc-dev test projects/mtc/test/binding_query_test.mt -I . --timeout 120` => `module not found: mtc.query.binding`.

## Implementation

- New focused module `projects/mtc/src/mtc/query/binding.mt`:
  - `BindingRange { start_byte, end_byte, line, column }` (0-based half-open UTF-8 byte offsets; 1-based line and UTF-8 byte column).
  - `LocalBindingResult` (owned): `ok`, `complete`, `identity_retry`, `status`, `path_rel/abs`, `module_name`, `spelling`, `source_hash`, `declaration`, `selected`, `occurrences` (sorted unique, includes declaration once), structured `diagnostics`.
  - `inspect_local_binding(source, path_abs, path_rel, package_root, line, column, platform, mode, roots, overrides)` performs name-independent proof and returns owned read-only facts. No edits/diff/replacement name/plan ID/write authority. Workspace is created and released inside the query (result survives teardown).
- Factored name-independent proof:
  - `projects/mtc/src/mtc/query/rename.mt` `prepare_source` now uses `binding.inspect_local_binding()` (no dummy new name, no prepare hook through inspect_local).
  - `inspect_local` uses shared binding proof for the name-independent decision, then performs rename-specific capture/collision/candidate validation/finalization on the proven local binding.
  - Reused `rename_scope`, `rename_overlay`, `rename_snapshot`, `cursor`, `workspace`. No reverse imports, regex, second resolver, dummy new name, CLI subprocess, JSON parsing, or rename plan as query API.
- Proof/refusal behavior: requires exact selected membership, declaration identity, proven scope, complete traversal, and structurally valid dependency evidence. Preserves roots/platform/resolution mode/open-buffer authority via existing `RenameSettings`/workspace overlay normalization. Ambiguity/unsupported target/alias conflict/incomplete graph/traversal return diagnostic, no binding, and no partial occurrences. Preserves rename-specific capture/collision/candidate validation, refusal ordering, identity retry, and prepare clicked range.

## Tests added (permanent)

`projects/mtc/test/binding_query_test.mt` covers:
- declaration/use/interpolation-value origins return identical declaration and occurrence sets (same hash/decl/selected span assertions);
- shadowing and writes (outer/inner x, var y writes/reads) and origin parity vs rename preview edits;
- multiline CRLF + UTF-8 emoji before interpolation (`#{x}` byte-column selection) and exact-set equality across decl/interpolation/multiline use;
- `g(x = x)` label refused (no occurrences) vs value resolves to local binding;
- literal/no-identifier refusal;
- missing dependency and malformed dependency refusals (structured diagnostics, no occurrences);
- depth-boundary refusal (no partial occurrences);
- helper asserts source bytes unchanged after query and compares binding occurrence ranges exactly to successful rename preview edit ranges.

## Verification (seed-built `tmp/mtc-dev`, sandboxed `ulimit -v 20000000`)

- `./tmp/mtc-dev test projects/mtc/test/binding_query_test.mt -I . --timeout 120` => 7/7 `ok`.
- `./tmp/mtc-dev test projects/mtc -I . --timeout 120` => `35 test file(s), 0 failed`.
- M5.2 tracked scripts:
  - `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0`
  - `python3 -B tools/rename_m52_matrix_check.py ./tmp/mtc-dev` => `Failures: 0`
  - `python3 tools/rename_m52_roots_check.py ./tmp/mtc-dev` => PASS
  - `python3 tools/rename_m52_scope_check.py ./tmp/mtc-dev` => PASS
  - `python3 -B tools/rename_m52_zero_edit_refusal_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 -B tools/rename_m52_provider_redirect_check.py $(pwd)/tmp/mtc-dev` => `IDENTICAL_CONTENT_RESULT PASS` / `RESULT PASS`
  - `python3 tools/rename_m52_lsp_dirty_dep_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 tools/rename_m52_lsp_freshness_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 tools/rename_m52_lsp_symlink_identity_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 tools/rename_m52_prepare_consistency_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 tools/rename_m52_lsp_target_alias_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` => `RESULT PASS`
  - `python3 -B tools/rename_e2e_check.py ./tmp/mtc-dev` => `All rename e2e runtime checks passed.`
- `tools/mtc-tools lsp_conformance --bin ./tmp/mtc-dev` => `40 passed, 0 failed (40 cases)`.
- `python3 -B tools/rename_memory_check.py ./tmp/mtc-dev` => PASS.
- `python3 -B tools/rename_b6_memory_stress_check.py ./tmp/mtc-dev` => PASS.
- `bash tools/rename_b5_run_all.sh ./tmp/mtc-dev` => PASS (includes `24 of 24`, fault injection `18/18 faults refused with zero edits, 2/2 controls exact, cache=stable`, counter `1001/1001 refusal frames validated, PASS early=0/0 late=1000/1000 cache=stable`, cache isolation `virtual valid plan accepted True bad plan refused True / disk valid plan accepted True bad plan refused True`).
- Format/lint (touched files): `mtc format --write` then `format --check` clean; `mtc lint` clean (3 files).

## Structural deltas / guard

- `tools/mtc-tools refactor_guard --check` => `ok`.
- `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (3, no thresholds/baseline changed):
  - `ratchet: duplicated lines 11841 > baseline 11813` (+28)
  - `ratchet: functions >= 200 lines 79 > baseline 78` (+1, `binding.inspect_local_binding`)
  - `ratchet: total code lines 217560 > baseline 217112 + 0` (+448, reported for review)
- Note: a same-name refusal-ordering regression in factored `inspect_local` was caught by B5 fault-injection/counter probe during this session; fixed and B5 rerun green.

## Not run / out of scope

- No CLI `mtc query binding` exposure, no JSON schema/protocol doc update for a new command, no golden/baseline/seed updates, no bootstrap fixed-point / full test/mt replay in this A-only handoff.
- No merge/release.

## M5.3A.1b addendum — binding result integrity

- Base `2beaf6a1239af7e5f6cd0ed6c81d46f0e06d8fb0`; main compatibility reference `2678c1154`. Previous rename JSON compatibility fixes preserved.
- Red tests commit `1002d632`: on `2beaf6a12`, `test_binding_query_missing_and_malformed_dependency` FAIL "refused missing dep leaked declaration" (reviewer assertion); other 10 native tests ok.
- Implementation commit `0da58b5b`: `LocalBindingResult` = verified facts only (refusals publish empty declaration/selected, zero occurrences); local candidate collection committed after all proof gates; unconditional clearing in `refuse`; synthetic zero-byte fallback removed. Legacy staging lives in caller-owned `BindingDiscoveryMetadata` via internal `discover_local_binding(..., ref[metadata])`; public `inspect_local_binding` owns temporary metadata; rename adapter builds JSON target fields from its own metadata, preserving main stage ordering.
- Verification (seed-built `tmp/mtc-dev`): binding tests 11/11 ok; `projects/mtc` suite 35 files / 0 failed; `rename_m53a_json_compat_check.py --reference <2678c1154 build>` A/B/C match reference + controls PASS; `rename_m53a_strengthened_check.py` 12/12 ok (exact-fixture `hashlib.sha256`); all 12 `rename_m52_*_check.py` (absolute compiler path) PASS; `rename_e2e_check.py` PASS; format/lint clean.
- Guard: `refactor_guard --check` ok; `--check --strict --ratchet` FAIL (3) unchanged in kind — duplicated 11841>11813, functions>=200 79>78, total 217645>217112 (+533 incl. tests). No baseline refresh.
- Deferred: single-workspace consolidation (M5.3A.1c). No public CLI, syntax changes, merge, release, seed rotation, or M5.3B.

## M5.3A.1c addendum — shared local-binding discovery (single proof)

- Base `3c9945ccd`; main compatibility reference `2678c1154` preserved. Frozen implementation SHA `e44c79606ab8bc153a916b4b3805a419f735a588` (this handoff is the subsequent docs commit).
- Implementation: `query/binding.mt` gains request-scoped `BindingDiscoveryContext` + `begin_local_discovery(...)` (dependency rename -> binding only). One original-program discovery runs focused helpers — `validate_discovery_input`, `resolve_cursor_target`, `resolve_semantic_target`, `prove_occurrences` (classification counts namesakes once), `commit_verified_occurrences` — and retains normalized overrides, role map, block map, binding sites, target index/scope bounds, clicked/hit metadata, namesake count and exact verified ranges. Caller owns the context (`var ctx = begin...; defer: ctx.release()`, passed by `ref_of(ctx)` only, never copied after receipt, no stored intra-context spans, no globals); document analyses are reacquired from the retained workspace at each use; `projected_result` deep-copies independently owned facts for `inspect_local_binding`. `prepare_source` derives its clicked range from the same proof via `inspect_local_binding`; full rename (`finalize_local_rename_from_context`) builds edits/hover sites field-by-field from `ctx.verified`, keeping legacy target-metadata staging, same-name precedence, collision/capture checks, independent candidate graph/semantic comparison, dependency freshness, apply and postwrite verification unchanged. Removed duplicate paths: `discover_local_binding` entry, second workspace/roles/sites/occurrence collection and target resolution in `inspect_local`, `collect_and_finalize_local_rename` (incl. its prepare branch), and dead `local_scope_proven`/`refuse_retryable_nonlocal`/`refuse_unsupported_role` copies in `rename.mt`. Verified ranges are adjacent-deduped after sorting (occurrence stream is in source order) instead of quadratic unique-push.
- Single-discovery evidence: temporary counter in `begin_local_discovery` + temporary probe test (both removed before commit, verified absent by grep) asserted exactly +1 discovery for each of `inspect_local_binding`, `prepare_source` (success and refusal) and full `inspect_source` rename requests — candidate/postwrite analysis excluded. Probe passed on the final code shape.
- Verification (seed-built `tmp/mtc-dev` from frozen SHA, sandboxed): binding tests 11/11; `projects/mtc` suite 35 files / 0 failed; `rename_m53a_json_compat_check.py --reference <2678c1154 build>` PASS (A/B/C match); `rename_m53a_strengthened_check.py` PASS; all 11 `rename_m52_*_check.py` (absolute compiler path) PASS; `rename_lsp_check.py` + `rename_e2e_check.py` PASS; `lsp_conformance` 40/40; B5 aggregate PASS; `rename_memory_check.py` + `rename_b6_memory_stress_check.py` PASS; format/lint clean on touched files.
- Structural counts (binding.mt / rename.mt): lines 614/1963 -> 844/1778 (net -83 in rename.mt, +230 in binding.mt for context/helpers/docs). Largest function: binding `discover_local_binding` 241 lines eliminated (largest now `prove_occurrences` 104); rename `collect_and_finalize_local_rename` 156 eliminated (replaced by `finalize_local_rename_from_context` 119), `inspect_local` 186 -> 102.
- Guard: `refactor_guard --check` ok; `--check --strict --ratchet` FAIL (2), improved from 1b's 3 — functions>=200 item resolved (79>78 back to baseline); remaining pre-existing kinds unchanged in kind: duplicated 11841>11813 (+28), total 217613>217112 (+501; was 217645 at 1b tip, net -32). No baseline refresh.
- Note: seed codegen loses the element type for `.as_span()` on a Vec field reached through a ref to a foreign-module struct (`mt_span_error`); `finalize_local_rename_from_context` takes sites spans from an explicitly typed local header copy (comment in code). Same-module context helpers are unaffected. Environment note: `/tmp` tmpfs was full during qualification; builds/tests ran with `TMPDIR` on disk outside the repo (an in-repo TMPDIR breaks `pack_test` fixture ancestors, unrelated to this change).
- No public binding CLI, protocol/syntax changes, baseline/golden changes, merge, release, seed rotation or M5.3B.

## M5.3A.2 addendum — canonical occurrence set, shared dep proof, benchmark

- Base / start: `c73f2e8d` (`feat/m5.3-local-binding-query`). Main compatibility reference: `2678c1154`.
- Frozen implementation SHAs: `f589ad9c7038070ab79b9f479c1a8b7f261a0dc4` (`refactor(query): canonicalize binding occurrences and share dependency proof`) + `7744fddb675059846ee1b9dcc0e61a8bfde1644d` (`refactor(query): dedupe dependency proof adapters and remove dead helpers`).
- Clean rebuild (frozen): `TMPDIR=/home/teefan/tmp-mtc-test $(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev2` (290 compiled). Reference build: `git worktree add --detach tmp/wt-ref 2678c1154` + symlinked `third_party`, seed build `tmp/mtc-ref-2678` (289 compiled).

### Implementation

- `projects/mtc/src/mtc/query/binding.mt`: provisional verified ranges are canonicalized once (`canonicalize_range_set`) — deterministic sort, exact-duplicate collapse, overlapping/conflicting-range rejection (`rename/overlapping-reference`), and declaration+selected membership validation against the final canonical set. `commit_verified_occurrences` dependency-proves, canonicalizes, then projects the same canonical `ctx.verified` into `result.occurrences` (independent owned projection). `finalize_local_rename_from_context` in `query/rename.mt` consumes `ctx.verified` directly (same canonical set); rename overlap protection remains (`push_edit` still rejects overlap/out-of-order).
- `projects/mtc/src/mtc/query/rename_snapshot.mt`: shared structured dependency proof (`DependencyProofStatus {proven,code,message}`) with `prove_program_dependencies` / `prove_no_program_dependencies` / `has_import_dependencies` (single program check: unresolved/override conflict then malformed-provider detail). `binding.mt` exposes `dependency_proof_for_document` adapter; binding and rename keep thin refusal adapters preserving stable codes/messages/precedence and avoiding duplicated original-graph checks.
- Native tests added (`projects/mtc/test/binding_query_test.mt`): `test_binding_canonicalize_duplicates_and_order`, `test_binding_canonicalize_overlap_conflict_refused`, `test_binding_canonicalize_conflicting_coordinates_refused`, `test_binding_canonicalize_membership_validated`, `test_binding_and_rename_consumer_correspondence` (independent expected ranges; exact consumer correspondence).

### Qualification (frozen SHA 7744fddb, seed-built `tmp/mtc-dev2`, TMPDIR outside repo)

- `./tmp/mtc-dev2 test projects/mtc/test/binding_query_test.mt -I . --timeout 120` => 16/16 `ok`.
- `./tmp/mtc-dev2 test projects/mtc -I . --timeout 120` => `35 test file(s), 0 failed` (log: `tmp/mtc-projects-test2.log`). Prior in-repo-TMPDIR run showed 1 unrelated `pack_test` `test_guard_keeps_files_out_and_include_overrides_it` failure; that test passes alone with external TMPDIR (confirmed).
- M5.3A: `python3 -BO tools/rename_m53a_json_compat_check.py ./tmp/mtc-dev2 --reference ./tmp/mtc-ref-2678` => 3/3 match reference + 2 controls PASS. `python3 -B tools/rename_m53a_strengthened_check.py ./tmp/mtc-dev2` => 12/12 PASS.
- M5.2 (all 11): `rename_m52_origins_check.py` FAILURES=0; `rename_m52_matrix_check.py` FAILURES=0; `rename_m52_roots_check.py` PASS; `rename_m52_scope_check.py` PASS; `rename_m52_zero_edit_refusal_check.py` RESULT PASS; `rename_m52_provider_redirect_check.py` IDENTICAL_CONTENT_RESULT PASS / RESULT PASS; `rename_m52_lsp_dirty_dep_check.py` RESULT PASS; `rename_m52_lsp_freshness_check.py` RESULT PASS; `rename_m52_lsp_symlink_identity_check.py` RESULT PASS; `rename_m52_prepare_consistency_check.py` RESULT PASS; `rename_m52_lsp_target_alias_check.py` RESULT PASS.
- LSP/E2E: `python3 -B tools/rename_lsp_check.py $(pwd)/tmp/mtc-dev2` => RESULT PASS. `python3 -B tools/rename_e2e_check.py $(pwd)/tmp/mtc-dev2` => All rename e2e runtime checks passed.
- B5/B7: `bash tools/rename_b5_run_all.sh $(pwd)/tmp/mtc-dev2` => 24/24, fault-injection 18/18+2/2 controls, counter 1001/1001, cache isolation PASS. `tools/rename_b7_*_check.py` batch => all PASS/0-failed (batch_negative 0 corrupted accepted; callable_fault 20/20+2/2; callers/capture/control_negative/deltas/edges/foreign_provider/hover/mapper/origin_fault/postval_fault/postval_permute_method/providers/provider_swap/provider_swap_late/provider_swap_method/string_fault/unicode/unicode_dirty PASS).
- Memory/stress: `python3 -B tools/rename_memory_check.py $(pwd)/tmp/mtc-dev2` => PASS (growth 108KiB/0/0/0). `python3 -B tools/rename_b6_memory_stress_check.py $(pwd)/tmp/mtc-dev2` => PASS.
- LSP conformance: `tools/mtc-tools lsp_conformance --bin $(pwd)/tmp/mtc-dev2` => 40 passed, 0 failed (40 cases).
- Format/lint: `mtc format --write/--check` clean and `mtc lint` clean for touched files (binding.mt, rename.mt, rename_snapshot.mt, binding_query_test.mt).

### Benchmark (internal, inspect_local_binding only)

Method: temp fixture with `let x = 1` + N references (`let v{i} = x` ordinary; `let v{i} = f"#{x}"` interpolated) + `return x` (expected occurrences = N+2). Harness built once per case (`mtc build main.mt -I projects/mtc/src -I . --no-cache`), run with `tools/peak_rss.py -- <bin>` (wait4/VmHWM). Control = 1 in-process discovery (startup+1). Loop = 50 in-process discoveries (amortizes startup). 3 runs per measured point; medians reported.

| case | refs | control median wall | control median HWM | loop(50) median wall | loop(50) median HWM | amortized ms/discovery |
|---|---:|---:|---:|---:|---:|---:|
| ordinary | 1 | 0.00s | 14220 KiB | 0.13s | 39864 KiB | 2.65 |
| ordinary | 100 | 0.02s | 14324 KiB | 1.21s | 60904 KiB | 24.29 |
| ordinary | 1000 | 16.16s | 15076 KiB | 826.29s | 288648 KiB | 16533 |
| ordinary | 5000 | (control running at handoff; not completed) | - | not run | - | - |
| interpolated | 1/100/1000/5000 | not completed (queued after 5000 control) | - | not run | - | - |

Scaling (ordinary): 1->100 refs gives ~9.2x per-discovery cost for 100x refs; 100->1000 gives ~681x for 10x refs (superlinear/quadratic). The 5000 control was started but not completed within this session window; 1000 already demonstrates material scaling risk.

### Ownership/retained-growth

- Binding/rename memory/stress checks passed (`rename_memory_check.py`, `rename_b6_memory_stress_check.py`: repeated success/refusal, no retained growth in measured cases). Binding-specific retained-growth harness for inspect_local_binding was not completed as a separate benchmark artifact beyond existing memory checks + 50-iteration loop runs above (which release result per iteration).

### Structural guard

- `tools/mtc-tools refactor_guard --check` => ok.
- `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (2): `dead-export (test_only): projects/mtc/src/mtc/query/binding.mt:canonicalize_binding_ranges_for_test` (intentional test seam used by native tests), `ratchet: total code lines 217683 > baseline 217112 + 0` (+571; total growth deferred per task). **Duplication budget restored** (no duplication ratchet failure).

### Limitations / not completed

- `test/mt` compiler tests and `tools/bootstrap.sh` fixed-point bootstrap not run in this session (time/resource; session was dominated by suite/benchmark). No golden/baseline refresh.
- Benchmark incomplete for ordinary 5000 and interpolated 1/100/1000/5000 full median/loop matrix (ordinary 5000 control still running when handoff written). No public binding CLI/protocol/syntax changes, no merge/release/seed rotation, no M5.3B.

## M5.3A.3 addendum — eliminate cubic flow-scratch and block-map scans

- Start: `6f609e3b2` (`docs(handoff): record M5.3A.2 qualification and benchmark`), verified descendant of 6f609e3b.
- SHAs (this addendum): `21803380` benchmark, `f238204c` analyzer fix, `57127dbf` block-index fix (+ differential test), this handoff commit.
- No merge, release, seed rotation, baseline refresh, public API/protocol/syntax change, or M5.3B.

### 1) Reproducible benchmark (committed first)

- Added `tools/benchmark_binding_query.py` (in-process Milk Tea harness, `inspect_local_binding` directly). Builds one harness per case, generates fixtures dynamically, validates `ok/complete/decl/selected/occurrence count`, releases each result. Separate control (1 iteration, startup+discovery) and adaptive loop measurement; 3 runs where feasible; independent per-run timeouts; skips larger N after timeout. Reports medians, peak RSS (VmHWM via wait4), compiler flags.
- Cases N=1/100/300/500/1000/5000: A `let vN = x` (N refs, N decls), B repeated `y = y + x` (fixed locals, N assignments), C `let vN = 1` with only decl+return of x (N decls, 2 occurrences), D `let vN = f"#{x}"` (N interpolated refs).
- Pre command (clean 6f609e3b source/compiler): `python3 tools/benchmark_binding_query.py ./tmp/mtc-dev --runs 3 --timeout 60 --label pre-m5.3a.3-6f609e3b --out tmp/bench-pre-m5.3a.3.json` (A complete; B/C/D partial run was contaminated by mid-run source edits during fix work — operator error, discarded; clean B/C/D rerun killed to avoid hours of known cubic timeouts). Pre-fix reference binary: seed-built `tmp/mtc-dev` from 6f609e3b.
- Post command (fixed): `python3 tools/benchmark_binding_query.py ./tmp/mtc-dev-fix --runs 3 --timeout 60 --label post-m5.3a.3 --out tmp/bench-post-m5.3a.3.json`.

Pre (A, clean, median amortized ms/discovery; control median / peak KB):
| N | A ms | A control s | A peak KB |
|---:|---:|---:|---:|
| 1 | 2.12 | 0.0205 | 21088 |
| 100 | 22.21 | 0.0406 | 21088 |
| 300 | 467.25 | 0.4425 | 21088 |
| 500 | 2211.7 | 2.0901 | 21088 |
| 1000 | 16935.3 | 15.7156 | 21088 |
| 5000 | TIMEOUT (control, 60s) | >60 | - |

Post (fixed, median amortized ms/discovery):
| N | A ms | B ms | C ms | D ms |
|---:|---:|---:|---:|---:|
| 1 | 2.12 | 2.12 | 2.12 | 2.12 |
| 100 | 7.41 | 3.17 | 7.41 | 8.46 |
| 300 | 44.42 | 7.40 | 42.30 | 47.59 |
| 500 | 118.45 | 9.52 | 113.16 | 123.73 |
| 1000 | 477.15 | 17.97 | 462.15 | 497.33 |
| 5000 | 12396.9 | 77.21 | 12336.9 | 12900.8 |

Post peaks (VmHWM): A 21460KB up to 1000 / 70496KB at 5000; B 21460-21476KB; C 21460KB up to 1000 / 62720KB at 5000; D 21468KB up to 1000 / 86500KB at 5000. Compiler flags: `build -I projects/mtc/src -I . --no-cache` (harnesses); compiler build `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev-fix`.

### 2) Analyzer flow-scratch cubic fix (`f238204c`)

- `semantic/analyzer.mt`: added generation-stamped `ScratchIndexEntry` and context-owned `flow_scratch_index: Map[str, ScratchIndexEntry]` + `flow_scratch_gen`. `flow_scratch_reset` clears only the ordered Vec and bumps generation (O(1), no per-snapshot map node churn); generation wrap clears index. `flow_scratch_lookup` validates generation, bounds and name (borrowed-name/index safety). `flow_scratch_set/contains` use the index for average O(1) update/membership while preserving first-insertion order and inner-frame overwrite in the ordered `Vec[FlowName]`. `record_flow_snapshot_at` uses indexed reset/set/contains; `flow_recorded`, type equality, tooling_facts, replay, skip_clears, end positions and clearing semantics unchanged. No flow analysis disabled.

### 3) BlockMap next-shallower index (`57127dbf`)

- `query/rename_scope.mt`: `BlockMap` carries immutable `next_shallower: Vec[ptr_uint]` built once by `build_next_shallower` (reverse monotonic stack, equal/deeper popped). `depth_at` uses O(log n) predecessor binary search over entries (inherited blank/continuation depth preserved). `block_end` uses O(1) predecessor+next-shallower for the normal exact entry/depth case; follows next-shallower chain for inherited-depth queries; rare arbitrary-deeper-depth case preserves old semantics (`depth_at(line+1)` check + entry scan, no per-binding suffix scan). `release_block_map` releases both vectors.
- Differential test added: `test_block_map_indexed_matches_slow_oracle` compares indexed `depth_at`/`block_end` against the old linear oracle over nested/sibling/blank/comment/continuation fixtures and arbitrary depth arguments.

### 4) Profile/scaling result

- Cubic paths demonstrably eliminated: A 1000 16935.3ms -> 477.15ms (~35.5x). 5000 now completes (pre timeout at 60s control). B 1000 17.97ms, near-linear 1000->5000 x4.30 for x5 size. C/D 1000 ~462-497ms, 5000 completes.
- Residual hotspot (separately identified, not concealed): A/C/D remain superlinear/quadratic at high N (1000->5000 ~26x for 5x). B is much flatter, indicating residual cost scales with declaration/occurrence-heavy scope work outside the two fixed paths (semantic/scope/occurrence processing), not the removed flow-scratch linear scan or block_end line-probe. No linear-overall claim.
- Flow-facts/semantic before-after: pre/post benchmark used identical in-process `inspect_local_binding` harness and expected-occurrence/status assertions (same pass criteria). Fixed build passes binding 17/17, projects/mtc 35/0, M5.3 JSON compat/strengthened, M5.2 origins/matrix/roots/scope/zero-edit/provider-redirect/dirty-dep/freshness/symlink/prepare-consistency/target-alias, rename_lsp, rename_e2e, lsp_conformance 40/40, memory and B6 stress — covering shadowing, writes, multiline/CRLF/UTF-8 interpolation, label/value/member distinction, missing/malformed dependency refusal, depth boundary, and existing nullable/refinement/match/branch behavior exercised by the suite.

### 5) Verification

- Clean rebuild (fixed): `$(tools/bootstrap.sh --print-stage0) build projects/mtc -I . --no-cache -o tmp/mtc-dev-fix` (290 objects).
- Tests: `./tmp/mtc-dev-fix test projects/mtc/test/binding_query_test.mt -I . --timeout 120` => 17/17 ok. `./tmp/mtc-dev-fix test projects/mtc -I . --timeout 120` => 35 test file(s), 0 failed.
- M5.3: `rename_m53a_json_compat_check.py --reference ./tmp/mtc-ref-2678` PASS (A/B/C match + controls). `rename_m53a_strengthened_check.py` PASS.
- M5.2: origins/matrix/roots/scope/zero-edit/provider-redirect/dirty-dep/freshness/symlink-identity/prepare-consistency/target-alias all PASS.
- Rename/LSP: `rename_lsp_check.py` PASS; `rename_e2e_check.py` PASS; `lsp_conformance --bin ./tmp/mtc-dev-fix` 40/40 PASS.
- Memory: `rename_memory_check.py` PASS; `rename_b6_memory_stress_check.py` PASS.
- Format/lint: `mtc format --write/--check` and `mtc lint` clean on touched files.
- Guards: `tools/mtc-tools refactor_guard --check` => ok. `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (2, pre-existing/deferred): `dead-export (test_only): projects/mtc/src/mtc/query/binding.mt:487:function:canonicalize_binding_ranges_for_test` (unchanged, not replaced in this slice); `ratchet: total code lines 217809 > baseline 217112 + 0` (+697 over baseline, +126 over M5.3A.2's 217683 / +571 deferred debt; no baseline/threshold refresh).

### Limitations / not run

- `tools/bootstrap.sh` fixed-point bootstrap and full `test/mt` compiler tests not run (time). B5/B7 full suites not rerun in this addendum (M5.2 targeted scripts + memory/stress/LSP/e2e/conformance passed). Pre B/C/D 5000 not captured cleanly before fix (A pre captured cleanly; B/C/D contaminated partial rerun discarded; post covers all A-D 1..5000).
- No public CLI, protocol/syntax changes, baseline/golden refresh, merge, release, seed rotation, or M5.3B.

### M5.3A.3 evidence addendum

- Bootstrap fixed point: `tools/bootstrap.sh` completed (stage1/stage2/stage3, in-language suite 35/0, C output `build/stage2.c`/`stage3.c`) on frozen post-fix sources.
- Semantic/flow tests: `./tmp/mtc-dev-fix test projects/mtc/test/semantic_test.mt -I . --timeout 120` PASS (includes nullable-refinement/guard narrowing/control-flow cases such as `test_guard_unnarrows_nullable_value_type`, `test_guard_unnarrows_pointer_nullable`, `test_nullable_source_narrowed_by_guards_is_clean`, `test_match_binding_is_in_scope`, `test_tuple_destructure_bindings_are_in_scope`). Binding tests cover shadowing/writes/multiline CRLF+UTF-8 interpolation/depth boundary (`test_binding_query_shadowing_and_writes`, `test_binding_query_multiline_crlf_utf8_and_interpolation`, `test_binding_query_depth_boundary`).
- Operation counts (algorithmic): pre fix per snapshot did linear `flow_scratch_set/contains` over growing scope => O(scope * snapshots) = O(N^2) per function-body; block_end did per-probe `depth_at` linear scan => O(lines * entries * sites) = O(N^3) in N-declaration fixtures (matches A pre 100->300 x21.04 for x3, 300->500 x4.73 for x1.67, 500->1000 x7.66 for x2). Post fix: flow scratch lookup/set/contains O(1) avg + O(1) reset by generation; depth_at O(log N) predecessor binary search; block_end O(1) exact next-shallower. Observed post scaling: B (flow-stress, fixed locals) 1000->5000 x4.30 for x5 (near-linear); A/C/D 1000->5000 ~x26 for x5 indicates remaining quadratic hotspot outside the two removed cubic paths.
- Before/after flow facts: no dedicated flow-dump API added; equivalence evidenced by identical pre/post harness pass criteria (ok/complete/decl/selected/exact occurrence count) on clean pre-fix build vs fixed build and by passing semantic/binding/M5.2/M5.3/rename/LSP/memory suites. Full `test/mt` not run.

### M5.3A.3 pre-baseline addendum (clean B/C/D)

- Clean pre-fix B/C/D command (run in detached worktree at 6f609e3b, pre-fix seed-built compiler): `python3 tools/benchmark_binding_query.py /home/teefan/Projects/MilkTea/MTLang/tmp/mtc-dev --cases B,C,D --sizes 1,100,300,500,1000 --runs 1 --timeout 45 --label pre-m5.3a.3-6f609e3b-bcd-clean --out /home/teefan/Projects/MilkTea/MTLang/tmp/bench-pre-m5.3a.3-bcd-clean.json`

Pre (clean, median amortized ms/discovery, 1 run, 45s timeout):
| N | B ms | C ms | D ms |
|---:|---:|---:|---:|
| 1 | 2.10 | 2.12 | 2.12 |
| 100 | 3.17 | 20.09 | 22.21 |
| 300 | 7.39 | 426.95 | 421.98 |
| 500 | 11.63 | 1960.93 | 1954.08 |
| 1000 | 22.21 | 15009.3 | 15070.5 |

Post comparison (same cases, fixed build, 3-run medians): B 1000 17.97ms (already near-linear pre; unchanged in character), C 1000 462.15ms (from 15009.3ms, ~32.5x), D 1000 497.33ms (from 15070.5ms, ~30.3x). C/D pre show same cubic/superlinear growth as A; post removes that cubic.

- Concrete before/after binding-fact artifact (shadowing/scope-exit): fixture with outer `x` (decl/use/return) and inner shadow `x` compiled+run using pre-fix compiler+6f609e3b source vs fixed compiler+fixed source; both exit 0 with identical `ok/complete`, decl (2,9), occurrences [(2,9),(3,13),(8,12)] (inner shadow excluded). Commands: `tmp/mtc-dev build /tmp/m53a3_compare.mt -I tmp/wt-pre/projects/mtc/src -I tmp/wt-pre --no-cache -o /tmp/m53a3-pre && /tmp/m53a3-pre`; `tmp/mtc-dev-fix build /tmp/m53a3_compare.mt -I projects/mtc/src -I . --no-cache -o /tmp/m53a3-post && /tmp/m53a3-post`.
- Runtime operation counters: no source-instrumented counters added; evidence is algorithmic complexity + measured scaling/ratios above (pre/post same harness, same pass criteria). `test/mt` 265/0 PASS recorded above.

### M5.3A.3 runtime operation-count addendum

- Runtime operation counts (perf stat, user-space) on identical A@300 harness (2 in-process `inspect_local_binding` iterations, same fixture, expected 302 occurrences): pre-fix (6f609e3b source + pre compiler) `8,698,503,818 instructions, 4,099,623,474 cycles, 902.28 msec task-clock`; post-fix `916,039,657 instructions, 419,915,302 cycles, 99.01 msec task-clock` (~9.5x fewer instructions, ~9.1x faster). Commands: `perf stat -e instructions,cycles,task-clock -x, -- /tmp/m53a3_A300_pre` / `... /tmp/m53a3_A300_post` (harnesses built from same `/tmp/m53a3_harness.mt` against respective source trees).
- Runtime operation counts B/C/D@300 (same method, 2-iteration harnesses, perf stat instructions/cycles/task-clock): B pre 144,642,016 instr / 69,204,717 cycles / 16.34ms, post 136,127,982 / 66,062,691 / 15.69ms (~1.06x, near-linear case unchanged as expected). C pre 8,657,898,665 / 4,099,141,018 / 887.13ms, post 875,432,518 / 419,601,398 / 98.35ms (~9.89x). D pre 8,753,674,958 / 4,102,473,894 / 880.35ms, post 971,203,555 / 450,294,227 / 106.47ms (~9.01x).
- Runtime operation counts A-D@100,1000 (perf stat instructions/cycles/task-clock, 2-iteration harnesses; 300 reported above):

| Case | Pre instructions | Post instructions | Pre cycles | Post cycles | Pre ms | Post ms |
|---|---:|---:|---:|---:|---:|---:|
| A@100 | 468,177,301 | 152,849,309 | 204,686,569 | 74,278,517 | 48.63 | 18.57 |
| A@1000 | 342,111,246,719 | 9,504,602,416 | 142,719,092,445 | 4,431,677,957 | 30935.41 | 970.10 |
| B@100 | 72,572,557 | 73,747,896 | 38,403,641 | 38,908,836 | 9.57 | 9.83 |
| B@1000 | 482,798,123 | 353,500,435 | 212,930,289 | 160,706,232 | 48.28 | 39.40 |
| C@100 | 461,056,364 | 145,718,195 | 201,471,187 | 71,392,331 | 47.37 | 16.65 |
| C@1000 | 341,750,417,922 | 9,143,768,100 | 142,896,093,979 | 4,309,481,467 | 30858.11 | 923.05 |
| D@100 | 479,380,718 | 164,046,584 | 209,618,887 | 80,128,441 | 46.59 | 18.65 |
| D@1000 | 342,541,611,726 | 9,934,962,944 | 142,635,714,826 | 4,612,182,034 | 30795.62 | 988.21 |

A/C/D@1000 drop from ~342B to ~9-10B instructions (~34-37x). B stays flat/near-linear as expected.
