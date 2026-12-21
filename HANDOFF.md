# Milk Tea implementation handoff

- **Base:** `ff14569acff5daa0e95a8a5e8a60fb0eea249cb6` (`v0.42.0`, branch `main`)
- **Language fixes commit (A):** `f2aacdfe9ed77a8f58497df077a035ca43de7d15`
- **CLI / project / template commit (B–D + docs/ledger):** `b36f4b176ec3935d43d759a9732c09b1e18f829f`
- **Handoff docs commit:** `6d11eda7f23f4c0cb71448935d3ba091a9a8e5ca` (pre-release); release commit is tagged `v0.43.0`.
- **Release:** version `0.43.0`, tag `v0.43.0`, pushed to `origin/main` and published as GitHub release `v0.43.0` with `mtc-0.43.0-linux-x86_64.tar.gz` and its `.sha256` sidecar. Worktree remains on `main`; `Milk-Tea-Compiler-CLI-Agent-Kit.zip` remains untouched/untracked.
- **Candidate executable:** release artifact `dist/mtc-0.43.0-linux-x86_64.tar.gz` (13,655,453 bytes, SHA-256 `6b0ac5ab1837e6a0adb5b2758415da8db1833375b42f88b1b7d82a802f7be523`, `mtc 0.43.0`, linux x86_64); seed `vendor/bootstrap/linux-x86_64/mtc` (8,808,672 bytes, SHA-256 `749faf9fc6e145948e64ce532eb90c799e33ad279892997f4a9bd5677bddb09e`), matching `std/` at the release commit (bootstrap fixed point: `build/stage2.c == build/stage3.c`). Installed locally as `~/.local/bin/mtc` (`mtc 0.43.0`).
- **Release verification:** deterministic repackaging checksum matched; clean-path release smoke passed; Ubuntu 24.04 and Arch container release smokes passed; `test/mt` 249/249; `projects/mtc/test` 30/30; conformance 87/87; strict-types 0; inspect smoke OK; golden CLI 292/292 (20 version-bearing rows re-recorded for 0.43.0); golden diag/lint/format differ=0; format_lint 1005 clean; strict refactor guard ok.
- **Existing work retained:** base `ff14569a`; prior uncommitted A/B work was preserved, finalized and split into the two reviewable commits above. `Milk-Tea-Compiler-CLI-Agent-Kit.zip` remains untouched/untracked. The `0.43.0` release was cut and published after the assignment handoff.

## Exact build, test and reproduction commands

```sh
# Dev build and fixed point
tools/build_tools.sh
tools/bootstrap.sh --fast
tools/mtc-tools watch_smoke --self build/stage2/mtc --soak 100

# Native suites (final build/stage2/mtc)
build/stage2/mtc test test/mt -I . --jobs 4              # 249 files / 0 failed
build/stage2/mtc test projects/mtc/test -I . --jobs 4    # 30 files / 0 failed
for f in test/mt/json_strict_test.mt test/mt/json_codec_test.mt \
         test/mt/type_comparison_test.mt test/mt/attribute_test.mt; do
  build/stage2/mtc test "$f" -I . --sanitize
  build/stage2/mtc test "$f" -I . --profile release
done
build/stage2/mtc test projects/mtc/test/scaffold_test.mt -I . --sanitize

# Oracles / gates on frozen sources
tools/mtc-tools conformance --self build/stage2/mtc
tools/mtc-tools strict_types_census --self build/stage2/mtc --fail-on-warning -q --jobs 4
tools/mtc-tools golden_cli --expect tools/golden/cli.json --self build/stage2/mtc -q
tools/mtc-tools golden_diag check std examples --self build/stage2/mtc --expect tools/golden/diag.json -q
tools/mtc-tools golden_lint --self build/stage2/mtc --expect tools/golden/lint.json -q
tools/mtc-tools golden_format all --self build/stage2/mtc -j 4 --expect tools/golden/format.json -q
MTC_BIN=build/stage2/mtc tools/format_lint.sh
tools/mtc-tools refactor_guard --check --strict --ratchet
tools/mtc-tools split_build --self build/stage2/mtc --jobs 4
tools/mtc-tools lsp_conformance --bin build/stage2/mtc
tools/gates.sh --only strict_c --run
JOBS=4 tools/gates.sh --only examples --run
tools/gates.sh --only box2d_smoke,tetris_smoke,audio_bank_smoke --run

# Independent probes
python3 /tmp/cli-agent-kit/cli-review/audit.py /home/teefan/Projects/MilkTea/MTLang/build/stage2/mtc
python3 /tmp/cli-agent-kit/mt042-review/run.py /home/teefan/Projects/MilkTea/MTLang/build/stage2/mtc
tools/boba_inspect_ci.sh --boba-checkout ../BobaEngine --candidate-bin build/stage2/mtc --candidate-commit "$(git rev-parse HEAD)"
```

