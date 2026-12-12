## `std/physics2d`: the Box2D integration's arithmetic.
## Run via `mtc test test/mt/`.
##
## The point of the module is that stepping a world and writing the result back
## are one operation: a body table that never refreshes its poses is a body table
## that lies, and it looks exactly like a working one until nothing on screen
## moves.  So these pin motion, rest, the joint constraint, and determinism.
import std.math as math
import std.physics2d as physics


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


function step_many(world: ref[physics.Physics], count: int) -> void:
    var i = 0
    while i < count:
        world.step(1.0 / 60.0)
        i += 1


# ── creation ──
@[test]
function test_world_is_valid_and_counts_its_bodies() -> void:
    var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        world.release()
    expect(world.is_valid(), "a created world is valid")
    expect_eq(int<-world.body_count(), 0, "no bodies yet")
    let _ = world.add_box(0.0, 100.0, 16.0, 16.0, physics.BodyKind.dynamic)
    let _ = world.add_box(0.0, 200.0, 200.0, 8.0, physics.BodyKind.static)
    expect_eq(int<-world.body_count(), 2, "two bodies")
    expect_eq(int<-world.body_at(physics.BodyHandle(index = 1u)).half_w, 200, "row keeps its half-width")


@[test]
function test_release_is_idempotent() -> void:
    var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    let _ = world.add_box(0.0, 0.0, 8.0, 8.0, physics.BodyKind.dynamic)
    world.release()
    expect(not world.is_valid(), "released")
    # A second call must not double-free the world.
    world.release()
    expect(not world.is_valid(), "still released")


# ── motion ──
@[test]
function test_dynamic_box_falls_and_lands() -> void:
    ## The core contract: a body under gravity moves, and the table reports it.
    ## A `step` that skipped the write-back would leave `pose.y` at exactly the
    ## spawn value while the solver happily ran.
    var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        world.release()
    # y points down, so a shelf *below* the crate has the larger y: it spans
    # 360..440 and its top surface is y = 360.
    let _ = world.add_box(0.0, 400.0, 400.0, 40.0, physics.BodyKind.static)
    let crate = world.add_box(0.0, 300.0, 16.0, 16.0, physics.BodyKind.dynamic)
    expect(near(world.body_at(crate).pose.y, 300.0, 0.001), "starts at its spawn pose")
    step_many(ref_of(world), 180)
    let landed = world.body_at(crate).pose.y
    expect(landed > 300.0, "fell under gravity, which is +y on screen")
    # It must rest on the surface, not pass through it: centre one half-height
    # above y = 360.
    expect(near(landed, 344.0, 3.0), "came to rest on the shelf, not through it")


@[test]
function test_static_box_never_moves() -> void:
    var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        world.release()
    let anchor = world.add_box(120.0, 80.0, 32.0, 8.0, physics.BodyKind.static)
    step_many(ref_of(world), 120)
    let pose = world.body_at(anchor).pose
    expect(near(pose.x, 120.0, 0.001), "static x is unchanged")
    expect(near(pose.y, 80.0, 0.001), "static y is unchanged")
    expect(near(pose.angle, 0.0, 0.001), "static angle is unchanged")


@[test]
function test_stack_settles() -> void:
    ## The ADR's "a stack settles": four crates on a floor must come to rest
    ## instead of jittering or sinking.  Measured as a small pose delta between
    ## two late samples.
    var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        world.release()
    let _ = world.add_box(0.0, 40.0, 400.0, 40.0, physics.BodyKind.static)
    var handles: array[physics.BodyHandle, 4] = zero[array[physics.BodyHandle, 4]]
    var i = 0
    while i < 4:
        # Stacked from the ground up: 16 px half-height, so 32 px apart.
        handles[i] = world.add_box(0.0, -16.0 - float<-i * 32.0, 16.0, 16.0, physics.BodyKind.dynamic)
        i += 1
    step_many(ref_of(world), 200)
    let top_before = world.body_at(handles[3]).pose.y
    step_many(ref_of(world), 40)
    let top_after = world.body_at(handles[3]).pose.y
    expect(near(top_after, top_before, 1.0), "the top crate is at rest, not still falling")
    # And the stack is actually a stack: every row above the first is higher.
    var below = world.body_at(handles[0]).pose.y
    var k = 1
    while k < 4:
        let above = world.body_at(handles[k]).pose.y
        expect(above < below, "each crate sits above the one under it")
        below = above
        k += 1


# ── joints ──
@[test]
function test_jointed_pair_stays_connected() -> void:
    ## The ADR's other half: a hinged plank must stay pinned to its pivot while
    ## it swings.  A joint the layer forgot to create looks exactly like a body
    ## that fell freely, so the pivot check is what makes the joint assertion
    ## meaningful rather than incidental.
    var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        world.release()
    let anchor = world.add_box(0.0, 0.0, 4.0, 4.0, physics.BodyKind.static)
    let plank = world.add_box(60.0, 0.0, 60.0, 6.0, physics.BodyKind.dynamic)
    expect(world.add_revolute(anchor, plank, 0.0, 0.0), "the joint is valid")
    step_many(ref_of(world), 120)
    let pose = world.body_at(plank).pose
    # A free plank centred at x=60 would have fallen well below the pivot.  A
    # hinged one swings: its centre moves, its distance to the pivot is fixed.
    let distance = float<-math.sqrt(double<-pose.x * pose.x + double<-pose.y * pose.y)
    expect(near(distance, 60.0, 1.0), "the plank's centre stays 60 px from the pivot")
    expect(math.abs(double<-pose.angle) > 0.01, "the plank rotated about the hinge")


# ── determinism ──
@[test]
function test_step_is_deterministic() -> void:
    ## Two worlds built and stepped identically must agree exactly.  A replay
    ## recorder is Phase D, but it is only reachable if the same inputs produce
    ## the same state.
    var a = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        a.release()
    var b = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
    defer:
        b.release()
    let _ = a.add_box(0.0, 40.0, 400.0, 40.0, physics.BodyKind.static)
    let _ = b.add_box(0.0, 40.0, 400.0, 40.0, physics.BodyKind.static)
    let ca = a.add_box(7.5, 220.0, 12.0, 12.0, physics.BodyKind.dynamic)
    let cb = b.add_box(7.5, 220.0, 12.0, 12.0, physics.BodyKind.dynamic)
    step_many(ref_of(a), 60)
    step_many(ref_of(b), 60)
    let pa = a.body_at(ca).pose
    let pb = b.body_at(cb).pose
    expect_eq(pa.x, pb.x, "same x")
    expect_eq(pa.y, pb.y, "same y")
    expect_eq(pa.angle, pb.angle, "same angle")
