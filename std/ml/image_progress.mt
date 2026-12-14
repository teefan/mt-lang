## Thread-safe progress, preview, and cancellation relay for image generation.
##
## The engine invokes progress callbacks on the executing thread.  A relay
## publishes each event under a mutex; a UI thread polls `snapshot` and takes
## the latest preview image.  `request_cancel` is a pending request that the
## generation callback consumes and forwards to the engine.

import std.box as box
import std.image as image
import std.str as text
import std.sync as sync

public enum Stage: ubyte
    idle = 0
    preparing = 1
    loading = 2
    executing = 3
    sampling = 4
    tiling = 5
    vae_encode = 6
    vae_decode = 7
    audio_decode = 8
    video_upscale = 9
    other = 10


public function stage_from_name(name: str) -> Stage:
    if name.equal("preparing"):
        return Stage.preparing
    if name.equal("loading"):
        return Stage.loading
    if name.equal("executing"):
        return Stage.executing
    if name.equal("sampling"):
        return Stage.sampling
    if name.equal("tiling"):
        return Stage.tiling
    if name.equal("vae_encode"):
        return Stage.vae_encode
    if name.equal("vae_decode"):
        return Stage.vae_decode
    if name.equal("audio_decode"):
        return Stage.audio_decode
    if name.equal("video_upscale"):
        return Stage.video_upscale
    return Stage.other

public enum CancelMode: int
    immediate = 0
    after_current = 1
    reset = 2

public enum PreviewMode: ubyte
    none = 0
    proj = 1
    tae = 2
    vae = 3

public struct PreviewOptions:
    mode: PreviewMode
    interval: int
    denoised: bool
    noisy: bool


public function no_previews() -> PreviewOptions:
    return PreviewOptions(
        mode = PreviewMode.none,
        interval = 0,
        denoised = false,
        noisy = false,
    )

public struct ProgressOptions:
    console: bool
    preview: PreviewOptions


public function default_progress_options() -> ProgressOptions:
    return ProgressOptions(console = false, preview = no_previews())

## One owned event.  A preview is absent when the engine emitted no frame for
## this step; `push` then keeps the previous preview.
public struct ProgressEvent:
    stage: Stage
    completed: long
    total: long
    sample_pass: int
    step_seconds: float
    loading_bytes: ulong
    elapsed_seconds: float
    denoised: Option[image.Image]
    noisy: Option[image.Image]


public function empty_progress_event(stage: Stage) -> ProgressEvent:
    return ProgressEvent(
        stage = stage,
        completed = 0,
        total = 0,
        sample_pass = 0,
        step_seconds = 0.0,
        loading_bytes = 0,
        elapsed_seconds = 0.0,
        denoised = Option[image.Image].none,
        noisy = Option[image.Image].none,
    )


extending ProgressEvent:
    ## Release previews on an event that was not published.
    public editable function release() -> void:
        release_preview(ptr_of(this.denoised))
        release_preview(ptr_of(this.noisy))
        this.denoised = Option[image.Image].none
        this.noisy = Option[image.Image].none

public struct ProgressSnapshot:
    sequence: ulong
    stage: Stage
    completed: long
    total: long
    sample_pass: int
    step_seconds: float
    loading_bytes: ulong
    elapsed_seconds: float
    cancel_requested: bool
    cancel_mode: CancelMode
    denoised: Option[image.Image]
    noisy: Option[image.Image]


extending ProgressSnapshot:
    public editable function release() -> void:
        release_preview(ptr_of(this.denoised))
        release_preview(ptr_of(this.noisy))
        this.denoised = Option[image.Image].none
        this.noisy = Option[image.Image].none

    public function fraction() -> float:
        if this.total <= 0:
            return 0.0
        if this.completed >= this.total:
            return 1.0
        return float<-this.completed / float<-this.total

    ## Sampling step time times the remaining steps.  Loading and decode stages
    ## have no reliable per-unit estimate.
    public function eta_seconds() -> float:
        if this.stage != Stage.sampling:
            return 0.0
        if this.total <= 0 or this.completed >= this.total:
            return 0.0
        return this.step_seconds * float<-(this.total - this.completed)


struct ProgressState:
    mutex: sync.Mutex
    context: ptr[void]?
    sequence: ulong
    stage: Stage
    completed: long
    total: long
    sample_pass: int
    step_seconds: float
    loading_bytes: ulong
    elapsed_seconds: float
    cancel_requested: bool
    cancel_mode: CancelMode
    pending_cancel: Option[CancelMode]
    denoised: Option[image.Image]
    noisy: Option[image.Image]

## Heap-backed relay state.  Create with `create`; the handle passed to the
## engine callback is stable until `release`.
public struct ProgressRelay:
    state: box.Box[ProgressState]


public function create() -> Result[ProgressRelay, sync.Error]:
    match sync.create_mutex():
        Result.failure as failure:
            return Result[ProgressRelay, sync.Error].failure(error = failure.error)
        Result.success as mutex:
            let state = ProgressState(
                mutex = mutex.value,
                context = null,
                sequence = 0,
                stage = Stage.idle,
                completed = 0,
                total = 0,
                sample_pass = 0,
                step_seconds = 0.0,
                loading_bytes = 0,
                elapsed_seconds = 0.0,
                cancel_requested = false,
                cancel_mode = CancelMode.immediate,
                pending_cancel = Option[CancelMode].none,
                denoised = Option[image.Image].none,
                noisy = Option[image.Image].none,
            )
            return Result[ProgressRelay, sync.Error].success(value = ProgressRelay(state = box.alloc(state)))


