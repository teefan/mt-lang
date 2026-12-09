# Spec: docs/language-manual.md §13.7 -- explicit type arguments instantiate a
# generic declaration.  A foreign function has none: its signature is a boundary
# projection, so there is nothing to instantiate.
foreign function conf_foreign_take(x: float) -> void = c.conf_foreign_take

function main() -> int:
    conf_foreign_take[float](1.0)
    return 0
