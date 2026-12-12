## Physics: a Box2D world plus the body table a game reads its transforms from.
##
## Box2D is bound (`std/box2d.mt`) but a game that wants things to fall, stack or
## swing should not be writing `createBody` and `worldStep` by hand.  It needs
## exactly three pieces: a table of boxes with a stable handle, one `step(dt)`
## per fixed tick, and the resulting pose written back where the renderer reads
## it.  This module is those three pieces and nothing else.
##
## **It is an integration, not a second engine.**  `std/collide` stays the
## kinematic system — characters, bullets, platforms whose motion the game
## computes.  This one is for anything that needs forces: stacking, joints,
## ragdolls.  Never give one body both.  A swept move and a solver disagree
## about who owns the position, and the disagreement shows up as a body that
## sticks to a wall it is standing beside.
##
## **Screen coordinates, y down.**  The world is authored in the space the game
## draws in, so gravity is a *positive* `y` and an angle from `atan2` is already
## clockwise-positive, which is what a raylib `draw_rectangle_pro` rotation
## expects.  A caller never flips a sign at the draw site.
##
##   var world = physics.Physics.create(vec2(x = 0.0, y = 1400.0))
##   defer: world.release()
##   let shelf = world.add_box(200.0, 400.0, 200.0, 8.0, physics.BodyKind.static)
##   let crate = world.add_box(200.0, 100.0, 16.0, 16.0, physics.BodyKind.dynamic)
##   ...
##   world.step(1.0 / 60.0)
##   let pose = world.body_at(crate).pose
##   draw(pose.x, pose.y, pose.angle * physics.RADIANS_TO_DEGREES)
import std.box2d as b2
import std.math as math
import std.vec as vec

## Box2D's recommended fixed-step sub-step count for a 60 Hz world.
public const DEFAULT_SUB_STEP_COUNT: int = 4

## Radians to degrees, for the draw call.  raylib rotates in degrees.
public const RADIANS_TO_DEGREES: float = 57.29577951308232

## How many bodies the table reserves up front.  Reserving matters because a
## handle is an index: a `push` that reallocated would still leave the indices
## valid, but a caller holding a pointer into the table would not be
## (`std/component_table.mt` documents the same trap).
const BODY_RESERVE: ptr_uint = 32

## What the body is.  The three Box2D body types, named for what a game means:
## `static` never moves, `kinematic` moves only when the game moves it, and
## `dynamic` is the one the solver owns.
public enum BodyKind: ubyte
    static = 0
    dynamic = 1
    kinematic = 2

## A body's pose in world space.
##
## `angle` is radians, counter-clockwise in a maths frame and therefore
## clockwise on screen because `y` points down.  Multiply by
## `RADIANS_TO_DEGREES` for a draw call.
public struct BodyPose:
    x: float
    y: float
    angle: float

## One row of the body table.  `pose` is refreshed by `Physics.step`, so a game
## reads the same value the solver produced rather than polling Box2D itself.
public struct Body:
    id: b2.BodyId
    pose: BodyPose
    half_w: float
    half_h: float
    kind: BodyKind

## A body-table slot.  A struct rather than a bare `uint` so it cannot be
## confused with an entity index at a call site.
public struct BodyHandle:
    index: uint

## A Box2D world plus its bodies.
public struct Physics:
    world: b2.WorldId
    bodies: vec.Vec[Body]


## The Box2D body type for a `BodyKind`.  Spelled out as a dispatch rather than
## an integer cast because the binding's enum is a C type with no conversion.
function to_body_type(kind: BodyKind) -> b2.BodyType:
    if kind == BodyKind.dynamic:
        return b2.BodyType.b2_dynamicBody
    if kind == BodyKind.kinematic:
        return b2.BodyType.b2_kinematicBody
    return b2.BodyType.b2_staticBody


