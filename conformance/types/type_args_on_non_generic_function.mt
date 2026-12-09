# Spec: docs/language-manual.md §13.7 -- type arguments belong to a generic
# declaration; a function that declares no type parameters cannot be instantiated.
function conf_plain(x: int) -> int:
    return x

function main() -> int:
    return conf_plain[int](1)
