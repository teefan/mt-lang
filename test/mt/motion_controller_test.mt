## `std/motion/controller`: the platformer rules the tile grid cannot express.
## Run via `mtc test test/mt/`.
##
## Three behaviours separate a character controller from a box-against-boxes
## mover, and each gets its own section: a body walks *up* a ramp instead of
## into it, falls *through* a one-way platform from below and lands on it from
## above, and still jumps for a few frames after running off a ledge.  Every
## assertion is a position or a flag, so emptying a rule fails the test rather
## than changing a time constant.
import std.collide as collide
import std.motion.controller as ctrl

const DT: float = 1.0 / 60.0


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


## A flat box solid whose top surface is at `top`, spanning `x0..x1`.
function platform(x0: float, x1: float, top: float) -> ctrl.Solid:
    return ctrl.Solid(
        rect = collide.Rect(cx = (x0 + x1) / 2.0, cy = top + 50.0, half_w = (x1 - x0) / 2.0, half_h = 50.0),
        surface = ctrl.Surface.box,
    )


## A one-way plank whose top surface is at `top`.
function one_way(x0: float, x1: float, top: float) -> ctrl.Solid:
    return ctrl.Solid(
        rect = collide.Rect(cx = (x0 + x1) / 2.0, cy = top + 4.0, half_w = (x1 - x0) / 2.0, half_h = 4.0),
        surface = ctrl.Surface.one_way,
    )


## A ramp cell spanning `x0..x1`, `top..bottom`, rising toward `rising_right`.
function ramp(x0: float, x1: float, top: float, bottom: float, rising_right: bool) -> ctrl.Solid:
    return ctrl.Solid(
        rect = collide.Rect(
            cx = (x0 + x1) / 2.0,
            cy = (top + bottom) / 2.0,
            half_w = (x1 - x0) / 2.0,
            half_h = (bottom - top) / 2.0,
        ),
        surface = if rising_right: ctrl.Surface.ramp_up else: ctrl.Surface.ramp_down,
    )


function step_many(b: ref[ctrl.Body], cfg: ctrl.Config, solids: span[ctrl.Solid], count: int) -> void:
    var i = 0
    while i < count:
        ctrl.update(b, cfg, solids, DT)
        i += 1


# ── gravity and landing ──
@[test]
function test_body_falls_and_lands_on_a_platform() -> void:
    ## The baseline the other rules build on: gravity pulls down, and the feet
    ## stop on the surface rather than through it.
    let cfg = ctrl.default_config()
    let ground: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](platform(0.0, 400.0, 300.0))
    var b = ctrl.create(100.0, 100.0, 10.0, 10.0)
    step_many(ref_of(b), cfg, ground.as_span(), 120)
    expect(b.on_floor, "landed")
    expect(near(b.y + b.half_h, 300.0, 0.5), "feet rest on the surface")
    expect(near(b.vy, 0.0, 0.001), "vertical velocity is cleared on landing")


@[test]
function test_body_rising_hits_a_ceiling() -> void:
    ## A `box` has an underside: jumping into one must stop the head, not pass
    ## through it.  Without this a character jumps out of the level.
    let cfg = ctrl.default_config()
    let room: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](platform(0.0, 400.0, 100.0))
    # The ceiling is the same flat solid: its bottom edge is at y = 200.
    var b = ctrl.create(100.0, 250.0, 10.0, 10.0)
    b.vy = -2000.0
    step_many(ref_of(b), cfg, room.as_span(), 20)
    expect(b.y - b.half_h > 190.0, "the head stopped below the ceiling")


# ── jumping ──
@[test]
function test_jump_lifts_the_body() -> void:
    let cfg = ctrl.default_config()
    let ground: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](platform(0.0, 400.0, 300.0))
    var b = ctrl.create(100.0, 290.0, 10.0, 10.0)
    # Settle first, so the jump starts from a grounded body.
    step_many(ref_of(b), cfg, ground.as_span(), 10)
    expect(b.on_floor, "grounded before the jump")
    let start_y = b.y
    ctrl.request_jump(ref_of(b), cfg)
    step_many(ref_of(b), cfg, ground.as_span(), 12)
    expect(b.y < start_y - 20.0, "the body rose")
    expect(not b.on_floor, "airborne after the jump")


@[test]
function test_coyote_time_allows_a_late_jump() -> void:
    ## Walk off a ledge, wait a few frames, then press jump: the character was
    ## still inside the coyote window, so it must jump.  With the window removed
    ## this is the assertion that fails.
    let cfg = ctrl.default_config()
    # A short ledge ending at x = 200; the body walks off its right edge.
    let ground: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](platform(0.0, 200.0, 300.0))
    var b = ctrl.create(190.0, 290.0, 10.0, 10.0)
    step_many(ref_of(b), cfg, ground.as_span(), 5)
    expect(b.on_floor, "standing on the ledge")
    b.vx = 200.0
    # Walk until the feet are genuinely in the air.  The body rests on the highest
    # point under its footprint, so it holds the ledge until its *left* edge
    # clears it — a centre-only test would walk off a step too early.
    var i = 0
    while i < 20 and b.on_floor:
        ctrl.update(ref_of(b), cfg, ground.as_span(), DT)
        i += 1
    expect(not b.on_floor, "walked off the ledge")
    let fall_y = b.y
    ctrl.request_jump(ref_of(b), cfg)
    var j = 0
    while j < 4:
        ctrl.update(ref_of(b), cfg, ground.as_span(), DT)
        j += 1
    expect(b.y < fall_y, "the late press still jumped")


