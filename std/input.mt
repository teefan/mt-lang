## Input action mapping — decouple logical actions from physical inputs.
##
## Define actions, bind keyboard/mouse/gamepad inputs, and
## query the map each frame using your platform's input API.
##
##   import std.input as inp
##   const ACTION_JUMP: ptr_uint = 0
##   var map = inp.InputMap.create()
##   map.bind_key(ACTION_JUMP, KEY_SPACE)
##   map.bind_gamepad(ACTION_JUMP, 0, GAMEPAD_BUTTON_A)
##   ...
##   if map.check_digital(ACTION_JUMP, key_down, mouse_down, gamepad_down):
##       do_jump()

import std.serialize as serialize
import std.vec as vec

public enum InputKind: ubyte
    key = 0
    mouse_button = 1
    gamepad_button = 2

public struct InputBinding:
    kind: InputKind
    code: int
    device_id: int

public struct InputAction:
    name: str
    bindings: vec.Vec[InputBinding]

public const KEY_CAPACITY: ptr_uint = 512
## Bytes of typed text one snapshot can carry.  A frame that types more than this
## is a paste, which needs its own path rather than a bigger buffer.
public const TEXT_CAPACITY: ptr_uint = 64
public const MOUSE_CAPACITY: ptr_uint = 8
public const GAMEPAD_CAPACITY: ptr_uint = 4
public const GAMEPAD_BUTTON_CAPACITY: ptr_uint = 32
public const GAMEPAD_AXIS_CAPACITY: ptr_uint = 8

## Fixed-capacity input state for tests, replays, and deterministic game loops.
## Backends fill this snapshot; gameplay code never needs platform callbacks.
##
## Digital state (`keys`, `mouse_buttons`, `gamepads`) and analog state
## (`pointer`, `wheel`, `axes`) are separate: a 2D game needs a pointer position
## and at least one stick/throttle axis, and none of these is expressible as a
## bool.  A replay is only complete if it carries both halves.
##
## **Edges are part of the snapshot.**  Kept-state alone cannot express "pressed
## this frame", so before this every game and the debug overlay called
## `rl.is_key_pressed` directly — which made a menu unreplayable and contradicted
## the "step sees only latched input" contract (§4.1).  `begin_frame` rotates the
## held state into `previous_keys`/`previous_mouse`/`previous_gamepads`, and
## `just_pressed`/`just_released` read the edge from the two halves.  The order
## matters: call `begin_frame` once per displayed frame, then write the current
## held state.
## Fixed-size and pointer-free, so a replay can pack it byte-for-byte.
@[packed]
@[serializable]
public struct InputSnapshot:
    keys: array[bool, 512]
    mouse_buttons: array[bool, 8]
    gamepads: array[array[bool, 32], 4]
    pointer: vec2
    ## Mouse-wheel delta this frame.  A wheel is an event, not a held state;
    ## positive y scrolls up/away, positive x scrolls right.
    wheel: vec2
    axes: array[array[float, 8], 4]
    previous_keys: array[bool, 512]
    previous_mouse: array[bool, 8]
    previous_gamepads: array[array[bool, 32], 4]
    ## Text typed this frame, as UTF-8 bytes.  Typing is an *event stream*, not a
    ## key state: `get_char_pressed` drains a queue, and two frames of "a" are four
    ## frames of "aa" — nothing about a held key says how many characters arrived.
    ## So the bytes are part of the snapshot, which is what keeps a text field
    ## replayable alongside the rest of the input.
    text: array[ubyte, 64]
    ## How many of `text` are valid.
    text_len: ptr_uint
    ## Whether backspace was pressed this frame.  Deleting is an edge, so it rides
    ## with the other edges rather than being inferred from a held key.
    backspace_pressed: bool

public struct InputMap:
    actions: vec.Vec[InputAction]

# ── public API ──

