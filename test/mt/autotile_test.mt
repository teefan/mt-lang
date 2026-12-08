## `std/render/autotile`: the neighbour mask and the variant name.
## Run via `mtc test test/mt/`.
##
## The mask is the whole module's state, so these pin its bit assignment, its
## border behaviour, and the name fallback.  A mask that numbered its bits the
## other way round would still produce sixteen distinct tiles — every count-based
## assertion would pass — and the edges would be on the wrong sides.
import std.render.autotile as autotile
import std.vec as vec

const WALL: int = 2
const FLOOR: int = 1

function wall_terrain() -> autotile.Terrain:
    let kinds: array[int, 1] = array[int, 1](WALL)
    return autotile.create(kinds.as_span(), "wall_")

# ── bits ──
@[test]
function test_bit_assignment_is_the_documented_one() -> void:
    ## The mapping is the module's contract with the sheet it draws from, so it is
    ## asserted rather than assumed.
    expect_eq(int<-autotile.MASK_NORTH, 1)
    expect_eq(int<-autotile.MASK_EAST, 2)
    expect_eq(int<-autotile.MASK_SOUTH, 4)
    expect_eq(int<-autotile.MASK_WEST, 8)
    expect_eq(autotile.MASK_COUNT, 16)

@[test]
function test_mask_from_each_direction() -> void:
    var t = wall_terrain()
    defer: t.release()
    # Only the north neighbour is a wall.
    expect_eq(int<-autotile.mask_from(ref_of(t), WALL, FLOOR, FLOOR, FLOOR), 1)
    expect_eq(int<-autotile.mask_from(ref_of(t), FLOOR, WALL, FLOOR, FLOOR), 2)
    expect_eq(int<-autotile.mask_from(ref_of(t), FLOOR, FLOOR, WALL, FLOOR), 4)
    expect_eq(int<-autotile.mask_from(ref_of(t), FLOOR, FLOOR, FLOOR, WALL), 8)

@[test]
function test_surrounded_and_isolated() -> void:
    var t = wall_terrain()
    defer: t.release()
    expect_eq(int<-autotile.mask_from(ref_of(t), WALL, WALL, WALL, WALL), 15, "surrounded")
    expect_eq(int<-autotile.mask_from(ref_of(t), FLOOR, FLOOR, FLOOR, FLOOR), 0, "isolated")
    expect_eq(int<-autotile.mask_from(ref_of(t), WALL, FLOOR, WALL, FLOOR), 5, "north + south")

@[test]
function test_a_disjoint_kind_does_not_join() -> void:
    ## The whole point of a kind set: a wall next to a floor is an edge, and a wall
    ## next to a *different* solid is also an edge.
    var t = wall_terrain()
    defer: t.release()
    expect(not t.is_kind(FLOOR), "floor is not this terrain")
    expect(t.is_kind(WALL), "wall is")
    expect_eq(int<-autotile.mask_from(ref_of(t), FLOOR, FLOOR, FLOOR, FLOOR), 0)

@[test]
function test_an_out_of_grid_neighbour_is_not_the_same_terrain() -> void:
    ## The tilemap returns `empty` outside the grid, so a border tile must draw its
    ## outer edge.  Passing the empty id is exactly that case.
    var t = wall_terrain()
    defer: t.release()
    expect_eq(int<-autotile.mask_from(ref_of(t), 0, WALL, WALL, 0), 2 + 4, "east and south only")

@[test]
function test_several_kinds_join_one_terrain() -> void:
    let kinds: array[int, 2] = array[int, 2](WALL, FLOOR)
    var ground = autotile.create(kinds.as_span(), "ground_")
    defer: ground.release()
    expect_eq(int<-autotile.mask_from(ref_of(ground), FLOOR, WALL, FLOOR, WALL), 15, "both kinds join")

# ── names ──
@[test]
function test_name_is_prefix_plus_mask_by_default() -> void:
    var t = wall_terrain()
    defer: t.release()
    expect_eq(t.name_for(0ub), "wall_0", "mask 0")
    expect_eq(t.name_for(15ub), "wall_15", "mask 15")
    expect_eq(t.name_for(5ub), "wall_5", "mask 5")

@[test]
function test_an_explicit_name_overrides_the_default() -> void:
    ## The escape hatch for a sheet that does not use the canonical order.
    var t = wall_terrain()
    defer: t.release()
    t.set_name(15ub, "wall_solid")
    expect_eq(t.name_for(15ub), "wall_solid", "override wins")
    expect_eq(t.name_for(14ub), "wall_14", "others keep the pattern")

@[test]
function test_has_reports_the_bits() -> void:
    let mask: ubyte = 3ub
    expect(autotile.has(mask, autotile.MASK_NORTH), "north set")
    expect(autotile.has(mask, autotile.MASK_EAST), "east set")
    expect(not autotile.has(mask, autotile.MASK_SOUTH), "south clear")
    expect(not autotile.has(mask, autotile.MASK_WEST), "west clear")
