## Model-library scanning, classification, and bundle suggestions.

import std.binary as binary
import std.fs as fs
import std.ml.image_model as model
import std.ml.model_library as lib
import std.path as path
import std.str as text
import std.string as string


function write_string(writer: ref[binary.Writer], value: str) -> void:
    writer.write_ulong(ulong<-value.len)
    writer.write_bytes(text.as_byte_span(value))


function write_gguf_header(writer: ref[binary.Writer], tensor_count: ulong, metadata_count: ulong) -> void:
    writer.write_uint(0x46554747)
    writer.write_uint(3)
    writer.write_ulong(tensor_count)
    writer.write_ulong(metadata_count)


function write_meta_string(writer: ref[binary.Writer], key: str, value: str) -> void:
    write_string(writer, key)
    writer.write_uint(8)
    write_string(writer, value)


function write_tensor(writer: ref[binary.Writer], name: str, tensor_type: uint) -> void:
    write_string(writer, name)
    writer.write_uint(1)
    writer.write_ulong(1)
    writer.write_uint(tensor_type)
    writer.write_ulong(0)


function finish_gguf(target: str, writer: ref[binary.Writer]) -> bool:
    var padding = 32 - (writer.buffer.len() % 32)
    if padding == 32:
        padding = 0
    var index: ptr_uint = 0
    while index < padding:
        writer.write_ubyte(0)
        index += 1
    var payload = writer.finish()
    defer: payload.release()
    match fs.write_bytes(target, payload.as_span()):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function write_gguf(
    target: str,
    architecture: Option[str],
    names: span[str],
    types: span[uint],
) -> bool:
    var metadata_count: ulong = 0
    match architecture:
        Option.some:
            metadata_count = 1
        Option.none:
            pass
    var writer = binary.Writer.create()
    defer: writer.release()
    write_gguf_header(ref_of(writer), ulong<-names.len, metadata_count)
    match architecture:
        Option.some as value:
            write_meta_string(ref_of(writer), "general.architecture", value.value)
        Option.none:
            pass
    var index: ptr_uint = 0
    while index < names.len:
        var tensor_type: uint = 12
        if index < types.len:
            tensor_type = types[index]
        write_tensor(ref_of(writer), names[index], tensor_type)
        index += 1
    return finish_gguf(target, ref_of(writer))


function write_safetensors(target: str, names: span[str]) -> bool:
    var header = string.String.from_str("{")
    var offset: ptr_uint = 0
    var index: ptr_uint = 0
    while index < names.len:
        if index > 0:
            header.append(",")
        header.append("\"")
        header.append(names[index])
        header.append("\":{\"dtype\":\"F32\",\"shape\":[1],\"data_offsets\":[")
        header.append_format(f"#{offset}")
        offset += 4
        header.append(",")
        header.append_format(f"#{offset}")
        header.append("]}")
        index += 1
    header.append("}")

    var writer = binary.Writer.create()
    defer: writer.release()
    writer.write_ulong(ulong<-header.len)
    writer.write_bytes(text.as_byte_span(header.as_str()))
    header.release()
    var data_index: ptr_uint = 0
    while data_index < offset:
        writer.write_ubyte(0)
        data_index += 1
    var payload = writer.finish()
    defer: payload.release()
    match fs.write_bytes(target, payload.as_span()):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function st_fixture(dir: str, name: str, names: span[str]) -> bool:
    var target = path.join(dir, name)
    defer: target.release()
    return write_safetensors(target.as_str(), names)


function gguf_fixture(
    dir: str,
    name: str,
    architecture: Option[str],
    names: span[str],
    types: span[uint],
) -> bool:
    var target = path.join(dir, name)
    defer: target.release()
    return write_gguf(target.as_str(), architecture, names, types)


