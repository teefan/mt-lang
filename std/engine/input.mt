## Per-frame input state and semantic action queries built on `std.input`.
##
## Pure module: no SDL3 dependency. Call `begin_frame(dt_sec)` first, feed the
## frame's physical state through the `set_*` methods, then query keys, actions,
## axes, and buffered press windows. `action_pressed_buffered` records a press
## edge into the internal `std.input.ActionBuffer` and reports whether the
## action is still within its buffering window; `consume_action` clears it when
## gameplay uses it.

import std.engine.events as events_mod
import std.input as input
import std.str as str_ops

public type ActionId = input.ActionId

public const KEY_ESCAPE: int = 27
public const KEY_RETURN: int = 13
public const KEY_BACKSPACE: int = 8
public const KEY_TAB: int = 9
public const KEY_SPACE: int = 32
public const KEY_DELETE: int = 127
public const KEY_LEFT: int = 0x40000050
public const KEY_RIGHT: int = 0x4000004F
public const KEY_DOWN: int = 0x40000051
public const KEY_UP: int = 0x40000052
public const KEY_PAGEUP: int = 0x4000004B
public const KEY_PAGEDOWN: int = 0x4000004E
public const KEY_HOME: int = 0x4000004A
public const KEY_END: int = 0x4000004D
public const KEY_LCTRL: int = 0x400000E0
public const KEY_LSHIFT: int = 0x400000E1
public const KEY_LALT: int = 0x400000E2
public const KEY_RCTRL: int = 0x400000E4
public const KEY_RSHIFT: int = 0x400000E5
public const KEY_RALT: int = 0x400000E6
public const KEY_A: int = 97
public const KEY_B: int = 98
public const KEY_C: int = 99
public const KEY_D: int = 100
public const KEY_E: int = 101
public const KEY_F: int = 102
public const KEY_G: int = 103
public const KEY_H: int = 104
public const KEY_I: int = 105
public const KEY_J: int = 106
public const KEY_K: int = 107
public const KEY_L: int = 108
public const KEY_M: int = 109
public const KEY_N: int = 110
public const KEY_O: int = 111
public const KEY_P: int = 112
public const KEY_Q: int = 113
public const KEY_R: int = 114
public const KEY_S: int = 115
public const KEY_T: int = 116
public const KEY_U: int = 117
public const KEY_V: int = 118
public const KEY_W: int = 119
public const KEY_X: int = 120
public const KEY_Y: int = 121
public const KEY_Z: int = 122
public const KEY_0: int = 48
public const KEY_1: int = 49
public const KEY_2: int = 50
public const KEY_3: int = 51
public const KEY_4: int = 52
public const KEY_5: int = 53
public const KEY_6: int = 54
public const KEY_7: int = 55
public const KEY_8: int = 56
public const KEY_9: int = 57
public const KEY_F1: int = 0x4000003A
public const KEY_F2: int = 0x4000003B
public const KEY_F3: int = 0x4000003C
public const KEY_F4: int = 0x4000003D
public const KEY_F5: int = 0x4000003E
public const KEY_F6: int = 0x4000003F
public const KEY_F7: int = 0x40000040
public const KEY_F8: int = 0x40000041
public const KEY_F9: int = 0x40000042
public const KEY_F10: int = 0x40000043
public const KEY_F11: int = 0x40000044
public const KEY_F12: int = 0x40000045
public const MOUSE_BUTTON_LEFT: int = 1
public const MOUSE_BUTTON_MIDDLE: int = 2
public const MOUSE_BUTTON_RIGHT: int = 3
public const MOUSE_BUTTON_X1: int = 4
public const MOUSE_BUTTON_X2: int = 5
public const GAMEPAD_BUTTON_SOUTH: int = 0
public const GAMEPAD_BUTTON_EAST: int = 1
public const GAMEPAD_BUTTON_WEST: int = 2
public const GAMEPAD_BUTTON_NORTH: int = 3
public const GAMEPAD_BUTTON_BACK: int = 4
public const GAMEPAD_BUTTON_GUIDE: int = 5
public const GAMEPAD_BUTTON_START: int = 6
public const GAMEPAD_BUTTON_LEFT_STICK: int = 7
public const GAMEPAD_BUTTON_RIGHT_STICK: int = 8
public const GAMEPAD_BUTTON_LEFT_SHOULDER: int = 9
public const GAMEPAD_BUTTON_RIGHT_SHOULDER: int = 10
public const GAMEPAD_BUTTON_DPAD_UP: int = 11
public const GAMEPAD_BUTTON_DPAD_DOWN: int = 12
public const GAMEPAD_BUTTON_DPAD_LEFT: int = 13
public const GAMEPAD_BUTTON_DPAD_RIGHT: int = 14
public const GAMEPAD_AXIS_LEFTX: int = 0
public const GAMEPAD_AXIS_LEFTY: int = 1
public const GAMEPAD_AXIS_RIGHTX: int = 2
public const GAMEPAD_AXIS_RIGHTY: int = 3
public const GAMEPAD_AXIS_LEFT_TRIGGER: int = 4
public const GAMEPAD_AXIS_RIGHT_TRIGGER: int = 5

