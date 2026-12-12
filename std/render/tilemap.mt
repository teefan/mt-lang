## A tile grid: storage, culled drawing, and tile-derived collision.
##
## `std/` had no tilemap of any kind.  `projects/showcase` carries one inline
## (a fixed `array[int, 1200]`, a `tile_at` accessor, a `can_stand` check and a
## camera-culled draw walk); that code is the specification for this module.
##
## Three things a 2D tilemap actually needs, and the reasons each is here rather
## than in the game:
##
## **Culling is not optional.**  A 40x30 map is 1,200 tiles; a larger one is tens
## of thousands.  Only the tiles inside the camera view may be appended to the
## draw list, or the frame cost scales with the map instead of the screen.
##
## **Collision comes from the tiles.**  The map data is the only source of truth,
## so `can_stand` derives from it rather than from a parallel collider list that
## can drift out of sync.
##
## **Tiles are ids, not pointers.**  A tile is an `int` id (0 = empty), and a
## `Tileset` maps ids to atlas names.  That keeps the grid POD, so a level is
## `std.serialize`-able without smuggling pointers into a save file.
import std.bitset as bitset
import std.raylib as rl
import std.render.atlas as atlas_mod
import std.render.autotile as autotile
import std.render.draw_list as dl
import std.vec as vec

## A tile layer: a dense grid of ids, `width * height` entries, row-major.
public struct Layer:
    width: int
    height: int
    empty: int
    tiles: vec.Vec[int]


