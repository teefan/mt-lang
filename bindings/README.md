# Binding metadata

- `raw/<name>.json` — the host-era raw-bindgen option table: `bindgen_defines`,
  `module_imports`, tracked header paths/prefixes, type/parameter/field
  overrides and declaration filters.  Paths use a `$ROOT/` prefix.
- `nullable/<name>.json` — the `?` annotations captured from the checked-in
  raw module.  `mtc bindgen` only emits them when given `--nullable-policy`;
  regenerating without this file silently drops nullability.
- `imported/<name>.binding.json` — the high-level wrapper policy, consumed by
  `mtc imported-bindings`.

`tracy` is marked `"custom": true`: its raw module is hand-written, not
generated from `TracyC.h`.

## Rebind

```sh
tools/mtc-tools rebind_binding <name> --check   # diff against std/c/<name>.mt
tools/mtc-tools rebind_binding <name> --write   # update std/c/<name>.mt
tools/mtc-tools rebind_binding --all --check    # every table; tracy is skipped
```

The default compiler is `build/stage2/mtc`; pass `--self tmp/mtc-dev` while
iterating.  The tool expands `$ROOT`, writes a temporary options JSON, applies
`bindings/nullable/<name>.json` when present, and invokes `mtc bindgen
--options-json`.

The current baseline (`--all --check`) is 32/34 identical, `tracy` custom, and
two known diffs: `curl`/`sqlite3` follow this host's system headers.  Regenerate
each with its next header bump and review the diff; do not treat those two as
generator regressions.

## Upgraded: box2d 3.2.0

`box2d` is pinned at **3.2.0** (`178495ba35695aefe9c321e569d2277f06db3b90`,
tag `v3.2.0`).  The migration covered the 28 sample ports and the shared
`common.mt`/`human.mt` helpers:

- Joint definitions share `b2JointDef base` and use `localFrameA/B` instead of
  anchors, axes and reference angles.  The wheel joint's axis is frame A's
  x-axis, so a vertical suspension uses `q = b2MakeRot(0.5 * B2_PI)`.
- The mouse joint is gone.  The samples grab with a kinematic body plus a motor
  joint (`linearHertz`/`linearDampingRatio`/`maxSpringForce`), matching the 3.2
  samples.
- Chains are segment based: `count` is `pointCount`, and friction/restitution
  runtime updates go through `b2Chain_SetAllSurfaceMaterials`.
- Contact events carry `b2ContactId`; the manifold point is reconstructed from
  `anchorA` plus `b2Body_GetWorldCenter`.  World queries take a `b2Pos origin`,
  and the collision functions are verb-first (`b2CastRay*`, `b2CastShape*`,
  `b2ComputeShapeDistance`).
- The IDs were already structs in 3.1.1; 3.2 adds `b2ContactId` and inline
  store/load helpers.  They are not a changed representation.

`examples/box2d_api_smoke.mt` is the headless binding smoke; the
`box2d_smoke` gate builds and runs it, and the `examples` gate now emits C for
the 28 ports.

## stable-diffusion.cpp

`std.c.stable_diffusion` is the raw ABI generated from
`third_party/stable-diffusion.cpp-upstream/include/stable-diffusion.h`;
`std/stable_diffusion.mt` is the generated wrapper.
`std.ml.image_model` and `std.ml.generative_image` are the typed layer for model
families, component paths, sampling presets, sessions, and PNG output — see
`docs/generative-image.md` for the Qwen Image 2.1 Turbo and Z-Image load
recipes.  The source is pinned at
`786ac39b36526c7d1b880b4f5bb316d278dc7b75`; its `ggml` submodule is pinned at
`5db9ef67837ac4595b7d1470ef8070bf6c69b0f3` through the gitlink.
`bootstrap_source` initializes only `ggml`, not CUTLASS, libwebp, libwebm, or
the server frontend.

- `bindings/raw/stable_diffusion.json` — prefixes `sd_`/`SD_`, links
  `stable-diffusion`, includes `stable-diffusion.h`.
- `bindings/nullable/stable_diffusion.json` — the null-returning accessors and
  option constructors, plus the `sd_add_rpc_servers` nullable string.
- `bindings/imported/stable_diffusion.binding.json` — the wrapper policy that
  strips `sd_`/`SD_` into `std/stable_diffusion.mt`.
- `std/c/stable_diffusion.mt` — regenerate with
  `tools/mtc-tools rebind_binding stable_diffusion --write`; the wrapper with
  `mtc imported-bindings stable_diffusion`.  The raw module remains the ABI.

`prepare_vendored_stable_diffusion` builds the shared library with CMake +
Ninja.  `MTC_SD_BACKEND=cpu|cuda` selects the backend (default: CUDA when
`nvcc` and a visible GPU exist, else CPU); `MTC_SD_CUDA_ARCH` overrides the
detected compute capability.  The prefix is
`tmp/vendored-sdcpp-<backend>-prefix`.  A CUDA cold build is ~10 minutes; the
`.so` is 137 MB.  Remove `tmp/vendored-sdcpp-*` to force a rebuild after a pin
or CMake-option change.

`examples/stable_diffusion_smoke.mt` loads the library through
`std.ml.generative_image`, creates a lazy session without weights, checks the
Qwen Image 2.1 Turbo and Z-Image Turbo presets, and writes a synthetic PNG; the
`sdcpp_smoke` gate builds and runs it (CUDA locally, CPU in CI).

## Held upgrades

None.

## Upgrade a vendored library

1. Pin the new commit/tag in `config/upstream_versions.yml` (config wins over
   the source table).
2. Remove the old checkout and re-bootstrap.  `source_complete` checks only
   sentinels, so an existing directory is never updated in place:
   ```sh
   rm -rf third_party/<name>-upstream
   vendor/bootstrap/linux-x86_64/mtc toolchain bootstrap
   mtc toolchain doctor
   ```
   Run this from the repo checkout, not through the installed compiler's
   `third_party` symlink.  Also remove the matching `tmp/vendored-*` archive
   or prefix (`tmp/vendored-raylib-opengl43`, `tmp/vendored-glfw*`,
   `tmp/vendored-sdl3*`, …): `prepare_vendored_*` reuses an existing archive,
   so a source upgrade is otherwise silently ignored.
3. Rebind the raw module(s), then the imported wrapper:
   ```sh
   tools/mtc-tools rebind_binding <name> --write
   mtc imported-bindings <name>
   mtc imported-bindings --all --check
   ```
4. Review `build.mt`'s `prepare_vendored_*` recipe (source lists, CMake
   options, defines) and the `collect_binding_flags` include/link mapping.
5. Gate:
   ```sh
   tools/gates.sh --areas bindings --run
   tools/gates.sh --areas examples --run
   tools/release.sh
   tools/release_smoke.sh dist/mtc-*-linux-x86_64.tar.gz
   ```
   Then build and run the library's examples (and `mtc run .` in a real
   project) before committing the pin.
