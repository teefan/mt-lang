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

import std.math as math
import std.vec as vec

public enum InputKind: ubyte
    key = 0
    mouse_button = 1
    gamepad_button = 2
    gamepad_axis = 3

public struct InputBinding:
    kind: InputKind
    code: int
    device_id: int

public struct InputAction:
    name: str
    bindings: vec.Vec[InputBinding]

public const KEY_CAPACITY: ptr_uint = 512
public const SPECIAL_KEY_BASE: int = 0x40000000
public const SPECIAL_KEY_CAPACITY: ptr_uint = 512
public const MOUSE_CAPACITY: ptr_uint = 8
public const GAMEPAD_CAPACITY: ptr_uint = 4
public const GAMEPAD_BUTTON_CAPACITY: ptr_uint = 32
public const GAMEPAD_AXIS_CAPACITY: ptr_uint = 8
public const DEFAULT_DEADZONE: float = 0.2

public type ActionId = ptr_uint

## Fixed-capacity input state for tests, replays, and deterministic game loops.
## Backends fill this snapshot; gameplay code never needs platform callbacks.
public struct InputSnapshot:
    keys: array[bool, 512]
    special_keys: array[bool, 512]
    mouse_buttons: array[bool, 8]
    gamepads: array[array[bool, 32], 4]
    gamepad_axes: array[array[float, 8], 4]
    mouse_x: float
    mouse_y: float
    mouse_delta_x: float
    mouse_delta_y: float

public struct InputMap:
    actions: vec.Vec[InputAction]
    deadzone: float

# ── public API ──

extending InputSnapshot:
    public static function create() -> InputSnapshot:
        return zero[InputSnapshot]

    public editable function set_key(code: int, down: bool) -> void:
        if code < 0:
            return
        if ptr_uint<-code < KEY_CAPACITY:
            this.keys[code] = down
            return
        let special = code - SPECIAL_KEY_BASE
        if special >= 0 and ptr_uint<-special < SPECIAL_KEY_CAPACITY:
            this.special_keys[special] = down

    public function key_down(code: int) -> bool:
        if code < 0:
            return false
        if ptr_uint<-code < KEY_CAPACITY:
            return this.keys[code]
        let special = code - SPECIAL_KEY_BASE
        if special >= 0 and ptr_uint<-special < SPECIAL_KEY_CAPACITY:
            return this.special_keys[special]
        return false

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

    public editable function set_gamepad_axis(device: int, axis: int, value: float) -> void:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or axis < 0 or ptr_uint<-axis >= GAMEPAD_AXIS_CAPACITY
        ):
            return
        var clamped = value
        if clamped < -1.0:
            clamped = -1.0
        if clamped > 1.0:
            clamped = 1.0
        this.gamepad_axes[device][axis] = clamped

    public function gamepad_axis(device: int, axis: int) -> float:
        if (
            device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY
            or axis < 0 or ptr_uint<-axis >= GAMEPAD_AXIS_CAPACITY
        ):
            return 0.0
        return this.gamepad_axes[device][axis]

    public editable function set_mouse_position(x: float, y: float) -> void:
        this.mouse_x = x
        this.mouse_y = y

    public editable function set_mouse_delta(dx: float, dy: float) -> void:
        this.mouse_delta_x = dx
        this.mouse_delta_y = dy

    public editable function add_mouse_delta(dx: float, dy: float) -> void:
        this.mouse_delta_x += dx
        this.mouse_delta_y += dy

    public editable function clear_gamepad(device: int) -> void:
        if device < 0 or ptr_uint<-device >= GAMEPAD_CAPACITY:
            return
        var button: ptr_uint = 0
        while button < GAMEPAD_BUTTON_CAPACITY:
            this.gamepads[device][button] = false
            button += 1
        var axis: ptr_uint = 0
        while axis < GAMEPAD_AXIS_CAPACITY:
            this.gamepad_axes[device][axis] = 0.0
            axis += 1

    public editable function clear_held() -> void:
        var key: ptr_uint = 0
        while key < KEY_CAPACITY:
            this.keys[key] = false
            key += 1
        var special: ptr_uint = 0
        while special < SPECIAL_KEY_CAPACITY:
            this.special_keys[special] = false
            special += 1
        var button: ptr_uint = 0
        while button < MOUSE_CAPACITY:
            this.mouse_buttons[button] = false
            button += 1
        var gamepad: ptr_uint = 0
        while gamepad < GAMEPAD_CAPACITY:
            this.clear_gamepad(int<-gamepad)
            gamepad += 1

