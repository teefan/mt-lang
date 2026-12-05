# Spec: docs/language-manual.md §6.3 Nullability

function pick(flag: bool, number: int, text: str) -> void:
    let value = if flag: number else: text
    pass

function main() -> int:
    return 0
