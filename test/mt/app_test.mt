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

@[test]
function test_clamp_frame_dt_helper() -> void:
    expect(near(app.clamp_frame_dt(-1.0), 0.0, 0.000001), "negative to zero")
    expect(near(app.clamp_frame_dt(0.01), 0.01, 0.000001), "small passes through")
    expect(near(app.clamp_frame_dt(9.0), app.MAX_FRAME_DT, 0.000001), "large capped")

# The precision trap this module exists to avoid, pinned so it cannot regress
# silently.  In f32, six steps of a 1/60 tick need *more* than 0.1 s, so a
# 20 ms frame budget yields one tick fewer over ten frames (11 instead of 12).
# The clock keeps every duration in `double`; this test asserts the observable
# consequence rather than the field types.
@[test]
function test_clock_precision_matches_exact_arithmetic() -> void:
    var clock = app.FrameClock.create(1.0 / 60.0)
    # Ten 20 ms frames: pattern is 1,1,1,1,2 per five frames, i.e. 12 total.
    var per_frame: array[int, 10] = array[int, 10](0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    var i = 0
    while i < 10:
        let n = clock.begin_frame(0.020)
        per_frame[i] = n
        var j = 0
        while j < n:
            expect(clock.next_tick())
            j += 1
        i += 1
    # The sixth frame boundary is where f32 loses a step.
    expect_eq(per_frame[4], 2)
    expect_eq(per_frame[9], 2)
    let at_five = per_frame[0] + per_frame[1] + per_frame[2] + per_frame[3] + per_frame[4]
    expect_eq(at_five, 6)

@[test]
function test_clock_does_not_drift_over_a_long_session() -> void:
    # 3,600 frames of 20 ms = 4,320 ticks exactly.  An f32 accumulator yields
    # 4,319 (measured), which is a whole tick of game time lost per hour.
    var clock = app.FrameClock.create(1.0 / 60.0)
    var ticks = 0
    var i = 0
    while i < 3600:
        let n = clock.begin_frame(0.020)
        var j = 0
        while j < n:
            expect(clock.next_tick())
            j += 1
        ticks += n
        i += 1
    expect_eq(ticks, 4320)