function write_fixtures(dir: str) -> bool:
    var sdxl_names = array[str, 5](
        "model.diffusion_model.label_emb.0.0.weight",
        "model.diffusion_model.input_blocks.0.0.weight",
        "first_stage_model.decoder.conv_in.weight",
        "conditioner.embedders.0.transformer.text_model.encoder.layers.0.weight",
        "conditioner.embedders.1.model.ln_final.weight",
    )
    if not st_fixture(dir, "sdxl_checkpoint.safetensors", sdxl_names.as_span()):
        return false

    var flux_names = array[str, 1]("double_blocks.0.img_attn.qkv.weight")
    var q4 = array[uint, 1](12)
    if not gguf_fixture(dir, "flux-q4_k_m.gguf", Option[str].none, flux_names.as_span(), q4.as_span()):
        return false

    var qwen_names = array[str, 1]("model.diffusion_model.txt_in.text_norm.weight")
    if not gguf_fixture(
        dir,
        "qwen-image-2.1-turbo-Q4_K_M.gguf",
        Option[str].some(value = "qwen_image"),
        qwen_names.as_span(),
        q4.as_span(),
    ):
        return false

    var z_names = array[str, 2]("cap_embedder.0.weight", "x_pad_token")
    if not gguf_fixture(dir, "z_image_turbo-Q4_K.gguf", Option[str].none, z_names.as_span(), q4.as_span()):
        return false

    var unet_names = array[str, 1]("input_blocks.0.0.weight")
    if not gguf_fixture(
        dir,
        "il-unet-Q4_K_M.gguf",
        Option[str].some(value = "sdxl"),
        unet_names.as_span(),
        q4.as_span(),
    ):
        return false

    var ae_names = array[str, 3]("decoder.conv_in.weight", "encoder.norm_out.weight", "quant_conv.weight")
    if not st_fixture(dir, "ae.safetensors", ae_names.as_span()):
        return false

    var qwen_vae_names = array[str, 3]("conv1.weight", "decoder.conv1.weight", "encoder.middle.0.weight")
    if not st_fixture(dir, "qwen_image_2.1_vae_bf16.safetensors", qwen_vae_names.as_span()):
        return false

    var clip_l_names = array[str, 1]("text_model.encoder.layers.0.weight")
    if not st_fixture(dir, "clip_l.safetensors", clip_l_names.as_span()):
        return false
    if not st_fixture(dir, "clip_g.safetensors", clip_l_names.as_span()):
        return false

    var t5_names = array[str, 2]("encoder.block.0.layer.0.weight", "shared.weight")
    if not st_fixture(dir, "t5xxl_fp16.safetensors", t5_names.as_span()):
        return false

    var llm_names = array[str, 1]("blk.0.attn_q.weight")
    if not gguf_fixture(
        dir,
        "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
        Option[str].some(value = "qwen3"),
        llm_names.as_span(),
        q4.as_span(),
    ):
        return false

    var vl_names = array[str, 1]("model.layers.0.weight")
    if not gguf_fixture(
        dir,
        "qwen3vl-8b-Q4_K_M.gguf",
        Option[str].some(value = "qwen3vl"),
        vl_names.as_span(),
        q4.as_span(),
    ):
        return false

    var vision_names = array[str, 1]("mmproj.0.weight")
    if not gguf_fixture(dir, "mmproj-qwen3vl.gguf", Option[str].none, vision_names.as_span(), q4.as_span()):
        return false

    var lora_names = array[str, 2](
        "lora_unet_down_blocks_0_lora_up.weight",
        "lora_unet_down_blocks_0_lora_down.weight",
    )
    if not st_fixture(dir, "pixel-art-xl.safetensors", lora_names.as_span()):
        return false

    var control_names = array[str, 2](
        "controlnet_cond_embedding.blocks.0.weight",
        "input_blocks.0.0.weight",
    )
    if not st_fixture(dir, "controlnet-union.safetensors", control_names.as_span()):
        return false

    var tae_names = array[str, 1]("decoder.layers.0.weight")
    if not st_fixture(dir, "taesd.safetensors", tae_names.as_span()):
        return false

    var upscaler_names = array[str, 1]("conv_first.weight")
    if not st_fixture(dir, "upscaler.safetensors", upscaler_names.as_span()):
        return false

    var broken = path.join(dir, "broken.gguf")
    defer: broken.release()
    var broken_bytes = array[ubyte, 32](0)
    broken_bytes[0] = 88
    broken_bytes[1] = 88
    broken_bytes[2] = 88
    broken_bytes[3] = 88
    match fs.write_bytes(broken.as_str(), broken_bytes.as_span()):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function expect_model(
    library: ref[lib.Library],
    dir: str,
    file_name: str,
    kind: lib.Kind,
    family: model.Family,
    role: lib.Role,
) -> void:
    var target = path.join(dir, file_name)
    defer: target.release()
    let item = library.find_path(target.as_str()) else:
        expect(false, "model not found")
        return
    let info = unsafe: read(item)
    expect(info.kind == kind, file_name)
    expect(info.family == family, file_name)
    expect(info.role == role, file_name)


