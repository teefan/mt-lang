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


# A deterministic replay needs the analog half too: a 2D game reads a pointer
# position and stick axes, neither of which is a bool.
@[test]
function test_input_snapshot_carries_analog_state() -> void:
    var state = input.InputSnapshot.create()
    state.set_pointer(12.5, 40.25)
    let p = state.pointer_position()
    expect_eq(p.x, 12.5)
    expect_eq(p.y, 40.25)

    let no_wheel = state.wheel_delta()
    expect_eq(no_wheel.x, 0.0)
    expect_eq(no_wheel.y, 0.0)
    state.set_wheel(-1.5, 2.25)
    let w = state.wheel_delta()
    expect_eq(w.x, -1.5)
    expect_eq(w.y, 2.25)

    expect_eq(state.axis_value(0, 0), 0.0)
    state.set_axis(0, 0, -0.5)
    state.set_axis(3, 7, 1.0)
    expect_eq(state.axis_value(0, 0), -0.5)
    expect_eq(state.axis_value(3, 7), 1.0)

# ── edges: the missing half of the snapshot ──
#
# Before `begin_frame`/`just_pressed`, "pressed this frame" was not representable
# and every caller reached for `rl.is_key_pressed` directly, which made a menu
# unreplayable.


@[test]
function test_just_pressed_fires_once_for_a_held_key() -> void:
    let code = 65
    var snapshot = input.InputSnapshot.create()
    # Frame 1: press.  `begin_frame` rotates the empty previous state, then the
    # backend records the key as held.
    snapshot.begin_frame()
    snapshot.set_key(code, true)
    expect(snapshot.just_pressed(code), "the press frame reports just_pressed")
    # Frame 2: still held.  Previous is now down, so the edge is gone.
    snapshot.begin_frame()
    snapshot.set_key(code, true)
    expect(not snapshot.just_pressed(code), "a held key does not re-fire")
    expect(snapshot.key_down(code), "but it is still down")


@[test]
function test_just_released_fires_once() -> void:
    let code = 66
    var snapshot = input.InputSnapshot.create()
    snapshot.begin_frame()
    snapshot.set_key(code, true)
    let _ = snapshot.just_pressed(code)
    # Release frame.
    snapshot.begin_frame()
    snapshot.set_key(code, false)
    expect(snapshot.just_released(code), "the release frame reports just_released")
    snapshot.begin_frame()
    snapshot.set_key(code, false)
    expect(not snapshot.just_released(code), "a released key does not re-fire")


@[test]
function test_just_pressed_is_absent_without_begin_frame() -> void:
    # Pins the ordering contract the latch callbacks rely on: writing held state
    # without rotating first leaves `previous` empty, so every frame looks like a
    # press.  A caller that forgets `begin_frame` gets a visible symptom rather
    # than a plausible one.
    let code = 67
    var snapshot = input.InputSnapshot.create()
    snapshot.set_key(code, true)
    expect(snapshot.just_pressed(code), "first write looks like a press")
    snapshot.set_key(code, true)
    expect(snapshot.just_pressed(code), "and again, because nothing rotated")


@[test]
function test_mouse_and_gamepad_edges() -> void:
    var snapshot = input.InputSnapshot.create()
    snapshot.begin_frame()
    snapshot.set_mouse_button(0, true)
    expect(snapshot.mouse_just_pressed(0), "mouse press edge")
    snapshot.begin_frame()
    snapshot.set_mouse_button(0, false)
    expect(snapshot.mouse_just_released(0), "mouse release edge")
    snapshot.begin_frame()
    snapshot.set_gamepad_button(0, 3, true)
    expect(snapshot.gamepad_just_pressed(0, 3), "gamepad press edge")


@[test]
function test_input_snapshot_ignores_out_of_range_analog() -> void:
    var state = input.InputSnapshot.create()
    state.set_axis(input.GAMEPAD_CAPACITY, 0, 1.0)
    state.set_axis(0, input.GAMEPAD_AXIS_CAPACITY, 1.0)
    state.set_axis(-1, 0, 1.0)
    expect_eq(state.axis_value(input.GAMEPAD_CAPACITY, 0), 0.0)
    expect_eq(state.axis_value(0, 0), 0.0)
