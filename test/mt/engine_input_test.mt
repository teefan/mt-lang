import std.engine.events as events_mod
import std.engine.input as frame_input
import std.input as inp

const ACT_JUMP: ptr_uint = 0
const ACT_MOVE_X: ptr_uint = 1
const ACT_MOVE_Y: ptr_uint = 2


function build_map() -> inp.InputMap:
    var map = inp.InputMap.create()
    let jump = map.add_action("jump")
    let move_x = map.add_action("move_x")
    let move_y = map.add_action("move_y")
    map.bind_key(jump, 32)
    map.bind_gamepad_axis(move_x, 0, 0)
    map.bind_gamepad_axis(move_y, 0, 1)
    return map


@[test]
function test_frame_input_edges_and_actions() -> void:
    var map = build_map()
    defer: map.release()
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    expect(not input.key_down(32))
    expect(not input.action_down(ACT_JUMP, ref_of(map)))

    input.set_key(32, true)
    expect(input.key_down(32))
    expect(input.key_pressed(32))
    expect(not input.key_released(32))
    expect(input.action_down(ACT_JUMP, ref_of(map)))
    expect(input.action_pressed(ACT_JUMP, ref_of(map)))
    expect(not input.action_released(ACT_JUMP, ref_of(map)))

    input.begin_frame(0.016)
    expect(input.key_down(32))
    expect(not input.key_pressed(32))
    expect(input.action_down(ACT_JUMP, ref_of(map)))
    expect(not input.action_pressed(ACT_JUMP, ref_of(map)))

    input.set_key(32, false)
    expect(input.key_released(32))
    expect(input.action_released(ACT_JUMP, ref_of(map)))
    input.begin_frame(0.016)
    expect(not input.key_released(32))


@[test]
function test_frame_input_axes_and_mouse() -> void:
    var map = build_map()
    defer: map.release()
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.set_gamepad_axis(0, 0, 0.1)
    input.set_gamepad_axis(0, 1, 0.1)
    expect(input.gamepad_axis(0, 0) > 0.099 and input.gamepad_axis(0, 0) < 0.101)
    let inside = input.action_vector(ACT_MOVE_X, ACT_MOVE_Y, ref_of(map))
    expect(inside.x == 0.0 and inside.y == 0.0)

    input.set_gamepad_axis(0, 0, 1.0)
    input.set_gamepad_axis(0, 1, 0.0)
    let full = input.action_vector(ACT_MOVE_X, ACT_MOVE_Y, ref_of(map))
    expect(full.x > 0.999 and full.x <= 1.0)
    expect(full.y > -0.001 and full.y < 0.001)

    input.set_mouse_position(12.0, 34.0)
    input.set_mouse_delta(-2.0, 5.0)
    let position = input.mouse_position()
    expect(position.x == 12.0 and position.y == 34.0)
    let delta = input.mouse_delta()
    expect(delta.x == -2.0 and delta.y == 5.0)

    input.set_mouse_button(1, true)
    expect(input.mouse_button_pressed(1))
    input.begin_frame(0.016)
    expect(not input.mouse_button_pressed(1))
    input.set_mouse_button(1, false)
    expect(input.mouse_button_released(1))

    input.set_gamepad_button(0, 2, true)
    expect(input.gamepad_button_pressed(0, 2))
    input.begin_frame(0.016)
    expect(not input.gamepad_button_pressed(0, 2))
    input.set_gamepad_button(0, 2, false)
    expect(input.gamepad_button_released(0, 2))


@[test]
function test_frame_input_buffered_action() -> void:
    var map = build_map()
    defer: map.release()
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.set_key(32, true)
    expect(input.action_pressed_buffered(ACT_JUMP, ref_of(map), 0.12))

    input.begin_frame(0.05)
    expect(input.key_down(32))
    expect(not input.action_pressed(ACT_JUMP, ref_of(map)))
    expect(input.action_pressed_buffered(ACT_JUMP, ref_of(map), 0.12))
    expect(input.consume_action(ACT_JUMP))
    expect(not input.consume_action(ACT_JUMP))

    input.begin_frame(0.016)
    expect(not input.action_pressed_buffered(ACT_JUMP, ref_of(map), 0.12))

    input.set_key(32, false)
    input.begin_frame(0.016)
    input.set_key(32, true)
    expect(input.action_pressed_buffered(ACT_JUMP, ref_of(map), 0.12))

    input.begin_frame(0.05)
    expect(input.action_pressed_buffered(ACT_JUMP, ref_of(map), 0.12))
    input.begin_frame(0.08)
    expect(not input.action_pressed_buffered(ACT_JUMP, ref_of(map), 0.12))


