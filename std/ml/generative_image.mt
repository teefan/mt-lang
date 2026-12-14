## Typed generative-image sessions over the stable-diffusion.cpp binding.
##
## `load` accepts either a single-file checkpoint or a split component set
## (`diffusion_model`, `vae`, `llm`, optional vision/CLIP/T5/TAE/ControlNet).
## The engine detects the architecture from the weights, so the same API
## covers SD1/SDXL/Pony/Illustrious, Flux, Qwen Image 2.1 (including Turbo),
## and Z-Image (including Turbo).  `std.ml.image_model` supplies the per-family
## sampling presets.

import std.bytes as bytes
import std.image as image
import std.mem.arena as arena
import std.ml.image_model as model
import std.ml.image_progress as progress
import std.stable_diffusion as sd
import std.str as text
import std.string as string
import std.vec as vec

public type Family = model.Family
public type Component = model.Component
public type Components = model.Components
public type Sampling = model.Sampling
public type Sigmas = model.Sigmas
public type LoadOptions = model.LoadOptions
public type Lora = model.Lora
public type Embedding = model.Embedding
public type Image = image.Image

const STATUS_OK: int = 0

public struct GenerationInputs:
    ref_images: span[image.Image]
    init_image: Option[image.Image]
    mask_image: Option[image.Image]
    control_image: Option[image.Image]


public function no_inputs() -> GenerationInputs:
    return GenerationInputs(
        ref_images = zero[span[image.Image]],
        init_image = Option[image.Image].none,
        mask_image = Option[image.Image].none,
        control_image = Option[image.Image].none,
    )


public function reference_images(images: span[image.Image]) -> GenerationInputs:
    var result = no_inputs()
    result.ref_images = images
    return result


public function img2img(init: image.Image) -> GenerationInputs:
    var result = no_inputs()
    result.init_image = Option[image.Image].some(value = init)
    return result


public function inpaint(init: image.Image, mask: image.Image) -> GenerationInputs:
    var result = img2img(init)
    result.mask_image = Option[image.Image].some(value = mask)
    return result

public struct Error:
    code: int
    message: string.String


extending Error:
    public editable function release() -> void:
        this.message.release()


function error_message(code: int, message: str) -> Error:
    return Error(code = code, message = string.String.from_str(message))


function status_error(status: sd.status_t) -> Error:
    let code = int<-status
    match text.nullable_cstr_as_str(sd.get_last_error()):
        Option.some as view:
            return Error(code = code, message = string.String.from_str(view.value))
        Option.none:
            return Error(code = code, message = string.String.from_str("stable-diffusion failed"))


function take_image_error(raw: image.Error) -> Error:
    let code = raw.code
    var message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = code, message = message)


public function create_progress_relay() -> Result[progress.ProgressRelay, Error]:
    match progress.create():
        Result.failure as failure:
            let code = failure.error.code
            var message = string.String.from_str(failure.error.message.as_str())
            failure.error.release()
            return Result[progress.ProgressRelay, Error].failure(error = Error(code = code, message = message))
        Result.success as created:
            return Result[progress.ProgressRelay, Error].success(value = created.value)


function set_string(opts: ptr[sd.opt_t], key: str, value: str) -> Option[Error]:
    let status = sd.opt_set_string(opts, key, value)
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


function set_int(opts: ptr[sd.opt_t], key: str, value: ptr_int) -> Option[Error]:
    let status = sd.opt_set_int(opts, key, value)
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


function set_float(opts: ptr[sd.opt_t], key: str, value: double) -> Option[Error]:
    let status = sd.opt_set_float(opts, key, value)
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


function set_bool(opts: ptr[sd.opt_t], key: str, value: bool) -> Option[Error]:
    let status = sd.opt_set_bool(opts, key, value)
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


function set_floats(opts: ptr[sd.opt_t], key: str, values: const_ptr[float], count: ptr_uint) -> Option[Error]:
    let status = sd.opt_set_floats(opts, key, values, count)
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


struct PathEntry:
    key: str
    path: Option[str]


