## Atlas, sprite animation, and camera helpers.
## Run via `mtc test test/mt/`.
##
## These are the pieces the three games had no equivalent of at all: a runtime
## name→rect table, a frame animator, and a camera that follows with a deadzone.
## The tests use fake textures (zero-width) because nothing here reads pixels —
## an atlas borrows textures, it never uploads them.
import std.raylib as rl
import std.render.atlas as atlas_mod
import std.render.camera as camera
import std.render.sprite as sprite


function fake_texture(width: int, height: int) -> rl.Texture:
    return rl.Texture(id = 1u, width = width, height = height, mipmaps = 1, format = 0)


@[test]
function test_atlas_add_and_lookup() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let tex = fake_texture(64, 64)
    let slot = a.add_texture(tex)
    expect_eq(slot, 0)
    a.add_named("hero", rl.Rectangle(x = 0.0, y = 0.0, width = 16.0, height = 16.0), slot)
    expect_eq(a.entry_count(), 1)
    expect_eq(a.index_of("hero"), 0)
    expect_eq(a.index_of("missing"), -1)
    let src = a.rect_for("hero") else:
        expect(false, "hero rect missing")
        return
    expect(src.width == 16.0, "rect width")
    let got = a.texture_for("hero") else:
        expect(false, "hero texture missing")
        return
    expect_eq(got.width, 64)


@[test]
function test_atlas_add_texture_is_idempotent() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let tex = fake_texture(32, 32)
    let first = a.add_texture(tex)
    let second = a.add_texture(tex)
    expect_eq(first, second, "the same texture id reuses its slot")


@[test]
function test_atlas_readding_a_name_overwrites() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let slot = a.add_texture(fake_texture(64, 64))
    a.add_named("tile", rl.Rectangle(x = 0.0, y = 0.0, width = 8.0, height = 8.0), slot)
    a.add_named("tile", rl.Rectangle(x = 8.0, y = 0.0, width = 8.0, height = 8.0), slot)
    # A reload must not accumulate duplicates.
    expect_eq(a.entry_count(), 1)
    let src = a.rect_for("tile") else:
        expect(false, "missing")
        return
    expect(src.x == 8.0, "the second definition won")


@[test]
function test_atlas_split_grid_names_row_major() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let slot = a.add_texture(fake_texture(64, 32))
    # 4 columns x 2 rows of 16x16 cells.
    let made = a.split_grid(slot, 4, 2, "t")
    expect_eq(made, 8)
    expect_eq(a.entry_count(), 8)
    let first = a.rect_for("t0") else:
        expect(false, "t0 missing")
        return
    expect(first.x == 0.0, "t0 at x=0")
    expect(first.width == 16.0, "16 wide")
    let fifth = a.rect_for("t4") else:
        expect(false, "t4 missing")
        return
    # Row major: index 4 starts the second row, at x=0,y=16.
    expect(fifth.x == 0.0, "t4 x")
    expect(fifth.y == 16.0, "t4 y")
    let last = a.rect_for("t7") else:
        expect(false, "t7 missing")
        return
    expect(last.x == 48.0, "t7 x")
    expect(last.y == 16.0, "t7 y")


@[test]
function test_atlas_split_strip() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let slot = a.add_texture(fake_texture(96, 16))
    expect_eq(a.split_strip(slot, 6, "f"), 6)
    let f5 = a.rect_for("f5") else:
        expect(false, "f5 missing")
        return
    expect(f5.x == 80.0, "last frame offset")
    expect(f5.width == 16.0)


@[test]
function test_atlas_count_prefixed() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let slot = a.add_texture(fake_texture(64, 16))
    let _ = a.split_strip(slot, 4, "walk_")
    expect_eq(a.count_prefixed("walk_"), 4)
    # A prefix that does not exist counts zero, so a caller can probe.
    expect_eq(a.count_prefixed("run_"), 0)


@[test]
function test_atlas_ignores_a_zero_size_sheet() -> void:
    var a = atlas_mod.Atlas.create()
    defer:
        a.release()
    let slot = a.add_texture(zero[rl.Texture])
    expect_eq(a.split_grid(slot, 4, 4, "x"), 0, "a zero-size sheet yields nothing")
    expect_eq(a.entry_count(), 0)


