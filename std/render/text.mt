## Text layout: wrapping, alignment and formatting.
##
## raylib measures and draws text but does not lay it out.  `std/` had no wrap,
## no alignment, and no line-height handling, so every game that wanted a
## paragraph, a centred title or a right-aligned counter computed it by hand —
## and the three shipped games hard-coded `(10, 10)` for the HUD and
## `(236, 210)` / `(300, 210)` for a centred message.
##
## Everything here is measured through `measure_text`, so wrapping works with the
## default font and any loaded one, and a caller does not need a glyph table.
import std.raylib as rl
import std.string as string
import std.vec as vec

## How a line is aligned within its box.
public enum Align: ubyte
    start = 0
    center = 1
    end = 2

## Break `text` into lines no wider than `max_width` at `font_size`.
##
## Greedy on spaces, which is what a HUD and a paragraph both want; a single word
## longer than `max_width` is emitted on its own line rather than dropped, so text
## never silently disappears.  Explicit `\n` always breaks.
##
## Returns owned strings the caller must release — the signature is `ref[Vec]`
## for the same reason `ecs` takes spans: a returned `Vec` would need an owner.
public function wrap_into(text: str, font_size: int, max_width: float, lines: ref[vec.Vec[string.String]]) -> void:
    if text.len == 0:
        return
    # A non-positive width means "no metrics" (a GL-less test, or a collapsed
    # layout box).  Emit the text unbroken rather than nothing: silently
    # dropping every line is a worse failure than overflowing.
    if max_width <= 0.0:
        lines.push(string.String.from_str(text))
        return
    # Each completed line is *moved* into `lines`; the local is only a scratch
    # buffer for the line in progress, and is released when the loop ends with
    # content still in it.
    var current = string.String.create()
    var i: ptr_uint = 0
    var word_start: ptr_uint = 0
    while i <= text.len:
        let at_end = i == text.len
        let at_break = not at_end and (text.byte_at(i) == '\n' or text.byte_at(i) == ' ')
        if at_end or at_break:
            if i > word_start or at_break:
                let word = text.slice(word_start, i - word_start)
                append_word(lines, ref_of(current), word, font_size, max_width)
            if not at_end and text.byte_at(i) == '\n':
                # An explicit newline flushes even an empty line, so paragraph
                # spacing survives.
                lines.push(current)
                current = string.String.create()
            word_start = i + 1
        i += 1
    if current.len() > 0:
        lines.push(current)
        current = string.String.create()
    current.release()

## The total height of `line_count` lines at `font_size`.
public function block_height(line_count: ptr_uint, font_size: int) -> float:
    if line_count == 0:
        return 0.0
    return float<-line_count * float<-font_size * LINE_SPACING

## Default line height as a multiple of the font size.  raylib's default font is
## tight, so 1.35 gives a paragraph room to breathe without looking spaced out.
public const LINE_SPACING: float = 1.35

## Draw `text` wrapped inside `bounds`, aligned horizontally by `horizontal` and
## vertically as a block by `vertical`.
public function draw_wrapped(text: str, x: float, y: float, max_width: float, font_size: int, horizontal: Align, vertical: Align, tint: rl.Color) -> void:
    var lines = vec.Vec[string.String].create()
    defer:
        release_lines(ref_of(lines))
    wrap_into(text, font_size, max_width, ref_of(lines))
    if lines.len() == 0:
        return
    let line_height = float<-font_size * LINE_SPACING
    var start_y = y
    if vertical == Align.center:
        start_y = y - block_height(lines.len(), font_size) / 2.0
    else if vertical == Align.end:
        start_y = y - block_height(lines.len(), font_size)
    var i: ptr_uint = 0
    while i < lines.len():
        let line_ptr = lines.get(i) else:
            break
        let line = unsafe: read(line_ptr).as_str()
        let width = float<-rl.measure_text(line, font_size)
        var line_x = x
        if horizontal == Align.center:
            line_x = x + (max_width - width) / 2.0
        else if horizontal == Align.end:
            line_x = x + (max_width - width)
        rl.draw_text(line, int<-line_x, int<-(start_y + float<-i * line_height), font_size, tint)
        i += 1

