## `std/render/autotile`: the neighbour mask and the variant name.
## Run via `mtc test test/mt/`.
##
## The mask is the whole module's state, so these pin its bit assignment, its
## border behaviour, and the name fallback.  A mask that numbered its bits the
## other way round would still produce sixteen distinct tiles — every count-based
## assertion would pass — and the edges would be on the wrong sides.
import std.raylib as rl
import std.render.atlas as atlas_mod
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


# ── name ownership ──
@[test]
function test_generated_names_outlive_the_format_temporary() -> void:
    ## Regression: `names` used to store a borrowed `str`, and the names this module
    ## generates come from `f"<prefix><i>"` — a temporary freed at the end of the
    ## statement.  Storing the view kept the freed buffer, which valgrind reported as
    ## an invalid read in `index_of` right after `load_art`.
    ##
    ## The test writes a name from a temporary, forces enough allocation to reuse the
    ## freed block, then looks the name up: with a borrowed view it reads garbage and
    ## the lookup fails.
    var atlas = atlas_mod.Atlas.create()
    defer: atlas.release()
    let slot = atlas.add_texture(zero[rl.Texture])
    var i = 0
    while i < 8:
        atlas.add_named(f"gen_#{i}", rl.Rectangle(x = float<-i, y = 0.0, width = 1.0, height = 1.0), slot)
        i += 1
    # Churn the allocator so a dangling pointer would be overwritten.
    var churn = 0
    while churn < 200:
        let scratch = f"gen_#{churn}"
        let _ = scratch.len
        churn += 1
    var found = 0
    var j = 0
    while j < 8:
        if atlas.index_of(f"gen_#{j}") == j:
            found += 1
        j += 1
    expect_eq(found, 8, "every generated name still resolves to its own entry")


# ── frame-table loading ──
@[test]
function test_frame_table_expands_into_named_rects() -> void:
    ## The loader half of `[build.atlas]`: a cooked table must produce exactly the
    ## names and rectangles `split_grid` would, or the packed and hand-registered
    ## paths diverge in what a name means.
    var atlas = atlas_mod.Atlas.create()
    defer: atlas.release()
    let table = "{\"columns\":2,\"rows\":2,\"cell_w\":16,\"cell_h\":16,\"inset\":0,\"prefix\":\"w_\"}"
    # A zero texture never resolves, but frame registration does not need it.
    let slot = atlas.add_texture(zero[rl.Texture])
    let count = atlas.load_frame_table(table, slot)
    expect_eq(count, 4, "four frames")
    let r = atlas.rect_for("w_3") else:
        expect(false, "w_3 exists")
        return
    expect_eq(r.x, 16.0, "column 1")
    expect_eq(r.y, 16.0, "row 1")
    expect_eq(r.width, 16.0)
    expect_eq(r.height, 16.0)


@[test]
function test_frame_table_inset_shrinks_every_frame() -> void:
    ## The inset branch is plumbed through the manifest and the loader; without
    ## this it is parsed and never exercised.
    var atlas = atlas_mod.Atlas.create()
    defer: atlas.release()
    let table = "{\"columns\":1,\"rows\":1,\"cell_w\":32,\"cell_h\":32,\"inset\":2,\"prefix\":\"i_\"}"
    let slot = atlas.add_texture(zero[rl.Texture])
    let _ = atlas.load_frame_table(table, slot)
    let r = atlas.rect_for("i_0") else:
        expect(false, "i_0 exists")
        return
    expect_eq(r.x, 2.0, "inset from the left")
    expect_eq(r.y, 2.0, "inset from the top")
    expect_eq(r.width, 28.0, "inset removes two pixels per side")
    expect_eq(r.height, 28.0)


@[test]
function test_frame_table_rejects_a_bad_table() -> void:
    var atlas = atlas_mod.Atlas.create()
    defer: atlas.release()
    let slot = atlas.add_texture(zero[rl.Texture])
    expect_eq(atlas.load_frame_table("not json", slot), 0, "garbage registers nothing")
    expect_eq(
        atlas.load_frame_table("{\"columns\":0,\"rows\":2,\"cell_w\":8,\"cell_h\":8,\"prefix\":\"x_\"}", slot),
        0,
        "a zero column count is rejected",
    )
