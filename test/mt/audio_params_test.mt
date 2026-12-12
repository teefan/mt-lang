## `std/raylib/audio`: the per-voice pitch/pan arithmetic.
## Run via `mtc test test/mt/`.
##
## `play_with` itself needs a loaded sound, so these pin the part that decides
## *what* gets applied — the neutral defaults and the jitter spread — because a
## pitch that drifts outside its stated range is exactly the kind of "it plays,
## so it works" bug that only an assertion catches.
import std.raylib.audio as rl_audio
import std.random as random


function near(a: float, b: float, eps: float) -> bool:
    let d = a - b
    let ad = if d < 0.0: -d else: d
    return ad <= eps


# ── neutral ──
@[test]
function test_neutral_is_unshifted_and_centred() -> void:
    let n = rl_audio.neutral()
    expect_eq(n.pitch, 1.0, "no pitch shift")
    expect_eq(n.pan, 0.5, "centred")


@[test]
function test_params_carries_both_values() -> void:
    let p = rl_audio.params(1.5, 0.25)
    expect_eq(p.pitch, 1.5)
    expect_eq(p.pan, 0.25)


# ── jitter ──
@[test]
function test_jitter_stays_inside_its_range() -> void:
    ## The contract a caller relies on: `jitter(0.05)` never detunes by more than
    ## 5%.  An off-by-one in the `* 2 - 1` mapping would double the spread.
    var rng = random.from_seed(1234u)
    var i = 0
    while i < 200:
        let j = rl_audio.jitter(0.05, ref_of(rng))
        expect(j.pitch >= 0.95 and j.pitch <= 1.05, "pitch within +-5%")
        # Pan gets half the pitch's spread, so +-2.5% of the full range.
        expect(j.pan >= 0.475 and j.pan <= 0.525, "pan near centre")
        i += 1


@[test]
function test_jitter_actually_varies() -> void:
    ## A jitter that always returned neutral would pass a bounds check and fix
    ## nothing, so distinct values are the point.
    var rng = random.from_seed(99u)
    let a = rl_audio.jitter(0.1, ref_of(rng))
    let b = rl_audio.jitter(0.1, ref_of(rng))
    let c = rl_audio.jitter(0.1, ref_of(rng))
    let distinct = not (near(a.pitch, b.pitch, 0.00001) and near(b.pitch, c.pitch, 0.00001))
    expect(distinct, "three draws are not all the same pitch")


@[test]
function test_jitter_is_deterministic_for_a_seed() -> void:
    ## Replay depends on this: the same seed must produce the same cue pitches.
    var one = random.from_seed(7u)
    var two = random.from_seed(7u)
    var i = 0
    while i < 20:
        let a = rl_audio.jitter(0.08, ref_of(one))
        let b = rl_audio.jitter(0.08, ref_of(two))
        expect_eq(a.pitch, b.pitch, "same pitch for the same seed")
        expect_eq(a.pan, b.pan, "same pan for the same seed")
        i += 1


@[test]
function test_jitter_with_zero_amount_is_neutral() -> void:
    var rng = random.from_seed(5u)
    let j = rl_audio.jitter(0.0, ref_of(rng))
    expect_eq(j.pitch, 1.0, "no shift")
    expect_eq(j.pan, 0.5, "centred")


@[test]
function test_jitter_pan_stays_in_range_at_a_large_amount() -> void:
    ## A large `amount` on the pan offset would push it outside [0, 1], which
    ## raylib reads as an out-of-bounds pan.  The clamp is what stops that.
    var rng = random.from_seed(31u)
    var i = 0
    while i < 200:
        let j = rl_audio.jitter(2.0, ref_of(rng))
        expect(j.pan >= 0.0 and j.pan <= 1.0, "pan clamped to a legal value")
        i += 1