extending InputSnapshot:
    public static function create() -> InputSnapshot:
        return zero[InputSnapshot]

    public editable function push_text(value: ubyte) -> void:
        ## Append one typed byte, dropping it once the buffer is full.
        ##
        ## Dropping rather than growing keeps the snapshot a fixed-size value, which
        ## is what lets it be copied into a replay.  A frame that fills 64 bytes is
        ## already past what a person can type.
        if this.text_len >= TEXT_CAPACITY:
            return
        this.text[this.text_len] = value
        this.text_len += 1

    public function text_bytes() -> span[ubyte]:
        ## The bytes typed this frame.
        return span[ubyte](data = ptr_of(this.text[0]), len = this.text_len)

    public editable function set_backspace(pressed: bool) -> void:
        this.backspace_pressed = pressed

    public editable function set_pointer(x: float, y: float) -> void:
        this.pointer = vec2(x = x, y = y)

    public function pointer_position() -> vec2:
        return this.pointer

    public editable function set_wheel(x: float, y: float) -> void:
        ## Record this frame's wheel delta.  The backend calls this once per
        ## frame; zero means no scroll.
        this.wheel = vec2(x = x, y = y)

    public function wheel_delta() -> vec2:
        ## The wheel delta recorded for this frame.
        return this.wheel

    public editable function set_axis(device: int, axis: int, value: float) -> void:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or axis < 0 or ptr_uint<-axis >= GAMEPAD_AXIS_CAPACITY
        ):
            return
        this.axes[device][axis] = value

    public function axis_value(device: int, axis: int) -> float:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or axis < 0 or ptr_uint<-axis >= GAMEPAD_AXIS_CAPACITY
        ):
            return 0.0
        return this.axes[device][axis]

    public editable function set_key(code: int, down: bool) -> void:
        if code < 0 or ptr_uint<-code >= KEY_CAPACITY:
            return
        this.keys[code] = down

    public function key_down(code: int) -> bool:
        if code < 0 or ptr_uint<-code >= KEY_CAPACITY:
            return false
        return this.keys[code]

    ## True when any code in `keys` is held.  The list is usually a
    ## parenthesized span literal: `snapshot.any_down((KEY_A, KEY_LEFT))`.
    public function any_down(keys: span[int]) -> bool:
        for code in keys:
            if this.key_down(code):
                return true
        return false

    public editable function set_mouse_button(button: int, down: bool) -> void:
        if button < 0 or ptr_uint<-button >= MOUSE_CAPACITY:
            return
        this.mouse_buttons[button] = down

    public function mouse_button_down(button: int) -> bool:
        if button < 0 or ptr_uint<-button >= MOUSE_CAPACITY:
            return false
        return this.mouse_buttons[button]

    public editable function set_gamepad_button(device: int, button: int, down: bool) -> void:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or button < 0 or ptr_uint<-button >= GAMEPAD_BUTTON_CAPACITY
        ):
            return
        this.gamepads[device][button] = down

    public function gamepad_button_down(device: int, button: int) -> bool:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or button < 0 or ptr_uint<-button >= GAMEPAD_BUTTON_CAPACITY
        ):
            return false
        return this.gamepads[device][button]

    public editable function begin_frame() -> void:
        ## Rotate the held state into `previous_*`.  Call once per displayed
        ## frame, *before* writing the current held state, so an edge is measured
        ## between consecutive frames.
        var i: ptr_uint = 0
        while i < KEY_CAPACITY:
            this.previous_keys[i] = this.keys[i]
            i += 1
        var m: ptr_uint = 0
        while m < MOUSE_CAPACITY:
            this.previous_mouse[m] = this.mouse_buttons[m]
            m += 1
        var d: ptr_uint = 0
        while d < GAMEPAD_CAPACITY:
            var b: ptr_uint = 0
            while b < GAMEPAD_BUTTON_CAPACITY:
                this.previous_gamepads[d][b] = this.gamepads[d][b]
                b += 1
            d += 1
        # Typed text is per-frame, not kept: it is an event stream, so a new frame
        # starts empty and the backend pushes what arrived during it.  The wheel
        # is the same shape: a delta, not a held state.
        this.text_len = 0
        this.backspace_pressed = false
        this.wheel = vec2(x = 0.0, y = 0.0)

    public function just_pressed(code: int) -> bool:
        ## True only on the frame a key went from up to down.  A held key reports
        ## this once, which is what a menu, a jump and a pause toggle need.
        if code < 0 or ptr_uint<-code >= KEY_CAPACITY:
            return false
        return this.keys[code] and not this.previous_keys[code]

    public function just_released(code: int) -> bool:
        if code < 0 or ptr_uint<-code >= KEY_CAPACITY:
            return false
        return this.previous_keys[code] and not this.keys[code]

    public function mouse_just_pressed(button: int) -> bool:
        if button < 0 or ptr_uint<-button >= MOUSE_CAPACITY:
            return false
        return this.mouse_buttons[button] and not this.previous_mouse[button]

    public function mouse_just_released(button: int) -> bool:
        if button < 0 or ptr_uint<-button >= MOUSE_CAPACITY:
            return false
        return this.previous_mouse[button] and not this.mouse_buttons[button]

    public function gamepad_just_pressed(device: int, button: int) -> bool:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or button < 0 or ptr_uint<-button >= GAMEPAD_BUTTON_CAPACITY
        ):
            return false
        return this.gamepads[device][button] and not this.previous_gamepads[device][button]


