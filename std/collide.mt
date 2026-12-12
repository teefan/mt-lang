## Collision: shapes, overlap tests, and swept movement.
##
## Every shipped 2D game hand-wrote its own overlap test:
##
##   bounce     collides_with(point-in-box with a radius)
##   arena      overlap(circle/circle against component tables)
##   collect    an inline gem-reach check inside the step function
##   showcase   can_stand_against tiles, written against the tilemap
##
## Four implementations of the same three ideas, each with its own off-by-one at
## the touching boundary.  This module is that math once.
##
## **Shapes are centres plus extents, not corners.**  A `Rect` is `(cx, cy,
## half_w, half_h)` and a `Circle` is `(cx, cy, r)`.  Storing the centre is what
## makes the overlap tests symmetric and the push-out trivial; a corner-based
## rectangle would need `+ half_w` at every call site and is the reason the four
## hand-written copies disagreed at the boundary.
##
## **Touching is not overlapping.**  Two boxes that share an edge have zero
## penetration; counting that as a hit makes a character stick to a wall it is
## standing beside.  The comparisons are strict (`<`, `>`), and the tests pin it.
##
## **Movement is swept, not teleported.**  `move_and_collide` resolves against
## each solid in turn and pushes out along the axis of *least* penetration,
## which is what makes a body slide along a wall instead of stopping dead.  It
## takes the delta, so a caller passes `velocity * dt` and a fast object cannot
## tunnel through a thin wall in one step.
##
## A game with its own body struct keeps it: everything here is a free function
## over plain shapes, so there is no `Body` to adopt and nothing to convert.
##
##   let hit = collide.move_and_collide(cx, cy, half_w, half_h, dx, dy, walls)
##   place(hit.x, hit.y)
##   if hit.hit:
##       velocity.dx = hit.normal_x * restitution
import std.vec as vec

## A centre plus half-extents.  The form the movement functions take.
public struct Rect:
    cx: float
    cy: float
    half_w: float
    half_h: float

## A centre plus a radius.
public struct Circle:
    cx: float
    cy: float
    r: float

## The result of a move: where the body ended up, and what stopped it.
##
## `normal_x`/`normal_y` point *out of* the surface that was hit, so a caller
## reflects a velocity with `v - 2 * (v . n) * n` or damps it along `n`.
## `depth` is the penetration that was removed; it is zero when nothing was hit.
public struct Hit:
    x: float
    y: float
    hit: bool
    normal_x: float
    normal_y: float
    depth: float


extending Rect:
    public static function create(cx: float, cy: float, half_w: float, half_h: float) -> Rect:
        return Rect(cx = cx, cy = cy, half_w = half_w, half_h = half_h)

    public static function from_corners(x: float, y: float, width: float, height: float) -> Rect:
        ## The corner form every drawing call already uses (`draw_rectangle(x, y,
        ## w, h)`), so a caller does not convert at the call site.
        return Rect(cx = x + width / 2.0, cy = y + height / 2.0, half_w = width / 2.0, half_h = height / 2.0)

    public function left() -> float:
        return this.cx - this.half_w

    public function right() -> float:
        return this.cx + this.half_w

    public function top() -> float:
        return this.cy - this.half_h

    public function bottom() -> float:
        return this.cy + this.half_h

    public editable function move_to(cx: float, cy: float) -> void:
        this.cx = cx
        this.cy = cy

    public editable function translate(dx: float, dy: float) -> void:
        this.cx += dx
        this.cy += dy

    public function overlaps(other: Rect) -> bool:
        ## Strict on both axes: sharing an edge is not a collision.
        return this.left() < other.right() and this.right() > other.left() and this.top() < other.bottom() and this.bottom() > other.top()

    public function overlaps_with_margin(other: Rect, margin: float) -> bool:
        ## Overlap after growing this rect by `margin`, which is the "reach"
        ## check `collect` hand-wrote for a pickup radius.
        return (
            this.left() - margin < other.right()
            and this.right() + margin > other.left()
            and this.top() - margin < other.bottom()
            and this.bottom() + margin > other.top()
        )

    public function contains(px: float, py: float) -> bool:
        return px > this.left() and px < this.right() and py > this.top() and py < this.bottom()

    public function center_distance_to(other: Rect) -> (float, float):
        return (other.cx - this.cx, other.cy - this.cy)

    public function area() -> float:
        return this.half_w * 2.0 * this.half_h * 2.0

    public function as_draw_rect() -> Rect:
        ## A copy, so a caller can pass this to a draw call without borrowing the
        ## stored body.
        return Rect(cx = this.cx, cy = this.cy, half_w = this.half_w, half_h = this.half_h)