## Draw one line aligned within `[x, x + width)`.
public function draw_aligned(text: str, x: float, y: float, width: float, font_size: int, horizontal: Align, tint: rl.Color) -> void:
    if text.len == 0:
        return
    let measured = float<-rl.measure_text(text, font_size)
    var draw_x = x
    if horizontal == Align.center:
        draw_x = x + (width - measured) / 2.0
    else if horizontal == Align.end:
        draw_x = x + (width - measured)
    rl.draw_text(text, int<-draw_x, int<-y, font_size, tint)

## Draw `text` with a one-pixel-offset drop shadow.  Cheap legibility over a busy
## background, which is most of what a HUD needs.
public function draw_shadowed(text: str, x: int, y: int, font_size: int, tint: rl.Color, shadow: rl.Color) -> void:
    rl.draw_text(text, x + 1, y + 1, font_size, shadow)
    rl.draw_text(text, x, y, font_size, tint)

## `M:SS`, or `H:MM:SS` past an hour.
##
## The showcase printed `time #{float<-int<-(g.state.remaining * 10.0) / 10.0}`,
## which reads as `43.2` — a raw float in a game HUD.  A timer is a clock, so
## this formats one.
public function format_time(seconds: float) -> string.String:
    var total = seconds
    if total < 0.0:
        total = 0.0
    let whole = int<-total
    let hours = whole / 3600
    let minutes = whole % 3600 / 60
    let secs = whole % 60
    if hours > 0:
        return string.String.from_str(f"#{hours}:#{pad2(minutes)}:#{pad2(secs)}")
    return string.String.from_str(f"#{minutes}:#{pad2(secs)}")

## A count with thousands separators, for a score.  `12345` reads as `12,345`.
##
## Returns an owned `String`: the digits are built back-to-front, so the result
## must outlive this call.  A caller that only needs it for one `draw_text` uses
## `format_count_str`, which releases it.
public function format_count(value: int) -> string.String:
    var negative = value < 0
    var magnitude = value
    if negative:
        magnitude = -value
    var digits = string.String.create()
    defer:
        digits.release()
    var remaining = magnitude
    var group = 0
    if remaining == 0:
        digits.push_byte('0')
    while remaining > 0:
        if group > 0 and group % 3 == 0:
            digits.push_byte(',')
        digits.push_byte(ubyte<-(48 + remaining % 10))
        remaining = remaining / 10
        group += 1
    var result = string.String.create()
    if negative:
        result.push_byte('-')
    # `String` exposes no random access, so read the reversed digits through the
    # `str` view it hands back.
    let reversed = digits.as_str()
    var i = reversed.len
    while i > 0:
        i -= 1
        result.push_byte(reversed.byte_at(i))
    return result

public function release_lines(lines: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < lines.len():
        let line_ptr = lines.get(i) else:
            break
        unsafe: read(line_ptr).release()
        i += 1
    lines.release()

## Append `word` to the current line, starting a new line first when it would
## overflow.  A word wider than the box gets its own line.
function append_word(lines: ref[vec.Vec[string.String]], current: ref[string.String], word: str, font_size: int, max_width: float) -> void:
    if word.len == 0:
        return
    # `candidate` is an owned scratch buffer; the `str` view handed to
    # `measure_text` must be taken into a named binding first.  Passing
    # `candidate.as_str()` inline measured 0 -- the view was read from a buffer
    # the expression had already left scope.
    var candidate = string.String.from_str(current.as_str())
    if candidate.len > 0:
        candidate.append(" ")
    candidate.append(word)
    let candidate_view = candidate.as_str()
    let width = rl.measure_text(candidate_view, font_size)
    if width <= max_width or current.len() == 0:
        current.append(" ")
        current.append(word)
        candidate.release()
        return
    lines.push(current)
    current.release()
    unsafe: read(ptr_of(current)) = string.String.from_str(word)
    candidate.release()

function pad2(value: int) -> str:
    if value < 10:
        return f"0#{value}"
    return f"#{value}"