function apply_components(opts: ptr[sd.opt_t], components: model.Components) -> Option[Error]:
    var entries = array[PathEntry, 10](
        PathEntry(key = "model_path", path = components.model),
        PathEntry(key = "diffusion_model_path", path = components.diffusion_model),
        PathEntry(key = "vae_path", path = components.vae),
        PathEntry(key = "llm_path", path = components.llm),
        PathEntry(key = "llm_vision_path", path = components.llm_vision),
        PathEntry(key = "clip_l_path", path = components.clip_l),
        PathEntry(key = "clip_g_path", path = components.clip_g),
        PathEntry(key = "t5xxl_path", path = components.t5xxl),
        PathEntry(key = "taesd_path", path = components.taesd),
        PathEntry(key = "control_net_path", path = components.control_net),
    )
    var index: ptr_uint = 0
    while index < 10:
        let entry = entries[index]
        match entry.path:
            Option.some as path:
                let failure = set_string(opts, entry.key, path.value)
                if failure.is_some():
                    return failure
            Option.none:
                pass
        index += 1
    return Option[Error].none


function set_nonempty_string(opts: ptr[sd.opt_t], key: str, value: str) -> Option[Error]:
    if value.len == 0:
        return Option[Error].none
    return set_string(opts, key, value)


function apply_embeddings(opts: ptr[sd.opt_t], embeddings: span[model.Embedding]) -> Option[Error]:
    if embeddings.len == 0:
        return Option[Error].none
    var capacity: ptr_uint = 0
    var index: ptr_uint = 0
    while index < embeddings.len:
        let entry = embeddings[index]
        capacity += entry.name.len + 1 + entry.path.len + 1
        index += 1

    var strings = arena.create(capacity)
    defer: strings.release()
    var entries = vec.Vec[sd.embedding_t].with_capacity(embeddings.len)
    defer: entries.release()

    index = 0
    while index < embeddings.len:
        let entry = embeddings[index]
        entries.push(sd.embedding_t(
            name = strings.to_cstr(entry.name),
            path = strings.to_cstr(entry.path),
        ))
        index += 1

    let status = sd.opt_set_embeddings(
        opts,
        "embeddings",
        unsafe: const_ptr[sd.embedding_t]<-entries.as_span().data,
        entries.len(),
    )
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


function apply_load_options(opts: ptr[sd.opt_t], options: model.LoadOptions) -> Option[Error]:
    var failure = set_nonempty_string(opts, "backend", options.backend)
    if failure.is_some():
        return failure
    failure = set_nonempty_string(opts, "params_backend", options.params_backend)
    if failure.is_some():
        return failure
    failure = set_nonempty_string(opts, "max_vram", options.max_vram)
    if failure.is_some():
        return failure
    failure = set_nonempty_string(opts, "max_ram", options.max_ram)
    if failure.is_some():
        return failure
    failure = set_nonempty_string(opts, "model_args", options.model_args)
    if failure.is_some():
        return failure
    failure = set_nonempty_string(opts, "lora_apply_mode", options.lora_apply_mode)
    if failure.is_some():
        return failure
    if options.n_threads > 0:
        failure = set_int(opts, "n_threads", ptr_int<-options.n_threads)
        if failure.is_some():
            return failure
    if options.flash_attn:
        failure = set_bool(opts, "flash_attn", true)
        if failure.is_some():
            return failure
    if options.diffusion_flash_attn:
        failure = set_bool(opts, "diffusion_flash_attn", true)
        if failure.is_some():
            return failure
    if options.vae_conv_direct:
        failure = set_bool(opts, "vae_conv_direct", true)
        if failure.is_some():
            return failure
    if options.tae_preview_only:
        failure = set_bool(opts, "tae_preview_only", true)
        if failure.is_some():
            return failure
    return apply_embeddings(opts, options.embeddings)