@[test]
function test_frame_input_clear() -> void:
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.set_key(32, true)
    input.clear()
    expect(not input.key_down(32))
    expect(not input.key_pressed(32))


@[test]
function test_frame_input_apply_key_and_mouse_events() -> void:
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.apply_event(events_mod.Event.key(value = events_mod.KeyEvent(
        window_id = 1u,
        key = 65u,
        scancode = 4,
        mods = 0u,
        down = true,
        repeat = false,
    )))
    expect(input.key_down(65))
    expect(input.key_pressed(65))

    input.begin_frame(0.016)
    input.apply_event(events_mod.Event.key(value = events_mod.KeyEvent(
        window_id = 1u,
        key = 65u,
        scancode = 4,
        mods = 0u,
        down = false,
        repeat = false,
    )))
    expect(not input.key_down(65))
    expect(input.key_released(65))

    input.apply_event(events_mod.Event.mouse_motion(value = events_mod.MouseMotionEvent(
        window_id = 1u,
        x = 50.0,
        y = 60.0,
        dx = 5.0,
        dy = -2.0,
        buttons = 1u,
    )))
    let position = input.mouse_position()
    expect(position.x == 50.0 and position.y == 60.0)
    let delta = input.mouse_delta()
    expect(delta.x == 5.0 and delta.y == -2.0)

    input.apply_event(events_mod.Event.mouse_button(value = events_mod.MouseButtonEvent(
        window_id = 1u,
        button = 1ub,
        down = true,
        clicks = 1ub,
        x = 70.0,
        y = 80.0,
    )))
    expect(input.mouse_button_down(1))
    expect(input.mouse_button_pressed(1))
    let button_position = input.mouse_position()
    expect(button_position.x == 70.0 and button_position.y == 80.0)


@[test]
function test_frame_input_apply_gamepad_events() -> void:
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.apply_event(events_mod.Event.gamepad_device(value = events_mod.GamepadDeviceEvent(
        device = 3u,
        slot = 0,
        added = true,
    )))
    input.apply_event(events_mod.Event.gamepad_button(value = events_mod.GamepadButtonEvent(
        device = 3u,
        slot = 0,
        button = 2ub,
        down = true,
    )))
    expect(input.gamepad_button_down(0, 2))
    expect(input.gamepad_button_pressed(0, 2))

    input.apply_event(events_mod.Event.gamepad_axis(value = events_mod.GamepadAxisEvent(
        device = 3u,
        slot = 0,
        axis = 1ub,
        value = 0.5,
    )))
    expect(input.gamepad_axis(0, 1) == 0.5)

    input.apply_event(events_mod.Event.gamepad_device(value = events_mod.GamepadDeviceEvent(
        device = 3u,
        slot = 0,
        added = false,
    )))
    expect(not input.gamepad_button_down(0, 2))
    expect(input.gamepad_axis(0, 1) == 0.0)

    input.apply_event(events_mod.Event.gamepad_button(value = events_mod.GamepadButtonEvent(
        device = 9u,
        slot = -1,
        button = 0ub,
        down = true,
    )))
    expect(not input.gamepad_button_down(0, 0))


@[test]
function test_frame_input_mouse_delta_accumulates_and_resets() -> void:
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.apply_event(events_mod.Event.mouse_motion(value = events_mod.MouseMotionEvent(
        window_id = 1u,
        x = 10.0,
        y = 20.0,
        dx = 2.0,
        dy = -1.0,
        buttons = 0u,
    )))
    input.apply_event(events_mod.Event.mouse_motion(value = events_mod.MouseMotionEvent(
        window_id = 1u,
        x = 14.0,
        y = 17.0,
        dx = 4.0,
        dy = -3.0,
        buttons = 0u,
    )))
    let accumulated = input.mouse_delta()
    expect(accumulated.x == 6.0 and accumulated.y == -4.0)
    let position = input.mouse_position()
    expect(position.x == 14.0 and position.y == 17.0)

    input.begin_frame(0.016)
    let reset = input.mouse_delta()
    expect(reset.x == 0.0 and reset.y == 0.0)
    input.begin_frame(0.016)
    let still_zero = input.mouse_delta()
    expect(still_zero.x == 0.0 and still_zero.y == 0.0)


