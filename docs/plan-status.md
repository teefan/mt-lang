# Planning Status

Current project line: **0.51.0, released** (`main`).  The newest tag is
`v0.51.0`; the release archive and checksum are in `dist/`.  The affine,
drop-hook and owned-teardown work is archived on `archive/post-0.18`.

## Authoritative documents

- `docs/language-manual.md` and `README.md` — current language surface.
- `docs/language-design.md` — design direction and non-goals.
- `docs/self-host-plan.md` — compiler status, gates and session ledger; its
  “Status at a glance” table, the 0.26.4 sections, and the 0.28.0 handoff are
  historical; the 0.46.0 ledger section records the AI-first services cut,
  Sessions 389–399 record M5.2, M5.3A, M6 explanations, M5.3–M5.5
  refactoring, M7 behavioral contracts and the 0.50.0 release cut, Sessions 398–399
  record the post-0.50.0 AI-first compiler-services dogfooding and gap closure,
  Session 400 records the 0.51.0 release cut, and `HANDOFF.md` carries the
  0.51.0 release notes (including the 0.50.0, 0.49.0, 0.48.1 and 0.48.0
  release records).
- `docs/refactoring.md` — structural protocol and current baseline.
- `docs/language-audit.md` — historical 0.7.2 audit plus the 0.26.4 update.
- `docs/lsp-enhancement-plan.md` — LSP scope and deliberate skips.
- `docs/plan-status.md` — this file; plan and roadmap status.

## Active work

- **0.51.0 (released, Session 399) — AI-first compiler-services gap closure and fail-closed contract docs:** closed all remaining Session 398 dogfood gaps: audited shared allocation classifier/external-C policy (libc, raylib/raygui, cJSON, zstd, sqlite3, curl, pcre2), foreign mapping unwrapping, standard-library callback resolution for allocation explanations, leaf-deduped/memoized deterministic path reporting, project callback/field/event/dyn query resolution (references/callers 22→7 gaps; impact 39→14), structured `impact/base-error`/stale-snapshot results for uncompilable base revisions, full active module set for library-package `inspect` (TeaEngine/engine 1→37 modules), and documented regressions/contracts for context budget/traversal, repair ambiguity, indirect update-loop `@[no_heap]`, and refactor uncertain callback refusals; final 33-package/61-symbol battery re-run and all tier-1/tier-2 gates verified (dev tests 38/0, bootstrap fixed point, test/mt 265/0, golden CLI 323/323, diag/lint/format differ=0, format_lint 1101 clean, strict_c, services/inspect/docs smokes, refactor guard strict/ratchet with reviewed baseline refresh `duplicated_lines` 13354 / `total_code` 232875). Release artifact `dist/mtc-0.51.0-linux-x86_64.tar.gz` (14,901,656 bytes, sha256 `c2ab1f92c7de19d5ed93016d17042b56e65bedfc3ee55973bc8cb6fc5655038a`), refreshed seed `vendor/bootstrap/linux-x86_64/mtc` (11,215,312 bytes, sha256 `620870276646c8ba78c6adb2d1c064821931322f792ce8dacdee554626149b2c`), tag `v0.51.0`; clean-path release smoke, deterministic repackage, Ubuntu 24.04/Arch container smokes and local install `mtc 0.51.0` passed. See Session 399 in `docs/self-host-plan.md`.

- **0.51.0 (included, Session 398) — AI-first compiler-services dogfooding across Milk Tea projects:** ran the full service surface across 33 packages in 20 sibling checkouts (`inspect`; `query`; `context`; `impact`; `verify`; `repair`; `rename`; `explain allocations|ownership|dispatch|lowering|contracts`; `refactor move`/`change-signature`; tidy formatter; `@[no_heap]` proof), fixed the remaining dogfood findings with regressions (`inspect` library packages/bare attributes/multiline ranges; external system headers; allocation line attribution; reference receiver walking; `refactor move` private member refusal, UTF-8 import scanning and alias shadowing; foreign `c.<target>` allocation classification; UTF-8 tidy byte/character width including two examples and LSP files; baseline refresh `duplicated_lines` 13041 / `total_code` 229530), and recorded honest gaps (external C/indirect-call allocation unknowns; `impact --since HEAD` failing on stale sibling HEADs; library-package inspect covering only the primary module graph). Verified: dev tests 38/0, bootstrap fixed point, `test/mt` 265/0, golden CLI 323/323, golden diag/lint/format differ=0, format_lint 1101 clean, strict_c, services/inspect/docs smokes, strict/ratchet refactor guard. See Session 398 in `docs/self-host-plan.md`.

- **0.50.0 (released) — M7 behavioral contracts: `@[no_heap]` proof and `mtc explain contracts`**: implements the approved design in `docs/behavioral-contracts-design.md` (Option A: slices 1–2 + optional explain contracts) with built-in attribute validation/reflection/inspect metadata, a shared allocation-effect classifier backed by an audited runtime/support helper table, fail-closed lowered-IR proof with bounded deterministic diagnostics and enforcement across `mtc check|build|run|test|lower|emit-c`, and read-only `mtc explain contracts` JSON/human evidence. Adds `contract_test.mt` (11 tests), 16 conformance cases (103/103), 8 new golden CLI cases (323/323), expanded `services_smoke`, and docs updates. Release artifact `dist/mtc-0.50.0-linux-x86_64.tar.gz` (14,822,909 bytes, sha256 `b75ca8cd0e13d479b253e676eb18cee1d67bec4786dcc97439816b7fef6a1633`), refreshed seed `vendor/bootstrap/linux-x86_64/mtc` (11,031,896 bytes, sha256 `dfcd3f05334f162e9a90b8815cada29bbc2ec4de85fc685d948f14c6ccb822ac`), tag `v0.50.0`; clean-path release smoke, deterministic repackage and Ubuntu 24.04/Arch container smokes passed, installed locally as `mtc 0.50.0`. Verified with full bootstrap fixed point (`stage2.c == stage3.c`, 38 test files / 0 failed), `test/mt` 265/0, conformance 103/103, LSP conformance 40/40, golden CLI 323/323, golden diag/lint/format differ=0, docs/services/inspect smokes, bindings 29/0, reflection review 0/26, split_build full, watch_smoke 100 rebuilds, strict types 0, format_lint clean (1101 files), tools/guard tests and the strict/ratchet refactor guard.

- **0.49.0 (released) — M6 explanations and M5.3–M5.5 multi-file refactoring**: ships `mtc explain allocations|ownership|dispatch|lowering` (schema `mtc.explain.v1`, contract `docs/compiler-services.md` §8) and `mtc refactor move` / `mtc refactor change-signature` on the shared multi-file `refactor_transaction` layer (original/candidate SHA-256 plan ids, read-only workspace-overlay validation, exact-byte prewrite checks, safe-writer path-ordered apply, post-write readback verification and rollback; schema `mtc.refactor.v1`, contract §9). Includes native tests (`explain_test.mt`, `refactor_test.mt`), Boba/Workshop explanation dogfood fixes (async-`__resume` and primitive/`str` extension-method linkage), 315 golden CLI cases, and a reviewed ratchet baseline refresh (`total_code` 226379). Release artifact `dist/mtc-0.49.0-linux-x86_64.tar.gz` (14,749,631 bytes, sha256 `df861d063194af2c698d097cae2dc30ccea947ae25ff1cabcaa2068549921160`), refreshed seed `vendor/bootstrap/linux-x86_64/mtc` (10,903,616 bytes, sha256 `0a2b739aa361e779db7d61cf3251b1d70e126133b0225b8021a53f5d0be1d6d4`), tag `v0.49.0`; clean-path release smoke, deterministic repackage and Ubuntu 24.04/Arch container smokes passed, installed locally as `mtc 0.49.0`.