extending Circle:
    public static function create(cx: float, cy: float, r: float) -> Circle:
        return Circle(cx = cx, cy = cy, r = r)

    public editable function move_to(cx: float, cy: float) -> void:
        this.cx = cx
        this.cy = cy

    public editable function translate(dx: float, dy: float) -> void:
        this.cx += dx
        this.cy += dy

    public function overlaps_circle(other: Circle) -> bool:
        ## Sum-of-radii against squared distance: no `sqrt`, so the comparison is
        ## exact and cheap in a loop.
        let dx = other.cx - this.cx
        let dy = other.cy - this.cy
        let rr = this.r + other.r
        return dx * dx + dy * dy < rr * rr

    public function overlaps_rect(box: Rect) -> bool:
        ## The circle/box test: clamp the circle centre into the box and compare
        ## the offset to the radius.  This is exactly the shape `bounce` wrote by
        ## hand for its ball-versus-paddle check.
        let (nx, ny) = closest_point_on_rect(box, this.cx, this.cy)
        let dx = this.cx - nx
        let dy = this.cy - ny
        return dx * dx + dy * dy < this.r * this.r

    public function contains(px: float, py: float) -> bool:
        let dx = px - this.cx
        let dy = py - this.cy
        return dx * dx + dy * dy < this.r * this.r

    public function distance_to(other: Circle) -> float:
        let dx = other.cx - this.cx
        let dy = other.cy - this.cy
        return float<-sqrt_float(dx * dx + dy * dy)


## `sqrt` without pulling in the whole `std.math` surface.  The module exists to
## be dependency-free so a unit test can import it with no window.
function sqrt_float(v: float) -> float:
    if v <= 0.0:
        return 0.0
    var x = v
    var guess = v / 2.0
    var i = 0
    while i < 32:
        guess = (guess + x / guess) / 2.0
        i += 1
    return guess


## The point on `box`'s boundary nearest to `(px, py)`.  Inside the box this is
## the point itself, which is what makes the circle/box test read as "distance
## from the surface".
public function closest_point_on_rect(box: Rect, px: float, py: float) -> (float, float):
    var nx = px
    var ny = py
    if nx < box.left():
        nx = box.left()
    if nx > box.right():
        nx = box.right()
    if ny < box.top():
        ny = box.top()
    if ny > box.bottom():
        ny = box.bottom()
    return (nx, ny)


public function point_in_rect(box: Rect, px: float, py: float) -> bool:
    return box.contains(px, py)


public function point_in_circle(circle: Circle, px: float, py: float) -> bool:
    return circle.contains(px, py)


