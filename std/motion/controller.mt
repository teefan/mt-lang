## Character movement for a platformer: gravity, jumping, slopes, one-way
## platforms.
##
## `std/collide` answers "where does a box stop against other boxes".  A
## platformer asks a bigger question.  A character must walk *up* a ramp instead
## of being blocked by it, fall *through* a one-way platform from below and land
## on it from above, and still accept a jump for a few frames after walking off
## a ledge.  None of those three rules can be said as "a box against boxes", so
## this module is the composition `std/collide` cannot express: it keeps the
## shape vocabulary and adds the character rules on top.
##
## **y still points down.**  Gravity is positive, a jump is a negative `vy`, and
## a caller draws at `(body.x, body.y)` with no conversion.  An angle-free layer
## is the point: nothing here knows about raylib (ADR-011).
##
## **Solids are data, not a callback.**  A caller hands `update` a
## `span[Solid]` built once from its level.  That keeps `std/motion` free of the
## tilemap and of any GPU call, and the same controller then drives a tile
## level, a hand-authored platform list, or a moving platform's current pose.
##
## **Coyote time and jump buffering are one rule each, not a timer soup.**  A
## player who runs off a ledge and presses jump two frames later meant to jump;
## a player who presses jump two frames before landing meant to jump too.  Both
## are grace windows around the *same* event, so they are the same pair of
## countdowns, decremented in one place and consumed in one place.
##
##   var body = controller.create(64.0, 64.0, 11.0, 11.0)
##   ...
##   body.vx = axis * speed
##   if jump_pressed:
##       controller.request_jump(ref_of(body), config)
##   controller.update(ref_of(body), config, solids.as_span(), step)
##   place(body.x, body.y)
##   if body.on_floor:
##       play_idle()
##   else:
##       play_air()
import std.collide as collide

## How far the feet may rise in one `update` while walking up a slope.  A rise
## larger than this is a wall, which is what stops a character from climbing the
## vertical end of a ramp.
public const DEFAULT_STEP_UP: float = 10.0

## Slack for the surface-crossing tests, so a body resting exactly on a surface
## still counts as touching it rather than falling a hair each frame.
const SURFACE_EPSILON: float = 0.0001

## What kind of thing a solid is.
##
## `box` blocks from every side.  The three others block only from above, which
## is the difference that makes a platformer feel right: a `one_way` plank can
## be jumped through and landed on, and a ramp is walked up rather than into.
public enum Surface: ubyte
    box = 0
    ramp_up = 1
    ramp_down = 2
    one_way = 3

## One solid in the level.  `rect` is a centre plus half-extents, the same form
## `std/collide` uses, so a tile converts to one without a coordinate change.
public struct Solid:
    rect: collide.Rect
    surface: Surface

## Tuning.  The defaults are chosen for a 60 Hz fixed step and pixel units: a
## jump clears about three tiles and the character is on the ground within a
## frame of landing.
public struct Config:
    gravity: float
    max_fall_speed: float
    jump_speed: float
    coyote_seconds: float
    buffer_seconds: float
    step_up: float

## A character body.  `vx` is the caller's business (input, a dash, a conveyor);
## `vy` belongs to the controller, which owns gravity and the jump.
public struct Body:
    x: float
    y: float
    half_w: float
    half_h: float
    vx: float
    vy: float
    on_floor: bool
    on_ramp: bool
    coyote: float
    buffer: float
    ## -1 when a wall is on the left, +1 on the right, 0 when the move was free.
    wall_dir: int


## The tuning a game starts from.
public function default_config() -> Config:
    return Config(
        gravity = 1800.0,
        max_fall_speed = 900.0,
        jump_speed = 620.0,
        coyote_seconds = 0.10,
        buffer_seconds = 0.12,
        step_up = DEFAULT_STEP_UP,
    )


## A body standing at `(x, y)` with no velocity.
public function create(x: float, y: float, half_w: float, half_h: float) -> Body:
    return Body(
        x = x,
        y = y,
        half_w = half_w,
        half_h = half_h,
        vx = 0.0,
        vy = 0.0,
        on_floor = false,
        on_ramp = false,
        coyote = 0.0,
        buffer = 0.0,
        wall_dir = 0,
    )


## Ask for a jump, using `config`'s buffer window.
##
## Buffered rather than immediate, so a press a frame or two before landing still
## jumps when the feet touch down.  The window is the caller's
## `Config.buffer_seconds`, not a module constant: a game that wants a more
## forgiving buffer must be able to say so, and a constant here silently ignored
## the field it was supposed to mirror.
public function request_jump(body: ref[Body], config: Config) -> void:
    body.buffer = config.buffer_seconds


