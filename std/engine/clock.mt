## Fixed-timestep clock and accumulator.
##
## Tracks monotonic nanoseconds, clamps frame dt to 0.25s, accumulates
## `fixed_dt_sec` (default 1/60) for deterministic simulation ticks, and
## exposes `interp_alpha` in [0, 1]. Pure module: no SDL3 dependency.

public const DEFAULT_FIXED_DT_SEC: double = 1.0 / 60.0
public const MAX_FRAME_DT_SEC: double = 0.25
public const DEFAULT_MAX_STEPS_PER_FRAME: ptr_uint = 8

const NANOSECONDS_PER_SECOND: double = 1000000000.0

public struct Clock:
    now_ns: ulong
    dt_sec: double
    fixed_dt_sec: double
    accumulator: double
    interp_alpha: float
    frame_count: ulong
    tick_count: ulong
    max_steps_per_frame: ptr_uint


extending Clock:
    public static function create() -> Clock:
        return Clock.with_fixed_dt(DEFAULT_FIXED_DT_SEC)

    public static function with_fixed_dt(fixed_dt_sec: double) -> Clock:
        if fixed_dt_sec <= 0.0:
            fatal(c"clock.with_fixed_dt requires a positive timestep")
        return Clock(
            now_ns = 0,
            dt_sec = 0.0,
            fixed_dt_sec = fixed_dt_sec,
            accumulator = 0.0,
            interp_alpha = 0.0,
            frame_count = 0,
            tick_count = 0,
            max_steps_per_frame = DEFAULT_MAX_STEPS_PER_FRAME,
        )

    public static function from_tick_hz(tick_hz: double) -> Clock:
        if tick_hz <= 0.0:
            fatal(c"clock.from_tick_hz requires a positive tick rate")
        return Clock.with_fixed_dt(1.0 / tick_hz)

    public editable function begin_frame(now_ns: ulong) -> double:
        var dt: double = 0.0
        if this.frame_count == 0:
            this.now_ns = now_ns
        else if now_ns > this.now_ns:
            let elapsed_ns = now_ns - this.now_ns
            dt = double<-elapsed_ns / NANOSECONDS_PER_SECOND
            this.now_ns = now_ns
            if dt > MAX_FRAME_DT_SEC:
                dt = MAX_FRAME_DT_SEC
        this.dt_sec = dt
        this.frame_count += 1
        this.accumulator += dt
        if (
            this.max_steps_per_frame > 0
            and this.accumulator > this.fixed_dt_sec * double<-this.max_steps_per_frame
        ):
            this.accumulator = this.fixed_dt_sec * double<-this.max_steps_per_frame
        this.refresh_interp_alpha()
        return dt

    public editable function step_fixed() -> bool:
        if this.accumulator < this.fixed_dt_sec:
            return false
        this.accumulator -= this.fixed_dt_sec
        if this.accumulator < 0.0:
            this.accumulator = 0.0
        this.tick_count += 1
        this.refresh_interp_alpha()
        return true

    public editable function set_fixed_dt(fixed_dt_sec: double) -> void:
        if fixed_dt_sec <= 0.0:
            fatal(c"clock.set_fixed_dt requires a positive timestep")
        this.fixed_dt_sec = fixed_dt_sec
        this.refresh_interp_alpha()

    public editable function set_max_steps(steps: ptr_uint) -> void:
        if steps == 0:
            fatal(c"clock.set_max_steps requires a positive step cap")
        this.max_steps_per_frame = steps
        this.refresh_interp_alpha()

    editable function refresh_interp_alpha() -> void:
        var ratio = this.accumulator / this.fixed_dt_sec
        if ratio < 0.0:
            ratio = 0.0
        if ratio > 1.0:
            ratio = 1.0
        this.interp_alpha = float<-ratio