## Move an axis-aligned box by `(dx, dy)` and resolve it against `solids`.
##
## The box is moved one axis at a time, and each axis is resolved immediately.
## That is the "slide along the wall" behaviour a platformer needs: a diagonal
## into a wall keeps the component parallel to it, because the blocked axis was
## stopped and the other one had not been applied yet.
##
## `solids` is a span so a caller can read straight out of its own table or a
## tilemap query without copying.  Empty means an unobstructed move.
public function move_and_collide(
    cx: float,
    cy: float,
    half_w: float,
    half_h: float,
    dx: float,
    dy: float,
    solids: span[Rect],
) -> Hit:
    var x = cx
    var y = cy
    var hit = false
    var normal_x: float = 0.0
    var normal_y: float = 0.0
    var depth: float = 0.0
    if dx == 0.0 and dy == 0.0:
        return Hit(x = x, y = y, hit = false, normal_x = 0.0, normal_y = 0.0, depth = 0.0)
    # Swept, per axis, nearest surface first.  Testing only the destination would
    # let a fast body land beyond a thin wall and report "no collision" — the
    # tunnelling case.  Instead each axis walks every solid, keeps the surface
    # nearest the start along the motion, and stops there.
    #
    # X first, then Y, and each axis resolved before the next starts: that is
    # what makes a diagonal into a wall keep its free component (the slide).
    if dx != 0.0:
        var allowed = dx
        var i: ptr_uint = 0
        while i < solids.len:
            let solid = unsafe: solids[i]
            # Only solids that overlap the body's *vertical* span can block a
            # horizontal move; the same test makes a body pass under a ledge.
            let v_overlap = y - half_h < solid.bottom() and y + half_h > solid.top()
            if v_overlap:
                if dx > 0.0:
                    let face = solid.left() - half_w - x
                    if face >= 0.0 and face < allowed:
                        allowed = face
                        hit = true
                        normal_x = -1.0
                        depth = dx - face
                else:
                    let face = solid.right() + half_w - x
                    if face <= 0.0 and face > allowed:
                        allowed = face
                        hit = true
                        normal_x = 1.0
                        depth = face - dx
            i += 1
        x += allowed
    if dy != 0.0:
        var allowed = dy
        var i: ptr_uint = 0
        while i < solids.len:
            let solid = unsafe: solids[i]
            # The body's resolved horizontal span gates the vertical move.
            let h_overlap = x - half_w < solid.right() and x + half_w > solid.left()
            if h_overlap:
                if dy > 0.0:
                    let face = solid.top() - half_h - y
                    if face >= 0.0 and face < allowed:
                        allowed = face
                        hit = true
                        normal_y = -1.0
                        let d = dy - face
                        if d > depth:
                            depth = d
                else:
                    let face = solid.bottom() + half_h - y
                    if face <= 0.0 and face > allowed:
                        allowed = face
                        hit = true
                        normal_y = 1.0
                        let d = face - dy
                        if d > depth:
                            depth = d
            i += 1
        y += allowed
    return Hit(x = x, y = y, hit = hit, normal_x = normal_x, normal_y = normal_y, depth = depth)


## Move a circle and resolve it against `solids` by pushing out along the
## shortest exit.  A circle has no axes to separate, so this is the general
## minimum-translation form.
##
## **This is a resolution of the destination, not a sweep.**  It is the right
## call for a body that is already in contact or resolving a penetration
## (an overlapping spawn, a moving platform pushing a player).  A fast body —
## one whose delta exceeds the thinnest solid — needs `sweep_circle`, which
## tests the path and cannot tunnel.
public function move_circle(cx: float, cy: float, r: float, dx: float, dy: float, solids: span[Rect]) -> Hit:
    var x = cx + dx
    var y = cy + dy
    var hit = false
    var normal_x: float = 0.0
    var normal_y: float = 0.0
    var depth: float = 0.0
    var i: ptr_uint = 0
    while i < solids.len:
        let solid = unsafe: solids[i]
        let body = Circle(cx = x, cy = y, r = r)
        if body.overlaps_rect(solid):
            let (nx, ny) = closest_point_on_rect(solid, x, y)
            let ox_pt = x - nx
            let oy_pt = y - ny
            let len = sqrt_float(ox_pt * ox_pt + oy_pt * oy_pt)
            if len <= 0.000001:
                # The centre is *inside* the box, so there is no surface to push
                # away from: the exit must be an explicit move to the nearest
                # face plus the radius.  Computing `push = r - 1` here (as the
                # general branch would) under-resolves by the distance the
                # centre is already inside, which left the body still embedded.
                let to_left = x - solid.left()
                let to_right = solid.right() - x
                let to_top = y - solid.top()
                let to_bottom = solid.bottom() - y
                let m = min4(to_left, to_right, to_top, to_bottom)
                if m == to_left:
                    x = solid.left() - r
                    normal_x = -1.0
                    normal_y = 0.0
                else if m == to_right:
                    x = solid.right() + r
                    normal_x = 1.0
                    normal_y = 0.0
                else if m == to_top:
                    y = solid.top() - r
                    normal_x = 0.0
                    normal_y = -1.0
                else:
                    y = solid.bottom() + r
                    normal_x = 0.0
                    normal_y = 1.0
                if m + r > depth:
                    depth = m + r
                hit = true
            else:
                let push = r - len
                x += ox_pt / len * push
                y += oy_pt / len * push
                normal_x = ox_pt / len
                normal_y = oy_pt / len
                if push > depth:
                    depth = push
                hit = true
        i += 1
    return Hit(x = x, y = y, hit = hit, normal_x = normal_x, normal_y = normal_y, depth = depth)


