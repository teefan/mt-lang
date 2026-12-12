## Render targets: draw into an offscreen texture, then blit it anywhere.
##
## `std/render/viewport` already owns a `RenderTexture2D`, but for one job only:
## filling the window at a fixed virtual resolution, with the letterbox and the
## mouse mapping that go with it.  A minimap is the opposite shape — a small
## texture drawn at a fraction of the world's scale and presented in a corner of
## the HUD — and a fade pass is a third.  This module is the primitive the other
## two are uses of: own the texture, draw into it, put it on screen.
##
## **The flip is the reason this is a module and not four lines in a game.**
## raylib stores a render texture vertically inverted, so presenting it means
## drawing a source rectangle of *negative height*.  Get it wrong and the picture
## is upside down, which is obvious; get it half wrong (the wrong half) and only
## some surfaces are.  Three games had their own copy of that constant; it lives
## here once, and `pixel` compensates for it so a readback uses the same
## top-left coordinates the caller drew with.
##
## **A surface is a target, not a screen.**  `begin`/`end` bracket drawing; they
## do not touch the window.  `blit` draws into whatever is current, so a caller
## can put a minimap inside a HUD that is itself inside a virtual viewport.
##
##   var mini = surface.create(160, 120)
##   defer: mini.release()
##   ...
##   mini.begin(rl.Color(r = 10, g = 12, b = 18, a = 255))
##   draw_world_scaled(...)
##   mini.end()
##   mini.blit(dst, rl.Color(r = 255, g = 255, b = 255, a = 255))
import std.raylib as rl

## An offscreen colour target.
##
## `width`/`height` are the texture's pixels, which are also the coordinates a
## caller draws in between `begin` and `end`.
public struct Surface:
    target: rl.RenderTexture2D
    width: int
    height: int
    ## How many times `blit` has presented this surface.  A gate can assert it is
    ## non-zero, which is the difference between "the minimap exists" and "the
    ## minimap was actually shown".
    presents: long

## The offscreen target. Owned; `release` unloads it.
## Target width in pixels.
## Target height in pixels.
## Times `blit` has presented it.

## Create a surface.  Requires a window: `load_render_texture` needs a GL
## context, which a headless smoke under Xvfb has.
public function create(width: int, height: int) -> Surface:
    if width <= 0 or height <= 0:
        fatal(c"surface.create: size must be positive")
    return Surface(target = rl.load_render_texture(width, height), width = width, height = height, presents = 0)


extending Surface:
    public editable function release() -> void:
        rl.unload_render_texture(this.target)

    public function is_valid() -> bool:
        ## False when the GL context refused the texture, which is how a caller
        ## detects a surface created before the window existed.
        return rl.is_render_texture_valid(this.target)

    public function texture() -> rl.Texture:
        ## The colour attachment, for a caller that wants to sample it as a
        ## shader input or hand it to a raw raylib call.
        return this.target.texture

    public editable function begin(clear: rl.Color) -> void:
        ## Start drawing into the surface, clearing it to `clear`.
        ##
        ## Clearing here rather than leaving it to the caller is deliberate: a
        ## target that is not cleared every frame accumulates the previous one,
        ## which looks like a ghosting bug in the minimap and takes an hour to
        ## place.
        rl.begin_texture_mode(this.target)
        rl.clear_background(clear)

    public function end() -> void:
        ## Stop drawing into the surface.  `end_texture_mode` restores the GL
        ## viewport and the previous target itself.
        rl.end_texture_mode()

    public editable function blit(dst: rl.Rectangle, tint: rl.Color) -> void:
        ## Draw the surface into `dst`, scaled to fit it.
        ##
        ## `dst` is in whatever coordinate space is current — window space at the
        ## top level, virtual space inside a `viewport.begin`.  The caller owns
        ## that decision; this function only knows the flip.
        ##
        ## `tint`'s alpha is honoured, which is what makes a fade pass a blit with
        ## a dark tint rather than a whole separate module.
        let src = source_rect(this.width, this.height)
        rl.draw_texture_pro(this.target.texture, src, dst, rl.Vector2(x = 0.0, y = 0.0), 0.0, tint)
        this.presents += 1

    public function pixel(x: int, y: int) -> rl.Color:
        ## The colour at `(x, y)` in the surface's own top-left coordinates.
        ##
        ## A debug and test affordance: it reads the texture back through the CPU,
        ## so it is slow and must never be in a frame loop.  It exists because
        ## "the minimap drew the player dot" is otherwise unobservable from a
        ## headless run, and a gate that cannot see the picture can only assert
        ## that a function was called.
        ##
        ## The readback is flipped (see the module doc), so `y` is mirrored here
        ## to keep this function's coordinates the ones the caller drew in.
        var result = rl.Color(r = 0ub, g = 0ub, b = 0ub, a = 0ub)
        if x < 0 or y < 0 or x >= this.width or y >= this.height:
            return result
        let image = rl.load_image_from_texture(this.target.texture)
        defer:
            rl.unload_image(image)
        let colors = rl.load_image_colors(image) else:
            return result
        defer:
            rl.unload_image_colors(colors)
        # GL stores the rows bottom-up, so the caller's top-left `y` indexes the
        # mirrored row.
        let row = this.height - 1 - y
        let index = row * this.width + x
        unsafe:
            result = colors[ptr_uint<-index]
        return result


## The source rectangle that presents a `width` x `height` render texture the
## right way up.
##
## A negative height is what flips it back.  Exposed because `viewport` needs the
## same constant, and two copies of a sign are one copy too many.
public function source_rect(width: int, height: int) -> rl.Rectangle:
    return rl.Rectangle(x = 0.0, y = 0.0, width = float<-width, height = -float<-height)

## A uniform mapping from world coordinates into a surface, centred.
##
## A minimap is the world at a fraction of its size, and the one thing that must
## not be got wrong is that the fraction is *uniform*: scaling x and y
## independently turns a square arena into a stretched rectangle and makes a
## circular player dot an ellipse.  `scale` is the smaller of the two ratios, so
## the whole world fits; the offsets centre the result in the surface.
##
## The arithmetic is separated from the drawing so it can be unit-tested without
## a GL context — the part that is easy to get wrong is the arithmetic, not the
## `draw_rectangle` call.
public struct Projection:
    scale: float
    offset_x: float
    offset_y: float

## World units per surface pixel, uniform on both axes.
## Added to a scaled world x to place it in the surface.
## Added to a scaled world y.

## The projection that fits a `world_w` x `world_h` world into a surface of
## `surface_w` x `surface_h` pixels.
public function project(world_w: float, world_h: float, surface_w: int, surface_h: int) -> Projection:
    if world_w <= 0.0 or world_h <= 0.0 or surface_w <= 0 or surface_h <= 0:
        return Projection(scale = 1.0, offset_x = 0.0, offset_y = 0.0)
    let sx = surface_w / world_w
    let sy = surface_h / world_h
    let scale = if sx < sy: sx else: sy
    let drawn_w = world_w * scale
    let drawn_h = world_h * scale
    return Projection(
        scale = scale,
        offset_x = (surface_w - drawn_w) / 2.0,
        offset_y = (surface_h - drawn_h) / 2.0,
    )


## Map a world point into surface coordinates through `p`.
public function map_point(p: Projection, world_x: float, world_y: float) -> (float, float):
    return (world_x * p.scale + p.offset_x, world_y * p.scale + p.offset_y)
