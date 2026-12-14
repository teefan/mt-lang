## Model-family presets and component paths for the generative-image API.

import std.ml.image_model as im


@[test]
function test_qwen_image_2_1_turbo_preset() -> void:
    let sampling = im.sampling_for(im.Family.qwen_image_2_1_turbo)
    expect_eq(sampling.width, 1024)
    expect_eq(sampling.height, 1024)
    expect_eq(sampling.steps, 8)
    expect(sampling.cfg_scale == 1.0)
    expect_eq(sampling.sampler, "euler")
    expect_eq(sampling.scheduler, "flux")
    expect_eq(int<-sampling.sigmas.count, 9)
    expect(sampling.sigmas.values[0] == 1.0)
    expect(sampling.sigmas.values[8] == 0.0)

    var index: ptr_uint = 1
    while index < sampling.sigmas.count:
        expect(
            sampling.sigmas.values[index] < sampling.sigmas.values[index - 1],
            "turbo sigmas must be strictly decreasing",
        )
        index += 1


@[test]
function test_z_image_turbo_preset() -> void:
    let sampling = im.sampling_for(im.Family.z_image_turbo)
    expect_eq(sampling.width, 512)
    expect_eq(sampling.height, 1024)
    expect_eq(sampling.steps, 8)
    expect(sampling.cfg_scale == 1.0)
    expect_eq(sampling.sampler, "euler")
    expect_eq(sampling.scheduler, "discrete")
    expect_eq(int<-sampling.sigmas.count, 0)


@[test]
function test_pony_preset() -> void:
    let sampling = im.sampling_for(im.Family.pony_v6)
    expect_eq(sampling.steps, 25)
    expect(sampling.cfg_scale == 6.0)
    expect_eq(sampling.clip_skip, 2)


@[test]
function test_components_paths() -> void:
    var components = im.Components.create()
    expect(components.model.is_none())
    expect(components.diffusion_model.is_none())
    expect(components.vae.is_none())
    expect(components.llm.is_none())
    expect(components.llm_vision.is_none())

    components.set(im.Component.diffusion_model, "dit.safetensors")
    components.set(im.Component.vae, "vae.safetensors")
    components.set(im.Component.llm, "text-encoder.gguf")
    components.set(im.Component.llm_vision, "mmproj.gguf")
    expect_eq(components.get(im.Component.diffusion_model).unwrap(), "dit.safetensors")
    expect_eq(components.get(im.Component.vae).unwrap(), "vae.safetensors")
    expect_eq(components.get(im.Component.llm).unwrap(), "text-encoder.gguf")
    expect_eq(components.get(im.Component.llm_vision).unwrap(), "mmproj.gguf")

    let split = im.Components.split("dit", "vae", "llm")
    expect_eq(split.diffusion_model.unwrap(), "dit")
    expect_eq(split.vae.unwrap(), "vae")
    expect_eq(split.llm.unwrap(), "llm")
    expect(split.model.is_none())

    let checkpoint = im.Components.checkpoint("checkpoint.safetensors")
    expect_eq(checkpoint.model.unwrap(), "checkpoint.safetensors")
