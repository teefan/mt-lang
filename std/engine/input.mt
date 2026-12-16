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

public struct FrameInput:
    state: input.InputState
    buffer: input.ActionBuffer


extending FrameInput:
    public static function create() -> FrameInput:
        return FrameInput(
            state = input.InputState.create(),
            buffer = input.ActionBuffer.create(),
        )

    public editable function release() -> void:
        this.buffer.release()

    public editable function clear() -> void:
        this.state.clear()
        this.buffer.clear()

    public editable function begin_frame(dt_sec: float) -> void:
        this.state.begin_frame()
        this.buffer.update(dt_sec)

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

    public function action_down(action_id: ptr_uint, map: ref[input.InputMap]) -> bool:
        return map.check_digital_snapshot(action_id, ref_of(this.state.current))

    public function action_pressed(action_id: ptr_uint, map: ref[input.InputMap]) -> bool:
        return (
            map.check_digital_snapshot(action_id, ref_of(this.state.current))
            and not map.check_digital_snapshot(action_id, ref_of(this.state.previous))
        )

    public function action_released(action_id: ptr_uint, map: ref[input.InputMap]) -> bool:
        return (
            not map.check_digital_snapshot(action_id, ref_of(this.state.current))
            and map.check_digital_snapshot(action_id, ref_of(this.state.previous))
        )

    public function action_axis(action_id: ptr_uint, map: ref[input.InputMap]) -> float:
        return map.action_axis(action_id, ref_of(this.state.current))

    public function action_vector(
        action_x: ptr_uint,
        action_y: ptr_uint,
        map: ref[input.InputMap],
    ) -> vec2:
        return map.action_vector(action_x, action_y, ref_of(this.state.current))

    public editable function action_pressed_buffered(
        action_id: ptr_uint,
        map: ref[input.InputMap],
        window_sec: float,
    ) -> bool:
        if this.action_pressed(action_id, map):
            this.buffer.record(action_id, window_sec)
        return this.buffer.is_buffered(action_id)

    public editable function consume_action(action_id: ptr_uint) -> bool:
        return this.buffer.consume(action_id)
