## Box2D world-space to raylib screen-space camera.

import std.box2d as b2
import std.raylib as rl


public struct Camera:
    center: b2.Vec2
    zoom: float
    width: float
    height: float


extending Camera:
    public function screen_to_world(screen: rl.Vector2) -> b2.Vec2:
        let horizontal = screen.x / this.width
        let vertical = (this.height - screen.y) / this.height
        let aspect = this.width / this.height
        let extents = b2.Vec2(x = this.zoom * aspect, y = this.zoom)
        let lower = b2.Vec2(x = this.center.x - extents.x, y = this.center.y - extents.y)
        let upper = b2.Vec2(x = this.center.x + extents.x, y = this.center.y + extents.y)
        return b2.Vec2(
            x = (1.0 - horizontal) * lower.x + horizontal * upper.x,
            y = (1.0 - vertical) * lower.y + vertical * upper.y
        )


    public function world_to_screen(world: b2.Vec2) -> rl.Vector2:
        let aspect = this.width / this.height
        let extents = b2.Vec2(x = this.zoom * aspect, y = this.zoom)
        let lower = b2.Vec2(x = this.center.x - extents.x, y = this.center.y - extents.y)
        let upper = b2.Vec2(x = this.center.x + extents.x, y = this.center.y + extents.y)
        let horizontal = (world.x - lower.x) / (upper.x - lower.x)
        let vertical = (world.y - lower.y) / (upper.y - lower.y)
        return rl.Vector2(x = horizontal * this.width, y = (1.0 - vertical) * this.height)


    public function pixels_per_world_unit() -> float:
        return this.height / (2.0 * this.zoom)
