# Generative image models

The stable-diffusion.cpp binding is the inference path for image models.  The
typed layer is split into three modules:

- `std.image` — owned interleaved U8 images: PNG/JPEG decode and encode, resize,
  crop, flip, channel conversion, grayscale, and masks.  It does not link the
  engine.
- `std.ml.image_model` — model families, component paths, load options, LoRA and
  embedding values, and sampling presets.  Pure metadata; importing it does not
  link the engine.
- `std.ml.generative_image` — loads a `Components` value into a session,
  converts input images to engine tensors, generates batches, and saves PNG or
  JPEG.

`std.c.stable_diffusion` remains the raw ABI and `std.stable_diffusion` the
mechanical prefix-stripped wrapper.  Use them directly only when a setting is
not exposed by the typed layer.

## Supported families

The pinned engine (`stable-diffusion.cpp` `786ac39`, `ggml` `5db9ef6`) detects
the architecture from the weights.  The std presets cover:

| Family | `Family` preset | Typical components |
| --- | --- | --- |
| SD1 | `sd1` | single checkpoint |
| SDXL | `sdxl` | single checkpoint |
| Pony V6 XL | `pony_v6` | SDXL single checkpoint, CLIP skip 2 |
| Illustrious | `illustrious` | SDXL single checkpoint, 832×1216 |
| Flux | `flux` | diffusion model, VAE, CLIP-L, T5 |
| Qwen Image | `qwen_image` | diffusion model, VAE, Qwen2.5-VL |
| Qwen Image 2.1 | `qwen_image_2_1` | diffusion model, matching 2.1 VAE, Qwen3-VL-8B |
| Qwen Image 2.1 Turbo | `qwen_image_2_1_turbo` | same as 2.1; fixed 8-step sigma schedule |
| Z-Image | `z_image` | diffusion model, FLUX VAE, Qwen3-4B |
| Z-Image Turbo | `z_image_turbo` | same as Z-Image; 8 steps, CFG 1.0 |

Diffusion models may be `.safetensors` or GGUF; the engine reads both.  Text
encoders may likewise be safetensors or GGUF.  The VAE must match the family:
Qwen Image 2.1 uses `qwen_image_2.1_vae_bf16.safetensors` and is **not**
compatible with the earlier Qwen Image or Wan 2.2 VAE; Z-Image uses the FLUX
VAE (`ae.sft`).

## Loading

`Components` maps one-to-one onto the C API context keys:

| `Components` field | Engine key | Used by |
| --- | --- | --- |
| `model` | `model_path` | single-file checkpoints |
| `diffusion_model` | `diffusion_model_path` | split diffusion weights |
| `vae` | `vae_path` | split VAE |
| `llm` | `llm_path` | Qwen/Z-Image text encoder |
| `llm_vision` | `llm_vision_path` | Qwen Image editing (mmproj) |
| `clip_l` | `clip_l_path` | SDXL/Flux text encoders |
| `clip_g` | `clip_g_path` | SDXL text encoder |
| `t5xxl` | `t5xxl_path` | Flux T5 |
| `taesd` | `taesd_path` | TAE previews |
| `control_net` | `control_net_path` | ControlNet |

Use `Components.checkpoint(path)` for a single-file SDXL-family checkpoint or
`Components.split(diffusion, vae, llm)` for the Qwen/Z-Image layouts.
`Components.set(component, path)` fills individual slots.

### Load options

`load(components)` uses engine defaults.  `load_with(components, options)` adds
the load/VRAM controls:

