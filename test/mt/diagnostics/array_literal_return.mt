# expect-error: return type mismatch: expected array[int, 3], got (int, int, int)
function values() -> array[int, 3]:
    return (1, 2, 3)

function main() -> int:
    return values()[0]
