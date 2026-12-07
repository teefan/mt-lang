## A runtime atlas: names mapped to source rectangles on shared textures.
##
## `std/` already has the *packing* side (`stb_rect_pack`, `asset_pack`,
## `packed_assets`, `draw_texture_pro` for sub-rects), but nothing maps a name to
## a `Rectangle`, so every game would keep its own `(name, rect)` table.  That
## table is this module.
##
## An atlas owns no pixels.  It records which texture each entry lives on and
## borrows it; the caller loads and unloads the textures.  That split matters
## because Milk Tea has no destructors — a component or atlas that owned a
## `Texture2D` would need one, which is why `projects/collect` keeps its textures
## in a plain array and frees them by hand.
##
##   var atlas = atlas_mod.Atlas.create()
##   defer: atlas.release()
##   atlas.add_texture(ground_tex)
##   atlas.split_grid(0, 8, 8, "tile_")        # 64 named tiles from one sheet
##   atlas.add_named("hero", rl.Rectangle(...), 0)
##
##   let src = atlas.rect_for("tile_3") else: ...
##   let tex = atlas.texture_for("tile_3") else: ...
import std.raylib as rl
import std.str
import std.vec as vec

## The name → (texture, rect) table.
public struct Atlas:
    textures: vec.Vec[rl.Texture]
    names: vec.Vec[str]
    rects: vec.Vec[rl.Rectangle]
    texture_index: vec.Vec[int]

## Textures this atlas references, by index.  Borrowed, not owned.
## Entry names, parallel to `rects` and `texture_index`.
## Each entry's source rectangle.
## Each entry's index into `textures`.
extending Atlas:
    public static function create() -> Atlas:
        return Atlas(textures = vec.Vec[rl.Texture].create(), names = vec.Vec[str].create(), rects = vec.Vec[rl.Rectangle].create(), texture_index = vec.Vec[int].create())

    public editable function add_texture(texture: rl.Texture) -> int:
        ## Borrow a texture.  Returns its index, which entries then reference.
        ## Idempotent by texture id, so adding the same sheet twice does not
        ## duplicate it.
        var i: ptr_uint = 0
        while i < this.textures.len():
            let existing = this.textures.get(i) else:
                break
            if unsafe: read(existing).id == texture.id:
                return int<-i
            i += 1
        this.textures.push(texture)
        return int<-(this.textures.len() - 1)

    public function index_of(name: str) -> int:
        ## The index of a named entry, or -1.
        var i: ptr_uint = 0
        while i < this.names.len():
            let entry = this.names.get(i) else:
                break
            if unsafe: read(entry).equal(name):
                return int<-i
            i += 1
        return -1

    public editable function add_named(name: str, source: rl.Rectangle, texture: int) -> void:
        ## Record an entry.  Re-adding an existing name overwrites it, so a reload
        ## does not accumulate duplicates.
        let existing = this.index_of(name)
        if existing >= 0:
            let rect_ptr = this.rects.get(ptr_uint<-existing) else:
                return
            let tex_ptr = this.texture_index.get(ptr_uint<-existing) else:
                return
            unsafe:
                read(rect_ptr) = source
                read(tex_ptr) = texture
            return
        this.names.push(name)
        this.rects.push(source)
        this.texture_index.push(texture)

    public editable function split_grid(texture: int, columns: int, rows: int, prefix: str) -> int:
        ## Slice a sheet into a grid of evenly sized cells, naming each
        ## `<prefix><index>` in row-major order.  This is the sheet splitter that
        ## `std/` was missing: everything else here is packing, not slicing.
        if columns <= 0 or rows <= 0:
            return 0
        let tex = this.textures.get(ptr_uint<-texture) else:
            return 0
        var width: int = 0
        var height: int = 0
        unsafe:
            width = read(tex).width
            height = read(tex).height
        if width <= 0 or height <= 0:
            return 0
        let cell_w = float<-width / float<-columns
        let cell_h = float<-height / float<-rows
        var index = 0
        var row = 0
        while row < rows:
            var column = 0
            while column < columns:
                let name = join_index(prefix, index)
                this.add_named(name, rl.Rectangle(x = column * cell_w, y = row * cell_h, width = cell_w, height = cell_h), texture)
                index += 1
                column += 1
            row += 1
        return columns * rows

    public editable function split_strip(texture: int, frame_count: int, prefix: str) -> int:
        ## Slice one horizontal strip of frames, naming each `<prefix><index>`.
        ## The common sprite-animation layout.
        return this.split_grid(texture, frame_count, 1, prefix)

    public function rect_for(name: str) -> Option[rl.Rectangle]:
        let index = this.index_of(name)
        if index < 0:
            return Option[rl.Rectangle].none
        let rect_ptr = this.rects.get(ptr_uint<-index) else:
            return Option[rl.Rectangle].none
        return Option[rl.Rectangle].some(value = unsafe: read(rect_ptr))

    public function texture_for(name: str) -> Option[rl.Texture]:
        let index = this.index_of(name)
        if index < 0:
            return Option[rl.Texture].none
        let slot_ptr = this.texture_index.get(ptr_uint<-index) else:
            return Option[rl.Texture].none
        let tex_ptr = this.textures.get(ptr_uint<-(unsafe: read(slot_ptr))) else:
            return Option[rl.Texture].none
        return Option[rl.Texture].some(value = unsafe: read(tex_ptr))

    public function count_prefixed(prefix: str) -> int:
        ## One past the highest index used by entries named `<prefix><n>`, so a
        ## caller can size an animation clip from the atlas without a second table.
        var count = 0
        while this.index_of(join_index(prefix, count)) >= 0:
            count += 1
        return count

    public function entry_count() -> ptr_uint:
        return this.names.len()

    public editable function release() -> void:
        ## Entries borrow their textures, so releasing the atlas frees only the
        ## bookkeeping.  The caller still unloads the textures themselves.
        this.textures.release()
        this.names.release()
        this.rects.release()
        this.texture_index.release()

## `<prefix><index>` without allocating a format buffer per call.
function join_index(prefix: str, index: int) -> str:
    return f"#{prefix}#{index}"
