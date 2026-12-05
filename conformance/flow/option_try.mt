# Spec: docs/language-manual.md §3.2 Constants and variables

function find(ok: bool) -> Option[int]:
    if ok:
        return Option[int].some(value = 6)
    return Option[int].none

function next(ok: bool) -> Option[int]:
    let value = try find(ok)
    return Option[int].some(value = value + 1)

function main() -> int:
    match next(true):
        Option.some as some:
            if some.value != 7:
                return 1
        Option.none:
            return 2
    match next(false):
        Option.some:
            return 3
        Option.none:
            pass
    return 0
