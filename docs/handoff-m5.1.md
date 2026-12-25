# M5.1 handoff — same-file local semantic rename

Date: 2026-12-24.  Branch: `feat/m5.1-semantic-rename`, based on local `main`
at `4e9f9966` (three unpushed support commits after `e9fe0d24`).  No merge,
release, tag, version bump or seed rotation was performed.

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