extending InputMap:
    public static function create() -> InputMap:
        return InputMap(actions = vec.Vec[InputAction].create())

    public editable function add_action(name: str) -> ptr_uint:
        let id = this.actions.len()
        let action = InputAction(name = name, bindings = vec.Vec[InputBinding].create())
        this.actions.push(action)
        return id

    public editable function bind_key(action_id: ptr_uint, keycode: int) -> void:
        let action_ptr = this.actions.get(action_id) else:
            return
        unsafe:
            read(action_ptr).bindings.push(
                InputBinding(kind = InputKind.key, code = keycode, device_id = 0)
            )

    public editable function bind_mouse(action_id: ptr_uint, button: int) -> void:
        let action_ptr = this.actions.get(action_id) else:
            return
        unsafe:
            read(action_ptr).bindings.push(
                InputBinding(kind = InputKind.mouse_button, code = button, device_id = 0)
            )

    public editable function bind_gamepad(action_id: ptr_uint, gamepad_id: int, button: int) -> void:
        let action_ptr = this.actions.get(action_id) else:
            return
        unsafe:
            read(action_ptr).bindings.push(
                InputBinding(kind = InputKind.gamepad_button, code = button, device_id = gamepad_id)
            )

    public function action_count() -> ptr_uint:
        return this.actions.len()

    public function action_name(action_id: ptr_uint) -> str:
        let action_ptr = this.actions.get(action_id) else:
            return ""
        unsafe:
            return read(action_ptr).name

    public function check_digital(
        action_id: ptr_uint,
        key_down: fn(code: int) -> bool,
        mouse_down: fn(button: int) -> bool,
        gamepad_down: fn(device: int, button: int) -> bool,
    ) -> bool:
        let action_ptr = this.actions.get(action_id) else:
            return false
        unsafe:
            let action = read(action_ptr)
            for entry in action.bindings:
                let binding = read(entry)
                if binding.kind == InputKind.key and key_down(binding.code):
                    return true
                if binding.kind == InputKind.mouse_button and mouse_down(binding.code):
                    return true
                if binding.kind == InputKind.gamepad_button and gamepad_down(binding.device_id, binding.code):
                    return true
        return false

    public function check_digital_snapshot(
        action_id: ptr_uint,
        state: ref[InputSnapshot],
    ) -> bool:
        let action_ptr = this.actions.get(action_id) else:
            return false
        unsafe:
            let action = read(action_ptr)
            for entry in action.bindings:
                let binding = read(entry)
                if binding.kind == InputKind.key and state.key_down(binding.code):
                    return true
                if binding.kind == InputKind.mouse_button and state.mouse_button_down(binding.code):
                    return true
                if (
                    binding.kind == InputKind.gamepad_button
                    and state.gamepad_button_down(binding.device_id, binding.code)
                ):
                    return true
        return false

    public function binding_count(action_id: ptr_uint) -> ptr_uint:
        let action_ptr = this.actions.get(action_id) else:
            return 0
        unsafe:
            return read(action_ptr).bindings.len()

    public function binding_at(action_id: ptr_uint, index: ptr_uint) -> Option[InputBinding]:
        let action_ptr = this.actions.get(action_id) else:
            return Option[InputBinding].none
        unsafe:
            let b_ptr = read(action_ptr).bindings.get(index) else:
                return Option[InputBinding].none
            return Option[InputBinding].some(value = read(b_ptr))

    public editable function release() -> void:
        for entry in this.actions:
            unsafe:
                read(entry).bindings.release()
        this.actions.release()
