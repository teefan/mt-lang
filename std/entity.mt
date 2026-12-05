## Generational entity handles and a reusable free list.
##
## Component storage is built on these handles; stale handles are rejected
## after destroy because the generation advances on reuse.

import std.vec as vec


public struct Entity:
    index: uint
    generation: uint


public struct EntityAllocator:
    generations: vec.Vec[uint]
    alive: vec.Vec[bool]
    free: vec.Vec[uint]
    live_count: ptr_uint


extending EntityAllocator:
    public static function create() -> EntityAllocator:
        return EntityAllocator(
            generations = vec.Vec[uint].create(),
            alive = vec.Vec[bool].create(),
            free = vec.Vec[uint].create(),
            live_count = 0
        )


    public editable function spawn() -> Entity:
        var index: uint = 0
        match this.free.pop():
            Option.some as payload:
                index = payload.value
            Option.none:
                index = uint<-this.generations.len()
                this.generations.push(0u)
                this.alive.push(false)
        let alive_ptr = this.alive.get(index) else:
            return Entity(index = index, generation = 0u)
        unsafe: read(alive_ptr) = true
        let generation_ptr = this.generations.get(index) else:
            return Entity(index = index, generation = 0u)
        let generation = unsafe: read(generation_ptr)
        this.live_count += 1
        return Entity(index = index, generation = generation)


    public function is_alive(entity: Entity) -> bool:
        if ptr_uint<-entity.index >= this.alive.len():
            return false
        let alive_ptr = this.alive.get(ptr_uint<-entity.index) else:
            return false
        let generation_ptr = this.generations.get(ptr_uint<-entity.index) else:
            return false
        return unsafe: read(alive_ptr) and read(generation_ptr) == entity.generation


    public editable function destroy(entity: Entity) -> bool:
        if not this.is_alive(entity):
            return false
        let alive_ptr = this.alive.get(ptr_uint<-entity.index) else:
            return false
        let generation_ptr = this.generations.get(ptr_uint<-entity.index) else:
            return false
        unsafe:
            read(alive_ptr) = false
            let next_generation = read(generation_ptr) + 1u
            read(generation_ptr) = next_generation
        this.free.push(entity.index)
        this.live_count -= 1
        return true


    public function count() -> ptr_uint:
        return this.live_count


    public editable function release() -> void:
        this.generations.release()
        this.alive.release()
        this.free.release()
