## A 2D camera with the helpers `rl.Camera2D` does not have.
##
## raylib gives a `Camera2D` and `begin_mode_2d`; it gives no follow, no deadzone,
## no smoothing, no bounds clamp and no shake.  `std/box2d/camera.mt` is not a
## substitute: it is a world-unit camera for Box2D, applies a y-flip, and has no
## target or offset.
##
##   var cam = camera.Camera2DEx.create(viewport_w, viewport_h)
##   cam.set_bounds(level_pixel_width, level_pixel_height)
##   cam.deadzone = rl.Rectangle(x = 120.0, y = 90.0, width = 240.0, height = 180.0)
##   ...
##   cam.follow(player_position, dt)
##   cam.begin()
##   draw_world()
##   cam.end()
##
## **Bounds are the reason this exists** as much as following is.  All three
## shipped games baked `WINDOW_WIDTH`/`WINDOW_HEIGHT` into their movement clamps,
## so resizing the window would break their bounds logic.  A camera with bounds
## keeps the clamp in one place that can track the viewport.
import std.math
import std.raylib as rl

## A camera centred on a point, with follow behaviour and optional bounds.
public struct Camera2DEx:
    camera: rl.Camera2D
    viewport_width: float
    viewport_height: float
    deadzone: rl.Rectangle
    smoothing: float
    bounds_width: float
    bounds_height: float
    shake_amount: float
    shake_decay: float
    shake_offset: rl.Vector2
    pixel_snap: bool


