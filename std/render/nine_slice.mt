## Nine-slice and tiled drawing: a panel or border that scales without smearing.
##
## `std/render/ui.mt` can draw a panel, but only as a flat filled rect plus a
## one-pixel border. A panel that should *look* like a panel — rounded corners,
## a bevel, a window frame — cannot be drawn that way: stretching a single
## bordered image to a new size stretches its border too, so the corners go from
## crisp to a blur. That is why every UI kit since the 1990s has nine-slice.
##
## The idea: split the source image into a 3x3 grid (four fixed corners, four
## edges that stretch along one axis, one centre that stretches both ways) and
## draw nine quads. The corners keep their pixel size at any panel size.
##
##   var frame = nine_slice.create(texture, src, 8.0, 8.0, 8.0, 8.0)
##   frame.push(list, list.key(layer, 0.0), panel_rect, tint)
##
## This rides the `DrawList`, like particles, so a panel sorts with everything
## else by depth instead of being drawn at the end.
##
## **A destination smaller than the two margins** cannot hold nine pieces: the
## centre would have negative size. Rather than emit inverted quads (which show
## as a flicker of wrong-coloured pixels), `push` falls back to one stretched
## draw, which is the least-wrong result and is what a collapsed layout box
## should look like.
import std.raylib as rl
import std.render.draw_list as dl

## The inset distances from each edge of the source rect to the fixed corners.
##
## These are *pixel distances in the source image*, not fractions: the whole
## point is that the corner art keeps its authored size.
public struct NineSlice:
    texture: rl.Texture
    src: rl.Rectangle
    left: float
    right: float
    top: float
    bottom: float

## The source image.  Borrowed, not owned: the caller unloads it.
## The sub-rectangle of `texture` that holds the framed panel.
## Inset from `src`'s left edge to the first fixed column, and so on.

public function create(
    texture: rl.Texture,
    src: rl.Rectangle,
    left: float,
    right: float,
    top: float,
    bottom: float,
) -> NineSlice:
    return NineSlice(texture = texture, src = src, left = left, right = right, top = top, bottom = bottom)


extending NineSlice:
    public function fits(dst: rl.Rectangle) -> bool:
        ## True when the destination is large enough for the nine pieces. Below
        ## this the centre would be negative, so `push` degrades to one quad.
        return dst.width >= this.left + this.right and dst.height >= this.top + this.bottom

    public editable function push(list: ref[dl.DrawList], sort_key: long, dst: rl.Rectangle, tint: rl.Color) -> int:
        ## Append the panel to a draw list. Returns how many items were pushed (9,
        ## or 1 when the destination is too small), so a test can assert the
        ## decomposition without walking the list.
        if not this.fits(dst):
            # One stretched quad. A caller can still see a panel, just not a crisp
            # one -- better than nothing, and better than inverted geometry.
            list.push_atlas_stretched(
                sort_key,
                dst.x + dst.width / 2.0,
                dst.y + dst.height / 2.0,
                dst.width / 2.0,
                dst.height / 2.0,
                tint,
                this.texture,
                this.src,
            )
            return 1
        let src_mid_w = this.src.width - this.left - this.right
        let src_mid_h = this.src.height - this.top - this.bottom
        let dst_mid_w = dst.width - this.left - this.right
        let dst_mid_h = dst.height - this.top - this.bottom
        # Column x-origins (source and destination) and widths.
        var src_xs = array[float, 3](this.src.x, this.src.x + this.left, this.src.x + this.left + src_mid_w)
        var src_ws = array[float, 3](this.left, src_mid_w, this.right)
        var dst_xs = array[float, 3](dst.x, dst.x + this.left, dst.x + this.left + dst_mid_w)
        var dst_ws = array[float, 3](this.left, dst_mid_w, this.right)
        var src_ys = array[float, 3](this.src.y, this.src.y + this.top, this.src.y + this.top + src_mid_h)
        var src_hs = array[float, 3](this.top, src_mid_h, this.bottom)
        var dst_ys = array[float, 3](dst.y, dst.y + this.top, dst.y + this.top + dst_mid_h)
        var dst_hs = array[float, 3](this.top, dst_mid_h, this.bottom)
        var count = 0
        var row = 0
        while row < 3:
            var col = 0
            while col < 3:
                let sw = unsafe: src_ws[col]
                let sh = unsafe: src_hs[row]
                let dw = unsafe: dst_ws[col]
                let dh = unsafe: dst_hs[row]
                # A zero-width or zero-height piece (a margin of 0) has nothing to
                # draw; skip it rather than push a degenerate quad.
                if sw > 0.0 and sh > 0.0 and dw > 0.0 and dh > 0.0:
                    let src_piece = rl.Rectangle(
                        x = unsafe: src_xs[col], y = unsafe: src_ys[row], width = sw, height = sh
                    )
                    let centre_x = unsafe: dst_xs[col] + dw / 2.0
                    let centre_y = unsafe: dst_ys[row] + dh / 2.0
                    # Each piece keeps its own target size: corners are drawn at
                    # their authored size, edges stretch along one axis and the
                    # centre along both.  That is the whole reason `DrawItem` grew
                    # separate half-extents.
                    list.push_atlas_stretched(
                        sort_key, centre_x, centre_y, dw / 2.0, dh / 2.0, tint, this.texture, src_piece
                    )
                    count += 1
                col += 1
            row += 1
        return count


## Append `dst` filled by repeating `src` across it.  A repeating background,
## a tiled floor, a patterned bar — the other thing a UI kit needs that a single
## stretched quad cannot do.
##
## The partial tiles at the right and bottom edges are drawn with a clipped
## source rectangle, so the pattern never overhangs the box.
public function push_tiled(
    list: ref[dl.DrawList],
    sort_key: long,
    dst: rl.Rectangle,
    texture: rl.Texture,
    src: rl.Rectangle,
    tint: rl.Color,
) -> int:
    if src.width <= 0.0 or src.height <= 0.0 or dst.width <= 0.0 or dst.height <= 0.0:
        return 0
    var count = 0
    var y = dst.y
    while y < dst.y + dst.height:
        var sh = src.height
        let remaining_h = dst.y + dst.height - y
        if remaining_h < sh:
            sh = remaining_h
        var x = dst.x
        while x < dst.x + dst.width:
            var sw = src.width
            let remaining_w = dst.x + dst.width - x
            if remaining_w < sw:
                sw = remaining_w
            let piece = rl.Rectangle(x = src.x, y = src.y, width = sw, height = sh)
            let centre_x = x + sw / 2.0
            let centre_y = y + sh / 2.0
            # Both the source and the destination shrink on a partial edge tile:
            # clipping only the source would stretch the whole tile into the
            # remainder and overhang the box.
            list.push_atlas_stretched(sort_key, centre_x, centre_y, sw / 2.0, sh / 2.0, tint, texture, piece)
            count += 1
            x += src.width
        y += src.height
    return count


## How many tiles `push_tiled` will emit for a destination, without pushing.
## Useful for a caller sizing a draw list's reserve.
public function tiled_count(dst: rl.Rectangle, src: rl.Rectangle) -> int:
    if src.width <= 0.0 or src.height <= 0.0 or dst.width <= 0.0 or dst.height <= 0.0:
        return 0
    let cols = int<-(dst.width / src.width)
    let rows = int<-(dst.height / src.height)
    var c = cols
    var r = rows
    # Partial edge tiles count too.
    if float<-cols * src.width < dst.width:
        c += 1
    if float<-rows * src.height < dst.height:
        r += 1
    return c * r
