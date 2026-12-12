## Virtual-resolution blit geometry.
## Run via `mtc test test/mt/`.
##
## Only `compute_fit` is tested here, deliberately: it is the arithmetic that goes
## wrong, it needs no GL context, and the rest of the module is a thin wrapper
## over three raylib calls whose behaviour is raylib's. A test that opened a window
## to check `present` would be testing raylib, and would need Xvfb to run.
import std.render.viewport as viewport


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


# ── integer mode: the pixel-art default ──
@[test]
function test_integer_mode_picks_a_whole_multiple() -> void:
    # 320x180 into 1280x720 is exactly 4x, with no bars.
    let fit = viewport.compute_fit(320, 180, 1280, 720, viewport.ScaleMode.integer)
    expect(near(fit.scale, 4.0, 0.001), "4x")
    expect(near(fit.w, 1280.0, 0.001), "fills the width")
    expect(near(fit.h, 720.0, 0.001), "fills the height")
    expect(near(fit.x, 0.0, 0.001), "no x bar")
    expect(near(fit.y, 0.0, 0.001), "no y bar")


@[test]
function test_integer_mode_floors_a_non_multiple() -> void:
    # 1000/320 = 3.125 -> 3x, so the blit is 960x540 centred in a 1000x700 window.
    let fit = viewport.compute_fit(320, 180, 1000, 700, viewport.ScaleMode.integer)
    expect(near(fit.scale, 3.0, 0.001), "floored to 3")
    expect(near(fit.w, 960.0, 0.001), "960 wide")
    expect(near(fit.h, 540.0, 0.001), "540 tall")
    expect(near(fit.x, 20.0, 0.001), "20px bars either side")
    expect(near(fit.y, 80.0, 0.001), "80px bars top and bottom")


@[test]
function test_integer_mode_is_limited_by_the_tighter_axis() -> void:
    # A tall window: height allows 5x (900/180), width only 3x (960/320).
    let fit = viewport.compute_fit(320, 180, 960, 900, viewport.ScaleMode.integer)
    expect(near(fit.scale, 3.0, 0.001), "width is the limit")
    expect(near(fit.w, 960.0, 0.001))
    expect(near(fit.h, 540.0, 0.001))
    expect(near(fit.y, 180.0, 0.001), "vertical bars")


@[test]
function test_integer_mode_never_goes_below_one() -> void:
    # A window smaller than the virtual size: a floor would give 0 and the blit
    # would vanish. Clamping to 1 keeps the game visible (cropped rather than
    # gone), which is the failure a player can still work with.
    let fit = viewport.compute_fit(320, 180, 100, 100, viewport.ScaleMode.integer)
    expect(near(fit.scale, 1.0, 0.001), "clamped to 1x")
    expect(fit.scale > 0.0, "scale is usable by the mouse mapping")


# ── fit mode: fractional, aspect preserved ──
@[test]
function test_fit_mode_uses_the_exact_ratio() -> void:
    let fit = viewport.compute_fit(320, 180, 1000, 700, viewport.ScaleMode.fit)
    # 1000/320 = 3.125; 700/180 = 3.888; the width limits.
    expect(near(fit.scale, 3.125, 0.001), "exact 3.125x")
    expect(near(fit.w, 1000.0, 0.001), "fills the width")
    expect(near(fit.h, 562.5, 0.001), "aspect preserved")
    expect(near(fit.y, 68.75, 0.001), "centred vertically")


@[test]
function test_fit_mode_preserves_aspect_within_a_pixel() -> void:
    let fit = viewport.compute_fit(16, 9, 1920, 1080, viewport.ScaleMode.fit)
    let aspect_in = 16.0 / 9.0
    let aspect_out = fit.w / fit.h
    expect(near(aspect_in, aspect_out, 0.001), "no distortion")


# ── stretch mode ──
@[test]
function test_stretch_mode_fills_the_window_and_distorts() -> void:
    let fit = viewport.compute_fit(320, 180, 1000, 700, viewport.ScaleMode.stretch)
    expect(near(fit.w, 1000.0, 0.001), "fills the width")
    expect(near(fit.h, 700.0, 0.001), "fills the height")
    expect(near(fit.x, 0.0, 0.001), "no bars")
    expect(near(fit.y, 0.0, 0.001))
    # The whole point: the two scales differ.
    expect(not near(fit.scale, fit.scale_y, 0.001), "axes scale differently")
    expect(near(fit.scale, 1000.0 / 320.0, 0.001), "x scale")
    expect(near(fit.scale_y, 700.0 / 180.0, 0.001), "y scale")


# ── degenerate input ──
@[test]
function test_degenerate_sizes_do_not_produce_a_zero_scale() -> void:
    # Every one of these is a divide-by-zero waiting to happen, and the mouse
    # mapping divides by the scale.
    let a = viewport.compute_fit(0, 180, 800, 600, viewport.ScaleMode.fit)
    expect(a.scale > 0.0, "zero virtual width")
    let b = viewport.compute_fit(320, 0, 800, 600, viewport.ScaleMode.fit)
    expect(b.scale > 0.0, "zero virtual height")
    let c = viewport.compute_fit(320, 180, 0, 600, viewport.ScaleMode.fit)
    expect(c.scale > 0.0, "zero window width")
    let d = viewport.compute_fit(320, 180, 800, 0, viewport.ScaleMode.integer)
    expect(d.scale > 0.0, "zero window height")


@[test]
function test_bars_are_symmetric() -> void:
    # A centred blit must leave equal bars on the pair of edges it does not fill,
    # or the game sits off-centre.
    let fit = viewport.compute_fit(320, 180, 1000, 700, viewport.ScaleMode.integer)
    let left = fit.x
    let right = 1000.0 - (fit.x + fit.w)
    expect(near(left, right, 0.001), "horizontal bars match")
    let top = fit.y
    let bottom = 700.0 - (fit.y + fit.h)
    expect(near(top, bottom, 0.001), "vertical bars match")
