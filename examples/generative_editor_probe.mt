## Downstream probe for the ImageTea editor surface.
##
## This is the compiler-repo contract test for the typed generative-image API.
## It creates synthetic images, applies every load/generation option, and runs
## against the real vendored engine with no model weights.  The expected result
## is the engine's model-load error, not a crash, an UNKNOWN_KEY error, or an
## unexpected success.

import std.bytes as bytes
import std.image as image
import std.ml.generative_image as gen
import std.ml.image_model as model
import std.stable_diffusion as sd
import std.stdio as io
import std.vec as vec


function make_image(seed: ubyte) -> image.Image:
    var storage = array[ubyte, 48](0)
    var index: ptr_uint = 0
    while index < 48:
        storage[index] = seed
        index += 1
    return image.Image(
        width = 4,
        height = 4,
        channels = 3,
        pixels = bytes.Bytes.copy(unsafe: const_span[ubyte](
            data = const_ptr[ubyte]<-ptr_of(storage[0]),
            len = 48,
        )),
    )


function release_images(items: ref[vec.Vec[image.Image]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe: read(item).release()
        index += 1
    items.release()


function fail(message: str) -> int:
    io.print_format(f"generative editor probe: FAIL {message}\n")
    return 1


function main() -> int:
    var init_image = make_image(10)
    defer: init_image.release()
    var mask_image = make_image(20)
    defer: mask_image.release()
    var control_image = make_image(30)
    defer: control_image.release()

    var refs = vec.Vec[image.Image].create()
    defer: release_images(ref_of(refs))
    refs.push(make_image(40))
    refs.push(make_image(50))

    var components = model.Components.split(
        "/tmp/imagetea-missing-dit.safetensors",
        "/tmp/imagetea-missing-vae.safetensors",
        "/tmp/imagetea-missing-llm.gguf",
    )
    components.set(model.Component.llm_vision, "/tmp/imagetea-missing-mmproj.gguf")
    components.set(model.Component.taesd, "/tmp/imagetea-missing-tae.safetensors")
    components.set(model.Component.control_net, "/tmp/imagetea-missing-control.safetensors")

    var loras = array[model.Lora, 1](model.Lora(
        path = "/tmp/imagetea-missing-lora.safetensors",
        multiplier = 0.8,
        is_high_noise = false,
    ))
    var embeddings = array[model.Embedding, 1](model.Embedding(
        name = "probe",
        path = "/tmp/imagetea-missing-embedding.safetensors",
    ))

    var options = model.default_load_options()
    options.params_backend = "*=cpu"
    options.max_vram = "1"
    options.max_ram = "1"
    options.model_args = "qwen_image_2_1_prefix_cache=false"
    options.n_threads = 1
    options.flash_attn = true
    options.diffusion_flash_attn = true
    options.vae_conv_direct = true
    options.tae_preview_only = true
    options.lora_apply_mode = "auto"
    options.embeddings = embeddings.as_span()

    match gen.tensor_from_image(init_image):
        Result.failure:
            return fail("tensor creation")
        Result.success as tensor:
            sd.tensor_free(tensor.value)

    match gen.load_with(components, options):
        Result.failure as failure:
            var error = failure.error
            io.print_format(f"generative editor probe: FAIL load (#{error.code}): #{error.message.as_str()}\n")
            error.release()
            return 1
        Result.success as loaded:
            var session = loaded.value
            defer: session.close()

            var sampling = model.sampling_for(model.Family.qwen_image_2_1_turbo)
            sampling.prompt = "probe"
            sampling.width = 64
            sampling.height = 64
            sampling.steps = 1
            sampling.strength = 0.6
            sampling.loras = loras.as_span()

            var inputs = gen.inpaint(init_image, mask_image)
            inputs.control_image = Option[image.Image].some(value = control_image)
            inputs.ref_images = refs.as_span()

            match session.generate_with(sampling, inputs):
                Result.failure as failure:
                    var error = failure.error
                    io.print_format(
                        f"generative editor probe: ok (expected engine error #{error.code})\n"
                    )
                    error.release()
                    return 0
                Result.success as batch:
                    var images = batch.value
                    let count = images.len()
                    images.release()
                    io.print_format(f"generative editor probe: FAIL unexpected success ({count} images)\n")
                    return 1
