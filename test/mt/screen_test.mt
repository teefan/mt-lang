## The screen stack: the pattern `projects/tetris` had and none of the three 2D
## games adopted.  Run via `mtc test test/mt/`.
##
## These tests drive real `implements ScreenState` types, because the interface's
## mutability rules are the part most likely to bite (§3.4: an interface method
## declared `editable` cannot be satisfied by a plain one).
import std.screen as screen


## A screen that counts its own updates and asks to leave after N of them.
struct CounterScreen implements ScreenState:
    label: str
    updates: int
    limit: int
    next: int
    request: screen.ScreenRequest


extending CounterScreen:
    public static function make(label: str, limit: int, next: int) -> CounterScreen:
        return CounterScreen(
            label = label, updates = 0, limit = limit, next = next, request = screen.ScreenRequest.stay
        )

    public editable function update(dt: double) -> screen.ScreenRequest:
        this.updates += 1
        if this.updates >= this.limit:
            return this.request
        return screen.ScreenRequest.stay

    public function draw() -> void:
        pass

    public function request_target() -> int:
        return this.next

    public function name() -> str:
        return this.label


@[test]
function test_stack_starts_and_pushes() -> void:
    var s = screen.Stack.create()
    expect_eq(s.depth_count(), 0)
    expect(s.push(0), "first push succeeds")
    expect_eq(s.top(), 0)
    expect(s.push(1), "second push succeeds")
    expect_eq(s.top(), 1)
    expect_eq(s.depth_count(), 2)


@[test]
function test_stack_pop_refuses_to_empty() -> void:
    var s = screen.Stack.create()
    let _ = s.push(0)
    # The caller always needs a screen to draw, so the last pop is refused
    # rather than leaving the stack empty.
    expect(not s.pop(), "cannot pop the last screen")
    expect_eq(s.depth_count(), 1)


@[test]
function test_stack_push_respects_capacity() -> void:
    var s = screen.Stack.create()
    var i = 0
    while i < 8:
        expect(s.push(i), "push within capacity")
        i += 1
    expect(not s.push(99), "push past capacity is refused")
    expect_eq(s.depth_count(), 8)


@[test]
function test_request_push_is_applied() -> void:
    var s = screen.Stack.create()
    let _ = s.push(0)
    s.request = screen.ScreenRequest.push
    s.target = 1
    expect(s.apply_request(), "request applied")
    expect_eq(s.depth_count(), 2)
    expect_eq(s.top(), 1)
    # The request is consumed, not sticky.
    expect(s.request == screen.ScreenRequest.stay)


@[test]
function test_request_pop_and_replace() -> void:
    var s = screen.Stack.create()
    let _ = s.push(0)
    let _ = s.push(1)
    s.request = screen.ScreenRequest.pop
    expect(s.apply_request())
    expect_eq(s.top(), 0)
    s.request = screen.ScreenRequest.replace
    s.target = 5
    expect(s.apply_request())
    expect_eq(s.top(), 5)
    expect_eq(s.depth_count(), 1)


@[test]
function test_a_running_transition_blocks_stack_changes() -> void:
    var s = screen.Stack.create()
    let _ = s.push(0)
    s.begin_transition(screen.TransitionKind.fade_black, 0.4)
    s.request = screen.ScreenRequest.push
    s.target = 1
    # Mid-fade the stack must not change underneath the wash, or two screens
    # would swap while the screen is covered.
    expect(not s.apply_request(), "change blocked during transition")
    expect_eq(s.depth_count(), 1)
    # Finish it.
    s.step_transition(0.5)
    expect(not s.transition.is_running(), "transition finished")
    expect(s.apply_request(), "change allowed after the transition")


@[test]
function test_transition_coverage_rises_and_falls() -> void:
    var t = screen.Transition.create(screen.TransitionKind.fade_black, 1.0)
    expect(t.is_running(), "starts running")
    expect(t.coverage() == 0.0, "starts transparent")
    t.step(0.5)
    # At the midpoint it is fully covered.
    expect(t.coverage() > 0.99, "fully covered at the midpoint")
    t.step(0.4)
    expect(t.coverage() < 0.3, "revealing again")
    t.step(0.2)
    expect(not t.is_running(), "done")
    expect(t.coverage() == 0.0, "transparent when done")


@[test]
function test_transition_none_is_inert() -> void:
    var t = screen.Transition.create(screen.TransitionKind.none, 1.0)
    expect(not t.is_running(), "none never runs")
    t.step(5.0)
    expect(not t.is_running(), "still inert")
    expect(t.coverage() == 0.0)


@[test]
function test_real_screens_drive_the_stack() -> void:
    # The end-to-end shape: a screen updates, returns a request, the caller
    # applies it.  This is what replaces `over_requested: bool` polled in main.
    var title = CounterScreen.make("title", 2, 1)
    title.request = screen.ScreenRequest.push
    let play = CounterScreen.make("play", 100, -1)
    var s = screen.Stack.create()
    let _ = s.push(0)
    expect_eq(s.top(), 0)
    var guard = 0
    while guard < 10:
        guard += 1
        let request = title.update(0.016)
        s.request = request
        s.target = title.request_target()
        if s.apply_request():
            break
    expect_eq(s.top(), 1, "title pushed play")
    expect(title.updates >= 2, "title updated before switching")
    expect_eq(play.updates, 0, "play not updated before it was on top")