@[test]
function test_coyote_window_expires() -> void:
    ## The other half of the rule: after the window, a jump press does nothing.
    ## Asserting only the positive case would pass with an infinite window.
    let cfg = ctrl.default_config()
    let ground: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](platform(0.0, 200.0, 300.0))
    var b = ctrl.create(190.0, 290.0, 10.0, 10.0)
    step_many(ref_of(b), cfg, ground.as_span(), 5)
    b.vx = 200.0
    # Long enough to leave the ledge and drain 0.10 s of coyote time.
    step_many(ref_of(b), cfg, ground.as_span(), 30)
    expect(not b.on_floor, "in the air")
    let fall_y = b.y
    ctrl.request_jump(ref_of(b), cfg)
    step_many(ref_of(b), cfg, ground.as_span(), 6)
    expect(b.y > fall_y, "still falling: the window had expired")


@[test]
function test_jump_buffer_fires_on_landing() -> void:
    ## The mirror image: press jump just before touching down and it must fire
    ## on contact rather than being eaten.
    let cfg = ctrl.default_config()
    let ground: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](platform(0.0, 400.0, 300.0))
    var b = ctrl.create(100.0, 240.0, 10.0, 10.0)
    # Fall until a few frames above the surface, then press.
    var i = 0
    while i < 40 and b.y + b.half_h < 280.0:
        ctrl.update(ref_of(b), cfg, ground.as_span(), DT)
        i += 1
    ctrl.request_jump(ref_of(b), cfg)
    let press_y = b.y
    step_many(ref_of(b), cfg, ground.as_span(), 20)
    expect(b.y < press_y, "the buffered press jumped once it landed")


# ── slopes ──
@[test]
function test_walks_up_a_ramp_instead_of_being_blocked() -> void:
    ## The A2 acceptance case: a ramp is walked up, not walked into.  A tile-sized
    ## ramp rises 32 px over 32 px, well beyond `step_up`, so this only passes
    ## because the ramp rule reads the surface at the leading edge rather than
    ## treating the cell as a wall.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 2] = array[ctrl.Solid, 2](
        platform(0.0, 100.0, 300.0),
        ramp(100.0, 140.0, 268.0, 300.0, true),
    )
    var b = ctrl.create(80.0, 290.0, 8.0, 10.0)
    step_many(ref_of(b), cfg, course.as_span(), 5)
    let start_y = b.y
    b.vx = 120.0
    step_many(ref_of(b), cfg, course.as_span(), 30)
    expect(b.x > 104.0, "the body advanced onto the ramp")
    expect(b.y < start_y - 8.0, "the body climbed")
    expect(b.on_ramp or b.on_floor, "still on a surface")


@[test]
function test_a_ramp_end_is_a_wall_from_below() -> void:
    ## The other side of the slope rule: the ramp's high face is a wall when the
    ## body's feet are *below* the ramp top.  Without it a character could walk
    ## into the side of a ramp and be teleported onto it.
    ##
    ## The floor to the right sits at the ramp's low end (y = 300), so the body
    ## approaches with its feet level with the ramp's base, not its top.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 2] = array[ctrl.Solid, 2](
        ramp(100.0, 140.0, 268.0, 300.0, true),
        platform(140.0, 320.0, 300.0),
    )
    var b = ctrl.create(240.0, 290.0, 8.0, 10.0)
    step_many(ref_of(b), cfg, course.as_span(), 5)
    expect(b.on_floor, "standing level with the ramp's base")
    b.vx = -120.0
    # `wall_dir` is the *current frame's* contact, so it is read while walking
    # into the face rather than after the body has settled against it.
    var wall_seen = 0
    var i = 0
    while i < 60:
        ctrl.update(ref_of(b), cfg, course.as_span(), DT)
        if b.wall_dir == -1:
            wall_seen = -1
        i += 1
    expect(b.x > 140.0, "stopped at the ramp's high face")
    expect_eq(wall_seen, -1, "the wall was reported on the left while walking into it")


@[test]
function test_a_ramp_can_be_walked_onto_from_its_top() -> void:
    ## The complement of the wall case: a body whose feet are already at the
    ## ramp's top walks straight on rather than bonking.  Together the two pin
    ## the rule — a test of only one side would pass on a plain wall.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 2] = array[ctrl.Solid, 2](
        ramp(100.0, 140.0, 268.0, 300.0, true),
        platform(140.0, 320.0, 268.0),
    )
    var b = ctrl.create(240.0, 258.0, 8.0, 10.0)
    step_many(ref_of(b), cfg, course.as_span(), 5)
    b.vx = -120.0
    step_many(ref_of(b), cfg, course.as_span(), 60)
    expect(b.x < 140.0, "walked onto the ramp from its top")
    expect_eq(b.wall_dir, 0, "nothing blocked the move")


