## Small manual wrapper over a Box2D world handle.
##
## This deliberately does not auto-release: callers own the world and call
## release() when its level or test lifetime ends.

import std.box2d as b2


public const DEFAULT_SUB_STEP_COUNT: int = 4


public struct World:
    id: b2.WorldId


extending World:
    public static function create(gravity: vec2) -> World:
        var definition = b2.default_world_def()
        definition.gravity = b2.Vec2(x = gravity.x, y = gravity.y)
        return World(id = b2.create_world(definition))


    public function is_valid() -> bool:
        return b2.world_is_valid(this.id)


    public function gravity() -> vec2:
        let value = b2.world_get_gravity(this.id)
        return vec2(x = value.x, y = value.y)


    public editable function step(time_step: float) -> void:
        b2.world_step(this.id, time_step, DEFAULT_SUB_STEP_COUNT)


    public editable function release() -> void:
        if b2.world_is_valid(this.id):
            b2.destroy_world(this.id)
        this.id = b2.b2_nullWorldId