## The raylib camera this drives.  `update` rewrites its target/offset.
## Viewport size in pixels; the camera keeps this much world visible.
## How far the followed target may move from the centre before the camera
## starts to follow.  A zero-width deadzone means "always centred".
## 0 is a hard lock, 1 is no movement at all.  Applied per frame as an
## exponential smoothing factor, so it is frame-rate independent.
## World bounds in pixels.  A negative width means unbounded, which is why
## the default is `-1` rather than zero (a zero-size level is legitimate).
## Current shake magnitude in pixels, decaying towards zero.
## Fraction of the remaining shake removed per second.
## Accumulated shake offset, recomputed each update.
## Snap the final target to whole pixels, for crisp pixel art.
extending Camera2DEx:
    public static function create(viewport_width: float, viewport_height: float) -> Camera2DEx:
        return Camera2DEx(
            camera = rl.Camera2D(
                offset = rl.Vector2(x = viewport_width / 2.0, y = viewport_height / 2.0),
                target = rl.Vector2(x = 0.0, y = 0.0),
                rotation = 0.0,
                zoom = 1.0,
            ),
            viewport_width = viewport_width,
            viewport_height = viewport_height,
            deadzone = rl.Rectangle(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
            smoothing = 0.0,
            bounds_width = -1.0,
            bounds_height = -1.0,
            shake_amount = 0.0,
            shake_decay = 4.0,
            shake_offset = rl.Vector2(x = 0.0, y = 0.0),
            pixel_snap = false,
        )

    public editable function set_bounds(width: float, height: float) -> void:
        ## Constrain the camera to a world of this pixel size, so its view never
        ## shows past the edges.  Pass a negative size to unbind that axis.
        this.bounds_width = width
        this.bounds_height = height

    public editable function snap_to(x: float, y: float) -> void:
        ## Jump straight to a target, skipping smoothing.  Use on level start.
        this.camera.target = rl.Vector2(x = x, y = y)
        this.apply_bounds()
        this.camera.offset = rl.Vector2(x = this.viewport_width / 2.0, y = this.viewport_height / 2.0)

    public editable function shake(amount: float) -> void:
        ## Start a shake.  The magnitude is in pixels; a second call replaces the
        ## current shake rather than adding to it, so repeated hits do not stack
        ## into a permanent earthquake.
        if amount > this.shake_amount:
            this.shake_amount = amount

    public editable function follow(x: float, y: float, dt: double) -> void:
        ## Follow a world position, respecting the deadzone, smoothing and bounds.
        ##
        ## The deadzone is centred on the current target: the camera moves only when
        ## the followed point leaves it, which is what stops a camera jittering on
        ## every small movement.
        var desired_x = this.camera.target.x
        var desired_y = this.camera.target.y
        if this.deadzone.width <= 0.0 or this.deadzone.height <= 0.0:
            desired_x = x
            desired_y = y
        else:
            let half_w = this.deadzone.width / 2.0
            let half_h = this.deadzone.height / 2.0
            if x > this.camera.target.x + half_w:
                desired_x = x - half_w
            if x < this.camera.target.x - half_w:
                desired_x = x + half_w
            if y > this.camera.target.y + half_h:
                desired_y = y - half_h
            if y < this.camera.target.y - half_h:
                desired_y = y + half_h
        if this.smoothing > 0.0:
            # Frame-rate independent exponential smoothing: the fraction of the
            # remaining distance covered in `dt` seconds.
            let rate = 1.0 - this.smoothing
            if rate <= 0.0:
                return
            let clamped_rate = if rate > 0.999: 0.999 else: rate
            let seconds = float<-dt
            let blend = float<-(1.0 - math.pow(double<-1.0 - double<-clamped_rate, double<-seconds))
            desired_x = this.camera.target.x + (desired_x - this.camera.target.x) * blend
            desired_y = this.camera.target.y + (desired_y - this.camera.target.y) * blend
        this.camera.target = rl.Vector2(x = desired_x, y = desired_y)
        this.apply_bounds()
        this.apply_shake(dt)
        this.camera.offset = rl.Vector2(x = this.viewport_width / 2.0, y = this.viewport_height / 2.0)
        if this.pixel_snap:
            this.camera.target = rl.Vector2(x = float<-int<-this.camera.target.x, y = float<-int<-this.camera.target.y)

    public editable function apply_bounds() -> void:
        ## Clamp the target so the visible rectangle stays inside the world.  The
        ## half-viewport offsets mean a level smaller than the viewport centres
        ## rather than clamping to an impossible range.
        if this.bounds_width <= 0.0 and this.bounds_height <= 0.0:
            return
        var x = this.camera.target.x
        var y = this.camera.target.y
        let half_w = this.viewport_width / (2.0 * this.camera.zoom)
        let half_h = this.viewport_height / (2.0 * this.camera.zoom)
        if this.bounds_width > 0.0:
            if this.bounds_width <= this.viewport_width / this.camera.zoom:
                x = this.bounds_width / 2.0
            else:
                if x < half_w:
                    x = half_w
                if x > this.bounds_width - half_w:
                    x = this.bounds_width - half_w
        if this.bounds_height > 0.0:
            if this.bounds_height <= this.viewport_height / this.camera.zoom:
                y = this.bounds_height / 2.0
            else:
                if y < half_h:
                    y = half_h
                if y > this.bounds_height - half_h:
                    y = this.bounds_height - half_h
        this.camera.target = rl.Vector2(x = x, y = y)

    public editable function apply_shake(dt: double) -> void:
        ## Decay the shake and recompute its offset.  Uses a deterministic
        ## oscillation rather than the RNG, so a headless run reproduces exactly.
        if this.shake_amount <= 0.0:
            this.shake_offset = rl.Vector2(x = 0.0, y = 0.0)
            return
        this.shake_amount -= this.shake_amount * this.shake_decay * float<-dt
        if this.shake_amount < 0.01:
            this.shake_amount = 0.0
            this.shake_offset = rl.Vector2(x = 0.0, y = 0.0)
            return
        # Two different frequencies so the motion does not look like a sine.
        let phase = this.shake_amount * 37.0
        this.shake_offset = rl.Vector2(
            x = float<-math.sin(double<-phase) * this.shake_amount,
            y = float<-math.cos(double<-phase * 1.7) * this.shake_amount,
        )

    public function render_camera() -> rl.Camera2D:
        ## The camera to hand to raylib: the base camera plus the shake offset, so a
        ## shake never corrupts the stored target.
        return this.camera.with(offset = rl.Vector2(
            x = this.camera.offset.x + this.shake_offset.x, y = this.camera.offset.y + this.shake_offset.y
        ))

    public function begin() -> void:
        rl.begin_mode_2d(this.render_camera())

    public function end() -> void:
        rl.end_mode_2d()

    public function visible_rect() -> rl.Rectangle:
        ## The world-space rectangle currently visible, for tile culling.
        let half_w = this.viewport_width / (2.0 * this.camera.zoom)
        let half_h = this.viewport_height / (2.0 * this.camera.zoom)
        return rl.Rectangle(
            x = this.camera.target.x - half_w,
            y = this.camera.target.y - half_h,
            width = half_w * 2.0,
            height = half_h * 2.0,
        )

    public function target_position() -> rl.Vector2:
        return this.camera.target
