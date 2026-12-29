import left as a


struct Box:
    BONUS: int


function main() -> int:
    let a = Box(BONUS = 5)
    return a.BONUS