# ── sprite animation ──
@[test]
function test_animator_loops() -> void:
    var anim = sprite.Animator.create(sprite.Clip.range("hero_", 4, 10.0, sprite.LoopMode.loop))
    # 10 fps: a frame every 0.1 s.
    expect_eq(anim.step(0.05), 0)
    expect_eq(anim.step(0.05), 1)
    expect_eq(anim.step(0.1), 2)
    expect_eq(anim.step(0.1), 3)
    # Wraps rather than finishing.
    expect_eq(anim.step(0.1), 0)
    expect(not anim.is_finished(), "loop never finishes")


@[test]
function test_animator_once_stops_on_the_last_frame() -> void:
    var anim = sprite.Animator.create(sprite.Clip.range("hit_", 3, 10.0, sprite.LoopMode.once))
    let _ = anim.step(0.1)
    let _ = anim.step(0.1)
    expect_eq(anim.frame, 2, "reached the last frame")
    expect(anim.is_finished(), "once finished")
    # Further steps clamp.
    expect_eq(anim.step(1.0), 2)
    expect(anim.is_finished(), "still finished")


@[test]
function test_animator_ping_pong() -> void:
    var anim = sprite.Animator.create(sprite.Clip.range("p_", 3, 10.0, sprite.LoopMode.ping_pong))
    # 0 -> 1 -> 2 -> 1 -> 0 -> 1 ...
    expect_eq(anim.step(0.1), 1)
    expect_eq(anim.step(0.1), 2)
    expect_eq(anim.step(0.1), 1, "reversed at the end")
    expect_eq(anim.step(0.1), 0)
    expect_eq(anim.step(0.1), 1, "reversed at the start")
    expect(not anim.is_finished(), "ping-pong never finishes")


@[test]
function test_animator_play_keeps_the_playhead_for_the_same_clip() -> void:
    var anim = sprite.Animator.create(sprite.Clip.range("walk_", 4, 10.0, sprite.LoopMode.loop))
    let _ = anim.step(0.1)
    let _ = anim.step(0.1)
    let frame_before = anim.frame
    # Re-asserting "walking" must not restart the cycle, or a state machine
    # that sets the clip every frame would freeze on frame 0.
    anim.play(sprite.Clip.range("walk_", 4, 10.0, sprite.LoopMode.loop))
    expect_eq(anim.frame, frame_before)


@[test]
function test_animator_play_restarts_for_a_different_clip() -> void:
    var anim = sprite.Animator.create(sprite.Clip.range("walk_", 4, 10.0, sprite.LoopMode.loop))
    let _ = anim.step(0.1)
    let _ = anim.step(0.1)
    anim.play(sprite.Clip.range("idle_", 2, 5.0, sprite.LoopMode.loop))
    expect_eq(anim.frame, 0, "new clip starts at its first frame")


@[test]
function test_animator_frame_name_matches_the_atlas_convention() -> void:
    let anim = sprite.Animator.create(sprite.Clip.range("hero_walk_", 4, 10.0, sprite.LoopMode.loop))
    # The animator names frames; the atlas resolves them.  They must agree.
    expect(anim.frame_name().equal("hero_walk_0"), "frame 0 name")
    let clip = sprite.Clip.range("hero_walk_", 4, 10.0, sprite.LoopMode.loop)
    expect(clip.frame_name(3).equal("hero_walk_3"), "clamped frame name")


@[test]
function test_animator_still_clip_does_not_advance() -> void:
    var anim = sprite.Animator.create(sprite.Clip.still("idle"))
    expect_eq(anim.step(10.0), 0, "a still clip holds frame 0")
    expect_eq(anim.clip.count, 1)


@[test]
function test_animator_progress() -> void:
    let anim = sprite.Animator.create(sprite.Clip.range("x_", 3, 10.0, sprite.LoopMode.once))
    expect(anim.progress() == 0.0, "starts at 0")


