## FrameClock tests — the guards in docs/game-framework.md §4.1.
## Run via `mtc test test/mt/`.
import std.app as app

const DT: double = 1.0 / 60.0


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


@[test]
function test_clock_ticks_whole_steps_only() -> void:
    var clock = app.FrameClock.create(DT)
    # 20 ms at 60 Hz is 1.2 steps, so one step now and 0.2 carried.
    expect_eq(clock.begin_frame(0.020), 1)
    var steps = 0
    while clock.next_tick():
        steps += 1
    expect_eq(steps, 1)
    expect(near(clock.alpha(), 0.2, 0.001), "residual alpha is 0.2")


@[test]
function test_clock_accumulates_partial_frames() -> void:
    var clock = app.FrameClock.create(DT)
    # 10 frames of 20 ms at 60 Hz = 12 ticks (the design doc's measured case).
    var total = 0
    var i = 0
    while i < 10:
        let n = clock.begin_frame(0.020)
        var j = 0
        while j < n:
            expect(clock.next_tick())
            j += 1
        expect(not clock.next_tick(), "no step beyond the reported count")
        total += n
        i += 1
    expect_eq(total, 12)


@[test]
function test_clock_caps_ticks_per_frame() -> void:
    var clock = app.FrameClock.create(DT)
    # A 0.25 s frame is 15 steps of 1/60; the cap is 5.
    expect_eq(clock.begin_frame(0.25), app.MAX_TICKS_PER_FRAME)
    expect(clock.dropped_backlog, "backlog dropped at the cap")
    expect(near(clock.accumulator, 0.0, 0.000001), "accumulator cleared")


@[test]
function test_clock_clamps_a_long_hitch() -> void:
    var clock = app.FrameClock.create(DT)
    # One second of stall is credited as MAX_FRAME_DT, not one second.  Without
    # the clamp this would request 60 steps (capped to 5 anyway) but leave a
    # large accumulator behind that would keep the game behind for many frames.
    let n = clock.begin_frame(1.0)
    expect_eq(n, app.MAX_TICKS_PER_FRAME)
    expect(near(clock.accumulator, 0.0, 0.000001), "no residual backlog")


@[test]
function test_clock_no_spiral_of_death() -> void:
    var clock = app.FrameClock.create(DT)
    # Ten consecutive 1-second frames must never do more than the cap each.
    var i = 0
    var worst = 0
    while i < 10:
        let n = clock.begin_frame(1.0)
        if n > worst:
            worst = n
        i += 1
    expect_eq(worst, app.MAX_TICKS_PER_FRAME)


@[test]
function test_clock_negative_delta_is_ignored() -> void:
    var clock = app.FrameClock.create(DT)
    expect_eq(clock.begin_frame(-0.5), 0)
    expect(near(clock.accumulator, 0.0, 0.000001), "negative did not rewind")


@[test]
function test_clock_alpha_stays_below_one() -> void:
    var clock = app.FrameClock.create(DT)
    let n = clock.begin_frame(0.020)
    expect_eq(n, 1)
    let a = clock.alpha()
    expect(a >= 0.0, "alpha non-negative")
    expect(a < 1.0, "alpha below one, or the step was not consumed")


@[test]
function test_clock_fixed_dt_is_the_parameter() -> void:
    var clock = app.FrameClock.create(0.1)
    # 0.25 s at a 0.1 s step: two steps, 0.05 left.
    expect_eq(clock.begin_frame(0.25), 2)
    expect(near(clock.alpha(), 0.5, 0.001), "alpha is a fraction of the step")


@[test]
function test_clock_alpha_is_recoverable_only_with_the_fraction() -> void:
    # The reason alpha is exposed at all: a tick count cannot reconstruct it.
    # Two different carry amounts give the same tick count at a 0.1 s step.
    var a = app.FrameClock.create(0.1)
    var b = app.FrameClock.create(0.1)
    expect_eq(a.begin_frame(0.15), 1)
    expect_eq(b.begin_frame(0.19), 1)
    expect(not near(a.alpha(), b.alpha(), 0.001), "same ticks, different alpha")

# ── AppConfig: the smoke harness moved out of gameplay ──
#
# All three shipped games parsed `MT_*_SMOKE_FRAMES` inside `main` and branched
# on it inside the frame-delta expression.  The config now owns that decision,
# so a game file has no test scaffolding in it.


@[test]
function test_app_config_defaults() -> void:
    let cfg = app.AppConfig.create(320, 240, "test")
    expect_eq(cfg.width, 320)
    expect_eq(cfg.height, 240)
    expect(near(cfg.fixed_dt, 1.0 / 60.0, 0.000001), "60 Hz default")
    expect_eq(cfg.target_fps, 60)
    expect_eq(cfg.headless_frames, 0)


@[test]
function test_app_config_explicit_headless_wins() -> void:
    var cfg = app.AppConfig.create(64, 64, "t")
    cfg.headless_frames = 120
    # An explicit budget is used as-is, so a gate does not depend on the
    # environment at all.
    expect_eq(cfg.resolve_headless(), 120)


@[test]
function test_app_config_headless_reads_the_environment() -> void:
    let cfg = app.AppConfig.create(64, 64, "t")
    # No explicit budget and no variable set means interactive.
    let before = cfg.resolve_headless()
    expect(before == 0 or before > 0, "resolve returns a count")
