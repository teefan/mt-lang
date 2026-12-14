## Model families, component paths, and sampling presets for diffusion image
## models.
##
## This module is pure metadata: importing it does not link an inference
## engine.  `std.ml.generative_image` loads a `Components` value and generates
## pixels; the same presets drive a model browser without loading weights.

public enum Family: ubyte
    unknown = 0
    sd1 = 1
    sdxl = 2
    pony_v6 = 3
    illustrious = 4
    flux = 5
    qwen_image = 6
    qwen_image_2_1 = 7
    qwen_image_2_1_turbo = 8
    z_image = 9
    z_image_turbo = 10


public function family_name(family: Family) -> str:
    match family:
        Family.sd1:
            return "sd1"
        Family.sdxl:
            return "sdxl"
        Family.pony_v6:
            return "pony_v6"
        Family.illustrious:
            return "illustrious"
        Family.flux:
            return "flux"
        Family.qwen_image:
            return "qwen_image"
        Family.qwen_image_2_1:
            return "qwen_image_2_1"
        Family.qwen_image_2_1_turbo:
            return "qwen_image_2_1_turbo"
        Family.z_image:
            return "z_image"
        Family.z_image_turbo:
            return "z_image_turbo"
        _:
            return "unknown"

public enum Component: ubyte
    model = 0
    diffusion_model = 1
    vae = 2
    llm = 3
    llm_vision = 4
    clip_l = 5
    clip_g = 6
    t5xxl = 7
    taesd = 8
    control_net = 9

public struct Components:
    model: Option[str]
    diffusion_model: Option[str]
    vae: Option[str]
    llm: Option[str]
    llm_vision: Option[str]
    clip_l: Option[str]
    clip_g: Option[str]
    t5xxl: Option[str]
    taesd: Option[str]
    control_net: Option[str]


extending Components:
    ## Every slot empty: the engine creates a lazy context without weights.
    public static function create() -> Components:
        return Components(
            model = Option[str].none,
            diffusion_model = Option[str].none,
            vae = Option[str].none,
            llm = Option[str].none,
            llm_vision = Option[str].none,
            clip_l = Option[str].none,
            clip_g = Option[str].none,
            t5xxl = Option[str].none,
            taesd = Option[str].none,
            control_net = Option[str].none,
        )

    ## A single-file checkpoint that embeds the diffusion model, VAE, and text
    ## encoders (the usual SD1/SDXL checkpoint layout).
    public static function checkpoint(path: str) -> Components:
        var result = Components.create()
        result.model = Option[str].some(value = path)
        return result

    ## A split diffusion model, VAE, and text encoder (Qwen Image 2.1,
    ## Z-Image, and Flux component layouts).
    public static function split(diffusion_model: str, vae: str, llm: str) -> Components:
        var result = Components.create()
        result.diffusion_model = Option[str].some(value = diffusion_model)
        result.vae = Option[str].some(value = vae)
        result.llm = Option[str].some(value = llm)
        return result

    public static function split_with_vision(
        diffusion_model: str,
        vae: str,
        llm: str,
        llm_vision: str,
    ) -> Components:
        var result = Components.split(diffusion_model, vae, llm)
        result.llm_vision = Option[str].some(value = llm_vision)
        return result

    public editable function set(component: Component, path: str) -> void:
        let value = Option[str].some(value = path)
        match component:
            Component.model:
                this.model = value
            Component.diffusion_model:
                this.diffusion_model = value
            Component.vae:
                this.vae = value
            Component.llm:
                this.llm = value
            Component.llm_vision:
                this.llm_vision = value
            Component.clip_l:
                this.clip_l = value
            Component.clip_g:
                this.clip_g = value
            Component.t5xxl:
                this.t5xxl = value
            Component.taesd:
                this.taesd = value
            Component.control_net:
                this.control_net = value

    public function get(component: Component) -> Option[str]:
        match component:
            Component.model:
                return this.model
            Component.diffusion_model:
                return this.diffusion_model
            Component.vae:
                return this.vae
            Component.llm:
                return this.llm
            Component.llm_vision:
                return this.llm_vision
            Component.clip_l:
                return this.clip_l
            Component.clip_g:
                return this.clip_g
            Component.t5xxl:
                return this.t5xxl
            Component.taesd:
                return this.taesd
            Component.control_net:
                return this.control_net

public const MAX_SIGMAS: int = 16

public struct Lora:
    path: str
    multiplier: float
    is_high_noise: bool

public struct Embedding:
    name: str
    path: str

