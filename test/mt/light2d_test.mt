## `std/render/light2d`: the arithmetic that has to be right.
## Run via `mtc test test/mt/`.
##
## The drawing needs a GL context, so the module keeps its one piece of pure
## arithmetic — how `energy` becomes tint intensity — separate and public.  A
## wrapped byte here is invisible in code and obvious on screen: the brightest
## light becomes the dimmest for exactly the frame it peaks.
import std.raylib as rl
import std.render.light2d as light2d


@[test]
function test_create_light_defaults_to_full_energy() -> void:
    let light = light2d.create_light(10.0, 20.0, 64.0, rl.Color(r = 255, g = 255, b = 255, a = 255))
    expect_eq(light.x, 10.0)
    expect_eq(light.y, 20.0)
    expect_eq(light.radius, 64.0)
    expect_eq(light.energy, 1.0, "full energy by default")


@[test]
function test_a_light_carries_its_colour() -> void:
    let light = light2d.create_light(0.0, 0.0, 32.0, rl.Color(r = 255, g = 0, b = 0, a = 200))
    expect_eq(light.color.r, 255ub)
    expect_eq(light.color.g, 0ub)
    expect_eq(light.color.b, 0ub)
    expect_eq(light.color.a, 200ub)


# ── energy → intensity ──
@[test]
function test_full_energy_keeps_the_alpha() -> void:
    expect_eq(light2d.scale_alpha(255ub, 1.0), 255ub)
    expect_eq(light2d.scale_alpha(128ub, 1.0), 128ub)


@[test]
function test_half_energy_halves_it() -> void:
    ## Energy scales intensity only, so a dim light is the same hue.
    expect_eq(light2d.scale_alpha(200ub, 0.5), 100ub)
    expect_eq(light2d.scale_alpha(255ub, 0.5), 127ub, "truncates, does not round up")


@[test]
function test_zero_energy_is_dark() -> void:
    expect_eq(light2d.scale_alpha(255ub, 0.0), 0ub)
    expect_eq(light2d.scale_alpha(255ub, -3.0), 0ub, "negative energy is dark, not wrapped")


@[test]
function test_overbright_clamps_instead_of_wrapping() -> void:
    ## The bug this module would have had: `ubyte<-256.0` is 0, so an energy above
    ## 1 would make the brightest light the dimmest — visible only on the frame a
    ## flash peaks.
    expect_eq(light2d.scale_alpha(255ub, 2.0), 255ub)
    expect_eq(light2d.scale_alpha(200ub, 100.0), 255ub)
    expect_eq(light2d.scale_alpha(1ub, 256.0), 255ub, "a value that would wrap stays full")