- **0.48.1 (released) — M5.2/M5.3A semantic-service completion**: tag `v0.48.1` at `8c545b74`; release artifact `dist/mtc-0.48.1-linux-x86_64.tar.gz` (14,602,627 bytes, sha256 `e4f2581da0c9ad6d2b5a658676b04ad4931541f9143c29fdb701cbb5ef7d1b39`); seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (sha256 `e1d870413766e5e40a16bdb2d40e901f9ef8965b01784d2209d35bb13358ca49`). Sits on the merged M5.2 local rename origins (`2678c115`) and M5.3A shared read-only local binding discovery (`d7d5f104`, cubic binding-query/flow fixes in `8c545b74`); binding query remains an internal service without a public CLI. See `HANDOFF.md` and `docs/self-host-plan.md` sessions 389+.

- **0.48.0 (released) — M5.1 semantic rename**: merged M5.1 semantic rename to `main` (single-file local `mtc rename` preview/apply + LSP `textDocument/rename`/`prepareRename` sharing the in-memory inspect/validate engine; identity/capture/ambiguous-scope refusals; B7 review closeout). Release `mtc-0.48.0-linux-x86_64.tar.gz` (sha256 `c490e0e66857e23586c5a0c65eaa5fec7f989354b3a161277cf0b0a2f5d11576`), seed refreshed (`vendor/bootstrap/linux-x86_64/mtc`, sha256 `9cfa81ace6d032981c3214799e517641ed86aec9728f492585ce98b6b5076ed9`), tag `v0.48.0`. Release build+smoke passed; strict refactor guard ok; CI format/SDL setup issues fixed.

- **0.47.0 (released) — Clay layout/bindings and reflection target identity**: merged the vendored Clay layout library, `std.clay`/raylib/SDL3 renderers, examples and headless/visual gates, plus the reflection target-identity and constructed-generic identity fixes; post-0.46 LSP leak and query-retry fixes are also on `main`. Release hygiene formatted stale merged sources/fixtures, excluded external reflection review oracles from format/lint, added explicit inline returns, recorded the reviewed Clay CLI output, and refreshed the strict ratchet after reviewed growth. Verified bootstrap fixed point, `test/mt` 265/0, compiler tests 33/0, reflection 114 checks, examples 325/0, strict C, format/lint 1064 clean, golden CLI 300/0, strict refactor guard, release smoke and local install. Tag `v0.47.0`; see `HANDOFF.md` for artifact and seed checksums.

