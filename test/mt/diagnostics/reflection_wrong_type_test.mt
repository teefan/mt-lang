# expect-error: attribute 'tool' argument 'name' type mismatch
public attribute[struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int

struct Plain:
    x: int

function main() -> void:
    let value = attribute_arg[int](attribute_of(Draw, tool), name)
