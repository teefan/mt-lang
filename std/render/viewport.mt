## Virtual resolution: draw at a fixed logical size, present at any window size.
##
## The gap this fills is the one every shipped game fell into. `bounce`, `arena`,
## `collect` and `showcase` all bake `WINDOW_WIDTH`/`WINDOW_HEIGHT` into movement
## clamps, HUD coordinates, camera bounds and level extents. Resizing the window
## does not just look wrong — the gameplay bounds stop matching the view, and a
## HUD drawn at `(10, 10)` no longer sits in a corner.
##
## The fix is the one GameMaker has had for years (`application_surface` plus
## `display_set_gui_size`): render the world into a fixed-size texture, then blit
## that texture to the window at whatever scale fits. The game's coordinates never
## change; only the blit does.
##
##   var vp = viewport.create(320, 180, viewport.ScaleMode.integer)
##   defer: vp.release()
##   ...
##   vp.begin()              # world draws in 320x180 space
##   draw_world()
##   vp.end()
##   vp.present()            # blit to the window, letterboxed
##   vp.draw_mouse()         # the cursor, in virtual coordinates
##
## **Three scale modes, and the default is the interesting one.** `integer` picks
## the largest whole multiple that fits, which is what keeps pixel art crisp (a
## half-pixel blit blurs every edge). `fit` preserves aspect at a fractional
## scale, for art that is not pixel-locked. `stretch` fills the window and
## distorts, which is right almost never — it is there because a caller doing
## letterbox math by hand is worse than a mode that says what it does.
##
## **Letterboxing is a consequence, not a setting.** With `integer` or `fit`, the
## blit cannot cover the window exactly, so the uncovered area is filled with
## `background`. A caller that wants bars to be black leaves it; one that wants
## them to match a UI colour sets it.
##
## **Mouse input is in window coordinates and gameplay is in virtual ones.** That
## is the second half of what this module must own: `mouse_virtual` maps a window
## point through the blit rect, and it clamps into the virtual view so a click on
## a letterbox bar does not report a coordinate outside the world. A game that
## converts by hand gets the offset wrong the moment the window is not an exact
## multiple — which is every window.
import std.raylib as rl
import std.render.surface as surface

## How the virtual texture is fitted to the window.
public enum ScaleMode: ubyte
    integer = 0
    fit = 1
    stretch = 2

## Pixel-perfect: the largest whole multiple that fits, bars on the other axis.
## Fractional, aspect preserved: no bars on the limiting axis, bars on the other.
## Fill the window, aspect ignored. Only for art that can take distortion.
## A fixed-size render target plus the blit rectangle that presents it.
##
## `dst` is the destination rectangle in *window* coordinates. It is recomputed by
## `resize` (and by `create`), never by the draw path, so a frame's blit costs one
## `draw_texture_pro`.
public struct Viewport:
    virtual_w: int
    virtual_h: int
    mode: ScaleMode
    background: rl.Color
    target: rl.RenderTexture2D
    dst_x: float
    dst_y: float
    dst_w: float
    dst_h: float
    scale: float
    scale_y: float

## Logical width the game draws in.
## Logical height the game draws in.
## How the texture is fitted to the window.
## Fill colour for the letterbox bars.
## The offscreen target. Owned; `release` unloads it.
## The blit rectangle in window coordinates, recomputed on resize.
## The scale factor applied to virtual coordinates to reach the window, so a
## caller can size a virtual-space line thickness if it needs to.
## The vertical scale factor. Equal to `scale` except under `stretch`.

## Create a viewport and size its blit to the current window.
##
## Requires a window: `load_render_texture` needs a GL context. A headless smoke
## under Xvfb has one, so `showcase` and the other games work unchanged.
public function create(virtual_w: int, virtual_h: int, mode: ScaleMode) -> Viewport:
    if virtual_w <= 0 or virtual_h <= 0:
        fatal(c"viewport.create: virtual size must be positive")
    var vp = Viewport(
        virtual_w = virtual_w,
        virtual_h = virtual_h,
        mode = mode,
        background = rl.Color(r = 0, g = 0, b = 0, a = 255),
        target = rl.load_render_texture(virtual_w, virtual_h),
        dst_x = 0.0,
        dst_y = 0.0,
        dst_w = float<-virtual_w,
        dst_h = float<-virtual_h,
        scale = 1.0,
        scale_y = 1.0,
    )
    vp.resize(rl.get_screen_width(), rl.get_screen_height())
    return vp


