# expect-error: match requires an enum, variant, integer, str, or tuple scrutinee, got float
function main() -> int:
    let x = 1.5
    match x:
        _:
            return 0
