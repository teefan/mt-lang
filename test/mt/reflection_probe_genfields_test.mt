## Probe B: GENERIC fields_of(T) loop-field attribute reads.
##
## Generic function over `T` iterates `fields_of(T)`, checks per-field
## attributes through the loop handle, and reads their arguments. T is a type
## parameter monomorphized at the call site (emit_fields[Box]).
## NOTE: `out` is a reserved identifier; use `buf`/`output`.

import std.fmt as fmt
import std.stdio as io
import std.string as string

public attribute [field] doc(text: str)
public attribute [field] range_i(min_val: int, max_val: int)


struct Box:
    @[doc("width")]
    @[range_i(1, 100)]
    w: int
    h: int


function emit_fields[T](output: ref[string.String]) -> void:
    output.append("[")
    var first = true
    inline for field in fields_of (T):
        if not first:
            output.append(",")
        first = false

        output.append(field.name)

        when has_attribute (field, doc):
            true:
                let t = attribute_arg [str](attribute_of (field, doc), text)
                output.append(":")
                output.append(t)

        when has_attribute (field, range_i):
            true:
                let lo = attribute_arg [int](
                    attribute_of (field, range_i),
                    min_val,
                )
                output.append(":")
                var num = fmt.to_string_int(lo)
                output.append(num.as_str())
                num.release()

    output.append("]")


@[test]
function test_generic_field_loop_attributes() -> void:
    var buf = string.String.create()
    emit_fields[Box](ref_of(buf))
    let actual = buf.as_str()
    io.print_line(actual)
    expect(actual == "[w:width:1,h]", actual)
    buf.release()