function apply_loras(opts: ptr[sd.opt_t], loras: span[model.Lora]) -> Option[Error]:
    if loras.len == 0:
        return Option[Error].none
    var capacity: ptr_uint = 0
    var index: ptr_uint = 0
    while index < loras.len:
        let entry = loras[index]
        capacity += entry.path.len + 1
        index += 1

    var strings = arena.create(capacity)
    defer: strings.release()
    var entries = vec.Vec[sd.lora_t].with_capacity(loras.len)
    defer: entries.release()

    index = 0
    while index < loras.len:
        let entry = loras[index]
        entries.push(sd.lora_t(
            is_high_noise = entry.is_high_noise,
            multiplier = entry.multiplier,
            path = strings.to_cstr(entry.path),
        ))
        index += 1

    let status = sd.opt_set_loras(
        opts,
        "loras",
        unsafe: const_ptr[sd.lora_t]<-entries.as_span().data,
        entries.len(),
    )
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


public function tensor_from_image(source: image.Image) -> Result[ptr[sd.tensor_t], Error]:
    if not source.is_valid():
        return Result[ptr[sd.tensor_t], Error].failure(error = error_message(1, "invalid image"))
    var shape = array[long, 3](long<-source.channels, long<-source.width, long<-source.height)
    let tensor = sd.tensor_create(
        sd.TENSOR_U8,
        3,
        unsafe: const_ptr[long]<-ptr_of(shape[0]),
        unsafe: const_ptr[void]<-source.pixels.as_span().data,
        source.pixels.len,
    )
    if tensor == zero[ptr[sd.tensor_t]]:
        return Result[ptr[sd.tensor_t], Error].failure(error = error_message(1, "cannot create image tensor"))
    return Result[ptr[sd.tensor_t], Error].success(value = tensor)


function release_tensors(tensors: ref[vec.Vec[ptr[sd.tensor_t]]]) -> void:
    var index: ptr_uint = 0
    while index < tensors.len():
        let tensor = tensors.get(index) else:
            break
        sd.tensor_free(unsafe: read(tensor))
        index += 1
    tensors.clear()


function apply_single_image(opts: ptr[sd.opt_t], key: str, source: Option[image.Image]) -> Option[Error]:
    match source:
        Option.none:
            return Option[Error].none
        Option.some as payload:
            match tensor_from_image(payload.value):
                Result.failure as failure:
                    return Option[Error].some(value = failure.error)
                Result.success as success:
                    let status = sd.opt_set_tensor(opts, key, success.value)
                    sd.tensor_free(success.value)
                    if int<-status != STATUS_OK:
                        return Option[Error].some(value = status_error(status))
                    return Option[Error].none


function apply_ref_images(opts: ptr[sd.opt_t], images: span[image.Image]) -> Option[Error]:
    if images.len == 0:
        return Option[Error].none
    var tensors = vec.Vec[ptr[sd.tensor_t]].with_capacity(images.len)
    defer: tensors.release()

    var index: ptr_uint = 0
    while index < images.len:
        match tensor_from_image(images[index]):
            Result.failure as failure:
                release_tensors(ref_of(tensors))
                return Option[Error].some(value = failure.error)
            Result.success as success:
                tensors.push(success.value)
        index += 1

    let status = sd.opt_set_tensors(
        opts,
        "ref_images",
        unsafe: const_ptr[const_ptr[sd.tensor_t]]<-tensors.as_span().data,
        tensors.len(),
    )
    release_tensors(ref_of(tensors))
    if int<-status != STATUS_OK:
        return Option[Error].some(value = status_error(status))
    return Option[Error].none


function apply_inputs(opts: ptr[sd.opt_t], inputs: GenerationInputs) -> Option[Error]:
    if inputs.mask_image.is_some() and inputs.init_image.is_none():
        return Option[Error].some(value = error_message(1, "mask_image requires init_image"))
    var failure = apply_single_image(opts, "init_image", inputs.init_image)
    if failure.is_some():
        return failure
    failure = apply_single_image(opts, "mask_image", inputs.mask_image)
    if failure.is_some():
        return failure
    failure = apply_single_image(opts, "control_image", inputs.control_image)
    if failure.is_some():
        return failure
    return apply_ref_images(opts, inputs.ref_images)


