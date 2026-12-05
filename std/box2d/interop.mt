## Conversions between Box2D math types, Milk Tea vectors, and raylib colors.

import std.box2d as b2
import std.math as math
import std.raylib as rl


extending b2.Vec2:
    public function to_vec2() -> vec2:
        return vec2(x = this.x, y = this.y)


    public function to_vector2() -> rl.Vector2:
        return rl.Vector2(x = this.x, y = this.y)


    public static function from_vec2(value: vec2) -> b2.Vec2:
        return b2.Vec2(x = value.x, y = value.y)


    public static function from_vector2(value: rl.Vector2) -> b2.Vec2:
        return b2.Vec2(x = value.x, y = value.y)


extending b2.Rot:
    public function to_angle() -> float:
        return float<-math.atan2(double<-this.s, double<-this.c)


public function make_rot(angle: float) -> b2.Rot:
    let cs = b2.compute_cos_sin(angle)
    return b2.Rot(c = cs.cosine, s = cs.sine)


public function hex_to_color(color: b2.HexColor) -> rl.Color:
    let value = uint<-color
    return rl.Color(
        r = ubyte<-((value >> 16) & 0xFFu),
        g = ubyte<-((value >> 8) & 0xFFu),
        b = ubyte<-(value & 0xFFu),
        a = 255ub
    )
