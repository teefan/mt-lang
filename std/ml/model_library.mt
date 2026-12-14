## Model-library scanning and classification.
##
## Walks a model root, reads only safetensors/GGUF headers, and classifies each
## file as a checkpoint, diffusion model, VAE, text encoder, vision projector,
## TAE, LoRA, or ControlNet.  A bundle suggestion fills the engine `Components`
## from the library, preferring files whose names and metadata match the
## selected model family; every guess is reported in `Bundle.notes` so a UI can
## show it and let the user override a slot.
##
## The library owns the path strings that `Components` borrows.  Keep the
## `Library` alive for as long as the bundle or a generated `Components` value.

import std.fs as fs
import std.ml.gguf as gguf
import std.ml.image_model as model
import std.ml.safetensors as st
import std.path as path
import std.str as text
import std.string as string
import std.vec as vec

public struct Error:
    code: int
    message: string.String


extending Error:
    public editable function release() -> void:
        this.message.release()

public enum Format: ubyte
    safetensors = 0
    gguf = 1

public enum Kind: ubyte
    unknown = 0
    checkpoint = 1
    diffusion_model = 2
    vae = 3
    text_encoder = 4
    vision_projector = 5
    tae = 6
    lora = 7
    control_net = 8

public enum Role: ubyte
    none = 0
    clip_l = 1
    clip_g = 2
    t5 = 3
    llm = 4
    vision = 5

public struct ModelInfo:
    path: string.String
    format: Format
    kind: Kind
    role: Role
    family: model.Family
    hint: model.Family
    architecture: string.String
    quantization: string.String
    name: string.String
    tensor_count: ptr_uint
    file_size: ptr_uint


extending ModelInfo:
    public editable function release() -> void:
        this.path.release()
        this.architecture.release()
        this.quantization.release()
        this.name.release()

    public function kind_name() -> str:
        return kind_label(this.kind)

    public function role_name() -> str:
        return role_label(this.role)

    public function component() -> Option[model.Component]:
        match this.kind:
            Kind.checkpoint:
                return Option[model.Component].some(value = model.Component.model)
            Kind.diffusion_model:
                return Option[model.Component].some(value = model.Component.diffusion_model)
            Kind.vae:
                return Option[model.Component].some(value = model.Component.vae)
            Kind.tae:
                return Option[model.Component].some(value = model.Component.taesd)
            Kind.control_net:
                return Option[model.Component].some(value = model.Component.control_net)
            Kind.vision_projector:
                return Option[model.Component].some(value = model.Component.llm_vision)
            Kind.text_encoder:
                match this.role:
                    Role.clip_l:
                        return Option[model.Component].some(value = model.Component.clip_l)
                    Role.clip_g:
                        return Option[model.Component].some(value = model.Component.clip_g)
                    Role.t5:
                        return Option[model.Component].some(value = model.Component.t5xxl)
                    Role.llm:
                        return Option[model.Component].some(value = model.Component.llm)
                    _:
                        return Option[model.Component].none
            _:
                return Option[model.Component].none

public struct Issue:
    path: string.String
    message: string.String


extending Issue:
    public editable function release() -> void:
        this.path.release()
        this.message.release()

public struct Library:
    root: string.String
    models: vec.Vec[ModelInfo]
    issues: vec.Vec[Issue]


extending Library:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.models.len():
            let item = this.models.get(index) else:
                break
            unsafe: read(item).release()
            index += 1
        this.models.release()

        index = 0
        while index < this.issues.len():
            let issue = this.issues.get(index) else:
                break
            unsafe: read(issue).release()
            index += 1
        this.issues.release()
        this.root.release()

    public function len() -> ptr_uint:
        return this.models.len()

    public function get(index: ptr_uint) -> ptr[ModelInfo]?:
        return this.models.get(index)

    public function issue_count() -> ptr_uint:
        return this.issues.len()

    public function issue(index: ptr_uint) -> ptr[Issue]?:
        return this.issues.get(index)

    public function count_kind(kind: Kind) -> ptr_uint:
        var total: ptr_uint = 0
        var index: ptr_uint = 0
        while index < this.models.len():
            let item = this.models.get(index) else:
                break
            if unsafe: read(item).kind == kind:
                total += 1
            index += 1
        return total

    public function find_path(target: str) -> ptr[ModelInfo]?:
        var index: ptr_uint = 0
        while index < this.models.len():
            let item = this.models.get(index) else:
                return null
            if unsafe: read(item).path.as_str().equal(target):
                return item
            index += 1
        return null

    public function find_kind(kind: Kind) -> ptr[ModelInfo]?:
        var index: ptr_uint = 0
        while index < this.models.len():
            let item = this.models.get(index) else:
                return null
            if unsafe: read(item).kind == kind:
                return item
            index += 1
        return null

    public function find_role(kind: Kind, role: Role) -> ptr[ModelInfo]?:
        var index: ptr_uint = 0
        while index < this.models.len():
            let item = this.models.get(index) else:
                return null
            let info = unsafe: read(item)
            if info.kind == kind and info.role == role:
                return item
            index += 1
        return null

    public function find_component(component: model.Component) -> ptr[ModelInfo]?:
        var index: ptr_uint = 0
        while index < this.models.len():
            let item = this.models.get(index) else:
                return null
            match unsafe: read(item).component():
                Option.some as value:
                    if value.value == component:
                        return item
                Option.none:
                    pass
            index += 1
        return null