| `LoadOptions` field | Engine key | Notes |
| --- | --- | --- |
| `backend` | `backend` | module/device assignment |
| `params_backend` | `params_backend` | `"*=cpu"` is the CLI's `--offload-to-cpu` |
| `max_vram` | `max_vram` | e.g. `"10"`, `"cuda0=8"`, `"-1"` |
| `max_ram` | `max_ram` | host weight budget in GiB |
| `model_args` | `model_args` | Qwen prefix cache and model-specific args |
| `n_threads` | `n_threads` | 0 leaves the engine default |
| `flash_attn`, `diffusion_flash_attn` | same | boolean toggles |
| `vae_conv_direct` | `vae_conv_direct` | VAE convolution mode |
| `tae_preview_only` | `tae_preview_only` | TAE preview-only decode |
| `lora_apply_mode` | `lora_apply_mode` | `auto`, `merge`, or `forward` |
| `embeddings` | `embeddings` | name/path list for textual inversion |

`LoadOptions.defaults()` (via `model.default_load_options()`) leaves every
field empty or false.

### Input images

`Image` is top-down, interleaved, 1–4 channels, with stride `width * channels`.
`std.image.load(path)` preserves channels; `load_as(path, 3)` forces RGB and
`load_as(path, 1)` gives a grayscale mask.  `resize` has linear and nearest
filters; `threshold` turns a grayscale image into a 0/255 mask.

`generate_with(sampling, inputs)` accepts a `GenerationInputs` value:

| `GenerationInputs` field | Engine key | Workflow |
| --- | --- | --- |
| `ref_images` | `ref_images` | Qwen Image/Qwen Image 2.1 reference editing |
| `init_image` | `init_image` | img2img / inpainting base |
| `mask_image` | `mask_image` | inpainting (requires `init_image`) |
| `control_image` | `control_image` | ControlNet hint |

Constructors: `no_inputs()`, `reference_images(images)`, `img2img(init)`, and
`inpaint(init, mask)`.  The caller owns the images; generation borrows them.
`generate(sampling)` is the text-to-image shorthand.  `tensor_from_image` is
public for callers that need a raw `sd_tensor_t` (free it with
`sd.tensor_free`).

### LoRAs and embeddings

`Sampling.loras` takes a `span[Lora]` (`path`, `multiplier`,
`is_high_noise`).  `LoadOptions.embeddings` takes a `span[Embedding]`
(`name`, `path`).  The engine copies the strings, so the caller's path views
only need to live through the call.

### Qwen Image 2.1 Turbo

```sh
# Files from Comfy-Org/Qwen-Image-2.1 and Qwen/Qwen-Image-2.1-Turbo.
--diffusion-model qwen_image_2.1_int8_convrot.safetensors
--vae             qwen_image_2.1_vae_bf16.safetensors
--llm             Qwen3VL-8B-Instruct-Q4_K_M.gguf
```

Turbo uses eight steps, CFG 1.0, `euler`, and the fixed sigma schedule
`1.0, 0.978453, 0.95418, 0.926626, 0.89508, 0.845148, 0.704534, 0.414568, 0.0`.
`sampling_for(Family.qwen_image_2_1_turbo)` supplies it; the engine derives the
step count from the nine sigmas.  For image editing, also set `llm_vision` to
the matching `mmproj` file.  Qwen Image 2.1 can emit RGBA when the prompt asks
for transparency; `Image.channels` is 4 in that case.

### Z-Image Turbo

```sh
--diffusion-model z_image_turbo-Q3_K.gguf
--vae             ae.sft
--llm             Qwen3-4B-Instruct-2507-Q4_K_M.gguf
```

Turbo uses eight steps, CFG 1.0, `euler`, and the `discrete` scheduler.  The
engine runs this family on small GPUs (4 GB is the documented floor).  The
preset defaults to the upstream recipe's 512×1024 canvas; set `width`/`height`
for other shapes.

## Example

```mt
import std.ml.generative_image as gen
import std.ml.image_model as model

function main() -> int:
    let components = model.Components.split(
        "models/qwen_image_2.1_int8_convrot.safetensors",
        "models/qwen_image_2.1_vae_bf16.safetensors",
        "models/Qwen3VL-8B-Instruct-Q4_K_M.gguf",
    )
    match gen.load(components):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return 1
        Result.success as success:
            var session = success.value
            defer: session.close()

            var sampling = model.sampling_for(model.Family.qwen_image_2_1_turbo)
            sampling.prompt = "a lovely cat holding a sign says 'milk tea'"
            sampling.seed = 42
            match session.generate(sampling):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    return 1
                Result.success as batch:
                    var images = batch.value
                    defer: images.release()
                    match images.save_png(0, "out.png"):
                        Result.failure as failure:
                            var error = failure.error
                            error.release()
                            return 1
                        Result.success:
                            pass
    return 0
```