extending ProgressRelay:
    public function handle() -> ptr[void]:
        return unsafe: ptr[void]<-this.state.as_ptr()

    ## Reset the relay for a new generation and attach an opaque engine context
    ## for the callback.
    public function start(context: ptr[void]?) -> void:
        let state = this.state.as_ptr()
        unsafe:
            read(state).mutex.lock()
            read(state).context = context
            read(state).sequence = 0
            read(state).stage = Stage.idle
            read(state).completed = 0
            read(state).total = 0
            read(state).sample_pass = 0
            read(state).step_seconds = 0.0
            read(state).loading_bytes = 0
            read(state).elapsed_seconds = 0.0
            read(state).cancel_requested = false
            read(state).cancel_mode = CancelMode.immediate
            read(state).pending_cancel = Option[CancelMode].none
            release_preview(ptr_of(read(state).denoised))
            release_preview(ptr_of(read(state).noisy))
            read(state).denoised = Option[image.Image].none
            read(state).noisy = Option[image.Image].none
            read(state).mutex.unlock()

    ## Publish an update; its preview images move into the relay.
    public function push(update: ProgressEvent) -> void:
        publish_event(this.handle(), update)

    ## Take the latest previews.  The caller owns them and must call `release`.
    public function snapshot() -> ProgressSnapshot:
        let state = this.state.as_ptr()
        unsafe:
            read(state).mutex.lock()
            let denoised = move_value(read(state).denoised)
            let noisy = move_value(read(state).noisy)
            read(state).denoised = Option[image.Image].none
            read(state).noisy = Option[image.Image].none
            let result = ProgressSnapshot(
                sequence = read(state).sequence,
                stage = read(state).stage,
                completed = read(state).completed,
                total = read(state).total,
                sample_pass = read(state).sample_pass,
                step_seconds = read(state).step_seconds,
                loading_bytes = read(state).loading_bytes,
                elapsed_seconds = read(state).elapsed_seconds,
                cancel_requested = read(state).cancel_requested,
                cancel_mode = read(state).cancel_mode,
                denoised = move_value(denoised),
                noisy = move_value(noisy),
            )
            read(state).mutex.unlock()
            return result

    ## Mark a cancellation request.  The generation callback consumes it and
    ## calls the engine's cancellation entry point.
    public function request_cancel(mode: CancelMode) -> void:
        let state = this.state.as_ptr()
        unsafe:
            read(state).mutex.lock()
            read(state).cancel_mode = mode
            if mode == CancelMode.reset:
                read(state).cancel_requested = false
                read(state).pending_cancel = Option[CancelMode].none
            else:
                read(state).cancel_requested = true
                read(state).pending_cancel = Option[CancelMode].some(value = mode)
            read(state).mutex.unlock()

    ## Free the relay.  Close the session (or disable progress) first so no
    ## callback can still reach the state.
    public editable function release() -> void:
        let state = this.state.as_ptr()
        unsafe:
            read(state).mutex.lock()
            release_preview(ptr_of(read(state).denoised))
            release_preview(ptr_of(read(state).noisy))
            read(state).denoised = Option[image.Image].none
            read(state).noisy = Option[image.Image].none
            read(state).mutex.unlock()
            read(state).mutex.release()
        this.state.release()


## Publish an event through an opaque relay handle (used by the engine
## callback).
public function publish_event(handle: ptr[void], update: ProgressEvent) -> void:
    let state = unsafe: ptr[ProgressState]<-handle
    unsafe:
        read(state).mutex.lock()
        read(state).sequence += 1
        read(state).stage = update.stage
        read(state).completed = update.completed
        read(state).total = update.total
        read(state).sample_pass = update.sample_pass
        read(state).step_seconds = update.step_seconds
        read(state).loading_bytes = update.loading_bytes
        read(state).elapsed_seconds = update.elapsed_seconds
        match update.denoised:
            Option.some as payload:
                release_preview(ptr_of(read(state).denoised))
                read(state).denoised = Option[image.Image].some(value = move_value(payload.value))
            Option.none:
                pass
        match update.noisy:
            Option.some as payload:
                release_preview(ptr_of(read(state).noisy))
                read(state).noisy = Option[image.Image].some(value = move_value(payload.value))
            Option.none:
                pass
        read(state).mutex.unlock()


## Consume a pending cancellation request.
public function take_cancel_request(handle: ptr[void]) -> Option[CancelMode]:
    let state = unsafe: ptr[ProgressState]<-handle
    unsafe:
        read(state).mutex.lock()
        let request = read(state).pending_cancel
        read(state).pending_cancel = Option[CancelMode].none
        read(state).mutex.unlock()
        return request


## The opaque engine context attached by `start`.
public function cancel_context(handle: ptr[void]) -> Option[ptr[void]]:
    let state = unsafe: ptr[ProgressState]<-handle
    unsafe:
        read(state).mutex.lock()
        let context = read(state).context
        read(state).mutex.unlock()
        let live = context else:
            return Option[ptr[void]].none
        return Option[ptr[void]].some(value = live)


## Detach the engine context without resetting the snapshot.
public function set_context(handle: ptr[void], context: ptr[void]?) -> void:
    let state = unsafe: ptr[ProgressState]<-handle
    unsafe:
        read(state).mutex.lock()
        read(state).context = context
        read(state).mutex.unlock()


function release_preview(slot: ptr[Option[image.Image]]) -> void:
    unsafe:
        match read(slot):
            Option.some as payload:
                var preview = payload.value
                preview.release()
            Option.none:
                pass