- **Post-0.46.0 fix (session 385) — LSP valgrind leak**: scratch arenas in the formatter/interface digest and the LSP lint pass are now scoped and released, and `render_type` returns an owned `String` that callers release. `valgrind_lsp` passes with 0 memory errors and 1,720 bytes definitely lost against the unchanged 16 KiB budget (was 512,544). Verified with dev tests 33/0, bootstrap fixed point, strict C, `test/mt` 250/0, LSP conformance 40/40, soak and the strict/ratchet refactor guard (reviewed baseline refresh). See Session 385 in `docs/self-host-plan.md` and `HANDOFF.md`.
- **0.46.0 (released, sessions 374–384) — AI-first compiler services, repair and discovery**: machine-readable `query` (`symbol`, `references`, `project`, `callers`, `callees`, `implementations`), `context`, `impact` and `verify` compiler services over one package snapshot with deterministic JSON/human contracts, bounded UTF-8 output, honest omission/coverage gaps and replayable structured retry `argv`; conservative single-edit `repair` preview/apply for `prefer-let` with analyzer binding evidence, stale-plan validation and safe atomic writes; canonical/tidy formatter stabilization (width-72 convergence, validated output) and normalized ancestor config discovery; shared safe-writer policy refusing symlinks/special files, multiply linked files and read-only targets across lint fix, repair and format. Release artifact `dist/mtc-0.46.0-linux-x86_64.tar.gz` (14,226,849 bytes, sha256 `964591f6ee2e830b69b69c2e2835b6fc7620e6da5520141b0e9cfbfa4fcdaa06`), seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (10,084,264 bytes, sha256 `8f249ebcf366a229013b0a32caed6bd64e3d8d478a571d682a6b7b90edc91c16`), tag `v0.46.0`, installed locally as `mtc 0.46.0`. Verified with bootstrap fixed point, `test/mt` 250/0, compiler tests 33/0, conformance 87/87, LSP conformance 40/40, strict-types 0, inspect smoke, golden CLI 300/300 (28 version rows re-recorded), golden diag/lint/format differ=0, format_lint 1046 clean, docs_smoke, services_smoke, split_build full, strict/ratchet refactor guard, soak, deterministic repackaging, and clean-path/Ubuntu 24.04/Arch container release smokes; `valgrind_lsp` remains the known pre-existing failing meter (512,544 bytes definitely lost, 0 memory errors). See Sessions 374–384 in `docs/self-host-plan.md` and `HANDOFF.md`.
- **0.45.0 (released, sessions 371–373) — Windows x86_64 target and bindings**: `--platform windows` cross-builds static PE executables with MinGW-w64 (`x86_64-w64-mingw32-gcc`) for console and raylib apps; portable heap/thread/env/crypto/TLS/net support, Windows ROOT-store or `SSL_CERT_FILE`/`SSL_CERT_DIR` CA loading, and Windows macro hygiene let `std.fs`/process/env/time/thread/sync/async/net, HTTP(S), crypto, JSON and raylib work under Wine 10 and Steam Proton 10.0. Windows vendored builds and system link flags cover libuv, raylib/raygui/raymath/rlgl/rpng/rres, cgltf, stb_*, miniaudio, Box2D, Box3D, Flecs, PCRE2 (`PCRE2_STATIC`), SQLite, GLFW + `std.gl`, SDL3, cJSON and Tracy; `std.gl` defines only the loader family in use and rpng/rres enable their header implementations. Windows build hosts, `std.c.zlib`/`std.gzip`, and unbundled external bindings (`curl`, `enet`, `zstd`, `steamworks`, `stable_diffusion`) remain out of scope/unverified. Release artifact `dist/mtc-0.45.0-linux-x86_64.tar.gz` (13,796,169 bytes, sha256 `56728e3f282043b540f66fbab36b4cc9a59669dad44ffb43845bd7745f191fc8`), seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (9,122,432 bytes, sha256 `6a7f8f95e937c0e9278513a22e7a3f30521fbba1b13c5d88fb5dde10c6d39bba`), tag `v0.45.0`, installed locally as `mtc 0.45.0`. Verified with Wine/Proton runtime and Windows PE binding smokes, bootstrap fixed point, `test/mt` 250/0, compiler tests 30/0, conformance 87/87, strict-types 0, inspect smoke, golden CLI 292/292 (20 version rows re-recorded), golden diag/lint/format differ=0, format_lint 1018 clean, docs_smoke, split_build full, strict/ratchet refactor guard, deterministic repackaging, clean-path and Ubuntu 24.04/Arch container release smokes. See Sessions 371–373 in `docs/self-host-plan.md` and `HANDOFF.md`.
- **0.44.0 (released, sessions 364–370) — Android APK/AAB target (Phases 1–9)**: first-class `--platform android` builds console APKs/AABs and raylib native-shell APKs/AABs via NDK/SDK build-tools directly; vendored libuv/raylib cross-build per ABI+min_sdk+NDK identity enables `std.fs`/thread/sync/async/process/net; digest-stamped atomic asset extraction, live stdout/stderr streaming and `MTAPP_CRASH` logcat routing in both shells, lifecycle-safe console worker/transcript reuse across Activity recreation, config-change/launcher-icon manifest support, `std.android` platform APIs (logcat/device info/runtime permissions/toast), release/debug signing validated before cache lookup, manifest permission/package validation, 16 KB alignment, staged atomic APK/`.idsig` publishing, NDK-keyed vendored archives, numeric tool version selection with build-tools >= 35.0.0, Android-aware APK caching, `mtc run` deploy/argument forwarding, `mtc watch --platform android` atomic rebuilds, `.idsig`-aware `--clean`, ABI-aware `inspect`, and the expanded console+native `android_smoke` gate are implemented; Phase 7 adds the Android durable POSIX filesystem/locks, self-contained crypto (SHA-256/HMAC/random), vendored mbedTLS-backed TLS/HTTP(S) with CA verification, NDK zlib/gzip, and vendored SQLite runtime support matrix with on-device smoke coverage; Phase 8 adds multi-ABI APK/AAB builds (`abi = [...]`, `format = "aab"`, `--aab`), Play-oriented manifest controls (`orientation`, OpenGL ES 2.0 feature, `extractNativeLibs="false"`), protobuf App Bundle packaging with 16 KB-aligned native-library `BundleConfig.pb` and `jarsigner` release signing/verification, and full raylib media codec parity (images, TTF/FNT/BDF, WAV/OGG/MP3/QOA/FLAC/XM/MOD) with on-device texture/audio smoke checks; Phase 9 adds Android ports of PCRE2, cJSON (also enabling legacy `std.json`), Flecs, Box2D, Box3D, and miniaudio with on-device smoke checks; CI gains an Android SDK/NDK job. Release artifact `dist/mtc-0.44.0-linux-x86_64.tar.gz` (13,780,585 bytes, sha256 `11bfaf697c8a58d89f3162495bf30817aaced414fcc90e6151bf002338a55fd0`), seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (9,092,088 bytes, sha256 `394d7da2738e3238278dabf4d5a8f30dbde5277edbd1c1a8d25b8cb9c45eeab1`), tag `v0.44.0`, installed locally as `mtc 0.44.0`. Verified on an Android 14 x86_64 emulator (console/native runtime matrices, Phase 7 crypto/gzip/durable/SQLite/HTTPS, native raylib window/texture/audio media checks, Phase 9 binding checks, streaming, crash logcat, asset-cache reuse, lifecycle recreation, release signing, multi-ABI/AAB bundletool validation, cache hit/invalidation, clean) plus arm64 tetris APK verification; bootstrap fixed point, `test/mt` 250/0, compiler tests 30/0, golden CLI 292/292 (20 version rows re-recorded), golden diag/lint/format 0 differences, strict/ratchet refactor guard (reviewed baseline refresh), `format_lint` 1011 files, `watch_smoke`, strict C, strict types, conformance, split build, and examples pass. Linux/macOS hosts are supported (Windows diagnosed as unsupported); unported external bindings (`std.c.glfw`, `std.c.sdl3`, `std.c.curl`, `std.c.enet`, `std.c.zstd`, `std.c.tracy`, `std.c.steamworks`, `std.c.stable_diffusion`) remain out of scope. Deterministic repackaging matched; clean-path and Ubuntu 24.04/Arch container release smokes passed; arm64 tetris APK rebuilt with 0.44.0 verifies with `apksigner`/`zipalign`. See Sessions 364–370 in `docs/self-host-plan.md`.
- **0.43.0 (released, sessions 362–363) — compiler/CLI assignment A–D**: completed typed save limit symmetry and explicit limits (`std.json.strict`/`codec`), resolved compile-time type identity comparisons, shared attribute range validation across semantic/reflection/inspect, portable schema-3 package locks with legacy migration, unified check/build/inspect package+platform resolution, pure `mtc run` stdout with stderr build chatter, supervised/restartable watch with atomic outputs and debug metadata, unified help/completions/nested help/package-root defaults, and offline deterministic `new`/`init` templates (`app`, `empty`, `lib`, `cli`, `game2d`) with validation, exclusive creation and rollback. Release artifact `dist/mtc-0.43.0-linux-x86_64.tar.gz` (13,655,453 bytes, sha256 `6b0ac5ab1837e6a0adb5b2758415da8db1833375b42f88b1b7d82a802f7be523`), seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,808,672 bytes, sha256 `749faf9fc6e145948e64ce532eb90c799e33ad279892997f4a9bd5677bddb09e`), tag `v0.43.0`, installed locally as `mtc 0.43.0`. Verification: bootstrap fixed point with refreshed seed, `test/mt` 249/249, projects 30/30, conformance 87/87, strict-types 0, golden CLI 292/292 (20 version rows re-recorded), diag/lint/format differ=0, format_lint 1005 clean, refactor guard strict ratchet (reviewed baseline refresh), strict C, split build, examples 320/320, LSP 40/40, watch_smoke soak+supervision, runtime/game/audio smokes, installed-style template smoke, Boba inspection 15/15, inspect smoke, deterministic release packaging, clean-path and Ubuntu 24.04/Arch container release smokes. Audit probe 10/10; original mt042-review 4/5 groups with documented A1 default-limit policy difference. See Sessions 362–363 in `docs/self-host-plan.md` and `HANDOFF.md`; `main`, tag and GitHub release published.
- **0.42.0 (released, sessions 356–361) — live inspection, strict JSON, durable filesystem and typed JSON**: all four implementation milestones are merged to `main` and released.  `mtc inspect` emits deterministic `mtc.inspect.v1`; `std.json.strict` provides exact/cleanup-safe strict JSON; `std.fs.durable` provides durable atomic replacement/writes/locks; `std.json.codec` provides typed reflection-based serialization; Boba has the adapter/staged migration paths and local same-host M5 measurements found no material regressions.  Release artifact `dist/mtc-0.42.0-linux-x86_64.tar.gz` (13,609,000 bytes, sha256 `349f218b07fb2aebd5f230667b95fdd0d8ad1f6840420b92a5e771f302fbe9e1`), seed refreshed (8,704,504 bytes, sha256 `395e5fa53b20f1accc0093dd061ba00580fba1163a09358c7f5a64c9e0a5fa7b`), tag `v0.42.0`, installed locally as `mtc 0.42.0`.  Verification: 248/248 `test/mt`, 29/29 projects, inspect smoke, conformance 87/87, strict-types 0, golden oracles differ 0, format_lint 1002 clean, refactor guard ok, bootstrap fixed point with refreshed seed, deterministic release packaging.  See Session 361 in `docs/self-host-plan.md` and `docs/handoff-m5.md`; hosted CI triggers on the main push.
- **History (`work/mtc-inspect-boba`, session 360) — Milestone 5 measurements and close-out**: same-host baseline (`mtc 0.41.0` control binary) vs fresh release-profile M4 candidate compiler measurements on the v0.41.0 compiler-source workload and Boba downstream workload: cold/warm/incremental build times and peak RSS, generated C/executable sizes, Boba CLI/runner/scenario/runtime-probe benchmarks, Valgrind leak checks, and deterministic output comparisons.  Normalized generated C trees and generated Boba artifacts/scenario outputs are byte-identical; the initial noisy runtime metric was rechecked with additional paired samples; no material regressions found (+0.1–0.6% RSS on CLI builds, +1.7% on runner, candidate compiler binary +2.47% from inspect modules).  All five milestones implemented locally; hosted CI remains unrun pending maintainer push/vars.  See Session 360 in `docs/self-host-plan.md`, `docs/handoff-m5.md`, and `BobaEngine/docs/handoff-m5.md`.
- **History (`work/mtc-inspect-boba`, session 359) — typed JSON serialization**: `std.json.codec` adds explicit composable `Codec[T]` encode/decode over `std.json.strict` with owned strings, options/vectors, reflection-based struct/enum codecs, tagged variants and custom codec callbacks.  Policies cover unknown/missing fields, rename, defaults and skipped fields; precise error paths/range checks, partial-failure cleanup and input-release ownership are tested under ASan/LSan.  Boba staged `ResolvedResource` transfer + Boba-owned `FieldValue` wire codec passes 3/3 normal and sanitize cases and pinned verification stays green; save versions/migrations remain in Boba and the 0.41.0 pin is unchanged.  See Session 359 in `docs/self-host-plan.md`, `docs/handoff-m4.md`, and `BobaEngine/docs/typed-json.md`.  Hosted CI remains unrun.
- **History (`work/mtc-inspect-boba`, session 358) — durable filesystem and advisory locks**: `std.fs.durable` adds exclusive-temp atomic replacement with durable/uncertain status outcomes, durable writes, directory sync/creation, blocking/nonblocking shared/exclusive `flock` locks with explicit release, generic stage hooks and explicit unsupported fallback on non-Linux.  Compiler `package.lock` writer migrated to it; MTLang tests/smoke cover injected before/after-rename failures, cleanup, contention, process exit and concurrent readers/writers.  Boba candidate `io_util` adapter/full-verification migration script passes the entire Boba pinned suite including M4.3 crash matrix, reader isolation, retries, sanitizer and Valgrind checks while preserving 0.41.0 default compatibility.  See Session 358 in `docs/self-host-plan.md`, `docs/handoff-m3.md`, and `BobaEngine/docs/durable-fs.md`.  Hosted CI remains unrun.
- **History (`work/mtc-inspect-boba`, session 357) — native strict JSON and numeric fidelity**: `std.json.strict` adds exact int64/binary64 parsing, decoded duplicate-key rejection, UTF-8/surrogate/NUL/escape/limit validation with structured locations, cleanup, deterministic compact/pretty rendering with O(n log n) key sorting and locale-independent shortest round-trip floats; existing `std.json`/`std.fmt` consumers keep their behavior.  Boba fixed its JSON backend (numeric fidelity, nested render validation, O(1) duplicate map, merge-sort keys, 7 tests), audited snapshots/journals/generated hashes and added the validated shared-backend candidate adapter/migration script (44 fixtures, shared-backed suites + Valgrind + Workshop scenario).  See Session 357 in `docs/self-host-plan.md`, `docs/handoff-m2.md`, and `BobaEngine/docs/json.md`.  Hosted CI remains unrun; pinned toolchain remains 0.41.0.
- **History (`work/mtc-inspect-boba`, session 356) — machine-readable compiler inspection and Boba live integration**: `mtc inspect PATH|PACKAGE --format json` emits deterministic neutral `mtc.inspect.v1` (modules/declarations, structured types, validated typed attributes, docs, relative paths/ranges) on the checked program without lowering/running/writing user artifacts; focused tests 5/5, smoke and all compiler gates green.  Downstream `tools/boba_inspect_ci.sh` builds/verifies a candidate compiler and runs Boba commit `34e8f5e36873ab6ed6ef6dd4ce6ed9fa6d7f99c5` live generation/runner integration (all 15 evidence lines local); hosted workflow `.github/workflows/boba-inspect.yml` is gated/unrun pending maintainer push and variable setup.  See Session 356 in `docs/self-host-plan.md` and `docs/handoff-m1.md`; released pin remains 0.41.0.
- **0.41.0 (sessions 346–351) — second overhaul and mandatory text ownership**:
  scratch lifetime tokens, normal native `main`/worker teardown, statement-
  scoped compiler-temporary formatting and incremental invalidation, async
  task-root closure ownership, target-aware layout; mandatory
  `error[temp-string-escape]`, removed implicit formatted-local retention,
  explicit `string.String`/caller-owned persistent text, and clean loop-hint
  inventory across compiler, examples, stress and tools.  Artifact
  `dist/mtc-0.41.0-linux-x86_64.tar.gz` (13,457,890 bytes, sha256
  `07fee49c51716ba68406af9455acd0ece48dc05e0a52570e0dfebd11ec3a7ca5`);
  seed `vendor/bootstrap/linux-x86_64/mtc` (8,494,488 bytes, sha256
  `6899e759ca4fa62fc72ed1b8f0575600881dc29dab8865b4972da9854fdb4ff5`);
  golden_cli 285/285 (20 version-bearing rows re-recorded); deterministic
  packaging, release smoke and Ubuntu 24.04/Arch container smokes green;
  installed locally as `mtc 0.41.0`; tagged `v0.41.0`.  Verification:
  bootstrap fixed point with refreshed seed, `test/mt` 245/0, projects 28/0,
  conformance 87/87, strict-types 0, split-build full, golden oracles
  differ=0, format_lint 983 clean, tools gate green, tetris smoke ok.  See
  Sessions 346–351 in `docs/self-host-plan.md` and `docs/text-ownership-design.md`.
