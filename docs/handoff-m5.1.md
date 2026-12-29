# M5.1 handoff — same-file local semantic rename

Date: 2026-12-24.  Branch: `feat/m5.1-semantic-rename`, based on local `main`
at `4e9f9966` (three unpushed support commits after `e9fe0d24`).  No merge,
release, tag, version bump or seed rotation was performed.

---

## M5.1.15B7 — closed-dependency rename edge: functions/methods atomic refusal via frozen orig-vs-candidate gate; kit 24/24 (2026-12-27)

**Review / scope.** Independent kit `Milk-Tea-B7-Review-5aea6e61.zip` (`START-HERE.md`, `REVIEW.md`, `edges.py`/`check_edges.py`, `b5.jsonl`/`b6.jsonl` + captured gate evidence). Reviewed head `5aea6e61` on `feat/m5.1-semantic-rename`; worktree `m511`. No merge, release, tag, version/seed rotation, baseline loosening, or M5.2; pushed for independent review only.

**Red first (committed before the fix).** `ad7d5e59` `test(lsp)`: permanent `tools/rename_b7_edges_check.py` port of the kit's 3 layouts (`function`/`method`/`constant`) × 4 modes (`closed`/`deep`/`safe`/`open`) × 2 cursors (`use`/`decl`) = 24 cases, driving the real `mtc lsp --stdio` via `rename_memory_check.Server`. On the clean B6 `tmp/mtc-dev` it reproduces the kit exactly: **16 passed, 8 failed** — the eight `function`/`method` × `closed`/`deep` × `use`/`decl` rows publish two open-only edits (left + main) and leave the closed caller (`other.mt`, or transitive `middle.mt`) on the old name, so applying the WorkspaceEdit breaks compilation (`unknown member BONUS` / `unknown method`). Constants already refuse; `safe` (closed importer unrelated, returns 5) and all-`open` stay positive. `b5.jsonl` vs `b6.jsonl` differ only in temp-dir paths inside `after` (same 16/24, same 8).

**Root cause.** In `build_identity_edits_json` (`lsp/rename.mt`), only `kind == 4z` (module values) entered `handle_module_value_identity_rename` → frozen snapshot + reverse reachability + isolated orig/candidate verification + freshness + serialize. Free functions (`kind 2`) and instance methods (`kind 1`) fell through to the open-document-only identifier scan/count/direct-JSON path, which never sees a closed caller. `snapshot_has_affected_closed_importer` is value-site only (`imported_value_sites`); qualified free-function calls resolve through `try_imported_member`'s function branch without recording a value site, and `v.BONUS()` method calls are not module-qualified, so owner identity is required.

**Fix — review-sanctioned early conservative semantic gate (interim commit), not a blanket closed-dependency refusal.** New `closed_caller_gate_blocks_rename` + `rename_identity_decl_in_source` in `lsp/rename.mt`, invoked for `kind 1/2` after the module-value branch and before the proven local publication:
- Builds the request-owned `navigation.build_frozen_program_snapshot(ws, identity.path, open_paths)` (provider = resolved declaration doc, which is open after the existing closed-definition gate). `snap.incomplete`/no-provider fails closed (`incomplete`).
- Collects reachable **closed** reverse-dependency importers; with none it is a strict no-op (all-open / open-buffer behavior and the residual local edit path are unchanged).
- For each closed importer it runs isolated `loader.check_program_with_source(..., require_resolved_imports=true, cache=null, open_docs=…)` orig **and** candidate programs inside a request region, supplying **full frozen overrides for every reachable local input** (open buffers plus closed frozen sources — the §3 hermetic-override consistency for these loads; the candidate renames the exact resolved provider declaration span via identity coordinates, 1-based line / 0-based LSP column → UTF-8 byte offset, with an old-bytes match that fails closed).
- `compare_diagnostics_non_regressing(orig, cand)` false, or unresolved/missing closed analysis, means the closed caller actually binds the target and cannot be edited: atomic `partial` refusal (`rename/incomplete`, zero WorkspaceEdit, no `result`). A clean candidate proves the closed importer is unrelated — no target reference, another provider's same-named free function, or another owner's same-named method — and the proven local/open edits proceed. Ownership is the compiler's resolved graph/diagnostics, never member spelling, parentheses or receiver text. Reuses snapshot, reverse reachability, loader, region and owned-string-map lifecycles; no new serializer; the proven open-document edit/JSON path is retained.

**Verified on rebuilt `tmp/mtc-dev` (`--no-cache`, 282 objects, exit 0).**
- Kit permanent suite `tools/rename_b7_edges_check.py`: **24/24 PASS** (was 16/24 red at `ad7d5e59`); closed/deep function+method now atomic-refuse, safe/open exact edits + runtime 8/6 preserved, constants unchanged.
- No regressions: `rename_b6_sites_check.py` **24 sites + 33 extended PASS**; `rename_semantic_identity_check.py` **20/20**; `rename_b5_regressions_check.py` **18 new + 16 extra**; `rename_e2e_check.py` **7/7**; `rename_lsp_check.py` **61/61**; `tools/mtc-tools lsp_conformance` **40/40**; `tools/rename_review/run.sh` **24/24** + diagnostic control; `tools/rename_review/regression/run.sh` **76/76** (52 prior + 24 dirty); `rename_frame_control.py` **6/6**; `tmp/mtc-dev test projects/mtc` **34 files / 0 failed**.
- Safety/scale: `rename_b6_memory_stress_check.py` **PASS** (`large-extended` 120×1200 growth 52 KiB slope 4.7 KiB/100req; multi-open closed-transitive success/refusal 600-req growth 0/8 KiB); `rename_b6_fault_injection_check.py` **18/18 faults refused + 2/2 controls exact + 1001/1001 counter frames, early 0/0 late 1000/1000, cache stable**; paired cache isolation **PASS**.

**Refactor guard — exact deltas, baseline not loosened.** `tools/mtc-tools refactor_guard --check --strict --ratchet` → **FAIL (6)**, the same six pre-existing B6 categories; `tools/refactor_baseline.json` untouched. Dead-exports unchanged (3): `query/rename.mt:809 edits_preserve_argument_roles` (`test_only`), `lsp/rename.mt:140 handle_rename_test_hook`, `lsp/rename.mt:157 handle_rename_test_inject_bad_plan` (`unused`). This tree: duplicated lines **11620** (B6 11620; baseline 11471), functions ≥200 lines **77** (B6 77; baseline 74), total code lines **212280** (B6 212135; **+145** from the B7 gate; baseline 206505). No new dead export; no limit/assertion weakened.

**B5/B6 same-tool guard correction (REVIEW §4 / START-HERE).** The B6 record below (M5.1.15B6 qualification) cited B5 `duplicated lines 11596` / `functions ≥200 76`, but those B5 figures mixed older tool versions/windows. Re-measured with the same current local tool (independent B7 review): B5 `615184aa` = duplicated **11648**, long functions **78**; B6 `5aea6e61` = **11620**, **77**. Under one tool version B6 improved both (11648→11620, 78→77); the apparent +24/+1 in the old text was a tool-version/window artifact. Baseline 11471 / 74 / 206505 and the three dead-export items are unchanged.

**Remaining / honest scope (not claimed done).**
- This is the permitted early conservative **semantic closed-caller gate**; it retains the proven open-document local edit + JSON publication. The full §2 unification — functions/methods through the single immutable `RenamePlan`/validate/verify/freshness/serialize sequence with target-specific call/method collectors and comparators, removing the residual count-based open publication — is not finished. The candidate renames the provider declaration span only; a provider with internal self-references could make the conservative probe refuse (fail-closed) where a complete plan would also edit them; the kit providers have no internal uses.
- §3 verifier hardening not done: `compare_diagnostics_non_regressing` is still error-count/module-set based (the "unchanged count with a different error" replacement control is not yet canonical diagnostic identity); `compare_provider_bare_sites`/`compare_importer_bare_sites` still key on nonzero binding status rather than unaffected declaration anchors across independent analyses; `snapshot_is_fresh` and the main value verify path's orig/cand overrides still cover open buffers only (the gate's own closed-root probes use full frozen overrides), and the deterministic test-only freshness mutation/refusal without mutable global hooks or env switches remains.
- §1 extended positive exact assertions (both `includeDeclaration` reference modes, `prepareRename`, `definition`, including `other.mt` starts) and the two extra permanent adversarial fixtures (different-provider same-named free function; other-owner same-named method) are not yet added as explicit `rename_b7_edges_check.py` assertions. The gate is owner/provider-precise by construction (clean candidate → permit), and the existing B6 editor/extra/navigation/order/dirty/diamond/callback/split suites already cover those shapes and are green; the 24-case matrix already locks the key no-blanket-refusal contract (closed-unrelated `safe` and all-`open` stay positive).
- Full pre-merge Tier-2 not re-run on this tree (required before merge, not for review): `tools/bootstrap.sh` fixed point, `build/stage2/mtc test test/mt`, recorded `tools/golden/*.json` sweeps, `lsp_snapshot`, three cold scale runs. No merge/release/tag/seed/version; M5.2 not started; pushed to `origin/feat/m5.1-semantic-rename` and stopped for independent review.

---

## M5.1.15B6 — snapshot ownership, declaration/type semantic sites, and DESIGN C/D dual-program verification (2026-12-27)

**Branch / commits.** `feat/m5.1-semantic-rename` starting from `615184aa12edfb2901d8cd0be1e8537d54f06892`. No merge, release, tag, version bump, seed rotation, syntax change, `MAX_GROWTH_KIB` change, baseline loosening, or M5.2.
- `25e57c0c` `test(lsp)`: permanent B6 red regressions — `tools/rename_b6_sites_check.py` (24 kit sites + 33 extended) and `tools/rename_b6_memory_stress_check.py` (`MAX_GROWTH_KIB = 2048`, 120×1200 extended + multi-open transitive success/refusal).
- `1d4aa850` `fix(lsp)`: snapshot map ownership and isolated program release in closed-importer graph (`workspace.set_owned_string_map_entry`, `workspace.release_string_string_map`, releasing `imp_prog` inside active `imp_region` before `end_region` + `release_all`).
- `ba4aed85` `lsp(rename)`: declaration/type semantic value sites (`ast.TypeRef.last_part_line`/`last_part_column`, `analyzer.TypeValueSite`, `resolve_type_at_mode`, value-vs-type arg distinction, parameter defaults, array lengths, generic value args, UTF-8 boundary fix in `query/rename.mt` and `lsp/rename.mt`, shared `navigation.occurrence_set_contains`).
- `876ddfe1` `lsp(rename)`: complete DESIGN C/D architecture — request-owned `FrozenProgramSnapshot`, real path-segment boundaries (`canonical_path_string`/`path_within_dir`), single immutable validated `RenamePlan` (`build_module_value_plan` → `validate_rename_plan` → `apply_plan_edits_to_source` → `verify_rename_plan_original_vs_candidate` → `snapshot_is_fresh` → `serialize_validated_plan`), multi-root isolated original-vs-candidate verification (`cache = null`, `require_resolved_imports = true`, complete source overrides, diagnostic/anchor/occurrence/capture comparison), O(log L) `byte_offset_to_line_col_fast`, `realpath` non-region temporary release, and test-scoped `RenameTestHook` (removed all global mutable production counters).
- `64213e69` `test(rename)`: 9-class fault-injection suite (`tools/rename_b6_fault_injection_check.mt`/`.py`) and test-scoped 1001-frame counter validator (`tools/rename_candidate_counter_check.mt`), wired into `tools/rename_b5_run_all.sh`.

**Base `615184aa` reproduction (before fixes, clean `--no-cache` build).**
- Kit `sites.py` + `check_sites.py`: **12/24 PASS, 12 FAIL** (missed `default`, `nested-default`, `array`, `double-array`, `imp-default`, `imp-array` × `use`/`decl`; exit 1).
- Kit `long.py` (120 uses × 1200 reqs, ceiling 2048 KiB): **FAIL** (`rss100=18824 rss300=20308 rss1200=27696 growth=8872 KiB median=32.02 ms`; exit 1).
- `git apply --check ownership.patch`: exit 0 (applies cleanly).

**Snapshot ownership & B4 / B5 / B6 memory comparison (120 uses × 1200 requests, `MAX_GROWTH_KIB = 2048`).**
- Root causes fixed: (1) open-document snapshot map keys and values were owned `String`s leaked on map teardown or duplicate insertion — fixed via shared `workspace.set_owned_string_map_entry` and `workspace.release_string_string_map`; (2) `imp_prog` in `has_affected_closed_importer_transitive` was released outside its allocation region; (3) `fs_mod.canonicalize` (`realpath`) allocates outside `heap.Region` — releasing the 6 canonicalization temporaries in `compare_module_imported_sites` eliminated a 748 KiB multi-file leak (`149.6` → `0.0 KiB/100req`).

| Build / Scenario | Window | RSS 100 → Final (KiB) | Growth (KiB) | Slope / 100 req | Median (ms) | Result |
|---|---|---:|---:|---:|---:|---|
| B4 (kit `long-b4`) | 120 × 1200 | — | 0 | — | — | PASS |
| B5 `615184aa` (kit `long-b5` / repro) | 120 × 1200 | 18824 → 27696 | 8872 (kit: 9044) | ~806.5 | 32.02 | **FAIL** |
| B5 + trial `ownership.patch` (kit `long-trial`) | 120 × 1200 | — | 16 | — | — | PASS |
| B6 `876ddfe1` (kit `long.py`) | 120 × 1200 | 17696 → 17748 | **52** | ~4.7 | **21.11** | **PASS** |
| B6 `876ddfe1` (`b6_memory_stress`: `large-extended`) | 120 × 1200 | — | **0** | **0.0** | **21.15** | **PASS** |
| B6 `876ddfe1` (`b6_memory_stress`: `multi-open-closed-transitive-success`) | 600 reqs | — | **0** | **0.0** | **21.10** | **PASS** |
| B6 `876ddfe1` (`b6_memory_stress`: `multi-open-closed-transitive-refusal`) | 600 reqs | — | **8** | **1.6** | **2.61** | **PASS** |

**AST inventory of binding-bearing fields outside `Expr` & language acceptance.**
- Inventoried and semantically recorded (exact original token span + binding ID / provider edge before folding or specialization, exposed via the single semantic occurrence set to definition, references, prepareRename, and rename):
  - `ast.Param.default_value` (free function and method parameter defaults, including nested/unary/binary expressions and `a.BONUS`).
  - `ast.TypeRef` array length expressions (`array[T, BONUS]`, `array[T, a.BONUS]`, nested arrays) across struct fields, union fields, variant arm fields, function/method parameter types, return types, local/module `var`/`const` types, and `array[T, N](...)` constructors.
  - `ast.TypeRef` / generic call value arguments vs type arguments (distinguished via resolved generic parameter kind: `Fixed[BONUS]`, `a.Fixed[a.BONUS]`, `size_of_n[BONUS]()`, `a.size_of_n[a.BONUS]()`).
  - `decl_static_assert` (`static_assert(BONUS > 0)`), `decl_const` / `decl_var` initializers, and `size_of`/`align_of`/`offset_of` type arguments.
- Forms not accepted by the compiler today (verified directly; not LSP gaps):
  - `type Buf = array[int, BONUS]` with an unqualified local const fails compilation with `unknown type BONUS` (`declare_named_types` runs before `declare_values_and_functions`; qualified `type Buf = array[int, a.BONUS]` is accepted and covered).
  - `enum Code: int` with `base = BONUS` fails generated C compilation (`left_BONUS undeclared`).
  - `sizeof(...)` is a parse error (language syntax is `size_of(...)`, which is accepted and covered).

