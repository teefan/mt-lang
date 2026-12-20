# Spec: docs/language-manual.md §8

var saved: str = ""


function store(n: int) -> void:
    let text = f"value=#{n}"
    saved = text
