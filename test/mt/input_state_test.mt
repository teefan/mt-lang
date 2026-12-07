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


# A deterministic replay needs the analog half too: a 2D game reads a pointer
# position and stick axes, neither of which is a bool.
@[test]
function test_input_snapshot_carries_analog_state() -> void:
    var state = input.InputSnapshot.create()
    state.set_pointer(12.5, 40.25)
    let p = state.pointer_position()
    expect_eq(p.x, 12.5)
    expect_eq(p.y, 40.25)

    expect_eq(state.axis_value(0, 0), 0.0)
    state.set_axis(0, 0, -0.5)
    state.set_axis(3, 7, 1.0)
    expect_eq(state.axis_value(0, 0), -0.5)
    expect_eq(state.axis_value(3, 7), 1.0)


@[test]
function test_input_snapshot_ignores_out_of_range_analog() -> void:
    var state = input.InputSnapshot.create()
    state.set_axis(input.GAMEPAD_CAPACITY, 0, 1.0)
    state.set_axis(0, input.GAMEPAD_AXIS_CAPACITY, 1.0)
    state.set_axis(-1, 0, 1.0)
    expect_eq(state.axis_value(input.GAMEPAD_CAPACITY, 0), 0.0)
    expect_eq(state.axis_value(0, 0), 0.0)