## The top surface of `solid` at horizontal position `x`.
##
## A `box` or a `one_way` is flat, so this is its top edge.  A ramp is a
## straight line between its low corner and its high corner, which is what makes
## a tile-sized ramp behave like a continuous slope rather than a staircase.
public function surface_y_at(solid: Solid, x: float) -> float:
    let rect = solid.rect
    if solid.surface == Surface.ramp_up:
        # Rises to the right: the left edge is the low corner.
        let t = (x - rect.left()) / (rect.half_w * 2.0)
        return rect.bottom() - t * (rect.half_h * 2.0)
    if solid.surface == Surface.ramp_down:
        # Rises to the left: the right edge is the low corner.
        let t = (x - rect.left()) / (rect.half_w * 2.0)
        return rect.top() + t * (rect.half_h * 2.0)
    return rect.top()


## True when `x` lies inside the solid's horizontal span.
public function spans_x(solid: Solid, x: float) -> bool:
    return x >= solid.rect.left() and x <= solid.rect.right()


## The highest point of `solid`'s surface under a body of half-width `half_w`
## centred at `x`, or `none` when the body does not overlap the solid at all.
##
## **A body rests on the highest point it covers, not on the height under its
## centre.**  A foot-wide box straddling the last cell of a ramp touches the
## slope along an interval, and the contact is the top of that interval.  Using
## the centre instead makes the body climb at half rate and then jam against the
## ledge the ramp is supposed to lead onto — a real bug this module had until a
## probe reproduced it.
##
## `one_way` is excluded: it only ever acts from above, and its own resolve is
## the feet-crossing test, not a surface to rest on.
public function footprint_surface(solid: Solid, x: float, half_w: float) -> Option[float]:
    if solid.surface == Surface.one_way:
        return Option[float].none
    let left = x - half_w
    let right = x + half_w
    if right <= solid.rect.left() or left >= solid.rect.right():
        return Option[float].none
    var lo = left
    if lo < solid.rect.left():
        lo = solid.rect.left()
    var hi = right
    if hi > solid.rect.right():
        hi = solid.rect.right()
    let a = surface_y_at(solid, lo)
    let b = surface_y_at(solid, hi)
    return Option[float].some(value = if a < b: a else: b)


## Advance one fixed step.
##
## The order is the order a platformer needs: timers, then the jump, then
## gravity, then horizontal movement, then the vertical resolve.  Horizontal
## first matters — a body that has just walked up a ramp must land on the
## surface it is now over, not on the one it started above.
public function update(body: ref[Body], config: Config, solids: span[Solid], dt: float) -> void:
    # Timers.  Standing on the floor refills the coyote window; the jump buffer
    # always drains, whether or not it was consumed.
    if body.on_floor:
        body.coyote = config.coyote_seconds
    else:
        body.coyote = if body.coyote > dt: body.coyote - dt else: 0.0
    body.buffer = if body.buffer > dt: body.buffer - dt else: 0.0

    # The jump consumes both windows: one press, one jump.
    if body.buffer > 0.0 and body.coyote > 0.0:
        body.vy = -config.jump_speed
        body.buffer = 0.0
        body.coyote = 0.0
        body.on_floor = false
        body.on_ramp = false

    # Gravity, clamped so a long fall cannot outrun every solid in one step.
    body.vy += config.gravity * dt
    if body.vy > config.max_fall_speed:
        body.vy = config.max_fall_speed

    body.on_floor = false
    body.on_ramp = false
    body.wall_dir = 0

    let moved = move_horizontal(body.x, body.y, body.half_w, body.half_h, body.vx * dt, config, solids)
    body.x = moved.x
    if body.vx != 0.0 and moved.blocked:
        # Report the contact; do not rewrite `vx`.  It is the caller's value (set
        # from input, a dash or a conveyor), and a controller that zeroed it would
        # silently cancel a conveyor on the frame the body touched a wall.
        body.wall_dir = if body.vx > 0.0: 1 else: -1

    resolve_vertical(body, config, solids, dt)


## The result of a horizontal move: where the body ended up, and whether a solid
## stopped it.  Reporting the block instead of re-probing afterwards is what
## keeps one rule in one place — a second probe would have to repeat every
## surface and slope test and could drift from the move.
struct HMove:
    x: float
    blocked: bool