- **0.40.0 (session 345) — foundation overhaul**: hardened compiler, stdlib
  and tooling without starting M4: control-flow, defer/error and ownership
  fixes; immutable destructured `let` and stricter `char`/`proc`/`fn`
  conversions (migration in `docs/migration-guide.md`); stdlib bug fixes;
  diagnostic spans/messages and parser EOF recovery; path-qualified,
  compiler/platform/dependency-validated `.mti` cache with canonical
  cycle-member digests; build-cache header/sanitizer/platform keys and
  incremental body-edit fix; API/text/benchmark docs.  Artifact
  `dist/mtc-0.40.0-linux-x86_64.tar.gz` (13,389,598 bytes, sha256
  `a509a5d185f1ae3512aa4ad43effcdfe33e748e89fd6f975aee0436910fa8571`);
  seed refreshed at `vendor/bootstrap/linux-x86_64/mtc` (8,384,848 bytes,
  sha256 `bd583625fed924e535337c39b6a4f6388ab8dc7a58aa2585bdc7c7cf000ed3ed`);
  golden_cli 285/285; release smoke and local install green; tagged
  `v0.40.0`.  Verification: bootstrap fixed point holds (including with
  refreshed seed), `test/mt` 239/0, projects 28/0, conformance 83/83,
  strict-types 0, LSP 40/40, split/watch/wasm smokes ok, golden oracles
  differ=0, format_lint clean, examples 320/0, docs/tool smokes ok.  Known
  pre-existing host failure: `async_network_lobby` UDP broadcast discovery;
  Windows and browser UI WASM remain unverified locally.  See Session 345 in
  `docs/self-host-plan.md` and `docs/performance.md` §8.
- **0.38.0 (session 341) — native developer tools and Ruby removal**: all
  remaining harnesses (golden CLI, structural guard + tests, LSP/DAP drivers,
  split/watch/docs/wasm smokes) are native `tools/mtc-tools` commands built
  from the verified stage0 seed; every tracked `.rb` file and the Ruby CI
  package install were removed.  The archived Ruby host tag is provenance
  only.  Artifact `dist/mtc-0.38.0-linux-x86_64.tar.gz` (13,526,396 bytes,
  sha256 `e742a1380ec18b9060b3f7d747eecad77dea39febca24b82e80a2f4c118c1e18`), seed `vendor/bootstrap/linux-x86_64/mtc`
  (8,363,864 bytes, sha256 `a5f7de19081a7f36a9ade67ea3da2ca0146ffef62258eb00181b1c0a5ea0b9ac`); deterministic packaging, release
  smoke, Ubuntu 24.04/Arch container smokes, and local install are green;
  tagged **v0.38.0**.  See Session 341 in `docs/self-host-plan.md`.
- **Native developer tools; Ruby removed (session 341)**: all remaining
  harnesses (golden CLI, structural guard + tests, LSP/DAP drivers, split/watch/
  docs/wasm smokes) are native `tools/mtc-tools` commands built from the
  verified stage0 seed; every tracked `.rb` file and the Ruby CI package
  install were removed.  The archived Ruby host tag is provenance only.
- **Parity terminology retired (session 340)**: golden harnesses renamed to
  `tools/mtc-tools golden_{cli,diag,lint,format}`, the host-shaped `lsp_parity` tool
  replaced by the self-only `tools/mtc-tools lsp_snapshot`, and live docs/AGENTS/CI/
  gates now describe golden replay, spec conformance, and build-mode
  equivalence rather than comparison to the archived Ruby host.  Historical
  session records remain unchanged.