## User-visible behavior, migration and compatibility

- `std.json.codec.encode_text` / `decode_text` share finite `std.json.strict` limits (65,536 items/container, depth 64, 32 MiB rendered bytes); oversized values fail before publication and caller-selected limits are available via `encode_text_with_limits` / `decode_text_with_limits`. Wire formats are unchanged.
- Compile-time `when` type comparisons resolve local, imported, constructed and generic identities; unresolved comparisons are diagnostics, not silent false. Shared attribute validation names attribute/argument/type/location and rejects out-of-range values before reflection/lowering/inspection.
- `package.lock` schema is 3: relative local dependency paths are portable and instance IDs stable across directories; explicit absolute path dependencies stay absolute and remote git/registry pins are preserved. Legacy schema 1/2 locks fail with a migration hint; migrate with `mtc deps lock <package>` (frozen/locked never rewrite locks). `projects/tetris/package.lock` was regenerated portably.
- `mtc check` shares package graph/platform resolution with build/inspect, supports `--platform`, ignores incompatible directory platform variants, and keeps raw-file/arbitrary-directory checks. Package roots default for `check`, `lint`, `format --check`, `inspect`, `watch`, `assets`.
- `mtc run` stdout is application-only byte-identical on cold/warm runs; build chatter and errors go to stderr. `mtc watch` supervises/streams children, switches temp builds atomically, moves `.mtdbg.json` metadata, defaults outputs under `build/`, preserves assets/`-I` roots, keeps children alive on compile failure, and supports `--run --restart` (plain `--run` waits for child exit).
- `mtc new NAME [--template app|empty|lib|cli|game2d]`, `mtc new --list [--json]`, `mtc new .`, and `mtc init` generate offline deterministic packages with name/template validation, exclusive creation and invocation-only rollback (`MTC_SCAFFOLD_FAIL_AFTER` is a test-only fault injection hook). No downloads, git init or machine-specific lockfiles are generated.

## Review evidence

