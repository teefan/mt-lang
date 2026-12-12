## Tile-grid navigation: cardinal paths, detours, and the corridor-close case.
## Run via `mtc test test/mt/`.
import std.motion.nav as nav


## 7x5, all walkable except column x=3 rows 1..4: the only crossing is row 0.
function build_corridor() -> nav.NavGrid:
    var grid = nav.create(7, 5)
    var i = 0
    while i < 35:
        grid.set_walkable(i % 7, i / 7, true)
        i += 1
    var y = 1
    while y < 5:
        grid.set_walkable(3, y, false)
        y += 1
    grid.build()
    return grid


@[test]
function test_path_detours_through_the_open_row() -> void:
    var grid = build_corridor()
    defer:
        grid.release()
    var path = grid.find_path(0, 2, 6, 2)
    defer:
        path.release()
    expect(path.found, "a path exists around the blocked column")
    # Direct line is 6 steps (7 cells); the detour must go up to row 0 and back.
    expect_eq(path.len(), 11)
    let first = path.at(0) else:
        expect(false, "start cell missing")
    let last = path.at(path.len() - 1) else:
        expect(false, "goal cell missing")
    expect_eq(first.x, 0)
    expect_eq(first.y, 2)
    expect_eq(last.x, 6)
    expect_eq(last.y, 2)
    # Every cell of the route is walkable: the test is the bridge, not just the
    # endpoint arithmetic.
    var i = 0
    while i < path.len():
        let cell = path.at(i) else:
            expect(false, "path cell missing")
        expect(grid.is_walkable(cell.x, cell.y), "path cell is walkable")
        i += 1


@[test]
function test_cardinal_only_path_has_no_diagonals() -> void:
    var grid = nav.create(3, 3)
    defer:
        grid.release()
    var i = 0
    while i < 9:
        grid.set_walkable(i % 3, i / 3, true)
        i += 1
    grid.build()
    var path = grid.find_path(0, 0, 2, 2)
    defer:
        path.release()
    expect(path.found, "corner to corner")
    expect_eq(path.len(), 5, "two steps each way, not a diagonal")
    let first = path.at(0) else:
        expect(false, "start")
    let last = path.at(path.len() - 1) else:
        expect(false, "goal")
    expect_eq(first.x, 0)
    expect_eq(first.y, 0)
    expect_eq(last.x, 2)
    expect_eq(last.y, 2)


@[test]
function test_closing_the_corridor_makes_the_goal_unreachable() -> void:
    var grid = build_corridor()
    defer:
        grid.release()
    # The same route exists before the close, so the failure below is the close.
    var open_path = grid.find_path(0, 2, 6, 2)
    expect(open_path.found, "open corridor")
    open_path.release()
    grid.set_walkable(3, 0, false)
    grid.build()
    var closed_path = grid.find_path(0, 2, 6, 2)
    defer:
        closed_path.release()
    expect(not closed_path.found, "no path through a closed corridor")
    expect_eq(closed_path.len(), 0)


@[test]
function test_blocked_endpoint_is_not_snapped() -> void:
    var grid = build_corridor()
    defer:
        grid.release()
    grid.set_walkable(0, 2, false)
    grid.build()
    var path = grid.find_path(0, 2, 6, 2)
    defer:
        path.release()
    expect(not path.found, "a blocked start is not moved to a nearby cell")


@[test]
function test_unbuilt_and_equal_endpoints() -> void:
    var unbuilt = nav.create(4, 4)
    defer:
        unbuilt.release()
    var missing = unbuilt.find_path(0, 0, 3, 3)
    expect(not missing.found, "an unbuilt grid has no route")
    missing.release()

    var grid = nav.create(4, 4)
    defer:
        grid.release()
    var i = 0
    while i < 16:
        grid.set_walkable(i % 4, i / 4, true)
        i += 1
    grid.build()
    var same = grid.find_path(1, 1, 1, 1)
    defer:
        same.release()
    expect(same.found, "a cell reaches itself")
    expect_eq(same.len(), 1)
    let only = same.at(0) else:
        expect(false, "single cell")
    expect_eq(only.x, 1)
    expect_eq(only.y, 1)