## The tile id meaning "nothing here".
extending Layer:
    public static function create(width: int, height: int) -> Layer:
        var layer = Layer(width = width, height = height, empty = 0, tiles = vec.Vec[int].create())
        let total = width * height
        layer.tiles.reserve(ptr_uint<-total)
        var i = 0
        while i < total:
            layer.tiles.push(0)
            i += 1
        return layer

    public editable function release() -> void:
        this.tiles.release()

    public editable function fill(id: int) -> void:
        ## Fill every cell with `id`.  The usual first step after `create`.
        var i: ptr_uint = 0
        while i < this.tiles.len():
            let slot = this.tiles.get(i) else:
                break
            unsafe: read(slot) = id
            i += 1

    public function at(x: int, y: int) -> int:
        ## The id at a cell, or `empty` outside the grid.  An out-of-range read
        ## returning `empty` is deliberate: it makes a collision query at the map
        ## edge behave like open space rather than crashing, and a caller that wants
        ## a hard boundary fills the border with a solid tile.
        if x < 0 or y < 0 or x >= this.width or y >= this.height:
            return this.empty
        let slot = this.tiles.get(ptr_uint<-(y * this.width + x)) else:
            return this.empty
        return unsafe: read(slot)

    public editable function set(x: int, y: int, id: int) -> void:
        if x < 0 or y < 0 or x >= this.width or y >= this.height:
            return
        let slot = this.tiles.get(ptr_uint<-(y * this.width + x)) else:
            return
        unsafe: read(slot) = id

    public function is_solid(x: int, y: int) -> bool:
        ## True when the cell is occupied by anything but `empty`.
        return this.at(x, y) != this.empty

    public function can_stand(px: float, py: float, half: float, tile_size: float) -> bool:
        ## True when a square of half-extent `half`, centred at `(px, py)`, overlaps
        ## no solid cell.  Axis-aligned and grid-snapped, which is what tile
        ## collision is.
        let left = int<-((px - half) / tile_size)
        let right = int<-((px + half) / tile_size)
        let top = int<-((py - half) / tile_size)
        let bottom = int<-((py + half) / tile_size)
        var ty = top
        while ty <= bottom:
            var tx = left
            while tx <= right:
                if this.is_solid(tx, ty):
                    return false
                tx += 1
            ty += 1
        return true

    public function can_stand_against(px: float, py: float, half: float, tile_size: float, solid_id: int) -> bool:
        ## `can_stand`, but with the game's own notion of "solid": a tile blocks when
        ## its id is one of `solid_id`'s.  A game with several solid tile kinds
        ## (wall, water, closed door) passes the one it means, rather than being
        ## forced to call everything non-empty solid.
        let left = int<-((px - half) / tile_size)
        let right = int<-((px + half) / tile_size)
        let top = int<-((py - half) / tile_size)
        let bottom = int<-((py + half) / tile_size)
        var ty = top
        while ty <= bottom:
            var tx = left
            while tx <= right:
                if this.at(tx, ty) == solid_id:
                    return false
                tx += 1
            ty += 1
        return true

    public function mask_at(x: int, y: int, terrain: ref[autotile.Terrain]) -> ubyte:
        ## The neighbour mask for the cell at `(x, y)`, using `terrain`'s kinds.
        ##
        ## Outside the grid counts as "not the same terrain" (`at` returns the
        ## empty id there), so a border tile draws its outer edge rather than
        ## looking buried.  Reading the layer rather than a passed-in list is what
        ## keeps the mask and the map one source of truth.
        return autotile.mask_from(terrain, this.at(x, y - 1), this.at(x + 1, y), this.at(x, y + 1), this.at(x - 1, y))

    public function append_autotiled(
        layer: ref[dl.DrawList],
        atlas: ref[atlas_mod.Atlas],
        terrain: ref[autotile.Terrain],
        tile_size: float,
        view: rl.Rectangle,
        draw_layer: int,
    ) -> int:
        ## Append every in-view, non-empty tile drawn through its terrain mask.
        ##
        ## Returns how many tiles actually drew.  A tile whose variant name is
        ## missing from the atlas is *skipped* rather than falling back to a base
        ## picture: a substituted block would make the count and the screen agree
        ## while the mask did nothing, which is the failure this module exists to
        ## make visible.
        ##
        ## A caller that needs to know *which* variants were used (a gate asserting
        ## that more than one appeared) uses `append_autotiled_masked`, which
        ## reports them.  This form exists because most callers do not, and two
        ## copies of this loop is how a game's draw drifts from the module's.
        return this.append_autotiled_masked(layer, atlas, terrain, tile_size, view, draw_layer, null)

    public function append_autotiled_masked(
        layer: ref[dl.DrawList],
        atlas: ref[atlas_mod.Atlas],
        terrain: ref[autotile.Terrain],
        tile_size: float,
        view: rl.Rectangle,
        draw_layer: int,
        seen: ptr[bitset.Bitset]?,
    ) -> int:
        ## `append_autotiled`, recording each mask used into `seen` when it is not
        ## null.
        let first_tx = clamp_cell(int<-(view.x / tile_size), 0, this.width - 1)
        let last_tx = clamp_cell(int<-((view.x + view.width) / tile_size), 0, this.width - 1)
        let first_ty = clamp_cell(int<-(view.y / tile_size), 0, this.height - 1)
        let last_ty = clamp_cell(int<-((view.y + view.height) / tile_size), 0, this.height - 1)
        var drawn = 0
        var ty = first_ty
        while ty <= last_ty:
            var tx = first_tx
            while tx <= last_tx:
                let id = this.at(tx, ty)
                if id != this.empty and terrain.is_kind(id):
                    let mask = this.mask_at(tx, ty, terrain)
                    let name = terrain.name_for(mask)
                    let src = atlas.rect_for(name) else:
                        tx += 1
                        continue
                    let tex = atlas.texture_for(name) else:
                        tx += 1
                        continue
                    let cx = tx * tile_size + tile_size / 2.0
                    let cy = ty * tile_size + tile_size / 2.0
                    let white = rl.Color(r = 255, g = 255, b = 255, a = 255)
                    layer.push_atlas(layer.key(draw_layer, cy), cx, cy, tile_size / 2.0, white, tex, src, 0.0, false)
                    drawn += 1
                    if seen != null:
                        unsafe:
                            read(ptr[bitset.Bitset]<-seen).set(ptr_uint<-int<-mask)
                tx += 1
            ty += 1
        return drawn

    public function append_visible(
        layer: ref[dl.DrawList],
        atlas: ref[atlas_mod.Atlas],
        prefix: str,
        tile_size: float,
        view: rl.Rectangle,
        draw_layer: int,
    ) -> void:
        ## Append only the tiles inside `view` to a draw list.
        ##
        ## `atlas_prefix` names the frame for a tile id: tile `3` draws
        ## `<atlas_prefix>3`.  A tile whose frame is missing is skipped, so a
        ## partially-populated atlas still renders the rest instead of aborting.
        ##
        ## `layer` is the draw-list layer; `y` sorting uses the tile's own row, so
        ## tiles interleave with sprites the same way actors do.
        let first_tx = clamp_cell(int<-(view.x / tile_size), 0, this.width - 1)
        let last_tx = clamp_cell(int<-((view.x + view.width) / tile_size), 0, this.width - 1)
        let first_ty = clamp_cell(int<-(view.y / tile_size), 0, this.height - 1)
        let last_ty = clamp_cell(int<-((view.y + view.height) / tile_size), 0, this.height - 1)
        var ty = first_ty
        while ty <= last_ty:
            var tx = first_tx
            while tx <= last_tx:
                let id = this.at(tx, ty)
                if id != this.empty:
                    let name = tile_frame_name(prefix, id)
                    let src = atlas.rect_for(name) else:
                        tx += 1
                        continue
                    let tex = atlas.texture_for(name) else:
                        tx += 1
                        continue
                    let cx = tx * tile_size + tile_size / 2.0
                    let cy = ty * tile_size + tile_size / 2.0
                    layer.push_atlas(
                        layer.key(draw_layer, cy),
                        cx,
                        cy,
                        tile_size / 2.0,
                        rl.Color(r = 255, g = 255, b = 255, a = 255),
                        tex,
                        src,
                        0.0,
                        false,
                    )
                tx += 1
            ty += 1


## `<prefix><id>` — the name convention `Atlas.split_grid` produces.
function tile_frame_name(prefix: str, id: int) -> str:
    return f"#{prefix}#{id}"


## Clamp a cell coordinate into `[lo, hi]`, so a view partially outside the map
## still yields a valid iteration range instead of an empty one.
function clamp_cell(value: int, lo: int, hi: int) -> int:
    var v = value
    if v < lo:
        v = lo
    if v > hi:
        v = hi
    return v
