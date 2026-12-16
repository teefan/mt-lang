import std.engine.context as context


@[test]
function test_engine_config_defaults() -> void:
    let config = context.EngineConfig.create()
    expect(config.title == "MilkTea Engine")
    expect_eq(config.width, context.DEFAULT_WIDTH)
    expect_eq(config.height, context.DEFAULT_HEIGHT)
    expect(config.tick_hz == context.DEFAULT_TICK_HZ)
    expect_eq(config.frame_arena_bytes, context.DEFAULT_FRAME_ARENA_BYTES)
    expect(not config.debug_gpu)
    expect(not config.hot_reload)
    expect(config.resizable)
    expect(config.high_dpi)


@[test]
function test_engine_context_initializes_headless_state() -> void:
    var config = context.EngineConfig.create()
    config.title = "Probe"
    config.width = 640
    config.height = 360
    config.tick_hz = 120.0
    config.frame_arena_bytes = 4096

    var ctx = context.EngineContext.create(config)
    defer: ctx.release()

    expect_eq(ctx.config.width, 640)
    expect_eq(ctx.config.height, 360)
    expect(ctx.config.title == "Probe")
    expect(ctx.clock.fixed_dt_sec > 0.008333 and ctx.clock.fixed_dt_sec < 0.008334)
    expect_eq(ctx.frame_arena.capacity, 4096)
    expect_eq(ctx.frame_arena.offset, 0)
    expect(ctx.dt() == 0.0)
    expect(ctx.fixed_dt() == ctx.clock.fixed_dt_sec)
    expect(not ctx.input.key_down(32))


@[test]
function test_engine_context_resets_frame_arena() -> void:
    var config = context.EngineConfig.create()
    config.frame_arena_bytes = 4096
    var ctx = context.EngineContext.create(config)
    defer: ctx.release()

    let first = ctx.frame_arena.alloc[uint](1) else:
        expect(false, "expected frame arena allocation")
        return
    unsafe:
        read(first) = 42
    expect_eq(ctx.frame_arena.offset, 4)

    ctx.reset_frame_arena()
    expect_eq(ctx.frame_arena.offset, 0)

    let second = ctx.frame_arena.alloc[uint](1) else:
        expect(false, "expected reused frame arena allocation")
        return
    expect(first == second)


@[test]
function test_engine_context_headless_frame_loop() -> void:
    var config = context.EngineConfig.create()
    config.frame_arena_bytes = 2048
    var ctx = context.EngineContext.create(config)
    defer: ctx.release()

    expect(not ctx.window.is_open())
    expect(not ctx.gpu.is_open())
    expect(not ctx.has_swapchain())
    expect(ctx.audio.is_ready())
    expect(not ctx.audio.has_device())
    expect(not ctx.audio.is_attempted())
    expect(ctx.is_running())
    expect(ctx.begin_frame(0))
    expect_eq(ctx.clock.frame_count, 1)

    ctx.input.set_key(10, true)
    expect(ctx.input.key_pressed(10))
    let allocation = ctx.frame_arena.alloc[uint](1) else:
        expect(false, "expected frame arena allocation")
        return
    unsafe:
        read(allocation) = 7
    expect(ctx.frame_arena.offset > 0)
    ctx.end_frame()
    expect_eq(ctx.frame_arena.offset, 0)

    expect(ctx.begin_frame(16_666_667))
    expect(ctx.input.key_down(10))
    expect(not ctx.input.key_pressed(10))
    expect(ctx.step_fixed())
    expect_eq(ctx.clock.tick_count, 1)
    expect(ctx.poll_event().is_none())

    ctx.request_quit()
    expect(not ctx.is_running())
    expect(not ctx.begin_frame(33_333_334))


@[test]
@[expect_fatal]
function test_engine_context_rejects_zero_width() -> void:
    var config = context.EngineConfig.create()
    config.width = 0
    let _ = context.EngineContext.create(config)


@[test]
@[expect_fatal]
function test_engine_context_rejects_zero_tick_hz() -> void:
    var config = context.EngineConfig.create()
    config.tick_hz = 0.0
    let _ = context.EngineContext.create(config)