function min4(a: float, b: float, c: float, d: float) -> float:
    var m = a
    if b < m:
        m = b
    if c < m:
        m = c
    if d < m:
        m = d
    return m


## Move a circle along `(dx, dy)` and stop at the first solid it would reach,
## leaving it resting against the surface.  Use this for anything fast: a
## projectile, a charger, a body with a large delta.
##
## Closed-form, not sampled: the circle's swept volume is a capsule, and a
## capsule against a box is a **segment against the box grown by the radius**.
## So the whole sweep is the slab method on an expanded rect, which is exact and
## cannot tunnel.  `move_circle` resolves a destination; this one tests the path.
public function sweep_circle(cx: float, cy: float, r: float, dx: float, dy: float, solids: span[Rect]) -> Hit:
    var best_t: float = 1.0
    var found = false
    # The nearest solid along the path, and the fraction of the move at which
    # contact begins.
    var i: ptr_uint = 0
    while i < solids.len:
        let solid = unsafe: solids[i]
        if solid_hits_circle_over_path(cx, cy, r, dx, dy, solid):
            let t = contact_fraction(cx, cy, r, dx, dy, solid)
            if t < best_t:
                best_t = t
                found = true
        i += 1
    let x = cx + dx * best_t
    let y = cy + dy * best_t
    # `depth` is the distance not travelled, which is what a caller damps.
    let untravelled = (1.0 - best_t) * sqrt_float(dx * dx + dy * dy)
    return Hit(x = x, y = y, hit = found, normal_x = 0.0, normal_y = 0.0, depth = untravelled)


## True when a circle of radius `r` travelling from `(cx, cy)` by `(dx, dy)`
## comes within reach of `box` at any point of the path.
function solid_hits_circle_over_path(cx: float, cy: float, r: float, dx: float, dy: float, box: Rect) -> bool:
    # A circle sweeping along a segment is a capsule: distance from the segment
    # to the box, compared against `r`.  Sample-free: test the segment against
    # the box grown by `r` on each axis.
    let grown = Rect(cx = box.cx, cy = box.cy, half_w = box.half_w + r, half_h = box.half_h + r)
    return segment_hits_rect(cx, cy, cx + dx, cy + dy, grown)


## The fraction of the path `[0, 1]` at which the circle first touches `box`,
## by bisection.  `solid_hits_circle_over_path` must be true for the whole path.
function contact_fraction(cx: float, cy: float, r: float, dx: float, dy: float, box: Rect) -> float:
    let grown = Rect(cx = box.cx, cy = box.cy, half_w = box.half_w + r, half_h = box.half_h + r)
    # The entry parameter of the segment into the grown box, computed the same
    # way `segment_hits_rect` does but returning the parameter instead of a bool.
    var t_min: float = 0.0
    var t_max: float = 1.0
    var hit_x = true
    if dx == 0.0:
        if cx <= grown.left() or cx >= grown.right():
            hit_x = false
    else:
        var t1 = (grown.left() - cx) / dx
        var t2 = (grown.right() - cx) / dx
        if t1 > t2:
            let t = t1
            t1 = t2
            t2 = t
        if t1 > t_min:
            t_min = t1
        if t2 < t_max:
            t_max = t2
        if t_min >= t_max:
            hit_x = false
    if not hit_x:
        return 1.0
    if dy == 0.0:
        if cy <= grown.top() or cy >= grown.bottom():
            return 1.0
        return t_min
    var t1y = (grown.top() - cy) / dy
    var t2y = (grown.bottom() - cy) / dy
    if t1y > t2y:
        let t = t1y
        t1y = t2y
        t2y = t
    if t1y > t_min:
        t_min = t1y
    if t2y < t_max:
        t_max = t2y
    if t_min >= t_max:
        return 1.0
    return t_min


