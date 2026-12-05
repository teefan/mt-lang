# Spec: docs/language-manual.md §8 Strings, C Strings, And Format Strings

function main() -> int:
    let hex = f"#{255:x}"
    if hex != "ff":
        return 1
    let precise = f"#{1.5:.2}"
    if precise != "1.50":
        return 2
    return 0
