# Milk Tea implementation handoff

- **Base:** `9f8aeba5` (`main`) plus merge commit `be3bcc04` merging
  `feat/ai-first-query-m4.2` (the linear M3 compiler services → M4.1 repair
  stabilization → M4.2 discovery stack through `ae2d9e7b`) with zero conflicts.
- **Release:** version `0.46.0`, tag `v0.46.0`, pushed to `origin/main` and
  published as GitHub release `v0.46.0` with
  `mtc-0.46.0-linux-x86_64.tar.gz` and its `.sha256` sidecar.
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
  74,540 KiB. `valgrind_lsp` passes after the Session 385 formatter
  arena-scoping fix (0 memory errors, 5,300 bytes definitely lost against the
  unchanged 16 KiB budget; was 512,544 bytes).
- **Merge documentation:** `docs/index.html` was preserved byte-identically
  from `main` (SHA-256
  `4b7e50f2de014f73a334946882d5f037fd9b088aed7f39bf7e9d86d541190e28`);
  its display version strings were intentionally not rewritten.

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

- **Resolved meter failure (Session 385):** `valgrind_lsp` now passes with 0
  memory errors and 5,300 bytes definitely lost against the unchanged 16 KiB
  leak budget (was 512,544); the fix scopes the formatter/interface scratch
  arenas instead of leaking them.  The remaining 5.3 KiB are pre-existing
  small `str` temporaries in linter messages and `debug_info` rendering.
- **Out of scope for 0.46.0:** persistent indices/caches, semantic rename,
  multi-file repair/writes, runtime flow narrowing, new repair rules, and
  resolution/guessing of dynamic or indirect calls (reported as explicit gaps).
- **Hosted CI:** triggered by the `v0.46.0` main push (not awaited locally).