public struct Bundle:
    family: model.Family
    components: model.Components
    complete: bool
    notes: vec.Vec[string.String]


extending Bundle:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.notes.len():
            let note = this.notes.get(index) else:
                break
            unsafe: read(note).release()
            index += 1
        this.notes.release()

    public editable function add_note(message: str) -> void:
        this.notes.push(string.String.from_str(message))

    public editable function set(component: model.Component, info: ptr[ModelInfo]) -> void:
        this.components.set(component, unsafe: read(info).path.as_str())


struct Signatures:
    has_unet: bool
    has_vae: bool
    has_text_encoder: bool
    has_text_encoder_2: bool
    has_label_emb: bool
    has_double_blocks: bool
    has_transformer: bool
    has_qwen_text_norm: bool
    has_qwen_img_mod: bool
    has_qwen_img_in: bool
    has_z_cap_embedder: bool
    has_z_pad_token: bool
    has_z_local_decoder: bool
    has_lora: bool
    has_control: bool
    has_tae: bool
    has_vision: bool
    has_clip_l: bool
    has_clip_g: bool
    has_t5: bool
    has_llm: bool


function diffusion_base(name: str) -> str:
    if name.starts_with("model.diffusion_model."):
        return name.slice(22, name.len - 22)
    if name.starts_with("diffusion_model."):
        return name.slice(16, name.len - 16)
    return name


function observe(signatures: ref[Signatures], name: str) -> void:
    let base = diffusion_base(name)
    if (
        name.starts_with("first_stage_model.")
        or name.starts_with("vae.")
        or name.starts_with("decoder.conv_in")
        or name.starts_with("decoder.conv1")
        or name.starts_with("decoder.conv2")
        or name.starts_with("decoder.conv_out")
        or name.starts_with("decoder.mid")
        or name.starts_with("decoder.middle")
        or name.starts_with("decoder.up_blocks")
        or name.starts_with("decoder.head")
        or name.starts_with("encoder.conv_in")
        or name.starts_with("encoder.conv1")
        or name.starts_with("encoder.conv2")
        or name.starts_with("encoder.conv_out")
        or name.starts_with("encoder.middle")
        or name.starts_with("encoder.head")
        or name.starts_with("encoder.norm_out")
        or name.starts_with("conv1.")
        or name.starts_with("conv2.")
        or name.starts_with("quant_conv.")
        or name.starts_with("post_quant_conv.")
    ):
        signatures.has_vae = true
    if base.starts_with("input_blocks.") or base.starts_with("down_blocks."):
        signatures.has_unet = true
    if base.starts_with("label_emb."):
        signatures.has_label_emb = true
    if base.starts_with("double_blocks."):
        signatures.has_double_blocks = true
    if base.starts_with("transformer_blocks."):
        signatures.has_transformer = true
    if base.starts_with("txt_in.text_norm."):
        signatures.has_qwen_text_norm = true
    if base.starts_with("img_mod.") or base.contains_substring(".img_mod."):
        signatures.has_qwen_img_mod = true
    if base.starts_with("img_in."):
        signatures.has_qwen_img_in = true
    if base.starts_with("cap_embedder."):
        signatures.has_z_cap_embedder = true
    if base.equal("x_pad_token") or base.equal("cap_pad_token"):
        signatures.has_z_pad_token = true
    if base.contains_substring("local_decoder"):
        signatures.has_z_local_decoder = true

    if name.starts_with("conditioner.embedders.0."):
        signatures.has_text_encoder = true
        signatures.has_clip_l = true
    if name.starts_with("conditioner.embedders.1."):
        signatures.has_text_encoder_2 = true
        signatures.has_clip_g = true
    if (
        name.starts_with("text_encoder.")
        or name.starts_with("text_model.")
        or name.starts_with("cond_stage_model.")
    ):
        signatures.has_text_encoder = true
        signatures.has_clip_l = true
    if name.starts_with("text_encoder_2."):
        signatures.has_text_encoder_2 = true
        signatures.has_clip_g = true
    if name.starts_with("encoder.block.") or name.starts_with("shared."):
        signatures.has_t5 = true
    if (
        base.starts_with("model.layers.")
        or base.starts_with("model.embed_tokens.")
        or name.starts_with("model.layers.")
        or name.starts_with("model.embed_tokens.")
        or name.starts_with("blk.")
        or name.starts_with("token_embd.")
        or name.starts_with("output_norm.")
        or name.starts_with("lm_head.")
    ):
        signatures.has_llm = true
    if (
        name.starts_with("vision_model.")
        or name.starts_with("multi_modal_projector.")
        or name.starts_with("visual.")
        or name.starts_with("patch_embedding")
        or name.contains_substring("mmproj")
    ):
        signatures.has_vision = true

    if (
        name.contains_substring("lora_up")
        or name.contains_substring("lora_down")
        or name.contains_substring("lora_A")
        or name.contains_substring("lora_B")
        or name.contains_substring("lora_te")
    ):
        signatures.has_lora = true
    if (
        name.starts_with("control_model.")
        or name.starts_with("controlnet.")
        or name.contains_substring("controlnet")
        or name.contains_substring("control_add_embedding")
        or name.contains_substring("zero_convs.")
        or name.contains_substring("input_hint_block.")
    ):
        signatures.has_control = true
    if name.starts_with("decoder.layers.") or name.contains_substring("taesd"):
        signatures.has_tae = true