function expect_component(bundle: lib.Bundle, component: model.Component, expected: str) -> void:
    var text_value: str = ""
    match component:
        model.Component.vae:
            match bundle.components.vae:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        model.Component.llm:
            match bundle.components.llm:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        model.Component.llm_vision:
            match bundle.components.llm_vision:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        model.Component.clip_l:
            match bundle.components.clip_l:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        model.Component.clip_g:
            match bundle.components.clip_g:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        model.Component.t5xxl:
            match bundle.components.t5xxl:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        model.Component.model:
            match bundle.components.model:
                Option.some as value:
                    text_value = value.value
                Option.none:
                    pass
        _:
            pass
    expect_eq(text_value, expected)


function suggest_for(library: ref[lib.Library], dir: str, file_name: str) -> lib.Bundle:
    var target = path.join(dir, file_name)
    defer: target.release()
    let item = library.find_path(target.as_str()) else:
        fatal(c"model_library_test: model not found")
    return lib.suggest(library, item)


@[test]
function test_scan_and_classify() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-models-") else:
        fatal(c"model_library_test: cannot create a temporary directory")
    if not write_fixtures(dir.as_str()):
        fatal(c"model_library_test: cannot write fixtures")

    match lib.scan(dir.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "library scan failed")
        Result.success as payload:
            var library = payload.value
            defer: library.release()
            expect_eq(int<-library.len(), 17)
            expect_eq(int<-library.issue_count(), 1)

            expect_model(
                ref_of(library),
                dir.as_str(),
                "sdxl_checkpoint.safetensors",
                lib.Kind.checkpoint,
                model.Family.sdxl,
                lib.Role.none,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "flux-q4_k_m.gguf",
                lib.Kind.diffusion_model,
                model.Family.flux,
                lib.Role.none,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "qwen-image-2.1-turbo-Q4_K_M.gguf",
                lib.Kind.diffusion_model,
                model.Family.qwen_image_2_1,
                lib.Role.none,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "z_image_turbo-Q4_K.gguf",
                lib.Kind.diffusion_model,
                model.Family.z_image,
                lib.Role.none,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "il-unet-Q4_K_M.gguf",
                lib.Kind.diffusion_model,
                model.Family.sdxl,
                lib.Role.none,
            )
            expect_model(
                ref_of(library), dir.as_str(), "ae.safetensors", lib.Kind.vae, model.Family.unknown, lib.Role.none
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "qwen_image_2.1_vae_bf16.safetensors",
                lib.Kind.vae,
                model.Family.unknown,
                lib.Role.none,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "clip_l.safetensors",
                lib.Kind.text_encoder,
                model.Family.unknown,
                lib.Role.clip_l,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "clip_g.safetensors",
                lib.Kind.text_encoder,
                model.Family.unknown,
                lib.Role.clip_g,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "t5xxl_fp16.safetensors",
                lib.Kind.text_encoder,
                model.Family.unknown,
                lib.Role.t5,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "Qwen3-4B-Instruct-2507-Q4_K_M.gguf",
                lib.Kind.text_encoder,
                model.Family.unknown,
                lib.Role.llm,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "qwen3vl-8b-Q4_K_M.gguf",
                lib.Kind.text_encoder,
                model.Family.unknown,
                lib.Role.llm,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "mmproj-qwen3vl.gguf",
                lib.Kind.vision_projector,
                model.Family.unknown,
                lib.Role.vision,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "pixel-art-xl.safetensors",
                lib.Kind.lora,
                model.Family.unknown,
                lib.Role.none,
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "controlnet-union.safetensors",
                lib.Kind.control_net,
                model.Family.unknown,
                lib.Role.none,
            )
            expect_model(
                ref_of(library), dir.as_str(), "taesd.safetensors", lib.Kind.tae, model.Family.unknown, lib.Role.none
            )
            expect_model(
                ref_of(library),
                dir.as_str(),
                "upscaler.safetensors",
                lib.Kind.unknown,
                model.Family.unknown,
                lib.Role.none,
            )

            var flux_target = path.join(dir.as_str(), "flux-q4_k_m.gguf")
            let flux_item = library.find_path(flux_target.as_str()) else:
                expect(false, "flux model missing")
                flux_target.release()
                return
            expect_eq(unsafe: read(flux_item).quantization.as_str(), "Q4_K_M")
            flux_target.release()

    let _ = fs.remove_tree(dir.as_str())
    dir.release()