## Current/previous frame snapshots with digital edge queries.
public struct InputState:
    current: InputSnapshot
    previous: InputSnapshot


extending InputState:
    public static function create() -> InputState:
        return InputState(
            current = InputSnapshot.create(),
            previous = InputSnapshot.create(),
        )

    public editable function begin_frame() -> void:
        this.previous = this.current
        this.current.mouse_delta_x = 0.0
        this.current.mouse_delta_y = 0.0

    public editable function clear() -> void:
        this.current = InputSnapshot.create()
        this.previous = InputSnapshot.create()

    public editable function set_key(code: int, down: bool) -> void:
        this.current.set_key(code, down)

    public editable function set_mouse_button(button: int, down: bool) -> void:
        this.current.set_mouse_button(button, down)

    public editable function set_gamepad_button(device: int, button: int, down: bool) -> void:
        this.current.set_gamepad_button(device, button, down)

    public editable function set_gamepad_axis(device: int, axis: int, value: float) -> void:
        this.current.set_gamepad_axis(device, axis, value)

    public editable function clear_gamepad(device: int) -> void:
        this.current.clear_gamepad(device)

    public editable function clear_held() -> void:
        this.current.clear_held()

    public editable function set_mouse_position(x: float, y: float) -> void:
        this.current.set_mouse_position(x, y)

    public editable function set_mouse_delta(dx: float, dy: float) -> void:
        this.current.set_mouse_delta(dx, dy)

    public editable function add_mouse_delta(dx: float, dy: float) -> void:
        this.current.add_mouse_delta(dx, dy)

    public function key_down(code: int) -> bool:
        return this.current.key_down(code)

    public function key_pressed(code: int) -> bool:
        return this.current.key_down(code) and not this.previous.key_down(code)

    public function key_released(code: int) -> bool:
        return not this.current.key_down(code) and this.previous.key_down(code)

    public function mouse_button_down(button: int) -> bool:
        return this.current.mouse_button_down(button)

    public function mouse_button_pressed(button: int) -> bool:
        return this.current.mouse_button_down(button) and not this.previous.mouse_button_down(button)

    public function mouse_button_released(button: int) -> bool:
        return not this.current.mouse_button_down(button) and this.previous.mouse_button_down(button)

    public function gamepad_button_down(device: int, button: int) -> bool:
        return this.current.gamepad_button_down(device, button)

    public function gamepad_button_pressed(device: int, button: int) -> bool:
        return (
            this.current.gamepad_button_down(device, button)
            and not this.previous.gamepad_button_down(device, button)
        )

    public function gamepad_button_released(device: int, button: int) -> bool:
        return (
            not this.current.gamepad_button_down(device, button)
            and this.previous.gamepad_button_down(device, button)
        )

    public function gamepad_axis(device: int, axis: int) -> float:
        return this.current.gamepad_axis(device, axis)

public struct BufferedAction:
    action_id: ptr_uint
    remaining_sec: float

public const MAX_BUFFERED_ACTIONS: ptr_uint = 32

## Short-lived press buffer for action IDs: records presses and counts down a
## per-action window without heap allocation.
public struct ActionBuffer:
    entries: array[BufferedAction, 32]
    count: ptr_uint


