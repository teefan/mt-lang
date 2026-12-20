# Spec: docs/language-manual.md §8

import std.str


function matches(n: int) -> bool:
    let text = f"value=#{n}"
    return text.equal("value=7") and text.len == 7


function main() -> int:
    return if matches(7): 0 else: 1