public struct LoadOptions:
    backend: str
    params_backend: str
    max_vram: str
    max_ram: str
    model_args: str
    n_threads: int
    flash_attn: bool
    diffusion_flash_attn: bool
    vae_conv_direct: bool
    tae_preview_only: bool
    lora_apply_mode: str
    embeddings: span[Embedding]


public function default_load_options() -> LoadOptions:
    return LoadOptions(
        backend = "",
        params_backend = "",
        max_vram = "",
        max_ram = "",
        model_args = "",
        n_threads = 0,
        flash_attn = false,
        diffusion_flash_attn = false,
        vae_conv_direct = false,
        tae_preview_only = false,
        lora_apply_mode = "",
        embeddings = zero[span[Embedding]],
    )

## A custom sigma schedule.  The engine derives the actual step count from
## `count - 1`, so `sample.steps` is informational when a schedule is present.
public struct Sigmas:
    count: ptr_uint
    values: array[float, MAX_SIGMAS]


public function no_sigmas() -> Sigmas:
    return Sigmas(count = 0, values = zero[array[float, MAX_SIGMAS]])


## The fixed eight-step schedule recommended for Qwen Image 2.1 Turbo.
public function qwen_image_2_1_turbo_sigmas() -> Sigmas:
    var result = no_sigmas()
    result.values[0] = 1.0
    result.values[1] = 0.978453
    result.values[2] = 0.95418
    result.values[3] = 0.926626
    result.values[4] = 0.89508
    result.values[5] = 0.845148
    result.values[6] = 0.704534
    result.values[7] = 0.414568
    result.values[8] = 0.0
    result.count = 9
    return result

public struct Sampling:
    prompt: str
    negative_prompt: str
    width: int
    height: int
    steps: int
    cfg_scale: double
    seed: long
    batch_count: int
    clip_skip: int
    sampler: str
    scheduler: str
    vae_tiling: bool
    sigmas: Sigmas
    strength: float
    control_strength: float
    control_type: str
    loras: span[Lora]
    img_cfg: Option[float]
    distilled_guidance: Option[float]


function default_sampling() -> Sampling:
    return Sampling(
        prompt = "",
        negative_prompt = "",
        width = 1024,
        height = 1024,
        steps = 20,
        cfg_scale = 7.0,
        seed = -1,
        batch_count = 1,
        clip_skip = 0,
        sampler = "",
        scheduler = "",
        vae_tiling = false,
        sigmas = no_sigmas(),
        strength = 1.0,
        control_strength = 1.0,
        control_type = "",
        loras = zero[span[Lora]],
        img_cfg = Option[float].none,
        distilled_guidance = Option[float].none,
    )


## Recommended dimensions and sampling settings for `family`.
##
## Turbo families use eight steps and CFG 1.0; Qwen Image 2.1 Turbo also gets
## its fixed sigma schedule.  Dimensions follow the upstream recipes and stay
## divisible by 32 where the family requires it.
public function sampling_for(family: Family) -> Sampling:
    var result = default_sampling()
    match family:
        Family.sd1:
            result.width = 512
            result.height = 512
            result.steps = 20
            result.cfg_scale = 7.0
            result.sampler = "euler_a"
        Family.sdxl:
            result.steps = 25
            result.cfg_scale = 6.0
            result.sampler = "euler_a"
        Family.pony_v6:
            result.steps = 25
            result.cfg_scale = 6.0
            result.clip_skip = 2
            result.sampler = "euler_a"
        Family.illustrious:
            result.width = 832
            result.height = 1216
            result.steps = 25
            result.cfg_scale = 5.0
            result.sampler = "euler_a"
        Family.flux:
            result.steps = 20
            result.cfg_scale = 1.0
            result.sampler = "euler"
        Family.qwen_image:
            result.steps = 20
            result.cfg_scale = 2.5
            result.sampler = "euler"
        Family.qwen_image_2_1:
            result.steps = 20
            result.cfg_scale = 6.0
            result.sampler = "euler"
            result.scheduler = "flux"
        Family.qwen_image_2_1_turbo:
            result.steps = 8
            result.cfg_scale = 1.0
            result.sampler = "euler"
            result.scheduler = "flux"
            result.sigmas = qwen_image_2_1_turbo_sigmas()
        Family.z_image:
            result.width = 512
            result.height = 1024
            result.steps = 20
            result.cfg_scale = 5.0
            result.sampler = "euler"
            result.scheduler = "discrete"
        Family.z_image_turbo:
            result.width = 512
            result.height = 1024
            result.steps = 8
            result.cfg_scale = 1.0
            result.sampler = "euler"
            result.scheduler = "discrete"
        Family.unknown:
            pass
    return result
