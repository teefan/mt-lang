# Spec: docs/language-manual.md §3.4c Behavioral contracts

function sink(text: str) -> ptr_uint:
    return text.len

@[no_heap]
function formatted(value: int) -> ptr_uint:
    return sink(f"value=#{value}")

function main() -> int:
    return int<-formatted(3)
