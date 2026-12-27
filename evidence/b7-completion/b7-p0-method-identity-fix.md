# B7 P0 — method-vs-free wrong-symbol rename: fix & qualification

Date: 2026-12-27
Branch: `feat/m5.1-semantic-rename`
Reviewer-rebuilt accepted baseline: `82944a264799cbad70e2220597a34711d3bc64f3`

## Commits (this round)

- `82944a26` baseline — "fix(rename): unify callable references on declaration identity and verify callable plans". Accepted: 26/26 callable matrix, 24/24 dependency edges, 61/61 editor LSP, recursion + ownership pairs. Preserved.
- `c28e0dea` `test(rename)` — permanent red regressions: every-occurrence ownership suite (free decl/internal/imported call + method call/method decl) and the exported same-line owner fixture (runtime 16). Method directions red; accepted rows stay green.
- `64207342` `fix(rename)` — a cursor directly on a method's own declaration now resolves to that method before the generic free-function/name arms.
- `2c146b10` `fix(references)` — build the `includeDeclaration=false` skip from the already-resolved semantic identity instead of an order/owner-unsafe first-spelling lexical fallback.
- `da57c98b` `test(rename)` — reversed-declaration-order and recursive-method permanent cases.

## Root cause (one canonical defect, two symptoms)

An extension-block method declaration (`function BONUS` inside `extending Other`) has no dot/receiver arm in `resolve_cursor`. Bare-name resolution ran `function_name_hover` before `method_name_hover`; `function_name_hover` is cursor-position-unaware (`analysis.functions.get(name)` + the first `function <name>` declaration line), so a co-located free function of the same spelling captured the method declaration. The lexical `definition_index` before-filter also excluded the token exactly at the cursor and fell back to the first same-named declaration. The matrix method layout never exposed this because it has no competing free `BONUS`.

- **S1 wrong symbol** — from the method declaration `(14,13)`: definition targeted the free decl `(0,16)`, references/rename returned the free function's spans. The wrong rename compiles and preserves runtime (11 / 16), so runtime alone cannot reject it; exact identity/edit assertions do.
- **S2 false refusal** — from a method call `(8,13)`: receiver-type navigation already resolved `Other.BONUS` correctly, but `occurrence_matches_identity` re-resolved the declaration token to the free identity, dropped the declaration edit, and the planner refused `rename/incomplete` (zero edits).

Fix: an exact `method_declaration_at` self short-circuit before generic name lookup (shared by definition, references, prepareRename, rename identity and occurrence matching); and the references no-declaration skip uses the resolved semantic identity (`g_path/g_line/g_col`, hybrid CursorResult 1-based line / 0-based column converted to the 1-based lexer entry basis with `+1`), retaining `find_definition_global` only as the fail-open path when semantic resolution is unavailable. Final identity is semantic (provider document + exact declaration span + kind + owning type), stable source coordinates — no arena pointers or graph-local ids.

## Representative callable traces

Ownership fixture (`free BONUS()` + private `Other.BONUS()` co-located), runtime 11.

Original `82944a26` (pre-fix probe):

```
CURSOR left.mt (14,13) method decl
  def   -> ('left.mt', 0, 16, 0, 21)            # WRONG: free function
  refs+ -> free [(0,16),(4,11),main(3,13)]      # WRONG owner
  rename-> EDIT free (0,16),(4,11),main(3,13) -> REWARD; method stays BONUS; runtime 11
CURSOR left.mt (8,13) method call
  def   -> ('left.mt', 14, 13, 14, 18)          # navigation correct
  refs+ -> method [(8,13),(14,13)]
  rename-> ERROR rename/incomplete (zero edits) # false refusal
```

Candidate `da57c98b` (post-fix probe + permanent suite):

```
CURSOR left.mt (14,13) method decl
  def   -> ('left.mt', 14, 13, 14, 18)          # self, not free
  refs+ -> [('left.mt',8,13,8,18),('left.mt',14,13,14,18)]
  refs- -> [('left.mt',8,13,8,18)]
  rename-> EDIT (8,13)+(14,13) -> REWARD        # method only; free untouched
CURSOR left.mt (8,13) method call
  def   -> ('left.mt', 14, 13, 14, 18)
  refs+ -> method [(8,13),(14,13)] ; refs- -> [(8,13)]
  rename-> EDIT (8,13)+(14,13) -> REWARD        # no refusal
free (0,16)/(4,11)/main(3,13): unchanged free 3-edit set; runtime 11.
```

