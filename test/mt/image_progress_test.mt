## Progress relay: stage mapping, preview handoff, ETA, and cancellation.

import std.bytes as bytes
import std.image as image
import std.ml.image_progress as progress


function make_image(value: ubyte) -> image.Image:
    var pixels = array[ubyte, 4](value, value, value, value)
    return image.Image(
        width = 2,
        height = 2,
        channels = 1,
        pixels = bytes.Bytes.copy(unsafe: const_span[ubyte](
            data = const_ptr[ubyte]<-ptr_of(pixels[0]),
            len = 4,
        )),
    )


function pixel_at(source: image.Image, index: ptr_uint) -> ubyte:
    return source.pixels.as_span()[index]


@[test]
function test_stage_names() -> void:
    expect(progress.stage_from_name("preparing") == progress.Stage.preparing)
    expect(progress.stage_from_name("loading") == progress.Stage.loading)
    expect(progress.stage_from_name("executing") == progress.Stage.executing)
    expect(progress.stage_from_name("sampling") == progress.Stage.sampling)
    expect(progress.stage_from_name("tiling") == progress.Stage.tiling)
    expect(progress.stage_from_name("vae_encode") == progress.Stage.vae_encode)
    expect(progress.stage_from_name("vae_decode") == progress.Stage.vae_decode)
    expect(progress.stage_from_name("audio_decode") == progress.Stage.audio_decode)
    expect(progress.stage_from_name("video_upscale") == progress.Stage.video_upscale)
    expect(progress.stage_from_name("something_new") == progress.Stage.other)


@[test]
function test_loading_snapshot() -> void:
    var relay = progress.create() else:
        fatal(c"progress test: cannot create relay")

    var no_context: ptr[void]?= null
    relay.start(no_context)

    var loading = progress.empty_progress_event(progress.Stage.loading)
    loading.completed = 3
    loading.total = 10
    loading.loading_bytes = 4096
    loading.elapsed_seconds = 1.5
    relay.push(loading)

    var snapshot = relay.snapshot()
    expect_eq(int<-snapshot.sequence, 1)
    expect(snapshot.stage == progress.Stage.loading)
    expect_eq(int<-snapshot.completed, 3)
    expect_eq(int<-snapshot.total, 10)
    expect_eq(int<-snapshot.loading_bytes, 4096)
    expect(snapshot.elapsed_seconds == 1.5)
    expect(snapshot.fraction() > 0.29 and snapshot.fraction() < 0.31)
    expect(snapshot.eta_seconds() == 0.0)
    expect(snapshot.denoised.is_none())
    expect(snapshot.noisy.is_none())
    snapshot.release()
    relay.release()


@[test]
function test_preview_handoff_and_eta() -> void:
    var relay = progress.create() else:
        fatal(c"progress test: cannot create relay")
    var no_context: ptr[void]?= null
    relay.start(no_context)

    var sampling = progress.empty_progress_event(progress.Stage.sampling)
    sampling.completed = 2
    sampling.total = 8
    sampling.sample_pass = 1
    sampling.step_seconds = 1.25
    sampling.denoised = Option[image.Image].some(value = make_image(7))
    relay.push(sampling)

    var first = relay.snapshot()
    expect(first.stage == progress.Stage.sampling)
    expect(first.eta_seconds() == 7.5)
    expect(first.denoised.is_some())
    match first.denoised:
        Option.some as payload:
            expect_eq(int<-pixel_at(payload.value, 0), 7)
        Option.none:
            expect(false, "denoised preview missing")
    first.release()

    var second = relay.snapshot()
    expect(second.denoised.is_none())
    expect_eq(int<-second.sequence, 1)
    second.release()

    var no_preview = progress.empty_progress_event(progress.Stage.sampling)
    no_preview.completed = 3
    no_preview.total = 8
    relay.push(no_preview)

    var kept = relay.snapshot()
    expect(kept.denoised.is_none())
    expect_eq(int<-kept.sequence, 2)
    kept.release()

    var with_noisy = progress.empty_progress_event(progress.Stage.sampling)
    with_noisy.completed = 4
    with_noisy.total = 8
    with_noisy.noisy = Option[image.Image].some(value = make_image(9))
    relay.push(with_noisy)

    var noisy = relay.snapshot()
    match noisy.noisy:
        Option.some as payload:
            expect_eq(int<-pixel_at(payload.value, 0), 9)
        Option.none:
            expect(false, "noisy preview missing")
    noisy.release()
    relay.release()


@[test]
function test_preview_is_kept_when_a_step_has_none() -> void:
    var relay = progress.create() else:
        fatal(c"progress test: cannot create relay")
    var no_context: ptr[void]?= null
    relay.start(no_context)

    var with_preview = progress.empty_progress_event(progress.Stage.sampling)
    with_preview.completed = 1
    with_preview.total = 4
    with_preview.denoised = Option[image.Image].some(value = make_image(3))
    relay.push(with_preview)

    var without = progress.empty_progress_event(progress.Stage.sampling)
    without.completed = 2
    without.total = 4
    relay.push(without)

    var snapshot = relay.snapshot()
    expect(snapshot.denoised.is_some())
    snapshot.release()
    relay.release()


@[test]
function test_cancel_request_round_trip() -> void:
    var relay = progress.create() else:
        fatal(c"progress test: cannot create relay")
    var no_context: ptr[void]?= null
    relay.start(no_context)

    relay.request_cancel(progress.CancelMode.after_current)

    var snapshot = relay.snapshot()
    expect(snapshot.cancel_requested)
    expect(snapshot.cancel_mode == progress.CancelMode.after_current)
    snapshot.release()

    match progress.take_cancel_request(relay.handle()):
        Option.some as mode:
            expect(mode.value == progress.CancelMode.after_current)
        Option.none:
            expect(false, "cancel request missing")
    expect(progress.take_cancel_request(relay.handle()).is_none())

    relay.request_cancel(progress.CancelMode.reset)
    var cleared = relay.snapshot()
    expect(not cleared.cancel_requested)
    cleared.release()
    relay.release()


@[test]
function test_begin_resets_state_and_context() -> void:
    var relay = progress.create() else:
        fatal(c"progress test: cannot create relay")

    var no_context: ptr[void]?= null
    var marker = 1234
    let context = unsafe: ptr[void]<-ptr_of(marker)
    relay.start(context)

    var update = progress.empty_progress_event(progress.Stage.tiling)
    update.completed = 1
    update.total = 2
    update.denoised = Option[image.Image].some(value = make_image(5))
    relay.push(update)
    relay.request_cancel(progress.CancelMode.immediate)

    match progress.cancel_context(relay.handle()):
        Option.some as attached:
            expect(attached.value == context)
        Option.none:
            expect(false, "context missing")

    relay.start(no_context)
    var snapshot = relay.snapshot()
    expect(snapshot.stage == progress.Stage.idle)
    expect_eq(int<-snapshot.sequence, 0)
    expect(not snapshot.cancel_requested)
    expect(snapshot.denoised.is_none())
    snapshot.release()

    progress.set_context(relay.handle(), no_context)
    expect(progress.cancel_context(relay.handle()).is_none())
    relay.release()
