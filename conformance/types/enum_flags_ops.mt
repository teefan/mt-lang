# Spec: docs/language-manual.md §3.4a Enum and flags operators

enum State: ubyte
    idle = 0
    running = 1

flags Mask: uint
    a = 1 << 0
    b = 1 << 1

function main() -> int:
    if not (State.running > State.idle):
        return 1
    if not (State.idle < State.running):
        return 2
    let both = Mask.a | Mask.b
    if (both & Mask.a) == 0:
        return 3
    if (both ^ Mask.b) != Mask.a:
        return 4
    return 0
