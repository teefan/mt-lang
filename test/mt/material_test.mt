## `std/render/material`: uniform resolution by name.
## Run via `mtc test test/mt/`.
##
## Compiling a shader needs a GL context, so these exercise the bookkeeping a
## material does around one: resolving names once, and reporting the ones the
## shader does not have.  That report is the module's reason to exist —
## `get_shader_location` returns -1 for a typo and `set_shader_value` with -1 does
## nothing, so a material that "works" can be drawing every default.
import std.raylib as rl
import std.render.material as material
import std.vec as vec


## A null shader: every lookup resolves to -1, which is exactly the shape of a
## shader with no matching uniforms.
function no_shader() -> rl.Shader:
    return zero[rl.Shader]


@[test]
function test_every_uniform_is_missing_on_a_null_shader() -> void:
    var mat = material.create(no_shader(), array[str, 2]("tint", "strength").as_span())
    defer: mat.release()
    expect_eq(mat.missing(), 2, "neither name resolves")
    expect_eq(mat.location_of("tint"), -1)
    expect_eq(mat.location_of("strength"), -1)
    expect_eq(mat.location_of("nope"), -1, "an undeclared name is also -1")


@[test]
function test_an_empty_uniform_list_reports_nothing_missing() -> void:
    ## A material with no uniforms is a valid shader wrapper: the count must be 0,
    ## not "every name failed".  Declared as a `Vec` because a zero-length inline
    ## array has no addressable element for `as_span` to point at.
    var none = vec.Vec[str].create()
    defer: none.release()
    var mat = material.create(no_shader(), none.as_span())
    defer: mat.release()
    expect_eq(mat.missing(), 0)
    expect_eq(mat.names.len(), 0)


@[test]
function test_set_reports_whether_the_uniform_exists() -> void:
    ## The return value is the whole point: a caller that checks it hears about a
    ## typo at the draw site instead of drawing the default forever.
    var mat = material.create(no_shader(), array[str, 1]("tint").as_span())
    defer: mat.release()
    expect(not mat.set_float("tint", 1.0), "missing uniform reports false")
    expect(not mat.set_float("nope", 1.0), "undeclared name reports false")
    expect(not mat.set_vec4("tint", 1.0, 0.0, 0.0, 1.0), "vec4 path reports false too")
    expect(not mat.set_color("tint", rl.Color(r = 255, g = 0, b = 0, a = 255)), "colour path reports false")


@[test]
function test_names_keep_their_declared_order() -> void:
    ## Parallel arrays are only correct if the order holds; a swap here would make
    ## `set_float("a")` write `b`'s location.
    var mat = material.create(no_shader(), array[str, 3]("first", "second", "third").as_span())
    defer: mat.release()
    expect_eq(mat.names.len(), 3)
    let zero_ptr = mat.names.get(0) else:
        expect(false, "name 0 exists")
        return
    expect(unsafe: read(zero_ptr).as_str() == "first", "the first name")
    let two_ptr = mat.names.get(2) else:
        expect(false, "name 2 exists")
        return
    expect(unsafe: read(two_ptr).as_str() == "third", "the third name")
    expect_eq(mat.locations.len(), mat.names.len(), "one location per name")


@[test]
function test_a_null_shader_is_not_valid() -> void:
    var mat = material.create(no_shader(), array[str, 1]("tint").as_span())
    defer: mat.release()
    expect(not rl.is_shader_valid(mat.shader), "a zero shader is not valid")
