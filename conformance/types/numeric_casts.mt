# Spec: docs/language-manual.md §9 Safety And Conversion Rules

function main() -> int:
    let a: ubyte = 200
    if int<-a != 200:
        return 1
    let b: int = 300
    let c: ubyte = ubyte<-b
    if c != 44:
        return 2
    let d: byte = -1
    let e: int = d
    if e != -1:
        return 3
    return 0
