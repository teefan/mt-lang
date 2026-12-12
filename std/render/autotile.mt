## Terrain masks: pick a tile's picture from its neighbours.
##
## Every tile id a game places is a *kind* ("wall", "ground"), but what the player
## sees is an *edge*: a wall with nothing above it looks different from one buried
## in a block, and the two pieces where two runs of ground meet are different
## again.  Placing all sixteen variants by hand means the map data stops being the
## level and becomes the artwork, so the moment a designer moves a wall the edges
## are wrong.
##
## This module computes the variant.  A tile's appearance is a 4-bit neighbour
## mask — north, east, south, west — and a `Terrain` records which mask value maps
## to which name in an atlas.  The mask is the only state; the mapping is data.
##
## **The mask is 4 bits, not 8.**  Corner combinations are where autotiling
## systems disagree, and a 47- or 256-tile set is a different authoring model
## (blob tiles).  Four cardinal neighbours give 16 names, which a `split_grid`
## sheet produces directly, and a corner that looks wrong is a *substantially*
## rarer artefact than a missing edge.  A caller that wants corners builds its own
## mask; this module does not pretend to guess.
##
##   # bits: 1 north, 2 east, 4 south, 8 west
##   let mask = tilemap.mask_at(layer, x, y, TILE_WALL)
##   let name = terrain.name_for(mask)
##   draw(name, x, y)
##
## The canonical numbering is the one a 4x4 sheet reads left-to-right, top-to-
## bottom: bit 1 is the least significant, so index 0 is "nothing around me" and
## index 15 is "surrounded".
import std.vec as vec

## North neighbour contributes this bit (nothing above / the tile above is the
## same terrain).
public const MASK_NORTH: ubyte = 1
## East neighbour.
public const MASK_EAST: ubyte = 2
## South neighbour.
public const MASK_SOUTH: ubyte = 4
## West neighbour.
public const MASK_WEST: ubyte = 8

## Every mask value, 0..15.
public const MASK_COUNT: int = 16

## Which neighbours count as "the same terrain" for one tile id.
##
## A mask rule rather than a callback because a game usually wants "this id is
## ground and those three ids are also ground" — a set, not a computation.  A
## caller with a genuinely different rule builds its mask with `mask_from`.
public struct Terrain:
    ## The tile ids that join to this terrain.  An id not in the list is not this
    ## terrain, so a wall next to a wall and a wall next to a door are different.
    kinds: vec.Vec[int]
    ## The atlas name for each of the 16 masks.  Empty strings fall back to
    ## `base_name` at lookup time, so a caller can map only the interesting masks.
    names: array[str, 16]
    ## The prefix a default name is built from: mask `n` becomes `<prefix><n>`.
    base_name: str


## Create a terrain over `kinds`, naming variants `<prefix><mask>`.
public function create(kinds: span[int], prefix: str) -> Terrain:
    var terrain = Terrain(
        kinds = vec.Vec[int].create(),
        names = zero[array[str, 16]],
        base_name = prefix,
    )
    var i: ptr_uint = 0
    while i < kinds.len:
        terrain.kinds.push(kinds[i])
        i += 1
    return terrain


extending Terrain:
    public editable function set_name(mask: ubyte, name: str) -> void:
        ## Give one mask an explicit name, overriding `<prefix><mask>`.
        if mask >= ubyte<-MASK_COUNT:
            return
        this.names[mask] = name

    public editable function release() -> void:
        this.kinds.release()

    public function is_kind(id: int) -> bool:
        ## True when `id` joins this terrain.
        var i: ptr_uint = 0
        while i < this.kinds.len():
            let slot = this.kinds.get(i) else:
                break
            if unsafe: read(slot) == id:
                return true
            i += 1
        return false

    public function name_for(mask: ubyte) -> str:
        ## The atlas name for a mask: the explicit name when one was set,
        ## otherwise `<prefix><mask>`.
        if mask < ubyte<-MASK_COUNT:
            let explicit = this.names[mask]
            if explicit.len > 0:
                return explicit
        return build_name(this.base_name, mask)


## `<prefix><mask>`.
function build_name(prefix: str, mask: ubyte) -> str:
    return f"#{prefix}#{int<-mask}"


## The 4-bit neighbour mask from four neighbour ids.
##
## A neighbour outside the grid is *not* the same terrain, which is what makes a
## border tile draw its outer edge instead of looking buried — the tilemap's `at`
## already returns the empty id outside, so the default form does the right thing.
public function mask_from(terrain: ref[Terrain], north: int, east: int, south: int, west: int) -> ubyte:
    var mask: ubyte = 0ub
    if terrain.is_kind(north):
        mask = mask | MASK_NORTH
    if terrain.is_kind(east):
        mask = mask | MASK_EAST
    if terrain.is_kind(south):
        mask = mask | MASK_SOUTH
    if terrain.is_kind(west):
        mask = mask | MASK_WEST
    return mask


## True when `mask` has the neighbour in `bit` set.
public function has(mask: ubyte, bit: ubyte) -> bool:
    return (mask & bit) != 0ub
