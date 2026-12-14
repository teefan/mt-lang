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

The raylib/raygui shell is the remaining milestone.  The typed progress relay
exists in `std.ml.image_progress`: stage, completed/total, step time, ETA,
latest denoised/noisy preview, and cancellation modes, polled by the UI thread
while generation runs on a worker.  `std.ml.generative_image` registers it on an
idle session.  The model browser layer exists in `std.ml.gguf` (header-only GGUF
metadata and tensor descriptors) and `std.ml.model_library` (recursive scan,
component classification, quantization/family hints, and engine bundle
suggestions with notes).  The app still needs its thin `src/model_library.mt`
wrapper and browser UI.

## UI toolkit decision

ImageTea's editor shell uses **raylib + raygui**.  Qt6 Widgets was evaluated and
shelved: it is a C++ class library with no C ABI, so supporting it in `std`
would require a hand-maintained C++ shim (opaque handles, callbacks, string
marshalling), the first non-vendored pkg-config system dependency, moc/widget
tests, and LGPL deployment notes — a toolkit surface owned by the compiler repo
for a single application.  Raylib 6.2 and raygui 5.0 are already vendored,
bound, typed, and exercised by the example suite; raylib covers the canvas,
textures, and mask painting, and raygui covers the editor controls.

The one open risk is text input: the vendored GLFW has no IME on Wayland (X11
uses XIM), so Vietnamese prompt entry through an IME needs XWayland or a
different toolkit.  If that becomes a hard product requirement, the cheapest
escape hatches are an app-owned Qt shim linked through the existing
`compiler_flag`/`link` raw-module surface (see session 278) or SDL3 + cimgui.
Neither is a `std` commitment until a second consumer exists.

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

1. Editor shell integration: worker thread, canvas/mask painting, gallery,
   settings, and VRAM/offload panels on raylib/raygui.

The typed progress relay (stage, completed/total, step time, ETA, preview
frames, cancellation modes) is done in `std.ml.image_progress`; the model
browser layer (GGUF/safetensors metadata, component classification, bundle
suggestions, manual slot override) is done in `std.ml.gguf` and
`std.ml.model_library`.  The remaining app-side work is the thin model-library
wrapper, browser UI, and the worker/snapshot wiring.
