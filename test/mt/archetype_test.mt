import std.archetype as archetype
import std.entity as entity


struct Health:
    value: int


var health_total: int = 0

function add_health(owner: entity.Entity, value: ptr[Health]) -> void:
    let _ = owner
    unsafe:
        health_total += read(value).value


@[test]
function test_archetype_add_get_remove() -> void:
    var store = archetype.Archetype[Health].create()
    defer: store.release()
    let a = entity.Entity(index = 1u, generation = 0u)
    let b = entity.Entity(index = 2u, generation = 0u)
    store.add(a, Health(value = 10))
    store.add(b, Health(value = 20))
    expect_eq(store.count(), 2)
    let value = store.get(a) else:
        expect(false, "health present")
        return
    expect_eq(unsafe: read(value).value, 10)
    health_total = 0
    store.for_each(add_health)
    expect_eq(health_total, 30)
    let removed = store.remove(a) else:
        expect(false, "remove")
        return
    expect_eq(removed.value, 10)
    expect_eq(store.count(), 1)
    expect(store.get(a) == null)


@[test]
function test_archetype_generation_match() -> void:
    var store = archetype.Archetype[int].create()
    defer: store.release()
    store.add(entity.Entity(index = 1u, generation = 2u), 7)
    expect(store.get(entity.Entity(index = 1u, generation = 1u)) == null)
    let value = store.get(entity.Entity(index = 1u, generation = 2u)) else:
        expect(false, "generation match")
        return
    expect_eq(unsafe: read(value), 7)
