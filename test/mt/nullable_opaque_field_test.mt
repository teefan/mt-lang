## A struct field of a nullable opaque type (`c.FILE?`) is a nullable pointer:
## `null` initializes it in a struct literal, by assignment, and through a
## compile-time constant, and it compares against `null`.  The struct-literal
## form used to emit an undeclared optional-wrapper type in the generated C, so
## the program did not compile at all — `check` accepted it and `build` failed.
##
## Run via `mtc test test/mt/`.
import std.c.stdio as c


struct Holder:
    stream: c.FILE?
    label: str

const EMPTY: Holder = Holder(stream = null, label = "constant")


@[test]
function test_struct_literal_null_initializes_opaque_nullable_field() -> void:
    var holder = Holder(stream = null, label = "literal")
    expect(holder.stream == null, "struct literal leaves the field null")
    expect(holder.label == "literal", "sibling field keeps its value")


@[test]
function test_assignment_and_constant_initialize_opaque_nullable_field() -> void:
    var holder: Holder = zero[Holder]
    holder.stream = null
    expect(holder.stream == null, "assignment stores null")
    var copy = EMPTY
    expect(copy.stream == null, "constant carries null")
    expect(copy.label == "constant", "constant keeps its sibling field")