Exported-owner fixture (public `Other` + method; main `t.BONUS()` and `a.BONUS()` on one line), runtime 16 = `Other(base=13).BONUS()` 13 + free `BONUS()` 3: same method/free separation, same-line receiver disambiguation; method decl/call rename the two method spans, free call renames the two free spans.

## Gates — exact committed tree (`tmp/mtc-dev`, seed `--no-cache`; bootstrap stage2 fixed point)

| Command | Result |
| --- | --- |
| `python3 tools/rename_b7_callers_check.py tmp/mtc-dev` | 26/26 matrix + recursion 2 + ownership 5 + exported 4 + reversed 5 + recursive 5, all PASS, exit 0 |
| `python3 tools/rename_lsp_check.py tmp/mtc-dev` | All LSP rename safety checks passed (method identity use/decl, shadow-local parity, other-type exclusion, dirty buffers, UTF-16, m518/m519 order), exit 0 |
| `python3 tools/rename_semantic_identity_check.py tmp/mtc-dev` | 20/20, exit 0 |
| `python3 tools/rename_b7_edges_check.py tmp/mtc-dev` | 24/24, exit 0 |
| `python3 tools/rename_b5_regressions_check.py tmp/mtc-dev` | 18 + 16 = 34 passed, exit 0 |
| `python3 tools/rename_b6_sites_check.py tmp/mtc-dev` | 24 + extended, fail=0, exit 0 |
| `python3 tools/rename_b6_fault_injection_check.py tmp/mtc-dev` | 18/18 faults refused zero edits; 2/2 controls exact; 1001/1001 refusal frames; cache stable, exit 0 |
| `python3 tools/rename_b6_memory_stress_check.py tmp/mtc-dev` | PASS, growth 0–12 KiB, exit 0 |
| `python3 tools/rename_cache_isolation_check.py tmp/mtc-dev` | PASS (path1 2 edits / path2 atomic refusal), exit 0 |
| `python3 tools/rename_e2e_check.py tmp/mtc-dev` | all runtime checks passed, exit 0 |
| `tools/bootstrap.sh` | stage0 seed sha256 verified; `stage2.c == stage3.c (fixed point holds)`; 34 test files / 0 failed; `BOOTSTRAP_EXIT=0` |

No existing assertion was weakened; `tools/refactor_baseline.json` was not modified.

## Pre-existing unrelated failure — reported separately, NOT fixed

`test/mt/net_sync_test.mt:12:8` fails to compile identically on the pre-fix baseline compiler (`build/stage2/mtc`, 0.46.0, built at `82944a26` before these changes) and on the fixed `tmp/mtc-dev`:

```
error[sema/error]: cannot call editable method set on immutable hp;
declare it with var to make it mutable -- test/mt/net_sync_test.mt:12:8
```

This is test-source `let`/`var` mutability drift in `std.net.sync` unit tests (`let hp/list/events/buf` then mutating calls), with no LSP/rename/codegen path. It is baseline-existing and independent of B7; it was not modified, weakened, or re-recorded. Consequently the AGENTS Tier-2 `build/stage2/mtc test test/mt` 199/0 hard proof is not re-claimed green in this tree: the single pre-existing net_sync compile failure is the only known exception and reproduces at `82944a26`.

## Scope / limitations

- Reuses the existing semantic value-site/owner model and the `verify_callable_root` / `compare_module_imported_sites` bidirectional orig↔candidate verifier; it does not introduce a second parallel global occurrence index. Lexical indexes remain candidate discovery only; final callable identity is semantic and shared by definition, references, prepareRename, rename and occurrence matching.
- Frozen snapshots, dirty-buffer precedence, closed-dependency verification and per-document coordinate mapping are preserved (covered by the LSP, b6-sites, cache-isolation and fault gates). The lexical fail-open fallback remains for genuinely unresolved/global names; known callable identities never authorize edits from spelling, owner-name strings or counts alone.
- No merge to `main`, no release/tag, no seed rotation, no M5.2. Feature branch pushed for independent review.
