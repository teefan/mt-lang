public attribute [struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int


@[test]
function test_application() -> void:
    var count = 0
    inline for app in attributes_of (Draw, tool):
        expect_eq(attribute_arg [str](app, name), "draw")
        count += 1
    expect_eq(count, 1)