**Qualification verified on clean `--no-cache` build `tmp/mtc-dev` (282 objects, exit 0; compiler source identical across `876ddfe1` and `64213e69`).**
- Kit `sites.py` + `check_sites.py`: **24/24 PASS** (`fail=0`). After-edit compile & run exit-code evidence across all 22 positive rows (`use` & `decl`): `assert` 3→3 (3 edits), `default` 6→6 (3 edits), `nested-default` 8→8 (3 edits), `array` 3→3 (3 edits), `double-array` 3→3 (4 edits), `imp-default` 6→6 (3 edits), `imp-assert` 3→3 (3 edits), `imp-init` 7→7 (3 edits), `imp-array` 3→3 (3 edits), `diamond-safe` 11→11 (2 edits), `local` 8→8 (2 edits). Both `diamond` rows (`use` & `decl`, before=9) refuse with `-32603` `rename/incomplete` and zero edits.
- Kit `probe.py`/`check.py`: **19/19 PASS**. Kit `extra.py`/`check_extra.py`: **16/16 PASS**. Kit `new.py`/`check_new.py`: **18/18 PASS**. Kit `long.py`: **PASS** (growth 52 KiB, median 21.11 ms).
- Aggregate runner `bash tools/rename_b5_run_all.sh tmp/mtc-dev`: **ALL PASS** — `rename_b5_regressions_check.py all` (**18/18 new**, **16/16 extra**), `rename_b6_sites_check.py all` (**24/24 sites**, **33/33 extended** with compile/run exit checks), `rename_semantic_identity_check.py` (**20/20**), `navigation.py` (**6/6**), `navigation_scope.py` (**4/4**), `tools/rename_review/run.sh` (**24/24** + verify + CLI + diagnostic control), `tools/rename_review/regression/run.sh` (**76/76**: 52 prior + 24 dirty), paired cache isolation (**PASS** virtual + disk), `rename_b6_fault_injection_check.py` (**18/18 faults refused with zero edits across all 9 classes + 2/2 valid controls + cache=stable**, plus counter check **1001/1001 frames validated, `early=0/0`, `late=1000/1000`, `cache=stable`**).
- `tools/rename_lsp_check.py tmp/mtc-dev`: **61/61 PASS** (51 safety + 10 imports).
- `tools/rename_frame_control.py`: **PASS**.
- `tools/rename_e2e_check.py tmp/mtc-dev`: **7/7 PASS**.
- `tools/rename_memory_check.py tmp/mtc-dev 300`: **PASS** (`success-s1/s2/s3` 0/0/0 KiB, medians 6.34/6.31/6.33 ms; `shorter-X` 12 KiB; `early-refusal-collision` 0 KiB; `refusal-after-candidate` 1000 frames / 0 KiB; `definition-control` 0 KiB; `large-long-name` 120×300 0 KiB, median 21.01 ms).
- `tools/rename_b6_memory_stress_check.py tmp/mtc-dev`: **PASS** (see table above).
- Three cold 480-use scale runs (`n=480`, `BONUS` → `REWARDED_CONSTANT`, 481 edits asserted each): run 1 `rename=0.220s cold_total=0.237s rss=19612 KiB`; run 2 `rename=0.219s cold_total=0.223s rss=19856 KiB`; run 3 `rename=0.217s cold_total=0.220s rss=19720 KiB` (median rename `0.219s`, median cold total `0.223s`, down from M5.1.14 `~0.352s`).
- `tools/mtc-tools lsp_conformance --bin tmp/mtc-dev`: **40 passed, 0 failed**.
- `tmp/mtc-dev test projects/mtc -I . --timeout 120`: **34 test file(s), 0 failed**.
- `tools/mtc-tools refactor_guard --check`: **ok** (exit 0).
- `tools/mtc-tools refactor_guard --check --strict --ratchet`: **FAIL (6)** (down from B5's FAIL (8); `tools/refactor_baseline.json` untouched):
  - Removed 3 B5 global counter dead-export failures (`reset_candidate_analysis_counters`, `candidate_analysis_entries`, `candidate_analysis_completions`); added 1 test-scoped hook dead-export (`lsp/rename.mt:140 handle_rename_test_hook`) alongside inherited `query/rename.mt:809 edits_preserve_argument_roles` (`test_only`) and `lsp/rename.mt:157 handle_rename_test_inject_bad_plan` (`unused`).
  - Ratchet deltas vs B5 (`615184aa`) / baseline: `duplicated lines` `11620` (B5 `11596`, baseline `11471`, +24 vs B5); `functions >= 200 lines` `77` (B5 `76`, baseline `74`, +1 vs B5 — `build_identity_edits_json` shrank 340→184 while `analyzer.mt` gained 1); `total code lines` `212135` (B5 `209983`, baseline `206505`, +2152 vs B5).

**Skipped pre-merge Tier-2 gates (required before merge, not run in this pass).**
- `tools/bootstrap.sh` (stage1/2/3 fixed point).
- `build/stage2/mtc test test/mt -I .`.
- `tools/mtc-tools lsp_snapshot`.
- Recorded `tools/golden/*.json` sweeps (`golden_cli`, `golden_diag`, `golden_lint`, `golden_format`).

---

## M5.1.15B5 — B5 correctness repairs, C/D transitive graph, and candidate counters (2026-12-26)

**Branch / commits.** `feat/m5.1-semantic-rename` starting from `ec183b53ce4228c0c06ad3f5cfb69bc752e2276e`. Permanent B5 regression suite (`tools/rename_b5_regressions_check.py`, `tools/rename_b5_run_all.sh`) committed red first (`98877a24`: 10/18 new, 16/16 extra). No merge, release, tag, version bump, seed rotation, syntax change or M5.2.

**Root-cause fixes landed.**
- `semantic/analyzer.mt`: replaced the 2-arm const-initializer walker stub with full scope-aware AST walkers covering `decl_const` (`value` and `block_body`), `decl_var` (`value`), all 28 `ast.Expr` variants (including unary, nested, binary, calls, `if`, `match`, format strings, `proc`, casts, `unsafe`, `expr_member_access` via `try_imported_member`), and statements inside block bodies; added `write_identifier_sites` recorded from `check_assignment_stmt` and const-init `stmt_assignment` so `MODULE_VALUE_BARE_WRITE` is actually emitted.
- `lsp/cursor.mt`: added `member_call_at` (handles horizontal whitespace and optional `[...]` type arguments) to distinguish method calls (`a.BONUS()`) from field reads (`a.BONUS`).
- `lsp/navigation.mt`: added `IMPORTED_CURSOR_LOCAL_METHOD`; `classify_imported_value` now distinguishes shadowed-alias method calls from field reads; `resolve_cursor` skips the `alias.member`/`EnumType.member` routes on `LOCAL_METHOD` so receiver-type method resolution runs; fixed `handle_definition`'s local-receiver guard (1-based `line + 1`, field reads only); replaced the open-file/cache heuristic with a cycle-safe forward worklist + reverse-dependency BFS (`has_affected_closed_importer_transitive`) that parses reachable local sources directly (independent of `ws.analysis_cache`) and checks every transitively reachable closed importer with `loader.check_program_with_source(..., cache = null, require_resolved_imports = true, open_docs = ...)` inside a request-local `heap.Region`.
- `lsp/references.mt`: removed the duplicated B4 local-receiver guard block; moved `try_collect_instance_method_references` ahead of `module_level_name` so instance method declarations and calls return only exact owner-matched spans (excluding imported values, fields, and unrelated types).
- `lsp/rename.mt`: removed the unreachable duplicate kind-4 verification block; added `sort_and_validate_spans` (sort by `(doc_index, line, column)`, dedupe identical spans, reject overlaps) before candidate verification and serialization; unified `handle_prepare_rename` with `classify_imported_value` (preserving local non-alias field refusal); added in-process candidate-analysis entry/completion counters (`reset_candidate_analysis_counters`, `candidate_analysis_entries`, `candidate_analysis_completions`) with zero production behavior change.
- `tools/rename_candidate_counter_check.mt`: in-process proof verifying early same-name refusal = `0/0` candidate entries/completions and 1000 late injected refusals = `1000/1000` with stable live cache.

**Verified on rebuilt `tmp/mtc-dev` (282 objects, exit 0).**
- `tools/rename_b5_regressions_check.py`: **18/18 new PASS**, **16/16 extra PASS**.
- Original B3 probe (`probe.py`/`check.py`): **19/19 PASS**.
- `tools/rename_semantic_identity_check.py`: **20/20 PASS**.
- `navigation.py` / `assert_navigation.py`: **6/6 PASS**.
- `navigation_scope.py` / `assert_navigation_scope.py`: **4/4 PASS**.
- `tools/rename_review/run.sh`: **24/24 PASS** + CLI + diagnostic control PASS.
- `tools/rename_review/regression/run.sh`: **76/76 PASS** (52 + 24 dirty).
- Paired cache isolation: **PASS** (virtual + disk).
- `tools/rename_candidate_counter_check.mt`: **PASS** (`early=0/0`, `late=1000/1000`, `cache=stable`).
- `tools/rename_lsp_check.py`: **61/61 PASS** (`editor_rc=0`).
- `tools/rename_memory_check.py 300`: **PASS** (all scenarios under 2 MiB ceiling).
- `tools/mtc-tools refactor_guard --check`: **ok**.
- `tools/mtc-tools refactor_guard --check --strict --ratchet`: **FAIL (8)** (5 inherited + 3 new test-only counter helpers; `tools/refactor_baseline.json` untouched).

**Not run in this pass (omitted / pre-merge remaining).** Full `tools/bootstrap.sh` fixed point, `build/stage2/mtc test test/mt`, `lsp_conformance`, `lsp_snapshot`, `scale.py` × 3, recorded `tools/golden/*.json` sweeps, and full dual-program candidate AST/diagnostic diffing beyond the single-doc candidate verification + transitive closed-importer `check_program_with_source` check.

## M5.1.15B4 — partial B4 repairs (2026-12-26)

**Branch / head.** `feat/m5.1-semantic-rename` commits `34557fe5..ec183b53ce4228c0c06ad3f5cfb69bc752e2276e` (`600d48b8`, `419d83c6`, `717ba2d5`, `c208261e`, `6c024bf7`, `19b7dee4`, `6ddc3993`, `d1928846`, `fc5f24f6`, `3f4b62bf`, `ec183b53`). Working tree clean at commit time.

**Reproduced (B4 kit, clean dev build).** extra 6/16, paired valid accepted False / bad refused True, cache isolation EXIT 1, rename_lsp_check EXIT 1, regression run EXIT 1 (20/24).

**Fixes landed.** Kind-4 semantic path runs `candidate_binding_preserved` before serialization; occurrence roles (Decl/BareRead/BareWrite/Qualified); capture only for bare uses; local-receiver/non-occurrence module-value guards in refs/def/prepare/rename; const-initializer identifier-site recording (binary/identifier walk); conservative unopened-local-import refusal via loaded analysis entry; provider-path prefers from_path.

**Verified.** B4 extra **16/16 PASS**. B3 probe **19/19 PASS**. B3 permanent **20/20 PASS**. Paired **PASS** (valid accepted/bad refused, both modes). Cache isolation **PASS** (EXIT 0). Nav 6/6 + scope 4/4. Rename review 24/24 + diagnostic control. Regression 24/24. Normal refactor guard ok. CLI smoke EXIT 0. Strict ratchet FAIL (5 inherited baseline categories).

**Still not done.** In-process candidate-analysis entry/completion counters + 1000 verified late-refusal memory proof; split-flow/plan validation cleanup (single typed plan/validate/serialize, overlap/conflict/sort/dedupe span validation, canonical provider path+decl anchor, no-match/unknown/conflict/incomplete distinction); C/D overlay dual-graph compare + fault tests; full acceptance/bootstrap/golden suite (editor full, full CLI 7, frame/diagnostic controls, verified memory 300, 3 scale runs, self-tests/projects+test/mt, conformance, strict ratchet resolution, bootstrap fixed point, snapshots, goldens) and full gate evidence.
## M5.1.15B3 — semantic module-value occurrence set (2026-12-26)

**Branch / commits.** `feat/m5.1-semantic-rename` pushed as `72b858fd..0954b05f` (`0ac7c2c1` test, `0954b05f` fix). Base reviewed: `72b858fd`. No merge/release/tag/seed rotation/syntax change/M5.2.

**Repro (red first).** Review kit `Milk-Tea-M5.1.15B3-Review-Kit.zip` extracted to `/tmp/opencode/mt-review`. Dev build: `"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev` (282 objects). Probe (`probe.py`/`check.py`) on reviewed tree: **10/19 PASS, 9 FAIL** (expected).

**Fix.** `projects/mtc/src/mtc/lsp/navigation.mt`: added `ModuleValueOccurrence` + `collect_module_value_occurrences` (provider binding id + identifier-site bare uses + importer imported_value_sites resolved by actual import edge; canonical open provider path). `classify_imported_value` now treats any local-receiver member access as local-field (no module fallback). `projects/mtc/src/mtc/lsp/cursor.mt`: `dot_receiver_at`/`member_dot_at` recognize split-line `receiver.\n  member`. `projects/mtc/src/mtc/lsp/references.mt`: qualified classification before scoped-local lookup; module-value refs use semantic occurrence set (includes provider bare uses). `projects/mtc/src/mtc/lsp/rename.mt`: kind-4 module-value identity renames use semantic occurrence set (no text-scan/re-resolve authorization); declaration-role filtering kept for non-kind-4 path.

**Green probe.** Same kit after fix: **19/19 PASS**. Permanent in-tree regression: `python3 tools/rename_semantic_identity_check.py /tmp/opencode/m511-work/tmp/mtc-dev` => **20 passed, 0 failed** (includes extra bare-local cursor on local-name line).

**Existing checks (this tree).** `tools/rename_review/run.sh` **24/24 PASS** + diagnostic control PASS. `tools/rename_review/regression/run.sh` no FAIL lines (ends "20 of 24" with 4 expected REFUSED local rows, as before). `navigation.py` **6/6 PASS**. `navigation_scope.py` **4/4 PASS**. `tools/mtc-tools refactor_guard --check` **ok**. `tools/mtc-tools refactor_guard --check --strict --ratchet` **FAIL (5)** (inherited): dead-export test_only `query/rename.mt:798 edits_preserve_argument_roles`; dead-export unused `lsp/rename.mt:83 handle_rename_test_inject_bad_plan`; ratchet duplicated lines 11596 > 11471; functions >=200 lines 76 > 74; total code lines 209983 > 206505. Baselines unchanged.

**Not completed / follow-up.** Did not run full bootstrap fixed point, `test/mt`, goldens/snapshots, editor 61 / CLI 7 / conformance 40 / self-tests / frame controls / cache isolation / COUNT=300 memory / three scale runs on the finished tree. Did not add in-process conflicting-provider-span / missing-required-site negative unit tests requested by START-HERE (probe covers the self-field and bare acceptance cases). DESIGN C/D overlay provider/importer verifier remains unstarted and mandatory before merge. No merge/release/tag/seed/syntax/M5.2.
## M5.1.15B2 — B2 shared imported-value identity consumer landed (`c815055f`); additive scope/declaration fixtures green; independent B review, C/D and full qualification still open (2026-12-26)

**Status.** The B2 shared identity consumer is code-complete and committed/pushed as `c815055f` on `feat/m5.1-semantic-rename` (fast-forward `48629ac7..c815055f`). This supersedes the "B2 consumer — NOT landed" status in the M5.1.15B section below: plan items 1, 2, 3, 5 and the step-6 fixtures (item 6) are implemented and green; item 4's exact cross-document references arm is in place with one narrow residual (provider-internal bare uses, below). B is still **not** complete without independent review, and DESIGN C/D (overlay provider/importer verifier) is unstarted and mandatory before merge. No merge, release, tag, version bump, seed rotation, syntax change or M5.2.

**What landed (production shape, not the experiment's linear scan / name heuristic).**
- `lsp/navigation.mt`: public `classify_imported_value` does one exact-span lookup over `analysis.imported_value_sites` (`member_line`/`member_column` + `member_name`) plus positive local-shadow detection — `analysis.imports.get(alias)` and `local_binding_line(collect_bindings(source, ast), receiver, member_line)`; returns imported / local-field / unknown / not-applicable, with `local_shadow_field_at` as the guard. Wired into `resolve_cursor` (imported site → `resolve_module_member`; shadowed local field → `none`) and `handle_definition` (a shadowed field writes `null` and skips the alias-module, local and global fallbacks that previously manufactured a bogus provider location). Unknown/not-applicable preserve the existing enum/static/type/module routes; legitimate module/type/function arms are not suppressed.
- `lsp/references.mt`: exact imported-value arm between the scoped-local and module-level arms. For an imported use it enumerates importer `imported_value_sites` across open documents and, when `includeDeclaration`, the provider value declaration; the provider-declaration cursor reaches the same arm through a module-level probe that collects/counts importer sites (`sites_already_collected` avoids a double walk). A shadowed local field writes empty entries and returns; the prior static, scoped-local, module-level and spelling-only global arms are preserved, and other providers (`b.BONUS`/right), named-argument labels, struct fields and the shadowed read are excluded.
- `lsp/rename.mt`: `prepareRename` returns `null` for a shadowed local field instead of offering the token range; imported values keep the true member range. Rename edits continue through the shared cursor identity with no spelling-only fallback.

Coordinates: LSP JSON is 0-based; `CursorToken`, target/member/local-binding lines are 1-based; conversion stays at the JSON boundary.

**Additive fixtures (step 6), committed in the same slice.** New permanent probe `tools/rename_review/navigation_scope.py` + `assert_navigation_scope.py`; the committed six-row `navigation.py`/`assert_navigation.py` oracle is untouched and stays green. Same left/right/consumer project, extended with an inner `if before > 0:` block (`let a = Box(BONUS = 5, REWARD = 9); let shadowed = a.BONUS`) and a later `return before + a.BONUS` after the block. Cases:
- `decl`, `use_before` (scope-probe main line 8), `use_after` (main line 12): definition → left.mt `(0,13)`; references(true) exactly `{left (0,13), main (8,19), main (12,22)}` (the `b.BONUS`/right site and the inner shadow excluded); prepare = the cursor's own member span; rename = the same three spans → `REWARD`; `includeDeclaration=false` returns the two main uses only (no provider declaration), from both the use and decl cursors.
- `field_block` (inner shadow `a.BONUS`, line 11): definition `null`, references `[]`, prepareRename `null`, rename an `rename/incomplete` error frame with no `changes` — the field never selects the module.
- `use_after` is the after-block scope-exit proof: the inner `let a` is block-local (`scope.mt` gives if-body bindings a block `scope_end`), so past the block the alias is imported again and resolves to the provider with the full decl+use set.

Run from repo root: `python3 tools/rename_review/navigation_scope.py tmp/mtc-dev > scope.jsonl` then `python3 tools/rename_review/assert_navigation_scope.py scope.jsonl` (exit 0, `scope navigation: 4/4 cases PASS ...`).

**Verification on this slice.** Dev binary `tmp/mtc-dev` rebuilt from these sources with the verified seed and `--no-cache` (282 objects, build exit 0). This session on the `c815055f` sources: additive scope probe **4/4 PASS** and the committed navigation oracle **6/6 PASS** (`inline`/`split` × `decl`/`use`/`field`). Earlier on the same three LSP sources (M5.1.15B section / scratchpad logs): `tools/rename_review/run.sh tmp/mtc-dev .` **24/24**, `regression/run.sh` **76/0 FAIL** (dirty subset 24/24), `diagnostic_control.py` PASS, `tools/mtc-tools refactor_guard --check` ok, `tmp/mtc-dev test projects/mtc` **34 files / 0 failed**. Strict `--check --strict --ratchet` inherited baseline (5 items) unchanged and not re-measured; `tools/refactor_baseline.json` untouched.

**Known residual / honest scope (do not over-claim).** Provider-internal bare uses of an exported const (a bare reference to it within its own module) are not walked by the new exact arm: `push_provider_value_decl` emits only the declaration, and once the imported arm takes over it returns before the module-level AST walk (`collect_ast_entries`/`walk_reference_declarations`) that finds internal uses. The committed providers are single-const modules with no internal uses, so neither the six-row nor the scope oracle covers this; a provider with **no** importer sites still falls through to the module-level arm (internal uses included). Recorded as a narrow completeness residual against START-HERE §3 / B2 item 4 for independent review and a dedicated internal-use fixture; it is not a regression in the tested exact-identity cases (the pre-B2 spelling arm over-collected other providers, labels and fields).

**Still open before merge.** Independent review of B (do not call it done on 24+4 green rows alone); decide/close the provider-internal-use residual; DESIGN C/D overlay provider/importer verifier (`check_program_with_source`, real importer roots + complete original/candidate `open_docs`, `FrozenDocument` freshness/digest, negative comparators) — unstarted and mandatory; full Tier-2 on a finished tree: `tools/bootstrap.sh` fixed point, `build/stage2/mtc test test/mt` (199/0), recorded goldens, `tools/rename_lsp_check.py` 61 editor, three `scale.py` runs, memory 300, `lsp_conformance`/snapshots, cache isolation. Merge/release/tag/seed only with explicit user authorization. Untracked `evidence/` and `third_party/` in this worktree were left alone.

---

## M5.1.15B — shared qualified-value identity: member-span facts + permanent six-probe nav regression; cross-endpoint consumer and C/D still open (2026-12-26)

**Review / scope.** Independent kit `Milk-Tea-M5.1.15B-Review-380ec53.zip` (`START-HERE.md`, `REVIEW.md`, `RESUME.md`, `experiment.patch`, `navigation.py`/`assert_navigation.py`/`summarize.py`, comparative guard + nav logs). Reviewed head `380ec53cb9bd93d3a11f174312d31b8fd15764e0`, branch `feat/m5.1-semantic-rename`. The M5.1.15 lowering shadow fix (`c684c168`), diagnostic/refusal hardening (`2176b92d`) and the M5.1.14 after-candidate RSS loop (`b1bad3c`) are accepted and preserved. The reviewer's `experiment.patch` was studied and its member-span facts are used, but it is **not merged standalone**: its navigation change is an inline linear site scan plus a name-based provider fallback, and while it reaches 24/24 rename and preserves 76/76 + 61 editor, all six combined navigation probes still fail references and the shadowed field cursor still gets a bogus module definition / an offered prepareRename range. The required production shape is one request-local, span-indexed typed lookup (`ResolvedImportedValue` / `ResolvedOther` incl. local field / `Unknown` / `NotApplicable`) shared by definition, references, prepareRename and rename. DESIGN C/D stays explicitly outstanding until B is reviewed; do not call the milestone complete. No merge/release/tag/seed rotation/syntax change/M5.2.

**Before-B first-hand baseline** on rebuilt dev binary `tmp/mtc-dev` (`fcd9e0d5` compiler; the B1 fact threading below is behavior-neutral vs `380ec53`): the six combined nav probes are **6/6 red** (`assert_navigation.py` exit 1; `inline`/`split` × `decl`/`use`/`field` — references over-collect 6/7 vs the expected 2, and field definition/prepare/rename are wrong); `tools/rename_review/run.sh tmp/mtc-dev .` → **18/24** (`RUN_SH_EXIT=1`; the six `split`/`shadow`/`both-fields` decl/use rows); `tools/rename_review/regression/run.sh tmp/mtc-dev` → **76/76** (`REGRESSION_EXIT=0`, dirty subset `24 of 24`); `diagnostic_control.py` → `PASS: helper rejected known error`; `tools/mtc-tools refactor_guard --check` → `refactor_guard: ok` (`GUARD_EXIT=0`). The 300-request memory PASS was last measured at `380ec53` (`2176b92d`); B1 adds no reader or behavior, so it is carried but was not re-measured on this slice.

**Commits this checkpoint (pushed to `feat/m5.1-semantic-rename`).**
- `b7604cf9` `test(rename)`: permanent combined navigation regression, verbatim from the kit — `tools/rename_review/navigation.py`, `assert_navigation.py`, `summarize.py`. Two layouts (`inline`, and `split` replacing the first `a.BONUS` with `(a.\n        BONUS)`) × three cursors (`decl` = left.mt export, `use` = main's `a.BONUS`, `field` = the shadowed `extra()` local `a.BONUS`), driving definition / references(`includeDeclaration=true`) / prepareRename / rename(`newName=REWARD`). Oracle: imported refs are exactly `[left decl (0,13), main use (4,13) inline / (5,8) split]` from both decl and use cursors; the field cursor must stay in main.mt (definition null/local), prepareRename null, and rename refuse with no `changes`. Red 6/6 until the consumer lands. Run from repo root: `python3 tools/rename_review/navigation.py tmp/mtc-dev > nav.jsonl`, then `python3 tools/rename_review/summarize.py nav.jsonl` and `python3 tools/rename_review/assert_navigation.py nav.jsonl` (exit 1 red / 0 green).
- `fcd9e0d5` `analyzer`: B1 member-token facts. `ImportedValueSite` gains `member_line`/`member_column`; `try_imported_member` takes and stores them; the sole caller `member_calls.mt:926` forwards the in-scope `line, column`, which are the post-dot **member** token span recorded by the parser (`parser/expressions.mt:355-365`), exact across a dot-newline continuation (the receiver node span is not the member span). Dev build 282 objects `BUILD_EXIT=0`; normal guard ok. The fields are write-only until the B2 consumer reads them; strict ratchet does not name `ImportedValueSite`.

**Strict-guard assessment corrected from the supplied comparative evidence** (`audit/baseguard`, `audit/guard`, `audit/normalguard`, `audit/guard.status` in the kit): the normal guard is `refactor_guard: ok` (reproduced first-hand). Strict `--check --strict --ratchet` is `FAIL (5)` and **byte-identical on base and current/experiment trees** (`diff baseguard guard` empty): dead-export `test_only` `query/rename.mt:798 edits_preserve_argument_roles`; dead-export `unused` `lsp/rename.mt:83 handle_rename_test_inject_bad_plan` (the intentional in-process test seam that replaced the retired `MTC_TEST_INJECT_BAD_PLAN` env hook, `6bc398f1`); ratchet `duplicated lines 11616 > baseline 11471`, `functions >= 200 lines 76 > 74`, `total code lines 209501 > 206505`. These are inherited baseline/ownership items, not introduced by M5.1.15/B and not `ImportedValueSite`; connecting the new facts does not clear them. Keep `tools/refactor_baseline.json` unchanged; do not add dummy uses or delete the inject entry/tests to silence the guard; report the five separately for an owner ratchet/test-seam decision. (Strict was not re-run first-hand this slice; the identical base/current logs are the reviewer's supplied comparative evidence; the normal guard was reproduced.)

**B2 consumer — NOT landed; DESIGN B is NOT complete (do not call it done on the strength of 24 green rename rows).** **[M5.1.15B2 update — B2 consumer LANDED in `c815055f` (2026-12-26); see the M5.1.15B2 section at the top of this file. Items 1,2,3,5,6 are implemented and green; item 4's exact arm is in place with a narrow provider-internal-bare-use residual noted in M5.1.15B2. The insertion plan below is retained as the pre-landing design record. DESIGN B still awaits independent review and C/D remains open.]** Resume plan with insertion points:
1. Shared public classifier in `lsp/navigation.mt`: one exact-span lookup over `analysis.imported_value_sites` (`member_line`/`member_column` + `member_name`) per request, plus positive local-shadow detection — `cursor.dot_receiver_at` gives receiver name `R`; if `analysis.imports.get(R) != null` **and** `scope_mod.local_binding_line(scope_mod.collect_bindings(source, ast_file), R, member_line)` is `Some`, the receiver is a nearer local (mirrors sema `scope_get != null → none`, `analyzer.mt:12551`, and lowering `shadows_import_alias`). This replaces the experiment's linear scan and its `value_binding_ids.contains` name heuristic. Copy module/member strings out; keep AST/analysis pointers within their lifetime; dedup equal spans, conflict → `Unknown`/refuse. Return `ResolvedImportedValue` / `ResolvedOther` (local shadow field) / `Unknown` / `NotApplicable`; `Unknown`/`NotApplicable` preserve the existing enum/static/type/module routes (do not suppress legitimate module/type/function arms).
2. `resolve_cursor` dot-receiver arm (`navigation.mt:1725-1746`): imported site → `resolve_module_member(provider, member)`; shadowed local field → `none` (skip the alias module and enum/static fallbacks); otherwise current behavior. The split continuation already resolves via the exact member span `(5,8)`.
3. `handle_definition` (`navigation.mt:367`; `alias_member_module_path` fallback at `383`, then builtin/local/index): a resolved local field must write `null` and skip the module/index fallbacks (this is the experiment's leftover bogus `left.mt (0,0)`); an imported value resolves to the provider declaration.
4. References `handle_references` (`lsp/references.mt:38`; arms static `91`, scoped local `102`, module `120`, global `138`): add an imported-value arm enumerating the selected provider only — provider declaration + provider-internal bare uses + importer `ImportedValueSite` spans across open documents — honoring `includeDeclaration`, and dropping other-provider sites (`b.BONUS`/right), named-argument labels, struct fields and the shadowed local read. Root over-collection: `emit_member_reference` (`references.mt:526`) matches every member of the name with no receiver/module identity. A local-field result returns no module/global spelling hits (empty or same-file field region); preserve the scoped-local, static-method and free-function arms.
5. `handle_prepare_rename` (`lsp/rename.mt:919`): local field → `null` (today it returns the token range before proving eligibility); imported value → the true member range in negotiated coordinates. Rename edits already follow the shared cursor identity (the experiment's navigation hunk produced 24/24 and the field refusal via `query/rename.mt:1636` member-after-dot); keep one canonical declaration anchor + exact use set regardless of cursor, no spelling-only fallback, and block publication on any unknown affected site. Do not merge `experiment.patch` standalone.
6. Additive fixture extensions from `START-HERE.md §1` (not in the committed 6-row oracle): `includeDeclaration=false` (declaration+use when true, use-only when false), inner-block shadow and after-block scope exit. Keep the committed six rows green.

**Separate test commit — memory assertion gaps: DONE in `7d42f596` (test-only).** `tools/rename_memory_check.py`: `pull_diagnostic_report` now requires `result.kind == "full"` in addition to `items`; the late refusal loop requires **no `result` key at all** (a refusal is a JSON-RPC error frame; the old check tolerated a result with empty `changes`/`edits`, including `documentChanges`, `{}`, or `null`); and new `tools/rename_frame_control.py` adds negative `parse_lsp_frames` cases for unframed/inter-frame garbage, invalid `Content-Length` header skip, and the truncated-payload marker. Verified: frame control PASS; diagnostic control PASS on the real `kind=full` report + known-error rejection; `rename_memory_check.py tmp/mtc-dev 300` PASS (1000 result-free after-candidate refusal frames, rss 10756→10756 growth 0; collision/success/definition controls 0 KiB). These were harness gaps, not observed malformed server responses.

**DESIGN C/D — overlay provider/importer verifier: explicitly NOT started; mandatory before merge.** Two isolated module graphs via the existing loader-backed `check_program_with_source` (`cache=null`, `require_resolved_imports=true`, real importer roots + complete original/candidate `open_docs`, `FrozenDocument` freshness/digest, fail-closed on `Unknown`/`Conflict`/stale/missing/extra/swapped/wrong-document candidates; join `imported_value_sites`→`value_binding_ids`; per-document prefix deltas; negative comparators). B must be independently reviewed before C/D.

**Final qualification NOT run on a finished B2 tree (the consumer is absent).** Outstanding: nav 6/6 green, `run.sh` 24/24, regression 76, 61 editor LSP, E2E, in-language `rename_test`, strict guard assessment with baseline unchanged, `lsp_conformance`/snapshots, three `scale.py` runs, `tools/bootstrap.sh` fixed point, `test/mt` 199/0, goldens, cache isolation, memory 300. No final c2/c3 SHAs. Untracked `evidence/`, `third_party/` left alone; generated `__pycache__` removed.

---

## M5.1.15 — independent review: local/import-alias shadow miscompilation fixed; cross-doc identity + overlay verifier still open (2026-12-26)

**Review / branch.** Independent kit `Milk-Tea-M5.1.15-Review-b1bad3c.zip` (`START-HERE.md`, `REVIEW.md`, `DESIGN.md`, `README-PROBES.md`, `RESUME.md`); review base `c7132b5`, reviewed head `b1bad3cb3517cf44ff099529da1b58585ec73afb`, branch `feat/m5.1-semantic-rename`. HOLD at `b1bad3c`: no merge, release, tag, seed rotation, syntax change or M5.2; the main-worktree clay/reflection WIP and untracked `evidence/`, `third_party/` were not touched. The reviewer's experimental `lowering.patch` was studied and used as a tested starting point only, not merged as a standalone patch.

**Reproduced on untouched `b1bad3c` (raw evidence retained in the session scratchpad).**
- P0 wrong code after a successful rename: `minimal/main.mt` does `import left as a` then `let a = Box(BONUS = 5); return a.BONUS`. The local shadows the alias, so the field read must be 5, but lowering emitted `return left_BONUS` (exit 3). `verify.sh` shadow exit=3 vs distinct local `box` exit=5; `cli.py` box→a preview/apply 5→3 (`AssertionError`); `local.py` let/var × BONUS × decl/use four rows FAIL 5→3 (the OTHER-field and distinct/twins/dirty-switch/two-importers/utf16 controls already passed).
- P1 cross-document: `routes.py` `split` leaves the importer reference after a dot-newline unedited (`split-decl` sema unknown member BONUS; `split-use` `rename/incomplete`); `shadow`/`both-fields` over-edit the unrelated local Box field in `extra()` because the qualified receiver is matched by spelling, not bound identity (`shadow` after edit `unknown field Box.REWARD`; `both-fields` masked at 13 on the buggy lowering). LSP summary on `b1bad3c`: **14/24**.
- Test false positive: `assert_no_error_diagnostics` read `result.diagnostics` while the server emits `result.items`, and tolerated a missing/error result; `diagnostic_control.py` fed a real severity-1 report and the helper accepted it (`FAIL: helper accepted known error`).
- Already green on `b1bad3c`: the committed overlay/loader + prior-probe matrix `regression/run.sh` **76/76** (52 prior assignment/probe/distant/imports + dirty.py 24: shift/new/both/consumer/alias/local × open-order × decl/use), and the in-process after-candidate refusal RSS loop (`b1bad3cb`).

**Commits this session (pushed).**
- `102e61a0` `test(rename)`: permanent M5.1.15 review probes under `tools/rename_review/` (verify.sh + minimal/, cli.py, local.py, routes.py, check.py, diagnostic_control.py, run.sh, regression/ including previous/), committed as the red TDD checkpoint. `tools/rename_review/run.sh <mtc> <repo>` is intentionally red at this commit (defect repro); `regression/run.sh` is the green 76-probe overlay/prior matrix.
- `c684c168` `lowering`: DESIGN A lexical precedence. `lower_identifier_member`'s import resolution at `lowering/member_access.mt:198` now also requires `not type_helpers.shadows_import_alias(ctx, id.name)`, matching sema `try_imported_member` (`scope_get != null → none`) and the existing method/call guard (`member_access.mt:597`, `lowering.mt:5134`). The generic/chained type-namespace arms (260/298/754/779) and const/format/type-helper lookups were audited and left unchanged: they are variant/type-alias/static-method paths, not value constants, sema's scope guard already blocks a shadowed alias resolving as a module type there, and there is no failing value probe (review: only change additional paths with evidence).
- `2176b92d` `rename`: Finding 4 test-gap hardening, `tools/rename_memory_check.py` only. `pull_diagnostic_report` fails closed (dict response, no RPC error, dict result, `items` list, both range endpoints); `assert_no_error_diagnostics` reads `items`, rejects severity 1, and compares against an optional baseline error set (before/after preview); `assert_exact_edits` pins the exact edited-document URI set and edit endpoints; the after-candidate monitor parses every Content-Length frame (`parse_lsp_frames`), asserts each of 1000 is a result/edits-free `rename/incomplete` refusal with marker==frame count, reports inconclusive (never vacuous 0 KiB) on <2 RSS samples, and adds a monotonic 180s poll deadline. Both early-collision and after-candidate refusal loops are kept.

**Verified after the fixes (dev `tmp/mtc-dev`, `--no-cache`, seed stage0).**
- `verify.sh`: shadow exit 3→5 with generated C `return a.BONUS`; distinct 5. `cli.py` box→a preview+apply 5→5. `local.py` **8/8**.
- LSP review suite **18/24** (the reviewer's lowering-only trial number). Residual six red rows are exactly the not-yet-done B/C/D work: `split-decl/use`, `shadow-decl/use`, `both-fields-decl/use`. `shadow` is now before=15 (the correct 3+7+5; the old 13 was itself the P0 defect) with after=1 `unknown field Box.REWARD`; `both-fields` is 15 before and **19** after the still-over-broad wrong-field edit (the reviewer's documented unmasking: local REWARD=9 replaces BONUS=5, 3+7+9=19). These are rename identity/verifier bugs, not lowering regressions; the lowering fix makes them visible instead of masking both receivers as the imported constant.
- `tools/rename_review/regression/run.sh tmp/mtc-dev` → **76/76**, `REGRESSION_A_EXIT=0` (committed copy from its repo location). `diagnostic_control.py tools/rename_memory_check.py tmp/mtc-dev` → real severity-1 items, `PASS: helper rejected known error`, exit 0 (was FAIL).
- `python3 tools/rename_memory_check.py tmp/mtc-dev 300` → `MEMCHECK_EXIT=0`, `rename_memory_check: PASS`: success-s1/s2/s3 growth 0/0/0 KiB medians 4.02/3.91/3.91 ms; shorter-X 16 KiB; early-collision 0; refusal-after-candidate frames=1000 rss 10660→10660 growth 0; definition 0; large-long-name 0 median 31.50 ms.
- `tools/mtc-tools refactor_guard --check` ok; `tmp/mtc-dev test projects/mtc -I . --timeout 120` → 34 files / 0 failed; dev build 282 objects, `BUILD_EXIT=0`.

**Still open (honest residual; do not recommend merge until A+B/C/D + qualification pass together).**
- DESIGN B — bind the member token, not just receiver spelling. Reuse `d9b06c34`'s `ImportedValueSite` (receiver node + borrowed module/member strings; extend with the member identifier's exact byte span and resolved provider module identity) across `lsp/cursor.mt dot_receiver_at` (single-line/contiguous; misses a dot split across whitespace/comments/newlines), `lsp/navigation.mt resolve_cursor`, and `lsp/rename.mt` definition/references/prepareRename/rename. A scoped local receiver is a local even when its spelling is also an import alias; definition and either cursor must yield one exact plan; dedup facts by span, refuse conflicts; remove count-based authorization once exact coverage exists. Fixes `split` (missed continuation use) and `shadow`/`both-fields` (over-broad local-field edit).
- DESIGN C/D — finish the document-aware provider/importer candidate overlay verifier (the recorded `imported_value_sites` consumer; until then that field is write-only and strict `--ratchet` dead-export proof is unsatisfiable): one request-owned virtual-root `check_program_with_source` with `cache=null`, `require_resolved_imports=true`, and an `open_docs` overlay; import the provider plus every affected open importer; `FrozenDocument` URI/path/bytes/version/digest snapshots with post-region freshness; fail closed on parse/lex/sema errors, `Unknown`/`Conflict`, unmappable module names, stale documents, missing/extra/swapped/wrong-document edits; no disk fallback and no skipping open docs; join importer `imported_value_sites` to provider `value_binding_ids`/declaration spans; per-document prefix deltas; one immutable plan feeds both verification and LSP-coordinate rendering; negative comparators (omit continuation use, add local field, swap equal-count bindings, change version, remove an importer, substitute another provider's equal-valued export) must refuse atomically. Keep the verified region ownership and bounded memory (no region-owned pointers escape).
- Full Tier-2 qualification NOT re-run on this final tree: 61 editor LSP (`tools/rename_lsp_check.py`), E2E, in-language `rename_test`, strict `tools/mtc-tools refactor_guard --check --strict --ratchet`, `lsp_conformance`/snapshots, three `scale.py` cold runs, `tools/bootstrap.sh` fixed point, `test/mt`, recorded goldens, and the cache-isolation probe (memory + both refusal loops are green). The reviewer's lowering-only trial reported 18/24 + CLI + 76 prior + 61 editor; the first-hand green evidence here is verify/cli/local, 76 regression, diagnostic control, memory check, guard and dev self-tests. Final c2/c3 SHAs and complete qualification evidence remain outstanding.

**Current test seam (supersedes the M5.1.14 env hook).** `MTC_TEST_INJECT_BAD_PLAN` was removed in M5.1.15 c1 (`6bc398f1`) and is ignored; the deterministic post-candidate refusal trigger is the explicit in-process entry `rename.handle_rename_test_inject_bad_plan`, driven by `tools/rename_refusal_rss.mt` (1000 refusals; exit 0/11/43/44/46/47/48 encodes live cache/source/binding/diagnostic preservation) and `tools/rename_cache_isolation.mt`. Both early (stdio collision) and late (in-process after-candidate) refusal memory tests are kept.

---

## M5.1.14 correction — candidate analysis lifetime and permanent tests (2026-12-26)

**Parent / candidate / pushed commits.** Parent `c7132b5` (M5.1.13). Candidate worktree `m511`. Focused commit `5c49c81` (rename.mt + tools/rename_cache_isolation.mt + tools/rename_memory_check.py). No merge/release/tag/version/seed; no M5.2; no feature expansion.

**Reproduced regression (before fix).** `python3 warm.py <mtc> 12 1000 rename`: RSS 15,124 KiB at request 1 → 53,604 KiB at 1000 (growth ~38.5 MiB). Definition-only control stable at 12,892 KiB. Cause: `speculative_analysis` allocated candidate source/AST/analysis outside any owned region; the owned source copy and several offset vectors had no bounded lifetime.

**Ownership fix (production version of the reviewed experiment.patch).** `candidate_binding_preserved` creates a request-owned `heap.create_region()` AFTER the live `parsed_analysis_for` lookup; `begin_region`/`defer end_region(previous); region.release_all()` restores the previous allocator and frees every candidate allocation on every exit (success and all refusals). The original analysis is borrowed from the live cache and is not freed; no live workspace/cache operation runs inside the region. `speculative_analysis` no longer releases parse/lex diags individually (region-owned). Stale multiset comments corrected. The manual per-vector releases inside the function are region no-ops and were left to match the verified experiment; the region is the single owner.

**Test seam.** `MTC_TEST_INJECT_BAD_PLAN=1` pushes a malformed `RenameEditSpan` (line 1 col 1 length 1) into the plan below the early filters, so the refusal path runs an isolated candidate analysis and then refuses. Env-gated; off in production. **[M5.1.15 update — this env hook is retired.]** The `MTC_TEST_INJECT_BAD_PLAN` environment seam was removed in M5.1.15 c1 (`6bc398f1`) and is now ignored; the deterministic trigger is the explicit in-process entry `rename.handle_rename_test_inject_bad_plan`, driven by `tools/rename_refusal_rss.mt` and `tools/rename_cache_isolation.mt`. The env-gated description above is the historical M5.1.14 mechanism, kept for the labeled record; the current seam is documented in the M5.1.15 section at the top.

**Permanent tests.**
- `tools/rename_memory_check.py` (Linux VmRSS): 3 sessions × 1000 unchanged success previews (N+1 edits asserted, definition+diagnostics interspersed), refusal-after-candidate memory (injection), definition control, and a 120-use/long-name document. Asserts RSS growth 100→final < 12 MiB. Post-fix: success growth 12/140/12 KiB; refusal 0 KiB/300; definition 0 KiB/300; large 0 KiB/300. Pre-fix success growth ~35,000 KiB.
- `tools/rename_cache_isolation.mt`: real `rename.handle_rename` + query-engine service against a warmed in-memory workspace. Success emits 2 REWARD edits; injected malformed plan returns `rename/incomplete` error with no edits; live content hash, backing source, BONUS binding and diagnostics unchanged after both paths. Exit 0. Build: `<mtc> build --single-file -I projects/mtc/src tools/rename_cache_isolation.mt -o tmp/v514/cache_isolation && tmp/v514/cache_isolation`.

**Cache.mt interpretation corrected.** `cache.mt` exit 42 is the raw `parsed_analysis_for` API replacing a path-keyed entry when called twice with different source — expected API behavior, not rename-service isolation. The production preview uses `speculative_analysis` outside that caching API; `rename_cache_isolation.mt` exit 0 is the service-boundary proof. Live workspace cache semantics unchanged.

**Performance.** scale.py 3 cold runs, 480 refs median ~0.352 s (M5.1.13 0.36 s, M5.1.12 4.87 s); all N+1 edits. Warm median ~4.2 ms/preview at 12 uses, ~31.5 ms at 120 uses.

**Qualification.** Kit `regression/run.sh` 76/76 PASS (52 prior + 24 dirty). Permanent `tools/rename_lsp_check.py` 61/61 PASS. `tools/mtc-tools refactor_guard --check` ok. `tools/bootstrap.sh` fixed point; `build/stage2/mtc test test/mt` 250/0. Dev self-tests `tmp/mtc-dev test projects/mtc` 34/0. LSP conformance/snapshots/Tier-2 goldens not re-run independently this milestone.

**Remaining limitations / open work.** Only the declaring document is candidate-verified; unchanged references in affected importers are not independently analyzed (importer candidate verification with an isolated immutable provider/importer overlay is the next phase, tracked open). `speculative_analysis` discards parse/lex diagnostics and always returns Some; Unknown/Conflicting evidence and new relevant errors need explicit rejection with baseline comparison. A vector of paths is not yet an immutable source/version snapshot; JSON is still built during discovery; per-byte edit scan and per-use candidate-site scan remain (the major speedup came from hoisting offset math). Free functions/methods/fields remain unverified. No merge/release/seed/M5.2.

**Next exact step.** Isolated immutable provider/importer overlay + checked document-indexed typed edits; validate every affected reference including unchanged ones; freshness check before rendering; then free functions/methods.

---

## M5.1.13 correction — cache isolation and performance (2026-12-25)

**Parent / candidate / pushed commits.** Parent `5687b59` (M5.1.12). Candidate worktree `m511`. One focused commit `a2496f6` (rename.mt). No merge/release/tag/version/seed; no M5.2.

**Tested binaries.** Dev `tmp/mtc-dev` rebuilt `--no-cache`; `build/stage2/mtc` from bootstrap (fixed point). Working tree clean.

**Cache isolation.** `speculative_analysis` (uncached parse+check) replaces `workspace.parsed_analysis_for` for candidate analysis; original uses cached entry (cache hit). NOTE: the standalone `cache.mt` probe exits 42 — that is the raw `parsed_analysis_for` API replacing a path-keyed entry when called twice with different source (expected API behavior), NOT proof of rename-service isolation. The production preview uses `speculative_analysis` outside that caching API; service-boundary isolation is proven by `tools/rename_cache_isolation.mt` (M5.1.14), which exits 0 with the live hash unchanged after success and refusal.

**Performance.** Precomputed doc_span byte offsets/ends/deltas (removed O(N^3) position_to_byte_utf8 per edit per use). apply_edit_spans single forward pass. Scale: 480 refs 0.36s (M5.1.12 4.93s, M5.1.11 0.38s). All returned N+1 edits.

**Regression matrices.** Kit run.sh: 76/76 PASS (52 prior + 24 dirty). Permanent harness: 61/61 PASS. Refactor guard: ok. Dev self-tests 34/0. test/mt 250/0. Bootstrap passed.

**Omissions.** Free functions/methods/fields remain unverified. Importer candidate verification (cross-document candidate analysis with module resolution) not yet implemented; only declaration document verified. LSP conformance/snapshots/Tier-2 goldens not re-run. No merge/release.

**Next exact step.** Extend candidate verification to importer documents (isolated candidate dependency graph) and then free functions/methods.

---

## M5.1.12 correction — document-aware plans and individual binding comparison (2026-12-25)

**Parent / candidate / pushed commits.** Parent `b3eebd9` (M5.1.11). Candidate worktree `m511`. One focused commit `9726283` (rename.mt + tools/rename_lsp_check.py). No merge/release/tag/version/seed; no M5.2.

**Tested binaries.** Dev `tmp/mtc-dev` rebuilt `--no-cache`; `build/stage2/mtc` from bootstrap (fixed point). Working tree clean.

**Cross-document regression fixed.** `RenameEditSpan` now carries `doc_index`; frozen document list per request; spans grouped by document; candidate verified per declaration document. All 10 imports cases (pad0/6/8/9/10 × decl/use) pass, including declaration cursor on provider.

**Individual binding comparison.** Replaced multiset authorization with position-mapped per-reference comparison: each original target use mapped via per-document prefix-delta; candidate site at mapped position must bind to candidate declaration; reverse coverage checked. `value_binding_ids` dereferenced correctly (ptr[ptr_uint]); strict-type warning eliminated.

**Regression matrices.** Kit run.sh: **52/52 PASS** (assignment 18/18 ×2, probe 12/12, distant 12/12, imports 10/10), RUN_RC=0. Permanent harness: **61/61 PASS** (51 + 10 imports). Refactor guard: ok. Dev self-tests 34/0. test/mt 250/0. Bootstrap passed.

**Omissions.** Free functions/methods/fields remain under existing conservative gates (unverified). Isolated candidate workspaces (no live cache mutation) verified by inspection: parsed_analysis_for caches by (path, hash), candidate has distinct hash so original entry untouched. LSP conformance/snapshots/Tier-2 goldens not re-run. No merge/release.

**Next exact step.** Extend document-aware candidate verification to free functions and methods (owner identity), then imports overlays with freshness recheck.

---

## M5.1.11 correction — independent candidate binding verification (2026-12-25)

**Parent / candidate / pushed commits.** Parent `5c9032c` (M5.1.10). Candidate worktree `m511`. Two focused commits: scope fix `22f9697` (`scope.mt`: multiline assignment RHS + local initializer) and candidate verifier `12371e6` (`rename.mt`: `candidate_binding_preserved`, `RenameEditSpan`, `apply_edit_spans`). No merge/release/tag/version/seed; no M5.2.

**Tested binaries.** Dev `tmp/mtc-dev` rebuilt `--no-cache` (build succeeded); `build/stage2/mtc` from bootstrap (fixed point). Working tree clean except untracked evidence/third_party/review kit.

**Independent candidate verification (same-file constants).** `candidate_binding_preserved` builds candidate source in memory via `apply_edit_spans` (no disk writes), analyzes original and candidate with `workspace.parsed_analysis_for` (same single-file analysis), and compares binding-id multisets: candidate must be original multiset with every occurrence of the original declaration id replaced by the candidate declaration id; all other ids (including unedited destination-name uses) preserved exactly. Missing evidence fails closed. Wired into `build_identity_edits_json` for kind 4 same-file renames as an additional gate before rendering. This is semantic binding comparison, not occurrence counting: a capture (use resolves to a local) changes the multiset and is refused even when compilation/runtime output is identical (equal-value case).

**Scope fix.** `stmt_line` for `stmt_assignment` and `stmt_local` now uses `analyzer.expr_last_line` on RHS/initializer, so multiline `result = (BONUS + 1)` and locals with multiline initializers no longer truncate the scope.

**Regression matrices.** Kit `run.sh`: **42/42 PASS** (assignment 18/18 ×2, probe 12/12, distant 12/12), `RUN_RC=0`. Permanent harness: **51/51 PASS**. Refactor guard: **ok**. Dev self-tests: **34/0**. `test/mt`: **250/0**. Bootstrap: **passed**.

**Evidence-coverage table.** Constants (kind 4, same-file): scope fix + module duplicate + local capture + independent multiset candidate verification — covered. Free functions (kind 2): module duplicate + count — count only, candidate verification not yet extended (fail-closed via existing gates). Static/instance methods (kind 1): owner resolution + owner collision + count — candidate verification not yet extended. Cross-document imports: closed-definition gate; candidate verification same-file only. Fields (kind 3): fail-closed. Unknown/unavailable: fail-closed.

**Omissions / honest skips.** Full architectural candidate verification (frozen candidate documents, prefix-delta position mapping, candidate re-parse for methods/imports/free functions, unedited destination-use preservation checks beyond multiset) is not yet implemented; only same-file constants use the new verifier. Cross-document and other categories remain under existing conservative gates. The 88-request snapshot, goldens, lsp_conformance, Tier-2 sweeps and runner stress were not re-run. No merge/release/tag/version/seed; no M5.2.

**Next exact step.** Extend `candidate_binding_preserved` to free functions and methods (owner identity comparison), then to open-document imports (per-document candidate analysis + freshness recheck), replacing the duplicated count traversal once exact coverage is enforced.

---

## M5.1.10 correction — verified destination binding (2026-12-25)

**Parent / candidate / pushed commits.** Parent reviewed head `d43cf5b3` (M5.1.9). Candidate worktree `m511` on `feat/m5.1-semantic-rename`. Two focused commits pushed (fast-forward): scope fix `52b7275` (`scope.mt`, `semantic/analyzer.mt`) and verifier addition `b7e80b4` (`lsp/rename.mt`). No merge, release, tag, version or seed change; no M5.2.

**Tested binaries.** Dev `tmp/mtc-dev` rebuilt with `--no-cache` from edited source (build succeeded); `build/stage2/mtc` from `tools/bootstrap.sh` (fixed point). Working tree clean after push except pre-existing untracked `evidence/`, `third_party/`, review kit (untouched).

**Root cause (scope inaccuracy).** `stmt_line` approximated a multi-line `return`/expression statement by its first line (`r.line`/`ex.line`), so a scope ending in a grouped or multi-argument returned expression was truncated to the opening line. A local declared in the same block then appeared to end before a use on a continuation line, so the M5.1.9 capture check (`local_binding_line`) missed it and the rename emitted edits that silently rebound the use to the local (exit 10 instead of 4). `expr_last_line` also omitted identifier/char/bool/null leaves and operator lines. Fix: compute statement last line from the expression via the now-public `analyzer.expr_last_line`, extended to those leaves and binary-op lines. `branch_body_end` then spans the full block. Both cursor directions and all three layouts (single/group/call) now refuse capture.

**Independent verifier (binding preservation).** Added `count_resolved_identity_uses`, a separate enumeration of resolved uses of the target identity per document (mirroring but not sharing code with `identity_document_edits`). `identity_document_edits` gained an `edit_count` out-param; after collection the total edit count is compared to the independently counted use total, and on mismatch the plan is refused atomically (`partial`/`rename/incomplete`, zero edits) instead of emitting a partial edit set. This detects a deliberately dropped use even when compilation and runtime output would hide the rebinding.

**Regression matrices.** Kit `run.sh` on dev binary: **24/24 PASS** (probe 12/12, distant 12/12), `RUN_RC=0` (was 8 failing rows: group/call capture decl/use in both suites). Permanent harness `tools/rename_lsp_check.py`: **51/51 PASS**. Refactor guard: **ok**. Dev self-tests: **34 files, 0 failed**. `test/mt`: **250 files, 0 failed**. Bootstrap fixed point: **passed**.

**Evidence-coverage table.** Constants (kind 4): scope fix + module duplicate + local capture + independent count — covered. Free functions (kind 2): module duplicate + count — covered. Static/instance methods (kind 1): owner resolution (parsed extending block, independent of receiver) + owner-scoped collision + count — covered. Dirty buffers: scope uses parsed AST of the unsaved buffer; independent count reads `ws.document_source` — covered. Imported resolution: closed-definition gate + count over open documents — covered. Fields (kind 3): fail-closed, excluded — covered. Unknown/unavailable analysis: never blocks on absence; only proven conflict refuses.

**Omissions / honest skips.** The 88-request `lsp_snapshot` vs `cb980d1a`, recorded goldens, `lsp_conformance`, Tier-2 area sweeps, and full runner stress were not re-run: changes are two LSP files plus verifier addition, no CLI/engine/version/seed change. The full architectural candidate re-analysis (frozen candidate documents, prefix-delta mapping, candidate re-parse) described in `ARCHITECTURE.md` is not yet implemented; the independent count check is the first consumer-level verification and the scope fix closes the reported regression. Goldens re-recorded only for reviewed behavior change. No merge/release/tag/version/seed; no M5.2.

---

## M5.1.9 correction — unified destination validation for constants, free functions and static methods (2026-12-25)

**Baseline / branches.** Same `feat/m5.1-semantic-rename` branch in the isolated `m511` worktree; reviewed M5.1.8 tip `d6ca3524` (source `e7691045`, permanent tests `1dfa2c21`, docs `d6ca3524`). Independent review `Milk-Tea-M5.1.9-Review-Agent-Kit.zip` (`START-HERE.md`, `probe.py`, `check.py`, `check_order.py`, `order.py`, supplied `current.jsonl` = `d6ca3524`, `previous.jsonl` = `6da0786a`, `order.jsonl`). No merge to main, no release/tag/version/seed change, no M5.2; the unrelated main-worktree clay WIP and the worktree-local untracked `evidence/`, `third_party/`, review zip and extracted kits were neither committed nor removed.

**Failures reproduced before any change (live `probe.py` on the M5.1.8 binary; `check.py` expects five failing rows; `check_order.py` expects both order variants to refuse).** Positive controls preserved: `safe-*`/`other-*` constant renames (4 rows) and `static-new_sum` succeed with 2 edits rc `3`; M5.1.8 comment/collision/constant/field/module-internal behaviors stay green (35 permanent checks).

- *Module constant capture (`capture-decl`, `capture-use`).* `BONUS → REWARD` with `let REWARD = 9` in `main` before `return BONUS` emitted 2 edits and changed runtime `3 → 9`: the destination name was not checked against locals in scope at each use. A same-spelled local in an unrelated function must not block (the `other-*` control).
- *Duplicate module declarations (`duplicate-constant`, `duplicate-function`).* Renaming a module `const`/free function into an already-declared module value produced an invalid program (rc `12 → 1` / `3 → 1`) instead of refusing; there was no module-namespace destination check.
- *Static method collision (`static-points`).* `Sample.sum → points` where Sample already declared `points()` emitted 2 edits and changed `3 → 5`; `definition_owner_name` excluded static methods (`this_receiver_name` skips `mk_static`) and depended on a preceding non-static method (`method.line <= target_line`), so owner was `none` for an all-static block. `check_order.py` showed the `first` (all-static) variant did not refuse while the `after` (instance method present) variant did — the decision depended on unrelated method order. "Adding an unrelated instance method first changes the decision to refusal."
- *No unified destination policy.* Method collision (kind `1`) was the only destination check; module values (kind `2`/`4`) and local capture had none.

**Root-cause direction (parsed declarations, semantic ownership, resolved binding information — no new source-text heuristics).** Owner came from `this`-receiver availability rather than the parsed `extending` block; there was no module-scope duplicate check over top-level bindings; and there was no binding-preservation check over the locals in scope at each bare use. The kit requires declaration ownership independent of implicit receiver availability, destination collision detection, and conservative refusal when correctness cannot be established.

**Fixes (LSP `lsp/navigation.mt`, `lsp/rename.mt`; transport-only, no query-layer import).**

1. **Declaration ownership independent of receiver availability.** `navigation.definition_owner_name` no longer wraps `this_receiver_name` (which skips `mk_static` and scans `method.line <= target_line`). It reads `workspace.document_analysis_for` + `enclosing_decl_index` and, when that top-level declaration is a parsed `decl_extending_block`, returns the extended type name unconditionally. Static methods now receive their owner (`Sample`), and unrelated instance methods/order no longer affect the answer; comments at column zero still do not split the region (they are not declarations). `this_receiver_name` is retained unchanged for `this` hover (static methods correctly have no `this`).
2. **Module-scope destination duplicate check.** New `navigation.module_declares_name`: collects the parsed scope bindings (`scope_mod.collect_bindings`) and returns true when any top-level binding (`is_toplevel`) is already named `new_name`. Applied in `build_identity_edits_json` for free-function (kind `2`) and module-value (kind `4`) renames when `new_name != name`; a positive match sets `collision` and returns empty before any edit. Method names are not top-level bindings, so type-owned collisions use `type_declares_method`.
3. **Binding-preservation (capture) check.** New `navigation.local_name_captures_at`: returns true when `scope_mod.local_binding_line(bindings, new_name, use_line)` is `Some` — i.e. a non-top-level local/parameter named `new_name` whose scope range `[line, scope_end]` encloses the use and is declared at or before it. Scope ranges make a same-named local in an unrelated function non-enclosing (no false block), and nested blocks follow the parsed scope model. Called in `identity_document_edits` for every included bare use (`occ_role == 0`) of a bare-inclusive rename; a hit sets the `dest_conflict` ref (threaded as the build's `collision` ref) and the post-enumeration check discards the partial JSON and returns empty.
4. **Unified destination-validation policy.** The method collision guard (kind `1`, `type_declares_method`) now also covers static methods (owner resolved). Module duplicate and local capture route through the same `collision` signal; `handle_rename` answers a single `-32603 rename/incomplete: the destination name cannot be bound safely: it is already declared in the target owner/namespace, or it would be captured by an existing local binding; ...` with zero WorkspaceEdits and no `result`. Unknown/unavailable analysis never blocks (only a proven conflict refuses); the closed-definition, interpolation, partial and field gates are unchanged. `identity_retry`/refusal behavior in `query/rename.mt` is untouched.
5. **Static-method identity parity.** With owner resolved, `classify_identity_kind` returns method kind `1` for static methods, so `exclude_bare=true` applies (competing locals excluded) and the declaration-inclusion/completeness gate works; `static-new_sum` renames the def + `Sample.sum()` call (2 edits, rc `3`).

**Permanent executable regressions (`tools/rename_lsp_check.py`, stdlib only; prior 35 cases unchanged).** Harness grows **35 → 51**: `m519 constant safe decl/use` (2 edits, rc `3`), `m519 constant capture decl/use` (refuse, rc `3`), `m519 constant other decl/use` (2 edits, rc `3`), `m519 duplicate constant` (refuse, rc `12`), `m519 nested capture` (refuse) and `m519 nested non-enclosing` (2 edits) exercising scope-range precision, `m519 dirty-buffer capture refuses` via `didChange`, `m519 static new_sum` (2 edits, rc `3`), `m519 static points` (refuse), `m519 order first/after` (both refuse), `m519 duplicate function` (refuse, rc `3`), and `m519 other-type control` (2 edits, rc `3`, Other.points not a Sample collision).

**Independently reproducible evidence (final tidy-formatted source; dev `tmp/mtc-dev`).**

- Kit serial run: `bash run.sh <abs>/tmp/mtc-dev` → evidence dir; `python3 check.py observed.jsonl` → **10/10 PASS**, `CHECK_RC=0`; `python3 check_order.py order.jsonl` → **2/2 PASS**, `ORDER_RC=0` (all four capture/constant/static/duplicate rows now refuse; both static order variants refuse).
- Permanent scripts: `tools/rename_lsp_check.py tmp/mtc-dev` → **51/51 PASS**, `HARNESS_RC=0`.
- Structural guard: `tools/mtc-tools refactor_guard --check` → **ok**, `GUARD_RC=0`.
- Formatting: `tools/format_lint.sh --check` is clean for the two touched files (`navigation.mt`, `rename.mt`); `server.mt` and `main.mt` are reported stale but are pre-existing on `d6ca3524` (untouched by M5.1.9, tracked-clean) and were not reformatted to keep the diff focused.
- Dev build: `tmp/mtc-dev` rebuilt with `--no-cache` from the edited source → build succeeded.

**Omissions / honest skips.** The 88-request `lsp_snapshot` vs `cb980d1a`, the recorded `golden_cli`/`golden_diag`/`golden_lint`/`golden_format` oracles, `tools/bootstrap.sh` fixed-point, `build/stage2/mtc test test/mt`, `tools/mtc-tools lsp_conformance`, Tier-2 area sweeps, and the full runner stress were not re-run this milestone: M5.1.9 changes only two LSP files (`navigation.mt`, `rename.mt`) plus the harness and docs, with no CLI/local-engine/runner/version/seed change, and the kit (10/10) + 51 harness cases exercise the affected wire shapes. The collision message string is LSP-only and still begins with `rename/incomplete`. Goldens are re-recorded only for a reviewed behavior change, never to silence a difference. No merge, release, tag, version or seed change; M5.2 not started; branch to be fast-forward pushed to `origin/feat/m5.1-semantic-rename`.

**Residuals and explicit non-goals.** The shared navigation/scope resolver can still conflate a bare exact-name local with a method for hover/definition/references; M5.1.9 fixes the rename write path via resolved owner/kind and per-occurrence identity and does not rewrite the shared resolver. Full struct-field rename (declaration span + constructor labels + reads) remains unimplemented; such targets refuse zero-edit `rename/incomplete`. Closed/never-opened module editing and a project-wide index remain out of scope; ambiguous, unresolved, label/capture/parameter, interpolation-incomplete, declaration-incomplete and destination-collision targets fail closed with zero edits, and no lexical/spelling fallback was revived. No merge, release, tag, version or seed change; M5.2 not started.

---

## M5.1.8 correction — semantic owner/kind classification, destination collision refusal, and module-constant rename (2026-12-25)

**Baseline / branches.** Same `feat/m5.1-semantic-rename` branch in the isolated `m511` worktree; reviewed M5.1.7 tip `6da0786a` (source `e7691045`, permanent tests `1dfa2c21`, docs `6da0786a`). Independent review `Milk-Tea-M5.1.8-Review-Agent-Kit.zip` (`START-HERE.md`, `probe.py`, `check.py`, supplied `base.jsonl` = `788aeee5` and `current.jsonl` = `6da0786a`, plus the preserved M5.1.7 runner control `runner517.py` / `parallel517` and `runnercheck.py`; the zip and extracted `kit-m518/` live outside both git worktrees and were not committed). No merge to main, no release/tag/version/seed change, no M5.2; the unrelated main-worktree clay WIP and the worktree-local untracked `evidence/`, `third_party/`, review zip and extracted kits were neither committed nor removed.

**Failures reproduced before any change (live `probe.py` on the M5.1.7 binary and the supplied `current.jsonl`; `check.py` expects four failing rows).** Positive controls preserved: `plain` and `indented` comments crossed with `use`/`decl` all succeed with 3 edits rc `22`, and the M5.1.6/M5.1.7 shadow/capture/two-types/field/module-internal/closed behaviors stay green (30 permanent checks).

- *Column-zero comment makes method rename cursor-dependent and over-broad (`comment-use`, `comment-decl`).* Moving the doc comment to column zero between `extending Sample:` and `function sum()` made the M5.1.7 indentation/less-indented scan stop at the comment line (indent `0` < method indent `4`) and `header_is_extending('# docs')` return false, so the resolved method was classified as a free function (`exclude_bare=false`). The bare local `sum` and the inner `points=9` were then included: **5** edits and the capture runtime `22 → 26` from both cursors. A missing comment (`plain`) and an indented comment (`    # docs`) kept working.
- *Module constant rename regressed (`constant`).* `BONUS → REWARD` returned a clean 2-edit rc `3` plan on `788aeee5`; on `6da0786a` it refused (`rename/incomplete` fall-through: "target is a module-level declaration"). M5.1.7 classified the non-function value declaration (`def_role 0`) as field/other kind `3`, set `exclude_bare=true` (excluding the bare const declaration and use), and the function-only `def_included` gate never marked the const span, yielding an empty identity plan.
- *Destination-name collision silently changes execution (`collision`).* With Sample already defining `points()`, renaming `sum → points` emitted 3 edits; the edited program declares two same-signature `points` methods and still runs, but returns `10` instead of `8` on both `788aeee5` and `6da0786a`. There was no pre-edit owner/namespace collision check; the guard must not depend on a later compiler/build error.

**Root-cause direction (parsed facts, not more source-text heuristics).** Owner and kind were derived from source indentation/comments and a function-only role/declaration gate rather than from parsed declarations, semantic ownership and resolved bindings; and there was no destination conflict detection. The kit requires cursor-independent classification, destination collision detection and conservative zero-edit refusal when correctness cannot be established, with no new spelling/comment exception list and no revived lexical fallback.

**Fixes (LSP `lsp/navigation.mt`, `lsp/definition_index.mt`, `lsp/rename.mt`; service DTO/plumbing `query/rename.mt`; transport-only LSP, no query-layer import).**

1. **Semantic owner and parsed symbol kind replace the indentation scan.** `navigation.definition_owner_name` wraps `workspace.document_analysis_for` + the existing AST `this_receiver_name` (`enclosing_decl_index` + parsed `decl_extending_block`), returning the receiver type for a non-static `extending Type:` method and none for a free function/constant/field; it is independent of comments and indentation. `navigation.definition_symbol_kind` reads the new `defidx.symbol_kind_for_decl` — the `SymbolEntry.kind` the definition index records from the parsed introducing keyword (`FUNCTION` 12, `VARIABLE` 13, `CONSTANT` 14); `defidx.ensure_document` warms a lazily-indexed document from the live buffer/disk on a miss, because a declaration-cursor hover can resolve an identity through local/hover scope without the global lookup having warmed `documents` (this miss was the constant `NONE` root cause). `classify_identity_kind` is now: owner `Some` → method `1`; else `FUNCTION` → free/module function `2`; `CONSTANT`/`VARIABLE` → module value `4`; otherwise field/unsupported/uncertain `3` (fail-safe). The `identity_definition_is_method` / `leading_space_count` / `header_is_extending` text helpers are deleted.
2. **Policy follows the semantic kind; constants restored; initiating-cursor flag removed.** `exclude_bare` is true for method/field/unknown kinds and false for free-function/module-value kinds; the `member_target`/`identity_member` cursor-role parameter and the now-dead `RenameServiceResult.identity_member` / `RenamePlan.identity_member` field, default, `ROLE_MEMBER` assignment and service mapping are removed (`identity_retry` is retained). `identity_document_edits` also sets `def_included` when an appended matched occurrence sits at the exact identity coordinates (`path` + `occ.line == identity.line` + `occ.column == identity.column + 1`), not only for role-2 function definitions, so a module constant/global declaration proves inclusion; struct-field declaration/constructor labels remain excluded and the completeness gate still refuses a partial field plan atomically. No lexical/spelling fallback was added.
3. **Owner-scoped destination collision guard.** Before emitting edits for a method rename (kind `1`, new name differs), `definition_owner_name` + the new `navigation.type_declares_method(analysis, owner, new_name)` check `method_sig_for_type`, whose `Type.method` `method_sigs` keys are owner/namespace scoped. A positive existing same-owner member sets a `collision` signal and `build_identity_edits_json` returns empty; `handle_rename` answers `-32603 rename/incomplete: the destination name is already declared by this type in the same owner/namespace …` with zero WorkspaceEdits and no `result`. A same-named method on a **different** type does not match (`Other.points` ≠ `Sample.points`), and unavailable analysis never blocks — only a proven conflict refuses.

**Permanent executable regressions (`tools/rename_lsp_check.py`, stdlib only; prior 30 cases unchanged).** Harness grows **30 → 35**: `m518 column-zero comment use` and `… decl` drive the capture source with `# docs` at column zero before `function sum()` from both cursors and assert exactly the three method-only edits, applied source byte-equal to the `.sum()→.points()` / `function sum()→function points()` replacements with the bare local `sum` and inner `points=9` preserved, before=after rc `22` (not 5 edits / `26`); `m518 module constant` renames `BONUS → REWARD` at the declaration `(0,6)` with two edits, applied `src.replace('BONUS','REWARD')`, rc `3`; `m518 collision refuses` asserts the pre-existing `points()` on Sample yields a `rename/incomplete` error, empty changes/applied, no `result`, rc `8` unchanged; and the `m518 other-type control` adds `Other.points` and asserts `Sample.sum → points` still returns the three Sample edits with `Other.points` untouched, rc `8`.

**Independently reproducible evidence (final tidy-formatted source; dev `tmp/mtc-dev`, fixed-point `build/stage2/mtc`).**

- Kit serial run: `python3 probe.py <abs>/tmp/mtc-dev > obs.jsonl` then `python3 check.py obs.jsonl` → **8/8 PASS**, `CHECK_RC=0`: `plain/indented/comment × use/decl` all `22→22` (3 edits), `constant 3→3` (2 edits), `collision 8→8` (0 edits, `rename/incomplete`).
- Permanent scripts: `tools/rename_lsp_check.py tmp/mtc-dev` → **35/35 PASS**, `HARNESS_RC=0`; `tools/rename_e2e_check.py tmp/mtc-dev` → "All rename e2e runtime checks passed.", `E2E_RC=0` (label, unicode label, field, nested, nested-string, depth-limit refusal).
- Structural guard: `tools/mtc-tools refactor_guard --check` first flagged the retired `_declaration` suffix on the new index query; it was renamed `symbol_kind_for_declaration → symbol_kind_for_decl` (definition + two call sites) and the guard re-run → **ok**, `GUARD_RC=0`.
- Compiler tests: `tmp/mtc-dev test projects/mtc -I .` → **34 files / 0 failed**.
- Formatting: the four changed `.mt` files were normalized with the default source-preserving `mtc format --write` (`--tidy`/`--safe`; **not** `--canonical`, which is the AST pretty-printer that may drop blank lines/reflow and is intended for golden fixtures) and `--check` is clean, `FMT_CHECK_RC=0`. An initial mistaken `--canonical` write produced whole-file AST reflow (detached/moved doc comments, blank-line drops) in the uncommitted working tree only; those changes were reverted to `6da0786a`, the focused edits re-applied and tidy-formatted, so the committed diff is focused: `definition_index.mt +37`, `navigation.mt +64`, `rename.mt +72/−107`, `query/rename.mt +1/−7`, harness `+86`.
- Preserved runner control: `python3 runnercheck.py tmp/mtc-dev` → `bad` rc `1` unknown callable with the auto temp dir cleaned (`tmp/` iterdir `[]`), `ok` rc `8` cleaned, and explicit `-o manual` rc `8` with `manual` present (`True`) — explicit user output is preserved and not temp-cleaned. The full `runner517.py` 20-round / `parallel517` 84-concurrent stress is the M5.1.7 control and observations; `main/build_cli.mt` is unchanged in M5.1.8, so the full stress was not re-run this milestone (quick `runnercheck` green).
- Compiler gates on the frozen formatted tree: `tools/bootstrap.sh` → `BOOTSTRAP_EXIT=0`, stage1/2/3 built, `stage2.c == stage3.c` fixed point, in-suite **34 files / 0 failed**; `build/stage2/mtc test test/mt -I . --jobs 4` → **250 files / 0 failed**, `TESTMT_RC=0`; `tools/mtc-tools lsp_conformance --bin build/stage2/mtc` → **40 passed / 0 failed**, `CONF_RC=0`.

**Omissions / honest skips.** The 88-request `lsp_snapshot` vs `cb980d1a` was not re-recorded or replayed this milestone (M5.1.7 was 0-differ): the `identity_member` removal is an internal service-DTO/plumbing field never serialized to the editor, and the LSP success WorkspaceEdit / `-32603` error-and-no-`result` JSON-RPC shapes are unchanged (collision adds a new `rename/incomplete` message string only); the real-LSP kit (8/8) and 35 harness cases exercise those wire shapes, but the broad corpus snapshot was not run. The recorded `golden_cli`/`golden_diag`/`golden_lint`/`golden_format` oracles were not replayed or re-recorded: no CLI/local engine refusal wording changed (the module-level `identity_retry` message is unchanged; constants now complete via identity rather than refuse), and the new collision string is LSP-only; per policy goldens are re-recorded only for a reviewed behavior change, never to silence a difference. Tier-2 area sweeps (examples, bindings, DAP, wasm/docs smoke, LSP valgrind/soak, box2d, recorded oracles) were not run; M5.1.8 scope is the narrow rename identity/collision/constant fix, and runner isolation was already qualified in M5.1.7 (`b1bd2f51`).

**Residuals and explicit non-goals.** The shared navigation/scope resolver can still conflate a bare exact-name local with a method for hover/definition/references; M5.1.8 fixes the rename write path via resolved owner/kind and per-occurrence identity and does not rewrite the shared resolver. Full struct-field rename (declaration span + constructor labels + reads) remains unimplemented; such targets now refuse zero-edit `rename/incomplete` rather than emit a partial edit. Closed/never-opened module editing and a project-wide index remain out of scope; ambiguous, unresolved, label/capture/parameter, interpolation-incomplete, declaration-incomplete and destination-collision targets fail closed with zero edits, and no lexical/spelling fallback was revived. No merge, release, tag, version or seed change; M5.2 not started; branch fast-forward pushed to `origin/feat/m5.1-semantic-rename`.

---

## M5.1.7 correction — cursor-independent method/function identity, declaration-inclusion completeness, and isolated run temp dirs (2026-12-25)

**Baseline / branches.** Same `feat/m5.1-semantic-rename` branch in the isolated `m511` worktree; reviewed M5.1.6 tip `788aeee5` (source `8caeeff0`, tests `b2c58fae`, docs `788aeee5`). Independent review `Milk-Tea-M5.1.7-Review-Agent-Kit.zip` (`START-HERE.md`, `probe.py`, `check.py`, `parallel.py`, supplied `old.jsonl` = `28c5203d`, `reviewed.jsonl` = `788aeee5`, `concurrent.txt`; the zip and extracted `kit-m517/` live outside both git worktrees and were not committed). Rename source `b710cde7`, permanent tests `ae3c28c0`; the runner isolation is a **separate maintenance commit** `b1bd2f51` per the kit. No merge to main, no release/tag/version/seed change, no M5.2; the unrelated main-worktree clay WIP and the worktree-local untracked `evidence/`, `third_party/`, review zip and extracted kits were neither committed nor removed.

**Failures reproduced before any change (`probe.py` on `tmp/mtc-dev` = `788aeee5`; `check.py` expects the four non-`plain` rows to refuse cleanly or succeed exactly).** `reviewed.jsonl` and a live run both show four failing rows; `old.jsonl` (`28c5203d`) shows the pre-M5.1.6 baseline. Positive controls preserved: `plain-use`/`plain-decl` 3 edits rc `8`, and the M5.1.6 use-cursor fixes `shadow-use`/`capture-use` 3 edits rc `13`/`22`.

- *Same method, different result by cursor (`shadow-decl`, `capture-decl`).* Renaming `Sample.sum` from the **declaration** cursor (`function sum()`) returned **5** edits — the method plus the bare local `sum` declaration/uses — whereas the use cursor (`s.sum()`) returned the correct 3. `shadow-decl` stayed rc `13` but renamed the unrelated local; `capture-decl` rebound the local use under the inner `let points = 9`, changing runtime `22 → 26`. M5.1.6 set `identity_member` only on the `ROLE_MEMBER` **use-cursor** retry, so a declaration-initiated rename carried `member_target=false` and the conflated resolver matched the shadow locals.
- *Legitimate intra-module bare call dropped (`module-internal`).* Both files open; `flat_mod.wrapper` calls `flat_fn(4)` unqualified and `main` calls `flat_mod.flat_fn(5)` plus `flat_mod.wrapper()`. Before M5.1.6 this was 3 edits rc `13`; the M5.1.6 `occurrence_member_role` guard excludes **every** bare role-0 token for a member target, which also removed the real in-module call `flat_fn(4)`, leaving `wrapper` invoking the old name (2 edits, rc `1`, unknown callable). A module/free function is not a method: its own module may call it bare.
- *Field rename is a partial plan (`field`).* Renaming the read `s.x → value` edited only that read; the struct field declaration (`x: int`) and constructor label (`x = 4`) are role-0 and were excluded, so the WorkspaceEdit was incomplete and both builds failed (before rc `4`, after rc `1`). Field implementation is out of scope; the kit accepts an explicit zero-edit refusal.

**Root-cause direction (general, not spelling exceptions).** The member/free-function policy was derived from the *initiating click's* syntactic role (`identity_member`, true only for a `.name` use), not from the resolved symbol; and the bare-token exclusion was applied uniformly to methods and free functions. The fix classifies the **resolved declaration** once, cursor-independently, and proves declaration inclusion before emitting a plan.

**Fixes (`lsp/rename.mt`, LSP identity layer only; no shared `navigation`/`scope` rewrite, no lexical/spelling fallback).**

1. **Cursor-independent resolved-declaration classification.** `classify_identity_kind(ws, identity, name)` reads the resolved definition document (`identity.path`, via the live/open buffer) and categorizes the declaration at `identity.line/column`: `1` method (a function definition inside an enclosing `extending Type:` block, found by an indentation/ header scan), `2` free/module/top-level function (a column-zero or non-`extending` function), `3` field/other non-function member declaration, `0` unknown/unreadable. The role is a property of the resolved symbol, so reference and declaration cursors take the same policy, including dirty `didChange` buffers.
2. **Policy follows the symbol kind; proven bare calls are included, competing locals excluded.** Method/field targets set `exclude_bare`: a bare same-name token can never be a receiver member reference (it is a competing local/parameter/label), so role-0 tokens are skipped without trusting the conflated resolver — this now also holds for a declaration-initiated method rename, fixing `shadow-decl`/`capture-decl`. Free/module functions pass `exclude_bare=false`: bare occurrences such as `flat_fn(4)` go through per-occurrence `occurrence_matches_identity`, and a genuine intra-module call resolves to the definition and is included; a shadowing local resolves to its own binding (different line/column/URI) and is excluded by the identity comparison. Dot-accesses and function definitions still match by resolved identity (receiver-type exclusion, qualified imports, globals unchanged). Unknown kind falls back to the prior cursor-role flag, so unclassified targets keep M5.1.6 behavior.
3. **Declaration-inclusion completeness gate; partial plans refuse atomically.** `identity_document_edits` tracks `def_included` when the exact function-definition occurrence (role 2) in `identity.path` is appended. After the interpolation and closed-definition gates, if the resolved definition document is editable and references were found but the exact declaration span was **not** among the proven edits, `build_identity_edits_json` sets a new `partial` signal and returns empty; `handle_rename` answers `-32603 rename/incomplete` with zero WorkspaceEdits and no `result`. This turns the field read-only partial edit into a clean refusal (the field declaration/constructor labels cannot all be proven/renamed), while method/function renames always include their definition and are unaffected. Closed imported definitions and unprovable interpolations keep their existing distinct zero-edit refusals.

**Separate runner maintenance commit (`main/build_cli.mt`), intentionally not mixed into the rename commits.** `resolve_run_output`'s native no-override `run` branch no longer builds a shared predictable `/tmp/mtc_run_<basename>_<time.now()>` file (second-resolution clock + same basename collided under concurrency, and one process could rebuild/remove the binary another was about to exec). It now creates a unique per-invocation **directory** via `fs.create_temporary_directory_in_system_temp("mtc_run_")`, places the executable at `<dir>/<default-basename>`, and reports the directory through a new `run_temp_dir` out-parameter. The `run` command owns that string and registers a scoped `defer` `fs.remove_tree` (mirroring the existing Android temp-dir pattern) that runs on success, cache-hit early return, build failure and exec failure; it removes only the auto-created run temp dir. Explicit `-o/--output`, wasm, Android and bundle paths leave `run_temp_dir` empty and are never cleaned or relocated. The orphaned `std.fmt` import (only the removed timestamp used it) was deleted; `std.time` remains for the run/watch sleep loops.

**Permanent executable regressions (`tools/rename_lsp_check.py`, stdlib only; prior 26 cases unchanged).** `_m516_method_case` gains an optional `pos` (default the `s.sum()` use), so the same exact-edit/apply-and-run assertions drive the declaration cursor. New cases: `shadow decl cursor parity` and `capture decl cursor parity` — renaming from `function sum()` yields exactly the three method-only edits with the bare local/use and inner `points=9` preserved, applied source byte-equal to the intended replacements, rc `13`/`22` (not 5 edits / `26`); `field partial rename refuses` — `rename/incomplete`, empty changes/applied, no `result`, rc `4` unchanged; `module internal bare call included` — two files, three edits (`flat_mod.flat_fn` qualified use, the `flat_fn` definition, and `wrapper`'s bare `flat_fn(4)`), `wrapper`/`flat_mod.wrapper()` untouched, applied and run rc `13`. Total **30 LSP checks**.

**Independently reproducible evidence (final formatted source; dev `tmp/mtc-dev`).**

- Kit serial run: `python3 probe.py <abs>/tmp/mtc-dev > observed-final.jsonl` then `python3 check.py observed-final.jsonl` → all eight `PASS`, `CHECK_RC=0`: `plain-use/decl 8→8` (3), `shadow-use/decl 13→13` (3), `capture-use/decl 22→22` (3), `field 4→4` (0 edits, `rename/incomplete`), `module-internal 13→13` (3).
- Permanent scripts: `tools/rename_lsp_check.py tmp/mtc-dev` → **30/30 PASS**; `tools/rename_e2e_check.py tmp/mtc-dev` → **7/7**; `tools/mtc-tools lsp_conformance --bin tmp/mtc-dev` → **40 passed / 0 failed**; `tools/mtc-tools refactor_guard --check` → ok; `tmp/mtc-dev format --write` then `--check` on the two changed `.mt` files → all formatted.
- 88-request snapshot vs `cb980d1a`: `lsp_snapshot record --out snap-base.json --self base-m513/tmp/mtc-dev` and `--out snap-m517.json --self tmp/mtc-dev` each record `88 requests + 0 stress probes`, 0 timed out, 0 server stderr (recordings byte-identical size); `lsp_snapshot compare snap-base.json snap-m517.json --full` → `capabilities: 30 keys, 0 differ`, `requests: 88 vs 88 recorded, 0 differ`, `TOTAL differing entries: 0`. Scratchpad snapshots only; no committed golden re-recorded.
- Runner isolation (`parallel.py`, absolute compiler path, separate writable cwd): **21 rounds / 84 concurrent** same-basename four-program barrier runs, every row `[41,41,""] … [44,44,""]`, **0** `cannot execute`, **0** bad rows, **0** leftover `mtc_run_*` temp dirs. Failed builds: a scratch `parallel_fail.py` (four concurrent same-basename broken `mt_review_game.mt`, unknown callable) for **5 rounds / 20 runs** → each rc `1` with a clean `error[sema] unknown callable` diagnostic, **0** `cannot execute`, no hang, **0** leftover temp dirs (scoped cleanup on the build-failure path). Explicit override: `mtc run -I . -o mybin t.mt` builds+runs (rc `42` forwarded) and `mybin` is left in place (not temp-cleaned).
- Compiler gates on the frozen formatted tree: `tools/bootstrap.sh` → `BOOTSTRAP_EXIT=0`, stage1/2/3 built, `stage2.c == stage3.c` fixed point, in-suite **34 files / 0 failed**; `build/stage2/mtc test test/mt -I .` → **250 files / 0 failed** (`TESTMT_RC=0`).

**Omissions / honest skips.** The recorded `golden_cli`/`golden_diag`/`golden_lint`/`golden_format` oracles were not replayed or re-recorded: the only new user-facing string is the LSP-only partial-refusal message for an unproven declaration plan; existing refusal/identity wording is byte-identical, the new DTO/internal fields are not editor-serialized, and the 88-request snapshot is 0-differ vs `cb980d1a`, so no digest drift is expected (goldens are re-recorded only for a reviewed behavior change). The uncapped ASan `golden_cli` shadow-reservation caveat (`errno: 12` under `ulimit -v 20GB`, the documented M5.1.1–M5.1.6 environment artifact) was not re-exercised. The standalone historical M5.1.4 depth/cursor kit was not re-extracted; its boundary declaration/use, depth-cap and capture scenarios are permanently covered by `rename_lsp_check.py`/`rename_e2e_check.py`, which pass. Concurrent executable isolation was deliberately developed and committed separately from the rename correctness commits, as the kit requires.

**Residuals and explicit non-goals.** The shared definition/scope index can still resolve a bare exact-name local's `textDocument/definition` to a method for hover/definition/references; M5.1.7 fixes the rename write path via resolved-declaration classification and per-occurrence identity, and does not rewrite the shared resolver. Full struct-field rename (declaration span + constructor labels + reads) is not implemented; such targets now refuse explicitly rather than emit a partial edit. Closed/never-opened module editing and a project-wide index remain out of scope; ambiguous, unresolved, label/capture/parameter/incomplete, interpolated-incomplete and now declaration-incomplete targets fail closed with zero edits. No merge, release, tag, version or seed change; M5.2 not started.

---

## M5.1.6 correction — keep same-named locals out of method renames, and refuse a closed imported definition (2026-12-25)

**Baseline / branches.** Same `feat/m5.1-semantic-rename` branch in the isolated `m511` worktree; reviewed M5.1.5 tip `28c5203d` (source `2a2f46d6`, tests `d958e4db`, docs `28c5203d`); M5.1.3 reference binary `cb980d1a`, M5.1.4 evidence `8ee36352`. Fixed in source `8caeeff0` and tests `b2c58fae`. Independent review `Milk-Tea-M5.1.6-Review-Agent-Kit.zip` (`START-HERE.md`, `probe.py`, `check.py`, supplied evidence `base.jsonl` / `current.jsonl` / `m514.jsonl`; the zip and extracted `kit-m516/` live outside both git worktrees and were not committed). No merge to main, no release/tag/version/seed change, no M5.2; the unrelated main-worktree clay WIP and the worktree-local untracked `evidence/`, `third_party/`, review zip and extracted kits were neither committed nor removed.

**Failures reproduced before any change (`probe.py` on `tmp/mtc-dev` = `28c5203d`, compared with the supplied `current.jsonl`/`base.jsonl`; `check.py` expects four failing rows).** `current.jsonl` (28c5203d) is identical to `base.jsonl` (`cb980d1a`) for all seven rows; `m514.jsonl` (`8ee36352`) refuses every member use. Positive controls already green and preserved: `open` imported two-file 2 edits rc `7`, `method` 3 edits rc `8`, `two-types` 3 edits rc `12`. The four defects:

- *Same-named local over-renamed with a method (`shadow`, `collision`, `capture`).* Renaming `Sample.sum` produced **5** edits: the method definition + two calls **plus** the bare local `sum = 5` and its use. `shadow` (`sum→renamed_sum`) exited `13` but changed two unrelated local tokens; `collision` (`sum→total`) renamed the local into a second `let total`, a C duplicate declaration (before rc `13`, after rc `1` build failure); `capture` (`sum→points`) rebound the local use under the inner `let points = 9`, changing runtime `22 → 26`.
- *Closed imported definition (`closed`).* With only `main.mt` didOpen and `flat_mod.mt` on disk, renaming `flat_mod.flat_fn` returned a **main-only 1-edit** WorkspaceEdit; the declaration file was not open so its definition span was omitted. Applying it left `flat_mod` defining `flat_fn` while `main.mt` called `renamed_flat_fn` (before rc `7`, after rc `1`, unknown member). The two-open-file `open` case correctly returned both files.

**Root cause (general).** (1) `lsp/rename.mt occurrence_matches_identity` trusts `navigation.resolve_cursor` for every candidate occurrence. The shared definition/scope index can resolve a *bare local* that exactly shadows a method/qualified name to that method's definition, so the member identity edit set included the local declaration/use. This is the pre-existing navigation-index limitation disclosed in the M5.1.5 handoff; it is a write-path correctness bug, not a spelling-filter problem. (2) `build_identity_edits_json` only emits edits for the seed document and `ws.open_paths_in_order()`; a resolved definition located in a module the client never opened (or closed) is silently absent, so the result could be a partial use-only edit.

**Fixes (surgical, LSP/query rename layer only; no shared navigation rewrite, no lexical fallback).**

1. **Member identity renames classify token context; bare locals are excluded without trusting the resolver.** `query/rename.mt` adds `RenamePlan.identity_member` / `RenameServiceResult.identity_member`, set true only on the intentional `ROLE_MEMBER` identity-retry refusal (the diagnostic code/message is unchanged, so CLI golden digests do not drift); the effective-none/top-level identity retries leave it false. `lsp/rename.mt` adds `occurrence_member_role(lines, occ)`: scanning back over horizontal/vertical whitespace, an identifier preceded by `.` is a member access (role 1), and one whose preceding significant token is the `function` keyword is a definition name (role 2); anything else is a bare local/use/call (role 0). For a member target, `identity_document_edits` resolves and matches **only** role 1/2 occurrences; role 0 tokens are skipped without calling the conflated resolver. Dot-accesses and definitions still match by resolved definition identity, which preserves receiver-type exclusion (`s.sum`/`make_sample().sum` → Sample, `q.sum` → Other) and imported qualified functions (`flat_mod.flat_fn`). Global/top-level identity (`identity_member=false`) keeps the prior all-occurrence matching, so ordinary global rename and the interpolation refusal are unchanged. This is the conservative rename-local/lexical-role guard the kit permits: general (not fixture-specific), and not spelling-based because every included dot/def occurrence still passes definition-identity matching.
2. **A closed/unavailable declaration document fails the whole rename closed.** `build_identity_edits_json` computes the open paths once and, after the interpolation pre-scan, checks that the resolved definition document `identity.path` is either the seed or present in `open_paths`. If not (an imported module the editor never opened, or one closed after didOpen), it sets a new `closed_def` signal and returns empty; `handle_rename` answers `-32603 rename/incomplete: the resolved declaration document is not open or editable …` with **zero** WorkspaceEdits and no `result`, so no partial main-only edit can apply. The two-open-file case still edits both documents, open buffers are read through `document_source` (unsaved didChange contents), and no project-wide index is built. didOpen-then-didClose is covered: after `textDocument/didClose` the module leaves the open set and the same zero-edit refusal is returned.

**Permanent executable regressions (`tools/rename_lsp_check.py`, stdlib only; prior M5.1.3–M5.1.5 cases unchanged).** `drive_project` gains `closed_files=()` (write to disk but skip didOpen). New cases, each applying the real UTF-16 WorkspaceEdit to a disposable project and running before/after: `shadow` and `collision` and `capture` assert exactly three method-only edits with the same-named local/use and the inner `points=9` preserved, applied source byte-equal to the intended three replacements, and rc `13`/`13`/`22` (capture is `22`, not `26`); `two-types` asserts only the three Sample edits while `q.sum()` and `Other.sum` stay, rc `12`; `closed` asserts a `rename/incomplete` error, empty changes/applied, no `result`, and rc `7` unchanged. The existing method use/declaration (3 edits rc `8`), imported two-file exact ranges (rc `7`), global/interpolation refusal, depth, label, capture, sibling and radix checks are retained — **26 LSP checks** total. A scratchpad-only `close_probe.py` (not committed) additionally verified didOpen both → didClose `flat_mod.mt` → rename yields the zero-edit refusal.

**Independently reproducible evidence (final source `8caeeff0`; dev `tmp/mtc-dev` and fixed-point `build/stage2/mtc`).**

- Kit serial run: `python3 probe.py <abs>/tmp/mtc-dev > observed-m516.jsonl` then `python3 check.py observed-m516.jsonl` → all seven `PASS`, `CHECK_RC=0`: `open 7→7` (2), `closed 7→7` (0 edits, `rename/incomplete`), `method 8→8` (3), `two-types 12→12` (3), `shadow 13→13` (3), `collision 13→13` (3), `capture 22→22` (3).
- 88-request snapshot vs `cb980d1a`: `tools/mtc-tools lsp_snapshot record --self base-m513/tmp/mtc-dev` and `--self m511/tmp/mtc-dev` each record `88 requests + 0 stress probes`, 0 timed out, 0 server stderr; `lsp_snapshot compare snap-base.json snap-fixed.json --full` → `capabilities: 30 keys, 0 differ`, `requests: 88 vs 88 recorded, 0 differ`, `TOTAL differing entries: 0`; the M5.1.5 `next/compare.py` focused rename comparator prints `Changed: []` (`rename/imported-function` two-file L43C22 + `flat_mod.mt` L0C16, `prepareRename` sum L39C15, and `rename` main.mt L11/L39/L49 all identical to baseline). Temporary snapshots live in the scratchpad only; no committed golden was re-recorded.
- Permanent scripts: `tools/rename_lsp_check.py tmp/mtc-dev` → **26/26 PASS** (`LSP_CHECK_RC=0`); `tools/rename_e2e_check.py tmp/mtc-dev` → **7/7** (`E2E_RC=0`).
- Gates: `tools/mtc-tools lsp_conformance --bin tmp/mtc-dev` → **40 passed / 0 failed**; `tools/mtc-tools refactor_guard --check` → ok; `mtc format --check` on the two changed `.mt` files → already formatted; `tmp/mtc-dev test projects/mtc -I .` → **34 files / 0 failed** (a first fresh-cache run hit the outer 280s cap near completion, `DEVTEST_RC=124`, not a failure; the cached re-run with a larger cap was RC=0); `tools/bootstrap.sh` → `BOOTSTRAP_EXIT=0`, stage1/2/3 built, `stage2.c == stage3.c` fixed point, in-suite 34/0; `build/stage2/mtc test test/mt -I .` → **250 files / 0 failed** (`TESTMT_RC=0`).

**Omissions / not re-run.** The recorded digest oracles `golden_cli`, `golden_diag`, `golden_lint`, `golden_format` were not replayed or re-recorded in M5.1.6. The only user-facing rename string (the `ROLE_MEMBER` unsupported-target message) is byte-identical to M5.1.5, the new `identity_member` DTO field is internal (not serialized to the editor), the 88-request LSP snapshot is 0-differ vs `cb980d1a`, and the CLI/e2e/dev/`test/mt` rename coverage is green, so no digest drift is expected; per policy the goldens are re-recorded only for a reviewed behavior change, never to silence a difference. The uncapped ASan `golden_cli` shadow-reservation caveat (`errno: 12` under `ulimit -v 20GB`, the documented M5.1.1–M5.1.5 environment artifact) was therefore not re-exercised.

**Separate runner follow-up — concurrent executable isolation (intentionally NOT mixed into M5.1.6).** Independent concurrent testing noted that two `main.mt` test runs sharing the default output basename can cross exit codes (one suite observed the other program's `22`); serial permanent suites pass. The suspected site is `main/build_cli.mt` around line 3202, where the output path defaults to a basename plus `time.now()`. The prescribed fix is its own maintenance change — a unique temporary/run directory per invocation with scoped cleanup — verified by repeated concurrent same-basename runs with distinct expected exit codes. Per the kit ("in a separate commit or maintenance branch … do not mix these measurements with rename qualification"), no temp-dir/runner change was made or measured in the M5.1.6 rename commits; it is recorded here as the distinct follow-up.

**Residuals and explicit non-goals.** The shared definition/scope index (`scope.mt` / `navigation`) can still resolve a bare exact-name local's `textDocument/definition` to the method for hover/definition/references; M5.1.6 fixes the *rename write path* with an LSP-local syntactic guard and deliberately does not rewrite the shared resolver (references, highlight, navigation and linked-editing share it). The closed-definition behavior is a narrow zero-edit refusal, not closed-file editing or a project-wide index; applying edits to a never-opened/closed module from disk is a possible future enhancement. Ambiguous, unresolved, label/capture/parameter/incomplete and interpolated-incomplete targets still fail closed with zero edits; no broad lexical/spelling fallback was restored. No merge, release, tag, version or seed change; M5.2 not started.

---

## M5.1.5 correction — proven identity rename for resolved members/imported functions, and no partial interpolation edits (2026-12-25)

**Baseline / branches.** Compatibility pass on the same `feat/m5.1-semantic-rename` branch in the isolated `m511` worktree, reviewed M5.1.4 tip `8ee36352` (source `786e375f`); the M5.1.3 reference binary is `cb980d1a`. Independent review (`Milk-Tea-M5.1.5-Review-Agent-Kit.zip`, `START-HERE.md`, `next/editor_probe.py` + `check.py`, `next/compare.py`; the zip and extracted `kit-m515/` are outside both git worktrees and were not committed) reports that all M5.1.4 regressions stay fixed but two LSP identity-rename capabilities regressed versus the previous compiler, plus a pre-existing global-function-in-interpolation defect. No merge to main, release, tag, version bump or seed change; M5.2 is not started. The unrelated main-worktree clay WIP and the worktree-local untracked `evidence/` and `third_party/` were neither committed nor removed.

**Failures reproduced before any change.**

- *88-request LSP snapshot (`tools/mtc-tools lsp_snapshot`, `next/compare.py`).* Recording BASE `cb980d1a`, CURRENT `8ee36352` and comparing BASE vs CURRENT gives exactly two differences (`Changed: ['rename/imported-function','rename']`, `CMP_CUR_RC=1`); `prepareRename` is unchanged. The imported qualified use `flat_mod.flat_fn` lost its two-file WorkspaceEdit — BASE returned `main.mt` use `L43C22-29` + `flat_mod.mt` definition `L0C16-23` (`renamed_flat_fn`), CURRENT returns `-32603 rename/incomplete: … member name after '.' …`. The method call `s.sum()` lost its three edits — BASE returned the method definition plus the `s.sum()` and `make_sample().sum()` calls (`main.mt` L11/L39/L49, `renamed_sum`), CURRENT returns the same member `-32603` error even though `prepareRename` still offers the `sum` range. Both are the M5.1.4 service-first gate sending a member-after-dot target to the local-only engine, whose `ROLE_MEMBER` refusal left `identity_retry=false`, so the fail-closed handler never reached the cross-document definition-identity rename that M5.1.3 provided for non-local symbols.
- *Global function used only in an interpolation (`next/editor_probe.py` globalformat).* On both BASE and CURRENT, renaming global `x→y` edits the definition and the outer `return x()` but the outer lexer scan cannot see the call inside `f"#{x()}"`, so that reference is left as `x`; the partial two-edit WorkspaceEdit applies, the program then fails with unknown callable `x`, and `before=[3,'3','']` no longer equals `after`. `check.py` accepts either a complete three-edit rename or a clean zero-edit refusal; CURRENT produced neither (partial edits, no error), so the checker fails. The other editor rows already behave on CURRENT and must be preserved: `global` 2 edits, `radix` 4 (format-spec interpolations), `sibling` 2 (if/else scopes), and `capture` / `label` / `parameter` zero-edit refusals.

**Root cause (general).** (1) The engine's local-only `ROLE_MEMBER` refusal conflated two different operations: a *protected member/label span encountered while renaming a local* (which the role gate must keep excluding from local edits) and an *intentional direct click on a resolved non-local member* — a method, imported/qualified function or field — which the editor historically renames through proven definition identity. M5.1.4 correctly removed the broad line-gated lexical route for local uses but also cut off the legitimate non-local identity route because the member refusal never set the identity-retry flag. (2) The identity edit builder enumerates occurrences with `cursor.identifier_occurrences`, which treats an f-string as one token and skips `#{...}` contents; for a non-local/global target whose only remaining reference is inside an interpolation, the proven outer edit set can be incomplete, and the old code would still emit it (or fall to the residual same-file lexical scan) instead of refusing.

**Fixes.**

1. **Route intentional member/non-local targets to proven identity; keep local safety fail-closed.** `query/rename.mt` sets `plan.identity_retry = true` on the `ROLE_MEMBER` unsupported-target refusal (the diagnostic wording is unchanged, so CLI golden/local refusals and digest-keyed oracles do not drift). `ROLE_LABEL`, capture/incomplete-traversal/ambiguous-scope refusals, parameters and non-plain declarations keep `identity_retry=false`. `lsp/rename.mt handle_rename` still sends every identifier through the shared engine first and emits validated engine edits on `ok`; on an identity-retry refusal it resolves the definition (`resolve_rename_identity`) and uses `build_identity_edits_json`, whose per-occurrence `occurrence_matches_identity` includes only references whose own definition resolves to the exact target (excluding unrelated fields, other-type methods, locals and labels in the supported cases). An unresolved/`None` identity or an empty proven edit set now fails closed `rename/incomplete` with zero edits — the residual broad lexical fallback (`filter_occurrences` + `build_rename_edits_json` + `scope_mod.is_in_same_scope`, and the orphaned LSP-side `collect_bindings`/`ast_file`/`doc` and `mtc.lsp.scope` import) is removed rather than restored. Local engine edits, capture/label/ambiguous/incomplete/parameter refusals and the M5.1.4 multiline-continuation routing are unchanged.
2. **Refuse the whole identity rename when interpolated references cannot be proven complete.** `lsp/cursor.mt` adds `interpolation_rename_incomplete(source, name)`, which lexes the buffer and reports true when an identifier spelling `name` occurs inside any `#{...}` interpolation (via the existing `fstring.interpolation_tokens`) or when interpolation traversal hits its depth bound. `build_identity_edits_json` pre-scans the seed document and every open document before emitting any JSON; if any scanned document hides an in-interpolation reference to the target (or hit the bound), it returns empty with an `incomplete` flag and `handle_rename` answers `-32603 rename/incomplete` with zero WorkspaceEdits and unchanged bytes. This is deliberately independent of the depth cap: a shallow, valid interpolation is still invisible to the outer occurrence scan. Ordinary global/identity renames with no interpolated target reference keep their proven edits (the `global` row still returns 2).

**Permanent executable regressions (`tools/rename_lsp_check.py`, stdlib only; existing M5.1.3/M5.1.4 cases unchanged).** Adds, against a disposable multi-file project with WorkspaceEdits applied and compiled/run: method identity from both the use cursor `(3,15)` and the declaration cursor `(12,13)` — exactly three edits (method definition plus `s.sum()` and `make_sample().sum()`), `newText=renamed_sum`, applied and run with identical rc/stdout (`8`); imported-function identity across two files — exact URI set `{main.mt, flat_mod.mt}`, ranges `main.mt (3,20)-(3,27)` and `flat_mod.mt (0,16)-(0,23)`, `newText=renamed_flat_fn`, qualifier/import preserved, applied and run rc `7`; the global-in-interpolation case asserts a `rename/incomplete` error, zero edits and unchanged source (and that it is the interpolation-completeness refusal, not the depth-bound message); plus ordinary global 2 edits, old/new capture refusal, sibling if/else 2 edits, format-spec interpolation 4 edits, and direct named-argument label refusal. The depth-16/17 and exact two-edit boundary guarantees remain covered by the existing e2e/LSP suites.

**Independently reproducible evidence (final source; dev `tmp/mtc-dev` and fixed-point `build/stage2/mtc`).**

- Kit `next/check.py` on the fixed binary: `Passed` (`CHECK_RC=0`); rows `global=2`, `globalformat=0 error+unchanged [3,'3','']`, `radix=4`, `sibling=2`, `capture=0`, `label=0`, `parameter=0`.
- 88-request snapshot (`tools/mtc-tools lsp_snapshot`): BASE `cb980d1a` vs CURRENT `8ee36352` → `next/compare.py` `Changed: ['rename/imported-function','rename']` (`CMP_CUR_RC=1`); BASE vs FIXED → `Changed: []` (`CMP_FIX_RC=0`); `lsp_snapshot compare` reports `requests: 88 vs 88 recorded, 0 differ` for BASE↔FIXED and `2 differ` for BASE↔CURRENT, capabilities/stress 0 differ.
- Permanent scripts: `tools/rename_lsp_check.py` → 21/21 PASS on both `tmp/mtc-dev` and stage2 (`LSP_STAGE2_RC=0`); `tools/rename_e2e_check.py` → 7/7 on both (`E2E_STAGE2_RC=0`).
- Gates: `tools/mtc-tools refactor_guard --check` → ok; `mtc format --check` clean for the three touched `.mt` files; `tmp/mtc-dev test projects/mtc -I .` → **34 files / 0 failed**; `tools/bootstrap.sh` fixed point `BOOTSTRAP_EXIT=0` (stage1/2/3 built, in-language 34/0); `build/stage2/mtc test test/mt -I .` → **250 files / 0 failed**; `tools/mtc-tools lsp_conformance --bin build/stage2/mtc` → **40 passed / 0 failed**; `tools/mtc-tools golden_cli --expect tools/golden/cli.json -q` uncapped → `cases=301 golden=301 differ=0`. (Running the oracle under the artificial `ulimit -v 20GB` cap reproduces the documented ASan `test-sanitize` shadow-reservation false failure `errno: 12`, `differ=2`; uncapped it is 301/0 — the same M5.1.1–M5.1.4 environment artifact, not a regression.)

**Residuals and explicit non-goals.**

- The fstring depth bound stays `16`; depth 17+ still refuses safely and depth 16 keeps working. The new interpolation guard is fail-closed for identity/non-local renames; proving and rewriting an interpolated non-local reference in place (instead of refusing) is a future enhancement, not attempted here.
- Pre-existing navigation-index limitation found while testing an artificial exact-name shadow: when a bare local variable shares the name of a method in the same module, the shared definition index can resolve the local's `textDocument/definition` to the method too (observed for both the local use and declaration). This lives in the shared scope/navigation resolver (`scope.mt` family), which M5.1.4 deliberately did not modify because references, highlight, navigation and linked-editing share it; it is not one of the two reported M5.1.5 regressions and is not introduced by this patch. The supported identity cases (receiver member calls, imported qualified functions, top-level globals) and the engine-local same-name exclusion (the M5.1.4 boundary/collision inner-vs-outer tests) are covered; the degenerate method/local exact-name shadow is a separate navigation-index item for a later milestone.
- No broad lexical/spelling fallback was restored; ambiguous, unresolved, local-safety and incomplete targets still fail closed with zero edits. No merge to main, no release/tag/version/seed change, no M5.2.

---

## M5.1.4 correction — LSP cursor-dependent rename routing and bounded-traversal incompleteness (2026-12-25)

**Baseline / branches.** Independent review (`Milk-Tea-M5.1.4-Review-Agent-Kit.zip`, `START-HERE.md`, `run.sh` + `boundary.py` / `cli_cursor.py` / `depth.py` / `deepeditor.py` / `check_boundary.py`; the `kit/` directory is the historical M5.1.3 suite) tested pushed M5.1.3 tip `cb980d1a` (`feat/m5.1-semantic-rename`, reviewed `build/stage2/mtc`). The M5.1.3 eight failures and its two controls stayed fixed (`kit/check_new.py` → `Failed: []`); the new checker reproduced exactly six failing rows. Fixed on the same branch in the isolated `m511` worktree (fix `786e375f`, tests `c276f2d9`); the unrelated main-worktree clay WIP, the review zip and the extracted kit were neither committed nor touched. No merge to main, release, tag, version bump or seed change; M5.2 is not started. The branch is fast-forward pushed to `origin/feat/m5.1-semantic-rename`.

**Failures reproduced before any change (reviewed M5.1.3 binary, `bash run.sh build/stage2/mtc`).** `check_boundary.py` → `Failed: ['boundary/plain-use','boundary/collision-use','depth/17','depth/18','depth/19','deepeditor/17']`; the M5.1.3 checker stayed `Failed: []`.

- *Editor scope routing (`boundary/plain-use`, `boundary/collision-use`).* Same file and same inner binding, rename `x→y`. The CLI at both `3:13` (declaration) and `5:13` (the multiline-continuation use) already returns exactly the two inner edits `[(3,13),(5,13)]`. LSP at the declaration cursor `(2,12)` is correct (2 edits), but LSP at the continuation-use cursor `(4,12)` returned four edits: the inner declaration/use plus the later outer `let x = 2` and `return x` (LSP lines `[2,4,7,8]`). In the `collision` source an outer `let y = 5` follows the block, so renaming the outer `let x = 2` to `let y = 2` produced a C redefinition of `y`, flipping runtime exit `7` to a build failure; without the collision the over-broad edit still exited `2` but renamed an unrelated outer binding.
- *Silent incomplete traversal (`depth/17`, `depth/18`, `depth/19` CLI; `deepeditor/17` LSP).* The fstring depth bound (`MAX_FSTRING_DEPTH = 16`) silently stops descent: an outer string with 16 nested strings enumerates the deepest `#{x}` (3 edits, output `3 / 3`), but at 17 wrappers the deepest interpolation is omitted. Both the occurrence collector and the role collector — and the `mapped_bindings_ok` completeness gate, which reuses the same collector — cannot see the dropped use, so validation stayed green with two edits; the leftover old-name reference rebound to the outer `x = 777`, changing runtime output `3 / 3` → `777 / 3`. The LSP deep case returned the same partial WorkspaceEdit with no JSON-RPC error.

**Root cause (general, not example-specific).** (1) LSP rename had two authorities selected by a fragile line-range gate. `scope_mod.local_binding_line` matches a cursor only inside a binding's `[line, scope_end]`; the AST scope end for the inner `if`-block binding under-approximated because its last statement `let sum = ( x + 1 )` spans lines 4–7 while statement nodes record only their first line, so a use on the continuation line was judged outside the local scope and the handler skipped the shared engine. It then fell to definition-identity/lexical rename, and `is_in_same_scope` fails *open* for a use line (no binding declaration at that line → `found=false → return true`), so the lexical filter kept every spelling match, including the outer shadow. (2) Bounded recursion reported truncation nowhere: the capped collector fed both planning and post-edit validation, so incompleteness was invisible and every layer failed open.

**Fixes.**

1. **One authoritative local resolution; fail closed, preserve proven nonlocal rename.** `lsp/rename.mt handle_rename` now calls the injected shared engine (`query.rename.inspect_source` through the M5.1.3 DI port) for every identifier target, so declaration and reference cursors — including multiline continuations — use the same validated binding resolution the CLI uses. On `result.ok` it emits the engine WorkspaceEdits. On refusal, only a proven nonlocal/module-level target the engine flags via the new `RenamePlan.identity_retry` / `RenameServiceResult.identity_retry` (`effective_binding` none, or a top-level binding) may use the cross-document definition-identity path (`resolve_rename_identity` + `build_identity_edits_json`), and — only when navigation resolves a definition (`Some identity`) — the legacy same-file lexical fallback for a proven global with no identity matches. A local safety refusal (capture, incomplete traversal, ambiguous scope, member/label target, parameter/non-plain declaration) or unresolved/ambiguous analysis returns JSON-RPC `-32603` `rename/incomplete` with zero edits; an unresolved identity (`None`) also fails closed instead of broad lexical spelling. The injected `lsp → query` edge is not reintroduced (the port/DTO and query-side adapter from M5.1.3 are unchanged in direction); `refactor_guard` was not weakened. `prepareRename` and `rename` both target via the same `identifier_at` range; saved and dirty `didChange` buffers, Unicode columns, sibling scopes and declarations below the block are covered by the permanent checks.
2. **Keep the bound, but propagate an explicit incomplete result and reject unproven transformations before writing.** `lsp/fstring.mt` threads a `hit_limit: ref[bool]` through `interpolation_tokens`, `enumerate_fstring` and `append_part_tokens`; it is set when depth exceeds the bound or a nested f-string cannot be descended (the cap is deliberately not raised). The flag propagates through `collect_occurrences`, `statement_name_check`, `collect_interpolation_roles` and the new `RoleMap.incomplete` / `collect_role_map`. `inspect_source` refuses `rename/incomplete-traversal` with zero edits and a diagnostic before workspace analysis/apply; `capture_inward` fails closed on a hit; post-apply `mapped_bindings_ok` returns false on a leftover-collector hit or incomplete leftover roles; and the independent `candidate_semantics_preserved` / `protected_fact_string` gate fails closed when either the before or after role map is incomplete. A refused preview stores no `plan_id`; forcing `--apply` with the empty/unknown id is refused (`empty_apply_result`) and leaves the bytes unchanged, so CLI apply cannot bypass the preview refusal, and the LSP adapter maps `ok=false` to `rename/incomplete` with zero WorkspaceEdits. Within capacity (`n=1`, `n=16`) the exact three edits apply and output stays `3 / 3`; above capacity (`n=17/18/19`) the result is a structured refusal with zero edits and unchanged bytes. The negative control is the dropped deepest occurrence itself: it is rejected independently of the traversal flag by the leftover-binding/role and semantic-preservation gates; old-name shadow escape (the nested/depth signature) and proposed-name capture (the existing `capture_inward`/`capture_outward` gates plus the injected wrong-label/member candidates) are both covered.

**Permanent executable regressions (Python stdlib only).**

- `tools/rename_e2e_check.py`: **7/7**. Adds `depth_limit_n17` — preview `ok=false`, zero edits, nonempty diagnostics, source bytes unchanged, a forced `--apply ""` cannot bypass the refusal, and runtime is `3 / 3` before and after.
- `tools/rename_lsp_check.py`: all checks pass. Adds the four boundary drives — plain and `let y = 5` collision sources, each at declaration `(2,12)` and continuation-use `(4,12)` — asserting exactly the inner two edits at LSP lines `[2,4]` with no outer/return collateral, plus the 17-deep LSP case asserting a `rename/incomplete` error and zero WorkspaceEdits.

**Independently reproducible evidence (final formatted tree, fixed-point `build/stage2/mtc` = src `786e375f`; tests `c276f2d9`).**

- Kit serial run on the stage2 binary: `kit/check_new.py nested.out editor.out` → `Failed: []` (M5.1.3 eight cases and controls stay green); `check_boundary.py` → `Failed: []`, `KIT_RUN_EXIT=0`. Regenerated rows: boundary all four cases `edits=2`, `before==after` (plain exit `2`, collision exit `7` preserved); CLI cursor all four `ok=true edits=[(3,13),(5,13)]`; depth `n=1`/`n=16` preview+applied, 3 edits, `3 / 3`; `n=17/18/19` `preview=false applied=false edits=0 diag=true rc=[0,0]`, output `3 / 3` unchanged; deepeditor `n=16` 3 edits no error, `n=17` `edits=0 error=true`, `3 / 3`.
- Permanent scripts on the same stage2 binary: `rename_e2e_check.py` → 7/7 (`E2E_EXIT=0`); `rename_lsp_check.py` → all PASS including the four boundary and deep-refusal cases (`LSP_EXIT=0`).
- Compiler gates on the formatted tree: `tools/mtc-tools refactor_guard --check` → ok; `tmp/mtc-dev test projects/mtc -I .` → **34 files / 0 failed**; `mtc format --write` then `--check` clean for the three touched `.mt` files (the pristine `cb980d1a` copies already failed `mtc format --check` — pre-existing long-line/blank-line tidy debt; the canonical pass mechanically normalized wrapping/blanks with no intended semantic change); `tools/bootstrap.sh` fixed point `stage2.c == stage3.c`, `BOOTSTRAP_EXIT=0`, stage1/2/3 built and in-language 34/0; `build/stage2/mtc test test/mt -I . --jobs 4` → **250 files / 0 failed**; `tools/mtc-tools golden_cli --expect tools/golden/cli.json -q` → `cases=301 golden=301 differ=0`, run without the artificial `ulimit -v 20GB` cap (the ASan `test-sanitize` shadow-reservation false failure under that cap is the documented M5.1.1–M5.1.3 environment artifact).

**Residuals and explicit non-goals.**

- The fstring depth bound stays `16`; above it the engine refuses rather than supporting arbitrarily deep nesting. Making interpolation collection total or raising the bound with a proven recursion limit is a separate enhancement. The validation gates prove same-file local reference completeness, argument-label/member preservation and capture safety; they are not a general cross-module/global rename proof, and the depth refusal is the explicit "analysis incomplete" signal rather than a claim that a deep program is invalid.
- The proven-nonlocal definition-identity rename and its same-file lexical fallback are preserved, but are now reachable only for an engine-flagged nonlocal target with a resolved navigation identity; ambiguous or unresolved analysis fails closed instead of broad lexical spelling. Other LSP methods are untouched.
- Per the M5.1.3 P0.5 note, manifest/lock-only invalidation and concurrent same-basename/temporary-binary interference remain separate maintenance items and were not folded into this patch.
- No merge to main, no release/tag/version/seed change, no M5.2; the unrelated main-worktree clay WIP, the review zip and extracted `kit-m514/`, and the worktree-local untracked `evidence/` and `third_party/` were neither committed nor removed.

---

## M5.1.3 correction — nested interpolation shadow miss and a shared injected rename service (2026-12-25)

**Baseline / branches.** Independent review (`Milk-Tea-M5.1.3-Review-Agent-Kit.zip`, `START-HERE.md`, `nested.py` / `editor.py` + `check_new.py`) tested reviewed M5.1.2 tip `c2a51649` (`feat/m5.1-semantic-rename`). The M5.1.1/M5.1.2 fixes stayed green; the new kit reproduced eight additional failures. Fixed on the same branch (fix `d3ab4584`, tests `cb26b2b6`) in the isolated worktree; the unrelated main-worktree clay WIP was neither touched nor committed. No merge to main, release, tag, version bump or seed change; M5.2 is not started. The branch is pushed to `origin/feat/m5.1-semantic-rename` for review.

**Failures reproduced before any change (M5.1.2 binary, `check_new.py baseline.jsonl candidate.jsonl`).** `Failed: ['nested_shadow','editor_inline','editor_multiline','editor_fstring_ordinary','editor_fstring_label','editor_fstring_label_unicode','editor_fstring_field','editor_fstring_nested']`; the two controls `plain_shadow` and `editor_control` passed. `nested_shadow` found only 2 of 3 edits: the inner `#{x}` inside `#{size(f"#{x}")} / #{x}` was missed, so renaming inner `x→y` let that reference silently rebind to the outer `x = 777`; `size("777") = 3` flipped runtime output `1 / 3` → `3 / 3` while validation incorrectly stayed green. The seven LSP cases returned wrong WorkspaceEdits with no JSON-RPC error: inline/multiline named-call renames retargeted `g(x = x)` to `g(y = y)` (offset `32 → 13`), and the five f-string variants produced edits that broke recompilation.

**Root cause (general).** Two gaps, one architectural. (1) Interpolation traversal did not recurse into a nested f-string literal, so a reference one level deeper (`f"#{ ... f'#{x}' ... }"`) was invisible to occurrence collection and role classification — the same blind-spot class as M5.1.2, deeper. (2) Binding validation had no check for the shadow-escape signature: an ordinary old-name reference left in the target scope after the inner binding is renamed can silently rebind to an outer same-name binding; the label/member and role gates did not cover a missed *ordinary* reference across a shadow boundary. Architecturally, LSP rename still ran its own lexical partial-edit guard instead of the CLI's validated in-memory engine, so it could emit wrong or partial edits; the M5.1.2 `rename/incomplete` refusal was a fail-closed stopgap, not the shared service.

**Fixes.**

1. **Recursive nested interpolation traversal.** `lsp/fstring.mt` recurses into nested f-string literals with bounded depth, distinct interpolation groups and absolute byte spans; references and protected roles inside a nested `#{...}` use the same grammar as outer code. No whitespace heuristic or example-specific patch.
2. **Binding-completeness validation.** `query/rename.mt` passes the old name into `mapped_bindings_ok` at both in-memory `validate_candidate` and post-write `verify_final_file`. An ordinary old-name reference left in the target scope that would rebind to an outer same-name binding is refused with zero edits; inner shadow namesakes bound on later lines are not flagged. `inspect_source` is the filesystem-write-free in-memory plan entry; CLI file read/apply/write stays on the query/CLI side.
3. **One shared semantic rename service, injected (dependency inversion).** The direct `lsp/rename.mt → query/rename.mt` import was an upward layer edge (`lsp` rank 9 → `query` rank 10) and the `rename_engine` / `rename_mod` dual alias; the guard was not weakened and no neutral module was extracted. `lsp/rename` now defines the transport-neutral `RenameService` proc port plus `RenameServiceResult` / `RenameServiceEdit` DTOs and takes the service as an injected parameter. `query/rename` provides the downward (`query` 10 → `lsp` 9) adapter `lsp_rename_service` — mapping `RenamePlan` to the DTO, copying the first diagnostic message and edit primitives, then releasing the plan — plus a first-class proc closure factory `lsp_rename_service_proc` (a bare top-level fn pointer does not coerce to the fat `proc(...)` closure value the C backend expects). `main.mt` is the composition root and threads the proc through `lsp.run → dispatch_method → dispatch_known_method → handle_rename`. Local LSP rename runs the same validated in-memory engine as the CLI; an engine refusal becomes JSON-RPC `rename/incomplete` with zero WorkspaceEdit. The M5.1.2 lexical partial-edit guard and its now-dead lexer imports are removed, superseded by the shared engine; the fail-closed `rename/incomplete` path remains for any future unprovable refusal.

**Permanent executable regressions (Python stdlib only).**

- `tools/rename_e2e_check.py`: adds `nested_string`, the string-within-string runtime regression for the missed nested interpolation (`1 / 3` preserved); **6/6**.
- `tools/rename_lsp_check.py`: drives the shared in-memory service; the multiline and dirty-buffer grouped locals now assert the complete two-edit set or a clean refusal (never a partial WorkspaceEdit), and adds inline named-call label protection (`g(x = y)`), ordinary/label/unicode/field/nested interpolation edits, dirty `didChange` and UTF-16 (`char=18`) coverage; **7/7**.

**Independently reproducible evidence (final formatted tree, fixed-point `build/stage2/mtc`).**

- Kit aggregate: baseline M5.1.2 binary `check_new.py` → the 8 failures above; after the fix `Failed: []` (`check-fixed.txt`, `check-stage2.txt`); `plain_shadow` and `editor_control` green throughout. `nested_shadow` now reports 3 edits, output `1 / 3`, `correct_source=True`; the LSP named call keeps its label (`g(x = y)`, offset `32 → 32`) and all f-string WorkspaceEdits recompile with preserved output.
- Permanent scripts on the DI binary `tmp/mtc-dev`: `rename_e2e_check.py` → 6/6 (`3`, `32`, `Điểm 🍵 32 / 3`, `4 3`, `322`, `1 / 3`); `rename_lsp_check.py` → 7/7 (open multiline and dirty `didChange` complete 2 edits lines `[2,4]`, simple 2 edits, UTF-16 `char=18`, inline label, shared-engine interpolation).
- Compiler gates on the formatted tree: `tools/bootstrap.sh` fixed point `stage2.c == stage3.c`, `BOOTSTRAP_EXIT=0`; `tmp/mtc-dev test projects/mtc` → **34 files / 0 failed**; `build/stage2/mtc test test/mt -I . --jobs 4` → **250 files / 0 failed**; `tools/mtc-tools golden_cli --expect tools/golden/cli.json -q` → `cases=301 golden=301 differ=0` (the ASan `test-sanitize` case false-fails only under the artificial `ulimit -v 20GB` cap because ASan reserves a ~15 TB shadow region, `errno: 12`; the uncapped canonical oracle is 301/0, the same documented environment artifact as M5.1.1/M5.1.2); `tools/mtc-tools refactor_guard --check` → ok; `mtc format --check` clean for the five changed `.mt` files. The long-path/workflow/discovery probes (30/7/39) were green on the M5.1.3 functional candidate and the DI move does not alter those CLI/query paths; the post-DI e2e, `test/mt` and golden runs confirm no regression.

**Residuals and explicit non-goals.**

- The non-local LSP identity/lexical rename paths (`workspace_symbol_identity_rename_changes`, lexical same-file fallback) are unchanged; the injected shared service covers the local-binding path where the M5.1.2/M5.1.3 defects were. Other LSP methods are untouched.
- Clicking directly inside an f-string interpolation token remains an unsupported cursor target; renaming from the declaration or a normal reference covers nested interpolations.
- The M5.1.2 LSP fail-closed refusal for the multiline grouped shape is superseded: the shared engine now proves completeness and returns the full edit set; `rename/incomplete` remains the zero-edit fail-closed result if the engine ever refuses.
- Per review P0.5, manifest/lock-only invalidation and the concurrent same-basename/temporary-binary interference remain separate maintenance items; they were not folded into this rename patch and no cause is claimed here.
- No merge to main, no release/tag/version/seed change, no M5.2; the unrelated main-worktree clay WIP was neither touched nor committed.

---

## M5.1.2 correction — protect interpolated expressions and refuse partial LSP renames (2026-12-25)

**Baseline / branches.** Independent review (`Milk-Tea-M5.1.2-Review-Agent-Kit.zip`, `START-HERE.md`, `REVIEW.md`) tested reviewed tip `aaee2da6` (`feat/m5.1-semantic-rename`, M5.1.1). All seven M5.1.1 failures stayed fixed; the new kit found four interpolated-expression regressions the M5.1.1 role map introduced. M5.1.2 fixes them on the same branch (fix `f88abc75`, tests `faea10ce`). Work continued in the isolated git worktree; the unrelated main-worktree clay WIP was neither touched nor committed. No merge to main, release, tag, version bump or seed change; M5.2 is not started. The branch is pushed to `origin/feat/m5.1-semantic-rename` for review.

**Failures reproduced before any change (candidate `aaee2da6`, `build/stage2/mtc`).** The old checker still passed (`check.py` → `Failed expectations []`), but the new `interpolation.py` + `compare.py baseline.jsonl new.jsonl` failed four of five cases, every run exiting zero with `applied=true` and validation "ok": named argument `#{g(x = x)}` changed runtime **32 → 13** and source to `g(y = y)` instead of `g(x = y)`; the Unicode/two-expression case `Điểm 🍵 #{g(x = x)} / #{x}` likewise printed `13`; field+local `#{p.x} #{x}` changed **4 3 → 9 3** (`p.x` wrongly rewritten to `p.y`, retargeting the struct field); nested `#{g(x = g(x = x))}` changed **322 → 23**. `lsp.py` reproduced the confirmed LSP defect: the multiline grouped fixture returned a single declaration edit `(2,12)` with the continuation use `(4,12)` dropped, while the simple control returned two edits. Discovery, long-path and workflow probes were already green and stayed so.

**Root cause (general, not example-specific).** `collect_occurrences` already merged outer lexer identifiers with `fstring.interpolation_tokens`, but `collect_role_map` walked only outer tokens and had no `fstring` branch: the fstring literal token was skipped, so labels/members inside `#{...}` recorded no `SpecialSpan` and defaulted to "ordinary". The validation gate `edits_preserve_argument_roles` re-ran that same map over the same source, so it shared the blind spot and could not prove semantic equivalence. Separately, the LSP handler uses its own line scope (`is_in_same_scope` / binding `scope_end`); an AST statement records only its first line, so a use on a continuation line inside an unclosed `(`/`[` group was judged out of scope, yielding a partial declaration-only WorkspaceEdit.

**Fixes.**

1. **One interpolation-aware traversal for references and protected roles.** `lsp/fstring.mt` tags each `FstringToken` with its `#{...}` part index. `collect_role_map` now classifies interpolation tokens too: each part is classified on its own significant-token group with the shared `role_from_kinds` named-argument/member grammar, keeping absolute document byte spans and never joining context across the `}` / `#{` boundary. Outer code and every interpolation expression use the same decision; simple locals, multiple interpolations, nested calls, members, constructors, escaped markers, format specs and UTF-8 prefixes are covered. Incomplete/unclassifiable occurrences fail closed through validation rather than being silently edited; interpolations are not skipped wholesale and no whitespace heuristic is used.
2. **Independent before/after semantic validation.** Added public `candidate_semantics_preserved(original, candidate)`: it extracts the ordered protected facts (`L:label`, `M:member`, including inside interpolations) from the original and from the fully re-parsed candidate and compares them. This is a genuine before/after semantic diff, not a second edit-overlap role scan; together with the existing resolved-binding (`mapped_bindings_ok`), hover-type and diagnostic-stability checks it proves labels, callees/parameter associations, member names/resolved fields and the target/unrelated bindings are unchanged. It is wired into both in-memory `validate_candidate` and post-write `verify_final_file`. Injected wrong candidates `g(y = y)` and `p.y` are refused (`rename/validation-failed`); no unsafe candidate receives an applicable plan. The M5.1.1 public `edits_preserve_argument_roles` gate and its tests are retained.
3. **Prevent partial LSP renames.** `lsp/rename.mt` adds `local_rename_dropped_continuation`: after scope filtering, if an excluded same-name identifier lies on a continuation line of an unclosed paren/bracket group that opened at/after the target declaration, the full edit set cannot be proven and `handle_rename` returns a JSON-RPC `-32603` `rename/incomplete` error instead of a declaration-only WorkspaceEdit. The simple, fully-scoped path is unchanged (the control still returns two edits). The unsaved/dirty document version is analyzed (didOpen v1 → didChange v2 multiline still refuses), and UTF-16 ranges are preserved (emoji-line use range `character: 18`). Sharing the complete in-memory CLI/LSP edit+validation service so this shape returns the full set rather than a refusal remains M5.2-scale and was not started.

**Permanent executable regressions (independent of any new Python dependency).**

- `projects/mtc/test/rename_test.mt`: five new `@[test]` cases — interpolated named label, Unicode + two expressions, member+local, nested calls (each asserting exact applied source and edit count), plus direct injection of the wrong `g(y = y)` / `p.y` candidates into `candidate_semantics_preserved` (wrong candidates rejected; correct `g(x = y)` / `p.x` accepted).
- `tools/rename_e2e_check.py` (stdlib only): executes each program before and after `mtc rename --apply`, asserting rc `[0,0]`, unchanged runtime stdout (`3`, `32`, `Điểm 🍵 32 / 3`, `4 3`, `322`), `applied=true` and exact rewritten source. A zero exit that prints the wrong answer fails.
- `tools/rename_lsp_check.py` (stdlib only): JSON-RPC stdio checks for open-buffer refusal, dirty (didChange) refusal, the two-edit simple control, and UTF-16 edit ranges.

**Independently reproducible evidence (final tree `f88abc75` + `faea10ce`, fixed-point `build/stage2/mtc`).**

- Kit serial run against stage2: `rename.py` + `check.py` → `Failed expectations []`; `interpolation.py` + `compare.py baseline.jsonl new.jsonl` → ordinary/label/label_unicode/field/nested all `rc=[0,0] applied=True correct_source=True`, before==after and matching the supplied baseline, `Failed cases []`; `lsp.py` first fixture = `rename/incomplete` error with no partial edit, second fixture = two edits; discovery, long-path and workflow probes exit 0.
- Permanent scripts: `tools/rename_e2e_check.py build/stage2/mtc` → 5/5 PASS; `tools/rename_lsp_check.py build/stage2/mtc` → open/dirty refusal, simple 2 edits, UTF-16 2 edits (`char=18`) all PASS.
- Compiler gates on the formatted tree: `tools/bootstrap.sh` fixed point `stage2.c == stage3.c`, `BOOTSTRAP_EXIT=0`, in-language suite `projects/mtc/test` **34 files / 0 failed** (1177 `ok`; the five new tests pass); `build/stage2/mtc test test/mt -I . --jobs 4` → **250 files / 0 failed**; `tools/mtc-tools golden_cli --expect tools/golden/cli.json -q` → `cases=301 golden=301 differ=0` (no re-record); `tools/mtc-tools refactor_guard --check` → ok; `tools/mtc-tools lsp_conformance` → **40 passed, 0 failed**; `mtc format --check` clean for all changed files. The golden ASan `test-sanitize` case was not run under an artificial `ulimit -v` cap (ASan shadow reservation false-fails there); the canonical oracle is 301/0 without that cap, as in M5.1.1.

**Residuals and explicit non-goals.**

- Full shared LSP/CLI in-memory editing over unsaved documents (returning the complete LSP edit set for the multiline grouped shape instead of an explicit refusal) is M5.2; M5.1.2 only prevents the partial edit and verifies open/dirty/UTF-16 behavior. Other LSP identity/lexical paths are unchanged.
- Clicking directly inside an f-string interpolation token remains an unsupported cursor target; rename from the declaration or a normal reference still covers `#{...}`.
- Per review P0.5, manifest/lock-only invalidation stays as M5.1.1 designed (resolved module/root content hashes move the plan id; manifest-only metadata that changes no resolved module cannot affect a local rename), and the concurrent `mtc run` same-basename / temporary-binary interference is a separate maintenance item to reproduce and investigate independently — it was deliberately not expanded into this rename patch and no cause is claimed here.

---

## M5.1.1 correction — merge-blocking semantic rename fix (2026-12-24)

**Baseline / branches.** Independent review (`REVIEW.md`, `START-HERE.md`) tested candidate `3697a587` (tip of `feat/m5.1-semantic-rename`, M5.1) against main `4e9f9966` (the merge-base). It found one merge-blocking correctness bug plus two P1 scope/identity gaps. M5.1.1 fixes them on `feat/m5.1-semantic-rename` (fix `e93c07fb`, tests `662cbb7e`). No merge, push, release, version bump or seed change; M5.2 is not started. Main has one unrelated docs commit (`d7fbdddd`) and an unrelated uncommitted clay WIP in the main worktree; the fix was made in an isolated git worktree, so that WIP and the main checkout were not touched or committed.

**The blocker (reproduced before fixing).** Renaming the local `x` in the multiline call `g(\n        x = x,\n    )` reported successful validation while changing the program's return value **32 → 13**. The label token (the first `x`, the named argument matching `g`'s first parameter) was wrongly edited to `y`, producing `g(y = y)`. Because `g(x: int = 1, y: int = 2)` has both parameters `x` and `y`, the renamed label retargeted the argument from the first parameter to the second: `x` defaulted to `1`, `y` received `3`, giving `1*10 + 3 = 13`. Parse, bindings, types and diagnostics all reported clean.

**Root causes and general fixes (not example patches).**

1. **Label/member classification.** `is_label_occurrence` scanned backward only over spaces/tabs; a newline (or comment) after the opening paren stopped the scan, so a multiline argument label looked like a local reference. Replaced with one lexer-token role map (`collect_role_map` / `role_at`) using exact byte spans and the parser's own named-argument grammar (a name followed by a single `=`, in argument position after `(` or `,`). Newline/indent/dedent tokens and comments (the lexer skips comments) are crossed, so calls after commas, comments, CRLF, nesting and constructors classify correctly. The same role map drives cursor targeting, edit collection, capture and validation; `.member` names use the identical mechanism.
2. **Independent candidate validation.** `mapped_bindings_ok` reused the same line/scope approximation and could not distinguish a label from a local use, so the wrong `y = y` candidate passed. Added `edits_preserve_argument_roles`, applied by both in-memory validation and post-write verification: no edit may rewrite a label or member span; the callee, argument-to-parameter mapping and unrelated bindings stay unchanged. A deliberately wrong, type-checking candidate (`y = y`, returns 13) is now refused even when parse/types/diagnostics are clean (`rename/validation-failed`).
3. **Scope collision (P1).** A function parameter on the signature line sits at block depth 0, so `block_end(depth 0)` scanned to EOF. When the callee was defined before the caller, its parameter (`y`) falsely covered the caller's local and produced `rename/collision` for a legal rename. Parameters now use the scope walk's accurate declaration-region extent (`binding.scope_end`); ordinary locals keep the lexical block extent that correctly spans multi-line statements. True inward/outward captures (shadowing) are still refused.
4. **Plan identity / stale context (P1).** The plan id now binds normalized effective options — platform, dependency-resolution mode and include roots (relative, deduped, no absolute host paths) — plus a content snapshot of the resolved import closure (module names + source hashes). Apply re-inspects and rechecks before writing. A Linux preview applied under Windows, or a preview followed by an imported dependency signature change, now refuses `rename/stale-plan` with the source bytes unchanged. Equivalent option spellings and relocated identical projects keep a stable id; exact-source, link, mode, replay and concurrent-edit protections are preserved.

**Independently reproducible evidence (final tree = `e93c07fb` + `662cbb7e`).**

- Review kit (`START-HERE.md`): `python3 rename.py build/stage2/mtc > candidate.jsonl; python3 check.py candidate.jsonl`. Baseline `Failed expectations ['inline','multiline','multiline helper last','multiline label cursor','multiline label cursor helper last','platform','dependency signature changed']`; after fix `Failed expectations []`, exit 0. Key rows: multiline helper-last before=32 after=32 with **2** edits and after text `x = y`; label cursors in both helper orders `ok=false rename/unsupported-target`; the value cursor (line 4 col 13) yields the same plan id and edits as the declaration (2:9); helper-first inline/multiline apply with 32→32 instead of false collision; cross-platform apply `applied=false`; dependency-signature apply `applied=false` with first != second plan id; ordinary 7→7, capture still refused, CRLF/interpolation unchanged.
- Supplied probes, post-fix: discovery 39/39, long-path 30/30 bounded (including `lost_16384`), workflow repair + verify pass.
- Permanent in-repo regressions: `projects/mtc/test/rename_test.mt` adds 6 `@[test]` cases (multiline label preserved; label/value cursors and both helper orders; options-context mismatch; dependency-signature staleness; negative wrong-candidate role gate).
- Compiler gates on the final formatted tree: `tools/bootstrap.sh` fixed point `stage2.c == stage3.c`, `BOOTSTRAP_EXIT=0`, self-host suite `projects/mtc/test` **34 files / 0 failed** (`rename_test.mt` ran; all new tests `ok`); `build/stage2/mtc test test/mt -I . --jobs 4` → **250 files / 0 failed**; `tools/mtc-tools golden_cli --expect tools/golden/cli.json -q` → **cases=301 differ=0**; `tools/mtc-tools refactor_guard --check` → ok; `mtc format --write` clean for the three changed files. Note: the golden `test-sanitize` ASan case fails only under an artificial `ulimit -v 20GB` because ASan lazily reserves its large shadow region; without that cap the canonical gate is 301/0 — an environment artifact, not a code diff.

**Residual limitations (honest).**

- LSP rename (`lsp/rename.mt`) is a separate handler that does not yet share the CLI's in-memory edit/validation service. It is unchanged by M5.1.1 to preserve its contracts; for the documented multi-line final-statement shape its scope can under-return edits (declaration-only) where `mtc rename` returns the full set. `mtc rename` is the authoritative corrected workflow; unifying the LSP over unsaved documents (or an explicit LSP refusal of that shape) is follow-up, M5.2-scale work. LSP conformance was 40/40 at the M5.1 baseline; the LSP handler is untouched here and was not re-run in M5.1.1.
- Interpolation cursor: identifiers inside `#{...}` are renamed when the rename starts from the declaration or a normal reference, but clicking directly on an interpolation token is not yet an offered cursor target (see compiler-services §7).
- The plan snapshot content-addresses resolved dependency sources (module hashes) together with mode/roots/platform; manifest-only metadata edits that do not change resolved modules or roots (e.g. package description/version) do not move the id, but cannot affect a local rename's semantics.

**Not done.** No merge to main, no push or release, no version/seed change, no M5.2. The unrelated main-worktree clay WIP was neither touched nor committed.

---

The original M5.1 handoff record follows below.

## Commits by task

| Commit | Task |
|---|---|
| `2d23e94f` | lsp: release the format and dependency-resolution mode strings (support) |
| `38de4e87` | lsp: expose interpolation token enumeration and binding hover text (support) |
| `f846f5af` | rename: add the `mtc.rename.v1` local semantic rename engine and CLI |
| `fb33517a` | rename: add regression tests and compiler-services documentation |
| `fdec64f3` | rename: refuse block-opening and inline-branch initializers |

Support work is separate from the M5.1 engine commit; the engine, CLI, tests
and docs can be reviewed on their own.

## What was built

- `mtc rename PATH LINE COLUMN NEW_NAME [--format human|json] [--apply PLAN_ID]`
  (also `LINE COLUMN NEW_NAME --path PATH`), schema `mtc.rename.v1`.
- `query/rename.mt`: the engine.  Binding identity is the LSP scope walk's
  binding lines (`lsp.scope`) refined with the lexer's block structure, so a
  use inside a multi-line statement stays in its binding's block and
  same-named bindings in sibling branches or inner blocks stay apart.
  References are reads, writes and identifiers inside `#{...}` format-string
  interpolations (`lsp.fstring`); namesakes, members after `.`, named-argument
  labels and imports are left unchanged.
- Preview is read-only and deterministic: SHA-256 of the original bytes, name
  validation, ambiguity refusals, capture checks in both directions, in-memory
  edit application, and a reanalysis that compares mapped bindings, the
  declaration's rendered hover type (new name normalized to the old one) and
  semantic diagnostics (position, severity, code) before a plan id is emitted.
  The id hashes the schema, path, original bytes, target `line:column:name`,
  new name and every edit range.
- `--apply PLAN_ID` re-inspects the file, requires the same id, writes through
  `safe_write` (mode preserved; bytes and metadata revalidated before and
  after the atomic replace), re-reads and verifies the written file, and
  restores the original bytes if that verification fails while the target
  still matches.  Replayed, stale, concurrent, multiply linked and read-only
  targets are refused without writing.
- `main.mt` dispatch, `cli_help.mt` summary/usage/`mtc help rename`, and
  `docs/compiler-services.md` §7.

## Verification

| Check | Result |
|---|---|
| `projects/mtc` suite (`mtc test projects/mtc`) | 34 files / 0 failed, 1166 tests |
| New `rename_test.mt` | 23/23 |
| `tools/bootstrap.sh` on final sources | fixed point, rc 0 |
| `test/mt` under stage2 | 250 files / 0 failed |
| `golden_cli` | 301 cases, 0 differ (recorded; only rename rows changed) |
| `lsp_conformance` | 40 passed, 0 failed |
| `valgrind_lsp` | rc 0: 0 memory errors, 1,720 bytes definitely lost (16 KiB budget) |
| `refactor_guard --check` | ok |
| `format_lint` | format and lint clean (1,049 files) |
| `services_smoke` | OK |
| `strict_c` | compiler self-build under `-Werror` ok |
| format / lint on changed files | clean |
| valgrind, `mtc rename` preview | 128 bytes in 2 blocks, both pre-existing `project.resolve_target` leaks (the same path leaks 74,796 bytes in `mtc repair`); the per-workspace leak was fixed in `2d23e94f` |

### LSP edit comparison

Driven over JSON-RPC against `mtc lsp`:

- `shadow.mt`, outer `x` at 2:9 → both the LSP and `mtc rename` return exactly
  two edits, `(2,9)` and `(6,12)`; the inner shadowed `x` is untouched in both.
- `multiline.mt`, inner `y` at 3:13 → the LSP returns only the declaration
  edit, while `mtc rename` also returns the use on line 5 inside the
  multi-line statement.  This is a pre-existing LSP limitation (its AST scope
  end under-approximates a multi-line last statement); the CLI engine's
  lexical refinement does not produce that partial rename.  The LSP rename
  path is unchanged by this branch.

## Transcripts

Preview of a shadowed binding (only the outer binding moves):

```text
$ mtc rename shadow.mt 2 9 y
rename x -> y  shadow.mt:2:9
plan: 2b9f6aadcd7bcf64eb8d35fbf57d222b2494449ccad7b9c0255020dc071a5d10  edits: 2
--- a/shadow.mt
+++ b/shadow.mt
@@ -1,6 +1,6 @@
 function f(flag: bool) -> int:
-    let x = 1
+    let y = 1
     if flag:
         let x = 2
         return x
-    return x
+    return y
```

Apply, then replay the same plan:

```text
$ mtc rename apply-shadow.mt 2 9 y --format json   # preview
plan_id=ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
$ mtc rename apply-shadow.mt 2 9 y --apply ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
rename apply: applied  plan ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
new sha256: 3a9f0dda4faa932b5bf5b4ff522a1b3bb21a691814753c9ac49564ca7ae5e40f
$ mtc rename apply-shadow.mt 2 9 y --apply ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
"status": "refused",
"code": "rename/same-name",
"message": "new name is identical to the current name"
```

A capture refusal:

```text
$ mtc rename capture_out.mt 2 9 bonus --format json
refused rename/capture - a renamed occurrence would be captured by an inner binding of the new name
```

## Limitations

- One file, one ordinary function-local `let`/`var` binding: no multi-file or
  project-wide rename, moves, signature or type changes, parameters,
  destructuring, loop or match-arm bindings, or inline declarations.
- The scope model is line/block based.  A same-named binding in the target's
  scope that is not a plain top-of-line declaration, a guarded `let ... else:`,
  a block-opening initializer, or a declaration statement that names the
  binding again is refused (`rename/ambiguous-scope`) rather than guessed.
- `COLUMN` is a 1-based UTF-8 byte column (the compiler's diagnostic unit),
  not a UTF-16 or grapheme column.
- The cursor must sit on a plain identifier occurrence; interpolation
  identifiers are renamed but cannot themselves be the cursor position.
- Hover types are compared before the write; the post-write check compares
  parse cleanliness, the semantic diagnostic count and mapped bindings.
- No build or test suite is run automatically after apply.

## B7 integration review (2026-12-29, integration/m5.1-b7-ec970e60)

Tested SHA: `34b1199401252aea9f983cdda35e4b10799f9e9e` (tip of local integration branch; no merge/release/seed rotation/M5.2).

Commits added in this pass (on top of `fef1ac9d`):
- `78916746` lsp(rename): bound shift arithmetic and make provider-swap deterministic
- `c48f5ab1` query(rename): use position-aware diagnostic shift and drop dead test seam
- `34b11994` test(rename): add shift-boundary and deterministic provider-swap coverage

### Fixed (with evidence)

- **Arithmetic/prefix-shift bound (A):** replaced INT64_MAX length gate with per-document `shift_fits(old,new,count,src_len)` (bounds `count*step` by `INT32_MAX` and by ptr-uint source/candidate size; rejects INT32_MIN-magnitude via INT32_MAX bound). Validator counts unique deduped edits per doc (dedicated `shift_doc` reset) and rechecks before overlay allocation in verifier (existing order checks preserved). `query/rename.mt` diagnostic mapping is position-aware (`line_shift_before_column` counts only edits ending <= diagnostic column; refuses diagnostics inside edited spans). Evidence: `tmp/mtc-dev build /tmp/opencode/b7review/width.mt -I . -o tmp/width && tmp/width` exit 0; `python3 -B tools/rename_b7_mapper_check.py tmp/mtc-dev` => `123 independently computed byte positions` + `PASS mapper direct` (includes mixed-document and duplicate validator-boundary cases); `python3 -B tools/rename_b7_deltas_check.py tmp/mtc-dev` => 60/60 PASS; `python3 -B tools/rename_b7_postval_fault_check.py tmp/mtc-dev` PASS; postval permute method PASS.
- **Provider-swap determinism (B):** FAULT_PROVIDER_SWAP requires explicit requested alternate identity (provider path/name/kind/decl coords/owner module+name), resolves requested provider once, rejects missing/ambiguous doc/decl or original-provider selection before `swap_applied`. Same-kind third-provider decoys added to both swap suites (opened before intended provider); no-alt control retained. Evidence: `rename_b7_provider_swap_check.py` PASS; `rename_b7_provider_swap_method_check.py` PASS; `rename_b7_provider_swap_late_check.py` PASS (`PASS method shared=False provider=right order=main2.mt`, batched shared+separate both kinds/directions/orders). Disposable negative mutation disabling substitution => `rename_b7_provider_swap_method_check.py` failed (`FAIL counters`, mutated run produced result); source restored. Unicode dirty/callable checks PASS (`rename_b7_unicode_dirty_check.py $(pwd)/tmp/mtc-dev` PASS).
- **Dead test-only export (C partial):** removed `query/rename.mt:edits_preserve_argument_roles` and switched `projects/mtc/test/rename_test.mt` to production `candidate_semantics_preserved`.

### Remains red / not completed

- **Structural guard (FAIL, 6):** 2 unused exports `projects/mtc/src/mtc/lsp/rename.mt:270 handle_rename_test_hook` and `:287 handle_rename_test_inject_bad_plan` (real external probes; no exemption added). Ratchets: `duplicated lines 11847>11541`, `files >=2000 code lines 22>21`, `functions >=200 lines 78>74`, `total code lines 215327>207885+0`. The requested larger refactor was not completed in this pass: extract request-local span/document-delta operations from `lsp/rename.mt` into a lower-level no-workspace/LSP module, and split `query/rename.mt` `inspect_source` (371 lines) while preserving refusal order.
- **Qualification (D) incomplete:** not run in this pass: `tools/rename_b5_run_all.sh` aggregate with external compiler copy + `MILK_TEA_STD_ROOT` to checkout, full B7 mutation battery beyond targeted checks, editor suite, full CLI behavioral/generated golden checks, cache isolation, memory/stress, E2E, compiler tests, `test/mt`, bootstrap fixed point, reflection review, Clay smoke+visual, strict guard green, packaged compiler smoke without test-suite std root override. Background `tmp/mtc-dev test projects/mtc -I . --timeout 120` was started but summary evidence was not captured cleanly (tail-only output).
- **Policy decision needed:** how to budget/ratchet the integration growth (25,093 insertions / 1,376 deletions vs main; `lsp/rename.mt +2933/-136`, `query/rename.mt +2227/-0`, `semantic/analyzer.mt +1185/-18`) without relaxing thresholds; and how to treat the two real external-probe hook exports.

### Targeted evidence run this pass

- `python3 -B tools/rename_b7_provider_swap_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_provider_swap_method_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_provider_swap_late_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_mapper_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_deltas_check.py tmp/mtc-dev` PASS (60/60)
- `python3 -B tools/rename_b7_postval_fault_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_postval_permute_method_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_callable_fault_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_origin_fault_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_string_fault_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_batch_negative_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_control_negative_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_unicode_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_unicode_dirty_check.py $(pwd)/tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_hover_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_callers_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_edges_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_capture_check.py tmp/mtc-dev` PASS
- `python3 -B tools/rename_b7_providers_check.py tmp/mtc-dev` PASS
- `tools/mtc-tools refactor_guard --check --strict --ratchet` FAIL (6, see above)

### Update (later pass, SHA 104803d)

- `104803d` query(rename): extract local-rename finalization helper (kept discovery/refusal ordering inline; moved validated diff/plan-id/evidence finalization into helper). Smoke after rebuild: mapper PASS, provider-swap method PASS.
- B5 aggregate completed (external compiler copy `/tmp/opencode/b7review/mtc-dev-outside`, `MILK_TEA_STD_ROOT=$REPO` set by script): `bash tools/rename_b5_run_all.sh /tmp/opencode/b7review/mtc-dev-outside` ran to final cache-isolation section; tail showed `rename_b6_fault_injection_check: PASS`, `counter-check: 1001/1001 refusal frames validated, PASS early=0/0 late=1000/1000 cache=stable`, cache isolation `virtual valid plan accepted True bad plan refused True`, `disk valid plan accepted True bad plan refused True`. Full stdout not retained (piped to tail).
- Still missing for D: explicit bootstrap fixed point, `test/mt`, compiler self-tests, full CLI/golden gate replay record, reflection review, Clay smoke+visual, editor suite, E2E/memory-stress as named gates, packaged compiler smoke without std-root override, strict guard green. C refactors still incomplete (lsp/rename span/document-delta extraction; full inspect_source discovery/refusal/edit-collection/verification split).
- Reflection review: `bash test/reflection_review/run_all.sh` PASS (`0 / 26 checks failed`). `projects/mtc` test run timed out at 300s (exit 124, tail still `ok`); Clay headless not rerun (missing stb_truetype.h in this env).
- `2991f823` query(rename): split inspect_source edit collection+validation/finalization into helper (discovery/refusal inline). Smoke: mapper + provider-swap method PASS.
- `486e384b` lsp(rename): extracted span/offset helpers to `mtc.lsp.rename_span` (no workspace/LSP deps). Build+smoke PASS.
- `c0ae23a` lsp(rename): routed `map_orig_span_to_cand` delta mapping through `rename_span` delta index. Build+smoke PASS.
- `projects/mtc` full test rerun started to `/tmp/opencode/b7review/mtc_test3.log` (pid 3995202, 1200s timeout) — not completed in this turn.
- `$(git rev-parse --short HEAD)` query(rename): separated local rename verification stage (explicit collect vs verify/finalize). Smoke: mapper+provider-swap method PASS.
- Bootstrap fixed point: `timeout 1800 bash tools/bootstrap.sh > /tmp/opencode/b7review/bootstrap.log` PASS (`34 test file(s), 0 failed`, stage1/stage2/stage3 built; distributable stage2).
- projects/mtc test4 (`timeout 1200 ... > mtc_test4.log`) was killed after appearing stuck (log stopped growing; tail showed passing debug-guard tests, no summary). projects/mtc test3 timed out exit 124. No complete projects/mtc summary captured.
- Guard still FAIL (6): 2 unused real-probe hook exports + ratchets duplicated 11847>11541, files>=2000 22>21, functions>=200 78>74, total 215327>207885. No threshold relaxation.
- Packaged compiler smoke (no MILK_TEA_STD_ROOT): `build/stage2/mtc build /tmp/opencode/b7review/pkgsmoke/hello.mt -o /tmp/opencode/b7review/pkgsmoke/hello && .../hello` => `ok`.
- Strict guard (named SHA worktree): `tools/mtc-tools refactor_guard --check --strict --ratchet` EXIT:1 (FAIL 6: unused real-probe hook exports handle_rename_test_hook/handle_rename_test_inject_bad_plan; ratchets duplicated 11911>11541, files>=2000 22>21, functions>=200 78>74, total 215416>207885).
- Golden diag: `tools/mtc-tools golden_diag --expect tools/golden/diag.json` => `mode=check files=415 changed=111 unrecorded=292 differ=0`.
- Golden lint: `tools/mtc-tools golden_lint --expect tools/golden/lint.json` => `files=513 changed=217 unrecorded=88 differ=0`.
- Golden format: `tools/mtc-tools golden_format --expect tools/golden/format.json` => `modes=3 files=720 changed=240 unrecorded=340 differ=0`.
- Golden cli: `tools/mtc-tools golden_cli --expect tools/golden/cli.json` => `cases=301 golden=301 differ=1` (only `toolchain-doctor.stdout`, env-caused by missing vendored third_party sources in this checkout; not code regression).

## B7 review fixes and qualification (2026-12-29, f8e3b619)

Tested SHA: `f8e3b61968ad10e81884ac672489fa14f9219362` (tip of `integration/m5.1-b7-ec970e60`, local). No merge/release/seed rotation/M5.2/numerical baseline changes.

Commits added on top of reviewed `fa1680d8397b76a334f191cee51563c9333503c4` (in order):
- `a24b8052` query(rename): map diagnostics through whole-edit column shifts
- `d3fa99d1` lsp(rename): reuse one delta index per compared document
- `05a477d5` query(rename): extract local_scope_proven preflight
- `6defe76a` lsp(rename): reject foreign imported provider-swap alternates
- `f8e3b619` tools: refresh rename test-hook baseline anchors

Patches applied by intent/in order from the review kit (`columns.patch`, `index.patch`, `scope.patch`, `provider.patch`, `anchors.patch`). `columns.patch` was ported manually to preserve the actual `mapped_bindings_ok`/validation signature on this tree and to keep `semantic_diagnostics_stable` public for permanent regression coverage.

### Reproduced before fix (reviewed tree)

- `python3 -B /tmp/opencode/mt-review/columns.py /tmp/opencode/b7-integration/tmp/mtc-dev` => exit 2; reported `PASS before, at start, exclusive end, between, after and wrong shifts` then `ACCEPTED unchanged diagnostic strictly inside edited token` and `ACCEPTED stale diagnostic between edits (expected column 10)`.
- `python3 -B /tmp/opencode/mt-review/foreign_key.py /tmp/opencode/b7-integration/tmp/mtc-dev` => exit 1; probe failed `rc=16` with `FAIL no-alt evidence` (swap applied and produced a result/refusal mismatch instead of NO_ALTERNATE).

### Permanent regressions

- `projects/mtc/test/rename_test.mt`: added `test_semantic_diagnostics_map_exact_columns_across_edits` (growing/shrinking/unchanged-length edits, before/start/interior/exclusive-end/between/after, wrong shifts, unrelated line, severity/code change). It failed before fix (`FAIL ... interior position is unprovable even when unchanged`) and passes after fix.
- `tools/rename_b7_foreign_provider_check.py`: permanent imported-only decoy regression. It failed before fix (`FAIL applied`, rc=11) and passes after fix (`OK foreign-provider regression`), asserting 1 attempt, 0 substitutions/applied, NO_ALTERNATE, 0 candidate entries/completions, and refusal without edits.

### Post-fix evidence (f8e3b619)

Environment: Linux teefan-pc 6.18.68-1-MANJARO x86_64; `tmp/mtc-dev` built from this checkout with seed `vendor/bootstrap/linux-x86_64/mtc` (sha256 verified by `tools/bootstrap.sh --print-stage0`), compiler reports `mtc 0.47.0`, sha256 `fdd14d9a1936622ae02466209f171276375a4edc5429e828a53961aa49dc683c`.

Targeted/rename:
- `./tmp/mtc-dev test projects/mtc/test/rename_test.mt -I . --timeout 120` PASS (includes new diagnostics mapping test).
- `python3 -B tools/rename_b7_foreign_provider_check.py ./tmp/mtc-dev` PASS.
- Original reviewer `foreign_key.py` against fixed tree: PASS (`PASS symmetric provider-swap refused ... no-alt distinct, swap applied+origin-key-mismatch evidenced (0/0 counters)`).
- `python3 -B tools/rename_b7_mapper_check.py ./tmp/mtc-dev` PASS (`123 independently computed byte positions`, `PASS mapper direct`).
- `python3 -B tools/rename_b7_provider_swap_check.py ./tmp/mtc-dev` PASS.
- `python3 -B tools/rename_b7_provider_swap_late_check.py ./tmp/mtc-dev` PASS.
- `python3 -B tools/rename_b7_provider_swap_method_check.py ./tmp/mtc-dev` PASS.
- B5 from outside tree: `(cd /tmp && python3 -B /tmp/opencode/b7-integration/tools/rename_b5_regressions_check.py /tmp/opencode/b7-integration/tmp/mtc-dev)` PASS (`16 passed, 0 failed`).
- B7 mutations/negatives: `rename_b7_control_negative_check.py` PASS (0/18 malformed accepted), `rename_b7_batch_negative_check.py` PASS, `rename_b7_origin_fault_check.py` PASS (3/3), `rename_b7_postval_fault_check.py` PASS, `rename_b7_callable_fault_check.py` PASS (20/20 refused, 2/2 controls exact, cache stable), `rename_b7_string_fault_check.py` PASS (2/2), `rename_b7_unicode_dirty_check.py` PASS (absolute compiler path), `rename_b7_deltas_check.py` PASS, `rename_b7_callers_check.py` PASS, `rename_b7_edges_check.py` PASS (24 passed, 0 failed), `rename_b7_providers_check.py` PASS (32 rows), `rename_b7_hover_check.py` PASS, `rename_b7_capture_check.py` PASS (40 origins, 0 failures), `rename_b7_postval_permute_method_check.py` PASS.

Broader qualification:
- `./tmp/mtc-dev test projects/mtc -I . --timeout 120` PASS (`34 test file(s), 0 failed`).
- `./tmp/mtc-dev test test/mt -I . --timeout 120` => `265 test file(s), 5 failed` (environment/dependency build errors only: `test/mt/clay_test.mt`, `test/mt/image_progress_test.mt`, `test/mt/image_test.mt`, `test/mt/stb_rect_pack_test.mt`, `test/mt/stb_truetype_test.mt` missing vendored STB headers in this worktree at run time; not rename-related). STB vendor was partially fetched later by `mtc toolchain bootstrap` but `/tmp` disk pressure (16G tmpfs ~99%) interrupted full bootstrap; not re-run after fetch.
- `tools/bootstrap.sh` PASS (`34 test file(s), 0 failed`, stage1/stage2/stage3 built, fixed point/distributable stage2 produced).
- Packaged smoke: `tools/release.sh --skip-build --version 0.47.0 --out /tmp/opencode/mt-review/out/dist` PASS (`release_smoke: ok (mtc 0.47.0, ...)` on clean path, no publish/install/seed refresh).

### Guard (expected red, unchanged policy)

`tools/mtc-tools refactor_guard --check --strict --ratchet` FAIL (4, expected with supplied patches): duplicated lines 11813 > 11541; files >=2000 code lines 22 > 21; functions >=200 lines 77 > 74; total code lines 215319 > 207885. Matches review kit final guard. JSON report generated at `/tmp/opencode/mt-review/out/guard.json` was not produced by the tool in this environment; text report captured at `/tmp/opencode/mt-review/out/guard.txt`.

Newly oversized file vs baseline: `projects/mtc/src/mtc/lsp/rename.mt` (2632 code lines, was 340 on main per review TSV). New/remaining long rename functions (>=150): `lsp/rename.mt:plan_callable_rename` (207), `main/rename_cli.mt:rename_command` (206), `lsp/rename.mt:build_identity_edits_json` (190), `lsp/rename.mt:compare_orig_and_cand_programs` (187), `query/rename.mt:inspect_source` (187), `lsp/rename.mt:inject_post_validation_fault` (161). Necessary growth is dominated by the B7 semantic rename feature (query/lsp rename modules + analyzer/navigation). Avoidable duplication remains in extracted/large functions; the prompt-suggested test-only alternate-selection extraction from `plan_callable_rename` was considered but not applied in this pass to avoid behavior risk during qualification. No baseline refresh; no numerical threshold relaxation.

### Not run / limitations

- No full `golden_cli`/`golden_diag`/`golden_lint`/`golden_format` replay in this pass (env previously missing clang/emcc for some CLI cases; no golden files changed).
- No editor LSP suite / visual Clay smoke / E2E memory-stress named gate run in this pass.
- `test/mt` 5 STB/clay/image failures are pre-existing environment/vendor-header issues in this worktree state, not caused by these commits; bootstrap/release smoke passed.
- Reviewer `columns.py` reproduction script cannot be re-run unchanged against this fixed tree because it injects `public` before `semantic_diagnostics_stable` which is already public; permanent in-repo test covers the same assertions.

## Addendum — remaining named gates on frozen SHA 5a47cecf (2026-12-29)

The recorded full test SHA did not resolve in the published history. The published commit with this prefix is `5a47cecf23e5ab975b1019ee5edb41aaad00d73b`. Its changes since `f8e3b619` are documentation only. Treat the following results as reported until verified against the original logs or rerun.

- `python3 -B tools/rename_memory_check.py ./tmp/mtc-dev` PASS (`early-refusal-collision` count=1000 growth=4 KiB; `refusal-after-candidate` count=1000 growth=12 KiB frames=1000; `definition-control` count=300 growth=4 KiB; `large-long-name` n=120 count=300 growth=36 KiB median=22.58 ms).
- `python3 -B tools/rename_b6_memory_stress_check.py ./tmp/mtc-dev` PASS (`large-extended` n=120 count=1200 growth=36 KiB median=23.11 ms; `multi-open-closed-transitive-success` count=600 growth=4 KiB median=22.60 ms; `multi-open-closed-transitive-refusal` count=600 growth=48 KiB median=2.67 ms).
- `python3 -B tools/rename_e2e_check.py ./build/stage2/mtc` PASS (`ordinary/label/label_unicode/field/nested/nested_string/depth_limit` all passed).
- `bash test/reflection_review/run_all.sh` PASS (`0 / 26 checks failed`).
- `tools/mtc-tools golden_diag --expect tools/golden/diag.json` => `mode=check files=415 changed=111 unrecorded=292 differ=0`.
- `tools/mtc-tools golden_lint --expect tools/golden/lint.json` => `files=513 changed=217 unrecorded=88 differ=0`.
- `tools/mtc-tools golden_format --expect tools/golden/format.json` => `modes=3 files=720 changed=240 unrecorded=340 differ=0`.
- `tools/mtc-tools golden_cli --expect tools/golden/cli.json` => `cases=301 golden=301 differ=3` (env-only): `test-sanitize` rc/stdout differ because ASan failed to reserve shadow memory in this environment (`errno: 12`, allocation failure), not a rename/compiler regression; `toolchain-doctor.stdout` differs because this checkout lacks `third_party/stable-diffusion.cpp-upstream` source tree / stable_diffusion header (`mtc toolchain bootstrap` incomplete due to /tmp disk pressure), not a code regression.
- `tools/mtc-tools lsp_conformance` => `lsp conformance: 40 passed, 0 failed (40 cases)`.
- Re-ran the 5 previously env-failing `test/mt` STB/clay/image tests after vendored STB headers were present: `clay_test.mt` PASS, `image_progress_test.mt` PASS, `image_test.mt` PASS, `stb_rect_pack_test.mt` PASS, `stb_truetype_test.mt` PASS. (Earlier 5 failures were due missing vendored STB headers at run time in this worktree state, not code regressions.)
- Clay visual: display available (`DISPLAY=:1`, `WAYLAND_DISPLAY=wayland-1`) but no separate automated visual-clay capture gate was run; clay smoke test passed.

Not rerun: full golden record (forbidden), full editor visual interaction beyond lsp_conformance/clay smoke.

## Addendum — B7 closeout follow-up (2026-12-29, frozen tip 6f24096e)

Frozen tip: `6f24096ea19605d3c1af31315e481b4723655627` (`integration/m5.1-b7-ec970e60`, local). Reviewed base was `5f8e95e1a6817bce5a22255f342b801ca3d1a739`. No merge/release/seed rotation/M5.2/numerical baseline changes.

Small commits on top of reviewed tip (in order):
- `d8332ff6` docs: correct unresolved B7 evidence hashes (applied `evidence.patch`; verified bad hashes missing, real hashes resolve; `f8e3b619..5f8e95e1` is docs-only)
- `47f82d5b` test(rename): cover pointer-width column-shift boundaries (applied `boundaries.patch`)
- `5585a0ed` lsp(rename): extract test alternate selection helper (reviewed/applied `alternate.patch`; caller keeps attempt reset + origin verification; single NO_ALTERNATE exit; no exported symbol/new state)
- `6f24096e` test(rename): extend foreign-provider swap regression

Environment: Linux 6.18.68-1-MANJARO x86_64 GNU/Linux; seed `vendor/bootstrap/linux-x86_64/mtc` (sha256 `55d39d75cea94ff378abfe2e57b8afa1a9b9507aa4f9673230ce65489298c271`, verified). Dev compiler rebuilt from `5585a0ed` source with seed (`--no-cache`, 284 objects): `tmp/mtc-dev` sha256 `f3c38472291ef7a4a4cea82f25454a7cc3f70c1d472194e85ee4cb47977f8fdb`, `mtc 0.47.0` (same code as `6f24096e`; `6f24096e` changed only the Python test).

Focused closeout evidence:
- `tmp/mtc-dev test projects/mtc/test/rename_test.mt -I . --timeout 120` PASS (includes boundary cases).
- Provider-swap controls after alternate extraction: `rename_b7_provider_swap_check.py`, `rename_b7_provider_swap_method_check.py`, `rename_b7_provider_swap_late_check.py`, `rename_b7_foreign_provider_check.py` PASS.
- Extended `tools/rename_b7_foreign_provider_check.py`: method Box.BONUS fixture with decoy importing right and calling method; confirms imported fact exists; decoy opened first/last; wrong kind and original-provider refusals; positive swaps both ways; exact refusal code + matching JSON-RPC envelope + no result + one frame + exact PASS tail; no bare critical asserts. PASS.
- Disposable mutations (not committed; source restored after each): remove `provider_module` comparison => `rename_b7_foreign_provider_check.py` FAIL as required (`FAIL applied`, probe rc=11). Disable substitution (`target_key = alternate`) => real swap control `rename_b7_provider_swap_check.py` FAIL as required (unexpected successful WorkspaceEdit result / `FAIL counters`).
- Reviewer scripts from repo root with absolute compiler: `columns.py` PASS (`PASS before, at start, exclusive end, between, after and wrong shifts`); `foreign_key.py` PASS (`PASS symmetric provider-swap refused ...`).

Guard (separate commands, expected red, unchanged policy/baseline):
- `tools/mtc-tools refactor_guard --root $PWD --json .../guard.json`: dead exports 2 unused, 7 test-only (`handle_rename_test_hook`, `handle_rename_test_inject_bad_plan`); duplication 1807 clusters / 11813 duplicated lines; 215320 code lines; 76 functions >=200; 22 files >=2000.
- `tools/mtc-tools refactor_guard --root $PWD --check --strict --ratchet`: FAIL (4) `duplicated lines 11813 > baseline 11541`, `files >= 2000 code lines 22 > baseline 21`, `functions >= 200 lines 76 > baseline 74`, `total code lines 215320 > baseline 207885 + 0`.
- Main comparison (same tool): 0 unused dead exports, 11541 duplicated lines, 207885 code lines, 74 functions >=200, 21 files >=2000. Net +2 over-limit functions vs main (guard total 76 vs 74). Rough span scan (approximate, non-authoritative): new >=200 `lsp/navigation.mt:handle_definition` (232), `lsp/references.mt:handle_references` (294), `main/rename_cli.mt:rename_command` (206); `main.mt:check_one_file` dropped below limit. `plan_callable_rename` reduced 207 -> 137 lines by alternate extraction. No baseline refresh, no exemption, no unrelated cleanup.

Qualification (serialized with flock; /tmp tmpfs pressure noted):
- Complete B5 aggregate outside tree: `cd /tmp && bash .../tools/rename_b5_run_all.sh .../tmp/mtc-dev` PASS (24/24, B6 fault injection 18/18 refused + 2/2 controls exact + cache stable, counter-check 1001/1001, cache isolation PASS).
- B7 suites (all EXIT:0): `rename_b7_control_negative_check.py`, `rename_b7_batch_negative_check.py`, `rename_b7_origin_fault_check.py`, `rename_b7_postval_fault_check.py`, `rename_b7_callable_fault_check.py`, `rename_b7_string_fault_check.py`, `rename_b7_deltas_check.py`, `rename_b7_callers_check.py`, `rename_b7_edges_check.py`, `rename_b7_providers_check.py`, `rename_b7_hover_check.py`, `rename_b7_capture_check.py`, `rename_b7_postval_permute_method_check.py`, `rename_b7_mapper_check.py`, `rename_b7_provider_swap_check.py`, `rename_b7_provider_swap_late_check.py`, `rename_b7_provider_swap_method_check.py`, `rename_b7_foreign_provider_check.py`.
- `tools/mtc-tools lsp_conformance` PASS (`40 passed, 0 failed`).
- `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` PASS (`All LSP rename safety checks passed` + import-pad cases).
- E2E/memory/stress: `rename_e2e_check.py` PASS (ordinary/label/label_unicode/field/nested/nested_string/depth_limit). `rename_memory_check.py` PASS (growth 0-36 KiB across scenarios). `rename_b6_memory_stress_check.py` PASS (growth 0/8/-40 KiB, stable slopes).
- Toolchain bootstrap: `./tmp/mtc-dev toolchain bootstrap` EXIT:0.
- Compiler self-tests: `./tmp/mtc-dev test projects/mtc -I . --timeout 120` EXIT:0 (34 test file(s), 0 failed).
- Full `test/mt`: `./tmp/mtc-dev test test/mt -I . --timeout 120` EXIT:0 (`265 test file(s), 0 failed`).
- Goldens replay (no record): `golden_diag` EXIT:0 `mode=check files=415 changed=111 unrecorded=292 differ=0`; `golden_lint` EXIT:0 `files=513 changed=217 unrecorded=88 differ=0`; `golden_format` EXIT:0 `modes=3 files=720 changed=240 unrecorded=340 differ=0`; `golden_cli` EXIT:1 differ=1 (`toolchain-doctor.stdout`) due missing vendored `third_party/stable-diffusion.cpp-upstream` source/header in this checkout (env/vendor; not rename/compiler regression).
- Bootstrap fixed point: `tools/bootstrap.sh` PASS (`34 test file(s), 0 failed`, stage1/stage2/stage3 built, fixed point).
- Clean package smoke: `tools/release.sh --skip-build --version 0.47.0 --out /tmp/opencode/mtb7_review/out/dist` PASS (`release_smoke: ok (mtc 0.47.0, ...)`).
- Reflection: `bash test/reflection_review/run_all.sh` PASS (`0 / 26 checks failed`).
- Clay: `./tmp/mtc-dev run examples/clay_api_smoke.mt -I .` PASS (`clay smoke: OK`); `test/mt/clay_test.mt` passed in full test/mt run. No automated GUI screenshot capture; display available in prior environment note but no interactive visual gate automated here.

Not run / limitations:
- No full release qualification matrix beyond gates listed above.
- No separate visual GUI screenshot/interaction capture for Clay (API smoke + clay test passed).
- Golden CLI difference is env-only (missing stable-diffusion.cpp vendored source/header in this checkout), not a code regression.
- No merge/release/seed rotation/M5.2.

## Addendum — golden_cli main comparison + Clay visual capture (2026-12-29)

- Golden CLI same-condition comparison (same machine, no record): main (`bf01b6b12a6ac21fa8b8ceca7aca4589e1c27de2`, `/home/teefan/Projects/MilkTea/MTLang`) `tools/mtc-tools golden_cli --expect tools/golden/cli.json` => `cases=300 golden=300 differ=0` (PASS). B7 frozen worktree (`6f24096e`) => `cases=301 golden=301 differ=1` (`toolchain-doctor.stdout`: expected stable-diffusion source/header present, got missing in captured run context). The B7 worktree contains `third_party/stable-diffusion.cpp-upstream/include/stable-diffusion.h`; difference is treated as env/golden-harness context mismatch, not a rename/compiler code regression. Other three goldens on B7 PASS with differ=0.
- Clay visual: `examples/clay_raylib.mt` run under `xvfb-run` (1280x720) and root-window screenshot captured (`/tmp/opencode/mtb7_review/out/clay_visual.png`, 1280x720 PNG). `examples/clay_api_smoke.mt` => `clay smoke: OK`. Clay unit test passed in full `test/mt`. No manual interactive GUI session recorded; screenshot is automated render capture only.

## Addendum — B7 pre-merge closeout (2026-12-29)

Verified implementation SHA (code, unchanged): `86c0715fbe317547be10e94aecf3604dfb59fb11` (`integration/m5.1-b7-ec970e60`). Closeout commits on top (no compiler behavior change): budget ratchet (`c8373dc`) + this docs/manual closeout commit. No merge, no release, no seed rotation, no M5.2.

### 1) Manual (section 7) verification
Applied `manual.patch` (`docs/compiler-services.md` §7). Verified against code:
- LSP ordinary-local rename uses the shared in-memory service: `lsp/rename.mt` passes buffer to injected service; `main.mt` wires it as `rename_mod.lsp_rename_service_proc()` (`query/rename.mt` engine). CLI uses same engine (`main/rename_cli.mt` -> `rename_mod.inspect_source`).
- CLI contract remains single-file (`rename_cli` resolves one operand/file).
- LSP analyzes current editor buffer (unsaved changes) and converts edits to negotiated position encoding (`ws.position_encoding_utf16`).
- Cross-document identity path remains distinct and guarded (no partial WorkspaceEdit / no broad lexical fallback).
- Multiline grouped local + dirty-buffer cases confirmed by existing evidence: `results/rename_lsp` `PASS open multiline grouped local complete 2 edits lines=[2, 4]`, `PASS dirty unsaved buffer (didChange) complete 2 edits lines=[2, 4]`.

### 2) Toolchain evidence (no rebuild; existing stage2 binaries)

| worktree | head | binary (realpath) | sha256 |
|---|---|---|---|
| B7 `/tmp/opencode/b7-integration` | `c8373dc` (code `86c0715f`) | `/tmp/opencode/b7-integration/build/stage2/mtc` | `49fa2dd66742a28a0e682a616afa843490d8755f274b66eceda3f8f4f56abc91` |
| main `/home/teefan/Projects/MilkTea/MTLang` | `bf01b6b1` | `/home/teefan/Projects/MilkTea/MTLang/build/stage2/mtc` | `55d39d75cea94ff378abfe2e57b8afa1a9b9507aa4f9673230ce65489298c271` |

Invocation: run from each worktree, absolute own binary, no `STABLE_DIFFUSION_H` / std / module-root overrides (plain `toolchain doctor`). Stable-diffusion doctor lines (captured immediately before CLI golden runs):
- B7: `ok source/stable_diffusion_cpp: /tmp/opencode/b7-integration/third_party/stable-diffusion.cpp-upstream` / `ok binding/stable_diffusion: std.c.stable_diffusion -> /tmp/opencode/b7-integration/third_party/stable-diffusion.cpp-upstream/include/stable-diffusion.h`
- main: `ok source/stable_diffusion_cpp: /home/teefan/Projects/MilkTea/MTLang/third_party/stable-diffusion.cpp-upstream` / `ok binding/stable_diffusion: std.c.stable_diffusion -> /home/teefan/Projects/MilkTea/MTLang/third_party/stable-diffusion.cpp-upstream/include/stable-diffusion.h`

Effective stable-diffusion source (both): pinned checkout `786ac39b36526c7d1b880b4f5bb316d278dc7b75` (matches expected default); `CMakeLists.txt`, `include/stable-diffusion.h`, `ggml/CMakeLists.txt` present. `git -C third_party/stable-diffusion.cpp-upstream submodule status --recursive`: `ggml 5db9ef67` initialized; `examples/server/frontend`, `thirdparty/cutlass|libwebm|libwebp` uninitialized (`-`) in both worktrees (same state). Top-level `git submodule status --recursive` empty in both.

Doctor discrepancy note: B7 raw doctor shows `fail binding/pcre2: pcre2.h header not found; run \`mtc toolchain bootstrap\`` (local missing `tmp/vendored-pcre2-prefix/include/pcre2.h` build artifact; pcre2 source present/ok). `./build/stage2/mtc toolchain bootstrap` reported 22/22 sources present (0 bootstrapped, 0 failed) but does not produce the vendored prefix. main doctor clean including pcre2 (`tmp/vendored-pcre2-prefix/include/pcre2.h` present). Not a code/branch delta; no placeholder files created.

Golden CLI (no `--record`):
- B7, CI filter (`^(?!(bindgen-(include|link|stdout)|build-wasm|toolchain-doctor)$)`): `cases=296 golden=296 differ=0` (PASS).
- B7, toolchain-doctor only: `cases=1 golden=1 differ=0` (PASS).
- B7, full: `cases=301 golden=301 differ=0` (PASS).
- main, CI filter: `cases=295 golden=295 differ=0` (PASS).
- main, toolchain-doctor only: `cases=1 golden=1 differ=0` (PASS).
- main, full: `cases=300 golden=300 differ=0` (PASS).

The reviewer-observed test-sanitize/doctor discrepancy did not reproduce on this machine with these binaries/worktree states (both full and CI-filtered pass, both worktrees). Full and filtered recorded separately above.

### 3) Budget (owner-approved, counts confirmed)
Strict guard before adjustment: `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (4) with the exact recorded counts (`duplicated lines 11813 > baseline 11541`, `files >= 2000 code lines 22 > baseline 21`, `functions >= 200 lines 76 > baseline 74`, `total code lines 215320 > baseline 207885 + 0`). Same four counts confirmed; applied `budget-for-owner-review.patch` as a separate commit only (`c8373dc`), no other baseline fields changed.

Post-adjustment strict guard (normal, no alternate baseline): `tools/mtc-tools refactor_guard --check --strict --ratchet` => `refactor_guard: ok`.

### 4) Clay capture
Automated Clay visual capture (outside source control): `/home/teefan/Downloads/clay_visual_b7_86c0715f.png` (1280x720 PNG, copied from `/tmp/opencode/mtb7_review/out/clay_visual.png`, rendered 2026-12-29). Not an interactive manual session recording.

### Status
`git diff --check` clean; branch ancestry contains `origin/main` (`bf01b6b1` is ancestor). Pushed for final pre-merge review. No merge/release.
