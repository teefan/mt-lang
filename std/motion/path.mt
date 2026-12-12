## Paths: a polyline or smooth curve a body follows.
##
## A patrol route, a moving platform, a camera rail, a projectile arc — all the
## same three pieces: a list of points, a way to sample a position at `t` in
## `[0, 1]`, and a follower that advances `t` at a speed.
##
## This lives under `std/motion/` because `std/path.mt` is already the
## filesystem-path module, and two modules with the same name would collide at
## the import alias.
##
## **Three interpolation modes, chosen by what the caller has.** `linear` joins
## the points with straight segments and is exact — right for a patrol route
## where the corners are the level design. `catmull_rom` passes *through* every
## point with a smooth tangent, which is what a camera rail or a river wants.
## `closed` is Catmull-Rom with the ends joined, for a looping circuit: a guard's
## round, a conveyor, a orbiting pickup.
##
## Catmull-Rom rather than Bezier because the points are the path: a designer
## places waypoints and expects the curve to touch them. A Bezier needs separate
## control handles, which is a different authoring model.
##
## **`t` is arc-length approximated, not uniform in the segment index.** Advancing
## `t` at a constant rate along a polyline with unequal segments would make the
## body speed up and slow down. `at` walks the segments by their accumulated
## length, so `t` is proportional to distance and a follower at constant speed
## looks constant.
import std.math as math
import std.vec as vec

## How the points are joined.
public enum PathKind: ubyte
    linear = 0
    catmull_rom = 1
    closed = 2

## Straight segments; corners stay sharp.
## A smooth curve through every point.
## A smooth curve through every point, with the last joined back to the first.
## A sequence of points plus the accumulated segment lengths.
public struct Path:
    points: vec.Vec[vec2]
    lengths: vec.Vec[float]
    kind: PathKind


## The waypoints, in order.
## `lengths[i]` is the distance from point 0 to point i along the polyline, so
## the last entry is the total length.  Recomputed by `finish`.
public function create(kind: PathKind) -> Path:
    return Path(points = vec.Vec[vec2].create(), lengths = vec.Vec[float].create(), kind = kind)