function apply_sampling(opts: ptr[sd.opt_t], sampling: model.Sampling) -> Option[Error]:
    var failure = set_string(opts, "prompt", sampling.prompt)
    if failure.is_some():
        return failure
    failure = set_string(opts, "negative_prompt", sampling.negative_prompt)
    if failure.is_some():
        return failure
    failure = set_int(opts, "width", ptr_int<-sampling.width)
    if failure.is_some():
        return failure
    failure = set_int(opts, "height", ptr_int<-sampling.height)
    if failure.is_some():
        return failure
    failure = set_int(opts, "sample.steps", ptr_int<-sampling.steps)
    if failure.is_some():
        return failure
    failure = set_float(opts, "sample.guidance.txt_cfg", sampling.cfg_scale)
    if failure.is_some():
        return failure
    failure = set_int(opts, "seed", ptr_int<-sampling.seed)
    if failure.is_some():
        return failure
    failure = set_int(opts, "batch_count", ptr_int<-sampling.batch_count)
    if failure.is_some():
        return failure
    if sampling.clip_skip > 0:
        failure = set_int(opts, "clip_skip", ptr_int<-sampling.clip_skip)
        if failure.is_some():
            return failure
    if sampling.sampler.len > 0:
        failure = set_string(opts, "sample.method", sampling.sampler)
        if failure.is_some():
            return failure
    if sampling.scheduler.len > 0:
        failure = set_string(opts, "sample.scheduler", sampling.scheduler)
        if failure.is_some():
            return failure
    if sampling.sigmas.count > 0:
        if sampling.sigmas.count > model.MAX_SIGMAS:
            return Option[Error].some(value = error_message(1, "sigma schedule exceeds MAX_SIGMAS"))
        let values = unsafe: const_ptr[float]<-ptr_of(sampling.sigmas.values[0])
        failure = set_floats(opts, "sample.sigmas", values, sampling.sigmas.count)
        if failure.is_some():
            return failure
    if sampling.vae_tiling:
        failure = set_bool(opts, "vae_tiling.enabled", true)
        if failure.is_some():
            return failure
    if sampling.strength > 0.0 and sampling.strength < 1.0:
        failure = set_float(opts, "strength", sampling.strength)
        if failure.is_some():
            return failure
    if sampling.control_type.len > 0:
        failure = set_float(opts, "control_strength", sampling.control_strength)
        if failure.is_some():
            return failure
        failure = set_string(opts, "control_type", sampling.control_type)
        if failure.is_some():
            return failure
    match sampling.img_cfg:
        Option.some as value:
            failure = set_float(opts, "sample.guidance.img_cfg", value.value)
            if failure.is_some():
                return failure
        Option.none:
            pass
    match sampling.distilled_guidance:
        Option.some as value:
            failure = set_float(opts, "sample.guidance.distilled_guidance", value.value)
            if failure.is_some():
                return failure
        Option.none:
            pass
    return apply_loras(opts, sampling.loras)

public struct Images:
    items: vec.Vec[Image]


extending Images:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.items.len():
            let image = this.items.get(index) else:
                break
            unsafe:
                read(image).release()
            index += 1
        this.items.release()

    public function len() -> ptr_uint:
        return this.items.len()

    public function get(index: ptr_uint) -> ptr[Image]?:
        return this.items.get(index)

    public function save_png(index: ptr_uint, path: str) -> Result[bool, Error]:
        let item = this.items.get(index) else:
            return Result[bool, Error].failure(error = error_message(1, "image index is out of range"))
        let value = unsafe: read(item)
        match value.save_png(path):
            Result.success as success:
                return Result[bool, Error].success(value = success.value)
            Result.failure as failure:
                return Result[bool, Error].failure(error = take_image_error(failure.error))

## A loaded engine context.  Call `close` exactly once; the handle is not
## reference counted, so do not copy the value.
public struct Session:
    ctx: ptr[sd.ctx_t]?
    progress_handle: ptr[void]?


