public attribute [struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int

@[tool("erase")]
struct Erase:
    x: int


function tool_name[T]() -> str:
    return attribute_arg [str](attribute_of (T, tool), name)


@[test]
function test_specializations() -> void:
    expect_eq(tool_name[Draw](), "draw")
    expect_eq(tool_name[Erase](), "erase")
    expect_eq(tool_name[Draw](), "draw")