function kind_label(kind: Kind) -> str:
    match kind:
        Kind.checkpoint:
            return "checkpoint"
        Kind.diffusion_model:
            return "diffusion_model"
        Kind.vae:
            return "vae"
        Kind.text_encoder:
            return "text_encoder"
        Kind.vision_projector:
            return "vision_projector"
        Kind.tae:
            return "tae"
        Kind.lora:
            return "lora"
        Kind.control_net:
            return "control_net"
        _:
            return "unknown"


function role_label(role: Role) -> str:
    match role:
        Role.clip_l:
            return "clip_l"
        Role.clip_g:
            return "clip_g"
        Role.t5:
            return "t5"
        Role.llm:
            return "llm"
        Role.vision:
            return "vision"
        _:
            return "none"


function ascii_lower(value: ubyte) -> ubyte:
    if value >= 65 and value <= 90:
        return value + 32
    return value


function equal_ci(left: str, right: str) -> bool:
    if left.len != right.len:
        return false
    var index: ptr_uint = 0
    while index < left.len:
        if ascii_lower(left.byte_at(index)) != ascii_lower(right.byte_at(index)):
            return false
        index += 1
    return true


function contains_ci(haystack: str, needle: str) -> bool:
    if needle.len == 0:
        return true
    if needle.len > haystack.len:
        return false
    var start: ptr_uint = 0
    while start + needle.len <= haystack.len:
        var index: ptr_uint = 0
        var matches = true
        while index < needle.len:
            if ascii_lower(haystack.byte_at(start + index)) != ascii_lower(needle.byte_at(index)):
                matches = false
                break
            index += 1
        if matches:
            return true
        start += 1
    return false


function family_from_name(stem: str) -> model.Family:
    let qwen_image = contains_ci(stem, "qwen_image") or contains_ci(stem, "qwen-image")
    if qwen_image and (contains_ci(stem, "2.1") or contains_ci(stem, "2_1") or contains_ci(stem, "2-1")):
        return model.Family.qwen_image_2_1
    if qwen_image:
        return model.Family.qwen_image
    if contains_ci(stem, "flux"):
        return model.Family.flux
    if contains_ci(stem, "z-image") or contains_ci(stem, "zimage") or contains_ci(stem, "z_image"):
        return model.Family.z_image
    if contains_ci(stem, "pony"):
        return model.Family.pony_v6
    if (
        contains_ci(stem, "illustrious")
        or contains_ci(stem, "-il-")
        or contains_ci(stem, "_il_")
        or contains_ci(stem, "-il_")
        or contains_ci(stem, "_il-")
    ):
        return model.Family.illustrious
    if (
        contains_ci(stem, "sdxl")
        or contains_ci(stem, "-xl-")
        or contains_ci(stem, "_xl_")
        or contains_ci(stem, "-xl_")
        or contains_ci(stem, "_xl-")
    ):
        return model.Family.sdxl
    if (
        contains_ci(stem, "sd15")
        or contains_ci(stem, "sd1.5")
        or contains_ci(stem, "sd1_5")
        or contains_ci(stem, "sd-1.5")
        or contains_ci(stem, "sd1")
    ):
        return model.Family.sd1
    if equal_ci(stem, "ae"):
        return model.Family.flux
    return model.Family.unknown


