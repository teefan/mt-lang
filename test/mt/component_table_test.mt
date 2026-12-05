import std.component_table as component_table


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
