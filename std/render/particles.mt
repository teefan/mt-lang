## A fixed-capacity particle pool that rides the sorted draw list.
##
## `std/` had no particle system at all — only a raylib demo under `examples/`.
## The two things a 2D game needs from one are: no allocation once running (a
## burst during combat must not grow a vector mid-frame, which would also
## invalidate any pointer held across it), and correct depth ordering (a dust
## puff behind a sprite must draw behind it).
##
## Both fall out of the design: the pool is a `Vec` reserved to capacity at
## construction and never grown, and emission appends into the caller's
## `DrawList`, so particles interleave with sprites by the same packed
## `(layer, y)` key.
##
##   var pool = particles.Pool.create(256)
##   defer: pool.release()
##   pool.burst(12, x, y, particles.Effect.sparks())
##   ...
##   pool.step(dt)
##   pool.append_to(draw_list)      # before sort()
##
## A full pool recycles its oldest slot rather than refusing the new burst: in a
## game a fresh impact is more visible than a stale one.
##
## Randomness comes from a local LCG, not raylib's global RNG, so a headless gate
## reproduces a burst exactly.
import std.math
import std.raylib as rl
import std.render.draw_list as dl
import std.vec as vec

## One live particle.  Plain values only: a pool of these is a contiguous array
## with no pointers, so `step` is a linear scan with no indirection.
public struct Particle:
    x: float
    y: float
    dx: float
    dy: float
    life: float
    max_life: float
    size0: float
    size1: float
    color0: rl.Color
    color1: rl.Color
    gravity: float
    layer: int
    alive: bool

## Seconds remaining.
## Seconds it started with, so a renderer can compute `life / max_life`.
## Half-extent at birth and at death; the renderer interpolates.
## Downward acceleration in px/s².  Gravity is per-effect, so a spark and a
## bubble can share one pool.
## Layer for the draw list.
## False marks a free slot.
## The shape of an effect, kept separate from the pool so a game declares its
## effects once and spawns them from many places.
public struct Effect:
    count: int
    speed_min: float
    speed_max: float
    life_min: float
    life_max: float
    size0: float
    size1: float
    color0: rl.Color
    color1: rl.Color
    gravity: float
    layer: int
    spread: float


## Particles emitted per burst.
## Speed range in px/s.
## Lifetime range in seconds.
## Angular spread in radians; `TAU` is a full circle.
extending Effect:
    public static function dust() -> Effect:
        ## Dust: slow, short-lived, fades out, drifts down slightly.
        return Effect(
            count = 8,
            speed_min = 20.0,
            speed_max = 60.0,
            life_min = 0.25,
            life_max = 0.6,
            size0 = 3.0,
            size1 = 1.0,
            color0 = rl.Color(r = 200, g = 190, b = 170, a = 200),
            color1 = rl.Color(r = 200, g = 190, b = 170, a = 0),
            gravity = 40.0,
            layer = 1,
            spread = 6.2831853,
        )

    public static function sparks() -> Effect:
        ## Sparks: fast, short, no gravity, hot to cold.
        return Effect(
            count = 14,
            speed_min = 120.0,
            speed_max = 320.0,
            life_min = 0.12,
            life_max = 0.35,
            size0 = 2.5,
            size1 = 0.5,
            color0 = rl.Color(r = 255, g = 230, b = 120, a = 255),
            color1 = rl.Color(r = 220, g = 60, b = 40, a = 0),
            gravity = 0.0,
            layer = 2,
            spread = 6.2831853,
        )

    public static function impact() -> Effect:
        ## Impact: directional, heaviest gravity.
        return Effect(
            count = 10,
            speed_min = 60.0,
            speed_max = 180.0,
            life_min = 0.2,
            life_max = 0.5,
            size0 = 3.0,
            size1 = 1.5,
            color0 = rl.Color(r = 210, g = 70, b = 80, a = 255),
            color1 = rl.Color(r = 120, g = 30, b = 40, a = 0),
            gravity = 380.0,
            layer = 2,
            spread = 1.2,
        )

## The pool.  `slots` is reserved at construction and never grown.
public struct Pool:
    slots: vec.Vec[Particle]
    live: ptr_uint
    next_slot: ptr_uint
    rng: uint
    bursts: ptr_uint


