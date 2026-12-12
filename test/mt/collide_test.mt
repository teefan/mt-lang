## Collision shapes, overlap boundaries, and swept movement.
## Run via `mtc test test/mt/`.
##
## The point of this module is that four games wrote the same three tests by
## hand and disagreed at the boundary.  So the boundary is what these pin:
## touching is not overlapping, and a swept move stops at the surface rather
## than inside it.
import std.collide as collide


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


# ── construction ──
@[test]
function test_from_corners_centres_the_box() -> void:
    let box = collide.Rect.from_corners(10.0, 20.0, 40.0, 10.0)
    expect(near(box.cx, 30.0, 0.001), "centre x")
    expect(near(box.cy, 25.0, 0.001), "centre y")
    expect(near(box.half_w, 20.0, 0.001), "half width")
    expect(near(box.half_h, 5.0, 0.001), "half height")


@[test]
function test_edges_come_from_centre_and_half_extent() -> void:
    let box = collide.Rect.create(100.0, 50.0, 10.0, 4.0)
    expect(near(box.left(), 90.0, 0.001))
    expect(near(box.right(), 110.0, 0.001))
    expect(near(box.top(), 46.0, 0.001))
    expect(near(box.bottom(), 54.0, 0.001))


# ── rect/rect: the boundary the hand-written copies disagreed on ──
@[test]
function test_separated_rects_do_not_overlap() -> void:
    let a = collide.Rect.create(0.0, 0.0, 5.0, 5.0)
    let b = collide.Rect.create(20.0, 0.0, 5.0, 5.0)
    expect(not a.overlaps(b), "far apart")
    expect(not b.overlaps(a), "symmetric")


@[test]
function test_touching_edges_do_not_overlap() -> void:
    # a spans x [-5, 5]; b spans x [5, 15].  They share the line x=5.
    let a = collide.Rect.create(0.0, 0.0, 5.0, 5.0)
    let b = collide.Rect.create(10.0, 0.0, 5.0, 5.0)
    expect(not a.overlaps(b), "sharing an edge is not a collision")
    expect(not b.overlaps(a), "and it is symmetric")


@[test]
function test_overlapping_rects_do_overlap() -> void:
    let a = collide.Rect.create(0.0, 0.0, 5.0, 5.0)
    let b = collide.Rect.create(9.0, 0.0, 5.0, 5.0)
    expect(a.overlaps(b), "one pixel of penetration")
    expect(b.overlaps(a))


@[test]
function test_corner_gap_is_not_an_overlap() -> void:
    # Separated on both axes: the classic case a single-axis test gets wrong.
    let a = collide.Rect.create(0.0, 0.0, 5.0, 5.0)
    let b = collide.Rect.create(20.0, 20.0, 5.0, 5.0)
    expect(not a.overlaps(b), "diagonal gap")


@[test]
function test_overlaps_with_margin_is_the_reach_check() -> void:
    # `collect` hand-wrote exactly this for its gem pickup radius.
    let body = collide.Rect.create(0.0, 0.0, 5.0, 5.0)
    let gem = collide.Rect.create(14.0, 0.0, 2.0, 2.0)
    expect(not body.overlaps(gem), "not touching")
    # The gap between the right edge (5) and the gem's left edge (12) is 7.
    expect(body.overlaps_with_margin(gem, 8.0), "within reach after growing")
    expect(not body.overlaps_with_margin(gem, 3.0), "still out of reach")


@[test]
function test_contains_is_strict_at_the_boundary() -> void:
    let box = collide.Rect.create(0.0, 0.0, 10.0, 10.0)
    expect(box.contains(0.0, 0.0), "centre is inside")
    expect(box.contains(9.999, 0.0), "just inside")
    expect(not box.contains(10.0, 0.0), "the edge itself is not inside")


# ── circle tests ──
@[test]
function test_circles_overlap_by_sum_of_radii() -> void:
    let a = collide.Circle.create(0.0, 0.0, 5.0)
    let b = collide.Circle.create(8.0, 0.0, 5.0)
    expect(a.overlaps_circle(b), "radii sum to 10, centres 8 apart")
    let c = collide.Circle.create(10.0, 0.0, 5.0)
    expect(not a.overlaps_circle(c), "exactly touching is not overlapping")


