public attribute [struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int


@[test]
function test_concrete() -> void:
    let value = attribute_arg [str](attribute_of (Draw, tool), name)
    expect_eq(value, "draw")
