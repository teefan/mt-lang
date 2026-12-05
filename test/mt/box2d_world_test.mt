import std.box2d.world as b2_world


@[test]
function test_world_create_step_release() -> void:
    var world = b2_world.World.create(vec2(x = 0.0, y = 9.8))
    expect(world.is_valid())
    let gravity = world.gravity()
    expect(gravity.y > 9.79 and gravity.y < 9.81)
    world.step(1.0 / 60.0)
    world.release()
    expect(not world.is_valid())
