## Frame pacing and the app shell for a fixed-timestep game.
##
## Two phases, one explicit division: gameplay advances in fixed steps so it is
## deterministic and replayable, rendering happens once per displayed frame at
## whatever rate the display runs.
##
## `run` is the whole shell — window, clock, input latch, smoke harness — so a
## game supplies only its state and two callbacks:
##
##   struct Game: ...                       # the game's own world
##   app.run[Game](config, ref_of(game), step_game, draw_game)
##
## `FrameClock` remains available on its own for a game that wants to drive its
## own loop.
##
## Design decisions this module fixes, because a game written without it guesses
## at them and the guesses differ (see docs/game-framework.md §6c):
##
## **The clamp and the cap are not tunables.**  `MAX_FRAME_DT` bounds a single
## displayed frame, and `MAX_TICKS_PER_FRAME` bounds the steps it may run.  Both
## are constants rather than `AppConfig` fields: they are the difference between
## a hitch and a lockup, so a game cannot opt out by passing a larger number.
##
## **`alpha` is the fraction of a step that has already elapsed**, in `[0, 1)`,
## for interpolating rendered transforms.  It is exposed because it cannot be
## reconstructed from a tick count.
##
## **The smoke harness belongs here, not in the game.**  All three shipped games
## parsed `MT_*_SMOKE_FRAMES` inside `main`, branched on it inside the frame-delta
## expression, and chose their own exit code.  That is test scaffolding in a
## gameplay file; `AppConfig.headless_frames` and the return value of `run` move
## it to one place.
import std.env as env
import std.input as inp
import std.libc as libc
import std.raylib as rl

## The largest single-frame delta that may be credited to simulation.  A longer
## frame (debugger pause, window drag, swap stall, laptop suspend) is treated as
## exactly this long, so one hitch cannot queue hundreds of steps.
public const MAX_FRAME_DT: float = 0.25
## The most fixed steps one displayed frame may run.  On reaching it the
## accumulator is dropped, which makes the simulation fall behind rather than
## enter the "spiral of death" where each frame does more work than the last.
public const MAX_TICKS_PER_FRAME: int = 5
## The environment variable `headless_frames` is read from when a config leaves
## it at zero.  A gate sets it; a player never does.
##
## Per-game, not global: each game's gate sets its own name
## (`MT_BOUNCE_SMOKE_FRAMES`, `MT_ARENA_SMOKE_FRAMES`, …), and a shared name
## would make one game's budget drive another's.  The old fixed `MT_SMOKE_FRAMES`
## is why the first `run` could not replace the hand-written loops — it read a
## variable no gate set, so every game kept its own parser.
public const SMOKE_FRAMES_ENV: str = "MT_SMOKE_FRAMES"

## Fixed-step clock.  `fixed_dt` and `accumulator` are `double`: in f32 the
## residual loses a full tick roughly every hour of play, because f32 cannot
## hold `1/60` or `0.020` exactly (measured: 3,600 one-tick frames yield 4,319
## ticks instead of 4,320).
public struct FrameClock:
    fixed_dt: double
    accumulator: double
    pending: int
    taken: int
    dropped_backlog: bool


## Seconds per simulation step.  The one real parameter.
## Un-consumed time carried into the next frame.
## Steps requested by the most recent `begin_frame`, consumed by `next_tick`.
## Steps already taken from `pending` this frame.
## True when the last frame hit the cap and dropped its backlog.  A game may
## show a "dropping frames" indicator; nothing depends on it.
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
        ## `frame_dt` is `double` on purpose.  A `float` parameter quantizes the
        ## input before it reaches the accumulator: the literal `0.020` in f32 is
        ## 0.019999999552965…, short of one 1/60 step, which loses a tick in a
        ## 10-frame run.  `rl.get_frame_time()` returns f32, so pass
        ## `double<-rl.get_frame_time()`.
        ##
        ## Negative input (a clock going backwards, which a monotonic source should
        ## not produce but a platform timer can) is treated as zero.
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
        ## difference between the previous and current position to draw smoothly:
        ##
        ##   let x = prev_x + (cur_x - prev_x) * clock.alpha()
        return float<-(this.accumulator / this.fixed_dt)

