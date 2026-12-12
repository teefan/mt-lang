## A sorted draw list: collect during update, sort once, submit once.
##
## Depth ordering in a 2D game is a total order over `(layer, y)`: a layer to put
## the HUD above the world, and a y position so actors overlap correctly within a
## layer.  Doing that with a comparator over separate fields is wrong here
## because `Vec.sort_by` is **not stable** (docs/game-framework.md §7b B): two
## actors at the same y come back in an unspecified order, which shows up as
## flicker at the moments the player is looking.  So the key is packed into one
## integer and the comparator compares it whole.
##
##   var list = draw_list.DrawList.create(512)
##   defer: list.release()
##   ...
##   list.clear()
##   list.push(list.key(LAYER_ACTOR, y), x, y, sprite)
##   list.sort()
##   while list.next(): render(list.current())
##
## The layer band and the y range are deliberately not configurable: `key`
## saturates instead of overflowing into the next layer, which is the failure
## mode that would silently draw the HUD behind the world.
import std.raylib as rl
import std.vec as vec

## Bits reserved for the sub-layer position.  40 bits of a 64-bit key covers a y
## range far beyond any window; the remaining 24 are the layer band.
const POSITION_BITS: int = 40

## Positions are quantized to this many sub-units per pixel before packing.
## 1/16 px keeps the ordering honest while leaving the low bits stable enough
## that two actors a sixteenth of a pixel apart still compare unequal.
const POSITION_SCALE: float = 16.0

## A single thing to draw.
##
## `sort_key` is produced by `DrawList.key`; do not construct it by hand.
##
## Three payload shapes share one struct, distinguished by the fields that are
## set:
##
## - **filled primitive** — no texture: draw a rect of `half_w` x `half_h`.
## - **whole sprite** — a texture and a zero `src`: draw the texture scaled to
##   `half_w` x `half_h`.
## - **atlas frame** — a texture and a non-zero `src`: draw that sub-rectangle
##   scaled to `half_w` x `half_h`.
##
## `src` is what makes an atlas usable from a draw list, and its absence was a
## real gap: the list could draw a texture but never a *frame* of one.
##
## **`half_w`/`half_h`, not one `size`.**  A single half-extent forces every item
## square at the draw site, which makes a nine-slice panel impossible — its middle
## pieces are deliberately non-square.  The two fields default equal (`push` sets
## both from one `size` argument), so a caller that only ever draws squares is
## unaffected, and the submitter reads the pair rather than assuming.
public struct DrawItem:
    sort_key: long
    x: float
    y: float
    half_w: float
    half_h: float
    tint: rl.Color
    texture: rl.Texture
    src: rl.Rectangle
    rotation: float
    origin: rl.Vector2


## Half-extents: half-width and half-height of the drawn rect.  Equal for a
## square sprite; different for a stretched frame (a nine-slice edge).
## Zero-width `src` means "draw the whole texture".
## Source rectangle within `texture`.  Zero width means "the whole texture".
## Rotation about `origin`, in radians.
## Pivot for rotation and scaling, in *destination* pixels from the item's
## top-left.  Zero means the top-left corner; see `push_atlas_centered`.
## True when the item carries a texture to draw instead of a filled primitive.
## A texture with no width cannot be drawn, so treating it as absent also
## prevents a degenerate quad.
public function has_texture(item: DrawItem) -> bool:
    return item.texture.width > 0


## True when the item names a sub-rectangle of its texture (an atlas frame).
public function has_source_rect(item: DrawItem) -> bool:
    return item.src.width > 0.0

public struct DrawList:
    items: vec.Vec[DrawItem]
    cursor: ptr_uint


