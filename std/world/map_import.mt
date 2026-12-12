## Map import: a Tiled JSON map into a tile layer and spawn records.
##
## Phase B3's job is to make a level *authored* rather than written in code.  The
## cook step reads a map file and produces what the game runs: a `tilemap.Layer`
## and a `spawn.List`.
##
## **Tiled's JSON export, not TMX.**  Tiled's native format is XML, and `std/` has
## no XML parser — adding one to read a map would be a parser, a DOM and an entity
## decoder for a format that has a JSON equivalent `std/json` already reads.  Tiled
## exports JSON natively, so this accepts that and nothing else.  A TMX importer
## later is a parser decision, not a reason to half-write one now.
##
## **Tiled's world is not this engine's ids.**  A Tiled tile layer stores global
## ids: `firstgid + index within the tileset`, with 0 meaning empty.  A game's
## level uses its own small ids.  The importer therefore takes an explicit
## `gid -> id` table — that mapping is the one piece of game-specific knowledge,
## and it belongs to the caller.
##
## **Tiled's origin is the cell's top-left; this engine's shapes are centres.**
## A Tiled object's `x`/`y` is its bottom-left for a tile object and its top-left
## for a rectangle, and neither is the centre a `Spawn` wants.  The importer
## centres it, which is the one adjustment that must not be left to the game: a
## gem spawned at a corner is a gem half a tile off, and every level would repeat
## the mistake.
##
##   let map = map_import.parse_map(text, mappings, kind_for_name) else: ...
##   map.blit_into(ref_of(layer))
##   map.spawns
import std.json as json
import std.render.tilemap as tilemap
import std.vec as vec
import std.world.spawn as spawn

public enum ImportError: ubyte
    ## The text is not valid JSON.
    malformed = 0
    ## The JSON is not a map object with a width, a height and a tile layer.
    not_a_map = 1
    ## More spawn records than `spawn.List` holds.
    too_many_spawns = 2

## A `gid -> tile id` entry.  A flat array rather than a map: a tileset is small
## and ordered, and a linear scan of a handful of entries beats hashing.
public struct TileMapping:
    gid: int
    id: int

## What a map file produced.
public struct Map:
    width: int
    height: int
    ## Tile ids, row-major, already translated from global ids.
    tiles: vec.Vec[int]
    ## The object layers' records.
    spawns: spawn.List
    ## How many cells were translated.  A gate compares this against
    ## `width * height` to prove the whole layer was read rather than a prefix.
    cells: int
    ## How many cells named a gid the caller's table did not know.  Surfaced rather
    ## than swallowed: a map that silently loses its decorative layer looks broken
    ## and blames the renderer.
    unknown: int


extending Map:
    public editable function blit_into(layer: ref[tilemap.Layer]) -> int:
        ## Write the imported tiles into `layer`, which must already be `width` x
        ## `height`.  Returns how many cells were written.
        ##
        ## A layer of the wrong size is a programming error rather than a data
        ## error — the caller creates it from `width`/`height` — so this writes
        ## only what fits and never resizes, because a resize would silently
        ## discard whatever the caller had put there.
        var written = 0
        var y = 0
        while y < this.height and y < layer.height:
            var x = 0
            while x < this.width and x < layer.width:
                let index = ptr_uint<-(y * this.width + x)
                if index < this.tiles.len():
                    let slot = this.tiles.get(index) else:
                        break
                    layer.set(x, y, unsafe: read(slot))
                    written += 1
                x += 1
            y += 1
        return written

    public editable function release() -> void:
        this.tiles.release()


## A tile id, or -1 when the gid is not in the table.
function translate(gid: int, mappings: span[TileMapping]) -> int:
    var i: ptr_uint = 0
    while i < mappings.len:
        if mappings[i].gid == gid:
            return mappings[i].id
        i += 1
    return -1


## An integer field on a JSON object, or none when it is absent or not a number.
function int_field(obj: ptr[json.Object], key: str) -> Option[int]:
    match obj.get_number(key):
        Option.some as number:
            return Option[int].some(value = int<-number.value)
        Option.none:
            return Option[int].none


