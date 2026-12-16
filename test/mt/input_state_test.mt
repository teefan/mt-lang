import std.input as input


@[test]
function test_input_snapshot_actions() -> void:
    var map = input.InputMap.create()
    defer: map.release()
    let jump = map.add_action("jump")
    map.bind_key(jump, 32)
    map.bind_mouse(jump, 0)
    map.bind_gamepad(jump, 1, 2)

    var state = input.InputSnapshot.create()
    expect(not map.check_digital_snapshot(jump, ref_of(state)))
    state.set_key(32, true)
    expect(map.check_digital_snapshot(jump, ref_of(state)))

    state.set_key(32, false)
    state.set_mouse_button(0, true)
    expect(map.check_digital_snapshot(jump, ref_of(state)))

    state.set_mouse_button(0, false)
    state.set_gamepad_button(1, 2, true)
    expect(map.check_digital_snapshot(jump, ref_of(state)))
    expect(not state.gamepad_button_down(0, 2))


@[test]
function test_any_down_key_list() -> void:
    var state = input.InputSnapshot.create()
    state.set_key(32, true)
    expect(state.any_down((32, 999)))
    expect(not state.any_down((1, 2, 999)))
    state.set_key(32, false)
    expect(not state.any_down((32, 999)))


@[test]
function test_input_state_digital_edges() -> void:
    var state = input.InputState.create()
    state.set_key(32, true)
    expect(state.key_down(32))
    expect(state.key_pressed(32))
    expect(not state.key_released(32))

    state.begin_frame()
    expect(state.key_down(32))
    expect(not state.key_pressed(32))
    expect(not state.key_released(32))

    state.set_key(32, false)
    expect(not state.key_down(32))
    expect(not state.key_pressed(32))
    expect(state.key_released(32))

    state.begin_frame()
    expect(not state.key_released(32))

    state.set_mouse_button(1, true)
    expect(state.mouse_button_pressed(1))
    state.begin_frame()
    expect(state.mouse_button_down(1))
    expect(not state.mouse_button_pressed(1))
    state.set_mouse_button(1, false)
    expect(state.mouse_button_released(1))

    state.set_gamepad_button(0, 2, true)
    expect(state.gamepad_button_pressed(0, 2))
    state.begin_frame()
    expect(state.gamepad_button_down(0, 2))
    expect(not state.gamepad_button_pressed(0, 2))
    state.set_gamepad_button(0, 2, false)
    expect(state.gamepad_button_released(0, 2))


@[test]
function test_input_snapshot_axes_and_mouse() -> void:
    var snapshot = input.InputSnapshot.create()
    snapshot.set_gamepad_axis(0, 1, 0.75)
    expect(snapshot.gamepad_axis(0, 1) == 0.75)
    snapshot.set_gamepad_axis(0, 1, 2.5)
    expect(snapshot.gamepad_axis(0, 1) == 1.0)
    snapshot.set_gamepad_axis(0, 1, -3.0)
    expect(snapshot.gamepad_axis(0, 1) == -1.0)
    expect(snapshot.gamepad_axis(99, 1) == 0.0)
    expect(snapshot.gamepad_axis(0, 99) == 0.0)

    snapshot.set_mouse_position(120.0, 45.0)
    expect(snapshot.mouse_x == 120.0 and snapshot.mouse_y == 45.0)
    snapshot.set_mouse_delta(-3.0, 4.0)
    expect(snapshot.mouse_delta_x == -3.0 and snapshot.mouse_delta_y == 4.0)

    var state = input.InputState.create()
    state.set_gamepad_axis(0, 0, 0.5)
    expect(state.gamepad_axis(0, 0) == 0.5)
    state.set_mouse_position(1.0, 2.0)
    state.set_mouse_delta(3.0, 4.0)
    expect(state.current.mouse_x == 1.0 and state.current.mouse_y == 2.0)
    expect(state.current.mouse_delta_x == 3.0 and state.current.mouse_delta_y == 4.0)


@[test]
function test_action_buffer_records_expires_and_consumes() -> void:
    var buffer = input.ActionBuffer.create()
    defer: buffer.release()

    expect(not buffer.is_buffered(7))
    buffer.record(7, 0.12)
    expect(buffer.is_buffered(7))
    buffer.record(7, 0.05)
    buffer.update(0.06)
    expect(buffer.is_buffered(7))
    buffer.update(0.07)
    expect(not buffer.is_buffered(7))

    buffer.record(3, 0.1)
    buffer.record(4, 0.1)
    expect(buffer.consume(3))
    expect(not buffer.is_buffered(3))
    expect(not buffer.consume(3))
    expect(buffer.is_buffered(4))

    buffer.record(5, 0.0)
    expect(not buffer.is_buffered(5))

    buffer.update(-1.0)
    expect(buffer.is_buffered(4))
    buffer.clear()
    expect(not buffer.is_buffered(4))


@[test]
function test_action_buffer_is_fixed_capacity() -> void:
    var buffer = input.ActionBuffer.create()
    defer: buffer.release()

    var action: ptr_uint = 0
    while action < input.MAX_BUFFERED_ACTIONS:
        buffer.record(action, 0.5)
        action += 1
    expect_eq(buffer.count, input.MAX_BUFFERED_ACTIONS)
    expect(buffer.is_buffered(0))
    expect(buffer.is_buffered(input.MAX_BUFFERED_ACTIONS - 1))
    buffer.record(999, 0.5)
    expect_eq(buffer.count, input.MAX_BUFFERED_ACTIONS)
    expect(not buffer.is_buffered(999))
    expect(buffer.consume(0))
    expect_eq(buffer.count, input.MAX_BUFFERED_ACTIONS - 1)
    buffer.record(999, 0.5)
    expect(buffer.is_buffered(999))
