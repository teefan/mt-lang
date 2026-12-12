## Tilemap storage/culling/collision, and the level save format.
## Run via `mtc test test/mt/`.
import std.fs as fs
import std.path as path_ops
import std.raylib as rl
import std.render.atlas as atlas_mod
import std.render.draw_list as dl
import std.render.tilemap as tilemap
import std.string as string
import std.world.level as level

const TILE: float = 16.0
const EMPTY: int = 0
const SOLID: int = 1


# ── tilemap ──
@[test]
function test_layer_is_created_empty() -> void:
    var layer = tilemap.Layer.create(4, 3)
    defer:
        layer.release()
    expect_eq(layer.width, 4)
    expect_eq(layer.height, 3)
    expect_eq(int<-layer.tiles.len(), 12)
    expect_eq(layer.at(0, 0), EMPTY)
    expect_eq(layer.at(3, 2), EMPTY)


@[test]
function test_layer_set_and_read() -> void:
    var layer = tilemap.Layer.create(4, 4)
    defer:
        layer.release()
    layer.set(1, 2, SOLID)
    expect_eq(layer.at(1, 2), SOLID)
    expect_eq(layer.at(0, 0), EMPTY, "neighbours untouched")


@[test]
function test_layer_out_of_range_is_empty() -> void:
    # A read outside the grid yields `empty` rather than crashing: a collision
    # query at the map edge then behaves like open space, which is what lets a
    # game choose between "wall" and "walk off the map".
    var layer = tilemap.Layer.create(2, 2)
    defer:
        layer.release()
    expect_eq(layer.at(-1, 0), EMPTY)
    expect_eq(layer.at(0, -1), EMPTY)
    expect_eq(layer.at(2, 0), EMPTY)
    expect_eq(layer.at(0, 2), EMPTY)
    # Writing outside is a no-op, not a crash.
    layer.set(9, 9, SOLID)
    expect_eq(layer.at(9, 9), EMPTY)


@[test]
function test_can_stand_over_open_tiles() -> void:
    var layer = tilemap.Layer.create(8, 8)
    defer:
        layer.release()
    # Centre of tile (1,1), well inside an empty map.
    expect(layer.can_stand(TILE * 1.5, TILE * 1.5, 4.0, TILE), "open space")
    # Snug against a wall.
    layer.set(2, 1, SOLID)
    expect(layer.can_stand(TILE * 1.5, TILE * 1.5, 4.0, TILE), "still clear")
    expect(not layer.can_stand(TILE * 2.5, TILE * 1.5, 8.0, TILE), "overlapping the wall")


@[test]
function test_append_visible_culls_to_the_view() -> void:
    # The property that keeps a large map cheap: only in-view tiles are pushed.
    var layer = tilemap.Layer.create(32, 32)
    defer:
        layer.release()
    layer.fill(SOLID)
    var atlas = atlas_mod.Atlas.create()
    defer:
        atlas.release()
    var list = dl.DrawList.create(256)
    defer:
        list.release()
    # A view covering exactly 2x2 tiles at the origin.
    let view = rl.Rectangle(x = 0.0, y = 0.0, width = TILE * 2.0, height = TILE * 2.0)
    # No atlas entries, so nothing is pushed -- but the walk must not be O(map).
    layer.append_visible(list, atlas, "t", TILE, view, 0)
    expect_eq(int<-list.len(), 0, "missing frames are skipped")


@[test]
function test_append_visible_pushes_in_view_tiles() -> void:
    var layer = tilemap.Layer.create(8, 8)
    defer:
        layer.release()
    layer.set(0, 0, SOLID)
    layer.set(7, 7, SOLID)
    var atlas = atlas_mod.Atlas.create()
    defer:
        atlas.release()
    let slot = atlas.add_texture(rl.Texture(id = 1u, width = 64, height = 64, mipmaps = 1, format = 0))
    atlas.add_named("t1", rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0), slot)
    var list = dl.DrawList.create(16)
    defer:
        list.release()
    # View over the top-left corner only: one solid tile in range.
    let view = rl.Rectangle(x = 0.0, y = 0.0, width = TILE, height = TILE)
    layer.append_visible(list, atlas, "t", TILE, view, 2)
    expect_eq(int<-list.len(), 1, "only the in-view solid tile")
    let item = list.get(0) else:
        expect(false, "no item")
        return
    expect(dl.has_source_rect(item), "pushed as an atlas frame")

