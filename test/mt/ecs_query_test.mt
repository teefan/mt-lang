## Cursor queries over component tables, and the `World` spine.
## Run via `mtc test test/mt/`.
##
## The cursor exists because the three shipped games each hand-rolled the
## `next_present` offset loop (14 copies) to get `break`; `ecs.join` cannot
## express early exit.  These tests pin the semantics that made the cursor worth
## having: skip-on-missing, early exit, rewind, and row completeness.
import std.component_table as ct
import std.ecs as ecs
import std.entity as ent
import std.world as world


struct Pos:
    x: float
    y: float


struct Vel:
    dx: float
    dy: float


struct Tag:
    alive: bool


@[test]
function test_query1_visits_every_present_row() -> void:
    var t = ct.ComponentTable[Pos].create()
    defer:
        t.release()
    t.set(0u, Pos(x = 1.0, y = 0.0))
    t.set(2u, Pos(x = 3.0, y = 0.0))
    var q = ecs.Query1[Pos].create(t)
    var seen = 0
    var sum = 0.0
    while true:
        let row = q.next() else:
            break
        sum += unsafe: read(row.a).x
        seen += 1
    expect_eq(seen, 2)
    expect(sum == 4.0, "sum of x is 4")


@[test]
function test_query2_skips_rows_missing_a_component() -> void:
    var ps = ct.ComponentTable[Pos].create()
    defer:
        ps.release()
    var vs = ct.ComponentTable[Vel].create()
    defer:
        vs.release()
    ps.set(0u, Pos(x = 0.0, y = 0.0))
    ps.set(1u, Pos(x = 0.0, y = 0.0))
    ps.set(2u, Pos(x = 0.0, y = 0.0))
    # Row 1 has no velocity: the query must report only rows 0 and 2.
    vs.set(0u, Vel(dx = 1.0, dy = 0.0))
    vs.set(2u, Vel(dx = 2.0, dy = 0.0))
    var q = ecs.Query2[Pos, Vel].create(ps, vs)
    var seen = 0
    var total = 0.0
    while true:
        let row = q.next() else:
            break
        total += unsafe: read(row.b).dx
        seen += 1
    expect_eq(seen, 2)
    expect(total == 3.0, "only rows 0 and 2 contributed")


@[test]
function test_query2_supports_early_exit() -> void:
    # The property `ecs.join` cannot express, and the reason every game wrote
    # its own loop.
    var ps = ct.ComponentTable[Pos].create()
    defer:
        ps.release()
    var vs = ct.ComponentTable[Vel].create()
    defer:
        vs.release()
    var i: uint = 0u
    while i < 10u:
        ps.set(i, Pos(x = float<-i, y = 0.0))
        vs.set(i, Vel(dx = 1.0, dy = 0.0))
        i += 1u
    var q = ecs.Query2[Pos, Vel].create(ps, vs)
    var seen = 0
    while true:
        let row = q.next() else:
            break
        seen += 1
        if seen == 3:
            break
    expect_eq(seen, 3)


@[test]
function test_query_rewinds() -> void:
    var t = ct.ComponentTable[Pos].create()
    defer:
        t.release()
    t.set(0u, Pos(x = 1.0, y = 0.0))
    t.set(1u, Pos(x = 2.0, y = 0.0))
    var q = ecs.Query1[Pos].create(t)
    var first = 0
    while true:
        let row = q.next() else:
            break
        first += 1
    # Exhausted: a further next returns none.
    expect(q.next() == Option[ecs.Row1[Pos]].none, "exhausted cursor stays exhausted")
    q.start()
    var second = 0
    while true:
        let row = q.next() else:
            break
        second += 1
    expect_eq(first, 2)
    expect_eq(second, 2)


@[test]
function test_query3_requires_all_three() -> void:
    var ps = ct.ComponentTable[Pos].create()
    defer:
        ps.release()
    var vs = ct.ComponentTable[Vel].create()
    defer:
        vs.release()
    var ts = ct.ComponentTable[Tag].create()
    defer:
        ts.release()
    ps.set(0u, Pos(x = 0.0, y = 0.0))
    ps.set(1u, Pos(x = 0.0, y = 0.0))
    vs.set(0u, Vel(dx = 0.0, dy = 0.0))
    vs.set(1u, Vel(dx = 0.0, dy = 0.0))
    ts.set(0u, Tag(alive = true))
    # Row 1 has no tag.
    var q = ecs.Query3[Pos, Vel, Tag].create(ps, vs, ts)
    var seen = 0
    while true:
        let row = q.next() else:
            break
        if unsafe: read(row.c).alive:
            seen += 1
    expect_eq(seen, 1)


@[test]
function test_query_mutates_through_the_row() -> void:
    var ps = ct.ComponentTable[Pos].create()
    defer:
        ps.release()
    var vs = ct.ComponentTable[Vel].create()
    defer:
        vs.release()
    ps.set(0u, Pos(x = 0.0, y = 0.0))
    vs.set(0u, Vel(dx = 5.0, dy = -2.0))
    var q = ecs.Query2[Pos, Vel].create(ps, vs)
    while true:
        let row = q.next() else:
            break
        unsafe:
            read(row.a).x += read(row.b).dx
            read(row.a).y += read(row.b).dy
    let p = ps.get(0u) else:
        expect(false, "row vanished")
        return
    unsafe:
        expect(read(p).x == 5.0, "x integrated")
        expect(read(p).y == -2.0, "y integrated")


@[test]
function test_world_spawn_destroy_recycles_the_slot() -> void:
    var w = world.World.create(4)
    defer:
        w.entities.release()
    let a = w.spawn()
    expect_eq(w.live_count(), 1)
    expect(w.is_alive(a), "spawned entity is alive")
    expect(w.destroy(a), "destroy succeeds")
    expect(not w.is_alive(a), "destroyed entity is dead")
    expect_eq(int<-w.destroyed, 1)
    # The slot is recycled, so a new spawn may reuse the index with a new
    # generation — a stale handle must not pass `is_alive`.
    let b = w.spawn()
    expect_eq(w.live_count(), 1)
    expect(not w.is_alive(a), "stale handle still rejected after reuse")
    expect(w.is_alive(b), "new handle is alive")
    # Double destroy of a stale handle is a no-op, not a crash.
    expect(not w.destroy(a), "double destroy reports false")


@[test]
function test_world_tables_are_released_by_the_game() -> void:
    # `World` owns only the allocator: a type-erased `release_all` needs a `Vec`
    # of differently-typed handles (`dyn`, which cannot be stored) or a generic
    # function as a value (not allowed, manual §13.7).  The game releases its own
    # tables, which this test pins so the contract is explicit.
    var w = world.World.create(8)
    var ps = ct.ComponentTable[Pos].create()
    var vs = ct.ComponentTable[Vel].create()
    ps.set(0u, Pos(x = 1.0, y = 2.0))
    vs.set(0u, Vel(dx = 3.0, dy = 4.0))
    expect_eq(int<-ps.count(), 1)
    expect_eq(int<-vs.count(), 1)
    ps.release()
    vs.release()
    w.release()
    expect_eq(int<-ps.count(), 0)
    expect_eq(int<-vs.count(), 0)
    expect_eq(int<-w.live_count(), 0)


@[test]
function test_world_frame_counter_advances() -> void:
    var w = world.World.create(2)
    defer:
        w.entities.release()
    expect_eq(int<-w.frame, 0)
    let first = w.begin_frame()
    let second = w.begin_frame()
    expect_eq(int<-first, 1)
    expect_eq(int<-second, 2)
    expect_eq(int<-w.frame, 2)