## What `run` needs to build the window and drive the loop.
public struct AppConfig:
    width: int
    height: int
    title: str
    fixed_dt: double
    target_fps: int
    headless_frames: int
    seed: uint
    env_var: str


## Seconds per simulation step.
## Display cap.  0 means uncapped, which is how a game exercises `alpha` at
## a rate above the tick rate.
## Non-zero runs exactly this many frames headless and returns without
## opening a visible window loop.  Zero means read `env_var`; when that is
## unset too, run interactively.
## Seed the RNG so a headless run is reproducible.  A value of 0 leaves
## raylib's clock-seeded default.
## Name of the environment variable that supplies the headless frame count.
## `SMOKE_FRAMES_ENV` by default; a game sets its own so a gate's variable
## matches the name it already exports (`MT_BOUNCE_SMOKE_FRAMES`).
extending AppConfig:
    public static function create(width: int, height: int, title: str) -> AppConfig:
        ## A conventional config: 60 Hz tick, display-capped, interactive unless the
        ## gate's environment variable says otherwise.
        return AppConfig(
            width = width,
            height = height,
            title = title,
            fixed_dt = 1.0 / 60.0,
            target_fps = 60,
            headless_frames = 0,
            seed = 0,
            env_var = SMOKE_FRAMES_ENV,
        )

    public function resolve_headless() -> int:
        ## Resolve the smoke mode: an explicit `headless_frames` wins, then the
        ## environment variable, then interactive.
        if this.headless_frames > 0:
            return this.headless_frames
        match env.get(this.env_var):
            Option.some as value:
                return libc.parse_int(value.value)
            Option.none:
                return 0

## The per-frame facts a `draw` callback needs, as one value.
##
## This exists because the first `run` passed only `(state, clock)`: a HUD could
## not anchor (no screen size), music and debug overlays could not advance on the
## real delta (only the fixed step was reachable), and the frame counter was
## private.  Those three omissions are exactly why none of the four shipped games
## called `run` — a shell that cannot supply what a `draw` needs is a shell every
## game replaces with its own loop.
##
## `dt` is the *displayed* frame delta, never the fixed step: animation, fades and
## a debug overlay all want real time, while gameplay must stay on `fixed_dt`.
public struct Frame:
    dt: double
    fixed_dt: double
    alpha: float
    index: int
    width: int
    height: int
    headless_frames: int
    input: ptr[inp.InputSnapshot]

## Seconds since the previous displayed frame.
## The simulation step, forwarded from `AppConfig`.
## Fraction of a step already elapsed, for render interpolation.
## Displayed frames since `run` started, starting at 0.
## Window size, so a HUD can anchor without querying raylib.
## The resolved headless budget: 0 when interactive.  A gate's acceptance
## threshold differs between the short and long tiers, and the game is the only
## code that knows which.  Forwarded here so `finish`/`draw` need no global.
## The latched input for this frame.

## Set by `request_exit` and cleared when `run` starts.  A module-level flag is
## acceptable here because `run` owns the window: there is exactly one app loop
## per process, so there is nothing for it to be re-entrant against.
var exit_requested: bool = false


## Ask `run`'s loop to finish after the current frame.  This is how a menu's
## Quit item works without reaching for `rl.close_window` (which `run`'s own
## `defer` already owns).  Safe to call from `step` or `draw`.
public function request_exit() -> void:
    exit_requested = true


## True when `request_exit` was called since `run` started.
public function exit_was_requested() -> bool:
    return exit_requested


