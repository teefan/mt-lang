# Spec: docs/language-manual.md §4.3b Parallel Blocks

function main() -> int:
    var left: int = 0
    var right: int = 0
    parallel:
        left = 20
        right = 22
    if left + right != 42:
        return 1
    return 0
