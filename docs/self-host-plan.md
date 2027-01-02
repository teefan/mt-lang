# Self-Host Plan

Single planning document for the Milk Tea compiler (`projects/mtc`, branch `main`).  The native self-host is the only implementation; the archived Ruby host at
`archive/host-ruby-0.4.26` is historical provenance, never a current oracle.
In the historical records below, "parity" refers to the completed host-era
comparison, and "better" refers to a documented deliberate extension.

**Correctness hierarchy:** the language manual and specs, plus authored
`conformance/` and LSP conformance cases, are authoritative.  In-language tests
pin behavior contracts.  `tools/golden/*.json` records are digest-keyed
regression snapshots: re-record only for reviewed behavior changes.
Single-file/split/shared-runtime equivalence and the bootstrap fixed point are
internal consistency invariants.  The archived Ruby host is not a gate.

**Start here:** read the *0.46.0 (released)*, *0.45.0 (released)*, *0.44.0 (released)*, *0.43.0 (released)*, *0.42.0 (released)*, *0.41.0 (released)*, *0.40.0 (released)*, *0.39.1 (released)*, *0.39.0 (released)*, *0.38.0 (released)*, *0.37.0 (released)*, *0.36.0 (released)*,
*0.33.0 (released)*, *0.32.1 (released)*, *0.32.0 (released)*, *0.31.1
(released)*, *0.31.0
(released)*, *0.30.3 (released)*, *0.30.2
(released)*, *0.30.1 (released)*, *0.30.0 (released)*, *0.29.9*,
*0.29.8*, and *0.29.7* sections, the *0.28.0 handoff (historical)*,
and *How to start a work session*.  The session-158 *Handoff*, the historical
*Status at a glance* table and the *Ledger* are provenance only.  The
pre-compaction version of this file —
with the full session-by-session records (§0a–§0k, §1–§7) — is at commit
`d8a199c7`; use `git show d8a199c7:docs/self-host-plan.md` when you need the
history.

## 0.46.0 (released) — AI-first compiler services, repair and discovery

Feature release adding compiler-backed services, conservative single-edit
repair and read-only project/relationship discovery:

- **Query, context, impact and verify services:** `mtc query` (`symbol`,
  `references`, `project`, `callers`, `callees`, `implementations`),
  `mtc context`, `mtc impact` (symbol or `--since REV`) and `mtc verify`
  (`--quick`, `--changed [--since REV]`, `--full`) run on one package snapshot
  with deterministic `mtc.query.v1`/`mtc.context.v1`/`mtc.impact.v1`/
  `mtc.verify.v1` JSON or human output, bounded UTF-8 byte budgets with honest
  omissions and replayable structured retry `argv`, relative paths, staleness
  detection, conservative build-input fingerprinting and explicit coverage
  gaps.  `verify` runs read-only format/check/lint stages before opt-in
  build/tests and never mixes child output with JSON.
- **Compiler-verified repair and hardened lint/format:** `mtc repair`
  previews and applies one selected `prefer-let` edit with analyzer binding
  evidence, paired diagnostic removal, original/replacement byte spans,
  bounded diffs, stale-plan validation and safe atomic replacement; `lint
  --fix`, canonical/tidy formatting and `repair --apply` share the safe writer
  that refuses symlinks/special files, multiply linked files and read-only
  targets before modification; canonical formatter output validates
  regenerated syntax and width-72 trailing-comma wrapping converges; nested
  `.mt-lint.yml` lookup is normalized across paths.
- **Project and relationship discovery:** `query project`, `callers`,
  `callees` and `implementations` expose active modules/tests, source roots,
  build inputs, call-site facts and proven interface implementations with
  deterministic ordering, explicit dynamic/indirect/unresolved gaps, and
  bounded JSON/human failure envelopes that keep exact counts and exit-status
  semantics.

See *Sessions 374–383* for implementation records and Session 384 for the
release record.

## 0.45.0 (released) — Windows x86_64 cross-build target and bindings

Feature release adding a usable Windows x86_64 target, cross-built from Linux
with MinGW-w64 and verified under Wine and Steam Proton:

- **Windows cross-build:** `--platform windows` defaults to
  `x86_64-w64-mingw32-gcc`, links `-static` so executables depend only on
  Windows system DLLs, and cross-builds vendored libuv, raylib (Win32/GLFW,
  OpenGL media codecs), cJSON and mbedTLS on demand in separate Windows
  build/prefix directories.
- **Runtime portability:** portable heap/thread/sleep/env/process wrappers,
  Windows socket/poll handling, self-contained SHA-256/HMAC/random crypto,
  mbedTLS-backed TLS/HTTP(S) with Windows ROOT-store or
  `SSL_CERT_FILE`/`SSL_CERT_DIR` CA loading, and C preamble Windows macro
  hygiene so raylib bindings coexist with `windows.h`.
- **Windows bindings:** vendored MinGW cross-builds and link flags for Box2D,
  Box3D, PCRE2 (`PCRE2_STATIC`), SQLite, Flecs, GLFW, SDL3, Tracy, miniaudio,
  raylib/raygui/raymath/rlgl/rpng/rres, cgltf and the stb family; `rpng`/`rres`
  enable their header implementations, `std.gl` selects the active loader
  family, and POSIX-only `-ldl`/`-lpthread`/`-lrt` flags are skipped on
  Windows.
- **Verification:** Wine 10 and Steam Proton 10.0 console/runtime/TLS/raylib
  probes plus Windows PE binding smokes (`box2d_api_smoke`, Box3D, Flecs,
  PCRE2, SQLite, miniaudio, GLFW + `std.gl`, SDL3, raylib family, cgltf/stb,
  Tracy), and the standing host gates.
- **Out of scope:** Windows build hosts, `std.c.zlib`/`std.gzip`, and
  unbundled external bindings (`curl`, `enet`, `zstd`, `steamworks`,
  `stable_diffusion`).

See *Sessions 371–373* for implementation and release records.  Release: tag
`v0.45.0`; artifact `dist/mtc-0.45.0-linux-x86_64.tar.gz` (13,796,169 bytes,
sha256
`56728e3f282043b540f66fbab36b4cc9a59669dad44ffb43845bd7745f191fc8`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (9,122,432 bytes, sha256
`6a7f8f95e937c0e9278513a22e7a3f30521fbba1b13c5d88fb5dde10c6d39bba`);
golden_cli 292/292 (20 version-bearing rows re-recorded for 0.45.0);
deterministic repackaging checksum matched; clean-path release smoke and
Ubuntu 24.04/Arch container smokes passed; installed locally as `mtc 0.45.0`;
bootstrap fixed point holds with the refreshed seed; `test/mt` 250/0,
`projects/mtc/test` 30/0, conformance 87/87, strict-types 0, inspect smoke OK,
golden diag/lint/format differ=0, format_lint 1018 clean, docs_smoke OK,
split_build full OK, refactor guard ok.

## 0.44.0 (released) — Android APK/AAB target (Phases 1–9)

Feature release adding first-class Android builds:

- **Platform and packaging:** `--platform android` and `.android.mt` source
  variants build console APKs or raylib NativeActivity APKs/App Bundles
  directly through the Android SDK/NDK (`aapt2`, `d8`, `zipalign`,
  `apksigner`, `jarsigner`). Supports `arm64-v8a`/`x86_64`, multi-ABI
  `[android] abi` arrays, `format = "aab"`/`--aab`, 16 KB alignment,
  debug/release signing, Play manifest controls (`orientation`,
  `extractNativeLibs="false"`, OpenGL ES 2.0, permissions), atomic publishing,
  Android-aware caching, `mtc run` deploy/launch/argument forwarding, watch,
  `--clean`, ABI-aware `inspect`, and lifecycle-safe console/native shells with
  live stdout/stderr streaming, crash logcat routing, and asset caching.
- **Runtime and platform APIs:** vendored libuv-backed `std.fs`, threads,
  sync, async, process and net; `std.android` device info/logcat/runtime
  permissions/toast; digest-stamped APK asset extraction; durable POSIX
  filesystem/locks; self-contained SHA-256/HMAC/random crypto; vendored
  mbedTLS-backed TLS/HTTP(S) with CA verification; NDK zlib/gzip; vendored
  SQLite.
- **Raylib and bindings:** Android raylib shares full desktop media codec
  parity (images, TTF/FNT/BDF fonts, WAV/OGG/MP3/QOA/FLAC/XM/MOD audio) with
  on-device texture/audio checks. Phase 9 ports PCRE2, cJSON (including legacy
  `std.json`), Flecs, Box2D, Box3D, and miniaudio; `std.c.glfw`,
  `std.c.sdl3`, `std.c.curl`, `std.c.enet`, `std.c.zstd`, `std.c.tracy`,
  `std.c.steamworks`, and `std.c.stable_diffusion` remain rejected.
- **Verification:** on-device Android 14 x86_64 emulator smoke matrices,
  `android_smoke` offline arm64 and emulator runs, arm64 tetris APK/AAB
  verification, plus the standing compiler gates and CI Android job.

See *Sessions 364–370* for implementation and release records.  Release: tag
`v0.44.0`; artifact `dist/mtc-0.44.0-linux-x86_64.tar.gz`
(13,780,585 bytes, sha256
`11bfaf697c8a58d89f3162495bf30817aaced414fcc90e6151bf002338a55fd0`); seed refreshed at
`vendor/bootstrap/linux-x86_64/mtc` (9,092,088 bytes, sha256
`394d7da2738e3238278dabf4d5a8f30dbde5277edbd1c1a8d25b8cb9c45eeab1`); golden_cli 292/292 (20 version-bearing rows re-recorded for
0.44.0); deterministic repackaging checksum matched; clean-path release smoke
and Ubuntu 24.04/Arch container smokes passed; installed locally as `mtc
0.44.0`; bootstrap fixed point holds with the refreshed seed; `test/mt` 250/0,
`projects/mtc/test` 30/0, conformance 87/87, strict-types 0, inspect smoke OK,
golden diag/lint/format differ=0, format_lint 1011 clean, docs_smoke OK,
split_build full OK, refactor guard ok; arm64 `projects/tetris` APK rebuilt
with 0.44.0 passes `apksigner verify` + `zipalign -c -P 16 4`.

## 0.43.0 (released) — Compiler and CLI assignment A–D

Feature release covering the A–D language, package, CLI and template work:

- **Language correctness:** `std.json.strict` rendering and `std.json.codec`
  encoding/decoding share finite defaults (65,536 items/container, depth 64,
  32 MiB) with explicit-limit APIs and pre-write failure guarantees; compile-time
  type comparisons resolve module-qualified and generic identities with
  actionable unresolved diagnostics; declared-type attribute range validation is
  shared across semantic analysis, reflection and inspection.  See
  `docs/strict-json.md`, `docs/typed-json.md`, `docs/compiler-inspect.md` and
  `docs/language-manual.md`.
- **Packages and locks:** `package.lock` schema 3 stores portable relative local
  paths anchored to the root manifest, preserves absolute paths and git/registry
  pins, and rejects legacy schema 1/2 with a `mtc deps lock` migration hint;
  `mtc check` unifies package graph/platform resolution with build/inspect and
  adds `--platform`.
- **CLI, run and watch:** `mtc run` keeps application stdout pure with build
  chatter and diagnostics on stderr; `mtc watch` supervises children, builds
  atomically to `build/` defaults, moves debug metadata, watches assets and
  include roots, and supports `--run --restart`; help/completions/nested help
  and package-root defaults are unified.
- **Templates:** offline deterministic `mtc new`/`mtc init` templates (`app`,
  `empty`, `lib`, `cli`, `game2d`), `--template`, `--list [--json]`,
  validation, exclusive creation, collision refusal and invocation-only
  rollback.

See *Sessions 362–363* for implementation and release records.  Release: tag
`v0.43.0`; artifact `dist/mtc-0.43.0-linux-x86_64.tar.gz` (13,655,453 bytes,
sha256 `6b0ac5ab1837e6a0adb5b2758415da8db1833375b42f88b1b7d82a802f7be523`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,808,672 bytes,
sha256 `749faf9fc6e145948e64ce532eb90c799e33ad279892997f4a9bd5677bddb09e`);
golden_cli 292/292 (20 version-bearing rows re-recorded for 0.43.0);
deterministic repackaging checksum matched; clean-path release smoke and
Ubuntu 24.04/Arch container smokes passed; installed locally as `mtc 0.43.0`;
bootstrap fixed point holds with the refreshed seed; `test/mt` 249/0,
`projects/mtc/test` 30/0, conformance 87/87, strict-types 0, inspect smoke OK,
golden diag/lint/format differ=0, format_lint 1005 clean, refactor guard ok.

## 0.42.0 (released) — Live inspection, strict JSON, durable filesystem and typed JSON

Feature release combining the four Milestone 1–4 deliverables:

- **Live compiler inspection:** `mtc inspect PATH|PACKAGE --format json`
  emits deterministic neutral `mtc.inspect.v1` (reachable modules/imports,
  declarations, structured types, visibility, validated typed attribute
  arguments, documentation and real ranges) from the checked program without
  lowering, linking, executing or writing user artifacts.  See
  `docs/compiler-inspect.md`, `docs/handoff-m1.md` and `test/inspect/`.
- **Native strict JSON and numeric fidelity:** `std.json.strict` adds exact
  int64/binary64 parsing, decoded duplicate-key rejection, UTF-8/surrogate/NUL
  validation, configurable limits, structured line/column/offset errors,
  partial-tree cleanup and deterministic shortest-round-trip/locale-independent
  rendering; existing `std.json`/`std.fmt` behavior is preserved.  See
  `docs/strict-json.md` and `docs/handoff-m2.md`.
- **Durable filesystem and advisory locks:** `std.fs.durable` adds exclusive
  same-directory atomic replacement with durable/uncertain outcome states,
  durable writes, directory sync/creation, blocking/nonblocking shared and
  exclusive `flock` locks with explicit release, caller-owned stage hooks and
  explicit `unsupported` fallback on non-Linux.  The compiler package-lock
  writer uses it.  See `docs/durable-fs.md` and `docs/handoff-m3.md`.
- **Typed JSON serialization:** `std.json.codec` adds explicit composable
  `Codec[T]` encode/decode over `std.json.strict` for primitives, owned
  strings, options, vectors, reflection-based structs, enums, tagged variants
  and custom codecs, with policies for unknown/missing/rename/default/skipped
  fields, precise paths, range checks, cleanup and reference-counted contexts.
  See `docs/typed-json.md` and `docs/handoff-m4.md`.
- **Boba downstream integration and measurements:** Boba consumed the live
  inspection contract and added staged compatibility/migration paths for
  strict JSON, shared durable fs/locks and typed `ResolvedResource` transfer;
  Milestone 5 same-host baseline/candidate measurements found no material
  regressions and byte-identical normalized C and Boba outputs.  See
  `docs/handoff-m5.md` and `BobaEngine/docs/handoff-m*.md`.

See *Sessions 356–360* for implementation, verification and measurement
records.  Release: tag `v0.42.0`; artifact
`dist/mtc-0.42.0-linux-x86_64.tar.gz` (13,609,000 bytes, sha256
`349f218b07fb2aebd5f230667b95fdd0d8ad1f6840420b92a5e771f302fbe9e1`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,704,504 bytes,
sha256 `395e5fa53b20f1accc0093dd061ba00580fba1163a09358c7f5a64c9e0a5fa7b`);
golden_cli 285/285 (20 version-bearing rows re-recorded for 0.42.0);
deterministic repackaging checksum matched; clean-path release smoke passed;
installed locally as `mtc 0.42.0`; bootstrap fixed point holds with the
refreshed seed; `test/mt` 248/0, `projects/mtc/test` 29/0, inspect smoke,
conformance 87/87, strict-types 0, golden diag/lint/format differ=0,
format_lint 1002 clean, refactor guard ok.

## 0.41.0 (released) — Second overhaul and mandatory text ownership

Feature release combining the post-0.40.0 runtime/formatting hardening with
the text-ownership Option 1 implementation:

- **Scratch, HUD and shutdown:** stale-mark lifetime tokens, normal native
  `main`/worker arena teardown, statement-scoped compiler-temporary formatting
  with conservative retention proofs and sound incremental split invalidation,
  async task-root closure ownership, target-aware `size_of`/`align_of`/
  `offset_of` layout, and expanded split/ordinary verification.
- **Text ownership:** mandatory compiler `error[temp-string-escape]` for
  escaping compiler-owned formatted locals, implicit process-lifetime retention
  removed, explicit `string.String`/caller-owned persistent text, and cleanup
  of the remaining loop-hint scratch temporaries across compiler, examples,
  stress and developer tools. See `docs/text-ownership-design.md`.

See *Sessions 346–350* for the implementation and verification records and
*Session 351* for the merge, tooling cleanup, and release.

Release: tag `v0.41.0`; artifact `dist/mtc-0.41.0-linux-x86_64.tar.gz`
(13,457,890 bytes, sha256
`07fee49c51716ba68406af9455acd0ece48dc05e0a52570e0dfebd11ec3a7ca5`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,494,488 bytes,
sha256 `6899e759ca4fa62fc72ed1b8f0575600881dc29dab8865b4972da9854fdb4ff5`);
golden_cli 285/285 (20 version-bearing rows re-recorded for 0.41.0);
deterministic repackaging checksum matched; clean-path release smoke and
Ubuntu 24.04/Arch container smokes green; bootstrap fixed point holds with the
refreshed seed; installed locally as `mtc 0.41.0`.

## 0.40.0 (released) — Foundation overhaul

Feature/hardening release covering W0–W6: control-flow, defer/error and
ownership fixes; immutable destructured `let` and stricter `char`/`proc`/`fn`
conversions (migration in `docs/migration-guide.md`); stdlib correctness and
release helpers; source-accurate diagnostics and parser EOF recovery;
path-qualified, compiler/platform/dependency-validated `.mti` cache with
canonical cycle-member digests; build-cache platform/sanitizer/header
fingerprints and incremental body-edit fix; docs, tests, CI wasm job and
refreshed reviewed refactor baseline.  See *Session 345* below for the
implementation and verification record, and `docs/performance.md` §8 for
before/after benchmarks.

Release: tag `v0.40.0`; artifact `dist/mtc-0.40.0-linux-x86_64.tar.gz`
(13,389,598 bytes, sha256
`a509a5d185f1ae3512aa4ad43effcdfe33e748e89fd6f975aee0436910fa8571`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,384,848 bytes,
sha256 `bd583625fed924e535337c39b6a4f6388ab8dc7a58aa2585bdc7c7cf000ed3ed`);
golden_cli 285/285 (20 version-bearing rows re-recorded for 0.40.0);
bootstrap fixed point holds with the refreshed seed; clean-path release smoke
green; installed locally as `mtc 0.40.0`.

## 0.39.1 (released) — LSP package dependency source-root resolution

Patch release fixing editor resolution of declared package dependencies.

- **LSP:** `lsp/package_resolution.mt` resolves the nearest package's declared
  dependency graph under `milkTea.lsp.dependencyResolution = auto|live|locked|frozen`,
  appends dependency source roots to effective module roots and workspace-index
  imports, caches by manifest/lock stamps, invalidates on config and
  `package.toml`/`package.lock` watcher changes, and reports frozen lockfile
  diagnostics.  See *Session 343* below for the implementation and verification
  record.
- **Tests:** `module_roots_test` dependency roots/index/mode tests and
  `lsp_conformance` `workspace/package-dependencies` (40/40).

Release: tag `v0.39.1`; artifact `dist/mtc-0.39.1-linux-x86_64.tar.gz`
(13,560,110 bytes, sha256
`83200adc9db68dab23fa10af0a3100ec12d7d5f362ca065365ce6962cbe4a195`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,444,688 bytes,
sha256 `e9c7acd56294d4e3190d5c441298d4faa5814f75f2de5b0221f1cc31111b7403`);
golden_cli 285/285 (20 version-bearing rows re-recorded for 0.39.1);
clean-path release smoke green; installed locally as `mtc 0.39.1`.

## 0.39.0 (released) — `mtc pack`, the built-in project packer

Feature release adding the built-in Repomix-style packer; the full
implementation and verification record is in *Session 342* below.

- **`mtc pack`:** new rank-0 `pack/` area (`ignore.mt` gitignore-style rules,
  `guard.mt` secret guard, `collect.mt` selecting walk, `output.mt` XML and
  Markdown rendering) plus `main/pack_cli.mt`; dispatch, help, usage, and
  completion wiring.  The document is deterministic: two packs of the same
  tree are byte-identical.
- **Compiler fix:** `find_struct_field_type` now returns the IR-form field
  type, so a struct literal holding `null` in an `opaque?` field lowers to a
  null pointer instead of an undeclared `(mt_opt_...){0}` initializer.  The
  0.38.0 seed fails the minimal repro.
- **Tests and oracles:** `projects/mtc/test/pack_test.mt` (18 tests, 18/18
  under ASan/UBSan/LSan), `test/mt/nullable_opaque_field_test.mt`, a
  `c_backend_test` C-shape test, and the hermetic `packtree` golden fixture
  with 13 `pack-*` cases.

Verification: bootstrap fixed point holds; self suite 28 files / 0 failed;
`test_mt` 221 / 0; `golden_cli` 285/285 (13 new rows; the version rows
re-recorded for 0.39.0); `golden_diag`/`golden_lint`/`golden_format`
differ=0; `format_lint` clean; `examples` 320/0; conformance 83/83;
strict-types census 0; `strict_c`, `split_build` (full),
`watch_smoke --soak 100`, `guard_tests` 15 / 0, and `refactor_guard
--check --strict --ratchet` ok; valgrind over seven `mtc pack` invocations:
0 errors, 0 leaks.

Release: tag `v0.39.0`; artifact `dist/mtc-0.39.0-linux-x86_64.tar.gz`
(13,552,445 bytes, sha256
`6cde14a3182da06204974c3b9385fb968b26f7f1a941c4758580c1aa6f67ab07`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,429,816 bytes,
sha256 `1304942178b7491fe44a74387b85ba8cc791271e0acf0dbf0bf660ebb8f264a0`);
clean-path release smoke green; installed locally as `mtc 0.39.0`.

## 0.38.0 (released) — native developer tools and Ruby removal

Completed the native Milk Tea port of the developer harness and removed all
tracked Ruby sources; the full implementation and verification record is in
*Session 341* below.

- **Native tools:** added `tools/mtc-tools` commands built by the stage0 seed
  via `tools/build_tools.sh` for golden CLI/diag/lint/format, conformance,
  strict-types census, rebind binding, structural guard and guard tests,
  LSP conformance/snapshot/soak, DAP smoke/async probe, split-build, watch
  smoke, docs smoke, and wasm smoke.
- **Cleanup:** switched gates, CI, setup dependencies, and active docs to the
  native commands; removed Ruby from CI installs and tools syntax checks; and
  deleted every tracked `.rb` file (including helper libraries and the unused
  `nullable_policy_from_raw` utility).  The archived Ruby host tag remains
  historical provenance only.

Verification: `tools_check`; `format_lint` clean (952 files); `guard_tests`
15 runs / 0 failures; `refactor_guard --check --strict --ratchet` ok;
`golden_cli` 272/272; `golden_diag` files=495 changed=35 unrecorded=10
differ=0; `golden_lint` files=645 changed=89 unrecorded=14 differ=0;
`golden_format` modes=3 files=865 changed=99 unrecorded=71 differ=0;
conformance 83/83; strict-types census 0; `lsp_conformance` 39/39;
`lsp_snapshot` 88 requests + 28 stress probes and compare 0 differ;
`lsp_soak` 200 cycles; `dap_smoke` and `dap_async_probe` ok; `split_build`
full ok; `watch_smoke --soak 100` ok; `docs_smoke` and `wasm_smoke` ok;
imported bindings 29/29 and rebind OK; all checks also pass with a failing
`ruby` PATH shim.

Release: tag `v0.38.0`; artifact `dist/mtc-0.38.0-linux-x86_64.tar.gz`
(13,526,396 bytes, sha256
`e742a1380ec18b9060b3f7d747eecad77dea39febca24b82e80a2f4c118c1e18`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,363,864 bytes,
sha256 `a5f7de19081a7f36a9ade67ea3da2ca0146ffef62258eb00181b1c0a5ea0b9ac`);
deterministic packaging checksum matched; clean-path release smoke and clean
container smokes (Ubuntu 24.04, Arch Linux) green; installed locally as
`mtc 0.38.0`.

## 0.37.0 (released) — thread-local scratch allocator and temp-string-escape lint

Adds the reviewed scratch-allocator plan from the temporary-string review; the
full implementation and verification record is in *Session 339* below.

- **Runtime/std:** added `std.mem.scratch` and the block-growing thread-local
  scratch runtime shared by `str + str` and direct statement-scoped `f"..."`
  temporaries; state is defined once per program (root unit, shared runtime
  object, or static single-file definitions).  `str + str` no longer has the
  256 KiB abort; scratch grows in blocks and resets via explicit marks.
- **Compiler:** direct statement `f"..."` temporaries use
  `mt_format_str_make_scratch` without heap release; root `let`, assignment,
  and returning f-strings remain heap-owned with existing escape behavior.
- **Lint:** added `temp-string-escape` for escaping dynamic f-string and
  concatenation views plus loop-placement hints, with binding/alias tracking,
  inline-argument and `.len` allowances, and module initializer coverage.
- **Tests/docs:** added scratch tests, updated string/lowering/linter tests,
  split-build shared-runtime assertions, language docs/manual/README/site/
  catalog, goldens, and the reviewed refactor baseline.

Verification: dev build, bootstrap fixed point, compiler suite 27/0,
`test/mt` 220/0, `split_build --quick`, cross-module scratch probe in all
build modes, golden CLI 272/272 (20 version-bearing rows re-recorded),
diag/lint/format differ=0, `format_lint` clean, `strict_c`, and strict
refactor guard.

Release: tag `v0.37.0`; artifact `dist/mtc-0.37.0-linux-x86_64.tar.gz`
(13,520,868 bytes, sha256
`455dc405cd32cdc5611d9a86ceb027661947a0f97596b485a977850d5fd287a4`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,363,864 bytes,
sha256 `c2c9833b3b134735bb4ffac2f4e08b214db0e25fb4c9e5b7c63fdc1597cfa686`);
deterministic packaging checksum matched; clean-path release smoke and clean
container smokes (Ubuntu 24.04, Arch Linux) green; installed locally as
`mtc 0.37.0`.

## 0.36.0 (released) — remove `std.engine` from `std`

The 2026-12-16..17 engine period (`07c71b53..6f09b6d8`, plus the uncommitted
sessions 330–336) was removed from `std`; the engine is a domain-specific
framework that had grown inside `std`, so it is removed rather than re-homed,
and the pre-period `std` APIs are restored.  The full manifest and rationale
are in *Session 337* below.

- Deleted 23 engine modules (`std/engine.mt` + `std/engine/**`), 18 engine
  tests, the audio fixtures, 13 engine examples, `docs/engine.md`, and the
  engine-only `std.shadercross` wrapper/binding/toolchain/vendored plumbing.
- Restored `std.audio` (keeping only the `Mixer.play` priority-stealing guard),
  `std.input`, `std.string`, `std.asset_pack`, `std.image`, and
  `std.linear_algebra` to their pre-engine APIs and tests; removed the
  engine-only raw-deflate gzip/zlib helpers.  Kept the retained-code fixes
  (cross-module default-enum lowering, `stb_vorbis` split-build guard,
  `cgltf` implementation flag) and all unrelated 0.35.0–0.35.3 work.  The
  engine and shadercross remain in the 0.35.3 release history.

Verification: bootstrap fixed point (including refreshed seed); compiler suite
27/0; `test/mt` 219/0; examples 320/0; `golden_cli` 272/272 (20 version-bearing
cases plus the removal cases from Session 337); `golden_diag` files=504
changed=24 unrecorded=10 differ=0; `golden_lint` files=652 changed=79
unrecorded=14 differ=0; `golden_format` modes=3 files=871 changed=89
unrecorded=38 differ=0; `format_lint` clean (915 files); `strict_c` clean;
`strict_types` 0 warnings; conformance 83/83; LSP conformance 39/39; imported
bindings 29/29; refactor guard strict ratchet; split_build full; watch_smoke
soak 100; docs smoke; box2d/sdcpp/gen_editor/tetris/packed_assets/hot_reload/
audio_bank/assets_cook/ecs_audio_assets smokes green.  `async_smoke`:
`async_stress_test.mt` passes; `async_network_lobby.mt` fails on this host
because nftables drops its UDP broadcast (pre-existing, untouched network
code).

Release: tag `v0.36.0`; artifact `dist/mtc-0.36.0-linux-x86_64.tar.gz`
(13,492,175 bytes, sha256
`e906ec71729ec08535763b5f2cdaf85b8a4e0b664c3216564ebb8edcbcde65cb`);
seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,310,376 bytes, sha256
`683de6b02fb3e39cdfb72962ef24ed7c962cec03370771501768a37a4cc30a58`);
deterministic packaging checksum matched; clean-path release smoke and clean
container smokes (Ubuntu 24.04, Arch Linux) green; installed locally as
`mtc 0.36.0`.

## 0.33.0 (released) — remove the 2D framework from `std`

The 2026-12-06..10 2D framework work was removed from `std`; the four games,
their gates/tests and the two design documents are gone, and the pre-period
`std` modules/tests are restored.  The full manifest and rationale are in
*Session 283* below.

- Deleted 31 framework modules, the four game projects, 29 tests, four gates,
  the `[build.atlas]` cook, and `docs/game-framework.md` /
  `docs/game-api-parity.md`.
- Restored `ecs`/`component_table`/`input`/`tween`/`graph`/`raylib/audio`/
  `raylib/debug_console` to the pre-period API and restored
  `goap`/`htn`/`behavior_tree` with their tests and catalog entries.  The
  compiler fixes, `ComponentTable.release` and `input.any_down` are kept; the
  framework remains available in git history at `v0.28.0`.  `projects/tetris`
  is the retained demo.

Verification: bootstrap fixed point; dev 25/0; `test/mt` 199/0; `strict_c`
clean; conformance 83/83; strict-types 0; examples 319/0; `golden_cli` 265/265
(19 version rows plus the two `std-list` rows); `golden_diag` 528 files,
`golden_lint` 731, `golden_format` 961 x 3, all 0 differ; `format_lint` 878
files clean; tetris/packed_assets/hot_reload/audio_bank/assets_cook/
ecs_audio_assets/box2d smokes green; release_smoke and container smoke ok.

Release: tag `v0.33.0`; artifact `dist/mtc-0.33.0-linux-x86_64.tar.gz`
(4,288,527 B, sha256
`7592a6fa10978aa6d894bf828f16b173f8133858d020a605d8be916fe3de689d`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (7,986,384 B, sha256
`08bc56bf81b99808dfd829aa9a9cf50433cdd2c18b933d1f067c39cdc7d7dad2`).

## 0.32.1 (released) — post-release review fixes

> **Post-release (session 283):** the 2D framework modules and games named in
> the release history below were removed from the tree after 0.32.1.  The
> 0.32.1 artifact and seed still contain them; this section records that
> release, not the current tree.

A read-only quality pass over `projects/mtc` found three defects; this patch
ships them.

- **`std list` shows every hand-written module.** The text listing only
  iterated `std_catalog.CATEGORY_ORDER`, so the 43 modules with no catalog
  category (`app`, `ecs`, `entity`, `collide`, `physics2d`, `screen`, `replay`,
  `render.*`, `world.*`, `motion.*`, `text.locale`, and hand-written policy
  modules such as `box2d.camera`) were invisible while `std list --json`
  listed all 159. An `Other:` group now follows the ordered categories, and the
  row printer is shared by both loops; README:922's "every hand-written
  module" contract holds. The `golden_cli` `std-list` row was re-recorded.
- **Dead export removed.** `main/check_report.append_program` (a wrapper over
  `append_program_seen`) was the guard's only unused export; deleted.
- **Fix-engine header corrected.** It listed `redundant-ignored-match-binding`
  twice and omitted `prefer-var-else` and `redundant-unsafe`; it now matches
  `fixable_codes()` (12 rules).
- **Baseline reconciled.** The 0.32.0 release had bumped `total_code` without
  refreshing the per-file rows (the map summed to 156,956). The full refresh
  records `total_code` 157,446 and unused exports 0.

Verification: bootstrap fixed point (`stage2.c == stage3.c`, both the
source-built tree and the refreshed seed); dev suite 25/0; `test/mt` 225/0;
`strict_c` clean; `split_build` full ok; conformance 83/83; strict-types
census 0; `golden_cli` 265/265 after re-recording 19 version-only rows;
`golden_diag` 530 files (changed 22, unrecorded 4, differ 0); `golden_lint`
669 files (changed 83, unrecorded 7, differ 0); `golden_format` 913 files x 3
modes (changed 87, unrecorded 19, differ 0); `format_lint` 917 files clean;
examples 319/0; bindings 30/30; docs, wasm, watch and the game/asset smokes
green. `async_smoke` fails only on this host's missing UDP
broadcast-to-self (the session-279 environmental case), after
`async_stress_test` 31/31; the remaining ten example smokes pass when run
explicitly.

Release: tag `v0.32.1`; artifact `dist/mtc-0.32.1-linux-x86_64.tar.gz`
(4,443,917 B, sha256
`fd4b0f6cd749e3cf398139e7340c48f6ae05e6ac729c7b526892a44e338a1435`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (7,991,576 B, sha256
`efc0c3d63d88665a8e7ad0122add064e6515406514f93610f48d7d67d352408f`).

## 0.32.0 (released) — performance, native bindings, and model I/O

This release rolls up the 0.31.2 performance work below and the four
capabilities delivered in sessions 278–281:

- **User raw modules with C types.** The 22 `std.c.` guards key on
  `ModuleKind.module_raw`; a user package's `= c"..."` structs, unions, and
  opaques compile to the correct C.  (Session 278)
- **Honest `compiler_flag`.** `-I`/`-D` reach every compile unit;
  `-L`/`-l`/`-Wl,` reach the final link; split-object keys include them.
  (Session 278)
- **Vendored stable-diffusion.cpp.** Pinned source plus a selective `ggml`
  submodule, a CMake CUDA/CPU prepare, the raw `std.c.stable_diffusion`
  binding, the generated `std/stable_diffusion.mt` wrapper, and the
  `sdcpp_smoke` gate.  (Sessions 279, 281)
- **Model I/O.** `fs.read_range`/`fs.read_prefix` and
  `std.ml.safetensors`, validated on the three real checkpoints.  (Session 280)

Research measurements and the ordered plan live in `docs/perf-research.md`;
the operator guide is `docs/performance.md`.

- **Split builds compile header-implementation bindings once.** The shared
  `mtc.h` includes the binding headers, so `-DRAYGUI_IMPLEMENTATION` and the GL
  registry helper define reached every unit and defined every helper in every
  object; a raygui app failed at link with hundreds of `multiple definition`
  rows.  Include paths and configuration defines stay on all units; the
  `*_IMPLEMENTATION` subset goes to the always-present data unit only, and the
  data unit's object-cache key carries that subset so stale objects cannot be
  reused.  The showcase smoke split-builds the raygui showcase and runs a short
  frame set with the split binary.
- **`mtc test --jobs N` runs files in parallel.**  Contiguous file shards run
  in isolated worker processes (`--worker-manifest`, internal); the parent owns
  discovery, output order, the human summary and the single TAP/JUnit document.
  Filters, compile-fail fixtures, death tests, timeouts, the memory cap and
  failure aggregation are unchanged.  Self suite 128 s -> 36 s and `test/mt`
  24.8 s -> 10.8 s at `--jobs 4` on the 16-core host; three golden CLI cases
  pin serial-vs-parallel byte equality in human, TAP and JUnit form.
- **`mtc test --help`** now describes `--jobs` instead of claiming the flag is
  ignored.
- **Bootstrap builds three times, not six.**  The old `stage2-self` build was
  the same command as stage3, and the two extra `--keep-c` rebuilds existed only
  to emit C a second time; stage2/stage3 now emit their C during the build.
  The self suite runs with `--jobs` (default CPU/4).  `--split --jobs` builds
  the release/dev driver without the fixed-point check (the proof stays
  single-TU); `tools/release.sh` uses it, and two cold split release builds were
  byte-identical.  Full bootstrap measured **130.9 s** (was six builds plus a
  serial suite).
- **Sweeps fan out.**  `tools/format_lint.sh` runs a 16-chunk work queue over
  four compiler processes (283.6 s -> 116.2 s on 927 files) and the
  strict-types census shards each target (`--jobs 4`, 220.2 s -> 89.6 s);
  diagnostics and exit codes are unchanged, and the census output is
  byte-identical to the serial run.
- **Vendored preparation is serialized.**  `test/mt --jobs 4` exposed a real
  race: two workers configured the same `tmp/vendored-box2d` CMake tree, and
  the losing build left `libbox2d.a` with undefined symbols.  A cross-process
  `mkdir` lock around `prepare_vendored_libraries` fixes it for parallel test
  workers and for two concurrent `mtc build` processes (the repro with the
  pre-lock binary fails two box2d tests; the locked binary passes 222/0).
- **CI** passes `--jobs 4` to `test/mt`, the census and the split gate.  On the
  PR runner, bootstrap dropped from 6m37 to **1m52s**, in-language tests to
  **34s**, the strict census to **1m37s**, and the release job to **3m29**.

Release: tag `v0.32.0`; artifact `dist/mtc-0.32.0-linux-x86_64.tar.gz`
(4,442,227 B, sha256
`f51c2be4c380120650e6fa3ef749132b12c5a193e648c95f200d92fac7e8d173`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (7,991,512 B, sha256
`14d06acc4c1eb7fface6c318d47b9c2498652d53d54b2187a478e94f54b3ec5b`).

## 0.31.1 (released)

Split builds compile one translation unit per module; the object loop was
serial and every `.key` stored the full base material (compiler identity plus
the generated header).  On `projects/mtc` that put 376 MB of keys beside
136 MB of objects, so only 155 of 227 units fit the 512 MB cap and a second
identical build recompiled everything.

- **Bounded parallel compile.** `process.capture_batch` runs commands in one
  libuv loop with up to `--jobs N` in flight (default: CPU count, capped at 8),
  refilling on each exit.  Results are in input order, so the first failure is
  reported in object order and linking keeps the object order.  No threads and
  no fork outside libuv's spawn.
- **Compact keys.** A split build writes one base blob under
  `objects/bases/<fnv>` and each unit's `.key` stores only the v2 object hash,
  the base name, and the generated C source.  A missing base disables the
  object cache for that build; the newest eight bases are kept.
- **Hard links.** Cached objects are linked into the split work tree (copy
  fallback across filesystems), and the work tree now lives under the cache
  root so the link path is same-filesystem.  `--keep-c` keeps its copy
  fallback when the target is elsewhere.
- **`mtc test --jobs` help** now says the flag is accepted but files still run
  sequentially.

Measured on the 16-core host with the release-profile compiler and
`projects/mtc` (227 units): cold split **1m50 -> 21.9s** (520% CPU); warm split
with 227/227 reused **36s (2 GB cap experiment) -> 8.6s**; object cache 231 MB
(20 MB keys, 209 MB objects, 2.4 MB base).  The debug-profile compiler measures
34.0s cold and 20.0s warm.  `tools/split_build.rb --quick` covers single/split
parity and the `[0,3]`/`[3,0]`/`[2,1]` cache rows; the full gate split-builds
the compiler and runs both suites.

Verification: bootstrap fixed point; self-host 24/0; `test/mt` 222/0;
`strict_types` 0; conformance 83/83; `golden_cli` 261/261 (43 help rows
re-recorded), `golden_diag`/`golden_lint`/`golden_format` 0 differ;
`format_lint` 927 files clean; refactor baseline refreshed for the reviewed
growth.  Independent verification confirmed the same commit: debug 36.7s
cold / 20.2s warm, release 29.8-31.2s cold / 7.3s warm, byte-identical
cold/warm binaries, 227/227 reused, and 231 MB debug cache.  The merge-commit
CI run passed all five jobs.

Release: tag `v0.31.1`; artifact `dist/mtc-0.31.1-linux-x86_64.tar.gz`
(4,134,277 B, sha256
`6892fe4eec6299b6dd3bc2a5daebd7921ff7a282a832d7a115be9ed1859bfd8f`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (6,473,208 B, sha256
`71da4d70d6a3ecc535da9daae76718a5a26e720f4065c1650407f5a6b675672c`).

## 0.31.0 (released)

Read-only sized views and the const-borrow closeout.

- **`const_span[T]` is the canonical read-only many-element view.** A `const`
  array's `as_span()` and range slices yield `const_span[T]`; a writable
  `span[T]` widens to it and the reverse conversion is rejected. `array[T, N]`
  and the span kinds carry through calls, returns, locals, and `for`. `.data` is
  `const_ptr[T]`, `get` returns `const_ptr[T]?`, and indexing, slicing, and
  iteration are read-only. C layout is a distinct
  `mt_const_span_T { const T* data; uintptr_t len; }`; checked-index and slice
  helpers are const. The canonical-surface list and all type tables were
  updated.
- **The 0.30.0 const rejection became the positive read-only rules.**
  `const X.as_span()` and `const X[a..b]` produce `const_span`; storing one in a
  `span`, writing through it, editable methods, `ref_of`/`ptr_of`, `ref`/`span`
  parameters, and `get(const_ptr)` are rejected with specific diagnostics.
  `str.as_byte_span` now returns `const_span[ubyte]`, closing the safe-code
  mutable view over `.rodata`.
- **Directional FFI closeout.** `out`/`inout` call sites require a mutable
  addressable lvalue (including `read(ref)` dereferences) and reject `const`
  storage and `const_span` views. This closes the `&CONST` SIGSEGV path left by
  0.30.0.
- **Single-evaluation span→const_span conversion.** Non-name operands are bound
  in a statement-expression temp before `.data`/`.len` are read, so a call is
  evaluated once. This also fixed the compiler's own
  `append_span(lower_block(...))` double-lowering and the format-counter
  regression it exposed.
- **Async CPS robustness.** Await and resume-state counters are saved/restored
  across nested async lowerings, and the dispatch switch routes only states
  whose `state_N` label is actually present. A speculative lowering can no
  longer emit a dispatch case without a matching label.
- **Std migration.** Read-only APIs now take `const_span`: `fs.write_bytes`,
  crypto `sha256`/`hmac_sha256`, base64 `encode`, pcre2 `compile_bytes`/
  `match_bytes`, binary `Writer`, `Vec.append_span`, `Bytes.copy`, net/tcp/tls
  write/send, and HTTP file responses. The forced copies in
  `std/net/lobby.mt` and the JPEG test are gone. The pcre2 binding policy and
  generated module use `const_span`.
- **Tooling and docs.** Parser, sema, lowering, codegen, LSP
  completion/hover/tokens, the VS Code grammar, the language manual/design/
  README/audit, and the canonical `const_ptr`/`span` tables include
  `const_span`.
- **`let` remains binding-immutable.** A `let` blocks reassignment but does not
  make its stack storage read-only; the manual says so explicitly. Treating
  `let` as read-only storage is a separate ecosystem-wide decision.
- **Known follow-up.** Calls through `fn`/`proc` values still bypass argument
  coercion/checking; a `const` array passed to a `fn(span[T])` value is caught
  by the C compiler rather than sema. This check/lower gap is pre-existing and
  should be closed separately.

Verification: bootstrap fixed point (`stage2.c == stage3.c`) and the release
fixed point (`final_rel2.c == final_rel3.c`); self-host suite 24/0; `test/mt`
222 files / 0 failed; `strict_types` 0; conformance 83/83; examples 318/0;
bindings 29/29; LSP conformance 39/39; `golden_cli` re-recorded (19
version-only rows) and replayed 261/261; `golden_diag` 532 files (20 changed,
0 differ); `golden_lint` 684 files (68 changed, 3 unrecorded, 0 differ);
format oracle 929 files × 3 modes (71 changed, 10 unrecorded, 0 differ);
`format_lint` 926 files clean; `strict_c` clean; `split_build` full ok;
valgrind LSP/soak/Neovim smoke ok. Refactor baseline refreshed for the
reviewed growth (156,023 code lines, 44 functions ≥ 200 lines, 8,716
duplicated lines).

Release: tag `v0.31.0`; artifact `dist/mtc-0.31.0-linux-x86_64.tar.gz`
(4,122,448 B, sha256
`b8874e804868e1b8bb7ac77dc94dab4f3afc449a701f5fee1d48461d60dae368`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (6,459,096 B, sha256
`8b1d2b890a0021d039e2237af653b1b855ae29a7e0ceb5db136edc441eb8ce1d`).

## 0.30.3 (released)

Diagnostic-precision release.

- **The reflection exemption is per binding.** The unresolved-qualifier check
  now skips only the innermost loop binding that is a reflection
  meta-variable (`field.type`); an ordinary typo in the same `inline for`
  body reports `unknown module <alias> in type <name>` again.
- **One error per operand module.** `mtc check <dir>` keeps one bool per
  operand and suppresses a module error already printed by an earlier root.
  JSON mode also stops using per-file heap regions for the report, fixing the
  `check <dir> --format json` crash on a three-file package with a diagnostic.
- **Const span diagnostics point at the alternatives.** `const X.as_span()`
  and range slicing say to iterate with `for` or keep a runtime view in `var`
  storage.  A read-only span type remains an open design question; the
  language-design document records the tradeoff.

Regressions: `test/mt/diagnostics/reflection_typo.mt` and the
`check-multi-dedup` / `check-multi-dedup-json` golden CLI cases.

Verification: bootstrap fixed point; `strict_c` clean; `test/mt` 212/0;
`strict_types` 0; conformance 83/83; `golden_cli` 261/261; `golden_diag` 548
files (4 changed, 0 differ); `golden_lint` 712 files (40 changed, 3 unrecorded,
0 differ); examples 318/0; valgrind LSP 0 errors; Neovim and watch smoke.
Refactor baseline refreshed.

Release: tag `v0.30.3`; artifact `dist/mtc-0.30.3-linux-x86_64.tar.gz`
(4,113,155 B, sha256
`44c05b3d7f1ea7e2e3631e75c7cc16114be8a1aa2db1cd2e6cd0df28bdd259e9`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (6,441,896 B, sha256
`e82e710753a7575b5d1462f8172caa8b584c99e59c02be953bdc3bada7fa6f80`).

## 0.30.2 (released)

Checker honesty for dotted type annotations.

- **Unresolved module qualifiers are errors.** A type name whose first
  component is not an import alias (`Option[string.String]` without
  `import std.string as string`) passed `check` and lowered to `error`; only
  the C compiler caught `Option_error`.  `resolve_named` now reports
  `unknown module <alias> in type <name>` when the alias map has no entry.
  The alias map is collected from the module's imports before analysis, so an
  absent alias is a typo rather than a load-order artefact.  Nested
  `Parent.Nested` types resolve from their registered dotted name before this
  arm, and reflection meta-variables (`field.type` inside `inline for field in
  fields_of(T)`) stay exempt through the loop's reflection depth.
- **The fixed-array `.len` advice matches const storage.**  The diagnostic
  now says to use `N` directly, or `as_span().len` on mutable storage; a
  `const` array cannot form a span.

Regressions: `test/mt/diagnostics/unresolved_annotation_type.mt` covers
return, parameter and field annotations; `test/mt/reflection_type_position_test.mt`
pins the reflection exemption.

Verification: bootstrap fixed point; `strict_c` clean; `test/mt` 211/0;
`strict_types` 0; conformance 83/83; `golden_cli` 259/259; `golden_diag` 548
files (4 changed, 0 differ); `golden_lint` 712 files (40 changed, 3 unrecorded,
0 differ); examples 318/0; valgrind LSP 0 errors; Neovim smoke.  Refactor
baseline refreshed for the reviewed growth.

Release: tag `v0.30.2`; artifact `dist/mtc-0.30.2-linux-x86_64.tar.gz`
(4,111,297 B, sha256
`4fcfdf01308cb2e1c4609a05bb3a81c5f00c33ec9771373c662e1b2a817bd561`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (6,437,384 B, sha256
`9077d98ab2607774871fd1a9da6c6b88cb1e28305e4447bdd09d957db3904704`).

## 0.30.1 (released)

Checker-honesty work from the Pearl dogfooding review, phases 2–5.

### Phase 2 — tuple truth

The frozen semantics: labels are part of tuple type identity, positional
tuples use implicit `_0…_N`, and named and positional tuples are not mutually
assignable.  There is no structural tuple ABI; the existing C naming and
struct emission are unchanged.

- **Named tuple types parse.** `(x = T, y = U)` is accepted in every type
  position; `ast.TypeRef.tuple_field_names` carries the labels through both
  resolvers (`semantic/analyzer.mt`, `lowering/type_resolution.mt`) into
  `types.tuple_type`.  `type_equals` compares effective labels before element
  types, so `(_0: int, _1: int)` equals `(int, int)` but `(x: int, y: int)`
  does not.  A type names every field or none; partial and duplicate labels
  are parse errors.
- **Tuple identity is an explicit rejection.** `definitely_incompatible` and
  `definitely_different` treat tuple/non-tuple, arity and label mismatches as
  provable mismatches instead of permissive-fallback admissions.  Unresolved
  (`ty_error`, type-variable) components stay permissive for the generic body
  re-checked at specialization.  This closes the named-tuple parameter, local,
  struct-field, array-element, `Option[...]`, reassignment, return, and
  generic-call cases from the review table.
- **Generic tuple plumbing.** `unify` and `substitute_type` handle tuples, and
  generic calls now infer their type arguments before checking substituted
  parameter types.  `(x = T, y = U)` parameters and returns specialize and
  lower correctly.
- **Tuple member access is strict.** `.x` reads only a named field, `._0` only
  a positional field.  An unknown field is reported as
  `unknown tuple field (x: int, y: int).z; valid fields: x, y`; the silent
  `ty_error` is gone.  Named and partially named tuple literals are rejected
  with duplicate/partial-field diagnostics.
- **Tuple comparison is rejected.** `==`, `!=` and the ordering operators have
  no tuple form and now report `tuples cannot be compared with '…'` instead of
  reaching C.
- **Parenthesized literals stopped at unsupported boundaries.** The
  `(a, b, c)` array literal still materializes in a declared-type local and an
  aggregate field initializer, which the lowering supports.  Call arguments,
  returns, plain assignment, and tuple-valued variables assigned to arrays are
  now check errors.  Range assignment `values[a..b] = (…)` remains
  element-wise and is checked per element.  The `span` declaration form was
  removed too: it passed `check` but the lowering never materialized it, so it
  failed in C.
- **Regression fixtures.** One compile-fail fixture per mechanism under
  `test/mt/diagnostics` (22 new), plus `test/mt/tuple_named_test.mt` covering
  named tuple locals, returns, aliases, arrays, struct fields, generic
  parameters and generic returns.

### Phase 3 — strict-C gate

The 21 default-warning self-build census is clean:

- **Editable methods through `read(const_ptr[T])` are rejected.**  The checker
  recognizes a receiver rooted at a `read` of a `const_ptr` (through member and
  index chains) and reports `cannot call editable method … through a const_ptr
  read; cast to ptr[T] in unsafe code to take ownership`.  The 14 teardown
  sites in the loader/LSP now make that ownership assertion explicit with
  `ptr[string.String]` casts.  The checker fix alone removes the class; the
  casts keep the cleanup code working.
- **FFI `const char*` returns.**  The C branches of `mt_string_memchr`,
  `strchr`, `strrchr` and `strstr` cast away `const` explicitly, matching the
  existing C++ `const_cast` branches.
- **OpenSSL 4 deprecation.**  `SSL_set1_dnsname` is used on OpenSSL 4.0+ with
  `SSL_set1_host` as the older-version fallback.
- **Large unsigned literal.**  `expr_unsigned_integer_literal` now renders with
  a `ULL` suffix, so a value above `LONG_MAX` is an unsigned constant in C
  instead of an unsuffixed decimal that C warns about.
- **Scalar braces.**  Zero initializers for pointer-like generics render `0`,
  not `{ 0 }`; `ty_function` renders `NULL`.
- **`strict_c` gate.**  `tools/gates.sh` runs the compiler self-build through
  `cc -Werror` (the compiler + std + generated bindings corpus).  It is wired
  into the analyzer, codegen, loader, LSP, CLI, compiler-core and std areas.

### Phase 4 — literal coercion and enumerate-for

This supersedes the Phase 2 boundary stop: the parenthesized literal is again
accepted wherever its expected type is an array or span, and the lowering now
materializes it there.

- **One expected-type channel.** `LoweringContext.expected_type` carries the
  host's `lower_expression(..., expected_type:)` context; `lower_expr_expected`
  saves and restores it. It is set at declared-type locals, assignments,
  returns, aggregate and variant fields, module const/var initializers, and
  every call-argument path (free functions, methods, static methods,
  monomorphized methods, proc/fn values). Specializations and function bodies
  reset it at entry so a caller's context cannot leak.
- **Array literals.** A parenthesized list under an `array[T, N]` expectation
  lowers to an `expr_array_literal` with each element typed against `T`.  The
  existing C emitters then use the initializer form, the array-return
  temp+`memcpy`, the assignment temp+`memcpy`, or the aggregate initializer.
  Call arguments decay to the parameter pointer.  Element count still must
  match `N`; `array[array[...]]` literals remain unsupported because the C
  initializer cannot copy a nested array value.
- **Generic collection inference.**  A numeric type argument resolves as a
  compile-time integer, so an explicit `array[T, N]` specialization binds N
  instead of specializing the length to 0.  Inferred generic calls infer the
  collection shape from a parenthesized literal (`array[first, count]` or
  `span[first]`), so `total((1, 2, 3))` monomorphizes and agrees with `check`.
- **Span literals.** A list under a `span[T]` expectation lowers to a
  block-scoped backing array literal plus a span view over it.  The view
  follows the same lifetime rule as `array.as_span()`: it borrows storage in
  the enclosing block, so returning it has the same escape caveat as any
  borrowed local.  Module `const`/`var` span initializers lower in const-eval
  with a file-scope compound literal.
- **Enumerate-for.** `for index, value in collection` is recognized when there
  is exactly one array/span iterable and two bindings.  The index binds as
  `ptr_uint` and is the generated loop induction variable; the value binding
  has the single-form type and behavior.  Lockstep (`for a, b in xs, ys`) and
  the one-iterable-per-binding arity rule are unchanged; a two-binding custom
  iterator or range still reports the arity error.  Async CPS registers the
  index as a frame field.
- **Docs and tests.** Manual §4.3 documents the enumerate form and index type;
  §6.2 already records the tuple rules.  The five Phase 1/2 compile-fail
  fixtures whose programs are now valid were removed, replaced by
  `test/mt/array_literal_test.mt` and `test/mt/for_enumerate_test.mt`.

### Phase 5 — standard-library and documentation polish

- **Hex colors.**  `Color.from_hex(0xRRGGBB)` and
  `Color.from_hex_rgba(0xRRGGBBAA)` join `from_rgba`/`from_hsl`/`from_hsv`;
  the module header's hex-parsing claim is now true.  Covered in
  `test/mt/color_test.mt`.
- **Input helper.**  `InputSnapshot.any_down(keys: span[int])` answers long
  `KEY_A or KEY_LEFT` conditions from the deterministic snapshot, with the
  parenthesized span literal as the normal call shape.  Covered in
  `test/mt/input_state_test.mt`.
- **Manual corrections.**  §4.6a documents parenthesized array/span literal
  coercion and its lifetime/exact-count rules; §5.1 shows the parenthesized
  multi-line `if` form; §5.2 points call syntax at §3.7 for named arguments
  and defaults.  §4.3 (enumerate) and §6.2 (tuple identity) were updated by the
  earlier phases.
- **Deferred:** `span[T].sort_by`/`SmallVec` is not added.  Extending methods on
  builtin `span[T]` are not resolved across modules (the analyzer's generic
  receiver path does not consult imported extending blocks), so a correct
  `span.sort_by` needs that compiler work first.  The review's other P4 items
  (`from_hex`, `any_down`) are complete.

Verification: bootstrap fixed point (`stage2.c == stage3.c`) and the
in-language suite 24/0; `test/mt` 209 files / 0 failed (188 pre-review files +
18 new fixtures + 3 positive test files); examples 318/0; strict-types census 0;
conformance 83/83; LSP conformance 39/39; `strict_c` clean (default self-build
warnings 21→0); bindings 29/29; `golden_cli` 259/259; `golden_diag` 547 files
(5 changed, 0 differ); `golden_lint` 711 files (41 changed, 3 unrecorded, 0
differ); `format_lint` 925 files clean; refactor baseline refreshed for the
reviewed structural growth (total code 155,567 lines, +684 since 0.30.0;
8,709 duplicated lines reviewed with the new coercion paths).

Release: tag `v0.30.1`; artifact `dist/mtc-0.30.1-linux-x86_64.tar.gz`
(4,109,917 B, sha256
`72868351a2bf15ac0737a448326f293b94e76c0abbbd6e67b28c089255ea35ef`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (6,437,240 B, sha256
`7e9e4ce1404bda363033e0ac548dcf628ae799779c21f3aa86dc95e942d456cd`).

Remaining review phases: none.  Optional std follow-ups: resolve extending
methods on builtin generic receivers, then add `span[T].sort_by` or a
`SmallVec`; do not add a second sprite draw list.

## 0.30.0 (released)

Checker-honesty work from the Pearl dogfooding review (2026-12-12), phase 1.
The review documents live outside the repository at
`~/Documents/mt-lang-review-2026-12-12.md` and
`~/Documents/mt-lang-review-verdict-2026-12-12.md`; the verdict is the
authoritative correction set.

- **Const storage is not mutably borrowable.** `Analysis.const_names` records
  every module constant, including non-foldable aggregates; importers record
  `alias.NAME` from `ModuleBinding.const_names`.  The checker resolves the root
  of an lvalue or borrow through member and index paths (a local binding shadows
  a same-named constant) and rejects assignment, `as_span`, range slicing,
  `ref`/`span` parameter borrows, `get`, `ptr_of`/`ref_of`, and `editable`
  method receivers.  This closes the safe-code SIGSEGV paths: direct writes,
  span laundering, range slices, and implicit `ref` borrows all reached
  `.rodata`; `const_ptr_of` remains the read-only escape hatch.
- **`for` arity.** One iterable per binding, in both directions.  `for a in xs,
  ys` used to silently ignore `ys`, and the enumerate shape passed `check` then
  aborted in lowering.
- **Const-correct checked indexing.** `ir.Expr.expr_checked_index` carries
  `read_only`; the analyzer records const-root index sites and the C backend
  emits a `const T *` helper (`…_const`) for them.  Plain array parameters are
  emitted `const` because the language already treats them as immutable.
- **Span forward declarations** are `struct mt_span_X;` instead of an empty
  `typedef struct mt_span_X;` (93 warnings per self-build).
- **Agent documentation retrieval.** `mtc docs --list/--print/--all` prints the
  shipped manual as Markdown without starting HTTP; `mtc docs --list --json`
  exposes stable topic slugs and byte sizes.  `mtc std doc MODULE [SYMBOL]`
  prints declaration signatures plus `##` doc comments (no bodies), and
  `mtc examples list/show` slices the compilable `language_baseline.mt` by
  section id or slug.  `extract_declarations` now attaches doc comments
  correctly (the `#` skip branch no longer shadows `##`) and breaks attachment
  on a blank line.
- **Agent documentation search.** `mtc docs --search QUERY [--json]` scans the
  manual line by line, attributes each hit to the deepest topic that contains
  it, and reports one snippet plus a hit count per topic.  `mtc std search
  QUERY [--json]` searches module names, descriptions, declaration names,
  signatures, and doc comments across the hand-written library; symbol matches
  win over prose matches within a module, capped at 20 modules and 8 matches
  per module.  Declarations now carry `start_line` for result anchors.
- **Machine-readable check diagnostics.** `mtc check --format json` collects
  semantic, lint, lowering, and I/O diagnostics into one `mtc.check.v1`
  document (`ok`, `files`, `summary`, `diagnostics`) with the same exit-code
  contract as the human renderer.  Human output is unchanged; invalid flags
  and usage errors stay on stderr.
- **Machine-readable help and an agent skill.** `mtc help --json` (and
  `mtc help COMMAND --json`) emits the `mtc.help.v1` command index with
  summaries and usage lines.  The command list and usage block now render from
  the same tables the JSON uses, so text help, completions, and JSON cannot
  drift.  `skills/milk-tea/SKILL.md` is the harness-facing retrieval and
  workflow guide for coding agents.

C-warning census after the change: the compiler self-build drops from ~138
warnings to 21.  The residual class is phase 3: 14 `String.release()` calls
through `read(const_ptr[String])` (the checker does not yet reject editable
methods on a `const_ptr` dereference) and 4 FFI `const char*` returns in
`std/c/string_bindgen.h`.

Verification: bootstrap fixed point (`stage2.c == stage3.c`) and the in-language
suite 24/0; `test/mt` 188 files / 0 failed (175 existing + 2 `for` fixtures + 10
const-storage fixtures + 1 positive test); examples 318/0; strict-types census
0; conformance 83/83; `golden_cli` 259/259; `golden_diag` 551 files (1 changed,
0 differ); `golden_lint` 735 files (17 changed, 0 differ); bindings 29/29;
`split_build` full ok; `format_lint` clean; refactor baseline refreshed for the
reviewed structural addition.

Release: tag `v0.30.0`; artifact `dist/mtc-0.30.0-linux-x86_64.tar.gz`
(4,090,505 B, sha256
`cd16e569bfd6ee2869ec961a0d20fec717ab1fa81e69eedd60ba73dbaab2346b`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (6,403,408 B, sha256
`849b0968b513ebdc286f5c495198cfc910d176a2ef723377c1361759055264b6`).

Remaining review phases: the strict-C gate (phase 3), uniform parenthesized
array/span literal coercion and enumerate-for as features (phase 4), and the
std/doc polish (phase 5).  Phase 2 (name-aware named tuples and the
`definitely_incompatible` shape rules) landed after this release; see
*0.30.1 (unreleased)*.

**Phase 3 starts from the residual warning census:** 21 warnings in the
compiler self-build — 14 `String.release()` calls through
`read(const_ptr[String])` (reject editable methods on a `const_ptr` dereference,
or expose a consuming map-iteration API), 4 FFI `const char*` returns in
`std/c/string_bindgen.h`, and 3 platform/source warnings (OpenSSL deprecation,
a large integer literal, a scalar-braces initializer).  Clean or classify them,
then gate `-Werror` on a representative C corpus.  Resolved in 0.30.1: the
census is 0 and `strict_c` gates it.

## 0.29.9 (released)

Formatting and lint hygiene release.  The repository now has a single
formatter/linter baseline instead of drifting files:

- **Format baseline.** The tidy formatter was applied to every tracked
  hand-written and generated Milk Tea source outside the position-sensitive
  diagnostics and conformance fixtures: 917 files in scope, 789 changed, and
  a second pass reports all 917 already formatted.  The generated bindings stay
  canonical because the generators already run tidy; `imported-bindings
  --all --check` verifies all 29 wrappers.
- **Lint baseline.** A repo-level `.mt-lint.yml` selects a high-signal
  correctness set (Ruff-like default), while style and ownership-flow rules are
  opt-in.  Safe auto-fixes plus manual cleanup removed the remaining default
  findings: `assets_cli` now releases its bytes, the dead `loaded_ok` branch and
  duplicate `sexpr` arms are gone, and the baseline callable-attribute target
  was corrected.  `LintOptions.respect_config` isolates the in-language
  linter/fix tests from the repository config.
- **Hygiene gate.** `tools/format_lint.sh` checks all 917 files and is exposed
  as `tools/gates.sh --areas hygiene --run`.

Verification: bootstrap fixed point; `test/mt` 175/0; `projects/mtc` 23/0;
examples 318/0; conformance 83/83; strict-types census 0; `golden_cli` 231/231,
`golden_diag` 552 files differ=0, `golden_lint` 752 files differ=0,
`golden_format` 1000 files x 3 modes differ=0; refactor guard strict ratchet
clean after the baseline refresh; `docs_smoke` passes; `format_lint` clean over
917 files.

Release: tag `v0.29.9`; artifact `dist/mtc-0.29.9-linux-x86_64.tar.gz`
(4,038,979 B, sha256
`c6f5a8d3ca2fa50d7c65090c7d3a2de2bace774015ff9b7e90afafff8e43dc58`); seed refreshed at
`vendor/bootstrap/linux-x86_64/mtc` (6,329,600 B, sha256
`0f0fd06c58ec3db708c380b03d63e1e03505281138b520dbc69bc96ef20a2f08`).

## 0.29.8 (released)

Veil browsing dogfooding release. One lowering defect is fixed:

- **Builtin methods through `ref`/`own` receivers.** `str_buffer` methods,
  `atomic` methods, `array.as_span`, `simd.with`, and struct `.with` matched
  only the concrete receiver type. Calls through a `ref[T]` parameter passed
  `mtc check` and then emitted undeclared `*_ref_*` helpers in C. The dispatch
  predicates now unwrap `ref`/`own`, and the lowerings dereference the receiver
  before using its value or address. Regressions cover all five families:
  `fmt_test.mt`, `atomic_test.mt`, `ref_array_test.mt`, `simd_test.mt`, and
  `with_alias_test.mt`.
- **Docs.** `std.path.extension` now states that it returns the leading dot;
  `std.str.slice` now states that both bounds must be UTF-8 boundaries.

Verification: bootstrap fixed point (`stage2.c == stage3.c`), `test/mt` 175
files / 0 failed, `projects/mtc` 23 files / 0 failed, examples 318/0,
conformance 83/83, strict-types census 0, `golden_cli` 231/231, `golden_diag`
546 files differ=0, `golden_lint` 730 files differ=0, `golden_format` 961 files
x 3 modes differ=0 (6 new files unrecorded), and the refactor guard strict
ratchet clean (baseline refreshed for the added dispatch/deref lines).

Release: tag `v0.29.8`; artifact `dist/mtc-0.29.8-linux-x86_64.tar.gz`
(**4,035,238 B**, sha256
`8f678609d8c730240f91d2b47362b2fbb52691b3c66743bf8ef37fb89ea94d1b`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,325,584 B**, sha256
`c253b24ded0fea726d5824f21c62a9b83e4b1e57fb129b69db03ee861893155e`).

## 0.29.7 (released)

Veil browsing dogfooding release. Two defects found while designing the folder
navigator are fixed:

- **Non-UTF-8 directory names.** `fs.list_entries` validated every name and
  failed the whole directory on the first name that was not valid UTF-8, so a
  single `0xFF` byte made a folder unreadable. `std.fs` now exposes
  `list_entries_lossy`, which skips such names and counts them in
  `Entries.skipped_non_utf8`; the strict `list_entries` keeps its existing
  contract for callers that need validation. Regression: `test/mt/fs_test.mt`
  creates a raw `bad_<0xFF>.png` through the C stdio binding and asserts that
  the lossy listing succeeds with one skip while the strict listing fails.
- **`ref[array]` direct indexing.** `values[0]` on a `ref[array[T, N]]` passed
  `mtc check` with only a strict-types warning, then emitted
  `memcpy(values[0], ...)` and failed in the C compiler. The semantic analyzer
  now reports `ref cannot be indexed directly; use read(ref)[index]` and
  returns the error type. The valid `read(values)[index]` spelling is pinned by
  `test/mt/ref_array_test.mt`; the diagnostic is pinned by
  `test/mt/diagnostics/ref_array_index.mt`.

Verification: bootstrap fixed point (`stage2.c == stage3.c`), self-host 23 files
/ 0 failed, `test/mt` 174 files / 0 failed, conformance 83/83, `golden_cli`
231/231 (re-recorded for the version strings), `golden_diag` differ=0,
`golden_lint` differ=0, `golden_format` differ=0, 318 examples compiled, strict
types census 0, and the refactor guard strict ratchet clean (baseline refreshed
for the three added diagnostic lines).

Release: tag `v0.29.7`; artifact `dist/mtc-0.29.7-linux-x86_64.tar.gz`
(**4,033,353 B**, sha256
`9d51873aa41a844149236c724d5ddb595e0ffc9bfb996341b74e74b62f08ec60`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,325,456 B**, sha256
`a3119c09eeb1b73292647166642bcfce8e21a3fbd5d6b9e4751f5e0cce0bc31e`).

## 0.29.6 (released)

Silent Contact M8 and Veil dogfooding release. Two defects are fixed:

- **Array-valued struct literal fields.** A struct literal field initialized
  from another array (`B(ys = a.xs)`) emitted the array expression, which
  decays to a pointer, into the first element of a C designated initializer;
  the build failed with `initialization of 'int' from 'int32_t *'`. The backend
  now classifies array-valued aggregate fields as post-initialization fills:
  `memcpy` after a local declaration, and a C statement expression in value
  position; array-returning calls keep the `__mt_out` convention. Nested
  aggregates use the same path.
- **Vendored raylib image formats.** The vendored raylib build defined only
  `PLATFORM_DESKTOP_GLFW` and `GRAPHICS_API_OPENGL_43`, so raylib's `config.h`
  kept the disabled-by-default decoders: JPEG, TGA, PSD, HDR, KTX, ASTC, PKM,
  and PVR. `std.raylib.load_image` therefore returned a 0x0 image for every
  JPEG; Veil showed NO PREVIEW for an ordinary photo folder. The vendored
  compile now defines `SUPPORT_FILEFORMAT_{TGA,JPG,PSD,HDR,KTX,ASTC,PKM,PVR}=1`,
  matching the image formats the binding exposes. Regression:
  `test/mt/raylib_image_test.mt` embeds a 16x16 JPEG, writes it to a temporary
  file, and asserts that `load_image` returns 16x16.

Regression coverage: `projects/mtc/test/c_backend_test.mt::
test_struct_array_field_copies_use_memcpy`,
`conformance/types/struct_array_field_copy.mt` (run case checks value
semantics after the source array is mutated), and
`test/mt/raylib_image_test.mt`.

Verification: bootstrap fixed point (`stage2.c == stage3.c`), self-host 23 files
/ 0 failed, `test/mt` 171 files / 0 failed, conformance 83/83, `golden_cli`
231/231 (re-recorded for the version strings), strict-types census 0, the
refactor guard strict ratchet clean (baseline refreshed with the array-field
change), and `release_smoke` passed.

Release: tag `v0.29.6`; artifact `dist/mtc-0.29.6-linux-x86_64.tar.gz`
(**4,033,047 B**, sha256
`c291553775a8a4c07b90a73318c03199a0ad595d2b3848708a7c3d27a0a720a9`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,325,400 B**, sha256
`d7147eb7476c9632e102f7200a29be7160a7d9794714b93dd3296cccaa4f3324`).

## 0.29.5 (released)

Veil dogfooding release.  Three defects found while building the privacy-first
image viewer are fixed:

- **`std.fs` on a release install.**  `std.c.fs` links libuv, but
  `prepare_vendored_libraries` never called `ensure_vendored_source` for
  `libuv-upstream`, so an installed compiler failed with `vendored libuv source
  not found` even though every other vendored library was fetched on demand.
  The libuv branch now matches the others.
- **`str_buffer[N]()` miscompile.**  The call parsed as an index access on a
  value named `str_buffer`, typed as `error`, and emitted `void status;` plus
  calls to undeclared helpers; `check` passed and only the C compiler failed.
  The parser now treats a builtin type constructor with an integer argument as a
  specialization, and the analyzer reports `builtin type str_buffer cannot be
  called` for non-callable builtin types (`str_buffer`, `ptr`, `own`, `ref`,
  `atomic`, `Option`, `Result`, `SoA`).  `Task`, `array`, `span`, and `simd`
  remain callable.
- **`String` format sinks without `std.fmt`.**  `String.append_format` /
  `assign_format` with a format string lower into `std_fmt_append_*` helpers.
  A program whose closure did not import `std.fmt` emitted calls to undeclared
  helpers, including in `mtc test`.  The loader now seeds `std.fmt` when a
  loaded source calls a sink method; reachability still prunes unused helpers.

Regression coverage: `test/mt/diagnostics/str_buffer_call.mt`,
`test/mt/format_sink_import_test.mt`, and parser and semantic tests for the
builtin-type call.  The sink-import test runs through the full loader and test
runner, so it covers both the missing-helper build and the `mtc test` path.

Verification: bootstrap fixed point, self-host 23/0, `test/mt` 170/0,
`golden_cli` 231/231 (re-recorded for the version strings), `golden_diag`
550 files changed=2 differ=0, `golden_lint` 740 files changed=12 differ=0,
`golden_format` 975 files × 3 modes changed=19 unrecorded=1 differ=0,
examples 318/0, conformance 82/82, strict-types 0, valgrind LSP 0 errors.
The refactor baseline was refreshed: it still carried the pre-0.29 tidy sizes.

Release: tag `v0.29.5`; artifact `dist/mtc-0.29.5-linux-x86_64.tar.gz`
(**4,029,793 B**, sha256
`0b1824b69b238d699ea7f6b587f13da86a767051f9a5ff0331e5acb37b5265e5`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,320,680 B**, sha256
`a207cae55b4af68f06c5f3342226ddfaea361544de365009d1d4de571355b178`).

## 0.29.4 (released)

`std.input` wheel release.  `InputSnapshot` gains a `wheel: vec2` event: it is
zeroed by `begin_frame`, filled by `std.app`'s `latch_input` from Raylib's
`GetMouseWheelMoveV`, and carried by the packed replay format alongside the rest
of the frame.  `set_wheel`/`wheel_delta` are the public API.  A 3D camera can
zoom without bypassing the latched input or making replays incomplete.
Session 283 removed the wheel with `std.app`/`std.replay` and the rest of
the framework footprint; this section is historical.

Regression coverage: the analog-state test in `test/mt/input_state_test.mt` and
the wheel round trip in `test/mt/replay_test.mt`.

Verification: bootstrap fixed point, self-host 23/0, `test/mt` 168/0,
`golden_cli` 231/231 (re-recorded for the version strings), `golden_diag`
550 files 0 differ, `golden_lint` 745 files 0 differ, `golden_format`
980 files × 3 modes 0 differ, examples 318/0.

Release: tag `v0.29.4`; artifact `dist/mtc-0.29.4-linux-x86_64.tar.gz`
(**4,026,113 B**, sha256
`69e138d46b796cb8944e7035f1fbf21d1fe33f8f0aee7eea869edf05613a6145`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,316,432 B**, sha256
`f58b1a77346e658c602c535c8efe6a720201594f1f8bf6a0d32e1c93b9e00492`).

## 0.29.3 (released)

Parser ergonomics release.  A `match` arm or-pattern may continue on the next
line with `|` at the arm's indentation:

```mt
match kind:
    EventKind.fire | EventKind.indirect
    | EventKind.smoke:
        return 1
```

The pattern list previously stopped at the newline and reported `expected ':'
after match pattern`; only the line-continuation protocol's trailing `|`
(`fire |` at the end of a line) could wrap a pattern.  Both forms are accepted
now.  The continuation must stay at the arm's indentation: the parser skips
newlines only, so a deeper-indented pipe still fails (the lexer would emit an
`indent` token).  The same change covers match statements and match
expressions.

Regression coverage: `parser_test` pins both forms, `semantic_test` pins the
expanded arms, and `tidy_formatter_test` pins that the formatter preserves a
hand-wrapped pattern.  The language manual (§4.2) documents the layout.  Found
by Silent Contact's M7 3D slice (`design/mt-dogfooding-m7.md`, finding 1).

Verification: bootstrap fixed point, self-host 23/0, `test/mt` 168/0,
`golden_cli` 231/231 (re-recorded for the version strings), `golden_diag`
552 files 0 differ, `golden_lint` 747 files 0 differ, `golden_format`
984 files × 3 modes 0 differ, examples 318/0.

Release: tag `v0.29.3`; artifact `dist/mtc-0.29.3-linux-x86_64.tar.gz`
(**4,024,400 B**, sha256
`a543d8a71428164fb544f59a0ce69752f6d9b28b5044658e568406856706ba66`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,316,432 B**, sha256
`dc012f01238fd5c11b344d710e6fc7a770b2b97643f8704579a0eab2e8d26148`).

## 0.29.2 (released)

LSP loader fix.  A cached `Analysis` keeps a pointer into the `Program`-owned
imported-modules table.  A later `Program` reused the cached analysis after
the earlier program's bindings were released, and the linter's imported-struct
lookup read freed memory (SIGSEGV, or SIGFPE when the garbage capacity was
zero) during `workspace/diagnostic`.  The loader now rebinds every retained
analysis to the current program's bindings table before lowering/linting.

Regression coverage: `test_module_cache_rebinds_imported_modules` in
`projects/mtc/test/module_loader_test.mt`.

Release: tag `v0.29.2`; artifact `dist/mtc-0.29.2-linux-x86_64.tar.gz`
(**4,024,177 B**, sha256
`93a927c8ae7269bac893f715698e0982b70fae703227e3af3c8b5486a3bbd604`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,316,432 B**, sha256
`dd7035e9bdcba5e68ffda7a6488a5a56fd5d0a62e0f9aaa2e02fed61ab17b264`).

## 0.29.1 (released)

Bugfix release.  A `str` local passed to a `str as cstr` foreign boundary could
be emitted as a raw `(const char*) value.data` without NUL termination when a
literal assignment in one branch of an `if`/`match` re-granted cstr-backed
status after another branch had assigned a dynamic slice.  The lowering visits
branches in source order, not as a dataflow join, so the flag was unsound: a
dynamic slice could run into whatever followed it in memory.

The fix grants cstr-backed status only from a declaration's initializer (or a
format temporary).  An assignment preserves the flag when the assigned value is
cstr-backed and clears it otherwise, but never grants it.  The rule is
conservative and branch-order independent, so `if`/`match` arms and loop bodies
need no merge pass.  Literal-initialized locals and format temporaries keep the
no-copy fast path; a local declared without a cstr-backed initializer now copies
at the boundary even if every assignment is a literal.

Regression coverage in `projects/mtc/test/lowering_test.mt` pins the dynamic-
first, literal-first, and loop-body cases; all emit
`mt_foreign_str_to_cstr_temp`.  This was found by Silent Contact's hidden-window
UI tour, whose runtime screenshot path is a slice of the environment string.

Verification: bootstrap fixed point, self-host 23/0, `test/mt` 168/0, split
build ok, watch smoke 100 rebuilds, examples 318/0, `golden_cli` 231/231,
`golden_diag` 552 files 0 differ, `golden_lint` 751 files 0 differ,
`golden_format` 992 files 0 differ.  `tools/split_build.rb` now excludes
`test/mt/fixtures/` from the expected suite count (it was counting non-test
inputs).

Release: tag `v0.29.1`; artifact `dist/mtc-0.29.1-linux-x86_64.tar.gz`
(**4,024,261 B**, sha256
`902b2ce7f7c7da901246c05639a7a57a10fceea47d3d0ffba1ca9bc906074e21`); seed
refreshed at `vendor/bootstrap/linux-x86_64/mtc` (**6,316,432 B**, sha256
`4b4cbda772b85c52c3833c5ccc1ec3cc463b592137f8544a868ebbf611975770`).

## 0.28.0 (released)

> **Removed in session 283:** the 2D framework modules, the four game
> projects, their gates, tests and design documents were removed from the
> tree.  This section and the 0.27.0 section are the historical record of
> that work.

Post-0.27.0 line.  Two things are in the tree beyond the 0.27.0 tag: the 2D game
API **parity program**, and the compiler defects that program exposed.

Release: tag `v0.28.0`; artifact `dist/mtc-0.28.0-linux-x86_64.tar.gz`
(sha256 `ad3658050f6555d1c9f1f98d5fe817aa9ec1eead6b53893c468f2bdb228d2832`);
the bootstrap seed is refreshed to the same binary.

**Program.**  The game API parity decision record (removed in session 283) is the durable record:
ADRs, the measured parity scorecard, the gap register and the phased roadmap.
Scope is fixed by ADR-001 (runtime API only — no editor, no asset-import UI, no
mobile/console export) and acceptance by ADR-002 (a module needs a game caller, a
gate that fails when sabotaged, and a unit test on the arithmetic).

Nine waves landed, each with a caller and a sabotage-checked gate:
`std/app`'s `run` contract (bounce), `std/collide` (bounce/arena/collect),
`std/render/viewport` (showcase every frame), `std/render/nine_slice` + `DrawItem`
half-extents (showcase settings panel), `std/render/menu` (showcase; first raygui
caller), `std/motion/path` (showcase patrol), `std/world/level` slots and
migration (showcase save tier), `std/render/text` wrappers (showcase settings
heading/help/hint), and `std/timer` adoption (arena).  **Phase A1 adds a tenth:
`std/physics2d`** — the Box2D step+sync integration, with `showcase` stepping a
crate pile and a revolute-hinged plank.  The three adoption-debt modules —
`viewport`, `nine_slice` and the `text` wrappers — were adopted by the showcase's
Phase E work; each path has a sabotage-checked gate (39–43), and the parity
scorecard records them as Strong rather than Complete because no second game uses
them yet.  The AI-helper row is resolved by the showcase guard
(`fsm`/`blackboard`/`steering`, gate 44); the unused `goap`/`htn`/`behavior_tree`
were pruned.

**Compiler defects fixed** (all one class — `check` accepted what the C rejected,
or accepted a value that was silently inert):

- an imported Milk Tea function used as a value emitted its source name into the C
  (`app.latch_input`), the layer above the 0.27.0 foreign-function fix;
- a qualified type name that resolved to nothing was silent, so the value typed as
  `void *` and the C failed at the *call* site rather than at the typo;
- a qualified constant in type-argument position had to be excluded from that
  diagnostic;
- the showcase's tilemap was initialised `zero[array[int, 1200]]` into a
  `tilemap.Layer` field, so it was a zeroed struct: `fill`/`set` were no-ops and
  the Phase-4 acceptance test had been testing nothing.  Now a real
  `Layer.create`, with a gate assertion that catches a regression;
- a struct containing a built-in vec/mat/quat field generated
  `left.field != right.field` into the C: the field is a C struct but has no IR
  declaration, so no equality helper was registered.  The emitter now compares
  the aggregate's components.

Three further defects were found by the new modules' own tests before shipping:
`swept move_and_collide` tunneled through thin walls, `move_circle` under-resolved
a centre inside the box, and the path follower mishandled multi-lap steps and
exact arrival.

**Specialization-time checking closed the monomorphization gap.**  A generic
body was checked once against its type parameters and never per instantiation,
so `%` on a float instantiation or a `T` returned as a concrete non-`T` type
passed `check` and failed in the C.  Sema records every instantiation
(`SpecializationRequest`) and `mtc.semantic.specializations` re-checks each
distinct body with its arguments bound, including methods, function values, the
`for` iterator protocol, and `await`'s `std.async.wait[T]`.  A lowering
invariant now aborts on any generic instance created without analyzer
validation.  The same pass closed two `void` value-type cases (a parameter
substituted to `void`, a `void` local), while keeping `void` valid as a return
type and generic argument.  Full detail and verification are in the Handoff.

**Verification.**  `test/mt` **168 / 0**, `projects/mtc` **23 / 0**, conformance
**81 / 0**, bootstrap fixed point holds (`stage2.c == stage3.c`), all four
oracles 0 differ, examples **318 / 318**, refactor guard ok, the game/asset
smokes green (showcase 120/1800/3600 + the replay pair + Phase E/AI codes 39–44,
bounce, arena, collect, box2d, async, audio, assets), LSP conformance **38 / 38**,
and valgrind within the 16 KiB
budget with a flat soak slope.

**Fixed while verifying C4.**  `std/render/atlas` stored entry names as borrowed
`str`, but the names it *generates* come from `f"<prefix><i>"` — a temporary freed at
the end of the statement.  Every generated name dangled, which showed up as an
intermittent SIGSEGV in the showcase smoke and as 3082 invalid reads in valgrind
(`index_of` reading 12 bytes freed at `load_art`).  The atlas now owns its names;
`std/render/material` had the same shape (`location_of` reads names after
construction) and was fixed the same way; `std/intern` keeps borrowed strings by
design and now documents that a caller must not intern a temporary.  A regression
test writes names from temporaries, churns the allocator, and requires every name to
still resolve — it fails against the old code.  Valgrind is now clean apart from two
errors inside NVIDIA's EGL driver.

**Phase E landed — the adoption proof.**  **Phases A–E are complete** — physics
and feedback, content data, presentation, systems, and the adoption proof
(`std/physics2d`, `std/motion/controller`, `std/render/surface`, audio pitch/pan,
`std/render/autotile`, `std/world/spawn`, `std/world/map_import`, atlas packing,
`std/render/light2d`, `std/render/material`, `std/text/locale`, `ui.Scroll`,
`menu.Focus`, `render/text_field`, `std/world/settings`, `std/replay`,
`std/motion/nav`), with `showcase` as the caller throughout — its player is a
platformer, its HUD carries a minimap, its coin cue is pitch-jittered, its walls
are drawn through terrain masks from a cooked pack, its gems come from level
data, its level is loaded from a Tiled JSON map, a torch lights it, a palette
material grades it, its HUD text comes from a two-locale catalog, its settings
page scrolls, chains focus, takes typed input and keeps what it changed across a
restart, its seeker paths around the wall block, and its smoke records and
replays a 1200-frame input stream.  Phase E adds the missing three: every screen
draws into a 960x640 `render/viewport`; the settings panel is a
`render/nine_slice`; and its heading, help and key hint use the `render/text`
wrappers.  The 1800 tier resizes the window and gates the fit (39), the painted
letterbox (40), nine panel pieces (41), the wrapped help (42), and the
outlined/markup text (43); all five were sabotage-proven.  The adoption also
found and fixed a line-ownership double free in `std/render/text`.  The AI-helper
row is resolved separately by the showcase guard (fsm/blackboard/steering, code
44); the unused goap/htn/behavior_tree modules were pruned.  The remaining
scorecard gap is the second-game condition on the Strong rows.

## Handoff (0.28.0 — historical)

**Three compiler defects found by the Phase A–C game modules, and fixed.**  All
three were hit while writing `std/` game code, avoided at the time by writing
different code, then reproduced against the pre-fix `build/stage2/mtc` and fixed
in the compiler.  Each now has a conformance case that fails against that old
binary, so none can return silently.

1. **A local named after an imported module alias emitted a module-qualified
   symbol.**  Sema resolved the method on the local's own type, so `check` passed,
   but lowering consulted the import table for any identifier receiver and built
   the C name from the alias — `std_render_text_as_str` for a local `String` named
   `text`, followed by a C failure.  This is the `token_mod` shape fixed in
   0.27.0, whose fix covered sema and not the lowering.  Fixed by
   `type_helpers.shadows_import_alias`, applied at both sites that treat an
   identifier as an alias (a plain member call, and a generic callee).  Case:
   `conformance/types/module_alias_shadowed_by_local` (run mode).

2. **`% & | ^ << >>` accepted a float operand and failed in the C.**  The
   analyzer promoted a float sibling to the common numeric type for every
   arithmetic operator, but these six have no floating-point form, so `check`
   accepted the program and the C compiler rejected it with "invalid operands to
   binary".  Fixed in `infer_numeric_binary_type` before the literal-adaptation
   step (which is how `7.0 % 2` became a float modulo), using one
   `is_integer_only_op` check for the family.  Cases:
   `conformance/types/integer_only_operator_float` plus analyzer tests covering
   each operator, both operand orders, and the integer forms staying clean.

3. **Explicit type arguments on a foreign or non-generic function aborted the
   compiler.**  `rl.set_shader_value[float](…)` reached lowering, printed "could
   not find generic function decl" and died with SIGABRT (rc 134); a non-generic
   user function did the same.  Both sites returned `ty_error` with no diagnostic,
   which is why `check` was silent.  Fixed by reporting
   `cannot supply type arguments to foreign function` /
   `function X does not take type arguments`.  Cases:
   `conformance/types/type_args_on_foreign_function` and
   `type_args_on_non_generic_function`.

Verification after the fixes: `test/mt` **168 / 0**, `projects/mtc` tests 23 / 0,
bootstrap fixed point holds (`stage2.c == stage3.c`), conformance **67 / 0**
(4 new), and all four oracles unchanged — `golden_cli` 231 / 0 differ,
`golden_diag` 524 files 0 differ, `golden_lint` 715 files 0 differ,
`golden_format` 911 files × 3 modes 0 differ.  The refactor baseline was refreshed
for +45 code lines across four compiler files, with no new over-limit function.

**Closed — the monomorphization gap, with specialization-time checking.**  A
generic function body used to be checked once against its type parameters and
never re-checked for a concrete instantiation, so `mod[T](a, b) { return a % b }`
called with floats, and `bad[T](a) -> int { return a }` called with a `str`,
passed `check` and failed in the C.  Sema now records each call-site
instantiation and `mtc.semantic.specializations` re-checks every distinct body
with its arguments bound, in a checker environment reconstructed from the
defining module's `Analysis` (the fact maps are read-only; every scratch map is
fresh).  Coverage is local and imported functions, explicit and inferred calls,
function values, and methods (receiver arguments plus method-level arguments);
the driver deduplicates by canonical request key, guards recursive
instantiations, and caps divergent nesting.

Two instantiations the lowerer synthesizes have no source-level call, so the
analyzer records them where their types are known: the `for` iterator protocol
(`iter`/`next`/`current`, in `iterator_loop_element_type`) and `await`'s
`std.async.wait[T]` (in `infer_await_type`).  Lowering now marks those
instances analyzer-validated, and a new invariant in
`validate_spec_creation_graph` aborts with a named specialization if any generic
instance was created without validation — a future synthesized path cannot
reintroduce this class silently.  The driver runs in its own heap region; the
loader copies the diagnostics out and `release_run` frees the region, so the
LSP path is flat (the soak slope is negative) and valgrind stays inside the
16 KiB budget.

The pass also closed two C-invalid `void` cases of the same class: a type
parameter substituted to `void` in a parameter position, and a local annotated
`void`, are rejected at `check`.  `void` remains valid as a return type and as a
generic argument (`Task[void]`, `Result[void, E]`); returning a `void`-typed
expression from a `void` function is accepted, which `std.async.wait[void]`
relies on.

Verification: `test/mt` **168 / 0**, `projects/mtc` **23 / 0**, conformance
**80 / 0** (13 new specialization cases), bootstrap fixed point holds, all four
oracles 0 differ, examples **318 / 318**, the game/asset smokes green, LSP
conformance **38 / 38**, valgrind **0 errors** within budget, and the LSP soak
slope is flat.  This line is released as **0.28.0** (tag `v0.28.0`).

**Phase D3 landed — settings that persist and apply.**  `std/world/settings` is
a POD record (three toggles, a 0..100 volume, fixed-capacity name and locale)
written through `world/level` under its own path, so resetting a save does not
reset preferences.  `defaults` makes a missing or unreadable file first-run;
`clamp` bounds the volume and both length fields; `save` clamps a copy so the
page keeps showing the value it had.  The showcase restores and applies the
record: volume to the SFX bus (read back from the mixer), music through a new
master `enabled` flag in `raylib/music` (a direct stream-volume write is undone
by a crossfade), shake at the gem-collection effect site, locale to the catalog,
name to the field, and fullscreen only off-headless.

The smoke is a writer/reader pair: the 1800-frame tier flips music and shake off,
sets volume quiet and types the name; the 3600-frame tier loads the file.
Codes **32** (restored values), **33** (the mixer bus moved) and **34** (no shake
with the setting off) are sabotage-proved: removing the file exits 32, skipping
the bus apply exits 33, and bypassing the shake guard exits 34.  `test/mt`
**169 / 0** (the settings tests and the music mute test), `projects/mtc`
**23 / 0**, examples **318 / 318**, showcase 120/1800/3600 green, refactor guard
and ratchet ok.

**Phase D2 landed — deterministic input replay.**  `std/replay` records each
frame's `InputSnapshot` and the state digest the game computes, writes a
versioned file, and plays it back.  It sits beside `app`, not inside the shell:
`app` owns the tick contract, the module owns the file and digest mixing.
`InputSnapshot` is now `@[packed] @[serializable]`; it was already fixed-size and
pointer-free.  The showcase composes the digest over the controller/player,
sentinel/follower, rigid-body poses, gems, timer/score, RNG and the settings
page's focus/scroll/name; visual-only state is excluded.

The gate is a 1200-frame pair: record a run with one scripted jump and the
pause/settings demo, replay and compare every frame, then zero the first
nonzero key frame and require **35**.  Unit tests cover snapshot copying,
capacity, the file round trip, garbage input and digest sensitivity.  `test/mt`
**170 / 0** (the replay test), `projects/mtc` **23 / 0**, examples **318 / 318**,
showcase 120/1800/3600 + the replay pair green, refactor guard and ratchet ok.

**Phase D1 landed — tile-grid navigation.**  `std/motion/nav` compiles a
walkable grid into a `graph.DenseGraph` with cardinal edges; `find_path` runs
`graph.astar` with a Manhattan `proc` capturing the query's target.  The graph
API's heuristic parameter widened from `fn` to `proc` so a query can capture its
target; named heuristics still coerce, and the graph tests are unchanged.  The
module is pure (ADR-011): the caller fills the grid from its tilemap.  The
showcase caller is a seeker that paths from the floor left of the central wall
block to the right of it and walks the route.  The gate requires a path (**36**),
the expected 25-cell detour (**37**), and the seeker to finish it (**38**);
closing one corridor cell changes the route and exits 37, which is the ADR's
sabotage case, verified.  Unit tests pin the detour, the cardinal-only rule, an
unbuilt grid, a blocked endpoint, equal endpoints and the corridor close.
`test/mt` **171 / 0**, `projects/mtc` **23 / 0**, examples **318 / 318**,
showcase 120/1800/3600 + the replay pair green, guard and ratchet ok.

**Closed — nested aggregate equality.**  `==`/`!=` on a struct containing a
built-in vec/mat/quat field used to emit `left.field != right.field` into the C:
the field is a C struct but has no IR declaration, so no `mt_struct_eq_*` helper
was registered.  `emit_eq_field_guard` now compares the aggregate's components
(vec2/3/4, ivec2/3/4, quat, and mat3/mat4 columns); a byte compare was rejected
because it would make `-0.0` differ from `0.0` while a scalar float field
compares equal.  Case: `conformance/types/struct_builtin_aggregate_equality`; it
fails on the pre-fix compiler (invalid `mt_quat`/`mt_mat3` operands) and passes
now.  Conformance **81 / 0**.

**Phase E landed — adoption proof.**  The showcase now draws every screen into a
960x640 `render/viewport` (integer scaling, `present`, `resize` on
`is_window_resized`); the HUD, minimap and lighting anchors use `world_rect()`.
The settings page draws a `render/nine_slice` panel from a generated 16x16 frame
and uses `text.wrap`/`measure_block`/`draw_wrapped`/`draw_outlined`/`draw_markup`
for its heading, help and key hint.  The 1800 tier resizes the window to 1000x700
and gates the fit (**39**), the painted letterbox in the real framebuffer
(**40**), nine panel pieces (**41**), the wrapped help (**42**), and the
outlined/markup text (**43**); each was sabotage-proven.  The adoption exposed a
`std/render/text` ownership bug: `append_word` freed the line it had just pushed,
so a multi-line wrap double-freed on release.  Fixed; the settings footer now
draws for 140 frames without a fault.  `test/mt` **168 / 0**, `projects/mtc`
**23 / 0**, conformance **81 / 0**, examples **318 / 318**, showcase
120/1800/3600 + the replay pair + Phase E/AI 39–44 green, guard and ratchet ok.

**AI helpers resolved — composed guard, prune the rest.**  The showcase's flying
sentry is the caller for `fsm` + `blackboard` + `steering`: the board carries
perception and the steering target, the FSM owns patrol/chase/return, and
`vec2.arrive` moves the guard.  Gate **44** requires a transition to chase; zeroing
the see radius exits 44, proving the check.  The three modules that had no game
need — `goap`, `htn`, `behavior_tree` — were pruned with their tests; keeping them
would have left the AI row Partial under ADR-002.  The scorecard marks the
composed stack **Strong**, pending a second game.

**Self-host maintenance checkpoint — parked.**  Two committed slices reduce
over-limit functions **44 → 42**: `d8ef5f4` extracts the binary operand
harmonization from `lower_binary_expr`, and `6c547c6` splits the C generation
driver into `merge_program_structs` + `create_emitter`.  A third span-helper
extraction was trialled and **reverted**: the showcase 3600 tier failed code 9
(`ramp_steps == 0`), so it is not part of the tree.  The structural debt is
parked at **42** functions ≥200 lines, **15** files ≥2,000 code lines and
**8,619** duplicated lines; the next candidates are the `std_catalog`/
`toolchain_bindings` data dispatchers and `lower_async_fn`.  `docs/refactoring.md`
is the structural record.

The active line returned to the game API ADR (removed in session 283):
**Phases A–E are complete** (`std/replay`,
`std/world/settings`, `std/motion/nav`, and the Phase E adoption of
`render/viewport`, `render/nine_slice` and the `render/text` wrappers), and the
AI-helper row is resolved by the showcase guard.  The remaining scorecard gap is
the second-game condition on the Strong rows.  Verified surface: `test/mt`
**168 / 0**, `projects/mtc` **23 / 0**, conformance **81 / 0**, bootstrap fixed
point holds, refactor guard ok, examples **318 / 318**, the four oracles 0
differ, and the game/LSP gates green
(`tools/gates.sh --areas oracles,std,examples,lsp --tier 2 --run` confirms the
tree).  This line is released as **0.28.0** (tag `v0.28.0`).

## 0.27.0 (released)

> **Removed in session 283:** the framework extraction described here was
> removed from `std`; see the 0.28.0 banner and session 283.

A minor release over 0.26.4: new `std` modules and a class of compiler defects
fixed, no breaking language change.  `test/mt` 150/0, bootstrap fixed point 23/0,
four recorded oracles at `differ=0`, strict census 0.

Compiler defects fixed — all one class, **`check` accepts a member and the
generated C fails**:

- a user type named `T`/`U`/`K`/`V`/`E` lowered to `void`;
- a method name read as a value reached the C as a missing struct field;
- a foreign function used as a value emitted its Milk Tea name (`rl.is_key_down`);
- an unspecialized generic function was accepted as a value (manual §13.7);
- `array.as_span()` had no inferred type, so `s.<anything>` on a local binding was
  accepted — an unreachable branch read as a handled case;
- enum *values* accepted arbitrary methods (`e.release()` emitted `re_E_release`);
- members of a scalar (`s.a.bogus`) and of a union (`u.nope`) were accepted.

Fixing the last two exposed a real bug in the compiler's own LSP: a local
`var token_mod: uint` shadowed the imported module of the same name, and
`token_mod.token_lexeme(...)` emitted a call on a `uintptr_t`.

2D framework: Phases 1–5 landed (`world`, ECS cursor queries, `app.FrameClock`,
`screen.Stack`, `atlas`, `sprite`, `camera`, `particles`, `tilemap`, `text`, `ui`,
sound-alias pooling, `music.crossfade`, a debug overlay with pause/step).  The gap
list — `TweenSeq`, `destroyed_count`, `migrate_*`, save slots, and `app.run`'s
missing callers — is in `docs/plan-status.md`.

Release: tag `v0.27.0`; artifact `dist/mtc-0.27.0-linux-x86_64.tar.gz`
(sha256 `23ceaf27430bc8c7240aa2d54e0f119c93b5aa346140ee3ba20e7d7ca7bfd8bd`); the
seed is refreshed to the same bytes.

## 0.26.4 final-review status

This branch is the **0.26.4** release on the 0.26 final-review line, based on
0.18.0 plus explicit leak/UB fixes, and includes the post-0.26.0-tag semantic
and conformance fixes.  The affine, drop-hook, owned-teardown and
`AffineResult` work is not part of it; that history is preserved on
`archive/post-0.18`.

| Area | Current 0.26.4 state |
| --- | --- |
| Language surface | `own[T]` is move-only with explicit `heap.release`; no automatic cleanup, `@[affine]`, user `drop()` hook, `drop_fields`, `*_owned` container APIs or `AffineResult` |
| Verification | `test/mt` **129 / 0** (also **129 / 0** under ASAN, `build/stage2/mtc test test/mt -I . --sanitize`); conformance **63 / 63**; release smoke green; strict assignability is default-on, `--strict-inference` is opt-in |
| Release | **0.26.4**, tag `v0.26.4`.  An archive cannot carry its own digest, so the archive bytes and sha256 are recorded beside it (`dist/mtc-<version>-linux-x86_64.tar.gz.sha256`), in the seed's `mtc.sha256`, and in the release notes, never inside this row |
| Vertical slice | Cooks a pack with `mtc assets`, loads it, joins ECS component tables, and plays/stops a SoundBank voice under Xvfb |
| Remaining work | Superseded by the 0.28.0 line: the game API parity program (the game API parity record; removed in session 283). Miniaudio linkage and asset-model generation remain deliberately deferred |

The detailed *Status at a glance* table below is the 0.18-era record and is
kept for provenance; do not read its counts or release numbers as current.

## Handoff (0.26.4 — historical)

The 0.26.4-era handoff, kept for provenance.  Its counts are not current; see
*Handoff (0.28.0 — historical)* above.  It said: no open compiler defect, the next
work was game-facing validation, there was no active compiler implementation
plan.  The verified surface then was `test/mt` 129/0, conformance 63/63, and
examples 318/318
(the `emit-c`/`check` sweep) plus the headless `box2d_smoke`.  Release 0.26.4 is
tagged `v0.26.4` and published on GitHub Releases; the archive and seed
checksums are in the status table above.  Confirm the current tree with
`tools/gates.sh --areas examples --run`.

## Contents

- [0.30.1 (released)](#0301-released)
- [0.30.0 (released)](#0300-released)
- [0.29.9 (released)](#0299-released)
- [0.29.8 (released)](#0298-released)
- [0.29.7 (released)](#0297-released)
- [0.29.6 (released)](#0296-released)
- [0.28.0 (released)](#0280-released)
- [Handoff (0.28.0 — historical)](#handoff-0280--historical)
- [0.27.0 (released)](#0270-released)
- [0.26.4 final-review status](#0264-final-review-status) — historical
- [Handoff (0.26.4)](#handoff-0264--historical) — historical
- [Status at a glance](#status-at-a-glance-session-224-2026-11-29) — historical
- [Handoff (session 158 — historical)](#handoff-session-158--historical)
- [LSP enhancement plan](./lsp-enhancement-plan.md) (session 144 audit)
- [Host retirement program](#host-retirement-program)
- [How to start a work session](#how-to-start-a-work-session)
- [The program — tracks and stopping rules (all tracks closed)](#the-program--tracks-and-stopping-rules-all-tracks-closed)
- [Deliberate differences (archived-host record)](#deliberate-differences-archived-host-record)
- [Ledger](#ledger) — historical
- [Porting notes](#porting-notes)
- [Risks and notes](#risks-and-notes)
- [Provenance](#provenance)

Session records 72–272 are in the body below, not individually indexed; each
record carries its own measured numbers.  Do not read a historical count as the
current tree.

## Status at a glance (session 224, 2026-11-29)

| Area | State |
| --- | --- |
| Compiler | **native self-host only**; the release is **0.18.0** (tag `v0.18.0`); the Ruby host is archived at tag `archive/host-ruby-0.4.26`, and `lib/`, the Ruby `test/**` suite, `milk_tea.gemspec`, `Rakefile`, `Gemfile` and `bin/mtc` are removed (session 143).  The source tree pins **Box2D 3.2.0** (session 158), and the 0.18.0 archive and seed carry it |
| Bootstrap fixed point | **holds** from the release 0.18.0 seed (`stage2.c == stage3.c`, session 267); self-test suite **23 files / 0 failed**; `build/stage2/mtc test test/mt -I .` **114 / 0**; the shim proof is session 142/143 (a `ruby` shim that exits 127 is never invoked) |
| Bootstrap stage0 | **committed seed only**, `vendor/bootstrap/linux-x86_64/mtc` + `mtc.sha256` (`ee098215…`, release 0.18.0); `--bootstrap PATH`/`$MTC_BOOTSTRAP` override; `--allow-ruby-host` is gone |
| Release archive | **3,792,877 B deterministic tar.gz** (`mtc-0.18.0-linux-x86_64`, `f006b061…`), checksummed beside the archive; identical across two packagings; clean-path and clean-container (Ubuntu 24.04) smokes green; includes `install.sh` (versioned prefix + `current` symlink) and `config/`; tagged `v0.18.0`; the version is the authored `cli_help.VERSION`.  The archive and seed carry Box2D 3.2.0 |
| Release runtime | Linux x86_64: **glibc ≥ 2.38, zlib, OpenSSL 3**; libuv is linked statically; `tools/release_container_smoke.sh` verifies the archive in a clean Ubuntu 24.04 image; the seed has the same requirements |
| Analyzer/IR memory | `check main.mt` **413 MiB / 4.9 s**; `lower main.mt` **756 MiB / 10.5 s**; `emit-c main.mt` **860 MiB / 12.3 s**; `build projects/mtc` **903 MiB / 25.9 s** (session 152; `peak_rss.py` reports **KiB** — the MiB figures are that value ÷ 1024).  Path: `Type` boxed 72 → 24 B (session 150), the analyzer's tooling-only `imported_type_members` gated behind `tooling_facts` (−20% on `check`), the IR dump streamed and written straight into one buffer (−66 MiB on `lower`, session 151), `reserve_exact` for known-length vectors and string builders (−42 MiB on `lower`/`emit-c`, session 152), then the emitter's per-generation tables and scratch released at the end of `generate_c` (−9 MiB on `emit-c`, −21 MiB on `build --keep-c`, and ~94 → ~82 MiB per repeated emission; session 153).  The old analyzer const blow-up (**9,228 MiB** on `main.mt`, session 142) and the cross-module async rescan (682 MB of the lower peak, session 149) are gone.  `lowering.mt` check **197 MiB** (session 151 audit).  The release profile has the same peaks with `check` **1.3 s**, `lower` **4.1 s**, `emit-c` **4.6 s**, `build` **20.0 s** (session 155).  All tooling fan-out is capped at **4**. |
| Multi-file commands | **Flat in the file count, and no longer ~2× a heavy file's peak** (session 152).  The per-file heap region is a bump allocator: it frees everything at once and cannot reuse anything released inside it, so an abandoned temporary lands in the peak.  It buys release of every file *after* the one compiling, so it is now gated on the **file count** (`should_scope_file`, `remaining_after >= 2`): the last two files of a run compile unregioned.  Measured: `check main.mt` + a 60-byte file **422 MiB** (was 958,616 KiB always-regioned; 432,068 never-regioned), 40 small files **372 MiB** (1,367,120 never-regioned), `check projects/mtc` (191 files) **997 MiB** (11,398,120 never-regioned).  The `lower`/`emit-c` 8-heaviest sets pay 2–3% (**1,456 / 1,694 MiB**) because their last two files are heavy.  The old session-151 row (same file twice 946 MiB, `main.mt` + `sexpr.mt` 1,407 MiB) was the ungated region; see *Region gate (session 152)*. |
| `test/mt` | **115 files / 0 failed** (69 in-language tests + 46 compile-fail diagnostics fixtures; peak RSS **100 MiB**, measured session 151) |
| Examples | **311/311** under the self-only `emit-c`/`check` sweep — session 161 extended it from 78 to **every** `examples/**/*.mt`, adding `examples/raylib` (219) and `examples/box3d` (14); a first line of `external` selects `check` instead of `emit-c` (one raw binding module).  That gap is how a call to a nonexistent `rl.image_draw` survived (session 160).  Plus the headless **`box2d_smoke`** build/run gate |
| Multi-TU build | **opt-in `--split`** (sessions 171–172): shared `mtc.h`, one data unit for globals/static asserts, one `unit_<n>.c` per module, and one `cc -c` object per unit with an exact content-keyed object cache (512 MiB cap including key sidecars).  The split-built compiler passes 23/23 and 114/114; cache edit-one-module reuses all but one object.  Single-file output is byte-identical and remains the default.  Static archives and wasm still reject `--split` |
| Watch/dev loop | **`mtc watch PATH`** (session 173): polls `.mt` mtime seconds/nanoseconds/size under the entry directory plus every `-I` root (default 500 ms), keeps a loader `ModuleCache` and calls `check_program_with_source` in-process (a leaf edit advances parse/analysis only for the changed module and dependents), then forks a build child for lowering/C/link so per-build IR memory dies with the child.  `--split` reuses unchanged per-TU objects (leaf `3 reused / 1 compiled`; no-op `0 compiled`).  `--run` optional; rebuilds compile to a sibling temp path and rename atomically, so an external run never observes a partial binary; 100-cycle no-growth gate |
| IR verifier | **`ir_verify.mt`** (session 174): checks unique linkage names, concrete declaration types (no `ty_error`/`ty_var`), non-empty module owners, unique fields/params/members/arms, a single `main` entry point returning `int`, switch defaults, and labels/gotos.  `--verify-ir` is available on `build`/`run`/`lower`/`emit-c`; the dev gate verifies the compiler IR after rebuilding, and 12 constructed-IR unit tests cover each rejection path |
| Lowering extraction | **`statements.mt` + `member_access.mt` + `expressions.mt` + `calls.mt` + `events.mt` + `declarations.mt` + `foreign.mt` + `type_qualification.mt` + `type_resolution.mt` + `declaration_resolution.mt` + `proc.mt` + `driver.mt`** (sessions 175/178/179/180/181/182/183/184/185/186/187/188/189/190/191): statements 1,664 lines; member_access 960; expressions 1,039; calls 858; events 2,181; declarations 487; foreign 1,582; type_qualification 213; type_resolution 575; declaration_resolution 620; proc 1,239; driver 408.  `lowering.mt` moved from 23,008 to 11,823 lines (11,189 extracted).  Helper visibility was opened for the moved calls; C differs only by the extracted functions' source positions, and all behavior oracles remain green.  The 4.2 shape goal is met; the counter/cache/format/hoist context groups cover 4.3, and 4.4 is measured and closed as a no-go |
| Context grouping | **`LoweringCounters`** (session 176) plus **`LoweringCaches`**, **`LoweringFormatState`**, and **`LoweringHoistState`** (session 177).  Counters group temp/match/async; caches group specialization bodies, generic struct declarations, str-buffer types, event runtimes, and dyn vtables; format groups the dynamic-format/name/cstr state; hoist groups the statement-position window.  Access-only refactors, no behavior changes; the full compiler-core gate is green |
| Recorded oracles | **CLI 231/231 (0.11.0); diagnostics 466 files / 0 differ; lint 682 files / 0 differ; formatter 673 × 3 modes / 0** — digest-keyed; the CLI golden has the 0.7.1 version-only rows, and the formatter/lint/diagnostic fixtures cover the current tree |
| `check` diagnostics | the 500-file diagnostic oracle is the gate (the extra row is `box2d_api_smoke`); the two `loop-single-iteration` columns now match the host (16), and the historical host comparison's 3 message rows are retired with the host |
| Analyzer call-argument compatibility (CLOSED, sessions 139/141) | The session-138 coercion table matched the archived host in both directions and at the same message/position.  Session 139 ported per-parameter expected types and compile-time numeric folding; session 141 closed named arguments, imported/method explicit specializations, extern/foreign arity/types, nullable numeric targets, and strictly-bool conditions.  The constructor-field anchor is a reviewed difference, not a residual (session 146). |
| Linter | **43/43 rules, 13/13 fixers**; the 646-compared lint oracle is the corpus gate.  `unused-import` now credits type positions (annotations, params/returns, fields, aliases, specialization type arguments, proc signatures, `emit` declarations), fixing the type-only false positives; the remaining tree output is dominated by true style/ownership hints.  The historical host residue (3 self-only `std` files, timeout rows) is in *Deliberate differences*. |
| LSP | self-only instruments: valgrind **0 memory errors**, **3,072 bytes** definite leaks under the 16 KiB budget; edit latency **4.9 ms median**; hover **2.0–7.7 ms median** by probe class on `analyzer.mt`; soak **55.5 KB/cycle raw / 9.6 LS at 200 cycles** full mode, **0.0 LS** steady mode (session 272; request path flat); `milkTea/debugInfo` byte-equal on the recorded fixtures.  Completion after a non-text receiver (`read(p).`, `make().`, `arr[0].`) landed in session 147; enum-member hover through a type alias in session 148.  Session 154 evicted the per-document caches on close and released map keys in every bulk cache release; session 268 released the constant-propagation/liveness work tables, LSP parse regions, index/map replacement keys, response objects and workspace teardown maps.  The host-differential harness/audit/recovery probes are retired with the host; `lsp_parity record --server self` and `lsp_soak` remain |
| LSP conformance | **phases 0–5 + the session-147/148/156 extensions**: `tools/lsp_conformance.rb`, **38 spec cases, 38 pass / 0 fail** (session 158 re-ran); the `lsp_conformance` tier-2 gate is green.  Coverage 43/54 requests, 30 capability keys; rangesFormatting, refresh endpoints, progress/partial results, non-text receiver completion, aliased enum-member hover and the outline's generic-parameter shape are implemented; only the deliberately skipped editor features remain out of scope.  Plan and evidence: `docs/lsp-enhancement-plan.md` |
| DAP | self-only `dap_smoke`: all probes answer, the real lldb-dap breakpoint session reaches `add` and terminates; `dap_async_probe` proves the VS Code launch ordering; desktop F5 smoke passed session 74; re-ran session 155 |
| Formatter | **777 files × 3 modes** (`:canonical`, `:preserve`, `:tidy`) re-recorded in session 165; tidy now keeps declaration comment blocks attached, preserves heredoc bodies and continuation newlines, is idempotent, and region-scopes its validation parses (lowering.mt 2.0 GiB → 82 MiB); counts drift with the tree |
| Imported bindings | **29/29 verified** by the native `imported-bindings --all --check`; **Box2D is 3.2.0** (`178495ba…`, tag `v3.2.0`) and the raw module is reproducible (session 158; the host parity report is retired) |
| Bindgen | the native `mtc bindgen` / `bindings` commands are the generator of record; `bindings/raw/<name>.json` holds the option tables, `bindings/nullable/<name>.json` the `?` policies, and `tools/rebind_binding.rb` reproduces a raw module; the host reproducibility harness is retired |
| Compiler throughput | **`emit-c` 4.6 s** and full `build` 20.0 s with the release-profile compiler (session 155); the debug bootstrap compiler measures 11.5 s / 25.9 s (session 152; the session-72 row read 17.1 s / 32.7 s, and the archived host measured 54.3 s / 76.3 s); `bootstrap --fast` 2.6 min.  C output unchanged |
| **Refactoring safety** | structural guard: 199 files / 183,768 lines / 150,319 code lines; 123 edges / **0 layering violations**; 0 naming, 0 alias / vocabulary violations; **0 unused + 7 intentionally test-only** public declarations; 8,695 duplicated lines / 1,268 clusters; **44 functions ≥ 200 lines**; **15 files ≥ 2,000 code lines**; 0 markers; tests 23/126.  Protocol `docs/refactoring.md`; baseline `tools/refactor_baseline.json`; one command: `tools/gates.sh --areas refactor --run` (baseline refreshed session 272) |
| Gate planning | `tools/gates.sh` area inference covers `lexer/` (→ `parser`), `main/` (→ `cli`), `bindgen/` (→ `bindings`) and every other `projects/mtc/src/mtc/` path (→ `compiler_core`, the full behaviour set).  An unclassified path is a hard error naming the file; previously it planned **zero** gates and exited 0 (session 159) |
| Bootstrap `-j` | **removed** (session 159).  The flag was parsed, capped and warned about but never passed to a build command — a stage build is one whole-program `mtc build`.  `release.sh -j` removed with it; `bootstrap.sh -j 4` now errors |

### Historical host-parity closeout (0.18.0)

Rough completion against the per-track Definition of Done: **~100%**, now
against the archived host record rather than a live reference.  The
self-hosting foundation, `lower` dump parity, the CLI behavior matrix, wasm,
docs, the linter corpus, the imported bindings and bindgen reproducibility were
closed in sessions 49–141.  Sessions 139/140/141 closed the call-argument model,
the LSP hover latency and the invalid-match lowering abort.  Session 142 opened
the host retirement program; **session 143 completed phase 4**, so the tree now
builds, tests, and replays every oracle without a second compiler.

Remaining residuals are limited to diagnostic type qualification,
module/positionless diagnostic rendering and `lint` on an unresolved import;
all three are differences from a retired host and are re-adjudicated on merit
as they are touched.  The CLI caret length, the five zero-column linter
warnings and the unreachable expression anchor were fixed in session 146.  The
constructor-field anchor keeps the construction column by design (the host's
declaration anchor is less precise).  Session 147 landed the non-text receiver
completion extension and the extension activation event; no open compiler or
LSP item remains.  Session 155 cut the 0.5.0 release: vendored libuv is linked
statically, the seed is refreshed, the CLI oracle carries the new banner,
`.github/workflows/ci.yml` runs bootstrap, then tests, builds, examples, and
release/container smoke in parallel; `tools/release_container_smoke.sh` checks
the archive in a clean Ubuntu 24.04 container.  Session 158 migrated the Box2D binding to **3.2.0**, ported the 28
sample suites, added the headless `box2d_smoke` gate, and fixed the C-backend
field-escaping and aggregate-equality defects the migration exposed; no
deferred item remains.  The desktop F5 click-through is an optional manual
step, not a tracked defect.

## Host retirement program

Decision (session 142): the native self-host becomes the shipped compiler; the
Ruby host (`lib/`) is frozen and retired.  Parity is no longer an invariant —
new work lands in `projects/mtc` and `std/` only.  Correctness is defined by
`docs/language-manual.md`, `test/mt` and the recorded oracles, not by host
byte-identity.  **The program is complete (session 143): phases 0–4 are done.**

Phases, in order; each gate proves the previous one:

| Phase | Work | Gate |
| --- | --- | --- |
| 0. Seed | committed sha256-verified stage2 seed; Ruby host behind `--allow-ruby-host` | **DONE (session 142)**: full bootstrap with a failing `ruby` shim → fixed point + 22/0; `test/mt` 62/0 |
| 1. Guard | carve `MilkTea::RefactorGuard` (820 Ruby lines, stdlib only) out of `lib/` into `tools/lib/`; a native `.mt` port is deferred | **DONE (session 142)**: report and JSON byte-identical to the pre-move guard; 15 tests pass |
| 2. Oracles | **DONE (session 142)**: shared `tools/lib/golden.rb`; `--record`/`--expect` in the four sweeps; digest-keyed fixtures under `tools/golden/`; negative corpus as `# expect-error:` fixtures under `test/mt/diagnostics/` | the replay set runs green with `lib/` moved away (no host process is started) |
| 3. Product | **DONE (session 142)**: `tools/release.sh` builds a deterministic archive (`bin/mtc`, `std/`, `docs/`, `docs_public/`, `VERSION`, `README`, `LICENSE`) with a checksum and optional seed refresh; `tools/release_smoke.sh` verifies a clean-path extract | extract outside the checkout → std-importing program builds/runs, LSP initialize handshake, docs page/assets/404 |
| 4. Delete | **DONE (session 143)**: archive `lib/milk_tea`, the Ruby `test/**` suite, the gemspec, `Rakefile`, `Gemfile`, `bin/mtc` and the host-coupled harnesses; swap the gates to the recorded oracles; remove `--allow-ruby-host` | a tracked-files-only tree + vendored `third_party/` with a `ruby` shim that exits 127: bootstrap fixed point + `test/mt` **85/0**; goldens replay **227 / 504 / 672 / 774×3** |

Why this order: the seed must exist before any self-only language change; the
guard protects the refactorings the flip itself needs; the goldens must be
recorded before behavior changes, or the remaining parity rows become
permanently red.  `sexpr lower` goldens are deliberately out of scope (779 IR
dumps; the backend is already proven by the fixed point and the example sweeps).

Consequences for the session-141 batch: the CLI caret length, the zero-column
linter warnings and the constructor-field column are real defects and stay in
scope; session 146 fixed the first two and re-adjudicated the third (the
construction column is the more precise anchor).  Qualified-type rendering,
module/`static_assert` bare-vs-block and `lint` on an unresolved import are
differences from a host that will no longer be maintained; re-adjudicate each
on its own merit.

## Session 142 — seed, guard carve-out, recorded oracles, release path (phases 0–3)

Removed the Ruby host from the default bootstrap path and moved the last live
host component out of `lib/`.

**Seed.** `vendor/bootstrap/linux-x86_64/mtc` is a release-profile **stage2**
compiler (6.28 MB, built at `6a67c937` by the Ruby host → stage1 → stage2, so
its code generation is Milk Tea's), shipped with `mtc.sha256`.
`tools/bootstrap.sh` now resolves stage0 as `--bootstrap` → `$MTC_BOOTSTRAP` →
the platform seed (checksum-verified) → the Ruby host only with
`--allow-ruby-host` → error.  The legacy `bin/bootstrap-mtc` path is gone.  A
missing platform, a missing checksum and a mismatch are hard errors that name
the expected path.

**Docs.** `docs/bootstrap-design.md` §2 reverses its earlier "never commit
binaries" decision, with the reason recorded: there is no CI and no artifact
host, so download-on-demand would leave a fresh clone unable to build without
Ruby.  `vendor/bootstrap/README.md` carries provenance and the replacement
policy (refresh at a release, or when the seed can no longer compile the tree).
`.gitattributes` marks `vendor/bootstrap/**/mtc` binary so `* text=auto` cannot
mangle the executable (the README and checksum stay text).

**Proof.** Full 3-stage bootstrap (`--keep-c -j 16`) with a `ruby` shim first on
`PATH` that exits 127: the shim was never invoked, `stage2.c == stage3.c`, the
self-test built itself, **22 files / 0 failed**; `test/mt` **62/0**.  Negative
paths verified separately: missing seed → the platform-named error;
corrupted checksum → mismatch error; `--allow-ruby-host` with the seed removed
→ Ruby host build.

**Guard (phase 1).**  The guard turned out to be purely textual, not
parser-coupled: `RefactorGuard` scans `projects/mtc/src` with anchored regexes
and depends only on the Ruby stdlib (`digest`, `fileutils`, `json`).  That makes
a native `.mt` port unnecessary work — reimplementing nine regexes as hand
scanners is how a guard silently drifts from the rules it claims to enforce —
so the file moved instead: `lib/milk_tea/tooling/refactor_guard.rb` →
`tools/lib/refactor_guard.rb`, its test → `tools/test/refactor_guard_test.rb`
(dropping the `test_helper` dependency, which loaded the whole host), and
`tools/gates.sh` follows the new paths.  `tools/lib/*.rb` joined the marker
globs with the guard's existing self-skip.  The report and the `--json` output
are byte-identical to the pre-move guard, and the relocated test is **15 runs /
52 assertions / 0 failures**.  A native `.mt` guard remains optional and would
belong with a parse-based facts surface, not a scanner port.

**Open next.**  Phase 2: the recorded oracles.  Known host tooling couplings to
re-home: `cli_parity` calls `MilkTea::CLI.start` and `format_parity` calls
`MilkTea::Formatter.check_source` in-process, `sexpr_parity` borrows
`MilkTea::ModuleLoader` for module-name resolution, `gen_cli_help` generates
`cli_help.mt` from the host's command table, and the bindgen/imported-bindings
harnesses use the Ruby registries as the generator of record (the self owns
`imported-bindings --all --check`, 29/29).

### Phase 2 in the same session — recorded oracles

`tools/lib/golden.rb` is one record/replay helper: `--record FILE` writes the
self's normalized results, `--expect FILE` replays them without starting the
host.  All four sweeps gained the pair:

- `cli_parity` records per case `{stdout, stderr, rc}`.  The recorded path
  isolates `XDG_CACHE_HOME` (an empty per-run root), because build cases report
  `[cached]` on a warm cache and the record/replay pair must see the same cache
  history.
- `diag_parity`, `lint_parity` and `format_parity` record per file (formatter:
  per mode) and are **digest-keyed**: an input whose text changed since
  recording is skipped and reported as `changed=N`; an input with no row is
  `unrecorded=N`.  Only unchanged inputs are compared, so a source edit does
  not turn the gate red.  The recorded branches never `require "milk_tea"` (the
  host banner and the host worker are parity-only), which is the property the
  phase gate verifies by moving `lib/` aside.

The negative corpus reuses the in-language runner instead of a second harness:
23 fixtures under `test/mt/diagnostics/`, one `# expect-error:` per rejected
construct, run by the ordinary `mtc test test/mt` gate.

**Bugs the corpus exposed (fixed).**  The three probes that disagreed with the
host were genuine self-accepts-invalid gaps:

- `let … else:` never checked its initializer shape.  `check_local` now reports
  the host's message when the value is not nullable/`Option`/`Result` (error
  types stay permissive).
- Postfix `?` never checked its source.  `infer_unary` now requires
  `Option`/`Result` and reports at the statement anchor, matching the host.
- `read` accepted zero/one argument without validation, any non-pointer, and a
  nullable pointer.  The builtin now reports the host's arity and operand
  messages and rejects nullable operands (error types stay permissive).
- `str`/`cstr` categories: `scalar_category` classified neither `str` nor
  `cstr` as its own category, so `puts(1)` passed the permissive fallback, and
  the `str as cstr` boundary rule matched only `ty_primitive("str")` while the
  public type is `ty_str`.  Both fixed; `std/raylib/runtime.mt` accepts
  `cstr` arguments again and `extern` calls reject `int`.

**Nullability merge bug (fixed).**  The corpus's flow probe found a real CFG
bug: `pred_edge_state` applied each predecessor's edge refinement *after*
intersecting the predecessor states, so the non-null set depended on predecessor
order.  `if value == null: pass` therefore narrowed `value` to non-null past the
merge, and the self accepted `read(value)` on a nullable pointer with no guard.
The refinement is now folded into the predecessor's contribution before the
intersection, and
`test_cfg_fallthrough_branch_does_not_narrow_after_merge` pins it.

**Verification.**  Fixed point holds on the new sources, and the four recorded
gates replay green **with `lib/` moved aside** (no host process is started):
CLI **227/227**, diagnostics **504 files / 0 differ**, lint **672 compared /
0 differ** (0 unrecorded after the phase-3 memory fix), and the formatter
**778 files × 3 modes / 0 differ**.  Live parity is unchanged:
`cli_parity` **227/227**, `diag_parity check std examples`
**501 agree / 0 verdict / 3 message / 0 position of 504**.  `test/mt` is now
**85/0** and the dev suite **22/0**.  The guard passes
`--check --strict --ratchet` after a reviewed refresh: **126,602 code lines**,
tests **22/85** (its glob now counts subdirectories, so the new fixtures are
visible).

**Linter performance — resolved in phase 3.**  The self linter took ~58 s and
9.2 GiB on `main.mt`, and 7 compiler-sized files exceeded the 180 s per-file
timeout.  The phase-3 investigation below found the cause and fixed it; the lint
sweep no longer times out.

**Still open from phase 2:** nothing.

### Phase 3 in the same session — release path

`tools/release.sh` reads the version from the authored
`projects/mtc/src/mtc/cli_help.mt` (`VERSION` plus the help banner), refuses a
mismatch, builds a release-profile stage2 with the seed, and packs
`bin/mtc` + `std/` + `docs/` + `docs_public/` + `VERSION` + `README.md` +
`LICENSE`.  The archive is deterministic: sorted entries, owner 0, a fixed
`--mtime`, and `gzip -n`; two packagings of the same binary produce the same
checksum.  `--refresh-seed` copies the release compiler into
`vendor/bootstrap/<platform>/` and regenerates `mtc.sha256`.

`tools/release_smoke.sh` extracts the archive under `/tmp` (outside the
checkout, so an ancestor `std/` cannot mask a missing one), clears
`MILK_TEA_MODULE_ROOT`/`MILK_TEA_STD_ROOT`, builds and runs a `std.stdio`
program, completes an LSP `initialize` handshake, and checks `mtc docs` for the
reference page, `/css/docs.css`, `/js/docs.js`, and a 404.  The docs check found
a real packaging bug: `serve_asset` resolved only the checkout path
(`projects/mtc/src/mtc/docs_public`), so the first archive 404'd its own CSS.
It now prefers `<root>/docs_public/` and falls back to the checkout path.

**Version stamping.**  `version_info.mt` was a gitignored generated file whose
`__PLACEHOLDER__` had long since been replaced, leaving a frozen `98c096e` that
nothing read; `bootstrap.sh` still rewrote it every run and `main.mt` imported
it for no reason.  Removed all three.  The version is `cli_help.VERSION`, an
authored constant, so a release build never consults git.

**Distribution.**  README install now documents the native archive (with the
gem marked deprecated); the gemspec description and post-install message mark
the gem deprecated.  `docs/build-guide.md` §10 documents the archive layout,
module-root resolution, the release commands, and building from the seed.  The
gemspec and the host tests are removed in phase 4.

### Analyzer memory (found while capping the fan-out)

A `mtc lint` run was exhausting RAM.  One `lint main.mt` measured **9,228 MiB**,
identical to `check main.mt` — the linter was innocent; the analyzer was the
consumer.  Per-file measurements isolated it: `lowering.mt` 2,322 MiB while
`analyzer.mt` was 73 MiB, so it was not closure size either.  Massif with
`--pages-as-heap=yes` attributed 61% of the 2.47 GiB peak to `String` builds in
`record_imported_constants`: the analyzer's exported `const_values` carried the
qualified imported aliases it had synthesized for folding, so every importer
re-prefixed them and the names compounded along the import graph (a 13k-line
file imports its way to millions of `<alias>.<name>` keys).

The fix splits the maps: `Analysis.declared_const_values` holds only the
module's own constants and is what the binding exports; `ctx.const_values`
remains the internal fold cache.  Measured after: `check main.mt`
**712 MiB in 6.6 s** (was 9,228 MiB / ~58 s), `lowering.mt` **274 MiB** (was
2,322 MiB), and lint matches check.  The recorded lint sweep drops from
**3:44 with 7 files timing out** to **39 s with 0 timeouts** (672 files).  The
host rejects a transitive `a.C`, which matches the narrowed export.  The
separate pre-existing gap — the self accepted *unknown* members on an imported
module (`a.NOPE`) — was closed in session 160.

### Parallelism cap

Every harness routes its worker count through `tools/lib/jobs.rb`
(`Jobs::MAX = 4`), `bootstrap.sh` and `release.sh` clamp `-j` at 4, and the gate
commands use `-j 4`.  The clamp warns when an explicit value is higher.  With
the memory fix above, the worst compiler-sized lint is ~700 MiB, so a 4-way
sweep stays around 3 GiB.

**Verification.**  The release build and smoke pass; two packagings of the same
inputs produce the same checksum (the first mismatch was a docs edit between
runs, not the archive).  The refreshed seed reaches the fixed point
(`stage2.c == stage3.c`), and a bootstrap through the fixed seed analyzes the
compiler at **3.6 GiB** instead of 12.3 GiB.  The recorded gates are re-recorded
on the fixed compiler and replay with no skips, including with `lib/` moved
aside; `test/mt` 85/0, `cli:parity` 227/227, `diag_parity` 501/0/0/3 of 504,
docs smoke host+self ok, and the guard ratchet after a reviewed baseline
refresh (126,602 code lines).

## Session 151 — streaming IR dump; the analysis' import-table lifetime

Continued the memory program on session 150's ranked list, but measured first and
found the listed target was mis-sized.

**The formatter was 69 MB, not 17 MB.**  Session 150's handoff ranked the IR
formatter's whole-dump `String` first at "~17 MB live / 16.8 MB at peak".  Three
probes against the recorded baseline (`lower main.mt` **885,460 KiB**) showed the
real cost and its cause:

| Probe | HWM |
| --- | --- |
| baseline (`format_program` then print) | 885,460 KiB |
| formatter skipped entirely | 816,440 KiB |
| formatter run **twice** | 955,092 KiB |
| output buffer pre-reserved to 16 MiB | 885,352 KiB |

So rendering costs **69 MB**, each pass *retains* it (two passes cost two), and
the accumulator is not the cause — the whole text is only 12.7 MB.  The retained
bytes are the per-line and per-expression scratch: `emit_line` built every line
with `strings.join_*`, `render_type` returned a fresh `String` per type, and
`indent_str` allocated per line.  The module even documented those buffers as
"intentionally leaked (arena-style)".

**The fix: write straight into the output buffer.**  `ir_formatter.mt` now has
`begin_line`/`end_line` plus append-only emitters; `render_expr` writes operands
in rendering order under `open_group`/`close_group` instead of joining a string
tree; `render_type` calls the new `types.append_qualified_type`, which the
string-returning `type_to_qualified_string` (now deleted — the formatter was its
only caller) used to wrap.  `write_program` is the CLI entry point and flushes to
stdout at a 64 KiB chunk boundary, so a dump never has to fit in memory;
`format_program` still accumulates for the in-language tests.  Output is
**byte-identical** (12,751,519 bytes on `main.mt`), and the guard's long-function
count stays at 2.

`lower main.mt` **885,460 → 817,668 KiB** (−66 MiB, −7.5%), roughly the whole
69 MB the probe attributed.  `check` (421 MiB) and `emit-c` (911 MiB) are
unchanged, as neither renders IR.

**Audit correction (same session).**  `tools/peak_rss.py` prints **KiB**
(`wait4` rusage), and the numbers above were carried into the Ledger and Handoff
as if they were MiB — so `lower` was recorded as "818 MiB" when 817,668 KiB is
**798 MiB**.  The audit re-measured every class and corrected the Ledger, which
also exposed that session 150's multi-file row used small files (see *Multi-file
commands*).

**A real defect the fix exposed: `Analysis.imported_modules` was a dangling
map.**  Session 150's last commit gated `imported_type_members` behind
`tooling_facts`, which silently disabled `prefer-struct-with` for imported
structs in **both** `lint` and `check`.  It re-recorded `lint.json` but left
`diag.json` stale, so `check` failed **27 rows** at HEAD (verified against an
unmodified HEAD build before touching anything).  Restoring the rule surfaced a
latent use-after-free:

`check_module_opts` stored a **by-value copy** of the loader's bindings map in
every `Analysis`, to keep it "address-stable".  A `Map` is `{buckets, len,
capacity}`, so the copy snapshots the bucket pointer; `set` frees and replaces
that array as the table grows, leaving every earlier analysis pointing at freed
memory.  Nothing read the field on the compile path, so it never fired — until the
linter resolved imported fields through it (`lint 3d_camera_fps.mt` segfaulted
nondeterministically; valgrind: *Invalid read of size 8 … 16 bytes inside a block
of size 64 free'd*, under `Map.set` ← `check_and_bind_module`).

Root fix: the loader heap-allocates the bindings map once in
`create_shared_bindings()` and every `Analysis` keeps that pointer; the snapshot
copy is gone.  `prefer_struct_with_fields` now resolves an imported type through
the binding table (alias → declaring binding → struct/union fields) instead of
the tooling-only map, so the rule no longer depends on a compiler-mode flag.
Valgrind is clean on the formerly crashing input, with both warnings restored.

**Verification.**  Bootstrap fixed point (`stage2.c == stage3.c`) + **22/0**;
`test/mt` **85/0**; CLI **227/227**; diagnostics **504/0**; lint **673/0**
(re-recorded: the six files that regain `prefer-struct-with`, verified as the only
delta); formatter **769 × 3 / 0**; `lower`/`emit-c` byte-identical; valgrind
**0 errors**; guard `--check --strict --ratchet` after the reviewed refresh
(129,335 code lines, +273 for the append-only emitters; long functions 2, dead
exports 2).

**Next.**  The remaining ranked targets are unchanged and re-quantified in the
Handoff: `String` buffers elsewhere, then `Vec[Type]` growth in `qualify_type`.

### RAM audit (session 151) — every known case, measured

All figures are peak **VmHWM**, via `tools/peak_rss.py` (which prints KiB) or
`/proc/<pid>/status`, serialized to keep ≤ 4 compiler instances.  Re-run with the
commands given; `M=projects/mtc/src/mtc/main.mt`.

**Single file — the compiler itself** (`main.mt`, a whole-program compile):

| Command | Peak | Wall |
| --- | --- | --- |
| `check main.mt` | **421 MiB** | 5.4 s |
| `lint main.mt` | **421 MiB** | 5.0 s |
| `lower main.mt` | **798 MiB** | 11.1 s |
| `emit-c main.mt` | **911 MiB** | 12.1 s |
| `build projects/mtc` | **950 MiB** | 28.5 s |

**Single file — heavy individual sources** (not whole-program: these compile in
isolation, so their peaks are much lower than `main.mt`'s graph):

| Source | `check` | `lower` |
| --- | --- | --- |
| `lowering/lowering.mt` (1.0 MB) | **197 MiB** / 13.9 s | **286 MiB** / 3.5 s |
| `semantic/analyzer.mt` (492 KB) | **65 MiB** / 2.1 s | **81 MiB** / 0.6 s |
| `c_backend/c_backend.mt` (334 KB) | **56 MiB** / 1.3 s | **60 MiB** / 0.5 s |
| `lsp/navigation.mt` (252 KB) | — | **198 MiB** / 1.8 s |
| `lsp/completion.mt` | — | **211 MiB** / 1.9 s |
| `sexpr.mt` (96 KB) | — | **94 MiB** / 0.7 s |

**Multi-file — the region costs ~2× a heavy file.**  *These figures predate the
session-152 file-count gate and are kept as the record the gate was derived
from; the shipped numbers are in [Region gate](#region-gate--the-follow-up-measured-and-fixed)
below.*  The per-file heap region
(bump allocator, freed all at once) cannot reuse released memory, so it inflates
the peak instead of only bounding retention:

| Case | Peak | vs single file |
| --- | --- | --- |
| `check M M` (same file twice) | **946 MiB** | **2.24×** of 421 MiB |
| `lower M projects/mtc/src/mtc/sexpr.mt` | **1,407 MiB** | **1.76×** of 798 MiB |
| `check projects/mtc` (191 files) | **961 MiB** | — (whole tree) |
| `lint` 16 heaviest files | **949 MiB** | — |
| `lower` 8 heaviest files | **1,412 MiB** | worst measured case |
| `emit-c` 8 heaviest files | **1,655 MiB** | **worst measured case overall** |
| `check` 32 alphabetically-first files | **223 MiB** | small files only |

**Test suites** (in-process compiler per file):

| Suite | Peak | Wall |
| --- | --- | --- |
| `test test/mt` (85 files) | **100 MiB** | 9.2 s |
| `test projects/mtc` (22 files) | **963 MiB** | 76.1 s |

**LSP** (one server, `initialize` → `didOpen` → `semanticTokens/full`):

| Document | Peak |
| --- | --- |
| idle after `initialize` | **8 MiB** |
| `semantic/analyzer.mt` | **99 MiB** |
| `lowering/lowering.mt` | **385 MiB** |
| `+ lsp/completion.mt` in the same session | **480 MiB** |

`tools/lsp_soak.rb` reports 30–38 MiB across 200 cycles because its fixture is
small; on a compiler-sized document the same server reaches 385 MiB.  The soak's
value is the *slope* (15.0 KB/cycle least-squares at 200 cycles, no positive
trend), not its absolute RSS.

**Why the worst cases are not in the Ledger's old rows.**  Session 150 measured
`check projects/mtc` and `lower`/`emit-c` on alphabetically-early files, which
are the compiler's small modules.  The flatness conclusion was right; the
absolute numbers understated the heavy-file case by ~4×.  The practical rule:
**`emit-c` over a handful of the heaviest sources is the memory worst case
(1.6 GiB), not a whole-tree `check` (0.96 GiB)**.  Note that "heaviest" means the
largest *compile*, which tracks the import graph, not the source bytes: `main.mt`
is 158 KB and peaks at 798 MiB while the 1 MB `lowering.mt` peaks at 286 MiB.

**Open follow-up (not done).**  The region is gated on `source_files.len() > 1`
(`main.mt:1322`, `:2239`; `lower_one_path`/`emit_c_one_path` take
`multiple and not sexpr`), so listing a heavy file twice costs 2.24× even though
the second pass reuses nothing.  The retention it buys is real (~34 MB/file), but
on a heavy file the *inflation* (up to +600 MiB) exceeds what it reclaims.  A
size-aware gate — region only for files below some threshold, or a per-file
`release_all()` between files instead of one region per file — would keep the
flatness without paying 2× on the few files that dominate the peak.  **CLOSED —
see *Region gate (session 152)* below.**

## Session 150 — IR type handles, arena ownership, phase release

Continues session 149's memory program: the IR type-handle/arena refactor, not a
parity defect.  Working baseline reproduced first, so the numbers below are the
same quantity as session 149's: `check main.mt` **626,288 KiB**, `lower`
**1,316,716 KiB**, `emit-c` **1,363,920 KiB** (HWM via `wait4` rusage);
`size_of` is `Type` 72 / `ir.Expr` 168 / `ir.Stmt` 144 B.

**Meter.** `/usr/bin/time` is not installed on this host; `tools/peak_rss.py`
prints `hwm=<KiB> wall=<s> rc=` from `wait4` rusage — the same quantity as
VmHWM, so the numbers stay comparable with session 149's.

**Type interning machinery (inert).** `semantic/types.mt` gains `type_hash`
(structural FNV-1a), `type_identical`, and `TypeStore` (`entries` + a
`hash -> ids` bucket map, confirmed with `type_identical`).  Identity is
deliberately *stricter* than `type_equals`: that predicate treats
`Option[T]`/`std.option.Option[T]` and a matching `ty_imported` as equal because
assignment is allowed between them, but they **render** differently, so
interning on it would silently rewrite every IR dump and generated C type.
`ir.Program` gains `type_table` and `arena`; `ir.release` frees the arena and is
idempotent across the program's value copies.  `lower()` creates one store per
compilation and threads it through `LoweringContext.types` exactly as
`program_returns`/`program_async` already are — no module-level mutable store.

Interning is **non-recursive**: one handle names a whole type and its children
stay inline in the stored value, so `ptr[ptr[int]]` costs one entry, not three.

Verified inert: examples and `test/mt` fixtures lower byte-identically, and the
three self-referential compiler sources differ only by the new declarations.
Dev suite **22/0** (three new interning tests, including the
rendering-distinctness case); guard `--check` ok; memory unchanged.  `lower
main.mt` **1,320,504 KiB**.

### The multi-file command leak (found while measuring this session)

An unrelated whole-program defect surfaced first and was fixed before the IR
work: **`check`, `lint`, `lower` and `emit-c` retained every file's compilation
until process exit.**  Each source operand builds a whole `loader.Program` — the
AST plus an `Analysis` carrying ~30 maps plus the import bindings — and
`Program.release()` frees only the `Vec` *buffers*: an `Analysis` has no
`release`, so its maps, the AST nodes and the bindings map were leaked per
file.  Measured retention was **~34 MB per file**: 32 × `completion.mt` peaked
**3.7 GB** against **132 MB** for one, and `check projects/mtc` (191 files)
peaked **15.2 GB**.  A full-tree `check` of all 798 `.mt` files was the reported
**25 GB**.  The per-file peak was always correct, which is why the single-file
Ledger rows never showed it.

The fix scopes each file with a heap region — the pattern
`test_cli.build_runner_file` already used for test builds — through one
`FileRegion` helper in `main.mt`:

- **`begin_file_region` / `end_file_region`** (`main.mt`).  The Region lives in
  the caller's frame and is written through a pointer: the allocator's
  active-region registry holds `&state.region`, so returning the struct by value
  left it pointing at a dead temporary (`heap.must_alloc out of memory` on the
  first multi-file run).  This helper exists for exactly that trap.
- **Gated on the file count.**  A region is a bump allocator: it frees
  everything at once and cannot reuse anything released inside it, so for a
  single file the abandoned temporaries land in the peak (**measured 2x**:
  `check main.mt` 628 → 1,289 MiB).  `check`/`lower`/`emit-c`/`lint` and the
  compile-fail fixtures therefore scope only when the command has more than one
  file, which keeps every single-file Ledger row at its recorded value.
- **Lint's `--timings` profile** outlives the file (the entries print after the
  whole run), so `create_heap_profile` now pre-reserves its three phase vectors
  and the profile is created *before* the region: an existing libc allocation
  grows through `libc.realloc` and is never captured.  The timing entry itself
  (its path `String`, the caller's entries vector) is built after the region is
  gone.  `lint_file_scoped` is the region-scoped half; `LintScan` carries only
  counts and a duration back.
- **Compile-fail fixtures** (`test_cli`) return a `CompileFailOutcome` instead of
  borrowed text, so nothing points into the freed region when the message is
  built.

`std/mem/heap.mt` also gained **in-place region growth** (`resize_payload` extends
the block's most recent allocation instead of abandoning a copy) and the
`region_max_block_bytes` cap was tried and reverted: the peak is live analyzer
data, not abandoned vector copies, so neither moved it.

**Measured.** `check`/`lint`/`lower`/`emit-c` are now flat in the file count:

| Command | Files | Before | After |
| --- | --- | --- | --- |
| `check` | 1 / 32 / 191 (tree) | 84 MB / 1,151 MB / **15,204 MB** | 84 MB / 272 MB / **1,300 MB** |
| `lower` | 1 / 8 | 151 MB / 1,047 MB | 150 MB / 346 MB |
| `emit-c` | 1 / 8 | 146 MB / 1,018 MB | 146 MB / 317 MB |
| `lint` | 1 / 16 | 84 MB / 829 MB | 84 MB / 256 MB |

Single-file peaks are unchanged from the Ledger (`check` **628,320 KiB**, `lower`
**1,321,620 KiB**, `emit-c` **1,368,668 KiB**), and every single- and multi-file
`check`/`lint`/`lower`/`emit-c` output is **byte-identical** to the pre-change
compiler.  Three genuinely dead declarations found by the guard were removed
(`flow_type_at_position`, `is_definitely_non_str`, and the baseline refresh that
`TypeId` needs until the next step consumes it).

**Verification.** Bootstrap fixed point holds (`stage2.c == stage3.c`) + dev
suite **22/0**; `test/mt` **85/0**; CLI **227/227**; diagnostics **504/0**; lint
**673/0**; formatter **775×3/0**; examples **49/49**; valgrind **0 errors** on
the multi-file region path; guard `--check --strict --ratchet` ok after the
reviewed refresh.

### Boxing the widest `Type` arm

The planned first step was the IR `TypeId` handle, but Massif on `lower main.mt`
showed the boxed IR nodes were only **9.3%** of the peak (129 MB) while
`Vec[Type]` growth alone was **18.2%** (253 MB) — the type representation pays
in the analyzer's ~40 maps, every IR node and every type-argument vector, and
there are ~1,525 IR construction sites to touch for the handle.  Shrinking
`Type` first buys more for far less churn: a variant's size is its *widest*
arm, and `ty_function` (two spans, a pointer, a `str`, two bools) was 56 bytes,
so every one of the 21 arms cost 72 bytes.

`FunctionType` is now a boxed payload (`ty_function(payload: ptr[FunctionType])`)
with `types.function_type(...)` as the only constructor — the same shape session
149 gave `ty_variant_arm_payload`.  `Type` **72 → 64 B**, `ir.Expr` **168 →
152 B**, `ir.Stmt` **144 → 136 B**, `ir.Function` 144 → 136, `ir.Param` 112 →
104, `ir.Field` 88 → 80.

| Command (`main.mt`) | Before | After |
| --- | --- | --- |
| `check` | 628 MiB | **606 MiB** |
| `lower` | 1,322 MiB | **1,258 MiB** |
| `emit-c` | 1,369 MiB | **1,307 MiB** |

The remaining arms (`ty_named` 48 B is now the widest, then `ty_event`,
`ty_imported`, `ty_tuple`, `ty_generic`, `ty_dyn`) are NOT boxed yet: doing so
was attempted and reverted, because **lowering cannot dispatch a `match` on a
`Type` reached through an `as`-bound payload pointer** — `match requires known
type, got Type_ty_named` (`semantic/types.mt` lowers fine, but any module whose
`Type`-typed value flows that way aborts).  That pre-existing limitation is the
blocker, and it reproduces on unmodified sources; fixing it is the prerequisite
for the remaining boxing (and for the `TypeId` step, which has the same
shape).  Boxing also required `ty_function`'s 51 match arms to read their fields
through `payload` (`let x_ft = unsafe: read(x.payload)`), including nested
`Type.ty_function as fb:` arms.

**Correction (same session): there was no lowering limitation.**  The apparent
`match requires known type, got Type_ty_named` abort was a *conversion* gap, not
a compiler bug: the **test tree** still constructed the inline arm, so the
dev-suite build failed with `has no member named 'name'`, and the failing build
masked itself as a lowering error.  Converting the tests too (1 construction, 4
arms) removed it, and the probe that "reproduced on HEAD" only ever failed
because it called a constructor that did not exist yet.

So all nine wide arms are boxed after all, in three commits:

| Arm | Struct | Constructors | Match arms |
| --- | --- | --- | --- |
| `ty_function` | `FunctionType` | 41 | 51 |
| `ty_named` | `NamedType` | 72 | 138 |
| `ty_imported` | `ImportedType` | 57 | 147 |
| `ty_generic` | `GenericType` | 185 | 161 |
| `ty_event` | `EventType` | 8 | 12 |
| `ty_dyn` | `DynType` | 6 | 14 |
| `ty_dyn_vtable` | `DynVtableType` | 4 | 9 |
| `ty_opaque` | `OpaqueType` | 6 | 26 |
| `ty_tuple` | `TupleType` | 7 | 29 |

`Type` **72 → 24 B**, `ir.Expr` **168 → 72**, `ir.Stmt` 144 → 96, `ir.Function`
144 → 96, `ir.Param` 112 → 64, `ir.Field` 88 → 40.

| Command (`main.mt`) | Session start | After `ty_function` | **Final** |
| --- | --- | --- | --- |
| `check` | 628 MiB | 606 MiB | **513 MiB** |
| `lower` | 1,322 MiB | 1,258 MiB | **957 MiB** |
| `emit-c` | 1,369 MiB | 1,307 MiB | **1,003 MiB** |

`type_identical` crossed the 200-line limit from the added deref lines, so its
13 aggregate arms moved into `identical_aggregate_arm` (the 8 scalar arms stay
in the dispatcher); `reserved_name_fixes` (no callers) was deleted.  The
mechanical `let x_bp = unsafe: read(x.payload)` idiom adds ~580 lines, which is
a deliberate structural cost of boxing — the refreshed baseline records it.

**Verification.** Bootstrap fixed point holds; dev suite **22/0**; `test/mt`
**85/0**; CLI **227/227**; diagnostics **504/0**; lint **673/0**; formatter
**775×3/0**; examples **49/49**; valgrind **0 errors**; `lower`/`emit-c` output
**byte-identical** to the pre-change compiler on examples, `test/mt` and
`analyzer.mt`; guard `--check --strict --ratchet` ok after the reviewed refresh
(2 functions ≥ 200 lines — the pre-existing `binding_at` exception — and the
duplication baseline carries the deref idiom).

### Re-profile: `TypeId` is not worth it; the analyzer builds tooling-only facts

Before starting the planned `TypeId` handle, a live-heap profile (Massif, *not*
`--pages-as-heap`, which counts reserved pages and reported a misleading
1,034 MB) put the `lower main.mt` peak at **834.6 MB live** (HWM 957 MiB, the
difference being allocator fragmentation).  The breakdown:

| Live at peak | Share |
| --- | --- |
| `String` buffers (`ubyte` growth) | 109.5 MB (13.1%) |
| `Vec[Type]` growth | 82.3 MB (9.9%) |
| `ir.Expr` nodes | 50.6 MB (6.1%) |
| `ir.Stmt` growth | 47.9 MB (5.7%) |
| `resolved_expr_types` map | 37.5 MB (4.5%) |
| `imported_type_members` map | 29.2 MB (3.5%) |
| `functions` (`FnSig`) map | 23.1 MB (2.8%) |

Against those numbers `TypeId` would save only **~40 MB (4.8%)** — 14 MB of
`ir.Expr`, 10 MB of `ir.Stmt`, 16 MB of the map — for ~3,000 call-site edits.
With `Type` already at 24 B it is no longer the best lever, so the handle stays
unstarted.

The profile instead surfaced a **plain defect**: `imported_type_members` was
collected on *every* compile, but only the linter and the LSP ever read it
(`prefer-struct-with`, completion, inlay hints, navigation) — lowering and the C
backend never touch it.  Session 149's `tooling_facts` switch exists for exactly
this, so the map is now built behind it:
`imported_type_members = if ctx.tooling_facts: collect… else: <empty map>`.

`check` **526 → 421 MiB** (−20%), `lower` **980 → 865 MiB** (−12%), `emit-c`
**1,027 → 910 MiB** (−11%).  `lint` already ran with `tooling_facts` off, so
`prefer-struct-with` never fired there before this change either (verified with
a probe on both sides); the linter's `--fix` path and the LSP keep facts on and
are unaffected — LSP conformance stays **37/37** and `lsp_parity` records **88
requests** with zero timeouts.

## Session 149 — whole-program memory reduction

Committed `01a5408` (16 files).  Session 142 removed the analyzer's const-map
blow-up and the fan-out cap; this session attacked the remaining whole-program
pipeline on `projects/mtc/src/mtc/main.mt`: **check 720 MiB, lower 3,571 MiB,
emit-c 3,631 MiB**.  The work was measured step by step with `VmHWM` sampling
and Massif (`--pages-as-heap=yes`, one process at a time):

- **Compiler-mode analyzer facts.**  `semantic/analyzer.mt` has a
  `tooling_facts` switch; `main.mt` clears it for `check`, `lower`, `emit-c`,
  `build`, `run` and `lint`.  The seven maps only the LSP consumes
  (`flow_types`, `local_decl_types`, `destructure_types`, `arm_binding_types`,
  `callable_value_sites`, `resolved_call_kinds`, `member_receiver_types`) are
  then not populated.  The LSP and the in-language semantic tests keep the
  default (enabled).  check 720→684 MiB; lower/emit 33–50 MiB.
- **Largest `Type` variant boxed.**  `ty_variant_arm_payload` now stores
  `ptr[VariantArmPayload]`; `Type` **104→72 B**.  check 684→611 MiB; lower
  3,538→3,258 MiB.
- **Widest IR expression boxed.**  `expr_reinterpret` stores
  `ptr[ReinterpretExpr]`; `ir.Expr` **328→232→168 B**, `ir.Stmt` **176→144 B**.
  lower 3,258→3,194 MiB; emit 3,297→3,235 MiB.
- **Massif found the dominant leak.**  `is_cross_module_function_async` rescanned
  every module's declarations and allocated a `qualified_c_name` string per
  candidate on every cross-module call: **682 MB, 20% of the lower peak**.  A
  `program_async` map is now built once beside `program_returns` in
  `collect_program_returns` and threaded through `LoweringContext`; the lookup
  is a map hit.  lower **3,194→1,277 MiB** (25→12 s); emit-c
  **3,235→1,331 MiB** (26→13 s).

Final: **check 611 MiB / 6 s, lower 1,277 MiB / 12 s, emit-c 1,331 MiB /
13 s** — lower/emit −64%, roughly 2× faster.  A second Massif pass over the
new ~1.28 GiB peak has no single hotspot: `Vec[types.Type]` growth ~259 MB,
`String` appends ~89 MB, IR `Stmt` vectors ~78 MB, lexer tokens ~75 MB.

**Verification.**  Self tests **22/22**; `test/mt` **85/85**; bootstrap fixed
point (`stage2.c == stage3.c`, `tools/bootstrap.sh --fast`); LSP
conformance **37/37**; refactor guard `--check` ok; `git diff --check` clean.

**Next.**  The planned structural step is an interned type handle (`TypeId`) for
IR nodes (and then the analyzer maps), an arena-owned `ir.Program`, and phase
release (AST/analysis/IR/C before `cc`); the long-term shape is per-module or
per-function lowering/codegen with a global type table.  Reference models:
rustc's `Ty<'tcx>`/`CtxtInterners`, query system and codegen units; Zig's
InternPool (`u32`), Sema arena and per-function AIR; Odin's per-thread
permanent/temporary arenas and direct LLVM emission.  Operational warning: the
seven-process OOM was the pre-fix `sexpr lower -j 16` fan-out (see *Memory
incident (operational)*); keep at most **4** compiler instances and run one LSP
probe server set at a time, under a memory cap, sweeping orphans.

## Session 148 — aliased enum-member hover

Hovering `b3_dynamicBody` in `examples/box3d/single_box.mt` line 20 returned
nothing.  `std.box3d` re-exports the external enum through a type alias
(`public type BodyType = c.b3BodyType`); the hover dispatch only tried the
enum-member path when the receiver name itself was in `static_member_types` /
`member_names`, which an alias name is not.  The imported-enum fallback also
scanned only the document's **direct** imports, so it could not see the
transitive `std.c.box3d`.

`resolve_cursor` now tries `resolve_aliased_enum_member` for a type-name
receiver: it resolves the receiver through the alias module's analysis (the
loaded program's analysis when available, else one cached module load), follows
the resolved type's `owner_module`, and scans the declaring module's AST for
the enum/flags member.  This covers `alias.Type.member`, a same-file alias to
an imported enum, and transitive imports.  The underlying type is rendered as
declared (`b3_dynamicBody: b3BodyType = 2`) with `*From std.c.box3d*`; the
location stays dropped for the imported declaration, matching the direct
`alias.Enum.member` path.  Non-enum type receivers pay a map lookup and fall
through unchanged.

**Verification.** New conformance case `hover/aliased-enum-member` (a public
enum behind a module alias and a same-file alias); suite **37/37**.  Dev suite
**22/0**; bootstrap fixed point + **22/0**; `test/mt` **85/0**; valgrind **0
errors**; soak **74.9 KB/cycle raw / 7.9 LS**; goldens CLI **227/227**,
diagnostics **504/0**, lint **673/0**, formatter **775×3/0** (lint/format
re-recorded for `navigation.mt`); guard `--check --strict --ratchet` after the
reviewed baseline refresh (**127,929** code lines; 6,470 duplicated / 896
clusters; 32 unused + 6 test-only; tests 22/85).

## Session 147 — non-text receiver completion and extension activation

Closed the two optional items from the session-146 handoff.

**Completion after a non-text receiver.**  A trailing dot (`read(p).`,
`make().`, `arr[0].`) was a parse error that discarded the receiver (the
initializer became an `ErrorExpr`), so no analyzer fact existed and completion
fell back to the global bucket.  `parse_postfix` now reports the same error but
recovers with an empty-name `MemberAccess` carrying the receiver: it reports,
advances to the sync point, builds the node, then rewinds to the dot/error
token and clears the panic so the enclosing statement keeps the node instead
of substituting its `ErrorExpr`.  `resolve_member_access` treats an empty member
as an incomplete access: it infers the receiver, records
`member_receiver_types` at the dot (the hover fact), and returns without a
member check.

Completion looks up that fact at the dot (or the typed member's start) and
answers fields/methods from the receiver type when the text chain cannot
resolve it; a type receiver (`Type[...]`, `alias.Type`) keeps its static-member
path via `type_receiver_known`.  `typed_receiver_completions` factors the
imported → value → method-fallback chain shared with the text receiver path.
The new conformance case `completion/incomplete-dot-receiver` covers a call, a
plain value, an index expression and a type receiver; the in-language
`test_incomplete_dot_records_non_text_receiver_type` pins the analyzer fact and
the typed completion output.

**Extension activation.**  `bindings/vscode/package.json` now activates on
`onLanguage:milk-tea` as well as `onDebug:milk-tea`.  The extension source lives
in this repo under `bindings/vscode` (`dist/` and the `.vsix` are gitignored
build artifacts), so the earlier "separate repo" note was stale.

**Verification.**  Full bootstrap fixed point + **22/0**; dev suite **22/0**;
`test/mt` **85/0**; LSP conformance **36/36**; valgrind **0 errors**; soak
**76.0 KB/cycle raw / 42.7 LS** at 200 cycles; CLI **227/227**, diagnostics
**504/0**, lint **673/0**, formatter **775×3/0** (lint/format re-recorded for
the changed compiler sources); guard `--check --strict --ratchet` after the
reviewed baseline refresh (**127,821** code lines; 6,470 duplicated / 896
clusters; 32 unused + 6 test-only; tests 22/85).  The parser recovery keeps one
parse error per trailing dot, so the CLI and diagnostics goldens are unchanged.

## Session 146 — output diagnostics: caret length and warning anchors

Closed the output-diagnostic batch.  `print_program_diagnostics` now renders
`^` plus `~` for every column after the first when the diagnostic carries a
length, matching the archived host's `ErrorFormatter`; the build/run sema block
previously ignored `rd.length` (the `check` renderer already honored it).

The five positionless linter rules now carry real anchors:

- `duplicate-if-condition` — the duplicate condition expression's own
  line/column/length (`a == 1` in `else if a == 1` anchors at `a`).
- `redundant-else` — the `else` keyword (`else_column`, length 4).
- `loop-single-iteration` — the loop statement's column; `while` keeps the
  parser's keyword length (fallback 5), `for` uses 3.  A `for` anchors at its
  first binding because both the self parser and the host's `ForStmt` do.
- `redundant-null-check` — `nullcheck.Diag` now carries the branch condition;
  the linter computes the host's `condition_span` (the source `if`/`else if`
  keyword-to-colon span) and falls back to the expression span.
- `unreachable-code` — CFG nodes built from expression statements carry
  column 0; `unreachable_column` now falls back to `statement_column`
  (expression column, then the first non-space source column), so `helper()`
  after a `return` reports `6:5` instead of `6:0`.

The constructor-field column was re-adjudicated, not changed: the self anchors
`unknown field` / `field ... expects` at the construction expression (e.g.
`Foo` in `let x = Foo(bad = 1)`), which names the offending construction.  The
archived host's declaration anchor came from its error-node stack and is less
precise; with host parity retired there is no reason to regress it.  Recorded
under *Deliberate differences*.

**Verification.** Dev suite **22/0**; bootstrap fixed point + **22/0**;
`test/mt` **85/0**; diagnostics replay **504/0** (two re-recorded rows: the
`loop-single-iteration` columns 0 → 16 for the two `inline for` sites in
`examples/reflection_advanced.mt`, matching the host's `ForStmt.column`);
CLI **227/227** (one re-recorded caret row: the `emit-c-external` parse error
now renders `^~~~~~~`); lint **673/0** (the fixture was refreshed: session
145's LSP edits had left 25 stale rows and `projects/mtc/src/mtc/lsp/refresh.mt`
unrecorded); formatter **775×3/0** (same stale-row refresh, including
`refresh.mt`); guard `--check --strict --ratchet` after the reviewed baseline
refresh (**127,752** code lines; 6,470 duplicated / 896 clusters; 32 unused +
6 test-only; tests 22/85).  `cli_parity` and `format_parity` now use a
spawn/wait capture instead of Open3: its reader threads trip a Ruby 4.0 VM
teardown segfault (caught once as a post-summary rc 139), and the sibling
sweeps already use spawn.  The in-language linter tests pin the new spans
(duplicate 13, `else` 5/4, `while` 5/5, `for` 9/3, null-check 12/9,
unreachable expression 5/6).  No LSP or runtime code changed, so the valgrind
and soak meters were not re-run.

## Session 145 — LSP conformance and protocol work (phases 0–5)

Added the spec oracle for the LSP enhancement program and closed the position
encoding P0.  Phase 0 changed no compiler code; phase 1 changed only the LSP
subsystem and its unit test.

**Harness.** One standalone Ruby stdio client (`Content-Length` JSON-RPC,
buffered reads with deadlines, server→client requests answered, process groups
reaped, `RLIMIT_AS` capped at the project's 20 GB binary-testing rule).  26
cases seeded from `docs/lsp-enhancement-plan.md` §5, with explicit assertions:
the UTF-16 row is split per boundary (semantic token, diagnostic, hover,
rename, inlay hint, selection, incremental `didChange`) and completion is split
into docs and item preservation.  Options: `--bin`, `--only`, `--timeout`,
`--json`; exit 1 on any failure.  `--bin` takes a wrapper, so a focused valgrind
drive is possible, but the existing `valgrind_lsp` corpus drive stays the
memory instrument (26 cold valgrind startups buy less than one long session).

**Gate.** `lsp_conformance` is a hard tier-2 gate in the `lsp` area
(`ruby tools/lsp_conformance.rb --bin build/stage2/mtc`); `tools_check` already
syntax-checks it through the `tools/*.rb` glob.  The gate is **red on purpose**
until phases 1–4 land — the failing set is the work list, not a regression.

**Baseline (23.8 s seed dev build; fresh dev suite 22/0):** 3 pass / 23 fail.
Passing: ASCII ranges/tokens unchanged, `textDocument/diagnostic`
full/unchanged, exit-after-shutdown.  Failing, matching the session-144 audit:
all seven UTF-16 cases; `quickfix` capability and returned action kind;
completion-resolve docs and preserved item; `willRenameFiles` response/import
rewrite; multi-root add/remove; watched-file registration; workspace-diagnostic
scope and refresh; `publishDiagnostics.version`; pre-init/duplicate-init/
post-shutdown codes; exit status without shutdown; stale `$/cancelRequest`.

### Phase 1 in the same session — position encoding

`initialize` now reads `capabilities.general.positionEncodings`: it advertises
`utf-8` when the client offers it (the server's byte columns stay the wire
format), otherwise the LSP default UTF-16, and sets
`Workspace.position_encoding_utf16` for both boundaries.

**Incoming.** `position_byte_offset_in` routes to
`utils.position_to_byte_utf16`/`position_to_byte_utf8`; position params,
selection ranges, range formatting and inlay-hint ranges share it.
`didChange` applies each edit against its own in-progress buffer through the
same decoder — the scalar `line_char_to_byte` and `is_cont_byte` are gone, so an
astral edit lands at the UTF-16 offset the client meant.

**Outgoing.** `utils.byte_to_utf16_column` plus the line-start map cached in
every `TextCacheEntry` (`utils.build_line_starts`/`line_at_index`) make a
conversion O(line length); `output_character_in`/`output_character` are the
shared helpers.  The audit converted semantic tokens (one line split per pass),
diagnostics, hover and definition locations, highlight, references, rename,
code actions, linked editing, selection, document and workspace symbols, inlay
hints, type and call hierarchy, and document links.  Code lens, formatting and
on-type formatting are line-based or echo the client's range.  The semantic
token cache records its column encoding, so a cached UTF-8 pass is never
replayed to a UTF-16 client.

**Tests and verification.** The conformance suite grew to 29 cases: UTF-8
negotiation, document highlight and references joined the seven UTF-16 cases
and the ASCII anchor.  `lsp_conformance` is **13 pass / 16 fail**; the
remaining failures are the phase 2–4 list.  `lsp_utils_test.mt` covers both
decoders, `byte_to_utf16_column` and the line-start map.  ASCII endpoint
parity against the pre-change recording is **88/88 entries, 0 differ**.
Seed dev build; dev suite **22/0**; bootstrap fixed point + **22/0**;
`test/mt` **85/0**; valgrind **0 errors**; soak **76.0 KB/cycle raw / 19.5 LS**
at 200 cycles; guard `--check --strict --ratchet` after the reviewed baseline
refresh (**126,855** code lines; 6,451 duplicated / 904 clusters; 32 unused +
6 test-only exports; tests 22/85).

### Phase 2 in the same session — conformance fixes

The `codeAction` capability and both action emitters use the spec spelling
`quickfix`.  `completionItem/resolve` reads `data.uri`/`data.name`, scans
keyword/modifier/indented declarations and contiguous `##` blocks, falls back
to the workspace index only for non-local items, and adds `documentation` to
the original item instead of rebuilding it.

The message loop now enforces lifecycle state: `-32002` before initialize,
`-32600` for a duplicate initialize and every post-shutdown request, exit
status 1 without a prior shutdown, `serverInfo`/`experimental` in the
initialize result, and document-version tracking for `publishDiagnostics` and
workspace diagnostics.  `$/cancelRequest` is deliberately ignored and the
stale id set is removed (the synchronous loop cannot cancel in-flight work).

The phase also fixed the semantic-token cache's key churn: an entry is updated
in place on each document version, and removal/clear releases the map-owned
key as well as the entry's strings and data.

**Verification.** The conformance suite is **30 cases / 24 pass**; the six
remaining failures are phase 3–4.  ASCII endpoint replay against the
pre-phase-2 recording has exactly five intended differences (capability
spelling, initialize `serverInfo`/`experimental`, two code actions, workspace
diagnostic version).  Dev suite **22/0**; bootstrap fixed point + **22/0**;
`test/mt` **85/0**; valgrind **0 errors**; soak **74.0 KB/cycle raw / 13.7 LS**
at 200 cycles.

### Phase 3 in the same session — file and workspace operations

`workspace/willRenameFiles` is now a real request: it is dispatched with its
id and answers a `WorkspaceEdit` that replaces the old module path token in
every indexed importer (open buffers included), or `null` when no import
matches; the index entries move afterward, and the legacy notification form
moves the index without writing an id-null response.

Multi-root is implemented: `initialize` maps `workspaceFolders` into
`Workspace.roots` (falling back to `rootUri`/`rootPath`), every folder
contributes module and workspace-symbol walk roots, labels use the first root,
and `didChangeWorkspaceFolders` updates the set and re-roots the caches/index.

The invalid `workspace.didChangeWatchedFiles` capability is gone.  When the
client advertises dynamic registration, `initialized` sends
`client/registerCapability` for `workspace/didChangeWatchedFiles`; the handler
invalidates diagnostics, semantic tokens, definition/reference entries and
reindexes the changed paths.

**Verification.** Conformance **30 cases / 28 pass**; the only red cases are
the phase-4 workspace-diagnostic scope and refresh.  Bootstrap fixed point +
**22/0**; `test/mt` **85/0**; valgrind **0 errors**; soak **70.9 KB/cycle raw /
39.6 LS** at 200 cycles.  ASCII endpoint replay has six intended phase 2–3
differences (quickfix capability, workspace capability, initialize, two code
actions, workspace-diagnostic version) and no others.

### Phase 4 in the same session — pull diagnostics

`workspace/diagnostic` now reports the indexed workspace instead of only open
documents: it walks up to 500 indexed `.mt` files, appends open documents the
index has not seen, reuses the per-document fingerprint cache, and carries
versions for open documents.  `initialize` reads
`workspace.diagnostics.refreshSupport`; after `didChange`, configuration,
workspace-folder and watched-file changes the server sends
`workspace/diagnostic/refresh` when the client advertised it.  Push-only
clients keep the edited document's diagnostics; dependent open documents are
not proactively republished and update on their next edit, save or pull.

**Verification.** Conformance **30/30**, the gate is green.  Bootstrap fixed
point + **22/0**; `test/mt` **85/0**; valgrind **0 errors**; soak **75.6
KB/cycle raw / 16.2 LS** at 200 cycles.  ASCII endpoint replay still has only
the six intended phase 2–3 differences, with the workspace-diagnostic response
now covering the indexed workspace.

### Phase 5 in the same session — optional features

`documentRangeFormattingProvider.rangesSupport` is advertised and
`textDocument/rangesFormatting` formats each requested range independently,
returning one edit per changed range.  A shared `lsp/refresh.mt` sends
`workspace/{diagnostic,codeLens,semanticTokens,inlayHint}/refresh` after
content/configuration/folder/watched changes when the corresponding client
`refreshSupport` flag is set.

`workspace/diagnostic` and `workspace/symbol` honor client work-done and
partial-result tokens: diagnostics stream one document per `$/progress`
notification (final response empty), symbols send one partial array, and
begin/end bracket both.  No server-created progress token is needed; the work
is request-scoped, so `window/workDoneProgress/create` is not used.
`inlineCompletion`, `textDocumentContent`, `moniker`, `inlineValue`,
`documentColor` and notebooks remain intentionally unadvertised.

**Verification.** Conformance **35/35**, gate green.  Bootstrap fixed point +
**22/0**; `test/mt` **85/0**; valgrind **0 errors**; soak **68.9 KB/cycle raw /
5.7 LS** at 200 cycles; release archive and clean-path smoke green.  ASCII
endpoint replay has seven intended differences (the phase 2–3 set plus the
range-formatting capability object) and no others.

**Next.** No active LSP work; the program is complete.

## Session 144 — LSP conformance audit and enhancement plan

Audited the native LSP against the LSP 3.18 meta-model and live probes on
`build/stage2/mtc` (0.4.26).  No code changed; the durable output is
`docs/lsp-enhancement-plan.md`.

**Coverage.**  42 of 54 client→server requests are dispatched and 30 capability
keys are advertised.  Every core editor feature is present; missing items are
mostly auxiliary (`rangesFormatting`, file-create/delete operations, `moniker`,
`inlineValue`, `documentColor`, notebooks, and the 3.18 `inlineCompletion` /
`textDocumentContent` additions).

**Verified defects (P0).**

- **UTF-16 positions:** incoming positions are decoded correctly, but every
  emitted range is a UTF-8 byte column (semantic-token length for `"😀"` is 6
  instead of 4), and `didChange` counts scalars, so an astral edit lands at the
  wrong offset.
- **`codeAction` kinds:** `quickFix` instead of `quickfix`, so the standard
  Quick Fix filter does not match.
- **`workspace/willRenameFiles`:** it is a request returning `WorkspaceEdit |
  null`; the server dispatches it without an id and never responds (probe:
  timeout), and it does not compute import rewrites.
- **Completion resolve:** `collect_doc_text` searches for a line starting with
  the bare name (never matches `function foo`), and the resolve response
  rebuilds only `label`+`documentation` when docs are found.

**P1:** multi-root is advertised but `Workspace` has one root;
`workspace/didChangeWatchedFiles` is in the wrong capability and is never
dynamically registered; `workspace/diagnostic` reports open documents only and
never sends `workspace/diagnostic/refresh`; the lifecycle lacks
initialized/shutdown state and the exit-code rule; `$/cancelRequest` leaves
stale ids that can cancel a later reused id.  The host-parity harness masked
the rename defect (it sends the request as a notification) and the UTF-16
defects (ASCII fixtures).

## Session 143 — host retirement phase 4 (delete)

Retired the Ruby host tree.  The compiler, its suite and every gate are now
self-contained; the archived host is a read-only historical record.

**Archive and deletion.**  Tag `archive/host-ruby-0.4.26` (annotated, at the
session-142 tip) holds the complete pre-deletion tree.  Removed: `lib/` (269
files), the Ruby `test/**` suite (147 files; `test/mt` stays), `milk_tea.gemspec`,
`Rakefile`, `Gemfile`, `Gemfile.lock`, `.ruby-version`, `bin/mtc`,
`bin/profile-mtc-checks`, the VS Code grammar-sync dev script and its npm
script.  The Rakefile had no survivor: every task loaded the compiler through
`lib/milk_tea`, and the native commands (`bindings`, `imported-bindings`,
`toolchain`, `deps`) already own the vendored-library workflows.

**Host-coupled tools removed.**  `gen_cli_help` (its `cli_help.mt` is
authored), `bindgen_parity`, `imported_bindings_parity`, `check_parity`,
`unused_import_parity`, `parity_scoreboard`, `sexpr_parity`,
`sexpr_attribution`, and the LSP differential set (`lsp_project_audit`,
`lsp_audit_diffs`, `lsp_token_diffs`, `lsp_recovery_probe`, `lsp_cold_start`).

**Adapted to self-only.**
`cli_parity`/`diag_parity`/`lint_parity`/`format_parity` now require
`--record` or `--expect`; the live host branches, `--host*` options and
`pending:` markers are gone.  `lsp_parity` defaults to `--server self` (a
wrapper path still drives the valgrind gate); `dap_smoke` drives only the
native adapter and asserts the real lldb-dap breakpoint (`add`, breakpoint
stop, terminated); `wasm_smoke`/`docs_smoke` assert the self server only.
`gates.sh` drops every live parity gate, uses `golden_*` for the
analyzer/cli/linter/formatter/refactor areas, builds the dev compiler from the
seed (via the new `tools/bootstrap.sh --print-stage0`), and makes the examples
gate a self-only 49/49 build.  `bootstrap.sh` no longer accepts
`--allow-ruby-host`: a missing seed is a hard error.

**Bug found while validating the gates.**  The diagnostic harness crashed at
process teardown (Ruby 4.0.6, `coroutine_transfer` → `rb_source_location_cstr`)
after a 504-file sweep: `Open3`'s per-call reader threads trip a VM bug at
shutdown.  `diag_parity` and `lint_parity` now use a bounded spawn/wait pool
(`Process.spawn` + `Process.wait2`, temp-file redirection, `rlimit_as` for the
memory cap) with no Ruby threads, and force captured output to UTF-8 so the
recorded messages compare byte-for-byte.  Three consecutive 504-file replays
and two 672-file replays are green.

**Fresh-tree portability (found by the phase gate).**  A fresh `git clone`
under `/tmp` exposed three harness assumptions.  `format_parity` excluded
any path with an ancestor named `tmp`, so a checkout under `/tmp` formatted
nothing; it now checks repository-relative components.  `cache status` reported
the checkout's accumulated cache population; the oracle normalizes the counts
and byte total.  `toolchain doctor` prints machine state, so its row normalizes
the per-checkout pcre2 prefix and ignores the command's exit status while still
pinning the output shape.  It also stopped checking `ruby` and `bundle`: the
native toolchain needs neither.  The diagnostic/lint fixtures now write rows
sorted by path, so a re-record diffs by content instead of worker completion
order.  A literal fresh clone also needs the vendored `third_party/` sources
(what `mtc toolchain bootstrap` fetches once); the tracked tree plus those
sources builds with a failing `ruby` shim.

**Verification.**  Full bootstrap with a `ruby` shim that exits 127: the shim
was never invoked, **fixed point holds**, self-tests **22/0** (5:26).  Seed dev
build **24.6 s**.  `test/mt` **85/0**.  Recorded oracles: CLI **227/227**,
diagnostics **504 / 0 differ**, lint **672 / 0 differ**, formatter **774 × 3
modes / 0 differ** (the four `test/examples` fixtures were deleted, so the
fixture was re-recorded: 12 stale rows removed).  Examples **49/49**.
Imported bindings **29/29**.  DAP self-only green (real lldb-dap: `add`
breakpoint, terminated).  Docs and wasm smokes self=ok.  Valgrind **0 errors**;
soak **73.8 KB/cycle raw / 19.0 LS** (raw in the 70–80 band).  Release
`--skip-build` + `release_smoke` green.  Guard tests 15 runs / 52 assertions;
`--check --strict --ratchet` ok (two dead doctor helpers removed).  **Fresh-clone
gate:** a `git clone` of the phase-4 commit plus the vendored sources
bootstraps with the `ruby` shim (fixed point, 22/0, shim never invoked),
`test/mt` **85/0**, and replays the four oracles **227 / 504 / 672 / 774×3**
with no skips.

**Still open:** the output-diagnostic defects (CLI caret length, zero-column
linter warnings, constructor-field column) and the optional
completion-after-receiver extension.  No parity item remains.

## Session 141 — semantic conformance: conditions, named arguments, FFI

Closed the functional residuals the session-140 audit found: the self accepted
invalid programs in five areas, and valid out-of-order named arguments were
miscompiled by both compilers.

**Conditions.** `check_condition` now accepts only `bool` (an unresolved type
variable or `<error>` stays permissive) instead of "definitely non-bool", so
structs, enums, pointers, nullables and `null` reject with the host's message.
`infer_if_expr_type` checks the previously unchecked if-expression condition at
the enclosing statement anchor (`let n = if 1: …` reports at the binding).
`static_assert` includes `, got <type>`.  A function-typed field call
(`node.condition_fn(…)`) now yields its declared return type
(`member_call_result_type`), so the strict condition check does not reject
`std/behavior_tree.mt`, `std/fsm.mt`, `std/goap.mt` or `std/htn.mt`.

**Named arguments.** `infer_and_check_call` canonicalizes named arguments
before inference (`canonicalize_call_arguments`): unknown names, duplicate
names and a positional after a named argument are reported at the host's
message/position; a positional fills the first free slot and a named argument
may overwrite a positional slot, as the host does; omitted defaulted parameters
get a permissive placeholder so later arguments keep their parameter alignment.
Expected-type hints now follow parameter order for direct and imported
functions, methods and explicit specializations.  Lowering:
`expand_default_args` no longer returns early when the declaration has no
defaults but the call has named arguments, and the reorder/default fill now
runs for plain, imported, method, specialized-function and specialized-method
calls.  The host's method lowering had the same bug (`sub(y = 1, x = 10)`
returned -9 instead of 9); `lib/milk_tea/core/lowering/calls.rb` now applies
`expand_function_defaults` on the method path, and the new
`test/mt/named_arguments_test.mt` pins plain, method, defaulted and specialized
calls in both compilers.

**Extern/foreign calls.** `build_foreign_fn_sig` preserves the declaration's
`variadic` flag (it forced `true`), so a non-variadic foreign call checks arity
(`ext()` and `ext(1, 2)` reject).  `check_signature_call` checks external
arguments through `types_compatible_external_with_consts` (structural +
`str`/`cstr` boundary + void-pointer rules), and
`check_substituted_arguments` uses the same model.  Imported constants are
recorded under their qualified name (`sdl.ALPHA_OPAQUE`) and folded from
literal/member expressions; a constant whose initializer references the
imported module's own imports (`ALPHA_OPAQUE = c.SDL_ALPHA_OPAQUE`) is exempted
from the FFI range test, matching the host's fold.

**Imported/method specializations.** `check_imported_specialization_call` and
`check_specialized_method_call` now receive the argument list and run
`check_substituted_arguments` (arity + substituted parameter types) instead of
only substituting the return type; the session-140 `spec_method` and imported
`ident[int]` probes now match the host's message and position.

**Nullable targets.** `types_compatible_with_consts` skips the compile-time
numeric coercion when the target is nullable, and nullable auto-wrap is
exact-base plus the host's pointer coercions (`ptr`→`const_ptr`,
`own`→`ptr`/`const_ptr`); both-nullable bases compare likewise.  `ubyte? = 32`
and `g(32)` now reject like the host.  Type variables stay permissive until
substitution, keeping the generic arena/string paths valid.

Verification: the 57-file audit probe matrix is **36 agree / 0 verdict / 20
message / 1 position** (the message rows are the output-parity batch; two are
`diag_parity` import-path artifacts).  Dev suite **22/0**; host and self
`test/mt` **62/0**; bootstrap fixed point + self-tests **22/0**; `cli:parity`
**227/227**; `diag_parity check` **501/0/0/3 of 504**; `check_parity`
**647/26 of 673**; focused lint **501/3 of 504**; examples **49/49**;
`sexpr lower` **718 match / 1 differ / 53 host-rejected / 7 self-fail of 779**;
LSP harness 30/30 with the documented 3 request + 3 stress rows, recovery
6/6, canonical audit **10**; refactor guard `--check --strict --ratchet` after
the reviewed baseline refresh (**126,536** code lines; 6,345 duplicated / 884
windows; tests 22/62).

Remaining: the constructor-field position (only for a `let` initializer), and
the output-parity batch described in the Handoff (diagnostic type
qualification, module/positionless rendering, the CLI caret length, linter
warning columns, `lint` on unresolved imports).  Completion after a non-text
receiver remains an optional LSP extension.

## Session 140 — LSP hover latency and chained receivers

Closed the handoff's LSP latency item and added member resolution for receivers
the source text cannot resolve.

**Hover latency.** Baseline on `semantic/analyzer.mt`: **27–37 ms** median per
hover (host floor 10–18 ms).  A `perf record` of the hover drive put **45% of
samples in `str_byte_at`**, split between `String.as_str` UTF-8 validation
(21%) and direct scans: every hover arm re-fetched an owned copy of the
document (`document_source`), validated it again, and re-hashed the whole file
for the token, binding and analysis caches; `position_params` re-did the same
for the request position.  The fix is one per-document text cache:

- `Workspace.document_text` returns the current `str` and content hash,
  validated/hashed **once per document version**.  An open document borrows its
  `open_docs` buffer (no copy; the entry is dropped on every open/change/close);
  a closed one owns a copy and is revalidated by its `(size, mtime)` stamp.
- `Workspace.document_hash_for` lets `document_tokens` and `document_bindings`
  reuse that hash when the caller passes the cached view (pointer + length
  identity), instead of scanning the text per lookup.
- `analysis_entry_for` and `position_byte_offset` read the cached view, and
  `handle_hover`/`resolve_cursor_at`/`resolve_import_cursor` pass it down.

Result: **2.0–7.7 ms median** by probe class on `analyzer.mt` (`local` 4.6,
`str-method` 3.4, `field-method` 2.0, `field-chain` 7.7, `keyword` 4.6 ms),
now faster than the host's 10–18 ms floor.  Behavior is unchanged: the harness
is 88/88 requests with only the documented rows, the audit's differing set is
the documented rows plus the new receiver rows below, and the soak stays in the
recorded raw band (78.3 KB/cycle / 30.2 LS).

**Chained receivers.** The host's `member_access_chain_at` requires an
identifier immediately before the dot, so `read(obj_ptr).get_object(key)`,
`make_sample().sum()` and `particles[0].y` answer null (or, for definitions, a
same-named global).  The analyzer now records the inferred type of a member
access's receiver at the member name's position
(`Analysis.member_receiver_types`, keyed by `binding_key`) when the receiver is
not a plain name/field chain; `receiver_is_text_chain` gates the record so a
chain keeps its existing text resolution.  The LSP adds
`cursor.member_dot_at` (a dot member regardless of the receiver shape) and falls
back to `analyzer.member_receiver_type_at` when `receiver_path_type` cannot
resolve the text path.  Hover, definition, declaration and typeDefinition share
the arm, so all four resolve; completion after such a receiver (`read(p).|`) is
**not** extended (there is no member token to key the fact on).  The added fact
is O(1) per lookup and costs no per-hover scan; the map is analysis-only and
does not affect lowering/C output.

**Memory incident (operational).**  The full `sexpr lower -j 16` sweep ran the
seven `main*.mt` loop-guard artifacts concurrently: each peaks **3.8 GiB**
(`VmPeak 3.84 GiB`, measured; `emit-c main.mt` 3.39 GiB, `build main.mt`
3.43 GiB) and the seven plus the editor/browser exhausted this 31 GiB
workstation (the kernel killed an unrelated 12.9 GiB Python process).  The gate
and the documented command are now `-j 4 --mem-mb 8000` (validated: the cap
still reaches the loop guard), and `sexpr_parity` caps the default lower jobs at
4 and warns when no cap is passed.

**Match-scrutinee dispatch (fixed).**  Matching on a variant-arm payload value
(`match x:` where `x` is bound by `Outer.some as x`) was rejected by the host
with `match requires an enum, variant, or integer scrutinee, got Outer.some
payload`, while the self's analyzer accepted it and the lowering aborted with
`match requires known type, got Outer_some`.  The same fatal hit a `float`,
`bool`, `char` or nullable scrutinee.  `check_match_stmt` and
`infer_match_expr_type` now run the host's dispatch first (enum, variant,
integer, `str`, tuple; a recovered `<error>` stays permissive), report the
host's message at the `match` token with its length, and skip the arms — so
structs, flags, payloads, floats, bools, chars and nullables are diagnosed
instead of crashing.  `match_scrutinee_text` renders the host's qualified
`to_s` for the message (`tmp.main.S`, `std.vec.Vec[int]`, `Outer.some payload`).
A prelude type with no import binding (`Option[int]` in a single-file check)
keeps its local arm table.

The check exposed a real inference gap: the self typed event `wait()` as
`void`, while the host returns `Task[Result[payload|void, EventError]]`.
`event_method_call_type` now builds that type from the event's declared payload,
so `match await no_payload_event.wait()` in `examples/event_stress_test.mt`
remains a valid `Result` match (the example builds and runs byte-identically).
Regression: `test_match_on_arm_payload_is_flagged` (message, line, column).

**Harness signal handling.**  `sexpr_parity` recorded a signal-killed self
process (the documented `main*` loop-guard abort is SIGABRT) as exit status 0,
which classified its empty output as a `differ` and could hide a real self
crash.  The runner now records `128 + signal`; the focused artifact run is
**1 differ + 7 self-fail**, and so is the full sweep (717 match / 1 differ / 53
host-rejected / 7 self-fail of 778), deterministic.

Verification: bootstrap fixed point + self-tests **22/0**; `test/mt` **61/0**;
CLI **227/227**; `diag_parity check` **501/0/0/3 of 504**; `check_parity`
**647/26 of 673**; examples **49/49** (the event example included); focused
lint unchanged; `sexpr lower` **717 match / 1 differ / 53 host-rejected / 7
self-fail** with the same eight artifacts; LSP harness **88
requests** (3 documented request rows: `hover/chained-method`,
`hover/imported-variant-arm`, `typeDefinition/imported`) + the 3 stress rows;
recovery **6/6**; canonical audit **10** (the 8 documented rows + 2 warm
artifacts); valgrind **0 errors**; soak **78.3 KB/cycle raw / 30.2 LS**;
refactor guard `--check --strict --ratchet` after the reviewed baseline refresh
(126,014 code lines; duplication unchanged).


## Session 139 — call-argument compatibility

Ported the host's call-argument model; the session-138 table now matches in both
directions, including the diagnostic message and column.

**Expected-type inference.**  `infer_and_check_call` now resolves per-argument
expected types before inferring any argument (`call_argument_expected_types`,
`semantic/analyzer.mt`): direct functions, imported module functions, local and
imported struct constructors (by field name), static struct methods, value-
receiver methods on a bare local or `this` (the receiver's declared type is in
scope, so no inference is needed), and explicit specializations through a quiet
type-argument subset.  An argument whose parameter is not statically known
(generic parameter, unresolved callee, named-argument call) is inferred with
**no** hint, not with the enclosing expression's hint — a `return f(...)` no
longer forces `f`'s arguments to the function's return type.  Named-argument
calls keep no positional hints because the host canonicalizes argument order and
the self does not.

**Compile-time numeric range.**  `fold_int_constant` no longer requires a
`const` table: literals and literal arithmetic fold everywhere, and the table is
only needed to resolve named constants.  `types_compatible_with_consts` no
longer accepts an unevaluable integer literal chain as compatible (the float and
char contextual forms keep their rules), so `f(if cond: 300 else: 200)` cannot
hide behind the old blanket rule; the if/match hint checks now pass
`ctx.const_values`, which is what makes the *fitting* branch chain (`32`/`200`
into `ubyte`) keep the declared type while the out-of-range one selects the
common type and is rejected.  The same folding is applied at
`check_signature_call`, struct construction, the `array`/`span`/`simd` builtin
constructions (which now also set the element/`len` expected type), and
`expect_eq`/`expect_ne`.

**Explicit specializations.**  `check_specialization_call` argument-checks a
generic function's positional arguments with the explicitly substituted
parameter types (`check_substituted_arguments`).  A bare specialized value
(`work_ready[Frame]` passed as a function value) is not an arity check: the
`infer_expr_inner` path passes `check_call = false`.

**Host pathology found while iterating.**  A `let resolved = f(...) else:` guard
binding an `Option[types.Type]` payload in this module made the host analyze the
self-host source ~4.5x slower (69 s → 297 s for `mtc check .../main.mt`,
GC-dominated); the equivalent `match` keeps it at 66 s.  The quiet-specialization
helper uses the `match` form; keep that shape in mind for future
`Option[types.Type]` guards in the compiler sources.

Verification: the 26-probe matrix (the seven session-138 rows in both statement
and `return` contexts, plus methods, static methods, constructors, imported
functions, and explicit specializations) is 26/26 on exit status and message;
dev suite **22/0**; bootstrap fixed point + self-tests **22/0**; `test/mt`
**61/0**; CLI **227/227**; `diag_parity check` **501/0/0/3 of 504**;
`check_parity` **647/26 of 673** (identical to the pre-change compiler); focused
lint **501/3 of 504** (the documented residue); `sexpr lower` **717 match / 8
differ / 53 host-rejected of 778** (the same eight artifacts); examples
**49/49**; LSP harness **87 requests** with the same 2 request + 3 stress rows,
capabilities 30/30, recovery OK; refactor guard `--check --strict --ratchet`
after the reviewed baseline refresh (125,770 code lines; 6,343 duplicated lines
/ 883 windows).

Known and left alone (each is outside the session-138 table and pre-dates this
change unless noted):

- **Named call arguments** still skip positional type checking (the self's
  `check_signature_call` bails on `any_named`; the host canonicalizes them to
  parameter order).  Constructors are checked by field name.
- **Explicit specialization on imported functions and specialized methods**
  (`heap.must_alloc[T](...)`, `x.method[T](...)`) resolves and substitutes the
  return type but does not yet argument-check; local generic functions do.
- **Extern/foreign call arguments** remain unchecked (`check_signature_call`
  returns early for `sig.is_extern`); the host checks them with
  `call_argument_compatible?(external: true)` and the passing-mode rules.
- **Nullable numeric parameters**: `let x: ubyte? = 200` and `g(200)` with
  `g(x: ubyte?)` are still accepted, while the host rejects both.  The
  nullable auto-wrap rule in `types_compatible_with_consts` recurses into the
  numeric coercion; the accurate fix is the host's exact-base auto-wrap plus
  nullable-aware pointer-coercion rules, deliberately not changed here because
  it moves assignment/return diagnostics the handoff asked to keep stable.
- **Constructor field diagnostics report the construction expression's column**
  rather than the host's binding/statement column (`field P.value expects ...`);
  pre-existing, visible for the newly rejected out-of-range constants.

**Closed by session 141:** named arguments are canonicalized and type-checked;
imported/method explicit specializations argument- and arity-check;
extern/foreign calls check arity and the external compatibility rules; nullable
targets use the host's exact-base auto-wrap.  The constructor-field column
remains the only item from this list and was re-adjudicated in session 146
(the self keeps the construction expression's column by design).


## Session 138 — formatter audit

Audited `mtc format` against the host on a scratch corpus of style cases (long
parameter/call/logical/wrapped expressions, doc and inline comments, blank-line
runs, trailing commas, continuation layout, numeric literals, variants, control
flow, attributes, external directives, Unicode, CRLF, tabs, syntax errors,
empty files) across `--preserve`, `--canonical`, `--tidy` and a 60-column
`--max-line-length`, plus `--check`, `--write`, directory operands, `.mt-lint.yml`
configuration, `--timings` and the CLI validation errors.  Four defects fell
out:

1. **`format DIR` without `--check`/`--write` walked the tree before rejecting
   it.**  The multi-source guard ran after `expand_source_operands`; on the
   repository's `tmp/` (184k files) the recursive walker's sorted insertion did
   not finish, so the command hung instead of printing the host's usage error.
   The guard now runs before expansion: the same message and exit status as the
   host, in 0 s.
2. **Formatter failures printed a generic `error: <path>: parse error` on
   stdout** instead of the host's `error[lex/error]` / `error[parse/error]`
   block on stderr.  The command now re-lexes/re-parses on the failure path and
   renders the first diagnostic exactly as the host's raised error does.
3. **Diagnostic blocks rendered tabs verbatim.**  The host's `ErrorFormatter`
   replaces a tab with one space; `print_diagnostic_block` now does the same, so
   a tab-indentation error is byte-equal.
4. **Canonical formatting of an empty (or whitespace-only) file returned an
   empty string**, while the host's pretty printer emits one newline.  The
   canonical path now appends the newline; `--preserve`/`--tidy` still leave an
   empty file empty, as the host does.

The matrix ran 339 host/self comparisons (outputs, stderr, exit codes,
idempotency and `--check` on formatted output); every one matches except the
documented Unicode `--check` difference below.  `format --write` and
`format --check` on a directory, `.mt-lint.yml`'s `max_line_length`, the
`--max-line-length` override and `--timings` (phase list normalized) match.
`--preserve` is byte-identical on every LF fixture; CRLF normalizes to LF in
all three modes, as the host does.

Documented difference: **`format --check` on non-ASCII canonical source**.  The
host's canonical printer returns an ASCII-8BIT string, so its
`source != formatted` comparison is true whenever the file contains non-ASCII
bytes, and `--check` reports `needs formatting` even though the bytes are
identical (and `--write` would rewrite the file).  The self compares bytes and
reports `already formatted`.  This is host-side; do not "fix" it back.

Discovered while testing (not fixed): **call-argument compatibility is wrong in
both directions.**  A scratch coercion matrix with `f(x: ubyte)`:

| argument | self | host |
| --- | --- | --- |
| `f(32)` | ok | ok |
| `f(300)` | **ok** | error |
| `f(if cond: 32 else: 200)` | ok | ok |
| `f(if cond: 32 else: ch)` (`ch: ubyte`) | **error** | ok |
| `f(if cond: lo else: hi)` (both `ubyte`) | **error** | ok |
| `f(if cond: 300 else: 200)` | **ok** | error |
| `let x: ubyte = if cond: 32 else: 300` | **ok** | error |

Root cause: `infer_and_check_call` (`analyzer.mt:6249`) infers every argument
before the callee signature is resolved, with the ambient
`ctx.expected_type_hint`; inside `return f(...)` that hint is the function's
return type (`int`), so a `ubyte`-typed conditional argument is forced to `int`
and rejected.  The host resolves the callee first and infers each positional
argument with `expected_type: parameter.type`
(`core/semantic_analyzer/calls.rb:817`).  The second half is the self's
`check_signature_call` -> `incompatible_value`, whose scalar fallback is
permissive (`f(300)` passes); the host's `call_argument_compatible?`
(`core/semantic_analyzer/type_compatibility.rb:6`) applies
`exact_compile_time_numeric_compatibility?`, `lossless_integer_compatibility?`,
nullability, mutable-to-const pointer, own-to-raw, cstr-literal, external and
proc/task rules.  The accurate fix is one port of that model (per-parameter
expected-type inference plus the compatibility function at argument sites), not
a conditional-inference tweak or a call-site cast; the `push_byte(if ch == 9: 32
else: ch)` occurrence in `main.mt` was worked around with explicit branches and
is not itself a target.  Recreate the matrix from this table.

Regression coverage: in-language
`test_empty_source_formats_to_a_newline` (`projects/mtc/test/ast_formatter_test.mt`)
and three CLI parity cases (`format-directory-no-check`, `format-parse-error`,
`format-unicode`) — **227 cases**.

Verification: dev suite 22/0; bootstrap fixed point; `test/mt` 61/0; CLI
**227/227**; formatter **778/778** in all three modes; refactor guard
`--check --strict --ratchet` after the reviewed baseline refresh (125,521 code lines; 6,343 duplicated lines / 883 windows).

## Session 137 — nested-type facts and the rename index move

Closed the two findings recorded in session 136.

**1. `milkTea/debugInfo`'s Functions section now qualifies nested named types.**
`binding_type_repr` resolved only a bare top-level `ty_named` through
`analysis.types`; a nullable base or a generic argument kept the recorded
spelling, so a function returning `Sample?` rendered `Sample?` against the
host's `main.Sample?`, and `Option[Sample]` rendered `Option[Sample]` against
`std.option.Option[main.Sample]`.  The renderer now walks the type
(`append_binding_type_repr`): a named type without a module takes the declared
type's module, a `ty_nullable` recurses through its base and re-appends `?`,
generic/imported arguments recurse, and the prelude variants render under
`std.option`/`std.result` (their `analysis.types` entries are deliberately
bare, so the special case is required and is also what keeps the recursion
finite).  Harness: new `nested_types.mt` fixture with `Sample`, `Sample?`,
`Option[Sample]` and `Pair[int, Sample]` returns, opened so the host uses its
loader-backed cached AST; `milkTea/debugInfo/nested-types` is byte-equal.

**2. `workspace/willRenameFiles` moves the index entries.**
The old handler only cleared the old path's diagnostic and semantic-token
caches.  The host's `rename_indexed_file` moves the indexed document to the new
URI and applies module-index events, so the moved content joins the workspace
scans.  The self now reads the old path's content (open buffer or disk), notes
it in the reference index under the new path, warms the definition index there,
and drops the old path's diagnostic/semantic-token/definition/reference
entries before reindexing.

The moved path is deliberately **not** a feature document: an isolated probe
shows the host answering no hover, `documentSymbol` or `references` for the new
URI and listing no symbol for it in `workspace/symbol`, because the client
completes the rename with didOpen/didClose.  A first implementation with a
virtual-document map served hover/symbols/references for the new path and had
to be removed; the recorded `c5/willRenameFiles+references` row pins that the
rename does not leak the moved copy into the old document's reference answer.

Verification: dev suite 22/0; `test/mt` 61/0; bootstrap fixed point; harness
**87 requests + 28 stress probes** with the 2 documented request rows and 3
documented stress rows; recovery 6/6; refactor guard `--check --strict
--ratchet` after the reviewed baseline refresh (125,477 code lines;
`debug_info.mt` +67, `workspace_notifications.mt` +25, `workspace.mt`
unchanged).

Known and left alone: the host's first `workspace/symbol` answer after a cold
start can lag its asynchronous index (observed as a main-only answer against
the self's complete one on a fresh probe workspace); the harness's warm
sequence is byte-equal.

## Session 136 — guarded-local member hover

Hovering a member of a local declared with an `else` guard
(`var file_path = uri_ops.file_uri_to_path(uri) else:` at
`projects/mtc/src/mtc/lsp/code_lens.mt:30`) answered null on `.release`
(line 33) and `.as_str` (line 40), while the host answered the
`std.string.String` method.  The analyzer narrows the guarded binding to the
success type (`String`), and both `completion.mt` and the host's facts use that
type, but `navigation.mt`'s `local_type_at_line` returned the initializer's
recorded type (`Option[String]`) for an unannotated local; `receiver_path_type`
therefore started at `Option` and every member path bailed.

New `type_render.local_binding_type(analysis, stmt)` is the single binding-type
rule: the resolved annotation for an annotated local, else the initializer's
inferred type, narrowed with `analyzer.unwrap_nullable_type` when the
declaration carries an `else` body (`T?`, `Option[T]`, `Result[T, E]`).
`navigation.mt`'s `local_type_at_line` and `completion.mt`'s `find_local_type`
both delegate to it, so the narrowing cannot drift between them again
(`completion.mt` already had it inline; navigation did not).

Verified against the host: `code_lens.mt:33:21` and `:38:19` answer
`editable function release() -> void` at `std/string.mt:56`, and `:40:25`
answers `function as_str() -> str` at `std/string.mt:211` — text and location
byte-equal.  Harness: **86 requests**; new `hover/guarded-local-method`
(nullable struct local, `holder.doubled()`) and `hover/guarded-local-str-method`
(`Option[string.String]` local, `text.as_str()`) in `strings.mt`.  Two C5
probe fixes were needed for the recorded set to stay stable: the
cache-invalidating notifications (`willRenameFiles` included) now run after
every measured probe — the host moves its indexed document to `renamed.mt`,
and a later references query saw that copy — and the added-workspace-folder
symbol probe polls a fixed number of times so the host's asynchronous reindex
has settled.

Verification: dev suite 22/0; `test/mt` 61/0; bootstrap fixed point; harness
86 requests with the two documented request rows and three stress rows
(stable over two runs); recovery 6/6; project audit hover on SimpleGame 915
entries with the one documented `lb@1653:24` row; `tmp/probe-ws` 0 hover
diffs; refactor guard `--check --strict --ratchet` after the reviewed baseline
refresh (125,385 code lines; completion −11, navigation −5, type_render +17).

Discovered while extending the fixture, not fixed here (both fixed in session
137):

1. **`milkTea/debugInfo`'s Functions section does not qualify nested named
   types.**  A function returning `Sample?` renders `Sample?` (host
   `main.Sample?`), and `Option[Sample]` renders `Option[Sample]` (host
   `std.option.Option[main.Sample]`): `binding_type_repr` resolves a bare
   `ty_named` through `analysis.types` but does not recurse into a nullable
   base or generic arguments.  The recorded main fixture has no such return
   type, so its row stayed byte-equal; adding one reproduces the diff.
2. **`workspace/willRenameFiles` does not move the index entry.**  The host's
   `rename_indexed_file` moves the cached document (and applies module-index
   events) to the new URI, so later references include `renamed.mt`; the self
   invalidates caches for the old path only.  Both predate this session and are
   orthogonal to the binding-type fix.

## Session 135 — chained-hover audit

Audited hover at `projects/mtc/src/mtc/lsp/completion.mt:1863`
(`ast.Decl.decl_const as c:`), then followed the chain into `c.name`,
`c.const_type` and the package-local module paths.  Four defects and one
documented artifact:

1. **Module resolution ignored the requesting file's package root**
   (`navigation.mt`).  `resolve_module_source_path` resolved against the
   workspace roots only, while the loader and every analysis use the file's
   effective roots.  A project-local module (`import node` under a package
   `source_root`, or any `mtc.*` module in the compiler sources) therefore
   failed on import-line hover and on the alias/member/type-method/field/enum
   paths, even though the analysis had loaded it: `ast` and `Decl` on the audit
   line returned null while the local's hover rendered `Decl … *From
   mtc.parser.ast*`.  New `resolve_module_source_path_for(ws, name, from_path)`
   tries the workspace roots first and falls back to the file's effective roots;
   it is threaded through `resolve_module_reference`/`resolve_module_member`/
   `import_alias_member_decl`/`resolve_type_method_hover`/`field_hover_result`/
   `resolve_member_method_hover`/`imported_type_method_hover`/`resolve_enum_member`/
   `handle_type_definition`/`alias_member_module_path`/`named_argument_label_hover`.
   The line now hovers `ast` → `module mtc.parser.ast`, `Decl` → `type Decl`;
   an extending method in a package-local module (`b.get()`) resolves instead of
   falling through to the builtin `get`.
2. **Match-arm payload fields had no hover** (`navigation.mt`).
   `type_of_value_with_bindings` did not resolve an `as name` binding (it only
   looked at `stmt_local` and parameters), and `field_hover_result` scanned only
   struct declarations, so `a.value`/`o.value`/`c.name` were null.  The arm
   binding's recorded payload type is now a fallback after the ordinary
   local/parameter scan, and `variant_arm_field_hover` renders the payload
   field; `field_of_type` walks payload fields too, so the chain continues.
   `c.name` → `field name: str`; `c.const_type` →
   `field const_type: ptr[TypeRef]` `*From mtc.parser.ast*`.
3. **`str` member hover was unreachable** (`navigation.mt`).  `ty_str` is its
   own type variant, and neither `type_to_key_name` nor `receiver_type_name`
   mapped it to `"str"`, so any member access on a `str` (`c.name.equal`,
   `s.len()`, `s.slice(…)`) bailed before the method table; `str`'s builtin
   fields were also missing from `builtin_field_type_name`.  Added the `ty_str`
   key on both helpers, `str.data`/`str.len` from the host's `StringView` field
   table, and payload-field walking in `field_of_type`.  `equal`, `slice` and
   `len` now match the host (`function equal(right: str) -> bool`,
   `field len: ptr_uint`, …).
4. **Module-qualified variant arms — self-better extension.**  `decl_const` in
   `ast.Decl.decl_const` now answers `Decl.decl_const(name: str, …)`, and
   `local.Local.one` answers `Local.one(value: int)`.  New
   `resolve_imported_variant_arm` resolves the alias/type's module, takes the
   module AST from the requesting document's loaded program
   (`DocumentAnalysis.program`, so no extra parse), and finds the arm in that
   type.  The host returns null for a module-qualified arm (it resolves only the
   local `Kind.alpha` form); this is documented as a self-better difference and
   pinned by `hover/imported-variant-arm`.  Warm cost is the same as the former
   null path (~23 ms on the audit line; callgrind puts the arm lookup itself at
   <0.1%); the program entry is threaded from the analysis already loaded for
   the request.
5. **`Defined at` on an arm binding.**  The self prints
   `completion.mt:334` for `c` — the only indexed `c` declaration before the
   arm; `as` bindings are not in the definition index.  The host's token-index
   answer for an arm binding is the same artifact class (on the fixture it
   pointed into an unrelated `examples/box2d` file).  The hover *text* is
   correct; the location is the documented index behaviour.

Performance: the new file-scoped fallback pays a package-manifest walk only when
the workspace roots miss a module; the hover mix on `analyzer.mt` moved from
30.5 to **32.5 ms** on the stage2 bench (a 35.6 ms dev-build run), host 16 ms,
still ~3.7x below the pre-token-cache 119.7 ms.  The ordinary `std`/root paths
take the same cheap first attempt as before; `str` method hover (`equal`,
`slice`) walks the imports to `std.str` and then hits the analysis cache.  The
imported-arm hover on `completion.mt` is **20.3 ms** warm (the former null path
was 23 ms; the arm lookup is <0.1% in callgrind) and a `Decl` type hover is
8.8 ms; the requesting document's program is threaded from the analysis already
loaded for the request, so no extra parse.

Harness: **84 requests** (77 + `hover/package-module`, `hover/package-type`,
`hover/variant-payload-field`, `hover/package-method`, `hover/str-method`,
`hover/str-method-field-chain`, `hover/imported-variant-arm`; the package
fixture is a nested `pkg/package.toml` with `source_root = "src"` plus
`pkg/src/local_mod.mt` and `pkg/src/user.mt`, and `strings.mt` holds the `str`
receiver/field-chain cases; the new fixtures stay closed so they add no
workspace diagnostics).

Verification: dev suite 22/0; `test/mt` 61/0; bootstrap fixed point; LSP harness
84 requests with the documented `typeDefinition/imported` and self-better `imported-variant-arm` rows; recovery OK;
canonical project audit **6**; valgrind **0 errors**; soak **70–80 KB/cycle raw
/ ~3–28 LS** (meter; the raw slope is noisy at 200 cycles); refactor guard
`--check --strict --ratchet` after the reviewed refresh (125,384 code lines;
6,341 duplicated lines / 882 windows).

## Session 134 — the session-133 LSP follow-ups and hover latency

Closed the four session-133 functional gaps and the hover re-lex:

1. **Hover inside `f"#{…}"`** (`lsp/fstring.mt`, new; `cursor.mt`).  The
   interpolation splitter (find the `#{`, balance braces, split the format
   spec, re-lex the expression) moved out of `semantic_tokens` into a shared
   module.  Cursor gained token-stream variants
   (`interpolation_token_at_in`, `interpolation_identifier_at_in`) so the hover
   range and resolution answer the *inner* identifier with the host's document
   coordinates.  A definition request keeps the plain token, as the host's
   definition pipeline does.  `hover/format-string` is host-identical (the range
   is the inner identifier, not the whole f-string).
2. **Cross-file rename** (`rename.mt`).  The self followed the host's
   `workspace_symbol_identity_rename_changes`: a cursor on a local binding keeps
   the scope-filtered same-file rename; every other name resolves the cursor's
   definition and renames each occurrence in every open document whose *own*
   definition resolves to the same `(path, line, column)`, with the host's
   lexical same-file fallback when nothing resolves.  Renaming an imported
   extending method now updates the declaration in its defining module and the
   call site.  `rename/imported-function` (a flat module is required: the host's
   import-dependency graph does not link the directory-shaped
   `mod_alpha/lib.mt`) covers it in the harness.
3. **`ref[ImportedStruct]` completion** (`completion.mt`).
   `imported_value_receiver_completions` now projects `ref`/`ptr` and nullable
   before the imported-member lookup, matching the host's
   `project_field_receiver_type_for_completion`; `r.` answers the struct fields.
4. **Imported generic field method hover** (`navigation.mt`, `completion.mt`).
   `resolve_member_method_hover` walks the full receiver chain (`ctx.lookup.set`,
   `this.cache.set`) instead of looking only at the segment before the dot:
   the first segment resolves through the analysis, each later one through the
   previous field's type.  `ImportedTypeRef`/`imported_type_reference`/
   `project_value_receiver_type`/`type_to_key_name`/`field_of_type` moved from
   completion to navigation so both features share one lookup.  Both the value
   and `ref[ImportedStruct]` receivers are host-identical on
   `hover/imported-field-method`.
5. **Per-document token and binding caches** (`workspace.mt`, `cursor.mt`,
   `navigation.mt`).  Hover asked for the same whole-file token stream a dozen
   times per request; each lookup re-lexed the file.  `Workspace` now keeps the
   one-document token stream (`document_tokens`) and scope bindings
   (`document_bindings`, with the source copy its name views point into), keyed
   by path and content hash; cursor gained `_in` variants over an existing token
   stream.  The hover path takes one source copy, passes it to every helper, and
   `note_document_tokens` skips the content hash when the reference index already
   holds the document (the index is dropped on every open/change/close).  Median
   hover on `semantic/analyzer.mt` (9,684 lines): **117–119.7 ms → 33.0 ms**
   (audit probe; 30.7 ms on the stage2 hover bench), host 16 ms; ~78% of the
   old cost was repeated `lex_reporting`, and the remaining gap is the
   loader-backed analysis lookup and definition-index warm, not tokenization.

Verification: dev suite 22/0; `test/mt` 61/0; bootstrap fixed point; LSP harness
**77 requests** (the 72 record plus `hover/format-string`,
`completion/ref-imported-field`, `hover/imported-field-method` ×2,
`rename/imported-function`) with only the documented `typeDefinition/imported`
row; recovery OK; canonical project audit **6**; valgrind **0 errors**; soak
**70.4 KB/cycle raw / 10.7 KB/cycle least-squares** at 200 cycles; refactor
guard `--check --strict --ratchet` after a reviewed baseline refresh (125,224
code lines; 6,353 duplicated lines / 888 windows — the shared f-string/type
lookup removed 28 duplicated lines).

## Session 133 — VS Code LSP audit on the compiler sources

Audited the self-host LSP in VS Code (`xdotool` + `spectacle`) on
`projects/mtc/src`: `semantic/analyzer.mt` (9,684 lines),
`lowering/lowering.mt` (18,472) and `lsp/completion.mt` (3,656), plus direct
host-vs-self probes (`tmp/lsp_audit_probe.rb`, `tmp/lsp_feature_matrix.rb`,
`tmp/lsp_hover_bench.rb` — scratch; recreate from this record).

Fixed in this session (host parity re-checked; the remaining differences are
listed below):

1. **Dead O(file²) hover scan** (`lsp/navigation.mt`).  `lexical_local_hover`
   always returned none — it built a hover string and released it — yet walked
   every line from the cursor back to line 1 with a full `cursor.source_line`
   scan.  It ran on every local-hover fallback: a string-literal hover on
   `analyzer.mt` took **675 ms**, now **144 ms**.  The function and its call
   are gone.
2. **Imported enum member hover** now reports the host's `*From <module>*` line
   (the owning module of the member's type).
3. **Hierarchy follow-ups were broken for standard requests**.  The spec nests
   the item under `params.item`, but `extract_item_field` read only top-level
   fields/arrays, so `typeHierarchy/supertypes|subtypes` and
   `callHierarchy/incomingCalls|outgoingCalls` returned null in VS Code.  The
   reader is now shared (`lsp.utils.extract_hierarchy_item_field`, deduplicating
   the two copies), unwraps `item` and `data`, and type-hierarchy items carry
   the host's `data` payload.
4. **Specialization completion order** (`name[...`) emitted the same 37 types
   in `Map` bucket order; it now follows the host's `facts.types` registration
   order (built-ins, prelude, module declarations).

Remaining findings, ranked:

- **Hover inside `f"... #{...}"` returns null** (host resolves the binding).
  The self's token pipeline sees the whole f-string token, so `identifier_at`
  never reaches the inner expression.  Fix: scan the f-string parts and resolve
  the inner expression through the cursor pipeline (the semantic-token scanner
  already splits them).
- **Rename is single-file** (`lsp/rename.mt` scans the current source only):
  renaming an imported extending method updates the call site but not the
  declaration in the defining module.  Reuse the references pipeline.
- **`ref[ImportedStruct]` receiver completion omits the struct fields** (host
  lists fields then extending methods); the receiver-type path needs to unwrap
  `ref` before the imported-member lookup.
- **Hover on `receiver.field.method(...)` with an imported generic field
  returns null** (`ctx.binding_type_by_id.set` in `analyzer.mt`; reproduced with
  a public `Holder.lookup: map_mod.Map[str, int]`).  The host resolves the Map
  method; the self's member chain stops at the field.
- **Large-file latency** (self; host comparison where noted): didOpen→diagnostics
  **0.79 s** (`analyzer`) / **5.8 s** (`lowering`); didChange→diagnostics
  **0.67 s** / **5.0 s**; `semanticTokens/full` **1.33 s / 4.5 s** (0.74 / 1.52 MB);
  `inlayHint` **149 / 652 ms** (266 / 577 KB); `documentSymbol` **35 / 74 ms**
  (412 / 834 KB); hover median **117 ms / 202 ms** vs the host's **16 ms** on
  `analyzer.mt`; `references` **1.8 s**.  `perf` over 40 hovers: ~78% in
  `handle_hover`, dominated by repeated whole-file `lex_reporting` calls plus
  `str_byte_at`/UTF-8 revalidation (18% of samples).  The host caches tokens per
  document; the self re-lexes for each lookup (the dedicated follow-up is a
  per-document token cache).
- **Memory**: LSP RSS 100 MB after `analyzer` diagnostics, **506 MB** after the
  feature sweep, 550 MB final; `lowering` 458 MB → 660 MB.
- **Diagnostics volume**: 370 items on `analyzer.mt` (291 warnings: 196
  `line-too-long`, 81 `owning-release-leak`) and 1,682 on `lowering.mt`.  The
  host reports the same counts, so this is parity, not an LSP divergence; the
  Problems panel is simply dominated by style warnings on the compiler source.
- **Minor**: `semanticTokens` omits `resultId` (no delta); type-hierarchy's
  range is the name span where the host uses a zero-width range (self-better);
  the self emits an extra correct `value:` inlay hint the host misses
  (self-better).

Verification: dev suite 22/0; `test/mt` 61/0; bootstrap fixed point; LSP harness
72 requests with only the documented `typeDefinition/imported` row; refactor
guard `--check --strict --ratchet` after the reviewed baseline refresh
(124,816 code lines; 6,381 duplicated lines / 891 windows — the shared
hierarchy-item reader removed 48 duplicated lines).

## Session 132 — format-string completion, the hover bail, and the attribute probe

Closed the three session-131 LSP residues; two were real and one was a
misdiagnosis:

1. **Format-string completion** (`lsp/completion.mt`).  Inside `f"...#{|}` the
   self fell through to the global bucket; the host answers only module values
   (sort `0_`, detail `name: type`), functions (`1_`, detail `function <name>`,
   no signature or snippet) and the enclosing function's completion-snapshot
   locals (`2_`).  New `format_string_completion_items` reproduces the host's
   context scan (the last `#{` with no `}` after it) and its item shapes.
   Locals come from the new shared `enclosing_function_for` scan: parameters
   typed from the analyzer's `FnSig`, then the function's direct `let`/`var`
   statements declared before the cursor (destructured names included); a
   nested block's binding and the statement declaring the binding stay out,
   exactly as in the host snapshot.  `emit_value_item`, `emit_module_value_items`
   and `emit_local_item` now take the sort bucket so the global bucket and this
   context share the emitters, and `find_local_type` resolves destructured
   names.
2. **Field-declaration hover on parse errors** (`lsp/navigation.mt`).  Removed
   the last `parse_error_count_for` bail; the helper answers from the
   loader-backed analysis, as `resolve_cursor` does since session 131.
   `parse_error_count_for` and `workspace.document_parse_error_count` had no
   other users and are gone (with the two imports the former used).
3. **Imported attributes in `@[...` completion: not a gap.**  A direct host
   probe shows `facts.attributes` is the same local-only set (built-ins plus
   the module's own declared attributes); an attribute imported from another
   module is absent from the host's list too.  Recorded so the residue is not
   re-opened.

Verification: dev suite 22/0; `test/mt` 61/0; bootstrap fixed point holds;
LSP harness **72 requests** (added `completion/format-string` and
`hover/field-declaration`) with only the documented `typeDefinition/imported`
row; recovery 6/6; canonical project audit **6** (the 4 documented rows plus
the 2 `str` builtin-hover warm artifacts); valgrind **0 errors**; the soak meter
reads the usual 74–75 KB/cycle raw; CLI parity 224/224; the direct host-vs-self
probe matches on all seven contexts (valid interpolation, mid-edit `#{`, nested
block, warmed and cold parse-error field hovers, attribute completion); refactor
guard `--check --strict --ratchet` with a reviewed baseline refresh (+185 code
lines, +1 shared parameter-loop window).

## Session 131 — VS Code LSP sweep and completion/diagnostic fixes

The session opened on the session-130 tree with an uncommitted LSP/loader batch
(found in the editor): cyclic-module pass-1 analyses are now owned by the cache
entry's region (pass-2 types borrow them; the old request-scoped scratch region
dangled them once a program was cached past the request), `effective_module_roots_for`
adds the file's enclosing `package.toml` source root and project root (a nested
package resolves by bare name from a monorepo root), the workspace index resolves
each file's imports through that source root, `collect_toplevel_names` hoists
`last_line` out of its declaration loop (quadratic on large files), inlay hints
collect scope bindings once per request, and signature help reports the real
active parameter via `cursor.call_context_at`.  Regression tests:
`module_loader_test` (`test_cycle_regions_survive_the_request_boundary`),
`module_roots_test` (7), `cursor_test` (4, new file).

The VS Code X11 sweep (xdotool + spectacle; direct LSP probes for host parity)
then fixed four defects:

1. **Crash on `completionItem/resolve`** — the completion doc-comment scan
   compared line prefixes by slicing `name.len` bytes; a multi-byte code point
   crossing that window aborted the server (`str slice end must be a UTF-8
   boundary`; core-dumped and gdb-confirmed).  New `str.starts_with_at` compares
   bytes at an offset without slicing; used by the completion scan, the two
   `navigation` prefix scans, and the linter scans (`reserved_name_column`,
   `is_struct_decl`, `matches_word_at`, `platform_drift.find_from`).  Regression
   test in `completion_test`.
2. **Missing completion contexts vs the host** — `@[...` attributes (built-ins
   then declared), named arguments for struct constructors plus the
   already-provided filter (function parameters and type fields), and `name[...`
   specialization type lists.  Parameter items now carry the host's
   `parameter name: type` detail.  Unit tests cover all four.
3. **Duplicate diagnostics** — the server pushed `publishDiagnostics` on
   open/change while also serving pull diagnostics; VS Code showed each item
   twice in hovers and tab badges.  `handle_initialize` records
   `Workspace.pull_diagnostics_active` from the client capability, and
   `publish_for_uri` / `publish_empty_for_uri` skip pushes exactly as the host's
   `@pull_diagnostics_active` gate does.
4. **Hover on buffers with parse errors** — `resolve_cursor` bailed on any parse
   error; the host hovers the partial AST.  The bail is gone: definition and
   hover answer on broken buffers like the host.

Also removed the now-dead `cursor.call_name_at` / `callee_before` (the
text-based named-argument path and `call_context_at` supersede them).

Verification: self suite **22/0**; `test/mt` **61/0**; LSP harness **30/30**
capabilities with only the documented `typeDefinition/imported` row (70 requests
re-recorded); `refactor_guard --check` ok; bootstrap fixed point **holds**
(`stage2.c == stage3.c`).  Not re-measured: the corpus-wide lint / `lower` / CLI
sweeps (no output path changed).  The editor checks covered highlight across token
types, hover, completion (member, named-argument, attribute, specialization,
import, global), signature help, inlay hints, definition, references, rename,
document/workspace symbols and code lenses.

Known LSP residues left (all closed in session 132 — see that section): format-string
(`f"... #{`) completion still falls back to the global bucket (the host narrows to
values/functions/locals); `field_declaration_hover` still bails on parse
errors; imported attributes are not listed in `@[...` completion (the analysis
exposes only local `declared_attributes`).

## Session 130 — long-function closeout

Decomposed the remaining nine functions ≥ 200 lines, closing the target list
(`binding_at` stays excluded):

1. **`std_registry_lookup`** (`std_catalog.mt`) 238 -> 120 by collapsing each
   registry entry to the established inline `if name == "...": return ...`
   form.  The table stays in one function: splitting a homogeneous table would
   create cross-function duplicate windows (the session-122 `binding_at`
   lesson).
2. **`generate_internal`** (`bindgen.mt`) 221 -> 40 via
   `create_translation_unit` (85), `clang_ast_arguments`,
   `generate_from_clang_result` (92), `clang_failure_message`, and the shared
   `translation_unit_write_error`.
3. **`emit_format_string_helpers`** (`c_backend.mt`) 219 -> 4 via
   `emit_format_string_core` (99), `emit_format_string_length_helpers` (29),
   and `emit_format_string_append_helpers` (93), in the original emission
   order; C output is byte-identical.
4. **`load_context`** (`packages/lock.mt`) 218 -> 100 via
   `parse_lock_schema_version` (15), `validate_lock_root_package` (31), and
   `parse_lock_records` (90).
5. **`bindgen_command`** (`main/bindings_cli.mt`) 216 -> 87 via
   `parse_bindgen_args` (73) with `BindgenCliArgs`/`BindgenCliError`,
   `load_bindgen_policy` (11), `run_bindgen_with_report` (35),
   `run_bindgen_with_output` (23), and the shared
   `write_generated_source`/`print_generated`.
6. **`build_manifest`** (`packages/manifest.mt`) 213 -> 150 via
   `resolve_package_kind` (21), `resolve_manifest_source_root` (27),
   `resolve_manifest_profile` (15), `resolve_manifest_platform` (15), and
   `resolve_manifest_html_template` (22).
7. **`dump_ir_with_analyses`** (`sexpr.mt`) 212 -> 21 via
   `register_program_decl_kinds` (34) and the ten `ir_*_value` collection
   builders.
8. **`resolve_name_in_analysis`** (`lsp/navigation.mt`) 209 -> 56 via
   `function_name_hover` (18), `method_name_hover` (70),
   `value_name_hover` (28), `interface_name_hover` (48), and
   `type_name_hover` (57).
9. **`choose_registry_version`** (`packages/solver.mt`) 207 -> 62 via
   `load_registry_versions` (33), `select_matching_versions` (21),
   `filter_locked_registry_versions` (17), `locked_version_error` (15),
   `no_matching_version_error` (12), `append_version_requirement` (11), and
   `visit_registry_candidates` (77).

Structural: **168 files / 156,522 lines / 124,328 code**; 111 edges; 0
layering/naming/alias/vocabulary violations; 35 unused + 6 test-only exports;
**6,379 duplicated lines / 901 windows** (unchanged); **1 function >= 200
lines** (from 10; only the excluded `binding_at`, 385); 11 files >= 2,000; 0
markers; tests 21/61.  The +173 code lines are helper signatures and call
sites; the baseline refresh records the deliberate structure change.

Verification: dev suite 21/0; `test/mt` 61/0; full CLI **224/224**; `sexpr
lower` **715 match / 8 differ / 53 host-rejected / 0 self-failed of 776** (the
same eight documented artifacts); LSP **30/30 capabilities + the documented
`typeDefinition/imported` row**, recovery 6/6; bindgen **33 match / 0 differ /
0 error / 1 custom of 34**; `std list` byte-identical to the host and the
`emit-c` output for `examples/language_baseline.mt` byte-identical to the
stage2 compiler; bootstrap fixed point holds (`stage2.c == stage3.c`); guard
`--check --strict --ratchet`; guard tests 15/15; refactor gate 6/6.

Next: no long-function targets remain.  `binding_at` (385) stays excluded — a
constant table whose split raised duplication when attempted in session 122.

## Session 129 — dispatch/format/lint/AST splits and bounded test builds

Decomposed four long functions and fixed the `mtc test` memory accumulation
found while measuring the verification sweeps:

1. **`dispatch_method`** (`lsp/server.mt`) 202 -> 31 via
   `dispatch_known_method` returning `Option[bool]` (continue / exit /
   unhandled).
2. **`emit_decl`** (`pretty_printer/ast_formatter.mt`) 221 -> 147 via
   `emit_decl_struct` (returns the header index for inline comments),
   `emit_decl_variant`, and `emit_decl_when`.
3. **`stmts_structural_equal`** (`linter/linter.mt`) 204 -> 171 via
   `stmt_if_equal` and `stmt_for_equal`.
4. **`expr_value`** (`sexpr.mt`) 204 -> 191 via `expr_if_value` and
   `expr_match_value`.
5. **Memory: `mtc test` builds are region-scoped** (`main/test_cli.mt`).
   `build_runner_file` now compiles each synthesized runner inside a
   `heap.Region` and calls `release_all()` when the build finishes; diagnostics
   and build errors are copied out before the region is freed.  The parser/AST,
   analyzer, lowering IR, and C backend allocations are therefore reclaimed
   after every test file instead of accumulating until process exit.
   Measurements: `test projects/mtc` (21 files) 7.17 GB -> 2.80 GB, now bounded
   by its largest single build (`c_backend_test` 2.57 GB);
   `test/mt` (61 files) peaks at 135 MB; 21 trivial files peak at 10.8 MB.
   The remaining parallel spike is the parity harnesses spawning independent
   compilers (`-j`); use `--mem-mb` and a lower `-j` for heavy `lower` sweeps.

Structural: **168 files / 156,268 lines / 124,155 code**; 111 edges; 0
layering/naming/alias/vocabulary violations; 35 unused + 6 test-only exports;
**6,379 duplicated lines / 901 windows**; **10 functions >= 200 lines** (from
14); 11 files >= 2,000; 0 markers; tests 21/61.

Verification: dev suite 21/0; `mtc test projects/mtc` 21/0; `test/mt` 61/0
(peak 135 MB); full CLI **224/224**; `sexpr parse` **772 / 0 / 4 of 776**;
formatter **776/776 in all three modes**; focused lint **501 / 3 of 504**; LSP **30/30
+ the documented `typeDefinition/imported`**; guard
`--check --strict --ratchet`; bootstrap fixed point; refactor gate 6/6.

Next: `std_registry_lookup` (238), `generate_internal` (221),
`emit_format_string_helpers` (219), `load_context` (218), `bindgen_command`
(216), `build_manifest` (213), `dump_ir_with_analyses` (212),
`resolve_name_in_analysis` (209), and `choose_registry_version` (207).
`binding_at` (385) stays excluded.

## Session 128 — ordering, hover, type equality, and AST dump splits

Decomposed the next four long functions:

1. **`order_module_functions`** (`lowering/monomorphized.mt`) 240 -> 169 via
   `validate_spec_creation_graph` (the creation-graph fixpoint).
2. **`named_argument_label_hover`** (`lsp/navigation.mt`) 227 -> 167 via
   `find_aggregate_head` (+ `AggregateHead`) and `find_variant_arm_name`.
3. **`type_equals`** (`semantic/types.mt`) 223 -> 164 via
   `imported_type_matches` and `generic_type_matches`.
4. **`decl_value`** (`sexpr.mt`) 224 -> 182 via `decl_value_const`,
   `decl_value_function`, `decl_value_struct`, and `decl_value_fallback`.

Structural: **168 files / 156,177 lines / 124,093 code**; 111 edges; 0
layering/naming/alias/vocabulary violations; 35 unused + 6 test-only exports;
**6,379 duplicated lines / 901 windows**; **14 functions >= 200 lines** (from
18); 11 files >= 2,000; 0 markers; tests 21/61.

Verification: dev suite 21/0; full CLI **224/224**; `sexpr parse`
**772 / 0 / 4 of 776**; `sexpr lower` **715 / 3 / 53 / 5 of 776** (the same
eight artifacts); `check` diagnostics **501 / 0 / 0 / 3 of 504**; examples
**49/49 same**; LSP **30/30 + the documented `typeDefinition/imported`**;
guard `--check --strict --ratchet`; bootstrap fixed point; `test/mt` 61/0;
refactor gate 6/6.

Next: `std_registry_lookup` (238), `emit_decl` (221), `generate_internal`
(221), `emit_format_string_helpers` (219), `load_context` (218),
`bindgen_command` (216), `build_manifest` (213), `dump_ir_with_analyses` (212),
`resolve_name_in_analysis` (209), `choose_registry_version` (207),
`expr_value` (204), `stmts_structural_equal` (204), `dispatch_method` (202).
`binding_at` (385) stays excluded.

## Session 127 — lowering, manifest, linter, and semantic-token splits

Decomposed the next six long functions:

1. **`lower_async_fn`** (`lowering/async_cps.mt`) 260 -> 141 via
   `build_async_resume_body` (140).
2. **`lower`** (`lowering/lowering.mt`) 259 -> 162 via
   `append_synthetic_decls` and `collect_type_aliases`.
3. **`parse_package_manifest`** (`loader/package_manifest.mt`) 252 -> 193 via
   `finish_package_build` (output/assets/template construction).
4. **`lower_specialization_call`** (`lowering/lowering.mt`) 245 -> 142 via
   `lower_array_literal_call` and `lower_builtin_hook_call`.
5. **`exprs_structural_equal`** (`linter/linter.mt`) 247 -> 185 via
   `format_parts_equal`, `call_exprs_equal`, `match_exprs_equal`, and
   `proc_exprs_equal`.
6. **`classify_scan_identifier`** (`lsp/semantic_tokens.mt`) 245 -> 107 via
   `classify_declaration_name`, `classify_dot_member`, `classify_call_site`,
   and `classify_name_reference`.

Structural: **168 files / 156,088 lines / 124,036 code**; 111 edges; 0
layering/naming/alias/vocabulary violations; 35 unused + 6 test-only exports;
**6,379 duplicated lines / 901 windows**; **18 functions >= 200 lines** (from
24); 11 files >= 2,000; 0 markers; tests 21/61.

Verification: dev suite 21/0; full CLI **224/224**; `sexpr parse`
**772 / 0 / 4 of 776**; `sexpr lower` 715 match + 53 host-rejected with the
same eight artifacts (1 real differ, `memory_stress_test`; 7 `main*.mt` guard
artifacts whose differ/self-fail split varies with timing); `check`
diagnostics **501 / 0 / 0 / 3 of 504**; examples **49/49 same**; focused lint
**501 / 3 of 504**; LSP **30/30 capabilities + the documented
`typeDefinition/imported` entry**; guard `--check --strict --ratchet`;
bootstrap fixed point (`stage2.c == stage3.c`; stage2 self-test 21/0);
`test/mt` 61/0; refactor gate 6/6.

Next: `order_module_functions` (240), `std_registry_lookup` (238),
`named_argument_label_hover` (227), `decl_value` (224), `type_equals` (223),
`emit_decl` / `generate_internal` (221).  `binding_at` (385) stays excluded.

## Session 126 — build, dispatch, C preamble, check, parser, and test splits

Decomposed the next six long functions (all now below 200):

1. **`build`** (`build.mt`) 327 -> 180 via `prepare_build_toolchain`,
   `generate_build_c_source`, `write_temp_c_source`, `prepare_wasm_shell`, and
   `push_compile_arguments`.
2. **`dispatch_cli`** (`main.mt`) 301 -> 58 via `extract_global_options`,
   `extract_include_paths` (returning `IncludeExtraction`), and
   `dispatch_command` (157) carrying the command table.
3. **`generate_c`** (`c_backend`) 277 -> 180 via `emit_preamble` (88) and
   `emit_runtime_helpers` (15); span-type collection stays in the driver.
4. **`check_command`** (`main.mt`) 264 -> 75 via `check_one_file`
   (`CheckFileResult` counts); directory expansion reuses
   `collect_lint_source_files`, and the dead `file_count` local is gone.
5. **`parse_primary`** (`parser/specialization.mt`) 263 -> 134 via
   `parse_string_primary`, `keyword_identifier_matches`/
   `parse_keyword_identifier`, and `parse_paren_primary`.
6. **`test_command`** (`main/test_cli.mt`) 253 -> 72 via
   `parse_test_limit_flags` and `parse_test_build_flags` plus the two flag
   structs.

Structural: **168 files / 155,893 lines / 123,892 code**; 111 edges; 0
layering/naming/alias/vocabulary violations; 35 unused + 6 test-only exports;
**6,379 duplicated lines / 901 windows**; **24 functions >= 200 lines** (from
30); 11 files >= 2,000; 0 markers; tests 21/61.

Verification: dev suite 21/0; full CLI **224/224**; `sexpr parse`
**772 / 0 / 4 of 776**; `check` diagnostics **501 / 0 / 0 / 3 of 504**;
examples **49/49 same**; guard `--check --strict --ratchet`; bootstrap fixed
point (`stage2.c == stage3.c`; stage2 self-test 21/0); `test/mt` 61/0.

Next: `lower_async_fn` (260), `lower` (259), `parse_package_manifest` (252),
`exprs_structural_equal` (247), `lower_specialization_call` (245),
`classify_scan_identifier` (245), and `order_module_functions` (240).

## Session 125 — command and parser-section decomposition

Completed the session-124 target list.

1. **`build`/`run` share one flag parser** (`main/build_cli.mt`).  `BuildOptions`
   and `parse_command_options` replace the two near-identical loops; the mode
   gates `--clean`/`--kind` and the `--` program-argument split, and the
   diagnostics are unchanged.  `build_command` drops 526 -> 197 and
   `run_command` 401 -> 161, split into `resolve_build_output` (effective source
   plus bundle/clean destinations), `run_build_clean`,
   `compute_build_cache_key`, `try_cached_build`, `resolve_run_output`, and
   `try_cached_run`.  The two parsers differed only in those two build-only
   options and the program-argument split; every option literal is distinct, so
   the unified check order is behaviorally equivalent.
2. **`lint_command` decomposition** (`main.mt`).  `LintFlags` +
   `parse_lint_options`, `collect_lint_source_files`, and `lint_one_file`
   (read/fix/analysis/timings/report) replace the 366-line body; the command
   shell is 117 lines and the per-file scan is one helper.
3. **`print_command_help` family split** (`cli_help.mt`, generator
   `tools/gen_cli_help.rb`).  The generator now emits five family helpers
   (`print_cli/project/source/tooling/server_command_help`) and a 12-line
   dispatcher; the help strings stay inline in declaration order (no constant
   tables).  The generator validates that the family list covers `COMMANDS`
   exactly, and `--check` remains byte-identical.
4. **Parser call-args section** (`parser/call_args.mt`).  `parse_call_args`
   moved out of parser.mt; parser.mt and expressions.mt import it (same-rank
   parser cycle).  It calls the `pstate` helpers directly and the public
   `parser.check_name`/`check_next`/`keyword_token_check` through the alias.
   parser.mt is 1,290 lines (from 1,326).
5. **Guard measurement fix** (`lib/milk_tea/tooling/refactor_guard.rb`).  The
   function-end scan stopped at a multi-line signature's closing `)`, excluding
   those bodies from the size and duplication metrics.  It now advances to the
   signature's `:`.  This surfaced `build` (327) and
   `classify_scan_identifier` (245) and corrected the duplication baseline to
   6,351 lines / 898 windows.  Guard tests are 15/15 (one new fixture); the
   baseline refresh is a measurement correction, not growth.

Structural: **168 files / 155,727 lines / 123,783 code**; 111 edges; 0
layering/naming/alias/vocabulary violations; 35 unused + 6 test-only exports;
**6,351 duplicated lines / 898 windows** (corrected; the old scan skipped
multi-line function bodies); **30 functions >= 200 lines** (24 before the
correction); 11 files >= 2,000; 0 markers; tests 21/61.

Verification: dev suite 21/0; full CLI **224/224**; `sexpr parse`
**772 match / 0 differ / 4 host-rejected of 776**; `sexpr lower`
**715 / 3 / 53 / 5 of 776** — the same eight artifacts (`main.mt`,
`build_cli.mt`, and `memory_stress_test` differ; the other five `main/*.mt`
self-fail on the guard); examples **49/49 same**; focused lint parity
**501 / 3 of 504** (the documented residue); guard
`--check --strict --ratchet`; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining long functions, led by `dispatch_cli` (301), `generate_c`
(277), and `check_command` (264); `binding_at` (385) stays excluded because its
attempted split raised duplication.

## Session 124 — identifier member resolution

Extracted the bare-identifier arm of `lower_member_access` into
`lower_identifier_member` (152 lines): variant constructors, synthetic type
constants, static members, import aliases, and module-qualified
specialization constructors.  The helper returns `Option[ptr[ir.Expr]]`; the
caller returns the value or falls through to the SoA/index and struct-field
paths.

- `lower_member_access` drops from 331 to 190 lines; `lowering.mt` is 18,433
  lines / 13,577 code (from 18,421 / 13,570); its max function drops from 331
  to 259.
- Long functions drop from **29 to 28**; duplication stays at 5,154.
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; **examples 49/49
  same** (C output byte-identical); lower parity **714/2/53/6 of 775** (same
  eight artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c
  == stage3.c`; stage2 self-test 21/0).
- Structural baseline refreshed: 167 files / 123,746 code lines; 167 alias
  modules; 111 edges; 5,154 duplicated lines; 28 functions >= 200 lines; 11
  files >= 2,000 code lines.

Next: `build_command` 529, `lint_command` 368, or `print_command_help` 344
(avoid constant-table splits), plus the parser call-args section.

## Session 123 — lower_module declaration arms

Extracted five declaration-lowering arms from `lower_module` into per-kind
helpers: `lower_module_function_decl` (29 lines), `lower_module_struct_decl`
(19), `lower_module_var_decl` (53), `lower_module_const_decl` (102), and
`lower_module_event_decl` (22).  Each helper re-matches the declaration and
takes its output vector by reference; the module's `ctx` is already a ref, so
the helpers pass it directly.

- `lower_module` drops from 381 to 193 lines; `monomorphized.mt` is 1,382
  lines / 1,102 code (from 1,342 / 1,072); its max function drops from 376 to
  240.
- Long functions drop from **30 to 29**; duplication stays at 5,154.
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; **examples 49/49
  same** (C output byte-identical); lower parity **714/2/53/6 of 775** (same
  eight artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c
  == stage3.c`; stage2 self-test 21/0).
- Structural baseline refreshed: 167 files / 123,739 code lines; 167 alias
  modules; 111 edges; 5,154 duplicated lines; 29 functions >= 200 lines; 11
  files >= 2,000 code lines.

Next: `build_command` 529, `lint_command` 368, or `print_command_help` 344
(avoid constant-table splits), plus the parser call-args section.

## Session 122 — parallel worker extraction

First parallel lowering decomposition: the 160-line per-body worker
construction loop moved out of `lower_parallel_block` into
`build_parallel_workers`.  The helper takes `ctx`, `bodies`, `infos`,
`uid_base`, `void_ty`, `void_ptr` and preserves the capture analysis, the
synthetic worker functions, and the `SpawnBlockInfo` population.

- `lower_parallel_block` drops from 271 to 115 lines; the helper is 160.
  `parallel.mt` is 1,031 lines / 923 code (from 1,027 / 921); its max function
  drops from 269 to 181.
- Long functions drop from **31 to 30**; duplication stays at 5,154.
- A first attempt split `toolchain_bindings.binding_at` (a 385-line constant
  table) into range helpers; it raised duplication from 5,154 to 5,498, so it
  was reverted.  Constant tables are a poor split target under the windowed
  duplication metric.
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; **examples 49/49
  same** (C output byte-identical); refactor gate 6/6; bootstrap fixed point
  holds (`stage2.c == stage3.c`; stage2 self-test 21/0).
- Structural baseline refreshed: 167 files / 123,709 code lines; 167 alias
  modules; 111 edges; 5,154 duplicated lines; 30 functions >= 200 lines; 11
  files >= 2,000 code lines.

Next: `build_command` 529, `lower_module` 381, `lint_command` 368, or
`print_command_help` 344 (avoid constant-table splits), plus the parser
call-args section.

## Session 121 — lower_expr decomposition

Seventh lowering decomposition: `lower_expr` (459 lines) became a 146-line
dispatcher plus three per-kind helpers — `lower_identifier_expr` (64),
`lower_binary_expr` (197), and `lower_specialization_expr` (67).  The helpers
take the arm fields as parameters; the specialization helper carries its own
`unsafe:` wrapper for the callee pointer read.

- `lowering.mt` is 18,421 lines / 13,570 code (from 18,410 / 13,565); its
  largest function drops from **459 to 331 lines**.
- Long functions drop from **32 to 31**.
- Removed the now-unused `std.stdio` and `mtc.semantic.expressions` imports.
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; **examples 49/49
  same** (C output byte-identical); lower parity **714/8/53/0 of 775**
  (unchanged); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).
- Structural baseline refreshed: 167 files / 123,707 code lines; 167 alias
  modules; 111 edges; 5,154 duplicated lines; 31 functions >= 200 lines; 11
  files >= 2,000 code lines.

Next: `build_command` 526 or `toolchain_bindings` 385, the parser call-args
section, and the remaining long functions.

## Session 120 — parser expression-forms module

Sixth parser split: move the expression forms out of `parser/parser.mt` into
`parser/expression_forms.mt` — if/match/proc/unsafe expressions, the `is`
desugaring, and the `T<-expr` prefix cast (9 functions / 210 code lines).

- `expression_forms.mt` is 257 lines / 210 code (max function 44); `parser.mt`
  is 1,324 lines / 1,051 code (from 1,574 / 1,252).
- `parse_if_expr`, `parse_match_expr`, `parse_match_expr_arm_into`,
  `parse_proc_expr_after_proc`, `parse_unsafe_expr`, `is_desugar` and
  `try_parse_prefix_cast_expr` are public; all helpers the block calls were
  already public (`known_type_like_name`, `check_next`, `block_expr`,
  `alloc_expr`, `alloc_stmt`).  `expressions.mt`, `specialization.mt` and
  `statements.mt` now call `expression_forms.*`.  The parser area keeps its
  same-rank cycle (111 edges, 0 violations); the alias table adds
  `parser.expression_forms` (167 modules).
- The moved bodies are identical after the prefix/visibility normalization
  (242 lines before the new header).
- Parse parity: **772 match / 0 differ / 4 host-rejected of 776**.
- Lower parity: **714 match / 8 differ / 53 host-rejected / 0 self-failed of
  775**; the new module matches and the same eight documented artifacts remain.
- Structural baseline refreshed: 167 files / 123,702 code lines; 167 alias
  modules; 111 edges; 5,154 duplicated lines; 32 functions >= 200 lines; 11
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; parse parity
772/0/4 of 776; lower parity 714/8/53/0 of 775; refactor gate 6/6; bootstrap
fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: call arguments (the last parser section), then the remaining long
functions.

## Session 119 — parser specialization module

Fifth parser split: move the specialization-target disambiguation out of
`parser/parser.mt` into `parser/specialization.mt` — the identifier/target
checks, definite/explicit type-argument analysis, named-argument detection,
`specialization_value_target`/`specialization_call_target`, and `parse_primary`
(14 functions / 382 code lines).

- `specialization.mt` is 421 lines / 382 code (max function 263, the moved
  `parse_primary`); `parser.mt` is 1,574 lines / 1,252 code (from 1,987 /
  1,625).
- `specialization_value_target`, `specialization_call_target` and
  `parse_primary` stay public; parser exposes the seven helpers the block
  calls (`known_type_like_name`, `keyword_token_check`, `parse_float_literal`,
  `parse_char_value`, `parse_format_string_expr`, `skip_attribute_content`,
  `parse_proc_expr_after_proc`).  `expressions.mt` now calls
  `specialization.parse_primary` and the two target predicates.  The parser
  area keeps its same-rank cycle (111 edges, 0 violations); the alias table
  adds `parser.specialization` (166 modules).
- The moved bodies are identical after the prefix/visibility normalization
  (405 lines before the new header).
- Parse parity: **770 match / 0 differ / 4 host-rejected of 774** (clean on the
  settled rerun; the first showed a transient cache-miss diff).
- Lower parity: **713 match / 4 differ / 53 host-rejected / 4 self-failed of
  774**; the new module matches and the same eight documented artifacts remain
  (this run split the guard aborts between differ and self-fail).
- Structural baseline refreshed: 166 files / 123,690 code lines; 166 alias
  modules; 111 edges; 5,154 duplicated lines; 32 functions >= 200 lines; 11
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; parse parity
770/0/4 of 774; lower parity 713/4/53/4 of 774; refactor gate 6/6; bootstrap
fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the expression-form sections (if/match/proc/unsafe/is/prefix-cast) and
call arguments, then the remaining long functions.

## Session 118 — lower_async_fn decomposition

First async CPS decomposition: `lower_async_fn` (590 lines) became a 262-line
orchestrator plus three phase helpers — `emit_async_vtable` (ready,
set_waiter, release and take_result, ~139 lines), `emit_async_cancel_fn`
(~95), and `emit_async_constructor` (~101).  The helpers take the shared
frame/param state; the vtable and cancel helpers recreate their bool/void,
`bool_true`, `wake_fn_ty` and linkage-name locals, and the constructor
recreates `frame_ty`/`resume_c`/`task_ty` and the five vtable names.

- `async_cps.mt` is 1,782 lines / 1,335 code (from 1,751 / 1,310); its largest
  function drops from **587 to 260 lines**.
- The first extraction pushed the long-function count from 32 to 33 because
  the vtable helper was still 229 lines; extracting the cancel builder brought
  it back to **32**.
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; **examples 49/49
  same** (C output byte-identical); refactor gate 6/6; bootstrap fixed point
  holds (`stage2.c == stage3.c`; stage2 self-test 21/0).
- Structural baseline refreshed: 165 files / 123,680 code lines; 165 alias
  modules; 111 edges; 5,154 duplicated lines; 32 functions >= 200 lines; 11
  files >= 2,000 code lines.

Next: the remaining parser sections (specialization/expression forms/call
arguments) and the remaining long functions.

## Session 117 — generate_c decomposition

First c_backend decomposition: `generate_c` (537 lines) became a 277-line
orchestrator plus two phase helpers — `emit_program_types` (the struct, union,
tuple, variant, enum, task, type-alias, span and SoA type block, 150 lines) and
`emit_program_bodies` (forward declarations, checked accessors, string
literals, equality/slice helpers, constants, globals, static asserts,
str_buffer/argv helpers, and function bodies, 112 lines).

- `c_backend.mt` is 8,042 lines / 6,128 code (from 8,031 / 6,121); its largest
  function drops from **537 to 277 lines**.
- `emit_program_types` takes `e`/`program`/`span_types`/`tuple_types`/
  `gen_variants`/`opt_structs`/`funcs`, keeps mutable locals for the two
  `ref_of` calls, and both helpers declare their own loop index `i` (the
  orchestrator's `i` is no longer borrowed).
- The now-unused `std.libc` import was removed.
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; **examples 49/49
  same** (C output byte-identical); refactor gate 6/6; bootstrap fixed point
  holds (`stage2.c == stage3.c`; stage2 self-test 21/0).
- Structural baseline refreshed: 165 files / 123,655 code lines; 165 alias
  modules; 111 edges; 5,154 duplicated lines; 32 functions >= 200 lines; 11
  files >= 2,000 code lines.

Next: `lower_async_fn` 587 lines, then the remaining parser sections
(specialization/expression forms/call arguments).

## Session 116 — parser declaration-forms module

Fourth parser split: move the declaration forms out of `parser/parser.mt`
into `parser/decl_forms.mt` — structs, enums, variants, interfaces, opaque
types, extending blocks, methods, extern/foreign declarations, events, `when`
declarations, attributes, and signatures (31 functions / 781 code lines).

- `decl_forms.mt` is 875 lines / 781 code (max function 79); `parser.mt` is
  1,987 lines / 1,625 code (from 2,846 / 2,395) and is no longer a 2,000-line
  file; the project total of files >= 2,000 code lines drops from 12 to 11.
- `parse_struct_decl`, `drain_pending_decls`, `parse_struct_member`,
  `parse_qualified_name_with_type_args`, `parse_type_alias`, `parse_enum_decl`,
  `parse_variant_decl`, `parse_interface_decl`, `parse_opaque_decl`,
  `parse_extending_block`, `parse_extern_decl`, `parse_foreign_decl`,
  `parse_static_assert`, `parse_event_decl`, `parse_when_decl` and
  `parse_attribute_decl` are public; parser exposes the five helpers the block
  calls (`recover_top_level`, `check_next`, `parse_int_literal`,
  `parse_attribute_applications`, `parse_decl`).  `declarations.mt` now calls
  `decl_forms.parse_qualified_name_with_type_args`.  The parser area keeps its
  same-rank cycle (111 edges, 0 violations); the alias table adds
  `parser.decl_forms` (165 modules).
- The moved bodies are identical after the prefix/visibility normalization
  (858 lines before the new header).
- Parse parity: **769 match / 0 differ / 4 host-rejected of 773** (clean on the
  settled rerun; the first showed a transient cache-miss diff).
- Lower parity: **712 match / 8 differ / 53 host-rejected / 0 self-failed of
  773**; the new module matches and the same eight documented artifacts remain
  (this run classified the six `main/*.mt` guard aborts as differ again).
- Structural baseline refreshed: 165 files / 123,648 code lines; 165 alias
  modules; 111 edges; 5,154 duplicated lines; 32 functions >= 200 lines; 11
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; parse parity
769/0/4 of 773; lower parity 712/8/53/0 of 773; refactor gate 6/6; bootstrap
fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: `generate_c` and `lower_async_fn` (the two largest functions), then the
remaining parser sections (specialization/expression forms/call arguments).

## Session 115 — parser declarations module

Third parser split: move the declaration layer out of `parser/parser.mt` into
`parser/declarations.mt` — const/var/function declarations, parameter lists,
type references, and block bodies (17 functions / 509 code lines).

- `declarations.mt` is 566 lines / 509 code (max function 72); `parser.mt` is
  2,846 lines / 2,395 code (from 3,401 / 2,893).
- `parse_const_decl`, `parse_var_decl`, `parse_function_def`,
  `parse_optional_c_name`, `parse_declaration_type_params`, `parse_params`,
  `parse_type_ref`, `parse_named_type_ref`, `parse_type_argument`, `parse_block`
  and `parse_block_body` are public; parser exposes the six helpers the block
  calls (`recover_statement`, `check_next`, `parse_string_content`,
  `alloc_stmt`, `alloc_decl`, `parse_qualified_name_with_type_args`).
  `statements.mt` and `expressions.mt` now call `declarations.parse_type_ref` /
  `parse_block_body` / `parse_type_argument`.  The parser area keeps its
  same-rank cycle (111 edges, 0 violations); the alias table adds
  `parser.declarations` (164 modules).  The two `parse_source_file` locals named
  `declarations` were renamed `decls` to avoid the module alias.
- The moved bodies are identical after the prefix/visibility normalization
  (550 lines before the new header).
- Parse parity: **768 match / 0 differ / 4 host-rejected of 772** (the first
  run showed one transient cache-miss diff; the settled rerun is clean).
- Lower parity: **711 match / 2 differ / 53 host-rejected / 6 self-failed of
  772**; the new module matches and the same eight documented artifacts remain.
- Structural baseline refreshed: 164 files / 123,636 code lines; 164 alias
  modules; 111 edges; 5,154 duplicated lines; 32 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; parse parity
768/0/4 of 772; lower parity 711/2/53/6 of 772; refactor gate 6/6; bootstrap
fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the declaration tail (struct/enum/variant/interface/opaque/extending/
extern/foreign/event/when parsers), then `generate_c` / `lower_async_fn`.

## Session 114 — parser expressions module

Second parser split: move the expression layer out of `parser/parser.mt` into
`parser/expressions.mt` — the precedence-climbing expression parser and its
specialization-target disambiguation (20 functions / 317 code lines).

- `expressions.mt` is 369 lines / 317 code (max function 51); `parser.mt` is
  3,401 lines / 2,893 code (from 3,763 / 3,203).
- `parse_expr`, `parse_unary`, `specialization_target` and
  `parse_bitwise_xor` are public; parser exposes the 11 helpers the expressions
  call (`matching_rbracket_index`, `parse_type_argument`,
  `specialization_value_target`, `specialization_call_target`, `parse_primary`,
  `parse_if_expr`, `parse_match_expr`, `parse_unsafe_expr`, `is_desugar`,
  `try_parse_prefix_cast_expr`, `parse_call_args`).  `statements.mt` now calls
  `expressions.parse_expr` / `expressions.parse_bitwise_xor`.  The parser area
  keeps its same-rank cycle (111 edges, 0 violations); the alias table adds
  `parser.expressions` (163 modules).
- The moved bodies are identical after the prefix/visibility normalization
  (357 lines before the new header).
- Parse parity: **767 match / 0 differ / 4 host-rejected of 771** (the first
  run showed one transient cache-miss diff; the settled rerun is clean).
- Lower parity: **710 match / 2 differ / 53 host-rejected / 6 self-failed of
  771**.  The eight artifacts are unchanged: `memory_stress_test` and
  `main.mt` differ, and the six `main/*.mt` submodules hit the known 50M
  UTF-8 guard (standalone `std_cli` aborts at 31 s, rc 134); under the sweep's
  parallel load they are classified as self-fail rather than diff.  The new
  expressions module matches.
- Structural baseline refreshed: 163 files / 123,623 code lines; 163 alias
  modules; 111 edges; 5,170 duplicated lines; 32 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; parse parity
767/0/4 of 771; lower parity 710/2/53/6 of 771 (eight documented artifacts);
refactor gate 6/6; bootstrap fixed point holds (`stage2.c == stage3.c`;
stage2 self-test 21/0).

Next: parser declarations/call-args, then the `generate_c` / `lower_async_fn`
orchestration functions.

## Session 113 — analyzer check_module_opts decomposition

Sixth analyzer decomposition: `check_module_opts` (190 lines) dropped to 111
lines by moving its 82-line `Context` literal into a `create_context`
constructor (91 lines).  The constructor takes `module_name`,
`imported_modules`, and `require_resolved_imports`; the pipeline and the
`Analysis` assembly stay in the entry point.

- `analyzer.mt` is 9,683 lines / 7,204 code (from 9,679 / 7,202).
- The analyzer's largest function drops from **190 to 109 lines**; long
  functions stay at **32** (none crosses 200 now).
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; diagnostic parity
  **501 agree / 0 verdict / 0 position / 3 message of 504** (unchanged); parse
  parity 766/0/4 of 770; lower parity 709/8/53 of 770 (same eight documented
  artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).

Next: parser expressions/declarations and the `generate_c` /
`lower_async_fn` orchestration functions.

## Session 112 — analyzer resolve_named decomposition

Fifth analyzer decomposition: `resolve_named` (116 lines) became a 50-line
lookup chain plus three phase helpers — `resolve_generic_type` (generic
constructors, including the explicit `ref` lifetime argument),
`resolve_registered_type` (registered builtin/module/local type names), and
`fold_qualified_const_type` (module-qualified constants in type-argument
position).  The qualified-constant helper returns `ty_error` when no fold
applies and the caller continues to the unresolved-name checks.

- `analyzer.mt` is 9,679 lines / 7,202 code (from 9,664 / 7,193); its largest
  function remains `check_module_opts` at 190 lines.
- Long functions stay at **32**; all other metrics unchanged (162 alias
  modules, 111 edges, 5,170 duplicated lines).
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; diagnostic parity
  **501 agree / 0 verdict / 0 position / 3 message of 504** (unchanged); parse
  parity 766/0/4 of 770; lower parity 709/8/53 of 770 (same eight documented
  artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).

Next: `check_module_opts` 190, then parser expressions/declarations and the
`generate_c` / `lower_async_fn` orchestration functions.

## Session 111 — analyzer infer_binary decomposition

Fourth analyzer decomposition: `infer_binary` (134 lines) became a 73-line
orchestrator plus three phase helpers — `infer_numeric_binary_type` (numeric
promotion and literal adaptation), `infer_simd_binary_type` (vector
arithmetic), and `harmonize_float_binary_operands` (float-literal
re-inference).  The SIMD helper returns `ty_error` for no match and the caller
continues; the numeric helper is called only under the original numeric guard.

- `analyzer.mt` is 9,664 lines / 7,193 code (from 9,649 / 7,184); its largest
  function remains `check_module_opts` at 190 lines.
- Long functions stay at **32**; all other metrics unchanged (162 alias
  modules, 111 edges, 5,170 duplicated lines).
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; diagnostic parity
  **501 agree / 0 verdict / 0 position / 3 message of 504** (unchanged); parse
  parity 766/0/4 of 770; lower parity 709/8/53 of 770 (same eight documented
  artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).

Next: `check_module_opts` 190 and `resolve_named` 116, then parser
expressions/declarations and the `generate_c` / `lower_async_fn` orchestration
functions.

## Session 110 — analyzer check_stmt decomposition

Third analyzer decomposition: `check_stmt_inner` (160 lines) became a 62-line
match dispatcher plus five statement-form helpers — `check_return_stmt`,
`check_if_stmt`, `check_while_stmt`, `check_match_stmt`, and
`check_assignment_stmt`.  The if/match helpers carry their own `unsafe:`
wrapper for the arm loops' pointer reads; the while helper takes the nullable
body pointer directly.

- `analyzer.mt` is 9,649 lines / 7,184 code (from 9,627 / 7,172); its largest
  function remains `check_module_opts` at 190 lines.
- Long functions stay at **32**; all other metrics unchanged (162 alias
  modules, 111 edges, 5,170 duplicated lines).
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; diagnostic parity
  **501 agree / 0 verdict / 0 position / 3 message of 504** (unchanged); parse
  parity 766/0/4 of 770; lower parity 709/8/53 of 770 (same eight documented
  artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).

Next: `check_module_opts` 190, `infer_binary` 136, `resolve_named` 116, then
parser expressions/declarations and the `generate_c` / `lower_async_fn`
orchestration functions.

## Session 109 — analyzer check_member decomposition

Second analyzer decomposition: `check_member` (174 lines) became a 50-line
match dispatcher plus four receiver-type helpers — `check_named_member`,
`check_imported_receiver_member`, `check_primitive_member`, and
`check_generic_member`.  The helpers take the receiver fields as parameters;
the existing `unsafe:` blocks moved with their bodies.

- `analyzer.mt` is 9,627 lines / 7,172 code (from 9,611 / 7,164); its largest
  function remains `check_module_opts` at 190 lines.
- Long functions stay at **32**; all other metrics unchanged (162 alias
  modules, 111 edges, 5,170 duplicated lines).
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; diagnostic parity
  **501 agree / 0 verdict / 0 position / 3 message of 504** (unchanged); parse
  parity 766/0/4 of 770; lower parity 709/8/53 of 770 (same eight documented
  artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).

Next: `check_module_opts` 190, `check_stmt_inner` 160, `infer_binary` 136,
`resolve_named` 116, then parser expressions/declarations and the
`generate_c` / `lower_async_fn` orchestration functions.

## Session 108 — analyzer infer_expr decomposition

Analyzer module extraction is blocked: every cohesive section (binding ids,
structural collection, type resolution, interface conformance, expression
inference) takes the private `Context`, so moving one would expose the
analyzer's internal state wholesale.  The analyzer track therefore starts with
an in-file decomposition of its largest dispatcher.

- `infer_expr_inner` (243 lines) became an 81-line dispatcher plus nine
  per-kind helpers: integer literal, index access, unsafe, await, null literal,
  proc, if, match, and detach.  The helper bodies are the original arm
  statements with the arm fields rebound to parameters; helpers whose pointer
  reads moved out of the dispatcher's outer `unsafe:` block carry their own
  `unsafe:` wrapper.
- `analyzer.mt` is 9,611 lines / 7,164 code (from 9,580 / 7,143); its largest
  function is now `check_module_opts` at 190 lines (was `infer_expr_inner` at
  243).
- Long functions drop from **33 to 32**; all other metrics are unchanged
  (162 alias modules, 111 edges, 5,170 duplicated lines).
- Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; diagnostic parity
  **501 agree / 0 verdict / 0 position / 3 message of 504** (unchanged); parse
  parity 766/0/4 of 770; lower parity 709/8/53 of 770 (same eight documented
  artifacts); refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
  stage3.c`; stage2 self-test 21/0).

Next: continue the analyzer's long functions (`check_module_opts` 190,
`check_member` 174, `check_stmt_inner` 160, `infer_binary` 136, `resolve_named`
116), then parser expressions/declarations and the `generate_c` /
`lower_async_fn` orchestration functions.

## Session 107 — parser statements module

First parser split: move the statement layer out of `parser/parser.mt` into
`parser/statements.mt` — the statement dispatcher and every statement form
(locals, control flow, match, defer, unsafe, parallel/gather, emit, and the
inline forms), 28 functions / 829 code lines.

- `statements.mt` is 905 lines / 829 code (max function 105);
  `parser.mt` is 3,763 lines / 3,203 code (from 4,657 / 4,024).
- `parse_statement`, `parse_pattern`, `is_wildcard_match` and
  `parse_match_arm_into` are public; parser exposes the 14 core helpers the
  statements call (`consume_or_sync`, `panic_error_expr`, `recover_statement`,
  `recover_match_arm`, `check_next`, `block_expr`, `alloc_expr`, `alloc_stmt`,
  `parse_decl`, `parse_type_ref`, `parse_block_body`, `parse_expr`,
  `parse_bitwise_xor`, `parse_match_expr_arm_into`) plus the nine parser-local
  token wrappers.  Token access in the new module is `pstate.*` for the ten
  state helpers and `parser.*` for the nine parser-local wrappers.  The parser
  area gains a same-rank cycle (111 edges, 0 violations); the alias table adds
  `parser.statements` (162 modules).
- The moved bodies are identical after the prefix/visibility normalization
  (891 lines before the new header).
- Duplication drops from 789 / 5,228 to **771 / 5,170**; the window clustering
  changed with the module boundary.
- Parse parity: **766 match / 0 differ / 4 host-rejected of 770** (clean).
- Lower parity: **709 match / 8 differ / 53 host-rejected / 0 self-rejected of
  770**.  The 8 are the documented `memory_stress_test` lifetime-name artifact,
  `main.mt`, and its six `main/*.mt` submodules — all six abort in the known
  50M-iteration UTF-8 guard under both the host-built stage1 and stage2
  (`std_cli` and `bindings_cli` re-checked explicitly), so they are not
  regressions.  The sweep now covers the post-session-91 modules for the first
  time; the honest count replaces the old 699 / 2 / 53 of 754.
- Structural baseline refreshed: 162 files / 123,554 code lines; 162 alias
  modules; 111 edges; 5,170 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; parse parity
766/0/4 of 770; lower parity 709/8/53 of 770 (8 documented); refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the analyzer, then parser expressions/declarations; the largest functions
remain `lower_async_fn` 587, `generate_c` 537, `build_command` 526,
`lower_expr` 459 and `run_command` 401.

## Session 106 — bindgen nullable-report module

Fifth bindgen split: move the nullable-policy report out of `bindgen.mt` into
`bindgen/nullable_report.mt` — the parameter/return override comparison and
release helpers, `build_nullable_report`, and its JSON text writer (9 functions
+ 2 report structs / 210 code lines).

- `nullable_report.mt` is 243 lines / 210 code (max function 25); `bindgen.mt`
  is 3,187 lines / 2,713 code (from 3,424 / 2,917).
- `build_nullable_report` is public for the generation pipeline;
  `uint_to_str`, `map_type`, `CDecl` and `BindgenOptions` are referenced through
  the `bindgen` alias, and the policy lookups through `nullable_policy`.  The
  bindgen area keeps its same-rank edge (111 edges, 0 violations); the alias
  table adds `bindgen.nullable_report` (161 modules).
- The moved bodies are verbatim (232 lines before the new header); the new
  module imports `std.str` for `str.compare`.
- Bindgen parity: **33 match / 0 differ / 0 error / 1 custom of 34**.
- Structural baseline refreshed: 161 files / 123,546 code lines; 161 alias
  modules; 111 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; bindgen parity
33/34 (1 custom); refactor gate 6/6; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: parser and analyzer; the largest functions remain `lower_async_fn` 587,
`generate_c` 537, `build_command` 526, `lower_expr` 459 and `run_command` 401.
`bindgen.mt` is now 3,187 lines, down from 4,772 at the start of the bindgen
splits.

## Session 105 — bindgen options-JSON module

Fourth bindgen split: move the `--options-json` loader out of `bindgen.mt`
into `bindgen/options_json.mt` — the raw-binding metadata table loader, its
release, and the typed JSON field helpers (9 functions / 165 code lines).

- `options_json.mt` is 194 lines / 165 code (max function 50); `bindgen.mt` is
  3,424 lines / 2,917 code (from 3,609 / 3,075).
- `load_options_json` and `release_options_json` stay public; `jget_bool` is
  public for the two declaration-selection call sites.  `ModuleImport` and
  `BindgenOptions` stay in bindgen and are referenced through the `bindgen`
  alias.  The bindgen area keeps its same-rank edge (111 edges, 0 violations);
  the alias table adds `bindgen.options_json` (160 modules).
- `main/bindings_cli.mt` now calls `options_json.load_options_json` /
  `options_json.release_options_json`; its local `options_json` flag was renamed
  `options_json_path` to avoid the module alias.
- `bindgen.mt` drops its now-unused `std.mem.heap` import.
- The moved bodies are verbatim (180 lines before the new header).
- Bindgen parity: **33 match / 0 differ / 0 error / 1 custom of 34**.
- Structural baseline refreshed: 160 files / 123,540 code lines; 160 alias
  modules; 111 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; bindgen parity
33/34 (1 custom); refactor gate 6/6; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the nullable-policy report section still in bindgen, then parser and
analyzer; the largest functions remain `lower_async_fn` 587, `generate_c` 537,
`build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 104 — bindgen macro-probe module

Third bindgen split: move the macro constant probes out of `bindgen.mt` into
`bindgen/macro_probes.mt` — `#define` discovery, macro-body normalisation,
constant lowering, initializer-list lowering, and the synthetic probe
declarations (17 functions + `MACRO_PROBE_PREFIX` + `ArrayTypeInfo` / 483 code
lines).

- `macro_probes.mt` is 539 lines / 489 code (max function 52); `bindgen.mt` is
  3,609 lines / 3,075 code (from 4,137 / 3,557).
- `MACRO_PROBE_PREFIX`, `first_inner_child`, `macro_candidates` and
  `lower_constant` are public; bindgen exposes the ten helpers the probes call
  (`str_has_prefix`, `uint_to_str`, `absolute_path`, `tracked_macro_file`,
  `allowed_declaration_name`, `find_aggregate_node`, `uppercase_macro_name`,
  `find_macro_index`, `release_macro_names`, `is_ident_byte`) plus
  `BindgenOptions`.  The probe's map-failure writes go through
  `set_bindgen_map_failed` / `bindgen_map_failed_flag`.  The bindgen area keeps
  its same-rank edge (111 edges, 0 violations); the alias table adds
  `bindgen.macro_probes` (159 modules).
- The moved bodies are identical after the binding prefixes and the map-failure
  accessor rewrite (526 lines before the new header).
- Bindgen parity: **33 match / 0 differ / 0 error / 1 custom of 34**.
- Structural baseline refreshed: 159 files / 123,532 code lines; 159 alias
  modules; 111 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; bindgen parity
33/34 (1 custom); refactor gate 6/6; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: bindgen's options-JSON section, then parser and analyzer; the largest
functions remain `lower_async_fn` 587, `generate_c` 537, `build_command` 526,
`lower_expr` 459 and `run_command` 401.

## Session 103 — bindgen emitter module

Second bindgen split: move the source emitter out of `bindgen.mt` into
`bindgen/emitter.mt` — aggregate field/declaration emission, synthetic
declarations, declaration ordering, and the module source writer (8 functions /
300 code lines).

- `emitter.mt` is 337 lines / 306 code (max function 100); `bindgen.mt` is
  4,137 lines / 3,557 code (from 4,457 / 3,851).
- `emit_module`, `GenState`, and three state accessors are public;
  bindgen exposes the ten helpers the emitter calls (`jget_str`, `jget_inner`,
  `map_type`, `emitted_name`, `record_c_name`, `field_unnamed`, `node_non_null`,
  `anonymous_record_decl_for_field`, `aggregate_field_name`,
  `aggregate_field_type`) plus `SyntheticDecl`.  `bindgen_state` and
  `bindgen_map_failed` stay private behind `bindgen_state_ptr`,
  `bindgen_map_failed_flag` and `set_bindgen_map_failed`.  The bindgen area
  keeps its same-rank edge (111 edges, 0 violations); the alias table adds
  `bindgen.emitter` (158 modules).
- `bindgen.mt` drops its now-unused `std.path` import.
- The moved bodies are verbatim (325 lines before the new header); only the
  three global reads were rewritten to the accessors.
- Bindgen parity: **33 match / 0 differ / 0 error / 1 custom of 34**.
- Structural baseline refreshed: 158 files / 123,525 code lines; 158 alias
  modules; 111 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; bindgen parity
33/34 (1 custom); refactor gate 6/6; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: bindgen's macro-probe and options-JSON sections, then parser and
analyzer; the largest functions remain `lower_async_fn` 587, `generate_c` 537,
`build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 102 — nullable-policy bindgen module

First bindgen split: move the nullable-policy overrides out of `bindgen.mt` into
`bindgen/nullable_policy.mt` — clang signature/parameter parsing, override
lookup, target validation, policy-file loading, and the `NullablePolicy` type
(10 functions + 2 structs / 265 code lines).

- `nullable_policy.mt` is 325 lines / 272 code (max function 116);
  `bindgen.mt` is 4,457 lines / 3,851 code (from 4,772 / 4,116).
- `FunctionSigText`, `NullablePolicy`, and the ten functions are public;
  bindgen exposes `CDecl` and `str_strip` for the moved code.  The bindgen area
  gains a same-rank `bindgen -> bindgen` edge (111 edges total, 0 violations);
  the alias table adds `bindgen.nullable_policy` (157 modules).
- `main/bindings_cli.mt` now calls `nullable_policy.NullablePolicy` /
  `nullable_policy.load_nullable_policy`; its local `nullable_policy` flag was
  renamed `nullable_policy_path` to avoid the module alias.
- The moved bodies are verbatim (312 lines before the new header).
- Bindgen parity: **33 match / 0 differ / 0 error / 1 custom of 34** (the
  custom entry is the host's `tracy` generator).
- Structural baseline refreshed: 157 files / 123,513 code lines; 157 alias
  modules; 111 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; bindgen parity
33/34 (1 custom); refactor gate 6/6; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining bindgen sections (emitter, macro probes, options JSON),
parser, analyzer; the largest functions remain `lower_async_fn` 587,
`generate_c` 537, `build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 101 — redundant-else linter rule module

Third linter-rule split: move the `redundant-else` rule out of
`linter/linter.mt` into `linter/rules_redundant_else.mt` — terminating
expressions, cannot-return/break analysis, true/false literal checks, branch
return analysis, and the else-block warning (15 functions / 229 code lines).

- `rules_redundant_else.mt` is 273 lines / 233 code (max function 46);
  `linter.mt` is 6,935 lines / 5,567 code (from 7,204 / 5,796).
- `check_redundant_else`, `always_returns_body`, `block_is_nonempty` and
  `statement_line` are public; linter exposes `push_warning` for the moved
  rule (`expression_line` already was).  The linter area keeps its same-rank
  cycle (110 edges, 0 violations); the alias table adds
  `linter.rules_redundant_else` (156 modules).
- The moved bodies are verbatim (264 lines before the new header).
- The dev linter tests cover the redundant-else cases; the focused
  `std`+`examples` parity is **501 agree / 3 differ of 504** (the documented
  residue).
- Structural baseline refreshed: 156 files / 123,505 code lines; 156 alias
  modules; 110 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: `prefer-inline-methods` (the last linter rule group), analyzer, parser,
bindgen; the largest functions remain `lower_async_fn` 587, `generate_c` 537,
`build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 100 — trailing-comma linter rule module

Second linter-rule split: move the token-based `trailing-list-comma` rule out
of `linter/linter.mt` into `linter/rules_trailing_comma.mt` — location keying,
the token walk, trivia handling, and the statement/expression recursion
(11 functions / 266 code lines).

- `rules_trailing_comma.mt` is 318 lines / 273 code (max function 75);
  `linter.mt` is 7,204 lines / 5,796 code (from 7,515 / 6,062).
- `lint_trailing_commas` is public; linter exposes `expression_line` and
  `expression_column` for the moved rule (`push_warning_at` already was).
  The linter area keeps its same-rank cycle (110 edges, 0 violations); the
  alias table adds `linter.rules_trailing_comma` (155 modules).
- The moved bodies are verbatim (306 lines before the new header).
- The dev linter tests cover the trailing-list-comma cases; the focused
  `std`+`examples` parity is **501 agree / 3 differ of 504** (the documented
  residue).
- Structural baseline refreshed: 155 files / 123,501 code lines; 155 alias
  modules; 110 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining linter rules (`redundant-else`, `prefer-inline-methods`),
analyzer, parser, bindgen; the largest functions remain `lower_async_fn` 587,
`generate_c` 537, `build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 99 — doc-tag linter rule module

First linter-rule split: move the `doc-tag` rule out of `linter/linter.mt` into
`linter/rules_doc_tag.mt` — doc-comment scanning, tag parsing, parameter-name
matching, and warning emission (16 functions + 2 structs / 258 code lines).

- `rules_doc_tag.mt` is 322 lines / 264 code (max function 78);
  `linter.mt` is 7,515 lines / 6,062 code (from 7,830 / 6,320).
- `lint_doc_tags` and `names_contains` are public; linter exposes
  `push_warning_at` and `is_void_type` for the moved rule.  The linter area
  keeps its same-rank cycle (110 edges, 0 violations); the alias table adds
  `linter.rules_doc_tag` (154 modules).
- The moved bodies are verbatim (311 lines before the new header).  The module
  imports `std.str` for the byte/string methods it calls.
- The dev linter tests cover the doc-tag cases; the full corpus parity is
  re-run on the fresh stage2.
- Structural baseline refreshed: 154 files / 123,494 code lines; 154 alias
  modules; 110 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).
Full lint parity scans 658 files: **624 agree / 34 differ**; the `std`+`examples`
residue is still the 4 documented rows, and the 30 additional rows are
`projects/mtc/src` files where the host linter times out (`<timeout after
180s>`) or reports pre-existing source-only warnings.

Next: the remaining linter rules (`trailing-comma`, `redundant-else`,
`prefer-inline-methods`), analyzer, parser, bindgen; the largest functions
remain `lower_async_fn` 587, `generate_c` 537, `build_command` 526,
`lower_expr` 459 and `run_command` 401.

## Session 98 — build/run command module

Sixth `main.mt` split and the largest command subsystem: move `mtc build`,
`mtc run`, and `mtc run-module` out of main.mt into `main/build_cli.mt` — the
two flag parsers, package resolution, bundle/archive staging, wasm output,
cache/build-driver calls, and binary execution (14 functions / 1,196 code
lines).

- `build_cli.mt` is 1,351 lines / 1,222 code (max function 526,
  `build_command`, already counted); `main.mt` is 3,648 lines / 3,010 code
  (from 4,965 / 4,206).
- `build_command`, `run_command` and `run_module_command` are public; main
  exposes `print_program_diagnostics`, `parse_platform_name`,
  `platform_label`, `parse_source_operand`, `reject_external_root` and
  `reject_missing_entrypoint` for the moved code, plus a `cli_is_quiet()`
  accessor (`cli_is_verbose` already existed).  The same-rank `main -> main`
  edge already existed (110 edges, 0 violations); the alias table adds
  `main.build_cli` (153 modules).
- The moved bodies are verbatim (1,321 lines before the new header).
  Duplication drops 5,252 -> 5,228 lines.
- CLI parity covers build/run/run-module; the example sweep rebuilds 49/49
  examples.
- Structural baseline refreshed: 153 files / 123,488 code lines; 153 alias
  modules; 110 edges; 5,228 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; examples 49/49;
refactor gate 6/6; bootstrap fixed point holds (`stage2.c == stage3.c`;
stage2 self-test 21/0).

Next: analyzer, linter, parser, bindgen; the largest functions remain
`lower_async_fn` 587, `generate_c` 537, `build_command` 526, `lower_expr` 459
and `run_command` 401.

## Session 97 — snapshot/debug command module

Fifth `main.mt` split: move `mtc snapshot` and `mtc debug` out of main.mt into
`main/snapshot_debug_cli.mt` — the highlighted HTML snapshot and the CLI
debug-info dump (2 functions / 237 code lines).

- `snapshot_debug_cli.mt` is 283 lines / 252 code (max function 191);
  `main.mt` is 4,965 lines / 4,206 code (from 5,229 / 4,443).
- `snapshot_command` and `debug_command` are public; main exposes
  `extract_resolution_flags_span`, `validate_source_operands`,
  `split_include_pairs`, `effective_source_path` and
  `apply_package_resolution` for the moved code (`expand_source_operands`,
  `operand_label`, `add_module_roots` and `eprint_line` were already public).
  The same-rank `main -> main` edge already existed (110 edges, 0 violations);
  the alias table adds `main.snapshot_debug_cli` (152 modules).
- The moved bodies are verbatim (263 lines before the new header).
  Duplication re-clusters to 790 windows / 5,252 lines (+10); no new duplicate
  code.
- CLI parity covers the snapshot/debug command surfaces.
- Structural baseline refreshed: 152 files / 123,462 code lines; 152 alias
  modules; 110 edges; 5,252 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: main `build_command` (526) / `run_command` (401); analyzer, linter,
parser, bindgen; the largest functions remain `lower_async_fn` 587,
`generate_c` 537, `build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 96 — test command module

Fourth and largest `main.mt` split: move the whole test subsystem out of
main.mt into `main/test_cli.mt` — the test runner, death tests, compile-fail
fixtures, human/TAP/JUnit reporters, and the test result/option types
(29 functions + 6 types / 1,110 code lines).

- `test_cli.mt` is 1,362 lines / 1,132 code (max function 253,
  `test_command`, already counted); `main.mt` is 5,229 lines / 4,443 code
  (from 6,565 / 5,553).
- `test_command`, `eprint_missing_option_value` and `is_known_build_kind` are
  public; main exposes `first_error_line`, `eprint_message`,
  `print_lex_diagnostics`, `print_parse_diagnostics` and
  `apply_package_resolution_result` for the moved code.  The same-rank
  `main -> main` edge already existed (110 edges, 0 violations); the alias
  table adds `main.test_cli` (151 modules).
- The moved bodies are verbatim (1,335 lines before the new header).
- CLI parity covers the 43 `mtc test` cases.
- Structural baseline refreshed: 151 files / 123,447 code lines; 151 alias
  modules; 110 edges; 5,242 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining large files (main: `build_command` 526 / `run_command`
401 and the snapshot/debug cluster, analyzer, linter, parser, bindgen); the
largest functions remain `lower_async_fn` 587, `generate_c` 537,
`build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 95 — format command module

Third `main.mt` split: move `mtc format` out of main.mt into
`main/format_cli.mt` — single-file and batch formatting, check/write modes,
single-file output rules, default output paths, and the format timing profile
(6 functions / 255 code lines).

- `format_cli.mt` is 306 lines / 269 code (max function 114); `main.mt` is
  6,565 lines / 5,553 code (from 6,850 / 5,808).
- `format_command`, `default_output_path` and `monotonic_ms` are public;
  main exposes `expand_source_operands`, `operand_label`,
  `report_missing_source`, `j2_path` and `parse_positive_int` for the moved
  code, plus a `cli_is_verbose()` accessor for the `-v` flag.  The same-rank
  `main -> main` edge already existed (110 edges, 0 violations); the alias
  table adds `main.format_cli` (150 modules).
- The moved bodies are verbatim (289 lines before the new header).
  Duplication drops 5,256 -> 5,242 duplicated lines.
- CLI parity covers the format command surface.
- Structural baseline refreshed: 150 files / 123,425 code lines; 150 alias
  modules; 110 edges; 5,242 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining large files (main: `build_command` 526 / `run_command`
401, the snapshot/debug/test command clusters, analyzer, linter, parser,
bindgen); the largest functions remain `lower_async_fn` 587, `generate_c` 537,
`build_command` 526, `lower_expr` 459 and `run_command` 401.

## Session 94 — bindings command module

Second `main.mt` split: move `mtc bindgen` and `mtc imported-bindings` out of
`main.mt` into `main/bindings_cli.mt` — the two command handlers, JSON/report
helpers, diff/status helpers, and `IbOutcome` (10 functions / 501 code lines).

- `bindings_cli.mt` is 575 lines / 517 code (max function 216,
  `bindgen_command`, already counted); `main.mt` is 6,850 lines / 5,808 code
  (from 7,403 / 6,309).
- `bindgen_command` and `imported_bindings_command` are public;
  `ptr_uint_to_str` becomes public in main for the moved module (`eprint_line`
  already is).  The same-rank `main -> main` edge already existed, so the edge
  count stays 110; the alias table adds `main.bindings_cli` (149 modules).
- The moved bodies are verbatim (554 lines before the new header).
- CLI parity covers the bindgen/imported-bindings surfaces.
- Structural baseline refreshed: 149 files / 123,411 code lines; 149 alias
  modules; 110 edges; 5,256 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining large files (main: `build_command` 526 / `run_command`
401, analyzer, linter, parser, bindgen); the largest functions remain
`lower_async_fn` 587, `generate_c` 537, `build_command` 526, `lower_expr` 459
and `run_command` 401.

## Session 93 — std catalog command module

First `main.mt` split: move the `mtc std list|show|source` command out of
`main.mt` into `main/std_cli.mt` — the dispatch, catalog collection/sorting,
path preference, doc summaries, text/JSON listing, and the `StdCatalogEntry`
struct (18 functions / 391 code lines).

- `std_cli.mt` is 461 lines / 402 code (max function 50); `main.mt` is 7,403
  lines / 6,309 code (from 7,848 / 6,700).
- `std_command` and `append_json_string` are public; `eprint_line` and
  `add_module_roots` become public in main for the moved module.  The main
  area gains a same-rank `main -> main` edge (110 edges total, 0 violations);
  the alias table adds both `main` (now imported) and `main.std_cli` (148
  modules).
- The moved bodies are verbatim (444 lines before the new header).
- CLI parity covers the std command surface; `lower` is unchanged.
- Structural baseline refreshed: 148 files / 123,395 code lines; 148 alias
  modules; 110 edges; 5,256 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining large files (main: `build_command` 526 / `run_command`
401, analyzer, linter, parser, bindgen); the largest functions remain
`lower_async_fn` 587, `generate_c` 537, `build_command` 526, `lower_expr` 459
and `run_command` 401.

## Session 92 — c_backend reachability module

First module of the large-file pass: move the reachability analysis out of
`c_backend/c_backend.mt` into `c_backend/reachability.mt` — `emitted_constants`
and its constant-reference walks, `emitted_functions` and its
reach-from-expression/statement walks (9 functions / 349 code lines).

- `reachability.mt` is 393 lines / 349 code (max function 75); `c_backend.mt`
  is 8,031 lines / 6,121 code (from 8,415 / 6,462).
- `emitted_constants` and `emitted_functions` are public; the other seven
  helpers stay private.  `else_stmts_or_empty` becomes public in c_backend for
  the moved walks, so the c_backend area gains a same-rank `c_backend ->
  c_backend` edge (109 edges total, 0 violations).
- The moved bodies are verbatim (378 lines before the new header).  The
  module needs `std.str` for the `str` methods it calls.
- `lower` is unchanged (the c_backend split is downstream of lowering).
- Structural baseline refreshed: 147 files / 123,384 code lines; 146 alias
  modules; 109 edges; 5,256 duplicated lines; 33 functions >= 200 lines; 12
  files >= 2,000 code lines.

Verification: dev suite 21/0; `test/mt` 61/0; examples 49/49; CLI 224/224;
refactor gate 6/6; bootstrap fixed point holds (`stage2.c == stage3.c`;
stage2 self-test 21/0).

Next: the remaining large files (main: `build_command` 526 / `run_command`
401, analyzer, linter, parser, bindgen) and the c_backend `generate_c` (537) /
`lower_async_fn` (587) functions.

## Session 91 — lower_call decomposition

Decompose `lower_call` (764 lines) into a 48-line dispatcher plus seven
private helpers.  The identifier callee splits into the builtin dispatch
(`lower_identifier_call`), the `ptr_of`/`ref_of`/`const_ptr_of` path
(`lower_addr_builtin_call`), and the plain call path
(`lower_plain_identifier_call`); the member callee keeps its receiver match in
`lower_member_call` (194 lines) and returns through `lower_member_dispatch`
and `lower_member_field_call`; specializations go through
`lower_specialization_callee_call`.

- `lowering.mt` is 18,410 lines / 13,565 code (from 18,355 / 13,524); the
  +41 code lines are the wrapper and `unsafe:` lines.
- All helpers are below 200 lines (largest: `lower_member_field_call` 195,
  `lower_member_call` 194, `lower_plain_identifier_call` 98).  The
  long-function count drops **34 → 33**; `lower_expr` (459 lines) is now the
  largest lowering function.
- The moved blocks are verbatim.  The `ptr_of` and plain-call bodies get
  their own `unsafe:` wrapper because they were inside `lower_call`'s; the
  member receiver match stays in `lower_member_call` so its early returns
  still exit the call lowering.
- `lower` is 699 match / 2 differ / 53 host-rejected / 0 self-rejected of 754
  (the two documented artifacts).

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
guard 0 layering/alias/naming/vocabulary violations, 35 unused / 6 test-only,
789 clusters / 5,256 duplicated lines, 33 functions ≥ 200; bootstrap fixed
point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the other large files (c_backend, main, analyzer, linter, parser,
bindgen); the largest remaining functions are `lower_async_fn` (587),
`generate_c` (537), `build_command` (526), `lower_expr` (459) and
`run_command` (401).

## Session 90 — lower_stmt decomposition

Decompose `lower_stmt` (915 lines) into a dispatcher plus per-statement-kind
helpers.  The 20-arm `match read(sp)` becomes a 43-line `lower_stmt` dispatching
to 19 private helpers (`lower_return_stmt`, `lower_local_stmt`,
`lower_assignment_stmt`, …); the `stmt_local` arm splits again into
`lower_local_stmt` (async CPS, destructure, guard, `?` and match-expression
forms) and `lower_plain_local_stmt` (the declaration path), passing the
once-computed discard temp name `c_name`.

- `lowering.mt` is 18,355 lines / 13,524 code (from 18,175 / 13,384); the
  +140 code lines are the 20 re-match wrappers.
- All helpers are below the 200-line limit (largest:
  `lower_plain_local_stmt`, 179 lines; `lower_assignment_stmt`, 155;
  `lower_while_stmt`, 149; `lower_return_stmt`, 145).  The long-function
  count drops **35 → 34**; `lower_call` (764 lines) is now the largest.
- The arm bodies move verbatim (checked against the pre-split function); the
  dispatcher's `_` arm keeps the unsupported-statement `fatal`.
- `lower` is 699 match / 2 differ / 53 host-rejected / 0 self-rejected of 754
  (the two documented artifacts).

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
guard 0 layering/alias/naming/vocabulary violations, 35 unused / 6 test-only,
789 clusters / 5,256 duplicated lines, 34 functions ≥ 200; bootstrap fixed
point holds (`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: `lower_call` (764 lines), then the other large files (c_backend, main,
analyzer, linter, parser, bindgen).

## Session 89 — if/for/iteration module

First module of the statement-core pass: move the if/else chain, range and
collection `for`, custom-iterator, and array-to-span lowering out of
`lowering/lowering.mt` into `lowering/control_flow.mt` — `lower_if_chain`,
`lower_if_chain_at`, `lower_for_range`, `lower_collection_for`,
`lower_custom_iter_for`, `if_branches_all_terminate`, `ast_is_integer_literal`,
`is_numeric_const_expr`, `array_length_of`, `lower_array_as_span` — 10 functions
/ 402 code lines.

- `control_flow.mt` is 553 lines / 402 code (max function 125);
  `lowering.mt` is 18,175 lines / 13,384 code (from 18,699 / 13,768).
- Three moved functions become public (`lower_if_chain`, `lower_for_range`,
  `lower_array_as_span`); `lower_if_chain_at`, `ast_is_integer_literal` and
  `array_length_of` stay public.  `append_hoist_cleanups`,
  `guard_binding_projection` and `lower_call` become public for the moved
  module; `inline.mt`, `parallel.mt`, `comptime.mt` and `tasks.mt` now reach the
  moved helpers through `control_flow`.
- `BindingProjection` is a variant, and variant arms are not resolvable across
  a mutual import cycle, so lowering exposes `plain_binding_projection()`
  instead of making the variant public.  The module also imports `std.str` for
  its `Map[str, …]` refinements.
- `lower` is 699 match / 2 differ / 53 host-rejected / 0 self-rejected of 754
  (the two documented artifacts; `control_flow.mt` matches).

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
guard 0 layering/alias/naming/vocabulary violations, 35 unused / 6 test-only,
789 clusters / 5,256 duplicated lines; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: `lower_call` (764 lines) and `lower_stmt` (909 lines), then the other
large files (c_backend, main, analyzer, linter, parser, bindgen).

## Session 88 — monomorphized function and module-driver module

Twelfth module of the lowering split: move the whole `Monomorphized function
lowering` section out of `lowering/lowering.mt` into
`lowering/monomorphized.mt` — type-parameter substitution, the generic-instance
registry accessors, `create_lowering_context`, `collect_program_returns`,
specialization ordering (`DeclVisit`, `build_decl_visits`, `spec_creator_ready`,
`order_module_functions`), the per-module driver (`lower_module`), and
`collect_opaque_decls` — 20 functions / 1,072 code lines plus the `DeclVisit`
struct.

- `monomorphized.mt` is 1,344 lines / 1,072 code (max function 376,
  `lower_module`); `lowering.mt` is 18,699 lines / 13,768 code (from 20,017 /
  14,819).
- Ten moved entry points are public (`lower_specialized_function`,
  `substitute_type_params`, `generic_instance_get/set/contains`,
  `collect_program_returns`, `spec_arg_type_to_s`, `order_module_functions`,
  `lower_module`, `collect_opaque_decls`); eight were private before the move.
  The shared types the module constructs are public too (`DeferGroup`,
  `PendingSpecialization`, `EventRuntimeInfo`, `SpecInfo`, `GenericReceiver`),
  and 21 lowering helpers become public for the moved walk.
- `monomorphized` imports lowering, and lowering/`type_helpers`/`async_cps`
  import it; the lowering submodules now form one SCC.  Session 77's cycle
  support handles it.  The module needs `import std.str`: its `Map[str, …]`
  keys resolve `hash[str]`/`equal[str]` through that import, and the host
  rejects the module without it.
- `lower` is 698 match / 2 differ / 53 host-rejected / 0 self-rejected of 753
  (the two documented artifacts; `monomorphized.mt` matches).

Verification: dev suite 21/0; `test/mt` 61/0; CLI 224/224; refactor gate 6/6;
guard 0 layering/alias/naming/vocabulary violations, 35 unused / 6 test-only,
789 clusters / 5,256 duplicated lines; bootstrap fixed point holds
(`stage2.c == stage3.c`; stage2 self-test 21/0).

Next: the remaining expression/statement core (`lower_stmt` 909 lines,
`lower_call` 764 lines), then the other large files (c_backend, main, analyzer,
linter, parser, bindgen).

## Session 87 — include scan module

Eleventh module of the lowering split, and the first piece of the
monomorphized-function/module-driver section.  Move the include scanner and
emitter out of `lowering/lowering.mt` into `lowering/include_scan.mt`: the
`fatal`/`offsetof` usage scans, raw-module `#include` collection and emission,
the string sort helpers, and the C runtime header helpers — 17 functions and
the two `SCAN_*` constants / 309 code lines.

- `include_scan.mt` is 400 lines / 319 code (max function 62); `lowering.mt` is
  20,017 lines / 14,819 code (from 20,400 / 15,127).
- `collect_includes` and `str_less_than` become public: `lower` and the module
  function ordering call them through the new module; `is_raw_module` stays
  public in lowering.
- `lower` is 697 match / 2 differ / 53 host-rejected / 0 self-rejected of 752
  (the two documented artifacts; `include_scan.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: the remaining monomorphized-function/module-driver functions
(specialization machinery, `lower_module`, `create_lowering_context`), then the
expression/statement core and the other large files (c_backend, main,
analyzer, linter, parser, bindgen).

## Session 86 — match and variant introspection module

Tenth module of the lowering split.  Move the match lowering and the variant
arm/payload introspection helpers out of `lowering/lowering.mt` into
`lowering/match.mt`: scalar/string/tuple/enum/variant match lowering, variant
arm naming/payload resolution, and the prelude-variant helpers — 54 functions /
1,158 code lines.  The generic `stmts_terminate`, `contains_label_target`,
`append_span_stmts`, `current_return_type`, `fatal_arg_is_cstr`,
`is_integer_scrutinee` and `named_type_name` helpers stay in lowering.

- `match.mt` is 1,569 lines / 1,158 code (max function 104); `lowering.mt` is
  20,400 lines / 15,127 code (from 21,952 / 16,266).
- The async match-binding counter is program-scoped and cannot be mutated
  across modules; lowering now exposes `next_async_binding_index()` and the
  moved match bindings advance it through that accessor.
- Twenty moved functions become public for the remaining lowering; the
  private lowering helpers the module calls (`duplicable_foreign_value`,
  `is_raw_module`, `is_tuple_type`, `tuple_element_type`,
  `is_integer_scrutinee`, `named_type_name`) become public too.
- `lower` is 696 match / 2 differ / 53 host-rejected / 0 self-rejected of 751
  (the two documented artifacts; `match.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).  One gate run hit a flaky Ruby exit SIGSEGV after printing a
224/224 CLI summary; the rerun was clean.

Next: the monomorphized-function/module-driver section (it also contains
`lower_module`, `create_lowering_context` and the include scanner, so it needs
subdivision), then the remaining expression/statement core and the other large
files (c_backend, main, analyzer, linter, parser, bindgen).

## Session 85 — parallel/detach/gather module

Ninth module of the lowering split.  Move the parallel/detach/gather lowering
out of `lowering/lowering.mt` into `lowering/parallel.mt`: the per-module
parallel counter, `parallel for` capture/name collection and rewriting,
parallel blocks, detach workers, gather joins, and their two private types
(`PforNames`, `SpawnBlockInfo`) — 21 functions / 920 code lines.

- `parallel.mt` is 1,026 lines / 920 code (max function 269); `lowering.mt` is
  21,952 lines / 16,266 code (from 22,965 / 17,172).
- The shared `find_local` and `pw1_str` helpers stay in lowering (both are
  used outside the parallel constructs); `pw1_str` is called as
  `lowering.pw1_str` from the new module.
- Three lowering helpers become public (`ast_is_integer_literal`,
  `resume_stmt_setup`, `suspend_stmt_setup`); four moved functions
  (`lower_parallel_block`, `lower_parallel_for`, `lower_gather_stmt`,
  `lower_detach_expr`) become public for `lower_stmt`/`lower_expr`.
- `lower` is 695 match / 2 differ / 53 host-rejected / 0 self-rejected of 750
  (the two documented artifacts; `parallel.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: match lowering (~1,251 code), then the monomorphized-function section
(~1,361 code), then the remaining expression/statement core and the other
large files (c_backend, main, analyzer, linter, parser, bindgen).

## Session 84 — type and expression helpers

Eighth module of the lowering split.  Move the "Type resolution helpers"
section out of `lowering/lowering.mt` into `lowering/type_helpers.mt`:
signature lookup (`find_fn_sig`, `find_imported_fn_sig`, `resolve_param_type`,
`resolve_return_type`), `expr_type`, operator/vector typing, flow refinements,
and the termination analysis — 47 functions / 708 code lines.

- `type_helpers.mt` is 962 lines / 719 code (max function 128); `lowering.mt`
  is 22,965 lines / 17,172 code (from 23,909 / 17,879).
- Eight lowering helpers become public (`builtin_addr_type_name`,
  `imported_field_type`, `module_var_type`, `resolve_field_type_ref`,
  `resolve_scalar_type_ref`, `resolve_single_imported_type`,
  `substitute_type_params`, `try_spec_type_name`); the moved functions that
  remaining lowering calls (35, including the already-public signature and
  `expr_type` helpers) are public.
- `comptime.mt`, `const_eval.mt`, `format.mt` and `async_cps.mt` now import
  `type_helpers` for their former `lowering.*` calls.
- `lower` is 694 match / 2 differ / 53 host-rejected / 0 self-rejected of 749
  (the two documented artifacts; `type_helpers.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).  A killed test run had left a `__mt_test_runner_*.mt` sidecar in
`projects/mtc/test`; it was removed before the final suite.

Next: the remaining lowering core (statement/expression/declaration lowering),
then the other large files (c_backend, main, analyzer, linter, parser,
bindgen).

## Session 83 — async CPS module

Seventh module of the lowering split.  Move the async CPS lowering out of
`lowering/lowering.mt` into `lowering/async_cps.mt`: frame-field collection,
await suspension/resume, async completion, task literals, `lower_async_fn`, the
synthesized async-main entrypoint, and `AsyncFieldEntry` — 40 functions /
1,290 code lines.

- `async_cps.mt` is 1,749 lines / 1,308 code (max function 587); `lowering.mt`
  is 23,909 lines / 17,879 code (from 25,635 / 19,171).
- The program-scoped `async_binding_cnt` and its two prepass functions stay in
  lowering: cross-module mutable vars are not supported (the host rejects
  `alias.var += 1`), so the counter stays with every writer.
- Twenty-eight lowering helpers become public (frame/field collection,
  statement setup, proc/fn signature lookup, specialization hooks, `sp_str`,
  `single_ty_span`, and `async_prepass_match_bindings`); twenty-two moved
  functions become public for `lower_expr`, `lower_stmt`, the guard/propagate
  paths, `lower_call`, `lower_module` and `lower_extending_block`.
- `lower` is 693 match / 2 differ / 53 host-rejected / 0 self-rejected of 748
  (the two documented artifacts; `async_cps.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: the type-resolution helpers (~708 code), then the remaining lowering
core and the other large files (c_backend, main, analyzer, linter, parser,
bindgen).

## Session 82 — format string module

Sixth module of the lowering split.  Move the format string lowering and the
explicit format sinks out of `lowering/lowering.mt` into `lowering/format.mt`:
the format plan/result builders, cstr-backed metadata, the
`append_format`/`assign_format` sink lowering, and their four private types
(`FormatPlan`, `FormatSinkInfo`, `FormatSinkTarget`, `FormatSinkPart`) —
30 functions / 937 code lines.

- `format.mt` is 1,165 lines / 948 code (max function 139); `lowering.mt` is
  25,635 lines / 19,171 code (from 26,782 / 20,107).
- Sixteen lowering helpers become public (the format receiver/ref coercion,
  method resolution, `sp_*`/`sp_expr*`, `str_buffer_capacity_of`,
  `struct_fields_of`, and the statement-setup trio), plus `HoistSaved` and
  `HoistMode`; thirteen moved functions become public for `lower_expr`,
  `lower_stmt`, the guard/async locals and the cstr argument path.
- `lower` is 692 match / 2 differ / 53 host-rejected / 0 self-rejected of 747
  (the two documented artifacts; `format.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: the async CPS section (~1,346 code), then the type-resolution helpers,
then the other large files (c_backend, main, analyzer, linter, parser,
bindgen).

## Session 81 — task and parallel-for module

Fifth module of the lowering split.  Move the task/parallel-for cluster out of
`lowering/lowering.mt` into `lowering/tasks.mt`: the `Task[T]` type and literal
constructors, task-value unwrapping, `lower_task_constructor`,
`lower_multi_for`/`multi_for_stop`, and `has_non_lifetime_type_params` —
8 functions / 187 code lines.

- `tasks.mt` is 236 lines / 194 code (max function 134); `lowering.mt` is
  26,782 lines / 20,107 code (from 27,004 / 20,293).
- Eight lowering helpers become public (`alloc_stmt`, `contains_label_target`,
  `fresh_c_temp_name`, `generic_first_arg`, `index_receiver_type`,
  `is_array_type`, `pw1_str`, `single_expr_span`); seven moved functions become
  public for the async lowering, `lower_module`, `lower_expr`, `lower_stmt`,
  `lower_for_range` and `lower_monomorphized_call`.
- `lower` is 691 match / 2 differ / 53 host-rejected / 0 self-rejected of 746
  (the two documented artifacts; `tasks.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: the remaining lowering internals, then the other large files (c_backend,
main, analyzer, linter, parser, bindgen).

## Session 80 — layout module

Fourth module of the lowering split.  Move the compile-time layout cluster out
of `lowering/lowering.mt` into `lowering/layout.mt`: `LayoutInfo`,
`StructMeta`, and the eleven `layout_*` helpers — 217 code lines in the
contiguous block, 238 code in the module.

- `layout.mt` is 285 lines / 238 code (max function 84); `lowering.mt` is
  27,004 lines / 20,293 code (from 27,279 / 20,526).
- `LayoutInfo` becomes private (its only users are the layout helpers); the
  three entry points (`layout_size`, `layout_alignment`, `layout_offset_of`)
  stay public for `comptime.mt`, `const_eval.mt` and lowering's
  `try_const_eval_int`.
- The import alias is `layout_mod`: `layout` is already a local in
  `collect_external_structs`, and `async_mod`/`inline_mod` set the precedent.
- `lower` is 690 match / 2 differ / 53 host-rejected / 0 self-rejected of 745
  (the two documented artifacts; `layout.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: the task/multi-for helpers, then the other large files (c_backend,
main, analyzer, linter, parser, bindgen).

## Session 79 — inline control-flow module

Third module of the lowering split.  Move the compile-time inline control-flow
lowering out of `lowering/lowering.mt` into `lowering/inline.mt`: 16 functions /
355 code lines — `lower_when_stmt`, inline `if`/`match`/`while`/`for`, the
inline-for field iteration and substitution helpers, and the condition folding.

- `inline.mt` is 446 lines / 355 code (max function 55); `lowering.mt` is
  27,279 lines / 20,526 code (from 27,713 / 20,870).  The section banner and
  `MAX_INLINE_WHILE_ITERS` move with the module; `inline` is a keyword, so the
  import alias is `inline_mod` (matching `async_mod`).
- Six lowering helpers become public (`append_span_stmts`, `lower_block`,
  `lower_block_stmts`, `lower_if_chain_at`, `lower_span_stmts`,
  `lower_stmt`); eight moved functions become public for `lower_stmt`,
  `lower_member_access` and `resolve_type_ref`.
- The SCC keeps `collect_includes`' cycle ordering; `lower` is 689 match /
  2 differ / 53 host-rejected / 0 self-rejected of 744 (the two documented
  artifacts; `inline.mt` matches).

Verification: dev suite 21/0 with host-built and self-built compilers;
`test/mt` 61/0; CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c ==
stage3.c`; stage2 self-test 21/0).

Next: the layout cluster, then the task/multi-for helpers, then the other
large files (c_backend, main, analyzer, linter, parser, bindgen).

## Session 78 — const evaluation module

Second module of the lowering split.  Move the compile-time constant
subsystem — AST evaluation, const IR construction, and enum/flags member
resolution — out of `lowering/lowering.mt` into `lowering/const_eval.mt`:
48 functions / 1,562 code lines.

- The module owns `try_const_*`, `evaluate_const_*`, the attribute-argument
  helpers, enum member lookup, and the pure const-literal retyping helpers.
  The four generic integer helpers (`apply_int_op`,
  `retype_int_element_literal`, `float32_round`, `wrap_int_value`) stay in
  lowering.
- Boundary visibility: thirteen lowering helpers and the
  `ForeignInfo`/`LocalBinding`/`VariantInfo` context structs become public
  for `const_eval.mt`; nine moved functions become public for lowering's
  callers, and `comptime.mt` now reaches `enum_member_value_in_file`,
  `is_const_comparison_op`, `resolve_const_operand` and
  `try_const_value_ir` through `const_eval`.
- `lowering.mt` is 27,713 lines / 20,870 code (from 29,518 / 22,421);
  `const_eval.mt` is 1,820 lines / 1,562 code, max function 178, so the
  35-function / 12-file limits are unchanged.  The expanded cycle
  (`lowering` ↔ `comptime` ↔ `const_eval`) reuses the include-order fix:
  `collect_includes` walks each cycle member's dependency closure first and
  then the root's.

Verification: dev suite 21/0 with host-built and self-built compilers;
`sexpr lower` **688 match / 2 differ / 53 host-rejected / 0 self-rejected of
743** (the two documented artifacts; `const_eval.mt` matches); `test/mt` 61/0;
CLI 224/224; refactor gate 6/6; bootstrap fixed point holds (`stage2.c == stage3.c`;
stage2 self-test 21/0).

Next: the remaining compile-time lowering (`when`/inline-for, layout), then
the task/multi-for helpers, then the other large files (c_backend, main,
analyzer, linter, parser, bindgen).

## Session 77 — import cycles and the first lowering split

First module of the largest-first file split (`docs/refactoring.md`): move the
comptime/const family out of `lowering/lowering.mt`.

1. **Import-cycle support in the self loader** (`67b24227`).  The requested
   split necessarily makes `lowering` and `comptime` import each other.  The
   host accepts cycles (pre-registered forward type bindings, two analysis
   passes); the self loader rejected every back-edge with
   `cyclic import detected`.  Ported the host's shape to the self:
   `binder.bind_forward_module` registers a module's type names (empty
   struct/union fields, enum/flags/variant names, opaque markers, generic
   parameters); the parse walk records every resolved dependency path (not only
   under the cache) and cycle members are the modules that reach themselves.
   A cyclic program is checked as: forward-bind the members, analyse their
   acyclic dependencies, pass 1, replace with the full pass-1 bindings, pass 2,
   then the rest in dependency-first order.  Only final-pass diagnostics are
   emitted; provisional analyses live in a scratch region retired after pass 2.
   The cache reuses a cycle whose members are current and invalidates the cycle
   plus its dependents when a member changes.  Variant arms remain in an
   acyclic shared module (`comptime_types.mt`): the host itself cannot resolve a
   variant's arms across a mutual import cycle, so the shared value types sit
   below both modules.
2. **`lowering/comptime.mt`** — 1,330 code lines / 59 functions (19
   `comptime_*` + 40 `const_*`, including `const_array_length` and
   `const_eval_int`) plus the three value variants.  `LoweringContext` and the
   twenty lowering helpers the module calls are now public cross-module
   surface; the moved functions that `lowering.mt` still calls are public as
   well.  `lowering.mt` is 29,518 lines (22,421 code), down from 31,017.
3. **Include-order parity** (`collect_includes`).  The host's
   `analyses_by_module_name` insertion order changes under a cycle (cycle
   members are checked before the acyclic closure), and raw-module `#include`
   directives follow that order.  The self now reproduces it: each cycle
   member's dependency closure first (cycle edges skipped, as the host's
   forward bindings do), then the root's remaining closure.  This closed the
   only two new `lower` differs the split introduced.

Verification: host-built dev compiler and the self-built stage2 both pass the
**21/0** suite; `sexpr lower` is **687 match / 2 differ / 53 host-rejected /
0 self-rejected of 742** (the two documented artifacts; `comptime.mt` and
`comptime_types.mt` match); the guard's 35-function / 12-file limits are
unchanged (the new module is 1,330 code lines, below the 2,000 threshold);
bootstrap fixed point holds (`stage2.c == stage3.c`; stage2 self-test 21/0),
`test/mt` is 61/0, CLI parity is 224/224, and the refactor gate is 6/6 rc=0.

Next: continue the lowering split with the rest of the compile-time section
(`try_const_*`, `evaluate_const_*`, `when`/inline-for lowering, layout), then
the other large files (c_backend, main, analyzer, linter, parser, bindgen).

## Session 76 — naming foundation and shared text leaf

First pass of the refactoring program (`docs/refactoring.md`).  Three batches:

1. **Naming-rule violations — fixed** (`509676cb`).  Twelve lowercase constants
   became UPPER_SNAKE (`CAT_*`, `KIND_*`, `INT_SUFFIX_*`) and
   `DeclarationTokenOf` became `declaration_token_of`; 46 whole-word
   replacements in three files.
2. **Shared join helpers — extracted** (`f44204f5`).  `j2`..`j6` were defined 29
   times across eight modules (real bodies plus wrappers).  `mtc.strings` now
   provides `join_two`..`join_six`, 691 call sites were redirected, and the C
   backend's only `lowering.utils` dependency — and therefore the
   `c_backend -> lowering` edge — is gone.
3. **Aliases and type suffixes — canonicalized** (`47ca1ae1`).  One effective
   alias per module (44 imports plus their call-site prefixes); duplicate
   imports and cross-target alias collisions are now guard errors.
   `pkg_source` is the single override, for `packages.source` (both `source`
   and `package_source` are common locals).  Five type renames: `Context`
   (`redundant_cast`), `LoweringContext`, `ScopeContext`, `SexprContext`,
   `MethodDecl` — 621 replacements in seven files.
4. **`lower` regression found and fixed** (`d9892739`).  The refactor gate
   surfaced a third `lower` differ: session 73's `adapter_watch = null` arm in
   `dap/server.mt` is flow-refined to `Types::Null`, and the assignment
   lowering used that refined type as the RHS context.  The host passes the
   lowered target's storage type (`block.rb:527,555`); the self now does too.
   Locked by the extended `test_null_literal_takes_context_type` (fails before,
   passes after).  `lower` is now **685 match / 2 differ / 53 host-rejected /
   0 self-rejected of 740**.
5. **Test-tree hygiene.**  `heap_region_test.mt` (a `std.mem.heap` test) moved
   from `projects/mtc/test` to `test/mt` (suite split now **21 / 61**), and the
   empty `projects/mtc/src/support/` directory was removed.  The shared
   test-helper extraction is deferred: it needs a `projects/mtc/test` module
   root in `dev_tests` and bootstrap.

Current structure: **132 files / 154,135 lines / 122,610 code lines**; 108 import
edges, **0 layering / 0 alias / 0 naming / 0 vocabulary violations**; 35 unused
+ 6 test-only public declarations; 786 duplication clusters / 5,206 duplicated
lines; 35 functions >= 200 lines; 12 files >= 2,000 code lines.

Verification after each batch: dev build, **21/0** self-host suite; guard tests
**14/14**; `--check --strict --ratchet` green; baseline refreshed.  Final pass:
bootstrap fixed point holds, `test/mt` 61/0, CLI 224/224, `lower` 685/2/53/0.

Next in the program: the file splits largest-first (lowering, c_backend, main,
analyzer, linter, parser, bindgen).  The shared test-helper extraction is
deferred behind a `projects/mtc/test` module root in `dev_tests`/bootstrap.

## Session 75 — refactoring safety suite

The parity program proves behavior, not shape; a refactoring pass had no
structural oracle and `dev_tests` never ran for source edits.  This session adds
the safety suite (protocol: `docs/refactoring.md`):

- **`RefactorGuard`** (`lib/milk_tea/tooling/refactor_guard.rb`, CLI
  `tools/refactor_guard.rb`, baseline `tools/refactor_baseline.json`, 11 tests in
  `test/tooling/refactor_guard_test.rb`) checks layering ranks (an import may
  target an equal or lower rank; same-rank cycles allowed), naming (files,
  snake_case functions, PascalCase types, UPPER_SNAKE consts), dead exports
  (cross-tree textual index), duplication (normalized 12-line windows), size,
  markers, and test-tree counts.  `--check` is the hard invariant set; `--strict`
  adds new dead exports; `--ratchet` adds code/duplication growth and test-count
  drops.  The rank table was calibrated against the real import graph: `c_naming`
  ranks with `semantic` (it mangles semantic types), `linter`/`formatter` share a
  rank (fix candidates use tidy), `pretty_printer` ranks with `ir`, and
  `imported_bindings` with `formatter`; the result is 0 upward edges.
- **Gates**: new hard tier-1 `refactor_guard` and `guard_tests`; `dev_tests` now
  runs for every self-host source area; `cli_parity`, `sexpr lex` and
  `sexpr parse` are promoted from meter to hard (all at exact parity); the
  previously unwired `check_parity` oracle is an analyzer meter.  New explicit
  area: `tools/gates.sh --areas refactor --run` = dev build, dev tests, guard,
  `test/mt`, CLI parity, scoreboard.  Stale labels/counts were corrected and the
  duplicate dead `wasm_smoke`/`docs_smoke` arms removed.
- **Baseline (session 75)**: 131 files / 154,257 lines / 122,711 code lines;
  103 import edges, **0 layering violations**; 13 frozen naming deviations
  (1 PascalCase function, 12 lowercase consts); **35 unused + 6 test-only**
  public declarations; 5,196 duplicated lines (781 window clusters); 35 functions
  >= 200 lines; 12 files >= 2,000 code lines; 0 markers; test trees 22 / 60.
  The dead-export candidates and long-function list are the refactor's first
  triage targets, not defects introduced here.
- **Verification**: guard tests **11/11**; `--check`, `--check --strict`,
  `--check --ratchet` all green on the frozen tree; `rake test:tooling`
  picks the new test up; `bash -n tools/gates.sh`.  The first full
  `tools/gates.sh --areas refactor --run` passed **6/6 rc=0 in 2m34s**
  (dev build; dev suite 21/0; guard ok; `test/mt` 61/0; CLI 224/224;
  scoreboard meter).  29 stray `__mt_test_runner_*` sidecars were removed.

## Session 74 — decisions closed

Docs-only session.  Session 73 landed as `747050f6` (the CLI matrix and the
command-surface fixes; its ledger test-matrix count is 43, not 42 — the
second-batch `test-package-no-operand` case).  The two remaining LSP decisions
are closed rather than ported:

1. **Ref-lifetime modelling — do not port.**  The host rewrites a bare field
   `ref[T]` into `ref[@_mt_N, T]` (`type_declaration.rb:516-522`) and leaks that
   synthesized name into `lower` dumps and LSP details.  Reproducing it would
   close the `memory_stress_test` `lower` artifact and the audit's `mst@224:18`
   row, but it reproduces an internal-name leak; under the "parity or better"
   bar the self's declared `ref[T]` is the better answer.  Both rows stay in
   *Deliberate differences*.
2. **Imported enum/flags member locations — keep the host behaviour.**  For
   `alias.Enum.member` the self resolves the member text and drops the location,
   matching the host's classifier miss.  Pointing at the imported declaration is
   legal but is a self-better extension with no measured user benefit; not done.
3. **Desktop VS Code F5 smoke — passed.**  Scratch workspace `tmp/f5-smoke/`
   (gitignored) with `milkTea.dap.serverPath` set to `build/stage2/mtc`: F5 built
   the program through the DAP server's build-on-launch, attached the real
   `lldb-dap`, printed `f5 smoke x = 3` and exited 0 in the Debug Console.
   Extension-side finding: the extension declares only
   `activationEvents: ["onDebug:milk-tea"]`, which VS Code 1.146 does not honor
   for the adapter-descriptor lookup, so F5 in a fresh window fails with
   "Couldn't find a debug adapter descriptor"; opening a `.mt` file
   (`onLanguage:milk-tea`) activates it and F5 works.  That is packaging in the
   extension repo, not a compiler or DAP defect.

## Session 73 — the `mtc test` CLI matrix

`mtc test` was the last CLI command with almost no matrix coverage: 92 cases,
one of them `test-missing-operand`.  The host and self both implement the whole
surface (`--format human|tap|junit`, `--jobs`, `--mem`, `--sanitize`,
`--timeout`, `-n/--name`, `--locked`, `--frozen`, file and directory operands,
compile-fail fixtures, `@[expect_fatal]`), but nothing measured it.  Session 73
added 42 cases and four fixture trees (`testtree`, `testjobs`, `testslow`,
`badlex`) and fixed the divergences they exposed.  `mtc test` now matches the
host byte for byte across the test cases: **134/134** (224/224 after the
second batch below).

Fixes in `projects/mtc/src/mtc/main.mt`:

1. **Module roots.**  The synthesized runner was analyzed with only the
   explicit `-I` roots plus a `src/mtc` walk-up, so a test importing `std.*`
   failed unless `-I` named the checkout (`module not found: std.thread`).  The
   runner build now mirrors the host's `module_roots_for`: `-I` roots, the
   discovered project root, the enclosing package's source root, the compiler's
   own roots and the cwd's ambient roots (`add_module_roots`).
2. **Two-phase flag extraction.**  The host pulls the test-limit flags out
   first, then parses build options, so `test --bogus --timeout 0 f.mt` reports
   `--timeout`.  The self was strictly left-to-right and reported `--bogus`.
   The command now extracts `-n/--timeout/--mem/--jobs/--sanitize/--format`
   first (stopping at `--`) and parses the rest afterwards.
3. **Machine-mode buffering.**  With `--format tap|junit` the host buffers the
   whole human run and discards it (only TAP/JUnit is emitted), so a
   `main`-defining file or a test taking parameters prints nothing to stderr;
   the self leaked those messages.  They are now machine-suppressed, and the
   exit code and empty `1..0` report still match.
4. **Directory headers.**  The host prints `# <file>` before running each
   discovered file, including one that then fails validation.  The header moved
   from the file runner into the directory loop (human mode only).
5. **The build-error split.**  The host guards a build failure only inside a
   directory run (`FAILED - <file> (build error)` + one diagnostic line on
   stderr, a `(build error)` row in machine mode) and lets it escape a file
   operand (one diagnostic line on stderr, no machine report).  The self
   reported every build error as a per-test/FAILED-on-stdout result.  A new
   `TestFileOutcome` distinguishes `build_error` from `test_failed`, and
   `report_runner_build_error` reproduces the host's channel matrix.  The
   one-line form follows the host's `ErrorFormatter` after it has lost the
   runner source: `error[code]: message -- path:line:col` for semantic errors,
   the bare message for `module/error`, `<message>: <path>` for `load/error`
   (new `first_error_line`); a C-compiler message prints verbatim with the
   host's newline behavior (`eprint_message`).
6. **`@[expect_fatal]` was broken.**  The synthesized death runner used
   `match test():` on a `void` call; that exits 232 even when the test returns,
   so a death test that does *not* abort was reported `ok`.  It now mirrors the
   host's `death_test_runner_main` (call, then `return 0`), so `ok` requires a
   real abort.  A death runner that fails to build is the file's build error
   (as the host's escaping exception makes it), not a per-test `FAIL ...
   (build error)`.
7. **`--frozen` / `--locked` were no-ops.**  `--frozen` now runs the host's
   up-front `ensure_current_lockfile!` (`package manifest not found ...` /
   `package.lock is missing ...`), and `--locked` resolves the package graph
   per test file inside the runner build (`apply_package_resolution_result`),
   so a package without a lock is that file's build error — both match the
   host, including `test --frozen <file>`.
8. **Cleanup/order.**  The runner build uses `options.platform` instead of a
   hardcoded linux; the test-command parser handles `--` like the host
   (including keeping the flags after it positional).

Harness: `normalize` collapses `<any dir>/__mt_test_runner_<pid>` to
`<RUNNER>` — the pid is process-local and the host builds the runner binary in
`Dir.tmpdir` while the self keeps it beside the source.  That directory is a
path-only difference in a spawn-failure message; the self cannot move the
binary to `/tmp` without losing `compiler_root_candidates`' std root (its
runtime root discovery walks up from the executable), which
`projects/mtc/test/module_roots_test.mt` verifies.  Recorded under *Deliberate
differences*.

Verification: `cli:parity` **134/134** (224/224 after the second batch below);
dev self-tests **22 files / 0 failed**; `test/mt` **60/0**; bootstrap fixed
point holds.

### Second batch — the command-surface sweep

A systematic host-vs-self sweep then covered the rest of the CLI: all 74 help
variants (`help CMD`, `CMD --help`, `CMD -h`), global flag extraction, every
command's operand/flag model, and the success paths of the less-covered
commands.  It found and fixed:

1. **Global extraction order.**  The host strips `-v/-q/--color` before the
   include pass, so a global flag between `-I` and its value changes what the
   include pass consumes; the self was a single left-to-right pass.  `--color`
   with no value now prints the host's message without `(got )`, the
   `--include-path` missing-value message uses the actual flag, and the
   unsupported-command error names the *first* include flag.  Deliberate
   difference: the self's include pass stops at `--`, so `run app -- -I x`
   forwards the argument (the host swallows it).
2. **Resolution flags on parse/lower/emit-c/check/lint/debug.**  The host's
   `extract_resolution_flags!` handles `--locked`, `--frozen` and `-Werror` for
   parse/lower/emit-c/check/debug; only check accepted them (and ignored them).
   Added `ResolutionFlags` + `extract_resolution_flags_span`,
   `validate_source_operands`, `ensure_current_lockfile_at` and
   `apply_locked_resolution`, wired into all six commands with the host's
   messages and exit codes (`package.lock is missing`, `package lock not found`;
   check reports a locked failure as a diagnostic and a `1 error found`
   summary).  lint's `--frozen` now checks every expanded path and `--locked`
   resolves the graph per file.
3. **Operand models.**  `lex` now mirrors the host (any argument is the path
   when none is set, a second is `unknown option:` on stderr; the self-only
   `--machine` flag was removed).  `lower` accepts the host's multiple operands
   and expands directories (a header prints only after a successful check).
   `debug` expands operands, debugs the first, ignores extra non-flag operands
   and accepts `-Werror`.  The self-only `--root` alias was removed everywhere
   (the host documents `-I`/`--include-path`); parse/emit-c/debug lost the
   self-only `--platform` (build/run/test still take it, as the host does).
4. **Empty and missing operands.**  check/lint/debug print the host's
   `no .mt files found in <label>` (debug returns 1); parse/lower/emit-c return
   an absolute `source file not found`, while check/lint/debug/format/lex use
   the operand as given; format's missing-file error moved to stderr with the
   host's text.
5. **build/run/run-module.**  Missing option values use `missing value for
   <flag>` + usage; invalid profiles print `unknown profile <v>; expected
   debug|release` on stderr; invalid platforms use the host's format (the
   self's list omits `darwin`, a documented difference).  `run-module` parses
   the host's build options (unknown flags are errors), reports
   `missing module name` + usage, writes its not-found error to stderr, and
   handles `--` like the host.
6. **completions/std/snapshot/cache.**  The completion scripts were a stale
   19-command subset in the wrong order; they now use the host's 23-command
   `COMMANDS` table (bash/zsh/fish byte-equal).  std's errors moved to stderr
   (with the command help where the host prints it).  `snapshot` now builds its
   semantic overlay from the LSP's own token pass
   (`semantic_tokens.snapshot_entries_for`) instead of a separate scanner, so
   the HTML is byte-identical; its errors use stderr and the expanded theme
   path.  `cache` with no subcommand prints the host's message + help.
7. **lsp/dap.**  Both validate their flags exactly like the host (`lsp` levels
   with Ruby's `inspect` formatting, unknown options/unexpected arguments;
   `dap`'s adapter-path existence check).  The LSP default level is the host's
   `warn` (the CLI lifecycle lines are gone), and the DAP server no longer
   aborts on a non-pollable stdin (`mtc dap < /dev/null` exits 0 like the host)
   instead of `uv_poll_init failed` + SIGABRT.
8. **bindgen/deps.**  bindgen consumes MODULE/HEADER before options, uses the
   host's `missing module name or header path`, `unknown bindgen option` and
   `missing value for <flag>` messages + help, and maps a spawn ENOENT to
   `clang not found: <bin>`.  deps' `fetch` parses flags before the path (so
   `fetch --bogus` is the host's unknown-option error), and add/remove/update
   no longer append a help block to the raised `missing package path`.

Matrix: 134 -> **224 cases**, all matching.  Remaining documented differences
in this class: the platform list (`darwin`) and the self's `--`-forwarding of
include flags.

Verification: `cli:parity` **224/224**; dev self-tests 22/0; `test/mt` 60/0;
bootstrap fixed point; bindgen 33/34 + 1 custom; DAP zero differing rows; LSP
harness 4 documented entries + recovery 6/6; lint corpus 631/4 (the
`std/fs.windows.mt` row is a pre-existing host-facts loss, reproduced at HEAD).

## Session 72 — the `check`/analyzer surface

`check` is the only command that reports the semantic analyzer's verdict, and no
gate compared it: `sexpr_parity` only compares files both compilers *accept*
(its `hostfail` bucket hides every accept/reject disagreement) and
`cli_parity`'s `check` fixtures abort at `unknown callable print` before any
diagnostic renders.  Session 72 measured that surface and closed it.

New harnesses (keep both; they are the only measurement of this class):

- **`tools/diag_parity.rb [parse|check] [TARGET...]`** — compares the diagnostic
  *verdict* (does the file check?), the `code: message` set, and the positions,
  independent of rendering.  Retries a host killed by a signal (parallel Ruby
  hosts are OOM casualties, not disagreements).  Live: `check` **0 verdict / 0
  position / 3 message of 504**; `parse` **0 differing of 504**.
- **`tools/check_parity.rb [TARGET...]`** — byte-for-byte `stdout`/`stderr`/exit
  of `check`, for the rendering half.

The gaps it found, and their fixes:

1. **Constant-value coercion (the plan's last open analyzer item).**  The host's
   `exact_compile_time_numeric_compatibility?` folds an expression's integer
   value and accepts it when the value fits the numeric target's range; the self
   accepted *every* numeric literal regardless of value and rejected named
   constants.  `semantic/type_compatibility.mt` gained `fold_int_constant`
   (literals, named consts, unary `-`/`~`, integer arithmetic/bitwise) and
   `constant_fits_target` (tri-state: fits / does-not-fit / not-static), and
   `semantic/types.mt` gained `integer_constant_fits` (the host's
   `value_fits_integer_type?`, `char` in `0..255`).  The rule is applied at
   return, assignment and local-initializer sites through
   `incompatible_value_with_consts`; a binary operator is *not* folded (the host
   types its literal operands with the expected type instead).
   `infer_expr_inner` now lets a bare integer literal adopt a fitting expected
   integer type (the host's `infer_integer_literal`; `char` excluded, so
   `let nl: char = 10` still lowers `char<-10`), and `infer_binary` propagates
   the numeric expected type into both operands.  Result: `return 300` into
   `ubyte` is rejected, `return 200` and `const C: uint = 200; return C` are
   accepted, `300 + 0` is rejected while `200 + 56` is accepted — all equal to
   the host.  A type that already equals the target short-circuits the range
   test, so a `ulong` literal the parser stores as a negative `long`
   (`14695981039346656037`) keeps its declared type.
2. **`check` rendered lint results through the `lint` one-liner on stdout.**  The
   host funnels every `check` diagnostic through `ErrorFormatter` — a full block
   on **stderr**, sorted by `[line, column]` — and buckets severities
   (`39 warnings; 59 notes`), printing the separator blank line but no count
   line for a hint-only file.  `main.mt` gained
   `print_severity_diagnostic_block`, `sort_lint_warnings_by_location` and a
   three-counter summary; a positionless diagnostic renders the bare message
   (the host's `ErrorFormatter` fallback for a node with no line), and a
   whole-file load failure renders `<message>: <path>`.
3. **The platform guard was missing from the loader.**  The host's
   `resolve_source_path` raises when a file pinned to one platform
   (`std/fs.windows.mt`) is loaded for another; the self analyzed and linted it.
   `loader/module_loader.mt` now returns a one-diagnostic program
   (`empty_program_with_diagnostics`), which `check` renders byte-identically.
4. **The `checked <path> as <module>` line** was verbose-gated and only fired on
   a clean analysis; the host prints it unless `--quiet`, for a file that
   produced *no* diagnostics of any severity (its `elsif module_name` arm), with
   the operand spelled as passed.  `lint` results also now use the absolute
   path (`File.expand_path`), matching the host's `resolved_path`.
5. **`prefer-try` anchored at column 0** instead of the scrutinee's column
   (`linter/linter.mt`).

The same session then closed the last real `lower` residue, which had been
sitting in the `hostfail` bucket:

6. **`double` rendering used `%g`** — the IR formatter printed six significant
   digits, so `std/math`'s `PI` dumped `3.14159` where Ruby's `Float#to_s` gives
   the round-tripping `3.141592653589793`.  `ir_formatter.double_to_str` now
   delegates to `float_text.double_to_str` (the existing Ruby-compatible
   renderer, already used by the C backend and the LSP AST dump).
7. **Named types rendered unqualified in IR dumps** — the host interpolates its
   type objects, whose `to_s` carries the defining module
   (`examples.sdl3.demo.woodeneye.Player`); the self used the LSP *display* form
   (`Player`).  Added `types.type_to_qualified_string` (recursive into nullable
   / generic / imported arguments) and pointed `render_type` at it.  The display
   form is untouched — `type_to_string` still drops the module for the LSP and
   diagnostics, which is what those surfaces need.
8. **An index literal took the assignment's element type** — `infer_expr`'s
   `expr_index_access` inferred the index with the ambient
   `expected_type_hint`, so `state.players[i].color[0] = ubyte<-…` typed that
   `0` as `ubyte` where the host types every index `int`.  The index is now
   inferred with the hint cleared (the host's `infer_index_access` passes no
   expected type).

Result: `lower` **684 match / 2 differ / 53 host-rejected / 0 self-rejected**,
exactly the two documented host artifacts — Track A's stopping rule.  The three
files that had been counted as differs are now identical or reduced to the
documented artifacts; line-level residue on the formerly-differing files fell by
roughly 1,160 lines.

Verification: bootstrap fixed point, 22/0 self-tests, `test/mt` 60/0, lower
684/2/53/0, lex 739/739, parse 735/0/4, `cli:parity` 92/92, `check` diagnostics
501/0/0/3 of 504, lint corpus 501/3 of 504 on `std`+`examples` (the documented
rows), formatter 739/739 in all three modes.

## Session 152 — the per-file region gate; exact-capacity vectors

Continued the memory program's multi-file item: session 151 left the per-file
region always on and measured it costing ~2× a heavy file's peak.  The gate is a
file count, not a proxy.  Then, from a re-profile, `Vec` and `String` builders
whose final length was already known stopped paying the base-4 growth floor.

### Exact-capacity vectors — `reserve_exact`

Massif on `lower main.mt` (live peak 698.6 MB) put **50% in
`heap.resize_bytes`** — vector and string capacity — and the largest single
class was `Vec[Type]` at **82.4 MB**.  The mechanism: `Vec.reserve` floors every
first allocation at **capacity 4** and doubles from there, which is right for an
append-only vector whose length is a running count, but these IR type-argument
spans are built by `create()` + a push loop **whose count is already known**,
so a one-element span (`ptr[int]`, `Option[str]`) reserved 96 B to hold 24 B.
In a region allocator the slack and every doubling step are retained for the
whole compile, and a push loop that recurses between pushes (`qualify_type`,
`substitute_type_params`) can never extend in place.

`std.vec` gained `reserve_exact` / `with_capacity_exact`: the same reserve with
no growth floor and no rounding, for a vector whose final length is known.  It
is used at the six measured hot sites — `qualify_type`'s generic and imported
argument loops, `resolve_type_ref`, `resolve_function_type_ref`,
`substitute_type_params` (imported, generic and function params), and the
analyzer's `infer_and_check_call` argument vector.  Two known-length string
builders (`c_naming.qualified_c_name` / `qualified_member_c_name` and
`analyzer.method_key`) reserve once instead of letting three appends abandon
their buffers.

| Command (`main.mt`) | Session 151 | **Now** |
| --- | --- | --- |
| `check` | 421 MiB / 5.4 s | **413 MiB / 4.9 s** |
| `lower` | 798 MiB / 11.1 s | **756 MiB / 10.5 s** |
| `emit-c` | 911 MiB / 12.1 s | **869 MiB / 11.5 s** |
| `build projects/mtc` | 950 MiB / 28.5 s | **903 MiB / 25.9 s** |
| `check projects/mtc` (191 files) | — | **943 MiB** (991 before) |

Measured as an A/B on the same tree: a compiler built from the parent commit
and the compiler built from this one, both analysing the current sources.
`lower` −42 MiB, `emit-c` −43 MiB, `check` −8 MiB, `build` −42 MiB, and the
whole-tree `check` −48 MiB, with wall time improving in step.  A re-profile at
the new peak confirms the class shrank and that what remains is flat —
`ir.Stmt` growth 36 MB spread over 91 sites, `Vec[Type]` 24 MB over 59, string
appends 29 MB over 67 — with no site above 2%, so further capacity tuning is no
longer the lever.  The two string builders keep their 29 MB (they are the
retained names, not slack).

Output is byte-identical: the seed compiler (pre-change) and the new stage2
produce identical `emit-c` and `lower` output on unchanged inputs
(`examples/language_baseline.mt`, `examples/memory_stress_test.mt`,
`test/mt/vec_test.mt`, `std/vec.mt`, `std/string.mt`, `test/mt/string_test.mt`).
Dev suite **22/0**, `test/mt` **85/0**, CLI **227/227**, diagnostics **504/0**,
lint **667 files / 0 differ**, formatter **769×3/0**, guard
`--check --strict --ratchet` ok, guard tests 15/15.

**Found while measuring, not fixed: `lower` never creates an IR arena.**
`ir.Program.arena` is null on every real compile (`lower` passes `arena = null`
and nothing assigns it), so `ir.release` is a no-op and the whole IR — plus the
loader `Program` that `emit-c` holds alongside it — lives until process exit.
The peak is at the *end* of lowering, where AST, analysis, IR and (for
`emit-c`) the C source are all live at once.  This is the plan's
"IR arena/ownership + phase release" step, and it is now the largest remaining
lever; the plumbing (`arena` field, idempotent `release`) already exists and is
inert.

### Region gate — the follow-up, measured and fixed

The follow-up's own diagnosis was half wrong, and the measurements corrected it.

**It is the region, and nothing is retained.**  With the region disabled
(`scoped = false`), `check main.mt tmp/leaf.mt` costs **432,068 KiB** against
**432,024 KiB** for `main.mt` alone — so two files cost one file's peak, and the
+527 MiB was entirely the region's own blocks.  Massif on the two-file run put
**1,073.7 of 1,081.5 MB in `Region.reserve_block`**, in geometric steps
(16.8 → 33.6 → 67.1 → 134.2 → 268.4 → 536.9 MB, summing to 1,057 MB).

**Two fixes were tried and rejected:**

- **Stop doubling `next_block_bytes`** (size each block to demand).  Made every
  case *worse* (`main.mt` + leaf 946 → 1,001 MiB; 191 files 976 → 1,030 MiB and
  49% slower): the slack is what lets `resize_payload` extend vectors in place,
  so removing it makes growth copy instead.
- **A source-size threshold** (region only under 128 KiB).  Wrong proxy: source
  bytes do not predict a compile's peak — `main.mt` is **158 KB** and peaks at
  **798 MiB**, while the **1 MB** `lowering.mt` peaks at **286 MiB**, because the
  peak tracks the import graph.  Also regressed the tree (976 → 1,864 MiB) by
  leaving 9 large files unregioned and therefore fully retained.

**What shipped:** the region costs about one file-peak and buys release of every
file *after* it.  With two files those are the same magnitude; from three on,
retention is unbounded and dominates.  So the gate is a file count —
`should_scope_file(remaining_after)` is `remaining_after >= 2`, i.e. the last two
files of a run compile without a region.  It needs no proxy and measured best on
every shape:

| Case | Always region | **Count rule** | Never region |
| --- | --- | --- | --- |
| `check main.mt` + a 60-byte file | 958,616 KiB | **432,440** | 432,068 |
| `check` 40 small files (<16 KiB) | 891 MiB | **381,488** | 1,367,120 |
| `check` 191 files | 976 MiB | **1,021,068** | 11,398,120 |
| `lower` 8 heaviest | 1,445,576 | **1,490,972** | — |
| `emit-c` 8 heaviest | 1,694,336 | **1,734,740** | — |

The 8-heaviest sets pay 2-3% (their last two files are the ones left unregioned
and they are all heavy); every other shape improves or is unchanged.  Output is
byte-identical (`lower`/`check` on `main.mt`), dev suite **22/0**, diagnostics
**504/0**.

## Session 153 — the codegen scratch release; phase release measured and retargeted

Session 152's handoff named phase release (wire an arena into `lower`, free the IR
at the phase boundary) as the largest remaining lever.  Measured first, that
premise turned out to be wrong in both directions: the step cannot move the peak,
and the actual defect was elsewhere.

### The peak is at the end of `generate_c`, not the end of lowering

A phase probe over `emit-c main.mt` (VmRSS after each stage) read **523 MiB**
after `check_program`, **874 MiB** after `lower`, and **977 MiB** after
`generate_c` — the peak sits *after* codegen.  Freeing the IR before `cc` leaves
the peak untouched, because AST, analysis, IR and the C source are all resident
by then.

Two direct experiments confirm the arena cannot help, and one shows why:

- **Region around `lower`, freed with `ir.release` afterwards:** 979 vs 1,003 MiB
  on the probe.  The gain is the region's free-at-once, and it is not free: a
  bump region cannot reuse anything released inside it, so the *during-lowering*
  peak rises.  This is the session-152 region-gate result again.
- **Region around `generate_c`:** 1,124 MiB and SIGABRT, against 1,003 MiB plain.
  Codegen scratch is not region-safe (the returned `String` views a buffer the
  region would own).
- **Free the AST/analysis before codegen** — the only change that could lower the
  peak: **SIGSEGV**.  The IR borrows analysis storage (`ctx.analysis.source_path`
  is copied into every `ir.Stmt`, `type_table` borrows boxed type payloads); this
  is what `ir.mt`'s `release` contract already says.  So "release at the phase
  boundary" is blocked by the IR's ownership model, not by missing plumbing.

### What is real: `generate_c` retained ~80 MB per call

`generate_c` allocated its nine `Emitter` maps, two module-level backing-name
maps, and eight collected type/function/set vectors on every call and released
**none** of them.  Valgrind on a 4-call probe: **284 MB** definitely lost at one
call, **466 MB** at four — **~60 MB/call** in the leak checker and **~94 MiB/call**
in RSS.  It compounds wherever emission repeats in one process:

| Case | Before | After |
| --- | --- | --- |
| `emit-c main.mt` | 890,484 KiB | **881,076** |
| `build --keep-c` (emits twice) | 1,016,072 KiB | **994,816** |
| `generate_c` × 6, RSS/call | ~94 MiB | **~82 MiB** |

The fix is the session-151 pattern applied to the emitter: release everything at
the end of `generate_c` (`release_emitter_tables`, `release_opt_struct_entries`,
plus the collected vectors), and stop materializing throwaway text —
`emit_indented` appends `indent + text + newline` straight into the output buffer
instead of building a joined `String` per statement (26 sites), `indent_c` returns
a view of a static space run instead of allocating (it ran per indented line), and
`function_params` builds one buffer instead of an unreleased `Vec[str]` per
function per emission.

**Output is byte-identical** on unchanged inputs (`examples/language_baseline`,
`memory_stress_test`, `std/vec`, `std/string`, `std/map`, `test/mt/vec_test`), and
the `--keep-c` C is byte-identical between the parent and the fixed compiler.

### Correction to the memory program's shape

The remaining ~82 MB/call is *not* in codegen.  Repeating the whole pipeline
(`check_program` → `lower` → `generate_c`, releasing each `Program`) grows
**~960 MB per iteration**, and the same growth is present on the parent commit:
`check_program` retains its AST and analysis per call even after
`Program.release()` (which frees the vectors but has no `Analysis` release — the
session-151 `FileRegion` gate exists for exactly this, and it is used by the
multi-file commands and `mtc test`).  So the residual is a *pipeline* lifetime
question, not an IR-arena one; `ir.Program.arena` stays inert deliberately.

**Verification.**  Bootstrap fixed point (`stage2.c == stage3.c`) + **22/0**;
`test/mt` **85/0**; CLI **227/227**; diagnostics **503 files / 0 differ**
(`changed=1`); lint **666 / 0 differ** (`changed=7`); formatter **766 × 3 / 0
differ**; examples **49/49**; LSP conformance **37/37**; valgrind **0 errors**;
guard `--check --strict --ratchet` ok after the reviewed refresh (+43 code lines
for the release helpers and `emit_indented`).  A new
`test_repeated_generation_is_identical` pins that the second pass rebuilds every
table from scratch.


## Session 155 — 0.5.0 release: static libuv, version/tag, CI and container smoke

Turned the session-154 production audit's findings into a release.

**Static libuv.** `build.mt` emitted `-luv` before the vendored `-L` paths, so
the linker chose the system `libuv.so.1` and the vendored static archive was
never used.  The native and wasm argument builders now push `vendored_flags`
before `link_flags`, and `prepare_vendored_libuv` removes stale `libuv.so*`
from the prefix (an older shared build in `tmp/` could shadow the archive even
with the right order).  The 0.5.0 binary no longer has a `libuv.so` dependency;
`libssl`, `libcrypto` and `libz` remain (the package registry's HTTPS client
and `std.tar`'s gzip use them).

**glibc floor.** The binary requires **glibc 2.38**.  The C23
`__isoc23_{sscanf,fscanf,strtol}` aliases are referenced by the vendored
`libuv.a`/`libcjson.a` archives built on this host, not only by the generated
C; a generated-C `#undef`/asm-wrapper experiment lowered the generated code's
symbols but not the archives', so the floor stayed 2.38.  Widening it needs the
vendored archives rebuilt against an older glibc sysroot, not a C-preamble
tweak.  The release and seed are documented at glibc 2.38+ (Ubuntu 24.04,
Fedora 39+, Arch); Debian 12 (2.36) and Ubuntu 22.04 (2.35) are below it.

**Version, seed and tag.** `cli_help.VERSION` and the help banner are **0.5.0**
(the last release tag, `v0.4.26`, was 478 commits stale); the help file's
stale "generated by gen_cli_help.rb / host 0.4.26" header and host references
are now authored text.  `tools/release.sh --refresh-seed` replaced the seed
(sha256 `4bec7919…`); bootstrap from that seed reaches the fixed point and
**22/0**.  The CLI golden was re-recorded (9 version-only rows).  The release is
tagged `v0.5.0`.

**Installer.** The archive now carries `install.sh` at its root.  It installs
the complete tree to `~/.local/opt/mtc/<version>`, points
`~/.local/opt/mtc/current` at it and links `~/.local/bin/mtc` to
`current/bin/mtc`; `--prefix`/`--bin-dir` override the defaults, `--force`
replaces an existing version or a non-symlink link, `--dry-run` previews, and
`--uninstall` removes the version and its links.  It verifies the archive's and
the copied compiler's version, installs through a temporary directory + rename,
refuses a symlink `--prefix`, and never edits shell startup files.
`tools/release_smoke.sh` installs the archive to a temporary prefix and runs
the remaining checks through the installed binary.

**CI and clean-container smoke.** `.github/workflows/ci.yml` runs the vendored
fetch, bootstrap, `test/mt`, the four oracles, LSP conformance, examples,
bindings, docs smoke, the deterministic release (two packagings compared) and
the container smoke.  `tools/release_container_smoke.sh` extracts the archive
in a clean Ubuntu 24.04 image with only glibc/zlib/OpenSSL/gcc and checks
`mtc version`, a `std.stdio` build/run and `mtc check`; it is green locally, and
the PR run is the merge gate.

**CI bootstrap fixes.** The first public runs exposed two portability gaps.
`toolchain bootstrap` failed on the Steamworks mirror's old pinned commit
(`be6107f4…`, no longer reachable); `config/upstream_versions.yml` now pins
`steamworks_sdk` to v1.65 (`df2baabf…`) and the CI cache key includes the
override file.  The self-tests then failed because test runners importing
`std.fs`/`std.process`/`std.sync` include `<uv.h>` but only `std.c.libuv`
triggered the vendored include/link paths; `uses_libuv_support` now covers all
four modules (the generated `cc` command carries
`-I…/libuv-upstream/include`, `-L…/vendored-libuv-prefix/lib`, `-luv`).  The
release and seed were rebuilt from the fix; the final seed is `4bec7919…`.
CI now runs pushes only on `main`; PRs run once, avoiding the duplicate-clone
403s that hit the first parallel runs.

**Memory and performance re-check.** Debug stage2: `check` **413.2 MiB /
5.3 s**, `lower` **758.7 MiB / 11.6 s**, `emit-c` **862.2 MiB / 12.4 s**,
`build projects/mtc` **899.1 MiB / 27.5 s**; release stage2: **414.3 / 1.3**,
**759.1 / 4.1**, **862.9 / 4.6**, **901.1 MiB / 20.0 s**.  Whole-tree `check`
(191 files) **899.6 MiB**; Massif on `emit-c` peaks at **851 MiB live**
(727 useful + 125 allocator) with no allocation site above ~9%; the 200-cycle
LSP soak ends at **35.4 MiB** (68.7 KB/cycle raw, 2.4 KB/cycle LS).  The
release profile is 2.7–4× faster at the same memory; the session-152/153
baseline holds within 0.3%.

**Verification.** Bootstrap from the fixed 0.5.0 seed (`4bec7919…`): fixed
point + **22/0**.  The fixed release binary: `test/mt` **85/0**; CLI
**227/227**; diagnostics **503/504 compared, 0 differ** (1 changed); lint
**662/673, 0 differ** (11 changed); formatter **762/775 × 3, 0 differ** (13
changed); examples **49/49**; LSP conformance **37/37**; imported bindings
**29/29**; DAP, wasm and docs smokes green; release archive deterministic and
the container smoke green.  Structural baseline refreshed: 169 files /
163,003 lines / 129,398 code lines; 6,499 duplicated / 882 clusters; 30 unused
+ 7 test-only; 2 long functions; tests 22/85.

## Session 154 — LSP cache eviction and the map-key release; the pipeline "leak" is bounded

Session 153's handoff named the pipeline lifetime (~960 MB retained per
`check_program`) as the next real target.  Measuring it showed the number is
real but **no command can reach it**, and that the two things worth fixing were
smaller and concrete.

### The pipeline retention is real and already bounded

Valgrind on one `check_program` reports **125 MB definitely + 326 MB indirectly
lost** — the analyzer's maps, the AST nodes and the bindings table, matching the
"~960 MB per iteration" RSS figure.  But every command that loads more than one
file already scopes each compile in a `FileRegion`, so the retention is bounded
before it can accumulate:

| Command | Peak | Behaviour |
| --- | --- | --- |
| `check` one file | 423 MiB | process exits; the retention is one compile's |
| `check` two heavy files | 460 MiB | `FileRegion` releases file 1 before file 2 |
| `check projects/mtc` (191 files) | 943 MiB | flat in the file count |
| `mtc test test/mt` (85 fixtures) | 100 MiB | region-scoped per fixture |
| LSP soak, 200 cycles | 35 MB final | module-cache regions, slope is noise |

Adding an `Analysis.release` would only pay off for a long-lived process that
compiles many *independent* programs — which is what the LSP does, and which the
module cache already handles with per-entry regions.  So the recorded target is
**demoted, not fixed**: the cost is one compile's analysis, held until process
exit, and every consumer is already scoped.  Recorded here so it is not
re-opened as the "largest remaining item".

### What was fixed: LSP caches never evicted on close, and map keys leaked

Two concrete defects surfaced while testing that claim.

1. **`didClose` retained every per-document cache.** `Workspace.close` forgot the
   document's text, definition and reference entries but not its `parse_cache`
   entry (which owns a source copy and a heap region), its `analysis_cache` entry
   (which owns a whole `Program`) or its `diagnostic_cache` / `semantic_token_cache`
   entries.  They were removed only when the same path was re-analysed.  New
   `forget_parse_cache` / `forget_analysis_cache`, `loader.evict_module_cache_entry`
   (the loader's module cache had the same shape: entries were replaced, never
   dropped), and the two existing per-file clears are now called from `close`.
   The parse and analysis regions are *retired* to the cache's quarantine and
   freed at the message boundary, as every other replacement does, so no request
   can observe a borrowed view of freed memory.

2. **Map keys were never freed.** A `Map[K, V]` stores `K` and `V` by value, and
   `clear()` / `release()` free only the nodes — the documented contract is that
   the *caller* frees an owned key and value it no longer needs.  Every bulk
   cache-release function freed the value's fields and not the string key, so a
   map keyed by `string.String` leaked one buffer per entry at teardown.
   `release_text_cache`, `release_parse_cache`, `release_analysis_cache`,
   `release_diagnostic_cache` and `release_module_cache` now release the key too;
   `release_semantic_token_cache` already did, which is what identified the
   pattern.  Proven with a standalone probe: freeing key + value then `release()`
   reports *"All heap blocks were freed"*, while the old shape leaks the key.

Also fixed: `diagnostic_cache_clear` / `_clear_all` used `remove` / `clear`,
which drop entries without releasing their `result_id` / `diagnostics_json`
strings.  They now go through `remove_entry` and `release_diagnostic_cache`.
Both are called by routine notifications (`workspace/didChangeConfiguration`,
`workspace/didChangeWatchedFiles`), so this ran on ordinary editor use.

**On the RSS symptom.** Opening and closing documents still grows RSS linearly
(~3 MB/document) — but Massif's live-heap graph is **flat** across the same cycles
(it oscillates 45–53 MB and drops), and valgrind reports only ~130 KB lost at
shutdown.  The growth is allocator high-water from per-request scratch, not
retention.  Do not chase it as a leak; a `malloc_trim`-style fix would be masking
allocator behaviour, not fixing ownership.

**Verification.**  Bootstrap fixed point (`stage2.c == stage3.c`) + **22/0**;
`test/mt` **85/0**; LSP conformance **37/37**; guard `--check --strict` ok after
the reviewed baseline refresh (+56 code lines).


## Session 156 — the outline stops listing generic parameters

**The defect.** `textDocument/documentSymbol` listed each generic parameter as
a `TypeParameter` (kind 26) child of its declaration, so
`examples/language_baseline.mt` showed `MyOption → T, some, none` and
`Pair → A, B, first, second`.  The port copied the archived host, which did the
same, but no mainstream server does: rust-analyzer (`file_structure.rs`) routes
structs/enums through `decl(it, SymbolKind::Struct)` and only uses
`generic_param_list` inside a function's detail string; clangd
(`FindSymbolsTests.cpp`, `DocumentSymbols.TempSpecs`) answers one
`Foo`/`Class`/`"template class"` symbol for a template class; gopls
(`symbols.go`) sets children to fields or methods; TypeScript
(`navigationBar.ts`) never makes a type parameter a nav item.

**The change.** `projects/mtc/src/mtc/lsp/symbols.mt` no longer emits them:
`prepend_type_parameters` is gone, `collect_type_member_children_with_params`
became `collect_type_member_children` (the type-parameter loop and its
`type_params` parameter removed), and the now-unused
`SYMBOLKIND_TYPE_PARAMETER`/`render_name_span_symbol` were deleted.  Generics
stay where they were already reported: in `detail` (`MyOption :: "[T]"`,
`Pair :: "[A, B]"`).  Measured outline: `MyOption → some, none`;
`Pair → first, second`.

**Pinned.** New conformance case
`outline/generic-parameters-are-not-symbols` walks the whole result and
requires zero kind-26 symbols, checks the three `detail` strings, and covers
variant arms, struct fields, interface methods and a nested generic struct.
The suite is **38/38**.  Recorded as deliberate difference 17 in
`docs/lsp-design.md`.

**Verification.** `tools/gates.sh --areas lsp --run`: dev build, dev tests
**22/0**, structural guard, bootstrap fixed point, conformance **38/38**,
valgrind **0 errors**, Neovim smoke, soak (77.7 KB/cycle, 27.2 LS — no positive
slope).  Baseline refreshed: 129,398 code lines (−74), 6,499 duplicated lines
(−16), 882 clusters (−3); layering/alias/vocabulary unchanged; ratchet ok.
The seed is unchanged by the outline work: the policy refreshes it only for a
release or a language change, and the 0.5.0 seed still builds this tree and
reaches the fixed point.

**0.5.1 (same session).** Cutting the release exposed two defects in the
release path, both fixed here:

- **OpenSSL 4 crept into the archive.** This host's default `-lssl` is OpenSSL
  4.1, so the binary required `OPENSSL_4.0.0`/`libssl.so.4` and died in the
  clean Ubuntu 24.04 container (`libssl.so.4: cannot open shared object
  file`).  The release contract is `libssl.so.3`.  `tools/cc-openssl3.sh` adds
  `-I/usr/include/openssl-3 -L/usr/lib/openssl-3` when that package exists, and
  `tools/release.sh` sets it as `CC` when `CC` is unset.  The native build takes
  its compiler from `--cc` (only wasm reads `$CC`), so `tools/bootstrap.sh` now
  forwards `$CC` to every stage.  The rebuilt archive links `libssl.so.3` and
  the container smoke is green again.
- **Independent builds were not byte-identical.** `write_temp_c_source` named
  the generated C file `/tmp/mtc_build_<output>_<time.now()>.c`, and the C
  compiler records that path in the object's file symbol, so two builds of the
  same tree differed in four bytes.  The name is now
  `<output>_<fnv1a(c_source)>.c`; two independent release builds produce the
  same binary and the same archive hash.

Version is 0.5.1 (`cli_help.VERSION` and the banner); the CLI golden was
re-recorded (9 version-only rows, verified equal after normalizing 0.5.1 →
0.5.0).  Seed refreshed to `37add2b3…` (6,069,472 B).

**Verification (0.5.1).** Bootstrap from the new seed: fixed point **22/0**.
The archive binary: `test/mt` **85/0**, CLI **227/227**, LSP conformance
**38/38**; the container smoke is green and the archive hash is identical
across two independent `tools/release.sh` runs.  The CLI golden is replayed
against the release binary; `toolchain-doctor` and the `snapshot` cases need the
checkout (vendored sources and the VS Code script), which is why CI runs the
222 environment-independent cases.

## Session 157 — binding library upgrades and 0.5.2

The vendored binding set was refreshed and made reproducible.  The work began
with metadata that had never been checked in: the host-era per-binding bindgen
option table.  `bindings/raw/<name>.json` now holds those tables (tracked
headers, defines, overrides, module imports; `$ROOT` paths), and
`bindings/nullable/<name>.json` captures the checked-in `?` annotations that a
bare bindgen run drops.  `tools/rebind_binding.rb` applies both through
`--options-json` + `--nullable-policy`; the no-op baseline is 31/33 identical,
`tracy` custom, and only the system-header `curl`/`sqlite3` snapshots differ.
`tools/release.sh` now packages `config/`, so an installed compiler bootstraps
from the pinned overrides.  The build recipes also add the missing `-I` paths
for the header-only stb/miniaudio/rres/rpng/cgltf bindings.

Upgrades: miniaudio 0.11.25 -> 0.11.26; stb 31c1ad3 -> 6b5799b (resize2 moved
to `deprecated/`; stb_vorbis links libm); OpenGL-Registry 9cb90ca -> 6af574a
(the GL 4.6 helper output is unchanged); box3d 30c67b5 -> e48b902 main; SDL3
3.4.12 -> 3.4.20; GLFW 3.4 -> 3.5.1; raylib 6.0 -> 6.2 (raygui regenerated;
SimpleGame builds and runs); libuv 1.52.1 -> 1.53.0; pcre2 10.47 -> 10.49;
flecs 4.1.6 -> 4.2.0; tracy 0.13.1 -> 0.15.0.  Box2D 3.2.0 is held at 3.1.1:
it is a breaking release (shared local-frame joint defs, no mouse joint, changed
query/contact APIs) and its 28 sample ports need a separate migration; the
3.1.1 samples still build.  (Session 158 completed that migration.)

Raylib 6.2's `ChangeDirectory` returns 0 on success; the shared
`std.raylib.runtime` helper was updated from a boolean test.  The long-standing
`tmp/vendored-*` archive reuse was the upgrade trap: clearing the prefixes is
required or a source swap is silently ignored (documented in
`bindings/README.md`).

**Verification.** Dev suite 22/0; imported bindings 29/29; examples 49/49;
`test/mt` 85/0; CLI 227/227; diagnostics 476/504 compared / 0 differ (28
changed); lint 633/673 / 0 (40 changed); formatter 733/775 x 3 / 0 (42
changed); LSP conformance 38/38; valgrind 0 errors; bootstrap fixed point;
all 13 box3d samples and the box2d 3.1.1 sample build.

**0.5.2.** Version and banner are 0.5.2; the CLI golden was re-recorded (9
version-only rows, verified by normalizing 0.5.2 -> 0.5.1).  Seed refreshed to
`62c113a0…` (6,079,096 B); bootstrap from the new seed: fixed point 22/0.
The release archive is `mtc-0.5.2-linux-x86_64.tar.gz`; the release binary
passes `test/mt` 85/0, CLI 227/227, LSP 38/38, and the clean-container smoke.
The archive is rebuilt after the documentation sync and tagged `v0.5.2`.

## Session 163 — generated-C review, async loop-guard fix, 0.6.1, and the vendored-source gap

Reviewed `emit-c` output for six examples against the quality bar in
`docs/language-design.md`.  Most of it is genuinely good, and one defect is not.

**The defect: `await` inside a loop aborts at the loop guard.**

```mt
async function three() -> int:
    var i = 0
    while i < 3:
        let _ = await aio.sleep(1z)
        i += 1
    return i

function main() -> int:
    return aio.wait(three())     # -> rc 134
```

`sleep` is long enough to suspend, so the loop body re-enters through
`a4_two__resume`'s second state.  The emitted C declares the loop's guard
counter *inside* the block the resume `goto` enters:

```c
  a4_two__resume_state_0:;
  __mt_frame->local_i = 0;
  { uintptr_t __mt_loop_4 = 0;          /* initializer is skipped on resume */
  while (__mt_frame->local_i < 3) {
    if (++__mt_loop_4 > 50000000) mt_fatal("loop iteration limit exceeded ...");
    ...
    a4_two__resume_state_1:;            /* the goto lands here, past the init */
```

C leaves `__mt_loop_4` **uninitialized** on that path, so `++` starts from stack
garbage and trips the 50,000,000 threshold immediately — the hang *detector*
fires on a loop that would have finished in 3 iterations.  GCC states it
directly:

```
warning: jump skips variable initialization [-Wjump-misses-init]
  note: label 'a5_three__resume_state_1' defined here
  note: '__mt_loop_4' declared here
```

`emit_loop_guard`'s caller (`c_backend.mt`, the `stmt_while` / `stmt_for` arms)
wraps the counter in `{ … }`; a function-scope declaration would make the jump
legal.  The counter must also be *reset* at the resume label if the intent is a
single-entry budget, but hoisting the declaration is the part that removes the
undefined behaviour.

**Impact.** `examples/async_stress_test.mt` (rc 134) and
`examples/async_network_lobby.mt` (rc 134) fail on this, and it reproduces on
**0.5.0, 0.5.2 and 0.6.0** — it predates this work and is not a regression.  It
is invisible to the gates because the examples sweep only emits C and
`box2d_smoke` is the only example that is *run*.

**What is good.** Verified against the quality bar: source names survive
(`examples_option_and_result_surface_match_option`), methods lower to plain
functions, `match` lowers to a `switch` over a `kind` discriminant with named
union arms and `__builtin_unreachable()` for exhaustiveness, `defer` runs LIFO
after the return value is captured, `let … else:` is a plain
`if (!has_value) return`, `?` is an early return, reachability pruning drops
unreferenced functions (52 declared, 8 emitted), and parentheses are preserved
exactly where precedence needs them.  All 11 non-async examples run to rc 0.

**Cosmetic defects found** (not correctness): `static const const char*` for a
`const … : cstr` global (the `cstr` type already carries `const`); dangling
`typedef struct mt_span_int;` declarations with no declarator (`-Wpedantic`);
two statements on one line in generated equality helpers
(`-Wmisleading-indentation`); and an unused `__mt_proc_env` on capture-free
closures.  The 239 warnings across six files are dominated by benign
`unused variable '_x'` discard bindings.

### The fix

`emit_function` now reserves a counter per loop in a pre-pass and declares them
all at function scope, before any statement:

```c
static void a5_three__resume(void *__mt_frame_raw) {
  uintptr_t __mt_loop_4 = 0;     /* function scope: the goto cannot skip it */
  a5_three__frame *__mt_frame = …;
  switch (__mt_frame->state) { … }
  a5_three__resume_state_0:;
  while (__mt_frame->local_i < 3) {
    if (++__mt_loop_4 > 50000000) mt_fatal(…);
    …
    a5_three__resume_state_1:;   /* legal: nothing is initialized here */
```

`collect_loop_guards` mirrors `emit_statement`'s traversal (while/for/block/if/
switch) so the `__mt_loop_N` numbering is unchanged, and the per-loop `{ … }`
wrapper is gone — two levels of indentation and a stray scoped statement removed
from every guarded loop.  Verified with `-Wjump-misses-init`: **0 warnings** on
the repro, where the old emitter produced "jump skips variable initialization".

The fix unmasked a second defect: `examples/async_stress_test.mt` indexed a
4-element array with `await leaf_value() == 42`.  The bounds check had never
been reached because the loop guard aborted first.  The test now takes the value
modulo the length and asserts the element it actually selects; the file reports
**31/31 tests passed**.

**Coverage gap closed.**  The examples sweep only *compiles*; `box2d_smoke` was
the only example that ever ran.  A new hard gate, `async_smoke` (in the
`examples` area), builds and runs both async examples and reports their pass
summary.  Verified it fails on the pre-fix emitter (`rc 134`, both examples,
`loop iteration limit exceeded in …`) and passes on the fixed one.

**Verified.** Fixed point holds; dev suite **22/0**; CLI **227/227**;
diagnostics **503 / 0 differ**; lint **644 / 0 differ**; formatter **744 × 3 / 0
differ**; examples **311/311**; box2d smoke **3.2.0 ok**; async smoke
**31/31 + SUCCESS**; guard `--check --strict --ratchet` ok after a reviewed
refresh (**129,043** code lines, +31).

**Released as 0.6.1** (patch).  `cli_help.VERSION` and the banner move together;
the CLI golden re-recorded 9 version-only rows, proven structurally identical
after normalizing the version token.  **0.6.0 shipped this defect** — 0.6.1
supersedes it.  The `std/net/discovery.mt` case the docs had recorded as "a
pre-existing pattern, not a compiler bug" has the same root cause and is fixed
by this change; that note is corrected here.

## Session 162 — release 0.6.0

Cut the first release since 0.5.2.  A minor bump, not a patch: two changes break
programs that 0.5.2 accepted.

- **`std.box2d` is 3.2.0** (session 158).  Against the 0.5.2 module: 101 symbols
  removed outright (`body_is_fixed_rotation`, `body_compute_aabb`,
  `body_get_local_center_of_mass`, …) and 147 renamed.
- **Unknown members on imported modules are errors** (session 160).  Code that
  silently linked against a missing `alias.member` in 0.5.2 is now rejected.

Also included: the linter's dynamic scope store (no abort past 32 nested scopes,
no fabricated `unused local ''` past 128 bindings), reproducible `emit-c`, the
LSP `platform` setting actually taking effect, no debug-map sidecar leak from
`mtc test`, the examples gate at 311 files, and the removed inert interning
layer.

**Sample ports verified.**  The 3.2.0 migration rewrote all 28 `examples/box2d`
ports but no gate had ever *built* them (the examples sweep only emitted C).
All 28 now build, link, and run: `mtc build` each, then a 6 s sandboxed launch
per binary — 28/28 build and 28/28 run without a fault (a `124` there is the
timeout killing a window that is working, not a crash).

**Version plumbing.**  `cli_help.VERSION` and the general-help banner both move
to `0.6.0`; `release.sh` cross-checks them and refuses a mismatch, so the two
cannot drift.  The CLI golden was re-recorded: **9 rows** differ, and
normalizing the version token in the diff makes expected and actual
byte-identical, so the change is provably version-only.
`docs/lsp-enhancement-plan.md`'s "current release" line follows.

**Release.**  `tools/release.sh --version 0.6.0` builds a release-profile stage2
and packs `mtc-0.6.0-linux-x86_64.tar.gz` (sha256 `fd466c84…`).  Re-packing with `--skip-build` reproduces the same checksum, so
the archive is deterministic.  The clean-path smoke passes, and so does the
clean-container smoke on Ubuntu 24.04 (`REQUIRE_CONTAINER=1`, docker) —
`mtc 0.6.0`, build and run a program, check it against the packaged std.

**Seed refreshed.**  `--refresh-seed` replaced
`vendor/bootstrap/linux-x86_64/mtc` with the release binary (sha256
`496db762…`, was `62c113a0…`), which is what finally moves the bootstrap seed
off Box2D 3.1.1.  A full bootstrap from the *new* seed holds the fixed point
(`stage2.c == stage3.c`), and both suites pass from it (`test/mt` **86/0**,
`projects/mtc` **22/0**).  The archive's own `std/box2d.mt` carries 506
functions including the 3.2-only `contact_get_data`.

**Verified on the release build.** CLI **227/227**; diagnostics **504 / 0
differ**; lint **647 / 0 differ**; formatter **747 × 3 / 0 differ**; examples
**311/311**; all 28 box2d ports build and run; fixed point holds from the
refreshed seed.

### Release follow-up — the link order the release shipped with

The 0.6.0 tag was cut, pushed, and **CI failed at `box2d_smoke`**.  Diagnosing
it found two defects, and the second invalidated the release itself.

**1. A stale vendored checkout was invisible.**  `source_complete` judged a
checkout by sentinel files alone, and box2d's only sentinel was
`include/box2d/box2d.h` — a header every release ships.  CI's cached
`third_party/box2d-upstream` was 3.1.1, satisfied the 3.2.0 pin's sentinel, and
was reused.  Checkouts now record the fetched revision in
`<checkout>/.mt-source-revision` and `checkout_is_current` requires it to match,
so any pin change refetches.  box2d's sentinel also moved to
`include/box2d/math_types.h`, a 3.2.0 file (3.1.1 shipped `core.h`/`geometry.h`).

**2. The link line ordered libraries wrongly — and this one shipped.**  With a
fresh 3.2.0 tree the gate *still* failed:
`undefined reference to sqrtf` with `libbox2d.a`.  `vendored_flags` mixes `-L`
search paths with the vendored libraries' own dependencies, and the build
emitted it as one block *before* the program's own `link` libraries:

```
cc -o out out.c -L.../lib -lm -lbox2d        # -lm before the archive
```

A static archive must precede the libraries that satisfy its symbols, so `-lm`
came too early and was discarded.  **GNU ld on Arch tolerates this** because
`/usr/lib/libm.so` is a linker script that pulls `libmvec`; Ubuntu's is a plain
archive, so CI — the only Ubuntu environment — failed.  `push_link_line` now
emits `-L` flags, then `-lbox2d`, then the remaining dependencies
(`push_owned_flags_where` splits them).  Proven in an `ubuntu:24.04` container
with a real box2d program: **the old order gives 4 undefined references, the
new order gives 0.**

The first 0.6.0 archive carried the bug: its `mtc build` linked box2d fine on
Arch and failed on Ubuntu, which would have broken **45 examples** that link a
vendored library (box2d, box3d, raylib, glfw, pcre2 all add `-lm` the same
way).  So the release was re-cut rather than patched later:
`dist/mtc-0.6.0-linux-x86_64.tar.gz` is now **`fd466c84…`**, the seed is
**`496db762…`**, and an `ubuntu:24.04` container builds a box2d program against
the extracted archive (`built /tmp/t.mt -> /tmp/t`).

**3. The failure was undiagnosable.**  Every gate's output goes to
`tmp/gates/<id>.log` and only a one-line summary is printed, so `box2d_smoke`
(which prints nothing on success) failed with an empty summary and no cause.
`gates.sh` now prints the last 40 lines of a failed hard gate's log — which is
what produced the `sqrtf` diagnosis.

Note that CI's release checksum differs from a local one (`e1da54c0…` on the
runner): the tarball metadata is fixed, but the compiler binary is built by each
host's `cc`, so cross-host byte-identity was never a guarantee.  Re-packing on
the *same* host is deterministic, which is what the CI step asserts.

**Carried forward.**  The god-objects remain the whole structural backlog
(`LoweringContext` 93 fields, `Context` 85, `Analysis` 64, `ModuleBinding` 31) —
a design session, not a cleanup pass.  `ir.Program.arena` still has no producer.
And the two invalid-input discoveries (sessions 160–161) still suggest that
runtime-generated fixtures should be type-checked once at harness startup rather
than measured as-is.

## Session 161 — gate coverage, deduplication, and the inert interning layer

Took the session-160 carried-forward list.  Three items, one of which removed
more code than all the others combined.

**1. `examples/raylib` and `examples/box3d` are gated.**  They were outside
every *build* gate — the `examples` sweep listed three literal globs — which is
exactly how `rl.image_draw` (a symbol raylib does not have) survived in
`examples/raylib/textures/image_drawing.mt` until the imported-member check
found it.  The sweep now walks `find examples -name '*.mt'`: **311 files**
instead of 78, in ~29 s.  A file whose first line is `external` is a raw ABI
module with no program to emit, so it is `check`ed rather than emitted.
Verified by injecting a call to a nonexistent raylib symbol into
`examples/raylib/core/2d_camera.mt`: the gate fails with
`examples ok=310 failed=1` and names the file, then passes again on restore.

**2. Duplicated primitives collapsed.**  Three copies of `fnv1a_hash` (four
including the loader's differently-spelled one) moved to `mtc.strings`, which
is rank 0 and therefore reachable downward from `loader` (4) and `lsp` (9); the
two constants were spelled two ways (`2166136261`/`16777619` vs
`FNV_OFFSET`/`FNV_PRIME`) and are now one pair.  The byte-identical
`split_lines` in `linter/redundant_cast.mt` and `linter/platform_drift.mt`
likewise moved to `strings`.  `uint_to_str` had four bodies (the analyzer's was
already a delegate); `fmt.append_ptr_uint` owns the conversion, so `strings`
wraps it and the other three delegate.  The two DAP `absolute_path` copies were
identical apart from one binding name; `utilities.absolute_path` is now public
and `lldb_policy` calls it.

Two variants were deliberately **not** merged: the five `absolute_path`
implementations differ behaviorally (`packages/paths.mt` resolves `..`
segments, `bindgen.mt` does not normalize separators, `debug_map.mt` takes an
explicit cwd), and the four remaining `split_lines` differ in empty-input and
trailing-newline handling.  Unifying those would change behaviour, not remove
duplication.

**3. The inert interning layer is gone.**  `TypeStore`, `create_type_store`,
`type_hash`, `type_identical`, `types_identical`, the `TypeId` alias and
`ir.Program.type_table` were built in session 150 and never consumed: no IR
node ever carried a `TypeId`, no code ever read `type_table`, and
`LoweringContext.types` was never dereferenced.  The table was *written* in four
places (`lower`, `proc_renumber`, `c_backend`, `empty_program`) and read in
none, and `TypeStore` was threaded as a parameter through five lowering
signatures purely to reach those writes.  Removed, with the three tests that
covered only it.  This is the project's own rule — no speculative machinery —
applied to the last piece of it.

**4. The soak fixture was invalid, and the new check proved it.**  The
`lsp_soak` slope jumped from ~75 to ~320 KB/cycle after session 160.  That is a
4x regression in a meter, so it was bisected properly: `8bbac767` 77.9,
session 159 79.9, session 160 323.  The cause was **the fixture, not the
compiler**: `generate_workspace` declares 120 helpers (`helper_0`..`helper_119`)
but emits 220 call sites, so calls 120..219 referenced functions that do not
exist.  From session 150 until session 160 nothing reported them (the analyzer
returned `none` and fell through); once imported members were checked, each
cycle produced 100 diagnostics, and the slope measured diagnostic emission
instead of steady-state serving.  The generator now reuses a declared index
(`n % 120`), and the slope returns to **80.6 KB/cycle / LS 27.7** at 38 MB.
This is the second time a gate caught a real defect that predated it (the first
was `rl.image_draw`), and both were *invalid inputs the compiler had been
silently accepting*.

**5. `str.order` must not be reported.**  `import std.str as str` makes the
alias and the builtin type `str` collide, so `str.order(left, right)` resolves
as a static method on the type.  `report_module_member` already carried a
`member_keys.contains(method_key(alias, member))` test for exactly this — those
keys hold the imported module's `extending`/static methods — and an attempt to
make the guard "cheaper" by testing `static_member_types`/`type_names` instead
broke it (7 false `unknown member order on module str` errors when the compiler
checked itself, caught by `check projects/mtc`).  The `member_keys` test is
required and is documented as the alias-as-type case.

**Verified.** Fixed point holds; dev suite **22/0**; `test/mt` **86/0**; CLI
**227/227**; diagnostics **504 / 0 differ**; lint **648 / 0 differ**; formatter
**748 × 3 / 0 differ**; examples **311/311**; box2d smoke **3.2.0 ok**; imported
bindings **29/29**; LSP conformance **38/38**; DAP smoke green; valgrind **0
errors**; soak **80.6 KB/cycle**; guard `--check --strict --ratchet` ok after a
reviewed refresh — **128,970** code lines (**−577**), duplication **6,389 / 871**
clusters (was 6,499 / 882), dead exports 29 (was 30), 117 edges all downward.

**Carried forward.** The god-objects are now the whole remaining structural
list: `LoweringContext` (93 fields), `Context` (85), `Analysis` (64) and
`ModuleBinding` (31), each passed as `ref[...]` to hundreds of free functions.
They are cohesive state machines, not accidental bags, so splitting them means
defining new interfaces rather than moving fields — a design session, not a
cleanup pass.  `ir.Program.arena` still has no producer (`lower` returns null),
so `FileRegion` remains the only ownership mechanism for IR nodes.

The two invalid-input discoveries suggest a third item: **the tree's own
fixtures and examples were never systematically type-checked**, only compiled.
`test/mt` and the four oracles now cover both example trees, but the soak
fixture was generated at runtime and unvalidated for ten sessions.  A cheap
guard would be to `check` every generated fixture once at harness startup rather
than measuring whatever it happens to contain.

## Session 160 — imported-module member checking

Closed the last documented analyzer gap: the self accepted *unknown* members on
an imported module.  `a.NOPE()` and `a.MISSING_CONST` checked clean while
`a.Widget(...)` field access was caught, because `try_imported_member` /
`try_imported_call` returned `none` for an unresolved name and the caller fell
through to the permissive default (any unresolvable pair is compatible).

**The check.** `report_module_member` consults every export surface on the
`ModuleBinding` — `functions`, `structs`, `unions`, `value_types`,
`const_values`, `type_aliases`, `type_alias_types`, `static_member_types`,
`types`, `member_names`, `match_case_names`, `variant_arm_fields`, `interfaces`
and their `private_*` twins — plus `member_keys` for the case the alias *is* a
type name.  A name absent from all of them is reported as
`unknown member <name> on module <alias>` (the builder is
`diag.unknown_module_member_message`, next to the other message constructors).

**Two false positives the gates caught, both real:**

- `str.order(left, right)` — `str` is both a builtin type name and an import
  alias, so the member is a *static method* on the type, not a module export.
  The `member_keys.contains(method_key(alias, member))` test covers it.
- `examples/raylib/textures/image_drawing.mt` called `rl.image_draw(...)`, which
  **does not exist** — raylib 5.x has no bare `ImageDraw`, only
  `ImageDrawImage`/`...ImageEx`/`...ImageRec`/`...ImagePro`.  The example had
  never been compiled by any gate (`examples/raylib/**` is outside the
  `examples` sweep), so the broken call survived unnoticed.  Fixed to
  `image_draw_image_pro`, and the whole `examples/raylib` tree now checks clean.

The diagnostic's buffer must outlive the analysis: `report` stores a borrowed
`str`, so a local `defer: release()` frees the bytes before the message is
rendered (`string.as_str text must be valid UTF-8` on freed memory).  The
message is built in `diagnostics.mt` beside the other constructors, where the
one-compilation-per-process lifetime is already the convention.

**Verified.** Fixed point holds; dev suite **22/0**; `test/mt` **86/0** (one new
compile-fail fixture, `test/mt/diagnostics/imported_module_member.mt`); CLI
**227/227**; diagnostics **504 / 0 differ** (the 1 changed row is the edited
example); lint **662 / 0 differ**; formatter **762 × 3 / 0 differ**; examples
**78/78**; box2d smoke **3.2.0 ok**; `check projects/mtc` clean (the compiler
checks itself with no false positive); `check examples/raylib` clean; guard
`--check --strict --ratchet` ok after a reviewed refresh (**129,547** code
lines, +38; test/mt 86).

**Carried forward.** The structural backlog from session 159 is unchanged and
still the largest available work: `LoweringContext` (93 fields), `Context` (85)
and `Analysis` (64) as god-objects; `ir.Program.release` reachable only from
tests because `lower()` returns `arena = null`; `TypeId` built but unused by any
IR node; and the duplicated primitives (`fnv1a_hash` ×4, `absolute_path` ×6,
`split_lines` ×8).  The `examples/raylib` and `examples/box3d` trees remain
outside every *build* gate — only `check` covers them now.

## Session 159 — architecture audit: three defects, the gate hole, and the dead flag

A read-and-measure audit of the self-host (no behaviour was in doubt — the
oracles were green before the session) found three real defects, one coverage
hole, and two pieces of fictional tooling.  Each defect was reproduced first,
fixed, and pinned by a test that fails on the old code.

**1. Scope tracking crashed the compiler and fabricated diagnostics.**
`linter/scope_tracking.mt` kept its bindings in a fixed
`array[ScopeEntry, 32 * 128]` window owned by `lint_source_with`'s frame: 32
scopes of 128 entries.  Exceeding 32 scopes called `fatal` — 60 nested `while`
blocks **aborted the compiler** (rc 134) with `scope tracking overflow in lint
pass`.  Exceeding 128 entries in one scope was worse: `scope_add_entry_buf`
silently returned, but `ctx_declare_local` still incremented the count, so the
pop loop read unwritten slots and emitted 12 phantom `unused local ''` warnings
with line 0 while the 128 real ones vanished.

The shape is now dynamic: `entries` (a flat `Vec[ScopeEntry]`) plus one
`starts`/`counts` pair per open scope, so depth and per-scope count are
unbounded.  The first attempt kept entries append-only and was wrong — a
popped child's entries stayed interleaved in the parent's range, and the
diagnostics oracle caught it (`box2d_api_smoke.mt` jumped 6 → 41 warnings,
`box3d/sensor.mt` duplicated every `unused-local`).  The protocol is now
`ctx_push_scope` / `ctx_scope_top` / `ctx_drop_scope`, where the drop truncates
`entries` back to the scope's start.  The oracle is the reason that bug never
reached a commit.

The header comment claiming this raw-buffer design dodged a self-host C-backend
bug (`array[T,N]` in a struct through `ref[...]` lowering as a zero-length
array) **does not reproduce** on the current tree: a struct holding
`array[ptr_uint, MAX_SCOPES]` read and written through `ref[Ctx]` behaves
correctly.  The comment is replaced with the real rationale (it was a fixed
budget), not the phantom one.

**2. `parallel_cnt` was never reset, so `emit-c` was not reproducible.**
`lower()` reset `proc_counter` and `async_binding_cnt` per compilation but not
`lowering/parallel.mt`'s `parallel_cnt`.  Measured:
`emit-c examples/language_baseline.mt` produced `..._pfor_1`, while
`emit-c examples/multithreading_test.mt examples/language_baseline.mt` produced
`..._pfor_5` for the same file.  A file's generated C depended on what had been
compiled earlier in the process.  `parallel.reset_parallel_counter()` is now
called beside the other two, and both copies of a doubled file are byte-equal.

**3. The LSP's `platform` setting was write-only.** `milkTea.platform` was
parsed into `Workspace.platform_override` and never read; `analysis_entry_for`
hard-coded `resolver.Platform.linux`, so configuring the platform silently did
nothing.  The field is now a resolved `resolver.Platform` (with
`platform_from_label` in `path_resolver.mt`), passed to
`check_program_with_source`, and a change invalidates the module cache because
platform-suffixed modules resolve differently.

**4. `tools/gates.sh` could plan zero gates.** `infer_area` had no case for
`lexer/`, `bindgen/`, `main/`, or most top-level compiler files, so they fell
through to `other`, whose gate list is empty — a lexer-only change planned no
build, no test and no oracle and exited 0.  `lexer/` now maps to `parser`,
`main/` to `cli`, `bindgen/` to `bindings`, and any other path under
`projects/mtc/src/mtc/` to a new `compiler_core` area with the full behaviour
set.  An unclassified path is now a hard error naming the file.  The dead
`test/diagnostics/*` case (that directory does not exist) is gone, `.md`/
`LICENSE` map to `docs` (no gates, no warning), and `.github/workflows/*` maps
to `tools` so a CI edit is syntax-checked.  CI does not use area inference, so
this hole hurt the local loop only.

**5. `bootstrap.sh -j N` was inert and `release.sh -j N` became so.** `-j` was
parsed, capped at 4, warned about — and never passed to any build command,
because a stage build is one whole-program `mtc build` with no file fan-out to
control.  Both flags are removed; `bootstrap.sh -j 4` now fails with
`unknown option: -j` instead of silently building serially.  Every caller
(`gates.sh`, `release.sh`, CI, `cli_parity.rb`, `format_parity.rb`,
`bindings/README.md`, `vendor/bootstrap/README.md`, `AGENTS.md`,
`docs/bootstrap-design.md`, `docs/lsp-enhancement-plan.md`) is updated.

**6. `mtc test` leaked a debug-map sidecar per file.** The runner removed its
synthesized `.mt` and binary but not the `<binary>.mtdbg.json` the build
writes, so 159+ untracked sidecars had accumulated in `test/mt` and 253 in
`projects/mtc/test`.  `remove_test_runner` now removes all three at every exit
path (normal, death test, and build failure).

**Verified.** Bootstrap fixed point holds (`stage2.c == stage3.c`); dev suite
**22 files / 0 failed**; `test/mt` **85/0**; CLI **227/227**; diagnostics
**505 / 0 differ**; lint **665 / 0 differ** (9 changed rows are this session's
edited files, skipped by design); formatter **765 × 3 modes / 0 differ**;
LSP conformance **38/38**; valgrind **0 errors**; examples **78/78**; box2d
smoke **3.2.0 ok**; imported bindings **29/29**; guard tests 15 runs / 52
assertions; guard `--check --strict --ratchet` ok after a reviewed baseline
refresh (129,509 code lines, +54: the dynamic scope store, the platform
plumbing, and the runner cleanup; the new `main -> debug_map` edge is a legal
downward import).  Three regression tests were added and each was confirmed to
fail against the pre-fix code: `test_scope_stack_accepts_deep_nesting`,
`test_scope_stack_keeps_every_binding_past_128`, and
`test_parallel_counter_resets_between_compilations`.

**Carried forward (not done).** The audit's larger structural findings stand:
`LoweringContext` (93 fields), `Context` (85), `Analysis` (64) and
`ModuleBinding` (31) are god-objects passed to hundreds of free functions;
`ir.Program.release` still has no call site and `lower()` still returns
`arena = null`, so the per-file `FileRegion` remains the only ownership
mechanism; `TypeId`/`TypeStore` are built but no IR node carries an id; and
`fnv1a_hash` ×4, `absolute_path` ×6, `split_lines` ×8 remain duplicated.  The
`unused-import` arm in `fix_engine.mt`, which the audit suspected was dead, is
**live** — the LSP offers it as a quickfix through
`is_engine_quickfix_code` — so it was left alone.

## Session 158 — Box2D 3.2.0 migration

Pinned `config/upstream_versions.yml` to **v3.2.0**
(`178495ba35695aefe9c321e569d2277f06db3b90`) and regenerated
`std/c/box2d.mt` (506 external functions) and `std/box2d.mt` (506 re-exports)
with `tools/rebind_binding.rb` and `mtc imported-bindings box2d`.  The raw
module is reproducible (`box2d: OK`; the only `--all --check` diffs remain the
system-header `curl`/`sqlite3` snapshots).  The wrapper exports `Pos` and
`WorldTransform` as aliases and adds `ContactId`, the new joint factories and
the query/cast names; no mouse-joint symbol remains.  The IDs were already
structs in 3.1.1; 3.2 adds `b2ContactId`, not a new ID representation.

**Samples.** All 28 runnable ports plus `common.mt`/`human.mt` were migrated:
joint defs use `base.bodyIdA/B` and `localFrameA/B` (the wheel/prismatic axis is
frame A's x-axis; revolute/weld reference angles are frame A rotations); the
mouse joint became the upstream kinematic-body + motor-joint grab; world
queries take a `b2Pos` origin; contact events use `b2ContactId` and reconstruct
the manifold point from `anchorA` + `b2Body_GetWorldCenter`; chains use
`pointCount` and `SetAllSurfaceMaterials`; `b2World_EnableSpeculative` is
removed; low-level casts are `b2CastRay*`/`b2CastShape*`/
`b2ComputeShapeDistance`.  `common.mt` gained `local_frame_at`/`local_frame`/
`axis_angle` helpers.

**Defects exposed by building the suite.** The samples had never been compiled
to C (the examples gate covered only top-level and sdl3), which surfaced two
compiler defects:

- A C keyword used as a struct/union/SoA/variant field name was emitted
  verbatim (`bool auto;`).  `c_safe_field_name` now applies to field
  declarations, member accesses, aggregate designators and equality guards.
- Aggregate equality inside a function body nested in a block was not scanned
  for the C helper, and two IR forms of the same raw struct did not register the
  external layout.  The pre-scan now descends blocks, for init/post and
  `static_assert`, and registers both operands; `register_equality_operands`
  is the lowering helper.  `test_external_struct_equality_helper_is_synthesized`
  now covers a bounds-checked `raw.Slot` array element and an `auto` field.

**Gate.** The `examples` area now emit-c's the 28 ports (**78/78** total) and
runs `examples/box2d_api_smoke.mt` — a headless world/joint/chain/contact/
query/cast surface check — as the hard **`box2d_smoke`** gate.  It also runs
from the `bindings` and `std` areas, and `config/upstream_versions.yml` now
selects `bindings` + `examples` (it previously selected no gates).

**Verification.** Bootstrap fixed point (`stage2.c == stage3.c`) + **22/0**;
`test/mt` **85/0**; CLI **227/227**; diagnostics **505/505 / 0 differ**; lint
**674/674 / 0**; formatter **776 × 3 / 0**; examples **78/78**; box2d smoke
ok; imported bindings **29/29**; `rebind --all` **31/33** (curl/sqlite3 known);
LSP conformance **38/38**; guard `--check --strict --ratchet` ok after the
reviewed refresh (**129,455** code lines; 3 functions ≥200; 6,499 duplicated /
882 clusters).  Dev suite **22/0**.

**No release.** v0.5.2 remains the released compiler and its archive/seed still
pin Box2D 3.1.1; the next release refreshes both to 3.2.0.

**Documentation audit (same session).** Removed the obsolete host-side LSP
performance research and superseded handoff snapshots; trimmed the historical
LSP/DAP host-comparison sections; corrected the bootstrap guide's unimplemented
download/cache claims, options and cache location; and fixed the public docs
version, the VS Code install path, the wasm template reference and the current
oracle/test counts across the operational docs.

## Handoff (session 158 — historical)

**Next session:** no open defect.  Box2D is pinned at 3.2.0 and the 28 ports
are gated by the examples sweep plus the headless `box2d_smoke`.  The tree is
clean and `build/stage2/mtc` is the fixed-point binary from the 0.5.2 seed.
**Release state:** no release was cut in this session; v0.5.2 (archive + seed)
still carries Box2D 3.1.1.  The next release should use
`tools/release.sh --refresh-seed` so the archive and seed carry 3.2.0.
**Binding workflow:** unchanged; use `bindings/README.md` and
`tools/rebind_binding.rb`, and clear the matching `tmp/vendored-*` prefix before
rebuilding a changed source.
**Do not re-open:** the `TypeId` handle, `ir.Program.arena`/phase release, the
per-compile analyzer retention (bounded by `FileRegion`), LSP open/close RSS
growth (allocator high-water), and the glibc 2.38 floor; see *Risks and notes*
and the session kickoff prompt.

## How to start a work session

### Entry points

The recorded oracles are the regression surface after host retirement:
`--expect` replays, `--record` refreshes (review the fixture diff in the same
commit).  The host-differential harnesses (`sexpr`, live CLI/lint/check, LSP
audit/recovery, bindgen/imported-bindings parity) were removed in session 143;
their historical record is the archived tag `archive/host-ruby-0.4.26`.

| Workstream | Read | Verify with |
| --- | --- | --- |
| CLI behavior | Track B; `tools/golden/README.md` | `ruby tools/cli_parity.rb --expect tools/golden/cli.json -q` (231 cases) |
| Analyzer / `check` diagnostics | the session-72/139/141 records | `ruby tools/diag_parity.rb check std examples --expect tools/golden/diag.json -q` (552-row fixture; digest-changed and unrecorded inputs are skipped) |
| Linter | Track C; the linter sections of `docs/language-design.md` | `ruby tools/lint_parity.rb --expect tools/golden/lint.json -q` (752-row fixture; digest-changed and unrecorded inputs are skipped) |
| Formatter (`:tidy`, `:preserve`, `:canonical`) | Track E/formatter history at `d8a199c7` §7 | `ruby tools/format_parity.rb all -j 4 --expect tools/golden/format.json -q` (992-file corpus × 3 modes) |
| Wasm build/preview | Track B item 1; `wasm_preview.mt` | `ruby tools/wasm_smoke.rb --self build/stage2/mtc` |
| Docs server | Track B item 2; `docs_app.mt` | `ruby tools/docs_smoke.rb --self build/stage2/mtc` |
| Imported bindings / bindgen | Track D; `docs/bootstrap-design.md` | `build/stage2/mtc imported-bindings --all --check`; `build/stage2/mtc bindings ...`; `tools/rebind_binding.rb --all --check` |
| Box2D samples | `bindings/README.md` | `tools/gates.sh --areas examples --run` (318/318 + `box2d_smoke`); build the 28 ports with `mtc build` before a release |
| LSP | Track E; `docs/lsp-enhancement-plan.md`, `docs/lsp-design.md` | `ruby tools/lsp_conformance.rb --bin build/stage2/mtc` (the spec gate); `ruby tools/lsp_parity.rb record --server self --out tmp/lsp-self.json`; `tools/gates.sh --areas lsp --only valgrind_lsp,soak --run` |
| DAP | Track F; `docs/dap-design.md` | `ruby tools/dap_smoke.rb`; `ruby tools/dap_async_probe.rb` |
| Bootstrap / release | `docs/bootstrap-design.md`; `vendor/bootstrap/README.md`; `docs/build-guide.md` §10 | `tools/bootstrap.sh`; `tools/release.sh`; `tools/release_container_smoke.sh dist/...` |
| CI | `.github/workflows/ci.yml` | GitHub Actions: bootstrap, `test/mt`, strict types, conformance, structural guard, oracles, LSP, examples, bindings, docs, release, container smoke |
| In-language tests | `docs/testing.md` | `build/stage2/mtc test test/mt -I .` (168/0) |
| Refactoring pass | `docs/refactoring.md` | `tools/gates.sh --areas refactor --run`; `ruby tools/refactor_guard.rb --check --strict --ratchet` |
| Example builds | Track H | `tools/gates.sh --areas examples --run` (318/318) |
| Multi-TU split | `tools/split_build.rb`; C2 notes | `ruby tools/split_build.rb --self build/stage2/mtc` (samples + split-compiler suites); `--quick` for CI sample coverage |

### Verification tiers

Iterate cheap, prove once:

- **Tier 1 — per edit.**  Build the dev compiler with the seed
  (`"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev`,
  ~25 s) and run `tmp/mtc-dev test projects/mtc -I . --timeout 120`.  Measure
  only the class you touch: `tools/gates.sh --only golden_diag --run`, a single
  golden row, or the matching self-only smoke.
- **Tier 2 — once per commit, on frozen sources.**  `tools/gates.sh` prints the
  gate set for the working-tree diff (or accepts `--areas linter`); `--run`
  executes them with logs under `tmp/gates/`.  Hard proofs: `tools/bootstrap.sh`
  (fixed point + the suite) and `build/stage2/mtc test test/mt -I .`
  (168/0), then the sweep that covers the area (goldens/examples/DAP/LSP smoke).
- **Batch the ceremony, not the care.**  Land 3–5 fixes per commit, each
  verified before the next; run tier 2 once on the frozen tree.  A batch costs
  about an hour instead of five ~45-minute cycles.
- **Do not replay a baseline a previous session verified at the same commit.**
  The Ledger records the last verified numbers; re-measure only the classes your
  change can move, and only when the tree moved.
- **Rebuild before measuring.**  A stale `build/stage2/mtc` is the classic false
  result.
- **Quote sets where counters drift** (the golden file count with `tmp`
  fixtures, the lint corpus with `tmp` files).
- **Long gates in the background.**  Do not idle on a ~10–25-minute bootstrap;
  start it and keep reading/planning (but see the frozen-tree rule below).
- **`tmp/` is scratch.**  `tmp/gates/` and `tmp/mtc-dev` are the durable
  conventions; recreate a probe from the code/tests when one is cited.

### HARD RULES

- **Never edit sources while a gate runs** — `tools/bootstrap.sh` compiles the
  working tree and the recorded sweeps read it, so a mid-run edit silently
  corrupts the result.  Check the exit status, not just the tail.
- **The archived host is read-only** — never restore `lib/` to run a retired
  tool.  Update the recorded oracle (with a reviewed `--record`) or write a
  self-only check instead.
- **No hacks, no workarounds** — fix root causes where the wrong state is
  produced, not in the layer where the symptom surfaces.
- **Sandbox generated binaries**: `timeout 10 bash -c 'ulimit -v 20000000; …'`.
  A 124 exit is a hang, 137 an OOM/SIGKILL, 139 a SIGSEGV, 134 a SIGABRT/double
  free — investigate, don't call it test noise.
- **Parallelism is capped at 4**: every harness routes `-j` through
  `tools/lib/jobs.rb`; `bootstrap.sh` and `release.sh` clamp too.  The compiler
  is a multi-GiB process, so a wider fan-out exhausts RAM.
- **Check the self-test suite's file count, not just `0 failed`** — `mtc test`
  silently skips a file that fails to lex/parse (`18 test file(s), 0 failed`
  with a broken `projects/mtc/test/*.mt`); compare the count with the expected
  total.
- **Never run `mtc test` while another gate runs** — the suite synthesizes
  `__mt_test_runner_*.mt` into `projects/mtc/test/`, so concurrent runs discover
  each other's runners (`duplicate value main`), and a stray runner left by a
  killed run poisons the next bootstrap.
- **Sync this file's Ledger (and any changed workstream doc) in the same commit
  as the code change.**
- **Structural changes**: run `ruby tools/refactor_guard.rb --check` with the
  behavioral gates (`docs/refactoring.md`).  Refresh
  `tools/refactor_baseline.json` only for a deliberate structural change, never
  to silence a check.
- **Generated binaries are not deliverables** — clean stray runners and scratch
  artifacts; gitignored gate output under `tmp/`, `build/` and `dist/` may stay.
  The committed bootstrap seed under `vendor/bootstrap/` is the deliberate
  exception; `tools/release.sh --refresh-seed` produces it.  `bin/mtc` is no
  longer a checkout artifact (the release archive ships its own).
- Commit trailer: `Co-authored-by: CommandCodeBot <noreply@commandcode.ai>`.

### Phase order and current position

0. **Hard build parity** — **DONE** (session 49; re-verified session 50): all
   15 top-level examples build, the synchronous set's stdout+exit is identical,
   `examples/sdl3` 34/34, `test/mt` 60/0.
1. **`lower` dump parity** — **CLOSED** (session 63): 665/2/51/0 of 718, the
   two residuals are documented host artifacts.  See Track A.
2. **CLI behavior parity — CLOSED (session 68; 224/224 after session 73 added
   the `mtc test` matrix and the command-surface sweep)**.  Sessions 64–68 landed `debug`, the `test` argument
   forms, `toolchain bootstrap|tools|doctor`, `build --kind static|shared`, the
   bindgen nullable flags, `--bundle`/`--archive`, wasm build/preview, `docs`,
   `deps` and `--locked`/`--frozen`; session 73 closed the test command's own
   surface (module roots, machine-format buffering, build-error channels,
   `expect_fatal`, `--frozen`/`--locked`).
3. **Linter corpus residue — CLOSED (session 69; re-measured session 73)**:
   631 agree / 4 differ of 635 (the four documented rows), **43/43 rules and
   13/13 fixers**.
4. **Imported bindings / bindgen** — **CLOSED**: imported bindings 29/29 and
   bindgen reproducibility 33/34 with the one documented custom generator
   (`tracy`).
5. **Final verification** — Track H, **passed session 71**.
6. **Refactoring safety suite** — **LANDED (session 75)**: behavioral gate set
   (recorded oracles + `dev_tests` on every source area) and the structural
   guard with a committed baseline; see `docs/refactoring.md`.
7. **Host retirement — DONE (session 143)**: phases 0–4 complete; the Ruby host
   is archived at `archive/host-ruby-0.4.26`, and the tree builds/tests/replays
   with only the native seed.
8. **Release 0.5.0 — DONE (session 155)**: libuv links statically, the seed is
   refreshed, the CLI oracle carries the 0.5.0 banner, CI covers
   bootstrap/gates/release, and the clean-container smoke is green.  Runtime
   floor: glibc 2.38+, zlib, OpenSSL 3.  Release 0.5.2 followed in session 157
   with the binding-set upgrade.
9. **Box2D 3.2.0 migration — DONE (session 158)**: pin, regenerated raw and
   imported modules, 28 migrated ports, the headless `box2d_smoke` gate, and the
   C-field/aggregate-equality fixes it exposed.  Source-only; the v0.5.2
   archive/seed still carry 3.1.1.
10. **0.26 line — CLOSED**: `v0.26.0` tagged the review line, `v0.26.1`
    packaged the post-tag fixes, `v0.26.2` packaged the §3.4 manual example
    correction, `v0.26.3` packaged the indexed-fn-call and array-`len` fixes,
    and `v0.26.4` packages the `str` unknown-member diagnostic and the LSP
    workspace-diagnostic double-free.  The current state is the status table
    above; the remaining work is game-facing validation
    (`docs/plan-status.md`).

LSP, DAP and the formatter are **closed**; their remaining residues (ref-lifetime
modelling; the optional desktop F5 click-through) are unchanged.

### Definition of done (per track)

- **`lower`**: 0 differing files in `sexpr_parity lower` (residuals only if
  proven host artifacts, each documented); lex/parse stay 0-diff; no build
  regressions anywhere.
- **CLI**: every host command/flag exists with equivalent behavior; `cli:parity`
  all matches; `deps`/`docs`/wasm/bundle/toolchain functional.
- **Linter**: per-rule counts/messages/severities/positions equal the host on
  `examples/language_baseline.mt`, `examples/memory_stress_test.mt` and the whole-corpus sweep;
  every host rule/fix exists.  Residual rows are acceptable only when proven a
  host artifact or a documented self-better fact (the three current rows are in
  *Deliberate differences*).
- **LSP**: harness 0 unintended entries (only the documented rows); the audit's
  completion class closed; `debugInfo` byte-equal; `[LSP perf]` ≤ ~10 ms per
  edit (met); valgrind clean (met).  **Met at session 31–38.**
- **DAP**: a real VS Code session debugs a `.mt` program end-to-end with the
  default `lldb-dap` backend (breakpoints, stepping, evaluate; Milk Tea
  frames/locals via the debug map); process backend unchanged; `dap_smoke`
  green on both.  **Met at the protocol level (session 71):** `dap_smoke` has
  zero differing rows and `tools/dap_async_probe.rb` drives VS Code's ordering
  against the real `lldb-dap` through launch → breakpoint → `main` frame →
  locals → evaluate.  A desktop F5 click-through is an optional manual smoke.
- **Bindings/bindgen**: `imported-bindings --all --check` 29/29 verified (or each
  residual delta justified as cosmetic with evidence); bindgen output
  reproducible for the repo's bindings (**met**: 33/34 byte-identical, the one
  residual is the host's custom `tracy` generator).
- **Formatter**: all modes byte-identical (739/739 at the session-71 re-run;
  counts drift).  **Met.**

### Session kickoff prompt

```
Continue the Milk Tea compiler work in /home/teefan/Projects/MilkTea/MTLang
(branch `main`). The host-retirement program is complete (session 143):
the native self-host is the only compiler, the Ruby host is archived at tag
archive/host-ruby-0.4.26, and the regression surface is test/mt plus the four
recorded oracles (tools/golden/{cli,diag,lint,format}.json). New work lands in
projects/mtc and std/ only, and correctness is the language manual + the
suite, not host byte-identity.

Start from the 0.26.4 status and the 0.28.0 handoff. There is no open defect:
every track is closed at its documented residue, and the 0.26.4 release is
tagged with a refreshed seed, CI and a clean-container smoke.  Box2D is pinned
at 3.2.0 and the 28 sample ports are covered by the examples sweep and the
headless `box2d_smoke` gate.  The release links libuv statically and needs
glibc 2.38+, zlib and OpenSSL 3 at runtime.  Measure each step; the historical
RAM baselines and the 1,694 MiB worst case are in the Ledger and *RAM audit*.
Do not re-open: the `TypeId` handle (re-profiled: ~40 MB of the peak for ~3,000
edits), `ir.Program.arena` and phase release (the IR borrows analysis storage,
so freeing the AST before codegen segfaults, and a region around either phase
regresses the peak), the per-compile analyzer retention (real but bounded by
`FileRegion` in every multi-file command and by `mtc test`), LSP open/close
RSS growth (Massif's live heap is flat), and the glibc 2.38 floor via a
generated-C `#undef`/wrapper shim (the vendored cJSON/libuv archives carry the
C23 aliases; widening it needs an older sysroot rebuild).
Work in tiers:
build the dev compiler with the seed
("$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o
tmp/mtc-dev, ~25 s), run tmp/mtc-dev test projects/mtc -I . --timeout 120,
measure only the class you touch, and run the tier-2 proofs once on frozen
sources — tools/gates.sh prints the set (--run executes it, logs in tmp/gates/).
Do not replay the ledger's verified baselines unless the tree moved.
Profile with Massif WITHOUT `--pages-as-heap` (that flag counts reserved pages
and over-reports badly), and background the ~100 s instrumented runs.

Read first: this file's 0.26.4 status, 0.28.0 handoff, How to start a work
session, and The program. The pre-compaction history is at
`git show d8a199c7:docs/self-host-plan.md`; the archived host is at
`git show archive/host-ruby-0.4.26:path`.

If you change a subsystem: one item per commit, sync the gate set and this
file's 0.26.4 status in the same commit, and keep the documented deliberate
differences intact. Commit trailer:
Co-authored-by: CommandCodeBot <noreply@commandcode.ai>.

HARD RULES: never edit sources while a gate runs (bootstrap compiles the
working tree — check the exit status, not the tail); rebuild before measuring;
quote sets where a counter drifts; run generated binaries as
`timeout 10 bash -c 'ulimit -v 20000000; …'`; at most four compiler instances
and one LSP probe server set at a time, under a memory cap, sweeping orphans;
no hacks — fix root causes; never restore lib/ to run a retired tool (refresh
the golden instead).
```

## The program — tracks and stopping rules (all tracks closed)

Goal: close every remaining self-host gap so `build/stage2/mtc` matches the Ruby
host on observable behavior everywhere — `--sexpr` dumps, CLI messages/commands,
LSP, DAP, linter, formatter, imported bindings, bindgen — while keeping the
self-host's documented improvements (malformed-frame recovery, synchronous
facts, speed, determinism).  **Every track is closed at its documented
residue (session 73); Track H's final matrix passed, session 72 measured the
one surface no gate had covered (`check`) and cleared it, session 73
measured and cleared the `mtc test` surface, session 139 closed the
call-argument compatibility port, session 141 closed the remaining semantic
verdict residuals (named arguments, imported/method specializations,
extern/foreign calls, nullable numeric, conditions), and session 140 closed the
LSP hover-latency item and extended member resolution to call/index receivers.
Any remaining differences are the documented residuals; session 146 closed the
output-diagnostic batch and re-adjudicated the constructor-field anchor, so no
open compiler item remains.  The track sections below are the stopping rules to
preserve.**

Confirmed scope decision: **all** unported CLI subsystems are in scope (`deps`,
`docs`, wasm/emcc + preview, `--bundle`/`--archive`, `--jobs`, toolchain
bootstrap/tools, `--kind static|shared`, the bindgen policy flags), and all are
now ported.  Tracks A–D reached their targets; LSP/DAP/formatter are closed at
their documented differences.  Anchor by symbol names, not line numbers —
lines drift.

### Track A — `lower` dump parity (CLOSED: 685/2 of 740)

Current set: **685 match / 2 differ / 53 host-rejected / 0 self-rejected of 740
files** (session 76).  The host-rejected bucket is `external` and platform-pinned
files; the count drifts with the tree and `tmp` fixtures — quote the set.

The two counted differs are the documented host artifacts, not work:

1. **`examples/memory_stress_test`** — the host's leaked `ref[@_mt_0, T]`
   lifetime; the self renders the declared `ref[T]` (see *Deliberate
   differences*).
2. **`projects/mtc/src/mtc/main.mt`** — the `--sexpr` loop-guard artifact (the
   dump exceeds the generated C loop guard's UTF-8 scan); documented under
   *Deliberate differences*.

Session 72 also removed the third row that had been hiding in the `hostfail`
bucket (`examples/sdl3/demo/woodeneye`): `%g` double rendering, unqualified
named types in IR dumps, and an index literal inheriting the assignment's
element type.  See the session-72 section.

Track A reached its stopping rule: **0 real differing files**.  Keep lex/parse
at 0-diff and re-measure both after any lowering-adjacent change.

### Track B — CLI parity (227 cases; 227 match, 0 pending; **closed**)

The **original 65-case behavior matrix is byte-equal** (session 64; `--timings`
values and `debug`'s Ruby node ids normalized).  `debug`/`test`'s argument forms
and the bundle/archive cases closed there.  The
fixed `pkg` fixture now builds and runs a real program (the old fixture used a
bare `print`, so its build/run cases only compared a semantic-error path).

Session 138 added the three formatter CLI cases (`format-directory-no-check`,
`format-parse-error`, `format-unicode`), so the matrix is **227 cases / 227
match / 0 differ / 0 pending**.  Session 65 replaced the regex allowlist with
case-backed pending metadata;
session 67 closed `toolchain doctor`, `run --bundle`, `run --archive`,
`build --platform wasm` and the wasm preview; session 68 closed `deps` and the
locked/frozen build, so the matrix was **92 cases / 92 match / 0 differ /
0 pending**.  Session 71 added the bare `build`/`run` package-root forms (the
dispatcher no longer blocks `parse_source_operand`'s discovery) and their three
cases.  Session 73 added the **43-case `mtc test` matrix** (file/directory
operands, human/TAP/JUnit, filters, death tests, `--timeout`/`--mem`/`--jobs`/
`--sanitize`, `--locked`/`--frozen`, validation errors, the build-error
channels and a package-root run), then the second-batch sweep (global
extraction, resolution flags, operand models, empty/missing operands, the
remaining command surfaces), so the matrix is now **224 cases / 224 match /
0 differ / 0 pending** — the whole CLI surface is byte-equal.  A future gap adds
a `pending:` case, and a pending case that starts matching must be promoted (the
harness fails otherwise).  The session-65
second batch closed `parse`/`emit-c` multi+directory forms, `format`
multi/directory and its batch summaries, `check`/`lint` unknown-flag
validation, and `lint --init`.  Remaining work:

1. **Wasm/emcc + preview — CLOSED (session 67).**  `build --platform wasm`
   covers compiler resolution, the embedded shell/custom template, preload
   flags, `.html` output rules and emcc sidecar cleanup; `run --platform wasm`
   builds to the package/source output path and serves it through
   `wasm_preview.mt` (MIME/COOP/COEP, GET/HEAD/404/405, traversal guard,
   SIGINT/SIGTERM).  `tools/wasm_smoke.rb` is the hard `wasm_smoke` gate; the
   host/self C and `.data` are byte-identical on the scratch package.  The
   enabling compiler fix was the `Task[void]` `take_result` field (and
   `std.async.run_on_proc`).  **Do not** add an emcc row to `toolchain doctor`
   (the host has none).
2. **`docs` — CLOSED (session 67).**  `docs_app.mt` implements the reference,
   stdlib, module, source, highlight, search, static-asset and 404 routes;
   `--port/-p`/`--open/-o` and the two banner lines match.  HTML is generated
   directly (functional, not byte-identical) while the reference index, source,
   highlight, CSS and JS responses are byte-equal.  `tools/docs_smoke.rb` is the
   hard `docs_smoke` gate (it uses SIGINT, the host's Ctrl+C path).
3. **`deps` — CLOSED (session 68).**  `projects/mtc/src/mtc/packages/*.mt`
   ports the whole subsystem: `version` (semver plus `^`/`~`/range
   requirements), `manifest` (full `PackageManifest`/`DependencyView`, path/git/
   registry validation with the host's messages), `paths`, `editor` (`add`/
   `remove` through the host's textual `[dependencies]` rewrite), `solver`
   (branching registry resolution with locked pins and cycle detection),
   `graph` (source roots, `package_for_path`, `deps tree`), `lock` (schema 1/2,
   SHA-256 instance ids, byte-identical rendering, `--check`), `source`
   (identities, shared cache, git/registry materialization) and `registry`
   (`$MILK_TEA_PACKAGE_REGISTRY`, filesystem/HTTP upstreams, `.tar.gz` +
   `versions.txt`, sync-on-demand).  `deps add|remove|update|tree|lock|publish|
   fetch` are wired in `main.mt`; `--locked`/`--frozen` load the locked (or live)
   graph and add its source roots to module resolution in `build`, `run` and
   `debug`.  Verified on a shared package fixture: the rendered `package.lock`
   is byte-identical to the host's, and `tree`/`fetch`/`add`/`update`/`publish`
   output plus the registry archive contents and `versions.txt` match.  The root
   graph is `deps lock`'s (`Graph.load`), so a selective `update` pins the
   unselected registry versions exactly as the host does.  In-language tests:
   `projects/mtc/test/packages_test.mt`, `package_version_test.mt`.
4. **Harness — closed.**  224/224 cases match with no pending entries; a future
   gap adds a `pending:` case (the harness fails when one starts matching).
   Timing values are normalized (wall-clock measurements never compare
   byte-for-byte), as are `debug`'s process-local node ids and the synthesized
   `__mt_test_runner_<pid>` path; the report structure is.

Session-64 landed `toolchain bootstrap|tools`, `build --kind static|shared` and
the bindgen nullable flags (the library-build and self-only flag caveats are in
*Deliberate differences*).  Session 67 closed `toolchain doctor` to
byte parity (60 rows: 8 tools + 18 vendored sentinels + 34 raw-binding
headers), `run --bundle`/`run --archive` and `build --platform wasm`; session 68
closed `deps` (5 cases) and locked/frozen build (2), emptying the pending set.

Session-63 CLI flips: all 37 original diffs except `debug` — lex/parse/lower/
emit-c diagnostics and formats, check/lint/format/debug messages and channels,
package build/run entry points, `new`, `completions`, `std`, `test`, `cache`,
`toolchain`, `snapshot`.  Session 64 closed `debug` (shared renderer) and
`test`'s argument forms.

### Track C — linter corpus residue (631/4 of 635; 43/43 rules)

State: **631 agree / 4 differ of 635, hostfail 0, selffail 0** (session 73
re-measure; the file count drifts with the tree).  The four rows are documented
under *Deliberate differences*: two `redundant-cast` rows in `std/cli.mt` (the
self's flow-refined type exposes a genuinely redundant nullable-pointer cast
the host's unrefined fact misses), the self-only `prefer-let` cluster in
`std/fs.windows.mt` (the host loses its semantic facts on a platform-pinned
root, so it cannot evaluate the rule; the self analyses the root — verified
pre-existing at HEAD), the host-only `constant-condition` in
`examples/reflection_advanced.mt` (the host's inline-if non-chosen branch lacks
a binding id, so its constant propagation keeps `count = 0`), and the host-only
positionless `prefer-or-pattern` in `projects/mtc/src/mtc/main.mt` (the host
matches adjacent arms on a node whose source identity the self does not share;
its fix engine makes no change).  The session-73 test-command work removed the
old self-only `redundant-cast` row on the deleted `--machine` lex line.

Session-69 linter batch (571/63 -> 631/3).  Closing summary by rule (pairs are
self-only / host-only before -> after): `constant-condition` 11/1 -> 0/1,
`prefer-or-pattern` 10/10 -> 0/0, `loop-single-iteration` 9/0 -> 0/0,
`unreachable-code` 5/0 -> 0/0, `redundant-cast` 2/8 -> 3/0,
`prefer-let` 2/2 -> 0/0, `prefer-var-else` 2/0 -> 0/0,
`prefer-struct-with` 0/1 -> 0/0.

Session-68 linter batch:
- **`prefer-let` receiver mutation (75/141 -> 7/5).**  The analyzer now records
  an editable method's receiver at its *root* identifier (walking member/index
  receivers, stopping at a call — the host's `mark_mutated` shape), so
  `datagram.data.release()` marks `datagram`; the linter's site match uses the
  same walk.  The linter's `ctx_mark_mutated` no longer descends into
  `read(x)` targets (the host's does not either).
- **`redundant-cast` type identity (75/48 -> 2/8).**  `same_type` equates a
  qualified `ty_named` with a `ty_imported` of the same module/type (the
  host's `to_s` comparison), so `ptr[Expr]` from a local alias and from an
  import are one type.
- **`prefer-try` (76/40 -> 0/0).**  Three fixes: the anchor is the scrutinee's
  *own* line (a node kind with no line renders the host's positionless
  `path::` form, now supported by the lint printer); `Result[int, E].failure`'s
  specialization receiver counts as the written base name on both the pattern
  and the propagated return; and the rule is suppressed inside generic bodies
  (the host's facts carry no expression types there).
- **`shadow` (20/0 -> 0/0).**  Two bugs: the scope window stride was a fixed
  16 entries while a scope may hold up to 128, so a large function scope spilled
  into the next scope's window and a sibling block's bindings looked like outer
  ones; and match-arm scopes suppressed the check entirely (`match_arm_depth`),
  while the host treats an arm's scope like any other.  The window stride is now
  `MAX_ENTRIES` with a `SCOPE_WINDOW_TOTAL` buffer.
- **`prefer-own-ptr` (19/0 -> 0/0).**  The host's annotated-declaration test
  compares `type_ref_source(...)` (the bare `ptr` name part) against
  `include?("ptr[")`, which never matches, and `heap.must_alloc[T](…)` parses
  through a `Specialization` callee that `heap_alloc_call?` does not match, so
  the rule never fires on the corpus shapes.  The self now mirrors both.
- **Binary numeric promotion.**  `infer_binary`'s numeric fallback now returns
  the promoted `common_numeric_type` (an `int` operand with a `float` sibling
  is `float`), with dedicated arms for a bare integer/float literal adapting to
  the sibling and for shifts (`<<`/`>>` keep the left type after literal
  harmonization).  This fixed both the linter's `int<-((CONST) * 0.1)` false
  positive and three `lower` regressions the first attempt introduced.  The `prefer-own-ptr`
candidate set now matches the host (annotated `ptr[...]` locals plus
`must_alloc`-family and `alloc_expr/alloc_stmt/alloc_decl` initializers), so the
38 host-only rows are gone; the remaining 20 are safe/unsafe use-accounting.
`redundant-cast`'s integer-literal comparison sibling is restricted to
primitives/enums, and the linter's editable-site records carry the receiver
column (not just name/line).  Closed with no residue:
`redundant-unsafe`, `owning-release-leak`, `owning-release-double`,
`prefer-inline-if`, `prefer-conditional-expression`.

Closed in session 69: **`directional-ffi-arg`**
(`lib/milk_tea/tooling/linter/rules.rb:513-531`) and **`platform-api-drift`**
(`lib/milk_tea/tooling/linter/imports_platform.rb:32-62`).  The directional rule
is analyzer-recorded (local and imported `alias.fn(...)` calls) and emitted at
the call visit; the platform rule lives in `linter/platform_drift.mt` and was
verified message-for-message against the host linter on scratch platform-pair
fixtures.  All 43 host rule codes now exist.  The `redundant-unsafe` fix generator landed in
session 66 (13/13 auto-fixable fixers); the fix engine now follows the host's
`AUTO_FIXABLE_RULE_CODES` order, one batch per rule per pass, refuses fixes on
an unresolved import, rejects a candidate that does not parse, and re-analyzes
against the loader-backed imports.  Remaining fixer deltas: the host's
`reserved-primitive-name` re-lint cross-check and its span-based edit anchors
(the self re-finds the declaration text).

Analyzer gaps that gate lint rows and LSP entries:

- **Null assignability + immutable parameters — CLOSED (session 66).**  A bare
  `null` is accepted only by a nullable target (a typed null must match the
  nullable base; the host's `null_assignable_to?`), and parameters are bound
  immutably (`cannot assign to immutable p`).  **Call-argument model — CLOSED
  (session 139).**  The self infers each positional argument with its
  parameter's expected type and folds compile-time numeric constants at
  argument sites (direct/imported functions, constructors, static and
  value-receiver methods, explicit specializations).  The session-138 table
  matches in both directions.  The narrow residuals (named arguments, imported/
  method explicit specialization checks, extern/foreign argument checks,
  nullable numeric parameters, constructor field columns) are listed at the end
  of the session-139 record; the host's positive generic-vs-scalar split
  (`ptr[int]` → `str`) remains a permissive self fallback, which the corpus does
  not exercise.
- **Constant-value coercion — CLOSED (session 72).**  The host folds via
  `evaluate_compile_time_const_value` (`semantic_analyzer/top_level.rb:280`) +
  `numeric_constant_fits_type?`; the self now folds through
  `type_compatibility.fold_int_constant` + `constant_fits_target` and
  `types.integer_constant_fits` at the return/assignment/local sites (see the
  session-72 section).  `return sdl.ALPHA_OPAQUE` from `-> ubyte` is accepted,
  `return 300` is rejected, both matching the host.
- **Member-assignment immutability — CLOSED (session 66).**  The host's
  `infer_lvalue_receiver` ladder is ported: `ref[T]`, mutable raw pointers and
  `own[T]` receivers are assignable; `const_ptr` reports
  `cannot assign through read-only raw pointer`; a `span` parameter is allowed;
  a `let`/parameter/`this` in a non-editable method reports
  `cannot assign through immutable <name>`.
- **`prefer-let` and specialized editable calls — CLOSED (session 66).**
  `check_specialized_method_call` records/enforces the editable receiver, the
  linter unwraps an `expr_specialization` callee to its member access, and the
  fix engine re-analyzes candidate sources against the loader-backed imports
  (`Analysis.imported_modules`), so `var r` in
  `examples/reflection_advanced.mt` is preserved.
- **`--fix` unresolved-import guard — CLOSED (session 66).**  `fix_source`
  returns the source unchanged when `options.unresolved_import_paths` is
  non-empty; the loader's binding map is retained for the fix engine's
  re-analysis.
- **Reserved-name errors — CLOSED (session 66).**  Module-level consts,
  variables, functions and events plus parameters/locals now report the host's
  `<kind> <name> uses reserved built-in type name <name>` at the declaration
  position; `Option`/`Result` joined the value-name set
  (`ensure_non_reserved_value_type_name!`).
- **Sema message rendering and return-mismatch position — CLOSED (session 66).**
  `return type mismatch` renders the host's qualified `to_s`
  (`expected std.vec.Vec[int], got int`); a position-less literal return falls
  back to the return statement's position (the host's literal nodes carry no
  position), so `return "x"` reports the `return` site rather than `0:0`.
  `cannot assign to immutable x` remains byte-equal.

Tool: `ruby tools/lint_parity.rb --expect tools/golden/lint.json -q` (the live
host comparison is retired; the 672-file oracle is the gate).

### Track D — imported bindings and bindgen

1. **OpenGL naming transforms — CLOSED (session 66).**  The six tables and
   seven functions are in `projects/mtc/src/mtc/imported_bindings/naming.mt`,
   with the host's `snake_case` gsubs, full-gsub `replace`,
   `openglize_binding_name`, split reserved sets, and the 37 golden vectors in
   `projects/mtc/test/imported_bindings_naming_test.mt`.  The emitter keeps
   type case, applies `types.overrides` (name/mapping/kind), resolves bare
   raw aliases (`Uint16 -> ushort`, `enet_uint32 -> uint`), projects handles in
   function-type params, builds method wrappers from the generated entries
   (modes, public types, exclusions), and tidy-formats the assembled module.
2. **29-binding verification — CLOSED (session 66).**  The self-only
   `imported-bindings` command has `--stdout` (byte comparison), `--json`
   (per-entry status + first diff offset/line), and `--soft`;
   `tools/imported_bindings_parity.rb` compares self vs host vs checked-in and
   classifies every changed binding.  The Phase-0 baseline was 3 verified / 26
   changed of 29; the landed result is **29 verified / 0 changed / 0 new of
   29** (`box3d` added to the self registry).  `bindings` and
   `bindings_parity` are hard gates.
3. **Bindgen reproducibility — CLOSED (session 70).**  `tools/bindgen_parity.rb`
   drives the host generator and the self CLI with the same raw-binding option
   table (`--options-json` is a self-only flag; the host CLI has no option
   table): **33 match / 0 differ / 0 error / 1 custom of 34**.  The port is the
   host's two-phase architecture (extraction with node indices, referenceable
   record index, insertion-ordered selection with opaque→complete upgrade,
   synthetics-first emission, then index-sorted declarations), a literal port
   of `type_mapper.rb` (nullability, function pointers, typedef preservation,
   unknown-type rejection), and the host's prelude/`-fno-builtin` invocation
   semantics.  The single custom entry, `tracy`, is the host registry's
   `generator:` lambda reading `std/c/tracy.mt` verbatim; `bindgen_parity`
   classifies custom generators separately and exits non-zero only on a real
   differ/error.  `bindgen_parity` is a hard gate (`tools/gates.sh --only
   bindgen_parity --run`).

### Track E — LSP residue (closed at documented differences)

The LSP reached its Definition of Done: 30/30 capability keys, 6 documented
harness entries (the fifth, a module-qualified variant arm, is a self-better
extension added in session 135; the sixth, a call receiver, is session 140), the
completion class closed, `debugInfo` byte-equal, valgrind 0, hover **2.0–7.7 ms**
on `analyzer.mt` (session 140; below the host's 10–18 ms floor), edit latency
≤ 10 ms, soak at the documented meter level (session 140: 78.3 KB/cycle raw /
30.2 LS at 200 cycles) (session 71 re-measure; the per-edit leak is owned by
per-entry regions; the one-time index walk's arena-leaked ASTs are a documented
level, not a slope, and the loader's small `qname_to_str` strings remain).  Both
remaining documentation decisions are **CLOSED (session 74)** — see that
section:

- **Ref-lifetime modelling — not ported.**  The host's synthesized
  `ref[@_mt_N, T]` lifetime in a field detail (`mst@224:18`), where the self
  renders the declared `ref[T]`.  Porting
  `lib/milk_tea/core/semantic_analyzer/type_declaration.rb:516-522` would close
  that row and the `memory_stress_test` `lower` artifact, but it reproduces an
  internal-name leak; the declared `ref[T]` is the better answer.
- **Imported enum/flags member locations — kept host-identical.**  For
  `alias.Enum.member` the self resolves the member text and deliberately drops
  the location (matching the host's classifier miss).
- **Documented rows stay documented** unless their machinery is built for
  another reason (see *Deliberate differences* and `docs/lsp-design.md` §9).

### Track F — DAP (closed)

The debug map, build-on-launch, pause diagnostics/modules, the lldb-dap bridge
and the process backend are done; `dap_smoke` is row-for-row equal except the
documented self-better `lldb-real frame0 name`.  Session 71 fixed the
`configurationDone`/launch ordering deadlock: the bridge deferred
`configurationDone` whenever the start request was in flight, but lldb-dap
answers `launch` only after the target starts (which needs `configurationDone`),
so VS Code's F5 session waited out the 5 s adapter deadline and tore down with
"backend request timed out: launch".  The gate now mirrors the host's
`backend_configuration_pending?` and releases a deferred `configurationDone`
when the adapter is initialized (or the start has answered).  A real-lldb-dap
async-order probe (launch, then `configurationDone` without waiting) proves
launch success → entry stop → breakpoint stop → frame `main` → locals `x=3` →
evaluate `3`.  The protocol path is closed, and the desktop F5 click-through
passed in session 74 (see that section).  The only residue is extension
packaging: `activationEvents: ["onDebug:milk-tea"]` is ignored by VS Code
1.146, so the extension only activates once a `.mt` file is open.

### Track G — compiler throughput (CLOSED: the self is now faster than the host)

**Measured (session 72).**  `perf record` on `emit-c` of
`projects/mtc/src/mtc/main.mt` put **46.3% of all samples in one function**:
the `collect_generic_variants` scan, reached through
`c_backend.expr_result_type` -> `collect_gv_from_expr` -> `collect_gv_from_stmts`.
The cause was not the scan itself but *where it ran*:
`find_variant_decl_by_c_name` rebuilt the whole variant lookup - a recursive
walk of every declaration and expression in the program - **on every call**.
That function runs once per type registered for an equality helper, so `emit-c`
was quadratic in program size.

**Fix.**  Build the lookup once in `generate_c` into a new
`Emitter.variant_decl_by_name` map (`program.variants` plus the concrete
`Option`/`Result` instances lowering keeps outside the IR), and have
`find_variant_decl_by_c_name` / `emit_variant_equality_helpers` read it.  The
duplicate `collect_generic_variants(program)` call in `generate_c` folds into the
first one, and `emit_variant_equality_helpers` drops its now-unused `program`
parameter.

**Result.**  C output is byte-identical: diffing the two `emit-c` dumps shows
zero differences outside the intentionally removed parameter.

| Measure | Before | After | Host |
| --- | --- | --- | --- |
| `emit-c` of `main.mt` | 260.6 s | **17.1 s** (15.2x) | 54.3 s |
| full `build` (incl. `cc`) | n/a | **32.7 s** | 76.3 s |
| `tools/bootstrap.sh --fast` | ~19 min | **2.6 min** | n/a |

The self now outruns the Ruby host on both measurements (3.2x on `emit-c`,
2.3x on a full build).  Behavior is unchanged: lower 684/2/53/0, CLI 92/92,
self-tests 22/0, `test/mt` 60/0, examples 49/49, and the bootstrap fixed point
holds.

**Probed and deliberately not done.**  The post-fix profile is flat (no symbol
above 12%).  `String.as_str()` revalidates UTF-8 on every call (~7% of
`emit-c` self time via `str_is_valid_utf8`, plus part of `str_byte_at`'s 12%).
Caching validity inside `String` would save ~1-2 s of a 17 s run, but
`docs/language-design.md` requires the borrowed-text boundary to enforce UTF-8,
so the check is a documented invariant, not an oversight.  The other visible
costs (`lowering.find_func_in_source`, `find_imported_analysis`, ~2% each) are
linear scans over one module's declarations or the program's analyses - the
collections are small, and caching them would add state for no measured win.
Nothing further is worth pursuing without a fresh profile showing a hotspot.

### Track H — final verification (PASSED, session 71)

On a clean tree: `tools/bootstrap.sh` (stage2 == stage3, 22/0),
`build/stage2/mtc test test/mt -I .` (60/0), the 15 top-level examples, sdl3
34/34, the raylib sample, the vendored families, `sexpr_parity` lex/parse/lower,
`cli:parity`, both LSP harnesses + valgrind + a Neovim and a VS Code session,
`dap_smoke` on both backends, `format_parity all`, `imported-bindings --all
--check`, the lint corpus, and `~/Projects/MilkTea/SimpleGame` building and
running.  Update this file's Ledger and any changed workstream docs.

The session-71 pass: bootstrap fixed point + 22/0, `test/mt` 60/0, examples
49/49, lex 739/739, parse 735/0/4, lower 684/2/53/0 (the two documented
artifacts), cli 92/92, lint 632/3 (the three documented rows), unused-import
635/635, formatter 739/739 in all three modes, imported bindings 29/29,
bindgen 33/34 + 1 custom, LSP harness 4 documented entries + recovery 6/6 +
canonical audit 6 (the 4 documented + 2 warm artifacts) + valgrind 0 + Neovim
hover, DAP zero differing rows + the async-order F5 probe, wasm/docs smoke, and
SimpleGame built and run identically by host and self.  Every Ledger counter is
at its target; the only manual item left is a desktop VS Code F5 click-through.

## Deliberate differences (archived-host record)

These rows record where the self deliberately differed from the **archived Ruby
host** (`archive/host-ruby-0.4.26`).  They are history: the host is not a gate
and the host-differential tools are removed.  Do not reintroduce a host
dependency to "fix" one; if a row describes a real defect, fix the defect on
its own merit.  The canonical LSP table is `docs/lsp-design.md` §9; the main
ones:

- **LSP harness (6 documented entries):** the host's parser recovery; the host
  hanging on a malformed frame (the self answers `-32700` and keeps serving);
  the host's facts lag (the self answers synchronously); the host's
  directory-form module `typeDefinition` path (where the self resolves the
  imported declaration the host's `module_path_for_name` cannot reach); a
  module-qualified variant arm (`local.Local.one`), where the host returns null
  and the self answers the arm from the requesting document's loaded program
  (a self-better extension); and a call receiver (`make_sample().sum()`) —
  the host's member chain requires an identifier immediately before the dot and
  returns null, while the self resolves the method through the analyzer's
  recorded receiver type (session 140, self-better).
- **LSP audit (8 stable rows):** completion `mst@224:18` (the host leaks its
  synthesized `ref[@_mt_0, ubyte]` lifetime; the self shows the declared
  `ref[ubyte]`), completion `lb@818:17` (the host's facts give up on the
  `map_error` arm binding; the self answers the field), hover `type quat`
  `lb@1653:24` (the host's warm index adds the `Defined at` link; cold it
  answers null while the self answers the docs) and documentHighlight
  `lb@704:67` (the host's warm facts carry forward one range; byte-equal cold),
  plus the four `data_structures@250:17` rows
  (declaration/definition/hover/typeDefinition on `particles[0].y`): the host
  answers null or a same-named global from its definition index, while the self
  resolves the index receiver's element type and answers the field (session
  140, self-better — the same receiver fact behind the harness row above).  The
  canonical warm audit adds the 2 builtin-hover warm artifacts, and the host's
  first-file `documentSymbol` race appears as ±drift, not a work item.
- **DAP:** `lldb-real frame0 name` — self `add`, host `main_add` (the host's
  cache-hit map loss).
- **`lower`:** the host's leaked auto-lifetime names (`ref[@_mt_0, T]`) in
  `memory_stress_test`; the self renders the declared `ref[T]`.
- **`lower` `main.mt` and its submodules (`--sexpr` only):** the `main.mt` dump
  is ~59 MB and the compiler's own `String.as_str` UTF-8 validation legitimately
  scans more than the C backend's 50,000,000-iteration loop guard; the
  host-built stage1 aborts identically (`build/stage1/mtc lower
  projects/mtc/src/mtc/main.mt -I . --sexpr` -> rc 134 `loop iteration limit
  exceeded in str_is_valid_utf8`), while only the Ruby host (which has no
  guard) completes.  The six `main/*.mt` submodules import `main` and hit the
  same limit (`std_cli` and `bindings_cli` re-checked under stage1 and stage2 in
  session 107; standalone `std_cli` aborts at 31 s with rc 134).  Under the
  parallel `sexpr lower` sweep the six are counted as self-fail rather than
  differ.  Not a parity gap; the non-`--sexpr` formatting path completes on
  both C compilers.
- **`check` diagnostic residue (3 files, mixed):** the `check` sweep
  (`tools/diag_parity.rb check`) reaches **0 verdict / 0 position** at its
  per-file category over `std`+`examples`.  The three message files are:
  `std/cli.mt` (the self-only `redundant-cast` pair), `reflection_advanced.mt`
  (the host-only `constant-condition` documented below; the two
  `loop-single-iteration` diagnostics now carry the host's column 16 — session
  146), and `examples/memory_stress_test.mt` (the self emits a full
  `owning-release-double` warning block at `336:0`; the host prints the
  positionless bare message, which `diag_parity`'s host parser does not
  recognize).  The column/positionless rendering is the output-parity batch,
  not a deliberate host artifact; byte-level `check_parity` is **647/26 of
  673**.
- **Linter corpus residue (4 rows, all deliberate):**
  - `std/cli.mt:727,740` — `redundant-cast` on `ptr[X]<-value`.  The self's
    flow analysis narrows `value` to non-null after `if value == null: break`,
    so its recorded expression type is `ptr[X]` and the cast is genuinely
    redundant; the host's fact carries the declared `ptr[X]?`, so it misses the
    hint.  Removing the cast is type-correct under the self's refinement.
  - `std/fs.windows.mt` — self-only `prefer-let` (55 rows).  The host's
    `lint_sema_facts_for` loses its facts on this platform-pinned file (an
    import resolves through the platform guard and the loader error nils the
    snapshot), so the rule cannot see mutations and is suppressed; the self
    analyses the root and reports the immutable `var` bindings.  Reproduced at
    HEAD, so it is a pre-existing host-facts artifact, not a session-73
    regression.
  - `examples/reflection_advanced.mt:65` — host-only `constant-condition`
    (`when DEBUG_OFF:` branch assignment).  The host's analyzer does not
    bind expressions in the non-chosen inline branch, so its constant
    propagation keeps `count = 0` and reports the following `if count != 0` as
    always false; the self's name-keyed facts see the assignment and (correctly)
    do not report.  Reproducing the host would need its per-declaration binding
    ids in the linter CFG and would reintroduce the false positive.
  - `projects/mtc/src/mtc/main.mt` — the host linter times out on this file
    (`<timeout after 240s>` in the focused harness) and, in the full corpus,
    reports a positionless `prefer-or-pattern` (adjacent match arms with
    identical bodies) whose `--fix` makes no change; the self's linter does not
    match that node.  (The former self-only multibyte `redundant-cast` row
    disappeared with the deleted `--machine` lex output.)
- **`platform-api-drift` in the CLI:** the host `lint` command analyzes each
  operand from a bare `Parser.parse` (empty module name) while sibling files
  load through `ModuleLoader` (inferred names), so its module-name guard skips
  every CLI comparison; the rule only fires through the LSP.  The self compares
  the sibling paths it discovered (same stem, hence the same module by
  construction) and reports in both the CLI and the LSP — the rule's intent.
  Verified message-for-message against the host linter invoked directly, which
  loads the root through the module loader.
- **Constructor-field diagnostics anchor at the construction expression:** the
  self reports `unknown field Foo.bad` and `field Foo.value expects ...` at the
  `Foo(...)` call.  The archived host filled missing positions from its
  error-node/statement context, which yields the declaration's column.  The
  construction column identifies the offending expression and is kept by
  review (session 146); do not regress it to the declaration anchor.
- **Better-than-host behaviours to preserve:** malformed-frame `-32700` + keep
  serving, synchronous facts with no lag, faster cold start, deterministic
  binding-map iteration, member resolution through a call/index receiver
  (`read(p).method`, `particles[0].field`) where the host requires an
  identifier before the dot; a capability the host lacks is not automatically a
  defect to remove.
- **`format --check` on non-ASCII canonical source:** the host's canonical
  printer returns an ASCII-8BIT string, so its `source != formatted` comparison
  reports `needs formatting` for any file with non-ASCII bytes even when the
  formatted bytes are identical (and `--write` would rewrite it).  The self
  compares bytes and reports `already formatted`.  This is a host encoding
  artifact; do not reproduce it.
- **`test --jobs N`:** validated and accepted, but the self still runs files
  sequentially.  The host's fork-per-file mode only changes wall time: its
  per-file results and order are identical, and it additionally folds each
  child's stderr into its stdout (a buffering artifact).  The sequential run
  keeps the streams correct; this is a throughput-only difference, not a
  behavior gap.
- **`mtc test` runner binary directory:** the host builds each synthesized
  runner binary in `Dir.tmpdir`; the self keeps it beside the runner source
  (the host's `.mt` path is the same).  The location is visible only in a spawn
  failure (for example a `--mem` cap the loader cannot satisfy), and
  `cli_parity` normalizes the whole `__mt_test_runner_<pid>` path.  Moving the
  binary to `/tmp` would break the self-host runtime's
  `compiler_root_candidates`, which walks up from the running executable to the
  enclosing `std/`; `projects/mtc/test/module_roots_test.mt` pins that
  property.
- **`-I` after `--`:** the host's `extract_include_paths!` scans the whole argv,
  so `run app -- -I x` swallows `-I x` from the program arguments; the self
  stops its include pass at `--` and forwards them untouched (the intended
  behavior).  `cli_parity` has no case for this by design.
- **Bundle archive bytes:** `--archive`'s `.tar.gz` has the host's entry
  layout/order and extracts identically, but the bytes are not fixed (the
  host's TarWriter stamps entries with the current time).  The MTAP asset
  pack, which carries the assets, is byte-identical.
- **Build cache namespaces:** both compilers honor the shared
  `<data_root>/tmp/mtc-cache` root, but the self's entry layout
  (`<hash>/{key,binary}`) and key material differ from the host's
  (`programs|binaries/<2>/<sha>`), so cached artifacts are not shared across
  implementations.  Each compiler's cache still works independently.
- **Platform set:** the self's resolver targets `linux`, `windows` and `wasm`;
  the host's option parser also knows `darwin`, which the self does not target
  anywhere (no resolver variant, platform-pinned suffix, or build flags).  An
  invalid `--platform` value is still rejected on stderr as the host does.
- **Self-only `bindgen --options-json PATH`:** the host CLI cannot express the
  raw-binding option table (defines, tracked headers, prefixes, overrides,
  module imports); `tools/bindgen_parity.rb` extracts it and drives the self
  CLI.  The host reproduces the checked-in modules through its Ruby API/Rake
  tasks instead.  The self keeps the flag as its verification entry point.
- **Bindgen `tracy` (custom host generator):** the registry's `tracy` entry
  registers a `generator:` lambda that returns the hand-written
  `std/c/tracy.mt` verbatim, so there is no generated reference to match.
  `tools/bindgen_parity.rb` reports it as `custom` and requires 0 differ/0
  error; `steamworks` is a *generic* binding (helper header + tracked path) and
  now matches byte-for-byte.
- **Self-only `imported-bindings <name>|--all [--check]` command:** the host
  `COMMANDS` table has no such entry.  It is the self-host's binding-generation
  verification entry point (Track D) and stays; do not add it to the host
  command table.
- **`build --kind static|shared`:** the host's own path raises
  `NoMethodError: generate_header`, and a valid executable source reaches
  `NoMethodError: compile_to_object` on a package `--kind static` build, so
  there is no reference output.  The self archives a clean `ar rcs` (or links
  `-shared -fPIC`) and gives `public` top-level functions external linkage; no
  C header is generated (the host's generator is missing).  Executable C output
  is unchanged.

## Ledger

**Historical ledger (session 168-era snapshot).**  These are the last numbers
recorded by the retired parity program; do not treat them as current.  The live
0.26.4 numbers are in *0.26.4 final-review status* above and in the current
gate output.  The live parity rows were retired with the host (session 143);
the archived tag holds their historical record.

| Gate | Live | Measured | Command |
| --- | --- | --- | --- |
| host tree | **removed**; `lib/`, Ruby `test/**`, gemspec, Rakefile, Gemfile and `bin/mtc` are gone; archived tag `archive/host-ruby-0.4.26` | session 143 | `git show archive/host-ruby-0.4.26:path` |
| bootstrap fixed point | holds (`stage2.c == stage3.c`); **22 files / 0 failed**; `build/stage2/mtc test test/mt` **86 / 0**; a `ruby` shim that exits 127 is never invoked | session 168 (from the 0.6.3 seed) | `tools/bootstrap.sh` |
| bootstrap seed | `vendor/bootstrap/linux-x86_64/mtc`, release stage2 0.6.3, 6,092,912 B, sha256 `a9ddc2bc…`; the only stage0 | session 168 | `tools/bootstrap.sh --print-stage0` |
| fresh-clone gate | a `git clone` + `third_party/` (no `build/`, `tmp/`, `lib/`): a `ruby` shim that exits 127 is never invoked; fixed point + 22/0; `test/mt` 85/0; goldens 227 / 504 / 672 / 774×3 | session 143 | `git clone`, symlink/copy `third_party/`, `tools/bootstrap.sh` |
| `test/mt` | **86 files / 0 failed** (62 in-language + 24 compile-fail diagnostics fixtures); peak RSS **100 MiB** | session 165 (replayed; peak measured session 151) | `build/stage2/mtc test test/mt -I .` |
| output diagnostics | caret `^` + `~` per `length`; five linter anchors (duplicate condition, `else`, loop, null-check condition span, unreachable expression fallback) pinned by in-language spans | session 146 | `tmp/mtc-dev test projects/mtc -I . --timeout 120`; `ruby tools/refactor_guard.rb --check --strict --ratchet` |
| examples | **78/78 build** under the self-only `emit-c` gate (16 top-level including `box2d_api_smoke`, 28 `examples/box2d`, 34 sdl3) | session 158 | `tools/gates.sh --areas examples --run` |
| box2d smoke | headless `box2d smoke: 3.2.0 ok`; builds/links `libbox2d.a` and exercises world/joint/chain/contact/query/cast APIs | session 158 | `tools/gates.sh --areas examples --only box2d_smoke --run` |
| recorded CLI oracle | **227/227 cases**, host-free, 0.6.3 banner | session 168 (re-recorded version rows) | `ruby tools/cli_parity.rb --expect tools/golden/cli.json -q` |
| recorded diagnostics oracle | **505 of 505 files compared / 0 differ**; re-recorded for the formatted tree and the type-use lint fix | session 165 (re-recorded) | `ruby tools/diag_parity.rb check std examples --expect tools/golden/diag.json -q` |
| recorded lint oracle | **675 of 675 files compared / 0 differ**; 43/43 rules, 13/13 fixers; `unused-import` type-position credit included | session 165 (re-recorded) | `ruby tools/lint_parity.rb --expect tools/golden/lint.json -q` |
| recorded formatter oracle | **777 of 777 files × 3 modes compared / 0 differ**; re-recorded for the tidy comment/heredoc/idempotence behavior | session 165 (re-recorded) | `ruby tools/format_parity.rb all -j 2 --expect tools/golden/format.json -q` |
| wasm preview | self=ok: entry/JS/WASM/HEAD/404/405, COOP/COEP, SIGTERM rc 0 | session 155 re-ran (tool self-only) | `ruby tools/wasm_smoke.rb --self build/stage2/mtc` |
| docs server | self=ok: reference/stdlib/source/highlight/search/assets/404, SIGINT rc 0 | session 155 re-ran (tool self-only) | `ruby tools/docs_smoke.rb --self build/stage2/mtc` |
| LSP instruments | valgrind **0 errors**; edit latency **4.9 ms median**; hover **2.0–7.7 ms median** by probe class; soak **74.9 KB/cycle raw / 7.9 LS** at 200 cycles (session 148, the last full instrument run; no positive slope); `debugInfo` byte-equal.  Session 154 evicts the per-document caches on close and releases map keys; open/close RSS growth is allocator high-water, not retention | sessions 135/140/145/148 (self-only); cache release session 154 | `tools/gates.sh --areas lsp --only valgrind_lsp,soak --run`; `ruby tools/lsp_parity.rb record --server self --out tmp/lsp-self.json` |
| LSP spec conformance | **phases 0–5 + completion + aliased hover: 38 cases, 38 pass / 0 fail**; gate green; all protocol, workspace, pull-diagnostic, formatting-range, refresh, progress/partial, non-text receiver completion and aliased enum-member hover cases green; coverage 43/54 requests, 30 capability keys; plan in `docs/lsp-enhancement-plan.md` | session 158 (replayed) | `ruby tools/lsp_conformance.rb --bin build/stage2/mtc` |
| DAP | self-only smoke: every probe answers; real lldb-dap reaches the `add` breakpoint and terminates; async launch-order probe green | session 155 re-ran | `ruby tools/dap_smoke.rb`; `ruby tools/dap_async_probe.rb` |
| imported bindings | **29 verified / 0 changed of 29** (native check; the host parity report is retired); **Box2D 3.2.0** (`178495ba…`, tag `v3.2.0`), raw module reproducible at 31/33 with only the known curl/sqlite3 header diffs | session 158 re-ran | `build/stage2/mtc imported-bindings --all --check`; `tools/rebind_binding.rb --all --check` |
| throughput | release profile: `emit-c main.mt` **4.6 s**, full `build projects/mtc` **20.0 s**; debug profile: **11.5 s / 25.9 s**; `bootstrap --fast` ~2.6 min (session 155; the session-72 row read 17.1 s / 32.7 s, and the archived host measured 54.3 s / 76.3 s) | session 155 | `time build/stage2/mtc emit-c projects/mtc/src/mtc/main.mt -I .` |
| analyzer memory | `check main.mt` **413 MiB / 4.9 s**; `lower main.mt` **756 MiB**; `emit-c` **860 MiB**; `build projects/mtc` **903 MiB**; `build --keep-c` **972 MiB** (two emissions); fan-out capped at 4.  `lower` was 885,460 KiB before session 151 replaced the IR formatter's per-line scratch with direct appends, and 817,668 KiB before session 152's `reserve_exact`; session 153 released the emitter's per-generation tables and scratch (A/B on the same tree: `emit-c` 890,484 → 881,076 KiB, `--keep-c` 1,016,072 → 994,816 KiB, byte-identical output).  Worst case overall: `emit-c` over the 8 heaviest sources **1,694 MiB** (see *RAM audit*) | session 153 | `python3 tools/peak_rss.py -- build/stage2/mtc check projects/mtc/src/mtc/main.mt -I .` |
| repeated emission | `generate_c` releases its nine `Emitter` maps, both backing-name maps and eight collected sets before returning, so a second emission does not retain them: per-call RSS growth **~94 → ~82 MiB** across 6 calls, and valgrind's definite-loss growth **~60 MB/call**.  The second pass rebuilds every table (pinned by `test_repeated_generation_is_identical`) | session 153 | `./tmp/cg_n 6` (probe: `lower` once, `generate_c` N times); `valgrind --leak-check=full ./tmp/cg_n 4` |
| multi-file memory | the per-file region is gated on **file count**: used only while ≥2 files follow the one compiling (`should_scope_file`), so the last two files of a run are unregioned.  `check M + a 60-byte file` **422 MiB** (was 936 always-regioned), 40 small files **372 MiB** (1,333 never-regioned), `check projects/mtc` (191 files) **943 MiB** (991 MiB on the pre-session-152 compiler), `lower`/`emit-c` 8 heaviest **1,456 / 1,694 MiB** (2-3% above always-regioning).  Session 150's always-on row (`check` 191 files 1,019 MiB, 32 files 231 MiB, 16 linted 256 MiB, 8 lowered 346 MiB) used small files and understated the heavy case; see *RAM audit* and *Region gate* | session 152 | `python3 tools/peak_rss.py -- build/stage2/mtc check <files...> -I .` |
| struct sizes | `Type` **24 B**, `ir.Expr` **72**, `ir.Stmt` **96**, `ir.Function` **96**, `ir.Param` **64**, `ir.Field` **40** (was 72 / 168 / 144 / 144 / 112 / 88 at session start) | session 150 | probe: `size_of` in a scratch program importing `mtc.ir` + `mtc.semantic.types` |
| release archive | ~3.5 MiB deterministic `mtc-0.6.3-linux-x86_64.tar.gz` (3,699,419 B, `40481c09…`), checksummed; includes `install.sh` and `config/`; clean-path smoke and clean-container (Ubuntu 24.04) smoke green; two packagings identical | session 168 | `tools/release.sh`; `tools/release_smoke.sh`; `tools/release_container_smoke.sh` |
| installer | `install.sh` in the archive: versioned prefix, `current` symlink, `BIN_DIR/mtc`; `--prefix`/`--bin-dir`/`--force`/`--dry-run`/`--uninstall`; verifies both compiler copies; refuses a symlink prefix; no shell-config edits; the release smoke installs to a temp prefix and uses the installed binary | session 155 | `tools/install.sh --help`; `tools/release_smoke.sh` |
| release runtime | glibc **≥ 2.38**, zlib, OpenSSL 3; libuv static; the seed has the same requirements | session 168 | `ldd dist/mtc-0.6.3-linux-x86_64/bin/mtc`; `tools/release_container_smoke.sh` |
| CI | `.github/workflows/ci.yml`: vendored fetch, bootstrap, `test/mt`, four oracles, LSP conformance, examples (now the 28 box2d ports + `box2d_smoke`), bindings, docs smoke, deterministic release, container smoke | session 158 (examples gate extended; the YAML is unchanged; the PR re-run is the merge gate) | `cat .github/workflows/ci.yml` |
| refactor guard | **0 layering / 0 alias / 0 naming / 0 vocabulary violations** (119 edges, 170 files / 178,497 lines / 145,942 code lines); 29 unused / 7 test-only exports; 8,272 duplicated lines / 1,253 clusters; 36 functions ≥ 200 lines; 13 files ≥ 2,000 code lines; 0 markers; tests 22/86; `--check --strict --ratchet` ok | session 167 (baseline refreshed after the reviewed tidy formatting, comment attachment and legacy blank-line cleanup; wrap-driven growth is layout) | `ruby tools/refactor_guard.rb --check --strict --ratchet`; `ruby tools/test/refactor_guard_test.rb`; `tools/gates.sh --areas refactor --run` |
| extension activation | `bindings/vscode/package.json` activates on `onLanguage:milk-tea` and `onDebug:milk-tea`; `dist/` and `.vsix` are local artifacts | session 147 | `git show HEAD:bindings/vscode/package.json` |

## Porting notes

Gotchas that cost rebuild cycles; apply them before writing code.

- `Analysis.resolved_expr_types` / `resolved_call_kinds` / `const_values` are
  keyed by **expression pointer** (`reinterpret[ptr_uint](ep)`); `Type`-valued
  maps (`types`, `type_alias_types`, `static_member_types`) are name-keyed.  A
  caller that re-parses must lint/analyze the *analysis' own AST* or rebuild the
  analysis from its parse (the fix engine does the latter per pass).
- `analysis.types` maps names (aliases resolved) → `Type`; enums/flags/variants
  are `ty_named` and also appear in `analysis.static_member_types`.
- `Map.get` returns `ptr[T]?` (nullable pointer); `Vec.get` returns
  `Option[ptr[T]]`; `read()` needs a narrowed *local*, not a struct field.
- Avoid language keywords as identifiers: `emit`, `match`, `type`, `link`,
  `include`, `event`, `final`, `inline`, `parallel`, `when`, `opaque`, `ref`,
  `own` (a function named `emit` failed to parse; a local `match` too).
- The self-host analyzer's binding ids are **name-keyed** where the host's are
  per-declaration (several gates note this; e.g. `dead-assignment`'s origin gate,
  the documentHighlight carry-forward).
- `resolve_cursor` facts must come from the loader-backed
  `analysis_for_document` / `ast_for_document`, never the standalone
  `check_source_file` (its `imported_modules` is null).  The host aborts a file
  at its first semantic error; probe one shape per file.

## Risks and notes

- **`lower` regressions:** the track is closed at 685/2/53/0 (the two documented
  artifacts).  A lowering-adjacent change can still move first differences
  deeper; re-run the sweep and keep the stopping rule (0 real differ, or a
  documented host artifact with a reproduction).
- **`deps`** is the largest single CLI subsystem (~3,000 lines); keep changes
  module-per-file and use `projects/mtc/test/packages_test.mt` as the spec.
- **emcc** may not be installed here; preserve the documented detection/error
  text and verify the wasm path where emcc is available.
- **Throughput is closed** (session 72): the self beats the host on `emit-c`
  and on a full build, so gates no longer pay a self-host penalty.  Re-profile
  before reopening Track G.
- **History:** the pre-compaction snapshot (including §0a–§0k, §1–§7 and the
  Appendix) is at `d8a199c7`; session records after that stay in this file.
  Superseded handoff snapshots were removed in session 158 and remain in git
  history (`git log -p -- docs/self-host-plan.md`).  Keep new entries causal
  and operational; add causes to the track sections, not a growing narrative.

## Provenance

This file is the single self-host planning document; it absorbed the former
`docs/foundational-blockers-plan.md`, `docs/lsp-parity-plan.md`,
`docs/self-host-stress-todo.md` and the machine-local session plans on
2026-10-03 (session 25).  It was compacted to the current operational state in
session 50 (2026-11-08) and re-compacted in session 74 (2026-11-14, session
batch logs pruned); the pre-compaction version, including §0a–§0k, §1–§7 and
the Appendix, is at commit `d8a199c7`
(`git show d8a199c7:docs/self-host-plan.md`), and earlier originals are in git
history.  `projects/stress` parity (build, output and exit status identical)
was recorded done in the pre-compaction history.

## Session 164 — the vendored-source gap behind every release

`mtc build` on a program importing a vendored binding (raylib, box2d, sdl3, …)
failed after **every** release with

```
error: vendored raylib source not found: the raylib binding needs
third_party/raylib-upstream to build libraylib
```

**Cause.**  `build` only ever *built* vendored archives; it never fetched the
sources.  Only `toolchain doctor` / `toolchain bootstrap` did, and the release
archive deliberately ships no `third_party/` (1.7 GB of upstream trees that are
not reproducible).  So each fresh install was missing them by construction.  The
0.5.1/0.5.2 installs appeared to work only because a manual `third_party`
symlink had been created in them by hand; a new version directory never has one.

**Fix.**  `build` calls `ensure_source` for each vendored binding the program
uses before preparing its archive, cloning only that tree, into the compiler's
data root.  A warm checkout costs one stat.  A failed clone now reports the
destination, the git error and the manual fallback instead of a bare "not
found".

Two defects in the first attempt, both caught before release:

- It fetched into the **last module root**, which for a package is the program's
  own `src/` — a raylib build dumped 510 MB into the user's project.  The target
  is now `data_root_dir(compiler_root())`, the same root `toolchain bootstrap`
  populates, and that root joins the search list so later steps find the tree.
- `vendored_roots` pushed a `str` view into a `String` released by `defer`,
  aborting the build with `string.as_str text must be valid UTF-8`.  The owner
  is threaded through explicitly.

**Structural.**  The pinned-source table, the `upstream_versions.yml` overrides,
the clone/verify machinery and the root discovery moved from `toolchain_cli`
into a new `mtc.upstream_sources` (rank 7), because `build` (8) cannot import
the CLI entry point (10).  The guard rejected the upward import immediately,
which is the right answer: the fetch primitive is not CLI logic.
`toolchain_cli` keeps the dispatch, `doctor` and the vendored-tool build.

**Verified** in an isolated tree (own `HOME`, no cache, archive install with no
`third_party`): a raylib program builds end to end, the sources fetch into
`<install>/third_party/raylib-upstream`, and the project directory holds only
`build/`, `package.toml` and `src/`.  A dead-proxy fetch prints the new message.
Fixed point holds from the refreshed seed (`af7c11c4…`); `test/mt` 86/0; dev
suite 22/0; CLI 227/227; diagnostics 503/0 differ; lint 644/0 differ; formatter
744 × 3 / 0 differ; guard ok (**119** edges, 0 violations).

**Released as 0.6.2** (patch; archive `02a6594c…`).  0.6.0 and 0.6.1 carry the
defect, though 0.6.1 at least fixed the async loop guard.

## Session 165 — formatter audit, tidy adoption, and linter type-use fix

Audited `mtc format` and `mtc lint` on the self-host and adopted `--tidy` for
`projects/mtc`.

**Formatter fixes** (each with an in-language regression):

- **Declaration comment blocks stay attached.** Tidy inserted a blank between
  `##` docs and the declaration and collapsed a leading `#`/`##` block to one
  blank before the function. It now follows PEP 8 / Black / ruff format: two
  blank lines before a commented function or type declaration, one before a
  commented `const`/`var`/directive, and no blank between the block and its
  declaration. This also fixed the three files that were not idempotent.
- **Heredocs are data.** The blank-line and wrap passes now copy multi-line
  string/heredoc tokens verbatim (content and terminator), and the wrap budget
  is `source lines * 4 + 100` instead of a fixed 100. The 831 heredocs in
  `projects/mtc/test` are byte-identical after the format, and a second
  `--check` is clean over all 192 files.
- **Continuation newlines survive.** Tidy's CST reconstruct keeps source gaps
  the trivia list omits (a newline after a binary operator). Without this, the
  wrap pass's own output was re-joined by the next pass.
- **Parser ASTs are region-scoped.** Canonical formatting, wrap validation and
  the final wrap re-parse run in a heap region. `format` on `lowering.mt` fell
  from **2,012 MiB to 82 MiB**; two copies 3,998 → 86 MiB; ten `main.mt` copies
  606 → 25 MiB; valgrind on a format run reports **0 errors / no leaks**.

**Linter fix.** `unused-import` now credits type positions: local annotations,
parameters/returns, fields, aliases, interface methods, specialization type
arguments, proc signatures and `emit` declarations. This removes the false
`pstate` warning in `formatter/tidy.mt` and 24 type-only false positives across
the tree. The remaining lint output on the formatted tree is 6,543 warnings in
174 files, dominated by true style/ownership hints (`prefer-let` 1,667,
`owning-release-leak` 1,267, `trailing-list-comma` 801, `line-too-long` 468,
`redundant-cast` 444, `redundant-unsafe` 422); source-only rule counts are
unchanged by formatting except `line-too-long` (3,283 → 261). Full lint remains
a hint surface, not a cleanliness gate.

**Adoption and verification.** 192 files formatted (155 src + 16 test changed;
37 changed in the final comment-spacing pass); formatter oracle re-recorded at
**777 × 3 modes**, lint at **675 files**, diagnostics at **505**; CLI replay
unchanged at **227/227**. Fixed point holds from the 0.6.2 seed
(`stage2.c == stage3.c`), self suite **22/0**, `build/stage2/mtc test test/mt`
**86/0**, and `refactor_guard --check --strict --ratchet` is green after the
reviewed baseline refresh (170 files / 178,958 lines / 145,934 code lines;
8,272 duplicated lines; 36 functions ≥ 200 raw lines). The baseline growth is
layout-only: tidy wrapping enlarged raw line/function spans.

## Session 166 — attach descriptive comments to declarations

Manual audit of `projects/mtc/src`: 284 comment → blank → function groups, of
which 195 are section banners and stay separated. Of the 94 detached prose
blocks plus four paragraph-split groups, **86 comments that describe the
following function were attached** (90 blank lines removed; tidy then re-added
the 81 required two-blank separators before the blocks). Eight were left
detached deliberately: stale host-comment fragments before
`macro_line_marker_path`, `jget_inner`, `uppercase_macro_name`,
`primitive_c_type`, `bare_opaque_name`, and `collect_builtin_types`; the
indented note at the end of `register_import_from_disk`; and the
scope-management section note above the `scope_create` wrapper group.
`comptime.mt`'s stale "A compile-time constant value…" line was removed and its
real three-line doc attached.

All 170 source files remain idempotent. Verified: fixed point, self suite
**22/0**, `test/mt` **86/0**, guard strict ratchet green, oracles re-recorded
(777 × 3 / 675 / 505), CLI **227/227**. Total lines 178,958 → 178,948; code
lines, duplication and function-size metrics are unchanged.

## Session 167 — legacy blank-line cleanup

The old formatter left a blank line immediately after every block opener and
before `else` branches; `c_backend.mt` had a dense region with a blank between
most statements.  Tidy now removes the blank after any block opener and before
`else`/`else if`.

Applied to the tree: **175 opener blanks** (172 `c_backend`, 2 `lowering`, 1
`linter/rules_trailing_comma`), **5 pre-`else` blanks** (3 `dap/handlers`, 2
`lsp/server`), and **282 code-to-code blanks** in `c_backend`'s dense region.
Blanks adjacent to comments are preserved; `c_backend`'s same-indent blanks
drop **155 → 17**.  Two orphaned `lowering.mt` docs moved to `lower()` and
`specialization_key()`.  The only non-whitespace source changes are the tidy
rule/test and those doc moves; compiler semantics are unchanged.

Verified: 170/170 source files idempotent, fixed point (`stage2.c == stage3.c`),
self suite **22/0**, stage2 `test/mt` **86/0**, guard strict ratchet green,
oracles re-recorded (format **777 × 3**, lint **675**, diagnostics **505**),
CLI **227/227**.  Lines 178,948 → 178,497; code lines 145,934 → 145,942 (the
formatter rule and moved docs); duplication, dead exports and long-function
counts are unchanged.

## Session 168 — release 0.6.3

Patch release for the formatter/linter fixes and self-host cleanup of sessions
165–167.  `cli_help.VERSION` and the help banner are **0.6.3**; the CLI golden
was re-recorded with its nine version-only rows (structurally identical after
normalizing `0.6.2` → `0.6.3`).

`tools/release.sh --version 0.6.3 --refresh-seed` produced
`dist/mtc-0.6.3-linux-x86_64.tar.gz` (**3,699,419 B**, sha256 `40481c09…`) and
refreshed `vendor/bootstrap/linux-x86_64/mtc` (**6,092,912 B**, sha256
`a9ddc2bc…`).  Clean-path and Ubuntu 24.04 container smokes pass.  The refreshed
seed reaches the fixed point, self suite **22/0**, stage2 `test/mt` **86/0**.
Installed locally: `mtc 0.6.3`, `~/.local/opt/mtc/current` → `0.6.3`.  The
release commit is the CI gate (bootstrap, tests, four oracles, LSP, examples,
bindings, deterministic release, container smoke).

## Session 169 — runtime hardening: parallel arms, async frames, str budget

First item of the semantic/runtime hardening program (the archived working plan
is `~/.commandcode/plans/archive/mtc-semantic-runtime-hardening.md`; the
authoritative record stays here).

`parallel:` blocks are now capped at **64 statements**, matching the fixed
64-entry worker-handle array.  `parser/ast.mt` owns
`MAX_PARALLEL_ARMS`/`MAX_PARALLEL_ARMS_MESSAGE`; the analyzer reports the cap,
the lowering rejects a bypass, and the emitted `mt_spawn_all` carries a
defensive `count > 64` fatal.  This closes the silent arm drop (`nworkers < 63`
previously stopped after arm 63 while the post-join write-back still read every
capture).

The parallel runtime no longer trusts thread creation: `mt_spawn_all` and
`mt_parallel_for` check `uv_thread_create` and run the chunk inline on failure;
`mt_detach_run` checks `malloc`, records `started`, runs the work inline when
the thread cannot start, and `mt_detach_join` joins only a started thread.
Parallel-for chunk math is overflow-safe (`count / ncpu + remainder`).

The first diagnostic attempt used a dynamic `f"..."` message; the buffer was
released before the diagnostic rendered (the known `str` lifetime hazard), so
the message is a static constant.  This is a concrete input to the planned
`str`-lifetime work.

Docs: `README.md` §8/§16, `docs/language-manual.md` §4.3b,
`docs/language-design.md` §Concurrency.  Test:
`test/mt/diagnostics/parallel_arms.mt` (65 arms, compile-fail).

### `str` concatenation: no silent wraparound

`mt_str_concat` no longer resets its offset when the next concatenation would
not fit.  The per-thread budget is **256 KiB**; exhausting it is a `fatal`
with an actionable message (`use std.string.String for repeated building`).
The size arithmetic is overflow-safe (`b.len > BUF` / `offset > BUF - total`).
`test/mt/string_test.mt` pins the over-budget abort with `@[expect_fatal]`.
README/manual/design now state the budget and the abort behavior.

### Async frame release: caller-owned receiver and reentrancy

`mt_async_alloc` is now a plain checked `calloc` and `mt_async_free` a plain
`free`; the magic/refcount header and the never-called `mt_async_retain` are
gone.  The frame no longer frees pointer-lowered params: an editable receiver's
`this` is stored verbatim and is caller-owned.

Removing the magic guard exposed a real reentrant double free in the network
stress test: releasing a frame's await field resumed the same task and
re-entered its release function before the outer free.  The synthesized frame
now carries a `released` flag, set before any field cleanup; nested release
calls return immediately.  Fixed-pointed by valgrind: `async_stress_test`
**31/31** with **0 errors**.  New `test/mt/async_receiver_test.mt` exercises an
editable async receiver; it passes under `--sanitize`.

### Heap regions: thread-local state and scoped cross-region checks

`std/c/heap_support.h` (wrapped by `std/c/heap.mt`) now owns the per-thread
active-region and live-region head (`_Thread_local`; pthread / Windows thread
id, 0 on wasm).  `Region` records its owner thread; `begin_region` rejects a
region created on another thread, and `end_region`/alloc/release/resize check
the owner.  `begin_region`/`end_region` scope the region's registration in the
thread-local live list, so a region copied into a `ModuleCacheEntry` after
`end_region` never carries stale list pointers.  The first attempt registered
at release time, which broke the module-cache tests; scoped registration fixed
it.

`release_bytes` on a pointer owned by any live region is a no-op (the region
frees it in bulk); `resize_bytes` on a live region that is not active is a
diagnosed error; `release_all` inside a live begin/end scope is a diagnosed
error.  `heap_region_test.mt` adds thread-local worker regions, cross-region
release no-op, cross-region resize fatal, cross-thread begin fatal, and active
release_all fatal.  `module_loader_test.mt` (including the module-cache
lifetime cases) passes.

Verified: bootstrap fixed point; stage2 self suite **22/0** and `test/mt`
**88/0**; `check projects/mtc`; LSP **38/38**; examples **311/311**; box2d and
async smokes; CLI **227/227**; diagnostics **504 / 1 changed / 1 unrecorded /
0 differ**; lint **667 / 8 changed / 1 unrecorded / 0 differ**.

### Atomic `compare_exchange`

`atomic[T].compare_exchange(expected: ref[T], desired: T) -> bool` is now
type-checked and lowered to
`__atomic_compare_exchange_n(&receiver, expected, desired, false, 5, 5)` with
sequential consistency.  On failure the builtin writes the observed value back
through `expected`.  The README limitation that claimed the checker accepted it
while the lowering did not has been replaced with the real API.

Tests: `projects/mtc/test/lowering_test.mt` asserts the builtin call, and
`test/mt/atomic_test.mt` covers success, failure, and the expected-value
write-back.  Verified with stage2: self **22/0**, `test/mt` **89/0**, bootstrap
fixed point, examples **311/311**, box2d/async smokes, CLI **227/227**,
diagnostics **504 / 0 differ**, lint **667 / 0 differ**.

### Attribute reflection and opt-in raw serialization

`has_attribute` now resolves at compile time for type, `field_of`, and
`callable_of` targets.  The former lowering fallback returned `true`
unconditionally; the resolver now reads the recorded attribute applications in
const initializers (`try_const_call_ir`), `when`
(`try_evaluate_const_expr`), and `static_assert` (`try_const_eval_bool`).
Applications match on the bare name, so `@[alias.serializable]` matches
`serializable`.

`std.serialize` adds `public attribute[struct] serializable()` and a
`require_serializable[T]()` guard called by `pack`/`unpack` and the
`bin.Writer`/`bin.Reader` extensions.  An unmarked type emits a C
`_Static_assert(0, "serialize.pack requires @[serializable] on T")` in its
specialized function, so a pointer-containing type cannot be raw-memcpy'd by
accident.  `examples/reflection_advanced.mt` annotates its POD structs
(`@[ser.serializable]`), and the negative case was verified by building a
temporary unmarked `str`-bearing struct: the C compiler fails with that
message.

Tests: `test/mt/attribute_test.mt` pins true/false `has_attribute` constants;
`test/mt/serialize_test.mt` covers POD round-trip and short-input failure; the
lowering test asserts the guard message in the specialized IR.  Verified:
bootstrap fixed point; stage2 self **22/0** and `test/mt` **91/0**; examples
**311/311**; box2d/async smokes; CLI **227/227**; diagnostics **502 / 3
changed / 1 unrecorded / 0 differ**; lint **663 / 12 changed / 1 unrecorded /
0 differ**.

### Pool free-list, asset-pack index, and helper size guards

`std.mem.pool.Pool` now carries an intrusive free-list (`free_head` +
`next_free[]`); `alloc_bytes` pops a slot index and `release_bytes` maps the
pointer back to its index, so both are O(1) instead of O(slot_count) scans.
The occupancy array remains the double-free/invalid-slot guard, and `release`
frees the free-list storage too.

`std.asset_pack.Reader` loads and validates the whole entry index once in
`open`: paths are copied into owned `String` values before their read buffer is
released, data ranges are checked against the file size, each entry must be raw
with `stored_size == unpacked_size`, and the index must be consumed exactly.
`read_bytes` scans the in-memory index instead of seeking and re-reading the
index on every lookup. `open` rejects a file shorter than the header, an index
larger than the file, an impossible entry count, and out-of-range entries.
`test/mt/asset_pack_test.mt` round-trips a written pack, checks a missing
entry, and rejects a truncated header.

The emitted helpers now guard size math: `mt_format_str_make` and
`mt_foreign_str_to_cstr_temp` check `len + 1`, and
`mt_entry_argv_to_span_str` checks `len * sizeof(mt_str)`. The C backend test
pins the format-string guard.

Verified: bootstrap fixed point; stage2 self **22/0** and `test/mt` **92/0**;
examples **311/311**; box2d/async smokes; CLI **227/227**; diagnostics **500 /
5 changed / 1 unrecorded / 0 differ**; lint **661 / 14 changed / 1
unrecorded / 0 differ**.

### Lowering error channel (B1a)

`LoweringError` is live.  `LoweringContext` carries `failed`/`error`;
`fail_lowering` records the first error and `lower_expr`/`lower_stmt`
short-circuit on it, so a poison IR node never reaches the backend.
`lower_checked` returns a plain `LoweringOutcome { program, failed, error }`
rather than `Result[ir.Program, LoweringError]`: the prelude generic instance
with a module-local payload was not synthesized in this module and reached C as
a bare `std_result_Result`.  `lower()` remains the unchecked convenience used
by the in-language lowering tests.

The `lower`, `emit-c`, `build`, `run`, and `test` drivers now report
`error[lowering/error]: ... -- path` and exit 1.  The compile-fail harness
lowers a sema-clean fixture and collects the lowering error, so the new
`test/mt/diagnostics/lowering_detach_capture.mt` covers a sema-clean,
lowering-only failure.  Converted sites: parallel/detach `ref` captures, detach
captured variables, the parallel-block write conflict, non-range
`parallel for`, and the parser's total step limit (now a diagnostic plus a
forced token advance instead of an abort).  The error path records the module
path; line/column stay 0 until statement tracking lands.  The remaining
user-reachable `fatal` sites (match patterns, construction shapes, dyn/event/
str_buffer methods) and `check --lower` are the next B1 step; internal
invariant `fatal` sites remain ICEs.

Verified: bootstrap fixed point; stage2 self **22/0** and `test/mt` **93/0**;
examples **311/311**; box2d/async smokes; CLI **227/227**; diagnostics **500 /
5 changed / 1 unrecorded / 0 differ**; lint **656 / 19 changed / 1 unrecorded
/ 0 differ**.

### Compound assignment type checking (B2)

`check_assignment_stmt` now checks every non-`=` operator.  `str +=` is rejected
with a static message (use `std.string.String`); other compounds derive the
binary result through the extracted `infer_binary_operands` (no double
inference of the target/value) and report an unsupported concrete shape.
Permissive generic/unresolved value types (`ty_error`, `ty_var`, `Task[T]`)
stay accepted, so `total += aio.wait(async_child())` in the baseline example
is not a false positive.

The check exposed a missing SIMD result matrix: `%`, bitwise `& | ^`, shifts
`<< >>`, and their scalar variants now return the SIMD type for integer lanes.
Tests: `test/mt/compound_assignment_test.mt` covers integer `+= *= <<= -=`;
`compound_assignment_str.mt` and `compound_assignment_struct.mt` pin the two
diagnostics.  `check std examples` reports **0 sema errors**.

Verified: bootstrap fixed point; stage2 self **22/0** and `test/mt` **96/0**;
examples **311/311**; box2d/async smokes; CLI **227/227**; diagnostics **500 /
5 changed / 1 unrecorded / 0 differ**; lint **656 / 19 changed / 1 unrecorded
/ 0 differ**.

### Binary cache before lowering (C1a)

`build` and `run` now create the output directory and compute the binary-cache
key / probe the cache **before** `lower_checked`.  A cache hit skips the entire
middle-end (and codegen); the entrypoint check still runs on a miss.  A hit
implies the previous build of the identical source/options passed that check.
A second `mtc build` of an unchanged trivial program reports `[cached]` and
drops from 61 ms to 31 ms in the local smoke.

`mtc cache status` now counts the real flat layout
(`<root>/<hash>/{key,binary,debug-map.json}`); it previously looked for the
retired `programs/<2>/<key>` and `binaries/<2>/<key>` trees and always reported
zero.  The CLI golden normalizes the counts, so the 227-case oracle is
unchanged.

Verified: bootstrap fixed point; stage2 self **22/0** and `test/mt` **96/0**;
CLI **227/227**.

### More lowering diagnostics (B1b)

Converted the next sema-clean / lowering-fatal family:

- `p.with(2)` positional field update → `lower_with_call: named arguments required`;
- positional variant arm construction → `variant arm construction requires named fields`;
- `adapt[I]()` arity → `adapt requires exactly one argument`;
- `tick.foo()` → `unknown event method`;
- `adapt[Missing](...)` → `dyn lowering: interface not found`;
- `adapt[I](ref_of(number))` → `dyn lowering: concrete type must be nominal`.

The dyn vtable path also short-circuits after a wrapper-generation failure:
`ensure_dyn_vtable` returns without emitting the constant, `lower_adapt_call`
checks `lowering_failed` before building the fat pointer, and the missing-wrapper
site is a diagnostic rather than an abort.  Six new compile-fail fixtures pin
these; `test/mt` is now **102 files / 0 failed**.

Still open in B1: the match/`str`/`span` construction sites, statement
line/column tracking, and `check --lower`.

Verified: bootstrap fixed point; stage2 self **22/0** and `test/mt` **102/0**;
examples **311/311**; box2d/async smokes; CLI **227/227**; diagnostics **500 /
5 changed / 1 unrecorded / 0 differ**; lint **655 / 20 changed / 1 unrecorded
/ 0 differ**.

### Lowering error locations (B1c)

`LoweringContext` now tracks `current_line`/`current_column`; `lower_stmt`
records the statement being lowered through `stmt_location`, and
`fail_lowering` writes that location into `LoweringError`.  The detach-capture
diagnostic now reports `file:6:9` instead of `0:0`; declaration-level or
synthesized errors still report `0:0`.  `test/mt` remains **102/0** and the
recorded oracles are unchanged.

### Match and construction diagnostics (B1d)

All `match.mt` abort sites are now lowering errors with an immediate return
(no `fatal` remains in the match module): unknown scrutinee type, unsupported
pattern, the string-match statement/expression families, non-enum match
expressions, unknown variant match targets, unsupported variant expression and
statement patterns, and the missing-wrapper paths.  The `str` and `span`
named-field construction sites in `lowering.mt` are converted too; positional
`str(...)` is sema-clean and now reports
`lowering: str construction requires named fields` (positional `span(...)` is
already a sema error).

One new fixture (`lowering_str_positional.mt`); `test/mt` is now **103/0**.
Examples **311/311**, box2d/async smokes, CLI **227/227**, diagnostics **500 /
5 changed / 1 unrecorded / 0 differ**, lint **654 / 21 changed / 1 unrecorded
/ 0 differ**.

### `check --lower` (B1e)

`mtc check --lower PATH...` runs the middle-end after a clean semantic pass
and reports user-reachable lowering errors as `error[lowering/error]` with the
same exit-code contract as a semantic error.  The flag is extracted only by
`check` (before the shared resolution flags), so `build`/`run`/`lower` do not
gain an ignored option; a literal `--` still ends flag interpretation.  Check
with no operand now reports `missing source file path`.  The check help/usage
lists the flag; the CLI oracle was re-recorded (227 cases; only the check
usage/help rows changed) and replays **227/227**.

### Strict assignability, Stage 0 (B3)

`SemanticDiagnostic` now carries `severity` and `code`, and the loader preserves
them instead of stamping every semantic diagnostic as `sema/error`.  The
analyzer's `strict_assignability` context flag is driven by `--strict-types` on
`check`, `build`, and `run`; `build`/`run` print those warnings without failing,
and `check -Werror` turns them into exit 1.

`type_compatibility.mt` now separates the explicit rule chain
(`types_explicitly_compatible_with_consts`) from the negative-only fallback via
`types_compatibility_status { compatible, used_fallback }`.  The three
assignment wrappers report a fallback as
`warning[strict-types]: strict assignability: implicit <actual> -> <expected>`
at the source expression.  `ty_error` and `ty_var` are exempt, so unresolved
generics do not flood the census.  A semantic test pins the warning, code,
message, and position for `Box[int] -> Box[str]`.

`tools/strict_types_census.rb` runs `check --strict-types` over `std`,
`examples`, and `projects/mtc/src` and counts unique warning lines by pair.  The
Stage 0 baseline is **389 unique warnings / 104 distinct pairs** (std 129,
examples 190, compiler sources 70).  The largest categories are the rules the
next stages must make explicit:

| count | pair |
|---|---|
| 64 | `int -> float` |
| 41 | `dyn[common.Sample] -> dyn` |
| 26 | `span[ubyte] -> span[T]` |
| 18 | `Task[Result[UdpDatagram, Error]] -> Task[T]` |
| 17 | `Vec[EventMessage] -> ref[Vec[EventMessage]]` |
| 14 | `String -> ref[String]` |
| 12 | `void -> fn` |
| 10 | `proc(Error) -> Error -> proc(E) -> F` |
| 10 | `uint -> ptr_uint` |

The Stage 2–4 work is therefore numeric widening, interface erasure,
`ref[T] <- T` borrowing, generic-instantiation invariance, function types, and
const-pointer conversions.  The census is an observation tool, not a gate.

### Strict assignability, Stage 1/2 (B3)

Stage 1 provenance is the structural form: a type that is, or contains, an
unresolved `ty_error` or `ty_var` is exempt from strict warnings
(`contains_error`/`contains_type_var`).  This covers operands poisoned by an
earlier diagnostic and generic bodies checked before instantiation.

The explicit rule chain now handles the coercions the compiler actually relies
on; each rule returns true only for pairs the fallback already accepted, so
compatibility and code generation are unchanged:

- numeric widening with signedness: `int -> float`, `float -> double`,
  `ubyte -> int`, `short -> int`, `uint -> ptr_uint`, `ulong -> ptr_uint`;
  same-width signed/unsigned changes (`int -> uint`) stay flagged, and
  narrowing remains fallback-only until promotion;
- shared borrows `ref[T] <- T` (lifetime-prefixed `ref` arguments use the last
  argument as the referent);
- dynamic erasure `dyn[I] -> dyn`, plus structural equality for typed `dyn`,
  function types, and tuple types.

The census after these rules is **16 unique warnings / 6 pairs** (std 9,
examples 7, compiler sources **0**):

| count | remaining pair |
|---|---|
| 8 | `void -> fn` |
| 3 | `b2SurfaceMaterial -> const_ptr[b2SurfaceMaterial]` |
| 2 | `fn -> bool` |
| 1 | `(float, float, float) -> span[float]` |
| 1 | `(int, int) -> span[int]` |
| 1 | `(int, int, int, int) -> array[int, 4]` |

Two semantic tests pin the new behavior: generic type variables produce no
warning, and `int -> float` / `Widget -> ref[Widget]` are explicit rather than
fallback-compatible.  The analyzer gate (bootstrap fixed point, 22/0, 103/0,
CLI 227/227, diagnostics/lint 0 differ, examples 311/311, valgrind LSP,
neovim) is green.

### Session 170 — Wave 0: B3 closure, conformance seed, and ratchet repair

Wave 0 of the post-audit plan landed the semantic closure and the new
verification surface:

- **Strict assignability reached zero.**  The callable-inference fixes (a
  specialized generic function in value position now has its `fn(...)` type; a
  callable member field returns its result type), explicit tuple/array/span
  literal rules, and the Box2D examples' explicit `const_ptr_of(...)` removed
  the remaining census pairs.  The census is **0 warnings / 0 pairs** over
  `std`, `examples`, and `projects/mtc/src`.
- **Match expressions now run the exhaustiveness/wildcard pass** shared with
  match statements.  Non-exhaustive enum/variant match expressions and integer
  match expressions without `_` are diagnosed; a focused positive/negative set
  is in `semantic_test.mt`.
- **Imported generic arguments are invariant** when both sides are fully
  qualified (`Vec[int]` ≠ `Vec[str]`, `Map[...]`), with bare/missing-module and
  unresolved-type escapes intact.
- **`conformance/`** now has 22 spec-cited cases and `tools/conformance.rb`
  (run/check modes, exact diagnostic counts, no record/update mode).  The seed
  covers the B3 rules plus memory, control flow, comptime, concurrency, and
  stdlib basics.
- **Gates/CI:** `strict_types` (`--fail-on-warning`) and `conformance` are hard
  gates in the analyzer/compiler areas; CI runs both; the structural gate now
  uses `--check --strict --ratchet`; the baseline is refreshed with the
  deliberate growth (146,700 code lines, 39 long functions, 8,369 duplicated
  lines, 28 unused / 7 test-only exports, tests 22/106).
- **Verified:** bootstrap fixed point; self **22/0**; `test/mt` **106/0**;
  strict **0**; conformance **22/22**; CLI **227/227**; diagnostics **498
  compared / 7 changed / 1 unrecorded / 0 differ**; lint **649 compared / 26
  changed / 1 unrecorded / 0 differ**; examples **311/311**; valgrind LSP **0
  errors**; neovim smoke.

### Session 171 — C2 multi-TU `--split`

Multi-TU C emission is now opt-in and behavior-locked:

- IR `Function`/`Constant`/`Global` carry `source_module`; assembly stamps every
  module fragment and proc renumbering preserves the owner.  Synthetic/emitted
  declarations without an owner land in the root unit.
- `generate_c_split` emits a guarded `mtc.h` (preamble, types, prototypes,
  helpers, literals, constants, global externs), a `data.c` for mutable globals
  and static assertions, and one `unit_<n>.c` per owning module.  All functions
  are external in split mode; single-file mode keeps its exact prior linkage and
  remains byte-identical.
- `build --split` writes the tree, compiles every source in one `cc` driver
  invocation, links, and writes the debug map; `--keep-c` saves the split tree.
  `emit-c --split DIR` emits the same tree for inspection.  The whole-binary
  cache is bypassed for split builds.  Static archives and wasm reject
  `--split` with a clear error for now.
- `tools/split_build.rb` compares single/split execution on four samples and
  split-builds the compiler, then runs `test projects/mtc` **22/0** and
  `test/mt` **106/0** with the split compiler.  CI runs the full gate; the
  structural baseline is refreshed for the deliberate +514 code lines and the
  new long `build_split` function.

Verified with the compiler-core gate: bootstrap fixed point; strict **0**;
conformance **22/22**; split_build **full ok**; CLI **227/227**; diagnostics
**498 / 7 changed / 1 unrecorded / 0 differ**; lint **646 / 29 changed / 1
unrecorded / 0 differ**; examples **311/311**.  The split-built compiler emits
the same C as the single-file compiler on the comparison case.


### Session 172 — C3 per-TU object cache

Split builds now compile one object per source with `cc -c` and cache the
objects:

- Each object key includes the generated source, the shared header, the C
  compiler identity, profile/sanitizer/shared/include/binding flags, and an
  object-cache format version.  The `.key` file stores the exact material and
  the object's content hash; a missing, truncated, or hash-mismatched object is
  removed and recompiled rather than linked.
- `object_lookup`/`object_materialize`/`object_store` live in
  `build_cache.mt`; object files live under `<cache>/objects/<hash>.o` with a
  `<hash>.key` sidecar.  Eviction is newest-first and bounds both count (512)
  and total bytes (512 MiB, including the key sidecars).  `cache status` reports
  the object count alongside programs/binaries.
- Split builds print `split: N object(s) reused, M compiled`; the split gate
  now includes a three-build edit-one-module case: cold `[0,3]`, warm `[3,0]`,
  leaf edit `[2,1]`, and runs the edited binary.  `--no-cache` disables object
  lookup/store while still compiling per-TU.
- The split-built compiler remains 22/0 and 106/0; the full split gate is green.
  Static archives and wasm still reject `--split`.

Verified: compiler-core gate (bootstrap fixed point; strict 0; conformance
22/22; split_build full; CLI 227/227; diagnostics/lint 0 differ; examples
311/311).  The local object cache was observed at 173 objects / 512 MiB after
the compiler build, confirming the cap includes sidecars.

### Session 173 — C4 polling watch loop

`mtc watch PATH` is now a usable dev loop:

- It polls `.mt` files under the entry's directory and every `-I` root at
  `--interval MS` (default 500), comparing mtime seconds/nanoseconds and size.
  A new, changed, or removed file triggers a rebuild; the snapshot is refreshed
  after each build, so newly imported modules enter the watch set.
- The watcher owns a loader `ModuleCache` and calls
  `check_program_with_source` in-process, so a leaf edit re-parses and
  re-analyzes only the changed module and its dependents.  It forks a build
  child for lowering, C generation, and linking; the child's IR and compiler
  buffers are released by process exit, and the watcher retains the cache.
  `--run` executes the rebuilt binary after a successful build; without `-o`
  the output defaults to `<stem>.watch` beside the entry.
- With `--split`, the child uses the C3 per-TU object cache.  The smoke's leaf
  edit reports `3 object(s) reused, 1 compiled` and a no-op save reports
  `0 compiled`; the ModuleCache counters advance for real edits and stay fixed
  for the no-op.
- `tools/watch_smoke.rb` starts a three-module project and covers the initial
  build, leaf edit, core-module edit, no-op save, and a 100-cycle soak.  It
  checks cache counters, object reuse, rebuilt values, a 4 MiB / 4 FD growth
  bound, and stale watcher/build processes after Ctrl-C.  It is a hard tier-2
  `watch_smoke` gate and a CI step.
- The first version's child `mtc build` loop is gone; the one-shot build path
  is now the same `finish_build` function called directly, while the watch path
  calls it in the forked child.  Whole-program lowering remains unchanged.
- CLI help/global usage gained `watch`; the CLI oracle has three new cases
  (watch help, missing source, help topic) and is now **230 cases**.  The
  structural baseline was refreshed for the deliberate +343 code lines:
  **171 files / 148,079 code lines; 8,459 duplicated / 1,265 clusters; 40 long
  functions / 14 large files; 28 unused + 7 test-only exports; tests 22/106**.

**Verified with the compiler-core gate:** bootstrap fixed point; dev suite
**22/0**; `test/mt` **106/0**; strict **0**; conformance **22/22**; split build
full; watch **100 rebuilds, no RSS/FD growth**; CLI **230/230**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **645 compared /
30 changed / 3 unrecorded / 0 differ**; examples **311/311**.

### Session 174 — Wave 4.1 IR verifier

The first middle-end checkpoint is a structural verifier over `ir.Program`:

- New `ir_verify.mt` checks unique linkage names across functions, constants,
  globals and types; rejects `ty_error`/`ty_var` in declaration types; requires
  non-empty source-module owners; checks unique struct/union/variant fields,
  function parameters, enum members and variant arms; enforces one `main` entry
  point returning `int`; validates switch defaults; and checks function-scoped
  label uniqueness and every `goto` target.
- `--verify-ir` is wired into `build`, `run`, `lower`, and `emit-c`.  The
  `dev_build` gate builds with the seed, then runs the fresh `tmp/mtc-dev lower
  --verify-ir` over `main.mt`; the one-shot paths call the shared verifier, and
  `run` covers its own lower/build path.
- `ir_verify_test.mt` constructs invalid IR directly (duplicate linkage,
  unresolved param/return types, duplicate fields, duplicate/missing labels,
  multiple switch defaults, bad entrypoint linkage, empty module owner) and
  asserts each is rejected; valid empty/function/label programs are accepted.
  The self-host suite is now **23 files / 0 failed**.
- CLI help and the oracle gained the new flag; the oracle is now **231 cases**
  (`lower-verify-ir` added, help rows re-recorded).  The structural guard ranks
  `ir_verify` with `ir` and the baseline was refreshed for the deliberate
  **+563 code lines** (172 files / 148,642 code lines; 8,477 duplicated /
  1,262 clusters; 40 long functions; 14 large files; 28 unused + 7 test-only
  exports; tests 23/106).

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **645 compared /
30 changed / 4 unrecorded / 0 differ**; examples **311/311**.

### Session 175 — Wave 4.2 lowering extraction

The lowering core has been split into statement and member-expression modules:

- `lowering/statements.mt` now owns the statement dispatch families:
  return, `?` propagation, locals/guards/destructuring, assignment, while,
  for, expression, when, parallel/gather/pass, if, match, break/continue,
  static assert, unsafe, block, defer, and emit (1,664 lines), and
  `lowering/member_access.mt` owns identifier/member access and member calls
  (960 lines), `lowering/expressions.mt` owns binary/identifier/
  specialization/expression dispatch plus proc expression bodies (1,039 lines), `lowering/calls.mt` owns
  identifier/plain/specialization/builtin call lowering (858 lines),
  `lowering/events.mt` owns the event runtime and synthetic event functions
  (2,181 lines), and `lowering/declarations.mt` owns function/method/extending
  declaration lowering, including specialized/monomorphized bodies (487 lines),
  `lowering/foreign.mt` owns foreign argument/call, mapping/ABI, and extern-registry lowering (1,582 lines), and
  `lowering/type_qualification.mt` owns type qualification (213 lines), and
  `lowering/type_resolution.mt` owns type-reference resolution (575 lines),
  and `lowering/declaration_resolution.mt` owns method/declaration resolution
  (620 lines); `lowering.mt` 23,008 → 14,227.  `lower_expr`, `lower_call`,
  `qualify_type`, and the resolution entry points remain through wrappers.
- Only the helper visibility needed by the moved bodies was opened
  (`HoistedValue`, return/format/guard helpers, `LocalBinding` use stays via
  `lowering.`).  `lowering.mt` imports the new module as `stmt_mod`.
- The generated C differs only by the extracted functions' source positions and
  prototypes; the bodies are the same and every behavior oracle is green.
  The structural guard's duplication count **fell** from 8,477 to 8,405 lines
  (1,262 → 1,239 clusters); code lines are +17 and long functions/file counts
  are unchanged (40 / 14).  Baseline refreshed for this reviewed extraction.
- The next 4.2 clusters are guard/for/switch statement bodies and the
  expression/declaration clusters.  The 4.2 target remains 12k lines; 4.3
  context grouping and 4.4 per-module lowering are not started.  Per-module
  lowering remains conditional on measurements.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **645 compared /
30 changed / 7 unrecorded / 0 differ**; examples **311/311**.

### Session 176 — Wave 4.3 counter grouping

- Added `LoweringCounters` with `temp`, `match_label`, `async_await`, and
  `async_tmp`; `LoweringContext.counters` replaces the four flat fields.
  All 44 context accesses in the lowering modules and the monomorphized-context
  constructor were updated mechanically.
- This is an access-only structural change; the generated C bodies and all
  behavior oracles are unchanged.
- **4.4 remains deferred:** whole-program lowering is still the path, and no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.  The watch loop already reuses `ModuleCache` for parse/analysis
  and the per-TU object cache for unchanged C units.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **645 compared /
30 changed / 7 unrecorded / 0 differ**; examples **311/311**.

### Session 177 — Wave 4.3 cache/format/hoist groups

- `LoweringCaches` replaces five flat caches: specialization bodies,
  generic struct declarations, str-buffer types, event runtimes, and dyn
  vtable guards.
- `LoweringFormatState` replaces `fmt_dest_name`, `fmt_counter`,
  `fmt_counter_visible`, and `cstr_backed_names`.
- `LoweringHoistState` replaces the hoist mode/stmts/cleanups/emitted/root/
  array-exemption fields.
- All access sites in the lowering modules were updated mechanically; no
  behavior or C-body change.  The context object is now grouped by counters,
  caches, format state, and hoist state rather than flat fields.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 7 unrecorded / 0 differ**; examples **311/311**.

### Session 178 — Wave 4.2 call extraction

- `lowering/calls.mt` now owns `lower_call`, `lower_identifier_call`,
  `lower_addr_builtin_call`, `lower_plain_identifier_call`,
  `lower_specialization_callee_call`, `lower_specialization_call`,
  `lower_array_literal_call`, and `lower_builtin_hook_call` (789 lines moved;
  `lowering.mt` 19,696 → 18,907, calls 858).
- `lower_call` remains available through a lowering wrapper, so the expression
  and control-flow modules keep their existing call surface.  Helper
  dependencies (`BindingProjection`, call/aggregate/proc helpers) were exposed
  only where required.
- C bodies are unchanged apart from moved function order; all behavior gates
  are green.  Structural baseline refreshed at 176 files / 148,726 code
  lines; duplication and long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering is still the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck, and the watch already reuses `ModuleCache` and per-TU objects.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 8 unrecorded / 0 differ**; examples **311/311**.

### Session 179 — Wave 4.2 event extraction

- `lowering/events.mt` now owns the 46 event-runtime functions: event type
  helpers, runtime lookup/registration, slot and subscription builders, and
  the synthetic subscribe/unsubscribe/emit/wait functions (2,067 lines moved;
  `lowering.mt` 18,907 → 16,840, events 2,181).
- The few external event call sites now use `events_mod`; `LoweringContext`
  and `EventRuntimeInfo` remain owned by lowering.  `event_slot_active_expr`
  and the owner lookup are public where the remaining lowering helpers need
  them.
- C bodies are unchanged apart from moved function order; all behavior gates
  are green.  Structural baseline refreshed at 177 files / 148,747 code lines;
  duplication and long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering is still the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 9 unrecorded / 0 differ**; examples **311/311**.

### Session 180 — Wave 4.2 declaration extraction

- `lowering/declarations.mt` now owns `lower_extending_block`,
  `lower_method`, and `lower_function` (235 lines moved; `lowering.mt`
  16,840 → 16,605, declarations 265).
- The monomorphized caller uses `decl_mod`; `extending_receiver_target`,
  `extending_receiver_type`, `local_nested_type`, and `receiver_by_pointer`
  are exposed for the moved bodies.  C bodies are unchanged apart from moved
  function order.
- Structural baseline refreshed at 178 files / 148,766 code lines;
  duplication and long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 10 unrecorded / 0 differ**; examples **311/311**.

### Session 181 — Wave 4.2 specialized declaration extraction

- `lowering/declarations.mt` now also owns `lower_specialized_method` and
  `lower_monomorphized_method` (216 lines moved; `lowering.mt`
  16,605 → 16,389, declarations 487).
- The remaining callers use `decl_mod`; coercion/specialization helpers were
  exposed only where required.  C bodies are unchanged apart from moved
  function order.
- Structural baseline refreshed at 178 files / 148,769 code lines;
  duplication and long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 10 unrecorded / 0 differ**; examples **311/311**.

### Session 182 — Wave 4.2 proc-expression extraction

- `lowering/expressions.mt` now also owns `lower_proc_expression_typed` and
  `lower_proc_expression_typed_named` (243 lines moved; `lowering.mt`
  16,389 → 16,146, expressions 1,039).  `async_cps` and the remaining
  expression caller use `expr_mod`.
- Proc-building helpers were exposed only where required; the synthetic proc
  counter is now allocated through `next_proc_counter`.
- C bodies are unchanged apart from moved function order; the structural
  baseline's duplication count fell from 8,405 to 8,367 lines.  Code lines are
  +5; long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 10 unrecorded / 0 differ**; examples **311/311**.

### Session 183 — foreign extraction and atomic watch output

- `lowering/foreign.mt` now owns the foreign/external call lowering:
  boundary/projection helpers, direct and inline foreign calls, argument
  lowering, and mapping analysis (681 lines moved; `lowering.mt`
  16,146 → 15,465, foreign 731).
- The watch smoke exposed a real output race: an external runner could see
  the binary while a rebuild was writing it.  `mtc watch` now compiles to a
  sibling `.watch-tmp` path and atomically renames the successful artifact
  over the final output; `--run` and external runs see the old or new binary,
  never a partial one.
- C bodies are unchanged apart from moved function order.  Structural
  baseline refreshed at 179 files / 148,842 code lines; duplication and
  long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 11 unrecorded / 0 differ**; examples **311/311**.

### Session 184 — type qualification and atomic-ready watch

- `lowering/type_qualification.mt` now owns `qualify_type` and its imported /
  generic / opaque resolution helpers (192 lines moved; `lowering.mt`
  15,465 → 15,274, type_qualification 213).  Existing callers use the
  lowering wrapper unchanged.
- The watch's atomic output now emits `watch: ready <output>` only after the
  temp-to-final rename; the smoke waits on that marker instead of the child's
  pre-rename `built` line.  This removes the remaining test/run observation
  window while preserving atomic artifact replacement.
- C bodies are unchanged apart from moved function order.  Structural
  baseline refreshed at 180 files / 148,856 code lines; duplication and
  long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 12 unrecorded / 0 differ**; examples **311/311**.

### Session 185 — type reference resolution

- `lowering/type_resolution.mt` now owns type-reference resolution:
  imported aliases, generic/function/array-length forms, field type refs,
  named/simple type names, source-declaration checks, and generic variant
  instantiation (499 lines moved; `lowering.mt` 15,274 → 14,775,
  type_resolution 575).
- Public entry points keep lowering wrappers, so the 52 external
  `resolve_type_ref` call sites and the smaller consumers are unchanged.
- C bodies are unchanged apart from moved function order and the thin
  wrappers.  Structural baseline refreshed at 181 files / 148,886 code
  lines; duplication and long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 13 unrecorded / 0 differ**; examples **311/311**.

### Session 186 — method and declaration resolution

- `lowering/declaration_resolution.mt` now owns C-name lookup, declaring-module
  lookup, method return/import resolution, generic struct field extraction,
  canonical hook and primitive method lookup, interface return types, and
  function-return collection (548 lines moved; `lowering.mt` 14,775 → 14,227,
  declaration_resolution 620).
- `ProcCapture` was moved back to `lowering.mt` after the cut: it is a shared
  lowering type, not part of declaration resolution.
- Six public entry points keep lowering wrappers, so existing callers are
  unchanged.  C bodies differ only by moved function order and the wrappers.
  Baseline refreshed at 182 files / 148,914 code lines; duplication and
  long-function/file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 14 unrecorded / 0 differ**; examples **311/311**.

### Session 187 — foreign/extern remainder

- The remaining foreign-adjacent helpers now live with the rest of the
  cluster in `lowering/foreign.mt`: boundary projection/casts, cstring
  argument handling, alias peeling, extern/foreign registry lookup, imported
  call resolution, and `lower_extern_call` (501 lines added; `foreign.mt`
  731 → 1,232).
- `lowering.mt` drops from 14,227 to 13,779 lines; 9,229 lines are now
  extracted overall.  Four externally used registry entry points keep
  lowering wrappers; internal calls use `foreign_mod` or are local.
- C bodies differ only by moved function order and the wrappers.  Baseline
  refreshed at 182 files / 148,925 code lines; duplication and long-function/
  file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 14 unrecorded / 0 differ**; examples **311/311**.

### Session 188 — foreign mapping and ABI wrappers

- `lowering/foreign.mt` now also owns the mapping/ABI helpers:
  `simple_mapping_callee`, mapping-expression walking, inlineable-value
  checks, cstring free wrapping, and foreign consuming releases (350 lines
  added; `foreign.mt` 1,232 → 1,582).  `append_foreign_consuming_releases`
  keeps a lowering wrapper for statement lowering.
- `lowering.mt` drops from 13,779 to 13,436 lines; 9,572 lines are now
  extracted overall.  The cut uses a top-level-declaration boundary so
  adjacent structs stay with their module; an initial next-function-only
  boundary was discarded before it reached a commit.
- C bodies differ only by moved function order and the wrapper.  Baseline
  refreshed at 182 files / 148,929 code lines; duplication and long-function/
  file counts are unchanged.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 14 unrecorded / 0 differ**; examples **311/311**.

### Session 189 — proc capture-env construction

- `lowering/proc.mt` now owns proc capture-env construction:
  `lower_fn_to_proc`, env setup, capturing invoke/release builders, capture
  traversal, and `collect_proc_captures` (774 lines; `lowering.mt`
  13,436 → 12,679, crossing the 13k mark at 10,329 extracted).
- `lower_fn_to_proc` allocates through `next_proc_counter()` rather than the
  module-private counter.  `ProcCapture` is now `public`: the first full gate
  after the move caught `Vec[ProcCapture]` resolving to `Vec[error]` in the
  new module; exposing the shared type fixed the IR, and the gate's IR
  verification caught it where the dev tests alone would not have.
- C bodies differ only by moved function order and call routing.  Baseline
  refreshed at 183 files / 148,943 code lines; duplication fell from 8,367 to
  8,339 lines (1,231 → 1,214 clusters).
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 15 unrecorded / 0 differ**; examples **311/311**.

### Session 190 — proc runtime and release/retain helpers

- `lowering/proc.mt` now also owns materialization, invoke/no-op builders,
  invoke/lifecycle type helpers, proc storage detection, and the
  release/retain statement families (465 lines added; `proc.mt` 774 → 1,239).
- Callers in `expressions`, `calls`, `async_cps`, `statements`,
  `type_resolution`, and `lowering` route through `proc_mod`; no wrapper
  layer was kept, avoiding wrapper-shape duplication.
- The soak gate now polls the atomic app output for the expected value rather
  than trusting a monotonic `watch: ready` count.  A build that observes a
  later edit schedules an extra rebuild, so the count can be ahead of the just
  written value.
- `lowering.mt` drops from 12,679 to 12,208 lines; 10,781 lines are now
  extracted.  Baseline refreshed at 183 files / 148,947 code lines;
  duplication is 8,349/1,219 (from 8,339/1,214) due to the moved release/retain
  windows.
- **4.4 remains deferred:** whole-program lowering remains the path; no
  per-module lowering cache is added without a measured self-host watch
  bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 15 unrecorded / 0 differ**; examples **311/311**.

### Session 191 — whole-program lowering driver

- `lowering/driver.mt` now owns `lower_checked` and
  `build_root_main_entrypoint` (391 lines moved; `lowering.mt`
  12,208 → 11,823, crossing the 12k target with 11,189 lines extracted).
- The driver resets both lowering counters through
  `lowering.reset_lowering_counters()` rather than reaching module-private
  state; `lowering_test.mt` routes through `driver_mod.lower_checked`.
- Missing `analyzer.Analysis` in the new module first surfaced as
  `Vec[error]` in generated C; importing the analyzer fixed the type.
- C bodies differ only by moved function order and call routing.  Baseline
  refreshed at 184 files / 148,969 code lines; duplication unchanged.
- 4.2 is complete at its stated shape goal.  4.3 remains represented by the
  counter/cache/format/hoist groups; **4.4 is still deferred** without a
  measured self-host watch bottleneck.

**Verified with the compiler-core gate:** dev build + IR verify; dev suite
**23/0**; bootstrap fixed point; `test/mt` **106/0**; strict **0**; conformance
**22/22**; split full; watch **100 rebuilds**; CLI **231/231**; diagnostics
**497 compared / 8 changed / 2 unrecorded / 0 differ**; lint **644 compared /
31 changed / 16 unrecorded / 0 differ**; examples **311/311**.

### Session 192 — 4.4 measurement and no-go

Measured on a scratch copy of the self-host source (401 `.mt` files), using
the built `tmp/mtc-dev`:

- full self-host `--no-cache` build: **30.8 s**;
- whole-program `lower` of `main.mt`: **12.8 s** (stage2: 13.1 s);
- `emit-c`: **13.5 s**;
- one-leaf-edit watch rebuild, with `std` in the include root: **29.7 s**.

Decision: **do not build per-module lowering now.**  Lowering is 43% of a
debug watch rebuild, but it is not separable enough to cache safely:
monomorphization, generic-instance registration, proc renumbering, event
runtimes, dynamic vtables, and module ordering are program-global.  A
per-module IR cache would need a full dependency invalidator and a
re-verification path before it could be trusted; the dominant remaining
cost is C compile/link, which the split-object cache already addresses.
Revisit only if the rebuild becomes lowering-dominated (for example after
faster codegen), and then measure again first.

Wave 4 is complete: 4.1 verifier, 4.2 extraction to 11,823 lines, the 4.3
context groups, and this measured 4.4 close-out.  No new code changed in
this session; the session-191 compiler-core gate remains the verified
baseline.

### Session 193 — release 0.7.0

`cli_help.VERSION` and the help banner are **0.7.0**; the CLI golden's
version rows and `split_build.rb`'s version assertion moved with it.  This is
a minor bump because the cycle added user-visible `mtc watch` and `--verify-ir`
plus the completed Wave 4 lowering split.

**Artifacts.**

- `tools/release.sh --version 0.7.0 --refresh-seed` built the release
  stage2 and `dist/mtc-0.7.0-linux-x86_64.tar.gz`
  (**3,772,133 B** tag-exact rebuild, sha256 `3a15a0e9329e851ea2d7b1a0b6d944c82f8f69ce11f9dc07e320fd4b29ee43dd`).
- The clean-path release smoke passed (`mtc 0.7.0`).
- The seed is now `vendor/bootstrap/linux-x86_64/mtc`
  (**6,208,736 B**, sha256 `733b73fc6513fc7b731090340f70f8622099d4b4837755b8832d7863768ae1c8`).
- Full bootstrap from the new seed: stage2 == stage3, self-test build,
  **23 files / 0 failed**.

**Release gate.** Compiler-core, oracles, examples, docs, LSP, bindings, and
the clean-container smoke run in CI on the release commit; the GitHub release
is published only after those checks are green.

### Session 194 — 0.7.0 CI fix: parallel-for libuv

The first 0.7.0 CI run failed `conformance/concurrency/parallel_for`: the
generated C includes `uv.h`, but `build.mt` added the vendored libuv include
and archive only for explicit libuv bindings.  The local host masked it with
a system `/usr/include/uv.h`; the CI runner has none.

- `analysis.uses_parallel_for` now marks `uses_libuv` and
  `uses_libuv_support(program)`, so parallel-for builds get
  `-I third_party/libuv-upstream/include`, the vendored libuv archive, and
  the expected `-luv`.
- Rebuilt the release and seed after the fix:
  archive **3,772,133 B** tag-exact rebuild, sha256 `3a15a0e9…`; seed **6,208,736 B**,
  sha256 `733b73fc…`.
- Local compiler-core gate: dev + IR verify 23/0; bootstrap fixed point;
  test/mt 106/0; strict 0; conformance 22/22; split full; watch 100 cycles;
  CLI 231/231; diagnostics/lint 0 differ; examples 311/311.  Structural
  baseline refreshed at 184 files / 148,977 code lines (+8).

CI must be green on this fix before `v0.7.0` is tagged and published.

### Session 195 — conformance expansion and tag-exact release asset

- Expanded the spec-derived conformance suite from **22 to 26 cases**:
  a `verify-ir` mode in `tools/conformance.rb`, plus `build_args` for run
  cases; new cases cover `lower --verify-ir`, `--split`, `--split` combined
  with `--verify-ir`, and parallel-for under `--split`.
- `conformance: 26 passed, 0 failed of 26` under the 0.7.0 compiler.
- Replaced the published 0.7.0 asset with the tag-exact rebuild
  (**3,772,133 B**, sha256 `3a15a0e9…`).  The earlier asset differed only in
  `docs/self-host-plan.md`; the compiler binary and seed were identical.
- The release asset hash and the packaged status docs remain inherently
  self-referential: recording a checksum inside packaged docs changes the
  archive.  Future releases should keep the authoritative checksum in the
  GitHub release notes and only reference it from packaged docs.

### Session 196 — dead-export triage

Removed all 28 unused public declarations: `CBackendError`, three DAP
`KIND_*` constants, `apply_rename_rules`, six async helper/type functions,
two LSP navigation wrappers, `read_message` plus the three progress writers,
two semantic-token classifiers, three package graph helpers, `load_option`,
`clone_source`, `cache_materialized`, two CFG edge helpers, and `sexpr_list1`.

Removing those exposed four private orphans (`add_param_names`,
`next_progress_token`, `write_progress_notification`,
`write_notification_raw`) and the progress counter; those are removed too.
The seven test-only declarations remain intentionally: they are exercised by
the in-language suites.

Code lines drop from 148,977 to **148,726**; the dead-export baseline is
**0 unused / 7 test-only**.  Duplication, long-function, and large-file counts
are unchanged.  All compiler-core gates are green; emitted C is unchanged.

### Session 197 — linter structural-comparison split

- Moved 17 pure AST-comparison helpers (`stmts_structural_equal`,
  `exprs_structural_equal`, format/call/match/proc fragment comparators, and
  their option/type-ref helpers) into `linter/structural.mt` (698 lines).
- `linter/linter.mt` drops from 7,690 to 6,997 physical lines.  The linter
  imports `structural` and routes the call sites; no behavior changes.
- Code lines rise by 2 (the module header/import); duplication, long-function
  and large-file counts are unchanged.  Baseline refreshed at 185 files /
  148,728 code lines; dead exports remain 0 unused / 7 test-only.
- Lint oracle remains 0 differ.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 198 — C format-string emitter split

- Moved `emit_format_string_core`, `emit_format_string_length_helpers`, and
  `emit_format_string_append_helpers` into `c_backend/format_string.mt`
  (299 lines).  The backend keeps `uses_format_helpers` and the thin
  `emit_format_string_helpers` wrapper.
- `Emitter` and `emit_line` are public so the new module can use the shared
  buffer.  `c_backend.mt` drops from 8,873 to 8,580 physical lines.
- Code lines are +2 (module header/import); duplicated lines stay 8,349, with
  the window count moving 1,219 → 1,231.  Long-function/large-file counts are
  unchanged.  Baseline refreshed at 186 files / 148,730 code lines.
- All C output and behavior oracles remain green.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 199 — analyzer binding-ID preassignment split

- Moved the eight-function binding-ID preassignment pass
  (`preassign_body_binding_ids` through the expression/pattern walkers) into
  `semantic/preassign.mt` (235 lines).  `Context` is public so the pass can
  take it; `binding_key` and `allocate_binding_id` stay on the analyzer.
- `semantic/analyzer.mt` drops from 12,381 to 12,151 physical lines.  Code
  lines rise by 3 (module header/import); duplication, long-function and
  large-file counts are unchanged.  Baseline refreshed at 187 files /
  148,733 code lines.
- The pass remains behavior-identical; all compiler-core gates are green.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 200 — analyzer call-argument canonicalization split

- Moved `canonicalize_call_arguments_for` and its slot/message helpers
  (`bool_slot`, duplicate/unknown-parameter and positional-after-named
  messages) into `semantic/call_arguments.mt` (142 lines).
- `report` and `arity_message` stay on the analyzer and are public for the
  new module.  `semantic/analyzer.mt` drops from 12,151 to 12,018 physical
  lines.
- Code lines rise by 6 (module header/imports); duplication, long-function
  and large-file counts are unchanged.  Baseline refreshed at 188 files /
  148,739 code lines; dead exports remain 0 unused / 7 test-only.
- Diagnostic and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 201 — analyzer expected-type inference split

- Moved `call_argument_expected_types` and its `expected_from_fields`,
  `expected_from_method`, `expected_from_params`, and substituted/repeated
  helpers into `semantic/call_arguments.mt` (372 lines total).
- The analyzer helpers they consult (`find_binding`, scope/type lookups,
  method signatures, substitution, field lookup) are public for the module.
- `semantic/analyzer.mt` drops from 12,018 to 11,790 physical lines.  Code
  lines rise by 3; duplication, long-function and large-file counts are
  unchanged.  Baseline refreshed at 188 files / 148,742 code lines.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 202 — C program-level emitter split

- Moved `emit_program_types` and `emit_program_bodies` into
  `c_backend/program.mt` (378 lines).  The shared emitter helpers they call
  are public; `OptionStructEntry` is public for the module.
- `c_backend.mt` drops from 8,580 to 8,215 physical lines.  Code lines rise by
  9 (module header/imports); duplication, long-function and large-file counts
  are unchanged.  Baseline refreshed at 189 files / 148,751 code lines.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 203 — backend task/parallel codegen split

- Moved task/parallel discovery and emission (`uses_parallel_runtime`, task
  scanning/collection, task forward/struct type emission, and
  `emit_parallel_helpers`) into `c_backend/task.mt` (398 lines).
- Removed the already-unused `emit_task_structs`,
  `emit_task_struct_types_from_set`, and `task_type_element` helpers rather
  than carrying them.
- `c_backend.mt` drops from 8,215 to 7,787 physical lines.  Code lines fall
  from 148,751 to 148,728; duplication stays 8,349 with windows 1,231 → 1,220.
  Long-function and large-file counts are unchanged.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 204 — analyzer member-call split

- Moved `check_member_call` into `semantic/member_calls.mt` (159 lines).
  The analyzer helpers it consults (static/member checks, method resolution,
  receiver projections, imported calls) are public for the module.
- `semantic/analyzer.mt` drops from 11,790 to 11,638 physical lines.  Code
  lines rise by 5 (module header/imports); duplicated lines fall 8,349 → 8,325
  and windows 1,220 → 1,219.  Long-function and large-file counts are
  unchanged.  Baseline refreshed at 191 files / 148,733 code lines.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 205 — analyzer typed member-call split

- Moved `check_typed_method_call` and `member_parameter_info` into
  `semantic/member_calls.mt` (311 lines total).  The analyzer helpers they
  consult are public; the one analyzer call to `member_parameter_info` routes
  through the module.
- `semantic/analyzer.mt` drops from 11,638 to 11,487 physical lines.  Code
  lines rise by 1; duplication stays 8,325 / 1,219 windows; long-function and
  large-file counts are unchanged.  Baseline refreshed at 191 files /
  148,734 code lines.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 206 — analyzer imported-member-depth split

- Moved `check_imported_member_depth` and `alias_binding_has_member` into
  `semantic/member_calls.mt` (455 lines total); their lookup helpers are
  public.  `semantic/analyzer.mt` drops from 11,487 to 11,342 physical lines.
- Code lines stay 148,734 and duplicated lines stay 8,325 / 1,219 windows;
  the extraction moves code between modules without changing either metric.
  Long-function and large-file counts are unchanged.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 207 — backend statement emitter split

- Moved `emit_statement` into `c_backend/statement.mt` (253 lines); the
  statement/expression helper surface it calls is public for the module.
- `c_backend.mt` drops from 7,787 to 7,544 physical lines.  Code lines rise by
  7 (module header/imports); duplication, long-function and large-file counts
  are unchanged.  Baseline refreshed at 192 files / 148,741 code lines.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 208 — C generation driver split

- Moved `generate_c_impl` into `c_backend/driver.mt` (285 lines).  The
  backend helpers it calls are public; the two module-private backing-name
  tables now have setters instead of being assigned across modules.
- `c_backend.mt` drops from 7,544 to 7,279 physical lines.  Code lines rise by
  15 (driver header/imports and setters); duplication, long-function and
  large-file counts are unchanged.  Baseline refreshed at 193 files /
  148,756 code lines.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 209 — C expression renderer split

- Moved the `render_expr` body into `c_backend/expression.mt` (213 lines),
  keeping the public `c_backend.render_expr` wrapper for all existing callers.
  The expression-render helpers it calls are public.
- `c_backend.mt` drops from 7,279 to 7,080 physical lines.  Code lines rise by
  9 (module header/imports and wrapper); duplication, long-function and
  large-file counts are unchanged.  Baseline refreshed at 194 files /
  148,765 code lines.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 210 — analyzer member dispatcher split

- Moved `check_member` into `semantic/member_calls.mt` (532 lines total)
  and routed the remaining analyzer call through the module; the member
  sub-check helpers are public.
- `semantic/analyzer.mt` drops from 11,342 to 11,264 physical lines.  Code
  and duplication totals are unchanged (148,765 code lines; 8,325 duplicated
  lines / 1,219 windows); long-function and large-file counts are unchanged.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 211 — static/imported member resolution split

- Moved `imported_static_member`, `static_type_receiver`,
  `static_struct_receiver_type`, `static_builtin_type_name`,
  `member_receiver_type_at`, and `is_imported_constant_member` into
  `semantic/member_calls.mt` (684 lines total).
- Routed analyzer, `call_arguments`, LSP navigation/completion, and the
  completion/semantic tests through the module.  `semantic/analyzer.mt` drops
  from 11,264 to 11,111 physical lines.
- Code lines rise by 3 (helper visibility); duplication stays 8,325 / 1,219.
  Long-function and large-file counts are unchanged.  Baseline refreshed at
  194 files / 148,768 code lines.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 212 — resolve-member-access split

- Moved `resolve_member_access` into `semantic/member_calls.mt` (775 lines
  total) and exposed the analyzer helpers it consults.  The analyzer call site
  routes through the module.
- `semantic/analyzer.mt` drops from 11,111 to 11,019 physical lines.  Code
  lines stay 148,768.  The duplication metric rises 8,325 → 8,349 lines and
  1,219 → 1,220 windows through window re-alignment after consolidation; this
  is the reviewed trade-off for the module boundary.  Long-function and
  large-file counts are unchanged.
- Diagnostics and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 213 — backend expression-helper cluster

- Moved fifteen expression-render helpers (binary/call/indirect-call,
  aggregate/array/string/zero/stmt/address rendering, nullable comparison,
  struct/variant equality, `wrap_expr`, pointer-member receiver, and float
  literals) into `c_backend/expression.mt`.
- `c_backend.mt` drops from 7,080 to 6,844 physical lines; expression.mt is
  449 lines.  Code lines rise by 1 (float-text import); duplication stays
  8,349 / 1,220.  Long-function and large-file counts are unchanged.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 214 — backend statement-control helpers

- Moved `emit_stmts`, `emit_if`, `emit_switch`, and `emit_else` into
  `c_backend/statement.mt` (331 lines total).  `emit_stmts` stays public for
  the function emitter; the other three are internal to the statement module.
- `c_backend.mt` drops from 6,844 to 6,765 physical lines.  Code and
  duplication totals are unchanged (148,769 code lines; 8,349 duplicated
  lines / 1,220 windows); long-function and large-file counts are unchanged.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 215 — backend slice-support cluster

- Moved slice/str helper collection and emission (`collect_slice_helpers`,
  the statement/expression slice scanners, and the str/span slice helper
  emitters) into `c_backend/slice.mt` (296 lines).
- `c_backend.mt` drops from 6,765 to 6,480 physical lines.  Code lines rise by
  10 for the module header/imports; duplicated lines stay 8,349 while window
  clusters fall 1,220 → 1,217.  Long-function and large-file counts are
  unchanged.  Baseline refreshed at 195 files / 148,779 code lines.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 216 — backend equality-codegen cluster

- Moved the equality scan/registration/emission family (str equality,
  variant-equality scanning, struct/variant helper emission, field guards,
  and `uses_str_equality`) into `c_backend/equality.mt` (651 lines).
- `c_backend.mt` drops from 6,480 to 5,841 physical lines.  Code lines rise by
  11 for the module header/imports; duplicated lines stay 8,349 with 1,217
  windows.  Long-function and large-file counts are unchanged.  Baseline
  refreshed at 196 files / 148,790 code lines.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 217 — backend checked-index helper cluster

- Moved the checked/nullable array and span index helper name resolution
  and emission into `c_backend/index_helpers.mt` (228 lines).
- `c_backend.mt` drops from 5,841 to 5,624 physical lines.  Code lines rise by
  9 for the module header/imports; duplicated lines stay 8,349 with 1,217
  windows.  Long-function and large-file counts are unchanged.
- All C output and behavior oracles are unchanged.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 218 — call unification; rejected type-order boundary

- Moved the recursive `unify` type-substitution helper into
  `semantic/call_arguments.mt` (447 lines total).  Analyzer call sites route
  through the module; `unwrap_ref` remains on the analyzer.
- `semantic/analyzer.mt` drops from 11,019 to 10,944 physical lines.  Code
  and duplication totals are unchanged (148,799 code lines; 8,349 / 1,217);
  long-function and large-file counts are unchanged.
- A separately attempted `c_backend/type_order.mt` extraction was **rejected
  and reverted**: cross-module `TypeNode` ordering produced invalid generated
  C (`mt_span_error`/missing prototypes).  It was not committed.
- All behavior oracles are green.

**Verified with the compiler-core gate:** dev + IR verify **23/0**; bootstrap
fixed point; `test/mt` **106/0**; strict **0**; conformance **26/26**; split
full; watch **100 rebuilds**; CLI **231/231**; diagnostics/lint **0 differ**;
examples **311/311**.

### Session 219 — release 0.7.1

This is a patch release for the post-0.7.0 structural and conformance work:
the lowering extraction completed below 12k lines, the analyzer/backend
module splits, dead-export removal, and the 22 → 26 conformance cases.

- `cli_help.VERSION` and the banner are **0.7.1**; the CLI golden's version
  rows and `split_build.rb`'s assertion moved with it.
- `tools/release.sh --version 0.7.1 --refresh-seed` produced
  `dist/mtc-0.7.1-linux-x86_64.tar.gz` (**3,776,672 B**, sha256
  `ae9a45d63e494c4026e48839769058f2928cd8b70b97a369ad58d4a8d7f22c60`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,208,752 B**, sha256
  `71a78f88ecd7e333f985e7c2ccc3a0563f608c025111b1edba91e2f600f54400`).
- Verified locally: release clean-path smoke, seed fixed point, self-host
  suite 23/0, CLI 231/231, clean-container smoke (`mtc 0.7.1`).

CI must be green before `v0.7.1` is tagged and published.

### Known issue: `milkTea/debugInfo` on very large files

The LSP debug-AST renderer aborts with `string.as_str text must be valid UTF-8`
on `lowering.mt` (22k lines).  The **seed compiler does the same**, so this is
pre-existing, not a regression from this session.  The debug-AST prefix
accumulation is the heaviest `str +` user; converting it to `string.String`
remains the planned fix (A1 follow-up).  A new `str` constant at the top of a
file also triggered the abort in the dev compiler; that cosmetic constant was
removed and the analyzer message is a static literal.

Verified with the seed-built dev compiler: self suite **22/0**, `test/mt`
**88/0**, `examples/multithreading_test.mt` and `examples/async_stress_test.mt`
pass, LSP conformance **38/38**, valgrind **0 errors**.  The bootstrap fixed
point and the recorded oracles are re-run at the next batch.

### Session 220 — DAP VS Code launch-ordering audit

- Audited the reported F5 failure in `~/Projects/MilkTea/SimpleGame`.  The VS
  Code log showed the first `initialize` timing out at 5 s and the second
  session sending `launch` but never receiving a response; the client then
  disconnected.  The project has no `.vscode/launch.json`, but the extension's
  `resolveDebugConfiguration` correctly supplied `${file}` and the workspace
  cwd, so the missing file was not the cause.
- Three bridge defects were confirmed with a direct DAP probe:
  1. the adapter request deadline was 5 s, too short for a cold lldb-dap
     startup / raylib target launch (raised to 30 s);
  2. the client `initialized` event was emitted during `initialize`, before VS
     Code's launch listener was active, so VS Code never sent
     `configurationDone` (now emitted on launch/attach);
  3. `configurationDone` was gated on the launch response even though lldb-dap
     may wait for `configurationDone` before answering launch (now forwarded
     once the adapter is initialized and the launch has been sent).
- `tools/dap_smoke.rb` now follows VS Code's ordering (launch → initialized →
  breakpoints/configurationDone) and asserts that `initialized` arrives after
  launch.  A direct probe against `SimpleGame/src/main.mt` returns launch
  success in **2.57 s**; the program builds in **0.13 s** once cached.
- Residual, not fixed here: launch builds the `.mt` source synchronously inside
  `handle_launch`, so a cold build has no progress output before the adapter
  starts.

**Verified:** DAP gate — dev + IR verify **23/0**, self-host suite **23/0**,
structural ratchet **ok**, bootstrap fixed point, DAP smoke + async probe green.

### Session 221 — release 0.7.2

This is a patch release for the VS Code DAP launch-ordering fix: `initialized`
is now emitted on launch/attach, `configurationDone` is forwarded once the
adapter is initialized and launch has been sent, and the adapter deadline is
30 s.  A direct F5-order probe against `SimpleGame/src/main.mt` now returns
launch success in 2.57 s.

- `cli_help.VERSION` and the banner are **0.7.2**; the CLI golden's version
  rows and `split_build.rb`'s assertion moved with it.
- `tools/release.sh --version 0.7.2 --refresh-seed` produced
  `dist/mtc-0.7.2-linux-x86_64.tar.gz` (**3,777,872 B**, sha256
  `84b2147c7ccf4adfca43aa08d015cdbf2c6404551d6e2dd79c2d73ffd066385c`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,208,752 B**, sha256
  `ec4228c7221fc232f368a0d41f1946b311ededc94941ef3f626e5d909c7f8f87`).
- Verified locally: release clean-path smoke, seed fixed point, self-host
  suite 23/0, `test/mt` 106/0, conformance 26/26, CLI 231/231, DAP smoke,
  structural ratchet.

CI must be green before `v0.7.2` is tagged and published.

### Session 222 — `?` propagation checker and documentation reconciliation

- Added `Context.current_return_type` and `Context.inside_defer_block`, with
  scoped save/restore across function, method, proc, and defer bodies.
- `expr?` now rejects an enclosing return type that is not `Option`/`Result`,
  rejects a `Result` error-type mismatch, and rejects use inside `defer`.
  The nested-proc case is reset to its own callable boundary.
- Added compile-fail fixtures:
  `propagate_incompatible_return.mt`, `propagate_error_mismatch.mt`, and
  `propagate_in_defer.mt`.
- Corrected documentation drift: `?` now documents only `Option`/`Result`
  (custom matching-arm variants are not implemented); the design example's
  tabs were converted to spaces; the design's continuation wording now matches
  the manual's line-ending-operator rule.
- Refreshed the structural baseline for the reviewed checker growth
  (`148799 → 148905` code lines, `test/mt 106 → 109`).

**Verified:** dev build + IR verify, `test/mt` **109/0**, self-host suite
**23/0**, conformance **26/26**, strict ratchet **ok**.

### Session 223 — move-only `own[T]`

- Added declaration-frame `moved` state to `semantic/scope.mt`.
- `own[T]` bindings now transfer on local initialization, assignment, return,
  and calls to another `own` parameter; use of a moved binding is a semantic
  error. Ownership-to-raw-pointer coercions remain borrows.
- Automatic scope release and user-defined drop hooks are not implemented yet;
  `heap.release` remains explicit. The `?` syntax replacement is still queued.
- Added `own_test.mt` plus compile-fail `own_use_after_move.mt` and
  `own_argument_move.mt`; current suite **112 files / 0 failed**.
- Refreshed the structural baseline for the reviewed ownership growth.

**Verified:** dev build + IR verify, `test/mt` **112/0**, self-host **23/0**,
conformance **26/26**, strict ratchet **ok**.

### Session 224 — `try` propagation migration and new seed

- Added `try expr` as a transition syntax in `38f055a8`, then removed postfix
  `expr?` from the parser and migrated the compiler, stdlib, examples, tests,
  formatter, completion, and docs. `T?` remains nullability.
- Rebuilt the seed from the try-aware compiler:
  `vendor/bootstrap/linux-x86_64/mtc` (**6,213,592 B**, sha256
  `277d4389768fb199f98867398d14823b5e3b9e1a23398fdaac9045e2848efb36`).
- Full bootstrap fixed point holds; self-tests **23/0**, `test/mt` **112/0**,
  conformance **26/26**, strict ratchet **ok**.
- The version remains **0.7.2**; the syntax change is staged for the next
  release (minor version).

### Session 225 — release 0.8.0

This is a minor release for the `try expr` propagation migration and the
seed transition.

- `cli_help.VERSION` and the banner are **0.8.0**; the CLI golden's version
  rows and `split_build.rb`'s assertion moved with it.
- `tools/release.sh --version 0.8.0 --refresh-seed` produced
  `dist/mtc-0.8.0-linux-x86_64.tar.gz` (**3,792,245 B**, sha256
  `e43b61ed2493a37ece2813e3bf702c70300af80ad3643c3b31f06e06ac9806d9`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,213,592 B**, sha256
  `30991c39d7147773190183414ead8197d15bd269e426d04eda09c571ffefccb7`).
- Verified locally: release clean-path smoke (`mtc 0.8.0`), bootstrap fixed
  point, self-host 23/0, `test/mt` 112/0, conformance 26/26, CLI 231/231,
  examples 311/311, LSP conformance 38/38, strict ratchet ok.

CI must be green before `v0.8.0` is tagged and published.

### Session 226 — `own[T]` automatic scope release and release hooks

- Own locals and parameters auto-release when the pointee is primitive or a
  concrete type with a no-argument `release()` hook.  Cleanup calls the hook
  and then `std.mem.heap.release_bytes`; moved sources are nulled.
- Own fields remain container-owned; plain structs without a release hook stay
  manual.  Direct release of an automatically managed own binding is rejected.
- New diagnostics: `own_explicit_release` and `own_missing_heap_import`.
  `test/mt` is now **115 files / 0 failed**; self tests **23 / 0**.
- Seed refreshed from the completed lifetime compiler:
  `vendor/bootstrap/linux-x86_64/mtc` (**6,226,248 B**, sha256
  `be9dcf8f1fafe5de4f19dc57ddd2846a95664ba149663fc3ce078a52df8019c8`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples 311/311,
  conformance 26/26, CLI 231/231, LSP conformance 38/38, split full green.

### Session 227 — release 0.9.0

This is a minor release for automatic `own[T]` lifetime management.

- `cli_help.VERSION` and the banner are **0.9.0**; the CLI golden's version
  rows and `split_build.rb`'s assertion moved with it.
- `tools/release.sh --version 0.9.0 --refresh-seed` produced
  `dist/mtc-0.9.0-linux-x86_64.tar.gz` (**3,796,582 B**, sha256
  `1021db567f4f9d82f0ca398de2cce5b95fa5a5ef40fd716ee8f0780aada3246b`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,226,248 B**, sha256
  `9d21b1581fce7ecddca2b448a0ab920353f48ce717fcefe9203e78863e336a89`).
- Verified locally: bootstrap fixed point, self-host 23/0, `test/mt` 114/0,
  conformance 26/26, CLI 231/231, examples 311/311, LSP 38/38, split full,
  strict ratchet ok.

### Session 228 — guard and `try` lifetime completion

Nullable guard storage and `try` success bindings from fresh calls now receive
automatic cleanup. Cleanup is skipped when the value is transferred to a raw
field, matching the raw-transfer nulling rules. `test/mt` remains **114/0**,
self-host **23/0**, examples **311/311**. The source tree is ahead of the
0.9.0 release seed; refresh the seed with the next release.

### Session 229 — release 0.9.1

- `cli_help.VERSION` and the banner are **0.9.1**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.9.1 --refresh-seed` produced
  `dist/mtc-0.9.1-linux-x86_64.tar.gz` (**3,800,037 B**, sha256
  `265dad1a6cc9c5b708a800ab4550fcb8b50b84dc26dc7d0c86227b5cc550cd88`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,227,016 B**, sha256
  `a506cb18501ba0b4c4c479180ed1cf3f9ebedd554f2b50b12d289fce3b242188`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 230 — generic own release hooks

Concrete generic own pointees now resolve and emit their monomorphized
`release()` hook. Generic element storage (`own[T]` inside a generic container)
is freed without an element hook. `test/mt` remains **114/0**, self-host
**23/0**, examples **311/311**, conformance **26/26**, LSP **38/38**, CLI
**231/231**, strict ratchet **ok**. Source is ahead of the 0.9.1 seed.

### Session 231 — release 0.9.2

- `cli_help.VERSION` and the banner are **0.9.2**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.9.2 --refresh-seed` produced
  `dist/mtc-0.9.2-linux-x86_64.tar.gz` (**3,801,336 B**, sha256
  `f9330770d5beb68cca3366a7b0dc495a5d9d718a6b47f2e40994a92eb972b921`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,231,280 B**, sha256
  `cdc39b4c2f8cf6e73b6c5a2c80cc34c0e2ed53c1fd43d2de55dd61d6627dff27`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 232 — remove `inline match`

Removed the redundant `inline match` statement form. Examples and stress
fixtures use `when`; `inline for` and `inline while` remain.
Parser/AST/lowering/formatter/LSP/docs paths were removed. `test/mt` remains
**114/0**, self-host **23/0**, examples **311/311**; strict ratchet ok.

### Session 233 — release 0.10.0

- `cli_help.VERSION` and the banner are **0.10.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.10.0 --refresh-seed` produced
  `dist/mtc-0.10.0-linux-x86_64.tar.gz` (**3,800,319 B**, sha256
  `cc693ffd6946b07c5188aa876b0885f901b8c17a3314e7e7ef5278e78cda530f`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,226,880 B**, sha256
  `b9a99344aad5a34c9ac9bdbd8079659e32ceff4cf69aa7af0d3621f7fe1ad6ff`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 234 — remove `inline if`

`when` is now the only compile-time branch form. Migrated all `inline if`
uses to `when` with `true`/`false` arms; removed parser/AST/lowering/formatter/
LSP/linter plumbing. `test/mt` remains **114/0**, self-host **23/0**, examples
**311/311**, split full green; strict ratchet ok.

### Session 235 — release 0.11.0

- `cli_help.VERSION` and the banner are **0.11.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.11.0 --refresh-seed` produced
  `dist/mtc-0.11.0-linux-x86_64.tar.gz` (**3,798,350 B**, sha256
  `6f38d7c42ab20cd73767eb970672f4f0272137867907742da64ebe9c7cf1d05f`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,222,616 B**, sha256
  `2aac60557c6b95b460e2fb46ad4ab58d8afd1c13edcf12cc160a2c78cc65f38b`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 236 — own binding cleanup

Fresh destructured own elements, discarded (`_`) fresh own elements, and
fresh match-expression locals now register the same automatic release as plain
own locals. Borrowed identifiers, member reads, and manual casts remain
non-owning. `test/mt` **114/0**, self-host **23/0**, examples **311/311**;
strict ratchet refreshed at **149,458 code lines**.

### Session 237 — release 0.12.0

- `cli_help.VERSION` and the banner are **0.12.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.12.0 --refresh-seed` produced
  `dist/mtc-0.12.0-linux-x86_64.tar.gz` (**3,800,396 B**, sha256
  `f9d716c8f4e4de9eb4f3a17b35aaf84a40fd48cb4e0d82382e7cb9cb8f3a41f3`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,226,864 B**, sha256
  `14bdc109c02a391cc9643379b4f0f77ace6b024e145b5d4372a6ac6268a4d36e`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 238 — remove `inline while`

Removed the `inline while` form. Single-line `while cond: stmt` is now
ordinary runtime syntax; previously the shared `is_inline` flag incorrectly
lowered it as compile-time unrolling. Constant-folding loops inside `const`
blocks use plain `while`. `inline for` remains the sole compile-time loop.
`test/mt` **114/0**, self-host **23/0**, examples **311/311**; strict ratchet
refreshed at **149,364 code lines**.

### Session 239 — release 0.13.0

- `cli_help.VERSION` and the banner are **0.13.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.13.0 --refresh-seed` produced
  `dist/mtc-0.13.0-linux-x86_64.tar.gz` (**3,798,626 B**, sha256
  `7df25c5b1fe98d6b74f2a0c6041d1c53dc5354da6141751649a8bc35009742a2`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,222,464 B**, sha256
  `78455d76e73693ef5df602eeac03a083e07fb9a795d47b22672ce6b123249651`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 240 — conditional own cleanup

A local initialized by a conditional expression (`let x = if cond: make()
else: make()`) now owns its result when both branches are fresh allocations.
Borrowed branches remain manual. `test/mt` **114/0**, self-host **23/0**,
examples **311/311**; strict ratchet refreshed at **149,368 code lines**.

### Session 241 — release 0.14.0

- `cli_help.VERSION` and the banner are **0.14.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.14.0 --refresh-seed` produced
  `dist/mtc-0.14.0-linux-x86_64.tar.gz` (**3,798,431 B**, sha256
  `196f03e9e8e789a9b06caef528aa3e3362825964de90f5bb6d9288b14367b106`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,222,464 B**, sha256
  `91632ce3739ac2a2211ac94ee8958e362da674e31c599295f85d8fc147c709cd`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 242 — match-arm own transfer

Own fields bound by unguarded synchronous variant struct patterns now transfer
into the arm, null the source field, and release at arm exit. Whole-payload
`as` bindings, guarded patterns, async arms, and recursive fields remain
manual. Pattern fields now carry their payload types, so moves are tracked.
`test/mt` **114/0**, self-host **23/0**, examples **311/311**; strict ratchet
refreshed at **149,448 code lines**.

### Session 243 — release 0.15.0

- `cli_help.VERSION` and the banner are **0.15.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.15.0 --refresh-seed` produced
  `dist/mtc-0.15.0-linux-x86_64.tar.gz` (**3,801,822 B**, sha256
  `5b7b4aaf91fad86d3993bd4fed428ee86c31357ea806bba29a860c86fbf9cfa1`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,226,696 B**, sha256
  `c2b648ea9e8bd5ac80d73157814b67a05cf4c4f04bfd46f9dc1df77d5db53887`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 244 — guarded and aliased match-arm transfer

Guard checks now run before any arm field moves, so a failed guard leaves the
payload untouched; matching guarded arms transfer own fields normally. Field
patterns combined with `as payload` also transfer, and the payload alias field
is nulled so it cannot free a moved value. Async arms, recursive fields, and
whole-payload aliases without field patterns remain manual. `test/mt` 114/0,
self-host 23/0, examples 311/311; strict ratchet refreshed at **149,484 code
lines**.

### Session 245 — release 0.16.0

- `cli_help.VERSION` and the banner are **0.16.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.16.0 --refresh-seed` produced
  `dist/mtc-0.16.0-linux-x86_64.tar.gz` (**3,803,037 B**, sha256
  `bd7710e8565fe3bf944f04dc44359909625d06e43d24cb01b96ad9f4505393ea`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,230,792 B**, sha256
  `704daca9aba8c8b3ff390990865e2556c2ae719e485dfa0d8e6bd9aa56f1eb81`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 114/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 246 — discard match-arm own fields

A `_` field in a synchronous variant struct pattern now moves a transferable
own value into a hidden cleanup local, nulls the source and payload fields, and
releases it at arm exit. Async arms, recursive fields, and whole-payload
aliases without field patterns remain manual. `test/mt` 114/0, self-host 23/0,
examples 311/311; strict ratchet refreshed at **149,548 code lines**.

### Session 248 — whole-payload match-arm ownership

A synchronous `as payload` binding with own payload fields now owns those
fields until arm exit: the source fields are nulled, and the alias fields are
released through the arm defer scope. Moving an own field out of the alias is
a compile error ("bind it in the pattern to move"). Async arms and recursive
fields remain manual. `test/mt` 114/0, self-host 23/0, examples 311/311;
strict ratchet refreshed at **149,642 code lines**.

### Session 250 — async match-arm ownership

Async match arms that do not enter CPS/await lowering now use the same own
transfer and cleanup as sync arms. Arms that await, and recursive fields,
remain manual. `test/mt` 114/0, self-host 23/0, examples 311/311; strict
ratchet refreshed at **149,640 code lines**.

### Session 252 — CPS match-arm ownership

Async named-field match arms now transfer and release own values even when the
arm body awaits. Frame-backed payload and binding references are used, and
cleanup is registered against the frame field. Async `_` discards, async
alias-only arms, and recursive fields remain manual. `test/mt` 114/0,
self-host 23/0, examples 311/311; strict ratchet refreshed at **149,691 code
lines**.

### Session 254 — async discard match-arm ownership

Async `_` discards in match arms now move own values into frame-backed hidden
locals, null the source/frame payload fields, and release at arm exit, including
after awaits. Async alias-only arms and recursive fields remain manual.
`test/mt` 114/0, self-host 23/0, examples 311/311; strict ratchet refreshed at
**149,706 code lines**.

### Session 256 — async alias match-arm ownership

CPS/await whole-payload `as` aliases now use a frame-backed alias binding. Own
payload fields are nulled at the source and released through arm-scoped cleanup
after awaits. Field moves out of the alias remain rejected. Recursive fields
remain the only manual match-arm own case. `test/mt` 114/0, self-host 23/0,
examples 311/311; strict ratchet refreshed at **149,719 code lines**.

### Session 258 — recursive own match-arm fields

Recursive own payload fields (`own[Chain]`) already flow through the normal
own transfer path; a regression test now covers the cleanup. Non-own recursive
payload fields remain manual. `test/mt` 114/0, self-host 23/0, examples 311/311.

### Session 260 — `extending` is the only method placement

Inline method declarations inside struct bodies are removed: they are now a
parse error carrying "methods must be declared in an extending block". All
existing inline methods were migrated to `extending`; the `prefer-inline-methods`
lint/fix rule and its AST/LSP plumbing were removed. `test/mt` **115/0**
(including a new compile-fail fixture), self-host **23/0**, examples **311/311**;
strict ratchet refreshed at **149,524 code lines**.

### Session 261 — release 0.17.0

- `cli_help.VERSION` and the banner are **0.17.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.17.0 --refresh-seed` produced
  `dist/mtc-0.17.0-linux-x86_64.tar.gz` (**3,804,435 B**, sha256
  `37ebbb6ed36305da6a78db5c673a0a1166b17b837a78ef1e1a91e127abad8fd8`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,234,424 B**, sha256
  `4493911d9e6a5fa6562a5079488a0ed82df9b24c980e1b2d1990f883801eadb3`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 115/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 262 — private fields and methods

Struct/union fields default to public for compatibility; `private` before a
field makes it module-local and excludes it from imported construction/member
access. Methods already used export visibility (`public` or module-local), and
`private` is now accepted explicitly. Private top-level declarations also
accept the explicit spelling. `test/mt` 115/0, self-host 23/0, examples
311/311; strict ratchet refreshed at **149,569 code lines**.

### Session 264 — cast spelling decision

Kept `T<-expr` as the canonical cast. It is target-first, remains compact in
nested conversions, and keeps `as` for match bindings and foreign boundaries.
Documented the historical `cast[T](expr)` spelling and closed the audit item;
no migration.

### Session 266 — generic own element hooks

`Vec`, `Deque`, `RingBuffer`, and `Box` now drop live `own[T]` elements via
`drop_element(ptr[T])`; `move_value(value)` marks store sites as transfers.
Generic own parameter cleanup was isolated across lazy specializations so no
cleanup leaks into the caller. `test/mt` 115/0, self-host 23/0, examples
311/311.

### Session 266 — generic own element hooks

`Vec`, `Deque`, `RingBuffer`, and `Box` now drop live `own[T]` elements via
`drop_element(ptr[T])`; `move_value(value)` marks store sites as ownership
transfers so generic parameter cleanup does not double-free. Lazy
specializations now isolate `pending_param_cleanups`. `test/mt` 115/0,
self-host 23/0, examples 311/311; strict ratchet refreshed at **149,681 code
lines**.

### Session 267 — release 0.18.0

- `cli_help.VERSION` and the banner are **0.18.0**; CLI golden and split
  assertions moved with it.
- `tools/release.sh --version 0.18.0 --refresh-seed` produced
  `dist/mtc-0.18.0-linux-x86_64.tar.gz` (**3,792,877 B**, sha256
  `f006b061f8f63cc028e07ffac033bd871107e63a6776f494f8d326e2318b7fb1`).
- Seed: `vendor/bootstrap/linux-x86_64/mtc` (**6,199,464 B**, sha256
  `ee09821575fa21d0ac1fa5fbe285faa917455dfb58b63dd929ff3545045539ca`).
- Bootstrap fixed point holds; self-host 23/0, `test/mt` 115/0, examples
  311/311, conformance 26/26, CLI 231/231, LSP 38/38, split full green.

### Session 268 — LSP memory completion

The manual-`own` migration exposed request-path leaks that the protocol gate
could not see.  Fixed at the owners: the constant-propagation solver now frees
its out-state table and both work rows; the liveness and nullability solvers
free their work rows; LSP debug/inlay/reference one-shot parses and the
reserved-name fix parse use transient regions; the workspace index releases
resolved-import strings and definition token/name map keys; reference-index
teardown releases hash/stamp keys and the `IndexedDocument` allocation; cache
replacement releases old map keys; debug/format response objects and semantic
class strings are released; workspace teardown frees open-doc/context maps and
dirty-path storage.

Measured on the rebuilt stage2 compiler:

- `lsp_soak` 200 cycles: steady **0.0 KB/cycle LS**, full **64.7 raw / 2.3
  LS**, diagnostic **~24 LS**; no positive request-path slope.
- `valgrind_lsp` stress corpus: **0 memory errors**, **3,072 bytes** definitely
  lost (one-shot linter/render arena temporaries), under the new **16 KiB**
  gate budget.
- `lsp_conformance` **38/38**; DAP smoke and async probe green.
- `test/mt` **126/0**, self-host **23/0**, structural guard green; bootstrap
  fixed point holds.

The gate now distinguishes invalid memory errors from leaks and rejects any
regression above the budget, instead of masking a failed valgrind run as
"skipped".

### Session 269 — expression-form variant struct patterns

The expanded conformance suite exposed a lowering gap: struct-destructure
variant arms (`Entity.player(hp > 0, position)`) worked in statement `match`
but the expression form emitted duplicate `switch` cases and unbound fields.
Expression matches with call patterns now use the statement path's
tag-check/goto arm chain, preserving guards, repeated arm names, field
bindings and payload aliases while assigning each arm value to the result.

Verification: conformance **44/44** (including the restored expression-form
case), `test/mt` **126/0**, strict census **0**, bootstrap fixed point; the
structural baseline was refreshed for the reviewed new helper.

### Session 270 — conformance target reached

Grew the spec-derived suite from 44 to **60 cases** with declarations, inline
control, range patterns, nested defer order, range assignment, named tuples,
collection APIs, `str_buffer`/format specs, parallel blocks, reflection,
numeric casts, `try` propagation, destructuring, enum backing and static
asserts.

Two implementation gaps the batch exposed were fixed: `parallel:` blocks and
`detach` now set the libuv-link flag, and integer range patterns work in the
expression form of `match` (the statement path already had them). The remaining
known gaps are generic value parameters inside function bodies and the missing
non-nullable `== null` diagnostic; both are recorded in `docs/plan-status.md`.

Verification: conformance **60/60**, strict census **0**, `test/mt` **126/0**,
bootstrap fixed point; structural baseline refreshed for the reviewed lowering
and analyzer changes.

### Session 271 — generic value parameters and null comparison

Generic value parameters (`[N: int]`) now have an explicit lowering-side value
substitution: specialization populates `value_substitution` from literal or
named-constant arguments, and identifier lowering emits the integer literal
instead of an undeclared C name. Type-position uses (`array[T, N]`) were
already substituted and remain unchanged.

The null-comparison rule now rejects a non-nullable value compared with `null`,
while allowing:
- nullable operands,
- redundant checks after flow narrowing (the original declared/storage type is
  consulted),
- null-vs-null comparisons after narrowing.

The check exposed one real compiler misuse: `IfBranch.body` is non-nullable, so
the defensive null guards in `format_escape.mt` were removed. The own-to-ptr and
dynlib tests now compare raw non-nullable pointers against
`zero[ptr[void]]`, matching the manual.

Verification: conformance **62/62**, `test/mt` **126/0**, self-host **23/0**,
strict census **0**, bootstrap fixed point; structural baseline refreshed.

### Session 272 — strict inference flag

Added default-off `--strict-inference` plumbing for `check`, `lower`,
`build`, and `run`.  In strict mode, unannotated if/match expressions no
longer use the general “one branch is assignable to the other” fallback;
exact, numeric, nullable, and numeric-literal unification remain.

Diff review:
- `check --strict-inference projects/mtc/src/mtc -I .` passes.
- A 28-file representative `lower --sexpr` sample is byte-identical; one
  sampled file still hits the pre-existing `str_is_valid_utf8` loop guard in
  both modes.
- The flag is covered by `conformance/control/if_inference_strict`.
- Conformance **63/63**; default suites unchanged, bootstrap fixed point.

### Session 273 — agent documentation retrieval

Added the terminal retrieval surface for agents in
`projects/mtc/src/mtc/docs_cli.mt`:

- `mtc docs --list [--json]`, `mtc docs --print TOPIC`, and `mtc docs --all`
  read `docs/language-manual.md` from the compiler's install tree and print
  Markdown.  `--list` exposes stable slugs, section numbers, byte sizes, and
  line counts; `--print` accepts either the slug or the section number.
  Server mode is unchanged for `mtc docs [--open] [--port P]`.
- `mtc std doc MODULE [SYMBOL] [--json]` prints declaration signatures plus
  `##` doc comments only.  Symbol matching also accepts method suffixes
  (`push` finds `Vec.push`), and multi-line parameter lists are reconstructed
  from the source without including bodies.
- `mtc examples list [--json]` and `mtc examples show SECTION` slice
  `examples/language_baseline.mt`; release archives now ship it as
  `docs/examples/language_baseline.mt`.  Duplicate section id `27` became
  `27b`.
- `docs_app.extract_declarations` now actually attaches `##` docs: the `#`
  skip branch used to shadow `##`, and a blank line now breaks attachment.
  `Declaration` carries `start_byte` for signature reconstruction.

Help, completions, README, and the HTML CLI reference document the new modes;
the completion command table gained the previously missing `watch`, `assets`,
and `examples` entries.  `tools/docs_smoke.rb` now exercises the terminal
modes and asserts that `--all` is byte-identical to the shipped manual.

Verification: bootstrap fixed point; dev suite **24/0**; `test/mt` **188/0**;
`golden_cli` **242/242** (11 new cases); `docs_smoke` green; `examples`
**318/0**; `golden_diag` 550 files (2 changed, 0 differ); `golden_lint` 730
files (22 changed, 1 unrecorded, 0 differ); `refactor_guard --check --strict
--ratchet` green after refreshing the reviewed structural baseline.
`release_smoke` is green with the packaged `docs/examples/language_baseline.mt`
and exercises `docs --all/--list/--print`, `std doc`, and `examples show` from
the installed archive.
### Session 274 — agent documentation search

Added the search half of the retrieval surface:

- `mtc docs --search QUERY [--json]` scans the shipped manual, maps every
  matching line to the deepest enclosing topic, and reports a hit count plus
  the first matching line per topic.  Fenced `##` comments stay excluded by
  the existing topic parser.
- `mtc std search QUERY [--json]` searches the hand-written catalog's module
  names, descriptions, declaration names, signatures, and doc comments.
  `Declaration.start_line` anchors results; symbol matches take precedence
  over prose matches within a module; output caps at 20 modules and 8 matches
  per module.
- Help, README, the HTML CLI reference, and the release smoke cover both
  modes.  New CLI cases pin the missing-query, mode-conflict, and unknown-option
  errors.

Verification: bootstrap fixed point; dev suite **24/0**; `test/mt` **188/0**;
`golden_cli` **246/246** (4 new cases); `docs_smoke` green (terminal search +
server); `examples` **318/0**; `golden_diag` / `golden_lint` 0 differ;
`refactor_guard --check --strict --ratchet` green after the reviewed baseline
refresh; `release_smoke` green from the installed archive.

### Session 275 — machine-readable check diagnostics

Added `mtc check --format json` (and `--format=json`).  A new
`main/check_report.mt` collector owns the shared document, and `check_one_file`
appends semantic, lint, lowering, and I/O diagnostics to it instead of rendering
the human blocks.  The document is:

```json
{"schema":"mtc.check.v1","version":"0.29.9","ok":false,"files":1,
 "summary":{"errors":1,"warnings":0,"notes":0},
 "diagnostics":[{"path":"...","line":2,"column":9,"length":0,
   "severity":"error","code":"sema/error","message":"..."}]}
```

`ok` follows the exit contract: errors fail, warnings fail only with
`-Werror`; notes never fail.  `--format human` is the unchanged default, and
invalid format values or a missing value fail on stderr before compilation.

Verification: bootstrap fixed point; dev suite **24/0**; `test/mt` **188/0**;
`golden_cli` **254/254** (8 new cases); `watch_smoke` 100 rebuilds; human `check`
output is byte-identical to `--format human`; `refactor_guard --check --strict
--ratchet` green after the reviewed baseline refresh; `release_smoke` includes a
JSON check from the installed archive.

### Session 276 — machine-readable help and agent skill

Added `mtc help --json` and `mtc help COMMAND --json` (`mtc.help.v1`) with the
command name, summary, and usage lines.  The command list and usage block now
render from `cli_help.command_summary_at` / `cli_help.usage_at`, so the text
help, bash/zsh/fish completions, and JSON index share one source; the only text
change is the `mtc help --json` hint line.  `main/help_cli.mt` owns the JSON
index and text dispatch; unknown JSON topics fail on stderr with exit 1.

Added `skills/milk-tea/SKILL.md`, the harness-facing guide: retrieval commands
(`docs --search/--print`, `std doc/search`, `examples`), the check → run/test
workflow, syntax orientation, memory/error-handling rules, common mistakes, and
package/root notes.  `tools/gates.sh` classifies `skills/*` as docs.

Verification: bootstrap fixed point; dev suite **24/0**; `test/mt` **188/0**;
`golden_cli` **259/259** (5 new help cases); `watch_smoke` 100 rebuilds;
text help is byte-identical to the previous output apart from the JSON hint;
completions are unchanged; `refactor_guard --check --strict --ratchet` green
after the reviewed baseline refresh; `release_smoke` checks `help --json` and
the JSON check from the installed archive.

### Session 277 — parallel CI gates

Split the monolithic CI job into a bootstrap job and four parallel gate jobs
(tests, builds, examples, release) sharing the stage2 artifact.  The examples
sweep accepts `JOBS=N` (default 1, capped at 8) and fans out one
`emit-c`/`check` worker per file; CI uses four.  The examples job runs tier 2,
since bootstrap already built stage2.

Verification: `JOBS=4 tools/gates.sh --areas examples --only examples --tier 2
--run` **318/0**; actionlint clean; CI run **49065178039** green in **14m26s**
(bootstrap 5m26, tests 5m03, builds 8m55, examples 8m54, release 5m01).  The
previous single-job run was **23m33s** warm and **33m13s** cold.

### Session 278 — user raw C types and honest `compiler_flag`

A real SDXL-family binding (stable-diffusion.cpp) could only work under
`std.c.*`: 22 `starts_with("std.c.")` guards decided whether a type was an
extern C type, so a user package's generated binding passed `mtc check` and then
failed in C.  The parser's `ModuleKind.module_raw` already existed and was
already carried on every `Analysis`; the compiler now keys on it instead of the
module name.

- `ir.Program` carries `raw_modules` and `external_type_backings` (raw
  `struct`/`union`/`opaque` `= c"..."` names).  `lowering` installs the
  program-wide raw-module set before any type resolution; the C backend installs
  maps from the IR in `create_emitter`.
- `type_is_from_std_c` became `type_is_from_raw_module`; the lowering's
  `guard_success_type`, `is_equality_struct_type`, `imported_member_c_name`,
  `receiver_c_type_name`, generic-method naming, `is_external_module_type`,
  `declaration_resolution`, and `member_access` all use the raw check.
- `c_type` and the dependency/field-order helpers share
  `base_type_c_name`/`module_is_raw`, so a raw type is bare and honors `= c"..."`;
  `by_value_dep_key` can no longer disagree with the emitted C name.
- `external function` return types are registered under both the bare and the
  module-qualified key, fixing cross-module calls through an import alias for
  ordinary modules too.

`compiler_flag` was parsed, stored, and read by nothing.  `build.mt` now collects
it: `-L`/`-l`/`-Wl,` go to the final link, everything else to every compile
unit; split-object keys include them.  The one in-tree directive
(`std/c/time.mt`) is now passed (the C backend already defined the same macro).

Verification: bootstrap fixed point; dev suite **25/0** (new
`build_flags_test`, three `c_backend_test` raw-module cases); `test/mt`
**223/0** (new `user_raw_binding_test` + fixture); conformance **83/83**;
`gates --areas codegen|bindings|cli|std|oracles` green; `golden_cli` **265/265**;
examples **318/0**; `strict_c`, `split_build`, `watch_smoke`, box2d smoke green;
`refactor_guard --check --strict --ratchet` green after the reviewed
`total_code` baseline refresh (**157144**).

Downstream proof: a normal user package with a generated stable-diffusion.cpp
binding loaded the 137 MB CUDA library through `compiler_flag` (`-I`, `-L`,
rpath; no environment variables) and generated SDXL, Pony V6, and Illustrious
images (1024², 25 steps: 42–44 s cold, 21 s warm, 9.9 GiB VRAM delta).  See
`MilkTea/generative-image-proof-2026-12-13.md`.

### Session 279 — vendored stable-diffusion.cpp binding

Added the first vendored C++ engine binding.  `bootstrap_source` now initializes
declared submodules with `git submodule update --init -- <path>` after the
parent checkout; only stable-diffusion.cpp declares one (`ggml`), so CUTLASS,
libwebp, libwebm, and the server frontend are not fetched.  The source is pinned
at `786ac39` with sentinels `CMakeLists.txt`, `include/stable-diffusion.h`, and
`ggml/CMakeLists.txt`, so a parent clone without the submodule fails at the
sentinel check instead of at CMake.

`std.c.stable_diffusion` is a raw-only binding generated from the pinned header
(`bindings/raw` + `bindings/nullable`; no imported wrapper).
`prepare_vendored_stable_diffusion` builds a shared library with CMake + Ninja
into `tmp/vendored-sdcpp-<backend>-prefix`.  `MTC_SD_BACKEND=cpu|cuda` selects
the backend (default: CUDA when `nvcc` and a visible GPU exist, else CPU);
`MTC_SD_CUDA_ARCH` overrides the detected compute capability.  CUDA configures
`SD_CUDA_CUTLASS_PATH=` and `GGML_CUDA_NCCL=OFF`.  The prefix is canonicalized
before the rpath and `-L`, so the binary runs from an unrelated directory; the
link adds `-lstdc++` and the binding's `link "stable-diffusion"` supplies the
library.

`examples/stable_diffusion_smoke.mt` loads the real library and creates a lazy
context without weights; `sdcpp_smoke` (hard, tier 2) builds and runs it.  The
bindings gate also checks `tools/rebind_binding.rb stable_diffusion --check`.
CI caches the CPU engine build under `tmp/vendored-sdcpp-*`; the vendored-source
cache key now hashes `upstream_sources.mt`.

Verification: bootstrap fixed point; dev suite **25/0**; `bindings` gate
**29/29** plus `sdcpp_smoke`; examples sweep **319/0**; format/lint clean;
`golden_cli` **265/265** after re-recording the two new doctor rows; a CUDA cold
engine build took **8m01s** and produced a **137 MB** `.so` (226 MB prefix).
A 1024²/25-step Pony run through the upstream binding reproduced the probe
image with the same seed and prompt.  The refactor ratchet was refreshed for the
reviewed vendored branch (`total_code` **157401**, `duplicated_lines` **8756**).
The local `async_network_lobby` smoke fails because this host does not deliver
UDP broadcast to itself (a Python broadcast probe also times out); it is
unrelated to this change.

### Session 280 — fs.read_range and std.ml.safetensors

Added `fs.read_range(path, offset, length)` and `fs.read_prefix(path,
max_bytes)` to both platform fs modules.  The C support layer
(`mt_fs_read_range`) opens the file, reads exactly `length` bytes at `offset`
in 64 KiB chunks, and treats a short read as an error; a zero-length read
returns an empty buffer without opening the file.  `read_prefix` stats the file
and clamps the length, so a header reader never has to read a 7 GB checkpoint.
The range API uses `ptr_uint`; the C layer rejects offsets beyond `INT64_MAX`.

Added `std.ml.safetensors`, a header-only reader: 8-byte little-endian header
length, JSON via `std.json`, dtype/shape/`data_offsets` validation, monotonic
non-overlapping ranges, data-section bounds, metadata, and an
SDXL/SD1/Flux architecture heuristic.  Names, shapes, and metadata are copied
into owned values; tensor data is never read.  `std_catalog` lists the module.

Tests: `test/mt/fs_range_test.mt` (offset, prefix clamp, zero length, past EOF,
missing file, empty file) and `test/mt/safetensors_test.mt` (valid F16/F32
header, metadata, SDXL keys, zero header length, non-object header, unknown
dtype, size mismatch, offset past the data section, overlapping ranges).  A
`/tmp` probe over the three real checkpoints reports **2515 tensors**, ~365 KB
headers, and `arch=sdxl` for CyberRealistic XL/Pony/IL.

Verification: bootstrap fixed point; dev suite **25/0**; `test/mt` **225/0**;
`golden_cli` re-recorded for the new `std list` row; format/lint clean; the
reviewed refactor baseline is now `total_code` **157413**.

### Session 281 — generated stable-diffusion wrapper

Added `bindings/imported/stable_diffusion.binding.json`, which strips `sd_`
from types and functions and `SD_` from constants, and registered
`std.stable_diffusion` in the imported-bindings registry (**30** entries).
The wrapper is the same mechanical facade as `std.stb_image`: prefix-stripped
types/functions, preserved nullable returns, and `str as cstr` string
parameters; `std.c.stable_diffusion` remains the ABI.  `std list` skips
generated wrappers, so the raw module and the wrapper stay out of that catalog.
`examples/stable_diffusion_smoke.mt` now imports the wrapper, so `sdcpp_smoke`
covers the wrapper path end to end.

Verification: `imported-bindings --all --check` **30/30**; wrapper smoke ok.

### Session 282 — post-0.32.0 review fixes

A read-only quality pass over `projects/mtc` (refactor-guard report, `mtc lint`
over the compiler sources, and registry cross-checks) found three defects; all
are fixed.

- **Dead export removed.** `main/check_report.append_program` was the guard's
  only unused export (a wrapper over `append_program_seen`). Deleted; the
  baseline's `dead_exports.unused` is now empty.
- **Fix-engine header corrected.** The doc block listed
  `redundant-ignored-match-binding` twice and omitted `prefer-var-else` and
  `redundant-unsafe`. It now matches `fixable_codes()` (12 rules).
- **`std list` shows every hand-written module.** The text listing only
  iterated `std_catalog.CATEGORY_ORDER`, so the 43 modules with no catalog
  category (`app`, `ecs`, `entity`, `collide`, `physics2d`, `screen`, `replay`,
  `render.*`, `world.*`, `motion.*`, `text.locale`, and hand-written policy
  modules such as `box2d.camera`) were invisible while `std list --json` listed
  all 159. An `Other:` group now follows the ordered categories, and the row
  printer is shared by both loops. This restores README:922's "every
  hand-written module" contract.
- **Baseline reconciliation.** The 0.32.0 release bumped `total_code`
  (156,956 -> 157,417) without refreshing the per-file rows, so the map summed
  to 156,956. The full refresh makes it consistent: `total_code` **157,446**
  (the +29 is the Other group and the shared row printer), unused exports 0.

Verification: dev suite **25/0**; bootstrap fixed point; `strict_c` clean;
`test/mt` **225/0**; `watch_smoke` 100 rebuilds; `golden_cli` **265/265**
(`std-list` re-recorded, the only changed case); `golden_diag` 530 files
(changed 22, unrecorded 4, differ 0); `golden_lint` 669 files (changed 83,
unrecorded 7, differ 0); `format_lint` clean over 917 files; `golden_format`
913 files x 3 modes (changed 87, unrecorded 19, differ 0); `refactor_guard
--check --strict --ratchet` green.

Left as-is after probing: the 45 functions >= 200 lines are flat data tables,
exhaustive dispatch, and IR assembly (baseline-accepted); the guard's
duplication figure is literal-normalized shape duplication, not copy-paste;
the loader's 12-parameter plumbing is contained but purely mechanical; and the
unsafe concentration (analyzer/lowering/c_backend) remains un-gated because
valgrind cannot start on this host without the glibc debuginfo package.

### Session 283 — remove the 2D framework from `std`

Strict revert of the 2026-12-06..10 framework period (`68048aab..1867d47a`).
The work was domain-specific and had grown inside `std`; the four games were its
only callers, so it is removed rather than re-homed.  Pre-period work — the
`tetris` demo, `mtop`, `stress`, every example and the pre-period `std` modules
— is kept.

- **Deleted** 31 framework modules (`app`, `screen`, `world`, `collide`,
  `physics2d`, `replay`; 16 `render/*`; 3 `motion/*`; 4 `world/*`; `text/locale`;
  `raylib/music`), the four game projects (`bounce`, `arena`, `collect`,
  `showcase`), 29 tests, the four game gates, and `docs/game-framework.md` /
  `docs/game-api-parity.md`.
- **Restored to `68048aab^`:** `std/ecs` (join/join3), `component_table`
  (no `reserve`), `input` (digital snapshot), `tween` (no modifiers), `graph`
  (`astar` heuristic `fn`), `raylib/audio` (pre-alias `SoundBank`), and
  `raylib/debug_console`; the pre-period tests and the `tracy_profiler` call
  were restored with them.  The `ComponentTable.release` `live_count` fix and
  the pointer-lifetime doc are kept; `input.any_down` (0.30.1) is kept and the
  framework-only wheel is removed with its callers.
- **Restored the pre-period AI modules** pruned during the framework period:
  `std/goap`, `std/htn`, `std/behavior_tree` and their tests.
- **Removed the framework tooling:** the `[build.atlas]` manifest and
  `mtc assets` frame-table cook; general asset-pack cooking stays.
- **Repaired references:** the conformance alias-shadowing case now imports
  `std.str`; compiler comments no longer name a removed module; the four game
  gates are gone from `tools/gates.sh`.

Verification: bootstrap fixed point; dev suite 25/0; `test/mt` **199/0**;
`strict_c` clean; conformance 83/83; examples 319/0; `golden_cli` 265/265
(only `std-list` / `std-list-json` changed); `golden_diag` 528 files,
`golden_lint` 731, `golden_format` 961 x 3, all 0 differ; `format_lint` 878
files clean; `tetris_smoke`, `packed_assets_smoke`, `hot_reload_smoke`,
`audio_bank_smoke`, `assets_cook`, `ecs_audio_assets_smoke` and `box2d_smoke`
green.  `std list` is **131** hand-written modules (159 - 31 removed + 3
restored AI).  Released as **0.33.0**; see the 0.33.0 section for the artifact and seed.

### Session 284 — generative image std layer and Qwen/Z-Image loading

The pinned engine (`stable-diffusion.cpp` `786ac39`, 2026-12-13) already supports
the requested families, so no pin or new binding was needed.  The engine
advertises day-0 Qwen Image 2.1 (2026-09-20), Qwen Image 2.1 Turbo, and the
2025-12-01 Z-Image line.  Their load recipes are split-component, not
single-checkpoint:

- **Qwen Image 2.1 / Turbo**: diffusion model (safetensors or GGUF) +
  `qwen_image_2.1_vae_bf16.safetensors` + Qwen3-VL-8B text encoder through
  `llm_path`; `llm_vision_path` is the mmproj for editing.  The 2.1 VAE is not
  interchangeable with the earlier Qwen Image or Wan 2.2 VAE.  Turbo: 8 steps,
  CFG 1.0, euler, and the fixed nine-value sigma schedule
  `1.0,0.978453,0.95418,0.926626,0.89508,0.845148,0.704534,0.414568,0.0`.
- **Z-Image / Turbo**: diffusion model (safetensors or GGUF) + FLUX VAE
  (`ae.sft`) + Qwen3-4B through `llm_path`.  Turbo: 8 steps, CFG 1.0, euler,
  discrete scheduler, 512x1024 upstream canvas.

The current C API returns U8 pixels shaped `[channels, width, height]` with
interleaved channels and stride `width * channels`; the older proof's
`[H,W,C]` layout no longer applies.

**Added** two typed modules:

- `std/ml/image_model.mt` — pure metadata: `Family`, `Component`,
  `Components` (`checkpoint`, `split`, `split_with_vision`, `set`, `get`),
  `Sigmas` (the Qwen 2.1 Turbo schedule), and `Sampling` presets for SD1, SDXL,
  Pony V6, Illustrious, Flux, Qwen Image, Qwen Image 2.1/2.1 Turbo, and
  Z-Image/Z-Image Turbo.  It does not link the engine.
- `std/ml/generative_image.mt` — lazy `Session` over `sd_ctx_create`,
  `generate` mapping `Sampling` to the generic context keys
  (`model_path`, `diffusion_model_path`, `vae_path`, `llm_path`,
  `llm_vision_path`, `clip_*_path`, `t5xxl_path`, `taesd_path`,
  `control_net_path`, `sample.*`), owned `Image`/`Images` copies, and
  `save_png` through `stb_image_write`.

`std.ml.safetensors` now detects `qwen_image`, `qwen_image_2_1`, and
`z_image` from the diffusion-model keys.  `std list` is **133** hand-written
modules (159 entries including generated wrappers); only the `std-list` and
`std-list-json` CLI goldens changed.

**Build fix**: `std.stb_image_write` is header-only and previously depended on
raylib for the implementation.  A non-raylib program now gets
`-DSTB_IMAGE_WRITE_IMPLEMENTATION`, and split builds apply it to the data unit
only so the symbols are defined once.

`examples/stable_diffusion_smoke.mt` now loads through the typed session,
checks both Turbo presets, and writes a synthetic PNG.  New tests:
`test/mt/image_model_test.mt` (4 cases) and the Qwen/Z-Image cases in
`test/mt/safetensors_test.mt`.

Verification: bootstrap fixed point; dev suite **25/0**; `test/mt` **200/0**;
`sdcpp_smoke` rc=0; split smoke built 11 objects and ran ok; a no-weights
generation probe returned the engine error `model_path or
diffusion_model_path is required`, and a dummy-path split probe returned
`cannot read model family from '/tmp/missing-dit.safetensors'` (status 7),
proving `diffusion_model_path`, `vae_path`, `llm_path`, `llm_vision_path`, and
`clip_l_path` are recognized context keys; `golden_cli` **265/265** after
re-recording only `std-list`/`std-list-json`; format clean on every touched
file.  `strict_c`, examples **319/0**, `format_lint`, `golden_lint` (changed 4,
unrecorded 2, differ 0), imported bindings **30/30**, the stable-diffusion
rebind check, docs smoke, and `refactor_guard --check --strict --ratchet` after
the reviewed `total_code` refresh (**157287**) are green.

Not done: no Qwen Image 2.1 or Z-Image weights are on this host, so real
end-to-end generation for those families remains an operator test; the typed
layer did not yet expose `model_args` (session 285 adds it), Vulkan is still
unbuilt, and there is still no standalone ggml binding.  See
`docs/generative-image.md`.

### Session 285 — std.image, typed editor inputs, and ImageTea dogfood

Added the reusable image layer and the generation-input surface needed by the
external ImageTea editor.  No engine pin or binding regeneration was needed.

- **`std/image.mt`** — owned interleaved U8 images: PNG/JPEG decode and encode,
  in-memory decode, linear/nearest resize, crop, flip, 1–4 channel conversion,
  grayscale, and thresholding.  `generative_image.Image` is now an alias.
- **Build** — `STB_IMAGE_IMPLEMENTATION` and
  `STB_IMAGE_RESIZE2_IMPLEMENTATION` join the write implementation for
  non-raylib programs (single TU plus `impl_flags` for split builds), and
  `-lm` covers stb_image's HDR math.
- **`std.ml.image_model`** — `LoadOptions` (backend, params/offload, max
  VRAM/RAM, model args, threads, flash attention, VAE direct, TAE preview, LoRA
  mode, embeddings), `Lora`/`Embedding` values, and `Sampling` strength,
  control, LoRA, image-CFG, and distilled-guidance fields.
- **`std.ml.generative_image`** — `load_with`, `generate_with`,
  `GenerationInputs` (`ref_images`, `init_image`, `mask_image`,
  `control_image`), public `tensor_from_image`, cstr arenas for LoRA and
  embedding arrays, and correct tensor retain/free handling.
- **Probe and gate** — `examples/generative_editor_probe.mt` creates synthetic
  images, applies every load/generation option, LoRAs and embeddings, and
  expects the engine's missing-model error.  `gen_editor_smoke` builds and runs
  it with the CPU engine in CI.
- **ImageTea** — the separate `~/Projects/MilkTea/ImageTea` repository now has
  a headless CLI (`generate`) for all target families, img2img/inpainting,
  reference images, LoRAs/embeddings, VRAM/offload options, PNG/JPEG output,
  and JSON sidecars.  It imports only typed `std`; no raw binding calls.  It
  ships `fetch-sdcpp.sh` (pinned engine + ggml into its own `third_party`),
  `build.sh`, and `check-toolchain.sh`; its `docs/mtc-feedback.md` records the
  findings.

Dogfood findings fixed upstream: missing image I/O, stb read/resize link
flags, missing typed load/input/LoRA surfaces.  The remaining ImageTea
milestones are the progress/preview/cancel relay, the safetensors+GGUF model
browser, and the raylib/raygui editor shell.

Verification: bootstrap fixed point; dev suite **25/0**; `test/mt` **201/0**;
`gen_editor_smoke` green; `sdcpp_smoke` green; `strict_c` clean; examples
**320/0**; `golden_cli` **265/265** after re-recording only the `std-list` rows;
`golden_lint` changed 4, unrecorded 4, differ 0; `format_lint` clean;
`refactor_guard --check --strict --ratchet` green after the reviewed
`total_code` refresh (**157308**).  `std list` is **134** hand-written modules
(160 entries).  ImageTea `check-toolchain.sh` is green (check, lint, format, 3
tests, build, version/help); its missing-weight probe reached the engine's
`cannot read model family` error with every option and input applied.  A split
build of the editor probe and of ImageTea also compiles and runs, proving the
stb implementation flags land on the data unit exactly once.

### Session 286 — ImageTea real-weight dogfood

No compiler or std code changed in this pass.  The typed API was exercised with
real weights on the RTX 2080 Ti (11 GB), mostly from
`~/DevTools/ComfyUI/models`; Z-Image Turbo, Flux, and the pixel-art LoRA used
ungated HF mirrors (the official BFL Flux repository is gated).

Validated:

- **SDXL/Pony/Illustrious** checkpoints: T2I; SDXL img2img and inpainting with
  a painted mask; batch 2; JPEG output.
- **Flux.1-schnell**: `flux1-schnell-q4_k.gguf` + FLUX VAE + CLIP-L + fp16 T5,
  `--params-backend "te=cpu"`; 1024², 4 steps, CFG 1, correct in-image text.
- **Qwen Image 2.1 Turbo**: Q4_K_M GGUF diffusion + 2.1 VAE + Qwen3-VL-8B int8
  text encoder, `--offload --max-vram 10`; T2I (correct in-image text),
  reference-image edit (changed the sign from `imagetea` to `milk tea`), and
  RGBA/alpha output (512², 2827 fully transparent pixels preserved in PNG).
- **Z-Image Turbo**: Q4_K_M diffusion + Q4_K_M Qwen3-4B + FLUX VAE; 512×1024,
  8 steps, CFG 1.0, discrete scheduler.
- **LoRA**: `pixel-art-xl` at 1.2 produced a clear pixel-art style; 1.0 with
  CFG 5/8 steps looked photographic.
- **ControlNet**: local `controlnet-union-sdxl-promax` with a canny hint,
  strength 0.8, SDXL checkpoint.

App-side fixes during the pass (ImageTea only):

- The sidecar omitted LoRAs, reference images, control metadata, and most load
  options; it now records loras/embeddings/refs/control fields, format/quality,
  offload/params/backend/VRAM/RAM/model args/threads/LoRA mode, and
  attention/VAE/TAE flags.
- Added `--control-type` and `--control-strength`; the typed `Sampling` already
  had the fields.
- Two ImageTea processes on one GPU concurrently can fail one with `diffusion
  compute failed`; the editor must serialize one active generation per GPU.

Verification: ImageTea `check-toolchain.sh` green after the app changes; every
real run exited 0 and produced a coherent image; the sidecar for the LoRA run
now includes the LoRA path, multiplier, and strength.  Full matrix:
ImageTea `docs/real-model-matrix.md`.  The compiler tree is unchanged from
session 285, so its gates were not re-run for this pass.

### Session 287 — ImageTea rename, Flux, and Qt6 handoff

Renamed the downstream project from ImageGen to **ImageTea** (`~/Projects/
MilkTea/ImageTea`); the package and binary remain `imagetea`.  All project,
compiler-doc, probe, gate, and plan references were updated.

Added the FLUX.1-schnell real-model row: `flux1-schnell-q4_k.gguf` + FLUX VAE +
CLIP-L + fp16 T5 with `--params-backend "te=cpu"`, 1024²/4 steps/CFG 1 produced
correct in-image text.  The official BFL repository is gated; the test used the
ungated `leejet/FLUX.1-schnell-gguf` and `comfyanonymous/flux_text_encoders`
mirrors plus the Comfy-Org FLUX VAE, so no gate acceptance was needed.
ImageTea now includes Flux in its real-model matrix and sample gallery.

Committed ImageTea as `e1fb9b4` (initial headless generator and real-model
validation).  Added `docs/handoff-2026-12-14-qt6.md`: Qt6 6.12.0 environment
facts, the mandatory C-shim design (mtc emits C11; Qt is C++), the
`prepare_qt6_widgets` build path, the minimal offscreen smoke, widget/threading
scope, and the open questions for the next session.

Verification: ImageTea `check-toolchain.sh` green after the rename; compiler
code is unchanged from session 285, so its gates remain the latest proof; the
new docs pass `docs_smoke` and the probe still formats clean.  Session 288
shelved the Qt6 direction and removed the handoff.

### Session 288 — progress relay and the Qt6 decision

**Decision:** ImageTea's editor shell stays on **raylib + raygui**, and Qt6
Widgets is shelved.  Qt has no C ABI, so `std` support would need a
hand-maintained C++ shim, the first non-vendored pkg-config dependency, widget
tests, and LGPL deployment notes — a toolkit surface owned by the compiler repo
for one application.  Raylib 6.2/raygui 5.0 are already vendored, bound, typed,
and covered by the example suite; raylib is the canvas/texture/mask path and
raygui covers the editor controls.  The remaining product risk is IME text
input: the vendored GLFW has no Wayland text-input protocol (X11 uses XIM), so
Vietnamese prompt entry needs XWayland or a different toolkit.  If that becomes
a hard requirement, the escape hatch is an app-owned Qt shim linked through the
existing `compiler_flag`/`link` raw-module surface (session 278) or SDL3 +
cimgui, not a `std` commitment.  `docs/handoff-2026-12-14-qt6.md` was removed.

**Progress relay.**  New `std/ml/image_progress.mt` (no engine link):
`Stage`, `CancelMode` (`immediate`, `after_current`, `reset`), `PreviewMode`
(`none`, `proj`, `tae`, `vae`), `PreviewOptions`, `ProgressOptions`,
`ProgressEvent`, `ProgressSnapshot`, and a heap-backed `ProgressRelay` with a
mutex, a stale-tolerant latest-preview handoff, sequence numbers, stage/step
fields, loading bytes/elapsed, `fraction()`, and sampling-only `eta_seconds()`.
`request_cancel` records a pending mode that the generation callback consumes;
`handle()` exposes an opaque pointer for the engine callback.

`std.ml.generative_image` now registers the relay:

- `Session.enable_progress(relay, options)` (idle context),
  `Session.disable_progress(relay)` (restores console progress with a no-op
  callback), and `Session.cancel(mode)`.
- The engine callback maps stage strings, reads
  `sd_sampling_progress_t`/`sd_loading_progress_t`, copies the first preview
  frame through the now-public `image_from_tensor`, publishes, then forwards a
  pending cancellation to `sd_cancel_generation` outside the relay lock.
- `image_from_tensor` is shared by result batches and preview frames; it copies
  borrowed U8 tensors before the engine releases them.
- `Session` owns the relay handle and detaches it on close; the relay must
  outlive the session.

Sessions 284–287 had left the raw callback untyped; the typed relay is the
prerequisite the editor's worker/UI split was waiting on.

**Surface and tests.**  `std list` is **135** hand-written modules (161 entries);
only the `std-list`/`std-list-json` CLI goldens changed.  New
`test/mt/image_progress_test.mt` covers stage mapping, loading snapshots,
preview handoff/keep, ETA, cancellation round-trips, and begin/reset/context.
`examples/generative_editor_probe.mt` now also checks the tensor→image
round-trip, the raw `sd_generation_progress_t`→`ProgressEvent` mapping (stage,
step time, preview tensor), relay registration/snapshot/cancel/disable, and
keeps the expected engine missing-model error.  `docs/generative-image.md`
documents the relay and the editor doc records the toolkit decision.

Verification: bootstrap fixed point, compiler suite **25/0**; `test/mt`
**202/0**; `golden_cli` **265/265** after re-recording only the `std-list` rows;
`strict_c`, `strict_types` (0 warnings), `format_lint`, and `docs_smoke` green;
examples **320/0**; `gen_editor_smoke` and `sdcpp_smoke` green; split build of
the probe compiled 12 objects and ran; `golden_lint` changed 4, unrecorded 5,
differ 0; `refactor_guard --check --strict --ratchet` green after the reviewed
`total_code` refresh (**157312**).  No real-weight run this session; the model
browser is the next std milestone, and Qt6 stays shelved.

### Session 289 — installer `latest`, GGUF reader, and the model library

**Installer.**  `tools/install.sh` now accepts an optional target:
`./install.sh latest` resolves the newest published GitHub release,
`./install.sh X.Y.Z` installs that release, and no target keeps the old
behavior (an archive installs its bundled version; a source checkout installs
the latest published release).  Fetched archives are downloaded with
`curl`/`wget`, verified against the published `.sha256`, extracted, and
installed by their bundled `install.sh`; `--uninstall` accepts the same targets
without downloading.  `latest` on this host resolves `0.33.0`, confirms the
existing `~/.local/opt/mtc/0.33.0` install, and re-links `current`;
`./install.sh 0.33.0 --prefix <temp> --force` was used to prove the download,
checksum, extract, inner-install, and version-verification path.  README and
the build guide document the target syntax.

**GGUF reader.**  New `std/ml/gguf.mt` reads only the metadata and tensor
descriptors of a GGUF file: magic/version/counts, every metadata scalar or
string (arrays are recorded by element type and count; values are skipped),
tensor names/dims/type/offset, `general.alignment`, and the aligned data start.
It uses a 64 KiB buffered `fs.read_range` reader, caps counts and strings, and
supports GGUF v2/v3.  `tensor_type_name` maps F32/F16/Q4_0...Q8_K/IQ*/BF16/
TQ*/MXFP4/NVFP4/F8 to their ggml names.  It was validated against the host's
real Qwen Image 2.1 Turbo, Z-Image Turbo, Flux.1-schnell, SDXL UNet, and
Qwen3-4B GGUF files (including metadata-free Z-Image/Flux files and a 1680-
tensor SDXL UNet).

**Model library.**  New `std/ml/model_library.mt`:

- `scan(root)` walks `.safetensors`/`.gguf` files, records malformed files in
  `issues`, and never fails on one bad file.
- `ModelInfo` carries path, format, kind (`checkpoint`, `diffusion_model`,
  `vae`, `text_encoder`, `vision_projector`, `tae`, `lora`, `control_net`),
  text-encoder role (`clip_l`, `clip_g`, `t5`, `llm`, `vision`), confirmed
  family, filename hint, raw GGUF architecture, quantization label, tensor
  count, and file size.
- Signatures cover SD1/SDXL/Pony/Illustrious checkpoints and UNets, Flux
  `double_blocks`, Qwen `transformer_blocks`/`txt_in`, Z-Image
  `cap_embedder`/`x_pad_token`, Qwen/FLUX VAEs (`conv1`/`conv2`/`decoder.conv1`/
  `decoder.conv_in`/`encoder.middle`/`quant_conv`), TAE `decoder.layers`, LoRA
  up/down pairs, ControlNet `controlnet_cond_embedding`/`zero_convs`, CLIP/T5/
  Qwen LLMs, and mmproj vision projectors.  `model.diffusion_model.` and
  `diffusion_model.` prefixes are normalized; GGUF `general.architecture`
  supplies `sdxl`/`flux`/`qwen_image`/`z_image` where present.
- `suggest(library, selected)` fills engine `Components` for a checkpoint or
  split diffusion model, picks the matching VAE (FLUX VAE shared by Flux and
  Z-Image; the 2.1 VAE for Qwen 2.1), text encoders by role/family, optional
  vision projector and TAE, and records every guess or missing slot in
  `Bundle.notes`.  `complete` reflects the family-required slots.  Components
  borrow the library's paths, so the `Library` must outlive the bundle.
- `std.ml.image_model` gained `family_name` for UI labels.

**Surface and tests.**  `std list` is **137** hand-written modules (163 entries);
only the `std-list`/`std-list-json` CLI goldens changed.  New
`test/mt/gguf_test.mt` covers metadata/tensor descriptors, v2/v3, alignment,
and rejection; new `test/mt/model_library_test.mt` covers 17 classified fixture
models, one malformed issue, and bundle suggestions for Flux, Qwen 2.1,
Z-Image, SDXL checkpoints, and an SDXL UNet with missing components.
`docs/generative-image.md` documents the model library and GGUF reader; the
editor doc records that the std model-browser layer is done and the app wrapper
and shell remain.

Verification: bootstrap fixed point, compiler suite **25/0**; `test/mt`
**204/0**; `golden_cli` **265/265** after re-recording only the `std-list` rows;
`strict_c`, `strict_types` (0 warnings), `format_lint`, and `docs_smoke` green;
examples **320/0**; `gen_editor_smoke` green; split build of the model-library
probe compiled 15 objects and classified all 28 real host model files; a
real-root classification pass resolved SDXL/Pony/Illustrious checkpoints, Flux/
Qwen 2.1/Z-Image/SDXL diffusion models, both VAEs, CLIP-L/G, T5, Qwen3/Qwen3-VL
LLMs, mmproj, LoRA, ControlNet, and the upscaler unknown; `golden_lint` changed
4, unrecorded 7, differ 0; `refactor_guard --check --strict --ratchet` green
after the reviewed `total_code` refresh (**157320**).

Still open: the published latest remains **0.33.0**, which is installed
locally; the 0.33.0 + progress relay + model library work is on `main` and in
`build/stage2/mtc` / `tmp/mtc-dev`, not published.  A 0.34.0 version bump and
release is the next packaging step once approved; the ImageTea app still needs
its model-library wrapper and browser UI.

### Session 290 — mtc 0.34.0 local release

Bumped `cli_help.VERSION` and the general help banner to **0.34.0**, and
updated `docs/index.html`, the language manual, the LSP plan, `plan-status`,
and the README JSON example.  Built the release with
`tools/release.sh --refresh-seed --install`:

- stage1/stage2 release build, artifact
  `dist/mtc-0.34.0-linux-x86_64.tar.gz`
  (`c380874bb72cf5b688ab3d5a586befd388b6e15275baee7d1ffc16eb09fe3ef7`);
- `release_smoke` green (installed the archive to a clean temporary prefix,
  built and ran a std program, LSP initialize, docs assets/404);
- the bootstrap seed is refreshed to 0.34.0
  (`vendor/bootstrap/linux-x86_64/mtc`), so the next bootstrap starts from the
  new compiler;
- installed locally to `~/.local/opt/mtc/0.34.0`, `current` relinked, and
  `~/.local/bin/mtc version` reports **mtc 0.34.0**; the installed archive's
  `std list` includes `ml.gguf`, `ml.model_library`, and
  `ml.image_progress`.  The archive's bundled installer exercised the new
  target-aware `install.sh` in archive mode.

Oracles: `golden_cli` was re-recorded for the version rows and the two
`std-list` rows (42 lines).  The formatter and lint oracles changed only the
`cli_help.mt` row (the corpus-wide record was discarded to keep the release
diff scoped): format replay `files=956 changed=5 unrecorded=12 differ=0`, lint
`files=727 changed=4 unrecorded=7 differ=0`.

Verification: bootstrap fixed point with the 0.34.0 seed, compiler suite
**25/0**; `test/mt` **204/0**; `golden_cli` **265/265**; `strict_c`,
`docs_smoke`, `format_lint`, and `refactor_guard --check --strict --ratchet`
green (`total_code` **157320**); examples **320/0**; `gen_editor_smoke` green.

Published as **v0.34.0**: the release commit and tag were pushed and the
GitHub release carries `mtc-0.34.0-linux-x86_64.tar.gz` and its `.sha256`.
`install.sh latest` now resolves 0.34.0.  The ImageTea app still pins 0.33.0;
its next change should point `toolchain.env` at 0.34.0 (or
`MTC_BIN=~/.local/opt/mtc/current/bin/mtc`) and add the model-library wrapper.

### Session 291 — mtc 0.34.1: progress callback and std.image archive

ImageTea's first 0.34.0 dogfood pass found two defects:

1. **Progress callback aborted on the first event.**  The outer
   `match take_cancel_request(...)` in `std.ml.generative_image` had only an
   `Option.some` branch.  The compiler did not reject the non-exhaustive match
   and emitted `default: __builtin_unreachable()`; the first `executing` event
   had no pending cancel, so every `--progress` run died with
   `stack smashing detected`.  Restored `Option.none: pass`, made
   `progress_callback` public, and extended `generative_editor_probe` to call it
   with a synthetic event and no pending cancel.  Removing the branch again
   makes the probe abort, so the hard gate covers the regression.
2. **The release archive lacked stb.**  `std.image` includes
   `stb_image.h`, `stb_image_write.h`, and `deprecated/stb_image_resize2.h`;
   an installed compiler resolves vendored headers from its data root, but the
   0.34.0 archive did not carry `third_party/stb-upstream`, so an app build
   failed even with the tree in the app's own `third_party/`.  `tools/release.sh`
   now ships the pinned stb tree in the archive, and `release_smoke.sh` builds
   and runs a `std.image` program from the installed archive.  ImageTea also
   gained `scripts/fetch-stb.sh` (called by `fetch-sdcpp.sh`) and a
   `check-toolchain.sh` header check.

Version **0.34.1**; artifact `dist/mtc-0.34.1-linux-x86_64.tar.gz`
(`d098bd4b80e7e4242e0935d533f7a9ac66bbb3bb86b8ce32b7f0b359ff83cc77`), the
bootstrap seed refreshed, and the archive installed locally.  The release
smoke passed (hello, `std.image`, LSP, docs/assets).  Published as v0.34.1 with
the archive and checksum.

Oracles: `golden_cli` re-recorded the 19 version rows; the formatter and linter
rows changed only for `cli_help.mt` (format `files=956 changed=5
unrecorded=12 differ=0`, lint `files=727 changed=4 unrecorded=7 differ=0`).

Verification: bootstrap fixed point with the 0.34.1 seed, compiler suite
**25/0**; `test/mt` **204/0**; `golden_cli` **265/265**; `strict_c`,
`strict_types` (0 warnings), `format_lint`, `docs_smoke`, and
`refactor_guard --check --strict --ratchet` green (`total_code` **157320**);
examples **320/0**; `gen_editor_smoke` green (and red when the fixed branch is
removed).

ImageTea (pinned 0.34.1): `check-toolchain.sh` green (check/lint/format, 2 test
files with 8 cases, build, empty-root model-browser smoke, no-weights probe);
a real CyberRealistic-Pony 512²/2-step run with `--progress --preview proj`
printed loading/sampling/ETA and 64×64 previews and exited 0; `models` scanned
the 28-file ComfyUI root (checkpoints, Flux/Qwen 2.1/Z-Image/SDXL diffusion
models, both VAEs, CLIP/T5/Qwen LLMs, mmproj, LoRA, ControlNet, upscaler), and
`suggest` produced complete Flux, Qwen 2.1, Z-Image, and SDXL-checkpoint
bundles plus an incomplete SDXL-UNet bundle with the missing-slot notes.  The
app also has `--json` browser output and the progress reporter; the raylib
shell is next.

### Session 292 — ImageTea findings: generic match exhaustiveness, guarded-pointer method calls, raygui list spans

Verifying the three open ImageTea editor-shell findings found all three real;
two are compiler fixes and one is a std wrapper fix.  No release was cut; the
tree stays at **0.34.1** and ImageTea still pins it until the next patch.

1. **Generic scrutinees skipped exhaustiveness.**  `check_match_patterns`
   extracted a case table only for `ty_named`/`ty_imported`; `Option[T]` (and
   every generic variant) is `ty_generic`, so a match with only
   `Option.some` was accepted and codegen emitted `default:
   __builtin_unreachable()`.  This is the compiler-side hole behind the
   0.34.0 progress-callback crash.  `scrutinee_type_name` now also returns
   `ty_generic` names, so the existing prelude arm table diagnoses
   `match on Option is missing cases: none`.  Tests:
   `test_generic_option_match_non_exhaustive_is_flagged` and the exhaustive
   clean counterpart in `semantic_test.mt`.
2. **Guard-bound pointer method calls fell to the `mt_` fallback.**  A guard
   binds the unwrapped success type, but its read keeps the nullable storage
   IR type (host parity; the lowering tests pin this).  Method dispatch used
   that lowered type and emitted `main_mt_get_array(...)`; C rejected it.
   `method_receiver_type` now returns the flow-refined visible type for an
   identifier, matching the host's `infer_expression_type` and the
   `let_else_compare` repro.  The guard-read IR is unchanged, so the
   `test_guards_inside_statements_*`, `test_unannotated_local_*`, and
   `test_iterator_loop_binding_*` lowering oracles still pass.
   Regression: `test_let_else_pointer_method_call_resolves` asserts
   `main_Box_get` and the absence of `main_mt_get`.
3. **`raygui.list_view_ex`/`tab_bar_ex` passed `mt_str*` to `char**`.**  The
   wrappers declared `span[str] as span[ptr[char]]`, which is not a boundary
   conversion.  They now take `span[cstr]` (callers build NUL-terminated
   strings) and cast `.data` to `ptr[ptr[char]]` explicitly.
   Regression: `test_raygui_list_view_ex_uses_cstr_span` asserts the
   `GuiListViewEx` call and `(char**)` cast, and the C backend test loader now
   includes `.` so std imports resolve.

Reviewed baseline refresh: `total_code` 157335 (+15) and duplicated lines
8780 (+24, one new fingerprint); `build.mt`'s unrelated recorded drift was
left untouched.

Verification: compiler suite **25/0**; bootstrap fixed point with the 0.34.1
seed; `test/mt` **204/0**; `strict_c`; `strict_types` 0 warnings/0 pairs;
`conformance` 83/0; `golden_cli` 265/265; `golden_diag` files=525 changed=3
unrecorded=7 differ=0; `golden_lint` files=724 changed=7 unrecorded=7
differ=0; `format_lint` clean; `refactor_guard --check --strict --ratchet`
green; examples 320/0; `split_build` full; `gen_editor_smoke`; LSP valgrind;
box2d; watch soak; headless Neovim.  ImageTea (checked out with the fixes)
passes `mtc check src tests -Werror`, 5 test files, and `mtc build` with
`tmp/mtc-dev`.

Oracles: the changed std/raygui text and the new compiler sources are
digest-keyed changes only; no reviewed behavior rows needed re-recording.

### Session 293 — Mint/Sift/Pulse dogfood: CLI help, std prefixes, ref hints, runner paths

Reviewed the `DOGFOODING-mint-sift-pulse.md` findings against 0.34.1.  All
three project gates pass on the pinned compiler and on this tree.

1. **`mtc run -- ARGS` already worked; the help omitted it.**  `mtc run . --
   --eval "1 + 2 * 3"` forwards the arguments (the shared parser handles `--`
   in run mode), but `mtc run --help` and the command usage did not say so.
   The short usage and full help now show `[-- ARGS...]` and the forwarding
   rule.  The CLI oracle was re-recorded: 51 rows changed, all only the
   `mtc run` usage line.
2. **`std show`/`std doc` rejected the import spelling.**  Names are relative
   to `std/`; `std.vec` resolved to `<root>/std/vec`.  `std_resolve_module`
   now strips an optional leading `std.`/`std/` before resolving.  Covered by
   `test_std_resolve_accepts_std_prefix`.
3. **Reference assignment diagnostics lacked the write hint.**  A `ref[T]`
   binding is immutable, but its target is writable through `read`; the
   `cannot assign to immutable <name>` message now appends
   `write through it with read(<name>) = ...`, narrowed to `ref[T]`/`ptr[T]`
   (not owned/const pointers).  Covered by the hint and clean-form semantic
   tests.
4. **Test failure paths named the generated runner.**  The runner source is
   the test file followed by a synthetic `main`, so line numbers already match
   the original; only the filename was generated.  `mtc test` now rewrites the
   runner basename to the user's test file in assertion and build-error
   details.  Verified with a failing fixture (`fail_test.mt:3`).
5. **Owned-copy read documented.**  A blanket warning would fire on every
   shallow `read(ptr)` of the many Vec/Value aggregates in Mint/Sift/Pulse and
   std; `read` is already the unsafe pointer-read surface.  The language
   manual now states that a read of an aggregate with owned fields aliases
   that storage and must not be released or used after the owner.

Guard-vs-match binding shapes and nullable-pointer match scrutinees are
already documented/intentional; no code changes.  Lint/formatter notes were
confirmed by the full project gates.

Verification: compiler suite **25/0**; bootstrap fixed point; `test/mt`
**204/0**; `strict_c`; `strict_types` 0; `conformance` 83/0; `golden_cli`
265/265 after the reviewed help re-record; `golden_diag` 525 files
changed=3 unrecorded=7 differ=0; `golden_lint` 720 files changed=11
unrecorded=7 differ=0; `format_lint` 890 files clean; `docs_smoke`; examples
320/0; `split_build`; refactor guard green.  Mint, Sift, and Pulse pass their
full `test.sh` gates against the final dev compiler.  (The build-tree
`build/stage2/mtc` binary lacks the installed `bin/mtc`+`std/` layout their
check scripts assume; run project gates with the installed compiler or the
repo-layout dev binary.)

Reviewed ratchet refresh: total_code 157404, duplicated lines 8788, 11 new
fingerprints (7 replaced), five touched compiler files.  No release; the tree
remains 0.34.1 pending 0.34.2.

### Session 294 — mtc 0.34.2 release

Patch release bundling the session 292 compiler fixes (`6b9991fb`) and the
session 293 dogfood CLI fixes (`bbd093a0`):

- generic `Option[T]` match exhaustiveness, guard-bound pointer method
  dispatch via the visible narrowed type, and `raygui.list_view_ex`/
  `tab_bar_ex` `span[cstr]` wrappers;
- `mtc run -- ARGS` help, `std.`-prefixed `std show`/`doc` names, the `read`
  hint for reference writes, test-failure paths rewritten to the user's test
  file, and the owned-copy read documentation.

Version **0.34.2**; docs and plan status updated; CLI oracle re-recorded (19
version rows), formatter/linter `cli_help.mt` rows refreshed, and the bootstrap
seed replaced with the release compiler.  Artifact
`dist/mtc-0.34.2-linux-x86_64.tar.gz`
(13,306,441 bytes, sha256
`4ea8e73e8bf7ff32e3189e9e75b73493ea45f52b7a67dc9ff76e88f3a0d65617`), clean-path
release smoke green (installer, std/hello, std.image/stb, check JSON, LSP
initialize, docs/help/std commands).

Verification: bootstrap fixed point with the 0.34.1 seed; compiler suite
**25/0**; `test/mt` **204/0**; `strict_c`; `strict_types` 0; `conformance`
83/0; `golden_cli` 265/265; `golden_format` differ=0; `golden_lint`
differ=0; `golden_diag` differ=0; `format_lint`; `docs_smoke`; examples
320/0; `refactor_guard`; Mint/Sift/Pulse full gates against the final
compiler.  Published as **v0.34.2** with the archive and checksum; installed
locally via `install.sh latest`.

### Session 296 — mtc 0.34.2 dogfooding findings (20 fixes)

Addressed the 20 defects in the 0.34.2 dogfooding report:

- **`mtc test`:** synthesized runners now live in a system-temp directory
  cleaned up on every outcome, with compiler roots passed via
  `MILK_TEA_MODULE_ROOT`; runner-name rewriting is UTF-8-safe and maps the
  full temp path back to the original file; directory operands resolve an
  ancestor `package.toml` and apply package resolution even without `--locked`;
  test-file parse errors are reported and fail the directory run.
- **Codegen/sema:** proc values keep pointer semantics under `ptr`/`own`/`ref`
  (including generic containers and nullable declarations); `Task`-root proc
  unification handles generic async results, proc specialization naming is
  canonical for prelude `Result`/`Option`, and explicit type arguments go
  through the same coercion path as inferred calls; `static_assert` and
  inline-for `field.type` guards fold through the unified compile-time
  evaluator (const functions, block consts, `sizeof`/`alignof`/`offsetof`);
  type-valued consts are evaluated and usable in annotations and `size_of`;
  single-field struct variant payloads destructure transparently in match;
  `let _ = void_call()` is diagnosed (while discarded guard bindings remain
  legal); `attribute_arg` checks arity/type args and attribute parameter names
  without value inference; top-level non-`public` declarations are enforced
  across module imports, with stdlib/compiler boundary declarations marked
  `public`; `prefer-let` follows `parallel:` bodies; `wrap_const_integer` no
  longer relies on 32-bit-unsafe constant shifts.
- **Stdlib/CLI:** `std.crypto` fixes failure-path leaks and guards
  `sha256_to_str`; `std.stdio.print`/`print_err`/`print_err_line` write
  length-delimited text safely and a `dynamic-format-string` lint rule warns on
  non-literal printf-family formats; `mtc toolchain doctor` is read-only with
  bootstrap hints and `bootstrap_source` stages/verifies before installing;
  relative bare `mtc run -o NAME` resolves `./NAME`; `std list`/`search`
  include generated imported-binding wrappers, and `std doc`/`search`/web docs
  show public declarations only and include type-body fields; help usage
  spacing and the match-scrutinee diagnostic were corrected; manual, testing
  docs, README and skill notes updated.

Verification: bootstrap fixed point; compiler suite **26/0**; `test/mt`
**205/0**; `strict_c`; `strict_types` 0; `conformance` 83/83; `golden_cli`
272/272; `golden_diag` differ=0; `golden_lint` differ=0; `golden_format`
differ=0; `format_lint`; `docs_smoke`; examples **320/0**; `split_build` full;
refactor guard green with reviewed baseline refresh.

Review follow-up (2026-12-15): fixed the six Session 296 polish gaps —
`dynamic-format-string` now fires only through a resolved `std.stdio` /
`std.c.stdio` import alias; `public const T: type` exports through caller
bindings and lowering; top-level `const` initializers validate `attribute_arg`;
`std doc` keeps body indentation, renders enum members, and hides methods of
private types; cleanup defers release `fs.Error`; and the redundant cast at the
runner-name rewriter was removed. Fixed three upstream dogfooding bugs found by
KVTea/PackTea/BundleTea: parenthesized adjacent string literals concatenate
every token, `reinterpret` uses `c_decl` declarators for function-pointer union
members, and cooked `assets.mtpack` files are chmod 0644 before install.
Regression coverage added in `semantic_test`, `module_loader_test`,
`linter_test`, `docs_cli_test`, `asset_pack_test`, and `dogfood_fixes_test`;
CLI `std-doc-struct-fields` golden re-recorded for indentation. Re-verified:
bootstrap fixed point; compiler suite 26/0; `test/mt` 205/0; strict C;
strict-types 0; conformance 83/83; golden CLI 272/272; diag/lint/format
differ=0; `format_lint`; docs smoke; examples 320/0; refactor guard green.

### Session 295 — workspace cleanup: Neovim gate target

The local `SimpleGame` scaffold (10 files, no product surface) was retired from
the MilkTea projects folder; it was also the default target of the Neovim hover
smoke.  `tools/gates.sh` now targets the repository's own
`examples/language_baseline.mt`; the gate still prints the hover probe output
and exits cleanly.  MTop/Veil were renamed to TopTea/PeekTea with matching
GitHub repositories; SilentContact and Pearl remain.

### Session 297 — mtc 0.34.3 release

Patch release bundling the Session 296 dogfooding and review fixes
(`3e9622f9`): the 20 primary compiler/CLI/stdlib findings plus the six Session
296 polish gaps (scoped `dynamic-format-string`, cross-module type consts,
top-level `attribute_arg` validation, `std doc` formatting/visibility, cleanup
error releases) and three upstream defects (parenthesized adjacent strings,
function-pointer `reinterpret` declarators, `assets.mtpack` mode 0644).

Version **0.34.3**; docs and plan status updated; CLI oracle re-recorded (272
rows with version-bearing output updated), formatter/linter `cli_help.mt` rows
refreshed, and the bootstrap seed replaced with the release compiler.  Artifact
`dist/mtc-0.34.3-linux-x86_64.tar.gz`
(13,331,483 bytes, sha256
`f4a2139949340e24488d040592fce6c6573ff12591cfee872b0ddb74559a1039`), clean-path
release smoke green (installer, std/hello, std.image/stb, check JSON, LSP
initialize, docs/help/std commands).

Verification: bootstrap fixed point with the 0.34.2 seed; compiler suite
**26/0**; `test/mt` **205/0**; `strict_c`; `strict_types` 0; `conformance`
83/83; `golden_cli` 272/272; `golden_diag` differ=0; `golden_lint` differ=0;
`golden_format` differ=0; `format_lint`; `docs_smoke`; examples 320/0;
`refactor_guard`; release split build and release smoke.  Published as
**v0.34.3** with the archive and checksum; installed locally via
`install.sh latest`.

### Session 298 — CI repair after 0.34.3

Two CI failures on `main` fixed:

- **Imported bindings:** the 0.34.2 `raygui.list_view_ex`/`tab_bar_ex` fix had
  edited generated `std/raygui.mt` directly.  Updated
  `bindings/imported/raygui.binding.json` to express the `span[cstr]`
  parameters and `unsafe: ptr[ptr[char]]<-text.data` mappings, then regenerated
  `std/raygui.mt` so `imported-bindings --all --check` verifies all 30 wrappers.
- **Split build:** the split-built compiler lives in a temp directory with no
  sibling `std/`, so its `mtc test` runners had no `MILK_TEA_MODULE_ROOT` and
  `module_roots_test` failed.  `tools/split_build.rb` now passes `ROOT` via
  `MILK_TEA_MODULE_ROOT` to child processes, matching the repo-layout compiler
  root.

Verification: `split_build` full ok; `imported-bindings --all --check` 30/30;
`watch_smoke` with 100-cycle soak; CLI oracle 267/267; diag/lint/format oracles
differ=0; LSP conformance 39/39; docs smoke; `strict_types` 0; refactor guard.

### Session 299 — mtc 0.34.4 release

Patch release for the DiskTea v0.2 dogfooding findings:

- **Streaming SHA-256 (`std.crypto`):** added `Sha256` with
  `create`/`is_valid`/`update`/`finalize`/`finalize_str`/`release`, backed by
  OpenSSL `EVP_MD_CTX` create/update/final/free helpers in
  `std/c/crypto_support.h` and `std/c/crypto.mt`.  `sha256_to_str` now shares
  the hex formatter.  `test/mt/crypto_stream_test.mt` pins chunked vs one-shot
  digests, empty updates, block-spanning input, and idempotent release.
- **Sequential file reads (`std.fs`):** added `File` (`is_open`, `descriptor`)
  with `fs.open`, `read_into`, `close`, and `release`, backed by libuv
  `uv_fs_open`/`uv_fs_read`/`uv_fs_close` helpers in `std/c/fs_support.h` and
  matching Linux/Windows wrappers.  `test/mt/fs_stream_test.mt` covers chunked
  reads, EOF, empty buffers, close idempotence, and missing files.
- Version **0.34.4**; docs and plan status updated; CLI oracle re-recorded
  (version-bearing rows), changed `std` and `cli_help.mt` formatter/linter rows
  refreshed, and the bootstrap seed replaced with the release compiler.
  Artifact `dist/mtc-0.34.4-linux-x86_64.tar.gz` (13,333,420 bytes, sha256
  `a324ab480eaad8d8ded863810a614bafa25d909593d54148aa1dceb8307f9165`), clean-path
  release smoke green (installer, std/hello, std.image/stb, check JSON, LSP
  initialize, docs/help/std commands).  Published as **v0.34.4** with the
  archive and checksum; installed locally via `install.sh`.

Verification: bootstrap fixed point; compiler suite 26/0; `test/mt` 207/0;
strict-types 0; conformance 83/83; golden CLI 272/272; golden diag/lint/format
differ=0; format_lint; examples 320/0; refactor guard; release split build and
release smoke.  Streaming crypto and file tests also pass under ASan/UBSan.

### Session 300 — mtc 0.34.5 release

Patch release for the raylib vendored build and newcomer onboarding:

- **Bundled GLFW for vendored raylib (`build.mt`):** `prepare_vendored_raylib`
  compiles raylib's bundled `rglfw.c` with the vendored
  `src/external/glfw/include` headers and `-D_GLFW_X11` into `libraylib.a`;
  stale archives without `rglfw.c.o` are rebuilt, and
  `collect_vendored_link_flags` drops `-lglfw` so a Linux raylib build links
  only `-lm -ldl -lpthread -lrt -lX11` with no system GLFW package.
- **Newcomer Docker image and smoke:** `docker/Dockerfile` (Ubuntu 24.04,
  release installed through `install.sh`, X11/OpenGL development headers),
  `docker/README.md`, and `tools/docker_smoke.sh` cover the documented
  onboarding path plus an optional `--with-raylib` build;
  `docs/build-guide.md` documents the image and Linux raylib prerequisites.
- **Release container smoke:** `tools/release_container_smoke.sh` installs
  `git` and the X11/OpenGL development headers on Ubuntu 24.04 and Arch and
  builds a `std.raylib` package against the on-demand vendored tree.
- Version **0.34.5**; docs and plan status updated; CLI oracle re-recorded
  (version-bearing rows), changed `build.mt`/`cli_help.mt` formatter and
  linter rows refreshed, refactor baseline refreshed for the raylib build
  growth, and the bootstrap seed replaced with the release compiler.  Artifact
  `dist/mtc-0.34.5-linux-x86_64.tar.gz` (13,333,604 bytes, sha256
  `6574b4c8a236756566ac4cd1bb263c15e0a5dd23c055a93890443b94e93013e1`),
  clean-path release smoke green; published as **v0.34.5** with the archive
  and checksum; clean-container smoke passed on Ubuntu 24.04 and Arch
  including the raylib build.

Verification: bootstrap fixed point; compiler suite 26/0; `test/mt` 207/0;
strict-types 0; conformance 83/83; golden CLI 272/272; golden diag/lint/format
differ=0; format_lint; examples 320/0; refactor guard and guard tests; docs
smoke; release split build and release smoke.

### Session 301 — mtc 0.34.6 release

Patch release for the three open 0.34.4 tea-suite dogfooding defects
(SubTea and DiskTea):

- **`match` on named integer constants (`lowering/match.mt`):** integer match
  patterns fold named constants (`ubyte`/`uint`/`int`, local or imported) to
  literal C case labels instead of emitting `static const` variables, and match
  expressions route integer patterns through the same folding path.
- **Mutable `str_buffer[N]` foreign arguments (`lowering/foreign.mt`):** inline
  mapping public aliases resolve to the original addressable lvalue storage
  when a `str_buffer[N] as ptr[char]` argument is a struct field behind
  `ref[T]`, and the direct/simple mapping path applies the same
  `mt_str_buffer_prepare_write` lowering in place instead of passing a
  discarded temporary copy.
- **Literal-brace f-strings (`lexer/lexer.mt`, `ast_formatter.mt`):** the
  format-string scanner opens interpolation only on `#{`, treating literal
  `{`/`}` as text; canonical formatting escapes literal `#{` sequences in
  format text so reformatting cannot create an interpolation.
- Regression coverage: `test/mt/match_const_test.mt` (with
  `test/mt/fixtures/match_consts.mt`), `test/mt/str_buffer_foreign_test.mt`,
  and compiler tests in `lexer_test.mt`, `c_backend_test.mt`,
  `ast_formatter_test.mt`, and `tidy_formatter_test.mt`.
- Version **0.34.6**; docs, plan status, CLI oracle, formatter/linter oracle
  rows for changed sources, refactor baseline, and bootstrap seed updated.
  Artifact `dist/mtc-0.34.6-linux-x86_64.tar.gz` (13,335,546 bytes, sha256
  `767db2b8c5ab9d5288c6ab6e789106f30a89ed879291889802e4b1086b33f6ec`), clean
  path release smoke green; published as **v0.34.6** with the archive and
  checksum.

Verification: bootstrap fixed point; compiler suite 26/0; `test/mt` 209/0;
golden CLI 272/272; golden format/lint/diag differ=0; format_lint; refactor
guard strict ratchet; release split build and release smoke.

### Session 309 — OS-readiness verification and upstream fixes

Confirmed and fixed OS-development findings from the 0.34.6 evaluation:

- **Atomics:** `atomic[T]` now lowers to plain C `T` with `__atomic_*` builtins
  (Clang rejects `_Atomic T*` address arguments and braced initializers); the
  `compare_exchange(expected: ref[T], desired)` lowering now coerces an
  implicit call-site borrow to `&expected` via `coerce_arg_to_ref_bridge`.
  Added implicit-borrow, bool, and global atomic tests; `atomic_test.mt` passes
  under both GCC and Clang.
- **Ordinary-module `external function`:** lowered declarations are collected
  into `ir.ExternalFunction` and emitted as `extern` prototypes in generated C,
  so header-less ABI bridges compile under C11 without implicit declarations.
- **Include hygiene:** removed the prelude-wide `fatal` scan that pulled
  `<stdio.h>` into every program and the unconditional `<string.h>` base
  include; the C backend now emits `<stdio.h>`/`<stdlib.h>`/`<string.h>` only
  when generated helpers need them (release `main() -> int { return 42 }`
  emits only `<stdbool.h>`/`<stdint.h>`). Re-recorded the three `golden_cli`
  cases whose emit-c/lower output changed (`cases=272 differ=0`).
- **Volatile MMIO access:** added built-in `volatile_read(p)` and
  `volatile_write(p, value)` (unsafe; non-null `ptr[T]`/`const_ptr[T]` for
  reads, `ptr[T]` for writes). Lowering emits `__mt_volatile_read/_write`
  calls that the C backend renders as `*(volatile T *)p` loads/stores; docs,
  hover docs, semantic-token highlighting, semantic/lowering/C-backend tests,
  and `test/mt/volatile_test.mt` cover them.
- **Debug null traps restored:** the self-host port had dropped the Ruby
  host's debug-profile `if (p == NULL) mt_fatal("null pointer dereferenced in
  <fn>")` guards. Ported the receiver collection (side-effect-free, non-ref,
  skipping conditional subtrees and call receivers) and added the seven
  archived guard tests to `c_backend_test.mt`.
- **Build split/link:** split builds now pass compile flags (`-nostdlib`,
  `-no-pie`, ...) to the final link driver call like single-unit builds; a
  split freestanding x86_64 kernel now links statically with `--cc clang`.
  `--keep-c` for `--kind static` preserves public symbol linkage.

Verification: dev build; bootstrap stage1→stage2→stage3 fixed point holds;
compiler suite 26 files/0 failed; `test/mt` 219 files/0 failed; atomic tests
under GCC and Clang; freestanding x86_64 kernel builds with only
`<stdbool.h>`/`<stdint.h>` and no undefined symbols (volatile polling loop and
`lock` atomic retained in disassembly); `strict_c` `-Werror` self-build,
`strict_types`, conformance 83/83, `split_build`, `docs_smoke`,
`lsp_conformance` 39/39, `format_lint`, `golden_cli` 272/272, `golden_diag`
differ=0, `golden_lint` differ=0, `golden_format` differ=0, and
`refactor_guard --check --strict --ratchet` ok (baseline refreshed for this
reviewed structural growth).

### Session 311 — low-level language hooks and first-class freestanding builds

Closed the remaining OS-development gaps:

- **Inline asm:** added the unsafe `asm(code)` builtin (string literal only),
  lowered to `__mt_inline_asm` and rendered as
  `__asm__ volatile ("..." ::: "memory")`.  Added semantic/C-backend tests and
  `test/mt/inline_asm_test.mt` (passes under GCC and Clang).
- **Low-level function attributes:** added built-in `@[naked]`, `@[interrupt]`,
  `@[section("name")]`, function `@[align(N)]`, and `@[panic_handler]` with
  analyzer target/argument/signature validation, method-target rejection, and
  duplicate `panic_handler` diagnostics (module-local and cross-module lowering
  error).  The lowering records attributes in `ir.FunctionAttributes` on
  `Program`; the C backend emits GCC/Clang prefix attributes including
  `noinline`/`used` for section/align placement so definitions are not inlined or
  dropped.  Attribute-bearing functions are seeded into reachability so ISR/boot
  stubs survive even when only reached by hardware or linker entry.
- **Panic handler:** `Program.panic_handler` replaces libc `mt_fatal`/
  `mt_fatal_str` bodies with calls to the user handler followed by
  `__builtin_trap()`, suppresses `<stdio.h>`/`<stdlib.h>` for those helpers, and
  is seeded into reachability.  Generated C for a panic-handler program with
  bounds checks uses only `<stdbool.h>`/`<stdint.h>`/`<stddef.h>`.
- **Freestanding build support:** `--freestanding` and `--linker-script PATH`
  CLI flags plus `package.toml` `[build]` keys `freestanding`,
  `linker_script`, `sources` (extra `.c`/`.S` inputs), and `compiler_flags`
  (compile vs `-L`/`-l`/`-Wl,` link classification).  Single-unit and `--split`
  builds both apply `-ffreestanding -fno-stack-protector -fno-pie -fno-pic
  -fno-asynchronous-unwind-tables` and `-nostdlib -nostartfiles -no-pie`, link
  extra sources and `-Wl,-T,<script>`; split object cache keys include the
  freestanding flag and binary cache is disabled for customized native options.
  `<stddef.h>` is now a base generated include (freestanding compiler header)
  fixing `NULL`/`size_t` in generated helpers without hosted headers.  CLI help
  and `docs/build-guide.md`/language docs updated; `golden_cli` re-recorded.
- **Tests:** added validation/codegen/package-manifest tests, inline-asm test,
  and updated CLI golden expectations.  Noted limitations in docs: `asm` is a
  raw template without operand constraints (use `.S` sources or naked stubs for
  complex sequences), section/align attributes target top-level functions (not
  module globals), and x86_64 `@[interrupt]` requires the compiler handler ABI
  (GCC additionally needs `-mgeneral-regs-only`).

Verification: bootstrap fixed point holds; compiler suite 26/0; `test/mt`
220/0; a package with `freestanding = true`, `linker_script`, `sources =
["boot.S", "shim.c"]`, `compiler_flags = ["-mno-red-zone"]`, `asm`, `@[naked]`,
`@[section]`, `@[align]`, `@[panic_handler]`, atomics, volatile MMIO and bounds
checks built statically with zero undefined symbols under Clang and GCC,
release/debug/`--split`/`--verify-ir`, and object inspection showed `.text.boot`
and `.text.stub` placement; `strict_c` `-Werror`, `strict_types`, conformance
83/83, `split_build`, `lsp_conformance` 39/39, `docs_smoke`, `format_lint`,
`golden_cli` 272/272, `golden_diag`/`golden_lint`/`golden_format` differ=0, and
`refactor_guard --check --strict --ratchet` ok (baseline refreshed for reviewed
structural growth).

### Session 312 — booted OS dogfooding and ASM heredoc highlighting

VT-x/KVM became available on the host (QEMU 11.1.3, `/dev/kvm`, EPT `Y`), so
the freestanding osproj kernel was booted rather than only statically linked:

- **Multiboot boot route:** QEMU's `-kernel` Multiboot loader accepts only
  ELF32/EM_386, while the package links ELF64. Added a `.code32` entry stub to
  `boot.S` that builds 8-byte-entry identity page tables (first 2 MiB), enables
  PAE/long mode, and jumps to `.code64` calling `main`; linked ELF64 is
  converted with `objcopy -O elf32-i386` before booting. Noted in
  `docs/build-guide.md` alongside the GRUB2 alternative.
- **Runtime smoke coverage (Clang + GCC):** with `freestanding = true`,
  linker script, `sources = ["boot.S", "shim.c"]`, and
  `compiler_flags = ["-mno-red-zone", "-mgeneral-regs-only"]`, the kernel
  printed `BOOT` / `TESTS OK` over COM1 and exercised atomic
  store/load/add/compare_exchange, volatile global and VGA MMIO accesses,
  heredoc inline asm and `@[naked]`, `@[panic_handler]`, bounds-checked array
  access, `@[interrupt]` via an IDT software `int $0x21`, and packed structs.
  Passed release, `--profile debug --debug-guards`, `--split`, and strict
  Clang `-Werror`. A panic build triggered a bounds check and printed
  `PANIC:array index out of bounds` through the user panic handler.
- **Inline asm percent escaping fix:** writing natural GAS registers
  (`%edi`, `%eax`) in `asm(...)` failed C compilation because extended asm
  parsed `%e` as an operand. Added `c_inline_asm_literal`/`c_string_literal_impl`
  so Milk Tea's raw template escapes literal `%` to `%%` when emitting C; `%`
  has no placeholder meaning because the syntax has no operand constraints.
  Extended `c_backend_test` (also covers the heredoc form) and
  `test/mt/inline_asm_test.mt`.
- **ASM heredoc highlighting:** added vendored x86-64 grammar
  `bindings/vscode/syntaxes/asm.tmLanguage.json` (`source.x86asm`), VS Code
  package language `milk-tea-asm`, `<<-ASM` / `c<<-ASM` heredoc rules in
  `milk-tea.tmLanguage.json`, snapshot/compare grammar maps, and `ASM` in the
  LSP `scan_heredoc_embedded_tag` list. Verified TextMate tokenization emits
  `meta.embedded.block.asm.milk-tea` with register/mnemonic/comment scopes.
  Updated README, language manual/design, build guide, VS Code README, and
  `asm` hover docs; documented `-mgeneral-regs-only` for both GCC and Clang
  (`-Wexcessive-regsave` on handlers that call helpers) and warned not to put
  `ret`/`iretq` in `asm` inside non-naked functions (caught by the debug build
  of the smoke kernel when a `@[section]` helper wrongly included `ret`).

Verification: bootstrap fixed point (`stage2.c == stage3.c`) with compiler
tests 26/0 and `test/mt` 220/0; `inline_asm_test`/`atomic_test`/`volatile_test`
pass under GCC and Clang; `lsp_conformance` 39/39; `strict_types` 0 warnings;
`docs_smoke` ok;
`golden_cli` 272/272 (differ=0); `golden_diag`/`golden_lint`/`golden_format`
differ=0; `format_lint` 897 files clean; `refactor_guard` baseline refreshed.

### Session 313 — mtc 0.34.7 release

First OS/kernel support release, bundling the OS-readiness fixes (Session 309),
the low-level language hooks and first-class freestanding builds (Session 311),
and the booted QEMU/KVM dogfooding plus ASM heredoc highlighting (Session 312):

- **Language/runtime hooks:** GCC/Clang-compatible `atomic[T]` (`__atomic_*`
  over plain C `T`, implicit-borrow `compare_exchange`), ordinary-module
  `external function` prototypes, `volatile_read`/`volatile_write` MMIO
  accesses, `asm(...)`/`<<-ASM` inline assembly with literal `%` escaping, and
  `@[naked]`/`@[interrupt]`/`@[section("...")]`/function `@[align(N)]`/
  `@[panic_handler]` lowering with analyzer validation and reachability
  seeding.  Debug null-pointer traps and split-link compile flags restored;
  hosted-header include hygiene and `<stddef.h>` base include.
- **Freestanding build system:** `--freestanding` and `--linker-script PATH`
  CLI flags; package.toml `[build]` keys `freestanding`, `linker_script`,
  `sources` (extra `.S`/`.c` inputs), and `compiler_flags` (compile vs link
  classification); single-unit and `--split` freestanding flags, extra sources,
  linker script, cache-key separation, and disabled binary caching for
  customized native options.  `@[panic_handler]` replaces libc-backed
  `mt_fatal` helpers with handler calls plus `__builtin_trap()`.  Documented
  `-mno-red-zone`, `-mgeneral-regs-only`, QEMU's ELF32 Multiboot requirement,
  the 32-bit long-mode entry trampoline, and the non-naked `asm` epilogue rule.
- **Editor/docs:** vendored x86-64 `source.x86asm` VS Code grammar, embedded
  `milk-tea-asm` heredoc language for `<<-ASM`/`c<<-ASM`, LSP semantic-token
  embedded tag, updated language manual/design/README/build guide/hover docs.
- **Dogfooding:** a freestanding Multiboot kernel with linker script,
  `boot.S` 32-bit long-mode trampoline, and shim was booted under QEMU 11.1.3
  with KVM and exercised atomics, volatile global/VGA MMIO, heredoc asm and
  `@[naked]`, bounds checks, `@[interrupt]` via software `int $0x21`, and
  `@[panic_handler]`; release/debug/split/strict-Clang and GCC builds passed,
  and a bounds panic printed `PANIC:array index out of bounds`.
- Version **0.34.7**; docs, plan status, CLI oracle (272 cases), changed
  formatter/linter oracle rows, refactor baseline, and bootstrap seed updated.
  Artifact `dist/mtc-0.34.7-linux-x86_64.tar.gz` (13,366,786 bytes, sha256
  `16f3f6c0d4ae90d7d84da3fbf34677037354797e087cbb9a9ed3372681647469`), clean
  path release smoke green; installed locally and tagged as **v0.34.7**.

Verification: bootstrap fixed point with feature commit; compiler suite 26/0;
`test/mt` 220/0; inline asm/atomic/volatile tests pass under GCC and Clang;
lsp_conformance 39/39; strict_types 0 warnings; docs_smoke ok; golden CLI
272/272; golden format/lint/diag differ=0; format_lint clean; refactor guard
strict ratchet; release split build and release smoke.

### Session 314 — target profile, exported symbols, and std freestanding shims

Second OS-support slice on top of 0.34.7:

- **Target profile:** added `projects/mtc/src/mtc/target.mt` and the
  `x86_64-unknown-none` target profile via CLI `--target TARGET` and
  package.toml `[build] target`.  The profile implies freestanding, adds
  `-mno-red-zone` through the shared compiler-flag vector (so single-unit,
  `--split`, and object-cache keys agree), and is rejected for wasm.  Unknown
  target names are rejected by the CLI and manifest parser.
- **Exported C symbols:** added top-level function attributes `@[export]`
  (external C linkage using the normal module-prefixed symbol) and
  `@[link_name("name")]` (external C-ABI forwarding wrapper with the requested
  symbol name).  Both are validated, seeded in reachability, and documented;
  `@[link_name]` rejects methods/generics and combination with
  `@[naked]`/`@[interrupt]` (use `@[export]` there).
- **Freestanding C backend runtime:** threaded a freestanding generation mode
  into the C backend.  Without `@[panic_handler]`, `mt_fatal`/`mt_fatal_str`
  now emit trap-only helpers with no `<stdio.h>`/`<stdlib.h>`/libc references;
  `<string.h>` is replaced by explicit prototypes for the C ABI memory symbols;
  freestanding builds pass `-fno-builtin`.  `--freestanding` / target builds now
  link with zero undefined symbols without a panic handler or C shim.
- **stdlib shims (`std.rt`, `std.arch.x86_64`):** added pure-MilkTea
  `std.rt` exporting standard C ABI symbols (`memcpy`, `memmove`, `memset`,
  `memcmp`, `strlen`) via `@[link_name]`, plus `std.c.x86_64` +
  `std/c/x86_64_support.h` and the `std.arch.x86_64` wrapper for port I/O,
  `cli`/`sti`/`hlt`/`pause`, `lidt`/`lgdt`/`ltr`, IDT installation, CR3,
  RDMSR/WRMSR, `rdtsc`, and I/O wait.  The QEMU smoke kernel now uses only
  `boot.S` + `src/main.mt` (no package `shim.c`), imports `std.rt` and
  `std.arch.x86_64`, exports `kernel_main` via `@[link_name]`, and still
  exercises atomics, volatile VGA MMIO, heredoc asm, `@[interrupt]`, bounds
  checks, and panic handling under Clang and GCC release/split/debug/strict
  builds with zero undefined symbols and only freestanding headers + the std
  x86_64 support header in generated C.

Verification: bootstrap fixed point; compiler suite includes new
export/link_name, freestanding codegen, and manifest-target tests; `test/mt/rt_test.mt` passes under GCC and Clang;
shimless QEMU/KVM kernel boots (`BOOT` / `TESTS OK`) under Clang and GCC and
with `--split`; default trap panic build links without libc and exits via the
fault path; golden CLI/format/lint refreshed for the new `--target` help and
changed sources. Clean feature-tree verification: bootstrap fixed point;
compiler suite 26/0; `test/mt` 212/0; format_lint 899 files clean; refactor
guard strict ratchet.

### Session 315 — mtc 0.34.8 release

Second OS/kernel support release, bundling the session 314 target/export/runtime
work on top of 0.34.7:

- **Target and symbol surface:** `--target x86_64-unknown-none` and
  `[build] target` bare-metal profile, `@[export]` / `@[link_name("...")]`
  top-level function attributes with validation and reachability seeding, and
  documented C ABI/linkage behavior.
- **Libc-free freestanding codegen:** trap-only `mt_fatal` helpers when no
  `@[panic_handler]` is declared, explicit runtime memory-symbol prototypes
  instead of `<string.h>`, and `-fno-builtin` in freestanding compile flags.
- **Standard-library shims:** `std.rt` (pure MilkTea `memcpy`/`memmove`/`memset`/
  `memcmp`/`strlen`) and `std.arch.x86_64` + `std.c.x86_64`/
  `std/c/x86_64_support.h` (port I/O, `cli`/`sti`/`hlt`/`pause`,
  `lidt`/`lgdt`/`ltr`, IDT installation, CR3, MSR, `rdtsc`, I/O wait).  The
  QEMU smoke kernel uses only `boot.S` and `src/main.mt` with no package
  `shim.c`, zero undefined symbols, and passes Clang/GCC release, split,
  debug, strict, and default-trap panic builds.
- Version **0.34.8**; docs, plan status, CLI oracle (272 cases), changed
  formatter/linter oracle rows, refactor guard, and bootstrap seed updated.
  Artifact `dist/mtc-0.34.8-linux-x86_64.tar.gz` (13,377,467 bytes, sha256
  `e305821976552ad1686814c901a1ca4471db29ddcb7381a3efbbd84096299ea7`), clean
  path release smoke green; installed locally and tagged as **v0.34.8**.

Verification: bootstrap fixed point; compiler suite 26/0; clean feature-tree
`test/mt` 212/0; `test/mt/rt_test.mt` under GCC/Clang; `format_lint` 899 files
clean; golden CLI 272/272; format/lint/diag differ=0; refactor guard strict
ratchet; release split build and release smoke.

### Session 316 — data placement, external symbols, and no-main QEMU dogfooding

Third OS compiler slice on top of 0.34.8, closing data/symbol placement and
entrypoint gaps found in the OS-readiness review:

- **Data declaration attributes:** module-level `var` and storage `const`
  accept `@[section("...")]`, `@[align(N)]`, `@[used]`, `@[export]`, and
  `@[link_name("...")]`.  `ir.DataAttributes` (carried in
  `Program.data_attributes`) drives C emission of `section`/`aligned`/`used`,
  external linkage for export/link_name, and `__attribute__((alias(...)))`
  C aliases for exact symbol names; the original module-qualified definition
  keeps internal references.  In `--split` builds, attributed constants are
  declared `extern` in the shared header and defined once in the data unit.
  `@[used]` also applies to top-level functions (retaining definitions and
  seeding reachability), and attributed constants are seeded through
  constant pruning.  Analyzer validation covers argument shapes and rejects
  function-only attributes on data and data attributes on `external var`.
- **External variables / linker symbols:** added ordinary-module
  `external var name: T [= c"symbol"]` declarations (`ir.ExternalGlobal`),
  emitted as `extern` C prototypes with exact/mapped symbol names.  Same-module
  references, assignment targets, `ptr_of`/`const_ptr_of`, and cross-module
  `alias.name` reads/writes resolve to the bare/mapped symbol; parser,
  formatter, sexpr, and debug-AST carry var attributes and the external flag.
  Freestanding executable builds no longer require a hosted C `main`, so boot
  assembly can enter directly through `@[link_name]`/`@[export]` symbols.
- **Committed QEMU dogfooding:** added `test/os/qemu-kernel` (package.toml,
  boot.S, linker.ld, console/abi/main modules) and `tools/qemu_os_smoke.sh`.
  The no-main kernel's boot.S enables long mode using Milk Tea-owned page
  tables and stack (`@[link_name]` aliases to aligned `array` globals in
  `.bss.page_tables`/`.bss.stack`), then exercises `std.rt`, atomics, volatile
  VGA MMIO, heredoc asm/`@[naked]`, `@[interrupt]` via IDT, bounds checks,
  unreferenced `@[used]` rodata/data markers in custom sections verified
  through linker symbols, exported vars, and same-module plus cross-module
  `external var` reads/writes (including assembled `.data` symbols).  The
  script asserts zero undefined symbols, no generated C `main` symbol, and
  expected status/data symbols, then checks `BOOT` / `TESTS OK` over COM1
  under QEMU/KVM (or TCG fallback).  It supports GCC/Clang, release/debug
  profiles, and `--split` (multi-unit kernel + data unit).
- **Docs/tests:** documented storage attributes, aliases, external vars/linker
  symbols, and no-main freestanding entrypoints in the language manual,
  language design, README, and build guide; added parser, semantic, and
  C-backend tests (including imported `@[used] const`, const aliases, and
  cross-module mapped external vars).

Verification: bootstrap fixed point; compiler suite 26/0; merged `test/mt`
221/0; `format_lint` 943 files clean; golden CLI 272/272; format/lint/diag
differ=0; refactor guard strict ratchet; `-Werror` compiler self-build; QEMU
smoke passes `BOOT` / `TESTS OK` under GCC/Clang, release/debug, `--split`,
and KVM/TCG with zero undefined symbols and no generated C `main`.

### Session 317 — cc-style module compilation units

First compiler-codegen slice of the cc-style compilation proposal on top of
0.34.8.  The frontend still loads/checks/lowers one whole-program IR (no
serialized `.mti` interfaces yet), but C emission/build is now true per-module
object compilation:

- **Self-contained module units:** `--split` no longer emits a shared
  `mtc.h`/`data.c`.  New `c_backend/units.mt` partitions declarations by
  owning module (root first), computes each unit's closed set of referenced
  C declarations/types/symbols, and emits one complete C translation unit per
  unit.  Non-owned function bodies are cleared and non-owned global/attributed
  constant initializers are replaced with typed zero placeholders so backend
  pre-scans/collectors never leak dependencies from another unit.  Shared
  naming tables are installed once per generation (`install_naming_maps`) so
  single-file and unit `c_type` spellings agree.
- **Per-unit data ownership:** plain constants become TU-local `static const`
  copies in referencing units; attributed constants and mutable globals have
  one storage definition in the owning unit (with the `@[link_name]` alias
  there) and `extern` declarations in consumers.  Static assertions live in
  their owning unit.  The root unit receives `*_IMPLEMENTATION` binding flags.
- **Cache isolation:** the per-TU key is the unit's own generated source plus
  shared compiler/flags metadata (no program-wide header text).  A private
  helper/type or body edit recompiles one unit; a public signature/layout edit
  recompiles only referencing units; identical rebuilds reuse all objects.
- **Libraries:** `--split` now supports `--kind static` (objects archived with
  `ar rcs`) and `--kind shared` (`-fPIC` units linked `-shared`).  Library
  reachability retains every `public` function; executable builds keep the
  entrypoint-rooted pruning.  WASM still rejects `--split`.
- **Collector hardening:** task-type collection now recurses through function,
  nullable, tuple, and imported-type arguments (needed when a unit's own
  closure mentions `Task[T]` only inside a struct/signature type); enum,
  static-assert, and type-alias IR carry source modules for ownership.
- **Tests/docs:** added C-backend tests for self-contained unit closures,
  private-declaration isolation, single-owner data/extern layout, and library
  public retention; `tools/split_build.rb` adds 3-module cache-isolation checks
  (body/private edit `[2,1]`, public layout change `[1,2]`) and static-archive
  retention; docs updated without changing CLI help/goldens.  Single-file
  output remains the default reference/fixed-point path; default flip, real
  per-module frontend compilation/interfaces, and header-hidden visibility are
  the next cc-style phases.

Verification: bootstrap fixed point; compiler suite 26/0; `test/mt` 221/0;
`format_lint` 944 files clean; golden CLI 272/272; format/lint/diag differ=0;
refactor guard strict ratchet; `-Werror` compiler self-build; full
`tools/split_build.rb` gate (split-built compiler + both suites + cache and
archive cases); `watch_smoke`; conformance 83/83; QEMU split boots pass
GCC/Clang, release/debug, and KVM/TCG with `BOOT` / `TESTS OK`, zero undefined
symbols, and no generated C `main`.


### Session 318 — default object builds and library ABI visibility

Second cc-style slice, making native module-object compilation the default and
tightening the library symbol boundary while the frontend remains whole-program:

- **Object mode is the default:** `BuildOptions.split` defaults on for native
  `build`/`run`/`watch`; `--split` remains accepted as the explicit spelling.
  New `--single-file` selects monolithic C for the fixed-point proof, single-C
  debugging, and WASM (which automatically falls back to single-file).  Object
  builds announce `split: ...` unless quiet; `run` suppresses the build line so
  program stdout stays clean (`build_driver.build` gained `announce_split`).
- **Bootstrap/cache semantics:** `tools/bootstrap.sh` default fixed-point
  stages now pass `--single-file` alongside `--keep-c`, while split stage
  builds still use `--split`; stage 1 remains compatible with the old seed.
  `--keep-c PATH` writes a module unit tree in object mode and one file with
  `--single-file`.  Native object builds rely on the per-TU object cache;
  `--single-file` keeps the finished-binary program cache.
- **Public data ABI:** `ir.Constant` and `ir.Global` gained `public_export`
  (populated from AST visibility in lowering and preserved by proc renumbering).
  Library builds (`export_public`) retain public functions, constants, and
  variables: public constants/vars get an external definition in their owning
  unit and `extern`/reference declarations in consumers; executable builds
  keep TU-local `static const` copies.
- **Shared-library visibility:** in multi-unit `--kind shared` builds,
  non-public helper functions, plain private globals, and private attributed
  constants carry `__attribute__((visibility("hidden")))` in prototypes and
  definitions; `public` declarations and `@[export]`/`@[link_name]` symbols
  remain default-visible.  Private helpers no longer leak into `nm -D` output.
- **CLI/harness/docs:** updated build/run/watch help and usage, re-recorded
  golden CLI (272 cases; split-stat and `[cached]` run-marker normalization),
  updated README, build guide, performance, bootstrap design, and language
  manual.  `tools/split_build.rb` compares explicit `--single-file` against
  `--split`, asserts public constants/vars/functions in static archives and
  shared objects, and checks private symbols stay out of `nm -D`;
  `tools/watch_smoke.rb` and `tools/qemu_os_smoke.sh` now exercise the default
  object path (QEMU also keeps `--single-file`).
- **Tests:** added C-backend tests for exported public library constants,
  private constant/helper/data visibility, consumer `extern` declarations, and
  absence of hidden attributes in executable builds.  Per-module frontend
  compilation with serialized `.mti` interfaces remains the next cc-style
  phase.

Verification: bootstrap fixed point; compiler suite 26/0; `test/mt` 221/0;
`format_lint` 944 files clean; golden CLI 272/272; format/lint/diag differ=0;
refactor guard strict ratchet; `-Werror` compiler self-build; full
`tools/split_build.rb` gate; `watch_smoke` default-object loop; conformance
83/83; QEMU smoke passes KVM/TCG in default object and `--single-file` modes
(GCC/Clang, release/debug) with `BOOT` / `TESTS OK`, zero undefined symbols,
and no generated C `main`; packed-assets and hot-reload shared plugin smokes
build in default object mode.


### Session 319 — serialized module interfaces and per-module lowering

Third cc-style slice, closing the frontend/interface gap:

- **Serialized `.mti` interfaces:** new `loader/interface.mt` builds a
  canonical per-module interface from an analyzed source file: imports,
  declaration surface with ordinary runtime function/method bodies replaced by
  `pass` (generic functions, generic-receiver methods, `const` functions, and
  compile-time `type` bodies stay verbatim), ABI signatures, constants, enum
  members, and computed aggregate layouts (struct/union/variant sizes,
  alignments, packed/align metadata, field offsets).  `.mti` files use a
  line-oriented `MTI 1` header (`module/path/source/digest/kind/dep` + `abi=`,
  `layout=`, `field=` records) followed by `--source--` and the canonical
  interface source rendered through the AST formatter's new
  `format_interface_source_file` (which preserves `private` field markers).
  `interface_store.mt` writes `<cache root>/interfaces/<module>.mti`
  atomically and reads them back.
- **Independent per-module lowering:** `lowering/driver.mt` gained
  `lower_checked_with_interfaces` / `_persist`.  It serializes every module
  interface, parses/checks the interface source into dependency analyses (with
  cycle-aware forward/two-pass checks matching the loader's phases), and
  lowers each module with its own full analysis plus interface analyses for
  every other module (swapping the target slot and loaded module per pass).
  Program-wide return/async/prelude tables are built from the interface
  analyses; final fragment assembly/order stays shared so whole-program and
  independent lowering produce identical C.  On cache-enabled builds, matching
  cached interfaces (source hash + interface digest) are read from disk and
  reused instead of regenerated; `--no-cache` skips cache reads.
- **Incremental invalidation:** `ModuleCacheEntry` stores an interface digest
  and snapshots direct dependencies' interface digests.  `module_needs_rebuild`
  accepts a kept analysis when dependency interface digests match even if the
  dependency analysis version moved, so an implementation-only edit
  re-analyzes just that module while signature/layout/constant/generic-body
  edits cascade.  Tests cover both body-only reuse and interface-visible
  constant invalidation.
- **WASM object linking:** removed the wasm single-file fallback; default wasm
  builds now compile each unit with `emcc -c` into per-unit objects, reuse the
  per-TU object cache (key includes `wasm`), and link objects with Emscripten's
  shell/preload/link flags.  `--single-file` remains the reference wasm path.
- **Optional runtime-helper deduplication:** added `--shared-runtime`
  (`--dedup-runtime` alias) for object builds.  `c_backend` gained
  `shared_runtime_helpers`/`extern_helpers` modes plus
  `generate_c_split_with_shared_runtime`: units emit external prototypes for
  `mt_fatal`, `mt_fatal_str`, `mt_str_index`, and `mt_str_concat`, while a
  generated `runtime.c` provides the single external definitions.  `build.mt`
  writes/compiles/links the runtime object like a unit (rejected for
  `--single-file` and freestanding builds).
- **Tests/tooling/docs:** added `projects/mtc/test/interface_test.mt` (layout,
  constant, generic-body and stub-body roundtrip; source/digest invalidation;
  store write/read; standalone interface check; whole-vs-independent lowering
  C parity); `tools/split_build.rb` adds a `--shared-runtime` keep-c/symbol
  check; `tools/wasm_smoke.rb` now exercises default object-mode wasm builds;
  updated help/usage strings and golden CLI for `--shared-runtime`, README,
  build guide, performance, plan status, and refactor baseline.


### Session 320 — incremental `.mti` frontend loading, per-module unit-C cache, generic layouts, shared helper families

Closes the remaining cc-style caching/frontend gaps and extends helper
deduplication:

- **Fresh-process interface frontend cache:** `loader/module_loader.mt`
  gained `LoadedModule` metadata (`source_hash`, `interface_only`,
  `uses_format_sink`) and `check_program_with_interface_cache`.  On
  cache-enabled builds, unchanged modules whose `.mti` path and source hash
  match are parsed/checked from the stored interface declaration source instead
  of their full implementation source; full source is used whenever the `.mti`
  is missing/stale, and interface-visible edits cascade through digests.
  `lowering/driver.mt` reuses `LoadedModule.source_hash` for interface keys and
  validates cached `.mti` paths.
- **Persistent per-module generated C unit cache:** `build_cache.mt` adds
  `<cache root>/unit-sources/` entries keyed by compiler identity, profile/
  guards, library/freestanding/target/linker-script flags, shared-runtime mode,
  platform, root module, include headers, all interface digests, module
  path, and original source hash.  `SplitUnit` records newline-delimited
  external symbol metadata and a parallel-helper flag; cache-enabled split
  builds seed public APIs of changed modules and include placeholder unit views
  for cached modules outside the hybrid reachability walk
  (`generate_c_split_cached`), substitute cached unit C sources for unchanged
  modules without emitting them, validate
  cached surfaces against the freshly lowered hybrid IR (missing symbols require
  regeneration; generated-unit collisions with cached symbols trigger a full
  reload/rebuild fallback), and persist generated units only after successful
  builds.  Build/watch flows compute the plan, reuse hits, force `-luv`/uv
  includes for cached parallel units, and handle fallback retry.  Compiler
  identity is memoized per process so watch rebuilds reuse the hash and stay
  inside the RSS/FD envelope.
- **Generic/opaque interface layouts:** interface metadata now resolves
  concrete generic struct/variant forms (including `Option[T]`, `Result[T,E]`,
  user generic structs/variants, nested type arguments, and prelude variants)
  by substituting declared type parameters, treats opaque declarations/fields
  as pointer-sized, and emits concrete `layout=`/`field=` records for generic
  instances found in signatures/fields/constants/aliases.  Tests cover
  `Box[int]`, `Outcome[str]`, `Outcome[int]`, `Option[int]`, and an opaque
  field layout.
- **Extended shared runtime helpers:** `--shared-runtime` now externalizes
  `mt_str_slice`, all `mt_format_*` helpers, `mt_async_alloc/free`, builtin
  callbacks, foreign-cstr temporaries, entry-argv helpers, `mt_str_equal`, and
  parallel/task helpers (`mt_parallel_for`/`spawn_all`/`detach_run`/`detach_join`)
  in addition to the four core helpers; units emit prototypes and type
  declarations only for helpers they use, and symbol/runtime checks cover the
  extended families.  Type-specialized helpers (span-slice, struct/variant
  equality, checked index helpers) remain unit-local inline helpers.
- **Tests/tooling/docs:** expanded `projects/mtc/test/interface_test.mt`
  (interface loader flag/cache path, concrete generic/opaque layout metadata,
  unit-source cache roundtrip/key mismatch), extended
  `tools/split_build.rb` shared-runtime checks and kept quick/full gates;
  updated README, build guide, performance, plan status, and this ledger.


### Session 321 — build-plan introspection and incremental cache correctness fixes

Added a user-facing explanation of the cc-style build/cache plan and fixed the
cache bugs it exposed:

- **Build-plan introspection:** `mtc build --explain` (accepted in build mode;
  `mtc watch --explain` forwards it to each build) prints a line-oriented plan
  to stdout after the final successful build: `plan: mode=split kind=...
  runtime=on|off unit-cache=on|off object-cache=on|off`, one `plan: unit
  <module> frontend=mti|source lowering=interface|full unit-c=hit|miss
  object=hit|miss` line per emitted module unit, `plan: runtime object=hit|miss`
  when `--shared-runtime` is active, and `plan: totals objects=... reused=...
  compiled=...`.  `prepare_split_objects` now records per-object reuse flags;
  plans are emitted only on success (never from a discarded
  `__mtc_incremental_retry__` attempt), and print even under `--quiet`.
  Single-file builds emit `plan: mode=single-file kind=... binary-cache=
  hit|miss|off` from the binary cache hit path or post-build success path.
- **Frontend `.mti` cache actually reused:** the interface-driven lowering pass
  double-hashed `LoadedModule.source_hash` when building its source-hash map,
  so serialized `.mti` files carried hash-of-hash and the loader's source-hash
  validation missed on every fresh build.  It now stores the recorded source
  hash directly, matching the loader and interface tests.
- **No-unit modules and stale interface retry:** cache-enabled builds record
  empty unit-source markers for modules that legitimately contribute no
  translation unit (prelude modules with only generic/comptime bodies), and
  `compute_unit_cache_plan` treats a validated empty marker as "no unit"
  instead of forcing a full reload.  If an interface-loaded module later does
  produce a translation unit without a cached unit source, `build_split`
  returns the internal retry marker so the one-shot path reloads full sources;
  this preserves correctness when a body-only edit newly reaches a module whose
  bodies were stubbed in its `.mti`.  Cache-enabled warm builds now report
  `frontend=mti`, `lowering=interface`, `unit-c=hit`, and `object=hit` per
  unchanged unit.
- **Tests/tooling/docs:** extended `tools/split_build.rb` with exact explain
  plan assertions across cold/warm/body-edit/no-cache/single-file cases and a
  shared-runtime plan check; extended `tools/watch_smoke.rb` with `--explain`
  propagation and leaf-rebuild plan assertions; updated `cli_help.mt` usage and
  help text, re-recorded `tools/golden/cli.json`, and updated README, build
  guide, performance, and plan status.


### Session 322 — mtc 0.35.0 release

> **Post-release (session 337):** `std.engine` and `std.shadercross` named in
> this record were removed from the tree after 0.35.3; the 0.35.0 artifact
> and seed still contain them, and this section records that release, not the
> current tree.  See Session 337.

Feature release bundling the post-0.34.8 work on top of `0.34.8`:

- **Standard library and OS surface:** `std.engine` Phases 0-6 (SDL3-backed
  handles, clock, input/events, Tier-A context, SDL_GPU device/resources/
  shaders, batched 2D, 3D renderer/offscreen targets/compute, audio mixer/voices,
  and vendored `std.c.shadercross`); module-level `var`/`const` data attributes
  (`@[section]`, `@[align]`, `@[used]`, `@[export]`, `@[link_name]`), ordinary
  `external var` declarations, and no-main freestanding executable support with
  the QEMU OS smoke fixture.
- **cc-style build architecture:** self-contained module compilation units and
  default native/WASM object mode (`--split`), `--kind static|shared` library
  ABI with hidden private helpers, serialized `.mti` interfaces and independent
  per-module lowering with concrete generic/opaque layouts, fresh-process
  `.mti` frontend loading, persistent generated unit-source caching, cache
  validation/retry, extended `--shared-runtime` helper deduplication, and
  `--explain` per-unit build plans.
- **Release-blocking fixes found during release verification:** fixed the
  serialized interface source-hash double-hash that prevented `.mti` frontend
  hits on fresh builds, recorded empty unit-source markers for modules without
  translation units, retried from full sources when an interface-loaded module
  newly produces a unit, fixed a dangling map pointer in `named_layout` that
  crashed the optimized release-built compiler during interface layout metadata
  generation, fixed watch-loop RSS growth by reusing cached interface digests
  and releasing interface metadata temporaries, normalized vendored library
  roots to absolute paths so clean SDL3/SDL_shadercross CMake builds resolve
  prefixes consistently, and installed the SDL3 X11 development dependencies in
  CI for engine tests.
- Version **0.35.0**; docs, plan status, CLI oracle (272 cases), changed
  `cli_help` formatter/linter oracle rows, refactor guard, and bootstrap seed
  updated.  Artifact `dist/mtc-0.35.0-linux-x86_64.tar.gz` (13,531,082 bytes,
  sha256 `5aae2c1433008f7289ec353080479fdb3a15ae3b7d7aa8ee860ce4f9f240b926`),
  clean-path release smoke green, determinism recheck matched; installed
  locally as `mtc 0.35.0` and tagged as **v0.35.0**.

Verification: bootstrap fixed point; compiler suite 27/0; clean feature-tree
`test/mt` 221/0; `format_lint` 947 files clean; golden CLI 272/272; format/
lint/diag parity differ=0; strict-types census 0 warnings; conformance 83/83;
LSP conformance 39/39; imported bindings clean; docs smoke; refactor guard
strict ratchet; release split build and release smoke (determinism sha match);
`watch_smoke --soak 100`; `split_build` full; examples gate; QEMU object and
`--single-file` boots.

### Session 323 — mtc 0.35.1 release

Patch release for the 0.35.0 Tea-suite pin and dogfooding findings:

- **Interface default parameters:** `ast_formatter` declaration parameter
  rendering now preserves `= default` expressions (functions, methods,
  attributes, and interface methods), so serialized `.mti` interface sources
  and interface-driven per-module lowering keep defaults for omitted-argument
  expansion.  This fixes TopTea failing to compile on 0.35.0 in default object
  mode (`too few arguments to function ui_draw_area_graph`; `--single-file`
  worked).  Added `test_interface_preserves_default_parameter_values` checking
  the interface text and whole-program vs independent-lowering C parity; the
  canonical formatter golden rows for `examples/language_baseline.mt` and
  `test/mt/named_arguments_test.mt` refresh for the preserved defaults.
- **Header-only stb bindings:** `build.mt` now emits
  `-DSTB_TRUETYPE_IMPLEMENTATION` whenever `std.c.stb_truetype` is used even
  alongside raylib (raylib bundles its copy with `STBTT_STATIC`, so its local
  symbols cannot satisfy the binding), and emits
  `-DSTB_RECT_PACK_IMPLEMENTATION` when `std.c.stb_rect_pack` is used without
  raylib (raylib exports global `stbrp_*`).  `bindings/raw/stb_truetype.json`
  declares `link_libraries: ["m"]`, regenerating `std/c/stb_truetype.mt` so
  standalone programs link the `sqrt`/`cos` references in the header
  implementation.  Resolves FontTea F1; added standalone link/run tests in
  `test/mt/stb_truetype_test.mt` and `test/mt/stb_rect_pack_test.mt`.
- **Concurrent cache safety:** object-cache entries/base blobs, binary-cache
  binaries/keys/debug-map sidecars, unit-source cache entries, and `.mti`
  interface files now write unique sibling temp files and rename atomically;
  `object_store` skips already-valid entries.  Multiple `mtc` processes
  sharing one cache previously failed linking with `ld: file truncated` when
  one build copied over an object inode another build was linking (reproduced
  with 4 parallel DiskTea builds; 16/16 DiskTea and 6/6 TopTea concurrent
  builds pass afterward).
- **Tea suite pins:** all eight Tea apps (ClipTea, DiffuseTea, DiskTea,
  FontTea, PeekTea, SilentContact, SubTea, TopTea) were checked against
  0.35.0, which surfaced the TopTea default-argument regression and the
  concurrent cache truncation; all are re-pinned to **0.35.1** after this
  release (TopTea needs the fix to compile/gate).
- Version **0.35.1**; docs, plan status, CLI oracle (272 cases), changed
  formatter golden rows, refactor guard baseline, and bootstrap seed updated.
  Artifact `dist/mtc-0.35.1-linux-x86_64.tar.gz` (13,531,761 bytes, sha256
  `dcba636eba2149b627a21d38b0b71944e6b54bf60661298907de7cf18b0d49c8`),
  clean-path release smoke green; installed locally as `mtc 0.35.1` and
  tagged as **v0.35.1**.

Verification: bootstrap fixed point (including after seed refresh); compiler
suite 27/0; `test/mt` 223/0; `golden CLI 272/272`; format/lint/diag parity
differ=0; `format_lint` 947 files clean; `refactor_guard --check --strict
--ratchet` ok; `split_build` full; conformance 83/83; strict-types census 0
warnings; imported bindings 31/31 plus `stb_truetype` rebind check; parallel
DiskTea/TopTea build stress clean; release split build and release smoke.

### Session 326 — mtc 0.35.2 release

Patch release for the NetTea HTTP/API-workbench dogfooding findings:

- **Variant-arm constructor type checking:** `V.arm(x = ...)` and generic arm
  constructors now validate named payload fields (required named fields,
  duplicate/unknown fields, and type compatibility after generic parameter
  substitution) for local, prelude, imported, and module-qualified arms.
  Previously variant constructors were unchecked, so mismatches such as
  `V.a(x = "wrong")` or `Option[span[ubyte]].some(value = const_span_view)`
  passed `check` and failed in generated C.  Added diagnostics fixtures
  `variant_arm_field_type.mt`, `variant_arm_const_span.mt` and semantic tests.
- **Std fixes exposed by the new check:** `std.http.post`/`put`/`patch` and
  `std.oauth2.exchange_code`/`refresh_access_token` copy their body text into a
  mutable `bytes.Bytes` before wrapping it in `Option[span[ubyte]]`.
- **Format-string interpolation types:** interpolation now rejects aggregate,
  container, nullable, and function types unless the value type implements the
  `format_len`/`append_format` hook pair; scalar, enum/flags, and `str`/`cstr`
  rules follow manual §7.  Previously structs fell through to an int cast and
  failed in C.  Added `format_string_struct.mt` plus semantic tests covering
  hook and non-hook paths.
- **`Task[void]` direct wait/run:** generic `T = void` return lowering no
  longer hoists an expression into a `void __mt_return_value_N` local; returns
  with defers evaluate the void expression before cleanups, and a direct
  `Task[T]` passed where `proc() -> Task[T]` is expected is explicitly
  compatible (no strict-types warning on `aio.run(async_void())`).  Added
  `test/mt/wait_void_test.mt`.
- Version **0.35.2**; docs, plan status, CLI oracle (272 cases), refactor
  guard baseline, and bootstrap seed updated.  Artifact
  `dist/mtc-0.35.2-linux-x86_64.tar.gz` (13,544,816 bytes, sha256
  `b794be9556d8ef9d0867232c2858c7594e3db24c71cf52fe48ff5ec1c8eb8d4b`),
  clean-path release smoke green; installed locally as `mtc 0.35.2` and
  tagged as **v0.35.2**.

Verification (clean worktree at this commit): bootstrap fixed point (including
refreshed seed); compiler suite 27/0; `test/mt` 228/0; golden CLI 272/272;
format/lint/diag parity differ=0; `format_lint` 950 files clean; conformance
83/83; strict-types census 0; imported bindings 31/31; refactor guard strict
ratchet; release split build and release smoke.

### Session 328 — mtc 0.35.3 release

Patch release for the SqlTea/LogTea/ArchiveTea and compiler-probes dogfooding
findings plus the exposed standard-library gaps:

- **S1 — function returning a function pointer:** function and external
  declarations now compose function-pointer return declarators correctly
  (`void (*f(void))(void*)` instead of `void (*)(void*) f(void)`), while
  ordinary return types keep the existing text. Added C-backend and runtime
  regression tests.
- **S2 — nested `try` expressions:** `try expr` / `expr?` in arbitrary
  expression positions lowers to a hidden propagation temp plus early-return
  guard. Statement windows hoist the guard; lazy regions keep a GNU statement
  expression, and `render_stmt_expr_stmt` now renders nested `if`/`return`/
  block statements. Covers nested conditions, lazy conditional branches, and
  async `await` operands; runtime tests in `test/mt/dogfood_fixes_test.mt`.
- **S3 — qualified named types at call sites:** `qualify_type` now skips the
  program/import bare-name lookup for `ty_named` types that already carry an
  owning module, so `Result[Db, sqlite.Error]` is not rewritten to
  `Result[Db, std.json.Error]` when the caller also imports `std.json`.
  Added a multi-module C-backend regression.
- **std.sqlite3:** binding policy exports `sqlite3_destructor_type`, includes
  `bind_zeroblob`/`bind_zeroblob64`, and uses nullable destructor/blob
  parameters; regenerated the wrapper and verified with a SQLite probe.
- **std.tar:** public `Entry`/`Listing`/`parse_archive` with header checksum
  validation, GNU longname handling, symlink/hardlink/other classification,
  normalized path safety and duplicate detection, plus `extract_report` with
  dry-run, collision/unsupported reporting, and deferred directory modes.
  Existing `extract` now uses the validated parser.
- **std.zstd:** replaced the generated wrapper with a hand-written facade that
  preserves its raw exports and adds `Error`, `CONTENTSIZE_UNKNOWN`/
  `CONTENTSIZE_ERROR`, `compress_bytes`, and streaming multi-frame
  `decompress_bytes`; zstd is no longer in the imported-bindings registry
  (30 generated wrappers remain).
- **std.gzip / std.zlib / std.fs / std.ring_buffer:** gzip compress/decompress
  accept `const_span[ubyte]` over const raw zlib inputs; `fs.append_text` and
  `fs.append_bytes` use an O_APPEND uv write path; `RingBuffer.push` returns
  the evicted element as `Option[T]` so owners can release it. Added
  `test/mt/std_fixes_test.mt`.
- Version **0.35.3**; docs, plan status, CLI oracle (272 cases), refactor
  guard baseline, and bootstrap seed refreshed. Artifact
  `dist/mtc-0.35.3-linux-x86_64.tar.gz` (13,584,107 bytes, sha256
  `7ff9427879d632382fa379d7bbe56fd2f965850242099e284e95b3fec504fe87`),
  clean-path release smoke green; installed locally as `mtc 0.35.3` and tagged
  **v0.35.3**.

Verification on frozen sources: bootstrap fixed point holds; compiler suite
27/0; `test/mt` 232/0; golden CLI 272/272; `golden_diag` files=503 changed=25
unrecorded=39 differ=0; `golden_lint` files=650 changed=81 unrecorded=43
differ=0; `golden_format` modes=3 files=867 changed=94 unrecorded=79 differ=0;
`format_lint` clean; conformance 83/83; imported bindings 30/30; refactor
guard strict ratchet ok; release split build and release smoke green.


### Session 337 — remove `std.engine` from `std`

Strict revert of the 2026-12-16..17 engine period (`07c71b53..6f09b6d8` plus
the uncommitted sessions 330–336) to the pre-engine state `3b3399d9` (release
`0.34.8`).  `std.engine` was a game-domain framework that grew inside `std`;
it had no compiler language, semantic, lowering, or runtime-core integration,
so it is removed rather than re-homed.  Unrelated compiler work landed in the
same range (0.35.0–0.35.3) and pre-engine `std` modules stay.

- **Deleted:** 23 engine modules (`std/engine.mt` plus `std/engine/**`,
  including `model.mt` and `collision.mt`), the 18 `test/mt/engine_*_test.mt`
  files, `test/mt/audio_mixer_test.mt` (replaced by
  `test/mt/audio_priority_test.mt`), the audio fixtures, the 13
  `examples/engine/**` examples and glTF fixtures, `docs/engine.md`, and the
  engine-only `std.shadercross` wrapper/raw binding
  (`std/shadercross.mt`, `std/c/shadercross.mt`, and
  `bindings/{raw,nullable,imported}/shadercross*`).
- **Restored to pre-engine API:** `std/audio` (keeping only the
  priority-aware voice-stealing guard in `Mixer.play`), `std/input`,
  `std/string`, `std/asset_pack`, `std/image`, `std/linear_algebra`, and
  their pre-engine tests.  Removed the engine-only raw-deflate helpers from
  `std/gzip.mt`, `std/c/zlib.mt`, and `std/c/zlib_support.h`; returned
  `std.stb_vorbis` to the decode-only public surface while keeping the
  split-build implementation guard (`std/c/stb_vorbis_support.h` plus
  `-DSTB_VORBIS_IMPLEMENTATION`), and kept the `-DCGLTF_IMPLEMENTATION` fix
  for the pre-existing `std.cgltf`.
- **Compiler/toolchain cleanup:** removed the 23 engine `std_catalog.mt`
  entries and restored the two-level `std list` walk in `main/std_cli.mt`;
  removed `shadercross` from the imported-bindings registry (30 -> 29), raw
  toolchain bindings (36 -> 35), upstream sources (20 -> 19),
  `config/upstream_versions.yml`, `build.mt` vendored build/link/include
  plumbing, the four engine gates, and the shadercross rebind check in
  `tools/gates.sh`.  Reverted the engine-only CI changes (SDL3 X11 packages
  in `.github/actions/setup/action.yml` and the vendored-DXC timeout bump in
  `.github/workflows/ci.yml`).  Replaced engine-module examples in compiler
  comments with neutral names.
- **Kept correctness fixes:** the cross-module default-enum argument lowering
  fix in `lowering/member_access.mt` with its `interface_test.mt` coverage,
  the `Mixer.play` priority guard, the `stb_vorbis` split-build guard, and the
  `cgltf` implementation flag.  All 0.35.0–0.35.3 compiler/OS/dogfooding work
  and `std` fixes stay untouched.
- **Docs/oracles:** pruned engine status/session notes, added the top-level
  removal section, deleted `docs/engine.md`, removed the README engine bullet
  and the `std.engine`/SDL_shadercross build-guide notes, re-recorded the
  three changed removal CLI oracle cases (`std-list`, `std-list-json`,
  `toolchain-doctor`), and refreshed `tools/refactor_baseline.json`
  (`total_code` 166981 -> 166692, `test_mt` 223).
- **Release:** version **0.36.0**; bumped `cli_help.VERSION` and the help
  banner plus the version-bearing README/index/manual/LSP/Docker references,
  re-recorded the 20 version-bearing CLI oracle cases, refreshed the bootstrap
  seed, and built with `tools/release.sh --version 0.36.0 --refresh-seed
  --install`.  Artifact `dist/mtc-0.36.0-linux-x86_64.tar.gz` (13,492,175
  bytes, sha256
  `e906ec71729ec08535763b5f2cdaf85b8a4e0b664c3216564ebb8edcbcde65cb`);
  seed `vendor/bootstrap/linux-x86_64/mtc` (8,310,376 bytes, sha256
  `683de6b02fb3e39cdfb72962ef24ed7c962cec03370771501768a37a4cc30a58`);
  deterministic packaging checksum matched; release smoke and clean-container
  smokes (Ubuntu 24.04, Arch Linux) green; installed locally as `mtc 0.36.0`;
  tagged **v0.36.0**.

Verification: bootstrap fixed point with the refreshed 0.36.0 seed
(`stage2.c == stage3.c`); compiler suite 27/0; `test/mt` 219/0; examples 320/0;
`golden_cli` 272/272 (20 version-bearing cases plus the three removal cases);
`golden_diag` files=504 changed=24 unrecorded=10 differ=0; `golden_lint`
files=652 changed=79 unrecorded=14 differ=0; `golden_format` modes=3 files=871
changed=89 unrecorded=38 differ=0; `format_lint` clean (915 files); `strict_c`
ok; `strict_types` 0 warnings; conformance 83/83; LSP conformance 39/39;
imported bindings 29/29 plus the stable_diffusion rebind check; refactor
guard strict ratchet and guard tests 15/0; split_build full; watch_smoke soak
100; docs smoke ok; box2d/sdcpp/gen_editor/tetris/packed_assets/hot_reload/
audio_bank/assets_cook/ecs_audio_assets smokes green; release smoke,
deterministic packaging, and Ubuntu 24.04/Arch container smokes green;
installed locally as `mtc 0.36.0`.  `async_smoke`: `async_stress_test.mt`
passes; `examples/async_network_lobby.mt` fails on this host because nftables
drops UDP broadcast (pre-existing and untouched by this change).

### Session 338 — refresh examples to the current language surface

Audited all 320 examples against the current language manual/README and the
changes since `0.30.1`; the raylib/sdl3/box2d/box3d port families were already
current and required no edits.

- **`examples/language_baseline.mt`:** fixed stale prose (`try` propagation,
  `ok()/error()`, `map_error`), canonical `null [T]` spacing after formatting,
  duplicate §29/§30 section markers, and wired every demo into `main`
  (including previously uncalled guard/foreign/endian/bytes/move helpers).
  Added post-0.29.8 coverage: const storage and `const_span[T]`, low-level and
  data attributes (`@[section]`, `@[align]`, `@[used]`, `@[export]`,
  `@[link_name]`, `@[naked]`, `@[panic_handler]`; `@[interrupt]` documented as
  requiring `-mgeneral-regs-only`), `external var`, inline `asm`/ASM heredoc,
  `volatile_read`/`volatile_write`, `assert`/`expect`/`expect_eq`/`expect_ne`,
  `move_value`, generic methods, constrained generic struct/interfaces,
  visibility, `const`/`static const` methods, format hooks/direct sinks and
  literal braces, stateful events and `event.wait`, `Task[void]` direct
  wait/run, extended atomic and SIMD operators, named-constant match, `try`
  statements/nested try, named tuples/enumerate/parenthesized literals,
  transparent single-struct destructuring, and the explicit `own[T]` lifecycle.
- **Top-level examples:** rewrote `memory_stress_test.mt` onto current
  `try`/`null [T]`/own lifecycle/`release_and_null`/`const_span`/`get`/`bytes_of`
  idioms with every scenario invoked and asserted; refreshed `string_test.mt`
  (stale June-2026 audit notes, Option extension test, direct format sinks,
  owned-string releases, `_` wildcard), `option_and_result_surface.mt`
  (canonical `try`, current Result/Option helpers and full coverage),
  `reflection_advanced.mt` (canonical `std.hash` hooks, attribute reflection,
  fixed weak tests), `integration_test.mt` (stale comments, `count_bosses`,
  const_span/visibility/attribute/generic-method coverage),
  `nullable_and_variant_test.mt` (header/prose, `_` wildcard, safe inline
  variant construction), `comptime.mt` (current wording),
  `nested_struct_stress_test.mt` (real nested event exercise),
  `async_stress_test.mt` (current nested try, public task API, `Task[void]`
  direct wait/run), and `data_structures.mt` (owned `at()` result, successful
  collection result release, demo-result check).  Clarified "engine" wording in
  `generative_editor_probe.mt` (vendored stable-diffusion.cpp library).
- **Tooling/docs:** updated stale labels/comments in `tools/gates.sh`
  (examples 320, format_lint 915, stable-diffusion wording, packed-assets
  comment), moved the Neovim hover line pin to the new `maybe_debug_draw`
  line, and fixed README drift (enumerate-for loop form, `move_value`, and
  `@[ser.serializable]`).

Verification: every modified standalone example builds and runs exit 0;
examples sweep 320/0; format_lint clean (915 files); strict-types census 0;
`test/mt` 219/0; docs smoke; golden CLI 272/272; golden_diag files=493
changed=35 unrecorded=10 differ=0; golden_lint files=641 changed=90
unrecorded=14 differ=0; golden_format modes=3 files=860 changed=100
unrecorded=38 differ=0; refactor guard strict ratchet; box2d/sdcpp/gen_editor/
tetris/packed_assets/hot_reload/audio_bank/assets_cook/ecs_audio_assets
smokes green; `async_stress_test` 32/32 (the host-only `async_network_lobby`
UDP broadcast caveat remains).

### Session 339 — resettable thread-local scratch allocator for temporary strings

Addressed the review's two temporary-string hazards — the 256 KiB fixed
`str + str` scratch abort and direct `f"..."` temporary heap/malloc churn —
without changing the manual/explicit memory model.

- **Scratch runtime:** added `std/c/scratch_support.h`, `std/c/scratch.mt`,
  and `std/mem/scratch.mt` (`Mark`, `mark`, `reset`, `release`,
  `alloc_bytes`, `must_alloc_bytes`, `alloc[T]`, `must_alloc[T]`).  The C
  backend emits a block-growing thread-local bump allocator (`64 KiB` first
  block, alignment-aware, reusing blocks on reset, no fixed byte cap) with
  `mt_scratch_alloc`, `mt_scratch_mark_state`, `mt_scratch_reset`, and
  `mt_scratch_release_all`.  State is defined once per program: root unit in
  split non-shared builds, `runtime.c` in `--shared-runtime`, and static
  definitions in single-file builds via `MT_SCRATCH_LINKAGE`; module units
  reference the single definition so scratch positions are shared across
  translation units.  `mt_str_concat` now allocates from this allocator and
  traps only on size overflow/OOM (the old 256 KiB abort is gone).
- **Format temporaries:** `build_format_string_dynamic` gained a scratch
  mode using `mt_format_str_make_scratch`.  Direct statement temporaries
  (nested expressions and discarded expression statements) are scratch-backed
  with no heap release; root `let`/assignment/return f-strings stay heap-owned
  and preserve the existing local defer/return-transfer escape behavior.
- **Lint guardrail:** added `linter/temp_string_escape.mt` and the
  `temp-string-escape` rule (`warning` for escaping dynamic `f"..."`/`str + str`
  views through call arguments, returns, fields/containers/named
  fields/globals, and proc/parallel captures; `hint` for temporary strings in
  loops).  It tracks lexical bindings and follows aliases, treats `.len`
  reads and inline non-storing call arguments as safe, and runs per body plus
  module-level const/var initializers.  The rule is in `known_rule_codes`
  and the docs tables, and remains opt-in in the repository `.mt-lint.yml`
  (outside a configured repo it runs by default).  Binding setup and the
  local/assignment walkers are shared helpers so no new function crosses the
  long-function limit.
- **Tests/docs/oracles:** added `test/mt/mem_scratch_test.mt` (mark/reset
  reuse, multi-block growth, typed/invalid requests, cross-unit
  scratch/concat state), updated `test/mt/string_test.mt` for >300 KiB
  concatenation, updated the lowering tests for scratch-backed direct
  temporaries, and added five linter tests.  `tools/split_build.rb` now
  checks the shared-runtime scratch definitions/prototypes.  Updated
  `docs/language-design.md`, `docs/language-manual.md`, `docs/index.html`,
  and `README.md`; added `mem.scratch` to `std_catalog.mt` and refreshed the
  CLI `std-list`/`std-list-json`, diagnostic/lint/format rows for touched
  files, and `tools/refactor_baseline.json` (`total_code` 166692 -> 167593;
  duplicated lines 9155 -> 9302 / windows 1382 -> 1403; aliases gain
  `linter.temp_string_escape`; 55 long functions and 17 large files unchanged;
  7 test-only exports unchanged, with `lint_source` shifted to line 202).
- **Release:** version **0.37.0**; bumped `cli_help.VERSION` and the help
  banner plus version-bearing README/index/manual/LSP/Docker references,
  re-recorded the 20 version-bearing CLI oracle cases, refreshed the bootstrap
  seed, and built with `tools/release.sh --version 0.37.0 --refresh-seed
  --install`.  Artifact `dist/mtc-0.37.0-linux-x86_64.tar.gz` (13,520,868
  bytes, sha256
  `455dc405cd32cdc5611d9a86ceb027661947a0f97596b485a977850d5fd287a4`);
  seed `vendor/bootstrap/linux-x86_64/mtc` (8,363,864 bytes, sha256
  `c2c9833b3b134735bb4ffac2f4e08b214db0e25fb4c9e5b7c63fdc1597cfa686`);
  deterministic packaging checksum matched; clean-path release smoke and clean
  container smokes (Ubuntu 24.04, Arch Linux) green; installed locally as
  `mtc 0.37.0`; tagged **v0.37.0**.

Verification: dev build clean; compiler suite 27/0; `test/mt` 220/0;
`bootstrap.sh --fast` fixed point (`stage2.c == stage3.c`); `split_build.rb
--quick` ok; cross-module scratch address-reuse probe passes in split,
shared-runtime, and single-file builds; golden CLI 272/272; `golden_diag`
files=495 changed=35 unrecorded=10 differ=0; `golden_lint` files=650
changed=84 unrecorded=14 differ=0; `golden_format` modes=3 files=871
changed=93 unrecorded=38 differ=0; `format_lint` clean (919 files: 915
tracked during the run plus the four new `.mt` files checked explicitly);
`strict_c` ok; refactor guard strict ratchet ok.

### Session 340 — retire parity terminology and host-shaped harness naming

With the self-host the only compiler, retired active "parity" language and
host-shaped harness naming while leaving historical session records and the
archived Ruby host tag untouched.

- Renamed the golden replay harnesses from `tools/{cli,diag,lint,format}_parity.rb`
  to `tools/golden_{cli,diag,lint,format}.rb`, updated their gate ids to
  `golden_cli`/`golden_diag`/`golden_lint`/`golden_format`, renamed their temp
  fixture roots, and refreshed the CLI golden rows that embed the fixture path.
- Replaced `tools/lsp_parity.rb` with the self-only `tools/lsp_snapshot.rb`
  (`record --out FILE` / `compare A B`), removed the `--server` host switch,
  and updated the valgrind gate to pass its wrapper through `--self`.
- Updated `tools/gates.sh`, CI, `tools/golden/README.md`, `AGENTS.md`, and the
  active LSP/performance/refactoring docs to use golden replay, spec
  conformance, and build-mode equivalence. Added the correctness hierarchy
  (manual/spec/conformance > in-language tests > golden snapshots > archived
  host provenance) to `docs/self-host-plan.md` and `AGENTS.md`. Reworded active
  compiler comments from host parity to archived-host behavior; historical
  records remain unchanged.

Verification: `tools_check` ok; golden CLI 272/272 (fixture path/gate-id rows
refreshed); `golden_diag` files=495 changed=35 unrecorded=10 differ=0;
`golden_lint` files=645 changed=89 unrecorded=14 differ=0; `golden_format`
modes=3 files=865 changed=99 unrecorded=38 differ=0; `lsp_snapshot` record
(88 requests + 28 stress probes) and self-compare reported 0 differ;
`format_lint` clean (919 files); refactor guard strict ratchet ok.

### Session 341 — native developer tools and Ruby removal

Completed the native Milk Tea port of the developer harness and removed all
tracked Ruby sources.

- Added native commands under `tools/mtc_tools/` for `golden_cli`,
  `golden_format`/`golden_lint`/`golden_diag`, `conformance`,
  `strict_types_census`, `rebind_binding`, `refactor_guard`,
  `guard_tests`, `lsp_conformance`, `lsp_snapshot`, `lsp_soak`, `dap_smoke`,
  `dap_async_probe`, `split_build`, `watch_smoke`, `docs_smoke`, and
  `wasm_smoke`; all are compiled with the stage0 seed by
  `tools/build_tools.sh` and dispatched through `tools/mtc-tools`.
- Switched `tools/gates.sh`, CI, the setup action, and active tool docs to the
  native commands; removed Ruby from the CI package install and tools syntax
  check.
- Deleted every tracked `.rb` file (`git ls-files '*.rb'` is empty), including
  the former golden/guard/LSP/DAP/smoke harnesses and the unused
  `nullable_policy_from_raw.rb`; removed the Ruby-only helper directories.
  The archived host tag remains historical provenance only.
- Native verification (also with a failing `ruby` PATH shim):
  `golden_cli` 272/272; `golden_diag` files=495 changed=35 unrecorded=10
  differ=0; `golden_lint` files=645 changed=89 unrecorded=14 differ=0;
  `golden_format` modes=3 files=865 changed=99 differ=0; conformance 83/83;
  strict-types census 0; `refactor_guard --check --strict --ratchet` ok;
  `guard_tests` 15 runs / 0 failures; `lsp_conformance` 39/39;
  `lsp_snapshot` record 88 requests + 28 stress probes and self-compare 0
  differing entries; `lsp_soak` 200 cycles; `dap_smoke` all checks ok;
  `dap_async_probe` ok; `split_build` full ok; `watch_smoke --soak 100` ok;
  `docs_smoke` and `wasm_smoke` ok; imported bindings 29/29 and rebind OK;
  native tool sources format/lint clean.
- **Release:** version **0.38.0**; bumped `cli_help.VERSION` and the help
  banner plus version-bearing README/index/manual/LSP/Docker references,
  re-recorded the 20 version-bearing CLI oracle rows, refreshed the bootstrap
  seed, and built with `tools/release.sh --version 0.38.0 --refresh-seed
  --install`.  Artifact `dist/mtc-0.38.0-linux-x86_64.tar.gz` (13,526,396
  bytes, sha256
  `e742a1380ec18b9060b3f7d747eecad77dea39febca24b82e80a2f4c118c1e18`);
  seed `vendor/bootstrap/linux-x86_64/mtc` (8,363,864 bytes, sha256
  `a5f7de19081a7f36a9ade67ea3da2ca0146ffef62258eb00181b1c0a5ea0b9ac`);
  deterministic packaging checksum matched; clean-path release smoke and clean
  container smokes (Ubuntu 24.04, Arch Linux) green; installed locally as
  `mtc 0.38.0`; tagged **v0.38.0**.
- Note: the valgrind LSP meter reports 0 errors but 617,132 bytes definitely
  lost on the current stage2 binary; the former Ruby snapshot driver run under
  the same wrapper produces the identical figure, so this is a pre-existing
  compiler-side leak signal, not a harness regression.

### Session 342 — `mtc pack`: built-in project packer for AI review

Added `mtc pack [PATH] [-o OUTPUT] [--style xml|markdown] [--ignore GLOBS]
[--include GLOBS]`, the built-in equivalent of Repomix: it writes a project's
source tree into one deterministic document (a file summary, the directory
tree, and every text file's content verbatim) to attach to an AI assistant or
a reviewer.

- New rank-0 area `pack/`, importing only `std` and `mtc.strings`:
  `ignore.mt` parses and matches gitignore-style rules (`!` negation, a
  leading `/` anchoring, a trailing `/` for directories only, `**`, `?`,
  `[...]`, backslash escapes, per-file base scoping, the last matching rule
  wins); `guard.mt` is the secret guard (credential file names, private-key
  blocks, and token-shaped content, through hand-written literal-prefix and
  character-class matchers so the compiler gains no regex dependency);
  `collect.mt` is the sorted walk (built-in defaults, `.git/info/exclude`,
  ancestor and nested `.gitignore` files, `--ignore`, `--include`; lstat
  classification so symlinks are never followed; text/non-text detection);
  `output.mt` renders XML and Markdown with fence sizing and language tags.
  `main/pack_cli.mt` parses the arguments and prints the stderr summary.
- Compiler fix found while dogfooding: `find_struct_field_type` returned the
  analyzer-form field type, so a struct literal holding `null` in an
  `opaque?` field carried `Nullable(Imported)` and the backend emitted a
  `(mt_opt_...){0}` initializer for a type it never declares.  It now returns
  `opaqueify_type(...)` exactly as `lower_struct_decl` maps the definition,
  which fixes both callers (aggregate literals and const evaluation).  Pinned
  by `test/mt/nullable_opaque_field_test.mt` (2 tests) and a `c_backend_test`
  C-shape test; the 0.38.0 seed fails the minimal repro.  `Sink.to_stdout`
  uses `zero[Sink]` because the tree must still build with that seed.
- Packer defects the new tests and the dogfood caught, each fixed with a
  regression test: an entry no rule decided was dropped (zero files
  selected); `--include` tested the wrong verdict polarity; a leading `/` was
  dropped instead of anchoring; rule paths of top-level directories began
  with a separator, so anchored root patterns never matched and the walk
  descended into `third_party/` until the loop guard stopped it on a 45.7 MB
  header; default and command-line patterns were matched against
  work-tree-relative paths when the pack root lay below the work-tree root;
  and the private-key scanner skipped the uppercase words it was searching
  for, so `-----BEGIN ... PRIVATE KEY-----` was never detected.
- Memory checks: `mtc test projects/mtc/test/pack_test.mt --sanitize` first
  failed eight tests in LeakSanitizer — they passed the `String` of a
  path-rendering helper to `expect_eq` as an unnamed temporary, which nothing
  can release.  `expect_paths` / `expect_refusals` now bind and release the
  text, and the file is 18 / 18 under AddressSanitizer, UBSan, and
  LeakSanitizer.  `valgrind --leak-check=full` over seven `mtc pack`
  invocations of the stage2 binary (both styles, a forced include, three
  error paths, `--help`) reports 0 errors and no leaked block of any kind.
- Wiring: dispatch and the bash completion list in `main.mt`; `cli_help.mt`
  (27 command summaries, 40 usage lines, the `pack` help block);
  `tools/gates.sh` `infer_area` (`pack/*` → `cli`); the refactor guard's
  `LAYER_RANKS` (`pack`, rank 0) and its count constant; the golden CLI
  `packtree` fixture with 13 `pack-*` cases; README §17, the build guide, the
  skill file, `docs/refactoring.md`, and this record.
- Hermeticity note: `golden_cli` materializes fixtures under
  `tmp/golden-cli/fixtures`, inside this work tree, so an ancestor-rule
  walker applies the repository's own `.gitignore` to a pack case.  The
  `packtree` fixture carries a `.git/HEAD` marker, which stops the
  work-tree search at its root.

Verification: `dev_tests` 28 files / 0 failed; `bootstrap` fixed point holds;
`test_mt` 221 / 0; `golden_cli` cases=285 golden=285 differ=0 (13 new rows;
41 rows changed only by `pack` lines in the usage block, the help, the
completions, and the JSON index); `golden_diag` files=468 changed=62
unrecorded=10 differ=0; `golden_lint` files=618 changed=116 unrecorded=19
differ=0; `golden_format` modes=3 files=838 changed=126 unrecorded=78
differ=0.  Each digest-keyed oracle kept its row total and gained 27
`changed` rows: the post-release path-fix commit `6a379778` touched 29
sources and this session touched three in those corpora.  `format_lint`
clean (952 tracked files; the seven new files pass `format --check` and
`lint` under stage2 separately, since the gate walks `git ls-files`);
`examples` 320/0; conformance 83/83; strict-types census 0; `strict_c`,
`split_build` (full), `watch_smoke --soak 100`, `guard_tests` 15 / 0, and
`refactor_guard --check --strict --ratchet` ok (baseline refreshed, see
`docs/refactoring.md`).  After the sanitizer-driven test fix the `tests`
area was re-run: `dev_build`, `dev_tests` 28 / 0, `refactor_guard`, and
`format_lint` green.

Dogfood: `build/stage2/mtc pack .` packs this repository to 1620 text files /
25,654,376 bytes plus 126 non-text files, the same set in both styles, and
the guard refuses three of the repository's own fixtures
(`projects/mtc/test/pack_test.mt`, `tools/golden/cli.json`,
`tools/mtc_tools/golden_cli_data.json`).  Against `git ls-files -co
--exclude-standard` (1798 paths) the pack lists nothing git would not ship
and omits 52 paths git ships: the 49 tracked files under
`examples/raylib/core/`, which the unanchored `core` / `core.*` core-dump
rules in `.gitignore` match (gitignore never applies to tracked files; a
gitignore-driven walker applies to everything), plus the three guard
refusals.

### Session 343 — LSP package dependency source-root resolution

- Added `projects/mtc/src/mtc/lsp/package_resolution.mt`: resolves the nearest
  package's declared dependency graph for LSP requests under
  `dependencyResolution = auto|live|locked|frozen` (`live` resolves path
  dependencies through live manifests; `auto` uses a current `package.lock`
  and otherwise falls back to live; `locked` uses the lockfile when present;
  `frozen` requires a current lockfile and reports a diagnostic when missing
  or stale).  Cache-backed entries resolve only from the existing source
  cache; the LSP never fetches.
- `workspace.effective_module_roots_for` appends dependency source roots and
  caches per package/manifest+lock stamps; `workspace_index` includes those
  roots for per-file import/dependent resolution; config responses and
  `workspace/didChangeConfiguration` update the mode live and invalidate
  caches/index; watched-file registration now includes `package.toml` and
  `package.lock`; diagnostics surface package resolution errors (lockfile
  diagnostics for `frozen`).
- Tests: `projects/mtc/test/module_roots_test.mt` covers effective roots,
  workspace-index dependency imports, and frozen/locked mode transitions;
  `tools/mtc_tools/lsp_conformance_cases.mt` adds
  `workspace/package-dependencies` asserting zero diagnostics, definition into
  the dependency package, and a frozen lockfile diagnostic.
- Validation: `tmp/mtc-dev test projects/mtc/test/module_roots_test.mt` 10/10;
  `lsp_conformance --bin tmp/mtc-dev` 40/40; live TeaEngine boba-station
  `systems.mt` diagnostics 0 with definition resolving
  `engine/src/teaengine/game_api.mt`; `refactor_guard --check` ok; modified
  files `format --check` and `lint` clean.

### Session 344 — Refresh refactor baseline after LSP package resolution

- Removed the three obsolete no-mode wrappers from
  `projects/mtc/src/mtc/lsp/workspace_index.mt` (`build_index`,
  `collect_file_symbols_with_source`, `collect_file_symbols_from_ast`);
  production already called the `*_with_mode` variants after Session 343.
  Updated the three test call sites to `build_index_with_mode(..., "")`.
- Refreshed `tools/refactor_baseline.json` for the Session 343 LSP
  package-resolution code: `total_code` 168816 -> 169283, `duplicated_lines`
  9334 -> 9376 (windows 1407 -> 1409), `functions_over_limit` 55 and
  `files_over_limit` 17 unchanged, dead exports unchanged at 0 unused / 7
  test-only; new `lsp -> packages` edge and `lsp.package_resolution` alias.
- Validation: dev build with the verified stage0 seed; `tmp/mtc-dev test
  projects/mtc -I . --timeout 120` 28 files / 0 failed;
  `tools/mtc-tools refactor_guard --check --strict --ratchet -q` ok; modified
  files `format --check` and `lint` clean.

### Session 345 — Foundation overhaul (Milk Tea itself, W0–W6)

- **Scope and contract**: audited the checkout at `06083e8e` against the
  manual/design/build/testing/performance docs and skills, recorded the
  baseline and corpus, and kept the compiler general-purpose (detailed
  before/after measurements are in `docs/performance.md` §8).
- **Control flow, errors and defers (W1)**: fixed return-try defer evaluation,
  else-as scope cleanup, sibling shadowing, single match-scrutinee evaluation,
  match-expression arm hoisting, proc try return typing, variant `is` field
  guards and nullable return/try wrapping; added parse/sema diagnostics for
  bare non-void returns, defer break/continue, `let-else` non-terminating and
  self-referencing else branches.  Regression suites:
  `test/mt/control_flow_overhaul_test.mt` (10/10 under ASan/UBSan),
  `test/mt/async_control_flow_overhaul_test.mt` (4/4; the existing
  `aio.sleep` leak remains under LSan), and four negative diagnostics fixtures.
- **Text ownership and scratch storage (W2)**: documented the complete text
  ownership table in `docs/language-manual.md` §8, fixed escaped/format
  ownership and direct format sinks, added `scratch.used_bytes()` /
  `reserved_bytes()` and scoped `scratch.mark()` / `defer: scratch.reset(...)`
  to the Tetris/raylib/SDL3 frame loops.  `test/mt/mem_scratch_hud_test.mt`
  (100k iterations, nested scopes, 512 KiB spike, early exits) passes under
  ASan/UBSan/LSan with flat live and reserved scratch;
  `test/mt/format_ownership_overhaul_test.mt` 4/4 with Valgrind 0 errors /
  0 bytes.  `mtc build` unit-cache metadata now records `scratch=1` so `mtop`
  incremental body edits link correctly and reuse cached C.
- **Types, generics, modules and C ABI (W3)**: destructured `let` bindings are
  immutable like plain `let` (compiler sources migrated to `var` destructuring;
  see `docs/migration-guide.md`); guarded variant payload patterns participate
  in exhaustiveness; `char` no longer implicitly accepts other string-like
  values; `proc` (32-byte value) and `fn` (8-byte pointer) are distinct
  (explicit `fn -> proc` lifting only); `own[T]` is not implicitly created
  from raw C pointers; proc layout fixed at 32-byte / align-8 in both ABI
  layout and the `.mti` reader.  Added `test/mt/types_generics_overhaul_test.mt`
  (4/4 under `--sanitize`) and `test/mt/c_abi_layout_test.mt` (debug, release,
  and sanitize) plus paired rejection diagnostics/conformance coverage.
- **Standard library (W4)**: `Vec.binary_search`/`binary_search_by` return
  `Option.none` on empty storage; `String.split("")`/`replace("", x)` no longer
  loop forever; `json` conversion failures release their temporary
  array/object boxes; `Pool.release()` resets storage/capacity and the doc
  example names `release_object`; `tracking.report()` uses direct format sinks.
  Added `Bytes.is_empty()`, `asset_pack.Reader.release()`,
  `heap.Region.release()`, `json.Value.release()`, `toml.Value.release()`.
  Covered by `test/mt/stdlib_overhaul_test.mt` (9 tests).
- **Diagnostics and tooling (W5)**: replaced hardcoded `0, 0` spans in the
  analyzer/loader with expression/token columns; converted parser EOF
  `fatal()` paths to recovered parse diagnostics; editable-method,
  interface-method-mismatch and compound-assignment diagnostics now name the
  receiver/operator and expected/found signatures; lowering errors go to
  stderr.  Updated `docs/language-manual.md`, `docs/language-design.md`,
  `skills/milk-tea/SKILL.md`, and added the reviewable
  `docs/migration-guide.md`.  `mtc test --mem` now applies the address-space
  cap with `prlimit --as=...` directly to the runner instead of a
  `bash -c 'ulimit -v ...'` wrapper, so the sandbox failure is independent of
  inherited environment size (fixes the environment-sensitive
  `test-mem-cap` CLI oracle case; `docs/testing.md` §3).
- **Build caches and platform status (W6)**: `.mti` files are path-qualified
  (`<module>-<module-path-hash>.mti`) with compiler identity, target platform,
  resolved path, source hash, and direct dependency digests/source hashes;
  stale importers are rejected by dependency-digest validation; cycle-member
  cache digests are recomputed against the canonical analysis layout context
  (fixes the warm interface-cache regression where 57 cyclic compiler modules
  fell back to full source reload; new regression tests in
  `module_loader_test.mt` and `interface_test.mt`).  Unit/object/binary keys
  include sanitizer mode, platform, and local C header content fingerprints;
  object hits use a recorded (size, mtime) stamp with content-hash fallback and
  skip writing unused `.c` files; unit-source lookup reads each file once;
  `mtc cache status` counts unit sources and interfaces; lowering skips
  serializing already interface-only modules.  Added a CI WASM job and
  `docs/build-guide.md` §8a platform status (Linux verified, WASM locally
  verified including `examples/string_test.mt`; `projects/tetris --platform
  wasm` documented as a gap because of `std.fs` + native raylib preparation,
  Windows cross/native unverified locally).
- **Benchmarks** (`docs/performance.md` §8): release drivers before/after,
  3 runs median (range), `--jobs 8`; `mtc` one-line body edit improved
  **5.84x** (14.594s -> 2.498s), `mtop` body edit **1.31x**, unchanged `mtc`
  warm 2.22s -> 2.22s with all 242 units `frontend=mti`; `mtc` clean build
  25.04s -> 23.98s; signature edits now correctly invalidate stale importers
  (`mtc` 15.28s -> 16.39s, `tetris` +7%, `mtop` flat).
- **Verification (final Tier 2, frozen sources)**: verified stage0 seed
  `mtc 0.39.1`; `refactor_guard --check --strict --ratchet` ok (baseline
  refreshed: `total_code` 169283 -> 170572, duplicated windows 1409 -> 1402 /
  lines 9376 -> 9346, over-limit functions 55 and files 17 unchanged, 0 unused
  dead exports, 7 test-only unchanged; `test_mt` 225 -> 244); `tools/bootstrap.sh`
  fixed point holds (`stage2.c == stage3.c`) and self suite 28 files / 0
  failed; `build/stage2/mtc test test/mt -I . --jobs 4` 239 files / 0 failed;
  conformance 83/83; strict-types census 0; `lsp_conformance` 40/40;
  `split_build` full ok; `watch_smoke --soak 100` ok; `wasm_smoke` ok; oracles
  `golden_cli` 285/285, `golden_diag`/`golden_lint`/`golden_format` differ=0;
  `format_lint` 960 files clean; examples sweep 320/0; `box2d_smoke`,
  `sdcpp_smoke`, `gen_editor_smoke`, `tetris_smoke`, `packed_assets_smoke`,
  `hot_reload_smoke`, `audio_bank_smoke`, `assets_cook`,
  `ecs_audio_assets_smoke` all ok; `docs_smoke` ok; `guard_tests` 15/0.
  **Pre-existing environment failure**: `async_smoke` fails on
  `examples/async_network_lobby.mt` (`FAIL: no servers` on this host's UDP
  broadcast discovery; reproduced identically with the baseline driver; noted
  as host-only caveat since Session 338).  `projects/mtc` suite green; all
  changed/added `.mt` files pass `format --check` and `lint` under the final
  stage2 compiler (including untracked new tests; diagnostics fixtures are the
  documented position-sensitive format/lint exclusion).  Not run locally:
  Windows cross/native (no mingw/zig) and browser UI WASM (only headless
  `wasm_smoke` + wasm build smoke).

### Session 346 — Second overhaul: scratch safety, bounded formatting, shutdown, verification gaps

- **Stale scratch marks (Task 1):** `std.mem.scratch.Mark` gained a `token`
  field; the runtime mints a process-global atomic lifetime token lazily per
  thread arena, stores it in TLS, clears it on `release`, and validates
  token/empty-sentinel/offset/forward-cursor before mutating.  Stale release
  marks, stale empty marks, cross-thread marks and forward rewinds trap with
  distinct diagnostics in isolated child processes; nested scopes, empty-mark
  reuse, alignment, large-block reuse and the 100k HUD test remain valid.
  C helpers are `mt_scratch_mark_state_v2(block, offset, token)` and
  `mt_scratch_reset_v2(block, offset, token)` (migration documented).
- **Normal shutdown (Task 2):** generated native `main` stores the user result
  first, then releases both thread arenas before returning (skipped under
  `__EMSCRIPTEN__`/`__wasm__`); the wrapper preserves nonzero exit status,
  user defers and scratch-free programs (zero scratch symbols emitted).
  Runtime worker trampolines (`mt_pfor_runner`, `mt_spawn_item_runner`,
  `mt_detach_runner`) release only newly created worker threads' arenas;
  main-thread chunks/fallbacks never release caller state.  Tests cover defer
  formatting, manual release/reuse, repeated release, repeated parallel for /
  parallel block / detach workers, and a nonzero-return standalone fixture.
- **Automatic formatting (Task 3):** a separate per-thread compiler-temporary
  arena uses shared block allocation; direct dynamic `f"..."` arguments are
  routed there only for simple synchronous statements whose callee is an
  ordinary non-async non-generic function proven non-retaining by the new
  intraprocedural analysis (`format_retention.mt`) or a declared foreign
  `str as cstr` plain/`in` scalar-or-void contract.  Statement marks/resets
  (`format_temp_scope.mt`) reclaim temporaries while preserving return/discard
  order; retained/unknown/method/generic/async/proc/lazy `hm_off` paths stay on
  public scratch and `str + str` keeps its documented lifetime.  Target tests
  cover saved slice, identity return, outer scratch, callee explicit scratch,
  nested/reentrant calls, proc capture and async boundaries.  Split unit keys
  include direct dependency source hashes only for modules with direct dynamic
  format calls, and a cached root with a stale scratch-runtime surface triggers
  one full-source incremental retry; new split/ordinary tests verify
  scratch-required add/remove and consuming↔retaining dependency edits in both
  warm and clean directions.  HUD table and representative C are recorded in
  `docs/performance.md` §9 and the final report.
- **Verification gaps (Task 4):** async task-root direct `Task[T]` expression
  bridges now release their compiler-generated proc capture env after the
  synchronous root call; isolated sleep/format/combo probes are Valgrind
  0 bytes/0 errors and LSan clean (baseline sleep/combo leaked 128 bytes in 8
  closures; sync format alone was clean before and after), with repeated
  completions covered in `async_memory_overhaul_test.mt`; public cancellation
  is not exposed by `std.async`.  Target layout now derives pointer width from
  platform (64-bit native vs wasm32): `fn` is 8/4 and `proc` is 32/16 with
  C-fixture `sizeof`/`_Alignof`/offset and callback checks; wasm32 compiles with
  `--platform wasm` and runs under node, native 64-bit executes directly.
  `test/mt/c_abi_layout_test.mt` and `docs/migration-guide.md` updated.
- **Verification (final Tier 2, frozen sources):** `tools/bootstrap.sh`
  fixed point holds (`stage2.c == stage3.c`), self suite 28 files / 0 failed;
  `build/stage2/mtc test test/mt -I . --jobs 4` 243 files / 0 failed;
  conformance 83/83; strict-types census 0; split_build full ok; watch_smoke
  `--soak 100` ok; golden_cli 285/285; golden_diag/lint/format differ=0;
  format_lint 968 files clean plus all 11 untracked `.mt` files formatted/lint
  clean; examples 320/0; wasm_smoke/docs_smoke/guard_tests (15/0) ok;
  strict_c (-Werror) ok; refactor_guard `--check --strict --ratchet` ok after
  reviewed baseline refresh (`total_code` 170572 -> 172395, duplicated lines
  9346 -> 9520, windows 1402 -> 1408, functions >=200 lines 55 -> 57, files
  17 unchanged, 0 unused dead exports, 7 test-only).  Targeted release tests
  and sanitizer tests for scratch/shutdown/format/async/ABI/HUD pass;
  `format_ownership_overhaul_test --sanitize` still reports the documented
  conservative 9-byte x2 retained heap format-local category (passes without
  sanitizer; the async sleep/format/combo probes above are leak-free).
  `examples/multithreading_test.mt` passes; `examples/async_stress_test.mt`
  32/32; the pre-existing `examples/async_network_lobby.mt` UDP lobby failure
  (`FAIL: no servers`) reproduces unchanged on final stage2 under equivalent
  conditions.  Not run locally: Windows native/cross and browser UI WASM.

### Session 347 — Pre-merge review fixes (second-overhaul branch)

- **Review baseline:** `81f123bee3e9c1615f4c9827da8e0079da1b08eb`.
  All findings were checked independently; no unrelated refactoring and no
  version/release/seed change.
- **Caller-owned stores (reproduced, fixed):** the retention pass previously
  treated a member/index assignment whose root was any local/parameter name as
  local taint.  `remember(dst: ref[SavedLine], value: str) { dst.text = value }`
  was therefore summarized non-retaining, so
  `remember(ref_of(dst), f"saved #{123}")` went to the statement-scoped
  compiler arena and `dst.text` dangled.  `format_retention.mt` now propagates
  taint only through a bare identifier that resolves to a local binding; every
  member/index/ref/pointer/span/collection/unknown store retains the view, which
  also covers aliases of caller storage and nested writes.  The local scalar
  copy consumer remains on the compiler-temporary fast path.
  `test/mt/mem_format_auto_test.mt` adds the caller-owned store, alias, nested,
  indexed, span, equal-length overwrite and compiler-arena reuse cases; the old
  compiler fails the store test and the final compiler passes.
- **Binding identity (reproduced, fixed):** locals/parameters are now keyed by
  analyzer binding ids (`identifier_sites`/`declaration_sites`) instead of
  flattened names, and unresolved local references disable the summary.  Tests
  cover global saved views assigned after/before sibling blocks declaring a
  same-named local, with compiler-arena reuse between assignment and assertion;
  old compiler fails, final passes.  A true local scalar copy consumer is the
  positive fast-path control.
- **Foreign boundaries and argument order (reproduced, fixed):** direct foreign
  lowering and wrapper summaries now share `foreign_param_is_borrowed_str` and
  `foreign_return_is_scalar_or_void` in `format_retention.mt` (plain/`in` mode,
  source `str`, `as cstr` boundary, scalar/void resolved return).  The shared
  `hud_ffi_fixture` C functions exercise plain, `in`, two-argument pair,
  non-scalar return, and an unknown/no-cstr boundary that retains the pointer;
  the old compiler accepted the wrapper summary for that unknown boundary and
  failed the pointer-reuse test, while the final compiler keeps it on public
  scratch.  Foreign and external named arguments are now reordered to
  declaration parameter order before lowering/type-substitution/mapping so
  direct calls, wrappers, inline mappings and extern calls use the resolved
  parameter position; tests include out-of-order named direct/wrapper/extern
  calls and a mixed two-string function where only the first argument is
  borrowed (mask bit positions verified by generated C).
- **Walkers (audited, hardened):** every `Expr`/`Stmt` variant is now explicit;
  harmless literal/reflection leaves return no taint, unknown forms set
  `all_retained`, match/when scrutinees retain their taint for payload/pattern
  bindings, and guard success/else bindings are tracked.  Added a match
  expression conservative-path test in `mem_format_auto_test.mt`.
- **Incremental cache (reproduced, covered):** `tools/mtc_tools/cmd_split_build.mt`
  adds `incremental_field_store_case`: a dependency changes from reading
  `value.len` to storing `line.text = value` with the same signature and back,
  in both split and single-file (ordinary) builds, warm and clean.  It checks
  executable output (`117 -> 116 -> 117`), root generated-C arena choice
  (`scratch -> compiler_temp`) and no-op/reused plans; stale compiler-arena C
  would fail the post-reuse assertion.  Existing scratch/retention incremental
  cases remain.
- **Sanitizer discrepancy resolved (pre-existing leaks isolated):** matched
  clean builds of base `5988bd7b` and the branch, under both LSan
  (`ASAN_OPTIONS=detect_leaks=1:abort_on_error=1`, no suppressions) and Valgrind
  (`--leak-check=full --show-leak-kinds=all
  --errors-for-leak-kinds=definite,indirect --error-exitcode=99`), agree on the
  new isolated probe `test/mt/fixtures/format_escape_leak_probe.mt` (run one
  `MTP_CASE` per process): synchronous saved slice, async returned format
  (`str`), and async reassignment-to-literal all leak `mt_format_str_make`
  buffers linearly in base and branch (16/64-call LSan: slice `118/502` bytes,
  async return/reassign branch `134/566` bytes vs base `390/1590` bytes; Valgrind
  reports the same bytes/blocks as `definitely lost`, no suppressions; live
  `mallinfo2` bytes at warm-up dropped/shutdown grow proportionally).  The
  difference is the repaired sleep closure: base leaks `256/1024` bytes in
  16/64 calls (`128` bytes per 8 closures earlier), branch has `0 bytes/0
  blocks` LSan/Valgrind and flat live bytes.  This is a pre-existing ownership
  design limit (escaping borrowed `str` views have no owner to release;
  async-CPS locals are conservatively retained); no escaping text was freed or
  checks disabled.  Compatible remedy: use `std.fmt.format`/`string.String`
  for owned text, or add an explicit owned-format return/ownership flag in a
  later design change; the targeted `format_ownership_overhaul_test --sanitize`
  run remains a documented pre-existing failure, while `async_memory_overhaul_test`
  and the sleep case are clean.

- **C ABI / cache compatibility:** `mt_scratch_mark_state_v2` and
  `mt_scratch_reset_v2` are versioned alongside the `Mark.token` layout change;
  `std/c/scratch_support.h` and `std/c/scratch.mt` use the v2 names.  Against a
  cache populated by 0.40.0 (`5988bd7b`) with `--split --shared-runtime`, the
  new compiler reports all unit-cache and runtime-object misses, regenerates
  from source with identical output, and matches a `--no-cache` cold build;
  old cached runtime/unit objects cannot be selected (compiler identity and
  generated source/header fingerprints are in the keys, and the signature
  symbols changed).  An old 2-argument shim compiled as a fresh
  `build.sources` C file or supplied as a prebuilt `.o` fails to link
  (`undefined reference to mt_scratch_mark_state`) instead of silently calling
  the new ABI.  External shims must be rebuilt against the updated header;
  migration guide updated.
- **HUD / Tetris re-run:** both 100,000-frame fixtures re-run on the final
  compiler: same checksums (`warmup=14659067648068110604`,
  `spike=12035420336271678524`, `final=12091124616851599113`), live public and
  compiler bytes `0` after every statement, compiler reserved `65536 -> 589825`
  (2 heap blocks total), teardown `0/0/0/0`.  Final three-run debug wall medians
  `69.855 ms` automatic / `67.602 ms` explicit; release `15.998 ms` / `16.412 ms`
  (see `docs/performance.md` §9).  Actual `projects/tetris` build with
  `--keep-c` shows all six dynamic `rl.draw_text(f"...")` calls in
  `main_Game_draw_sidebar`/paused using `mt_format_str_make_compiler_temp` with
  `mt_compiler_temp_mark_state`/`reset` around each statement; static
  `DrawText("...")` calls stay direct.  Paired old-81f/final HUD binaries are
  within noise or slightly faster (debug auto `65.019 -> 64.629 ms`, explicit
  `68.168 -> 67.540 ms`; release auto `16.094 -> 16.063 ms`, explicit
  `17.505 -> 16.418 ms`).
- **Final evidence:** bootstrap fixed point on frozen sources, `test/mt` 243/0,
  compiler self-tests 28/0, conformance 83/83, strict-types 0, split-build full
  ok, watch soak ok, golden CLI/diag/lint/format gates differ=0, format/lint on
  all changed `.mt` files clean, examples 320/0, strict C ok, wasm/docs/guard
  tools ok, targeted release and sanitizer tests pass (except the documented
  pre-existing format-local sanitizer leak above).  Refactor guard first
  compared against the untouched starting baseline (`total_code` 172395 ->
  172584 before any refresh, only the line-count ratchet over; no new
  structural failures), then baseline refreshed for the reviewed changes.

### Session 348 — Text ownership and lifetime correctness (text-ownership branch)

- **Base:** branch `text-ownership` from reviewed `f55b8d90`; `main` remains
  `5988bd7b` at start/end (the reviewed overlap is not merged into main).
  Design note: `docs/text-ownership-design.md` (options 1/2/3, exact examples,
  migration costs, inventory counts, preferred decision).
- **Baseline / candidate identities and tools:** baseline `f55b8d90` compiler
  built in a detached worktree with the verified stage0 seed (`--no-cache`),
  sha256 `4551869f321381e656748e48431e11df44ecb15a637e80d49392dc1a20f0ae64`
  (`mtc 0.40.0`); candidate is the bootstrap stage2 compiler, sha256
  `311a3758ad1cd87dce0f9c5ac69400ed67d388efd5e43dfa5992e5b12b873221`
  (`stage2.c == stage3.c`, fixed point). Host: GCC 16.2.1, Clang 23.1.7,
  Valgrind 3.25.1, Python 3.14.10, Linux 6.18.68 x86_64, i9-9900KF. Probe
  builds: `mtc build test/mt/fixtures/format_escape_leak_probe.mt -I .
  --no-cache --keep-c` and `--sanitize`; one process per `MTP_CASE`, with
  `MTP_N` 1/32/1024. Valgrind:
  `--leak-check=full --show-leak-kinds=all --errors-for-leak-kinds=definite,indirect
  --error-exitcode=99`. Each side used clean separate root/cache directories;
  generated C preserved under `evidence/{base,cand}_ext/probe_c/`.
- **Async ownership fix (implemented):** `format_escape.mt` now computes
  binding-id-based async format-local ownership facts (`decl_targets`,
  `assign_targets`, use-site `clear_sites`) plus lowerer helpers in `format.mt`,
  `async_cps.mt`, `statements.mt`, `lowering.mt`, `monomorphized.mt`. A
  companion owner slot (frame `owned_local_<name>` for CPS locals, C local +
  defer for no-await/plain async blocks) is distinct from the current `str`.
  Overwriting a managed local evaluates the RHS, stores the new value, then
  releases the previous owner exactly once and sets the new owner when the RHS
  is a direct heap format (literal/borrowed/scratch/new format all handled).
  Proven exposure (alias, slice, return, global/field store, call argument,
  proc/parallel capture, deferred escape, `=`/`?`/await assignment paths)
  detaches the owner with a zero assignment without freeing; frame
  release/cancel and plain-block defers release the surviving owner. Cancel
  clears the format field after release so a following `task.release` cannot
  double-free (exercised by the test's `task.cancel` API). `defer` reads the
  binding's current value at exit; a deferred use that escapes `s` still
  detaches, while a deferred read of a reassigned literal does not retain the
  old buffer.
- **Probe matrix (all values verified by probe exit 0 in live runs; LSan and
  Valgrind lost bytes/blocks agree in every row; indirectly/possibly/still
  reachable all 0):**

| Case | Baseline lost N=1 / 32 / 1024 (B/blocks) | Candidate lost N=1 / 32 / 1024 (B/blocks) | Candidate live delta at dropped N=32 (B) | Candidate RSS N=32 (KiB) |
|---|---|---|---:|---:|
| `sync_slice` | 7/1 / 246/32 / 9130/1024 | 7/1 / 246/32 / 9130/1024 | 5168 | 2216 |
| `async_return` | 8/1 / 278/32 / 10154/1024 | 8/1 / 278/32 / 10154/1024 | 7024 | 2216 |
| `async_reassign` | 8/1 / 278/32 / 10154/1024 | 0/0 / 0/0 / 0/0 | 6000 | 2164 |
| `sleep_closure` | 0/0 / 0/0 / 0/0 | 0/0 / 0/0 / 0/0 | 5920 | 2216 |
| `sync_direct_return` | 9/1 / 310/32 / 11178/1024 | 9/1 / 310/32 / 11178/1024 | 5168 | 2096 |
| `sync_slice_offset` | 8/1 / 278/32 / 10154/1024 | 8/1 / 278/32 / 10154/1024 | 5136 | 2152 |
| `owned_sync_slice` | 0/0 / 0/0 / 0/0 | 0/0 / 0/0 / 0/0 | 4176 | 2216 |
| `owned_async_return` | 0/0 / 0/0 / 0/0 | 0/0 / 0/0 / 0/0 | 6048 | 2216 |
| `owned_async_fmt` | 0/0 / 0/0 / 0/0 | 0/0 / 0/0 / 0/0 | 71856 | 2100 |
| `async_alias_slice` | 15/2 / 480/64 / 15360/2048 | 7/1 / 224/32 / 7168/1024 | 7376 | 2096 |
| `async_defer_read` | 16/2 / 512/64 / 16384/2048 | 8/1 / 256/32 / 8192/1024 | 7360 | 2100 |
| `async_defer_current` | 8/1 / 256/32 / 8192/1024 | 0/0 / 0/0 / 0/0 | 6272 | 2216 |

  Live heap is `mallinfo2` (`uordblks+hblkhd`) at `FORMAT_PROBE` labels; RSS is
  `/usr/bin/time -v` max RSS. The ~4–6 KiB warm-up component is runtime/libc
  working set, not lost blocks (Valgrind/LSan report 0). `owned_async_fmt`'s
  `71856` includes `scratch_reserved=65536`, `scratch_used=0`
  (`scratch_used/reserved` printed by the probe); shutdown falls to `7104`
  after main-arena cleanup. Stack attribution: `sync_slice`,
  `sync_direct_return`, `sync_slice_offset` lost at `mt_format_str_make` from
  the format-local make sites; `async_return` and baseline `async_reassign`
  lost at `mt_format_str_make` in the task `__resume`; candidate
  `async_reassign`/`async_defer_current`/`sleep_closure` have zero lost blocks;
  candidate `async_alias_slice`/`async_defer_read` retain only the original
  aliased/sliced base allocation (one 7/8-byte block per call) and do not free
  churn/current owners; all three owned alternatives are zero lost on both
  baseline and candidate. Original escaping programs still leak; a rewritten
  example does not change that.
- **Tests added:** `test/mt/format_text_ownership_test.mt` (15 tests):
  async literal reassign; overwrite with literal/format/borrowed; 512-iteration
  bounded loop; CPS-frame and plain-block loop locals; early return/branch
  join; Result error propagation; repeated completions; side-effect
  interpolation exactly once; 256-call live-growth check; cancel cleanup;
  no-await async reassignment; current-binding defer; owned `String` move/
  release across async; owned `fmt.format` with scratch mark/reset across
  async; older-view lifetime across owner replacement. It passes normal and
  `--sanitize`; the reviewed baseline compiler fails the two live-growth
  assertions normally and leaks under `--sanitize`.
  `test/mt/format_text_ownership_views_test.mt` (3 tests) preserves alias/slice
  and deferred-read correctness normally; under LSan it intentionally reports
  the conservatively retained aliased base allocations (no UAF) and is tracked
  as the remaining escaping-view policy cost. Probe fixture gained
  `sync_direct_return`, `sync_slice_offset`, `owned_sync_slice`,
  `owned_async_return`, `owned_async_fmt`, `async_alias_slice`,
  `async_defer_read`, `async_defer_current`; original cases remain intact.
- **Opt-in lint:** `temp-string-escape` binding warnings now carry the escaping
  identifier's precise line/column/length; expression statements get an
  expression column; `Warning`/`Diag` carry optional safe repair span/text.
  `fix_engine` adds `temp-string-escape` to fixable rules and applies only
  pure string-literal concatenation folds (`"a" + "b"` -> `"ab"`) in flagged
  local/global initializer declarations, with parse/analysis validation;
  `fix_engine_test.mt` covers local and global repairs and `linter_test.mt`
  checks use-site location plus input-view/static-literal control (returning
  an input view and `"static-literal"` stay clean; input `+` still warns).
  Dynamic escapes remain diagnostic-only; no default build diagnostic changes.
- **Verification (frozen sources):** bootstrap fixed point (`stage2.c ==
  stage3.c`) + self 28/0; `test/mt` 245/0; compiler self-tests 28/0;
  conformance 83/83; strict-types 0; split-build full ok; watch soak 100 ok;
  goldens CLI 285/285, diag 454 files differ=0, lint 581 files differ=0,
  format 795×3 files differ=0; `format_lint.sh` all 983 tracked sources
  format and lint clean (after adding the new test files); examples 320/0;
  strict C `-Werror` ok; tetris Xvfb smoke ok; wasm/docs smoke ok; guard tests
  15/0; refactor guard ok after reviewed baseline refresh (`total_code`
  172584 -> 173747, functions >=200 57 unchanged, files >=2000 17 unchanged,
  duplicated lines 9520 -> 9545 / windows 1408 -> 1409, 0 unused dead exports,
  same 7 test-only exports). `tools/build_tools.sh` and dev build ok.
  Targeted normal release/sanitize runs pass for ownership tests, scratch
  lifetime/shutdown, HUD, format_auto, async memory, C ABI; cancel test
  passes. `format_ownership_overhaul_test --sanitize` still fails the
  documented pre-existing format-local retained-allocation category
  (unchanged; normal run passes, probe isolates it). Host limitation
  `examples/async_network_lobby.mt` UDP discovery `FAIL: no servers` remains
  unrelated; `async_stress_test` 32/32 and multithreading tests pass.
- **HUD:** both 100k fixtures rerun baseline/candidate debug/release three
  times: checksums identical (`warmup=14659067648068110604`,
  `spike=12035420336271678524`, `final=12091124616851599113`), live public and
  compiler used 0, compiler reserved `65536 -> 589825` with 2 heap blocks
  steady-state, teardown `0/0/0/0`; ASan/UBSan/LSan clean (fixture returns
  `checksum & 127` = 9 by design). Candidate medians: debug automatic
  70.254 ms / explicit 73.191 ms; release automatic 16.963 ms / explicit
  17.273 ms; paired baseline 70.254 / 73.369 and 16.958 / 17.375 ms — no
  regression (explicit release had one host-noise outlier); details in
  `docs/performance.md` §9.
- **Maintainer decisions left open:** accept Option 1 explicit-owner migration
  for escaping text (or another option), future owned-format return/ownership
  design, and merge/release/version/seed actions. No public str layout/syntax
  or accepted-source semantics changed; original escaping programs still leak.

### Session 349 — Option 1 text-ownership migration

- **Decision and scope:** maintainer approved Option 1 (keep `str` borrowed;
  diagnose escaping compiler-owned formatted locals; migrate persistent text to
  explicit `string.String` or caller storage) and the recommended staged plan:
  migrate the definite escape sites first and keep the opt-in diagnostic /
  legacy retention during the migration period. No public `str` layout, syntax,
  ABI, or escaping codegen rule changed; original leak probes remain intact and
  still leak for comparison.
- **Standard library (6 sites):** `std/http/server.mt` `send_error` and
  `send_file_response` now build bodies/headers in explicit `string.String`
  owners with `defer: ...release()` and pass `.as_str()` spans across awaits.
  `std/raylib/debug_console.mt` passes direct `f"..."` arguments to the
  borrowed `str as cstr` `rl.draw_text` boundary; generated C for the
  `tracy_profiler` example shows compiler-temporary mark/reset around each call
  (`mt_compiler_temp_mark_state` + `mt_format_str_make_compiler_temp`), with no
  per-frame heap format allocation.
- **Compiler (7 non-loop sites):** `lsp/hover_docs.mt` and
  `lsp/navigation.mt` fold pure string-literal concatenations to static
  literals; `lsp/debug_ast.mt` uses explicit `string.String` owners for
  `constraint_prefix`, `member_cp`, and `scp` prefixes with releases after use;
  `sexpr.mt` stores synthesized `@lifetime` strings in `SexprContext.owners`
  until `render_value` completes and releases them before returning.
  `mtc lint --select temp-string-escape` is clean of definite escapes on all
  four files; `debug_ast.mt` retains 121 loop hints for scratch-backed `+`
  temporaries.
- **Examples and bundled stress:** `examples/comptime.mt` folds
  `CONCAT_FOLDED`; `examples/language_baseline.mt` folds `str_concat_demo`
  literals and returns an owned
  `std.fmt.format(...)` `string.String` from `format_demo`, released in
  `main`; `examples/option_and_result_surface.mt` maps the error through
  `fmt.format` and releases the owned error text; `examples/string_test.mt`
  owns its formatted comparison text; `projects/stress/src/engine/math.mt`
  returns an owned `string.String` from `format_strings_demo`, released in
  `projects/stress/src/main.mt`. All changed files are clean of definite
  `temp-string-escape` warnings (loop hints remain where applicable).
- **Verification (frozen sources):** bootstrap fixed point (`stage2.c ==
  stage3.c`; stage2 sha256
  `c32eca1d031b80f438e66e42cfb191e5eba4b1ac2085e84b685fe86cdbf90b31`) and
  self-tests 28/0; `test/mt` 245/0; compiler tests 28/0; conformance 83/83;
  strict-types 0; split-build full ok; watch soak 100 ok; goldens CLI 285/285,
  diag `452 files changed=78 unrecorded=10 differ=0`, lint `578 files
  changed=156 unrecorded=22 differ=0`, format `790 files x 3 modes differ=0`;
  `format_lint.sh` 983 files clean; examples 320/0; strict C `-Werror` ok;
  tetris Xvfb smoke ok (5 frames); wasm/docs smoke ok; guard tests 15/0.
  `examples/string_test.mt`, `examples/option_and_result_surface.mt`,
  `examples/comptime.mt`, `examples/language_baseline.mt` build/run; stress
  run exits 242 on both baseline and candidate (existing fixture return value).
  Targeted sanitizer: `format_text_ownership_test` 15/15 clean;
  `format_text_ownership_views_test` retains the expected alias/slice
  allocation by policy. `format_ownership_overhaul_test --sanitize` remains
  the previously documented pre-existing leak category; no lowering/format
  code changed in this session. HUD performance fixtures were not re-run
  because no formatting/HUD path changed; Session 348 evidence remains valid.
- **Refactor baseline:** refreshed for the reviewed migration-only structural
  change: `total_code` 173747 -> 173773, functions >=200 57 unchanged, files
  >=2000 17 unchanged, duplication windows 1409 -> 1414 / duplicated lines
  9545 -> 9546, 0 unused dead exports, same 7 test-only exports (`dump_ir` line
  shifted 1107 -> 1132).
- **Remaining follow-up:** make the escaping formatted-local diagnostic
  mandatory and remove implicit process-lifetime retention for arbitrary
  escaping formatted locals once the migration period ends; clean up remaining
  loop-hint scratch temporaries. Merge, publication, version bump, release
  artifacts, and seed refresh remain with the maintainer.

### Session 350 — mandatory text-ownership diagnostic and loop cleanup

- **Mandatory diagnostic:** the loader now runs
  `temp_string_escape.check_source_file` after semantic diagnostics for fresh,
  cached, and cyclic modules (skipping `interface_only` modules) and converts
  warning-severity escape findings into `error[temp-string-escape]`
  `LoadDiagnostic` entries with code, line, column, and length. Loop hints stay
  advisory (`mtc lint` still reports warning/hint and `--fix` literal folds).
  Linter precision was tightened for read-only `str` methods, named arguments
  to local functions/value methods, explicit non-`str` local annotations, safe
  `reinterpret`/`size_of`/`align_of`/`offset_of` specializations, and loops
  protected by `scratch.reset` (a reset lowers active loop depth for the
  protected body so nested loops are evaluated independently).
- **Retention removed:** `lowering` no longer runs `collect_format_escapes` or
  carries `format_state.escaped`; `format_escape.mt` now holds only async
  format-local ownership facts and `is_dynamic_format_init`. Removed
  `filter_return_format_cleanups` and the now-unused
  `format_owning_target_type` drop rule. Sync declarations, assignments,
  guards, and returns keep dynamic-format release cleanups; managed async
  locals use companion owner slots (cleared on exposure), and non-managed
  async format locals record frame
  fields released at task completion/cancel. Accepted programs no longer hide
  escaping formatted allocations for process lifetime; legacy escaping probes
  fail compilation instead of leaking.
- **Loop-hint cleanup:** `mtc lint --select temp-string-escape -I .` is clean
  over 774 files in `std`, `projects/mtc/src`, `examples`, `projects/tetris`,
  `projects/stress`, and `projects/mtop`. `lsp/debug_ast.mt` replaces its 121
  loop `+` scratch temporaries with per-loop owned `string.String` prefix
  buffers and `join_prefix_2..5` helpers (keeping compiler modules free of
  `std.mem.scratch` call sites so the seed-stage bootstrap links);
  `main/pack_cli.mt`, `packages/manager_cli.mt`, and
  `stress/src/engine/compile.mt` use owned sinks/returns. Thirty example files
  add `scratch.mark()` + `defer: scratch.reset(mark)` around 35 loop bodies.
- **Tests and conformance:** added conformance error cases
  `text_escape_local_return`, `text_escape_global_store`, and
  `text_escape_return_direct` plus clean explicit-owner reads
  `text_owned_reads_clean` (conformance 87/87). Rewrote
  `format_ownership_overhaul_test.mt` and
  `format_text_ownership_views_test.mt` for explicit owners/current-binding
  defers, added a sync non-escaping cleanup live-bytes test to
  `format_text_ownership_test.mt`, and updated
  `projects/mtc/test/lowering_test.mt` to expect the retained return release
  cleanup. Original `test/mt/fixtures/format_escape_leak_probe.mt` remains
  intact and `mtc check` now fails it with one `error[temp-string-escape]`.
- **Verification (frozen sources):** bootstrap fixed point (`stage2.c ==
  stage3.c`, sha256 `a69ab4d464c472ddcd02ce6907e3cf1f76543ae95aa712e0c9c0b7629ff41921`;
  stage2 binary sha256
  `8f4649412c87ab5ec95d367ce14fa175e31e652225d7dd7687e500b71623acfb`) and
  self-tests 28/0; `test/mt` 245/0; compiler tests 28/0; conformance 87/87;
  strict-types 0; split-build full ok; watch soak 100 ok; goldens CLI 285/285,
  diag `422 files changed=108 unrecorded=10 differ=0`, lint `547 files
  changed=187 unrecorded=22 differ=0`, format `758 files x 3 modes changed=206
  unrecorded=106 differ=0`; `format_lint.sh` 983 files clean; examples 320/0;
  strict C `-Werror` ok from rebuilt `tmp/mtc-dev`; tetris Xvfb smoke ok
  (5 frames); wasm/docs smoke ok; guard tests 15/0. Targeted sanitizer runs:
  `format_text_ownership_test`, `format_text_ownership_views_test`, and
  `format_ownership_overhaul_test` all pass (the first two with `--sanitize`).
  Advisory loop-hint compile probe runs (exit 9) while emitting a lint hint;
  test/conformance trees still report the 27 intentional warning/hint sites
  (leak probes, diagnostic conformance cases, and memory test loops).
- **Refactor baseline:** refreshed for the reviewed final structure from the
  Session 349 baseline: `total_code` 173773 -> 173908, functions >=200 57
  unchanged, files >=2000 17 -> 18 (`lsp/debug_ast.mt` 2472 -> 2855 for the
  loop prefix buffers/helpers), duplication windows 1414 -> 1406 / lines
  9546 -> 9530, 0 unused dead exports, same 7 test-only exports. `tools/gates.sh`
  still reports its pre-existing unclassified `projects/stress/` diff path;
  gates were run individually with `--areas` (`examples`, `compiler_core`,
  etc.) and the gate commands themselves passed.
- **Maintainer decisions left open:** merge, publication, version bump, release
  artifacts, and seed refresh. No public `str` layout, syntax, or C ABI change.

### Session 351 — Release 0.41.0

- **Merge:** fast-forwarded `main` from `5988bd7b` (`v0.40.0`) to
  `66c4906a` (`text-ownership`), incorporating Sessions 346–350.
- **Version and docs:** bumped `cli_help.VERSION` and help banner to
  **0.41.0**, plus version-bearing README, language manual, LSP plan, Docker
  references, and `docs/index.html`; corrected the remaining README/index
  ownership prose to mandatory `error[temp-string-escape]` with no implicit
  process-lifetime retention. Re-recorded the 20 version-bearing CLI golden
  rows (`golden_cli` 285/285; all other rows unchanged).
- **Tool harness cleanup:** after refreshing the seed, the 0.41.0 mandatory
  diagnostic rejected 10 escaping compile-time literal concatenations in
  `tools/mtc_tools/cmd_split_build.mt` (9) and `cmd_wasm_smoke.mt` (1);
  folded them to adjacent string-literal continuations. Added explicit
  `scratch.mark()`/`reset` scopes to the two remaining loop-hint sites in
  `tools/mtc_tools/common.mt` and `cmd_golden_cli.mt`. `mtc lint --select
  temp-string-escape -I . tools` is clean and `mtc-tools` rebuilds with the
  refreshed seed.
- **Release:** `tools/release.sh --version 0.41.0 --refresh-seed --install`.
  Artifact `dist/mtc-0.41.0-linux-x86_64.tar.gz` (13,457,890 bytes, sha256
  `07fee49c51716ba68406af9455acd0ece48dc05e0a52570e0dfebd11ec3a7ca5`);
  seed `vendor/bootstrap/linux-x86_64/mtc` (8,494,488 bytes, sha256
  `6899e759ca4fa62fc72ed1b8f0575600881dc29dab8865b4972da9854fdb4ff5`);
  deterministic second packaging matched the checksum; clean-path release
  smoke and Ubuntu 24.04/Arch container smokes green; installed locally as
  `mtc 0.41.0`; tagged **v0.41.0**.
- **Verification (frozen sources + refreshed seed):** bootstrap fixed point
  holds (`stage2.c == stage3.c`) and self-tests 28/0; `test/mt` 245/0;
  compiler tests 28/0; conformance 87/87; strict-types 0; split-build full ok;
  golden CLI 285/285; golden diag/lint/format `differ=0`; `format_lint` 983
  files clean; examples 320/0; tools gate (dev build, tools rebuild, guard
  tests 15/0, strict refactor guard) green; tetris Xvfb smoke 5 frames;
  wasm/docs smokes ok. The known pre-existing host limitation remains
  `async_network_lobby` UDP broadcast discovery; Windows and browser UI WASM
  remain unverified locally.

### Session 352 — CI tcache-fill calibration for async heap-growth test

- **Failure:** CI on Ubuntu 24.04 failed
  `test_async_reassign_loop_no_heap_growth` in
  `test/mt/format_text_ownership_test.mt`, both in the `tests` job and the
  split-build test run.
- **Root cause:** glibc before 2.41 allocates `calloc` chunks outside tcache;
  repeated libuv runtime creation/free fills the per-size tcache bins, and
  `mallinfo2` counts those freed tcache entries as live until the bins
  saturate (7 entries on glibc 2.39). One warm call left ~9.3 KiB of
  one-time allocator accounting against a 2048-byte bound. Valgrind confirmed
  0 leaks (2058 allocs, 2058 frees).
- **Fix:** warm 16 iterations before sampling the baseline.
- **Verification:** full test file and equivalent Ubuntu 24.04 glibc 2.39
  binary pass (delta 0); local `test/mt` 245/0; changed file lint and golden
  format clean; conformance 87/87; strict-types 0; imported bindings 29/29;
  docs smoke and strict refactor guard green.

### Session 353 — LSP workspace-index walk and VS Code LSP status bar

- **Reported timing:** `mtc lsp` inside VS Code became extremely slow to answer
  after opening a `.mt` file, while it had taken a few seconds in earlier
  releases.  Multi-root support (`eab64fef`) was not the cause: the measured
  workspace is single-root and `workspace_index_roots` returns the same root
  before and after that commit.
- **Root cause:** the workspace symbol-index walk (`lsp/workspace_index.mt`)
  skipped `build`, `tmp`, `third_party`, `node_modules`, `coverage`, `target`
  and hidden directories, but not `dist`.  The repo's gitignored `dist/`
  holds 89 unpacked release trees with 18,776 `.mt` files (mostly duplicated
  `std/`); `codeLens/resolve`, `workspace/symbol`, completion resolve and
  cross-file references trigger the synchronous index build, so the first such
  request blocked the single-threaded server while parsing all of them.  On
  the 0.41.0 release binary `codeLens/resolve` took 13,987 ms on the repo root
  vs 706 ms on the same tree without `dist/`; the debug `build/stage2/mtc`
  binary that VS Code launches timed out the 20 s probe and was 3–5x slower
  than the release build on the same workload.
- **Fix (LSP):** `skip_entry` now also skips `dist`, `out` and `temp` (matching
  `pack/collect.mt`'s default output/cache exclusions).  Added
  `test_index_skips_generated_output_directories` in
  `projects/mtc/test/lsp_index_test.mt` covering root-level and nested skipped
  directories.  After the fix the repo index build is ~2.3 s on the debug
  `build/stage2/mtc` binary (measured `codeLens/resolve` 2,314 ms on the full
  repo; the release build's no-`dist` equivalent is ~0.7 s) for ~1.2k real
  `.mt` files instead of scanning 18,776.
- **Fix (VS Code extension):** `MilkTeaLspClient` now reports lifecycle state
  (`disabled`, `starting`, `retrying`, `running`, `stopping`, `stopped`,
  `failed`) to the extension; `extension.ts` owns a status bar item showing
  the current state with a spinner while starting/retrying/stopping and click
  through to the Milk Tea LSP output channel.  Extension typecheck, bundle,
  `.vsix` packaging, and local install pass.
- **Verification:** `tmp/mtc-dev test projects/mtc/test/lsp_index_test.mt -I .
  --timeout 120` 8/8; `tmp/mtc-dev test projects/mtc -I . --timeout 120`
  28 files / 0 failed; `tmp/mtc-dev test test/mt -I . --timeout 120` 245/0;
  `tools/mtc-tools lsp_conformance --bin build/stage2/mtc` 40/40;
  `tools/mtc-tools refactor_guard --check` ok; `tools/bootstrap.sh` fixed
  point holds (`stage2.c == stage3.c`) and self suite 28/0; changed `.mt`
  files format-check and lint clean; `tools/gates.sh --areas lsp --only
  valgrind_lsp,soak --run` reports 0 valgrind memory errors and soak 253.0
  KB/cycle (full mode, 200 cycles).  The valgrind gate's definite-leak budget
  is red at 619,848 bytes (the same 0.41.0 release binary reports 619,884
  bytes in the interface/ast_formatter path; pre-existing and unrelated to
  this change).

### Session 354 — Automatic VS Code extension publishing

- **Marketplace setup:** configured the `teefan` publisher Trusted Publishing
  policy for GitHub Actions (`teefan/mt-lang`, workflow
  `publish-vscode.yml`), so publishing uses GitHub OIDC and stores no PAT.
- **Tooling:** upgraded `bindings/vscode` from `@vscode/vsce` `^2.24.0` to
  `^4.1.1` (supports `vsce publish --oidc`), added the MIT `LICENSE` file to
  the extension package, removed `--skip-license` from `npm run package`, and
  bumped the extension version to `0.2.3` (status bar lifecycle indicator
  included).
- **Workflow:** added `.github/workflows/publish-vscode.yml`: triggered by
  tags `extension-v*` or `workflow_dispatch` with a matching version input;
  verifies the tag/input equals `bindings/vscode/package.json`, runs
  `npm ci`, `npm run compile`, packages `milk-tea-lang-<version>.vsix`,
  uploads it as an artifact, and publishes with
  `vsce publish --oidc --packagePath`. Added a normal CI `extension` job in
  `.github/workflows/ci.yml` running `npm ci && npm run package`.
- **Docs:** documented the tag/version release flow in
  `bindings/vscode/README.md`.

### Session 355 — Workspace pull-diagnostic latency and status bar visibility

- **Follow-up report:** VS Code was still slow after the Session 353 index
  fix, and the status bar appeared empty.  The latest LSP log showed the real
  remaining blocker: VS Code's automatic `workspace/diagnostic` pull took
  **34,638 ms** (it ran after `initialized`, before the open document was
  serviced).
- **Root cause:** `workspace/diagnostic` scanned up to 500 indexed files and
  called the full loader-backed `collect_diagnostics` for every one, loading
  and analyzing each file's complete import closure.  VS Code pulls workspace
  diagnostics on startup and re-polls every ~2 s because the server advertises
  `workspaceDiagnostics: true`; each poll also re-read every file from disk.
- **Fix (LSP):** closed workspace files now use a fast cached single-file
  diagnostic path (`parsed_analysis_for` keeps lex/parse diagnostics and
  `collect_diagnostics_fast` reports lex/parse/semantic items) while open
  documents keep the full loader + lint path.  Open documents are listed first
  in `workspace_diagnostic_paths`, the workspace scan bound is 100 files, and
  `append_workspace_document_report` uses `Workspace.document_text` (stat-cached
  hash and text) instead of re-reading each file.  Measured on the repo root
  with the rebuilt debug `build/stage2/mtc`: first `workspace/diagnostic`
  2,665 ms (down from 34,638 ms), repeat poll 6.7 ms; the repo index build
  remains ~2.3 s.
- **Fix (VS Code extension):** status bar item priority raised to 10000 so it
  is not hidden by status-bar overflow, and status transitions are logged
  (`LSP status: ...`) to the Milk Tea LSP output channel.  Extension version
  bumped to `0.2.4`.
- **Verification:** `tmp/mtc-dev test projects/mtc -I . --timeout 120`
  28 files / 0 failed; `tools/mtc-tools lsp_conformance --bin tmp/mtc-dev`
  40/40; `tools/bootstrap.sh` fixed point holds (`stage2.c == stage3.c`) and
  self suite 28/0; changed `.mt` files format-check and lint clean;
  closed-file fast diagnostics verified to report the `sema/error` on both
  open and unopened fixtures.  Refreshed `tools/refactor_baseline.json` for
  the reviewed LSP changes: `total_code` 173908 -> 174037, other structural
  metrics unchanged; `refactor_guard --check --strict --ratchet -q` ok.

### Session 356 — `mtc inspect` v1 and Boba live compiler integration

- **Compiler surface:** added `mtc inspect PATH|PACKAGE --format json` using the
  checked loader/package/dependency/platform resolution without lowering,
  linking or executing user code, and without writing project artifacts.
  New modules `projects/mtc/src/mtc/inspect.mt` and
  `projects/mtc/src/mtc/inspect/{json,source,context,types,attributes,declarations}.mt`,
  CLI dispatch in `projects/mtc/src/mtc/main/inspect_cli.mt`, help/discovery
  wiring, docs `docs/compiler-inspect.md`, checked example
  `test/inspect/{example.mt,example.inspect.json}`, focused tests
  `projects/mtc/test/inspect_test.mt` (5/5), and smoke
  `tools/inspect_smoke.sh`.
- **Contract:** deterministic neutral `mtc.inspect.v1` with `modules`/
  `declarations`, structured types (aliases, generics, references, external
  targets, literals), validated typed attribute arguments, documentation,
  POSIX relative paths and real half-open ranges; sorted unordered metadata
  while preserving declaration/field/parameter/member source order;
  `MT_LANG_COMMIT`-based identity (never checkout paths); structured
  `inspect/*` diagnostics and empty stdout/exit 1 on failure.  The Boba
  adapter commit consumes the new frozen shape (the old mock-only
  `components` fixture shape is rejected).
- **Boba downstream integration:** `tools/boba_inspect_ci.sh` builds/verifies
  a candidate compiler and runs Boba's live inspection suite with matching
  `std`; `.github/workflows/boba-inspect.yml` defines the local/gated CI path
  (unrun hosted; candidate adapter commit local).  Boba commit
  `34e8f5e36873ab6ed6ef6dd4ce6ed9fa6d7f99c5` on
  `work/compiler-inspect-adapter` contains the adapter, tests and docs;
  candidate evidence lives in `tmp/boba_inspect_evidence.json`.
- **Verification:** bootstrap fixed point holds; self suite 29 files/0 failed;
  `test/mt` 245/245; projects 28/28; `inspect_test` 5/5; smoke OK; golden CLI
  `285/285` differ=0 (reviewed re-record), golden diag/lint/format differ=0;
  conformance 87/87; strict-types 0; split-build full, watch soak 100,
  strict-c, format lint (993 files) and strict refactor guard ok.  Boba pinned
  verification green (8 dev files/0 failed, cross-package 1/1, sanitizers/
  Valgrind) and all 15 live-inspection integration evidence lines passed
  (Lantern/Orchard/Workshop runners built/run, clean vs incremental
  byte-identical, imported edits stale/regen, attribute removal, broken-source
  preservation, no `parse` invocation).  Handoff: `docs/handoff-m1.md`.

### Session 357 — native strict JSON and numeric fidelity

- **Strict module:** added `std.json.strict` (`std/json/strict.mt`) with
  exact signed 64-bit ints, finite binary64 floats, duplicate-key rejection
  after escape decoding (hash index O(1)), surrogate/NUL/escape/UTF-8
  validation with 1-based line/byte-column and 0-based offset errors,
  configurable byte/depth/item limits, partial-tree cleanup, deterministic
  compact/pretty rendering (stable O(n log n) bytewise key sort, array order
  preserved, shortest round-trip float formatting with `.0` kind marker and
  `-0.0`, non-finite/invalid-UTF-8 rejection).  Added `std/c/json_support.h` +
  `std/c/json.mt` (`localeconv` decimal point) for locale-independent numeric
  parse/render, `test/mt/json_strict_test.mt` (9 tests incl. 4,096-key object
  and partial-failure loops), `docs/strict-json.md`, and
  `tools/json_strict_locale_smoke.sh`.  Existing `std.json` and `std.fmt`
  behavior was preserved for current consumers.
- **Boba M2:** fixed `packages/runtime/src/boba/runtime/json.mt` (shortest
  round-trip float output, integral/signed-zero float fidelity, locale-safe
  parse/render, nested render validation, exact UTF-8 locations, container
  depth, O(1) duplicate map, O(n log n) key sort, partial cleanup), full
  precision display/bounds in `value.mt`/`generator.mt`, 7 JSON tests,
  regenerated example adapter/manifest fingerprints (descriptors unchanged),
  documented hash/snapshot/journal audit in `BobaEngine/docs/json.md`, and
  added candidate shared adapter + `tools/json_shared_migration_test.py`.
  Boba commits: implementation `c7c6436c7e8065e9829f592ab9580079e10b650b`
  plus docs follow-up; candidate validation passed 44/44 tracked fixtures,
  4/4 edge, 14/14 error fixtures, suites 42/17/1/2/2/5, Valgrind clean and
  shared-backed Workshop `scenario.workshop_baseline`.
- **Verification:** focused 9/9 normal and `--sanitize`; locale smoke 4/4;
  bootstrap fixed point holds; `test/mt` 246/246; conformance 87/87;
  strict-types 0; golden CLI 285/285 differ=0 (2 reviewed `std list` rows),
  diag/lint/format differ=0; `format_lint` 996 clean; refactor guard strict
  ratchet, split-build full, watch soak 100, docs smoke ok.  Boba pinned
  `./tools/verify.sh` green (`verification OK`, runtime 8/dev 6/example 1 each/
  cross 1 files, sanitizer/Valgrind clean, all case suites/demo passed).
  Handoff: `docs/handoff-m2.md`.  Hosted CI remains unrun.

### Session 358 — durable filesystem and advisory-lock primitives

- **Shared module:** added `std.fs.durable` (`std/fs/durable.linux.mt`,
  `std/fs/durable.mt` explicit-unsupported fallback, `std/c/durable.mt`,
  `std/c/durable_support.h`) with exclusive same-directory temp creation,
  complete writes/EINTR handling, fsync/checked close, atomic rename,
  parent-directory sync, durable directory creation, blocking/nonblocking
  shared/exclusive `flock` locks, explicit `FileLock.release()`, staged
  `WriteOutcome` states (`durable` vs `replaced_uncertain`), and generic
  caller-owned `StageHook`/`hook_context` fault injection.  Documented
  Linux/POSIX guarantees, advisory/network-FS caveats and non-atomic
  `write_*_durable` semantics in `docs/durable-fs.md`.
- **Tests/consumer:** added `test/mt/fs_durable_test.mt` (4 tests covering
  injected failures before/after rename, cleanup, durable write/dir creation,
  same-process lock contention/shared/exclusive/release) and
  `tools/fs_durable_smoke.sh` (nonblocking/blocking contention, process-exit
  release, concurrent readers/writers).  Migrated compiler
  `projects/mtc/src/mtc/packages/lock.mt` to `durable.write_text_atomic`.
- **Boba M3:** added candidate `packages/dev/candidate/boba/dev/io_util.mt`
  wrapping shared primitives while keeping `BOBA_TEST_IO_FAIL_POINT`/
  `BOBA_TEST_SHARED_LOCK_PROBE`, `BOBA_IO`/`ATOMIC_POST_RENAME_CODE` mapping
  and all journal/recovery/undo policy in Boba; added
  `tools/durable_shared_migration_test.py`, which overlaid the candidate and
  ran Boba's full verification with candidate compiler (`verification OK`,
  crash matrix/reader isolation/retries/sanitizers/Valgrind all green).  Boba
  commit `2609c5fb3b816aa53c620c824ad38b0575acf7ba` plus docs follow-up;
  evidence `tmp/durable_shared_migration_evidence.json`.
- **Verification:** bootstrap fixed point holds; `test/mt` 247/247;
  `projects/mtc/test` 29/29; fs_durable 4/4 normal and `--sanitize`; smoke OK;
  conformance 87/87; strict-types 0; strict C `-Werror` self-build ok;
  golden CLI 285/285 differ=0 (2 reviewed `std list` rows), diag/lint/format
  differ=0; format_lint 1000 files clean; strict refactor guard, split-build
  full, watch soak 100, docs smoke ok.  Boba pinned and shared-candidate full
  verifications green.  Handoff: `docs/handoff-m3.md`.  Hosted CI unrun.

### Session 359 — typed JSON serialization layer

- **Shared module:** added `std.json.codec` (`std/json/codec.mt`) over
  `std.json.strict` with explicit composable `Codec[T]` values for booleans,
  range-checked integers, bounded int64, finite doubles, owned strings,
  `Option[T]`, `vec.Vec[T]`, reflection-based structs, reflected enums,
  tagged variants and custom codec callbacks.  Struct codecs use
  `fields_of(T)`/`offset_of(T, field)`, validate field-spec coverage/duplicates
  and per-specialization codec type tags, and support unknown/missing
  policies, JSON rename, defaults and skipped fields.  Errors carry
  deterministic paths (`$`, `.name`, `[index]`, bracket-quoted keys) and
  line/column/offset for strict JSON failures; partial encode/decode cleanup
  and recursive ownership release are explicit with reference-counted codec
  contexts.  Captured-proc leaks are avoided with `fn` callbacks.
- **Docs/tests:** added `test/mt/json_codec_test.mt` (6 tests covering neutral
  fixtures, ranges, nested structs/strings/options/vectors, policies, enums,
  tagged variants, custom codecs, error paths and cleanup) and
  `docs/typed-json.md`; documented the current `when T == named/generic type`
  compiler limitation with a minimal reproducer and why no compiler extension
  was needed.  Reviewed re-record of the two `std list` golden rows for
  `json.codec`.
- **Boba M4:** added candidate `packages/runtime/candidate/boba/runtime/typed_transfer.mt`
  implementing a staged `ResolvedResource` transfer codec plus a Boba-owned
  `FieldValue` wire codec, `tools/typed_json_transfer_test.mt` (3 tests) and
  `tools/typed_json_migration_test.py` (isolated overlay, normal and
  `--sanitize` runs, evidence `tmp/typed_json_migration_evidence.json`);
  added `BobaEngine/docs/typed-json.md` and updated docs/toolchain/README.
  Gameplay save versions/migrations remain in Boba; default pin unchanged.
  Boba commits: implementation `f480f3e464f73c2faddd4774f79fda3a0a9b42e5`
  plus handoff follow-up; Milk Tea implementation
  `3fbc16641a7ffd121a37570ff0f9ce9aad5c27bf`.
- **Verification:** focused json_codec 6/6 normal and 6/6 `--sanitize`;
  bootstrap fixed point holds; `test/mt` 248/248; `projects/mtc/test` 29/29;
  conformance 87/87; strict-types 0; golden CLI 285/285 differ=0 (2 reviewed
  `std list` rows), diag/lint/format differ=0; format_lint 1002 files clean;
  strict refactor guard, strict_c self-build, split-build full, watch soak 100,
  docs smoke ok.  Boba pinned `./tools/verify.sh` green (`verification OK`,
  runtime 8/dev 6/cross 1/example 1 each files, sanitizers/Valgrind/case
  suites/demo passed).  Boba candidate migration script green with 3/3 normal
  and 3/3 sanitize cases.  Handoff: `docs/handoff-m4.md`.  Hosted CI unrun.

### Session 360 — Milestone 5 measurements and close-out

- **Measurement setup:** compared released `mtc 0.41.0` baseline
  (`shipped binary` copied beside its own std/third_party, cache isolated,
  sha256 `6899e759...`, 8,494,488 bytes) against a fresh release-profile
  candidate built from the M4 worktree with the verified stage0 seed
  (`sha256 cf22f0ce...`, 8,704,504 bytes, +2.47% from inspect modules), both
  `mtc 0.41.0`, env pinned to 0.41.0/d5b7b743, target build profile debug,
  back-to-back alternating samples on the same Linux x86_64 host (loadavg
  ~3.1–3.9).  No production source/semantics changed in M5; only reports/ledger.
- **Compiler workload (v0.41.0 source snapshot):** cold (n=6 each, `--no-cache`
  + cache root cleared) baseline median 21.6253 s vs candidate 21.1994 s
  (RSS 1,738,928 vs 1,740,950 KiB); warm unchanged (n=3) 5.5356 vs 5.8837 s
  (RSS 1,148,356 vs 1,149,860 KiB); incremental `strings.mt` body edit (n=3)
  7.4156 vs 7.5359 s (RSS 1,226,960 vs 1,227,564 KiB); built-compiler check
  (n=5) 0.0448 vs 0.0429 s median.  244 generated `.c` files: 43,124,252 vs
  43,141,545 raw bytes, normalized tree SHA-256 identical
  `0c46c2c9...`; target executable 24,160,056 vs 24,160,304 bytes (+248 from
  embedded compiler-root path in debug info); raw C diff is only `#line`
  compiler-root paths.
- **Boba workload:** CLI cold n=5 baseline median 3.9672 s vs candidate 4.1112 s
  (means 4.0035 vs 4.0074; RSS 355,364 vs 357,516 KiB); warm n=5 2.4670 vs
  2.4336 s; incremental n=5 2.5083 vs 2.4843 s; runner cold n=3 1.1552 vs
  1.1694 s; scenario runtime n=5 0.0911 vs 0.0929 s with all outputs
  byte-identical (`2941ac7c...`); generated Workshop descriptor/adapter/manifest
  byte-identical; CLI generated C 47 files 9,174,516 vs 9,176,928 raw bytes
  with identical normalized tree hash `88616d27...` and +56-byte debug-path
  executable difference.  Runtime probe (n=5 each): bench_1000 checksum 15000,
  composition/resource/stress checksums identical; initial noisy
  entity_destroy median resolved by 10 extra paired samples (23.6208 vs
  23.3595 ms); both probe binaries Valgrind-clean (`0 errors`, all heap blocks
  freed).  No material regressions; minor timing differences within shared-host
  noise, peak RSS +0.1–0.6% (runner +1.7%).
- **Evidence/docs:** `docs/handoff-m5.md` and Boba `docs/handoff-m5.md`;
  ignored raw evidence `tmp/m5_measurements.json`, `m5_measure.py`,
  `m5_extra_bench.json` in both repos.  M4/session 359 test/gate counts remain
  the final code verification; M5 added no source files.  Hosted CI remains
  unrun; Windows/WASM not measured in M5.


### Session 361 — Release 0.42.0

- **Version/release:** bumped `cli_help.VERSION` and general help banner plus
  active README/language-manual/LSP-plan/compiler-inspect/docker version
  references and `test/inspect/example.inspect.json` to 0.42.0; re-recorded the
  20 version-bearing golden CLI rows (285/285 review: only version strings
  changed).  `tools/release.sh --version 0.42.0 --refresh-seed --install`
  built the release compiler, produced deterministic archive
  `dist/mtc-0.42.0-linux-x86_64.tar.gz` (13,609,000 bytes, sha256
  `349f218b07fb2aebd5f230667b95fdd0d8ad1f6840420b92a5e771f302fbe9e1`),
  passed release smoke, refreshed `vendor/bootstrap/linux-x86_64/mtc`
  (8,704,504 bytes, sha256
  `395e5fa53b20f1accc0093dd061ba00580fba1163a09358c7f5a64c9e0a5fa7b`) and
  installed `mtc 0.42.0` locally.  A second `--skip-build` packaging produced
  the same checksum.
- **Verification:** bootstrap fixed point holds with the refreshed seed;
  `test/mt` 248/248; `projects/mtc/test` 29/29; `tools/inspect_smoke.sh` OK;
  conformance 87/87; strict-types 0; golden CLI 285/285, diag/lint/format
  differ=0; format_lint 1002 clean; strict refactor guard ok.  M4/M5 handoff
  test/gate evidence remains current.
- **Repository flow:** work branch merged to `main`; release tag `v0.42.0`
  and release artifacts published; branch/history pushed; hosted CI run status
  tracked in the release handoff.

### Session 362 — Compiler/CLI assignment A–D (implementation)

- **A1 typed save limits:** `std.json.strict` renders with the shared `Limits`
  policy (depth, per-container items, post-escape UTF-8 bytes); `std.json.codec`
  `encode_text`/`decode_text` share finite defaults (65,536 items/container,
  64 depth, 32 MiB) and add `encode_text_with_limits`/
  `decode_text_with_limits`. Oversized values fail with a structured encode error
  before publication, preserving an existing save byte-for-byte and its atomic
  replacement/uncertain-durability distinction. Tests cover 65,535/65,536/65,537,
  nested containers, multibyte/escaped byte quotas, explicit larger-limit round
  trip and old-save preservation. The original probe's default 65,537 round trip
  fails by design (`FAIL - test_65537: encode failed`); the documented policy
  and native pre-write/explicit-limit tests supersede that expectation.
- **A2 compile-time type comparisons:** lowering/comptime and semantic
  specialization resolve local, imported and constructed type identities with
  module qualification and active generic substitutions; comparisons use shared
  resolved equality and report unsupported/unresolved operands instead of
  silently selecting false. `test/mt/type_comparison_test.mt` covers Box,
  `string.String`, `Option[int]`, `vec.Vec[int]`, nested arguments, primitives,
  distinct arguments and same-short-name imports in debug/release.
- **A3 attribute validation:** semantic analysis, reflection and inspection share
  one declared-type range rule; diagnostics name attribute (`spawn`), argument
  (`count`), declared type (`ubyte`) and source location, and reject before
  narrowing/publication. Signed/unsigned and target-width boundaries are tested
  in `test/mt/attribute_test.mt`, `projects/mtc/test/semantic_test.mt` and
  `inspect_test.mt`; the probe reports 44/255 agreement and rejects 300 with no
  JSON or binary. Boba inspection adapter passes all 15 integration lines.
- **B1 portable lockfiles:** `package.lock` schema 3 stores relative local paths
  anchored to the root manifest, derives stable instance IDs from portable
  attributes, preserves absolute external-path declarations and git/registry
  pins, and rejects legacy schema 1/2 with a `mtc deps lock` migration hint;
  frozen/locked flows never rewrite locks. `packages_test.mt` covers identical
  lockfiles across directories, moved checkouts, simultaneous clones with
  divergent sources, legacy migration, manifest invalidation and absolute
  external deps. `projects/tetris/package.lock` regenerated without workstation
  paths.
- **B2 check/build/inspect unification:** `mtc check` resolves each input's
  package graph and platform default like build/inspect, supports `--platform`,
  filters incompatible directory variants, preserves raw-file/arbitrary-dir
  checking and reports resolution errors in human/JSON modes. Local dependency,
  locked/frozen, multi-platform, conflicting-target, missing-platform-module and
  `projects/tetris` checks were verified; `docs/build-guide.md` documents
  checking tests/additional sources.
- **C CLI and watch:** `mtc run` keeps application stdout byte-identical on cold
  and cached runs; build/status chatter and failure diagnostics go to stderr;
  `mtc watch` snapshots before the first child, streams supervised output, builds
  atomically to temp outputs, moves matching `.mtdbg.json` metadata, defaults
  outputs under `build/` (raw file `<dir>/build/<stem>`, package build path),
  preserves assets and `-I` roots, keeps children alive across compile failures,
  and supports `--run --restart` with stop/reap and signal cleanup while plain
  `--run` replaces after child exit. `watch_smoke` gained the deterministic
  A→B→compile-error→C, asset/include-root, fast-edit and SIGINT/orphan scenario
  and passes with the 100-rebuild soak. Unified help/help --json/completions
  include inspect/new/init; nested deps/toolchain help succeeds without side
  effects; unknown commands/topics/flags fail concisely; package-root defaults
  work for check/lint/format --check/inspect/watch/assets. All 10 `cli-review`
  audit checks pass.
- **D templates:** added `projects/mtc/src/mtc/main/scaffold_cli.mt` and
  `projects/mtc/test/scaffold_test.mt`: `new`, `new .`, `init`, `--template`
  (`app`, `empty`, `lib`, `cli`, `game2d`), `--list [--json]`, name resolution
  from normalized directory basename, identifier/keyword rejection,
  exclusive creation via `std.fs.create_text_exclusive`, collision refusal,
  init sentinel preservation, and invocation-only rollback with
  `MTC_SCAFFOLD_FAIL_AFTER` fault injection. Installed-style toolchain smoke
  outside the checkout passed check/lint/format/build/test/run for all five
  templates, lib external consumer, CLI help/error exit paths, and game2d
  debug plus release bundle real Xvfb runs (5 bounded frames, no audio device
  required). Raylib tetris 5-frame and audio-bank smokes remain green.
- **Verification (unreleased):** bootstrap fixed point holds (stage2.c ==
  stage3.c); `test/mt` 249/0; `projects/mtc/test` 30/0; conformance 87/87;
  strict-types 0; golden CLI 292/292 (reviewed re-record: help/init/completions,
  stderr build chatter, package defaults, check --platform, new usage hints,
  plus 7 new template/default/help cases; diag/lint/format differ=0 with
  digest-keyed changed/unrecorded skips); format_lint 1002 clean; refactor guard
  strict invariant pass with reviewed baseline refresh (scaffold_cli module,
  inspect->semantic edge, duplication/code/size ratchet figures); strict C
  `-Werror` self-build ok; split_build full ok; examples 320/320; LSP
  conformance 40/40; watch_smoke with 100-rebuild soak + supervision ok;
  box2d/tetris/audio-bank runtime gates ok; targeted A tests and scaffold test
  pass ASan/UBSan. `packages_test --sanitize` still reports pre-existing solver
  state-clone allocations (normal suite passes; paths/manifest entry leaks
  found while running it were fixed). Boba inspection integration OK (15/15
  lines). Audit probe 0 unmet expectations; original `mt042-review` 4/5 groups
  with the documented A1 default-limit policy difference. No release, tag, push,
  or hosted CI run in this implementation session; release followed in Session
  363.

### Session 363 — Release 0.43.0

- **Version/release:** bumped `cli_help.VERSION` and general help banner plus
  active README/language-manual/LSP-plan/compiler-inspect/docker version
  references and `test/inspect/example.inspect.json` to 0.43.0; re-recorded the
  20 version-bearing golden CLI rows (292/292 review: only version strings
  changed).  `tools/release.sh --version 0.43.0 --refresh-seed --install`
  built the release compiler, produced deterministic archive
  `dist/mtc-0.43.0-linux-x86_64.tar.gz` (13,655,453 bytes, sha256
  `6b0ac5ab1837e6a0adb5b2758415da8db1833375b42f88b1b7d82a802f7be523`),
  passed release smoke, refreshed `vendor/bootstrap/linux-x86_64/mtc`
  (8,808,672 bytes, sha256
  `749faf9fc6e145948e64ce532eb90c799e33ad279892997f4a9bd5677bddb09e`) and
  installed `mtc 0.43.0` locally.  A second `--skip-build` packaging produced
  the same checksum; Ubuntu 24.04 and Arch container release smokes passed.
- **Verification:** bootstrap fixed point holds with the refreshed seed;
  `test/mt` 249/249; `projects/mtc/test` 30/30; `tools/inspect_smoke.sh` OK;
  conformance 87/87; strict-types 0; golden CLI 292/292; golden diag/lint/format
  differ=0; format_lint 1005 clean; strict refactor guard ok.  A–D feature
  tests, sanitizer and runtime evidence remain current from Session 362.
- **Repository flow:** release commit tagged `v0.43.0`; `main` and the tag
  pushed to `origin`; GitHub release `v0.43.0` published with the archive and
  checksum sidecar; hosted CI triggered by the `main` push.

### Session 364 — Android APK target (Phases 1–4)

- **Phase 1 platform + console APK:** added first-class `Platform.android`
  (`--platform android`, `.android.mt` variants, `.apk` output normalization
  and Android package build paths), `[android]` manifest settings, NDK Clang
  resolution for `arm64-v8a`/`x86_64`, the JNI console shim and Java
  `ConsoleActivity`, direct SDK packaging (`aapt2`/`d8`/`zipalign`/`apksigner`),
  and `mtc run --platform android` install/launch flow.
- **Phase 2 raylib NativeActivity:** added per-ABI NDK-cross-built raylib plus
  `android_native_app_glue`, GLES2 binding/link flags, pure-native APK
  packaging (`android.app.NativeActivity`, no dex), raylib's `fopen` asset
  wrapper, and `projects/tetris/src/platform_info.android.mt`.
- **Phase 3 runtime/stdlib:** deduplicated the libuv-backed filesystem wrapper
  (`std/fs.mt`, `std/c/fs.mt`), cross-built static vendored libuv with the NDK
  CMake toolchain per ABI/min_sdk (Android `min_sdk >= 28`), enabled
  `std.fs`/thread/sync/async/process/net with explicit rejection of unported
  bindings/TLS, extracted APK assets and set cwd/`HOME`/`TMPDIR` in both
  shells, added the API<28 `aligned_alloc` compatibility header and fixed
  static const array initializer emission in the C backend.
- **Phase 4 deploy/packaging:** added manifest permissions with automatic
  `INTERNET` for network modules, debug/release signing (`env:` password
  references, release keystore digest), Android-aware APK cache keys
  (compiler/NDK/ABI/SDK/manifest/permissions/signing/assets) for
  single-file build/run, host `--cc` rejection, `apksigner verify` and
  `zipalign -c -P 16 4` self-checks, console `-- ARGS...` forwarding with
  remote-shell quoting, device-state/force-stop/`am start -W` deploy polish,
  the conditional `tools/mtc-tools android_smoke` gate, and docs/help/format
  hygiene updates.  Refreshed the reviewed refactor baseline.
- **Verification:** bootstrap fixed point holds (`projects/mtc/test` 30/0);
  `test/mt` 249/0; `golden_cli` 292/292; `refactor_guard --check --strict
  --ratchet` and `guard_tests` 15/0 ok; strict C `-Werror` self-build ok;
  `format_lint.sh` 1001 files clean; `android_smoke` on the Android 14 x86_64
  emulator built/verified/installed/launched the fixture with forwarded
  arguments (including spaces/quotes) and logcat exit capture; arm64
  `projects/tetris` APK passes `apksigner verify` and `zipalign -c -P 16 4`
  with 16 KB ELF LOAD alignment.
- **Remaining/out of scope:** no Phase 5 was defined by the Android plan;
  unported external-library bindings/TLS (`std.http`) remain explicitly
  rejected, `std.fs.durable` stays on its unsupported fallback, and the
  physical Xiaomi device was not used for install verification (emulator
  covered the deploy path).

### Session 365 — Android Phase 5 (hardening, CLI parity, tests, CI)

- **Watch/clean/CLI:** `mtc watch --platform android` normalizes explicit and
  default outputs to `.apk`, builds through a sibling `.watch-tmp.apk`, moves
  the `.apk`/`.apk.idsig` sidecars into place after success, rejects `--run`,
  and removes temporary artifacts on failure/SIGINT; raw-source watch defaults
  now include the target artifact extension. `mtc build --clean` normalizes
  extensionless Android targets and removes `.idsig`; cached APK
  materialization drops stale `.idsig` sidecars.
- **Toolchain/cache/signing/packaging:** shared numeric version ordering
  (`std.path.compare_version_names`) selects the highest NDK/build-tools/platform
  instead of lexicographic order; Android build-tools must be >= 35.0.0 for
  `zipalign -P 16`; vendored raylib/libuv archives are keyed by ABI, min_sdk,
  and NDK identity hash; debug keystore generation is staged and atomically
  published; signing prerequisites (keystore and env passwords) are validated
  before cache lookup; APK packaging stages in the output directory, verifies
  signed/aligned output, then atomically publishes the APK and `.idsig`.
  Linux/macOS hosts are supported and Windows hosts get an explicit diagnostic.
- **Manifest/inspect/hygiene:** Android package names and permissions use
  dotted-name validation, default package-name sanitization handles
  punctuation/digits/empty names, manifest-time release keystore checks moved
  to build/signing validation, `inspect` reports `android-<manifest abi>` target
  labels, the native asset path collection leak was fixed, and durable fallback
  docs cover Android.
- **Tests/smoke/CI:** compiler contract tests cover version ordering, default
  package names, signing validation, asset fingerprints, and inspect ABI
  labels. `android_smoke` adds release signing (`apksigner --print-certs`),
  release cache hit plus missing-env pre-cache rejection, single-file cache hit
  and asset invalidation, extensionless build + clean/`.idsig` cleanup, and an
  expanded on-device runtime fixture (std.fs write/read/temp, thread/sync
  atomic, async sleep, process capture, net ipv4). Gate area inference maps
  Android-touching compiler/runtime paths to `android_smoke`; CI adds an
  Android SDK/NDK job running `android_smoke --no-device` and arm64 tetris APK
  verification. Docs cover host support, minimum build-tools, watch/clean/idsig
  behavior, NDK-keyed paths, and ABI inspect labels. Refreshed the reviewed
  refactor baseline (total code 183331, duplicated lines 9929 unchanged).
- **Verification:** bootstrap fixed point holds (`projects/mtc/test` 30/0);
  `test/mt` 249/0; `golden_cli` 292/292; `golden_diag`/`golden_lint` differ=0;
  `refactor_guard --check --strict --ratchet` and `guard_tests` 15/0 ok;
  `format_lint.sh` 1006 files clean; strict C `-Werror` self-build ok;
  `watch_smoke --soak 100` ok; `android_smoke` on the Android 14 x86_64
  emulator passed release/cache/clean checks and the expanded runtime matrix
  with forwarded arguments and `MTAPP_EXIT 0`; arm64 `projects/tetris` APK
  passes `apksigner verify` and `zipalign -c -P 16 4`. Manual Android watch
  edit/rebuild/temp-cleanup and inspect ABI checks also verified.
- **Remaining/out of scope:** Phase 6 runtime shell/lifecycle/observability/
  assets/platform APIs and later phases remain; TLS/OpenSSL and unported
  external bindings remain rejected; physical Xiaomi install is still blocked
  by the device-side USB install permission.

### Session 366 — Android Phase 6 (runtime shell, lifecycle, observability, assets, platform APIs)

- **Runtime shell/lifecycle:** `ConsoleActivity` now owns a process-wide
  single-run worker/transcript with safe foreground attach/detach across
  Activity pause/resume/destroy; `main` runs once per process and re-created
  Activities reuse the live transcript/exit status. The manifest uses
  `launchMode="singleTask"` and a comprehensive `configChanges` set; the native
  shell is a thin `org.mtlang.runtime.NativeShellActivity` subclass of
  `android.app.NativeActivity` carrying the shared Java platform bridge.
- **Observability:** shared native runtime shims capture stdout/stderr into an
  unbuffered pipe and stream lines live through a reader thread (console routes
  to logcat + UI callback; native routes to logcat tag `MilkTea`). Fatal signals
  log `MTAPP_CRASH signal=<n> name=<signal>` before the platform crash path;
  console asset/extraction/runtime failures report explicit fatal diagnostics
  and exit codes. Storage setup failures log `MTAPP_STORAGE_ERROR`.
- **Assets:** compiler embeds the deterministic `assets_fingerprint` digest in
  both console Java and native C shims; extraction compares
  `.mt-assets.stamp`, skips unchanged launches, writes each asset via a sibling
  temp file + fsync + atomic rename, publishes the stamp last atomically, and
  reports `MTAPP_ASSET_ERROR` on failures instead of ignoring them.
- **Manifest/resources/platform APIs:** generated vector launcher icon
  (`res/drawable/ic_launcher.xml`) compiled with `aapt2`, RTL support, icon and
  `singleTask`/`configChanges` manifest attributes, and `classes.dex` for both
  shells. Added `std.android` with `LogPriority`, `log`/`log_info`/`log_warn`/
  `log_error`, `sdk_int`, `device_model`, `has_permission`,
  `request_permission` (blocking Activity permission bridge), and `toast`, with
  safe non-Android fallbacks plus `std.c.android`/`android_support.h`. All
  Android links include `-llog`; `std_catalog`/golden std-list rows list the new
  module.
- **Tests/smoke:** `test/mt/android_api_test.mt` covers the host fallback
  surface; compiler contract tests assert the new manifest/icon/config changes
  and Java digest rendering. `android_smoke` now builds/verifies a console and a
  raylib native fixture, verifies launcher icons/activity classes/markers, and
  on-device validates live streaming before exit, platform log/device/
  permission/toast APIs, single-run logcat markers, asset-cache reuse across
  process relaunches, crash logcat (`MTAPP_CRASH`), and native shell logcat/
  platform APIs/asset-cache. Refreshed the reviewed refactor baseline (total
  code 184266, files >= 2000 code lines 19, duplicated lines 9929 unchanged).
- **Verification:** bootstrap fixed point holds (`stage2.c == stage3.c`,
  `projects/mtc/test` 30/0); `test/mt` 250/0; `golden_cli` 292/292 (2 std-list
  rows re-recorded for `std.android`); `golden_diag`/`golden_lint` differ=0;
  `refactor_guard --check --strict --ratchet` and `guard_tests` 15/0 ok;
  `format_lint.sh` 1006 files clean; strict C `-Werror` self-build ok; strict
  types 0; conformance 87/87; split build ok; examples 320/0;
  `watch_smoke --soak 100` ok; `android_smoke --self build/stage2/mtc` on the
  Android 14 x86_64 emulator passed native build/device, streaming, logcat
  arguments/exit, asset-cache, crash-log, release-signing, clean, and cache
  checks. Manual lifecycle recreation with always-finish-activities verified
  one `MTAPP_START`/`MTAPP_EXIT 0` across Activity destroy/relaunch, and a
  native crash probe logged `MTAPP_CRASH signal=6 name=SIGABRT`. arm64
  `projects/tetris` APK passes `apksigner verify` and `zipalign -c -P 16 4`.
- **Remaining/out of scope:** Phase 7 durable fs/crypto/TLS/HTTP/compression/
  SQLite/runtime matrix and later phases remain; TLS/OpenSSL and unported
  external bindings remain rejected; physical Xiaomi install is still blocked
  by the device-side USB install permission.

### Session 367 — Android Phase 7 (durable fs, crypto, TLS/HTTP, compression, SQLite, runtime matrix)

- **Durable fs/locks:** the platform loader now treats Android as Linux-like
  for module resolution: when `name.android.mt` is absent it falls back to a
  sibling `name.linux.mt` before the shared file.  `std.fs.durable` therefore
  uses the POSIX/Linux atomic temp/fsync/rename, directory-sync, and `flock`
  implementation on Android with the same API and guarantees.  Added
  path-resolver tests for Android->Linux fallback and Android-specific
  precedence.
- **Crypto:** added `std/c/crypto.android.mt` and the `__ANDROID__` backend in
  `std/c/crypto_support.h`: self-contained SHA-256, HMAC-SHA-256, and
  `/dev/urandom` random bytes with no OpenSSL dependency; `std.crypto` works
  on Android automatically.
- **Compression:** enabled `std.gzip`/`std.c.zlib` on Android using the NDK's
  static `libz`.
- **SQLite:** added the pinned `sqlite3` upstream amalgamation source
  (`third_party/sqlite3-upstream`, commit `9d3fa679...`), Android static build
  (`tmp/vendored-sqlite3-android-<abi>-<min_sdk>-<ndk-key>/libsqlite3.a`,
  `SQLITE_THREADSAFE=1`, extension loading omitted), and removed
  `std.c.sqlite3` from the Android reject list.
- **TLS/HTTP:** added the pinned `mbedtls` upstream source
  (`third_party/mbedtls-upstream`, v3.6.3 commit `22098d41...`), an on-demand
  NDK CMake static build (`tmp/vendored-mbedtls-android-...-prefix`), the raw
  `std/c/tls.android.mt` module, and `std/c/tls_android_support.h` implementing
  the existing TCB/SSL ABI with TLS 1.2+, certificate/hostname verification,
  nonblocking WANT_READ/WANT_WRITE mapping, CA loading from Android system
  trust directories or `SSL_CERT_FILE`/`SSL_CERT_DIR`, and `mt_tls_exchange`.
  Removed `std.c.tls` from the Android reject list, enabling `std.tls` and
  `std.http`/`std.http.server`.  `mtc toolchain bootstrap`/`doctor` now expose
  21 vendored sources (`sqlite3` and `mbedtls`); the `toolchain-doctor` golden
  CLI row was re-recorded for those two new source lines.
- **Smoke/tests/docs:** `android_smoke` console fixture now checks SHA-256,
  HMAC-SHA-256, random bytes, gzip header/roundtrip, durable atomic
  replacement/directory sync/lock contention/reacquire, SQLite file
  create/insert/prepare/step/close, and HTTPS `std.http.get` against a local
  OpenSSL `s_server` through `adb reverse` with a generated CA asset; it also
  asserts automatic `android.permission.INTERNET`.  The native fixture checks
  crypto, gzip, durable fs, and SQLite in the raylib NativeActivity shell.
  Gate area mapping and Android docs (`docs/build-guide.md`,
  `docs/durable-fs.md`, `docs/testing.md`) were updated.  Refreshed the
  reviewed refactor baseline (total code 184542, files >= 2000 code lines 19,
  functions >= 200 lines 64, duplicated lines 10039).
- **Verification:** bootstrap fixed point holds (`stage2.c == stage3.c`,
  `projects/mtc/test` 30/0); `test/mt` 250/0; `golden_cli` 292/292 (1
  toolchain-doctor row re-recorded for the two new upstream sources);
  `golden_diag`/`golden_lint` differ=0; `format_lint.sh` 1009 files clean;
  strict C `-Werror` self-build ok; strict types 0; conformance 87/87; split
  build ok; examples 320/0; `watch_smoke --soak 100` ok; refactor guard strict
  ratchet and `guard_tests` 15/0 ok.  `android_smoke --self build/stage2/mtc`
  (offline arm64 + Android 14 x86_64 emulator device) passed console/native
  build/device, Phase 7 crypto/gzip/durable/SQLite/HTTPS checks, streaming,
  crash logcat, asset cache, release signing, clean, and cache checks.  arm64
  `projects/tetris` APK passes `apksigner verify` and `zipalign -c -P 16 4`.
- **Remaining/out of scope:** Phase 8 raylib/media polish + multi-ABI/AAB/Play
  distribution and Phase 9 optional third-party binding ports remain.
  Unported Android bindings (`std.c.curl`, `enet`, `zstd`, `miniaudio`,
  graphics/audio packages) and legacy cjson-backed `std.json` remain rejected;
  physical Xiaomi install is still blocked by the device-side USB install
  permission.

### Session 368 — Android Phase 8 (raylib/media polish, multi-ABI, AAB/Play distribution)

- **Multi-ABI:** `[android] abi` accepts a string or an array of ABIs
  (`arm64-v8a`/`x86_64`, aliases normalized, duplicates deduplicated); the
  loader stores the canonical list.  `mtc build` compiles one `libmtapp.so`
  per ABI in the temporary build directory and `android_pack.package_artifact`
  stages all of them into a single APK (`lib/<abi>/libmtapp.so`) or App Bundle
  (`base/lib/<abi>/libmtapp.so`).  `NativeLibrary` carries per-ABI inputs;
  packaging validates the ABI/library bijection, and the Android build cache
  key includes every ABI, format, orientation, NDK identity, and per-ABI NDK
  compiler path.  `mtc inspect` reports `android-<abi>` or
  `android-<abi1>+<abi2>`.
- **AAB / Play distribution:** added `[android] format = "apk"|"aab"`,
  `--aab` for `build`/`watch`, and `.aab` output normalization (explicit
  `.aab`/`.apk` wins; `--aab` conflicts with explicit `.apk`).  Package
  defaults use `.aab` for `format = "aab"`.  The App Bundle pipeline reuses the
  Java/dex, asset, and resource compilation stages, links with
  `aapt2 link --proto-format`, extracts the proto manifest/resources, writes
  `BundleConfig.pb` (protobuf: bundletool version plus
  `uncompress_native_libraries` enabled with 16 KB alignment), zips without
  directory entries (`zip -D`), signs with `jarsigner` (`env:`-referenced
  release passwords or the debug keystore), verifies with `jarsigner -verify`,
  and publishes atomically.  `mtc run` rejects App Bundle output; `--clean` and
  `watch` handle `.aab` (including atomic `.watch-tmp.aab` publishing).
- **Manifest/Play controls:** added `[android] orientation` mapping to
  `android:screenOrientation` (unspecified default; portrait/landscape/sensor
  and related values); native manifests declare the OpenGL ES 2.0
  `uses-feature`; applications set `android:extractNativeLibs="false"` while
  APK native libraries stay uncompressed and 16 KB aligned.  Compiler contract
  tests cover multi-ABI parsing, format/orientation validation, manifest
  rendering, and cache key material.
- **Raylib/media polish:** desktop and Android vendored raylib builds now share
  `append_raylib_media_defines` (full image codecs, TTF/FNT/BDF fonts, and
  WAV/OGG/MP3/QOA/FLAC/XM/MOD audio); a `media-codecs-v1` marker invalidates
  stale archives built without the decoder set.  The native smoke fixture
  generates BMP and WAV assets and verifies window readiness, APK-asset texture
  loading, audio device readiness, sound loading, drawing/text rendering, and
  clean window/audio teardown.
- **Smoke/tests/docs:** `android_smoke` adds a multi-ABI fixture built with
  `[android] abi = ["arm64-v8a", "x86_64"]`, `format = "aab"`,
  `orientation = "landscape"`: it checks the default `.aab` output, `jarsigner`
  signature, AAB structure/ABIs/assets (and no directory entries), an explicit
  multi-ABI `.apk` build, and the `--aab`/`.apk` conflict.  Release signing also
  builds/verifies/caches a release-signed `.aab`.  CLI help, build-guide,
  compiler-inspect, testing, and plan-status docs were updated.  Refreshed the
  reviewed refactor baseline (total code 185474, files >= 2000 code lines 19,
  functions >= 200 lines 64, duplicated lines 10305).
- **Verification:** bootstrap fixed point holds (`stage2.c == stage3.c`,
  `projects/mtc/test` 30/0); `test/mt` 250/0; golden CLI 292/292 (help/build/
  watch usage and help-topic rows re-recorded); `golden_diag`/`golden_lint`
  differ=0; `format_lint.sh` 1011 files clean; strict C `-Werror` ok; strict
  types 0; conformance 87/87; split build ok; examples 320/0;
  `watch_smoke --soak 100` ok; `refactor_guard --check --strict --ratchet` and
  `guard_tests` 15/0 ok.  `android_smoke --self build/stage2/mtc` passed the
  offline arm64 run and Android 14 x86_64 emulator device run, including
  multi-ABI APK/AAB, release AAB signing/cache, raylib native media checks,
  Phase 7 crypto/gzip/durable/SQLite/HTTPS, streaming, crash logcat,
  asset-cache, clean, and cache checks.  `projects/tetris` arm64 APK passes
  `apksigner verify` and `zipalign -c -P 16 4`; its arm64 AAB validates with
  `bundletool validate` and `jarsigner -verify`; a `bundletool build-apks`
  universal APK from the multi-ABI smoke AAB installed and ran on the emulator
  (`MTAPP_START`/`MTAPP_EXIT 0`).
- **Remaining/out of scope:** Phase 9 optional third-party binding ports remain;
  emulator/physical Xiaomi constraints unchanged; unported Android bindings
  remain rejected.

### Session 369 — Android Phase 9 (optional third-party binding ports)

- **Ports:** added Android support for `std.c.pcre2` (CMake + NDK static
  `libpcre2-8.a`), `std.c.cjson` (single-source NDK `libcjson.a`, which also
  enables legacy cjson-backed `std.json`), `std.c.flecs` (single-source NDK
  `libflecs.a`), `std.c.box2d` and `std.c.box3d` (CMake + NDK static archives),
  and `std.c.miniaudio` (vendored header implementation via
  `-DMINIAUDIO_IMPLEMENTATION`, Android `link "pthread"` mapped to `-pthread`,
  AAudio/OpenSL ES runtime backends). Removed those six modules from the
  Android unsupported list; remaining rejected bindings are `std.c.glfw`,
  `std.c.sdl3`, `std.c.curl`, `std.c.enet`, `std.c.zstd`, `std.c.tracy`,
  `std.c.steamworks`, and `std.c.stable_diffusion`.
- **Vendored build/cache plumbing:** added shared
  `android_vendored_flat_dir`/`android_vendored_cmake_prefix` helpers,
  `prepare_vendored_cmake_android` (NDK CMake toolchain, per-ABI/min_sdk/NDK-key
  prefix/build dirs), and `prepare_vendored_single_source_android` (NDK compiler
  + `ar`). Host builders for cJSON, Flecs, PCRE2, Box2D, and Box3D now dispatch
  to the Android builders when `platform == android`; Android link flags point
  at the per-target archives with their bionic system libraries. Miniaudio
  source is ensured on demand for header-only builds, and the binding emits one
  implementation unit so split builds do not duplicate symbols.
- **Smoke/tests/docs:** the console `android_smoke` fixture now exercises
  PCRE2 compile/match, cJSON parse/access, legacy `std.json` parse, Flecs
  entity/progress, Box2D/Box3D world create/step/destroy, and miniaudio
  version/engine init, logging `ANDROID_SMOKE_PHASE9_OK`; device logcat
  verification requires that marker. Updated `docs/build-guide.md`,
  `docs/testing.md`, and `docs/plan-status.md`. Refreshed the reviewed refactor
  baseline (total code 185851, files >= 2000 code lines 19, functions >= 200
  lines 64, duplicated lines 10305).
- **Verification:** bootstrap fixed point holds (`stage2.c == stage3.c`,
  `projects/mtc/test` 30/0); `test/mt` 250/0; golden CLI 292/292;
  `golden_diag`/`golden_lint` differ=0; `format_lint.sh` 1011 files clean;
  strict C `-Werror` self-build ok; strict types 0; conformance 87/87; split
  build ok; examples 320/0; `watch_smoke --soak 100` ok; host `box2d_smoke`
  `3.2.0 ok`; `docs_smoke` ok; `refactor_guard --check --strict --ratchet` and
  `guard_tests` 15/0 ok. A host Linux fixture importing all six bindings built
  and ran (`ANDROID_SMOKE_PHASE9_OK`). `android_smoke --self build/stage2/mtc`
  passed offline arm64 and Android 14 x86_64 emulator Device runs including
  `ANDROID_SMOKE_PHASE9_OK`; arm64 `projects/tetris` APK passes
  `apksigner verify` + `zipalign -c -P 16 4` and its AAB validates with
  `bundletool validate`.
- **Remaining/out of scope:** the remaining binding rejections listed above,
  physical Xiaomi install restriction, and no further Android phases are
  defined.

### Session 370 — Release 0.44.0

- **Version/release:** bumped `cli_help.VERSION` and general help banner plus
  active README/docs-index/language-manual/LSP-plan/compiler-inspect/docker
  version references and `test/inspect/example.inspect.json` to 0.44.0;
  re-recorded the 20 version-bearing golden CLI rows (292/292 review: only
  version strings changed).  Added the 0.44.0 Android release section to the
  ledger, marked Android Phases 1–9 released in `docs/plan-status.md`, and
  refreshed `HANDOFF.md`.  `tools/release.sh --version 0.44.0 --refresh-seed
  --install` built the release compiler, produced deterministic archive
  `dist/mtc-0.44.0-linux-x86_64.tar.gz` (13,780,585 bytes, sha256
  `11bfaf697c8a58d89f3162495bf30817aaced414fcc90e6151bf002338a55fd0`), passed release smoke, refreshed
  `vendor/bootstrap/linux-x86_64/mtc` (9,092,088 bytes, sha256
  `394d7da2738e3238278dabf4d5a8f30dbde5277edbd1c1a8d25b8cb9c45eeab1`) and installed `mtc 0.44.0` locally.  A second `--skip-build`
  packaging produced the same checksum; Ubuntu 24.04 and Arch container release
  smokes passed.  Rebased the Android Phases 1–9 commits onto the origin/main
  docs alignment commit before cutting the release.
- **Verification:** bootstrap fixed point holds with the refreshed seed;
  `test/mt` 250/250; `projects/mtc/test` 30/30; conformance 87/87; strict-types
  0; `tools/inspect_smoke.sh` OK; golden CLI 292/292; golden diag/lint/format
  differ=0; format_lint 1011 clean; docs_smoke OK; split_build full OK;
  refactor guard strict/ratchet OK.  Arm64 `projects/tetris` APK built with
  0.44.0 (`tmp/tetris-android-arm64.apk`, 2,679,530 bytes) passes `apksigner
  verify` + `zipalign -c -P 16 4`.
- **Repository flow:** release commit tagged `v0.44.0`; `main` and the tag
  pushed to `origin`; GitHub release `v0.44.0` published with the archive and
  checksum sidecar; hosted CI triggered by the `main` push.

### Session 371 — Windows target cross-build and Wine/Proton verification

- **Cross-build:** `--platform windows` now resolves
  `x86_64-w64-mingw32-gcc` by default, links `-static`, and cross-builds
  vendored libuv, raylib (Win32/GLFW, OpenGL 4.3 media codecs), cJSON, and
  mbedTLS on demand with separate Windows build/prefix directories.
- **Runtime portability:** portable heap wrappers (`_aligned_*` on Windows),
  libuv-backed thread/sleep wrappers, `_putenv_s`-based env variants, Windows
  POSIX process stubs, self-contained SHA-256/HMAC/random crypto without
  OpenSSL, Windows `net` socket-fd/poll wrappers for 64-bit `SOCKET` handles,
  mbedTLS-backed TLS/HTTP(S) with Windows ROOT-store or
  `SSL_CERT_FILE`/`SSL_CERT_DIR` CA loading, and C preamble macro hygiene
  (`WIN32_LEAN_AND_MEAN`/`NOGDI`/`NOUSER` and `stdin`/`stdout`/`stderr`
  undefs) so raylib bindings compile alongside Windows headers. The Windows
  mbedTLS build adds `-ftrivial-auto-var-init=zero` to work around mbedTLS
  3.6.3's partial-union-init TLS 1.3 PSA MAC context bug under GCC 15+.
- **Verification:** built the compiler from the verified seed and tested
  Windows PE console executables under Wine and Steam Proton 10.0 (Proton
  Experimental for multithreading/crypto): `string_test`,
  `language_baseline`, `integration_test`, `event_stress_test`,
  `multithreading_test`, `async_stress_test` (32/32), `std.fs`, `std.env`,
  `std.time`, standalone `std.thread`, `std.sync`, `std.process` capture,
  loopback TCP/UDP, plain HTTP, HTTPS with local CA and example.com via the
  Windows ROOT store, `std.crypto`, cJSON/strict JSON, and `projects/tetris`
  raylib smoke frames. Re-recorded the `emit-c-multiple` golden CLI row for the
  Windows preamble text (292/292); dev build/tests (30/30), `test/mt` (250
  files, 0 failed), strict C, golden diag/lint/format (differ=0), format/lint
  clean, and bootstrap fixed point pass. Refreshed the reviewed refactor
  baseline (total code 186053, duplicated lines 10365, functions/files over
  limit unchanged).
- **Remaining/out of scope:** Windows build hosts, `std.c.zlib`/`std.gzip`,
  and unported external bindings remain unsupported or unverified.

### Session 372 — Windows-capable bindings audit and verification

- **Windows vendored builds:** extended `prepare_vendored_*` and
  `collect_binding_flags`/`collect_vendored_link_flags` for Windows MinGW:
  Box2D/Box3D/PCRE2/GLFW/SDL3 via CMake cross builds with the derived
  `x86_64-w64-mingw32-g++` compiler, vendored SQLite amalgamation, Flecs
  single-source archive, Tracy client archive, and miniaudio Windows link
  libraries. Added `-DPCRE2_STATIC` for the static PCRE2 archive, skipped
  POSIX-only `-ldl`/`-lpthread`/`-lrt` link directives on Windows, and enabled
  header implementations for `rpng` (`RPNG_IMPLEMENTATION` +
  `RPNG_DEFLATE_IMPLEMENTATION`) and `rres` (`RRES_IMPLEMENTATION`). `std.gl`
  now only defines the loader family actually used (raylib/GLFW/SDL3).
- **Verification:** built Windows PE programs and ran them under Wine:
  `examples/box2d_api_smoke.mt` (`box2d smoke: 3.2.0 ok`), Box3D
  world/body/step probe, Flecs init/new/lookup/progress, PCRE2 compile/match
  (`10.49`), SQLite in-memory create/insert/select (`3.55.0`, value 42),
  miniaudio version/engine init (`0.11.26`), GLFW window + context, GLFW +
  `std.gl` clear/error 0, SDL3 window/renderer/present, raylib + raygui +
  raymath + rlgl probe, cgltf/stb_image/stb_image_write/stb_image_resize2/
  stb_rect_pack/stb_truetype/stb_vorbis/raygui/rlgl/rpng/rres probes, and
  Tracy zone emission. Host rpng/rres probe also passes after enabling their
  header implementations. Existing core runtime checks remain green:
  bootstrap fixed point holds, dev tests 30/30, `test/mt` 250 files/0 failed,
  strict C self-build, golden CLI 292/292, golden lint differ=0, format/lint
  clean. Refreshed the reviewed refactor baseline (total code 186317,
  duplicated lines 10535, functions/files over limit unchanged).
- **Remaining/out of scope:** bindings whose libraries are not vendored or
  installed for MinGW (`std.c.zlib`/`std.gzip`, `std.c.curl`, `std.c.enet`,
  `std.c.zstd`, `std.c.steamworks`, `std.c.stable_diffusion`) remain
  unverified on Windows.

### Session 373 — Release 0.45.0

- **Version/release:** bumped `cli_help.VERSION` and general help banner plus
  active README/docs-index/language-manual/LSP-plan/compiler-inspect/docker
  version references and `test/inspect/example.inspect.json` to 0.45.0;
  re-recorded the 20 version-bearing golden CLI rows (292/292 review: only
  version strings changed).  Added the 0.45.0 Windows release section to the
  ledger and `docs/plan-status.md`, noted Windows cross-builds in README, and
  refreshed `HANDOFF.md`.  `tools/release.sh --version 0.45.0 --refresh-seed
  --install` built the release compiler, produced archive
  `dist/mtc-0.45.0-linux-x86_64.tar.gz` (13,796,169 bytes, sha256
  `56728e3f282043b540f66fbab36b4cc9a59669dad44ffb43845bd7745f191fc8`), passed
  release smoke, refreshed `vendor/bootstrap/linux-x86_64/mtc` (9,122,432
  bytes, sha256
  `6a7f8f95e937c0e9278513a22e7a3f30521fbba1b13c5d88fb5dde10c6d39bba`) and
  installed `mtc 0.45.0` locally.  A second `--skip-build` packaging produced
  the same checksum.
- **Verification:** bootstrap fixed point holds with the refreshed seed;
  `test/mt` 250/250; `projects/mtc/test` 30/30; conformance 87/87; strict-types
  0; `tools/inspect_smoke.sh` OK; golden CLI 292/292; golden diag/lint/format
  differ=0; format_lint 1018 clean; docs_smoke OK; split_build full OK;
  refactor guard strict/ratchet OK; Ubuntu 24.04 and Arch container release
  smokes passed.
- **Repository flow:** release commit tagged `v0.45.0`; `main` and the tag
  pushed to `origin`; GitHub release `v0.45.0` published with the archive and
  checksum sidecar; hosted CI triggered by the `main` push.

### Session 374 — AI-first compiler services (M0–M3)

**Branch/state:** `feat/ai-first-compiler-services` from local `main`
(`15ae6eb5`, 0.45.0); commits `b3b186ec` (services implementation) and
`3e4828a4` (contracts, tests, smoke gate, docs) plus the session-record commit.
No merge, release, version bump, seed refresh or push was performed.

- **M0 shared boundary:** `projects/mtc/src/mtc/query/snapshot.mt` is one
  request-scoped read-only Snapshot over all active `.mt` files under the
  package root (virtual import root; tests and sibling library modules included;
  hidden/build/dist/out/tmp/target/node_modules, nested packages, generated
  files and non-selected platform variants excluded).  `project.mt` reuses
  `main.add_module_roots` / package resolution with a new read-only resolution
  mode that never materializes remote dependencies; `loader/package_manifest.mt`
  exposes `load_package_manifest_for`.  `symbols.mt`/`refs.mt`/`facts.mt`
  extract declarations, source ranges via `inspect_source`, doc comments,
  attributes and typed edges from the compiler AST/analyzer (no second
  semantic analyzer).  Freshness rescans selected files, loaded dependency
  modules, manifest and lockfile.
- **M1 query/context:** `mtc query symbol|references` (`mtc.query.v1`),
  deterministic candidate disambiguation/`--select`, typed edge kinds/
  certainties/reasons, coverage gaps for unresolved/callable dispatch; `mtc
  context` (`mtc.context.v1`) bounded bidirectional evidence with excerpt,
  control flow, tests/chains, types, related nodes, gaps, omission metadata,
  next-query hint, and hard `--max-bytes` success cap (minimum 1536, default
  8192) across JSON, Markdown and human output.  Markdown uses dynamic fence/
  code-span delimiters and quoted doc blocks.
- **M2 impact:** `mtc impact SYMBOL` and `--since REV`
  (`mtc.impact.v1`) predict/compare changes, reverse reach with cycle/depth/
  node bounds, ordered file-level test plans/chains, ABI classification
  (`proven`/`possible`/`none`) separate from layout evidence, and conservative
  full fallback with stable reason codes.  Base revisions are extracted from
  `git archive` into temp directories; no old code runs and no worktree/index
  writes occur.  Remote dependency resolution is offline/read-only.
- **M3 verify:** `mtc verify --quick|--changed [--since REV]|--full`
  (`mtc.verify.v1`) with the five stages `format`, `check`, `lint`, `build`,
  `test`; library static builds; application temp builds; file-level TAP test
  runners discovered from all active project `.mt` files; distinct
  passed/failed/blocked/skipped/timed-out statuses; required zero-test/skipped
  failures; unsupported Android test blocking; separate UTF-8-repaired child
  capture capped at 64 KiB/stream and 4 KiB stage output; process-group timeout
  cleanup; strict/werror/lock/profile/platform forwarding; stale-snapshot
  invalidation.  No-change changed verification skips build/test
  (`required:false`, `reason:no-changes`).
- **Tests/docs/tools:** `projects/mtc/test/query_services_test.mt` (native
  facts/freshness/process-runner/failure-envelope tests),
  `tools/mtc_tools/cmd_services_smoke.mt` (CLI help/completions, query/context/
  budgets, impact/verify success/failure/repair, invalid base/missing symbol),
  `tools/gates.sh` `services` area/`services_smoke` hard gate,
  `tools/golden/cli.json` re-recorded (300 cases), `docs/compiler-services.md`,
  README/docs updates, and a revised reviewed refactor baseline
  (`tools/refactor_baseline.json`; query area rank 10; two unused helper exports
  removed before refresh).
- **Verification run (frozen tree):** `tools/bootstrap.sh` stage1/2/3 fixed
  point holds (`build/stage2.c == build/stage3.c`), 31 self-host tests pass;
  `tools/gates.sh --areas services --only dev_tests --run` 31/0;
  `test_mt` 250/0; `golden_cli` 300/0; `golden_diag` 415 files differ=0;
  `golden_lint` 528 files differ=0; `golden_format` 737 files differ=0;
  `strict_c` okay; `conformance` 87/87; `format_lint` 1036 clean;
  `refactor_guard --check --strict --ratchet` ok; `guard_tests` 15/0;
  `tools_check` okay; `services_smoke` okay; `docs_smoke` okay; inspect smoke
  okay.  `tmp/gates/*.log` hold the captured logs.
- **Performance:** on the five-file fixture, five fresh-process warm runs
  (cold identical) with `build/stage2/mtc`: query 7.4 ms median (range
  7.3–7.5), 10.3 MiB RSS, 1197 bytes; context 9.9 ms (9.9–10.1), 10.4 MiB,
  6869 bytes; inspect 3.6 ms (3.6–3.7), 10.0 MiB, 1524 bytes; pack 2.3 ms
  (2.2–2.3), 7.8 MiB, 2319 bytes (host Intel i9-9900KF, Linux 6.18.68).
  Real compiler package symbol query/references/context on
  `projects/mtc` (`mtc.formatter.tidy.format_source`) took ~15.1 s query
  (862 MiB), ~15.1 s references, ~16.0 s context (8013 bytes, 862 MiB),
  reflecting full-package source loading in a fresh process (a future
  resident/index cache is needed for sub-second large-project lookups).
- **Acceptance notes:** A01 qualified/bare candidates, shadow/comment/string/
  prefix filtering, methods; A02 relocated roots and jobs=1/4 byte-identical
  query/context/markdown/verify; A03 CRLF/Vietnamese/emoji/backticks/fences
  byte round-trip and valid Markdown; A04 budgets 1535 fail, 1536/2048/8192/
  50000 pass with exact byte caps and omission metadata; A05 recursion/cycles,
  generic call reason, dynamic/callback unresolved gaps, FFI missing-body
  gap; A06 zero-test required failure/ignored trees/unrelated test exclusion;
  A07 body/signature/field/enum/const/attribute mutation classification
  (attribute full fallback); A08 staged+unstaged read-only, untracked,
  deletion, rename, invalid base, no-Git symbol mode; A09 platform/manifest/
  lock/header fallbacks, dependency change selective failure vs full, missing
  source diagnostics, offline no-fetch error; A10 failing assertion, noisy
  child JSON, timeout (status `timed-out`), abort/signal failure, compile
  failure/blocked tests, zero-test suite, invalid test output caps; A11
  source edits during verify return `verify/stale-snapshot` with scope;
  A12 broken syntax/unresolved module/duplicate diagnostics with locations;
  A13 local path dependency offline + unreachable git dependency fails
  explicitly without fetching or mutating; A14 inspect/check/test/pack and
  docs/inspect smoke + golden/regression gates pass.  Mutation sample:
  11 A07/A09 mutations, 5 full fallbacks (attribute, platform, manifest,
  lock, native header), 6 selective; all failing selective runs matched full.
- **Limitations/next:** no persistent daemon/cache (fresh-process large-project
  cost above); generic instantiations project to declarations; dynamic
  interface/callback edges remain unresolved (intentional); `cancelled` stage
  status is reserved (verify has timeout/signal handling but no SIGINT
  cancellation hook); M4–M7 remain future cycles.


### Session 375 — Pre-merge compiler-services review corrections

**Branch/state:** `feat/ai-first-compiler-services`, building on reviewed tip
`fccfa885` (base `15ae6eb5`, 0.45.0).  Corrective commits address the
independent M3 pre-merge review findings; no merge, release, version/seed
update or M4 work was performed.  `main` had one divergent commit
`9f8aeba5` touching only the Vietnamese `docs/index.html` reference;
`git merge-tree --write-tree HEAD main` is conflict-free, keeps main's
`docs/index.html` blob (`75a4be76`), and the branch never modifies that file.

- **Git discovery:** `impact_git.mt` resolves `REV^{commit}` once and uses that
  immutable commit for both whole-repository `git archive` and `git diff
  --name-status --no-renames -z`; `git ls-files --others --exclude-standard -z`
  is also consumed as bytes.  Status/path fields and untracked records are
  NUL-delimited and byte-preserving (whitespace, tabs, quotes, Vietnamese),
  invalid UTF-8 or malformed/incomplete records and failed `diff`/`ls-files`
  or `archive` return explicit `git discovery failed` failures (CLI code
  `impact/git-discovery-failed`) instead of an empty change set.  Temp trees
  and owned records are released on all exit paths; tests cover root/nested
  packages, quotePath on/off, staged+unstaged, untracked, removals, moved refs
  and injected failures through a controlled PATH wrapper.
- **Build inputs and freshness:** new `query/inputs.mt` resolves one
  `BuildInputSet` per snapshot target covering manifest/lockfile, active
  sources, `build.sources`, declared `build.assets` files and recursively
  expanded directories, `build.html_template`, `build.linker_script`,
  compiler-flag `-I`/`-include` inputs, quoted local headers via
  `include_scan.collect_quoted_header_names`, and local dependency manifests,
  lockfiles, `.mt` roots and headers outside the package subtree.  Files are
  fingerprinted as raw bytes with streaming SHA-256 (binary assets are never
  decoded as UTF-8).  Snapshot freshness re-resolves and compares the same
  coverage.  Impact classifies exact inputs, keeps a known unrelated
  `README.md` record relevant=false without fallback/changes, and fails
  conservative `build-inputs-incomplete` + `unclassified-build-input` when
  coverage is unavailable; verify fails `verify/build-input-unavailable`
  (`build-input-unavailable`) instead of claiming complete verification,
  including changed runs that would otherwise report no changes.
- **UTF-8 JSON envelope:** `output.mt` owns shared `utf8_prefix_length`,
  `utf8_safe_prefix`, `append_utf8_prefix` and suffix-accounting
  `truncate_utf8_with_ellipsis`; verify's 4096-byte stage output cap appends
  whole scalars only and diagnostic clips include the three-dot suffix within
  the cap.  Tests cover 2/3/4-byte characters at every split, exact fits, empty
  input, header + two streams, repaired malformed child bytes and the CLI
  limit (former 4096-byte trap fixed).
- **Test evidence:** new `query/tap.mt` parses the complete bounded TAP report
  separately from the 64 KiB display capture (4 MiB report budget; over-budget
  fails explicitly `test-report-too-large`).  Verify reports separate
  `reported` and `executed/passed/skipped/failed` counters, validates TAP
  version/plan/sequential unique IDs/unique names/plan and exact expected row
  coverage (ordinary `@[test]` names including optional `(expect_fatal)`, and
  the one-row `<abs path> (compile-fail)` fixture contract), rejects required
  all-skipped or zero-executed runs, keeps child nonzero/signal exit
  authoritative, and exposes exact `test-report-*`, `all-tests-skipped` and
  `no-executed-tests` reason codes.  Tests include malformed/missing/plan/
  duplicate/all-skipped/mixed/fixture-only/>64 KiB and final-failure-after-
  displayed-prefix cases.
- **Cleanup/cancellation:** verify releases owned string elements + vectors
  for `allowed_build` and `quick_runner_files` (isolated `verify --changed`
  valgrind on the nonempty-selection fixture: 196,838 definite bytes/1,852
  blocks/356 contexts -> 196,806/1,849/355, with the `clone_owned_strings`
  context gone; remaining contexts are pre-existing parser/semantic leaks);
  SIGINT installs a
  signal-safe flag checked by the process runner, terminates only the active
  child process group and descendants, reports a `cancelled` stage/reason,
  cleans temp outputs under the run-scoped TMPDIR and exits 130, preserving
  8192-byte context contract and the existing `<=` -> `<` inventory impact
  demonstration.
- **Docs/tests/baseline:** `docs/compiler-services.md` and `docs/testing.md`
  document the corrected contracts; native `query_services_test.mt` now has 14
  tests and `tools/mtc_tools/cmd_services_smoke.mt` adds asset/dependency/
  UTF-8/TAP/Git-failure/stale-edit/SIGINT CLI exercises.  `tools/golden/cli.json`
  re-records only the two verify rows for the added `tests.reported` field.
  Refreshed reviewed refactor baseline: total code 198713 -> 200215,
  functions >= 200 lines 73 unchanged, files >= 2000 code lines 19 unchanged,
  duplicated lines 11392 -> 11430 (window 12), edge `query -> lowering` and
  alias modules `query.inputs`/`query.tap`.
- **Verification (frozen tree, 2026-12-23):** `tools/bootstrap.sh --fast`
  fixed point holds (`build/stage2.c == build/stage3.c`); dev tests 31/0;
  `test/mt` 250/0; `strict_c` compiler self-build under `-Werror` ok;
  `golden_cli` 300/300 differ=0; `golden_diag` 415 files differ=0;
  `golden_lint` 528 files differ=0; `golden_format` 737 files x3 modes
  differ=0; `format_lint` 1038 files clean (including the two new tracked
  modules); `services_smoke` okay; `docs_smoke` okay; `conformance` 87/87;
  `refactor_guard --check --strict --ratchet` okay; `guard_tests` 15/0;
  `tools_check` okay; `lsp_conformance` 40/40; `lsp_soak` 200 cycles
  final/peak RSS 75292 KiB (`slope_ls=215.6KB/cycle`).  `valgrind_lsp` has 0
  memory errors but fails its 16 KiB definite-leak budget (512,568 bytes,
  11,088 blocks); the reviewed `fccfa885` binary reproduces 512,564 bytes/
  11,087 blocks on the same drive, and no trace touches `query/` code.  The
  first gate invocation inherited a 12 GiB `ulimit -v` wrapper that blocked
  AddressSanitizer's shadow reservation in the `test-sanitize` CLI case; the
  rerun without the virtual-memory cap passed all gates.  Selective scope:
  areas services/oracles/lsp/conformance/docs_cli/tools; unrelated
  examples/bindings/DAP/wasm/Android gates were not rerun.
- **Performance/profile (fresh processes, debug candidate):**
  `build/stage2/mtc query symbol mtc.formatter.tidy.format_source --format json
  projects/mtc`: 15.17-15.32 s wall (median 15.23), 893,456-894,880 KiB peak
  HWM (~872.5-873.9 MiB), 1506 bytes; reviewed `fccfa885` binary: 15.16-15.24 s,
  892,440-893,580 KiB.  `context ... --max-bytes 8192 --format json`:
  16.80-16.90 s (median 16.86), 894,240-895,740 KiB, 7829 bytes; reviewed
  binary: 16.68-16.81 s, 892,988-894,440 KiB.  Corrective work adds no
  material latency and about 1 MiB HWM.  Plain Massif (`--pages-as-heap` off)
  peak live heap was 793,154,965 B + 138,107,091 B allocator overhead
  (931.3 MB; ~888 MiB): snapshot semantic checking ~420.6 MB (53.0%),
  parsing ~183.4 MB (23.1%), loader ~75.4 MB (9.5%), facts/edges ~68.3 MB
  (8.6%), generic/collapsed std allocations ~45.3 MB (5.7%).  Build-input
  resolution is below the 0.05% attribution threshold.  Largest single sites:
  `query_symbols.Edge` vector ~54.5 MB, semantic `ImportedTypeMembers` ~49.6 MB,
  resolved-expression-type map ~53.3 MB, type-method maps ~38.2 MB, symbols
  ~11.3 MB, and ~35.5 MB retained by temporary `analyzer.method_key` strings.
  Callgrind (150.44B Ir): snapshot open 68.37% (semantic-check program load
  64.80%), facts build 27.82% (edge population 26.38%, global
  `sort_fact_edges` 24.00%), freshness recheck 3.65%; top self sites are
  `str_byte_at` 37.33%, `str_is_valid_utf8` 9.80%, `str_hash_static` 6.00%,
  `str_equal` 4.88%, `str_order_static` 3.30%.  **Proposed next-cycle
  optimization:** give `query symbol` a declaration-only fact path that skips
  `refs.populate_fact_edges` and the global edge sort; the measured profile
  attributes 27.82% of instructions and 68.3 MB peak heap (including the
  54.5 MB edge vector and 24.00% edge sort) to that work, with no coverage
  reduction for symbol lookup.
- **Limitations/next:** no persistent daemon/cache; fresh-process full-project
  analysis cost remains; generic instantiation projections and unresolved
  dynamic dispatch gaps remain as in session 374; LSP/Python/daemon M4+ work
  is deferred.  The untracked review archive
  `Milk-Tea-Compiler-Services-M3-Review.zip` is intentionally not committed.


### Session 376 — M3.2 services correctness and optimization review

**Branch/state:** `feat/ai-first-compiler-services`, building on reviewed tip
`a22f401d` (Session 375); no merge, release, version/seed update or M4 work.
Feature commits: `609abcf2` (base export policy), `8dee13f6` (resolved build
input reconciliation), `67de0b40` (changed verification decision),
`d1ebb464` (reuse current facts), `1192bf0d` (declaration-only query symbol),
`cca2ca6f` (native/CLI regression coverage), `bbf3d408` (changed-fact stale
ownership), plus this docs/baseline commit.

- **Correct changed verification skip decision:** added one
  `changed_verify_decision`/`changed_verify_decision_for` decision used for
  changed-mode build/test execution, runner scope, stage requirements,
  selection/status behavior and exit code.  Build/test are skipped only when
  impact is complete, current input coverage is complete and no fallback is
  required; required fallback now runs full build and full tests even when
  Git-visible changes and impact `has_changes` are false.  Current incomplete
  inputs fail `verify/build-input-unavailable`; required zero-test fallback
  fails `no-tests-discovered`; failing tests fail the command; impact
  `build-inputs-incomplete` reason stays in selection JSON.  Native direct
  no-Git matrix test feeds incomplete-base/complete-current/fallback/one-test
  plus clean/selective/missing-current cases; smoke covers pass, fail,
  missing-current, zero-test fallback and genuine clean targets.
- **Raw build-input revision reconciliation and export policy:**
  `impact_git.mt` now restores tracked files omitted by `git archive`
  `export-ignore` and raw committed blobs for `export-subst` paths from the
  immutable commit before base resolution (`ls-tree`/`check-attr`/`cat-file`,
  with failures kept as explicit Git discovery errors).  Line endings follow
  archive/eol behavior; a clean export/export-subst fixture is a legitimate
  no-change skip.  `impact.mt` compares resolved base/current `BuildInputSet`
  entries by stable logical path and raw SHA-256, merges/deduplicates with Git
  evidence and preserves README irrelevance.  This catches LF/CRLF-only edits
  Git's clean filter hides and new ignored files under declared asset
  directories (the native builder copies declared asset directories
  recursively, so those bytes are consumed).  When `build.sources` are
  declared, all local headers under package/local-dependency roots are covered
  conservatively because the C compiler owns their include closure; a
  declared C source -> local.h -> nested/leaf.h barrier test now returns
  `verify/stale-snapshot` instead of falsely certifying success.
- **Facts reuse:** changed verification builds the current fact set once,
  releases base facts promptly after impact analysis, and owns the retained
  set through stale/error/cancellation exits (lint-clean explicit release
  paths).
- **Declaration-only `query symbol`:** shared `build_declaration_facts`
  keeps snapshot semantic checks, symbols, imports, docs and JSON fields identical
  to full facts while skipping reference-edge population and global edge
  sorting; references/context/impact keep full facts.  Native parity test
  compares declaration/full rendered JSON for resolved, ambiguous-candidate,
  missing and Unicode-bearing fixtures; smoke covers stable JSON, Unicode
  docs and broken-source diagnostics.
- **Benchmarks (final debug/release candidates built from the frozen tree
  with identical `--no-cache` flags; 5 fresh processes each):**
  - `projects/mtc` `query symbol mtc.formatter.tidy.format_source` debug:
    first/median baseline `18.377/18.431 s`, 897,012 KiB median HWM -> candidate
    `14.008/14.561 s` (-21.0%), 834,616 KiB (-62,396 KiB); release
    `5.547/5.500 s`, 894,672 KiB -> `4.317/4.587 s` (-16.6%), 833,384 KiB.
    Output 1506 bytes, identical SHA-256 and stable across runs.
  - `projects/mtc` `context ... --max-bytes 8192` debug `21.209 -> 20.528 s`
    (-3.2%, within load variance; HWM +416 KiB), release `5.573 -> 5.579 s`
    (+0.1%, HWM -48 KiB); output 7830 bytes identical SHA-256 and stable;
    8192-byte context contract preserved.
  - Boba `packages/runtime` `verify --changed --since HEAD` debug
    `5.633 -> 5.268 s` (-6.5%), release `1.552 -> 1.435 s` (-7.5%), identical
    118,844-byte output and rc=1 (pre-existing format diagnostics unchanged).
  - Boba `examples/lantern` `query symbol lantern.rules.rules_version` debug
    `0.665 -> 0.412 s` (-38.1%, HWM 49,816 -> 46,656 KiB), release
    `0.175 -> 0.134 s` (-23.6%, HWM 48,400 -> 45,100 KiB); output 1346 bytes
    identical and stable.
- **64 MiB tracked-asset archive measurement (separate from correctness):**
  small `app` target inside a repo with an unrelated 64 MiB tracked
  `bulk.bin`.  Three runs each (median wall / max HWM): debug baseline
  `0.098 s / 78,916 KiB`, debug candidate `0.130 s / 79,044 KiB`; release
  baseline `0.155 s / 77,632 KiB`, release candidate `0.110 s / 77,752 KiB`;
  peak temp usage `134,232,251 B` (5 files, cleaned to 0; 64 MiB tar + 64 MiB
  extracted tree).  Current `git archive` materializes the full tar in memory
  and on disk; bounded alternative for next cycle: stream archive extraction
  or use a temporary-index checkout to avoid the whole-tar buffer and halve
  temp-disk peak.
- **Verification (frozen tree):** `tools/bootstrap.sh --fast` fixed point
  holds; dev tests 31 files/0 failed (native query file 19/19); `test_mt`
  250/0; strict C self-build `-Werror` ok; golden CLI 300/300 differ=0;
  golden diag 415/0, lint 528/0, format 737x3/0; format_lint 1038 files clean;
  services_smoke OK (15 CLI exercises); docs_smoke OK; conformance 87/87;
  refactor_guard strict+ratchet OK; guard tests 15/0; tools_check OK; LSP
  conformance 40/40; LSP soak 200 cycles final/peak 71,344/73,440 KiB
  (`slope=233.6KB/cycle`).  `valgrind_lsp` separately fails its 16 KiB gate
  on pre-existing leaks: candidate 512,568 definite bytes/11,088 blocks,
  reviewed `a22f401d` 511,540 bytes/11,086 blocks, 0 memory errors both; budget
  not relaxed.  Gate selection was areas `services,oracles,lsp,conformance,
  docs_cli,tools`; unrelated examples/bindings/DAP/wasm/Android gates not
  rerun.
- **Refactor baseline delta:** total code 200215 -> 200680 (+465), functions
  >= 200 lines 73 -> 74, files >= 2000 code lines 19 -> 21, duplicated lines
  11430 unchanged (window 12); no new layering aliases/edges.
- **Limitations/next:** fresh-process full-project analysis remains
  memory/latency heavy (query symbol improves ~21%/62 MiB debug); C-source
  header coverage is conservative rather than a second preprocessor;
  export-subst/restored raw blobs with eol conversion can conservatively
  report a difference; whole-tar archive memory/disk measurement needs bounded
  streaming next cycle; `valgrind_lsp` pre-existing leak budget failure
  remains outside this branch; no daemon/cache or M4 work.


### Session 377 — M3.3 native-input, pinned-attribute and Boba workflow review

**Branch/state:** `feat/ai-first-compiler-services`, building on reviewed tip
`e66bdde0` (Session 376); no merge, release, version/seed update or M4 work.
Feature commits: `76f4e3df` (conservative native inputs and compiler-std
header exclusion), `c5a3dd15` (pinned attribute checks and archive temp-file
separation), `ac09dfc5` (verification test invocation cwd), `ee5961a0`
(native/smoke regressions), `c2e867de` (isolated temporary-index base
checkout replacing archive/raw-restore; supersedes the check-attr/cat-file
path), `214f3e5b` (shared native-path/Git-argv helpers), `70a20ceb`
(record the reviewed `impact-not-git` base-checkout failure wording in the
CLI golden), plus this docs/refactor-baseline commit.  `main`'s Vietnamese
`docs/index.html` was not modified.

- **Native-input false success closed without a second preprocessor.**
  `probe.py` showed Git sees `src/nested/leaf.{h,inc}` and extensionless
  `src/nested/leaf` edits and `cc` changes pass -> fail.  Reviewed `e66bdde0`
  (`.h` control already covered): `.inc`/extensionless `impact` returned
  `complete:true`, no fallback/files; `verify --changed` exited 0 with
  `ok:true, complete:true`, build/test skipped `no-changes`.  Candidate:
  all three impact reports are incomplete with fallback
  `native-header-changed`/`native-source-changed`, exact modified
  `src/nested/leaf.*` category `native-source`; changed and full verify both
  exit 1, build failed, test blocked (no false skip).  Value-only edit
  (`LEAF_VALUE 1 -> 2`) runs build+test and returns rc0 with selection
  `native-source-changed`, build required/passed and test
  discovered/selected/reported/executed/passed 1/1/1/1/1.
  When `build.sources` is declared, all local regular files under the package
  and compiler-flag include roots (`.h`, `.inc`, extensionless, nested
  `src/out/generated.h`, sibling `../include/sibling`) are fingerprinted as
  raw SHA-256; package-root `README`, top-level output/cache trees, hidden
  paths, executable binaries, `.o`/`.mtdbg.json`/`.idsig` artifacts and
  already-classified source/asset/manifest/lockfile inputs stay excluded.
  Pure-Milk-Tea packages with no `build.sources` skip the broad scan.
  Synchronized verification changing only `src/out/generated.h` or
  `../include/sibling` returns explicit `verify/stale-snapshot`; deleting
  `src/out/generated.h` yields impact fallback/`deleted`, changed verify
  build failure and restored copy clean skip; README edit and actual compiler
  output (`appgame` + `.mtdbg.json`) remain irrelevant clean skips/no-scans.
  Compiler-standard `std` headers and unresolved quoted headers from std raw
  modules (e.g. `std.c.posix` `unistd.h`, `std/c/*_support.h`) are external
  toolchain inputs, not unstable host-relative project paths; this also made
  real Boba `build_inputs` complete.  Pure project raw modules with a missing
  local header still fail incomplete coverage (existing decision test kept).
- **Pinned Git revision attributes.**  Reviewed `e66bdde0` reproduced the
  attribute bug: with committed `sub.txt export-subst` and working
  `.gitattributes` changed (staged or unstaged), `impact` reported phantom
  `sub.txt` modified asset and `asset-changed` fallback.  Final candidate
  materializes base revisions through a temporary index
  (`GIT_INDEX_FILE` + `git read-tree <commit>` + `git checkout-index -a -f`
  into an empty `GIT_WORK_TREE`), so committed tree attributes drive line
  endings/filters and staged/unstaged/nested working attributes never leak
  into base bytes.  Native `test_git_attributes_pinned_to_revision` asserts
  exact base bytes for `credits.txt`, `sub.txt`, nested `override_on.txt`
  (nested active override) and `overridden.txt` (nested unset override),
  unstaged and staged `.gitattributes`-only edits (no phantom credits/sub/
  override entries; impact complete/selective, changed verify clean skip),
  reverse active/inactive toggle, older `--since` `HEAD~1`, and a real
  credits edit positive control (`asset-changed`, asset category).  The
  earlier `check-attr --source`/temp-index fallback and validated
  path/attribute/value parser were committed in `c5a3dd15` and then removed
  in `c2e867de`; `read-tree`/`checkout-index` works on older Git releases
  without `check-attr --source`.  Fake-git failures now inject `read-tree`
  and `checkout-index` errors, plus existing diff/ls-files malformed/invalid
  bytes coverage.
- **Boba Engine end-to-end workflow (disposable copy only).**
  Cloned `teefan/boba-engine` at reference main
  `e0da4bc892a1aefd1f74c3b91eb7242e3b6f6994`; upstream repo left untouched.
  Pre-normalization quick verification fails only pre-existing formatter
  drift: runtime 22 files checked/20 need formatting (rc1), lantern 5/4
  (rc1), check/lint clean.  Normalized only disposable copy with
  `mtc format --write packages/runtime examples/lantern` (24/27 files) and
  committed fixture baseline `a7fbee9` (`fixture: normalize disposable Boba
  copy formatting`).  Workflow also exposed and fixed `verify` test child cwd
  (now invocation cwd, matching direct `mtc test`, so monorepo tests resolve
  repository-relative assets; package-local invocations retain package root).
  Final release compiler workflow from disposable repo root (all commands
  `tmp/mtc-m33-final-release`; walls/HWM/output bytes from fresh processes):

  | Command/scenario | rc | wall s | HWM KiB | stdout B | Result |
  |---|---:|---:|---:|---:|---|
  | `verify --full packages/runtime` clean | 0 | 13.253 | 163,832 | 100,695 | all stages passed; test 42/42 reported+executed+passed |
  | `verify --full examples/lantern` clean | 0 | 2.445 | 145,792 | 11,894 | format/check/lint/build passed; test 2/2/2 |
  | `query symbol lantern.rules.rules_version examples/lantern --format json` | 0 | 0.126 | 44,984 | 1,346 | resolved identity |
  | `context lantern.rules.rules_version examples/lantern --max-bytes 8192 --format json` | 0 | 0.175 | 48,392 | 5,928 | bounded <=8192, `complete:false` due documented gaps |
  | `impact --since HEAD examples/lantern --format json` clean | 0 | 0.346 | 85,184 | 1,405 | selective, complete, no files |
  | `verify --changed --since HEAD examples/lantern --format json` clean | 0 | 0.364 | 85,284 | 11,431 | ok/complete; build+test skipped `no-changes` (2 discovered) |
  | unrelated root `README.md` edit impact / changed | 0 / 0 | 0.351 / 0.366 | 85,108 / 85,464 | 1,405 / 11,431 | impact complete no files; changed clean skip `no-changes` |
  | local behavior edit (`legal_action_ids` order) impact / changed | 0 / 0 | 0.369 / 2.661 | 85,436 / 145,748 | 3,035 / 11,934 | changed `lantern.rules.legal_action_ids` body; fallback `unresolved-call-edges`; affected `tests/rules_test.mt`; test 2/2/2 |
  | shared runtime change (`packages/runtime/.../world.mt` `World.set_tick` clamp) lantern impact / changed | 0 / 0 | 0.382 / 2.804 | 85,132 / 147,544 | 3,089 / 11,934 | path `../../packages/runtime/src/boba/runtime/world.mt`; changed symbol body; fallback `unresolved-call-edges`; test 2/2/2 |
  | same runtime change, runtime host `verify --changed` | 0 | 13.709 | 165,680 | 100,735 | runtime test 42/42/42; fallback `unresolved-call-edges` |
  | deliberate regression (strike damage 10 -> 9) changed / full | 1 / 1 | 2.819 / 2.586 | 146,240 / 145,664 | 12,328 / 12,288 | build passed; test failed `tests-failed`; reported/executed 2/2, passed 1, failed 1 |
  | restored tree changed / full | 0 / 0 | 0.371 / 2.512 | 85,600 / 145,640 | 11,431 / 11,894 | changed clean skip; full green test 2/2/2 |

  Clean `test` stages report `discovered:2, selected:2, reported:2,
  executed:2, passed:2, failed:0, skipped:0, timed_out:0`; failing runs
  report 2 reported/executed, 1 passed, 1 failed and exit 1 in both modes.
  Pre-existing Boba lint warnings (568 runtime / 57 lantern diagnostics) are
  unchanged and non-blocking (lint stage passed); no Boba game source was
  changed in the upstream repository.  Early-failure baseline measurement on
  the unnormalized reference copy with final release: runtime quick rc1
  format failed (20/22 need formatting), 1.186 s / 85,768 KiB / 117,656 B;
  runtime changed rc1 format failed, 1.520 s / 129,896 KiB / 117,620 B;
  lantern quick rc1 format failed (4/5 need formatting), 0.210 s / 50,468 KiB
  / 17,515 B.  These are pre-existing upstream formatting diagnostics, not
  candidate regressions; normalized fixture passes above.
- **Bounded base materialization (isolated checkout).**  Replaced whole-tar
  `git archive` + whole-buffer read + duplicate disk tar + `cat-file` raw
  export-ignore/export-subst restore with `git read-tree`/`git
  checkout-index` into a fresh temporary worktree/index.  Git streams blobs
  once; temp peak is the checked-out tree only (about half the previous
  tar+tree), no whole blob is buffered, pinned commit attributes/byte
  fidelity and explicit discovery failures are preserved, and both index and
  tree temp directories are removed on success/error/cancellation.  Three
  fresh-process runs per size/profile on a fixture with a 1 MiB declared
  binary asset (`assets/data.bin`) plus unrelated tracked root `bulk.bin`
  (debug/release, prebound `ee5961a0` vs final `214f3e5b`; output 1190 B and
  SHA-256 identical across all runs/binaries; leftover 0 B every run):

  | bulk | build | prebound first/median s | final first/median s | prebound HWM KiB | final HWM KiB | prebound temp peak B | final temp peak B |
  |---:|---|---:|---:|---:|---:|---:|---:|
  | 0 | debug | 0.043 / 0.042 | 0.038 / 0.038 | 24,564 | 24,564 | 2,113,752 | 1,049,310 |
  | 0 | release | 0.036 / 0.036 | 0.033 / 0.033 | 24,564 | 24,564 | 2,113,752 | 1,049,310 |
  | 64 MiB | debug | 0.265 / 0.261 | 0.238 / 0.238 | 143,740 | 78,192 | 136,325,336 | 68,158,246 |
  | 64 MiB | release | 0.258 / 0.258 | 0.231 / 0.230 | 143,776 | 78,252 | 136,325,336 | 68,158,246 |
  | 256 MiB | debug | 0.932 / 0.964 | 0.788 / 0.787 | 547,812 | 285,632 | 538,980,568 | 269,484,838 |
  | 256 MiB | release | 0.914 / 0.908 | 0.791 / 0.791 | 547,816 | 285,464 | 538,980,568 | 269,484,838 |

  Error injection (fake git writes the real archive/tree then exits nonzero)
  at 64/256 MiB: final release rc1, JSON `ok:false`/diagnostic
  `impact/git-discovery-failed`, walls 0.206/0.751 s (prebound 0.221/0.761 s),
  HWM 78,520/285,904 KiB (prebound 143,676/547,712 KiB), temp peak
  68,158,246/269,484,838 B (prebound 68,167,680/269,486,080 B), leftover 0 B
  both.  SIGINT cancellation during 256 MiB verify (after git materialization
  marker, before cleanup): final release rc130, 2.765 s / 285,808 KiB / 2545 B
  JSON (`ok:false`), temp peak 269,484,838 B (prebound 548,060 KiB,
  538,980,568 B, 2.901 s), leftover 0 B both.  Evidence JSON/logs are under
  `tmp/review-evidence-m33/` (task4 results, workflow, probe/valgrind logs).
- **Verification gates (frozen tree, 2026-12-23):** `tools/gates.sh
  --areas services,oracles,lsp,conformance,docs_cli,tools --only
  dev_build,dev_tests,refactor_guard,tools_check,guard_tests,bootstrap,
  strict_c,test_mt,golden_cli,golden_diag,golden_lint,golden_format,
  format_lint,services_smoke,docs_smoke,lsp_conformance,valgrind_lsp,
  soak,conformance --run`: dev_build ok; dev_tests 31 files/0 failed (native
  query file 23/23); refactor_guard strict+ratchet ok; tools_check ok;
  guard_tests 15/0; bootstrap fixed point holds (`stage2.c == stage3.c`);
  strict_c `-Werror` self-build ok; test_mt 250/0; golden_cli 300/300
  differ=0 (one reviewed row updated to `base checkout failed for revision
  HEAD`); format_lint 1038 files clean; services_smoke OK (19 CLI exercises);
  golden_diag 415 files differ=0; golden_lint 528 files differ=0;
  golden_format 737 files x3 modes differ=0; lsp_conformance 40/40; soak 200
  cycles elapsed 14.2 s, final/peak RSS 75,300 KiB, slope 254.3 KB/cycle,
  slope_ls 208.7 KB/cycle; conformance 87/87; docs_smoke `self=ok`.
  `valgrind_lsp` remains **rc=1 pre-existing leak-budget failure**: final
  gate binary `build/stage2/mtc` reports 512,568 definite bytes / 11,088
  blocks and 0 memory errors against the unchanged 16 KiB budget (not
  relaxed).  Under the identical stress drive, a fresh build of reviewed
  `e66bdde0` reports 511,540 bytes / 11,086 blocks, and the manual final
  debug build reports 512,552 / 11,087; all runs have identical in-use-at-
  exit 2,539,135 bytes / 16,787 blocks and identical 719 leak-record stacks,
  total definite+indirect 610,568 bytes.  Stack comparison shows the
  difference is only parser/loader `Vec[ast.Decl]` capacity shifts in
  `mtc_loader_interface_filter_decls` (`interface.mt:330/272` via
  `module_loader.mt:2448`) moving 1,012–1,028 bytes between direct/indirect
  accounting; no `query/` frame appears.  The gate value matches Session
  376's recorded 512,568.  Unrelated examples/bindings/DAP/wasm/Android/
  neovim gates were skipped by the selective area policy.
- **Refactor baseline delta:** total code 200,680 -> 200,682 (+2), functions
  >=200 lines 74 unchanged, files >=2000 code lines 21 unchanged, duplicated
  lines 11,430 -> 11,474 (window 12), layers 160 edges unchanged, aliases
  unchanged, test counts unchanged (projects 31 / test_mt 262).  Baseline
  refreshed for reviewed structural additions; no guard limit was raised.
- **Limitations/next:** C-source header coverage is conservative over local
  package/include/dependency roots rather than preprocessor-accurate; edits to
  unrelated local files there may force fallback, and macro/conditional
  includes outside those roots remain unproven.  Compiler `std`/system headers
  are external and not fingerprinted.  Boba's existing lint/format fixture
  drift requires normalizing a disposable copy; its unresolved-call-edges
  cause conservative full fallback on changed runs (tests still selected and
  executed).  `valgrind_lsp` pre-existing 16 KiB leak-budget failure remains
  (see gates); no daemon/persistent cache or M4 work.  The untracked review
  archive `Milk-Tea-Compiler-Services-M3.3.zip` is not committed.


### Session 378 — M3.3.1 native-input, selective-execution and Boba edge stabilization

**Branch/state:** `feat/ai-first-compiler-services`, building on reviewed tip
`0babd78b` (Session 377); no merge, release, version/seed update or M4 work.
Feature commits: `fb01aa19` (cover possible native inputs without mode/hidden
skips; actual output paths and compiler-sidecar evidence), `3e91b51c`
(recognize builtin type constructors as non-dynamic calls), `fd538f04`
(native-input, Boba-fallback and selective-execution regressions in native
tests and `services_smoke`), plus this docs/refactor-baseline commit.
`main`'s Vietnamese `docs/index.html` and the upstream Boba Engine checkout
were not modified; the supplied M3.3.1 review archive is not committed.

- **Native-input mode/hidden false greens closed with actual-output evidence.**
  Review `probe.py` Git/cc results confirmed tracked `src/nested/leaf.inc` at
  modes 100644 and 100755 and `src/.generated/leaf.inc` at 100644 are all
  reported by `git diff` and each changes `cc` from pass to fail through
  `local.h` without an explicit `-I`.  On reviewed `0babd78b`, the 100644
  `.inc` control already reported incomplete/fallback `native-source-changed`
  and failed build; the 100755 `.inc` and hidden `.generated` rows falsely
  reported `impact` `complete:true`, `changed:false`, no files and changed
  `verify` rc0 `ok:true, complete:true` with build/test skipped `no-changes`
  (full `verify` still failed build).  Final candidate marks all three
  impact reports incomplete with modified `native-source` and fallback
  `native-source-changed`; both changed and full verify exit 1 with build
  failed and test blocked (1 discovered/0 executed).
  When `build.sources` is declared, every local regular file under the
  package and include roots is still conservatively covered, regardless of
  execute mode or hidden directory components (except `.git` internals).
  Exclusions now require evidence rather than a mode bit: package-root
  README, `.git` internals, top-level output/cache dirs, artifact suffixes,
  exact manifest-declared `build.output` path (carried on `Target`), and
  executable files with a matching compiler sidecar (`.mtdbg.json` or
  `.idsig`) stay excluded.  A non-executable file with a same-named sidecar
  is not excluded; executable files without declared output/sidecar evidence
  are hashed as possible inputs.  Baseline full verification passes before
  error injection for the expanded smoke matrix; value-only edits to the
  extensionless leaf and hidden `.generated/leaf.inc` run build+test and pass
  1/1/1 (selection `native-source-changed`); synchronized verification with a
  cc barrier on `.generated/leaf.inc` returns `verify/stale-snapshot` rc1 and
  restored clean skip.  Previous sibling/out-header sync, deletion/restore,
  pinned-attribute, manifest/asset/dependency freshness and pure-Milk-Tea
  no-scan tests remain green.  Controls verified: `src/declared-out` declared
  output, built `appgame`+`.mtdbg.json` sidecar output, `out/build-output`,
  README edits, `src/note.inc` nonexecutable with sidecar (still covered),
  `.git/config` skipped and non-invalidating, and pure Milk Tea clean skips.
- **Selective test execution independently demonstrated.**  A permanent
  two-independent-module (`alpha`, `beta`) / two-runner (`tests/alpha_test.mt`,
  `tests/beta_test.mt`) smoke fixture passes baseline full verification 2/2
  executed and clean changed skip.  Changing only `beta`'s body to return 3
  makes changed verify exit 1 with `fallback_required:false`, selective
  `selected_test_files:1` of `full_test_files:2`, only `tests/beta_test.mt`
  affected, build passed and test counters discovered 2/selected 1/reported
  1/executed 1/passed 0/failed 1; full mode exits 1 executing both runners
  (reported/executed 2, passed 1, failed 1).  Changing only `alpha` mirrors
  the exact one-runner selection/failure; a passing `alpha` body change
  (`1 + 0`) is selective rc0 with 1 executed pass (full 2/2 passed).  A
  genuine ambiguous callback parameter call (`callback()` in
  `invoke(callback: fn() -> int)`) emits unresolved `indirect-call`, forces
  full fallback `unresolved-call-edges` selecting 2/2 runners and executes
  both passing tests (rc0) without weakening correctness.  Existing direct
  selection logic was sound; no production change was needed beyond the
  new permanent CLI coverage (`exercise_selective_test_execution`).
- **Boba unresolved call edges investigated without forcing selectivity.**
  On the disposable Boba fixture (`a7fbee9` on reference `e0da4bc8`, 8024
  edges in lantern+runtime), reviewed `0babd78b` had 24 unresolved call
  edges:
  - 18 `unknown-callee` from 17 builtin `array[...](...)` constructions and
    1 builtin `str(data = ..., len = ...)` construction (missing static
    resolution, not dynamic dispatch).  Largest files: runtime `world.mt` 6
    (`2977:16`, `2983:18`, `3011:21`, `3036:20`, `3081:25`, `3146:33`),
    `resource.mt` 4 (`312:16`, `1013:35`, `1261:16`, `1285:25`), `scene.mt`
    3 (`229:16`, `340:16`, `413:16`), `json.mt` 2 (`36:20` str,
    `1002:12` array), `transform.mt` 1 (`98:12`), lantern `rules.mt`
    `207:22`, and `tests/rules_test.mt` `192:22`.
  - 6 `callable-field` calls in `packages/runtime/src/boba/runtime/world.mt`
    `World.invoke_node_hooks` at lines `983,985,987,989,991,993:35`
    (`hooks.on_create` ... `hooks.on_update`).  `BehaviorHooks` stores
    `BehaviorCallback = fn(world: ref[World], node: NodeHandle) -> void`
    function-pointer fields populated dynamically, so this is genuine
    dynamic dispatch kept unresolved.
  Commit `3e91b51c` treats builtin type constructor names as non-call facts
  in `is_builtin_call_like`; the fresh probe reports 6 unresolved calls (all
  `callable-field`) and 0 `unknown-callee` (8006 total edges).  Native
  `test_builtin_type_constructors_and_dynamic_calls` asserts zero unresolved
  calls for `array`/`str` construction and preserves unresolved
  `indirect-call` + `unresolved-call-edges` fallback for a function-parameter
  call.  On the normalized disposable Boba workflow, clean and unrelated
  README changed runs remain selective rc0 with no changes and test skipped
  (0 of 2 discovered runners); all 4 change-bearing changed-verify probes still
  correctly take full fallback due to remaining callable-field dispatch:
  local lantern behavior, shared runtime edit observed from lantern, shared
  runtime edit from `packages/runtime`, and the deliberate failing regression
  (4/4 fallback frequency, reason `unresolved-call-edges`).  Full fallback
  executes available runners: lantern 2/2 executed (failing case 1 failed/1
  passed), runtime host 42/42 executed; full clean runtime 42/42 and lantern
  2/2.  Boba was not forced selective; sound conservative fallback remains.
- **Verification gates (frozen code tree, 2026-12-23):** `tools/gates.sh
  --areas services,oracles,lsp,conformance,docs_cli,tools --only
  dev_build,dev_tests,refactor_guard,tools_check,guard_tests,bootstrap,
  strict_c,test_mt,golden_cli,golden_diag,golden_lint,golden_format,
  format_lint,services_smoke,docs_smoke,lsp_conformance,valgrind_lsp,
  soak,conformance --run`: dev_build ok (build + IR verify); dev_tests 31
  files/0 failed (native query file 24/24); refactor_guard strict+ratchet ok;
  tools_check ok; guard_tests 15/0; bootstrap --fast fixed point holds
  (`stage2.c == stage3.c`); strict_c `-Werror` ok; test_mt 250/0; golden_cli
  300/300 differ=0; golden_diag 415 files differ=0; golden_lint 528 files
  differ=0; golden_format 737 files x3 modes differ=0; format_lint 1038 files
  clean; services_smoke OK; lsp_conformance 40/40; conformance 87/87;
  docs_smoke self=ok; soak 200 cycles elapsed 15.0s final/peak RSS 75,844 KiB
  slope 256.6 KB/cycle (slope_ls 211.8 KB/cycle).  `valgrind_lsp` remains
  **rc=1 known pre-existing leak-budget failure**: 0 memory errors, 512,568
  bytes definitely lost against unchanged 16 KiB limit (same gate value as
  Session 377; LSP code untouched, budget not relaxed).  Unrelated
  examples/bindings/DAP/wasm/Android/neovim gates were skipped by selective
  areas.
- **Refactor baseline delta:** total code 200,682 -> 200,732 (+50: inputs
  +24, project +24, refs +2); functions >=200 lines 74 unchanged; files
  >=2,000 code lines 21 unchanged; duplicated lines/layers/aliases unchanged;
  tests files unchanged (31 projects / 262 test_mt).  Baseline refreshed for
  reviewed additions; no guard limit raised.
- **Limitations/next:** all 6 remaining Boba unresolved calls are genuine
  callable-field dynamic dispatch; Boba change-bearing verify intentionally
  remains full fallback (sound, not a merge blocker).  Native C input coverage
  remains conservative over local files roots rather than a preprocessor;
  executable output recognition uses manifest `build.output` or executable +
  compiler sidecar evidence (unknown outputs fall back visibly).  The known
  `valgrind_lsp` leak budget still needs separate LSP cleanup.  No daemon,
  persistent cache, checkout algorithm change or M4 work.


### Session 379 — M3 maintainer review readiness (combined main check)

**Branch/state:** `feat/ai-first-compiler-services`, followed by this review
commit on top of `898a3496` (Session 378); no merge, push, release,
version/seed change or M4 work is part of this branch.  Combined-tree review
used a disposable linked worktree checked out at current `main` `9f8aeba5`
and merged (no-commit) with `898a3496` plus this review commit: merge
succeeded with **0 conflicts**, and the combined tree preserves `main`'s
translated `docs/index.html` byte-for-byte.

- **Combined gate evidence (2026-12-23):** command
  `tools/gates.sh --areas services,oracles,lsp,conformance,docs_cli,tools
  --only dev_build,dev_tests,refactor_guard,tools_check,guard_tests,
  bootstrap,strict_c,test_mt,golden_cli,golden_diag,golden_lint,
  golden_format,format_lint,services_smoke,docs_smoke,lsp_conformance,
  valgrind_lsp,soak,conformance --run` in the combined worktree.
  `dev_build` rc0 (build + IR verify); `dev_tests` rc0 (31 files / 0 failed);
  `refactor_guard` strict+ratchet rc0; `tools_check` rc0; `guard_tests` rc0
  (15 / 0); `bootstrap --fast` rc0 with `stage2.c == stage3.c` fixed point;
  `strict_c` `-Werror` rc0; `test_mt` 250 / 0; `golden_cli` 300 / 0 differ;
  `format_lint` clean; `services_smoke` OK; `golden_diag`, `golden_lint` and
  `golden_format` differ 0; `lsp_conformance` 40/40; `conformance` 87/87;
  `docs_smoke` self=ok; `soak` 200 cycles passed.  The first run's `test_mt`
  failed 4 files (`image_progress_test`, `image_test`, `stb_rect_pack_test`,
  `stb_truetype_test`) only because a fresh worktree lacks the ignored
  `third_party/` upstream source directories that the main checkout already
  populates; after linking those same ignored sources (no tracked source
  change), the rerun passed 250 / 0.  The unrelated examples, bindings, DAP,
  wasm, Android and Neovim gates were not selected and remain skipped for
  this service-focused review.
- **Known visible failure:** `valgrind_lsp` remains rc1: 0 memory errors,
  512,472 bytes definitely lost on this combined-tree run against the
  unchanged 16 KiB leak budget (the same pre-existing LSP leak class recorded
  as 512,568 bytes in Sessions 377 and 378).  LSP code is untouched and the
  budget was not relaxed; this gate is **not** marked passed.
- **Preserved M3 evidence and limits:** the two-module/two-runner selective
  execution proof, executable/hidden native-input matrix, genuine callback
  fallback, and Boba unresolved-edge breakdown (6 remaining
  `callable-field` dynamic-dispatch edges) remain recorded in Session 378
  and covered by `query_services_test.mt` / `services_smoke`.  Revision-mode
  base checkout still materializes the base tree into an isolated temporary
  directory via a temporary index; it is not virtual.  Native C input
  coverage remains a conservative heuristic over local package/include/
  dependency files, not a preprocessor; files classified as generated
  artifacts use declaration/sidecar evidence, and unknown outputs are still
  conservatively covered as possible inputs.
- **Maintainer decision:** all code/contract/format/oracle gates needed for
  M3 integration are green on the combined tree.  The only failing required
  gate is the pre-existing `valgrind_lsp` leak budget; it needs either a
  separate LSP leak-fix decision or a maintainer policy exception before
  merge.  No further broad M3 redesign was made.  Merge/release/push remain
  maintainer actions.


### Session 380 — M4.1 compiler-verified single-edit repair (preview/apply)

**Branch/state:** `feat/ai-first-repair-m4.1`, stacked on the reviewed M3
services tip `c4ae6def` (`feat/ai-first-compiler-services`; Session 379 and the
combined-main M3 review record).  No integrated-main branch was available, so
this branch remains stacked on the reviewed services tip; no merge, push,
release, version/seed change or broader M4 work was performed, and `main`'s
translated `docs/index.html` and the upstream Boba Engine checkout were not
modified.  Feature commits: `33a00f13` (the `mtc repair` engine/CLI, exact
token-level fix-engine producer, implicit-borrow compiler fact, help and
recorded CLI help/completion oracle), `c86dec5d` (native repair tests and
services smoke), `00aea18c` (contracts, testing guide, manual/README and
reviewed refactor baseline), plus this session record.

- **One end-to-end compiler-proven repair shipped.**  `mtc repair
  [PATH_OR_PACKAGE] [--format human|json] [--select N] [--apply PLAN_ID]`
  defaults to a read-only preview of one local `prefer-let` edit.  Discovery
  reuses the linter's `prefer-let` diagnostic, the fix engine's
  `prefer_let_token_edit` exact `var` token range and snapshot compiler facts;
  `fix_engine`'s existing whole-line `--fix` producers and `mtc lint --fix`
  behavior are unchanged.  Preview JSON (`mtc.repair.v1`) carries rule,
  explanation, applicability, target identity (binding name/module/line/
  byte column/length), stable project-relative path, original-file SHA-256,
  zero-based half-open UTF-8 original byte range (`start_byte`/`end_byte`),
  expected/replacement (`var`→`let`), bounded unified diff (max 4096 UTF-8
  bytes, three context lines, truncation flag), plan id bound to schema/rule/
  explanation/path/module/target/original SHA/range/edit/snapshot scope/
  effective config ignore list, and exact validation coverage
  (`syntax`, `semantics`, `target_diagnostic_removed`, error counts,
  `tests_run:false`; target-file lex/parse, semantic reanalysis and selected
  prefer-let lint only; no project build/tests).  Validation reports exact
  counts and coverage, while preview never writes files or runs project tests.
  Multiple candidates (shadowing, two independent eligible bindings) fail
  ambiguous with a deterministic candidate list and require `--select N`;
  invalid selection is `repair/invalid-selection`.  No-change preview returns
  `ok:true, status:"no-changes"` (exit 0) with null edit/plan fields, distinct
  from stale-plan replay refusal.
- **Conservative eligibility and exclusions.**  Explicit `ref_of`/`ptr_of`,
  editable-method receiver and FFI mutation cases remain handled by the
  existing linter analysis.  A new compiler fact records implicit mutable
  borrows through `ref[T]` and mutable `span[T]` call arguments without
  changing existing linter diagnostics; repair also conservatively declines
  bindings with `.as_span()` view use.  Mutated bindings, reference aliases,
  implicit ref-parameter mutation and span-view cases never propose `let`.
  Repair never removes unused imports or applies other auto-fixable rules.
  Candidate validation rejects syntax errors, new semantic error signatures
  and candidates where the selected prefer-let diagnostic remains.
- **Apply safety.**  `--apply PLAN_ID` re-resolves the target, opens fresh
  facts, rediscovers the exact candidate, requires one unique matching plan
  id, checks on-disk bytes against original SHA-256, target identity, range,
  expected/replacement, rule/applicability and candidate overlap, reruns
  validation before writing, writes candidate bytes to a sibling temporary
  file, copies the original permission mode, rechecks concurrent disk bytes
  immediately before atomic rename, and reports `new_sha256`/`applied:true`.
  Refusals (`repair/stale-plan`, `repair/invalid-plan`, `repair/plan-mismatch`,
  `repair/invalid-range`, `repair/expected-mismatch`, `repair/target-mismatch`,
  `repair/unsupported-edit`, `repair/overlapping-edits`,
  `repair/concurrent-edit`, `repair/validation-failed`,
  `repair/write-failed`, and target/io/parse/unresolved codes) leave files
  byte-identical.  Only the selected three-byte `var` token changes;
  unrelated bytes, comments, pre-existing on-disk edits, permissions,
  LF/CRLF and no-final-newline convention are preserved; editor buffers are
  untouched.
- **Acceptance evidence (supplied fixture in a real temporary package with a
  passing test):** two identical read-only previews (zero source writes,
  original SHA 282681fec1acab2cc243686c65d67f6158b720c6f37d0b1bd2988c84bdc722a3,
  range 65..68, plan cf7d713de2cd60e1a191d06c4ade062253c0b3dfa974bfa6a77101543216e482);
  applying only the selected token matched `expected.mt` and the independent
  `mtc lint --select prefer-let --fix` copy byte-for-byte, preserved mode
  0640 and produced new SHA 26191aa069782bee9c0f79b978fba29a450e4bf34cab53697bfeb4a6b3d46161;
  second preview returned `no-changes` (exit 0) and replaying the old plan
  returned `refused`/`repair/stale-plan` (exit 1) with bytes unchanged.
  `mtc verify --full` and `mtc verify --changed --since HEAD` both completed
  with one discovered/executed/passed test.  Native tests also cover
  UTF-8/Vietnamese/emoji offsets, CRLF, no final newline, permissions,
  pre-existing edits, mutation/reference/shadow/two-binding cases,
  tampered/invalid/overlap/concurrent/write-failure refusals and validation
  boundary refusals; smoke covers CLI JSON/human workflow, ambiguous `--select`
  and CRLF dry-run/apply agreement.  No Python dependency in tests.
- **Gates:** (frozen tree, 2026-12-23): `tools/gates.sh --areas
  services,oracles,lsp,conformance,docs_cli,tools,linter,cli --only
  dev_build,dev_tests,refactor_guard,tools_check,guard_tests,bootstrap,
  strict_c,test_mt,golden_cli,golden_diag,golden_lint,golden_format,
  format_lint,services_smoke,docs_smoke,lsp_conformance,valgrind_lsp,soak,
  conformance --run` passed `dev_build` (build + IR verify), `dev_tests` (32
  files / 0 failed, including native `repair_test` 8/8), `refactor_guard`
  (`--strict --ratchet`), `tools_check`, `guard_tests` (15/0), `bootstrap
  --fast` (fixed point `stage2.c == stage3.c`), `strict_c` (`-Werror`),
  `test_mt` (250/0), `golden_cli` (300/300 differ=0), `format_lint` (1041
  files clean), `services_smoke` OK, `golden_diag` (415 differ=0),
  `golden_lint` (528 differ=0), `golden_format` (737 x 3 differ=0),
  `lsp_conformance` (40/40), `conformance` (87/87), `docs_smoke` self=ok and
  `soak` (200 cycles, 14.6 s, 75,300 KiB peak/final RSS, slope 253.4
  KiB/cycle).  `valgrind_lsp` remains **rc1 known pre-existing leak-budget
  failure**: 0 memory errors, 512,504 bytes definitely lost against the
  unchanged 16 KiB limit; LSP code untouched and budget not relaxed (not
  marked passed).  Unrelated examples, bindings, DAP, wasm, Android, Neovim
  and strict-types gates were not selected and remain skipped.  A manual
  long-line preview produced a bounded 4096-byte diff with
  `diff_truncated:true`; `mtc repair --help` and human preview/apply output
  were also exercised.
- **Golden oracle inspection:** `tools/golden/cli.json` changed 34 existing
  cases, all only in stdout/stderr help usage/command list/completion text for
  the new `repair` command (`no-args`, help variants/help-json, option-error
  usage blocks and bash/zsh/fish completions); no exit-code, lint, check,
  query/context/impact/verify, diagnostic or formatting behavior changed.
  `golden_cli` replays 300/300 with differ=0.
- **Refactor baseline:** total source code `200732 -> 202752` (+2020: new
  `query/repair.mt` 1265 code lines, `main/repair_cli.mt` 679, `cli_help`
  +38, `fix_engine` +24, `analyzer` +11, `main` +3); functions ≥200 lines
  remains 74 and files ≥2000 code lines remains 21; duplicated lines remains
  11474 (same 12-line window); aliases add `main.repair_cli -> repair_cli` and
  `query.repair -> repair_mod`; test projects 31 -> 32 for `repair_test.mt`.
  No guard assertion/budget limit was weakened; baseline refreshed for the
  reviewed new modules/test file and cli_help/analyzer/fix_engine additions.
- **Limitations/next:** single file and single `prefer-let` token only; no
  semantic rename, multi-file edits, agent/editor integration, daemon or model
  provider; project build/tests are intentionally not run during repair
  preview/apply validation; conservative borrow/span-view eligibility refuses
  some otherwise valid prefer-let repairs; `mtc lint --fix` retains its old
  broader multi-rule in-place behavior; `valgrind_lsp` 16 KiB leak-budget
  failure remains pre-existing and visible.  Project description,
  callers/callees and implementation-query slices remain for the next M4
  slice.


### Session 381 — M4.1 stabilization corrections (lint/format/CLI/repair)

**Branch/state:** `feat/ai-first-repair-m4.1`, stacked on the reviewed M4.1
tip `dd850694` (itself on `feat/ai-first-compiler-services` `c4ae6def`).  No
merge, push, release, version/seed change or upstream Boba change was made;
`main`'s translated `docs/index.html` and the untracked review archive were not
committed.  Feature commits: `6eed445e` (shared lint, canonical formatter,
ancestor config, selector/write-failure and safe-writer corrections; keeps the
old repair semantics compiling against the new token-edit API),
`01b87f0` (binding-specific repair eligibility, plan scope/revalidation,
bounded diff, command guards and file-policy hardening), plus this
contracts/evidence record.

- **Stage 1A — boolean fixes use parsed/analyzed spans.**  Added parser
  source positions to boolean literals and binary operators across the AST
  constructors; `redundant-bool-compare` now anchors its diagnostic to the
  parsed operator token and offers a fix only when exact original
  identifier/operator/literal slices, horizontal spacing, operator (`==`/`!=`),
  occurrence and analyzed bool operand all prove the rewrite.  Literal-first
  comparisons remain warning-only.  `fix_engine` no longer locates a line's
  first `var`/comparison text, and the LSP edit path shares the proven range.
  Coverage in `fix_engine_test`, `linter_test` and `services_smoke` includes
  both flag values, strings/comments/escapes/interpolation/Unicode lookalikes,
  nested calls, fields/side effects, CRLF, no final newline, suppression,
  multiple operands and idempotence.
- **Stage 1B — canonical formatter and bounded failure.**  Canonical output
  retains singleton expression-list commas `(7,)`, preserves heredoc literal
  content, keeps standalone terminators and places closing punctuation on a
  legal following line; nested calls/heredoc and CRLF are covered.  Lexer
  heredoc failure now returns `line_end` progress instead of `start` (removing
  the repeated-allocation loop).  `format_canonical` rejects lex diagnostics
  and validates regenerated lex/parse before returning or writing, leaving
  original bytes intact on malformed input.  Tidy/safe remain stable on
  protected strings/long calls at the default width.  The documented
  `--preserve` continuation-newline exception is retained intentionally (not
  byte parity) and pinned by the existing test and manual §12.5.
- **Stage 2 — config, CLI status and shared writer.**  `.mt-lint.yml`
  discovery now lexically normalizes the target to an absolute path, so
  `sample.mt`, `./sample.mt`, absolute paths, parent-relative paths and
  directory batches agree on nearest nested/ancestor configs across lint,
  fix, repair, format, verify and editor paths.  Explicit `--select`/`--ignore`
  (including equals forms) are validated against known rule codes before any
  write; empty/whitespace/comma-only/unknown/mixed lists fail with stderr and
  no file changes.  Lint reports actual write failures/refusals with nonzero
  status and exact changed/refused/failed batch paths while preserving
  permissions/bytes.  Both lint fix and repair use
  `fix_engine.rewrite_file_safely[_hooked]`: sibling temp file, mode copy,
  lstat regular-file policy, link-count/read-only checks, metadata/byte
  revalidation immediately before atomic rename, post-rename disk hash, and
  no restore over another writer's edit.  `Metadata.link_count` is exposed
  through `std/c/fs_support.h`, `std/c/fs.mt` and `std/fs.mt` (0 = platform
  could not establish it, declined).  The materialized CLI golden fixture root
  carries a default `.mt-lint.yml` so normalized ancestor lookup cannot
  inherit this repository's enclosing lint selection; `golden_cli` remains
  300/300 with no oracle rows edited.
- **Stage 3 — repair evidence, plans, diff and policy.**  Replacement of the
  whole-source `.as_span()` substring check and name-only borrow scan with
  analyzer binding IDs (`declaration_sites`/`identifier_sites`), AST walk
  respecting shadowing and local alias closure.  Comments, strings,
  same-suffix names and unrelated bindings no longer suppress or allow edits;
  grouped/spaced `.as_span()`, mutable `span[T]`/implicit borrows, editable
  receivers, alias views and FFI cases are covered.  The token fix is anchored
  to the selected declaration and actual `var` token.  `plan_id` now binds a
  semantic eligibility key in addition to schema/rule/path/target/original
  SHA/range/expected/replacement/scope/ignore; apply re-resolves facts and
  refuses config ignore/dependency type/mutability changes while unrelated
  workspace edits with equivalent facts keep the plan valid.  Duplicate
  `--select`/`--apply` options and contradictory combinations fail as syntax
  errors before touching files; a valid `--select N` with zero candidates is
  `repair/invalid-selection` (exit 1), while no-selector no candidates stays
  `no-changes` (exit 0).  Bounded diff drops distant context first, recomputes
  hunk headers, remains within 4096 bytes and emits clearly marked non-applicable
  UTF-8-safe fragments with original byte coordinates when a changed line
  itself is too long; range/expected/replacement stay exact.  Validation
  error counts read per-module program diagnostics (`sema/error`) so
  pre-existing semantic errors are counted and preserved.
- **Review probes (before → after, final `build/stage2/mtc`):** lint probe
  passes all 15 correctness/CLI expectations (only informational preserve
  parity stays false by documented decision): bool run 0→0 (was 0→7), heredoc
  second pass rc -6→0, singleton canonical result 1→7 and stable, read-only
  write failure rc 0→1, unknown rule rc0 clean→rc1 diagnostic, empty selector
  rc0 edit→rc1 unchanged, ancestor lint relative changed true→false and format
  absolute/relative outputs now equal, tidy/canonical singleton stable.  Repair
  probe: 28 observations; preview/repeat deterministic (final fixture plan
  `1c07a1ab…`), range 65..68, apply changes only `var`→`let` and reports disk
  SHA, no-op rc0, stale replay rc1, select-on-empty rc1 invalid-selection,
  duplicate `bad`+valid `--apply` rc1 unchanged (was rc0 apply), readonly/
  symlink/hardlink previews `repair/target-error` rc1 and apply refused
  unchanged (were offered/applied/separated), comment and same-suffix
  `.as_span()` comments now propose (were falsely suppressed), real mutation
  stays no-changes, long context diff is 113 bytes with `@@ -3,2 +3,2 @@`
  retaining both changed lines (was 1,096-byte diff omitting them).  All three
  `.as_span()` spellings (`arr`, `arr `, `(arr)`) return `no-changes` and
  execute 9 before/after.  Workflow acceptance: two identical read-only
  previews, original SHA `282681fe…`, range 65..68, file mode 0640, apply SHA
  `26191aa0…` matching disk bytes, second preview `no-changes` rc0, old-plan
  replay refused rc1, then `verify --changed --since HEAD` and `verify --full`
  each report 1 discovered/selected/reported/executed/passed test; preview
  `tests_run:false` throughout.
- **Corpus evidence.**  Fixed width 120: `scan.py` 526/526 outputs match the
  stored lint oracle with rc0; `corpus.py` 713 inputs each in tidy, canonical
  and preserve — all 713 rc0/stable in every mode (canonical 711/713 on
  baseline → 713/713), safe equals tidy on 713/713, parse loss 0, all 601
  matching-digest rows match stored goldens in every mode; preserve exact 705
  (same documented exception set).  A separate hierarchical-config run with
  temp tree configs 96 (root), 72 (`examples`), 84 (`test`), 64 (`conformance`)
  and no explicit width: all 713 rc0; canonical/preserve 713/713 stable, safe
  equality 713/713, parse loss 0, 418 tidy outputs differ from fixed 120
  (config is active).  Tidy is 712/713 idempotent there: one pre-existing
  arbitrary-width wrap oscillation at `examples/box3d/capsule_stack.mt` width
  72 (`line 28` becomes 73 chars after comma normalization and is rewrapped
  only on the next invocation); the same two-pass behavior reproduces with the
  unchanged bootstrap seed, so it is recorded as an existing non-default-width
  tidy limitation rather than widening this correction into a wrap redesign.
- **Frozen-tree gates (2026-12-23, final branch tree):** `tools/gates.sh --areas
  services,oracles,lsp,conformance,docs_cli,tools,linter,cli,formatter,parser,std,codegen,refactor_tools
  --only dev_build,dev_tests,refactor_guard,tools_check,guard_tests,bootstrap,strict_c,test_mt,golden_cli,golden_diag,golden_lint,golden_format,format_lint,services_smoke,docs_smoke,lsp_conformance,valgrind_lsp,soak,conformance --run`
  returned rc0 for all hard gates: `dev_build`; `dev_tests` 32 files/0 failed
  (new stabilization tests included); `refactor_guard --strict --ratchet`;
  `tools_check`; `guard_tests` 15/0; `bootstrap --fast` fixed point
  (`stage2.c == stage3.c`); `strict_c` `-Werror`; `test_mt` 250/0; `golden_cli`
  300/300 differ=0; `format_lint` 1043 tracked `.mt` clean; `services_smoke`
  OK; `golden_diag` 415 files (111 changed-input skipped, 29 unrecorded)
  differ=0; `golden_lint` 524 files (206 skipped, 73 unrecorded) differ=0;
  `golden_format` 3 modes × 732 files (228 skipped, 170 unrecorded) differ=0;
  `lsp_conformance` 40/40; `conformance` 87/87; `soak` 200 cycles 13.2 s,
  peak/final 75,240 KiB, slope 253.1 KiB/cycle; `docs_smoke` self=ok.  Meter
  `valgrind_lsp` remains **rc1 known pre-existing failure** (not passed): 0
  memory errors, 512,472 bytes definitely lost against the unchanged 16 KiB
  budget; LSP code untouched and threshold not relaxed.  No stored
  diagnostics/lint/format/CLI oracle row was changed (`golden_cli` fixture data
  only gained the isolating root config).
- **Structural baseline:** total code `202752 → 204262` (+1510, including new
  `query/repair_diff.mt` 356 and `query/repair_evidence.mt` 487 code lines;
  `query/repair.mt` 1265→1225); files ≥2000 lines remains 21, functions ≥200
  remains 74, duplicated lines `11474 → 11498` (+24, window 12), aliases
  246→248, test projects 32 / test_mt 262 unchanged.  Baseline refreshed for
  reviewed changes; no guard threshold or limit was changed.
- **Combined `main` check:** detached disposable worktree at `main`
  `9f8aeba5` merged `feat/ai-first-repair-m4.1` with **0 conflicts** (no merge
  commit created); `main`'s translated `docs/index.html` remained byte-identical
  (SHA-256 `4b7e50f2…`).  The same selected gate list ran green on the merged
  tree (32/0 native, 250/0 test/mt, 300/300 CLI, 40/40 LSP conformance, 87/87
  conformance, oracle differs 0, smoke/soak OK, fixed point, strict C).
  `valgrind_lsp` again stayed the sole meter failure (0 errors, 512,568 bytes
  definitely lost, 16 KiB unchanged).  Ignored `third_party/` sources were
  linked from the checkout for the merged worktree run.
- **Readiness/limits:** source-corruption and unintended-write correctness
  corrections pass their probes, native/CLI tests and gates; automatic repair
  remains deliberately single-file, single-`prefer-let`, `tests_run:false`;
  the safe writer declines read-only/hardlink/symlink targets and reports
  post-rename concurrent change without restoring over it.  Known exceptions
  are the pre-existing LSP leak-budget meter, the pre-existing non-default
  tidy wrap oscillation recorded above, and conservative unresolved dynamic
  call coverage.  M4.2 read-only project/relationship discovery can proceed on
  a separate stacked branch; merge/push/release remain maintainer actions.


### Session 382 — M4.2 read-only project and relationship discovery

**Branch/state:** `feat/ai-first-query-m4.2`, stacked on the reviewed M4.1
stabilization tip `f74e9b48` (itself on `feat/ai-first-repair-m4.1`; M4.1
corrections `6eed445e`, `01b87f0d`).  No merge, push, release, version/seed
change or upstream Boba change was made; `main`'s translated `docs/index.html`
and the untracked review archive were not committed.  Feature commits:
`6bc060e` (new `query/discovery.mt`, CLI grammar/dispatch and help/usage,
recorded CLI help/completion oracle, reviewed refactor baseline),
`bc075f0` (native discovery tests and services smoke), plus this
contracts/evidence record.

- **Read-only query grammar and contracts.**  Extended the existing query
  service with `mtc query project [PATH_OR_PACKAGE]` and
  `mtc query callers|callees|implementations NAME [PATH_OR_PACKAGE]` using the
  shared target resolution, snapshot/freshness, disambiguation and
  `--platform`/`--locked`/`--frozen`/`-I` rules.  `--max-bytes N` applies only
  to the four discovery subcommands (minimum 1536, default 32768) and bounds
  the exact UTF-8 response including escaping and the trailing LF; one list
  limit K is shared by every list in a response, with honest per-category
  `budget.omitted` counts and a `next` hint when truncated.  Successful
  responses with gaps or truncation keep `ok:true` and exit 0 with
  `complete:false`; symbol/target resolution failures, unsupported
  implementations and budget refusals exit 1 with structured JSON diagnostics
  (or human stderr diagnostics).  JSON `query` echoes the requested NAME for
  symbol-based queries and `"project"` for project discovery.  All emitted
  paths are relative to the resolved target root (dependency paths may use
  `../`), list order is deterministic, and commands never execute project
  code, fetch dependencies or write files/indices.  Help summary/usage/help
  output and bash/zsh/fish completions were updated; `golden_cli` re-recorded
  only the 33 help/usage/completion rows whose query summary/usage text
  changed (300/300 differ=0; existing query symbol/references fixtures
  unchanged).
- **Project discovery (`query project`).**  Reads snapshot and project
  metadata without materializing the full edge graph, reporting package kind,
  entry/root module, platform/target, source roots, lockfile presence, active
  modules (`kind` source/expect-error and `has_tests`), loaded non-project
  dependency module identities/relative paths, declared build scope/inputs
  completeness and test discovery (active project modules with `@[test]`
  declarations plus expect-error fixtures; expect-error fixtures report
  `has_tests:false` while remaining listed in `tests.files`).  Package-less
  single-file targets keep the existing target rules (use `-I` when needed)
  and report `query/file-target`; unresolved required build inputs report
  `query/build-inputs-incomplete`.  Nested packages resolve from their own
  nearest `package.toml` with paths relative to that package root.
- **Direct callers and callees.**  `callers`/`callees` filter resolved
  `call`/`method_call` fact edges per call site, preserving multiple sites,
  imports/aliases, methods, generic specializations, recursion and genuine
  unresolved/possible calls (`callee:null` where unresolved).  Each edge
  carries caller/callee qualified identities, kind, certainty, reason, module
  and relative origin path/range.  Gaps are explicit:
  `query/not-callable-symbol`, `query/indirect-callers-possible`,
  `query/no-body`, `query/unresolved-callees`, `query/possible-callees`.
  Counts describe the full matched set, independent of the returned prefix.
- **Implementations.**  `implementations` supports `interface` and
  `interface_method` targets and maps proven `implementation` type-reference
  edges plus the concrete method owned by the implementing type; unsupported
  kinds are an explicit `query/implementations-unsupported` JSON/human failure
  (exit 1), distinct from a supported interface with no implementors and no
  dynamic uses (ok/complete empty success, exit 0).  `unknown_dispatch` lists
  every `dyn[Interface]` type-reference site without inferring runtime
  receiver types; gaps include `query/dynamic-dispatch-unknown`,
  `query/external-interface-boundary`, `query/interface-declaration-missing`
  and `query/unresolved-implementation`.
- **Tests and docs.**  `projects/mtc/test/query_services_test.mt` adds two
  native tests (26/26 passing): full/bounded/human project metadata,
  active-module and test/expect-error scope, root-relative paths, callers and
  callees (aliases, methods, generic specialization, recursion, unresolved
  callable/dynamic calls, empty results, gaps), proven implementations,
  no-results versus dynamic coverage, unsupported-kind refusal and UTF-8
  bounded output.  `tools/mtc_tools/cmd_services_smoke.mt` adds end-to-end
  fixture checks for nested/package-less targets, standalone file-target gap
  with `-I`, expect-error `has_tests`, UTF-8 valid JSON, same-output relocation
  and deterministic repeats, direct/indirect caller coverage, method/generic/
  recursive/unresolved callee edges, proven/unknown implementation mappings,
  no-results versus refusal, minimum-budget/truncation in JSON/human,
  ambiguous/missing targets, unknown-subcommand and legacy `--max-bytes`
  syntax rejection, and same-snapshot cross-checks against `query references`,
  `context` and `impact`.  `docs/compiler-services.md` and `docs/testing.md`
  document the syntax, versioned human/JSON contracts, examples, budget/exit
  rules, gaps, boundaries, troubleshooting and test coverage.
- **Boba dogfood (disposable fixture `a7fbee9`, upstream untouched).**
  `query project examples/lantern --format json`: complete, 2902 B, 5 active
  modules, 10 `boba.runtime.*` dependencies with
  `../../packages/runtime/...` paths, 1 test file; `query project
  packages/runtime --format json`: complete, 3771 B, 22 active modules, 8 test
  files.  `query callers lantern.rules.legal_action_ids examples/lantern`:
  complete, 4 proven call sites; `query callees` on the same symbol: complete,
  5 proven edges including local `lantern.rules.plan_action`.
  `query callees lantern.generated_adapter.register_adapter examples/lantern`:
  complete, 4 proven edges including cross-package
  `boba.runtime.schema.SchemaRegistry.find_component`.
  `query callers boba.runtime.schema.SchemaRegistry.find_component
  examples/lantern`: 18 proven call sites spanning `boba.runtime.scene/schema/
  world` and `lantern.generated_adapter`, `complete:false` with
  `query/indirect-callers-possible`.  `query callees
  boba.runtime.world.World.invoke_node_hooks examples/lantern`: 17 matched
  (11 proven, 6 unresolved), `complete:false` with `query/unresolved-callees`;
  all six genuine `callable-field` gaps at
  `../../packages/runtime/src/boba/runtime/world.mt` lines 983, 985, 987, 989,
  991 and 993 are preserved with no forced selectivity.  The Boba fixture has
  no interface declarations, so `query implementations
  boba.runtime.world.World examples/lantern` reports the explicit
  `query/implementations-unsupported` refusal (rc1, 803 B); proven/dynamic
  implementation success and refusal envelopes are covered by native tests,
  smoke and manual fixture samples.
- **Release runtime comparison.**  Same release flags (`seed build projects/mtc
  -I . --profile release --no-cache -o tmp/mtc-m42-release`, binary 10,061,448
  B), fresh processes on Boba fixture, three runs per command; output bytes and
  SHA-256 identical across runs (table shows median wall / max VmHWM / stdout
  bytes):

  | Command (Boba fixture root) | rc | wall s | HWM KiB | stdout B | Result |
  |---|---:|---:|---:|---:|---|
  | `query project examples/lantern --format json` | 0 | 0.120 | 43,568 | 2,902 | complete |
  | `query project packages/runtime --format json` | 0 | 0.180 | 59,588 | 3,771 | complete |
  | `query project packages/runtime --max-bytes 2048 --format json` | 0 | 0.180 | 59,652 | 1,959 | bounded, complete:false |
  | `query callers lantern.rules.legal_action_ids examples/lantern --format json` | 0 | 0.160 | 48,576 | 2,670 | complete, 4 proven |
  | `query callees lantern.rules.legal_action_ids examples/lantern --format json` | 0 | 0.160 | 48,600 | 2,865 | complete, 5 proven |
  | `query callees lantern.generated_adapter.register_adapter examples/lantern --format json` | 0 | 0.160 | 48,692 | 2,816 | complete, 4 proven |
  | `query callers boba.runtime.schema.SchemaRegistry.find_component examples/lantern --format json` | 0 | 0.160 | 48,556 | 8,495 | complete:false, indirect gap |
  | `query callees boba.runtime.world.World.invoke_node_hooks examples/lantern --format json` | 0 | 0.150 | 48,632 | 7,500 | complete:false, 11 proven + 6 unresolved |
  | `query callees boba.runtime.world.World.invoke_node_hooks examples/lantern --max-bytes 2048 --format json` | 0 | 0.160 | 48,632 | 1,958 | bounded, 1 returned/16 omitted |
  | `query implementations boba.runtime.world.World examples/lantern --format json` | 1 | 0.150 | 48,668 | 803 | unsupported refusal |
  | `query symbol lantern.rules.rules_version examples/lantern --format json` | 0 | 0.120 | 45,308 | 1,346 | existing service |
  | `query symbol lantern.rules.legal_action_ids examples/lantern --format json` | 0 | 0.120 | 45,276 | 1,463 | existing service |
  | `query references lantern.rules.legal_action_ids examples/lantern --format json` | 0 | 0.160 | 48,460 | 2,531 | existing service |
  | `query references boba.runtime.schema.SchemaRegistry.find_component examples/lantern --format json` | 0 | 0.160 | 48,616 | 8,117 | existing service, complete:false |
  | `context lantern.rules.legal_action_ids examples/lantern --depth 2 --max-bytes 8192 --format json` | 0 | 0.230 | 49,132 | 5,210 | existing service, complete:false |
  | `context boba.runtime.schema.SchemaRegistry.find_component examples/lantern --max-bytes 8192 --format json` | 0 | 0.290 | 50,676 | 5,911 | existing service, complete:false |
  | `impact --since HEAD examples/lantern --format json` | 0 | 0.350 | 85,512 | 1,405 | existing service |
  | `impact lantern.rules.legal_action_ids examples/lantern --format json` | 0 | 0.170 | 48,788 | 3,286 | existing service, complete:false |

  New discovery commands stay in the same release footprint as symbol/
  references/context (roughly 0.12–0.18 s wall and 43–60 MiB VmHWM; the
  bounded commands report omissions rather than exceeding their budgets).
- **Golden and structural baseline.**  `golden_cli` 300/300 differ=0 after
  reviewed re-record of 33 help/no-args/help-json/usage/completion rows
  (query summary/usage text only).  Reviewed `tools/refactor_baseline.json`:
  total code `204262 → 205990` (+1728; new
  `projects/mtc/src/mtc/query/discovery.mt` 1504 code lines),
  duplicated lines `11498 → 11569` (+71, window 12, windows 1750→1759),
  functions ≥200 lines remains 74, files ≥2000 code lines remains 21,
  aliases add `query.discovery` (248→249); no guard threshold or limit changed.
- **Frozen-tree gates (2026-12-23, final branch tree):** `tools/gates.sh
  --areas services,oracles,lsp,conformance,docs_cli,tools,linter,cli,formatter,parser,std,codegen,refactor_tools
  --only dev_build,dev_tests,refactor_guard,tools_check,guard_tests,bootstrap,strict_c,test_mt,golden_cli,golden_diag,golden_lint,golden_format,format_lint,services_smoke,docs_smoke,lsp_conformance,valgrind_lsp,soak,conformance --run`
  returned rc0 for all hard gates: `dev_build`; `dev_tests` 32 files/0 failed (new discovery tests included); `refactor_guard --strict --ratchet`; `tools_check`; `guard_tests` 15/0; `bootstrap --fast` fixed point (`stage2.c == stage3.c`); `strict_c` `-Werror`; `test_mt` 250/0; `golden_cli` 300/300 differ=0; `format_lint` clean; `services_smoke` OK; `golden_diag` 415 files (111 changed-input skipped, 29 unrecorded) differ=0; `golden_lint` 524 files (206 skipped, 74 unrecorded) differ=0; `golden_format` 3 modes × 732 files (228 skipped, 171 unrecorded) differ=0; `lsp_conformance` 40/40; `conformance` 87/87; `soak` 200 cycles 14.0 s, final/peak 74,780 KiB, slope 251.3 KiB/cycle; `docs_smoke` self=ok.  Meter `valgrind_lsp` remains **rc1 known pre-existing failure** (not passed): 0 memory errors, 509,448 bytes definitely lost (11,085 blocks) against the unchanged 16 KiB budget; LSP code untouched and threshold not relaxed.
- **Combined `main` check:** - **Combined `main` check:** detached disposable worktree at `main` `9f8aeba5`
  merged `feat/ai-first-query-m4.2` (`bc075f0`) with **0 conflicts** (no merge
  commit created; pending `docs/compiler-services.md` and `docs/testing.md`
  updates copied into the merged tree); `main`'s translated `docs/index.html`
  remained byte-identical (SHA-256 `4b7e50f2…`).  The same selected gate list
  ran green on the merged tree (32/0 native, 250/0 test/mt, 300/300 CLI, 40/40
  LSP conformance, 87/87 conformance, oracle differs 0, smoke/soak OK, fixed
  point, strict C); `soak` 200 cycles 13.4 s, final/peak 74,044 KiB, slope
  247.1 KiB/cycle.  `valgrind_lsp` again stayed the sole meter failure (0
  errors, 512,520 bytes definitely lost in 11,086 blocks, 16 KiB unchanged).
  Ignored `third_party/` sources were linked from the checkout for the merged
  worktree run.
- **Known limits/out of scope:** M4.2 remains read-only snapshot projection
  (no persistent index/cache, semantic rename, multi-file writes, runtime
  flow narrowing or new repair rules); dynamic/indirect calls and interface
  dispatch are reported as unresolved/unknown rather than guessed; project
  dependencies are loaded non-project modules rather than a resolved manifest
  version graph; package-less single-file project discovery is a single active
  module target, not a recursive subtree.  Known pre-existing exceptions remain
  the `valgrind_lsp` 16 KiB leak-budget meter (0 memory errors; threshold
  unchanged) and the documented non-default-width tidy wrap oscillation at
  width 72 (`examples/box3d/capsule_stack.mt`).  M4.2 is ready for maintainer
  review; merge/push/release remain maintainer actions (recommended merge
  order: M3 `feat/ai-first-compiler-services` → M4.1 stabilization
  `feat/ai-first-repair-m4.1` → M4.2 `feat/ai-first-query-m4.2`).


### Session 383 — M4.2 review follow-up (retry guidance, safe format writes, width 72)

**Branch/state:** `feat/ai-first-query-m4.2`, stacked on `5204bd86` (M4.2
discovery) / `f74e9b48` (M4.1 stabilization) / `c4ae6def` (M3).  No merge,
push, release, version/seed change, rename or upstream Boba change was made;
`main`'s translated `docs/index.html` and the untracked review archive were not
committed.  Follow-up commits: `4bb0194c` (shared safe writer and safe
formatter writes), `04d61d4a` (structured discovery retry metadata and bounded
target errors), `21a1438b` (trailing-comma-aware width-72 wrap fixed point),
`5127f0dc` (services smoke coverage), `e2074e40` (discovery/formatter docs),
`101255bf` (reviewed refactor baseline), plus this session record commit.

- **Discovery retry guidance and bounded failures.**  `budget.retry` now carries
  `{action:"replace", option:"--max-bytes", value:DOUBLED, argv:[...]}` plus the
  informational POSIX-quoted `next` when the complete original query argument
  vector can be represented safely.  `argv` preserves the subcommand, operand,
  target (positional, `--path` or package path), `--format`, `--select`, `-I`
  paths, platform, lock flags, positional `--` separator and option order, with
  only the budget replaced or inserted before `--`; clients replay it with the
  same executable from the original working directory without shell evaluation.
  Absolute paths, controls and invalid UTF-8 suppress `next`/`argv` and emit
  `retry.instruction` plus matching human guidance telling callers to reuse the
  original argument vector and replace `--max-bytes`; absolute host paths are
  never emitted.  Success responses remain within the exact byte cap including
  LF with the longer hints (binary search over list limits).  For discovery
  resolution failures whose full candidate list would exceed `--max-bytes`,
  JSON failures (`query/ambiguous-target`, `query/invalid-selection`,
  `query/target-not-found`) now stay bounded with `counts`
  (`matched`/`returned`/`omitted`), `budget.omitted.candidates`, retry metadata
  and an actionable diagnostic while preserving `ok:false`, `complete:false`,
  the diagnostic code and exit 1; if the full envelope fits it is unchanged and
  the legacy unbounded envelope remains the fallback when even the
  zero-candidate bounded envelope cannot fit.  Human failures shorten overlong
  diagnostics only.  Also fixed `output_sanitize` UTF-8 boundary advancement so
  missing-lock diagnostics under Unicode/emoji package paths remain valid JSON
  (for example `package lock not found: package.lock`, rc1).  `query_services_test`
  adds retry/bounded tests and `services_smoke` replays safe arguments across
  project/callers/callees/implementations (lock flags, platform, counts,
  Unicode/space package names, monorepo root, `--path`, nested `..`, package-less
  `-I`, `--` separator, `--select` ambiguity resolution, unsafe absolute tokens,
  dynamic-call gap preservation and human retry output).
- **Probe evidence (before → after).**  Adapted `discovery.py` to validate and
  replay only structured `retry.argv` (never executing command text), asserting
  exact cap, no host paths, query/symbol identity, full counts, increasing
  coverage and final completeness.  Baseline: 1,536-byte project/callers/callees
  hints were `mtc query project --max-bytes 3072` etc., dropping `game` and
  `--format json` and failing on replay with `query/target-error`; ambiguous
  `callers other` was a 3,674-byte error.  After: 22/22 probe rows pass, all
  bounded successes/errors fit 1,536 bytes (project 1,526 B, callers 1,415 B,
  callees 1,394 B, implementations 1,393 B, ambiguous error 1,484 B with counts
  12 matched / 2 returned / 10 omitted), retries converge to full counts and
  complete results for project/callers/callees while implementations retains
  `query/dynamic-dispatch-unknown`; replay assertions kept full counts
  unchanged (for example callers 26, callees 24, implementations 1/1/1) and
  preserved semantic gaps; rerun output tree hash unchanged.
- **Shared safe writer for formatter writes.**  Extracted
  `projects/mtc/src/mtc/safe_write.mt` (safe-write policy and staged atomic
  replacement with mode copy, pre/post-rename metadata+byte revalidation,
  synchronized hook, cleanup; no lint rules) and switched `lint --fix`,
  `repair --apply` and `format --write` single/batch paths to it; added
  `safe_write` rank in the refactor guard.  Regular formatter output/mode/no-op
  behavior is unchanged (`formatted PATH`, `already formatted PATH`), `--check`
  stays read-only even on read-only files, and refusals print
  `error: cannot write PATH: REASON` with nonzero status.  Deliberate
  compatibility trade-off (documented in manual §12.5): symlinks/special files,
  multiply linked files and targets with no write bits are refused before
  modification instead of following links/overwriting; mixed batches continue,
  report per-file refusals, print `formatted N of M file(s)` counting changed
  files and exit 1 when any failed.  `safe_write_test` covers policy refusals,
  mode/cleanup, hook content/metadata revalidation and parent-directory write
  failure; smoke covers single/batch mixed failures, read-only check allowance,
  read-only parent failure without temp leftovers and peer/topology preservation.
  Probe `file-policy.py`: baseline symlink/hardlink rc0 changed both target and
  peer; after both rc1 unchanged target/peer with actionable messages, ordinary
  file still `formatted score.mt` rc0.
- **Width-72 tidy fixed point.**  `tidy.mt` collects trailing commas scheduled
  for insertion and counts their characters when deciding whether a line still
  exceeds the configured width, so the next pass cannot re-wrap the just-wrapped
  line.  It is convention-driven, not width-hardcoded and has no repeat loop.
  `tidy_formatter_test` adds a `capsule_stack.mt`-derived width 70–74 and
  default-width `F(F(x)) == F(x)` regression preserving comments, semantics and
  parse validity; `--preserve` continuation exception remains separate and
  unchanged.  Probe `width.py` on `examples/box3d/capsule_stack.mt`: baseline
  width 72 produced `[1873, 1895, 1895, 1895]` (`same:[false,true,true]`), after
  `[1895, 1895, 1895, 1895]`; all 15 probe widths 60–120 (including 71/72/73)
  are stable, and CLI/config widths 70–74 match.
- **Kit probes and corpus.**  `workflow.py` 7 rows, `span-runtime.py` 3 rows,
  `repair-probe.py` 28 rows and `lint-probe.py` (526 sampled lint rows) are
  byte-identical to baseline; `corpus.py` from a disposable parent containing
  checkout `mt` produced 2,139 rows (713 paths × tidy/canonical/preserve), all
  rc0/stable, 1,803 golden matches / 336 historical mismatches (matching
  `corpus.csv` shared columns with 0 mismatches); `scan.py` matched 526/526
  lint fixtures (`corpus.csv`'s 2,665 rows include those 526 lint rows;
  `corpus.py` covers the three formatter modes).  No timeouts or crashes.
- **Refactor baseline review.**  Refreshed `tools/refactor_baseline.json`:
  total code `205990 → 206423` (+433; new `safe_write.mt` 177, `discovery.mt`
  +240, `query_cli.mt` +123, `tidy.mt` +35, `format_cli.mt` +14, `output.mt` +8,
  `project.mt` +10, small wiring, `fix_engine.mt` −176), duplicated lines
  `11569 → 11471` (−98, windows 1759→1743), aliases add `safe_write`
  (`safe_write_mod`, 249→250), dead-export baseline only remaps
  `fix_engine.is_fixable` line 64→61, project test files 32→33; functions ≥200
  and files ≥2000 unchanged (74/21), no guard limit/threshold changed.
- **Gates (frozen tree, 2026-12-23):**
  `tools/gates.sh --areas services,oracles,lsp,conformance,docs_cli,tools,linter,cli,formatter,parser,std,codegen,refactor_tools,compiler_core --only dev_build,dev_tests,refactor_guard,tools_check,guard_tests,bootstrap,strict_c,test_mt,golden_cli,golden_diag,golden_lint,golden_format,format_lint,services_smoke,docs_smoke,lsp_conformance,valgrind_lsp,soak,conformance --run`
  returned rc0 for all hard gates: `dev_build`; `dev_tests` 33 files/0 failed;
  `refactor_guard --strict --ratchet`; `tools_check`; `guard_tests` 15/0;
  `bootstrap --fast` fixed point (`stage2.c == stage3.c`); `strict_c` `-Werror`;
  `test_mt` 250/0; `golden_cli` 300/300 differ=0; `format_lint` 1,046 files
  format and lint clean; `services_smoke` OK; `golden_diag` 415 files
  (111 changed-input skipped, 29 unrecorded) differ=0; `golden_lint` 524 files
  (206 skipped, 75 unrecorded) differ=0; `golden_format` 3 modes × 732 files
  (228 skipped, 173 unrecorded) differ=0; `lsp_conformance` 40/40;
  `conformance` 87/87; `soak` 200 cycles 13.8 s, final/peak 75,680 KiB, slope
  255.0 KiB/cycle (slope_ls 218.7 KiB/cycle); `docs_smoke` self=ok.  Meter
  `valgrind_lsp` remains **rc1 known pre-existing failure** (not passed):
  0 memory errors, 512,544 bytes definitely lost against the unchanged 16 KiB
  budget; LSP code untouched and threshold not relaxed.
- **Combined `main` check:** detached disposable worktree at `main`
  `9f8aeba5` merged `feat/ai-first-query-m4.2` (`101255bf`, carrying the
  M3 → M4.1 → M4.2 stack) with **0 conflicts**; no merge commit created.
  Ignored `third_party/` was linked from the checkout and `docs/index.html`
  remained byte-identical (SHA-256 `4b7e50f2…`).  The same selected gate list
  ran green on the merged tree (33/0 native, 250/0 `test/mt`, 300/300 CLI,
  40/40 LSP conformance, 87/87 conformance, golden differs 0, format_lint
  clean, smoke/soak OK, fixed point, strict C); `soak` 200 cycles 13.9 s,
  final/peak 75,840 KiB, slope 256.7 KiB/cycle.  `valgrind_lsp` again stayed
  the sole meter failure (rc1, 0 memory errors, 512,472 bytes definitely lost
  against unchanged 16 KiB).
- **Boba bounded retry demo (`BobaEngine` repo root, target
  `examples/lantern`):** from `/home/teefan/Projects/MilkTea/BobaEngine`
  (HEAD `e0da4bc`),
  `mtc query project examples/lantern --format json --max-bytes 2048` returned
  rc0 in 1,945 bytes, `ok:true`, `complete:false`, `truncated:true`, omitted
  `{active_modules:4,dependencies:9,source_roots:1,test_files:0}`, counts
  `{active_modules:5,dependencies:10,source_roots:2,test_files:1,
  expect_error_files:0,build_inputs:14}`, with `next:"mtc query project
  examples/lantern --format json --max-bytes 4096"` and
  `retry:{action:"replace",option:"--max-bytes",value:4096,
  argv:["query","project","examples/lantern","--format","json",
  "--max-bytes","4096"]}`.  Replaying only `[build/stage2/mtc, *retry.argv]`
  from the same repo root (no shell) returned rc0 in 2,914 bytes,
  `complete:true`, `truncated:false`, `retry:null`, identical counts and all
  omission counts zero (5 active modules, 10 dependencies, test file
  `tests/rules_test.mt`).  Git status remained unchanged (only the pre-existing
  untracked `boba-engine.md`); target and host paths were not emitted.
- **Failures/skips:** `valgrind_lsp` remains the known pre-existing failing
  meter (rc1, 0 memory errors, 512,544 bytes definitely lost against the
  unchanged 16 KiB budget; LSP sources untouched, threshold not relaxed).  No
  hard gate was skipped or loosened; the optional Python kit scripts are
  review tools, not build dependencies.  M3, M4.1 and M4.2 remain independent
  commits; recommended integration order remains M3
  `feat/ai-first-compiler-services` → M4.1 stabilization
  `feat/ai-first-repair-m4.1` → M4.2 `feat/ai-first-query-m4.2`.  Out of scope
  and untouched: LSP leak, persistent services, semantic rename, release/push.

### Session 384 — Release 0.46.0

- **Merge/integration:** merged `feat/ai-first-query-m4.2` (the linear M3 →
  M4.1 → M4.2 stack through `ae2d9e7b`) into `main` (`9f8aeba5`) with
  `--no-ff` merge commit `be3bcc04` and zero conflicts; preserved
  `docs/index.html` byte-identically (SHA-256
  `4b7e50f2de014f73a334946882d5f037fd9b088aed7f39bf7e9d86d541190e28`).
- **Version/release:** bumped `cli_help.VERSION` and the general help banner
  plus active README/language-manual/LSP-plan/compiler-inspect/
  compiler-services/docker version references and
  `test/inspect/example.inspect.json` to 0.46.0; re-recorded the 28
  version-bearing golden CLI rows (300/300 review: only version strings
  changed).  Added the 0.46.0 release section to the ledger and
  `docs/plan-status.md`, and refreshed `HANDOFF.md`.  `tools/release.sh
  --version 0.46.0 --refresh-seed --install` built the release compiler,
  produced archive `dist/mtc-0.46.0-linux-x86_64.tar.gz` (14,226,849 bytes,
  sha256 `964591f6ee2e830b69b69c2e2835b6fc7620e6da5520141b0e9cfbfa4fcdaa06`),
  passed release smoke, refreshed `vendor/bootstrap/linux-x86_64/mtc`
  (10,084,264 bytes, sha256
  `8f249ebcf366a229013b0a32caed6bd64e3d8d478a571d682a6b7b90edc91c16`) and
  installed `mtc 0.46.0` locally.  A second `--skip-build` packaging produced
  the same checksum; Ubuntu 24.04 and Arch container release smokes passed.
- **Verification:** selected release gates on the frozen tree passed: dev
  build, dev tests 33/0, strict C, bootstrap fixed point (`stage2.c ==
  stage3.c`), `test/mt` 250/0, golden CLI 300/300, golden diag/lint/format
  differ=0, format_lint 1046 clean, services_smoke OK, docs_smoke OK,
  lsp_conformance 40/40, conformance 87/87, soak 200 cycles 14.7 s peak
  74,540 KiB slope 250.2 KiB/cycle, refactor guard strict/ratchet and guard
  tests 15/0, tools_check OK, strict-types 0, split_build full OK, and
  inspect smoke OK.  Refreshed-seed rerun passed dev build/dev tests/strict
  C/test_mt/golden_cli/services_smoke/docs_smoke.  `valgrind_lsp` remains the
  sole known pre-existing failing meter (rc1, 0 memory errors, 512,544 bytes
  definitely lost against the unchanged 16 KiB budget; LSP code untouched,
  threshold not relaxed).
- **Repository flow:** release commit tagged `v0.46.0`; `main` and the tag
  pushed to `origin`; GitHub release `v0.46.0` published with the archive and
  checksum sidecar; hosted CI triggered by the `main` push.

### Session 385 — LSP valgrind leak: scoped arenas and owned type rendering

- **Root cause:** `ast_formatter`'s `str`-returning helpers dropped their
  `String` handles, documented as intentional ("arena-style since one file is
  formatted per process").  The LSP is one process formatting many files and
  computing many interface digests, and `compute_interface_digest` runs after
  `heap.end_region`, so the module cache's analysis region never owned those
  temporaries.  `interface_source`'s `filter_decls` vectors had no owner
  either.  The stress corpus measured 512,544 bytes definitely lost (11,086
  blocks, 0 memory errors) against the unchanged 16 KiB budget.
- **Fix:** each public formatter entry (`format_source_file`,
  `format_interface_source_file`, `format_source_file_with_trivia`) now runs
  under a scratch `heap.Region`, copies its result into an owning `String`,
  and releases the region.  `interface_source` scopes the filtered interface
  AST the same way, `compute_interface_digest` scopes the interface source,
  metadata and digest input together, and `tidy.resolve_max_line_length`
  releases the loaded lint config instead of dropping it.  `render_type` is
  now an owned entry point (`string.String`) over the recursive
  `render_type_text`, with every LSP/loader caller releasing the result.  The
  LSP diagnostics lint pass runs in a region that is deactivated before the
  warnings become JSON and released afterwards (Warning messages are
  non-owning views by design).
- **Verification:** dev build; `projects/mtc/test` 33 files/0 failed;
  `bootstrap --fast` fixed point (`stage2.c == stage3.c`); strict C
  `-Werror`; `test/mt` 250/0; refactor guard strict/ratchet (reviewed
  baseline refresh: +82 code lines across the touched files);
  `lsp_conformance` 40/40; soak 200 cycles 14.2 s, final/peak RSS
  35,036/40,920 KiB.  `valgrind_lsp` now **passes**: 0 memory errors and
  1,720 bytes definitely lost (150 blocks) against the unchanged 16 KiB
  budget (was 512,544).  The remainder is 1,424 bytes of `debug_info`
  rendering plus small code-action/completion temporaries.
- **Files:** `projects/mtc/src/mtc/pretty_printer/ast_formatter.mt`,
  `projects/mtc/src/mtc/loader/interface.mt`,
  `projects/mtc/src/mtc/formatter/tidy.mt`,
  `projects/mtc/src/mtc/lsp/diagnostics.mt`,
  `projects/mtc/src/mtc/lsp/{completion,navigation,symbols}.mt`,
  `tools/refactor_baseline.json`.  `docs/index.html` untouched.

## Session 386 (B7 callable-rename verifier hardening, feat/m5.1-semantic-rename, in progress)

- **Goal:** continue B7 from `04177d2a` (tip at this update: `c69fe8ea`) on `feat/m5.1-semantic-rename`; close post-validation ordering/coverage/scale gaps without merge/release/seed rotation/M5.2.
- **Changes (actual SHAs):** `169e886c` enforced a read-only post-validation edit-shape/order invariant before overlay construction (rejects decreasing doc index/offsets, overlap/duplicates, bad bounds/metadata, zero length; no resort/repair) and added `FAULT_POST_PERMUTED_EDITS`; `d2186db8` added permanent permutation regressions (function + method, forward and reverse open order) asserting 3 edits / 2 URIs / 1 changes member per URI controls and structured refusal with 1/1 candidate counters, and kept the extra-edit case on an actual extra span; `c84eaa10` reduced callable-rename rescans (collect scope bindings once per doc during planning, cached line-start byte offsets in planning, cached line-start check in callable-root verification, early break past target doc in span mapping); `c69fe8ea` added permanent origin-fault coverage, dirty-buffer UTF-16 (astral+accented call line, didChange v2, compile+run) coverage, a split global-span typedef fixture, and wired callable/string/postval/origin/unicode checks into `tools/rename_b5_run_all.sh`.
- **Verification (this session, evidence):** `python3 tools/rename_b7_postval_fault_check.py ./tmp/mtc-dev` => PASS (permute forward+reverse, role, dup, extra-span; controls=3 edits/2 URIs). `python3 tools/rename_b7_postval_permute_method_check.py ./tmp/mtc-dev` => PASS (method forward+reverse). `python3 tools/rename_b7_origin_fault_check.py ./tmp/mtc-dev` => PASS (3/3, counters 1/1). `python3 tools/rename_b7_unicode_dirty_check.py ./tmp/mtc-dev` => PASS (UTF-16 ranges, didChange v2, compile+run). `python3 tools/split_global_span_check.py ./tmp/mtc-dev` => PASS (single-file+split). `python3 /tmp/opencode/b7kit/scale.py ./tmp/mtc-dev` after perf commit => 100:14.3ms/101 edits, 1000:252.6ms/1001 edits, 5000:5003.9ms/5001 edits (synthetic warmed LSP rename round trip, parsing included; baseline kit logs showed ~14s at 5000). `build/tools/mtc-tools refactor_guard --check` => ok.
- **B7 review follow-up (2026-12-28, SHAs `836a50f6` fix + `b5aaecea` tests, tip at write time):** reproduced reviewer traces (separate-importer => origin-not-visited; shared-importer => original-key-mismatch). Fixed early swap evidence (expected provider = frozen provider doc path; actual provider derived from `d2.provider_module` declaration document) and strengthened early swap tests (precise expected/actual paths, importer-first). Added `RenameVerifyObservation` (integers only) threaded through orig-vs-cand verification; records origin visit/comparison count/refusal reason (ORIGINAL_KEY_MISMATCH only at bound-vs-orig_target mismatch; ORIGIN_NOT_VISITED only at final missing-origin guard). Fixed mapper line/col bounds (checked conversion, logical line end, CRLF-aware) so `a\nb` (1,3) no longer aliases (2,1); added direct mapper suite. Rewrote late provider-swap test for shared importer (both dirs/orders/kinds) with observation+strict LSP result checks (full URI set, start/end UTF-16, exact text/multiplicity, no extras/dupes/documentChanges) and compile/run exit 8. `net.patch` applied as isolated test-only commit `728c01c5` (net_sync_test 8/8 PASS). No-swap mutation (disposable copy) => both early tests fail `rc=10 FAIL swap not applied`. Targeted PASS: provider-swap early (fn+method), mapper direct, late provider-swap (shared+separate, both kinds/dirs/orders). Refactor guard PASS. projects/mtc tests / full aggregate / bootstrap / test/mt / ratchet: see final handoff (some not run in this turn).
- **Not run / open:** full B5/B6/B7 aggregate, editor suite, memory/cache/E2E, bootstrap fixed point, and full gate matrix remain to be reported/confirmed for the final SHA; no structural baseline refresh.

- **B7 review follow-up execution (2026-12-29, this session, branch `feat/m5.1-semantic-rename` worktree `/tmp/opencode/b7-wt`):** Built fresh compiler from seed: `"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache --split --jobs 8 -o /tmp/opencode/mtc-b7` (exit 0, 282 objects). Reproduced kit control negative baseline on tip: `python3 -B /tmp/opencode/mt-review/control_negatives.py` => exit 1, `malformed responses accepted: 14 of 18` (matches review). Applied `controls.patch` (git apply --check/apply OK). Ported strict WorkspaceEdit checker (`tools/rename_b7_control.py`) to all three suites and added permanent negative test `tools/rename_b7_control_negative_check.py` (good input accepted, duplicate-key rejection retained, 0/18 malformed accepted; exit 0). Fixed late suite: exact importer column in `saw_req` check, independently derived expected importer text (no pass-branch), and batched 16 cases into one compiled probe binary (local lifetime, explicit errors). Mapper: corrected adjacent fixture to truly adjacent `BONUSBONUS`/`REWARDREWARD` and corrected two-edits candidate to `X X ef`; ported independent oracle (7 scenarios, 123 positions) into permanent `tools/rename_b7_mapper_check.py`. Mapper arithmetic: subtraction-based positive-delta bound before add in both `map_orig_span_to_cand` and `map_orig_span_to_cand_indexed` (existing validation already enforces span bounds). Verifier: reset `RenameVerifyObservation` at verifier entry (`origin_visited/original_comparisons=0, refusal_reason=VERIFY_REFUSAL_NONE`) so reused observation is fresh; extracted request-cursor check into focused `verify_callable_request_cursor` helper (borrowed inputs, same observation write points) recovering oversized-function regression. Refactor baseline: corrected only the two factual moved hook export locations (`handle_rename_test_hook` 239->251, `handle_rename_test_inject_bad_plan` 256->268`); no blanket exclusion, no threshold refresh.
- **Commands/results (this session):** `python3 -B tools/rename_b7_control_negative_check.py` => PASS, exit 0. `python3 -B tools/rename_b7_provider_swap_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b7_provider_swap_method_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b7_provider_swap_late_check.py /tmp/opencode/mtc-b7` => PASS (shared+separate, both kinds, both directions, both orders, batched), exit 0. `python3 -B /tmp/opencode/mt-review/oracle.py /tmp/opencode/mtc-b7` => `123 independently computed byte positions` + PASS, exit 0. `python3 -B tools/rename_b7_mapper_check.py /tmp/opencode/mtc-b7` => `123 independently computed byte positions` + PASS, exit 0. `python3 -B tools/rename_b7_postval_fault_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b7_postval_permute_method_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `tools/mtc-tools refactor_guard --check` => `ok`, exit 0. `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (3) exit 1: `duplicated lines 11777 > baseline 11650`, `files >= 2000 code lines 22 > baseline 21`, `total code lines 213920 > baseline 213132 + 0` (inherited numeric debt; previously 7 failures including unused VERIFY_REFUSAL_NONE, 2 moved hook-export baselines, and functions>=200-lines regression — all four recovered).
- **Commands/results (final):** `python3 -B tools/rename_b7_control_negative_check.py` => PASS, exit 0. `python3 -B tools/rename_b7_provider_swap_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b7_provider_swap_method_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b7_provider_swap_late_check.py /tmp/opencode/mtc-b7` => PASS (shared+separate, both kinds, both directions, both orders, batched), exit 0; includes reused-observation case (failed cross request then good request with same `RenameVerifyObservation` => reset to clean). `tools/rename_b7_mapper_check.py` also includes reversed-discovery-then-sorted mapping case and malformed-large-value mapping case (PASS). Post-validation reorder refusal covered by passing `rename_b7_postval_fault_check.py` / `rename_b7_postval_permute_method_check.py`. `python3 -B /tmp/opencode/mt-review/oracle.py /tmp/opencode/mtc-b7` => `123 independently computed byte positions`, PASS, exit 0. `python3 -B tools/rename_b7_mapper_check.py /tmp/opencode/mtc-b7` => `123 independently computed byte positions`, PASS, exit 0. `python3 -B tools/rename_b7_postval_fault_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b7_postval_permute_method_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `tools/mtc-tools refactor_guard --check` => `ok`, exit 0. `tools/mtc-tools refactor_guard --check --strict --ratchet` => FAIL (3), exit 1 (inherited only): `duplicated lines 11777 > baseline 11650`, `files >= 2000 code lines 22 > baseline 21`, `total code lines 213920 > baseline 213132 + 0`; recovered vs prior 7 (unused `VERIFY_REFUSAL_NONE`, 2 moved hook-export baselines, `functions >= 200 lines` regression). `bash tools/rename_b5_run_all.sh /tmp/opencode/mtc-b7` => EXIT:1 (log `/tmp/opencode/logs/b7_aggregate.txt`): pre-existing on base `d520f0d7` (reproduced with base compiler `/tmp/opencode/mtc-base`) `new string use FAIL references,uses,edits,runtime` and `new string decl FAIL references,uses,prepare,edits,runtime`; B6/B7 sections and cache isolation reached/passed per log tail. `tools/bootstrap.sh` => EXIT:0, fixed point, `34 test file(s), 0 failed` (log `/tmp/opencode/logs/bootstrap2.txt`). `build/stage2/mtc test test/mt -I .` => EXIT:0, `250 test file(s), 0 failed` (log `/tmp/opencode/logs/test_mt.txt`). `/tmp/opencode/mtc-b7 test projects/mtc -I . --timeout 120` => EXIT:1, `34 test file(s), 2 failed` (log `/tmp/opencode/logs/mtc_self_tests.txt`); same 2 failures reproduce on base compiler (`/tmp/opencode/mtc-base`): `module_roots_test.mt` (`test_compiler_roots_include_the_running_binary_std`, `test_module_resolution_from_std_root`) and `query_services_test.mt:1795` (`test_native_sibling_include_and_standard_headers`) => pre-existing/environment, not caused by this follow-up.
- **Not run / separate:** editor suite, memory/stress, E2E as separately named gates beyond aggregate/cache-isolation evidence. STB/Box2D clean-checkout reproduction at exact pins not performed in this worktree (untracked `third_party` here shows `stb_image_resize2.h` only under `deprecated/` and box2d headers contain `b2Recording`/`b2Replay`, conflicting with kit README claims); no binding fix committed here (kept separate). No green claim based solely on default guard.

- **Addendum (same session, pushed):** Reused-observation passing evidence added to late suite (failed cross request then good request with same obs => reset to clean) and passed. Mapper suite extended with reversed-discovery-then-sorted and malformed-large-value cases; passed (`123 independently computed byte positions`, PASS). Extra gates: `python3 -B tools/rename_memory_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_b6_memory_stress_check.py /tmp/opencode/mtc-b7` => PASS, exit 0. `python3 -B tools/rename_e2e_check.py /tmp/opencode/b7-wt/build/stage2/mtc` => PASS, exit 0 (`ordinary/label/label_unicode/field/nested/nested_string/depth_limit` all passed); prior run with `/tmp/opencode/mtc-b7` failed only due to temp-binary module-root resolution (`std.stdio` not found), env issue not rename regression. No separate `*editor*` gate script exists; editor/LSP rename coverage is exercised by aggregate + targeted B7 LSP checks above.
- **Dependency conclusion corrected (config override precedence):** `config/upstream_versions.yml` overrides the built-in fallback defaults in `projects/mtc/src/mtc/upstream_sources.mt` via `load_overrides` / `revision_for` / `ensure_source`; `tools/release.sh` stages `config/` (line 113). Effective configured pins are Box2D `178495ba35695aefe9c321e569d2277f06db3b90` and STB `6b5799bae8a1fe3792691ef4b72ae26434c3e799` (from `config/upstream_versions.yml`). At these revisions the tested Box2D API (`b2Recording`/`b2Replay`) exists and `deprecated/stb_image_resize2.h` is correct. Reviewer-confirmed qualification: all 250 `test/mt` files passed independently on `ec970e606` with configured deps; do not merge/cherry-pick the STB downgrade to `31c1ad37456438565541f4919958214b6e762fb4` (`tmp/stb-path-fix2` kept, unmerged). The earlier reproduction that checked out fallback-default pins (`ddfd9df...` box2d, `31c1ad3...` stb) was a mistaken dependency conclusion (it bypassed config overrides); it is not evidence against the configured pins.
- **Toolchain-doctor / checked-out SHA record (for future tests):** doctor reports requested/configured revisions (overrides) and the checked-out SHA from each `third_party/*-upstream` git dir when present; for Box2D/STB this must be read as `requested 178495b/6b5799b` with the actual checkout SHA recorded alongside (`git -C third_party/box2d-upstream rev-parse HEAD`, `git -C third_party/stb-upstream rev-parse HEAD`). If a stale built-in default is a concern, track a separate configuration-free distribution test (not a pin downgrade on this branch).
- **Aggregate isolation (clean context):** `bash tools/rename_b5_run_all.sh /tmp/opencode/mtc-b7` EXIT 1; only failures are `new string use FAIL references,uses,edits,runtime` and `new string decl FAIL references,uses,prepare,edits,runtime` (B5 regressions) — both reproduce on base `d520f0d7` compiler (`/tmp/opencode/mtc-base`) => pre-existing. All other B5/B6/B7 sections + cache isolation reached/passed. See this session's corrected verification for the config-aware rerun.


## Session 387 — B7 review fix pass (diagnostic mapping + foreign provider) (2026-12-29)

- **Scope:** applied review-kit patches on `integration/m5.1-b7-ec970e60` tip `f8e3b61968ad10e81884ac672489fa14f9219362` (no merge/release/seed rotation/threshold changes). Patches: `columns.patch` (ported by intent, kept `semantic_diagnostics_stable` public for repo test), `index.patch`, `scope.patch`, `provider.patch`, `anchors.patch`.
- **Fixes:** `query/rename.mt` now maps diagnostics through whole-edit column shifts (`map_column_before`) and rejects interior/stale columns; `lsp/rename.mt` reuses one `rename_span` delta index per compared document and rejects foreign imported provider-swap alternates (`provider_module`/target-kind gate).
- **Regressions:** `projects/mtc/test/rename_test.mt::test_semantic_diagnostics_map_exact_columns_across_edits` (fails before / passes after). `tools/rename_b7_foreign_provider_check.py` (fails before `FAIL applied` rc=11 / passes after).
- **Evidence:** reviewed-tree reproductions matched kit (`columns.py` exit 2 with two ACCEPTED lines; `foreign_key.py` exit 1 with `FAIL no-alt evidence` rc=16). Post-fix: rename/provider/mapper/B5/B7 mutation-negative checks PASS (see `docs/handoff-m5.1.md`), `projects/mtc` 34/0 PASS, bootstrap fixed point PASS (34/0), release smoke PASS (`mtc 0.47.0` clean path). `test/mt` 265/5 failed (only STB/clay/image missing vendored headers in worktree env; not rename-related). Guard remains expected red (4 ratchets: dup 11813>11541, files>=2000 22>21, funcs>=200 77>74, total 215319>207885).

## Session 388 — B7 closeout evidence correction + alternate extraction + qualification (2026-12-29)

- **Scope:** review kit `Milk-Tea-B7-Review-5f8e95e1.zip` (`AGENT-PROMPT.md`/`README.md`) on `integration/m5.1-b7-ec970e60`, reviewed base `5f8e95e1a6817bce5a22255f342b801ca3d1a739`. No merge/release/seed rotation/M5.2/numerical baseline changes.
- **Commits (small, in order):** `d8332ff6` docs evidence-hash correction (applied `evidence.patch`; bad hashes verified missing, real hashes verified); `47f82d5b` boundaries patch (pointer-width/wrapping/interior/second-start cases); `5585a0ed` reviewed alternate extraction (`select_test_alternate` helper; caller retains attempt reset + origin verification; single NO_ALTERNATE exit; no exported symbol/new state); `6f24096e` foreign-provider regression extension.
- **Mutations (disposable, restored):** removing `provider_module` comparison made `rename_b7_foreign_provider_check.py` fail with `FAIL applied` (rc=11) as required; disabling substitution (`target_key = alternate`) made real swap control fail (unexpected successful WorkspaceEdit / `FAIL counters`). No mutations committed.
- **Guard (expected red):** `--check --strict --ratchet` FAIL (4): dup 11813>11541, files>=2000 22>21, funcs>=200 76>74, total 215320>207885 (matches supplied alternate.patch expectation). Main same-tool: 11541/21/74/207885, 0 unused dead exports. Net +2 over-limit functions vs main (guard 74->76); rough span scan (approximate): new >=200 `lsp/navigation.mt:handle_definition` 232, `lsp/references.mt:handle_references` 294, `main/rename_cli.mt:rename_command` 206, `main.mt:check_one_file` dropped; `plan_callable_rename` 207->137 after extraction. No baseline refresh/exemptions.
- **Qualification (frozen tip 6f24096e, dev compiler rebuilt from 5585a0ed seed-verified 284 objects, `mtc 0.47.0`):** reviewer `columns.py` PASS; reviewer `foreign_key.py` PASS; B5 aggregate outside tree PASS (24/24, B6 faults 18/18+2/2 controls, counter-check 1001/1001, cache isolation PASS); B7 suites 18/18 EXIT:0; `lsp_conformance` 40/0 PASS; `rename_lsp_check.py` PASS; `rename_e2e_check.py` PASS; `rename_memory_check.py` PASS; `rename_b6_memory_stress_check.py` PASS; `mtc toolchain bootstrap` EXIT:0; `projects/mtc` tests 34/0 PASS; `test/mt` 265/0 PASS; goldens no-record diag/lint/format differ=0, cli differ=1 env-only (`toolchain-doctor.stdout` missing vendored stable-diffusion.cpp source/header); bootstrap fixed point PASS (34/0, stage1/2/3); release smoke PASS (`mtc 0.47.0`); reflection 0/26 FAIL; clay API smoke `clay smoke: OK` (no automated GUI screenshot). No merge/release/seed rotation/M5.2.
- **Follow-up evidence:** main golden_cli same-condition (`bf01b6b1`) => `cases=300 golden=300 differ=0`; B7 => `cases=301 golden=301 differ=1` (toolchain-doctor stable-diffusion source/header context mismatch, env-only). Clay automated visual capture: `xvfb-run` clay_raylib screenshot `/tmp/opencode/mtb7_review/out/clay_visual.png` (1280x720) + `clay_api_smoke.mt` `clay smoke: OK`; no manual interactive GUI session.

## Session 389 — M5.2 local rename from interpolation expressions (feat/m5.2-local-rename-origins, in progress)

- **Base:** `1ea0a4631377e0548a7eed809bba0c2e5f713ddf` (`origin/main`, version 0.48.0). Branch `feat/m5.2-local-rename-origins` from `/tmp/opencode/m52-origins`.
- **Seed:** `vendor/bootstrap/linux-x86_64/mtc` sha256 `9cfa81ace6d032981c3214799e517641ed86aec9728f492585ce98b6b5076ed9`. Dev build: fresh `--no-cache` from pinned seed (`tmp/mtc-dev`, sha256 `7571f7336bdb2affe8489b3248219c3b7295dd2b9b55162cbfdfc23bba77630b` at baseline capture). OS: Manjaro Linux 6.18.68-1-MANJARO x86_64, Python 3.14.10.
- **Baseline (unmodified compiler, `python3 -BO /tmp/m52-kit/origins.py tmp/mtc-dev`, ulimit -v 20000000, timeout 240):** 10 failures / 18 passes. Failed: `CLI 5:44 exact plan`, `CLI 5:52 exact plan`, `open {'line':4,'character':38} prepare/rename`, `open {'line':4,'character':46} prepare/rename`, `dirty {'line':5,'character':45} prepare/rename`, `dirty {'line':5,'character':53} prepare/rename` (the two interpolation value sites in the format string). Declaration/use-label/return/label-refusal/disk-unchanged cases passed.
- **Fix:** added rename-specific interpolation cursor lookup in `lsp/cursor.mt` (ordinary lookup preserved incl. trailing edge; interpolation lookup descends nested f-strings via `fstring.interpolation_tokens`, containment-only, depth/conflict fail-closed). `query/rename.mt` resolves interpolation-local origins (no identity retry for interpolation member/nonlocal/module-level/unsupported targets) and verifies selected span membership in proven edits. `lsp/rename.mt` routes interpolation origins directly to local engine (no module-value prefilter / no B7 identity retry); `prepareRename` proves name-independent local eligibility for interpolation origins via new prepare service. Wired prepare service through `lsp/server.mt` and `main.mt`.
- **Post-fix oracle:** `python3 -BO tools/rename_m52_origins_check.py tmp/mtc-dev` => `Failures: 0` (28 PASS) on rebuilt dev compiler.
- **Verification:** `tools/rename_m52_origins_check.py` 28 PASS/0 FAIL (EXIT 0). `tools/rename_lsp_check.py` EXIT 0. `tools/rename_e2e_check.py` EXIT 0 (ordinary/label/label_unicode/field/nested/nested_string/depth_limit). `refactor_guard --check` ok. `git diff --check` clean. CLI apply smoke: renamed kit-shaped case to `score`, apply+build+run => `Điểm 🍵 32 / 3`, status 0. `tools/bootstrap.sh` EXIT 0 (fixed point, 34 self-host test files/0 failed). `build/stage2/mtc test test/mt -I .` EXIT 1, 265/5 failed (all missing vendored stb/clay headers in this worktree: clay_test, image_progress_test, image_test, stb_rect_pack_test, stb_truetype_test; env-only). Golden replay differ=0: diag EXIT 0 (513/217 changed/88 unrecorded), lint EXIT 0 (415/111/292), format EXIT 0 (3 modes, 720/240/340). Golden CLI EXIT 1 differ=3 env-only (ASAN OOM in sandbox + toolchain-doctor diff from missing third_party sources). Mutations (disposable): query-lookup reverted => 6 FAIL (CLI+interpolation rename), prepare bypassed => 4 FAIL, range +1 UTF-16 => 4 FAIL.
- **Guard:** base `1ea0a463` strict ratchet ok; candidate FAIL (5): moved test-hook dead-export locations (269->278, 287->296; same symbols) + feature growth (files>=2000 23>22, funcs>=200 79>78, total 216261>215929; `inspect_source` 187->225). Baseline unchanged.
- **Qualification follow-up:** `lsp_conformance` 40/40 PASS. `rename_memory_check.py` PASS (0–12 KiB growth). `rename_b6_memory_stress_check.py` PASS (48 KiB / 4.4 KiB/100req max). `rename_b5_run_all.sh` overall EXIT 1 due pre-existing `tools/rename_review/cli.py` TypeError reproduced on base compiler (line/fixture mismatch -> no plan_id); within run: B5 18+16 PASS, B6 24+33 PASS, semantic identity 20/20, nav 6/6+scope 4/4, rename review 24/24 + diagnostic control PASS, B7 hover/cross-module/callable/postval/origin/control-negative/provider-swap/string/unicode/dirty suites PASS, fault injection 18/18+2/2, counter 1001/1001, cache isolation PASS. `lsp_snapshot record` EXIT 0 (88 requests, 0 timed-out/stderr). Cold 3-run median: ordinary 0.014/0.029/0.558s (n=1/100/1000), interp 0.014/0.034/1.049s. Clean-env base rerun of 5 test/mt stb/clay files => EXIT 0 on main.
- **Review follow-up (e22027b7 kit):** applied `shared-proof.patch` + `anchors.patch`; fixed stale include-root dependency plan_id/apply bug (roots.py PASS). Added roots/scope/scale permanent checks; depth matrix fixed to valid recursive builder. Guard now FAIL(1) only: total_code 216151>215929 (+222), hook anchors fixed. Restored-env test/mt 265/0 PASS, 5 stb/clay tests PASS, golden_cli 2 ASAN-only diffs.
- **Status:** pushed for independent review; not merged/released/seed-rotated.

## Session 390 — M5.3A shared read-only local binding discovery (2026-12-31)

- **Scope:** M5.3A only (`feat/m5.3-local-binding-query`, from reviewed `origin/main` `2678c1154f9714c65c9977903e8f40dd14214d2c`, ancestor-verified). No CLI exposure, grammar, public protocol, supported rename scope, write-policy, baseline, golden, release, seed, or merge changes.
- **Baseline:** pinned seed `vendor/bootstrap/linux-x86_64/mtc` (sha256 `9cfa81ac...6ed9`); seed-built dev compiler `python3 -BO tools/rename_m52_origins_check.py ./tmp/mtc-dev` => `Failures: 0` (28 PASS).
- **Red evidence:** added `projects/mtc/test/binding_query_test.mt`; pre-impl run => `module not found: mtc.query.binding`.
- **Implementation:** new focused module `projects/mtc/src/mtc/query/binding.mt` (`BindingRange`, `LocalBindingResult`, `inspect_local_binding`) reuses `rename_scope`/`rename_overlay`/`rename_snapshot`/cursor/workspace. Returns owned read-only facts (spelling, path rel/abs, source hash, declaration range, selected range, sorted-unique occurrence ranges including declaration once, completeness, structured refusal diagnostics, identity_retry). No edits/diff/replacement name/plan ID/write authority; workspace opened/closed inside query (result survives teardown). Factored name-independent proof: `rename.prepare_source` and `rename.inspect_local` use shared binding proof (prepare no dummy new name); no reverse imports/regex/second resolver/CLI subprocess/JSON parsing/rename plan as query API.
- **Verification (rebuilt from pinned seed, `tmp/mtc-dev`):** new tests 7/7 ok; `tmp/mtc-dev test projects/mtc -I . --timeout 120` => `35 test file(s), 0 failed`. M5.2 scripts PASS: origins 0, matrix 0, roots PASS, scope PASS, zero_edit_refusal PASS, provider_redirect PASS (`IDENTICAL_CONTENT_RESULT PASS`), dirty_dep PASS, freshness PASS, symlink_identity PASS, prepare_consistency PASS, target_alias PASS, rename_lsp_check PASS, rename_e2e_check PASS (`All rename e2e runtime checks passed.`). `lsp_conformance` => `40 passed, 0 failed (40 cases)`. `rename_memory_check.py` PASS; `rename_b6_memory_stress_check.py` PASS. `rename_b5_run_all.sh` PASS (24/24, fault injection 18/18 + 2/2 controls, counter 1001/1001, cache isolation PASS). Format/lint touched files clean.
- **Guard (no threshold changes):** `refactor_guard --check` ok. `refactor_guard --check --strict --ratchet` FAIL (3): duplicated lines 11841>11813 (+28), functions >=200 79>78 (+1, `binding.inspect_local_binding`), total code lines 217560>217112 (+448). Total-code growth reported for review.
- **Fix during gate:** restored legacy same-name refusal ordering before module-level/nonlocal identity-retry refusal in factored `inspect_local` (caught by `rename_b6_fault_injection_check.py` counter probe; fixed and rerun green).

## Session 391 — M5.3A.1b binding result integrity (2026-12-31)

- **Scope:** `feat/m5.3-local-binding-query` from `2beaf6a1239af7e5f6cd0ed6c81d46f0e06d8fb0` (previous rename JSON compat fixes preserved). One objective: separate legacy rename discovery metadata from authoritative binding facts and prove the internal result contract. Single-workspace consolidation deferred to M5.3A.1c; no public CLI, syntax, merge, release, seed rotation, or M5.3B.
- **Red (tests commit `1002d632`):** native assertions in `projects/mtc/test/binding_query_test.mt` — reviewer repro (`not res.declaration_proven and res.declaration.line == 0`, "refused missing dep leaked declaration") plus malformed-dep/late-refusal equivalents, no-partial-range checks on every refusal, exact byte offsets/ranges/spelling, independently computed source SHA256, CRLF/UTF8 interpolation, real member cursor, label-vs-value, literal, shadowing, writes, exact missing (`rename/incomplete-graph`) / malformed (`rename/malformed-dependency`) codes, depth16 success, conflicting physical alias override then repair, owned-result survival after source/workspace release. On `2beaf6a12`: `test_binding_query_missing_and_malformed_dependency` FAIL "refused missing dep leaked declaration"; other 10 tests ok.
- **Implementation (commit `0da58b5b`):** `query/binding.mt` — `LocalBindingResult` carries verified facts only (removed `clicked_*`/`has_token`/`module_resolved`/`declaration_proven`); `refuse()` unconditionally clears declaration/selected/occurrences; candidates collect locally and commit only after selected/declaration membership + dependency gates pass; synthetic zero-byte declaration fallback removed. New caller-owned POD `BindingDiscoveryMetadata` + `empty_discovery` + internal `discover_local_binding(..., ref[metadata])` carry requested/clicked position, module-resolution stage, and provisional declaration line/column (initially requested column, then proven decl column, mirroring main `2678c1154` staging). Public `inspect_local_binding` owns temporary metadata. `query/rename.mt` adapter passes its own metadata and builds legacy JSON target fields from it (stage ordering preserved); `prepare_source` unchanged via public wrapper.
- **Evidence tooling:** `tools/rename_m53a_strengthened_check.py` coverage comments corrected (CLI/JSON surface only; internal integrity pinned natively) and source-hash checks replaced with `hashlib.sha256` over exact fixture bytes.
- **Verification (seed-built `tmp/mtc-dev`, sources frozen):** binding tests 11/11 ok; `test projects/mtc` => `35 test file(s), 0 failed`; format/lint touched files clean. `rename_m53a_json_compat_check.py --reference <main 2678c1154 build>` => A/B/C "matches reference" + success/collision controls PASS. `rename_m53a_strengthened_check.py` => 12/12 ok. All `rename_m52_*_check.py` with absolute compiler path PASS (origins/matrix `Failures: 0`; roots, scope, zero-edit-refusal, provider-redirect, prepare-consistency, lsp dirty-dep/freshness/symlink-identity/target-alias `RESULT PASS`; scale PASS n=1/100/1000 both origins). `rename_e2e_check.py` PASS.
- **Guard (no baseline refresh):** `refactor_guard --check` ok (exit 0). `--check --strict --ratchet` FAIL (3, exit 1): duplicated lines 11841>11813 (+28, unchanged count from branch tip), functions >=200 79>78 (+1, `discover_local_binding` succeeds `inspect_local_binding`), total code lines 217645>217112 (+533, includes strengthened native tests). Remaining structural debt is this pre-existing ratchet overage plus M5.3A.1c single-workspace consolidation (deferred).

## Session 392 — M6 compiler explanations (`mtc explain`) (2027-01-01)

- **Scope:** implemented the M6 compiler explanation service over the existing snapshot, query facts/call edges, analyzer ownership records/AST, lowering driver and shared IR formatter. No grammar, runtime, codegen or existing service contract changed; a persistent compiler daemon was deliberately not added (optional M6 clause, revisit only with benchmark evidence).
- **CLI contract:** `mtc explain allocations|ownership|dispatch|lowering NAME [PATH_OR_PACKAGE]` with `--format human|json`, `--select N`, `--path PATH`, `--platform`, `--locked`, `--frozen`, repeatable `-I PATH`; JSON schema `mtc.explain.v1`; shared compiler/scope envelope, deterministic human/JSON output, explicit coverage gaps, fixed bounds and read-only behavior. Registered in `main.mt`, `cli_help.mt` summaries/usage/`help explain`, JSON help and completions. Contract documented in `docs/compiler-services.md` §8.
- **Allocations:** lowered IR direct primitive allocation catalog (format heap/scratch/compiler-temp, `mt_str_concat`, async/detach/argv/foreign-cstr temporaries, scratch/compiler-temp arenas, `mt_heap_*` and C allocator externs) with exact kinds/operations/details and path/line sites; IR call-graph BFS yields standard-library/external boundary summaries; query call edges supply canonical project call-site paths; unresolved/unknown/limit coverage gaps; bounds 64 paths, depth 8, 64 direct sites, 24 unknowns/gaps.
- **Ownership:** parameter/local/loop binding roles (`owned`, `borrowed-reference`, `borrowed-span`, `borrowed-text-view`, `borrowed-c-string`, `borrowed-interface`, `owned-text`, `value`), receiver roles, analyzer `own_move_exprs` moves, `own_transfer_names` raw transfers, `borrow_argument_sites` implicit borrows, returned views/values with compiler-checked escape verdict, identifier-token canonical ranges (line/column/offset), destructuring and 128-row limit gaps.
- **Dispatch:** classifies caller `call`/`method_call` query edges into static/dynamic/unknown with mechanism (`direct-function`, `imported-function`, `instance-method`, `static-method`, `interface-dispatch`, `indirect-callable`, `callable-field`, `unresolved`), specialized flag, certainty/reason, resolved callee/null, canonical edge range and mode counts; unknown calls and 256-row cap are explicit gaps.
- **Lowering:** matched generic/async-`__resume` IR instances rendered with the shared formatter; 8-instance/24,576-byte UTF-8-safe caps with `explain/lowering-truncated` and `explain/lowering-instance-limit` gaps.
- **Validation/errors:** rejects non-callable, external and bodyless symbols (and no-lowered-instance), reuses target candidate envelopes for ambiguity/selection/not-found, checks snapshot diagnostics and stale snapshots. CLI smoke includes help-topic and unknown-topic JSON cases.
- **Refactor hygiene:** split implementation into `query/explain_types.mt`, `explain_alloc.mt`, `explain_own.mt`, `explain_dispatch.mt`, `explain_lowering.mt`, `explain.mt` and `main/explain_cli.mt`; extracted JSON helpers from oversized renderers; canonical formatting applied to all 8 touched/new Milk Tea files; no layering/dead-export/naming violation.
- **Tests/docs:** added `projects/mtc/test/explain_test.mt` (all four JSON renderers, ownership roles/moves/borrows/views, failure envelopes, human renderers); added `explainpkg` fixture and 9 explain/help golden cases to `tools/mtc_tools/golden_cli_data.json`; re-recorded `tools/golden/cli.json` reviewed expected changes (310 cases: new explain/help cases, new usage line in error envelopes, completions); updated `docs/compiler-services.md`, `docs/plan-status.md`, `HANDOFF.md`, `docs/index.html`, `docs/language-manual.md` version line, `docs/compiler-inspect.md`, `docs/lsp-enhancement-plan.md`, and this ledger.
- **Verification (frozen tree, seed/stage2):** `tools/gates.sh --only dev_build --run` rc 0 (IR verify); `dev_tests` `36 test file(s), 0 failed` (new explain test included); `tools_check` rc 0; `guard_tests` 15/0; `bootstrap --fast` rc 0 fixed point; `strict_c` rc 0; `test_mt` `265 test file(s), 0 failed`; `golden_cli` `cases=310 golden=310 differ=0`; `golden_diag` differ=0 (files=415 changed=111 unrecorded=38); `golden_lint` differ=0 (files=512 changed=218 unrecorded=101); `golden_format` differ=0 (modes=3 files=719 changed=241 unrecorded=355); `services_smoke` OK; `docs_smoke` ok; `format_lint` 1082 files format and lint clean; `examples` `325/0`; `watch_smoke` 100 rebuilds OK; `conformance` `87 passed, 0 failed`; `reflection_review` `0 / 26 checks failed`; `split_build` `ok (full)`; `strict_types` census `0 unique warning(s), 0 distinct pair(s)`. `git diff --check` clean.
- **Ratchet:** `refactor_guard --check --strict --ratchet` ok after reviewed baseline refresh for the new feature: `total_code` 217809→221409, `duplicated_lines` 11813→12088; large-file and ≥200-line-function thresholds unchanged (new modules all < 2000 lines; renderers/helpers all < 200 lines); new layering/alias allow entries are `query -> c_naming`, `query -> ir`, `query -> pretty_printer`, and canonical module aliases.
- **Status:** working tree only; no commit, tag, release or seed rotation performed. Remaining roadmap work beyond M6 (broader M5.2–M5.5 refactoring commands, M7 design review, Boba Engine dogfood) is not part of this session's recorded result.


## Session 393 — M6 dogfood in Boba Engine/Workshop and explanation matcher fixes (2027-01-01)

- **Scope:** follow-up on working-tree M6 after dogfooding `mtc explain` against the sibling Boba Engine checkout (`/home/teefan/Projects/MilkTea/BobaEngine`, pinned 0.41.0) and the Workshop real game. No Boba or release changes were written; fixed two compiler-side M6 false-negative gaps found live.
- **Async resume gap:** synthetic async `__resume` functions lack a source-module stamp; `symbol_ir_indices` now accepts `__resume` functions whose name is `<symbol>__resume` and verifies linkage through the module/name prefix, and `infer_module_from_linkage` derives the canonical source path from the longest matching module prefix. Probe `fetch_value` now reports instances `async_probe_fetch_value` + `async_probe_fetch_value__resume`, direct `mt_async_alloc` and `mt_format_str_make` at `src/async_probe.mt`.
- **Primitive extension gap:** `extending str`/primitive methods lower to bare `<type>_<method>` linkage (e.g. `str_equal`), not module-qualified linkage; `symbol_ir_indices` now builds that prefix for primitive/`str` owners. Live Workshop `apply_action` path graph no longer emits `explain/allocation-unclassified` for `std.str.str.equal`; the probe `left.equal(right)` is `complete:true` with `may_allocate:false`.
- **Dogfood findings (read-only):** Boba `World.update_behavior` and `World.update_behavior_report` report update-loop heap paths through `live_handles` (`std.vec.Vec.push`), `sort_handles_by_id` (`Vec.with_capacity`/`push`), and `flush_deferred_report` (`String.from_str`, deferred destroy/spawn, trace strings). Workshop `workshop.rules.apply_action` reports paths via `plan_action`/`reject_plan` and `FieldValue.clone` to `String.from_str`/`mt_heap_realloc`; ownership (`8` bindings, `2` parameters, returned value escape verdict), dispatch (`30` static calls, `0` dynamics/unknowns) and lowering all complete; allocations are bounded with explicit `explain/allocation-depth-limit` / `explain/allocation-path-limit` gaps at the 64-path limit.
- **Tests/docs:** `projects/mtc/test/explain_test.mt` fixture now includes `strings_match` (`left.equal(right)`) and `fetch_async` (`f"value #{n}"`) regressions; assertions cover extension-method completeness and async resume `mt_format_str_make` + canonical `src/explainme.mt` path. Updated `docs/compiler-services.md` §8, `docs/plan-status.md`, `HANDOFF.md`, and this ledger.
- **Verification (rebuilt working tree, frozen after edits):** `dev_build` rc 0; `dev_tests` `36 test file(s), 0 failed`; `tools_check` rc 0; `guard_tests` 15/0; `bootstrap --fast` fixed point `stage2.c == stage3.c`; `strict_c` rc 0; `test_mt` `265 test file(s), 0 failed`; `golden_cli` `cases=310 golden=310 differ=0`; `services_smoke` OK; `examples` `325/0`; `docs_smoke` self=ok; `format_lint` 1082 files clean; `format --check`/`lint` clean on all 8 new explain sources; `tools/mtc-tools` syntax/gate-tests green; `refactor_guard --check --strict --ratchet` ok after minimal baseline refresh (`total_code` 221409→221457, +48 lines for the two fixes and regression test).
- **Ratchet:** minimal reviewed refresh of `tools/refactor_baseline.json`; no new file/function threshold changes beyond explain modules (`explain_types.mt` `207→227` code lines, `explain_alloc.mt` `1319→1347`).
- **Status:** working tree only; no commit, tag, release, seed rotation or Boba checkout edits performed.

## Session 394 — M5.3/M5.4/M5.5 multi-file semantic refactoring (`mtc refactor`) (2027-01-01)

- **Scope:** implemented the remaining practical refactoring milestones on top of the M5.2/M5.3A snapshot/query/scope infrastructure: M5.3 `move` declaration between modules, M5.4 `change-signature` with declaration/body/call-site updates, and M5.5 shared multi-file preview/apply transaction with rollback. No grammar, runtime, codegen, release, seed or Boba checkout changes; M7 behavioral contracts was not started because the roadmap requires a separate language design review and approval.
- **CLI contract:** `mtc refactor move SYMBOL --to MODULE [PATH_OR_PACKAGE]` and `mtc refactor change-signature SYMBOL [PATH_OR_PACKAGE]` with `--format human|json`, `--apply PLAN_ID`, `--preview`, `--select N`, `--path PATH`, `--platform`, `--locked`, `--frozen`, repeatable `-I PATH`; change-signature options `--rename-param OLD=NEW`, `--add-param "NAME: TYPE = DEFAULT"`, `--set-default NAME=EXPR`. Registered in `main.mt`, `cli_help.mt` summary/usage/`help refactor`, and completions; contract documented in `docs/compiler-services.md` §9 (old reuse/troubleshooting renumbered §10/§11) plus `docs/index.html`, `docs/plan-status.md` and `HANDOFF.md`.
- **M5.3 move:** moves one public top-level body-bearing project function between loaded same-package modules; removes declaration with attached `##` docs and canonical blank lines, inserts at destination with canonical separation, rewrites proven call/method_call/value_reference edges to destination-qualified references, updates/adds deterministic imports, removes unused old imports with offset-safe blank cleanup, and preserves destination binding identity via a self import when a same-named identifier outside rewritten ranges could capture an unqualified call. Explicit refusals cover target lookup, unsupported declaration/visibility/test/external/no-body, same/unknown module, all-namespace collision, unsupported/uncertain references, edit conflicts and candidate validation failures.
- **M5.4 change-signature:** handles ordinary functions and extending methods; `--rename-param` edits declaration, scope-aware body references and parameter default expressions (using `mtc.lsp.scope` bindings so shadowed locals stay unchanged) and rewrites named-argument labels at proven call sites; `--add-param` appends defaulted trailing parameters for single-line and multiline/trailing-comma parameter lists; `--set-default` sets/replaces existing parameter defaults; empty preview is a valid no-op plan. Validates identifier/duplicate/unknown changes and refuses uncertain calls/references; overlay analysis revalidates all changed files and rejects whole-package regressions.
- **M5.5 shared transaction (`query/refactor_transaction.mt`):** derives candidates from original-byte replacement edits, computes deterministic SHA-256 plan ids over schema/topic/target/detail/options/path-sorted `{path,old_sha256,new_sha256}`, emits bounded 4,096-byte unified diffs, validates all candidate buffers through the existing workspace overlay without touching disk, and applies only an exact plan id after prewrite exact-byte checks through the shared safe writer in path order, with postwrite readback and rollback of already-written files when later writes/readback fail.
- **Implementation modules:** new `query/refactor_source.mt` (shared coordinate/identifier helpers), `query/refactor_transaction.mt`, `query/refactor_move.mt`, `query/refactor_signature.mt`, `main/refactor_cli.mt`; dead helpers removed and signature CLI dispatch split to keep all functions below the guard threshold.
- **Tests/docs/oracles:** added `projects/mtc/test/refactor_test.mt` (cross-module move preview/apply + compile + qname verification + stale replay, same-module/private/collision/unknown-module/capture-shadow refusals, parameter rename with default-expression and shadowed-local preservation, named-arg updates, add-param/set-default/extending-method, no-op preview, overlapping-edit rejection/stale multi-file refusal and read-only-directory rollback); added `refactorpkg` fixture and 5 refactor/help cases to `tools/mtc_tools/golden_cli_data.json`; re-recorded reviewed `tools/golden/cli.json` (315 cases); refreshed `tools/refactor_baseline.json` with the guard's own write-baseline command for the new modules/tests (`total_code` 221457→226379, `duplicated_lines` 12088→12846, `windows` 1839→2023, projects test files 36→37; all new baseline entries are the five new refactor modules and the new test file, aliases canonicalized, no threshold loosened).
- **Verification (frozen tree):** `dev_build` rc 0 (built + IR verify); `projects/mtc` native suite `37 test file(s), 0 failed`; `bootstrap --fast` rc 0 (`stage2.c == stage3.c` fixed point); `strict_c` rc 0; `test_mt` `265 test file(s), 0 failed`; `golden_cli` `cases=315 golden=315 differ=0`; `examples` `325/0`; `format_lint` 1082 files format and lint clean; `format --check`/`lint` clean on all touched compiler/test Milk Tea files; `docs_smoke` self=ok; `services_smoke` OK (stage2); `tools_check` rc 0; `guard_tests` 15 runs/0 failures; `strict_types` 0 unique warning(s)/0 distinct pair(s); `refactor_guard --check --strict --ratchet` ok; `git diff --check` clean.
- **Status:** working tree only; no commit, tag, release, seed rotation or Boba checkout edits performed. M7 remains blocked on the required separate language design review/approval.

## Session 395 — 0.49.0 release cut, packaging and local install (2027-01-01)

- **Release:** version `0.49.0` (M6 explanations and M5.3–M5.5 multi-file refactoring), cut after feature commit `2cac97b8`; bumped authored `cli_help.VERSION` and help banner plus README/docs/Docker/skill/inspect version references, and re-recorded the 38 version-bearing golden CLI rows (`tools/golden/cli.json`, 315 cases, differ=0).
- **Artifact/seed:** `dist/mtc-0.49.0-linux-x86_64.tar.gz` (14,749,631 bytes, sha256 `df861d063194af2c698d097cae2dc30ccea947ae25ff1cabcaa2068549921160`); seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (10,903,616 bytes, sha256 `0a2b739aa361e779db7d61cf3251b1d70e126133b0225b8021a53f5d0be1d6d4`). `tools/release.sh --version 0.49.0 --refresh-seed --out dist --install` passed clean-path release smoke and installed locally as `mtc 0.49.0` (`~/.local/opt/mtc/0.49.0`); `--skip-build` repackaging reproduced the same SHA-256; Ubuntu 24.04 and Arch container smokes passed.
- **Verification (0.49.0 seed/stage2):** full `tools/bootstrap.sh` fixed point and `37 test file(s), 0 failed` from the refreshed seed; `test/mt` `265 test file(s), 0 failed`; conformance `87/87`; LSP conformance `40/40`; imported bindings `29 verified / changed 0 / new 0`; strict-types census `0 unique warning(s), 0 distinct pair(s)`; `refactor_guard --check --strict --ratchet` ok; `docs_smoke` self=ok; `services_smoke` OK; `split_build` ok (full); `watch_smoke` 100 rebuilds OK; golden CLI `315/315 differ=0`; golden diag/lint/format differ=0. Hosted CI verification follows the release push.
- **Status:** local release cut and local install complete; GitHub release and hosted CI verification follow the push of the release commit and `v0.49.0` tag.

## Session 396 — M7 behavioral contracts: `@[no_heap]` proof and `mtc explain contracts` (2027-01-01)

- **Scope:** implemented the approved M7 behavioral-contracts design (`docs/behavioral-contracts-design.md`, Option A: slices 1–2 plus optional `mtc explain contracts`): language-level `@[no_heap]` validation/reflection/inspect metadata, fail-closed semantic allocation-effect proof over lowered IR for the selected platform, deterministic diagnostics/enforcement across `mtc check`, `build`, `run`, `test`, `lower` and `emit-c`, and read-only `mtc explain contracts` evidence. No parser grammar, C/runtime or codegen behavior change, no release, seed, tag, commit or Boba checkout edit.
- **Attribute validation and metadata (`semantic/attributes.mt`, `semantic/analyzer.mt`, `inspect/*`):** added the built-in attribute registry (`no_heap` implemented; `pure`/`no_escape` reserved-not-implemented errors; reserved user declaration names rejected), strict target/argument/duplicate/generic validation across functions, methods, interface methods, external/foreign functions, fields, constants, events, enums, flags, unions, variants and module-level `when` branches (including selected-branch contract discovery), reflection `has_attribute`/`attributes_of` visibility, and `mtc inspect --format json` built-in metadata/error alignment.
- **Shared classifier and proof (`lowering/allocation_effect.mt`, `lowering/contracts.mt`, `lowering/driver.mt`):** factored one allocation-effect classifier shared by the proof and `mtc explain allocations`, and audited runtime/support helpers for sync, thread, fs, process, TLS, crypto, zlib, durable-fs, terminal, parallel/spawn and Clay allocations (including error-message helpers that can allocate on failure paths and conservative OpenSSL crypto paths) plus explicit allocation-free helpers; unclassified runtime/external/foreign/indirect/interface-only calls stay unknown (fail closed). The proof matches lowered instances (async `__resume`, primitive/string extension methods), rejects generic declarations and generic receivers while following concrete specializations, refuses interface-cache/split interface-only provenance (`contract/coverage`), traverses detach worker targets, bounds witness/unknown/coverage evidence with exact totals, maps synthesized sites to the nearest source span (never line 0), and emits one deterministic diagnostic per failing contract declaration.
- **CLI and services (`query/explain_contracts.mt`, `query/explain*.mt`, `main/*`, `cli_help.mt`):** `mtc explain contracts NAME [PATH]` renders human/JSON (`mtc.explain.v1`) verdicts with bounded witness paths and gaps while existing explanations keep their own error contract; `mtc check` runs the proof automatically only for contract-bearing programs; build/run/test/lower/emit-c refuse before C emission or execution; `services_smoke`, help topics and completions updated.
- **Tests, oracles and docs:** added `projects/mtc/test/contract_test.mt` (11 tests), 16 strict conformance cases under `conformance/contracts/` (87→103), 8 new golden CLI cases (`check-contract-json`, `explain-contracts-clean-json`, `explain-contracts-violation-json`, `build`/`run`/`lower`/`emit-c`/`test-contract-refusal`; golden CLI 315→323) and `services_smoke` contract assertions; documented in `docs/language-manual.md`, `docs/language-design.md`, `docs/compiler-services.md` (§8), `docs/compiler-inspect.md` and `docs/index.html`.
- **Verification (frozen tree):** full `tools/bootstrap.sh` fixed point (`stage2.c == stage3.c`, 38 test file(s), 0 failed); `test_mt` 265/0; `conformance` 103/103; `golden_cli` 323/323 differ=0; golden diag/lint/format differ=0; `examples` 325/0; `reflection_review` 0/26 failures; `split_build` ok (full); `strict_types` 0 unique warnings/0 pairs; `format_lint` format and lint clean (1096 files); `services_smoke` OK; `docs_smoke` self=ok; `tools_check` rc 0; `guard_tests` 15 runs/0 failures; `strict_c` ok; `refactor_guard --check --strict --ratchet` ok after reviewed refresh (`total_code` 226379→228837, `duplicated_lines` 12846→13004, `windows` 2023→2029, projects tests 37→38; new baseline entries are the five M7 modules/test file); `git diff --check` clean.
- **Status:** working tree only; no commit, tag, release, seed rotation or Boba checkout edits performed.

## Session 397 — 0.50.0 release cut, packaging and local install (2027-01-01)

- **Release:** version `0.50.0` (M7 behavioral contracts: `@[no_heap]` proof and `mtc explain contracts`), cut after feature commit `6689512d`; bumped authored `cli_help.VERSION` and help banner plus README/docs/Docker/skill/inspect version references, and re-recorded the 40 version-bearing golden CLI rows (`tools/golden/cli.json`, 323 cases, differ=0; version-only diff verified).
- **Artifact/seed:** `dist/mtc-0.50.0-linux-x86_64.tar.gz` (14,822,909 bytes, sha256 `b75ca8cd0e13d479b253e676eb18cee1d67bec4786dcc97439816b7fef6a1633`); seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (11,031,896 bytes, sha256 `dfcd3f05334f162e9a90b8815cada29bbc2ec4de85fc685d948f14c6ccb822ac`). `tools/release.sh --version 0.50.0 --refresh-seed --out dist --install` passed clean-path release smoke and installed locally as `mtc 0.50.0` (`~/.local/opt/mtc/0.50.0`, binary matches seed); `--skip-build` repackaging reproduced the same SHA-256 after the release-doc update; Ubuntu 24.04 and Arch container smokes passed.
- **Verification (0.50.0 seed/stage2):** full `tools/bootstrap.sh` fixed point (`stage2.c == stage3.c`, 38 test file(s), 0 failed) from the refreshed seed; `test/mt` `265 test file(s), 0 failed`; conformance `103/103`; LSP conformance `40/40`; imported bindings `29 verified / changed 0 / new 0`; strict-types census `0 unique warning(s), 0 distinct pair(s)`; `refactor_guard --check --strict --ratchet` ok; `docs_smoke` self=ok; `services_smoke` OK; `inspect_smoke` OK; `reflection_review` 0/26; `split_build` ok (full); `watch_smoke` 100 rebuilds OK; golden CLI `323/323 differ=0`; golden diag/lint/format differ=0; `format_lint` 1101 files clean; `guard_tests` 15 runs/0 failures; `git diff --check` clean. Hosted CI verification follows the release push.
- **Status:** local release cut and local install complete; GitHub release and hosted CI verification follow the push of the release commit and `v0.50.0` tag.

## Session 398 — AI-first compiler-services dogfood across Milk Tea projects and closeout (2027-01-02)

- **Scope:** continued and closed out the unfinished post-0.50.0 dogfooding pass of the AI-first compiler features across the Milk Tea projects (33 packages across 20 sibling checkouts: 16 root apps, `compiler-probes` + `compiler-probes/wasm`, 10 `BobaEngine` packages, 4 `TeaEngine` packages and `SilentContact/poc`). Exercised `inspect`; `query project|symbol|references|callers|callees|implementations`; `context`; `impact` (symbol and `--since HEAD`); `verify --quick`; `repair` preview/apply; `rename` preview/apply; `explain allocations|ownership|dispatch|lowering|contracts`; `refactor move` / `change-signature` preview/apply; the tidy formatter; and `@[no_heap]` proof. Apply and contract tests ran on disposable copies under the session scratchpad; no sibling checkout was modified by this session.
- **Dogfood matrix (33 packages, 61 selected symbols):** `check`, `inspect`, `query project`, `verify --quick` 33/33 ok (all services schema-correct, no stderr, no absolute paths); `query symbol`/`callees` 61/61 complete; `references`/`callers` 61/61 ok (39 complete, 22 fail-closed `query/indirect-callers-possible`); `context` 61/61 ok (budget/dynamic/traversal gaps); `impact` 61/61 ok (22 complete, 39 conservative unresolved-call-edges); `explain ownership|dispatch|lowering|contracts` 61/61 complete; `explain allocations` 43/61 complete after the foreign-target fix, 18 honest gaps (external C calls, indirect callbacks, path/depth limits); `change-signature` preview 56/56 complete. `refactor move`: 22 previews (FontTea fixed) and 8 clean `refactor/unsupported-reference` refusals for private source dependencies (ClipTea fixed), zero validation failures; real-project copy applies (FontTea, SanGuoTea, DiskTea) and `rename`/`repair` copy applies compiled clean. `implementations`: LumenTea `AiBackend` complete, compiler-probes `Mapper` incomplete by `query/dynamic-dispatch-unknown`. Determinism verified byte-identical on repeated runs. `impact --since HEAD` succeeded on 21 packages; 5 stale sibling HEAD snapshots failed current compiler rules (4 `unknown attribute 'serializable'`, `temp-string-escape` errors). Contract dogfood: `boba.runtime.transform.affine_transform_point` (`@[no_heap]`) proven; disposable copies rejected `boba.runtime.World.update_behavior` (`update_behavior_report -> live_handle` heap realloc) and `workshop.rules.apply_action` (`record_event -> String.append -> heap`) with `contract/no-heap`; indirect-call update paths remain fail-closed unknown. Library-package observation: `TeaEngine/engine` (no umbrella module) `inspect` reports the documented primary-module import graph (1/37 active modules) while `query project`/`check` see all modules.
- **Fixes landed (with regression tests):** `inspect` library package resolution without `[build] entry` (`package_manifest.find_library_primary`), bare user attributes across loaded modules, multiline signature end ranges; build-input classification of quoted system headers (`include_scan` + `query/inputs.mt`); allocation line attribution for synthesized IR/line-0 sites (`lowering/{lowering,format,foreign,allocation_effect}.mt`, `explain_alloc.mt`); receiver walking in `query/refs.mt`; `refactor move` dependency rewriting/imports/collision-free aliases, recursive self-references, UTF-8 import-line scanning (SanGuoTea crash), private source dependency refusal including private member methods (ClipTea), and alias avoidance for identifiers used by the moved declaration (FontTea); `explain allocations` classifies foreign functions by simple `c.<target>` mapping (`Symbol.foreign_target`, `std.math.atan2 -> mt_math_atan2`); tidy formatter byte-column slicing and character-width wrapping (Vietnamese regression test; reformatted the two raylib examples with reviewed golden rows and the Unicode-heavy LSP files `debug_ast.mt`/`hover_docs.mt`); guard vocabulary rename and reviewed baseline refresh (`duplicated_lines` 13004→13041, `total_code` 228837→229530).
- **Verification (final tree):** `dev_build`; `dev_tests` 38 test file(s), 0 failed; `bootstrap --fast` fixed point (`stage2.c == stage3.c`); `test/mt` 265/0; `golden_cli` 323/323 differ=0; `golden_diag`/`golden_lint`/`golden_format` differ=0; `format_lint` 1101 files clean; `services_smoke` OK; `inspect_smoke` OK; `docs_smoke` self=ok; `tools_check` rc 0; `strict_c` ok; `refactor_guard --check --strict --ratchet` ok; `git diff --check` clean.
- **Status:** working tree only (post-0.50.0); no commit, tag, release, seed rotation or sibling checkout edits. Existing uncommitted sibling-checkout changes from earlier passes (formatting/attribute fixes and Boba `@[no_heap]`) were left as found.


## Session 399 — AI-first compiler-services gap closure, shared allocation policy, callback resolution and revision-base fail-closed contracts (2027-01-02)

- **Scope:** closed every remaining AI-first compiler-services gap from the 2027-01-02 Milk Tea dogfooding report on top of the uncommitted Session 398 working tree, with permanent root-cause fixes, regression tests and documented fail-closed contracts. No commit, tag, release, seed rotation or sibling-checkout modification was made; sibling package manifests were verified clean and all apply/contract checks stayed read-only or scratch-copy based.
- **Allocation explanations (item 1):** `explain allocations` now completes for all 19 baseline-incomplete records (and all 63 selected symbols in the re-run battery) instead of 42/61 complete. `lowering/allocation_effect.classify_callee` remains the single classifier shared by `@[no_heap]` proof and explanations; audited tables cover runtime/support helpers (fs/process/terminal/durable/TLS/zlib/SHA/atomics/threads/stdio/Clay) and explicit external-C policy for libc stdio/time, raylib/raygui, cJSON, zstd, sqlite3, curl and pcre2 (unlisted targets stay `CLASS_UNKNOWN`). `foreign_mapping_target` unwraps call/named/unsafe/specialization mappings (e.g. `std.raygui.set_style`'s `= c.GuiSetStyle(...)`), so foreign wrappers classify by their C target. Allocation explanations load source-available external facts (`facts.build_facts_with_external_sources`) to resolve statically tracked callbacks forwarded through standard-library sources (e.g. `std.vec.Vec.sort_by` comparator), with closed-world no-target for unobserved external source parameters and target/taint propagation for observed or unknown callbacks. Report paths are deduplicated by allocation-leaf identity and function expansion memoized per symbol (deterministic canonical path order); bounds are 1024 paths / 128 direct sites / depth 16 / 64 gaps / 64 unknown entries and real overflow stays `complete:false` fail-closed. Regression tests: `contract_test.mt` external-policy/shared-classifier and indirect update-loop probe, `explain_test.mt` policy/callback/path-dedupe suite, plus `query_services_test.mt` callback fields/params/events/dyn and unobserved-field refusal.
- **Query/context/impact call resolution (item 2):** statically tracked callable local values, callable fields, parameter transfers, event subscriptions and interface/`dyn` dispatch emit `possible` edges (`callable-local`, `callable-field`, `callable-argument`, `event-dispatch`, `dynamic-dispatch`, `method-candidates`) instead of unresolved placeholders; unresolved callback parameters with zero project call sites, unobserved fields, tainted owners and external plugin callbacks remain fail-closed. `query references`/`callers` baseline coverage improved 39/61→54/61 complete (22→7 `query/indirect-callers-possible` gaps); `impact` improved 22/61→47/61 complete (39→14 `unresolved-call-edges` fallbacks); `context` possible-dynamic-dispatch gaps shrank 19→7 with 1 complete target plus intentional budget/traversal bounds. Remaining 7 caller gaps and 14 impact fallbacks are the exact documented fail-closed roots: four packages carry uncalled public `input_state.InputMap.check_digital` callback parameters (three unresolved indirect calls), and TeaEngine engine/host/boba-bastion/boba-station carry external hot-reload plugin `GameApi`/`GetGameApi` callbacks loaded from a shared library. Query/context/impact project fact edges intentionally exclude standard-library source bodies so their internal placeholders do not fan out project gaps.
- **Revision-mode base failures (item 3):** `mtc impact --since REV` and `verify --changed --since REV` now fail closed predictably when the base revision cannot be analyzed by the current compiler: exit 1, JSON `ok:false`,`complete:false` with normal schema/scope/compiler envelope and `diagnostics[0]` synthetic `impact/base-error` followed by the base compiler diagnostics (project-relative paths, no absolute paths), or human diagnostics; stale base/current snapshots report `impact/stale-snapshot`. The five Session 398 opaque `impact --since HEAD` failures on old sibling HEADs now produce this structured result (`sema/error: unknown attribute 'serializable'` and/or `temp-string-escape`); the 21 clean revision comparisons stay clean. Regression: services smoke `exercise_impact_base_compile_error` covers both impact and verify.
- **Library inspect (item 4):** library packages without an umbrella `<source_root>/<package_name>.mt` load the full active package module set like `query project`/`check` while retaining the selected primary module as `root_module`/`entry`; packages with `[build] entry` or an umbrella keep entry-anchored import-graph semantics. Dogfood changes: TeaEngine/engine 1→37 modules (3→353 declarations), TeaEngine/boba-station 1→46 (7→461), BobaEngine/runtime 11→22 (419→569), BobaEngine/dev 28→43 (871→1202). Regression: `inspect_test.mt` `test_inspect_library_package_without_umbrella_covers_full_module_set`, `tools/inspect_smoke.sh` library package case.
- **Other matrix gaps (item 5):** context budget truncation remains a deterministic output bound (`complete:false` with `budget.truncated/omitted`, possibly empty `coverage_gaps`) and the 512-node/16-depth traversal bound stays fail-closed with `context/traversal-limit`; repair ambiguity remains fail-closed (`repair/ambiguous-target` with deterministic candidates, no plan id until `--select`); `@[no_heap]` remains fail-closed `contract/unknown-effect` on indirect `proc`/callable-field/`dyn`/raw/foreign calls including `while`/`for` update loops (regression in `contract_test.mt`), while `explain allocations` may list possible callback targets as diagnostics; `refactor change-signature`/`move` fail closed on any incoming non-proven call/reference edge (`refactor/unsupported-reference`, no edits), locking the newly resolved possible callback callers of `app.draw` as intentional refusals (regression `test_refactor_signature_and_move_refuse_uncertain_callbacks`); `dyn[...]` interface names canonicalize to their declared name so strict-types diagnostics stop reporting alias-qualified false mismatches (golden diag restored differ=0).
- **Final dogfood battery (33 packages, 61 baseline symbols + 2 newly inspected symbols):** `check`/`inspect`/`query project`/`verify --quick` 33/33 ok; `query symbol`/`callees` 63/63 complete; `references`/`callers` 54/61 baseline complete with 7 fail-closed gaps; `context` 61/61 ok (1 complete, 7 `context/possible-dynamic-dispatch`, 6 `context/traversal-limit`, remaining records budget-truncated at 8192 with empty semantic gaps); `impact` 47/61 complete (14 conservative unresolved-call-edges fallbacks); `explain allocations` 61/61 complete (63/63 with new symbols); `explain ownership`/`dispatch`/`lowering`/`contracts` 63/63 complete; `change-signature` 53/56 baseline previews plus 3 fail-closed `refactor/unsupported-reference` refusals for possible callback callers (old 56/56 became sound refusals); `move` 21 previews + 10 documented refusals (private source deps and uncertain callback references); 21 clean `impact --since HEAD` pipelines and 5 structured base-error results; no timeouts, parse errors or absolute host paths in service JSON (the pre-existing `check` diagnostic absolute-path diagnostic presentation from Session 398 is unchanged).
- **Verification (final tree):** `dev_build` + IR verify; `dev_tests` 38 test file(s), 0 failed; `bootstrap --fast` fixed point (`stage2.c == stage3.c`); `test/mt` 265/0; `strict_c` `-Werror` self-build ok; `golden_cli` 323/323 differ=0; `golden_diag` files=413 changed=113 unrecorded=38 differ=0; `golden_lint` files=510 changed=220 unrecorded=110 differ=0; `golden_format` modes=3 files=719 changed=241 unrecorded=382 differ=0; `format_lint` 1101 files clean; `services_smoke` OK; `inspect_smoke` OK; `docs_smoke` self=ok; `tools_check` rc=0; `guard_tests` 15 runs/0 failures; `refactor_guard --check --strict --ratchet` ok after reviewed baseline refresh (`duplicated_lines` 13041→13354, `total_code` 229530→232875, functions ≥200 78→80, files ≥2000 22→23; test_mt 277 unchanged); `git diff --check` clean.
- **Status:** included in the 0.51.0 release cut and local install (Session 400 below). All remaining gaps are documented fail-closed contracts with regressions, not unexamined gaps.

## Session 400 — 0.51.0 release cut, packaging and local install (2027-01-02)

- **Release:** version `0.51.0` (AI-first compiler-services gap closure and fail-closed contract completion from Sessions 398–399), cut on top of the Session 399 tree; bumped authored `cli_help.VERSION` and help banner plus README/docs/Docker/skill/inspect version references, and re-recorded the 41 version-bearing golden CLI rows (`tools/golden/cli.json`, 323 cases, differ=0; version-only diff verified).
- **Artifact/seed:** `dist/mtc-0.51.0-linux-x86_64.tar.gz` (14,901,656 bytes, sha256 `c2ab1f92c7de19d5ed93016d17042b56e65bedfc3ee55973bc8cb6fc5655038a`); seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (11,215,312 bytes, sha256 `620870276646c8ba78c6adb2d1c064821931322f792ce8dacdee554626149b2c`). `tools/release.sh --version 0.51.0 --refresh-seed --out dist --install` passed clean-path release smoke and installed locally as `mtc 0.51.0` (`~/.local/opt/mtc/0.51.0`, binary matches seed); `--skip-build` repackaging reproduced the same SHA-256; Ubuntu 24.04 and Arch container smokes passed.
- **Verification (0.51.0 seed/stage2):** full `tools/bootstrap.sh` fixed point (`stage2.c == stage3.c`, 38 test file(s), 0 failed) from the refreshed seed; `test/mt` `265 test file(s), 0 failed`; conformance `103/103`; LSP conformance `40/40`; imported bindings `29 verified / changed 0 / new 0`; strict-types census `0 unique warning(s), 0 distinct pair(s)`; `refactor_guard --check --strict --ratchet` ok; `docs_smoke` self=ok; `services_smoke` OK; `inspect_smoke` OK; `reflection_review` 0/26; `split_build` ok (full); `watch_smoke` 100 rebuilds OK; golden CLI `323/323 differ=0`; golden diag/lint/format differ=0; `format_lint` 1101 files clean; `tools_check` tools syntax ok; `guard_tests` 15 runs/0 failures; `dev_build` + `strict_c` `-Werror` ok; `git diff --check` clean. Hosted CI verification follows the release push.
- **Status:** local release cut and local install complete; GitHub release and hosted CI verification follow the push of the release commit and `v0.51.0` tag.
