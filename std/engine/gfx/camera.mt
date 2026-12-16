## `Camera2D` and `Camera3D` view/projection helpers over MilkTea's native
## `vec*`/`mat4` types and `std.linear_algebra`.

import std.engine.types as types
import std.linear_algebra
import std.math as math

public const DEFAULT_FOV_Y: float = 1.0471975511965976
public const DEFAULT_NEAR_PLANE: float = 0.1
public const DEFAULT_FAR_PLANE: float = 100.0
public const DEFAULT_ORTHO_HEIGHT: float = 10.0

public enum CameraProjection: int
    PERSPECTIVE = 0
    ORTHOGRAPHIC = 1


public function mat4_mul_vec4(matrix: mat4, value: vec4) -> vec4:
    let c0 = matrix.col0
    let c1 = matrix.col1
    let c2 = matrix.col2
    let c3 = matrix.col3
    return vec4(
        x = c0.x * value.x + c1.x * value.y + c2.x * value.z + c3.x * value.w,
        y = c0.y * value.x + c1.y * value.y + c2.y * value.z + c3.y * value.w,
        z = c0.z * value.x + c1.z * value.y + c2.z * value.z + c3.z * value.w,
        w = c0.w * value.x + c1.w * value.y + c2.w * value.z + c3.w * value.w,
    )


public function mat4_mul(left: mat4, right: mat4) -> mat4:
    return mat4(
        col0 = mat4_mul_vec4(left, right.col0),
        col1 = mat4_mul_vec4(left, right.col1),
        col2 = mat4_mul_vec4(left, right.col2),
        col3 = mat4_mul_vec4(left, right.col3),
    )


public function mat4_translation(offset: vec3) -> mat4:
    return mat4(
        col0 = vec4(x = 1.0, y = 0.0, z = 0.0, w = 0.0),
        col1 = vec4(x = 0.0, y = 1.0, z = 0.0, w = 0.0),
        col2 = vec4(x = 0.0, y = 0.0, z = 1.0, w = 0.0),
        col3 = vec4(x = offset.x, y = offset.y, z = offset.z, w = 1.0),
    )


public function mat4_scale(factor: vec3) -> mat4:
    return mat4(
        col0 = vec4(x = factor.x, y = 0.0, z = 0.0, w = 0.0),
        col1 = vec4(x = 0.0, y = factor.y, z = 0.0, w = 0.0),
        col2 = vec4(x = 0.0, y = 0.0, z = factor.z, w = 0.0),
        col3 = vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
    )


public function mat4_rotation_x(angle: float) -> mat4:
    let c = float<-math.cos(double<-angle)
    let s = float<-math.sin(double<-angle)
    return mat4(
        col0 = vec4(x = 1.0, y = 0.0, z = 0.0, w = 0.0),
        col1 = vec4(x = 0.0, y = c, z = s, w = 0.0),
        col2 = vec4(x = 0.0, y = -s, z = c, w = 0.0),
        col3 = vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
    )


public function mat4_rotation_y(angle: float) -> mat4:
    let c = float<-math.cos(double<-angle)
    let s = float<-math.sin(double<-angle)
    return mat4(
        col0 = vec4(x = c, y = 0.0, z = -s, w = 0.0),
        col1 = vec4(x = 0.0, y = 1.0, z = 0.0, w = 0.0),
        col2 = vec4(x = s, y = 0.0, z = c, w = 0.0),
        col3 = vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
    )


public function mat4_rotation_z(angle: float) -> mat4:
    let c = float<-math.cos(double<-angle)
    let s = float<-math.sin(double<-angle)
    return mat4(
        col0 = vec4(x = c, y = s, z = 0.0, w = 0.0),
        col1 = vec4(x = -s, y = c, z = 0.0, w = 0.0),
        col2 = vec4(x = 0.0, y = 0.0, z = 1.0, w = 0.0),
        col3 = vec4(x = 0.0, y = 0.0, z = 0.0, w = 1.0),
    )

public struct Camera2D:
    position: vec2
    zoom: float
    rotation: float
    viewport: types.Rect