## Index of the item `next` will return.
extending DrawList:
    public static function create(capacity: ptr_uint) -> DrawList:
        ## `capacity` is the expected simultaneous item count.  Reserving up front
        ## matters because a `push` that grows the Vec invalidates every `ptr`
        ## obtained from it (`docs/game-framework.md` §7b A), and a draw loop that
        ## holds one across a push is a use-after-free.
        var list = DrawList(items = vec.Vec[DrawItem].create(), cursor = 0)
        list.items.reserve(capacity)
        return list

    public editable function release() -> void:
        this.items.release()

    public function key(layer: int, y: float) -> long:
        ## Pack `(layer, y)` into one comparable key.
        ##
        ## Higher layers sort later, so they draw on top.  Within a layer a larger
        ## `y` sorts later, which is the top-down convention: the actor nearer the
        ## bottom of the screen is in front.
        ##
        ## `y` is saturated at zero from below and clamped below the position ceiling
        ## so a wild coordinate cannot carry into the layer bits and reorder whole
        ## layers.
        var quantized: long = 0
        if y > 0.0:
            let scaled = y * POSITION_SCALE
            let ceiling = float<-(1l << long<-POSITION_BITS)
            quantized = if scaled < ceiling: long<-scaled else: (1l << long<-POSITION_BITS) - 1
        return (long<-layer << long<-POSITION_BITS) + quantized

    public editable function clear() -> void:
        this.items.clear()
        this.cursor = 0

    public editable function push(sort_key: long, x: float, y: float, size: float, tint: rl.Color) -> void:
        ## Push an untextured square item of half-extent `size`.
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = size,
            half_h = size,
            tint = tint,
            texture = zero[rl.Texture],
            src = rl.Rectangle(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
            rotation = 0.0,
            origin = rl.Vector2(x = 0.0, y = 0.0),
        ))

    public editable function push_rect(
        sort_key: long,
        x: float,
        y: float,
        half_w: float,
        half_h: float,
        tint: rl.Color,
    ) -> void:
        ## Push an untextured rect with independent half-extents, for anything
        ## that is not square: a platform, a health bar, a wall.
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = half_w,
            half_h = half_h,
            tint = tint,
            texture = zero[rl.Texture],
            src = rl.Rectangle(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
            rotation = 0.0,
            origin = rl.Vector2(x = 0.0, y = 0.0),
        ))

    public editable function push_rect_rotated(
        sort_key: long,
        x: float,
        y: float,
        half_w: float,
        half_h: float,
        rotation: float,
        tint: rl.Color,
    ) -> void:
        ## `push_rect`, rotated about its own centre.
        ##
        ## A physics body reports an angle, so a tumbling crate or a swinging
        ## plank would otherwise have to be drawn as an axis-aligned box or as a
        ## texture it does not have.  The pivot is the centre, in destination
        ## pixels, which is what `submit` needs to draw the rect about its middle
        ## rather than about the top-left corner.
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = half_w,
            half_h = half_h,
            tint = tint,
            texture = zero[rl.Texture],
            src = rl.Rectangle(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
            rotation = rotation,
            origin = rl.Vector2(x = half_w, y = half_h),
        ))

    public editable function push_sprite(
        sort_key: long,
        x: float,
        y: float,
        size: float,
        tint: rl.Color,
        texture: rl.Texture,
    ) -> void:
        ## Push a whole texture, scaled to `size` (half-extent) and tinted.
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = size,
            half_h = size,
            tint = tint,
            texture = texture,
            src = rl.Rectangle(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
            rotation = 0.0,
            origin = rl.Vector2(x = 0.0, y = 0.0),
        ))

    public editable function push_atlas(
        sort_key: long,
        x: float,
        y: float,
        size: float,
        tint: rl.Color,
        texture: rl.Texture,
        src: rl.Rectangle,
        rotation: float,
        flip_x: bool,
    ) -> void:
        ## Push one frame out of an atlas: `src` is the source rectangle, and the
        ## frame is drawn scaled to a square of half-extent `size`.  A `flip_x`
        ## mirrors it about its centre, which is how a left-facing animation is
        ## drawn without a second sheet.
        ##
        ## Rotation pivots about the origin at `(0, 0)` — the top-left — because
        ## the draw site passes an explicit origin.  For the usual "spin the sprite
        ## about its middle", use `push_atlas_centered`.
        var source = src
        if flip_x:
            source = src.with(x = src.width, width = -src.width)
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = size,
            half_h = size,
            tint = tint,
            texture = texture,
            src = source,
            rotation = rotation,
            origin = rl.Vector2(x = 0.0, y = 0.0),
        ))

    public editable function push_atlas_stretched(
        sort_key: long,
        x: float,
        y: float,
        half_w: float,
        half_h: float,
        tint: rl.Color,
        texture: rl.Texture,
        src: rl.Rectangle,
    ) -> void:
        ## Push an atlas frame drawn into a non-square destination.  This is what a
        ## nine-slice edge or centre is: a fixed source rect stretched along one or
        ## both axes.
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = half_w,
            half_h = half_h,
            tint = tint,
            texture = texture,
            src = src,
            rotation = 0.0,
            origin = rl.Vector2(x = 0.0, y = 0.0),
        ))

    public editable function push_atlas_centered(
        sort_key: long,
        x: float,
        y: float,
        size: float,
        tint: rl.Color,
        texture: rl.Texture,
        src: rl.Rectangle,
        rotation: float,
        flip_x: bool,
    ) -> void:
        ## `push_atlas`, but rotation and scaling pivot about the sprite's centre.
        ## This is what a game means by "rotate the sprite": a turret turning, a
        ## wheel spinning, a coin tumbling.
        var source = src
        if flip_x:
            source = src.with(x = src.width, width = -src.width)
        let pivot = rl.Vector2(x = size, y = size)
        this.items.push(DrawItem(
            sort_key = sort_key,
            x = x,
            y = y,
            half_w = size,
            half_h = size,
            tint = tint,
            texture = texture,
            src = source,
            rotation = rotation,
            origin = pivot,
        ))

    public editable function len() -> ptr_uint:
        return this.items.len()

    public editable function sort() -> void:
        ## Sort in place.  Call once per frame, after the last `push`.
        this.items.sort_by(compare_items)

    public editable function next() -> bool:
        ## Cursor walk, so a submit loop needs no index bookkeeping:
        ## `while list.next(): draw(list.current())`.
        if this.cursor >= this.items.len():
            return false
        this.cursor += 1
        return true

    public editable function current() -> DrawItem:
        ## The item the last successful `next` selected.
        let ptr = this.items.get(this.cursor - 1) else:
            fatal(c"DrawList.current: no current item")
        return unsafe: read(ptr)

    ## The item at `index`, for a caller that needs random access (a test, or a
    ## submit loop that batches by texture) rather than the cursor walk.
    public editable function get(index: ptr_uint) -> Option[DrawItem]:
        let ptr = this.items.get(index) else:
            return Option[DrawItem].none
        return Option[DrawItem].some(value = unsafe: read(ptr))

    ## True when every key is >= its predecessor.  The property the sort must
    ## hold, exposed because a gate can assert it on a real frame instead of
    ## trusting that `sort_by` was called.
    public function is_ordered() -> bool:
        var i: ptr_uint = 1
        while i < this.items.len():
            let prev = this.items.get(i - 1) else:
                return false
            let cur = this.items.get(i) else:
                return false
            if unsafe: read(cur).sort_key < read(prev).sort_key:
                return false
            i += 1
        return true


