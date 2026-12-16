## Engine value types: `Rect`, tint/color helpers, and zero-safe descriptor
## defaults shared by the renderer and input subsystems.
##
## Pure module: no SDL3 dependency.

import std.color as color

public type Color = color.Color

public const WHITE: Color = color.WHITE
public const BLACK: Color = color.BLACK
public const RED: Color = color.RED
public const GREEN: Color = color.GREEN
public const BLUE: Color = color.BLUE
public const YELLOW: Color = color.YELLOW
public const CYAN: Color = color.CYAN
public const MAGENTA: Color = color.MAGENTA
public const TRANSPARENT: Color = color.TRANSPARENT


public function rgb(r: ubyte, g: ubyte, b: ubyte) -> Color:
    return color.Color.from_rgba(r, g, b, 255)


public function rgba(r: ubyte, g: ubyte, b: ubyte, a: ubyte) -> Color:
    return color.Color.from_rgba(r, g, b, a)

public struct Rect:
    x: float
    y: float
    width: float
    height: float


extending Rect:
    public static function create(
        x: float = 0.0,
        y: float = 0.0,
        width: float = 0.0,
        height: float = 0.0,
    ) -> Rect:
        return Rect(x = x, y = y, width = width, height = height)

    public static function from_bounds(left: float, top: float, right: float, bottom: float) -> Rect:
        return Rect(x = left, y = top, width = right - left, height = bottom - top)

    public function right() -> float:
        return this.x + this.width

    public function bottom() -> float:
        return this.y + this.height

    public function center() -> vec2:
        return vec2(x = this.x + this.width * 0.5, y = this.y + this.height * 0.5)

    public function area() -> float:
        if this.width <= 0.0 or this.height <= 0.0:
            return 0.0
        return this.width * this.height

    public function contains(point: vec2) -> bool:
        if this.width <= 0.0 or this.height <= 0.0:
            return false
        return (
            point.x >= this.x
            and point.x <= this.right()
            and point.y >= this.y
            and point.y <= this.bottom()
        )

    public function intersects(other: Rect) -> bool:
        if this.width <= 0.0 or this.height <= 0.0 or other.width <= 0.0 or other.height <= 0.0:
            return false
        return (
            this.x < other.right()
            and this.right() > other.x
            and this.y < other.bottom()
            and this.bottom() > other.y
        )

public const DEFAULT_SCALE: float = 1.0
public const DEFAULT_TINT: Color = color.WHITE
public const DEFAULT_UV: Rect = Rect(x = 0.0, y = 0.0, width = 1.0, height = 1.0)


public function resolve_tint(value: Color) -> Color:
    if value.r == 0ub and value.g == 0ub and value.b == 0ub and value.a == 0ub:
        return WHITE
    return value

public struct ColorF:
    r: float
    g: float
    b: float
    a: float

public const WHITE_F: ColorF = ColorF(r = 1.0, g = 1.0, b = 1.0, a = 1.0)
public const TRANSPARENT_F: ColorF = ColorF(r = 0.0, g = 0.0, b = 0.0, a = 0.0)


function clamp01(value: float) -> float:
    if value < 0.0:
        return 0.0
    if value > 1.0:
        return 1.0
    return value


extending ColorF:
    public static function from_rgba(r: float, g: float, b: float, a: float = 1.0) -> ColorF:
        return ColorF(r = r, g = g, b = b, a = a)

    public static function from_color(value: Color) -> ColorF:
        return ColorF(
            r = (float<-value.r) / 255.0,
            g = (float<-value.g) / 255.0,
            b = (float<-value.b) / 255.0,
            a = (float<-value.a) / 255.0,
        )

    public function to_color() -> Color:
        return color.Color(
            r = ubyte<-(clamp01(this.r) * 255.0 + 0.5),
            g = ubyte<-(clamp01(this.g) * 255.0 + 0.5),
            b = ubyte<-(clamp01(this.b) * 255.0 + 0.5),
            a = ubyte<-(clamp01(this.a) * 255.0 + 0.5),
        )
