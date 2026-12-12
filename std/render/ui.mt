## Screen-space layout: anchors and boxes, so a HUD stops hard-coding pixels.
##
## The three shipped games each drew text at a literal position — `(10, 10)` for
## the HUD and `(236, 210)` / `(300, 210)` to centre a message — which breaks the
## moment the window is a different size.  This module solves that with the one
## abstraction a 2D HUD actually needs: a rectangle anchored to an edge or the
## centre, sized as a fraction or in pixels.
##
## `raygui` stays the widget layer; this is layout, not widgets.  It is
## immediate-mode too: a `Rect` is computed and consumed in the same frame, so
## there is nothing to retain or release.
##
##   let box = ui.anchor(ui.Edge.top_left, screen_w, screen_h, 16.0, 12.0, 320.0, 40.0)
##   ui.draw_label(box, "score 1,240", 20, ui.Edge.top_left)
##
##   let panel = ui.centered(screen_w, screen_h, 320.0, 120.0)
##   ui.draw_panel(panel)
import std.raylib as rl

## Which point of a parent rect a child rect is placed against.
public enum Edge: ubyte
    top_left = 0
    top = 1
    top_right = 2
    left = 3
    center = 4
    right = 5
    bottom_left = 6
    bottom = 7
    bottom_right = 8

## A layout rectangle.  Deliberately a plain `rl.Rectangle` alias so it can be
## handed to raygui without conversion — a widget function takes a `Rectangle`.
public type Rect = rl.Rectangle


## A rect of `width` x `height` anchored to `edge` of the `parent_w` x
## `parent_h` screen, inset by `margin_x`/`margin_y`.
public function anchor(
    edge: Edge,
    parent_w: float,
    parent_h: float,
    margin_x: float,
    margin_y: float,
    width: float,
    height: float,
) -> Rect:
    var x = margin_x
    var y = margin_y
    match edge:
        Edge.top_left:
            x = margin_x
            y = margin_y
        Edge.top:
            x = (parent_w - width) / 2.0
            y = margin_y
        Edge.top_right:
            x = parent_w - width - margin_x
            y = margin_y
        Edge.left:
            x = margin_x
            y = (parent_h - height) / 2.0
        Edge.center:
            x = (parent_w - width) / 2.0
            y = (parent_h - height) / 2.0
        Edge.right:
            x = parent_w - width - margin_x
            y = (parent_h - height) / 2.0
        Edge.bottom_left:
            x = margin_x
            y = parent_h - height - margin_y
        Edge.bottom:
            x = (parent_w - width) / 2.0
            y = parent_h - height - margin_y
        Edge.bottom_right:
            x = parent_w - width - margin_x
            y = parent_h - height - margin_y
    return rl.Rectangle(x = x, y = y, width = width, height = height)


## A `width` x `height` rect centred on the screen.
public function centered(parent_w: float, parent_h: float, width: float, height: float) -> Rect:
    return anchor(Edge.center, parent_w, parent_h, 0.0, 0.0, width, height)


## A full-screen rect, for a dimming layer or a full-bleed panel.
public function screen(parent_w: float, parent_h: float) -> Rect:
    return rl.Rectangle(x = 0.0, y = 0.0, width = parent_w, height = parent_h)


## The rect below `above`, with `gap` pixels between.  Stacks a HUD without
## recomputing coordinates at each line.
public function below(above: Rect, gap: float, height: float) -> Rect:
    return above.with(y = above.y + above.height + gap, height = height)


## `base` inset by `amount` on every side.  The usual way to get a panel's
## content box.
public function inset(base: Rect, amount: float) -> Rect:
    return rl.Rectangle(
        x = base.x + amount, y = base.y + amount, width = base.width - amount * 2.0, height = base.height - amount * 2.0
    )


## Split `base` into `count` equal columns, returning column `index`.
public function column(base: Rect, index: int, count: int) -> Rect:
    if count <= 0:
        return base
    let w = base.width / count
    return base.with(x = base.x + w * index, width = w)


## Split `base` into `count` equal rows, returning row `index`.
public function row(base: Rect, index: int, count: int) -> Rect:
    if count <= 0:
        return base
    let h = base.height / count
    return base.with(y = base.y + h * index, height = h)