| Review case | Result | Native regression and evidence |
|---|---|---|
| A1. 32 / 65,536 / 65,537 tiles, limits and prior-save preservation | PASS (policy difference documented) | Original `mt042-review/run.py`: `test_small` and `test_256square` pass; `test_65537` reports `FAIL - test_65537: encode failed` by intended pre-write default policy. `test/mt/json_strict_test.mt` 10/10 and `test/mt/json_codec_test.mt` 7/7 (`--sanitize` and release pass) cover 65,535/65,536/65,537 boundaries, explicit larger-limit round trip, nested arrays/objects, multibyte/escaped byte quota, depth and old-save byte preservation; `render_with_limits`/`encode_text_with_limits` never write on failure. |
| A2. Primitive, named, imported, constructed, negative comparisons | PASS | Original probe: `test_control`, `test_box`, `test_name`, `test_items` all `ok`. `test/mt/type_comparison_test.mt` 2/2 debug, release and ASan; covers Box, `string.String`, `Option[int]`, `vec.Vec[int]`, nested arguments, primitives, distinct arguments and same-short-name imports. Unresolved comparisons covered in `projects/mtc/test/semantic_test.mt`. |
| A3. Attribute controls 44 and 255, rejection of 300 and -1 | PASS | Original probe: 44/255 inspect & build exit 0 and values match program exit codes; 300 inspect & build exit 1 with `error[sema/error]: attribute 'spawn' argument 'count' value 300 is out of range for ubyte -- range_field.mt:4:7`, no JSON or executable. `test/mt/attribute_test.mt` 2/2 and `semantic_test.mt` range test cover signed/unsigned/target-width/-1/300/65536/2^31; `inspect_test.mt` covers shared validation. Boba inspection adapter 15/15 OK. |
| CLI 1. new . and init | PASS | `cli-review/audit.py`: `PASS new . produces a buildable package`. `projects/mtc/test/scaffold_test.mt` 5/5 normal and ASan covers `init`, `new .`/templates, sentinels, collisions and rollback. Installed-style smoke passed all templates. |
| CLI 2. Unknown flags leave no output | PASS | Audit `PASS unrecognized option rejected without creating a folder`; golden `new-template-unknown` rc 1 without creating target; `scaffold_test` asserts no target for `--unknown-template`, unknown template and invalid name. |
| CLI 3. Quoted name and TOML handling | PASS | Audit `PASS quote in name rejected cleanly or encoded correctly`; `a"b` normalizes/encodes to `a_b` with valid TOML; `scaffold_test` checks quote/Unicode/spaces/acronym/digits/keyword handling and manifest load. |
| CLI 4. Local dependency checking before lock | PASS | Audit `PASS check resolves local dependency before locking`; `check .` and `check src/main.mt` pass before lock, then `--locked`/`--frozen` with current lock; invalid dependency and JSON errors return `cli/error`; multi-platform/conflict/missing-module checks exercised; `projects/tetris` check/frozen/locked pass. |
| CLI 5. Moved and identical frozen builds | PASS | Audit `PASS identical clone passes frozen build`; `packages_test.mt` 13/13 covers identical lockfiles across directories, moved checkout with original removed, legacy schema rejection/migration, manifest invalidation, absolute external paths and pins. |
| CLI 6. Locked dependency isolation in simultaneous clones | PASS | Audit `PASS locked run uses the copy's local dependency 'SECOND\n'`; `packages_test` simultaneous clones resolve their own local `logic` source. |
| CLI 7. Cold and warm application output | PASS | Audit `PASS cold and warm run stdout only contain application output ('SECOND\n', 'SECOND\n')`; generated app two runs identical; build/split chatter now on stderr. |
| CLI 8. Nested command help | PASS | Audit `PASS subcommand help succeeds`; golden cases `deps-add-help` and `toolchain-doctor-help` rc 0 stdout, no side effects/lockfile creation. |
| CLI 9. Invalid help topic | PASS | Audit `PASS unknown help topic fails`; `help buid`, `help --json buid`, `help --bogus` and unknown commands exit nonzero with concise usage hints; golden updated. |
| CLI 10. Shell completions | PASS | Audit `PASS bash completion knows inspect`; Bash/Zsh/Fish scripts include all `cli_help` commands including inspect/new/init and agree with `help --json`; `scaffold_test`/golden cover list JSON. |
| Legacy locks, pins and target-specific modules | PASS | `packages_test.mt` legacy schema 1/2 migration errors/hint, frozen never rewrites, git/registry lock attributes preserve pins; `projects/tetris/package.lock` schema 3 portability; synthetic multi-platform package checks only compatible variants; conflicting explicit target errors; missing platform module is visible `module/error`. |
| Watch during execution, build failure, restart, cleanup | PASS | `tools/mtc-tools watch_smoke --self build/stage2/mtc --soak 100` passes `initial + leaf + core + no-op + 100 rebuilds OK`, including asset edit, A→B, compile error B survives, repair C starts once, include-root edit, fast edits, SIGINT no orphan and default `build/` output. |
| Defaults, quiet mode, template listing and partial-write rollback | PASS | Golden `check-package-default`, `lint-package-default`, `new-list-json`, `init-help`; manual package-root `format --check`, `inspect`, `watch`, `assets`; `mtc -q new` produced 0 stdout bytes; `scaffold_test` injected failure (`MTC_SCAFFOLD_FAIL_AFTER=1/0`) removes only invocation files and preserves sentinel/existing empty dir. |
| Generated app, empty, lib, cli and game2d in clean directories | PASS | Installed-style toolchain `/tmp/opencode/installed-final/bin/mtc` (copied stage2 + matching std, fresh `XDG_CACHE_HOME`) generated all five outside checkout; check/lint/format clean; app `Hello, Milk Tea!` twice; empty build; lib test + external consumer import/build; cli help/name/fail(1)/unknown(2); game2d 3 logic tests incl restart. |
| Real frames, audio and packaged game | PASS (no skip) | game2d debug and release bundle run under `xvfb-run` with `MT_GAME2D_SMOKE_FRAMES=5`, both rc 0 with Mesa/GLFW window closed cleanly; `tetris_smoke` ok (5 frames under Xvfb); `audio_bank_smoke` ok (play/stop/unload under Xvfb); `box2d_smoke` ok. No device test was skipped in this run. |
| Compiler gates, sanitizers, downstream Boba and CI | PASS locally; release published | Bootstrap fixed point holds; `test/mt` 249/0; projects 30/0; conformance 87/87; strict-types 0; golden CLI 292/292 (56 reviewed changed rows incl help/build-stderr/defaults/check-platform/completions + 7 new cases); diag/lint/format `differ=0` (digest-skipped changed/unrecorded rows); format_lint 1002 clean; refactor guard strict/ratchet ok after reviewed baseline refresh; strict C `-Werror` ok; split_build full ok; examples 320/320; LSP conformance 40/40; A tests + scaffold test ASan/UBSan clean; `tools/mtc-tools` syntax/build ok. Boba inspection integration OK (15/15). Hosted CI was unrun during the assignment and is triggered by the `0.43.0` main push (see Release verification above); `packages_test --sanitize` still reports pre-existing solver state-clone allocations (normal 13/13 passes; two paths/manifest leaks encountered were fixed). |

