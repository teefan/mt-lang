# M5.1 handoff — same-file local semantic rename

Date: 2026-12-24.  Branch: `feat/m5.1-semantic-rename`, based on local `main`
at `4e9f9966` (three unpushed support commits after `e9fe0d24`).  No merge,
release, tag, version bump or seed rotation was performed.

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
