# expect-error: cannot call editable method bump on immutable c; declare it with var to make it mutable


struct Counter:
    value: int


extending Counter:
    editable function bump() -> void:
        this.value += 1


function main() -> void:
    let c = Counter(value = 0)
    c.bump()
