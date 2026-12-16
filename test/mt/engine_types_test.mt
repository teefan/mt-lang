import std.engine.types as types


@[test]
function test_rect_basics() -> void:
    let rect = types.Rect.create(x = 10.0, y = 20.0, width = 30.0, height = 40.0)
    expect(rect.right() == 40.0)
    expect(rect.bottom() == 60.0)
    expect(rect.area() == 1200.0)

    let center = rect.center()
    expect(center.x == 25.0 and center.y == 40.0)
    expect(rect.contains(vec2(x = 10.0, y = 20.0)))
    expect(rect.contains(vec2(x = 40.0, y = 60.0)))
    expect(not rect.contains(vec2(x = 41.0, y = 60.0)))

    let bounds = types.Rect.from_bounds(10.0, 20.0, 40.0, 60.0)
    expect(bounds.x == rect.x and bounds.y == rect.y)
    expect(bounds.width == rect.width and bounds.height == rect.height)

    let overlap = types.Rect.create(x = 30.0, y = 40.0, width = 30.0, height = 30.0)
    expect(rect.intersects(overlap))
    let far_away = types.Rect.create(x = 100.0, y = 100.0, width = 5.0, height = 5.0)
    expect(not rect.intersects(far_away))

    let empty = zero[types.Rect]
    expect(empty.area() == 0.0)
    expect(not empty.contains(vec2(x = 0.0, y = 0.0)))


@[test]
function test_engine_color_helpers() -> void:
    let c = types.rgb(24, 28, 36)
    expect_eq(c.r, 24)
    expect_eq(c.g, 28)
    expect_eq(c.b, 36)
    expect_eq(c.a, 255)

    let with_alpha = types.rgba(1, 2, 3, 4)
    expect_eq(with_alpha.r, 1)
    expect_eq(with_alpha.a, 4)

    expect_eq(types.WHITE.r, 255)
    expect_eq(types.WHITE.g, 255)
    expect_eq(types.WHITE.b, 255)
    expect_eq(types.WHITE.a, 255)
    expect_eq(types.DEFAULT_TINT.r, 255)
    expect_eq(types.DEFAULT_TINT.a, 255)
    expect(types.DEFAULT_UV.width == 1.0 and types.DEFAULT_UV.height == 1.0)
    expect(types.DEFAULT_SCALE == 1.0)


@[test]
function test_color_f_conversion() -> void:
    let f = types.ColorF.from_color(types.rgba(255, 128, 0, 128))
    expect(f.r == 1.0)
    expect(f.g > 0.5019 and f.g < 0.5021)
    expect(f.b == 0.0)
    expect(f.a > 0.5019 and f.a < 0.5021)

    let back = f.to_color()
    expect_eq(back.r, 255)
    expect_eq(back.g, 128)
    expect_eq(back.b, 0)
    expect_eq(back.a, 128)

    let clamped = types.ColorF.from_rgba(2.0, -1.0, 0.5, 0.0).to_color()
    expect_eq(clamped.r, 255)
    expect_eq(clamped.g, 0)
    expect_eq(clamped.b, 128)
    expect_eq(clamped.a, 0)

    let white = types.WHITE_F
    expect(white.r == 1.0 and white.g == 1.0 and white.b == 1.0 and white.a == 1.0)
    expect(types.TRANSPARENT_F.a == 0.0)

    let zero_tint = types.resolve_tint(zero[types.Color])
    expect(zero_tint.r == 255 and zero_tint.g == 255 and zero_tint.b == 255 and zero_tint.a == 255)
    let explicit_black = types.resolve_tint(types.BLACK)
    expect(explicit_black.r == 0 and explicit_black.g == 0 and explicit_black.b == 0 and explicit_black.a == 255)
