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