@[test]
function test_a_box_ledge_is_not_climbable_from_below() -> void:
    ## The bug this pins: the vertical resolve originally let *any* surface be
    ## stepped on to from up to `step_up` below, so a body pressed against a wall
    ## was lifted onto it one step at a time and climbed any cliff.  Only a ramp
    ## may be reached that way; a box's top is a ledge.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 2] = array[ctrl.Solid, 2](
        platform(0.0, 200.0, 300.0),
        # A raised ledge to the right, its top one step_up above the lower floor.
        platform(200.0, 300.0, 280.0),
    )
    var b = ctrl.create(180.0, 290.0, 8.0, 10.0)
    step_many(ref_of(b), cfg, course.as_span(), 5)
    let resting_y = b.y
    b.vx = 100.0
    step_many(ref_of(b), cfg, course.as_span(), 60)
    expect(near(b.y, resting_y, 0.5), "did not climb onto the ledge")
    expect(b.x < 200.0, "stopped at the ledge's face")


@[test]
function test_buffer_window_comes_from_the_config() -> void:
    ## `Config.buffer_seconds` was a dead field: `request_jump` used a module
    ## constant, so a game asking for a longer buffer silently got 0.12 s.  A
    ## config with a one-second window must keep a press alive far past that.
    let cfg = ctrl.default_config()
    expect(near(cfg.buffer_seconds, 0.12, 0.0001), "the default is still 0.12 s")
    var b = ctrl.create(0.0, 0.0, 10.0, 10.0)
    ctrl.request_jump(ref_of(b), cfg)
    expect(near(b.buffer, 0.12, 0.0001), "a default config queues 0.12 s")
    var generous = cfg
    generous.buffer_seconds = 1.0
    var c = ctrl.create(0.0, 0.0, 10.0, 10.0)
    ctrl.request_jump(ref_of(c), generous)
    expect(near(c.buffer, 1.0, 0.0001), "a 1 s config queues 1 s")


# ── one-way platforms ──
@[test]
function test_falls_through_a_one_way_platform_from_below() -> void:
    ## Rising through a one-way plank must not be blocked; that is what makes it
    ## a platform to jump onto rather than a ceiling.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](one_way(0.0, 400.0, 200.0))
    var b = ctrl.create(100.0, 260.0, 10.0, 10.0)
    b.vy = -900.0
    step_many(ref_of(b), cfg, course.as_span(), 15)
    expect(b.y < 200.0, "passed up through the plank")


@[test]
function test_lands_on_a_one_way_platform_from_above() -> void:
    ## And from above it is solid.  The pair of assertions is the whole rule: a
    ## one-way test that only checked one direction would pass on a plain box.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](one_way(0.0, 400.0, 200.0))
    var b = ctrl.create(100.0, 120.0, 10.0, 10.0)
    step_many(ref_of(b), cfg, course.as_span(), 60)
    expect(b.on_floor, "landed on the plank")
    expect(near(b.y + b.half_h, 200.0, 0.5), "feet rest on the plank")


@[test]
function test_a_one_way_platform_never_blocks_sideways() -> void:
    ## Walking horizontally at plank height must not be stopped by it.
    let cfg = ctrl.default_config()
    let course: array[ctrl.Solid, 1] = array[ctrl.Solid, 1](one_way(100.0, 200.0, 200.0))
    var b = ctrl.create(80.0, 190.0, 10.0, 10.0)
    b.vx = 200.0
    # 200 px/s over 40 frames is 133 px, enough to clear the plank's right edge.
    step_many(ref_of(b), cfg, course.as_span(), 40)
    expect(b.x > 200.0, "walked clean through the plank's span")


@[test]
function test_surface_y_at_describes_both_ramp_directions() -> void:
    ## The arithmetic under the slope rules, pinned directly: a rising-right ramp
    ## is low on the left, a rising-left ramp is low on the right, and a flat
    ## surface is flat.
    let up = ramp(0.0, 100.0, 0.0, 100.0, true)
    expect(near(ctrl.surface_y_at(up, 0.0), 100.0, 0.001), "left edge is the low corner")
    expect(near(ctrl.surface_y_at(up, 100.0), 0.0, 0.001), "right edge is the high corner")
    expect(near(ctrl.surface_y_at(up, 50.0), 50.0, 0.001), "halfway up the slope")
    let down = ramp(0.0, 100.0, 0.0, 100.0, false)
    expect(near(ctrl.surface_y_at(down, 0.0), 0.0, 0.001), "left edge is the high corner")
    expect(near(ctrl.surface_y_at(down, 100.0), 100.0, 0.001), "right edge is the low corner")
    let flat = platform(0.0, 100.0, 42.0)
    expect(near(ctrl.surface_y_at(flat, 10.0), 42.0, 0.001), "a flat surface is flat")
    expect(near(ctrl.surface_y_at(flat, 90.0), 42.0, 0.001), "and flat at the other end")
