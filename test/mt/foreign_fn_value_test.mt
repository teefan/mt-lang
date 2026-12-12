## A foreign function referenced as a *value* — passed as a callback or bound to
## a `fn(...)` local — must lower to its mapped C symbol and carry its callable
## type.  Both halves were broken and are pinned here because the failure mode is
## a C-compile error, not a diagnostic: `check` accepted the program and `build`
## rejected the generated code.
##
## Run via `mtc test test/mt/`.
import std.input as inp
import std.raylib as rl


## The callback-argument shape: `check_digital` takes three `fn` pointers, and a
## foreign function passed directly must arrive as `IsKeyDown`, not
## `rl.is_key_down`.
@[test]
function test_foreign_fn_as_callback_argument() -> void:
    var map = inp.InputMap.create()
    defer:
        map.release()
    let action = map.add_action("left")
    map.bind_key(action, rl.KeyboardKey.KEY_A)
    var snapshot = inp.InputSnapshot.create()
    # No key held: the map must answer false, and the call must type-check and
    # link — which is the whole point of this test.
    expect(
        not map.check_digital(action, rl.is_key_down, rl.is_mouse_button_down, rl.is_gamepad_button_down), "no key held"
    )
    expect(not map.check_digital_snapshot(action, ref_of(snapshot)), "snapshot agrees")
    snapshot.set_key(rl.KeyboardKey.KEY_A, true)
    expect(map.check_digital_snapshot(action, ref_of(snapshot)), "snapshot reports the bound key")


## The binding shape: a foreign function assigned to an explicitly typed `fn`
## local.  This is what makes a callback table possible.
@[test]
function test_foreign_fn_bound_to_a_local() -> void:
    let key_query: fn(code: int) -> bool = rl.is_key_down
    let mouse_query: fn(button: int) -> bool = rl.is_mouse_button_down
    # Called through the local: no key is held in a test process, so both are
    # false.  Reaching here at all means the pointer was taken and typed.
    expect(not key_query(rl.KeyboardKey.KEY_A), "no key held")
    expect(not mouse_query(rl.MouseButton.MOUSE_BUTTON_LEFT), "no button held")


## A foreign function used inside a non-foreign callback position — the shape
## `collect` uses for its `InputMap`.
@[test]
function test_foreign_fn_in_an_array() -> void:
    var table = array[fn(code: int) -> bool, 2](rl.is_key_down, rl.is_key_down)
    expect(not table[0](rl.KeyboardKey.KEY_A), "table entry 0 callable")
    expect(not table[1](rl.KeyboardKey.KEY_B), "table entry 1 callable")