extending Session:
    public editable function close() -> void:
        detach_progress(this.progress_handle)
        this.progress_handle = null
        let ctx = this.ctx else:
            return
        sd.ctx_free(ctx)
        this.ctx = null

    ## Register a relay before generation.  The engine context must be idle, so
    ## call this before starting the worker that runs `generate_with`; the relay
    ## must outlive the session.
    public editable function enable_progress(
        relay: ref[progress.ProgressRelay],
        options: progress.ProgressOptions,
    ) -> Result[bool, Error]:
        let ctx = this.ctx else:
            return Result[bool, Error].failure(error = error_message(1, "session is closed"))
        detach_progress(this.progress_handle)
        this.progress_handle = null

        let preview = sd.preview_options_t(
            mode = preview_mode_name(options.preview.mode),
            interval = options.preview.interval,
            denoised = options.preview.denoised,
            noisy = options.preview.noisy,
        )
        let raw_options = sd.progress_options_t(console_progress = options.console, preview = preview)
        let handle = relay.handle()
        let status = sd.ctx_set_progress_callback(
            ctx,
            progress_callback,
            handle,
            unsafe: const_ptr[sd.progress_options_t]<-ptr_of(raw_options),
        )
        if int<-status != STATUS_OK:
            return Result[bool, Error].failure(error = status_error(status))

        relay.start(unsafe: ptr[void]<-ctx)
        this.progress_handle = handle
        return Result[bool, Error].success(value = true)

    ## Clear the engine callback.  The relay keeps its last snapshot; its
    ## cancellation context is detached.
    public editable function disable_progress(relay: ref[progress.ProgressRelay]) -> Result[bool, Error]:
        let ctx = this.ctx else:
            detach_progress(this.progress_handle)
            this.progress_handle = null
            clear_relay_context(relay)
            return Result[bool, Error].success(value = true)

        let preview = sd.preview_options_t(mode = c"none", interval = 0, denoised = false, noisy = false)
        let raw_options = sd.progress_options_t(console_progress = true, preview = preview)
        var no_userdata: ptr[void]?= null
        let status = sd.ctx_set_progress_callback(
            ctx,
            ignore_progress_callback,
            unsafe: ptr[void]<-no_userdata,
            unsafe: const_ptr[sd.progress_options_t]<-ptr_of(raw_options),
        )
        if int<-status != STATUS_OK:
            return Result[bool, Error].failure(error = status_error(status))

        detach_progress(this.progress_handle)
        this.progress_handle = null
        clear_relay_context(relay)
        return Result[bool, Error].success(value = true)

    ## Cancel from the thread that owns the session.  A UI thread should use
    ## `ProgressRelay.request_cancel`, which the progress callback forwards.
    public function cancel(mode: progress.CancelMode) -> void:
        let ctx = this.ctx else:
            return
        cancel_with(ctx, mode)

    public function generate(sampling: model.Sampling) -> Result[Images, Error]:
        return this.generate_with(sampling, no_inputs())

    public function generate_with(sampling: model.Sampling, inputs: GenerationInputs) -> Result[Images, Error]:
        let ctx = this.ctx else:
            return Result[Images, Error].failure(error = error_message(1, "session is closed"))

        let created = sd.img_gen_opt_create() else:
            return Result[Images, Error].failure(error = error_message(1, "cannot allocate image options"))
        let opts = unsafe: ptr[sd.opt_t]<-created
        defer: sd.opt_free(opts)

        let sampling_error = apply_sampling(opts, sampling)
        if sampling_error.is_some():
            return Result[Images, Error].failure(error = sampling_error.unwrap())

        let input_error = apply_inputs(opts, inputs)
        if input_error.is_some():
            return Result[Images, Error].failure(error = input_error.unwrap())

        var result: ptr[sd.result_t]?= null
        let status = sd.generate_image(
            ctx,
            unsafe: const_ptr[sd.img_gen_opt_t]<-opts,
            unsafe: ptr[ptr[sd.result_t]]<-ptr_of(result),
        )
        if int<-status != STATUS_OK:
            return Result[Images, Error].failure(error = status_error(status))
        let actual = result else:
            return Result[Images, Error].failure(error = error_message(1, "stable-diffusion returned no result"))
        defer: sd.result_free(actual)

        let count = sd.result_get_image_count(actual)
        if count == 0:
            return Result[Images, Error].failure(error = error_message(1, "stable-diffusion returned no images"))

        var images = Images(items = vec.Vec[Image].with_capacity(count))
        var index: ptr_uint = 0
        while index < count:
            match read_image(actual, index):
                Result.failure as failure:
                    images.release()
                    return Result[Images, Error].failure(error = failure.error)
                Result.success as success:
                    images.items.push(success.value)
            index += 1
        return Result[Images, Error].success(value = images)