## Live slot count, for an observability gate.
## Round-robin cursor used when the pool is full.
## Deterministic RNG state (an LCG).
## Bursts requested since creation, so a gate can assert emission happened
## without reaching into the particle array.
extending Pool:
    public static function create(capacity: ptr_uint) -> Pool:
        var pool = Pool(slots = vec.Vec[Particle].create(), live = 0, next_slot = 0, rng = 0x9E3779B9u, bursts = 0)
        pool.slots.reserve(capacity)
        # Materialize every slot as free, so `step` and `append_to` can index
        # without checking length.
        var i: ptr_uint = 0
        while i < capacity:
            pool.slots.push(Particle(
                x = 0.0,
                y = 0.0,
                dx = 0.0,
                dy = 0.0,
                life = 0.0,
                max_life = 1.0,
                size0 = 0.0,
                size1 = 0.0,
                color0 = rl.Color(r = 0, g = 0, b = 0, a = 0),
                color1 = rl.Color(r = 0, g = 0, b = 0, a = 0),
                gravity = 0.0,
                layer = 0,
                alive = false,
            ))
            i += 1
        return pool

    public editable function release() -> void:
        this.slots.release()

    public function capacity() -> ptr_uint:
        return this.slots.len()

    public function live_count() -> ptr_uint:
        return this.live

    public editable function next_random() -> float:
        ## Next pseudo-random float in [0, 1).  A linear congruential generator, so
        ## the sequence is identical on every run and platform — which is what makes
        ## a particle burst safe to assert on in a headless gate.
        this.rng = this.rng * 1664525u + 1013904223u
        return (this.rng >> 8u) / 16777216.0

    public editable function burst(count: int, x: float, y: float, effect: Effect, direction: float) -> void:
        ## Emit one burst at `(x, y)`, biased towards `direction` by `spread`.
        ##
        ## Recycles the oldest slot when full rather than dropping the burst, so a
        ## dense moment never silently loses its feedback.
        this.bursts += 1
        var emitted = 0
        while emitted < count:
            this.emit_one(x, y, effect, direction)
            emitted += 1

    public editable function burst_radial(count: int, x: float, y: float, effect: Effect) -> void:
        ## Emit around the full circle.
        this.burst(count, x, y, effect, 0.0)

    public editable function emit_one(x: float, y: float, effect: Effect, direction: float) -> void:
        let slot = this.claim_slot()
        let angle = direction + (this.next_random() - 0.5) * effect.spread
        let speed = effect.speed_min + this.next_random() * (effect.speed_max - effect.speed_min)
        let life = effect.life_min + this.next_random() * (effect.life_max - effect.life_min)
        let slot_ptr = this.slots.get(slot) else:
            return
        unsafe: read(slot_ptr) = Particle(
            x = x,
            y = y,
            dx = float<-math.cos(double<-angle) * speed,
            dy = float<-math.sin(double<-angle) * speed,
            life = life,
            max_life = life,
            size0 = effect.size0,
            size1 = effect.size1,
            color0 = effect.color0,
            color1 = effect.color1,
            gravity = effect.gravity,
            layer = effect.layer,
            alive = true,
        )

    public editable function claim_slot() -> ptr_uint:
        ## A free slot, or the round-robin victim when every slot is live.
        var i: ptr_uint = 0
        let total = this.slots.len()
        while i < total:
            let slot = this.slots.get(i) else:
                break
            if not (unsafe: read(slot).alive):
                this.live += 1
                return i
            i += 1
        # Full: recycle.
        let victim = this.next_slot % total
        this.next_slot = (this.next_slot + 1) % total
        return victim

    public editable function step(dt: float) -> void:
        ## Advance every live particle.  A dead slot is skipped without touching it.
        var i: ptr_uint = 0
        let total = this.slots.len()
        while i < total:
            let slot = this.slots.get(i) else:
                break
            unsafe:
                let p = read(slot)
                if p.alive:
                    let life = p.life - dt
                    if life <= 0.0:
                        read(slot).alive = false
                        read(slot).life = 0.0
                        this.live -= 1
                    else:
                        read(slot).life = life
                        read(slot).x = p.x + p.dx * dt
                        read(slot).y = p.y + p.dy * dt
                        read(slot).dy = p.dy + p.gravity * dt
            i += 1

    public function append_to(list: ref[dl.DrawList]) -> void:
        ## Append every live particle to a draw list.  Call before `list.sort()`.
        ##
        ## The tint fades from `color0` to `color1` as the particle ages, and the
        ## size lerps the same way, so an effect needs no per-frame update code
        ## beyond `step`.
        var i: ptr_uint = 0
        let total = this.slots.len()
        while i < total:
            let slot = this.slots.get(i) else:
                break
            unsafe:
                let p = read(slot)
                if not p.alive:
                    i += 1
                    continue
                let age = 1.0 - p.life / p.max_life
                let size = p.size0 + (p.size1 - p.size0) * age
                let tint = lerp_color(p.color0, p.color1, age)
                list.push(list.key(p.layer, p.y), p.x, p.y, size, tint)
            i += 1


## Component-wise colour interpolation by `t` in [0, 1], including alpha.
function lerp_color(a: rl.Color, b: rl.Color, t: float) -> rl.Color:
    var u = t
    if u < 0.0:
        u = 0.0
    if u > 1.0:
        u = 1.0
    return rl.Color(
        r = ubyte<-int<-(a.r + (b.r - a.r) * u),
        g = ubyte<-int<-(a.g + (b.g - a.g) * u),
        b = ubyte<-int<-(a.b + (b.b - a.b) * u),
        a = ubyte<-int<-(a.a + (b.a - a.a) * u),
    )
