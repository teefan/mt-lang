# expect-error: lowering: cannot fold attribute_arg
public attribute[struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int

struct Plain:
    x: int

const VALUE: str = attribute_arg[str](attribute_of(Plain, tool), name)
