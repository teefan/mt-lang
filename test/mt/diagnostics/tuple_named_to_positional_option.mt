# expect-error: argument o to take expects Option[(int, int)], got Option[(x: int, y: int)]
function make() -> Option[(x = int, y = int)]:
    return Option.none

function take(o: Option[(int, int)]) -> int:
    return 0

function main() -> int:
    return take(make())
