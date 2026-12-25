# expect-error: attribute 'tool' has no parameter 'typo'
public attribute[struct] tool(name: str)

@[tool("draw")]
struct Draw:
    x: int

struct Plain:
    x: int

function main() -> void:
    let value = attribute_arg[str](attribute_of(Draw, tool), typo)
