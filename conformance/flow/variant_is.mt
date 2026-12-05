# Spec: docs/language-manual.md §5.2 Postfix

variant Message:
    quit
    move(x: int)

function main() -> int:
    let m = Message.move(x = 3)
    if not (m is Message.move):
        return 1
    if m is Message.quit:
        return 2
    let q = Message.quit
    if not (q is Message.quit):
        return 3
    if q is Message.move:
        return 4
    return 0
