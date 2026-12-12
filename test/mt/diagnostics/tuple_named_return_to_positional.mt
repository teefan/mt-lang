# expect-error: return type mismatch: expected (int, int), got (x: int, y: int)
function make() -> (int, int):
    let pt = (x = 1, y = 2)
    return pt

function main() -> int:
    return make()._0
