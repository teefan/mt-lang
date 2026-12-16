import std.engine.handle as handle


@[test]
function test_handle_pack_and_masks() -> void:
    let h = handle.Handle[int].from_parts(0x12345678u, 0x00ABCDEFu, 0x7ub)
    expect_eq(h.index(), 0x12345678u)
    expect_eq(h.generation(), 0x00ABCDEFu)
    expect_eq(h.tag(), 0x7ub)
    expect(h.is_valid())
    expect(h.raw_id() != 0)

    let invalid = handle.Handle[int].invalid()
    expect(not invalid.is_valid())
    expect(invalid.raw_id() == 0)

    let zero_gen = handle.Handle[int].from_parts(1u, 0u, 0ub)
    expect(not zero_gen.is_valid())

    let masked = handle.Handle[int].from_parts(2u, 0xFFABCDEFu, 1ub)
    expect_eq(masked.generation(), 0x00ABCDEFu)

    let tagged = handle.Handle[int].from_parts(1u, 1u, 0xABub)
    expect_eq(tagged.index(), 1u)
    expect_eq(tagged.generation(), 1u)
    expect_eq(tagged.tag(), 0xABub)

    let untagged = handle.Handle[int].from_parts(3u, 4u)
    expect_eq(untagged.tag(), 0ub)


@[test]
function test_slot_map_insert_get_set_remove() -> void:
    var map = handle.SlotMap[int].create(1ub)
    defer: map.release()

    expect(map.is_empty())
    expect_eq(map.len(), 0)

    let a = map.insert(10)
    let b = map.insert(20)
    expect_eq(map.len(), 2)
    expect_eq(map.slot_count(), 2)
    expect_eq(a.index(), 0u)
    expect_eq(b.index(), 1u)
    expect_eq(a.generation(), 1u)
    expect_eq(a.tag(), 1ub)

    let pa = map.get(a) else:
        expect(false, "expected slot a")
        return
    unsafe:
        expect_eq(read(pa), 10)
        read(pa) = 11
    expect_eq(map.at(a).unwrap(), 11)

    expect(map.set(a, 12))
    expect_eq(map.at(a).unwrap(), 12)

    let removed = map.remove(a)
    expect(removed.is_some())
    expect_eq(removed.unwrap(), 12)
    expect_eq(map.len(), 1)
    expect(map.get(a) == null)
    expect(not map.contains(a))
    expect(not map.set(a, 5))
    expect(map.remove(a).is_none())
    expect_eq(map.at(b).unwrap(), 20)


@[test]
function test_slot_map_reuses_slot_with_new_generation() -> void:
    var map = handle.SlotMap[int].create()
    defer: map.release()

    let a = map.insert(1)
    let b = map.insert(2)
    let _ = map.remove(a)
    let c = map.insert(3)

    expect_eq(c.index(), 0u)
    expect_eq(c.generation(), 2u)
    expect(map.get(a) == null)
    expect(map.get(b) != null)
    expect_eq(map.at(c).unwrap(), 3)
    expect_eq(map.len(), 2)


@[test]
function test_slot_map_rejects_tag_mismatch() -> void:
    var first = handle.SlotMap[int].create(1ub)
    defer: first.release()
    var second = handle.SlotMap[int].create(2ub)
    defer: second.release()

    let first_handle = first.insert(7)
    let second_handle = second.insert(8)
    expect(first.get(first_handle) != null)
    expect(first.get(second_handle) == null)
    expect(second.get(first_handle) == null)
    expect(second.get(second_handle) != null)


@[test]
function test_slot_map_clear_invalidates_handles() -> void:
    var map = handle.SlotMap[int].create()
    defer: map.release()

    let a = map.insert(5)
    let b = map.insert(6)
    map.clear()
    expect_eq(map.len(), 0)
    expect(map.is_empty())
    expect_eq(map.slot_count(), 2)
    expect(map.get(a) == null)
    expect(map.get(b) == null)

    let c = map.insert(7)
    expect_eq(c.index(), 0u)
    expect_eq(c.generation(), 2u)
    expect_eq(map.at(c).unwrap(), 7)


@[test]
function test_slot_map_generation_wrap_skips_zero() -> void:
    var map = handle.SlotMap[int].create()
    defer: map.release()

    let _ = map.insert(1)
    let generation_ptr = map.generations.get(0) else:
        expect(false, "missing generation slot")
        return
    unsafe:
        read(generation_ptr) = 0xFFFFFFu

    let max_handle = handle.Handle[int].from_parts(0u, 0xFFFFFFu, 0ub)
    expect(map.remove(max_handle).is_some())
    let next = map.insert(2)
    expect_eq(next.index(), 0u)
    expect_eq(next.generation(), 1u)
    expect(map.at(next).unwrap() == 2)


@[test]
function test_slot_map_with_capacity() -> void:
    var map = handle.SlotMap[int].with_capacity(8, 3ub)
    defer: map.release()

    expect_eq(map.slot_count(), 0)
    expect_eq(map.len(), 0)
    let h = map.insert(99)
    expect_eq(h.tag(), 3ub)
    expect_eq(map.at(h).unwrap(), 99)
