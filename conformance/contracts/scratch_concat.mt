# Spec: docs/language-manual.md §3.4c Behavioral contracts

@[no_heap]
function join(left: str, right: str) -> ptr_uint:
    let joined = left + right
    return joined.len

function main() -> int:
    return int<-join("a", "b")
