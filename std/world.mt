## The shared spine of a game's state: entity allocation, a frame counter, and
## the destroy bookkeeping a table-per-component world needs.
##
## All three shipped 2D games hand-wrote this bundle, and all three wrote the
## same three parts: an `EntityAllocator`, a `frame: int` that two of them
## incremented without ever reading, and a per-game destroy helper that dropped
## rows from each table by hand.  This module owns the first two and gives the
## third one place to live.
##
## **What it deliberately does not own.**  The component tables.  An audit of the
## three games found 11 of 19 `World` fields belong to exactly one game
## (`bricks`, `circles`, `gems`, `textures`, …), so a shared struct parameterised
## over component types would be a union with a dead-field tax on every game.
## `World` carries the allocator and the clock; a game keeps its tables beside
## it and registers them once for teardown:
##
##   struct Game:
##       world: world.World
##       positions: ct.ComponentTable[Pos]
##       velocities: ct.ComponentTable[Vel]
##
##   var g = Game(world = world.World.create(256), positions = ..., velocities = ...)
##   g.world.reserve_table(ptr_of(g.positions))
##   defer: g.world.release_all()
##
## **Destroy is two-phase on purpose.**  `destroy(entity)` only retires the
## entity slot; it cannot know which tables a game attached, and guessing would
## either leak rows or free another game's data.  A game drops its own rows with
## its own `remove_actor`, then calls `destroy` to recycle the slot.  Doing it in
## that order matters: a table row removed after the slot is recycled could be
## re-spawned into and then removed by a stale handle.
import std.component_table as component_table
import std.entity as ent
import std.vec as vec

## A registered table, released as a unit.  Type-erased to `ptr[void]` plus a
## release thunk, because a `Vec` of differently-typed tables is not expressible
## (`dyn` cannot be stored) and a fixed array would need one slot per table type
## at compile time.
public struct TableHandle:
    table: ptr[void]
    release_fn: fn(table: ptr[void]) -> void

public struct World:
    entities: ent.EntityAllocator
    frame: long
    destroyed: ptr_uint
    tables: vec.Vec[TableHandle]

## Monotonic simulation-step counter.  Bumped by `begin_frame`; a game reads
## it for timers that must be frame-indexed rather than time-indexed.
## Retired slots, for observability and for a gate to assert on.
extending World:
    public static function create(capacity: ptr_uint) -> World:
        ## `capacity` is the expected simultaneous entity count.  Reserving up front
        ## keeps the allocator's three vectors from growing mid-pass, which is the
        ## same hazard `ComponentTable.reserve` exists for.
        var w = World(entities = ent.EntityAllocator.create(), frame = 0, destroyed = 0, tables = vec.Vec[TableHandle].create())
        unsafe: read(ptr_of(w.tables)).reserve(capacity)
        return w

    public editable function reserve_table[T](table: ref[component_table.ComponentTable[T]]) -> void:
        ## Register a table for `release_all`.  Call once per table at setup.
        ##
        ## The thunk is monomorphized at the call site, so `ptr_of(table)` reaches
        ## the right `ComponentTable[T].release` without the world knowing `T`.
        this.tables.push(TableHandle(table = ptr[void]<-ptr_of(table), release_fn = release_component_table[T]))

    public editable function release_all() -> void:
        ## Release every registered table and the allocator.  The game's own
        ## `release` is then just `world.release_all()` plus whatever non-table
        ## resources it owns (textures, sounds).
        var i: ptr_uint = 0
        while i < this.tables.len():
            let handle = this.tables.get(i) else:
                break
            unsafe:
                let h = read(handle)
                h.release_fn(h.table)
            i += 1
        this.tables.release()
        this.entities.release()

    public editable function spawn() -> ent.Entity:
        ## Allocate a slot.  The caller attaches its rows.
        return this.entities.spawn()

    public editable function destroy(entity: ent.Entity) -> bool:
        ## Retire a slot so its index can be reused with a new generation.
        ##
        ## The caller must have dropped its own rows first (`remove_actor`); this
        ## only recycles the entity slot.  Returns false for a stale or already-dead
        ## handle, which is what makes double-destroy safe to call.
        if not this.entities.destroy(entity):
            return false
        this.destroyed += 1
        return true

    public function is_alive(entity: ent.Entity) -> bool:
        return this.entities.is_alive(entity)

    public function live_count() -> ptr_uint:
        return this.entities.live_count

    public editable function begin_frame() -> long:
        ## Advance the frame counter.  Returns the new value, so a system can read
        ## it without a second accessor.
        this.frame += 1
        return this.frame

## The type-erased release thunk.  `World.reserve_table` stores this for each
## table type; the cast back to `ComponentTable[T]` is sound because the handle
## was created from that exact type.
function release_component_table[T](table: ptr[void]) -> void:
    unsafe:
        let typed = ptr[component_table.ComponentTable[T]]<-table
        read(typed).release()
