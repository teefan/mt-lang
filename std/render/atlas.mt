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
import std.json as json
import std.string as string
import std.raylib as rl
import std.str
import std.vec as vec

## The name → (texture, rect) table.
public struct Atlas:
    textures: vec.Vec[rl.Texture]
    ## Entry names, **owned**.  A borrowed `str` would dangle here: the names this
    ## module generates come from `f"<prefix><i>"`, which is a temporary freed at the
    ## end of the statement, so storing a view kept the freed buffer.  Valgrind found
    ## it as an invalid read in `index_of` straight after `load_art`.
    names: vec.Vec[string.String]
    rects: vec.Vec[rl.Rectangle]
    texture_index: vec.Vec[int]


## Textures this atlas references, by index.  Borrowed, not owned.
## Each entry's source rectangle.
## Each entry's index into `textures`.
extending Atlas:
    public static function create() -> Atlas:
        return Atlas(
            textures = vec.Vec[rl.Texture].create(),
            names = vec.Vec[string.String].create(),
            rects = vec.Vec[rl.Rectangle].create(),
            texture_index = vec.Vec[int].create(),
        )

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
            if unsafe: read(entry).as_str().equal(name):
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
        this.names.push(string.String.from_str(name))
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
                this.add_named(
                    name, rl.Rectangle(x = column * cell_w, y = row * cell_h, width = cell_w, height = cell_h), texture
                )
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

    public editable function load_frame_table(table_json: str, texture: int) -> int:
        ## Register every frame a cooked atlas table describes against `texture`.
        ##
        ## This is the loader half of `[build.atlas]`: `mtc assets` writes
        ## `columns`, `rows`, `cell_w`, `cell_h`, `inset` and `prefix`, and this
        ## expands them into the same `name -> rect` rows `split_grid` would have
        ## produced.  Expanding here rather than storing the grid means a game
        ## queries frames by name exactly as with a hand-registered sheet, and the
        ## two paths cannot diverge in what a name means.
        ##
        ## Returns how many frames were registered; 0 means the text was not a
        ## table, which is a build error rather than a runtime one.
        var root: json.Value
        match json.parse(table_json):
            Result.failure:
                return 0
            Result.success as ok:
                root = ok.value
        defer:
            json.release_value(root)
        let obj_ptr = root.as_object() else:
            return 0
        let obj = obj_ptr
        var columns = 0
        var rows = 0
        var cell_w = 0
        var cell_h = 0
        var inset = 0
        var prefix = ""
        match obj.get_number("columns"):
            Option.some as v:
                columns = int<-v.value
            Option.none:
                return 0
        match obj.get_number("rows"):
            Option.some as v:
                rows = int<-v.value
            Option.none:
                return 0
        match obj.get_number("cell_w"):
            Option.some as v:
                cell_w = int<-v.value
            Option.none:
                return 0
        match obj.get_number("cell_h"):
            Option.some as v:
                cell_h = int<-v.value
            Option.none:
                return 0
        match obj.get_number("inset"):
            Option.some as v:
                inset = int<-v.value
            Option.none:
                inset = 0
        match obj.get_string("prefix"):
            Option.some as v:
                prefix = v.value
            Option.none:
                return 0
        if columns <= 0 or rows <= 0 or cell_w <= 0 or cell_h <= 0:
            return 0
        var count = 0
        var index = 0
        var row = 0
        while row < rows:
            var column = 0
            while column < columns:
                let name = join_index(prefix, index)
                let x = float<-column * cell_w + inset
                let y = float<-row * cell_h + inset
                let w = float<-cell_w - inset * 2
                let h = float<-cell_h - inset * 2
                if w > 0.0 and h > 0.0:
                    this.add_named(name, rl.Rectangle(x = x, y = y, width = w, height = h), texture)
                    count += 1
                index += 1
                column += 1
            row += 1
        return count

    public editable function release() -> void:
        ## Entries borrow their textures, so releasing the atlas frees only the
        ## bookkeeping.  The caller still unloads the textures themselves.
        this.textures.release()
        var i: ptr_uint = 0
        while i < this.names.len():
            let entry = this.names.get(i) else:
                break
            unsafe: read(entry).release()
            i += 1
        this.names.release()
        this.rects.release()
        this.texture_index.release()


## `<prefix><index>`.  The result is a **temporary owned by the format buffer**, so
## a caller that keeps it must copy it -- `add_named` does.
function join_index(prefix: str, index: int) -> str:
    return f"#{prefix}#{index}"
