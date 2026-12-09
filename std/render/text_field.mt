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
##   var field = text_field.create("player", 16)
##   var editing = field.update(input, KEY_ENTER)
##   field.draw(box, 18, editing)
##
## The caret is always at the end: this is a value field, not an editor, and
## mid-string insertion without selection is a feature nobody uses in a menu.
import std.input as inp
import std.raylib as rl
import std.render.text as text
import std.render.ui as ui
import std.string as string

## A text field: its buffer, the label drawn beside it, and whether it is focused.
##
## `buffer` is owned.  `capacity` is the byte limit, enforced on insert so the
## buffer cannot grow past what the caller budgeted for.
public struct Field:
    label: string.String
    buffer: string.String
    capacity: ptr_uint
    ## Whether this field currently receives typed input.  A chain sets it.
    active: bool

## A field labelled `label` with an empty buffer and a `capacity`-byte limit.
public function create(label: str, capacity: ptr_uint) -> Field:
    return Field(
        label = string.String.from_str(label),
        buffer = string.String.create(),
        capacity = capacity,
        active = false
    )

extending Field:
    public editable function release() -> void:
        this.label.release()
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

    public function draw(box: ui.Rect, font_size: int) -> void:
        ## Draw the label on the left and the value on the right, with the caret
        ## shown as a trailing bar when active.
        ##
        ## The caret is a static block rather than a blink: a blink needs a clock,
        ## and a field that is focused is already told apart by its border.
        let border = if this.active: rl.Color(r = 160, g = 210, b = 255, a = 255) else: rl.Color(r = 90, g = 100, b = 120, a = 255)
        let fill = if this.active: rl.Color(r = 30, g = 40, b = 58, a = 255) else: rl.Color(r = 24, g = 28, b = 38, a = 255)
        ui.draw_panel(box, fill, border)
        text.draw_aligned(this.label.as_str(), box.x + 10.0, box.y + (box.height - float<-font_size) / 2.0, box.width * 0.4, font_size, text.Align.start, rl.Color(r = 190, g = 198, b = 212, a = 255))
        var value_text = this.buffer.as_str()
        let caret = if this.active: "_" else: ""
        if caret.len > 0:
            var with_caret = string.String.from_str(value_text)
            defer:
                with_caret.release()
            with_caret.append(caret)
            text.draw_aligned(with_caret.as_str(), box.x + box.width * 0.4, box.y + (box.height - float<-font_size) / 2.0, box.width * 0.6 - 10.0, font_size, text.Align.start, rl.Color(r = 235, g = 238, b = 245, a = 255))
        else:
            text.draw_aligned(value_text, box.x + box.width * 0.4, box.y + (box.height - float<-font_size) / 2.0, box.width * 0.6 - 10.0, font_size, text.Align.start, rl.Color(r = 235, g = 238, b = 245, a = 255))