## Open issues and follow-up

- **Original A1 probe default 65,537 round trip:** intentionally fails at encode before publication under the chosen finite default policy (65,536 items/container); the assignment explicitly allows this policy difference when documented and paired with pre-write rejection, old-file preservation and explicit-limit round-trip tests. No constant was raised to satisfy the probe.
- **`packages_test --sanitize`:** normal suite 13/13 passes; sanitizer run still reports pre-existing leaks in `projects/mtc/src/mtc/packages/solver.mt` state cloning (not introduced by A–D). Fixing solver ownership/cleanup is a follow-up; targeted A tests and `scaffold_test --sanitize` pass.
- **Golden digest rows:** `golden_diag`/`golden_lint`/`golden_format` report `differ=0` with changed/unrecorded counts because their fixtures are digest-keyed and untouched inputs/changed inputs are skipped; only reviewed `tools/golden/cli.json` rows were re-recorded (plus 7 new cases in `golden_cli_data.json`). `build/stage2/mtc` was rebuilt from frozen sources before those runs; no source edits occurred during gates.
- **Windows / browser execution:** only Linux x86_64 type-checking and execution were claimed/tested; `check --platform windows|wasm` is type checking, not execution evidence. Existing wasm runtime smoke was not re-run in this assignment.
- **Boba full pinned verification:** the inspection adapter integration passed all 15 lines; Boba's full pinned `./tools/verify.sh` release-pin suite was not re-run in this assignment (its checkout remains local and untouched).
- **Release/CI:** the assignment handoff itself did not push, but the follow-up `0.43.0` release was cut, tagged `v0.43.0`, pushed to `main` with the tag, and published with the archive and checksum sidecar; hosted CI runs on the `main` push. Release artifact and seed digests are recorded at the top of this file and in `docs/self-host-plan.md` Session 363.
