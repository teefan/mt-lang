## Downstream probe for the ImageTea editor surface.
##
## This is the compiler-repo contract test for the typed generative-image API.
## It creates synthetic images, applies every load/generation option, and runs
## against the real vendored stable-diffusion.cpp library with no model weights.
## The expected result is the model-load error, not a crash, an UNKNOWN_KEY error, or an
## unexpected success.

import std.bytes as bytes
import std.image as image
import std.ml.generative_image as gen
import std.ml.image_model as model
import std.ml.image_progress as progress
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
    io.print_format(f"generative editor probe: FAIL #{message}\n")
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
            match gen.image_from_tensor(tensor.value):
                Result.failure as failure:
                    var error = failure.error
                    io.print_format(f"generative editor probe: FAIL tensor image (#{error.code})\n")
                    error.release()
                    sd.tensor_free(tensor.value)
                    return 1
                Result.success as copied:
                    var round_trip = copied.value
                    let expected = round_trip.width == 4 and round_trip.height == 4 and round_trip.channels == 3
                    round_trip.release()
                    sd.tensor_free(tensor.value)
                    if not expected:
                        return fail("tensor image dimensions")

    var preview_source = make_image(61)
    defer: preview_source.release()
    match gen.tensor_from_image(preview_source):
        Result.failure:
            return fail("preview tensor")
        Result.success as preview_tensor:
            var frame_ptrs = array[const_ptr[sd.tensor_t], 1](
                unsafe: const_ptr[sd.tensor_t]<-preview_tensor.value,
            )
            let frames = sd.progress_frames_t(
                frame_count = 1,
                frames = unsafe: const_ptr[const_ptr[sd.tensor_t]]<-ptr_of(frame_ptrs[0]),
            )
            var no_frames = sd.progress_frames_t(
                frame_count = 0,
                frames = zero[const_ptr[const_ptr[sd.tensor_t]]],
            )
            var sampling_progress = sd.sampling_progress_t(
                sample_pass = 2,
                step_seconds = 0.25,
                denoised = frames,
                noisy = no_frames,
            )
            var raw_progress = sd.generation_progress_t(
                stage = c"sampling",
                detail = c"",
                unit = c"steps",
                completed = ptr_int<-3,
                total = ptr_int<-8,
                stage_data = unsafe: const_ptr[void]<-ptr_of(sampling_progress),
            )
            var converted = gen.progress_event_from_raw(
                unsafe: const_ptr[sd.generation_progress_t]<-ptr_of(raw_progress)
            )
            let converted_ok = converted.stage == progress.Stage.sampling and converted.completed == 3 and converted.total == 8 and converted.sample_pass == 2 and converted.step_seconds == 0.25 and converted.denoised.is_some()
            converted.release()
            sd.tensor_free(preview_tensor.value)
            if not converted_ok:
                return fail("raw progress event mapping")

    var relay = gen.create_progress_relay() else:
        return fail("progress relay")
    defer: relay.release()

    # Exercise the callback with no pending cancel: the empty Option.none branch
    # must return to the caller instead of falling into unreachable code.
    var executing = sd.generation_progress_t(
        stage = c"executing",
        detail = c"",
        unit = c"",
        completed = ptr_int<-0,
        total = ptr_int<-0,
        stage_data = zero[const_ptr[void]],
    )
    gen.progress_callback(
        unsafe: const_ptr[sd.generation_progress_t]<-ptr_of(executing),
        relay.handle(),
    )
    var callback_snapshot = relay.snapshot()
    let callback_ok = callback_snapshot.stage == progress.Stage.executing
    callback_snapshot.release()
    if not callback_ok:
        return fail("progress callback with no pending cancel")

    match gen.load_with(components, options):
        Result.failure as failure:
            var error = failure.error
            io.print_format(f"generative editor probe: FAIL load (#{error.code}): #{error.message.as_str()}\n")
            error.release()
            return 1
        Result.success as loaded:
            var session = loaded.value
            defer: session.close()

            var progress_options = progress.default_progress_options()
            progress_options.preview.mode = progress.PreviewMode.proj
            progress_options.preview.interval = 1
            progress_options.preview.denoised = true
            match session.enable_progress(ref_of(relay), progress_options):
                Result.failure as failure:
                    var error = failure.error
                    io.print_format(f"generative editor probe: FAIL progress (#{error.code})\n")
                    error.release()
                    return 1
                Result.success:
                    pass

            var update = progress.empty_progress_event(progress.Stage.sampling)
            update.completed = 1
            update.total = 2
            update.step_seconds = 0.5
            update.denoised = Option[image.Image].some(value = make_image(60))
            relay.push(update)

            var snapshot = relay.snapshot()
            let preview_ok = snapshot.denoised.is_some() and snapshot.sequence == 1
            snapshot.release()
            if not preview_ok:
                return fail("progress preview snapshot")

            relay.request_cancel(progress.CancelMode.after_current)
            var cancelling = relay.snapshot()
            let cancel_ok = cancelling.cancel_requested and cancelling.cancel_mode == progress.CancelMode.after_current
            cancelling.release()
            relay.request_cancel(progress.CancelMode.reset)
            if not cancel_ok:
                return fail("progress cancel flag")
            session.cancel(progress.CancelMode.immediate)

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
                    let code = error.code
                    error.release()
                    match session.disable_progress(ref_of(relay)):
                        Result.failure as disable_failure:
                            var disable_error = disable_failure.error
                            io.print_format(
                                f"generative editor probe: FAIL progress clear (#{disable_error.code})\n"
                            )
                            disable_error.release()
                            return 1
                        Result.success:
                            pass
                    io.print_format(
                        f"generative editor probe: ok (expected model error #{code})\n"
                    )
                    return 0
                Result.success as batch:
                    var images = batch.value
                    let count = images.len()
                    images.release()
                    io.print_format(f"generative editor probe: FAIL unexpected success (#{count} images)\n")
                    return 1