@[test]
function test_focus_loss_clears_held_input() -> void:
    var input = frame_input.FrameInput.create()
    defer: input.release()

    input.begin_frame(0.016)
    input.set_key(32, true)
    input.set_mouse_button(1, true)
    input.set_gamepad_button(0, 2, true)
    input.set_gamepad_axis(0, 0, 0.8)
    input.begin_frame(0.016)
    input.apply_event(events_mod.Event.window_focus(value = events_mod.WindowFocusEvent(
        window_id = 1u,
        gained = false,
    )))
    expect(not input.key_down(32))
    expect(input.key_released(32))
    expect(not input.mouse_button_down(1))
    expect(input.mouse_button_released(1))
    expect(not input.gamepad_button_down(0, 2))
    expect(input.gamepad_axis(0, 0) == 0.0)
    input.begin_frame(0.016)
    expect(not input.key_released(32))


@[test]
function test_named_input_constants_and_action_ids() -> void:
    expect_eq(frame_input.KEY_ESCAPE, 27)
    expect_eq(frame_input.KEY_SPACE, 32)
    expect_eq(frame_input.KEY_LEFT, 0x40000050)
    expect_eq(frame_input.MOUSE_BUTTON_LEFT, 1)
    expect_eq(frame_input.GAMEPAD_BUTTON_SOUTH, 0)
    expect_eq(frame_input.GAMEPAD_AXIS_LEFTX, 0)
    var map = inp.InputMap.create()
    defer: map.release()
    let jump = map.add_action("jump")
    expect_eq(jump, 0)
    map.bind_key(jump, frame_input.KEY_SPACE)
    map.bind_mouse(jump, frame_input.MOUSE_BUTTON_LEFT)
    map.bind_gamepad(jump, 0, frame_input.GAMEPAD_BUTTON_SOUTH)
    var input = frame_input.FrameInput.create()
    defer: input.release()
    input.begin_frame(0.016)
    input.set_key(frame_input.KEY_SPACE, true)
    expect(input.action_down(jump, ref_of(map)))
    expect(input.action_pressed(jump, ref_of(map)))
    expect(not input.action_released(jump, ref_of(map)))
    input.begin_frame(0.016)
    expect(input.action_down(jump, ref_of(map)))
    expect(not input.action_pressed(jump, ref_of(map)))


@[test]
function test_special_keys_text_input_and_wheel_accumulate() -> void:
    var input = frame_input.FrameInput.create()
    defer: input.release()
    input.begin_frame(0.016)
    input.set_key(frame_input.KEY_RIGHT, true)
    expect(input.key_down(frame_input.KEY_RIGHT))
    expect(input.key_pressed(frame_input.KEY_RIGHT))
    input.begin_frame(0.016)
    expect(input.key_down(frame_input.KEY_RIGHT))
    expect(not input.key_pressed(frame_input.KEY_RIGHT))
    input.set_key(frame_input.KEY_RIGHT, false)
    expect(input.key_released(frame_input.KEY_RIGHT))
    input.set_key(frame_input.KEY_LCTRL, true)
    expect(input.key_down(frame_input.KEY_LCTRL))
    expect(input.key_pressed(frame_input.KEY_LCTRL))
    input.push_text_input("héllo")
    expect_eq(input.text_input.as_str(), "héllo")
    input.apply_event(events_mod.Event.text_input(value = events_mod.TextInputEvent(
        window_id = 1u,
        text = "tea",
    )))
    expect_eq(input.text_input.as_str(), "héllotea")
    input.apply_event(events_mod.Event.mouse_wheel(value = events_mod.MouseWheelEvent(
        window_id = 1u,
        dx = 0.0,
        dy = -1.5,
        mouse_x = 10.0,
        mouse_y = 20.0,
        direction = 0,
    )))
    expect(input.wheel_y_delta() == -1.5)
    input.begin_frame(0.016)
    expect_eq(input.text_input.as_str(), "")
    expect(input.wheel_y_delta() == 0.0)
    input.apply_event(events_mod.Event.window_focus(value = events_mod.WindowFocusEvent(
        window_id = 1u,
        gained = false,
    )))
    expect(not input.key_down(frame_input.KEY_LCTRL))
    expect(input.key_released(frame_input.KEY_LCTRL))
    expect(not input.key_down(frame_input.KEY_RIGHT))
