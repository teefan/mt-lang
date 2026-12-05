import std.raylib as rl
import std.raylib.interop


@[test]
function test_vector_conversions_round_trip() -> void:
    let native2 = vec2(x = 1.5, y = -2.25)
    let rl2 = rl.Vector2.from_vec2(native2)
    expect_eq(rl2.to_vec2().x, native2.x)
    expect_eq(rl2.to_vec2().y, native2.y)

    let native3 = vec3(x = 1.0, y = 2.0, z = 3.0)
    let rl3 = rl.Vector3.from_vec3(native3)
    expect_eq(rl3.to_vec3().z, native3.z)

    let native4 = vec4(x = 1.0, y = 2.0, z = 3.0, w = 4.0)
    let rl4 = rl.Vector4.from_vec4(native4)
    expect_eq(rl4.to_vec4().w, native4.w)