function quantization_from_name(stem: str) -> Option[str]:
    if contains_ci(stem, "q4_k_m"):
        return Option[str].some(value = "Q4_K_M")
    if contains_ci(stem, "q4_k_s"):
        return Option[str].some(value = "Q4_K_S")
    if contains_ci(stem, "q5_k_m"):
        return Option[str].some(value = "Q5_K_M")
    if contains_ci(stem, "q5_k_s"):
        return Option[str].some(value = "Q5_K_S")
    if contains_ci(stem, "q4_k"):
        return Option[str].some(value = "Q4_K")
    if contains_ci(stem, "q5_k"):
        return Option[str].some(value = "Q5_K")
    if contains_ci(stem, "q6_k"):
        return Option[str].some(value = "Q6_K")
    if contains_ci(stem, "q8_0"):
        return Option[str].some(value = "Q8_0")
    if contains_ci(stem, "q4_0"):
        return Option[str].some(value = "Q4_0")
    if contains_ci(stem, "q5_0"):
        return Option[str].some(value = "Q5_0")
    if contains_ci(stem, "iq4_xs"):
        return Option[str].some(value = "IQ4_XS")
    if contains_ci(stem, "iq3"):
        return Option[str].some(value = "IQ3")
    if contains_ci(stem, "iq2"):
        return Option[str].some(value = "IQ2")
    if contains_ci(stem, "int8"):
        return Option[str].some(value = "INT8")
    if contains_ci(stem, "fp8") or contains_ci(stem, "f8_e4m3"):
        return Option[str].some(value = "FP8")
    if contains_ci(stem, "bf16"):
        return Option[str].some(value = "BF16")
    if contains_ci(stem, "fp16") or contains_ci(stem, "f16"):
        return Option[str].some(value = "F16")
    if contains_ci(stem, "fp32") or contains_ci(stem, "f32"):
        return Option[str].some(value = "F32")
    return Option[str].none


function family_from_architecture(architecture: str) -> model.Family:
    if contains_ci(architecture, "qwen_image") or contains_ci(architecture, "qwen-image"):
        if contains_ci(architecture, "2.1") or contains_ci(architecture, "2_1"):
            return model.Family.qwen_image_2_1
        return model.Family.qwen_image
    if contains_ci(architecture, "flux"):
        return model.Family.flux
    if contains_ci(architecture, "z_image") or contains_ci(architecture, "z-image"):
        return model.Family.z_image
    if contains_ci(architecture, "stable-diffusion-xl") or contains_ci(architecture, "sdxl"):
        return model.Family.sdxl
    if (
        contains_ci(architecture, "stable-diffusion-v1")
        or contains_ci(architecture, "sd15")
        or contains_ci(architecture, "sd1")
    ):
        return model.Family.sd1
    return model.Family.unknown


function family_from_signatures(signatures: Signatures, architecture: str) -> model.Family:
    if signatures.has_qwen_text_norm:
        return model.Family.qwen_image_2_1
    if signatures.has_z_cap_embedder and signatures.has_z_pad_token and not signatures.has_z_local_decoder:
        return model.Family.z_image
    if signatures.has_double_blocks:
        return model.Family.flux
    if signatures.has_qwen_img_mod and signatures.has_qwen_img_in:
        return model.Family.qwen_image
    let from_architecture = family_from_architecture(architecture)
    if from_architecture != model.Family.unknown:
        return from_architecture
    if signatures.has_label_emb and signatures.has_text_encoder_2:
        return model.Family.sdxl
    if signatures.has_unet and signatures.has_text_encoder_2:
        return model.Family.sdxl
    if signatures.has_unet:
        return model.Family.sd1
    return model.Family.unknown


function classify_role(signatures: Signatures, stem: str) -> Role:
    if signatures.has_t5:
        return Role.t5
    if signatures.has_clip_g or contains_ci(stem, "clip_g") or contains_ci(stem, "clip-g"):
        return Role.clip_g
    if signatures.has_clip_l:
        return Role.clip_l
    if signatures.has_llm:
        return Role.llm
    if signatures.has_vision:
        return Role.vision
    return Role.none


