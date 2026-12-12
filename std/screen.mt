## Screens: a stack of update/draw units with transitions between them.
##
## The pattern is `projects/tetris`', which has had title, paused and game
## screens since before the 2D games existed.  None of the three 2D games adopted
## it — each used a single `over_requested: bool` polled in `main`, so none has a
## title screen, a pause menu, or a restart.  This module is that pattern with
## the transition handling the games would each have written.
##
## **Why there is no `Vec[ScreenState]`.**  `dyn[I]` cannot be stored — not as a
## struct field, not in a `Vec` (docs/game-framework.md §3.5, measured).  So a
## stack is **the caller's local fixed array of `dyn[ScreenState]`**, which the
## caller passes in.  That is a real constraint, and it is also the discipline
## you want: the set of screens is known at compile time and constructed at one
## site.
##
##   struct TitleScreen implements ScreenState: ...
##   struct PlayScreen implements ScreenState: ...
##
##   var title = TitleScreen(...)
##   var play = PlayScreen(...)
##   var stack = screen.Stack.create()
##   let _ = stack.push(0)                 # slot 0 is `title`
##
## The stack stores *slots* into that local set, never the screens themselves,
## and the caller dispatches to the top slot.  That is the only legal shape:
## `dyn[I]` cannot be stored (§3.5), so an `array[dyn[ScreenState], N]` would
## have to be rebuilt every frame, and reading it back through the vtable buys
## nothing an explicit `if slot ==` chain does not.  `projects/showcase` drives
## a real title/play/over stack this way.
##
## A screen that wants to change the stack sets a request; the caller applies it
## after `update` returns, because a screen cannot mutate the stack it is on
## without invalidating its own `this`.
import std.raylib as rl

## What a screen asks the stack to do after this frame.
public enum ScreenRequest: ubyte
    stay = 0
    push = 1
    pop = 2
    replace = 3
    exit = 4

## Stay on this screen.
## Push the screen at `target` above this one.
## Remove this screen, returning to the one below.
## Replace this screen with the one at `target`.
## Quit the application.
## A transition between screens: a full-screen wash that fades in and out.
## `none` is the common case (menus that switch instantly); the timed modes run
## for `duration` seconds total, half out and half in.
public enum TransitionKind: ubyte
    none = 0
    fade_black = 1
    fade_white = 2
    wipe_left = 3
    wipe_down = 4

public const NO_TARGET: int = -1

## One screen.  `update` returns what the stack should do next; `draw` is called
## only for the top screen unless a transition needs the one below it too.
public interface ScreenState:
    editable function update(dt: double) -> ScreenRequest
    function draw() -> void
    function request_target() -> int
    function name() -> str

## Index this screen asked to switch to, or NO_TARGET.  The stack reads it
## after `update` so the request and its target stay separate values.
## The screen's own name, for a debug overlay and for a gate to assert the
## stack contents.
## A running transition.  `elapsed` runs from 0 to `duration`.
public struct Transition:
    kind: TransitionKind
    elapsed: double
    duration: double


extending Transition:
    public static function none() -> Transition:
        return Transition(kind = TransitionKind.none, elapsed = 0.0, duration = 0.0)

    public static function create(kind: TransitionKind, duration: double) -> Transition:
        if kind == TransitionKind.none or duration <= 0.0:
            return Transition.none()
        return Transition(kind = kind, elapsed = 0.0, duration = duration)

    public function is_running() -> bool:
        return this.kind != TransitionKind.none

    public function coverage() -> float:
        ## 0 at the start, 1 at the midpoint (fully covered), 0 at the end.  The
        ## stack draws the wash with this opacity.
        if this.kind == TransitionKind.none or this.duration <= 0.0:
            return 0.0
        let half = this.duration / 2.0
        if this.elapsed >= half:
            let remaining = this.duration - this.elapsed
            return float<-(remaining / half)
        return float<-(this.elapsed / half)

    public editable function step(dt: double) -> void:
        if this.kind == TransitionKind.none:
            return
        this.elapsed += dt
        if this.elapsed >= this.duration:
            this.kind = TransitionKind.none
            this.elapsed = 0.0

## The stack itself.  `screens` is the caller's local array; `depth` is how many
## of its slots are live.  A stack never grows past the array length, so a push
## to a full stack is refused rather than silently dropping a screen.
public struct Stack:
    active: array[int, 8]
    depth: int
    transition: Transition
    request: ScreenRequest
    target: int


## Which slot of the caller's array is on top.  `dormant` screens past it are
## pre-constructed and available for `push`.
extending Stack:
    public static function create() -> Stack:
        let s = Stack(
            active = array[int, 8](0, 0, 0, 0, 0, 0, 0, 0),
            depth = 0,
            transition = Transition.none(),
            request = ScreenRequest.stay,
            target = NO_TARGET,
        )
        return s

    public editable function push(screen_index: int) -> bool:
        ## Start with one screen (index into the caller's array) on the stack.
        if this.depth >= 8:
            return false
        this.active[this.depth] = screen_index
        this.depth += 1
        return true

    public editable function pop() -> bool:
        if this.depth <= 1:
            # Never leave the stack empty: the caller always needs a screen to
            # draw.  Popping the last screen is a no-op.
            return false
        this.depth -= 1
        return true

    public editable function replace(screen_index: int) -> bool:
        if this.depth == 0:
            return false
        this.active[this.depth - 1] = screen_index
        return true

    public function top() -> int:
        if this.depth == 0:
            return NO_TARGET
        return this.active[this.depth - 1]

    public function depth_count() -> int:
        return this.depth

    public editable function begin_transition(kind: TransitionKind, duration: double) -> void:
        ## Begin a transition.  A transition blocks stack changes until it finishes,
        ## so two fades cannot overlap.
        this.transition = Transition.create(kind, duration)

    public editable function apply_request() -> bool:
        ## Apply whatever the last `update` returned.  Call after exiting the
        ## screen's `update`, before drawing.
        if this.transition.is_running():
            return false
        var applied = false
        match this.request:
            ScreenRequest.push:
                if this.target != NO_TARGET:
                    applied = this.push(this.target)
            ScreenRequest.pop:
                applied = this.pop()
            ScreenRequest.replace:
                if this.target != NO_TARGET:
                    applied = this.replace(this.target)
            _:
                pass
        this.request = ScreenRequest.stay
        this.target = NO_TARGET
        return applied

    public editable function step_transition(dt: double) -> void:
        this.transition.step(dt)

    public function draw_transition(width: int, height: int) -> void:
        ## Draw the transition wash.  Call last, after the screen.
        let coverage = this.transition.coverage()
        if coverage <= 0.0:
            return
        var color = rl.Color(r = 0, g = 0, b = 0, a = 255)
        if this.transition.kind == TransitionKind.fade_white:
            color = rl.Color(r = 255, g = 255, b = 255, a = 255)
        color.a = ubyte<-int<-(coverage * 255.0)
        match this.transition.kind:
            TransitionKind.wipe_left:
                let w = int<-(width * coverage)
                rl.draw_rectangle(0, 0, w, height, color)
            TransitionKind.wipe_down:
                let h = int<-(height * coverage)
                rl.draw_rectangle(0, 0, width, h, color)
            _:
                rl.draw_rectangle(0, 0, width, height, color)
