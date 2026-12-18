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