## Run the game until the window closes or the headless frame budget is spent.
##
## `latch` fills the input snapshot once per displayed frame; it is the only
## callback the module does not define, because *which* inputs a game cares about
## is the game's business (an `InputMap`, a mouse-only aimer, a replay feeder).
## `latch_input` below is the conventional keyboard/mouse implementation for a
## game that has no map of its own.  A latch must call `snapshot.begin_frame()`
## before writing held state, or `just_pressed` never fires.
##
## `step` is called once per fixed tick with the latched input, so it never reads
## the OS itself — that is what makes a replay possible.  `draw` is called once
## per displayed frame with a `Frame`, so it can interpolate by `alpha`, anchor to
## `width`/`height`, and advance real-time animation by `dt`.
##
## Returns `finish(state, headless_frames)`: 0 on a normal exit, non-zero when
## the game's own acceptance check failed.  That is why `finish` exists — a
## headless gate reads the process exit code, so the verdict has to be computed
## after the last frame but by the game that knows what "passed" means.  A game
## with nothing to check passes a function returning 0.
public function run[T](
    config: AppConfig,
    state: ref[T],
    latch: fn(snapshot: ref[inp.InputSnapshot], dt: double) -> void,
    step: fn(state: ref[T], input: ref[inp.InputSnapshot], dt: double) -> void,
    draw: fn(state: ref[T], frame: Frame) -> void,
    finish: fn(state: ref[T], headless_frames: int) -> int,
) -> int:
    let headless = config.resolve_headless()
    exit_requested = false
    rl.init_window(config.width, config.height, config.title)
    defer:
        rl.close_window()
    rl.set_exit_key(rl.KeyboardKey.KEY_NULL)
    if config.target_fps > 0 and headless == 0:
        rl.set_target_fps(config.target_fps)
    if headless > 0 and config.seed != 0u:
        rl.set_random_seed(config.seed)
    var clock = FrameClock.create(config.fixed_dt)
    var snapshot = inp.InputSnapshot.create()
    var frames: int = 0
    while not rl.window_should_close():
        # Headless runs advance by exactly one tick so they are deterministic;
        # an interactive run uses the real frame time.
        let frame_dt = if headless > 0: config.fixed_dt else: double<-rl.get_frame_time()
        latch(ref_of(snapshot), frame_dt)
        let _ = clock.begin_frame(frame_dt)
        while clock.next_tick():
            step(state, ref_of(snapshot), config.fixed_dt)
        let frame = Frame(
            dt = frame_dt,
            fixed_dt = config.fixed_dt,
            alpha = clock.alpha(),
            index = frames,
            width = rl.get_screen_width(),
            height = rl.get_screen_height(),
            headless_frames = headless,
            input = ptr_of(snapshot),
        )
        draw(state, frame)
        if exit_requested:
            return finish(state, headless)
        if headless > 0:
            frames += 1
            if frames >= headless:
                return finish(state, headless)
    return finish(state, headless)


## Read the OS input into a snapshot.  This is the only function in the module
## that touches the platform, and `step` never does — which is the §4.1 contract
## ("step sees only latched input").
##
## It rotates the edge state first (`begin_frame`), so `just_pressed` works for a
## caller that reads keys through this snapshot instead of calling raylib.
## Encode one Unicode codepoint into UTF-8 bytes and push them to the snapshot.
##
## `get_char_pressed` returns a codepoint, not a byte, so anything above ASCII
## arrives as a single int that has to be split.  A text field that pushed the low
## byte would show `?` for every accented character — which in a game with a
## Vietnamese locale is most of the text.  Invalid codepoints (surrogates,
## negatives, out of range) are dropped rather than encoded into nonsense.
public function push_utf8(snapshot: ref[inp.InputSnapshot], codepoint: int) -> void:
    if codepoint < 0 or codepoint > 0x10FFFF:
        return
    if codepoint >= 0xD800 and codepoint <= 0xDFFF:
        return
    if codepoint < 0x80:
        snapshot.push_text(ubyte<-codepoint)
        return
    if codepoint < 0x800:
        snapshot.push_text(ubyte<-(0xC0 | codepoint >> 6))
        snapshot.push_text(ubyte<-(0x80 | codepoint & 0x3F))
        return
    if codepoint < 0x10000:
        snapshot.push_text(ubyte<-(0xE0 | codepoint >> 12))
        snapshot.push_text(ubyte<-(0x80 | codepoint >> 6 & 0x3F))
        snapshot.push_text(ubyte<-(0x80 | codepoint & 0x3F))
        return
    snapshot.push_text(ubyte<-(0xF0 | codepoint >> 18))
    snapshot.push_text(ubyte<-(0x80 | codepoint >> 12 & 0x3F))
    snapshot.push_text(ubyte<-(0x80 | codepoint >> 6 & 0x3F))
    snapshot.push_text(ubyte<-(0x80 | codepoint & 0x3F))


