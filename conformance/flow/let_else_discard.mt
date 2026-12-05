# Spec: docs/language-manual.md §3.2 Constants and variables

function main() -> int:
    let _ = Option[int].some(value = 1) else:
        return 1
    let _ = Option[int].none else:
        return 0
    return 2
