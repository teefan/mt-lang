## Path sampling and following.
## Run via `mtc test test/mt/`.
##
## Named `motion_path_test` because `path_test.mt` is the filesystem module's
## test. The properties that matter here: the endpoints are exact, `t` is
## proportional to distance on a polyline (so a constant-speed follower looks
## constant), a closed curve joins without a jump, and ping-pong reflects instead
## of stalling.
import std.motion.path as path


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


function make_linear() -> path.Path:
    var p = path.create(path.PathKind.linear)
    p.push(0.0, 0.0)
    p.push(100.0, 0.0)
    p.push(100.0, 100.0)
    p.finish()
    return p


# ── endpoints ──
@[test]
function test_a_linear_path_hits_its_endpoints() -> void:
    var p = make_linear()
    defer:
        p.release()
    let start = p.at(0.0)
    expect(near(start.x, 0.0, 0.001) and near(start.y, 0.0, 0.001), "starts at the first point")
    let end = p.at(1.0)
    expect(near(end.x, 100.0, 0.001) and near(end.y, 100.0, 0.001), "ends at the last point")


@[test]
function test_t_is_clamped() -> void:
    var p = make_linear()
    defer:
        p.release()
    let below = p.at(-5.0)
    expect(near(below.x, 0.0, 0.001), "below zero clamps to the start")
    let above = p.at(9.0)
    expect(near(above.y, 100.0, 0.001), "above one clamps to the end")


@[test]
function test_total_length_is_the_polyline_distance() -> void:
    var p = make_linear()
    defer:
        p.release()
    # 100 right, then 100 down.
    expect(near(p.total_length(), 200.0, 0.01))


# ── arc-length sampling ──
@[test]
function test_half_way_is_half_the_distance_not_half_the_points() -> void:
    # The point of the length table: at t=0.5 on an L shape the position is the
    # corner, which is not the midpoint of the point list by index.
    var p = make_linear()
    defer:
        p.release()
    let mid = p.at(0.5)
    expect(near(mid.x, 100.0, 0.01), "x at the corner")
    expect(near(mid.y, 0.0, 0.01), "y at the corner")


@[test]
function test_unequal_segments_still_sample_by_distance() -> void:
    # A long first segment and a short second: t=0.5 must be inside the first.
    var p = path.create(path.PathKind.linear)
    defer:
        p.release()
    p.push(0.0, 0.0)
    p.push(300.0, 0.0)
    p.push(300.0, 100.0)
    p.finish()
    let mid = p.at(0.5)
    # Total 400; half is 200, which is inside the first segment (300 long).
    expect(near(mid.x, 200.0, 0.01), "half of 400 is 200 along x")
    expect(near(mid.y, 0.0, 0.01), "still on the first segment")


@[test]
function test_a_degenerate_path_does_not_divide_by_zero() -> void:
    # All points identical: total length is zero, and sampling must return a
    # point rather than NaN.
    var p = path.create(path.PathKind.linear)
    defer:
        p.release()
    p.push(5.0, 7.0)
    p.push(5.0, 7.0)
    p.finish()
    let mid = p.at(0.5)
    expect(near(mid.x, 5.0, 0.001) and near(mid.y, 7.0, 0.001), "the single point")


@[test]
function test_an_empty_path_is_the_origin() -> void:
    var p = path.create(path.PathKind.linear)
    defer:
        p.release()
    p.finish()
    let mid = p.at(0.5)
    expect(mid.x == 0.0 and mid.y == 0.0, "no points, no position")


# ── curves ──
@[test]
function test_a_catmull_rom_curve_passes_through_its_points() -> void:
    # The reason for Catmull-Rom over Bezier: the waypoints are the path.
    var p = path.create(path.PathKind.catmull_rom)
    defer:
        p.release()
    p.push(0.0, 0.0)
    p.push(50.0, 50.0)
    p.push(100.0, 0.0)
    p.finish()
    let start = p.at(0.0)
    expect(near(start.x, 0.0, 0.001) and near(start.y, 0.0, 0.001), "touches the first point")
    let end = p.at(1.0)
    expect(near(end.x, 100.0, 0.001) and near(end.y, 0.0, 0.001), "touches the last point")


