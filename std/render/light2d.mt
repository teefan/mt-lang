## 2D lighting: a light map accumulated in a surface, composited over the scene.
##
## The gap this fills is the one every 2D game hits at dusk: a torch, a lamp, a
## glowing enemy.  `std/` had the pieces — a render target
## (`render/surface`), a radial gradient (`gen_image_gradient_radial`) and
## additive blending — and no composition of them.
##
## **Additive light, then multiply.**  Lights are summed into an offscreen map with
## `BLEND_ADDITIVE` (so two overlapping torches are brighter than one, which is
## what a player expects), and the map is then multiplied over the frame (so an
## unlit pixel goes to black and a fully lit one is unchanged).  Adding light to
## the scene directly would wash colours out: a red torch would turn a blue wall
## grey, where multiplying keeps hue and changes only brightness.
##
## **No shader.**  The multiply is a blend mode, so the module works on the plain
## raylib path with no shader to compile, ship or debug.  A real lighting system
## (normal maps, per-light blending modes, shadow casting) is a shader and is
## deliberately out of scope — see ADR-001's non-goals.
##
## **Shadow casting is not here either.**  Occluding a light needs the light map's
## geometry and the level's occluders to agree, which is a second system (and is
## what Godot's `Light2D` + `Occluder2D` pair does).  This module gives a credible
## torch; it does not pretend to give a dungeon.
##
## **No vignette either.**  Darkening the screen edges is a separate overlay a caller
## draws itself, or the effect of a low `ambient`; folding it in would make the light
## map's own falloff impossible to reason about.
##
##   var lights = light2d.create(320, 180)
##   defer: lights.release()
##   ...
##   lights.begin(rl.Color(r = 18, g = 20, b = 30, a = 255))   # the ambient floor
##   lights.add(torch)                                          # in light-map space
##   lights.end()
##   let full = rl.Rectangle(x = 0.0, y = 0.0, width = 320.0, height = 180.0)
##   lights.present(full, rl.Color(r = 255, g = 255, b = 255, a = 255))
import std.raylib as rl
import std.render.surface as surface

## A point light.
##
## `radius` is the distance at which the light reaches zero, in the same units as
## `x`/`y`.  `energy` scales the colour, so a caller can flicker a torch by
## animating one number rather than rebuilding the colour.
public struct Light:
    x: float
    y: float
    radius: float
    color: rl.Color
    energy: float


## A light: a position, a reach, a colour and a brightness.
public function create_light(x: float, y: float, radius: float, color: rl.Color) -> Light:
    return Light(x = x, y = y, radius = radius, color = color, energy = 1.0)

## The light map plus the glow texture it is drawn from.
public struct Lighting:
    target: surface.Surface
    glow: rl.Texture
    ## How many lights were added since `begin`.  A gate reads this: an empty map
    ## and a lit one are otherwise the same bytes, so "lighting ran" needs evidence.
    lights_drawn: int


extending Lighting:
    public static function create(width: int, height: int) -> Lighting:
        ## A target to accumulate into, and one soft radial texture that every
        ## light is a scaled tint of.
        ##
        ## One texture rather than one per light: the falloff shape is the same for
        ## all of them, so a light is `draw_texture_pro` with a tint and a size.  A
        ## texture per light would be the same pixels uploaded N times.
        let glow_image = rl.gen_image_gradient_radial(
            64, 64, 0.0, rl.Color(r = 255, g = 255, b = 255, a = 255), rl.Color(r = 0, g = 0, b = 0, a = 0)
        )
        defer:
            rl.unload_image(glow_image)
        return Lighting(
            target = surface.create(width, height),
            glow = rl.load_texture_from_image(glow_image),
            lights_drawn = 0,
        )

    public editable function release() -> void:
        this.target.release()
        if this.glow.width > 0:
            rl.unload_texture(this.glow)

    public editable function begin(ambient: rl.Color) -> void:
        ## Start a light map, filled with `ambient`.
        ##
        ## `ambient` is what the frame multiplies down to where no light reaches, so
        ## it is the module's most important parameter: pure black is a pitch-dark
        ## scene, and a mid grey is a dim room.  Clearing it per pass is why a frame
        ## cannot accumulate the previous one's light.
        this.lights_drawn = 0
        this.target.begin(ambient)

    public editable function add(light: Light) -> void:
        ## Add one light to the map, additively.
        if light.radius <= 0.0 or light.energy <= 0.0:
            return
        let size = light.radius * 2.0
        let tint = rl.Color(
            r = light.color.r,
            g = light.color.g,
            b = light.color.b,
            a = scale_alpha(light.color.a, light.energy),
        )
        rl.begin_blend_mode(rl.BlendMode.BLEND_ADDITIVE)
        let src = rl.Rectangle(x = 0.0, y = 0.0, width = float<-this.glow.width, height = float<-this.glow.height)
        let dst = rl.Rectangle(x = light.x - light.radius, y = light.y - light.radius, width = size, height = size)
        rl.draw_texture_pro(this.glow, src, dst, rl.Vector2(x = 0.0, y = 0.0), 0.0, tint)
        rl.end_blend_mode()
        this.lights_drawn += 1

    public function end() -> void:
        this.target.end()

    public editable function present(dst: rl.Rectangle, tint: rl.Color) -> void:
        ## Multiply the light map over whatever is currently being drawn.
        ##
        ## Multiply, not add or alpha-blend: the map holds how much light each pixel
        ## got, and brightness is a product.  `tint` scales the whole map, which is
        ## what a fade-to-black or a "flashlight dying" beat animates.
        let src = surface.source_rect(this.target.width, this.target.height)
        rl.begin_blend_mode(rl.BlendMode.BLEND_MULTIPLIED)
        rl.draw_texture_pro(this.target.texture(), src, dst, rl.Vector2(x = 0.0, y = 0.0), 0.0, tint)
        rl.end_blend_mode()


## An alpha scaled by `energy`, as a tint alpha: energy scales only the intensity,
## never hue, so a 0.5-energy red light is dark red rather than pink.
##
## **Clamped, not wrapped.**  `ubyte<-256.0` is the dangerous case: an energy above
## 1 would wrap to 0 and turn the brightest light into the dimmest, for exactly the
## frame a muzzle flash peaks.  Public because it is the module's one piece of
## arithmetic worth testing without a GL context.
public function scale_alpha(a: ubyte, energy: float) -> ubyte:
    var value = float<-a * energy
    if value <= 0.0:
        return 0ub
    if value >= 255.0:
        return 255ub
    return ubyte<-value