- **0.37.0 (session 339) — thread-local scratch allocator and
  `temp-string-escape` lint**: replaced the fixed 256 KiB `str + str` scratch
  buffer with the block-growing thread-local allocator exposed as
  `std.mem.scratch` (`mark`/`reset`/`release`, byte/typed allocation), routed
  direct statement-scoped `f"..."` temporaries through it, and added the
  `temp-string-escape` lint rule for escaping temporary views and loop
  temporaries.  State is emitted once per program across single-file, split,
  and `--shared-runtime` builds.  Added `test/mt/mem_scratch_test.mt`, updated
  string/lowering/linter tests, docs/manual/README/site/catalog, touched
  golden rows, split-build assertions, and the reviewed refactor baseline.
  Artifact `dist/mtc-0.37.0-linux-x86_64.tar.gz` (13,520,868 bytes, sha256
  `455dc405cd32cdc5611d9a86ceb027661947a0f97596b485a977850d5fd287a4`), seed
  `vendor/bootstrap/linux-x86_64/mtc` (8,363,864 bytes, sha256
  `c2c9833b3b134735bb4ffac2f4e08b214db0e25fb4c9e5b7c63fdc1597cfa686`),
  deterministic packaging, release smoke, Ubuntu 24.04/Arch container smokes,
  and local install green; tagged **v0.37.0**.  Verification: dev build,
  bootstrap fixed point, compiler suite 27/0, `test/mt` 220/0,
  `split_build --quick`, golden CLI 272/272 (20 version-bearing rows
  re-recorded), diag/lint/format differ=0, `format_lint` clean, `strict_c`,
  and strict refactor guard.  See Session 339 in `docs/self-host-plan.md`.
- **Examples language-surface refresh (session 338)**: audited all 320 examples
  against the current compiler/manual.  The raylib/sdl3/box2d/box3d ports were
  already current; modernized the canonical top-level examples —
  `language_baseline.mt` (fixed stale prose and duplicate §29/§30 markers,
  wired every demo into `main`, added const storage/`const_span`, low-level &
  data attributes, `external var`, `asm`/volatile/`assert`/`expect`/
  `move_value`, generic methods/constraints/visibility/const methods, format
  hooks & direct sinks, `Task[void]`/`event.wait`/stateful subscribe, extended
  atomic/SIMD operators, named-constant match, `try` statements/nested try,
  named tuples/enumerate/parenthesized literals, transparent destructuring,
  and the explicit `own[T]` lifecycle), `memory_stress_test.mt`,
  `string_test.mt`, `option_and_result_surface.mt`, `reflection_advanced.mt`,
  `integration_test.mt`, `nullable_and_variant_test.mt`, `comptime.mt`,
  `nested_struct_stress_test.mt`, `async_stress_test.mt`, and
  `data_structures.mt`.  Updated stale gate labels/comments, the Neovim hover
  line pin, and README drift (enumerate-for, `move_value`,
  `ser.serializable`).  Verification: examples 320/0; all modified examples
  build and run exit 0; format_lint clean (915 files); strict-types 0;
  `test/mt` 219/0; docs smoke; golden CLI 272/272 and diag/lint/format
  differ=0; refactor guard; box2d/sdcpp/gen_editor/tetris/packed_assets/
  hot_reload/audio_bank/assets_cook/ecs_audio_assets smokes green;
  `async_stress_test` 32/32 (the host-only `async_network_lobby` UDP broadcast
  caveat remains).
- **0.36.0 (session 337) — remove `std.engine` from `std`**: deleted the
  23-module engine tree, its 18 tests, audio fixtures, 13 examples,
  `docs/engine.md`, and the engine-only `std.shadercross`
  binding/toolchain/vendored wiring; restored `std.audio`, `std.input`,
  `std.string`, `std.asset_pack`, `std.image`, and `std.linear_algebra` to
  their pre-engine APIs.  Kept correctness fixes in retained code
  (cross-module default-enum lowering, `Mixer.play` priority guard,
  `stb_vorbis` split-build guard, `cgltf` implementation flag) and includes
  the 0.35.1–0.35.3 patch work.  Artifact
  `dist/mtc-0.36.0-linux-x86_64.tar.gz` (13,492,175 bytes, sha256
  `e906ec71729ec08535763b5f2cdaf85b8a4e0b664c3216564ebb8edcbcde65cb`)
  passed release smoke, deterministic packaging, and the Ubuntu 24.04/Arch
  container smokes, and is tagged **v0.36.0**.  Version 0.36.0; docs, CLI
  oracle (20 version-bearing rows), refactor guard, and bootstrap seed
  updated; installed locally as `mtc 0.36.0`.  See Session 337 in
  `docs/self-host-plan.md`.
- **0.35.3 (session 328)**: patch release for the SqlTea/LogTea/ArchiveTea
  and compiler-probes dogfooding findings.  Fixes `fn(...)` function returns
  emitting invalid C declarators, nested `try` expressions in arbitrary
  positions (hoisted guards, lazy statement expressions, C if/return/block
  rendering), and `Result` error types captured by another import's same-named
  `Error` during `qualify_type`.  `std.sqlite3` gains `sqlite3_destructor_type`,
  `bind_zeroblob`/`bind_zeroblob64`, and nullable destructor/blob parameters;
  `std.tar` gains validated `parse_archive`/`Entry`/`Listing` and
  `extract_report` dry-run/collision/unsupported reporting; `std.zstd` becomes
  a hand-written facade with `compress_bytes`/multi-frame `decompress_bytes`;
  `std.gzip` accepts `const_span` inputs; `std.fs` adds `append_text`/
  `append_bytes`; `RingBuffer.push` returns the evicted element.  Artifact
  `dist/mtc-0.35.3-linux-x86_64.tar.gz` (13,584,107 bytes, sha256
  `7ff9427879d632382fa379d7bbe56fd2f965850242099e284e95b3fec504fe87`) passed
  release smoke and is tagged **v0.35.3**.  Version 0.35.3; docs, CLI oracle,
  refactor baseline, and bootstrap seed updated.
- **0.35.2 (session 326)**: patch release for the NetTea HTTP/API-workbench
  dogfooding findings.  Variant-arm constructors (`V.arm(x = ...)`,
  `Option[T].some(value = ...)`, imported arms) now validate named payload
  fields (required names, duplicate/unknown fields, and types after generic
  substitution) instead of passing `check` and failing in generated C.
  `std.http` post/put/patch and `std.oauth2` token requests build mutable
  `bytes.Bytes` body spans.  f-string interpolation rejects aggregate,
  container, nullable, and function types unless the value type implements the
  `format_len`/`append_format` hook pair.  Generic `T = void` return lowering
  evaluates `return void_expr()` before defers instead of emitting a `void`
  temp, and direct `Task[T]` arguments to `proc() -> Task[T]` roots are
  explicitly compatible (no strict-types warning on `aio.run(async_void())`).
  Artifact `dist/mtc-0.35.2-linux-x86_64.tar.gz` (13,544,816 bytes, sha256
  `b794be9556d8ef9d0867232c2858c7594e3db24c71cf52fe48ff5ec1c8eb8d4b`) passed
  release smoke and is tagged as **v0.35.2**.  Version 0.35.2; docs,
  CLI/format oracles, refactor guard, and bootstrap seed updated.