function classify_kind(signatures: Signatures) -> Kind:
    if signatures.has_lora:
        return Kind.lora
    if signatures.has_control:
        return Kind.control_net
    if signatures.has_tae:
        return Kind.tae
    if signatures.has_unet and signatures.has_vae:
        return Kind.checkpoint
    if (
        signatures.has_unet
        or signatures.has_double_blocks
        or signatures.has_transformer
        or signatures.has_z_cap_embedder
        or signatures.has_qwen_text_norm
    ):
        return Kind.diffusion_model
    if signatures.has_text_encoder or signatures.has_text_encoder_2 or signatures.has_t5 or signatures.has_llm:
        return Kind.text_encoder
    if signatures.has_vae:
        return Kind.vae
    if signatures.has_vision:
        return Kind.vision_projector
    return Kind.unknown


function take_fs_error(raw: fs.Error) -> Error:
    let code = raw.code
    var message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = code, message = message)


function take_safetensors_error(raw: st.Error) -> Error:
    let code = raw.code
    var message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = code, message = message)


function take_gguf_error(raw: gguf.Error) -> Error:
    let code = raw.code
    var message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = code, message = message)


function safetensors_quantization(header: ref[st.Header]) -> string.String:
    var counts = array[ptr_uint, 15](0)
    var index: ptr_uint = 0
    while index < header.tensors.len():
        let tensor = header.tensors.get(index) else:
            break
        let dtype = int<-unsafe: read(tensor).dtype
        if dtype >= 0 and dtype < 15:
            counts[dtype] += 1
        index += 1

    let f16 = counts[5]
    let bf16 = counts[6]
    let f32 = counts[9]
    let int8 = counts[1] + counts[2]
    var label: str = "unknown"
    var mixed = false
    if int8 > 0:
        label = "INT8"
        mixed = (f16 + bf16 + f32) > 0
    else if f16 > 0 and f16 >= bf16:
        label = "F16"
        mixed = bf16 > 0 or f32 > 0
    else if bf16 > 0:
        label = "BF16"
        mixed = f32 > 0
    else if f32 > 0:
        label = "F32"
    var result = string.String.from_str(label)
    if mixed:
        result.append(" (mixed)")
    return result


function gguf_quantization(header: ref[gguf.Header]) -> string.String:
    var counts = array[ptr_uint, 64](0)
    var index: ptr_uint = 0
    while index < header.tensors.len():
        let tensor = header.tensors.get(index) else:
            break
        let kind = int<-unsafe: read(tensor).tensor_type
        if kind >= 0 and kind < 64:
            counts[kind] += 1
        index += 1

    var best_kind = -1
    var best_count: ptr_uint = 0
    var quantized_types: ptr_uint = 0
    index = 0
    while index < 64:
        if counts[index] > 0 and is_quantized_type(uint<-index):
            quantized_types += 1
            if counts[index] > best_count:
                best_count = counts[index]
                best_kind = int<-index
        index += 1

    var mixed = quantized_types > 1
    if best_kind < 0:
        ## No quantized tensors: report the dominant storage type.
        index = 0
        while index < 64:
            let candidate = uint<-index
            if (candidate == 0 or candidate == 1 or candidate == 30) and counts[index] > best_count:
                best_count = counts[index]
                best_kind = int<-index
            index += 1
        mixed = false

    if best_kind < 0:
        return string.String.from_str("unknown")
    var result = string.String.from_str(gguf.tensor_type_name(uint<-best_kind))
    if mixed:
        result.append(" (mixed)")
    return result


function is_quantized_type(kind: uint) -> bool:
    if kind == 0 or kind == 1 or kind == 30:
        return false
    if kind >= 24 and kind <= 28:
        return false
    return true


function inspect_safetensors(file_path: str) -> Result[ModelInfo, Error]:
    var header_value = zero[st.Header]
    match st.open(file_path):
        Result.failure as failure:
            return Result[ModelInfo, Error].failure(error = take_safetensors_error(failure.error))
        Result.success as payload:
            header_value = payload.value
    var header = header_value
    defer: header.release()

    var signatures = zero[Signatures]
    var index: ptr_uint = 0
    while index < header.tensors.len():
        let tensor = header.tensors.get(index) else:
            break
        observe(ref_of(signatures), unsafe: read(tensor).name.as_str())
        index += 1

    var architecture = string.String.create()
    match header.metadata_value("modelspec.architecture"):
        Option.some as value:
            architecture.release()
            architecture = string.String.from_str(value.value)
        Option.none:
            pass
    match header.metadata_value("ss_network_module"):
        Option.some as value:
            if contains_ci(value.value, "lora") or contains_ci(value.value, "lycoris"):
                signatures.has_lora = true
        Option.none:
            pass

    let stem = path.stem(file_path)
    var family = family_from_signatures(signatures, architecture.as_str())
    var role = classify_role(signatures, stem)
    let kind = classify_kind(signatures)
    if kind != Kind.checkpoint and kind != Kind.diffusion_model:
        family = model.Family.unknown
    if kind != Kind.text_encoder and kind != Kind.vision_projector:
        role = Role.none
    var hint = family_from_name(stem)
    if hint == model.Family.unknown:
        hint = family_from_architecture(architecture.as_str())
    var quantization = safetensors_quantization(ref_of(header))
    match quantization_from_name(stem):
        Option.some as label:
            quantization.release()
            quantization = string.String.from_str(label.value)
        Option.none:
            pass

    return Result[ModelInfo, Error].success(value = ModelInfo(
        path = string.String.from_str(file_path),
        format = Format.safetensors,
        kind = kind,
        role = role,
        family = family,
        hint = hint,
        architecture = architecture,
        quantization = quantization,
        name = string.String.from_str(stem),
        tensor_count = header.tensor_count(),
        file_size = header.file_size,
    ))


