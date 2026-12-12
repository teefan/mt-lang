## A single-line text field: a buffer, a caret, and the edit rules.
##
## The field owns its text and reads only the snapshot, so a recorded input drives
## it exactly as a keyboard does.  That is the whole reason it is not raygui's
## `raygui_value_box`: that widget reads `GetCharPressed` itself, which makes the
## field impossible to test and impossible to replay.
##
## **Editing is byte-based.**  The caret counts bytes, not characters, so a
## multi-byte character takes several presses to delete and the caret can rest in
## the middle of one.  Grapheme- and codepoint-aware editing is the correct
## behaviour for a console, and it needs a grapheme database the tree does not
## have; a single-line field for a player name does not justify one.  Recorded
## here as the known limit rather than left to be discovered.
##
##   var field = text_field.create(16)
##   field.active = true          # a focus chain sets this
##   field.update(input)          # one frame of typing
##   field.draw(box, "Player name", 18)   # the caret appears only while active
##   let name = field.value()
##
## The caret is always at the end: this is a value field, not an editor, and
## mid-string insertion without selection is a feature nobody uses in a menu.
import std.input as inp
import std.raylib as rl
import std.render.text as text
import std.render.ui as ui
import std.string as string

## A text field: its buffer, its byte limit, and whether it is focused.
##
## **The label is not owned.**  A field is a buffer and a caret; the text beside it
## belongs to the caller, because the caller is the one that knows the locale.  The
## first version stored `label` and drew it verbatim, so the showcase's settings page
## rendered the raw key `settings.name` in both languages — the exact silent failure
## `std/text/locale` exists to expose.  `draw` takes the label for that reason.
##
## `buffer` is owned.  `capacity` is the byte limit, enforced on insert so the
## buffer cannot grow past what the caller budgeted for.
public struct Field:
    buffer: string.String
    capacity: ptr_uint
    ## Whether this field currently receives typed input.  A chain sets it.
    active: bool


## A field with an empty buffer and a `capacity`-byte limit.
public function create(capacity: ptr_uint) -> Field:
    return Field(
        buffer = string.String.create(),
        capacity = capacity,
        active = false,
    )


extending Field:
    public editable function release() -> void:
        this.buffer.release()

    public function value() -> str:
        ## The current text, borrowed.  Valid until the next `update`.
        return this.buffer.as_str()

    public editable function set_value(value: str) -> void:
        ## Replace the contents, truncated to `capacity`.
        ##
        ## Truncating rather than rejecting keeps a saved name that no longer fits a
        ## smaller field usable; a caller that cares can compare lengths.
        this.buffer.clear()
        var i: ptr_uint = 0
        while i < value.len and this.buffer.len() < this.capacity:
            this.buffer.push_byte(value.byte_at(i))
            i += 1

    public editable function update(input: ref[inp.InputSnapshot]) -> void:
        ## Apply one frame of typing to the buffer.
        ##
        ## Only an active field consumes input.  Typed bytes are appended up to
        ## `capacity`; backspace removes the last *byte*, and stops at an empty
        ## buffer.  Returns nothing: a field's value is read with `value`, so a
        ## caller never has to thread a result through.
        if not this.active:
            return
        let typed = input.text_bytes()
        var i: ptr_uint = 0
        while i < typed.len:
            if this.buffer.len() >= this.capacity:
                break
            this.buffer.push_byte(unsafe: typed.data[i])
            i += 1
        if input.backspace_pressed and this.buffer.len() > 0:
            this.buffer.truncate(this.buffer.len() - 1)

    public function draw(box: ui.Rect, label: str, font_size: int) -> void:
        ## Draw `label` on the left and the value on the right, with the caret shown
        ## as a trailing bar when active.
        ##
        ## `label` is a parameter rather than field state: it is localized text, and a
        ## field that stored it would have to be rebuilt whenever the locale changed.
        ##
        ## The caret is a static block rather than a blink: a blink needs a clock,
        ## and a field that is focused is already told apart by its border.
        let border = if this.active: rl.Color(
            r = 160, g = 210, b = 255, a = 255
        ) else: rl.Color(r = 90, g = 100, b = 120, a = 255)
        let fill = if this.active: rl.Color(
            r = 30, g = 40, b = 58, a = 255
        ) else: rl.Color(r = 24, g = 28, b = 38, a = 255)
        ui.draw_panel(box, fill, border)
        let row_y = box.y + (box.height - float<-font_size) / 2.0
        text.draw_aligned(
            label,
            box.x + 10.0,
            row_y,
            box.width * 0.4,
            font_size,
            text.Align.start,
            rl.Color(r = 190, g = 198, b = 212, a = 255),
        )
        let value_x = box.x + box.width * 0.4
        let value_width = box.width * 0.6 - 10.0
        let value_text = this.buffer.as_str()
        text.draw_aligned(
            value_text,
            value_x,
            row_y,
            value_width,
            font_size,
            text.Align.start,
            rl.Color(r = 235, g = 238, b = 245, a = 255),
        )
        if this.active:
            # The caret is drawn beside the value rather than appended to a copy of
            # it: `draw` runs every frame, and a copy would be an allocation per
            # frame for one underscore.
            let caret_x = value_x + text.measure(value_text, font_size)
            text.draw_aligned(
                "_", caret_x, row_y, 20.0, font_size, text.Align.start, rl.Color(r = 235, g = 238, b = 245, a = 255)
            )
