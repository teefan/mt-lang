# Milk Tea implementation handoff

- **Base:** `9ed5221414387bfaae9c9b2c65e86ca2f71bdfd7` (docs alignment on top of `v0.43.0`)
- **Android implementation commits (Phases 1–9):** `2b1f1b7d`, `df9cec45`,
  `0d8a9b32`, `2c40acb5`, `51730802`, `8f995525` (rebased onto the docs
  alignment commit; release commit is tagged `v0.44.0`).
- **Release:** version `0.44.0`, tag `v0.44.0`, pushed to `origin/main` and
  published as GitHub release `v0.44.0` with
  `mtc-0.44.0-linux-x86_64.tar.gz` and its `.sha256` sidecar.
- **Candidate executable:** release artifact
  `dist/mtc-0.44.0-linux-x86_64.tar.gz` (13,780,585 bytes, SHA-256
  `11bfaf697c8a58d89f3162495bf30817aaced414fcc90e6151bf002338a55fd0`, `mtc 0.44.0`, linux x86_64); seed
  `vendor/bootstrap/linux-x86_64/mtc` (9,092,088 bytes, SHA-256
  `394d7da2738e3238278dabf4d5a8f30dbde5277edbd1c1a8d25b8cb9c45eeab1`), matching `std/` at the release commit (bootstrap fixed point:
  `build/stage2.c == build/stage3.c`). Installed locally as `~/.local/bin/mtc`
  (`mtc 0.44.0`).
- **Release verification:** deterministic repackaging checksum matched;
  clean-path release smoke passed; Ubuntu 24.04 and Arch container release
  smokes passed; bootstrap fixed point holds with the refreshed seed;
  `test/mt` 250/250; `projects/mtc/test` 30/30; conformance 87/87;
  strict-types 0; `tools/inspect_smoke.sh` OK; golden CLI 292/292
  (20 version-bearing rows re-recorded for 0.44.0); golden diag/lint/format
  differ=0; format_lint 1011 clean; docs_smoke OK; split_build full OK; strict
  refactor guard ok. Arm64 `projects/tetris` APK rebuilt with 0.44.0 passes
  `apksigner verify` + `zipalign -c -P 16 4`.

## Android target summary (Phases 1–9)

- **Platform and packaging:** `--platform android` and `.android.mt` variants
  build console APKs and raylib NativeActivity APKs/App Bundles via
  SDK/NDK/build-tools directly. Supports `arm64-v8a`/`x86_64`, multi-ABI
  `[android] abi` arrays, `format = "aab"`/`--aab`, 16 KB alignment,
  debug/release signing, Play manifest controls (`orientation`,
  `extractNativeLibs="false"`, OpenGL ES 2.0, permissions), atomic output
  publishing, Android-aware building/caching, `mtc run` deploy/argument
  forwarding, `mtc watch --platform android`, `.idsig`-aware `--clean`, and
  ABI-aware `inspect`.
- **Runtime/stdlib:** lifecycle-safe console/native shells with live
  stdout/stderr streaming, crash logcat routing, digest-stamped APK asset
  extraction and cache; vendored libuv-backed `std.fs`/thread/sync/async/
  process/net; `std.android` platform APIs; durable POSIX fs/locks;
  self-contained SHA-256/HMAC/random crypto; vendored mbedTLS-backed
  TLS/HTTP(S) with CA verification; NDK zlib/gzip; vendored SQLite.
- **Raylib media:** Android raylib shares the desktop full-media codec set
  (images, TTF/FNT/BDF fonts, WAV/OGG/MP3/QOA/FLAC/XM/MOD audio) with on-device
  window/texture/audio verification.
- **Phase 9 bindings:** `std.c.pcre2`, `std.c.cjson` (also enabling legacy
  `std.json`), `std.c.flecs`, `std.c.box2d`, `std.c.box3d`, and
  `std.c.miniaudio` are ported and covered by the on-device
  `ANDROID_SMOKE_PHASE9_OK` marker. Remaining rejected Android bindings:
  `std.c.glfw`, `std.c.sdl3`, `std.c.curl`, `std.c.enet`, `std.c.zstd`,
  `std.c.tracy`, `std.c.steamworks`, `std.c.stable_diffusion`.
- **Hosts:** Android builds require Linux or macOS with Android SDK/NDK;
  Windows hosts are diagnosed as unsupported.

## Exact build, test and reproduction commands

```sh
# Android SDK smoke (host build + optional device)
tools/mtc-tools android_smoke --self build/stage2/mtc --no-device --verbose
ANDROID_SERIAL=<serial> tools/mtc-tools android_smoke --self build/stage2/mtc --verbose

# Tetris Android APK/AAB
build/stage2/mtc build projects/tetris --platform android \
  -o tmp/tetris-android-arm64.apk --no-cache
build/stage2/mtc build projects/tetris --platform android --aab \
  -o tmp/tetris-android-arm64.aab --no-cache
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify tmp/tetris-android-arm64.apk
"$ANDROID_HOME/build-tools/36.0.0/zipalign" -c -P 16 4 tmp/tetris-android-arm64.apk

# Release and compiler gates
tools/release.sh --version 0.44.0
tools/bootstrap.sh
build/stage2/mtc test test/mt -I . --jobs 4
tools/mtc-tools golden_cli --self build/stage2/mtc --expect tools/golden/cli.json -q
tools/mtc-tools conformance --self build/stage2/mtc
tools/mtc-tools strict_types_census --self build/stage2/mtc --fail-on-warning -q --jobs 4
tools/mtc-tools refactor_guard --check --strict --ratchet
tools/format_lint.sh
```

## Open issues and follow-up

- **Physical Xiaomi dogfooding:** previous install attempts failed with
  `INSTALL_FAILED_USER_RESTRICTED` due to the device-side MIUI "Install via
  USB" permission; Android 14 x86_64 emulator covers device verification.
  Dogfooding with the 0.44.0 tetris arm64 APK is the next step.
- **Remaining rejected bindings:** listed above; no further Android phase is
  defined.
- **Golden digest rows:** `golden_diag`/`golden_lint`/`golden_format` report
  `differ=0` with digest-keyed changed/unrecorded skips; only reviewed
  `tools/golden/cli.json` version rows were re-recorded.
- **Hosted CI:** triggered by the `v0.44.0` main push (not awaited locally).