## The layer half of a key, for a caller that sorts across layers and needs to
## know which band an item landed in.  A free function because it is a pure
## property of the key, not of a particular list.  Callers should not shift the
## key themselves: the bit layout is this module's business.
public function layer_of(item: DrawItem) -> int:
    return int<-(item.sort_key >> long<-POSITION_BITS)


## Submit one item to raylib.
##
## This is in the module rather than duplicated per game because it is the only
## place that knows how the three payload shapes map to draw calls, and three
## games had drifted: `showcase` and `collect` each squared the destination from
## a single `size`, so a non-square item (a nine-slice edge, a platform bar) drew
## wrong in both.  A game's submit loop is now
## `while list.next(): list.submit(list.current())`.
public function submit(item: DrawItem) -> void:
    let dst = rl.Rectangle(
        x = item.x - item.half_w, y = item.y - item.half_h, width = item.half_w * 2.0, height = item.half_h * 2.0
    )
    if item.texture.width > 0:
        # A whole texture when `src` is empty, that frame when it is not.  Both go
        # through `draw_texture_pro` so rotation and the pivot are honoured the
        # same way.
        var src = item.src
        if src.width <= 0.0:
            src = rl.Rectangle(x = 0.0, y = 0.0, width = float<-item.texture.width, height = float<-item.texture.height)
        rl.draw_texture_pro(item.texture, src, dst, item.origin, item.rotation, item.tint)
    else:
        # Untextured: a filled rect.  `draw_rectangle_rec` takes the same dst, so a
        # fractional coordinate is not truncated twice.  A rotated item needs
        # `draw_rectangle_pro`, which is the only raylib call that turns a filled
        # rect; its `origin` is measured from `rec`'s top-left, which is why
        # `push_rect_rotated` stores the centre in destination pixels.
        if item.rotation != 0.0:
            rl.draw_rectangle_pro(dst, item.origin, item.rotation, item.tint)
        else:
            rl.draw_rectangle_rec(dst, item.tint)


## Ascending by packed key.  A single subtraction would overflow on the extreme
## keys, so compare explicitly.
function compare_items(a: ptr[DrawItem], b: ptr[DrawItem]) -> int:
    unsafe:
        let ka = read(a).sort_key
        let kb = read(b).sort_key
        if ka < kb:
            return -1
        if ka > kb:
            return 1
        return 0
