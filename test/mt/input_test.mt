## Input mapping tests.
## Run via `mtc test test/mt/`.

import std.input as inp

const ACTION_JUMP: ptr_uint = 0
const ACTION_FIRE: ptr_uint = 1


function build_map() -> inp.InputMap:
    var map = inp.InputMap.create()
    let j = map.add_action("jump")
    let f = map.add_action("fire")
    map.bind_key(j, 32)
    map.bind_mouse(j, 0)
    map.bind_gamepad(j, 0, 0)
    map.bind_key(f, 17)
    return map


function always_true(_code: int) -> bool:
    return true


function always_false(_code: int) -> bool:
    return false


function gamepad_true(_device: int, _button: int) -> bool:
    return true


function gamepad_false(_device: int, _button: int) -> bool:
    return false


@[test]
function test_input_action_ids() -> void:
    var map = inp.InputMap.create()
    defer: map.release()

    let jump_id = map.add_action("jump")
    let fire_id = map.add_action("fire")
    expect(jump_id == 0, "first action is 0")
    expect(fire_id == 1, "second action is 1")
    expect(map.action_count() == 2, "two actions registered")


@[test]
function test_input_action_names() -> void:
    var map = inp.InputMap.create()
    defer: map.release()

    let _j = map.add_action("jump")
    expect(map.action_name(0) == "jump", "action name lookup")


@[test]
function test_input_binding_count() -> void:
    var map = build_map()
    defer: map.release()

    expect(map.binding_count(ACTION_JUMP) == 3, "jump has 3 bindings")
    expect(map.binding_count(ACTION_FIRE) == 1, "fire has 1 binding")


@[test]
function test_input_binding_at() -> void:
    var map = build_map()
    defer: map.release()

    let b = map.binding_at(ACTION_JUMP, 0)
    match b:
        Option.none:
            expect(false, "expected binding")
        Option.some as payload:
            expect(payload.value.kind == inp.InputKind.key, "first binding is key")
            expect(payload.value.code == 32, "key code is 32")


@[test]
function test_input_check_digital_key() -> void:
    var map = build_map()
    defer: map.release()

    let pressed = map.check_digital(ACTION_JUMP, always_true, always_false, gamepad_false)
    expect(pressed)


@[test]
function test_input_check_digital_false() -> void:
    var map = build_map()
    defer: map.release()

    let pressed = map.check_digital(ACTION_JUMP, always_false, always_false, gamepad_false)
    expect(not pressed)


@[test]
function test_input_check_digital_mouse() -> void:
    var map = build_map()
    defer: map.release()

    let pressed = map.check_digital(ACTION_JUMP, always_false, always_true, gamepad_false)
    expect(pressed)


@[test]
function test_input_check_digital_gamepad() -> void:
    var map = build_map()
    defer: map.release()

    let pressed = map.check_digital(ACTION_JUMP, always_false, always_false, gamepad_true)
    expect(pressed)


@[test]
function test_input_check_digital_bad_id() -> void:
    var map = build_map()
    defer: map.release()

    let pressed = map.check_digital(999, always_true, always_true, gamepad_true)
    expect(not pressed)


@[test]
function test_input_binding_at_out_of_range() -> void:
    var map = build_map()
    defer: map.release()

    let b = map.binding_at(ACTION_JUMP, 99)
    match b:
        Option.none:
            # expected
            pass
        Option.some:
            expect(false, "expected none for out-of-range")


@[test]
function test_input_gamepad_axis_binding() -> void:
    var map = inp.InputMap.create()
    defer: map.release()
    let move_x = map.add_action("move_x")
    map.bind_gamepad_axis(move_x, 0, 0)
    map.bind_key(move_x, 68)

    expect_eq(map.binding_count(move_x), 2)
    let binding = map.binding_at(move_x, 0).unwrap()
    expect(binding.kind == inp.InputKind.gamepad_axis)
    expect_eq(binding.device_id, 0)
    expect_eq(binding.code, 0)

    var state = inp.InputSnapshot.create()
    state.set_gamepad_axis(0, 0, 0.75)
    expect(map.action_axis(move_x, ref_of(state)) == 0.75)

    state.set_key(68, true)
    expect(map.action_axis(move_x, ref_of(state)) == 1.0)

    state.set_gamepad_axis(0, 0, -1.0)
    expect(map.action_axis(move_x, ref_of(state)) == 0.0)

    state.set_key(68, false)
    expect(map.action_axis(move_x, ref_of(state)) == -1.0)
    expect(not map.check_digital_snapshot(move_x, ref_of(state)))


@[test]
function test_input_action_vector_and_radial_deadzone() -> void:
    var map = inp.InputMap.create()
    defer: map.release()
    let move_x = map.add_action("move_x")
    let move_y = map.add_action("move_y")
    map.bind_gamepad_axis(move_x, 0, 0)
    map.bind_gamepad_axis(move_y, 0, 1)
    expect(map.deadzone == inp.DEFAULT_DEADZONE)
    map.set_deadzone(0.25)
    expect(map.deadzone == 0.25)

    var state = inp.InputSnapshot.create()
    state.set_gamepad_axis(0, 0, 0.1)
    state.set_gamepad_axis(0, 1, 0.1)
    let inside = map.action_vector(move_x, move_y, ref_of(state))
    expect(inside.x == 0.0 and inside.y == 0.0)

    state.set_gamepad_axis(0, 0, 1.0)
    state.set_gamepad_axis(0, 1, 0.0)
    let full = map.action_vector(move_x, move_y, ref_of(state))
    expect(full.x > 0.999 and full.x <= 1.0)
    expect(full.y == 0.0)

    state.set_gamepad_axis(0, 0, 0.625)
    state.set_gamepad_axis(0, 1, 0.625)
    let diagonal = map.action_vector(move_x, move_y, ref_of(state))
    expect(diagonal.x > 0.59 and diagonal.x < 0.61)
    expect(diagonal.x == diagonal.y)

    let zero = inp.radial_deadzone(0.0, 0.0, 0.2)
    expect(zero.x == 0.0 and zero.y == 0.0)
    let dead = inp.radial_deadzone(0.3, 0.4, 0.5)
    expect(dead.x == 0.0 and dead.y == 0.0)
    let scaled = inp.radial_deadzone(0.75, 0.0, 0.5)
    expect(scaled.x > 0.499 and scaled.x < 0.501)
    expect(scaled.y == 0.0)
    let no_deadzone = inp.radial_deadzone(1.0, 0.0, 0.0)
    expect(no_deadzone.x == 1.0)
    let full_deadzone = inp.radial_deadzone(1.0, 0.0, 1.0)
    expect(full_deadzone.x == 0.0 and full_deadzone.y == 0.0)

    map.set_deadzone(-1.0)
    expect(map.deadzone == 0.0)
    map.set_deadzone(2.0)
    expect(map.deadzone == 1.0)
