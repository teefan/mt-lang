import std.box2d as b2
import std.box2d.camera as b2_camera
import std.raylib as rl


@[test]
function test_camera_round_trip() -> void:
    let camera = b2_camera.Camera(
        center = b2.Vec2(x = 10.0, y = -4.0),
        zoom = 8.0,
        width = 1280.0,
        height = 720.0,
    )
    let screen = rl.Vector2(x = 320.0, y = 180.0)
    let world = camera.screen_to_world(screen)
    let back = camera.world_to_screen(world)
    expect(back.x > screen.x - 0.001 and back.x < screen.x + 0.001)
    expect(back.y > screen.y - 0.001 and back.y < screen.y + 0.001)
    expect(camera.pixels_per_world_unit() > 0.0)
