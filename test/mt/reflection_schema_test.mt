import std.string as string

public attribute [struct] tool(name: str)
public attribute [field] doc(text: str)

@[tool("draw")]
struct Draw:
    @[doc("width")]
    w: int
    h: int

@[tool("erase")]
struct Erase:
    w: int
    @[doc("height")]
    h: int


function show[T](buf: ref[string.String]) -> void:
    when has_attribute (T, tool):
        true:
            buf.append(attribute_arg [str](attribute_of (T, tool), name))
    buf.append("[")
    inline for field in fields_of (T):
        buf.append(field.name)
        when has_attribute (field, doc):
            true:
                buf.append(":")
                buf.append(attribute_arg [str](attribute_of (field, doc), text))
        buf.append(";")
    buf.append("]")


@[test]
function test_schema() -> void:
    var buf = string.String.create()
    show[Draw](ref_of(buf))
    show[Erase](ref_of(buf))
    show[Draw](ref_of(buf))
    expect_eq(buf.as_str(), "draw[w:width;h;]erase[w;h:height;]draw[w:width;h;]")
    buf.release()