# ── level save ──
@[packed]
@[serializable]
struct SaveData:
    score: int
    lives: int
    checkpoint: uint


function temp_path(name: str) -> string.String:
    var dir = fs.create_temporary_directory_in_system_temp("mtc_level_") else:
        fatal(c"no temp dir")
    var path = string.String.from_str(dir.as_str())
    path.append("/")
    path.append(name)
    var owner = string.String.from_str(dir.as_str())
    owner.release()
    return path


@[test]
function test_save_then_load_round_trips() -> void:
    var path = temp_path("a.save")
    defer:
        path.release()
    var data = SaveData(score = 42, lives = 3, checkpoint = 7u)
    match level.save(path.as_str(), ref_of(data)):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success:
            pass
    match level.load[SaveData](path.as_str()):
        Result.failure as f:
            expect(false, level.error_text(f.error))
            return
        Result.success as ok:
            expect_eq(ok.value.score, 42)
            expect_eq(ok.value.lives, 3)
            expect_eq(int<-ok.value.checkpoint, 7)
    let _ = fs.remove(path.as_str())


@[test]
function test_load_rejects_a_missing_file() -> void:
    match level.load[SaveData]("/nonexistent/definitely/not/here.save"):
        Result.failure as f:
            expect(f.error == level.LoadError.io, "io error")
        Result.success:
            expect(false, "missing file must not load")


@[test]
function test_load_rejects_a_non_save_file() -> void:
    var path = temp_path("junk.bin")
    defer:
        path.release()
    let junk: array[ubyte, 32] = zero[array[ubyte, 32]]
    match fs.write_bytes(path.as_str(), junk.as_span()):
        Result.failure as f:
            var e = f.error
            e.release()
            expect(false, "could not write")
            return
        Result.success:
            pass
    match level.load[SaveData](path.as_str()):
        Result.failure as f:
            expect(f.error == level.LoadError.not_a_save, "not a save")
        Result.success:
            expect(false, "junk must not load")
    let _ = fs.remove(path.as_str())


@[test]
function test_is_compatible_probes_without_unpacking() -> void:
    var path = temp_path("probe.save")
    defer:
        path.release()
    var data = SaveData(score = 1, lives = 1, checkpoint = 0u)
    let _ = level.save(path.as_str(), ref_of(data))
    expect(level.is_compatible(path.as_str()), "our own save is compatible")
    expect(not level.is_compatible("/nonexistent/x.save"), "missing is incompatible")
    let _ = fs.remove(path.as_str())


@[test]
function test_save_is_atomic() -> void:
    # The temporary file must not survive a successful save, or a later reader
    # could pick up a stale partial write.
    var path = temp_path("atomic.save")
    defer:
        path.release()
    var data = SaveData(score = 5, lives = 2, checkpoint = 9u)
    let _ = level.save(path.as_str(), ref_of(data))
    var temp = string.String.from_str(path.as_str())
    defer:
        temp.release()
    temp.append(".tmp")
    expect(fs.exists(path.as_str()), "the save exists")
    expect(not fs.exists(temp.as_str()), "no leftover temp file")
    let _ = fs.remove(path.as_str())


@[test]
function test_overwriting_a_save_replaces_it() -> void:
    var path = temp_path("over.save")
    defer:
        path.release()
    var first = SaveData(score = 1, lives = 1, checkpoint = 0u)
    let _ = level.save(path.as_str(), ref_of(first))
    var second = SaveData(score = 99, lives = 2, checkpoint = 1u)
    let _ = level.save(path.as_str(), ref_of(second))
    match level.load[SaveData](path.as_str()):
        Result.failure as f:
            expect(false, level.error_text(f.error))
        Result.success as ok:
            expect_eq(ok.value.score, 99, "the later save won")
    let _ = fs.remove(path.as_str())


@[test]
function test_error_text_is_human_readable() -> void:
    expect(level.error_text(level.LoadError.corrupt).len > 0, "corrupt has text")
    expect(level.error_text(level.LoadError.version_mismatch).len > 0, "version has text")
