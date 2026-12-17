import std.engine.clock as clock


@[test]
function test_clock_defaults() -> void:
    let c = clock.Clock.create()
    expect(c.fixed_dt_sec == clock.DEFAULT_FIXED_DT_SEC)
    expect(c.fixed_dt_sec > 0.016666 and c.fixed_dt_sec < 0.016667)
    expect(c.dt_sec == 0.0)
    expect(c.accumulator == 0.0)
    expect(c.interp_alpha == 0.0)
    expect_eq(c.frame_count, 0)
    expect_eq(c.tick_count, 0)


@[test]
function test_clock_first_frame_sets_baseline() -> void:
    var c = clock.Clock.create()
    let dt = c.begin_frame(5_000_000_000)
    expect(dt == 0.0)
    expect_eq(c.frame_count, 1)
    expect_eq(c.now_ns, 5_000_000_000)
    expect_eq(c.tick_count, 0)
    expect(not c.step_fixed())


@[test]
function test_clock_accumulates_and_steps() -> void:
    var c = clock.Clock.with_fixed_dt(0.125)
    let _ = c.begin_frame(0)

    let dt1 = c.begin_frame(50_000_000)
    expect(dt1 > 0.0499 and dt1 < 0.0501)
    expect(not c.step_fixed())
    expect(c.interp_alpha > 0.399 and c.interp_alpha < 0.401)

    let dt2 = c.begin_frame(125_000_000)
    expect(dt2 > 0.0749 and dt2 < 0.0751)
    expect(c.accumulator > 0.1249 and c.accumulator < 0.1251)
    expect(c.step_fixed())
    expect(not c.step_fixed())
    expect_eq(c.tick_count, 1)
    expect(c.accumulator < 0.000000001)
    expect(c.interp_alpha < 0.001)
    expect_eq(c.frame_count, 3)


@[test]
function test_clock_fixed_step_drift() -> void:
    var c = clock.Clock.with_fixed_dt(0.125)
    let _ = c.begin_frame(0)
    var frame: ulong = 1
    while frame <= 1000:
        let now = frame * 10_000_000
        let _ = c.begin_frame(now)
        while c.step_fixed():
            pass
        frame += 1

    expect_eq(c.frame_count, 1001)
    expect_eq(c.tick_count, 79)
    expect(c.accumulator >= 0.0 and c.accumulator < c.fixed_dt_sec)
    let simulated = double<-c.tick_count * c.fixed_dt_sec + c.accumulator
    var difference = simulated - 10.0
    if difference < 0.0:
        difference = -difference
    expect(difference < 0.000000001)


@[test]
function test_clock_clamps_large_dt() -> void:
    var c = clock.Clock.with_fixed_dt(0.125)
    let _ = c.begin_frame(0)
    let dt = c.begin_frame(2_000_000_000)
    expect(dt == 0.25)
    expect(c.dt_sec == clock.MAX_FRAME_DT_SEC)

    var ticks: ulong = 0
    while c.step_fixed():
        ticks += 1
    expect_eq(ticks, 2)
    expect_eq(c.tick_count, 2)


@[test]
function test_clock_ignores_non_monotonic_time() -> void:
    var c = clock.Clock.with_fixed_dt(0.125)
    let _ = c.begin_frame(1000)
    let dt = c.begin_frame(500)
    expect(dt == 0.0)
    expect_eq(c.now_ns, 1000)
    expect_eq(c.frame_count, 2)

    let _ = c.begin_frame(125_001_000)
    expect(c.step_fixed())
    expect_eq(c.tick_count, 1)


@[test]
function test_clock_interp_alpha_clamps_to_one() -> void:
    var c = clock.Clock.with_fixed_dt(0.125)
    let _ = c.begin_frame(0)
    let _ = c.begin_frame(125_000_000)
    expect(c.interp_alpha == 1.0)
    expect(c.step_fixed())
    expect(c.interp_alpha == 0.0)


@[test]
function test_clock_set_fixed_dt() -> void:
    var c = clock.Clock.with_fixed_dt(0.125)
    let _ = c.begin_frame(0)
    let _ = c.begin_frame(125_000_000)
    c.set_fixed_dt(0.25)
    expect(c.fixed_dt_sec == 0.25)
    expect(c.interp_alpha > 0.499 and c.interp_alpha < 0.501)
    expect(not c.step_fixed())
    let _ = c.begin_frame(375_000_000)
    expect(c.step_fixed())
    expect_eq(c.tick_count, 1)


@[test]
function test_clock_caps_fixed_steps_per_frame() -> void:
    var c = clock.Clock.with_fixed_dt(0.03125)
    c.set_max_steps(5u)
    let _ = c.begin_frame(0)
    let dt = c.begin_frame(1_000_000_000)
    expect(dt == 0.25)
    expect(c.accumulator > 0.15624 and c.accumulator < 0.15626)
    var ticks: ulong = 0
    while c.step_fixed():
        ticks += 1
    expect_eq(ticks, 5ul)


@[test]
@[expect_fatal]
function test_clock_rejects_zero_max_steps() -> void:
    var c = clock.Clock.create()
    c.set_max_steps(0u)


@[test]
function test_clock_from_tick_hz() -> void:
    let c = clock.Clock.from_tick_hz(120.0)
    expect(c.fixed_dt_sec > 0.008333 and c.fixed_dt_sec < 0.008334)


@[test]
@[expect_fatal]
function test_clock_rejects_zero_fixed_dt() -> void:
    let _ = clock.Clock.with_fixed_dt(0.0)


@[test]
@[expect_fatal]
function test_clock_rejects_zero_tick_hz() -> void:
    let _ = clock.Clock.from_tick_hz(0.0)


@[test]
@[expect_fatal]
function test_clock_rejects_set_fixed_dt_zero() -> void:
    var c = clock.Clock.create()
    c.set_fixed_dt(0.0)