extending Path:
    public editable function push(x: float, y: float) -> void:
        ## Append a waypoint.  `finish` must be called before sampling.
        this.points.push(vec2(x = x, y = y))

    public editable function release() -> void:
        this.points.release()
        this.lengths.release()

    public editable function finish() -> void:
        ## Rebuild the cumulative length table.  Call once after the last `push`;
        ## a path edited afterwards must be finished again.
        this.lengths.clear()
        if this.points.len() == 0:
            return
        this.lengths.push(0.0)
        var i: ptr_uint = 1
        while i < this.points.len():
            let prev = this.points.get(i - 1) else:
                break
            let cur = this.points.get(i) else:
                break
            let a = unsafe: read(prev)
            let b = unsafe: read(cur)
            let dx = b.x - a.x
            let dy = b.y - a.y
            let d = math.sqrt(double<-dx * dx + double<-dy * dy)
            let last = this.lengths.get(i - 1) else:
                break
            this.lengths.push(float<-double<-(unsafe: read(last)) + float<-d)
            i += 1

    public function total_length() -> float:
        if this.lengths.len() == 0:
            return 0.0
        let last = this.lengths.get(this.lengths.len() - 1) else:
            return 0.0
        return unsafe: read(last)

    public editable function at(t: float) -> vec2:
        ## The position at normalised distance `t`.
        ##
        ## `t` is clamped to `[0, 1]`; a follower that overshoots the end reports
        ## the endpoint rather than extrapolating.  With fewer than two points the
        ## first point (or the origin) is returned, so a degenerate path cannot
        ## divide by zero.
        if this.points.len() == 0:
            return vec2(x = 0.0, y = 0.0)
        if this.points.len() == 1:
            let only = this.points.get(0) else:
                return vec2(x = 0.0, y = 0.0)
            return unsafe: read(only)
        var u = t
        if u < 0.0:
            u = 0.0
        if u > 1.0:
            u = 1.0
        if this.kind == PathKind.linear:
            return this.linear_at(u)
        return this.curve_at(u)

    public editable function linear_at(u: float) -> vec2:
        let total = this.total_length()
        if total <= 0.0:
            let first = this.points.get(0) else:
                return vec2(x = 0.0, y = 0.0)
            return unsafe: read(first)
        let target = u * total
        # Find the segment containing `target`.
        var i: ptr_uint = 1
        while i < this.lengths.len():
            let here = this.lengths.get(i) else:
                break
            if unsafe: read(here) >= target:
                let before = this.lengths.get(i - 1) else:
                    break
                let seg_start = unsafe: read(before)
                let seg_end = unsafe: read(here)
                let span = seg_end - seg_start
                var local = if span > 0.0: (target - seg_start) / span else: 0.0
                if local < 0.0:
                    local = 0.0
                if local > 1.0:
                    local = 1.0
                let pa = this.points.get(i - 1) else:
                    break
                let pb = this.points.get(i) else:
                    break
                let a = unsafe: read(pa)
                let b = unsafe: read(pb)
                return vec2(x = a.x + (b.x - a.x) * local, y = a.y + (b.y - a.y) * local)
            i += 1
        let last = this.points.get(this.points.len() - 1) else:
            return vec2(x = 0.0, y = 0.0)
        return unsafe: read(last)

    public editable function curve_at(u: float) -> vec2:
        ## Catmull-Rom through the points.  The parameter is uniform in the
        ## *segment index* here (not arc length), because a spline's segments are
        ## comparable in length by construction; `linear_at` is the arc-length
        ## sampler, and a caller that needs uniform speed on a curve should
        ## subdivide it first.
        let n = this.points.len()
        if n < 2:
            let only = this.points.get(0) else:
                return vec2(x = 0.0, y = 0.0)
            return unsafe: read(only)
        # Which segment, and where inside it.
        let segments = if this.kind == PathKind.closed: float<-n else: float<-(n - 1)
        var scaled = u * segments
        var seg = int<-scaled
        var local = scaled - float<-seg
        if seg >= int<-segments:
            seg = int<-segments - 1
            local = 1.0
        # The four control points, clamped at the ends (or wrapped when closed).
        let p0 = this.curve_index(seg - 1)
        let p1 = this.curve_index(seg)
        let p2 = this.curve_index(seg + 1)
        let p3 = this.curve_index(seg + 2)
        let t = local
        let t2 = t * t
        let t3 = t2 * t
        # Catmull-Rom basis.
        let x = 0.5 * ((2.0 * p1.x) + (-p0.x + p2.x) * t + (2.0 * p0.x - 5.0 * p1.x + 4.0 * p2.x - p3.x) * t2 + (-p0.x + 3.0 * p1.x - 3.0 * p2.x + p3.x) * t3)
        let y = 0.5 * ((2.0 * p1.y) + (-p0.y + p2.y) * t + (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 + (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3)
        return vec2(x = x, y = y)

    public function curve_index(i: int) -> vec2:
        ## Point `i`, clamped or wrapped to the path's ends.  Clamping is what
        ## makes the first and last segments tangent-continuous with an
        ## imaginary extension; wrapping is what joins a closed circuit.
        let n = int<-this.points.len()
        if n == 0:
            return vec2(x = 0.0, y = 0.0)
        var index = i
        if this.kind == PathKind.closed:
            index = index % n
            if index < 0:
                index += n
        else:
            if index < 0:
                index = 0
            if index >= n:
                index = n - 1
        let p = this.points.get(ptr_uint<-index) else:
            return vec2(x = 0.0, y = 0.0)
        return unsafe: read(p)

    public editable function tangent(t: float, epsilon: float) -> vec2:
        ## The unit tangent at `t`, by central difference.  A caller that wants to
        ## face along the path uses this instead of differencing `at` itself.
        var back = t - epsilon
        var ahead = t + epsilon
        if back < 0.0:
            back = 0.0
        if ahead > 1.0:
            ahead = 1.0
        let a = this.at(back)
        let b = this.at(ahead)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len = float<-math.sqrt(double<-dx * dx + double<-dy * dy)
        if len <= 0.0000001:
            return vec2(x = 1.0, y = 0.0)
        return vec2(x = dx / len, y = dy / len)

## What a follower does at the end of the path.
public enum FollowMode: ubyte
    once = 0
    loop = 1
    ping_pong = 2

## Stop at `t = 1`.
## Wrap to `t = 0`.
## Reverse direction, so the body walks the path back.
## A position along a path, advancing at a constant speed.
public struct Follower:
    path: ptr[Path]
    t: float
    speed: float
    mode: FollowMode
    direction: float
    done: bool


## Normalised progress.
## World units per second.
## 1 forward, -1 backward (ping-pong flips it).
## True once a `once` follower reaches the end.
extending Follower:
    public static function create(path: ref[Path], speed: float, mode: FollowMode) -> Follower:
        return Follower(path = ptr_of(path), t = 0.0, speed = speed, mode = mode, direction = 1.0, done = false)

    public editable function step(dt: float) -> vec2:
        ## Advance and return the new position.  A zero-length path parks at its
        ## only point rather than dividing by zero.
        let total = unsafe: read(this.path).total_length()
        if total <= 0.0:
            return unsafe: read(this.path).at(0.0)
        # Consume the travel leg by leg.  A step longer than the whole path must
        # wrap (or bounce) repeatedly: a frame hitch, or a follower whose speed
        # exceeds the path length per frame, would otherwise leave `t` outside
        # [0, 1] and the mode's end behaviour half-applied.
        var remaining = this.speed * dt / total
        var guard = 0
        while remaining > 0.0 and guard < 1024:
            guard += 1
            if this.direction > 0.0:
                let room = 1.0 - this.t
                if remaining <= room:
                    this.t += remaining
                    remaining = 0.0
                else:
                    this.t = 1.0
                    remaining = remaining - room
                    match this.mode:
                        FollowMode.once:
                            this.done = true
                            remaining = 0.0
                        FollowMode.loop:
                            this.t = 0.0
                        FollowMode.ping_pong:
                            this.direction = -1.0
            else:
                let room = this.t
                if remaining <= room:
                    this.t -= remaining
                    remaining = 0.0
                else:
                    this.t = 0.0
                    remaining = remaining - room
                    match this.mode:
                        FollowMode.once:
                            this.done = true
                            remaining = 0.0
                        FollowMode.loop:
                            this.t = 1.0
                        FollowMode.ping_pong:
                            this.direction = 1.0
        # Exact arrival: a step that lands precisely on 1.0 (or 0.0) consumed its
        # whole travel, so the loop above never saw an overshoot and the end
        # behaviour did not run.  Without this, `step(total_length / speed)` would
        # leave a `once` follower not-done and a ping-pong follower pointing the
        # wrong way.
        if this.t >= 1.0:
            if this.mode == FollowMode.once:
                this.done = true
            else if this.direction > 0.0:
                if this.mode == FollowMode.loop:
                    this.t = 0.0
                else:
                    this.direction = -1.0
        else if this.t <= 0.0:
            if this.mode == FollowMode.once:
                this.done = true
            else if this.direction < 0.0:
                if this.mode == FollowMode.loop:
                    this.t = 1.0
                else:
                    this.direction = 1.0
        return unsafe: read(this.path).at(this.t)

    public editable function reset() -> void:
        this.t = 0.0
        this.direction = 1.0
        this.done = false

    public editable function seek(t: float) -> void:
        ## Jump to a position, without changing direction or the done flag.
        var u = t
        if u < 0.0:
            u = 0.0
        if u > 1.0:
            u = 1.0
        this.t = u
