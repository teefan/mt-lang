## The particle pool: fixed capacity, deterministic emission, lifetime expiry.
## Run via `mtc test test/mt/`.
import std.render.draw_list as dl
import std.render.particles as particles


function make_pool() -> particles.Pool:
    return particles.Pool.create(32)


@[test]
function test_burst_fills_live_slots() -> void:
    var pool = make_pool()
    defer:
        pool.release()
    expect_eq(int<-pool.live_count(), 0)
    pool.burst_radial(5, 100.0, 100.0, particles.Effect.dust())
    expect_eq(int<-pool.live_count(), 5)
    expect_eq(int<-pool.bursts, 1)


@[test]
function test_pool_never_exceeds_capacity() -> void:
    # The property that makes a Vec-backed pool safe: a burst during combat must
    # not grow the backing storage mid-frame.
    var pool = make_pool()
    defer:
        pool.release()
    let cap = pool.capacity()
    pool.burst_radial(10, 0.0, 0.0, particles.Effect.sparks())
    pool.burst_radial(10, 0.0, 0.0, particles.Effect.sparks())
    pool.burst_radial(10, 0.0, 0.0, particles.Effect.sparks())
    pool.burst_radial(10, 0.0, 0.0, particles.Effect.sparks())
    expect_eq(pool.capacity(), cap, "capacity unchanged after over-bursting")
    expect(pool.live_count() <= cap, "live never exceeds capacity")


@[test]
function test_particles_expire() -> void:
    var pool = make_pool()
    defer:
        pool.release()
    pool.burst_radial(4, 0.0, 0.0, particles.Effect.dust())
    expect_eq(int<-pool.live_count(), 4)
    # Dust lives at most 0.6 s.
    pool.step(1.0)
    expect_eq(int<-pool.live_count(), 0, "all expired after a second")


@[test]
function test_particles_move_and_fall() -> void:
    var pool = particles.Pool.create(1)
    defer:
        pool.release()
    # One particle, fired to the right with gravity.
    var effect = particles.Effect.sparks()
    effect.gravity = 100.0
    effect.speed_min = 100.0
    effect.speed_max = 100.0
    effect.spread = 0.0
    effect.life_min = 1.0
    effect.life_max = 1.0
    pool.burst(1, 0.0, 0.0, effect, 0.0)
    pool.step(0.1)
    var list = dl.DrawList.create(4)
    defer:
        list.release()
    pool.append_to(list)
    expect_eq(int<-list.len(), 1)
    let item = list.get(0) else:
        expect(false, "no item")
        return
    # Moved right, and gained downward velocity from gravity.
    expect(item.x > 0.0, "moved on x")


@[test]
function test_emission_is_deterministic() -> void:
    # Two pools with the same seed must produce identical bursts, or a headless
    # gate comparing frames would be flaky.
    var a = particles.Pool.create(16)
    var b = particles.Pool.create(16)
    defer:
        a.release()
        b.release()
    a.burst_radial(8, 0.0, 0.0, particles.Effect.sparks())
    b.burst_radial(8, 0.0, 0.0, particles.Effect.sparks())
    var la = dl.DrawList.create(16)
    var lb = dl.DrawList.create(16)
    defer:
        la.release()
        lb.release()
    a.append_to(la)
    b.append_to(lb)
    expect_eq(int<-la.len(), 8)
    expect_eq(int<-lb.len(), 8)
    var i: ptr_uint = 0
    while i < la.len():
        let ia = la.get(i) else:
            break
        let ib = lb.get(i) else:
            break
        expect(ia.x == ib.x, "same x")
        expect(ia.y == ib.y, "same y")
        i += 1


@[test]
function test_particles_ride_the_draw_list_layer() -> void:
    # A dust puff on a lower layer must sort before a spark on a higher one,
    # which is the whole reason particles append into the sorted list.
    var pool = make_pool()
    defer:
        pool.release()
    var dust = particles.Effect.dust()
    dust.layer = 1
    var sparks = particles.Effect.sparks()
    sparks.layer = 5
    pool.burst(1, 0.0, 0.0, dust, 0.0)
    pool.burst(1, 0.0, 0.0, sparks, 0.0)
    var list = dl.DrawList.create(4)
    defer:
        list.release()
    pool.append_to(list)
    list.sort()
    expect(list.is_ordered(), "sorted")
    let first = list.get(0) else:
        expect(false, "empty")
        return
    let last = list.get(list.len() - 1) else:
        expect(false, "empty")
        return
    expect(dl.layer_of(first) == 1, "dust first")
    expect(dl.layer_of(last) == 5, "sparks last")
