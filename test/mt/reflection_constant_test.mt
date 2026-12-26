public attribute [struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int

const TOOL_NAME: str = attribute_arg [str](attribute_of (Draw, tool), name)


@[test]
function test_constant() -> void:
    expect_eq(TOOL_NAME, "draw")
