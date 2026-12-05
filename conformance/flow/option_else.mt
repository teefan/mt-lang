# Spec: docs/language-manual.md §3.2 Constants and variables

function find(ok: bool) -> Option[int]:
    if ok:
        return Option[int].some(value = 5)
    return Option[int].none

function main() -> int:
    let value = find(true) else:
        return 1
    if value != 5:
        return 2
    let missing = find(false) else:
        return 0
    return 3
