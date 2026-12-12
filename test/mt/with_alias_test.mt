## `.with(...)` on a re-exported imported type.
## Run via `mtc test test/mt/`.
##
## `rl.Rectangle` is `type Rectangle = c.Rectangle`, so the struct is declared
## under a different name in a module the caller never imports directly.
## `lower_with_call` looked the struct up by the alias's own name, found nothing,
## and failed at lowering — after `check` had accepted the program, so the error
## surfaced as generated-C gibberish rather than a diagnostic.  These tests pin
## the alias-following step.
import std.raylib as rl


@[test]
function test_with_on_an_aliased_imported_struct() -> void:
    let r = rl.Rectangle(x = 1.0, y = 2.0, width = 3.0, height = 4.0)
    let s = r.with(x = 10.0)
    expect(s.x == 10.0, "x replaced")
    expect(s.y == 2.0, "y preserved")
    expect(s.width == 3.0, "width preserved")
    expect(s.height == 4.0, "height preserved")


@[test]
function test_with_replacing_several_fields() -> void:
    let r = rl.Rectangle(x = 1.0, y = 2.0, width = 3.0, height = 4.0)
    let s = r.with(width = 30.0, height = 40.0)
    expect(s.x == 1.0, "x preserved")
    expect(s.width == 30.0, "width replaced")
    expect(s.height == 40.0, "height replaced")


@[test]
function test_with_on_a_ubyte_field_struct() -> void:
    # A second aliased type with different field types, so the fix is not
    # accidentally specific to Rectangle's all-float layout.
    let c = rl.Color(r = 1, g = 2, b = 3, a = 4)
    let d = c.with(a = 255)
    expect_eq(int<-d.r, 1)
    expect_eq(int<-d.g, 2)
    expect_eq(int<-d.b, 3)
    expect_eq(int<-d.a, 255)


@[test]
function test_with_on_a_local_struct_still_works() -> void:
    # The alias path must not regress the plain local case.
    var p = Pair(a = 1, b = 2)
    let q = p.with(a = 9)
    expect_eq(q.a, 9)
    expect_eq(q.b, 2)


function replace_through_ref(pair: ref[Pair]) -> Pair:
    return pair.with(a = 10)


@[test]
function test_with_through_a_ref_receiver() -> void:
    var p = Pair(a = 1, b = 2)
    let q = replace_through_ref(ref_of(p))
    expect_eq(q.a, 10)
    expect_eq(q.b, 2)


struct Pair:
    a: int
    b: int