## The horizontal move: `box` solids always stop the body, a ramp stops it only
## when the surface at its leading edge is more than `step_up` above the feet,
## and a `one_way` never stops it at all.
##
## This mirrors `collide.move_and_collide`'s single axis rather than calling it,
## because that function takes a `span[Rect]` and every rect in it blocks the
## same way.  The whole point here is that the solids do not.
function move_horizontal(
    x: float,
    y: float,
    half_w: float,
    half_h: float,
    dx: float,
    config: Config,
    solids: span[Solid],
) -> HMove:
    if dx == 0.0:
        return HMove(x = x, blocked = false)
    var allowed = dx
    var blocked = false
    let feet = y + half_h
    var i: ptr_uint = 0
    while i < solids.len:
        let solid = solids[i]
        if blocks_horizontally(solid, x, y, half_w, half_h, feet, dx, config):
            let rect = solid.rect
            if dx > 0.0:
                let face = rect.left() - half_w - x
                if face >= 0.0 and face < allowed:
                    allowed = face
                    blocked = true
            else:
                let face = rect.right() + half_w - x
                if face <= 0.0 and face > allowed:
                    allowed = face
                    blocked = true
        i += 1
    return HMove(x = x + allowed, blocked = blocked)


## Whether `solid` stops a horizontal move of `dx` from `(x, y)`.
function blocks_horizontally(
    solid: Solid,
    x: float,
    y: float,
    half_w: float,
    half_h: float,
    feet: float,
    dx: float,
    config: Config,
) -> bool:
    let rect = solid.rect
    if solid.surface == Surface.one_way:
        return false
    # Only solids that overlap the body's vertical span can block a sideways
    # move; that is what lets a body pass under a ledge.
    if not (y - half_h < rect.bottom() and y + half_h > rect.top()):
        return false
    if solid.surface == Surface.box:
        return true
    # A ramp: the leading edge decides.  Below `step_up` it is a slope to walk
    # up; above it, it is the vertical face of the ramp and must stop the body.
    let lead_x = if dx > 0.0: x + half_w + dx else: x - half_w + dx
    if not spans_x(solid, lead_x):
        return false
    return feet > surface_y_at(solid, lead_x) + config.step_up


## The vertical resolve: land on the nearest surface at or below the feet, and
## stop the head against the underside of a `box` while rising.
function resolve_vertical(body: ref[Body], config: Config, solids: span[Solid], dt: float) -> void:
    let wish = body.vy * dt
    let feet = body.y + body.half_h
    if body.vy >= 0.0:
        # Falling (or resting): the first surface the feet cross is the floor.
        var best_surface: float = 1.0e30
        var best_kind = Surface.box
        var found = false
        var i: ptr_uint = 0
        while i < solids.len:
            let solid = solids[i]
            if solid.surface == Surface.one_way:
                # A one-way plank is landable only when the feet cross its top
                # from above this step — that is the whole rule, and it is why
                # the plank cannot use `footprint_surface` (which would also
                # catch it from below).
                let top = solid.rect.top()
                if solid.rect.left() < body.x + body.half_w and solid.rect.right() > body.x - body.half_w:
                    if feet <= top + SURFACE_EPSILON and feet + wish >= top - SURFACE_EPSILON:
                        if not found or top < best_surface:
                            best_surface = top
                            best_kind = Surface.one_way
                            found = true
                i += 1
                continue
            match footprint_surface(solid, body.x, body.half_w):
                Option.some as payload:
                    let surface = payload.value
                    # Two ways to reach a surface.  A ramp may be *stepped on to*
                    # from up to `step_up` below, which is what makes walking up
                    # a slope work.  A box may not: its top is a ledge, and
                    # stepping onto it from below would let a body climb any wall
                    # one step at a time.  Both must be within this frame's fall.
                    let is_ramp = solid.surface == Surface.ramp_up or solid.surface == Surface.ramp_down
                    let reach_up = if is_ramp: config.step_up else: 0.0
                    if surface >= feet - reach_up - SURFACE_EPSILON and surface <= feet + wish + SURFACE_EPSILON:
                        if not found or surface < best_surface:
                            best_surface = surface
                            best_kind = solid.surface
                            found = true
                Option.none:
                    pass
            i += 1
        if found:
            body.y = best_surface - body.half_h
            body.vy = 0.0
            body.on_floor = true
            body.on_ramp = best_kind == Surface.ramp_up or best_kind == Surface.ramp_down
        else:
            body.y += wish
        return
    # Rising: only a `box` has an underside to hit.  A one-way platform and a
    # ramp are meant to be jumped through.
    var best_underside: float = -1.0e30
    var found = false
    var i: ptr_uint = 0
    while i < solids.len:
        let solid = solids[i]
        if solid.surface == Surface.box and spans_x(solid, body.x):
            let underside = solid.rect.bottom()
            let head = body.y - body.half_h
            if head >= underside - SURFACE_EPSILON and head + wish <= underside + SURFACE_EPSILON:
                if not found or underside > best_underside:
                    best_underside = underside
                    found = true
        i += 1
    if found:
        body.y = best_underside + body.half_h
        body.vy = 0.0
        return
    body.y += wish