public function latch_input(snapshot: ref[inp.InputSnapshot], dt: double) -> void:
    let _ = dt
    # Rotate held -> previous before overwriting, or every key would look
    # "just pressed" on every frame it is held.
    snapshot.begin_frame()
    # A `ref` auto-derefs, so these are ordinary calls: no unsafe needed.
    snapshot.set_key(rl.KeyboardKey.KEY_A, rl.is_key_down(rl.KeyboardKey.KEY_A))
    snapshot.set_key(rl.KeyboardKey.KEY_D, rl.is_key_down(rl.KeyboardKey.KEY_D))
    snapshot.set_key(rl.KeyboardKey.KEY_W, rl.is_key_down(rl.KeyboardKey.KEY_W))
    snapshot.set_key(rl.KeyboardKey.KEY_S, rl.is_key_down(rl.KeyboardKey.KEY_S))
    snapshot.set_key(rl.KeyboardKey.KEY_LEFT, rl.is_key_down(rl.KeyboardKey.KEY_LEFT))
    snapshot.set_key(rl.KeyboardKey.KEY_RIGHT, rl.is_key_down(rl.KeyboardKey.KEY_RIGHT))
    snapshot.set_key(rl.KeyboardKey.KEY_UP, rl.is_key_down(rl.KeyboardKey.KEY_UP))
    snapshot.set_key(rl.KeyboardKey.KEY_DOWN, rl.is_key_down(rl.KeyboardKey.KEY_DOWN))
    snapshot.set_key(rl.KeyboardKey.KEY_SPACE, rl.is_key_down(rl.KeyboardKey.KEY_SPACE))
    snapshot.set_key(rl.KeyboardKey.KEY_ESCAPE, rl.is_key_down(rl.KeyboardKey.KEY_ESCAPE))
    snapshot.set_key(rl.KeyboardKey.KEY_P, rl.is_key_down(rl.KeyboardKey.KEY_P))
    snapshot.set_key(rl.KeyboardKey.KEY_BACKSPACE, rl.is_key_down(rl.KeyboardKey.KEY_BACKSPACE))
    snapshot.set_key(rl.KeyboardKey.KEY_TAB, rl.is_key_down(rl.KeyboardKey.KEY_TAB))
    snapshot.set_key(rl.KeyboardKey.KEY_ENTER, rl.is_key_down(rl.KeyboardKey.KEY_ENTER))
    # `get_char_pressed` drains a queue, so it must run exactly once per frame:
    # calling it twice would halve the typed text.
    var typed = rl.get_char_pressed()
    while typed > 0:
        push_utf8(snapshot, typed)
        typed = rl.get_char_pressed()
    let left = rl.MouseButton.MOUSE_BUTTON_LEFT
    let right = rl.MouseButton.MOUSE_BUTTON_RIGHT
    snapshot.set_mouse_button(left, rl.is_mouse_button_down(left))
    snapshot.set_mouse_button(right, rl.is_mouse_button_down(right))
    let mouse = rl.get_mouse_position()
    snapshot.set_pointer(mouse.x, mouse.y)
    let wheel = rl.get_mouse_wheel_move_v()
    snapshot.set_wheel(wheel.x, wheel.y)