extending Viewport:
    public editable function release() -> void:
        rl.unload_render_texture(this.target)

    public editable function resize(window_w: int, window_h: int) -> void:
        ## Recompute the blit rect for a new window size. Call after
        ## `set_window_size` or on `is_window_resized`.
        let fit = compute_fit(this.virtual_w, this.virtual_h, window_w, window_h, this.mode)
        this.dst_x = fit.x
        this.dst_y = fit.y
        this.dst_w = fit.w
        this.dst_h = fit.h
        this.scale = fit.scale
        this.scale_y = fit.scale_y

    public function begin() -> void:
        ## Start drawing into the virtual target. Anything drawn between this and
        ## `end` uses logical coordinates.
        rl.begin_texture_mode(this.target)

    public function end() -> void:
        ## Stop drawing into the virtual target. Call `present` afterwards to show
        ## it in the window.
        ##
        ## `end_texture_mode` restores the GL viewport and the previous render
        ## target itself, so nothing else is needed here — an explicit viewport
        ## reset would be a no-op at best.
        rl.end_texture_mode()

    public function present() -> void:
        ## Blit the target to the window and fill the letterbox. Ends the frame's
        ## drawing, so call it last.
        rl.begin_drawing()
        defer:
            rl.end_drawing()
        rl.clear_background(this.background)
        # `RenderTexture.texture` is stored vertically flipped by OpenGL, and the
        # negative-height source rect is what flips it back.  That constant lives
        # in `std/render/surface` now, because a second copy is how one of them
        # ends up wrong.
        let src = surface.source_rect(this.virtual_w, this.virtual_h)
        let dst = rl.Rectangle(x = this.dst_x, y = this.dst_y, width = this.dst_w, height = this.dst_h)
        rl.draw_texture_pro(
            this.target.texture,
            src,
            dst,
            rl.Vector2(x = 0.0, y = 0.0),
            0.0,
            rl.Color(r = 255, g = 255, b = 255, a = 255),
        )

    public function mouse_virtual() -> rl.Vector2:
        ## The mouse position in virtual coordinates, clamped into the view.
        ##
        ## A window point over a letterbox bar maps to a coordinate outside the
        ## virtual rect; clamping means a click there reports the nearest edge
        ## rather than a negative or oversized value a hit test would silently
        ## accept.
        let screen = rl.get_mouse_position()
        # A zero scale would divide by zero; `compute_fit` never returns one, but
        # this is a public function on a struct a caller can construct by hand.
        let sx = if this.scale > 0.0: this.scale else: 1.0
        let sy = if this.scale_y > 0.0: this.scale_y else: 1.0
        var x = (screen.x - this.dst_x) / sx
        var y = (screen.y - this.dst_y) / sy
        if x < 0.0:
            x = 0.0
        if y < 0.0:
            y = 0.0
        if x > float<-this.virtual_w:
            x = float<-this.virtual_w
        if y > float<-this.virtual_h:
            y = float<-this.virtual_h
        return rl.Vector2(x = x, y = y)

    public function world_rect() -> rl.Rectangle:
        ## The whole virtual area as a rectangle, for a caller that lays out
        ## against it instead of `WINDOW_WIDTH`/`WINDOW_HEIGHT`.
        return rl.Rectangle(x = 0.0, y = 0.0, width = float<-this.virtual_w, height = float<-this.virtual_h)

    public function draw_mouse() -> void:
        ## Draw a pointer at the virtual mouse position. The OS cursor is in
        ## window space, so with a scaled view it no longer lines up with what the
        ## game draws; hiding it and drawing this is the usual fix.
        let p = this.mouse_virtual()
        rl.draw_circle(int<-p.x, int<-p.y, 2.0, rl.Color(r = 255, g = 255, b = 255, a = 255))

    public editable function set_background(color: rl.Color) -> void:
        this.background = color

## The blit rectangle for a virtual size inside a window.
##
## A struct rather than four returns because the four values are always consumed
## together, and because a unit test can compare it as a value.
public struct Fit:
    x: float
    y: float
    w: float
    h: float
    scale: float
    scale_y: float

## Left edge of the blit, in window coordinates.
## Top edge of the blit.
## Blit width.
## Blit height.
## The horizontal scale factor. Equal to `scale_y` in every mode except
## `stretch`, where the axes differ.
## The vertical scale factor.

## Pure geometry: where a `virtual_w` x `virtual_h` surface lands in a
## `window_w` x `window_h` window under `mode`.
##
## This is a free function on purpose — it is the part worth testing, and it needs
## no GL context, so the unit tests run headless with no window at all.
public function compute_fit(virtual_w: int, virtual_h: int, window_w: int, window_h: int, mode: ScaleMode) -> Fit:
    if virtual_w <= 0 or virtual_h <= 0 or window_w <= 0 or window_h <= 0:
        return Fit(x = 0.0, y = 0.0, w = 1.0, h = 1.0, scale = 1.0, scale_y = 1.0)
    let vw = float<-virtual_w
    let vh = float<-virtual_h
    let ww = float<-window_w
    let wh = float<-window_h
    var scale = 1.0
    var scale_y = 1.0
    match mode:
        ScaleMode.stretch:
            # The one mode that may scale the axes differently.
            return Fit(x = 0.0, y = 0.0, w = ww, h = wh, scale = ww / vw, scale_y = wh / vh)
        ScaleMode.integer:
            let sx = ww / vw
            let sy = wh / vh
            let m = if sx < sy: sx else: sy
            # Floor to a whole multiple, but never below 1: a window smaller than
            # the virtual size would otherwise scale to zero and vanish.
            var whole = float<-int<-m
            if whole < 1.0:
                whole = 1.0
            scale = whole
            scale_y = whole
        ScaleMode.fit:
            let sx = ww / vw
            let sy = wh / vh
            scale = if sx < sy: sx else: sy
            scale_y = scale
    let w = vw * scale
    let h = vh * scale_y
    # Centre on the axis that is not the limiting one, which is where the bars
    # appear.
    let x = (ww - w) / 2.0
    let y = (wh - h) / 2.0
    return Fit(x = x, y = y, w = w, h = h, scale = scale, scale_y = scale_y)