## Build a `Map` from Tiled JSON text.
##
## `kind_for_name` maps an object's `name` to a spawn kind, or -1 to skip it —
## which is how a designer's decoration objects stay out of the level.
public function parse_map(
    text: str,
    mappings: span[TileMapping],
    kind_for_name: fn(name: str) -> int,
) -> Result[Map, ImportError]:
    var root: json.Value
    match json.parse(text):
        Result.failure:
            return Result[Map, ImportError].failure(error = ImportError.malformed)
        Result.success as ok:
            root = ok.value
    defer:
        json.release_value(root)
    let obj_ptr = root.as_object() else:
        return Result[Map, ImportError].failure(error = ImportError.not_a_map)
    let obj = obj_ptr
    let width_opt = int_field(obj, "width")
    let height_opt = int_field(obj, "height")
    var width = 0
    var height = 0
    match width_opt:
        Option.some as w:
            width = w.value
        Option.none:
            return Result[Map, ImportError].failure(error = ImportError.not_a_map)
    match height_opt:
        Option.some as h:
            height = h.value
        Option.none:
            return Result[Map, ImportError].failure(error = ImportError.not_a_map)

    var map = Map(
        width = width,
        height = height,
        tiles = vec.Vec[int].create(),
        spawns = spawn.create(),
        cells = 0,
        unknown = 0,
    )
    let layers_ptr = obj.get_array("layers") else:
        return Result[Map, ImportError].failure(error = ImportError.not_a_map)
    let layers = layers_ptr
    # The first tile layer supplies the grid; every object layer supplies records.
    var found_grid = false
    var li: ptr_uint = 0
    while li < layers.len():
        let layer_value = layers.at(li) else:
            break
        let layer_obj_ptr = layer_value.as_object() else:
            li += 1
            continue
        let layer_obj = layer_obj_ptr
        let kind = layer_obj.get_string("type")
        var kind_text = ""
        match kind:
            Option.some as k:
                kind_text = k.value
            Option.none:
                kind_text = ""
        if kind_text == "tilelayer" and not found_grid:
            found_grid = true
            read_tiles(ref_of(map), layer_obj, mappings)
        else if kind_text == "objectgroup":
            if not read_objects(ref_of(map), layer_obj, kind_for_name):
                map.tiles.release()
                return Result[Map, ImportError].failure(error = ImportError.too_many_spawns)
        li += 1
    if not found_grid:
        map.tiles.release()
        return Result[Map, ImportError].failure(error = ImportError.not_a_map)
    return Result[Map, ImportError].success(value = map)


## Translate one tile layer's `data` into `map.tiles`.
function read_tiles(map: ref[Map], layer: ptr[json.Object], mappings: span[TileMapping]) -> void:
    let data_ptr = layer.get_array("data") else:
        return
    let data = data_ptr
    var i: ptr_uint = 0
    while i < data.len():
        var gid = 0
        match data.get_number(i):
            Option.some as number:
                gid = int<-number.value
            Option.none:
                gid = 0
        if gid == 0:
            map.tiles.push(0)
        else:
            let id = translate(gid, mappings)
            if id < 0:
                map.unknown += 1
                map.tiles.push(0)
            else:
                map.tiles.push(id)
        map.cells += 1
        i += 1


## Append one object layer's objects as spawn records.
## False when the list overflowed; an absent object array is an empty layer, not
## an error.
function read_objects(map: ref[Map], layer: ptr[json.Object], kind_for_name: fn(name: str) -> int) -> bool:
    let objects_ptr = layer.get_array("objects") else:
        return true
    let objects = objects_ptr
    var i: ptr_uint = 0
    while i < objects.len():
        let value = objects.at(i) else:
            break
        let obj_ptr = value.as_object() else:
            i += 1
            continue
        let obj = obj_ptr
        var name = ""
        match obj.get_string("name"):
            Option.some as n:
                name = n.value
            Option.none:
                name = ""
        let kind = kind_for_name(name)
        if kind >= 0:
            # Tiled reports an object's position at its top-left corner, so the
            # centre is half its size further in.  A missing size is a point
            # object, whose position is already its centre.
            var x = 0.0
            var y = 0.0
            match obj.get_number("x"):
                Option.some as v:
                    x = float<-v.value
                Option.none:
                    x = 0.0
            match obj.get_number("y"):
                Option.some as v:
                    y = float<-v.value
                Option.none:
                    y = 0.0
            var w = 0.0
            var h = 0.0
            match obj.get_number("width"):
                Option.some as v:
                    w = float<-v.value
                Option.none:
                    w = 0.0
            match obj.get_number("height"):
                Option.some as v:
                    h = float<-v.value
                Option.none:
                    h = 0.0
            if not map.spawns.push(spawn.Spawn(kind = kind, x = x + w / 2.0, y = y + h / 2.0, tag = int<-i)):
                return false
        i += 1
    return true
