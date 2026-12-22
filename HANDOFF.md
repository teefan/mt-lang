# Milk Tea implementation handoff

- **Base:** `9de42469` (Windows-capable bindings on top of the Windows target
  work in `0e94ae31` and CI fix `7e183c65`) on top of `v0.44.0`.
- **Windows target commits:** `0e94ae31` (MinGW cross-build, static PE
  executables, runtime portability, Wine/Proton verification) and `9de42469`
  (Windows vendored builds and verification for Box2D, Box3D, PCRE2, SQLite,
  Flecs, GLFW, SDL3, Tracy, miniaudio, raylib family, cgltf/stb, plus rpng/rres
  header implementations and `std.gl` loader selection).
- **Release:** version `0.45.0`, tag `v0.45.0`, pushed to `origin/main` and
  published as GitHub release `v0.45.0` with
  `mtc-0.45.0-linux-x86_64.tar.gz` and its `.sha256` sidecar.
- **Candidate executable:** release artifact
  `dist/mtc-0.45.0-linux-x86_64.tar.gz` (13,796,169 bytes, SHA-256
  `56728e3f282043b540f66fbab36b4cc9a59669dad44ffb43845bd7745f191fc8`, `mtc 0.45.0`, linux x86_64); seed
  `vendor/bootstrap/linux-x86_64/mtc` (9,122,432 bytes, SHA-256
  `6a7f8f95e937c0e9278513a22e7a3f30521fbba1b13c5d88fb5dde10c6d39bba`),
  matching `std/` at the release commit (bootstrap fixed point:
  `build/stage2.c == build/stage3.c`). Installed locally as `~/.local/bin/mtc`
  (`mtc 0.45.0`).
- **Release verification:** deterministic repackaging checksum matched;
  clean-path release smoke passed; Ubuntu 24.04 and Arch container release
  smokes passed; bootstrap fixed point holds with the refreshed seed;
  `test/mt` 250/250; `projects/mtc/test` 30/30; conformance 87/87;
  strict-types 0; `tools/inspect_smoke.sh` OK; golden CLI 292/292
  (20 version-bearing rows re-recorded for 0.45.0); golden diag/lint/format
  differ=0; format_lint 1018 clean; docs_smoke OK; split_build full OK; strict
  refactor guard ok.

## Windows target summary

- **Cross-build:** `--platform windows` defaults to `x86_64-w64-mingw32-gcc`
  when `cc` is selected, links `-static` so executables depend only on Windows
  system DLLs, and cross-builds vendored libuv, raylib (Win32/GLFW, OpenGL
  media codecs), cJSON, and mbedTLS on demand.
- **Runtime/stdlib:** portable heap/thread/sleep/env/process wrappers, Windows
  socket/poll handling, self-contained SHA-256/HMAC/random crypto,
  mbedTLS-backed TLS/HTTP(S) with Windows ROOT-store or
  `SSL_CERT_FILE`/`SSL_CERT_DIR` CA loading, and C preamble Windows macro
  hygiene so raylib bindings coexist with `windows.h`.
- **Bindings:** Windows vendored builds/link flags for Box2D, Box3D, PCRE2
  (`PCRE2_STATIC`), SQLite, Flecs, GLFW, SDL3, Tracy, miniaudio,
  raylib/raygui/raymath/rlgl/rpng/rres, cgltf, and the stb family; `std.gl`
  defines only the loader family actually in use; rpng/rres enable their
  header implementations; POSIX-only `-ldl`/`-lpthread`/`-lrt` flags are
  skipped.
- **Verification:** Wine 10 and Steam Proton 10.0 console/runtime/TLS/raylib
  probes plus Windows PE binding smokes (`box2d_api_smoke`, Box3D, Flecs,
  PCRE2, SQLite, miniaudio, GLFW + `std.gl`, SDL3, raylib family, cgltf/stb,
  Tracy).
- **Hosts:** Windows hosts are still not supported as build hosts; cross-build
  from Linux with MinGW-w64. `std.c.zlib`/`std.gzip` and unbundled external
  bindings (`std.c.curl`, `std.c.enet`, `std.c.zstd`, `std.c.steamworks`,
  `std.c.stable_diffusion`) remain unverified on Windows.

## Exact build, test and reproduction commands

```sh
# Windows cross-build smoke (host compiler)
tmp/mtc-wincheck build exe.mt --platform windows --no-cache -o tmp/exe.exe
wine tmp/exe.exe

# Release and compiler gates
tools/release.sh --version 0.45.0
tools/bootstrap.sh
build/stage2/mtc test test/mt -I . --jobs 4
tools/mtc-tools golden_cli --self build/stage2/mtc --expect tools/golden/cli.json -q
tools/mtc-tools conformance --self build/stage2/mtc
tools/mtc-tools strict_types_census --self build/stage2/mtc --fail-on-warning -q --jobs 4
tools/mtc-tools refactor_guard --check --strict --ratchet
tools/format_lint.sh
```

## Open issues and follow-up

- **Remaining unported Windows bindings:** `std.c.zlib`/`std.gzip` need MinGW
  zlib headers/archives or a vendored zlib source; `curl`, `enet`, `zstd`,
  `steamworks`, and `stable_diffusion` need external Windows-capable
  libraries/SDKs not currently bundled.
- **Windows build hosts:** still unsupported; only cross-build from Linux is
  supported and verified.
- **Notcurses TUI binding:** not added; third_party/notcurses-upstream exists
  locally as an untracked fetch but is not part of the toolchain.  A binding
  would need a vendored/pinned MinGW build and runtime terminal integration
  work, and is better evaluated separately from the Windows target release.
- **Hosted CI:** triggered by the `v0.45.0` main push (not awaited locally).