function inspect_gguf(file_path: str) -> Result[ModelInfo, Error]:
    var header_value = zero[gguf.Header]
    match gguf.open(file_path):
        Result.failure as failure:
            return Result[ModelInfo, Error].failure(error = take_gguf_error(failure.error))
        Result.success as payload:
            header_value = payload.value
    var header = header_value
    defer: header.release()

    var signatures = zero[Signatures]
    var index: ptr_uint = 0
    while index < header.tensors.len():
        let tensor = header.tensors.get(index) else:
            break
        observe(ref_of(signatures), unsafe: read(tensor).name.as_str())
        index += 1

    var architecture = string.String.create()
    match header.architecture():
        Option.some as value:
            architecture = string.String.from_str(value.value)
        Option.none:
            pass
    let stem = path.stem(file_path)
    var family = family_from_signatures(signatures, architecture.as_str())
    var role = classify_role(signatures, stem)
    let kind = classify_kind(signatures)
    if kind != Kind.checkpoint and kind != Kind.diffusion_model:
        family = model.Family.unknown
    if kind != Kind.text_encoder and kind != Kind.vision_projector:
        role = Role.none
    var hint = family_from_name(stem)
    if hint == model.Family.unknown:
        hint = family_from_architecture(architecture.as_str())
    var quantization = gguf_quantization(ref_of(header))
    match quantization_from_name(stem):
        Option.some as label:
            quantization.release()
            quantization = string.String.from_str(label.value)
        Option.none:
            pass

    var display_name = string.String.from_str(stem)
    match header.metadata_string("general.name"):
        Option.some as value:
            display_name.release()
            display_name = string.String.from_str(value.value)
        Option.none:
            match header.metadata_string("general.basename"):
                Option.some as value:
                    display_name.release()
                    display_name = string.String.from_str(value.value)
                Option.none:
                    pass

    return Result[ModelInfo, Error].success(value = ModelInfo(
        path = string.String.from_str(file_path),
        format = Format.gguf,
        kind = kind,
        role = role,
        family = family,
        hint = hint,
        architecture = architecture,
        quantization = quantization,
        name = display_name,
        tensor_count = header.tensor_count(),
        file_size = header.file_size,
    ))


## Inspect one model file.  Only the safetensors/GGUF header is read.
public function inspect(file_path: str) -> Result[ModelInfo, Error]:
    let extension = path.extension(file_path) else:
        return Result[ModelInfo, Error].failure(error = Error(
            code = 1,
            message = string.String.from_str("model file has no extension"),
        ))
    if equal_ci(extension, ".gguf"):
        return inspect_gguf(file_path)
    if equal_ci(extension, ".safetensors"):
        return inspect_safetensors(file_path)
    return Result[ModelInfo, Error].failure(error = Error(
        code = 1,
        message = string.String.from_str("unsupported model extension"),
    ))


## Scan `root` recursively for safetensors and GGUF files.  Unreadable or
## malformed files are recorded in `issues`; the scan itself fails only when the
## root cannot be listed.
public function scan(root: str) -> Result[Library, Error]:
    if not fs.is_directory(root):
        return Result[Library, Error].failure(error = Error(
            code = 1,
            message = string.String.from_str("model root is not a directory"),
        ))

    var entries_value = zero[fs.Entries]
    match fs.list_files_recursive(root):
        Result.failure as failure:
            return Result[Library, Error].failure(error = take_fs_error(failure.error))
        Result.success as payload:
            entries_value = payload.value
    var entries = entries_value
    defer: entries.release()

    var library = Library(
        root = string.String.from_str(root),
        models = vec.Vec[ModelInfo].create(),
        issues = vec.Vec[Issue].create(),
    )

    var index: ptr_uint = 0
    while index < entries.len():
        let entry = entries.get(index) else:
            break
        let file_path = entry
        match path.extension(file_path):
            Option.some as extension:
                if equal_ci(extension.value, ".gguf") or equal_ci(extension.value, ".safetensors"):
                    match inspect(file_path):
                        Result.failure as failure:
                            var error = failure.error
                            library.issues.push(Issue(
                                path = string.String.from_str(file_path),
                                message = string.String.from_str(error.message.as_str()),
                            ))
                            error.release()
                        Result.success as inspected:
                            library.models.push(inspected.value)
            Option.none:
                pass
        index += 1

    return Result[Library, Error].success(value = library)


