## A sorted draw list: collect during update, sort once, submit once.
##
## Depth ordering in a 2D game is a total order over `(layer, y)`: a layer to
## put the HUD above the world, and a y position so actors overlap correctly
## within a layer.  Doing that with a comparator over separate fields is wrong
## here because `Vec.sort_by` is **not stable** (docs/game-framework.md §7b B):
## two actors at the same y come back in an unspecified order, which shows up as
## flicker at exactly the moments the player is looking.  So the key is packed
## into one integer and the comparator is a single subtraction.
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

## Bits reserved for the sub-layer position.  40 bits of a 64-bit key covers a
## y range far beyond any window; the remaining 24 are the layer band.
const POSITION_BITS: int = 40
## Positions are quantized to this many sub-units per pixel before packing.
## 1/16 px keeps the ordering honest while leaving the low bits stable enough
## that two actors a sixteenth of a pixel apart still compare unequal.
const POSITION_SCALE: float = 16.0

## A single thing to draw.
##
## `sort_key` is produced by `DrawList.key`; do not construct it by hand.  The
## payload is a position, a size and a tint, plus an optional texture: a list
## that can only draw sprites cannot draw a shadow, a health bar, or debug
## geometry — and those all need to interleave with the sprites to look right.
public struct DrawItem:
    sort_key: long
    x: float
    y: float
    size: float
    tint: rl.Color
    texture: rl.Texture

## Zero-width means "draw a filled primitive of `size`" (what `arena` does
## for its circles).  A real texture means "draw it scaled to `size`" (what
## `collect` does for its sprites).  One field covers both without a variant
## type; `has_texture` holds the convention so it is not repeated at every
## call site.
## True when the item carries a texture to draw instead of a filled primitive.
## A texture with no width cannot be drawn, so treating it as absent also
## prevents a degenerate quad.
public function has_texture(item: DrawItem) -> bool:
    return item.texture.width > 0

## Half-extent for a quad, radius for a circle.  The submitter decides.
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
        ## Push an untextured item (a filled primitive of `size`).
        this.items.push(DrawItem(sort_key = sort_key, x = x, y = y, size = size, tint = tint, texture = zero[rl.Texture]))

    public editable function push_sprite(sort_key: long, x: float, y: float, size: float, tint: rl.Color, texture: rl.Texture) -> void:
        ## Push a textured sprite, scaled to `size` (half-extent) and tinted.
        this.items.push(DrawItem(sort_key = sort_key, x = x, y = y, size = size, tint = tint, texture = texture))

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

    public function is_ordered() -> bool:
        ## True when every key is >= its predecessor.  The property the sort must
        ## hold, exposed because a gate can assert it on a real frame instead of
        ## trusting that `sort_by` was called.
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