@[test]
function test_bundle_suggestions() -> void:
    var dir = fs.create_temporary_directory_in_system_temp("mt-bundles-") else:
        fatal(c"model_library_test: cannot create a temporary directory")
    if not write_fixtures(dir.as_str()):
        fatal(c"model_library_test: cannot write fixtures")

    var ae_path = path.join(dir.as_str(), "ae.safetensors")
    var qwen_vae_path = path.join(dir.as_str(), "qwen_image_2.1_vae_bf16.safetensors")
    var clip_l_path = path.join(dir.as_str(), "clip_l.safetensors")
    var clip_g_path = path.join(dir.as_str(), "clip_g.safetensors")
    var t5_path = path.join(dir.as_str(), "t5xxl_fp16.safetensors")
    var qwen3_path = path.join(dir.as_str(), "Qwen3-4B-Instruct-2507-Q4_K_M.gguf")
    var qwen3vl_path = path.join(dir.as_str(), "qwen3vl-8b-Q4_K_M.gguf")
    var vision_path = path.join(dir.as_str(), "mmproj-qwen3vl.gguf")
    var checkpoint_path = path.join(dir.as_str(), "sdxl_checkpoint.safetensors")

    match lib.scan(dir.as_str()):
        Result.failure:
            expect(false, "library scan failed")
        Result.success as payload:
            var library = payload.value
            defer: library.release()

            var flux = suggest_for(ref_of(library), dir.as_str(), "flux-q4_k_m.gguf")
            defer: flux.release()
            expect(flux.complete)
            expect(flux.family == model.Family.flux)
            expect_component(flux, model.Component.vae, ae_path.as_str())
            expect_component(flux, model.Component.clip_l, clip_l_path.as_str())
            expect_component(flux, model.Component.t5xxl, t5_path.as_str())

            var qwen = suggest_for(ref_of(library), dir.as_str(), "qwen-image-2.1-turbo-Q4_K_M.gguf")
            defer: qwen.release()
            expect(qwen.complete)
            expect_component(qwen, model.Component.vae, qwen_vae_path.as_str())
            expect_component(qwen, model.Component.llm, qwen3vl_path.as_str())
            expect_component(qwen, model.Component.llm_vision, vision_path.as_str())

            var z_image = suggest_for(ref_of(library), dir.as_str(), "z_image_turbo-Q4_K.gguf")
            defer: z_image.release()
            expect(z_image.complete)
            expect_component(z_image, model.Component.vae, ae_path.as_str())
            expect_component(z_image, model.Component.llm, qwen3_path.as_str())

            var sdxl = suggest_for(ref_of(library), dir.as_str(), "sdxl_checkpoint.safetensors")
            defer: sdxl.release()
            expect(sdxl.complete)
            expect_component(sdxl, model.Component.model, checkpoint_path.as_str())

            var unet = suggest_for(ref_of(library), dir.as_str(), "il-unet-Q4_K_M.gguf")
            defer: unet.release()
            expect(not unet.complete)
            expect_component(unet, model.Component.clip_l, clip_l_path.as_str())
            expect_component(unet, model.Component.clip_g, clip_g_path.as_str())
            expect(unet.components.vae.is_none())

    ae_path.release()
    qwen_vae_path.release()
    clip_l_path.release()
    clip_g_path.release()
    t5_path.release()
    qwen3_path.release()
    qwen3vl_path.release()
    vision_path.release()
    checkpoint_path.release()
    let _ = fs.remove_tree(dir.as_str())
    dir.release()