function is_required_slot(component: model.Component, family: model.Family) -> bool:
    match component:
        model.Component.model:
            return true
        model.Component.diffusion_model:
            return true
        model.Component.vae:
            return true
        model.Component.llm:
            return (
                family == model.Family.qwen_image
                or family == model.Family.qwen_image_2_1
                or family == model.Family.z_image
            )
        model.Component.clip_l:
            return (
                family == model.Family.flux
                or family == model.Family.sdxl
                or family == model.Family.pony_v6
                or family == model.Family.illustrious
                or family == model.Family.sd1
            )
        model.Component.clip_g:
            return (
                family == model.Family.sdxl
                or family == model.Family.pony_v6
                or family == model.Family.illustrious
            )
        model.Component.t5xxl:
            return family == model.Family.flux
        _:
            return false


function has_component(components: model.Components, component: model.Component) -> bool:
    match component:
        model.Component.model:
            return components.model.is_some()
        model.Component.diffusion_model:
            return components.diffusion_model.is_some()
        model.Component.vae:
            return components.vae.is_some()
        model.Component.llm:
            return components.llm.is_some()
        model.Component.llm_vision:
            return components.llm_vision.is_some()
        model.Component.clip_l:
            return components.clip_l.is_some()
        model.Component.clip_g:
            return components.clip_g.is_some()
        model.Component.t5xxl:
            return components.t5xxl.is_some()
        model.Component.taesd:
            return components.taesd.is_some()
        model.Component.control_net:
            return components.control_net.is_some()


function nullable_model(value: ptr[ModelInfo]?) -> Option[ptr[ModelInfo]]:
    let live = value else:
        return Option[ptr[ModelInfo]].none
    return Option[ptr[ModelInfo]].some(value = live)


function vae_matches(hint: model.Family, family: model.Family) -> bool:
    if hint == model.Family.unknown:
        return true
    if hint == family:
        return true
    if (family == model.Family.flux or family == model.Family.z_image) and (
        hint == model.Family.flux or hint == model.Family.z_image
    ):
        return true
    return false


function pick_vae(library: ref[Library], family: model.Family) -> Option[ptr[ModelInfo]]:
    var fallback: ptr[ModelInfo]?= null
    var index: ptr_uint = 0
    while index < library.models.len():
        let item = library.models.get(index) else:
            return nullable_model(fallback)
        let info = unsafe: read(item)
        if info.kind == Kind.vae and vae_matches(info.hint, family):
            if info.hint == family:
                return nullable_model(item)
            if fallback == null:
                fallback = item
        index += 1
    return nullable_model(fallback)


function pick_text(library: ref[Library], role: Role, family: model.Family) -> Option[ptr[ModelInfo]]:
    var fallback: ptr[ModelInfo]?= null
    var index: ptr_uint = 0
    while index < library.models.len():
        let item = library.models.get(index) else:
            return nullable_model(fallback)
        let info = unsafe: read(item)
        if info.kind == Kind.text_encoder and info.role == role:
            if fallback == null:
                fallback = item
            if info.hint == family:
                return nullable_model(item)
        index += 1
    return nullable_model(fallback)


function pick_llm(library: ref[Library], family: model.Family) -> Option[ptr[ModelInfo]]:
    var fallback: ptr[ModelInfo]?= null
    var index: ptr_uint = 0
    while index < library.models.len():
        let item = library.models.get(index) else:
            return nullable_model(fallback)
        let info = unsafe: read(item)
        if info.kind == Kind.text_encoder and info.role == Role.llm:
            if fallback == null:
                fallback = item
            let stem = path.stem(info.path.as_str())
            if family == model.Family.qwen_image or family == model.Family.qwen_image_2_1:
                if (
                    contains_ci(info.architecture.as_str(), "qwen3vl")
                    or contains_ci(stem, "qwen3vl")
                    or contains_ci(stem, "qwen3-vl")
                ):
                    return nullable_model(item)
            if family == model.Family.z_image:
                if contains_ci(stem, "qwen3-4b") or contains_ci(stem, "4b"):
                    return nullable_model(item)
        index += 1
    return nullable_model(fallback)