function read_image(result: ptr[sd.result_t], index: ptr_uint) -> Result[Image, Error]:
    let tensor = sd.result_get_image(result, index) else:
        return Result[Image, Error].failure(error = error_message(1, "image tensor is missing"))
    return image_from_tensor(tensor)


## Copy a borrowed engine image tensor (U8, `[channels, width, height]`) into an
## owned `std.image.Image`.  The engine may release the tensor after the call.
public function image_from_tensor(tensor: const_ptr[sd.tensor_t]) -> Result[Image, Error]:
    if tensor == zero[const_ptr[sd.tensor_t]]:
        return Result[Image, Error].failure(error = error_message(1, "image tensor is missing"))
    if int<-sd.tensor_type(tensor) != sd.TENSOR_U8:
        return Result[Image, Error].failure(error = error_message(1, "image tensor is not U8"))
    if sd.tensor_rank(tensor) != 3:
        return Result[Image, Error].failure(error = error_message(1, "image tensor rank is not 3"))

    let channels_long = sd.tensor_dim(tensor, 0)
    let width_long = sd.tensor_dim(tensor, 1)
    let height_long = sd.tensor_dim(tensor, 2)
    if channels_long < 1 or channels_long > 4 or width_long <= 0 or height_long <= 0:
        return Result[Image, Error].failure(error = error_message(1, "image tensor has invalid dimensions"))
    if width_long > 16384 or height_long > 16384:
        return Result[Image, Error].failure(error = error_message(1, "image tensor is too large"))

    let channels = int<-channels_long
    let width = int<-width_long
    let height = int<-height_long
    let width_units = ulong<-width
    let height_units = ulong<-height
    let channel_units = ulong<-channels
    let expected = width_units * height_units * channel_units
    let byte_size = sd.tensor_byte_size(tensor)
    if ulong<-byte_size != expected:
        return Result[Image, Error].failure(error = error_message(
            1, "image tensor byte size does not match its dimensions"
        ))

    let source = unsafe: const_span[ubyte](
        data = const_ptr[ubyte]<-sd.tensor_data(tensor),
        len = byte_size,
    )
    return Result[Image, Error].success(value = image.Image(
        width = width,
        height = height,
        channels = channels,
        pixels = bytes.Bytes.copy(source),
    ))


## Create a lazy context from `components`.  Model errors can surface on the
## first generation call, matching the engine's lazy-load behavior.
public function load(components: model.Components) -> Result[Session, Error]:
    return load_with(components, model.default_load_options())


public function load_with(components: model.Components, options: model.LoadOptions) -> Result[Session, Error]:
    let created = sd.ctx_opt_create() else:
        return Result[Session, Error].failure(error = error_message(1, "cannot allocate context options"))
    let opts = unsafe: ptr[sd.opt_t]<-created
    defer: sd.opt_free(opts)

    let component_error = apply_components(opts, components)
    if component_error.is_some():
        return Result[Session, Error].failure(error = component_error.unwrap())

    let option_error = apply_load_options(opts, options)
    if option_error.is_some():
        return Result[Session, Error].failure(error = option_error.unwrap())

    var ctx: ptr[sd.ctx_t]?= null
    let status = sd.ctx_create(
        unsafe: const_ptr[sd.ctx_opt_t]<-opts,
        unsafe: ptr[ptr[sd.ctx_t]]<-ptr_of(ctx),
    )
    if int<-status != STATUS_OK:
        return Result[Session, Error].failure(error = status_error(status))
    let actual = ctx else:
        return Result[Session, Error].failure(error = error_message(1, "stable-diffusion returned no context"))
    return Result[Session, Error].success(value = Session(ctx = actual, progress_handle = null))