public const TEXT_INPUT_CAPACITY: ptr_uint = 256

public struct FrameInput:
    state: input.InputState
    buffer: input.ActionBuffer
    wheel_x: float
    wheel_y: float
    text_input: str_buffer[256]


extending FrameInput:
    public static function create() -> FrameInput:
        return FrameInput(
            state = input.InputState.create(),
            buffer = input.ActionBuffer.create(),
            wheel_x = 0.0,
            wheel_y = 0.0,
            text_input = zero[str_buffer[256]],
        )

    public editable function release() -> void:
        this.buffer.release()

    public editable function clear() -> void:
        this.state.clear()
        this.buffer.clear()
        this.wheel_x = 0.0
        this.wheel_y = 0.0
        this.text_input.clear()

    public editable function begin_frame(dt_sec: float) -> void:
        this.state.begin_frame()
        this.buffer.update(dt_sec)
        this.wheel_x = 0.0
        this.wheel_y = 0.0
        this.text_input.clear()

    public editable function push_text_input(value: str) -> void:
        if value.len == 0:
            return
        let remaining = TEXT_INPUT_CAPACITY - this.text_input.len()
        if remaining == 0:
            return
        if value.len <= remaining:
            this.text_input.append(value)
            return
        var cut = remaining
        while cut > 0 and value.byte_at(cut) >= 0x80ub and value.byte_at(cut) < 0xC0ub:
            cut -= 1
        if cut > 0:
            this.text_input.append(value.slice(0, cut))

    public editable function add_wheel(dx: float, dy: float) -> void:
        this.wheel_x += dx
        this.wheel_y += dy

    public function wheel_x_delta() -> float:
        return this.wheel_x

    public function wheel_y_delta() -> float:
        return this.wheel_y

    public editable function set_key(code: int, down: bool) -> void:
        this.state.set_key(code, down)

    public editable function set_mouse_button(button: int, down: bool) -> void:
        this.state.set_mouse_button(button, down)

    public editable function set_gamepad_button(device: int, button: int, down: bool) -> void:
        this.state.set_gamepad_button(device, button, down)

    public editable function set_gamepad_axis(device: int, axis: int, value: float) -> void:
        this.state.set_gamepad_axis(device, axis, value)

    public editable function set_mouse_position(x: float, y: float) -> void:
        this.state.set_mouse_position(x, y)

    public editable function set_mouse_delta(dx: float, dy: float) -> void:
        this.state.set_mouse_delta(dx, dy)

    public editable function add_mouse_delta(dx: float, dy: float) -> void:
        this.state.add_mouse_delta(dx, dy)

    public editable function clear_gamepad(device: int) -> void:
        this.state.clear_gamepad(device)

    public editable function clear_held() -> void:
        this.state.clear_held()

    public editable function apply_event(input_event: events_mod.Event) -> void:
        match input_event:
            events_mod.Event.key as payload:
                this.set_key(int<-payload.value.key, payload.value.down)
            events_mod.Event.mouse_motion as payload:
                this.set_mouse_position(payload.value.x, payload.value.y)
                this.add_mouse_delta(payload.value.dx, payload.value.dy)
            events_mod.Event.mouse_button as payload:
                this.set_mouse_button(int<-payload.value.button, payload.value.down)
                this.set_mouse_position(payload.value.x, payload.value.y)
            events_mod.Event.mouse_wheel as payload:
                this.add_wheel(payload.value.dx, payload.value.dy)
            events_mod.Event.text_input as payload:
                this.push_text_input(payload.value.text)
            events_mod.Event.gamepad_button as payload:
                if payload.value.slot >= 0:
                    this.set_gamepad_button(
                        payload.value.slot,
                        int<-payload.value.button,
                        payload.value.down,
                    )
            events_mod.Event.gamepad_axis as payload:
                if payload.value.slot >= 0:
                    this.set_gamepad_axis(
                        payload.value.slot,
                        int<-payload.value.axis,
                        payload.value.value,
                    )
            events_mod.Event.gamepad_device as payload:
                if payload.value.slot >= 0:
                    this.clear_gamepad(payload.value.slot)
            events_mod.Event.window_focus as payload:
                if not payload.value.gained:
                    this.clear_held()
            _:
                pass

    public function key_down(code: int) -> bool:
        return this.state.key_down(code)

    public function key_pressed(code: int) -> bool:
        return this.state.key_pressed(code)

    public function key_released(code: int) -> bool:
        return this.state.key_released(code)

    public function mouse_button_down(button: int) -> bool:
        return this.state.mouse_button_down(button)

    public function mouse_button_pressed(button: int) -> bool:
        return this.state.mouse_button_pressed(button)

    public function mouse_button_released(button: int) -> bool:
        return this.state.mouse_button_released(button)

    public function gamepad_button_down(device: int, button: int) -> bool:
        return this.state.gamepad_button_down(device, button)

    public function gamepad_button_pressed(device: int, button: int) -> bool:
        return this.state.gamepad_button_pressed(device, button)

    public function gamepad_button_released(device: int, button: int) -> bool:
        return this.state.gamepad_button_released(device, button)

    public function gamepad_axis(device: int, axis: int) -> float:
        return this.state.gamepad_axis(device, axis)

    public function mouse_position() -> vec2:
        return vec2(x = this.state.current.mouse_x, y = this.state.current.mouse_y)

    public function mouse_delta() -> vec2:
        return vec2(x = this.state.current.mouse_delta_x, y = this.state.current.mouse_delta_y)

    public function action_down(action_id: ActionId, map: ref[input.InputMap]) -> bool:
        return map.check_digital_snapshot(action_id, ref_of(this.state.current))

    public function action_pressed(action_id: ActionId, map: ref[input.InputMap]) -> bool:
        return (
            map.check_digital_snapshot(action_id, ref_of(this.state.current))
            and not map.check_digital_snapshot(action_id, ref_of(this.state.previous))
        )

    public function action_released(action_id: ActionId, map: ref[input.InputMap]) -> bool:
        return (
            not map.check_digital_snapshot(action_id, ref_of(this.state.current))
            and map.check_digital_snapshot(action_id, ref_of(this.state.previous))
        )

    public function action_axis(action_id: ActionId, map: ref[input.InputMap]) -> float:
        return map.action_axis(action_id, ref_of(this.state.current))

    public function action_vector(
        action_x: ActionId,
        action_y: ActionId,
        map: ref[input.InputMap],
    ) -> vec2:
        return map.action_vector(action_x, action_y, ref_of(this.state.current))

    public editable function action_pressed_buffered(
        action_id: ActionId,
        map: ref[input.InputMap],
        window_sec: float,
    ) -> bool:
        if this.action_pressed(action_id, map):
            this.buffer.record(action_id, window_sec)
        return this.buffer.is_buffered(action_id)

    public editable function consume_action(action_id: ActionId) -> bool:
        return this.buffer.consume(action_id)