# ── camera ──
@[test]
function test_camera_centres_without_a_deadzone() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.follow(100.0, 50.0, 0.016)
    let target = cam.target_position()
    expect(target.x == 100.0, "centred on x")
    expect(target.y == 50.0, "centred on y")


@[test]
function test_camera_deadzone_does_not_move_for_small_motion() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.deadzone = rl.Rectangle(x = 0.0, y = 0.0, width = 200.0, height = 160.0)
    cam.snap_to(0.0, 0.0)
    # 50 px right is inside the 100 px half-width deadzone.
    cam.follow(50.0, 0.0, 0.016)
    expect(cam.target_position().x == 0.0, "inside the deadzone: no movement")
    # 150 px is outside it, so the camera catches up to the edge.
    cam.follow(150.0, 0.0, 0.016)
    expect(cam.target_position().x == 50.0, "outside: follows to the boundary")


@[test]
function test_camera_bounds_clamp_the_view() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.set_bounds(2000.0, 1200.0)
    # Far past the left/top edge: the camera stops half a viewport in.
    cam.snap_to(-500.0, -500.0)
    let t = cam.target_position()
    expect(t.x == 400.0, "clamped to half the viewport")
    expect(t.y == 300.0)
    # Far past the right/bottom.
    cam.snap_to(5000.0, 5000.0)
    let t2 = cam.target_position()
    expect(t2.x == 1600.0, "clamped to width - half viewport")
    expect(t2.y == 900.0)


@[test]
function test_camera_centres_a_level_smaller_than_the_viewport() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.set_bounds(400.0, 300.0)
    cam.snap_to(0.0, 0.0)
    let t = cam.target_position()
    # A level narrower than the view has no valid clamp range, so it centres
    # rather than snapping to a negative coordinate.
    expect(t.x == 200.0, "centred horizontally")
    expect(t.y == 150.0, "centred vertically")


@[test]
function test_camera_shake_decays_to_zero() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.snap_to(0.0, 0.0)
    cam.shake(10.0)
    cam.follow(0.0, 0.0, 0.016)
    expect(cam.shake_amount > 0.0, "shake started")
    # Run a second of updates: the decay must bring it to rest.
    var i = 0
    while i < 120:
        cam.follow(0.0, 0.0, 1.0 / 60.0)
        i += 1
    expect(cam.shake_amount == 0.0, "shake decayed to zero")
    expect(cam.shake_offset.x == 0.0, "offset reset")


@[test]
function test_camera_shake_is_deterministic() -> void:
    # A headless gate must reproduce exactly, so the shake cannot use the RNG.
    var a = camera.Camera2DEx.create(800.0, 600.0)
    var b = camera.Camera2DEx.create(800.0, 600.0)
    a.snap_to(0.0, 0.0)
    b.snap_to(0.0, 0.0)
    a.shake(8.0)
    b.shake(8.0)
    a.follow(0.0, 0.0, 0.016)
    b.follow(0.0, 0.0, 0.016)
    expect(a.shake_offset.x == b.shake_offset.x, "same x")
    expect(a.shake_offset.y == b.shake_offset.y, "same y")


@[test]
function test_camera_visible_rect() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.snap_to(1000.0, 1000.0)
    let view = cam.visible_rect()
    expect(view.x == 600.0, "left edge")
    expect(view.y == 700.0, "top edge")
    expect(view.width == 800.0)
    expect(view.height == 600.0)


@[test]
function test_camera_smoothing_converges() -> void:
    var cam = camera.Camera2DEx.create(800.0, 600.0)
    cam.smoothing = 0.5
    cam.snap_to(0.0, 0.0)
    # One small step must not teleport to the target...
    cam.follow(100.0, 0.0, 1.0 / 60.0)
    let after_one = cam.target_position().x
    expect(after_one > 0.0, "moved")
    expect(after_one < 100.0, "but not all the way")
    # ...and many steps must converge on it.
    var i = 0
    while i < 600:
        cam.follow(100.0, 0.0, 1.0 / 60.0)
        i += 1
    let settled = cam.target_position().x
    expect(settled > 99.0, "converged")
