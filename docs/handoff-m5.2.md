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

Commands (sandboxed; `ulimit -v 20000000`, timeout):

- `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0` (28 PASS). EXIT 0.
- `python3 -B tools/rename_lsp_check.py ./tmp/mtc-dev` => EXIT 0 (all PASS; tail includes import-pad cases).
- `python3 -B tools/rename_e2e_check.py ./tmp/mtc-dev` => EXIT 0 (`ordinary/label/label_unicode/field/nested/nested_string/depth_limit` all passed).
- `tools/mtc-tools refactor_guard --check` => `refactor_guard: ok`.
- `git diff --check` => clean.
- Manual CLI runtime smoke: rename `x` -> `score` at declaration line in kit-shaped fixture, apply plan, build/run => stdout `Điểm 🍵 32 / 3`, status 0.

Mutation evidence (disposable worktrees, restored):

1. Query lookup reverted to ordinary `cursor.identifier_at` in inspect_source only => oracle EXIT 1, 6 FAIL (`CLI 5:44/5:52 exact plan`, interpolation rename cases open/dirty; declaration/prepare/refusal cases remain PASS).
2. Prepare interpolation path bypassed (returns null) => oracle EXIT 1, 4 FAIL (all interpolation prepare assertions fail; rename still passes).
3. Prepare interpolation range shifted by +1 UTF-16 unit => oracle EXIT 1, 4 FAIL (all interpolation prepare assertions fail; rename still passes).

## Guard / risks

- `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (5): known dead-export test hooks moved by line shifts (`lsp/rename.mt` 269->278, 287->296; same symbols, no baseline edit), and ratchet growth from this feature (`files >=2000 code lines 23>22`, `functions >=200 lines 79>78`, `total code lines 216261>215929`). Baseline unchanged.
- Full `mtc test projects/mtc` was started (sandboxed) but hit the 300s outer cap (EXIT 124) while still passing; observed rename-focused cases passing (`shadowing`, `reads_and_writes`, `format_string_interpolation`, `lexical_block_end_multiline_statements`, capture/collision/invalid-names). Not a full green suite claim.
- Full Tier-2 frozen gates (`bootstrap.sh`, `build/stage2/mtc test test/mt`, golden replays, B5/B6/B7 aggregate, memory/stress, conformance/snapshot) were not fully rerun in this turn due runtime limits; no goldens were re-recorded.
- No merge, release, seed rotation, or M5.2 work.

## Residual risk

- Interpolation cursor uses a coarse f-string-token span guard before enumeration (safe, but scans the containing f-string token); nested strings with exotic Unicode line boundaries should be covered by further matrix tests.
- Prepare service duplicates name-independent target-proof logic (by design, narrow) rather than a larger inspect_source refactor; keep in sync with local-scope rules.
