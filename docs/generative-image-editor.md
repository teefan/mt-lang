# Generative image editor contract

`ImageTea` is the first downstream AI image editor built with Milk Tea.  It is a
separate repository and pins a released `mtc`; this repository owns the reusable
`std` surface, the engine integration, and a downstream compatibility probe.

## Current ImageTea milestone

The headless generator lives in the ImageTea repository.  It imports only the
typed surface (`std.image`, `std.ml.image_model`, `std.ml.generative_image`,
`std.json`) and has no raw binding calls.  It supports:

- SD1/SDXL/Pony/Illustrious, Flux, Qwen Image/Qwen Image 2.1 (including Turbo
  and reference editing), and Z-Image/Z-Image Turbo.
- Text-to-image, img2img, inpainting, reference images, LoRA and embeddings.
- Split and single-file components, GGUF diffusion/LLM files, mmproj vision
  projectors, and TAE paths.
- Backend, params/offload, max VRAM/RAM, model args, thread, flash-attention,
  VAE-direct, TAE-preview, and LoRA-mode options.
- PNG/JPEG output with batch naming and a JSON metadata sidecar.

The 2026-12-14 real-weight pass validated SDXL, Pony, Illustrious,
Flux.1-schnell, Qwen Image 2.1 Turbo T2I/edit/RGBA, Z-Image Turbo, img2img,
inpainting, LoRA, ControlNet, batch, and JPEG with local ComfyUI weights.  The
app-side fixes from that pass were complete sidecar metadata,
`--control-type`/`--control-strength`, and serializing one generation per GPU.
The matrix is in the ImageTea repository's `docs/real-model-matrix.md`.

The raylib/raygui shell, progress relay, and model browser are the next
milestones.

## Repository layout

```
ImageTea/
  package.toml
  toolchain.env              # pinned mtc version / MTC_BIN override
  scripts/fetch-sdcpp.sh     # pinned engine + ggml into third_party/
  scripts/build.sh
  scripts/check-toolchain.sh # check/lint/format/tests/build + no-weight probe
  src/main.mt                # dispatch/help/version
  src/options.mt             # CLI parsing, family aliases, output naming
  src/run.mt                 # components/options/inputs -> engine -> files
  tests/options_test.mt
  design/imagetea.md
  docs/mtc-feedback.md
```

`third_party/stable-diffusion.cpp-upstream` is fetched, not committed.  The
compiler resolves vendored sources from each module root, so the app must own
this tree; the installed compiler's cache is not enough.  The app's
`fetch-sdcpp.sh` pins the same engine (`786ac39`) and ggml (`5db9ef6`) as
`config/upstream_versions.yml`.

## Compiler pin and dogfooding

- The app pins a released `mtc` in `toolchain.env`; during active std work it
  points `MTC_BIN` at an mt-lang dev build.
- Every app-found compiler/std defect gets a minimal repro in the app's
  `docs/mtc-feedback.md`, a fix with a regression test in this repository, and
  a new compiler pin after the release.
- This repository's `gen_editor_smoke` gate mirrors the app's typed usage:
  synthetic image tensors, every load/generation option, LoRAs and embeddings,
  and the engine's missing-model error.  It runs with the CPU engine in CI.
- Real-model generation is operator-run with explicit weights; no model files
  are committed or downloaded by CI.

## Next std work

1. Typed progress relay: stage, completed/total, step time, ETA, preview frames,
   and cancellation modes.
2. Model browser: safetensors and GGUF metadata, component classification,
   bundle suggestions, manual slot override.
3. Editor shell integration: worker thread, canvas/mask painting, gallery,
   settings, and VRAM/offload panels.