extending Camera2D:
    public static function create() -> Camera2D:
        return Camera2D(
            position = vec2(x = 0.0, y = 0.0),
            zoom = 1.0,
            rotation = 0.0,
            viewport = types.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
        )

    public static function for_viewport(viewport: types.Rect) -> Camera2D:
        return Camera2D(
            position = viewport.center(),
            zoom = 1.0,
            rotation = 0.0,
            viewport = viewport,
        )

    public function safe_zoom() -> float:
        if this.zoom <= 0.0:
            return 1.0
        return this.zoom

    public function viewport_center() -> vec2:
        return vec2(
            x = this.viewport.x + this.viewport.width * 0.5,
            y = this.viewport.y + this.viewport.height * 0.5,
        )

    public function world_to_screen(world: vec2) -> vec2:
        let z = this.safe_zoom()
        let c = float<-math.cos(double<-this.rotation)
        let s = float<-math.sin(double<-this.rotation)
        let dx = (world.x - this.position.x) * z
        let dy = (world.y - this.position.y) * z
        let rx = dx * c - dy * s
        let ry = dx * s + dy * c
        let center = this.viewport_center()
        return vec2(x = center.x + rx, y = center.y + ry)

    public function screen_to_world(screen: vec2) -> vec2:
        let z = this.safe_zoom()
        let c = float<-math.cos(double<-this.rotation)
        let s = float<-math.sin(double<-this.rotation)
        let center = this.viewport_center()
        let sx = (screen.x - center.x) / z
        let sy = (screen.y - center.y) / z
        let dx = sx * c + sy * s
        let dy = -sx * s + sy * c
        return vec2(x = this.position.x + dx, y = this.position.y + dy)

    public function matrix() -> mat4:
        let width = this.viewport.width
        let height = this.viewport.height
        if width <= 0.0 or height <= 0.0:
            return mat4.identity()
        let z = this.safe_zoom()
        let c = float<-math.cos(double<-this.rotation)
        let s = float<-math.sin(double<-this.rotation)
        let half_w = width * 0.5
        let half_h = height * 0.5
        let ax = c * z / half_w
        let bx = -s * z / half_w
        let ay = -s * z / half_h
        let by = -c * z / half_h
        let tx = -(this.position.x * ax + this.position.y * bx)
        let ty = -(this.position.x * ay + this.position.y * by)
        return mat4(
            col0 = vec4(x = ax, y = ay, z = 0.0, w = 0.0),
            col1 = vec4(x = bx, y = by, z = 0.0, w = 0.0),
            col2 = vec4(x = 0.0, y = 0.0, z = 1.0, w = 0.0),
            col3 = vec4(x = tx, y = ty, z = 0.0, w = 1.0),
        )

    public editable function pan(delta: vec2) -> void:
        this.position = this.position + delta

    public editable function zoom_by(factor: float) -> void:
        this.zoom = this.safe_zoom() * factor

public struct Camera3D:
    position: vec3
    target: vec3
    up: vec3
    fov_y: float
    near_plane: float
    far_plane: float
    projection: CameraProjection
    ortho_height: float


extending Camera3D:
    public static function create() -> Camera3D:
        return Camera3D(
            position = vec3(x = 0.0, y = 0.0, z = 3.0),
            target = vec3(x = 0.0, y = 0.0, z = 0.0),
            up = vec3(x = 0.0, y = 1.0, z = 0.0),
            fov_y = DEFAULT_FOV_Y,
            near_plane = DEFAULT_NEAR_PLANE,
            far_plane = DEFAULT_FAR_PLANE,
            projection = CameraProjection.PERSPECTIVE,
            ortho_height = DEFAULT_ORTHO_HEIGHT,
        )

    public function view_matrix() -> mat4:
        var forward = this.target - this.position
        if forward.length_squared() <= 0.0000001:
            forward = vec3(x = 0.0, y = 0.0, z = 1.0)
        else:
            forward = forward.normalized()
        var right = this.up.cross(forward)
        if right.length_squared() <= 0.0000001:
            right = vec3(x = 1.0, y = 0.0, z = 0.0)
        else:
            right = right.normalized()
        let true_up = forward.cross(right).normalized()
        let position = this.position
        let tx = -(right.x * position.x + right.y * position.y + right.z * position.z)
        let ty = -(true_up.x * position.x + true_up.y * position.y + true_up.z * position.z)
        let tz = -(forward.x * position.x + forward.y * position.y + forward.z * position.z)
        return mat4(
            col0 = vec4(x = right.x, y = true_up.x, z = forward.x, w = 0.0),
            col1 = vec4(x = right.y, y = true_up.y, z = forward.y, w = 0.0),
            col2 = vec4(x = right.z, y = true_up.z, z = forward.z, w = 0.0),
            col3 = vec4(x = tx, y = ty, z = tz, w = 1.0),
        )

    public function projection_matrix(aspect: float) -> mat4:
        let safe_aspect = if aspect <= 0.0: 1.0 else: aspect
        let near_plane = if this.near_plane <= 0.0: 0.001 else: this.near_plane
        let far_plane = if this.far_plane <= near_plane: near_plane + 1.0 else: this.far_plane
        if this.projection == CameraProjection.ORTHOGRAPHIC:
            let height = if this.ortho_height <= 0.0: DEFAULT_ORTHO_HEIGHT else: this.ortho_height
            let x_scale = 2.0 / (height * safe_aspect)
            let y_scale = 2.0 / height
            let z_scale = 1.0 / (far_plane - near_plane)
            return mat4(
                col0 = vec4(x = x_scale, y = 0.0, z = 0.0, w = 0.0),
                col1 = vec4(x = 0.0, y = y_scale, z = 0.0, w = 0.0),
                col2 = vec4(x = 0.0, y = 0.0, z = z_scale, w = 0.0),
                col3 = vec4(x = 0.0, y = 0.0, z = -near_plane * z_scale, w = 1.0),
            )
        let fov = if this.fov_y <= 0.0: DEFAULT_FOV_Y else: this.fov_y
        let y_scale = 1.0 / float<-math.tan(double<-(fov * 0.5))
        let x_scale = y_scale / safe_aspect
        let z_scale = far_plane / (far_plane - near_plane)
        let z_translate = -(far_plane * near_plane) / (far_plane - near_plane)
        return mat4(
            col0 = vec4(x = x_scale, y = 0.0, z = 0.0, w = 0.0),
            col1 = vec4(x = 0.0, y = y_scale, z = 0.0, w = 0.0),
            col2 = vec4(x = 0.0, y = 0.0, z = z_scale, w = 1.0),
            col3 = vec4(x = 0.0, y = 0.0, z = z_translate, w = 0.0),
        )

    public function view_projection(aspect: float) -> mat4:
        return mat4_mul(this.projection_matrix(aspect), this.view_matrix())
