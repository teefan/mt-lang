# Spec: docs/language-manual.md §4.6 Range indexing

function main() -> int:
    var values = array[int, 4](10, 20, 30, 40)
    let middle = values[1..3]
    if middle.len != 2:
        return 1
    if middle[0] != 20 or middle[1] != 30:
        return 2
    let text = "hello world"
    let head = text[0..5]
    if head.len != 5:
        return 3
    if head[0] != 'h' or head[4] != 'o':
        return 4
    return 0
