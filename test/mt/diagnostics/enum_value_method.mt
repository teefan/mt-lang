# expect-error: unknown method E.release
enum E: ubyte
    a = 0
    b = 1

function main() -> int:
    var e: E = E.a
    e.release()
    return 0
