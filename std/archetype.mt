## Dense single-component storage for entity handles.
##
## An archetype keeps entities and components in parallel arrays for compact
## iteration. It performs no hidden component destruction: remove() transfers
## the component to the caller.

import std.entity as entity
import std.vec as vec


public struct Archetype[T]:
    entities: vec.Vec[entity.Entity]
    components: vec.Vec[T]


extending Archetype[T]:
    public static function create() -> Archetype[T]:
        return Archetype[T](
            entities = vec.Vec[entity.Entity].create(),
            components = vec.Vec[T].create()
        )


    public editable function add(owner: entity.Entity, value: T) -> void:
        this.entities.push(owner)
        this.components.push(value)


    public function count() -> ptr_uint:
        return this.entities.len()


    public editable function remove(owner: entity.Entity) -> Option[T]:
        var i: ptr_uint = 0
        while i < this.entities.len():
            let entity_ptr = this.entities.get(i) else:
                break
            let current = unsafe: read(entity_ptr)
            if current.index == owner.index and current.generation == owner.generation:
                let removed_entities = this.entities.swap_remove(i) else:
                    return Option[T].none
                let _ = removed_entities
                return this.components.swap_remove(i)
            i += 1
        return Option[T].none


    public function get(owner: entity.Entity) -> ptr[T]?:
        var i: ptr_uint = 0
        while i < this.entities.len():
            let entity_ptr = this.entities.get(i) else:
                return null
            let current = unsafe: read(entity_ptr)
            if current.index == owner.index and current.generation == owner.generation:
                return this.components.get(i)
            i += 1
        return null


    public function for_each(visit: fn(owner: entity.Entity, value: ptr[T]) -> void) -> void:
        var i: ptr_uint = 0
        while i < this.entities.len():
            let entity_ptr = this.entities.get(i) else:
                break
            let value_ptr = this.components.get(i) else:
                break
            visit(unsafe: read(entity_ptr), value_ptr)
            i += 1


    public editable function release() -> void:
        this.entities.release()
        this.components.release()