`load` creates a lazy context: a bad path or missing component can surface on
the first `generate` call, with the engine's own error text.  `generate`
returns a batch; each `Image` owns its pixels.  `Images.release` and
`Image.release` free them.

Img2img / inpainting and reference editing use `generate_with`:

```mt
var init = (try std.image.load("input/base.png"))
var mask = (try std.image.load_as("input/mask.png", 1))
var sampling = model.sampling_for(model.Family.sdxl)
sampling.prompt = "a red flower in the masked area"
sampling.strength = 0.65
let inputs = gen.inpaint(init, mask)
let batch = (try session.generate_with(sampling, inputs))
```

For Qwen reference editing, load RGB reference images into an array/vector and
use `gen.reference_images(refs.as_span())`; set `Components.llm_vision` to the
matching mmproj when the text encoder is GGUF.

## ImageTea

The downstream **ImageTea** editor is the first consumer of this layer.  Its
headless milestone covers all target families, img2img/inpainting, reference
images, LoRAs/embeddings, VRAM/offload options, PNG/JPEG output, and JSON
sidecars.  The raylib editor shell, progress relay, and model browser are the
next milestones.  Compiler/std defects found there are fixed here with
regressions; see its `docs/mtc-feedback.md` and
`docs/generative-image-editor.md` in this repository.

## Progress and cancellation

Progress previews and cancellation are exposed by the raw
`std.stable_diffusion` binding (`ctx_set_progress_callback`,
`cancel_generation`) but are not yet wrapped in a typed relay.  The editor
needs stage/step/ETA snapshots, preview frames, and cancel modes; that is the
next std expansion.

## Pixel format

Engine results are U8 tensors shaped `[channels, width, height]` with
**interleaved** channels (stride `width * channels`).  `Image.save_png` accepts
1, 3, or 4 channels.  The engine's older `[H, W, C]` result layout does not
apply to the current C API.

## ggml

There is no separate `std.c.ggml` binding.  `ggml` is a pinned submodule of the
vendored engine and a build dependency only; the public surface is the
stable-diffusion API.  Direct tensor access is limited to the opaque
`ggml_tensor` in the backend evaluation callback.  A standalone ggml binding
would be a separate project with its own allocation and backend lifetime
rules.

## Verification

`tools/gates.sh --only sdcpp_smoke --run` builds the vendored library, creates a
lazy session through `std.ml.generative_image`, checks the Qwen 2.1 Turbo and
Z-Image Turbo presets, and writes a synthetic PNG.
`tools/gates.sh --only gen_editor_smoke --run` runs the downstream editor
surface probe: synthetic image tensors, every load/generation option, LoRAs and
embeddings, and the expected engine missing-model error.

`test/mt/image_test` covers PNG/JPEG round-trips, alpha, resize, crop, flip,
channel conversion, thresholds, and in-memory decode.
`test/mt/image_model_test` covers the presets, component paths, and load
options.  `test/mt/safetensors_test` covers Qwen Image, Qwen Image 2.1, and
Z-Image header detection.  The ImageTea repository adds its own CLI tests and a
toolchain check.

Real weights are not checked in, so end-to-end generation for these families
remains an operator-side test.  The 2026-12-14 operator pass covered SDXL,
Pony, Illustrious, Flux.1-schnell, Qwen Image 2.1 Turbo (T2I, reference edit,
RGBA), Z-Image Turbo, img2img, inpainting, LoRA, ControlNet, batch, and JPEG
output; see the ImageTea repository's `docs/real-model-matrix.md`.
