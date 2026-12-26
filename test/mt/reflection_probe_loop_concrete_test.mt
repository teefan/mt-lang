## Probe C: CONCRETE (non-generic) field-handle attribute reflection.
##
## Probe B (generic emit_fields[T]) printed `[w,h]`: the `when has_attribute(field, doc)`
## arms were silently skipped for a `fields_of(T)` loop handle. This file checks the
## same loop-handle access on a CONCRETE type (no type parameter), plus the proven
## `field_of(Concrete, literal)` in-function form, to scope whether the limitation is
## generic-dependent handles or all loop field_handles.

import std.stdio as io
import std.string as string

public attribute [field] doc(text: str)
public attribute [field] range_i(min_val: int, max_val: int)


struct Box:
    @[doc("width")]
    @[range_i(1, 100)]
    w: int
    h: int


@[test]
function test_field_of_concrete_in_function() -> void:
    let t = attribute_arg [str](attribute_of (field_of (Box, w), doc), text)
    expect_eq(t, "width")
    let lo = attribute_arg [int](attribute_of (field_of (Box, w), range_i), min_val)
    expect_eq(lo, 1)


@[test]
function test_concrete_inline_for_loop_attrs() -> void:
    var names = string.String.create()
    var docs = string.String.create()
    inline for field in fields_of (Box):
        names.append(field.name)
        when has_attribute (field, doc):
            true:
                let t = attribute_arg [str](attribute_of (field, doc), text)
                docs.append(t)
    io.print_line(docs.as_str())
    expect_eq(names.as_str(), "wh")
    expect(docs.as_str() == "width", docs.as_str())
    names.release()
    docs.release()
