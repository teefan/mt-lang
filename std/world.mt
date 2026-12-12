## The shared spine of a game's state: entity allocation and a frame counter.
##
## All three shipped 2D games hand-wrote this bundle, and all three wrote the
## same parts: an `EntityAllocator` and a `frame: int` that two of them
## incremented without ever reading.  This module owns those two.
##
## **What it deliberately does not own.**  The component tables.  An audit of the
## three games found 11 of 19 `World` fields belong to exactly one game
## (`bricks`, `circles`, `gems`, `textures`, …), so a shared struct parameterised
## over component types would be a union with a dead-field tax on every game.
## `World` carries the allocator and the clock; a game keeps its tables beside it
## and releases them itself:
##
##   struct Game:
##       world: world.World
##       positions: ct.ComponentTable[Pos]
##
##   var g = Game(world = world.World.create(256), positions = ...)
##   defer:
##       g.positions.release()
##       g.world.release()
##
## An earlier design registered tables with a type-erased release thunk so a
## single `release_all` could free them.  That cannot work in this language: a
## `Vec` of differently-typed handles needs `dyn` (which cannot be stored), and a
## generic function's bare name is not a value (manual §13.7).  Two explicit
## `release` calls are simpler and legal.
##
## **Destroy is two-phase on purpose.**  `destroy(entity)` only retires the
## entity slot; it cannot know which tables a game attached, and guessing would
## either leak rows or free another game's data.  A game drops its own rows with
## its own `remove_actor`, then calls `destroy` to recycle the slot.  Doing it in
## that order matters: a table row removed after the slot is recycled could be
## re-spawned into and then removed by a stale handle.
import std.entity as ent

public struct World:
    entities: ent.EntityAllocator
    frame: long
    destroyed: ptr_uint


## Monotonic simulation-step counter.  Bumped by `begin_frame`; a game reads
## it for timers that must be frame-indexed rather than time-indexed.
## Retired slots, for observability and for a gate to assert on.
extending World:
    public static function create(capacity: ptr_uint) -> World:
        ## `capacity` is accepted for symmetry with the tables' `create`; the
        ## allocator grows on demand (it has no `reserve`), and a game's tables are
        ## the ones worth sizing up front.
        let _ = capacity
        return World(entities = ent.EntityAllocator.create(), frame = 0, destroyed = 0)

    public editable function release() -> void:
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

    public function destroyed_count() -> ptr_uint:
        ## Slots retired since creation.  A gate asserts on this rather than
        ## reaching into the allocator, and `destroy` of a stale handle does not
        ## bump it (that call returns false and leaves the counter alone).
        return this.destroyed

    public editable function begin_frame() -> long:
        ## Advance the frame counter.  Returns the new value, so a system can read it
        ## without a second accessor.
        this.frame += 1
        return this.frame
