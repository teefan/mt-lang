import std.entity as entity


@[test]
function test_entity_generation_and_reuse() -> void:
    var allocator = entity.EntityAllocator.create()
    defer: allocator.release()

    let first = allocator.spawn()
    let second = allocator.spawn()
    expect_eq(allocator.count(), 2)
    expect(allocator.is_alive(first))
    expect(allocator.is_alive(second))
    expect(allocator.destroy(first))
    expect(not allocator.is_alive(first))
    expect_eq(allocator.count(), 1)

    let reused = allocator.spawn()
    expect_eq(reused.index, first.index)
    expect(reused.generation != first.generation)
    expect(allocator.is_alive(reused))
    expect(not allocator.is_alive(first))
    expect(not allocator.destroy(first))
    expect(allocator.destroy(reused))
    expect_eq(allocator.count(), 1)
