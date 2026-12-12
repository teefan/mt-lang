# expect-error: unknown method E.release
enum E: ubyte
    a = 0
    b = 1

function main() -> int:
    let e: E = E.a
    e.release()
    return 0
