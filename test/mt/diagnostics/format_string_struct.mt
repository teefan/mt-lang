# expect-error: cannot interpolate value of type Point in a format string
## f-string interpolations accept str/cstr/bool/numeric/enum/hook types; an
## aggregate type previously fell through to an int cast in generated C.
struct Point:
    x: int
    y: int


function main() -> int:
    let point = Point(x = 1, y = 2)
    let text = f"point=#{point}"
    let _ = text
    return 0