- **0.35.1 (session 323)**: patch release for the 0.35.0 pin/dogfooding
  findings.  Declaration parameter rendering preserves `= default`
  expressions so serialized `.mti` interface sources and independent
  per-module lowering fill omitted arguments (TopTea failed to compile in
  default object mode).  `std.c.stb_truetype` always emits
  `-DSTB_TRUETYPE_IMPLEMENTATION` (raylib's copy is `STBTT_STATIC`),
  `std.c.stb_rect_pack` emits `-DSTB_RECT_PACK_IMPLEMENTATION` without raylib,
  and raw `stb_truetype` links libm, resolving FontTea F1.  Object/binary/
  unit-source/interface cache writes are atomic via unique sibling temp files
  and rename (plus already-valid object-store skip), fixing truncated-object
  link failures from concurrent builds sharing a cache.  Artifact
  `dist/mtc-0.35.1-linux-x86_64.tar.gz` (13,531,761 bytes, sha256
  `dcba636eba2149b627a21d38b0b71944e6b54bf60661298907de7cf18b0d49c8`)
  passed release smoke and is tagged as **v0.35.1**.  Version 0.35.1; docs,
  CLI/format oracles, refactor guard, and bootstrap seed updated.
- **0.35.0 (session 322)**: cc-style module compilation and incremental build
  cache release bundling the post-0.34.8 work through session 321, plus the
  release-build interface layout lifetime fix, watch-loop memory fixes, and
  vendored-build path/CI dependency fixes.  Native/WASM builds default to
  self-contained per-module C units and per-TU objects (no shared generated
  header/data unit); `--kind static|shared` library ABI/visibility, serialized
  `.mti` interfaces, independent per-module lowering, `.mti` frontend and
  persistent unit-source caches, generic/opaque interface layouts, extended
  `--shared-runtime` helper deduplication, and `--explain` build plans are
  included.  That release also bundled `std.engine` Phases 0-6 (SDL3-backed
  window/input/events/2D/3D/audio/shadercross), which were removed from the
  tree after 0.35.3 (Session 337), plus data attributes/external vars/no-main
  freestanding OS support, and the QEMU smoke fixture.  Artifact
  `dist/mtc-0.35.0-linux-x86_64.tar.gz` (13,531,082 bytes, sha256
  `5aae2c1433008f7289ec353080479fdb3a15ae3b7d7aa8ee860ce4f9f240b926`)
  passed release smoke and is tagged as **v0.35.0**.  Version 0.35.0; docs,
  CLI/format/lint oracles, refactor guard, and bootstrap seed updated.
- **Build-plan introspection and incremental cache fixes (session 321)**:
  added `mtc build --explain` (also forwarded by `mtc watch --explain`), which
  prints a line-oriented per-unit plan to stdout: a mode/kind/runtime/cache
  header, per-unit `frontend=mti|source lowering=interface|full
  unit-c=hit|miss object=hit|miss`, an optional shared-runtime object line, and
  object totals; single-file builds report `binary-cache=hit|miss|off` and
  discarded retry attempts print nothing.  Fixed serialized interface source
  hashing in the lowering driver (was double-hashing the stored source hash, so
  fresh builds never actually loaded `.mti` declarations), recorded empty
  unit-source markers for modules with no translation unit (preludes), and
  added a full-source retry when an interface-loaded module newly produces a
  unit, so cache-enabled builds now reuse `.mti` frontend surfaces and skip
  lowering for unchanged modules as intended.  Extended `tools/mtc-tools split_build`
  and `tools/mtc-tools watch_smoke` to assert plan lines and cache transitions; updated
  help/usage, golden CLI, README, build guide, and performance notes.
- **cc-style incremental frontend/unit caches and shared helpers (session 320)**:
  added `.mti`-backed fresh-process frontend loading: on cache-enabled builds
  `mtc build` loads unchanged dependency modules from their serialized
  interface declaration source instead of parsing/checking full implementation
  bodies (`check_program_with_interface_cache`, per-module `source_hash`,
  `interface_only`, path/source validation, and format-sink preservation).
  Added a persistent per-module generated-C unit cache under
  `<cache root>/unit-sources/` keyed by compiler identity, build config,
  includes, interface digests, module path, and original source hash; body-only
  edits reuse cached unit C for unchanged modules, record symbol/parallel
  metadata, validate against the freshly lowered hybrid IR (falling back to a
  full reload/rebuild on missing or colliding symbols), seed public APIs of
  changed modules for hybrid reachability, and include placeholder unit views
  for cached modules outside that reachability walk.  Extended `--shared-runtime` beyond
  the four core helpers with string slice (`mt_str_slice`), all format-string
  helpers, async memory, builtin callbacks, foreign-cstr temporaries,
  entry-argv helpers, string equality (`mt_str_equal`), and parallel/task
  helpers (with cached parallel requirements propagated to runtime/link
  flags).  Interface layout metadata now specializes concrete generic
  structs/prelude Option/Result and generic variants (including nested type
  arguments) and treats opaque declarations as pointer-sized fields.  Added
  loader/unit-cache/metadata tests to
  `projects/mtc/test/interface_test.mt`, extended
  `tools/mtc-tools split_build` shared-runtime coverage for extended helper families,
  and made `compiler_identity` process-memoized so watch rebuilds stay flat.
  Fresh builds also fall back cleanly to full loading when a cached interface
  has no persisted unit source.
- **cc-style interfaces and per-module lowering (session 319)**: added
  serialized per-module `.mti` interfaces under the cache root (`interfaces/`)
  carrying canonical declaration source (ordinary runtime bodies stubbed,
  generic/comptime bodies retained), ABI signatures, constants, computed
  struct/union/variant layouts with field offsets, and dependency hashes.
  `mtc.loader.interface` plus `interface_store` parse/check/write them
  atomically; build lowering (`lower_checked_with_interfaces`) re-checks the
  interface sources into dependency views and lowers each module independently
  against those views (including program-wide returns/async tables from the
  interface set) while preserving whole-program output.  `ModuleCache` now
  snapshots dependency interface digests instead of only raw analysis versions,
  so body-only dependency edits keep dependents cached.  Native and WASM builds
  default to module objects; WASM compiles every unit with `emcc -c` and links
  the objects, and `--shared-runtime` optionally moves the core runtime helpers
  into one shared runtime object.  Added `projects/mtc/test/interface_test.mt`
  (roundtrip ABI/layout/body checks, digest invalidation, store I/O, standalone
  interface check, whole-vs-independent lowering equivalence), extended
  `tools/mtc-tools split_build` with shared-runtime checks, and re-recorded CLI
  golden/help for the new flag.
- **cc-style default object mode and library ABI (session 318)**: native
  `build`/`run`/`watch` now default to module-object compilation (`--split`);
  `--single-file` selects the monolithic fixed-point/reference/WASM path, and
  bootstrap stages pass it explicitly.  `ir.Constant`/`ir.Global` carry
  `public_export`: library builds retain and externally define public
  functions, constants, and variables; shared builds hide non-public helpers,
  data, and attributed private symbols (public and `@[export]` stay visible).
  `--keep-c` writes a unit tree by default or one C file with `--single-file`.
  CLI help/golden, bootstrap docs, QEMU/watch/split harnesses, and C-backend
  tests updated for the new default and shared-library symbol table.
- **cc-style module units (session 317)**: `--split` now emits one
  self-contained C translation unit per owning module with no shared generated
  header or data unit.  Each unit carries only its closed declaration/type set;
  attributed constants/globals are defined once in their owning unit and
  declared `extern` (or copied as TU-local `static const`) in consumers; root
  module units receive binding-implementation defines.  Per-TU cache keys are
  unit-source based, so private/body edits rebuild one unit and public
  signature/layout edits rebuild only referencing units.  `--kind static` and
  `--kind shared` work with `--split`; library builds retain all `public`
  functions.  Compiler tests cover unit closure, data ownership, library
  retention, and cache isolation; QEMU split boots pass GCC/Clang,
  release/debug, KVM/TCG.
- **Post-0.34.8 OS compiler work (session 316)**: module `var`/`const`
  low-level data attributes (`@[section]`, `@[align]`, `@[used]`, `@[export]`,
  `@[link_name]`) with C aliases and single-copy `--split` attributed
  constants; `@[used]` on functions; ordinary-module `external var name: T
  [= c"symbol"]` for C globals and linker symbols (same/cross-module reads,
  writes, and addresses); freestanding builds no longer require a hosted C
  `main`; committed `test/os/qemu-kernel` fixture + `tools/qemu_os_smoke.sh`
  reproducibly boot a no-main 64-bit kernel under QEMU/KVM (or TCG) using Milk
  Tea-owned page tables/stack and linker symbols, GCC/Clang, release/debug, and
  `--split`.
- **0.34.8 (session 315)**: second OS/kernel support release from session 314.
  Adds the `x86_64-unknown-none` target profile (`--target TARGET` and
  package.toml `[build] target`, implying freestanding and `-mno-red-zone`),
  exported C symbol attributes `@[export]` and `@[link_name("...")]` for
  top-level functions, and freestanding C generation defaults (trap-only
  `mt_fatal` without `@[panic_handler]`/libc headers, explicit memory-symbol
  prototypes instead of `<string.h>`, and `-fno-builtin`).  Adds pure-MilkTea
  `std.rt` C ABI runtime symbols (`memcpy`/`memmove`/`memset`/`memcmp`/
  `strlen`) plus `std.arch.x86_64` port I/O, interrupt/descriptor-table,
  CR3/MSR/TSC helpers backed by `std/c/x86_64_support.h`.  The QEMU/KVM smoke
  kernel is now shimless (`boot.S` + `src/main.mt` only) and links with zero
  undefined symbols under Clang and GCC, including a default-trap panic build
  without libc.  Artifact `dist/mtc-0.34.8-linux-x86_64.tar.gz`
  (13,377,467 bytes, sha256
  `e305821976552ad1686814c901a1ca4471db29ddcb7381a3efbbd84096299ea7`)
  passed release smoke and is tagged as **v0.34.8**.  Version 0.34.8; docs,
  CLI/format/lint oracles, refactor guard, and bootstrap seed updated.
- **0.34.7 (session 313)**: first OS/kernel support release, bundling the
  OS-readiness fixes (session 309), low-level language hooks and freestanding
  builds (session 311), and booted QEMU/KVM dogfooding plus ASM heredoc
  highlighting (session 312).  `atomic[T]` uses plain C values with GCC/Clang
  `__atomic_*` builtins; ordinary-module `external function` declarations emit
  `extern` prototypes; `volatile_read`/`volatile_write` provide MMIO accesses;
  debug null traps and split-link flags are restored.  `asm(...)`/`<<-ASM`
  heredoc inline assembly emits `__asm__ volatile` with literal `%` register
  escaping; `@[naked]`, `@[interrupt]`, `@[section("...")]`, function
  `@[align(N)]`, and `@[panic_handler]` lower to C attributes with validation;
  `--freestanding`/`--linker-script` and package `[build]`
  `freestanding`/`linker_script`/`sources`/`compiler_flags` drive hosted-free
  single-unit and split builds.  VS Code/LSP highlight `ASM` heredocs.  A
  freestanding Multiboot kernel was booted under QEMU/KVM and exercised
  atomics, volatile VGA MMIO, heredoc asm, `@[interrupt]`, bounds checks, and
  the panic handler under Clang and GCC.  Artifact
  `dist/mtc-0.34.7-linux-x86_64.tar.gz` (13,366,786 bytes, sha256
  `16f3f6c0d4ae90d7d84da3fbf34677037354797e087cbb9a9ed3372681647469`)
  passed release smoke and is tagged as **v0.34.7**.
- **0.34.6 (session 301)**: patch release for the three open 0.34.4 tea-suite
  dogfooding defects.  Integer `match` arms using named constants fold to
  literal C case labels, mutable `str_buffer[N] as ptr[char]` foreign arguments
  keep writing through struct fields reached via `ref[T]`, and f-string
  scanning/formatting preserves literal braces and literal `#{` text.
  Regression tests cover compiler codegen, runtime matches, foreign buffer
  writes, lexer scanning, and formatter round-trips.  Artifact
  `mtc-0.34.6-linux-x86_64.tar.gz` (13,335,546 bytes, sha256
  `767db2b8c5ab9d5288c6ab6e789106f30a89ed879291889802e4b1086b33f6ec`)
  passed release smoke and is published as **v0.34.6**.
- **0.34.5 (session 300)**: patch release for the raylib vendored build and
  newcomer onboarding.  `mtc build` compiles raylib's bundled GLFW (`rglfw.c`)
  with the bundled headers and `-D_GLFW_X11` into the vendored `libraylib.a`,
  links only the Linux X11 desktop dependencies (no system GLFW package), and
  rebuilds stale archives that lack `rglfw.c.o`.  Adds the `docker/` newcomer
  image and `tools/docker_smoke.sh`, extends
  `tools/release_container_smoke.sh` with a `std.raylib` build on Ubuntu 24.04
  and Arch, and documents the Linux X11/OpenGL development prerequisites.
  Artifact `mtc-0.34.5-linux-x86_64.tar.gz` (13,333,604 bytes, sha256
  `6574b4c8a236756566ac4cd1bb263c15e0a5dd23c055a93890443b94e93013e1`)
  passed release smoke and is published as **v0.34.5**.
- **0.34.4 (session 299)**: patch release for the DiskTea v0.2 dogfooding
  findings.  `std.crypto` gains an incremental `Sha256` hasher (OpenSSL EVP
  context create/update/final/free) so files can be hashed in bounded chunks,
  and `std.fs` gains a sequential `File` handle (`fs.open`, `File.read_into`,
  `close`, `release`) over libuv on Linux and Windows.  Tests cover chunked
  digests and file streaming.  DiskTea pins 0.34.4.  Artifact
  `mtc-0.34.4-linux-x86_64.tar.gz` (sha256
  `a324ab480eaad8d8ded863810a614bafa25d909593d54148aa1dceb8307f9165`)
  passed release smoke and is published as **v0.34.4**.
- **0.34.3 (sessions 296–297)**: patch release for the 0.34.2 dogfooding and
  review findings.  Fixes `mtc test` isolation and package/parse-error
  handling, proc pointer codegen, async `Task`-root specialization, type-valued
  const export and compile-time folding, transparent match destructuring,
  top-level visibility enforcement, stdlib crypto/stdio safety, read-only
  toolchain doctor, and the parenthesized-string/reinterpret/asset-pack
  defects found by KVTea, PackTea, and BundleTea.
- **0.34.2 (sessions 292–293)**: patch release for the ImageTea and
  Mint/Sift/Pulse dogfood findings.  Generic match scrutinees (`Option[T]`)
  now go through exhaustiveness checking; guard-bound pointer method calls
  resolve through the narrowed visible type instead of the `mt_` fallback;
  `raygui.list_view_ex`/`tab_bar_ex` take `span[cstr]`; and the CLI records the
  `mtc run -- ARGS...` handoff, accepts `std.`-prefixed `std show`/`doc`
  modules, hints `read(name)` for ref writes, and reports test failures under
  the user's test file.  The owned-copy read rule is documented.  ImageTea
  can pin 0.34.2 after the release.
- **0.34.1 (session 291)**: patch release for the 0.34.0 dogfood findings.  The
  progress callback now handles the no-pending-cancel `Option.none` branch (the
  first `--progress` event previously hit `__builtin_unreachable` and aborted),
  the editor probe calls the callback with a synthetic event as a regression,
  and the release archive carries the pinned stb headers so `std.image` builds
  from an installed compiler.  The release smoke now builds and runs a
  `std.image` program.  ImageTea pins 0.34.1 and has the model browser and CLI
  progress; the editor shell remains the next milestone.
- **0.34.0 (session 290)**: built and installed locally the image I/O layer
  (`std.image`), the typed generative-image progress/preview/cancel relay
  (`std.ml.image_progress`), the GGUF header reader (`std.ml.gguf`), the model
  library and bundle suggestions (`std.ml.model_library`), and the installer's
  `latest`/explicit-release modes.  The release smoke passed, the bootstrap seed was refreshed, and the archive
  is published as `v0.34.0`.  The ImageTea app's editor shell remains the next
  milestone.
- **2D framework removed and released in 0.33.0 (session 283)**: the framework modules, the four game
  projects, their gates, tests and design docs were removed from the tree.  The
  design record is in git history; `docs/self-host-plan.md` session 283 is the
  removal record.  The pre-period demos (`tetris`, `mtop`, `stress`) and general
  `std` modules remain.
- **Release 0.26.4 (session 274)**: a patch release for two user-visible
  defects.  `str` now rejects unknown members (`s.as_cstr()` used to pass
  `check` and fail at `build` with an implicit C declaration), and
  `workspace/diagnostic` no longer aborts the LSP server on any file that fails
  to parse (it double-freed the region-owned parse-diagnostics buffer, which
  crashed VS Code's server five times and then stopped restarting).  Also
  recorded: `projects/arena` (the second game, which justifies the sorted draw
  list) and the `arena_smoke` gate.
  The arena project and gate mentioned here were removed in session 283.
- **Compiler defect fixed (session 275)**: passing a foreign function as a
  *value* (`check_digital(id, rl.is_key_down, …)`) emitted the Milk Tea name
  into the C (`'rl' undeclared`), and typed it as `ty_error` so a `let f =
  rl.is_key_down` lowered to a `void` local.  Both fixed in
  `lower_identifier_expr`, `lower_member_access` and `try_imported_member`;
  pinned by `test/mt/foreign_fn_value_test.mt`, which the pre-fix compiler
  fails.  `test/mt` is **132/0**.
- **Member misses are now all reported (session 277)**: auditing the member
  resolution paths the `span`, `str`, enum and `as_span` fixes had opened found
  two more silent accepts — a member of a scalar (`s.a.bogus`) and of a union
  (`u.nope`).  Both reached the C as "not a structure or union" / "has no member
  named".  Fixing them also exposed a real bug in the compiler's own LSP code: a
  local `var token_mod: uint` shadowed the imported module of the same name, so
  `token_mod.token_lexeme(...)` resolved as a method on a `uint` and emitted a
  call on a `uintptr_t`.  It had been wrong for as long as the file existed.
- **`array.as_span()` had no type (session 277)**: `check_generic_member`'s
  `array` branch returned `ty_error` for it, and the branch that meant to handle
  it sat *below* an unconditional `return` — unreachable, and reading as a
  handled case.  `let s = a.as_span()` therefore bound a value of unknown type:
  `s.len` worked because the lowering recognizes the call by shape, which hid the
  defect, while `s.<anything>` was accepted by `check` and emitted a call to a
  function that does not exist.  It showed only on a local binding; a span
  received as a parameter was checked correctly, because its type is declared
  rather than inferred.  Now answers `span[T]`.
- **Compiler defects fixed (session 277)**: a user type named `T`/`U`/`K`/`V`/`E`
  lowered to `void` (`is_raw_type_param_name` fired on *resolved* types too, so
  `enum E` produced `void x`); a method name read as a value was accepted and
  reached C as a missing struct field; `span` members were unchecked, so
  `s.slice(0z, 2z)` compiled to a call to a nonexistent function.  `test/mt` is
  **145/0**.
- **Compiler defects fixed (session 276)**: four, all of the same class — `check`
  accepted the program and the C failed.  `.with(...)` on a re-exported imported
  type (`rl.Rectangle` is `type Rectangle = c.Rectangle`); `return this` in an
  `editable` method emitting `T*` where `T` was declared; an unspecialized
  generic function used as a value (illegal per manual §13.7, previously
  undiagnosed); and `ComponentTable.release` leaving `live_count` stale.
  `test/mt` is **139/0**.
- **`str` unknown-member diagnostic (session 274)**: `check_member` returned
  `ty_error` for an unknown `str` member without reporting, so `s.as_cstr()` (a
  `str_buffer` method) passed `check` and failed at `build` as an implicit C
  declaration.  `str` now resolves through the `extending str:` lookup and
  reports `unknown method str.<name>`; real methods still need `import std.str`.
  `module_loader_test.test_unknown_str_method_is_permissive` asserted the old
  behaviour and is now `_is_flagged`.  `test/mt` is **129/0**.
- **Compiler defects fixed (session 273)**: probing the language for that
  design exposed two defects, both now fixed and pinned.  A call through an
  indexed `array[fn(...)]` element did not lower (four causes: the parser read
  `fns[0](…)` as a specialization, lowering fell back to an empty statement,
  the analyzer typed the call as an error, and codegen never walked the
  indirect callee for bounds-check helpers).  `array[T, N].len` emitted `a.len`
  into the C; it is now a diagnostic.  `test/mt` is **128/0**.
- **Vertical slice**: `examples/ecs_audio_assets_smoke.mt` cooks a pack,
  loads it, joins ECS component tables, and plays/stops a SoundBank voice under
  Xvfb. The next step is a game, not another library wrapper.
- **Asset pipeline**: packed font and shader loaders, an Xvfb runtime gate, and
  `mtc assets` package cooking are landed; model loading and external generators
  are deliberately deferred until a concrete workflow exists.
- **Audio**: fixed-capacity voice/bus mixer state, a raylib sound bank
  backend, and Tetris integration are landed. Miniaudio-specific streaming is
  blocked on toolchain linkage and is not a pending std task.
- **ECS**: generational entity handles, the free-list allocator, sparse
  component tables, present-row queries, two/three-table joins, and dense
  single-component archetype storage are landed. Richer query plans are deferred
  until a game needs a specific shape.
- **`own[T]`**: manual-only ownership is landed; automatic scope cleanup and
  container auto-drop are removed.  The linter still warns about explicit
  release leaks/doubles.
- **Language contract**: integer `+`/`-`/`*` wrap two's-complement under
  `-fwrapv`; division/modulo by zero is a documented runtime fault. A
  spec-derived wrap conformance case is landed, generated C carries the
  required `-fwrapv` notice, and the explicit own-to-raw escape is
  `heap.own_to_ptr`.
- **Conformance and inference**: conformance has **81** spec-derived cases;
  strict assignability is default-on, and `--strict-inference` is implemented
  but intentionally default-off. The generic value-parameter and non-nullable
  `null` gaps are closed.

## Retired or superseded

| Plan | Status |
| --- | --- |
| `affine-value-locals.md` | Rejected; affine ownership reverted. |
| `own-lifetime-completion.md` | Superseded by manual-only `own[T]`; automatic cleanup was removed. Historical record only. |
| `language-docs-raii-sync.md` | Obsolete drop-hook premise; only the docs/index example fix was relevant and is applied. |
| `self-host-completion.md`, `finish-self-host-full-parity.md`, `finish-self-host-parity.md`, `self-host-full-parity.md`, `selfhost-full-parity.md` | Obsolete after Ruby host retirement; the self-host is the compiler. |
| `ir-typeid-arena-refactor.md` | Superseded; the TypeId layer and IR arena direction were removed or closed. |
| `box2d-3.2-migration.md` | Done. |
| `dap-vscode-parity.md` | Done; only optional manual F5 smoke remains. |
| `compact-self-host-plan.md`, `unify-self-host-planning.md` | Executed; the self-host plan is consolidated. |
| `selfhost-c4-lsp-parse-regions.md`, `selfhost-refactor-safety-suite.md` | Landed as the current LSP/refactor instrumentation. |
| `simple-line-roadmap-and-own.md`, `mtc-next-priorities.md` | Superseded by the 0.26 review state; archived. |
| `post-0.25.5-reprioritization.md` | Completed and archived; vertical slice, contract, strict inference and conformance target are closed. |
| `mtc-semantic-runtime-hardening.md` | Historical/archived; any still-reproducible low-priority items are tracked by current gate output, not this plan. |

## Other projects

These are not Milk Tea plans and are left untouched:
`hard-blockers-foundation.md`, `critter-combat-poc.md`,
`story-teller-llm-studio.md`.

`milk-tea-game-project-onboarding.md` is an adjacent plan: an onboarding pack
for a future `<game>/` repository, not a compiler plan.  Its pinned release
checksum matches the 0.26.0 record.