extending ActionBuffer:
    public static function create() -> ActionBuffer:
        return zero[ActionBuffer]

    public editable function release() -> void:
        this.count = 0

    public editable function clear() -> void:
        this.count = 0

    public editable function record(action_id: ptr_uint, window_sec: float) -> void:
        if window_sec <= 0.0:
            return
        var index: ptr_uint = 0
        while index < this.count:
            if this.entries[index].action_id == action_id:
                if window_sec > this.entries[index].remaining_sec:
                    this.entries[index].remaining_sec = window_sec
                return
            index += 1
        if this.count >= MAX_BUFFERED_ACTIONS:
            return
        this.entries[this.count] = BufferedAction(action_id = action_id, remaining_sec = window_sec)
        this.count += 1

    public editable function update(dt_sec: float) -> void:
        if dt_sec <= 0.0:
            return
        var index: ptr_uint = 0
        while index < this.count:
            let remaining = this.entries[index].remaining_sec - dt_sec
            if remaining <= 0.0:
                let last = this.count - 1
                if index != last:
                    this.entries[index] = this.entries[last]
                this.entries[last] = zero[BufferedAction]
                this.count = last
                continue
            this.entries[index].remaining_sec = remaining
            index += 1

    public function is_buffered(action_id: ptr_uint) -> bool:
        var index: ptr_uint = 0
        while index < this.count:
            if this.entries[index].action_id == action_id:
                return true
            index += 1
        return false

    public editable function consume(action_id: ptr_uint) -> bool:
        var index: ptr_uint = 0
        while index < this.count:
            if this.entries[index].action_id == action_id:
                let last = this.count - 1
                if index != last:
                    this.entries[index] = this.entries[last]
                this.entries[last] = zero[BufferedAction]
                this.count = last
                return true
            index += 1
        return false


## Radial deadzone normalization for a 2D axis pair. Values inside the deadzone
## snap to zero; outside, magnitude is rescaled from [deadzone, 1] to [0, 1].
public function radial_deadzone(x: float, y: float, deadzone: float) -> vec2:
    var dz = deadzone
    if dz < 0.0:
        dz = 0.0
    if dz >= 1.0:
        return vec2(x = 0.0, y = 0.0)

    let dx = double<-x
    let dy = double<-y
    let magnitude = float<-math.sqrt(dx * dx + dy * dy)
    if magnitude <= dz:
        return vec2(x = 0.0, y = 0.0)

    let scale = (magnitude - dz) / (1.0 - dz)
    return vec2(x = (x / magnitude) * scale, y = (y / magnitude) * scale)


extending InputMap:
    public static function create() -> InputMap:
        return InputMap(actions = vec.Vec[InputAction].create(), deadzone = DEFAULT_DEADZONE)

    public editable function set_deadzone(deadzone: float) -> void:
        var clamped = deadzone
        if clamped < 0.0:
            clamped = 0.0
        if clamped > 1.0:
            clamped = 1.0
        this.deadzone = clamped

    public editable function add_action(name: str) -> ActionId:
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

    public editable function bind_gamepad_axis(action_id: ptr_uint, gamepad_id: int, axis: int) -> void:
        let action_ptr = this.actions.get(action_id) else:
            return
        unsafe:
            read(action_ptr).bindings.push(
                InputBinding(kind = InputKind.gamepad_axis, code = axis, device_id = gamepad_id)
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

    public function action_axis(action_id: ptr_uint, state: ref[InputSnapshot]) -> float:
        let action_ptr = this.actions.get(action_id) else:
            return 0.0
        var total: float = 0.0
        unsafe:
            let action = read(action_ptr)
            for entry in action.bindings:
                let binding = read(entry)
                if binding.kind == InputKind.gamepad_axis:
                    total += state.gamepad_axis(binding.device_id, binding.code)
                else if binding.kind == InputKind.key and state.key_down(binding.code):
                    total += 1.0
                else if binding.kind == InputKind.mouse_button and state.mouse_button_down(binding.code):
                    total += 1.0
                else if (
                    binding.kind == InputKind.gamepad_button
                    and state.gamepad_button_down(binding.device_id, binding.code)
                ):
                    total += 1.0
        if total > 1.0:
            return 1.0
        if total < -1.0:
            return -1.0
        return total

    public function action_vector(
        action_x: ptr_uint,
        action_y: ptr_uint,
        state: ref[InputSnapshot],
    ) -> vec2:
        let x = this.action_axis(action_x, state)
        let y = this.action_axis(action_y, state)
        return radial_deadzone(x, y, this.deadzone)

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
