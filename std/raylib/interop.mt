## Conversions between Milk Tea's built-in vectors and raylib's vector types.

import std.raylib as rl


extending rl.Vector2:
    public function to_vec2() -> vec2:
        return vec2(x = this.x, y = this.y)


    public static function from_vec2(value: vec2) -> rl.Vector2:
        return rl.Vector2(x = value.x, y = value.y)


extending rl.Vector3:
    public function to_vec3() -> vec3:
        return vec3(x = this.x, y = this.y, z = this.z)


    public static function from_vec3(value: vec3) -> rl.Vector3:
        return rl.Vector3(x = value.x, y = value.y, z = value.z)


extending rl.Vector4:
    public function to_vec4() -> vec4:
        return vec4(x = this.x, y = this.y, z = this.z, w = this.w)


    public static function from_vec4(value: vec4) -> rl.Vector4:
        return rl.Vector4(x = value.x, y = value.y, z = value.z, w = value.w)