## Draw a filled panel with a one-pixel border.  The common HUD background.
public function draw_panel(box: Rect, fill: rl.Color, border: rl.Color) -> void:
    rl.draw_rectangle_rec(box, fill)
    rl.draw_rectangle_lines_ex(box, 1.0, border)


## Draw a full-screen dim, for a paused or game-over overlay.  `strength` is
## 0..1; the result trades the scene back for legibility.
public function draw_dim(parent_w: float, parent_h: float, strength: float) -> void:
    var s = strength
    if s < 0.0:
        s = 0.0
    if s > 1.0:
        s = 1.0
    rl.draw_rectangle(0, 0, int<-parent_w, int<-parent_h, rl.Color(r = 0, g = 0, b = 0, a = ubyte<-int<-(s * 255.0)))


## A `Rectangle` is what raygui takes, so a `Rect` needs no conversion.  This
## exists so the intent is explicit at a call site.
public function as_rectangle(box: Rect) -> rl.Rectangle:
    return box

# ── scrolling ──
#
# A settings page or a save list is longer than the box it draws into, and the
# arithmetic that goes wrong is the clamp: an offset past the end leaves a blank
# panel, and a negative one draws the first row under the header.  Keeping it here
# means every scrolling list agrees about where the ends are.

## A vertical scroll position: how far the content is scrolled, and how far it may
## go.
##
## `offset` is pixels scrolled *down* from the content's top, so drawing row `i` at
## `box.y + i * row_h - offset` is always correct.  `content_height` is the full
## height of what is being paged through, which the caller computes from its item
## count; `viewport_height` is the box it is being drawn into.
public struct Scroll:
    offset: float
    content_height: float
    viewport_height: float


## A scroll over `content_height` in a `viewport_height` box, at the top.
public function create_scroll(content_height: float, viewport_height: float) -> Scroll:
    return Scroll(offset = 0.0, content_height = content_height, viewport_height = viewport_height)


extending Scroll:
    public function max_offset() -> float:
        ## The furthest the content can scroll, which is zero when it all fits.
        ##
        ## A viewport taller than the content is not an error — a short settings
        ## page in a tall panel is normal — so this clamps at zero rather than
        ## reporting a negative maximum a caller would have to special-case.
        let span = this.content_height - this.viewport_height
        return if span > 0.0: span else: 0.0

    public editable function scroll_by(delta: float) -> void:
        ## Move the offset by `delta` pixels and clamp it into `[0, max_offset]`.
        this.offset = clamp_offset(this.offset + delta, this.max_offset())

    public editable function ensure_visible(row_top: float, row_height: float) -> void:
        ## Scroll the least amount that brings `[row_top, row_top + row_height)`
        ## into view.
        ##
        ## This is what keyboard navigation needs: moving the focus to a row that is
        ## off-screen must scroll it into view, and scrolling to *centre* it would
        ## move the list under the player on every keypress.  The least move is the
        ## one that looks like nothing happened.
        if row_top < this.offset:
            this.offset = clamp_offset(row_top, this.max_offset())
            return
        let row_bottom = row_top + row_height
        let view_bottom = this.offset + this.viewport_height
        if row_bottom > view_bottom:
            this.offset = clamp_offset(row_bottom - this.viewport_height, this.max_offset())


## Clamp a scroll offset into `[0, max]`.  Every method above goes through this, so
## the two comparisons exist once.
public function clamp_offset(offset: float, max_offset: float) -> float:
    var value = offset
    if value < 0.0:
        value = 0.0
    if value > max_offset:
        value = max_offset
    return value


## The first and last row index visible at this scroll position, for a list of
## `row_height` rows.  `last` is exclusive.
##
## Returned as a pair because a caller iterating a row range needs both, and a
## second call would be a second chance to get the rounding wrong.  A partial row at
## either edge is included, which is what makes a scrolled list look continuous.
##
## `last` is an upper bound, not a guarantee: it can exceed the row count when the
## content is shorter than the viewport allows for, so a caller must clamp it against
## its own item count before indexing.
public function visible_rows(scroll: Scroll, row_height: float) -> (int, int):
    if row_height <= 0.0:
        return (0, 0)
    var first = int<-(scroll.offset / row_height)
    if first < 0:
        first = 0
    let last = int<-((scroll.offset + scroll.viewport_height) / row_height) + 1
    return (first, last)