## Does the segment `(x0, y0) -> (x1, y1)` hit `box`?  Slab method, so a hitscan
## or a line-of-sight check is one call and cannot tunnel.
public function segment_hits_rect(x0: float, y0: float, x1: float, y1: float, box: Rect) -> bool:
    var t_min: float = 0.0
    var t_max: float = 1.0
    let dx = x1 - x0
    let dy = y1 - y0
    # X slab.
    var hit_x = true
    if dx == 0.0:
        if x0 <= box.left() or x0 >= box.right():
            hit_x = false
    else:
        var t1 = (box.left() - x0) / dx
        var t2 = (box.right() - x0) / dx
        if t1 > t2:
            let t = t1
            t1 = t2
            t2 = t
        if t1 > t_min:
            t_min = t1
        if t2 < t_max:
            t_max = t2
        if t_min >= t_max:
            hit_x = false
    if not hit_x:
        return false
    # Y slab.
    if dy == 0.0:
        return y0 > box.top() and y0 < box.bottom()
    var t1y = (box.top() - y0) / dy
    var t2y = (box.bottom() - y0) / dy
    if t1y > t2y:
        let t = t1y
        t1y = t2y
        t2y = t
    if t1y > t_min:
        t_min = t1y
    if t2y < t_max:
        t_max = t2y
    return t_min < t_max


## Does the segment hit `circle`?  Quadratic against the projection of the
## circle centre onto the segment, so a bullet-vs-actor check is exact.
public function segment_hits_circle(x0: float, y0: float, x1: float, y1: float, circle: Circle) -> bool:
    let dx = x1 - x0
    let dy = y1 - y0
    let len2 = dx * dx + dy * dy
    if len2 <= 0.0000001:
        return circle.contains(x0, y0)
    # Parameter of the closest point on the segment to the centre, clamped so a
    # centre beyond either end is handled.
    var t = ((circle.cx - x0) * dx + (circle.cy - y0) * dy) / len2
    if t < 0.0:
        t = 0.0
    if t > 1.0:
        t = 1.0
    let px = x0 + dx * t
    let py = y0 + dy * t
    let ox = px - circle.cx
    let oy = py - circle.cy
    return ox * ox + oy * oy < circle.r * circle.r


## Build a `Vec[Rect]` from a game's component rows, for the callers that keep
## solids in a table.  Returned owned; the caller releases it.
##
## A `Vec` rather than a span because the caller's table is not contiguous with
## the shape it wants (`Position` and `Collider` are two rows), which is the
## reason `bounce` held a pointer across a walk instead.
public function collect_solids(
    centers_x: span[float],
    centers_y: span[float],
    half_ws: span[float],
    half_hs: span[float],
) -> vec.Vec[Rect]:
    var result = vec.Vec[Rect].create()
    var n = centers_x.len
    if centers_y.len < n:
        n = centers_y.len
    if half_ws.len < n:
        n = half_ws.len
    if half_hs.len < n:
        n = half_hs.len
    var i: ptr_uint = 0
    while i < n:
        result.push(Rect(
            cx = unsafe: centers_x[i],
            cy = unsafe: centers_y[i],
            half_w = unsafe: half_ws[i],
            half_h = unsafe: half_hs[i],
        ))
        i += 1
    return result