extending Physics:
    public static function create(gravity: vec2) -> Physics:
        ## A world under `gravity`, with an empty body table.
        ##
        ## `workerCount` is pinned to 1: a worker pool would spread the solver
        ## across threads, and a hand-built world has no reason to pay for it.
        var definition = b2.default_world_def()
        definition.gravity = b2.Vec2(x = gravity.x, y = gravity.y)
        definition.workerCount = 1
        var table = vec.Vec[Body].create()
        table.reserve(BODY_RESERVE)
        return Physics(world = b2.create_world(definition), bodies = table)

    public editable function add_box(
        x: float,
        y: float,
        half_w: float,
        half_h: float,
        kind: BodyKind,
    ) -> BodyHandle:
        ## Add a box body centred at `(x, y)` and return its handle.
        ##
        ## The shape is the body's only shape: a game that needs a compound body
        ## is asking for something this layer does not model, and should keep its
        ## own `b2` calls rather than half-adopt this table.
        var body_def = b2.default_body_def()
        body_def.type = to_body_type(kind)
        body_def.position = b2.Vec2(x = x, y = y)
        let id = b2.create_body(this.world, body_def)
        var shape_def = b2.default_shape_def()
        # Density comes from `b2DefaultShapeDef`; a static or kinematic body
        # ignores it, so there is nothing to set per kind here.
        shape_def.material.friction = 0.3
        let _ = b2.create_polygon_shape(id, shape_def, b2.make_box(half_w, half_h))
        let handle = BodyHandle(index = uint<-this.bodies.len())
        this.bodies.push(Body(
            id = id,
            pose = BodyPose(x = x, y = y, angle = 0.0),
            half_w = half_w,
            half_h = half_h,
            kind = kind,
        ))
        return handle

    public editable function add_revolute(
        anchor: BodyHandle,
        attached: BodyHandle,
        pivot_x: float,
        pivot_y: float,
    ) -> bool:
        ## Hinge `attached` to `anchor` around a pivot given in **world** space,
        ## and report whether Box2D accepted the joint.
        ##
        ## A world pivot rather than two local frames because that is the only
        ## form a caller can author: the pivot is a point on the map, not a pair
        ## of offsets the game has to derive from each body's pose.
        let a = this.body_at(anchor)
        let b = this.body_at(attached)
        let pivot = b2.Vec2(x = pivot_x, y = pivot_y)
        var joint_def = b2.default_revolute_joint_def()
        joint_def.base.bodyIdA = a.id
        joint_def.base.bodyIdB = b.id
        joint_def.base.localFrameA = b2.Transform(
            p = b2.body_get_local_point(a.id, pivot),
            q = b2.b2Rot_identity,
        )
        joint_def.base.localFrameB = b2.Transform(
            p = b2.body_get_local_point(b.id, pivot),
            q = b2.b2Rot_identity,
        )
        return b2.joint_is_valid(b2.create_revolute_joint(this.world, joint_def))

    public editable function step(time_step: float) -> void:
        ## Advance the world one fixed tick and write every body's pose back.
        ##
        ## This is the whole integration: without the write-back the table would
        ## keep reporting spawn poses and a caller would be simulating into a
        ## value nothing reads.
        if not b2.world_is_valid(this.world):
            return
        b2.world_step(this.world, time_step, DEFAULT_SUB_STEP_COUNT)
        var i: ptr_uint = 0
        while i < this.bodies.len():
            let row = this.bodies.get(i) else:
                break
            unsafe:
                let transform = b2.body_get_transform(read(row).id)
                let angle = float<-math.atan2(double<-transform.q.s, double<-transform.q.c)
                read(row).pose = BodyPose(x = transform.p.x, y = transform.p.y, angle = angle)
            i += 1

    public function body_count() -> ptr_uint:
        return this.bodies.len()

    public function body_at(handle: BodyHandle) -> Body:
        ## A copy of the row named by `handle`.
        ##
        ## A copy, never a pointer: a `push` can grow the backing vector and free
        ## the block an earlier pointer points into.  A handle this table did not
        ## issue is a programming error, so it aborts rather than drawing an
        ## actor at the origin.
        let row = this.bodies.get(ptr_uint<-handle.index) else:
            fatal(c"Physics.body_at: handle out of range")
        return unsafe: read(row)

    public function is_valid() -> bool:
        return b2.world_is_valid(this.world)

    public editable function release() -> void:
        ## Destroy the world and empty the table.  Idempotent: the handle is
        ## nulled, so a second call is a no-op.
        if b2.world_is_valid(this.world):
            b2.destroy_world(this.world)
        this.world = b2.b2_nullWorldId
        this.bodies.release()