function detach_progress(handle: ptr[void]?) -> void:
    let live = handle else:
        return
    var no_context: ptr[void]?= null
    progress.set_context(live, no_context)


function clear_relay_context(relay: ref[progress.ProgressRelay]) -> void:
    var no_context: ptr[void]?= null
    progress.set_context(relay.handle(), no_context)


function preview_mode_name(mode: progress.PreviewMode) -> cstr:
    if mode == progress.PreviewMode.proj:
        return c"proj"
    if mode == progress.PreviewMode.tae:
        return c"tae"
    if mode == progress.PreviewMode.vae:
        return c"vae"
    return c"none"


## The engine emits a frame array for batch previews; the editor preview shows
## the first frame and the result batch supplies the rest.
function first_preview(frames: sd.progress_frames_t) -> Option[Image]:
    if frames.frame_count <= 0:
        return Option[Image].none
    if frames.frames == zero[const_ptr[const_ptr[sd.tensor_t]]]:
        return Option[Image].none
    let tensor = unsafe: read(frames.frames)
    match image_from_tensor(tensor):
        Result.success as success:
            return Option[Image].some(value = success.value)
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[Image].none


## Convert one engine progress event into the typed relay event.  The preview
## tensors are copied; `info` and its `stage_data` stay borrowed.  Exposed so
## the mapping and preview handoff can be tested without model weights.
public function progress_event_from_raw(info: const_ptr[sd.generation_progress_t]) -> progress.ProgressEvent:
    let raw = unsafe: read(info)
    var update = progress.empty_progress_event(progress.Stage.other)
    match text.nullable_cstr_as_str(raw.stage):
        Option.some as name:
            update.stage = progress.stage_from_name(name.value)
        Option.none:
            pass
    update.completed = long<-raw.completed
    update.total = long<-raw.total
    if raw.stage_data != zero[const_ptr[void]]:
        if update.stage == progress.Stage.sampling:
            let sampling = unsafe: read(const_ptr[sd.sampling_progress_t]<-raw.stage_data)
            update.sample_pass = sampling.sample_pass
            update.step_seconds = sampling.step_seconds
            update.denoised = first_preview(sampling.denoised)
            update.noisy = first_preview(sampling.noisy)
        else if update.stage == progress.Stage.loading:
            let loading = unsafe: read(const_ptr[sd.loading_progress_t]<-raw.stage_data)
            update.loading_bytes = loading.bytes_processed
            update.elapsed_seconds = loading.elapsed_seconds
    return update


## Engine callback entry point.  Exposed so the probe can exercise the
## publish/cancel paths without model weights.
public function progress_callback(info: const_ptr[sd.generation_progress_t], userdata: ptr[void]) -> void:
    let update = progress_event_from_raw(info)
    progress.publish_event(userdata, update)

    match progress.take_cancel_request(userdata):
        Option.some as mode:
            match progress.cancel_context(userdata):
                Option.some as context:
                    cancel_with(unsafe: ptr[sd.ctx_t]<-context.value, mode.value)
                Option.none:
                    pass
        Option.none:
            pass


function cancel_with(ctx: ptr[sd.ctx_t], mode: progress.CancelMode) -> void:
    if mode == progress.CancelMode.after_current:
        sd.cancel_generation(ctx, sd.cancel_mode_t.SD_CANCEL_NEW_LATENTS)
    else if mode == progress.CancelMode.reset:
        sd.cancel_generation(ctx, sd.cancel_mode_t.SD_CANCEL_RESET)
    else:
        sd.cancel_generation(ctx, sd.cancel_mode_t.SD_CANCEL_ALL)


function ignore_progress_callback(info: const_ptr[sd.generation_progress_t], userdata: ptr[void]) -> void:
    pass
