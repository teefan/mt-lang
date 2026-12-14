import std.component_table as component_table

var component_total: int = 0


function add_component(index: uint, value: ptr[int]) -> void:
    let _ = index
    unsafe:
        component_total += read(value)


struct Position:
    x: int
    y: int


@[test]
function test_component_table_set_get_remove() -> void:
    var table = component_table.ComponentTable[int].create()
    defer: table.release()
    expect(not table.has(2))
    table.set(2, 42)
    expect(table.has(2))
    expect_eq(table.count(), 1)
    let value = table.get(2) else:
        expect(false, "value present")
        return
    expect_eq(unsafe: read(value), 42)
    expect(table.remove(2))
    expect(not table.has(2))
    expect_eq(table.count(), 0)
    expect(not table.remove(2))


@[test]
function test_component_table_struct_values() -> void:
    var table = component_table.ComponentTable[Position].create()
    defer: table.release()
    table.set(0, Position(x = 3, y = 4))
    let value = table.get(0) else:
        expect(false, "position present")
        return
    expect_eq(unsafe: read(value).x, 3)
    expect_eq(unsafe: read(value).y, 4)


@[test]
function test_component_table_iterates_only_present_rows() -> void:
    var table = component_table.ComponentTable[int].create()
    defer: table.release()
    table.set(1, 10)
    table.set(4, 40)
    component_total = 0
    table.for_each(add_component)
    expect_eq(component_total, 50)
    let first = table.next_present(0) else:
        expect(false, "first present")
        return
    expect_eq(first, 1)
    let second = table.next_present(first + 1) else:
        expect(false, "second present")
        return
    expect_eq(second, 4)
    expect(table.next_present(5).is_none())


@[test]
function test_component_table_release_clears_count() -> void:
    var table = component_table.ComponentTable[int].create()
    table.set(3, 30)
    expect_eq(table.count(), 1)
    table.release()
    expect_eq(table.count(), 0)