@[test]
function test_circle_against_rect_uses_the_nearest_point() -> void:
    let box = collide.Rect.create(0.0, 0.0, 10.0, 10.0)
    let inside_edge = collide.Circle.create(9.0, 0.0, 2.0)
    expect(inside_edge.overlaps_rect(box), "circle crossing the right edge")
    let outside = collide.Circle.create(20.0, 0.0, 2.0)
    expect(not outside.overlaps_rect(box), "far outside")
    let touching_outside = collide.Circle.create(12.0, 0.0, 2.0)
    expect(not touching_outside.overlaps_rect(box), "tangent from outside")


@[test]
function test_closest_point_is_clamped_into_the_box() -> void:
    let box = collide.Rect.create(0.0, 0.0, 10.0, 10.0)
    let (nx, ny) = collide.closest_point_on_rect(box, 50.0, 0.0)
    expect(near(nx, 10.0, 0.001), "clamped to the right edge")
    expect(near(ny, 0.0, 0.001), "y already inside")
    let (ix, iy) = collide.closest_point_on_rect(box, 1.0, 2.0)
    expect(near(ix, 1.0, 0.001), "an interior point is its own nearest point")
    expect(near(iy, 2.0, 0.001))


# ── swept movement ──
function wall_at_100() -> collide.Rect:
    # A thin wall: x [100, 104], tall enough to block any test body.
    return collide.Rect.create(102.0, 0.0, 2.0, 100.0)


@[test]
function test_move_with_no_solids_is_a_plain_translation() -> void:
    let none: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    let hit = collide.move_and_collide(0.0, 0.0, 5.0, 5.0, 10.0, 3.0, none[0z..0z])
    expect(not hit.hit, "nothing to hit")
    expect(near(hit.x, 10.0, 0.001))
    expect(near(hit.y, 3.0, 0.001))


@[test]
function test_move_stops_at_the_surface_not_inside_it() -> void:
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    # A 5-half-width body at 90 moving +20 would reach 110; the wall's face is
    # at 100, so the body must stop with its right edge there.
    let hit = collide.move_and_collide(90.0, 0.0, 5.0, 5.0, 20.0, 0.0, solids.as_span())
    expect(hit.hit, "the wall stopped it")
    expect(near(hit.x, 95.0, 0.001), "right edge flush with the wall")
    expect(near(hit.normal_x, -1.0, 0.001), "normal points back along the motion")
    expect(hit.depth > 0.0, "penetration was removed")


@[test]
function test_a_fast_body_cannot_tunnel_through_a_thin_wall() -> void:
    # The property the sweep exists for: the destination alone is past the wall,
    # so a destination-only test reports "no collision" and the body teleports
    # through.  The wall is 4 wide and the move is 200.
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    let hit = collide.move_and_collide(0.0, 0.0, 5.0, 5.0, 200.0, 0.0, solids.as_span())
    expect(hit.hit, "the wall was hit mid-path")
    expect(near(hit.x, 95.0, 0.001), "stopped at the near face, not past it")


@[test]
function test_a_circle_cannot_tunnel_either() -> void:
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    let hit = collide.sweep_circle(0.0, 0.0, 4.0, 300.0, 0.0, solids.as_span())
    expect(hit.hit, "the sweep found the wall")
    # The circle's centre stops one radius before the face (100).
    expect(near(hit.x, 96.0, 0.01), "resting against the face")


@[test]
function test_move_below_the_wall_slides_past() -> void:
    var solids: array[collide.Rect, 2] = zero[array[collide.Rect, 2]]
    solids[0] = collide.Rect.create(102.0, 0.0, 2.0, 5.0)  # blocks |y| < 10
    solids[1] = collide.Rect.create(0.0, 0.0, 1.0, 1.0)  # placeholder far away
    # Body centred at y=50 is well below the first wall's extent (y in [-10,10]).
    let hit = collide.move_and_collide(90.0, 50.0, 5.0, 5.0, 20.0, 0.0, solids.as_span())
    expect(not hit.hit, "passed under the wall")
    expect(near(hit.x, 110.0, 0.001), "full move applied")


