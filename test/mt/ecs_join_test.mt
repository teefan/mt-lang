import std.component_table as component_table
import std.ecs as ecs

var join_total: int = 0


function add_join(index: uint, position: ptr[int], velocity: ptr[int]) -> void:
    let _ = index
    unsafe:
        join_total += read(position) + read(velocity)


function add_join3(index: uint, a: ptr[int], b: ptr[int], c: ptr[int]) -> void:
    let _ = index
    unsafe:
        join_total += read(a) + read(b) + read(c)


@[test]
function test_join_two_component_tables() -> void:
    var positions = component_table.ComponentTable[int].create()
    defer: positions.release()
    var velocities = component_table.ComponentTable[int].create()
    defer: velocities.release()
    positions.set(1, 10)
    positions.set(2, 20)
    velocities.set(1, 3)
    velocities.set(3, 7)
    join_total = 0
    ecs.join[int, int](ref_of(positions), ref_of(velocities), add_join)
    expect_eq(join_total, 13)


@[test]
function test_join_three_component_tables() -> void:
    var a = component_table.ComponentTable[int].create()
    defer: a.release()
    var b = component_table.ComponentTable[int].create()
    defer: b.release()
    var c = component_table.ComponentTable[int].create()
    defer: c.release()
    a.set(0, 1)
    b.set(0, 2)
    c.set(0, 3)
    join_total = 0
    ecs.join3[int, int, int](ref_of(a), ref_of(b), ref_of(c), add_join3)
    expect_eq(join_total, 6)
