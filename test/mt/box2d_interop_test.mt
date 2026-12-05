import std.box2d as b2
import std.box2d.interop as b2_interop
import std.raylib as rl


@[test]
function test_box2d_vector_and_angle_interop() -> void:
    let point = vec2(x = 3.0, y = -4.0)
    let b2_point = b2.Vec2.from_vec2(point)
    expect_eq(b2_point.to_vec2().y, point.y)

    let screen = rl.Vector2(x = 10.0, y = 20.0)
    let from_screen = b2.Vec2.from_vector2(screen)
    expect_eq(from_screen.to_vector2().x, screen.x)

    let angle = 0.75
    let rotated = b2_interop.make_rot(angle)
    let angle_back = rotated.to_angle()
    expect(angle_back > angle - 0.0001)
    expect(angle_back < angle + 0.0001)


@[test]
function test_box2d_hex_color_conversion() -> void:
    let color = b2_interop.hex_to_color(b2.HexColor.b2_colorRed)
    expect_eq(color.r, 255ub)
    expect_eq(color.g, 0ub)
    expect_eq(color.b, 0ub)
    expect_eq(color.a, 255ub)
