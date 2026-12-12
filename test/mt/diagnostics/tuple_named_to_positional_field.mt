# expect-error: field Segment.start expects (int, int), got (x: int, y: int)
struct Segment:
    start: (int, int)

function main() -> int:
    let s = Segment(start = (x = 1, y = 2))
    return s.start._0