@[test]
function test_diagonal_into_a_wall_keeps_the_free_axis() -> void:
    # The slide: a diagonal into a wall must still move along y.
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    let hit = collide.move_and_collide(90.0, 0.0, 5.0, 5.0, 20.0, 7.0, solids.as_span())
    expect(hit.hit, "x was blocked")
    expect(near(hit.x, 95.0, 0.001), "x resolved against the wall")
    expect(near(hit.y, 7.0, 0.001), "y still moved: that is the slide")


@[test]
function test_moving_away_from_a_wall_is_unobstructed() -> void:
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    let hit = collide.move_and_collide(95.0, 0.0, 5.0, 5.0, -10.0, 0.0, solids.as_span())
    expect(not hit.hit, "moving away cannot collide")
    expect(near(hit.x, 85.0, 0.001))


@[test]
function test_move_circle_pushes_out_along_the_shortest_exit() -> void:
    # This is the *resolution* case, not the sweep: the destination is already
    # overlapping, and the body is displaced along the shortest exit.  A centre
    # at 105 inside a wall spanning [100, 104] is nearer the right face, so it
    # is pushed out that side -- which is the distinction `sweep_circle` exists
    # to make explicit.
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    let hit = collide.move_circle(90.0, 0.0, 4.0, 15.0, 0.0, solids.as_span())
    expect(hit.hit, "the circle overlapped and was resolved")
    expect(near(hit.x, 108.0, 0.5), "pushed clear of the right face")
    expect(hit.normal_x > 0.5, "normal points out along the exit")


@[test]
function test_move_circle_from_the_left_pushes_left() -> void:
    # The mirror case: a centre at 100.5 is inside the wall but nearer its left
    # face (100), so it exits that way instead.  (A centre at 102 would be
    # equidistant and the tie-break is arbitrary; pick a case with a clear side.)
    var solids: array[collide.Rect, 1] = zero[array[collide.Rect, 1]]
    solids[0] = wall_at_100()
    let hit = collide.move_circle(90.0, 0.0, 4.0, 10.5, 0.0, solids.as_span())
    expect(hit.hit, "overlapped")
    expect(near(hit.x, 96.0, 0.5), "pushed clear of the left face")
    expect(hit.normal_x < -0.5, "normal points out along the exit")


# ── segments ──
@[test]
function test_segment_through_a_box_hits() -> void:
    let box = collide.Rect.create(0.0, 0.0, 10.0, 10.0)
    expect(collide.segment_hits_rect(-100.0, 0.0, 100.0, 0.0, box), "passes through")
    expect(not collide.segment_hits_rect(-100.0, 50.0, 100.0, 50.0, box), "passes above")


@[test]
function test_segment_stopping_short_misses() -> void:
    let box = collide.Rect.create(0.0, 0.0, 10.0, 10.0)
    expect(not collide.segment_hits_rect(-100.0, 0.0, -50.0, 0.0, box), "ends before the box")


@[test]
function test_segment_against_a_circle_handles_the_endpoints() -> void:
    let circle = collide.Circle.create(0.0, 0.0, 5.0)
    expect(collide.segment_hits_circle(-100.0, 0.0, 100.0, 0.0, circle), "through the centre")
    expect(not collide.segment_hits_circle(-100.0, 40.0, 100.0, 40.0, circle), "well above")
    # A segment that ends inside the circle still hits.
    expect(collide.segment_hits_circle(-100.0, 0.0, 0.0, 0.0, circle), "ends at the centre")


# ── collecting solids out of a table ──
@[test]
function test_collect_solids_zippers_the_shortest_span() -> void:
    let xs = array[float, 2](1.0, 2.0)
    let ys = array[float, 2](3.0, 4.0)
    let hw = array[float, 2](0.5, 0.5)
    let hh = array[float, 1](0.25)
    var solids = collide.collect_solids(xs.as_span(), ys.as_span(), hw.as_span(), hh.as_span())
    defer:
        solids.release()
    # The shortest span (hh, length 1) bounds the result.
    expect_eq(int<-solids.len(), 1)
    let first = solids.get(0) else:
        expect(false, "no solid")
        return
    let box = unsafe: read(first)
    expect(near(box.cx, 1.0, 0.001))
    expect(near(box.half_h, 0.25, 0.001))
