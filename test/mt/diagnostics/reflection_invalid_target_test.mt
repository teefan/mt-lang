# expect-error: unknown name nope
public attribute[struct] marked()

struct Plain:
    value: int

function main() -> void:
    if has_attribute(field_of(Plain, nope), marked):
        pass