@[test]
function test_a_closed_curve_has_no_seam() -> void:
    # Going just past 1 wraps to near 0, so a looping follower does not jump.
    var p = path.create(path.PathKind.closed)
    defer:
        p.release()
    p.push(0.0, 0.0)
    p.push(100.0, 0.0)
    p.push(100.0, 100.0)
    p.push(0.0, 100.0)
    p.finish()
    let at_end = p.at(0.999)
    let at_start = p.at(0.001)
    let dx = at_end.x - at_start.x
    let dy = at_end.y - at_start.y
    expect(near(dx, 0.0, 2.0), "x joins")
    expect(near(dy, 0.0, 2.0), "y joins")


@[test]
function test_a_curve_tangent_points_along_the_path() -> void:
    var p = make_linear()
    defer:
        p.release()
    let tan = p.tangent(0.25, 0.01)
    # The first segment runs +x, so the tangent is (1, 0).
    expect(near(tan.x, 1.0, 0.01), "tangent x")
    expect(near(tan.y, 0.0, 0.01), "tangent y")


# ── following ──
@[test]
function test_a_follower_walks_at_its_speed() -> void:
    var p = make_linear()
    defer:
        p.release()
    var f = path.Follower.create(ref_of(p), 100.0, path.FollowMode.once)
    # 100 units/s over a 200-unit path: half a second per quarter.
    let _ = f.step(0.5)
    expect(near(f.t, 0.25, 0.01), "a quarter of the path after 0.5 s")
    let _ = f.step(0.5)
    expect(near(f.t, 0.5, 0.01), "half after 1 s")
    let _ = f.step(1.0)
    expect(near(f.t, 1.0, 0.01), "the end after 2 s")
    expect(f.done, "a once follower reports done")


@[test]
function test_a_once_follower_stops_at_the_end() -> void:
    var p = make_linear()
    defer:
        p.release()
    var f = path.Follower.create(ref_of(p), 1000.0, path.FollowMode.once)
    let _ = f.step(1.0)
    expect(f.done, "done")
    let _ = f.step(1.0)
    expect(near(f.t, 1.0, 0.001), "still at the end")


@[test]
function test_a_loop_follower_wraps_and_keeps_the_overshoot() -> void:
    var p = make_linear()
    defer:
        p.release()
    var f = path.Follower.create(ref_of(p), 100.0, path.FollowMode.loop)
    # 3 s at 100 units/s over 200 units is 1.5 laps: t should be 0.5.
    let _ = f.step(3.0)
    expect(near(f.t, 0.5, 0.02), "wrapped, keeping the overshoot")
    expect(not f.done, "a loop never finishes")


@[test]
function test_a_ping_pong_follower_reflects_instead_of_stalling() -> void:
    var p = make_linear()
    defer:
        p.release()
    var f = path.Follower.create(ref_of(p), 100.0, path.FollowMode.ping_pong)
    # 3 s is 1.5 laps, so it is halfway back down.
    let _ = f.step(3.0)
    expect(near(f.t, 0.5, 0.05), "reflected past the turn")
    expect(f.direction < 0.0, "now travelling backwards")
    expect(not f.done)


@[test]
function test_ping_pong_returns_to_the_start() -> void:
    var p = make_linear()
    defer:
        p.release()
    var f = path.Follower.create(ref_of(p), 100.0, path.FollowMode.ping_pong)
    # Two laps at 100 units/s over 200 units is 4 s, back at the start.
    let _ = f.step(4.0)
    expect(near(f.t, 0.0, 0.05), "back at the start")
    expect(f.direction > 0.0, "heading out again")


@[test]
function test_a_follower_on_an_empty_path_is_parked() -> void:
    var p = path.create(path.PathKind.linear)
    defer:
        p.release()
    p.finish()
    var f = path.Follower.create(ref_of(p), 100.0, path.FollowMode.loop)
    let pos = f.step(1.0)
    expect(pos.x == 0.0 and pos.y == 0.0, "no position, no crash")


@[test]
function test_reset_and_seek() -> void:
    var p = make_linear()
    defer:
        p.release()
    var f = path.Follower.create(ref_of(p), 100.0, path.FollowMode.once)
    let _ = f.step(2.0)
    expect(f.done, "at the end")
    f.reset()
    expect(near(f.t, 0.0, 0.001) and not f.done, "back to the start")
    f.seek(0.75)
    expect(near(f.t, 0.75, 0.001), "seek sets the position")
    f.seek(5.0)
    expect(near(f.t, 1.0, 0.001), "seek clamps")