function pick_vision(library: ref[Library]) -> Option[ptr[ModelInfo]]:
    var index: ptr_uint = 0
    while index < library.models.len():
        let item = library.models.get(index) else:
            return nullable_model(null)
        if unsafe: read(item).kind == Kind.vision_projector:
            return nullable_model(item)
        index += 1
    return nullable_model(null)


function assign(
    bundle: ref[Bundle],
    component: model.Component,
    picked: Option[ptr[ModelInfo]],
    label: str,
) -> void:
    match picked:
        Option.some as value:
            bundle.set(component, value.value)
            let hint = unsafe: read(value.value).hint
            if hint == model.Family.unknown:
                bundle.add_note("slot matched by kind; verify the family")
            else:
                if hint != bundle.family:
                    bundle.add_note("slot matched by filename hint; verify the family")
        Option.none:
            var message = string.String.from_str("missing ")
            message.append(label)
            bundle.add_note(message.as_str())
            message.release()


## Suggest engine components for `selected`.  The returned components borrow
## the library's paths; keep the library alive.
public function suggest(library: ref[Library], selected: ptr[ModelInfo]) -> Bundle:
    let info = unsafe: read(selected)
    var family = info.family
    if family == model.Family.unknown:
        family = info.hint
    var bundle = Bundle(
        family = family,
        components = model.Components.create(),
        complete = false,
        notes = vec.Vec[string.String].create(),
    )

    if info.kind == Kind.checkpoint:
        bundle.components.model = Option[str].some(value = info.path.as_str())
        bundle.complete = true
        bundle.add_note("single-file checkpoint")
        return bundle
    if info.kind != Kind.diffusion_model:
        bundle.add_note("selected model is not a checkpoint or diffusion model")
        return bundle

    bundle.components.diffusion_model = Option[str].some(value = info.path.as_str())
    match pick_vae(library, family):
        Option.some as value:
            bundle.set(model.Component.vae, value.value)
            let hint = unsafe: read(value.value).hint
            if hint != model.Family.unknown and hint != family:
                bundle.add_note("VAE matched by filename hint; verify the family")
        Option.none:
            bundle.add_note("missing VAE")
    if family == model.Family.qwen_image_2_1:
        bundle.add_note("Qwen Image 2.1 needs the matching 2.1 VAE")
    if family == model.Family.z_image:
        bundle.add_note("Z-Image uses the FLUX VAE")

    match family:
        model.Family.flux:
            assign(ref_of(bundle), model.Component.clip_l, pick_text(library, Role.clip_l, family), "CLIP-L")
            assign(ref_of(bundle), model.Component.t5xxl, pick_text(library, Role.t5, family), "T5")
        model.Family.qwen_image | model.Family.qwen_image_2_1:
            assign(ref_of(bundle), model.Component.llm, pick_llm(library, family), "Qwen text encoder")
            assign(ref_of(bundle), model.Component.llm_vision, pick_vision(library), "vision projector")
        model.Family.z_image:
            assign(ref_of(bundle), model.Component.llm, pick_llm(library, family), "Qwen text encoder")
        model.Family.sdxl | model.Family.pony_v6 | model.Family.illustrious:
            assign(ref_of(bundle), model.Component.clip_l, pick_text(library, Role.clip_l, family), "CLIP-L")
            assign(ref_of(bundle), model.Component.clip_g, pick_text(library, Role.clip_g, family), "CLIP-G")
        model.Family.sd1:
            assign(ref_of(bundle), model.Component.clip_l, pick_text(library, Role.clip_l, family), "CLIP-L")
        _:
            bundle.add_note("unknown family; choose the component slots manually")

    match nullable_model(library.find_kind(Kind.tae)):
        Option.some as value:
            bundle.set(model.Component.taesd, value.value)
        Option.none:
            pass

    var complete = true
    var components = array[model.Component, 6](
        model.Component.diffusion_model,
        model.Component.vae,
        model.Component.clip_l,
        model.Component.clip_g,
        model.Component.t5xxl,
        model.Component.llm,
    )
    var index: ptr_uint = 0
    while index < 6:
        let component = components[index]
        if is_required_slot(component, family) and not has_component(bundle.components, component):
            complete = false
        index += 1
    bundle.complete = complete
    return bundle


## Map a model-family name to the preset family.  Useful for a browser label.
public function family_name(family: model.Family) -> str:
    return model.family_name(family)
