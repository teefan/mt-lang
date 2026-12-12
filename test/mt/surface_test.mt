## `std/render/surface`: the arithmetic a render target has to get right.
## Run via `mtc test test/mt/`.
##
## The drawing needs a GL context, so the module is shaped to keep the two things
## that are easy to get wrong — the flip constant and the world-to-surface
## projection — as pure functions.  Those are what these tests pin; the drawing
## itself is exercised by the showcase's minimap under Xvfb.
import std.render.surface as surface


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


# ── the flip ──
@[test]
function test_source_rect_is_vertically_flipped() -> void:
    ## A render texture is stored bottom-up, so presenting it needs a negative
    ## height.  A zero or positive height gives an upside-down or empty picture,
    ## and both have shipped before.
    let src = surface.source_rect(320, 180)
    expect_eq(src.x, 0.0, "starts at the left edge")
    expect_eq(src.width, 320.0, "full width")
    expect_eq(src.height, -180.0, "negative height flips the rows back")


@[test]
function test_source_rect_follows_the_size() -> void:
    let small = surface.source_rect(16, 9)
    let large = surface.source_rect(1600, 900)
    expect_eq(small.width, 16.0)
    expect_eq(small.height, -9.0)
    expect_eq(large.width, 1600.0)
    expect_eq(large.height, -900.0)


# ── the projection ──
@[test]
function test_projection_is_uniform_and_centred() -> void:
    ## A 400x400 world into a 200x100 surface: the limiting axis is the vertical
    ## one, so the scale is 0.25 and the drawn world is 100 wide, leaving bars
    ## either side.  Scaling the axes independently would stretch the map.
    let p = surface.project(400.0, 400.0, 200, 100)
    expect(near(p.scale, 0.25, 0.0001), "the tighter axis sets the scale")
    expect(near(p.offset_x, 50.0, 0.0001), "centred horizontally")
    expect(near(p.offset_y, 0.0, 0.0001), "no vertical bar")
    let (x, y) = surface.map_point(p, 400.0, 400.0)
    expect(near(x, 150.0, 0.0001), "the world's right edge lands mid-bar right")
    expect(near(y, 100.0, 0.0001), "the world's bottom edge is the surface bottom")


@[test]
function test_projection_maps_the_origin_to_the_offset() -> void:
    let p = surface.project(800.0, 600.0, 160, 120)
    let (x, y) = surface.map_point(p, 0.0, 0.0)
    expect(near(x, p.offset_x, 0.0001), "origin x maps to the offset")
    expect(near(y, p.offset_y, 0.0001), "origin y maps to the offset")


@[test]
function test_projection_keeps_a_square_world_square() -> void:
    ## The property a minimap must have: one scale for both axes.
    let p = surface.project(1000.0, 1000.0, 64, 64)
    let (x0, y0) = surface.map_point(p, 0.0, 0.0)
    let (x1, y1) = surface.map_point(p, 1000.0, 1000.0)
    expect(near(x1 - x0, y1 - y0, 0.0001), "equal spans on both axes")


@[test]
function test_projection_handles_a_degenerate_size() -> void:
    ## A zero-sized world or surface must not divide by zero.  `Viewport` has the
    ## same rule for the same reason: a public function on a struct a caller can
    ## construct by hand has to survive a bad value.
    let p = surface.project(0.0, 0.0, 100, 100)
    expect(near(p.scale, 1.0, 0.0001), "falls back to one-to-one")
    expect(near(p.offset_x, 0.0, 0.0001))
    expect(near(p.offset_y, 0.0, 0.0001))
    let q = surface.project(400.0, 300.0, 0, 0)
    expect(near(q.scale, 1.0, 0.0001), "a zero surface also falls back")
