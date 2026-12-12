## `std/world/map_import`: Tiled JSON into a tile grid and spawn records.
## Run via `mtc test test/mt/`.
##
## The fixtures are real Tiled JSON (a map object with `layers`, a `tilelayer`
## whose `data` is global ids, and an `objectgroup`).  The importer's job is
## translation — gid to id, object corner to centre — so those are what the tests
## pin: a gid read as an id would still produce a plausible-looking grid.
import std.render.tilemap as tilemap
import std.world.map_import as map_import

const WALL_ID: int = 2
const RAMP_ID: int = 3
const GEM_KIND: int = 1


## Tiled's firstgid for our wall tile is 1, for the ramp 9.
function mappings() -> array[map_import.TileMapping, 2]:
    return array[map_import.TileMapping, 2](
        map_import.TileMapping(gid = 1, id = WALL_ID),
        map_import.TileMapping(gid = 9, id = RAMP_ID),
    )


## Only an object named `gem` spawns; anything else is decoration.
function kind_for(name: str) -> int:
    if name.len == 3 and name.byte_at(0) == 103 and name.byte_at(1) == 101 and name.byte_at(2) == 109:
        return GEM_KIND
    return -1

## A 4x3 map: a wall at (0, 0) and a ramp at (2, 1), the rest empty, plus two
## objects — one gem and one decoration.
const FIXTURE: str = "{\"width\":4,\"height\":3,\"layers\":[{\"type\":\"tilelayer\",\"data\":[1,0,0,0,0,0,9,0,0,0,0,0]},{\"type\":\"objectgroup\",\"objects\":[{\"name\":\"gem\",\"x\":64,\"y\":32,\"width\":16,\"height\":16},{\"name\":\"rock\",\"x\":10,\"y\":10}]}]}"


# ── parsing ──
@[test]
function test_parses_the_grid_and_translates_gids() -> void:
    let maps = mappings()
    let result = map_import.parse_map(FIXTURE, maps.as_span(), kind_for)
    var map = result else:
        expect(false, "the fixture must parse")
        return
    defer:
        map.release()
    expect_eq(map.width, 4)
    expect_eq(map.height, 3)
    expect_eq(map.cells, 12, "the whole layer was read, not a prefix")
    expect_eq(map.unknown, 0, "every gid was in the table")
    let w = map.tiles.get(0) else:
        expect(false, "cell 0 exists")
        return
    expect_eq(unsafe: read(w), WALL_ID, "gid 1 maps to the wall id, not to 1")
    let r = map.tiles.get(6) else:
        expect(false, "cell 6 exists")
        return
    expect_eq(unsafe: read(r), RAMP_ID, "gid 9 maps to the ramp id")
    let empty = map.tiles.get(1) else:
        expect(false, "cell 1 exists")
        return
    expect_eq(unsafe: read(empty), 0, "gid 0 is empty")


@[test]
function test_an_unknown_gid_is_counted_and_blank() -> void:
    ## A tile the mapping does not know must not become a wrong tile: it becomes
    ## empty and is counted, which is what lets a caller notice.
    let text = "{\"width\":2,\"height\":1,\"layers\":[{\"type\":\"tilelayer\",\"data\":[77,1]}]}"
    let maps = mappings()
    let result = map_import.parse_map(text, maps.as_span(), kind_for)
    var map = result else:
        expect(false, "parses")
        return
    defer:
        map.release()
    expect_eq(map.unknown, 1, "one gid was unknown")
    let first = map.tiles.get(0) else:
        expect(false, "cell 0")
        return
    expect_eq(unsafe: read(first), 0, "the unknown cell is empty")


@[test]
function test_objects_become_spawn_records_centred() -> void:
    ## Tiled gives an object's top-left; a `Spawn` wants the centre.  A 16x16 gem
    ## at (64, 32) is therefore at (72, 40) — the adjustment every level would
    ## otherwise repeat.
    let maps = mappings()
    let result = map_import.parse_map(FIXTURE, maps.as_span(), kind_for)
    var map = result else:
        expect(false, "parses")
        return
    defer:
        map.release()
    expect_eq(map.spawns.len(), 1, "only the gem spawned, not the decoration")
    let record = map.spawns.at(0) else:
        expect(false, "one record")
        return
    expect_eq(record.kind, GEM_KIND)
    expect_eq(record.x, 72.0, "x is the centre")
    expect_eq(record.y, 40.0, "y is the centre")


@[test]
function test_a_point_object_keeps_its_position() -> void:
    ## An object with no width/height is a point; adding half of zero must be a
    ## no-op rather than shifting it.
    let text = "{\"width\":2,\"height\":2,\"layers\":[{\"type\":\"tilelayer\",\"data\":[0,0,0,0]},{\"type\":\"objectgroup\",\"objects\":[{\"name\":\"gem\",\"x\":5,\"y\":7}]}]}"
    let maps = mappings()
    let result = map_import.parse_map(text, maps.as_span(), kind_for)
    var map = result else:
        expect(false, "parses")
        return
    defer:
        map.release()
    let record = map.spawns.at(0) else:
        expect(false, "one record")
        return
    expect_eq(record.x, 5.0)
    expect_eq(record.y, 7.0)


# ── errors ──
@[test]
function test_malformed_json_is_reported() -> void:
    let maps = mappings()
    match map_import.parse_map("{not json", maps.as_span(), kind_for):
        Result.success:
            expect(false, "garbage must not parse")
        Result.failure as err:
            expect(err.error == map_import.ImportError.malformed, "reported as malformed")


@[test]
function test_a_json_value_that_is_not_a_map_is_rejected() -> void:
    let maps = mappings()
    match map_import.parse_map("{\"hello\":1}", maps.as_span(), kind_for):
        Result.success:
            expect(false, "a map needs a width")
        Result.failure as err:
            expect(err.error == map_import.ImportError.not_a_map, "reported as not a map")


@[test]
function test_a_map_with_no_tile_layer_is_rejected() -> void:
    let maps = mappings()
    match map_import.parse_map("{\"width\":2,\"height\":2,\"layers\":[]}", maps.as_span(), kind_for):
        Result.success:
            expect(false, "a map needs a tile layer")
        Result.failure as err:
            expect(err.error == map_import.ImportError.not_a_map, "reported as not a map")


# ── into a layer ──
@[test]
function test_blit_into_writes_the_grid() -> void:
    let maps = mappings()
    let result = map_import.parse_map(FIXTURE, maps.as_span(), kind_for)
    var map = result else:
        expect(false, "parses")
        return
    defer:
        map.release()
    var layer = tilemap.Layer.create(4, 3)
    defer:
        layer.release()
    let written = map.blit_into(ref_of(layer))
    expect_eq(written, 12, "every cell written")
    expect_eq(layer.at(0, 0), WALL_ID, "the wall landed at the origin")
    expect_eq(layer.at(2, 1), RAMP_ID, "the ramp landed at column 2, row 1")
    expect_eq(layer.at(3, 2), 0, "an empty cell stays empty")


@[test]
function test_blit_into_a_smaller_layer_writes_only_what_fits() -> void:
    ## A layer the caller sized wrong must not be resized underneath it: a resize
    ## would silently discard whatever was already there.
    let maps = mappings()
    let result = map_import.parse_map(FIXTURE, maps.as_span(), kind_for)
    var map = result else:
        expect(false, "parses")
        return
    defer:
        map.release()
    var layer = tilemap.Layer.create(2, 1)
    defer:
        layer.release()
    let written = map.blit_into(ref_of(layer))
    expect_eq(written, 2, "only the two cells that fit")
    expect_eq(layer.at(0, 0), WALL_ID)
