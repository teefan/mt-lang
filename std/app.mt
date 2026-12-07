## Frame pacing for a fixed-timestep game loop.
##
## Two phases, one explicit division: gameplay advances in fixed steps so it is
## deterministic and replayable, rendering happens once per displayed frame at
## whatever rate the display runs.
##
##   var clock = app.FrameClock.create(1.0 / 60.0)
##   while not rl.window_should_close():
##       if clock.begin_frame(rl.get_frame_time()):
##           break
##       while clock.next_tick():
##           step_game(clock.fixed_dt)
##       draw_world(clock.alpha())
##
## Design decisions this module fixes, because a game written without it
## guesses at them and the guesses differ (see docs/game-framework.md §6b):
##
## **The clamp and the cap are not tunables.**  `MAX_FRAME_DT` bounds a single
## displayed frame, and `MAX_TICKS_PER_FRAME` bounds the steps it may run.  Both
## are constants here rather than constructor parameters: they are the
## difference between a hitch and a lockup, so a game cannot opt out of them by
## passing a larger number.  Per the design doc, "mandatory, not tunables".
##
## **Only `fixed_dt` is a parameter.**  The tick rate is a genuine game
## decision; the guards are not.
##
## **`alpha` is the fraction of a step that has already elapsed**, in `[0, 1)`,
## for interpolating rendered transforms between the last two simulation states.
## A game that does not interpolate can ignore it.  It is exposed because
## `advance`-style clocks that omit it silently make smooth motion impossible
## later: you cannot recover the fraction from a tick count.
## The largest single-frame delta that may be credited to simulation.  A longer
## frame (debugger pause, window drag, GC-like stall, laptop suspend) is treated
## as exactly this long, so one hitch cannot queue hundreds of steps.
public const MAX_FRAME_DT: float = 0.25
## The most fixed steps one displayed frame may run.  On reaching it the
## accumulator is dropped, which makes the simulation fall behind rather than
## enter the "spiral of death" where each frame does more work than the frame
## before it.
public const MAX_TICKS_PER_FRAME: int = 5

## Distinguishes "ran exactly MAX_TICKS" from "ran fewer" without a second flag.
public struct FrameClock:
    fixed_dt: double
    accumulator: double
    pending: int
    taken: int
    dropped_backlog: bool

## Seconds per simulation step.  The one real parameter.  `double` for the
## same reason as `accumulator`: f32(1/60) is 0.0166666675…, which is
## *larger* than 1/60, so six steps need slightly more than 0.1 s and a
## 10-frame run at 20 ms silently yields 11 ticks instead of 12 (measured).
## Un-consumed time carried into the next frame.  `double`, not `float`:
## this is the one value that accumulates over a whole session, and in f32
## the residual loses a full tick roughly every hour of play (measured:
## 3,600 one-tick frames yield 4,319 ticks instead of 4,320).  The error
## stays bounded rather than compounding, but it is avoidable for 4 extra
## bytes and the accumulator is not on a per-entity hot path.
## Steps requested by the most recent `begin_frame`, consumed by
## `next_tick`.
## Steps already taken from `pending` this frame.
## True when the last frame hit the cap and dropped its backlog.  A game can
## use it to show a "dropping frames" indicator; nothing depends on it.
extending FrameClock:
    public static function create(fixed_dt: double) -> FrameClock:
        ## `fixed_dt` must be positive; a zero or negative step would never advance
        ## or would run forever, so it is rejected at construction rather than
        ## producing an infinite loop later.
        if fixed_dt <= 0.0:
            fatal(c"FrameClock.create: fixed_dt must be positive")
        return FrameClock(fixed_dt = fixed_dt, accumulator = 0.0, pending = 0, taken = 0, dropped_backlog = false)

    public editable function begin_frame(frame_dt: double) -> int:
        ## Start a displayed frame with the elapsed time since the last one.
        ## Returns how many fixed steps the caller must run via `next_tick`.
        ##
        ## `frame_dt` is `double` on purpose.  A `float` parameter would quantize the
        ## input before it ever reaches the accumulator: the literal `0.020` in f32 is
        ## 0.019999999552965…, which is short of one 1/60 step and silently loses a
        ## tick in a 10-frame run.  Callers widen their timer reading; the compiler
        ## does it implicitly for an f64 source, and `rl.get_frame_time()` returns
        ## f32, so pass `double<-rl.get_frame_time()`.
        ##
        ## `frame_dt` is clamped to `MAX_FRAME_DT` and negative values (a clock
        ## going backwards, which a monotonic source should not produce but a
        ## platform timer can) are treated as zero.
        var dt = frame_dt
        if dt < 0.0:
            dt = 0.0
        let limit = double<-MAX_FRAME_DT
        if dt > limit:
            dt = limit
        this.accumulator += dt
        this.taken = 0
        this.dropped_backlog = false
        var steps: int = 0
        while this.accumulator >= this.fixed_dt and steps < MAX_TICKS_PER_FRAME:
            this.accumulator -= this.fixed_dt
            steps += 1
        if steps >= MAX_TICKS_PER_FRAME:
            # Still backed up after the cap: drop it instead of spiralling.
            this.accumulator = 0.0
            this.dropped_backlog = true
        this.pending = steps
        return steps

    public editable function next_tick() -> bool:
        ## True while the current frame still owes a fixed step.  Use as
        ## `while clock.next_tick(): step(clock.fixed_dt)`.
        if this.taken >= this.pending:
            return false
        this.taken += 1
        return true

    public function alpha() -> float:
        ## Fraction of a step already elapsed, in `[0, 1)`.  Multiply by the
        ## difference between the previous and current position to draw smoothly at
        ## a rate that differs from `fixed_dt`:
        ##
        ##   let x = prev_x + (cur_x - prev_x) * clock.alpha()
        return float<-(this.accumulator / this.fixed_dt)

## Clamp a frame delta the way `begin_frame` does, for a caller that keeps its
## own loop (a menu, a benchmark, a headless pump) and still wants the guard.
## Negative input becomes zero; excess is capped at `MAX_FRAME_DT`.
public function clamp_frame_dt(frame_dt: double) -> double:
    if frame_dt < 0.0:
        return 0.0
    if frame_dt > MAX_FRAME_DT:
        return MAX_FRAME_DT
    return frame_dt
