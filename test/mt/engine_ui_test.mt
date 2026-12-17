import std.engine.context as context_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.input as input_mod
import std.engine.types as types_mod
import std.engine.ui as ui_mod
import std.string as string_mod


function near(left: float, right: float) -> bool:
    let delta = left - right
    return delta > -0.001 and delta < 0.001


function make_font() -> text_mod.Font:
    return text_mod.Font(
        texture = handle_mod.Handle[resources_mod.Texture].invalid(),
        cell_width = 8u,
        cell_height = 8u,
        atlas_width = 128u,
        atlas_height = 48u,
        kind = text_mod.FontKind.bitmap8x8,
        base_size = 8.0,
        ascent = 8.0,
        descent = 0.0,
        line_gap = 0.0,
        line_height_px = 8.0,
        glyphs = null,
        glyph_count = 0u,
    )


@[test]
function test_ui_button_click_and_disabled_state() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "OK", 0.0, 0.0, 100.0, 40.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.button(ref_of(ctx), "OK", 0.0, 0.0, 100.0, 40.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "Disabled", 0.0, 0.0, 100.0, 40.0, false))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "Disabled", 0.0, 0.0, 100.0, 40.0, false))
    ui.end(ref_of(ctx))


@[test]
function test_ui_stable_ids_survive_conditional_siblings() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 15.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "B", 0.0, 0.0, 100.0, 30.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 15.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "A", 200.0, 0.0, 80.0, 30.0))
    expect(ui.button(ref_of(ctx), "B", 0.0, 0.0, 100.0, 30.0))
    ui.end(ref_of(ctx))


@[test]
function test_ui_keyboard_focus_and_activation() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    ctx.input.begin_frame(0.016)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "A", 0.0, 0.0, 80.0, 30.0))
    expect(not ui.button(ref_of(ctx), "B", 90.0, 0.0, 80.0, 30.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_TAB, true)
    ui.begin(ref_of(ctx))
    expect(not ui.button(ref_of(ctx), "A", 0.0, 0.0, 80.0, 30.0))
    expect(not ui.button(ref_of(ctx), "B", 90.0, 0.0, 80.0, 30.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_TAB, false)
    ctx.input.set_key(input_mod.KEY_RETURN, true)
    ui.begin(ref_of(ctx))
    let clicked_a = ui.button(ref_of(ctx), "A", 0.0, 0.0, 80.0, 30.0)
    let clicked_b = ui.button(ref_of(ctx), "B", 90.0, 0.0, 80.0, 30.0)
    ui.end(ref_of(ctx))
    expect(clicked_a)
    expect(not clicked_b)


@[test]
function test_ui_checkbox_radio_and_toggle() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 14.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.checkbox(ref_of(ctx), "Enable", 0.0, 0.0, 100.0, false))
    ui.end(ref_of(ctx))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 14.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.checkbox(ref_of(ctx), "Enable", 0.0, 0.0, 100.0, false))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 54.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.radio(ref_of(ctx), "Option", 0.0, 40.0, 100.0, false))
    ui.end(ref_of(ctx))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 54.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.radio(ref_of(ctx), "Option", 0.0, 40.0, 100.0, false))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 94.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.toggle(ref_of(ctx), "Mute", 0.0, 80.0, 100.0, false))
    ui.end(ref_of(ctx))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 94.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.toggle(ref_of(ctx), "Mute", 0.0, 80.0, 100.0, false))
    ui.end(ref_of(ctx))


@[test]
function test_ui_slider_mouse_wheel_and_keyboard() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 12.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let first = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, 0.0, 0.0, 10.0)
    expect(near(first, 5.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(75.0, 12.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let dragged = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, first, 0.0, 10.0)
    expect(near(dragged, 7.5))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(75.0, 12.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    let released = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, dragged, 0.0, 10.0)
    expect(near(released, 7.5))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 12.0)
    ctx.input.set_mouse_button(1, false)
    ctx.input.add_wheel(0.0, 1.0)
    ui.begin(ref_of(ctx))
    let adjusted = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, released, 0.0, 10.0)
    expect(near(adjusted, 8.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(500.0, 500.0)
    ui.begin(ref_of(ctx))
    let _ = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, adjusted, 0.0, 10.0)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_TAB, true)
    ui.begin(ref_of(ctx))
    let _ = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, adjusted, 0.0, 10.0)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_TAB, false)
    ctx.input.set_key(input_mod.KEY_RIGHT, true)
    ui.begin(ref_of(ctx))
    let stepped = ui.slider(ref_of(ctx), "volume", 0.0, 0.0, 100.0, adjusted, 0.0, 10.0)
    ui.end(ref_of(ctx))
    expect(near(stepped, 8.5))


@[test]
function test_ui_text_input_edit_and_submit() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())
    var text_value = string_mod.String.from_str("")
    defer: text_value.release()

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(60.0, 25.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let pressed = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(pressed.focused)
    expect(not pressed.changed)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(60.0, 25.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    let focused = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(focused.focused)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.push_text_input("Hello")
    ui.begin(ref_of(ctx))
    let typed = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(typed.changed)
    expect_eq(text_value.as_str(), "Hello")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_LEFT, true)
    ui.begin(ref_of(ctx))
    let moved = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(not moved.changed)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_LEFT, false)
    ctx.input.push_text_input("!")
    ui.begin(ref_of(ctx))
    let inserted = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(inserted.changed)
    expect_eq(text_value.as_str(), "Hell!o")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_BACKSPACE, true)
    ui.begin(ref_of(ctx))
    let erased = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(erased.changed)
    expect_eq(text_value.as_str(), "Hello")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_BACKSPACE, false)
    ctx.input.set_key(input_mod.KEY_RETURN, true)
    ui.begin(ref_of(ctx))
    let submitted = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    ui.end(ref_of(ctx))
    expect(submitted.submitted)
    expect(not submitted.cancelled)
    expect(not submitted.focused)
    expect_eq(text_value.as_str(), "Hello")


@[test]
function test_ui_text_input_unicode_limits_selection_and_cancel() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())
    var text_value = string_mod.String.from_str("")
    defer: text_value.release()

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(60.0, 25.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let _ = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(60.0, 25.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    let _ = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.push_text_input("é")
    ui.begin(ref_of(ctx))
    let typed = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(typed.changed)
    expect_eq(text_value.as_str(), "é")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_BACKSPACE, true)
    ui.begin(ref_of(ctx))
    let erased = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(erased.changed)
    expect_eq(text_value.as_str(), "")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_BACKSPACE, false)
    ctx.input.push_text_input("abcdef")
    ui.begin(ref_of(ctx))
    let limited = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
        true,
        4z,
    )
    expect(limited.changed)
    expect_eq(text_value.as_str(), "abcd")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_LCTRL, true)
    ctx.input.set_key(input_mod.KEY_A, true)
    ui.begin(ref_of(ctx))
    let selected = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(not selected.changed)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_LCTRL, false)
    ctx.input.set_key(input_mod.KEY_A, false)
    ctx.input.set_key(input_mod.KEY_BACKSPACE, true)
    ui.begin(ref_of(ctx))
    let cleared = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(cleared.changed)
    expect_eq(text_value.as_str(), "")
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_BACKSPACE, false)
    ctx.input.push_text_input("ok")
    ui.begin(ref_of(ctx))
    let restored = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    expect(restored.changed)
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_key(input_mod.KEY_ESCAPE, true)
    ui.begin(ref_of(ctx))
    let cancelled = ui.text_input(
        ref_of(ctx),
        "name",
        10.0,
        10.0,
        200.0,
        34.0,
        ref_of(text_value),
    )
    ui.end(ref_of(ctx))
    expect(cancelled.cancelled)
    expect(not cancelled.focused)
    expect_eq(text_value.as_str(), "ok")


@[test]
function test_ui_combo_selection_and_popup_blocking() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())
    var options = array[str, 3]("Alpha", "Beta", "Gamma")

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 0, options.as_span()),
        0,
    )
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 0, options.as_span()),
        0,
    )
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 86.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 0, options.as_span()),
        1,
    )
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 86.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 1, options.as_span()),
        1,
    )
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 1, options.as_span()),
        1,
    )
    expect(not ui.button(ref_of(ctx), "Under", 200.0, 0.0, 80.0, 30.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 1, options.as_span()),
        1,
    )
    expect(not ui.button(ref_of(ctx), "Under", 200.0, 0.0, 80.0, 30.0))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(240.0, 15.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 1, options.as_span()),
        1,
    )
    let under_pressed = ui.button(ref_of(ctx), "Under", 200.0, 0.0, 80.0, 30.0)
    ui.end(ref_of(ctx))
    expect(not under_pressed)

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(240.0, 15.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect_eq(
        ui.combo(ref_of(ctx), "choice", 10.0, 10.0, 120.0, 28.0, 1, options.as_span()),
        1,
    )
    let under_released = ui.button(ref_of(ctx), "Under", 200.0, 0.0, 80.0, 30.0)
    ui.end(ref_of(ctx))
    expect(not under_released)


@[test]
function test_ui_scroll_wheel_clip_and_drag() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())
    var scroll = ui_mod.ScrollState.create()

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 50.0)
    ctx.input.add_wheel(0.0, -1.0)
    ui.begin(ref_of(ctx))
    let content = ui.scroll_begin(
        ref_of(ctx),
        "list",
        0.0,
        0.0,
        100.0,
        80.0,
        ref_of(scroll),
        200.0,
    )
    expect(near(scroll.offset, 48.0))
    expect(near(content.y, -48.0))
    expect(near(content.width, 86.0))
    ui.scroll_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    scroll.offset = 120.0
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 110.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let _ = ui.scroll_begin(
        ref_of(ctx),
        "list",
        0.0,
        0.0,
        100.0,
        80.0,
        ref_of(scroll),
        200.0,
    )
    expect(not ui.list_row(
        ref_of(ctx),
        "hidden",
        "Hidden",
        "",
        0.0,
        100.0,
        100.0,
        24.0,
        false,
    ))
    ui.scroll_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 30.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    ui.end(ref_of(ctx))

    scroll.offset = 0.0
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 30.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let _ = ui.scroll_begin(
        ref_of(ctx),
        "list",
        0.0,
        0.0,
        100.0,
        80.0,
        ref_of(scroll),
        200.0,
    )
    expect(not ui.list_row(
        ref_of(ctx),
        "row",
        "Visible",
        "",
        0.0,
        20.0,
        80.0,
        24.0,
        false,
    ))
    ui.scroll_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 30.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    let _ = ui.scroll_begin(
        ref_of(ctx),
        "list",
        0.0,
        0.0,
        100.0,
        80.0,
        ref_of(scroll),
        200.0,
    )
    expect(ui.list_row(
        ref_of(ctx),
        "row",
        "Visible",
        "",
        0.0,
        20.0,
        80.0,
        24.0,
        false,
    ))
    ui.scroll_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    scroll.offset = 0.0
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(95.0, 10.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let _ = ui.scroll_begin(
        ref_of(ctx),
        "list",
        0.0,
        0.0,
        100.0,
        80.0,
        ref_of(scroll),
        200.0,
    )
    ui.scroll_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(95.0, 54.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let _ = ui.scroll_begin(
        ref_of(ctx),
        "list",
        0.0,
        0.0,
        100.0,
        80.0,
        ref_of(scroll),
        200.0,
    )
    ui.scroll_end(ref_of(ctx))
    ui.end(ref_of(ctx))
    expect(scroll.offset > 100.0)


@[test]
function test_ui_modal_tab_list_header_and_color_picker() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(10.0, 10.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let modal = ui.modal_begin(
        ref_of(ctx),
        "settings",
        "Settings",
        100.0,
        50.0,
        300.0,
        200.0,
        true,
    )
    expect(modal.close_requested)
    expect(modal.content.width > 0.0)
    expect(modal.content.height > 0.0)
    ui.modal_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(150.0, 100.0)
    ctx.input.set_mouse_button(1, false)
    ctx.input.set_key(input_mod.KEY_ESCAPE, true)
    ui.begin(ref_of(ctx))
    let modal_escape = ui.modal_begin(
        ref_of(ctx),
        "settings",
        "Settings",
        100.0,
        50.0,
        300.0,
        200.0,
        true,
    )
    expect(modal_escape.close_requested)
    ui.modal_end(ref_of(ctx))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 15.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.tab(ref_of(ctx), "Trim", 0.0, 0.0, 100.0, 30.0, true))
    ui.end(ref_of(ctx))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 15.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.tab(ref_of(ctx), "Trim", 0.0, 0.0, 100.0, 30.0, true))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 52.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.list_row(
        ref_of(ctx),
        "row",
        "Item",
        "Sub",
        0.0,
        40.0,
        100.0,
        28.0,
        true,
    ))
    ui.end(ref_of(ctx))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 52.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.list_row(
        ref_of(ctx),
        "row",
        "Item",
        "Sub",
        0.0,
        40.0,
        100.0,
        28.0,
        true,
    ))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 94.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    expect(not ui.table_header(
        ref_of(ctx),
        "CPU",
        0.0,
        80.0,
        100.0,
        24.0,
        true,
        false,
    ))
    ui.end(ref_of(ctx))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 94.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin(ref_of(ctx))
    expect(ui.table_header(
        ref_of(ctx),
        "CPU",
        0.0,
        80.0,
        100.0,
        24.0,
        true,
        false,
    ))
    ui.end(ref_of(ctx))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(109.0, 12.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin(ref_of(ctx))
    let picked = ui.color_picker(
        ref_of(ctx),
        "pick",
        0.0,
        0.0,
        200.0,
        96.0,
        types_mod.rgba(10ub, 20ub, 30ub, 200ub),
    )
    ui.end(ref_of(ctx))
    expect(picked.r >= 127ub and picked.r <= 128ub)
    expect_eq(picked.g, 20ub)
    expect_eq(picked.b, 30ub)
    expect_eq(picked.a, 200ub)


@[test]
function test_ui_layout_card_labels_and_widget_draw_smoke() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()
    ui.set_font(make_font())

    var column = ui_mod.UiLayout.column(100.0, 50.0, 300.0, 200.0, 5.0, 10.0)
    let first = column.next(0.0, 30.0)
    expect(near(first.x, 110.0))
    expect(near(first.y, 60.0))
    expect(near(first.width, 280.0))
    expect(near(first.height, 30.0))
    let second = column.next(120.0, 20.0)
    expect(near(second.x, 110.0))
    expect(near(second.y, 95.0))
    expect(near(second.width, 120.0))
    let rest = column.remaining()
    expect(near(rest.y, 120.0))
    expect(near(rest.height, 120.0))

    var row = ui_mod.UiLayout.row(0.0, 0.0, 300.0, 40.0, 4.0, 5.0)
    let left = row.next(80.0, 0.0)
    expect(near(left.x, 5.0))
    expect(near(left.y, 5.0))
    expect(near(left.width, 80.0))
    expect(near(left.height, 30.0))
    let right = row.remaining()
    expect(near(right.x, 89.0))
    expect(near(right.width, 206.0))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(500.0, 500.0)
    ui.begin(ref_of(ctx))
    let content = ui.card(ref_of(ctx), 0.0, 0.0, 240.0, 180.0, "Operations")
    expect(content.width > 0.0 and content.height > 0.0)
    let label_height = ui.label(ref_of(ctx), "A label", 0.0, 200.0, 120.0)
    expect(label_height > 0.0)
    let wrapped = ui.label(
        ref_of(ctx),
        "A longer wrapped label for the card body",
        0.0,
        220.0,
        120.0,
        0.0,
        types_mod.TRANSPARENT,
        text_mod.TextAlign.left,
        true,
    )
    expect(wrapped > 0.0)
    ui.separator(ref_of(ctx), 0.0, 280.0, 200.0)
    let header_y = ui.section_header(ref_of(ctx), "SECTION", 0.0, 300.0, 200.0)
    expect(header_y > 300.0)
    ui.progress_bar(ref_of(ctx), 0.0, 330.0, 200.0, 18.0, 0.5, 1.0, "50%")
    ui.swatch(ref_of(ctx), 0.0, 360.0, 40.0, 24.0, types_mod.RED, true)
    ui.image(
        ref_of(ctx),
        handle_mod.Handle[resources_mod.Texture].invalid(),
        210.0,
        0.0,
        64.0,
        64.0,
    )
    let _ = ui.combo(
        ref_of(ctx),
        "empty-combo",
        0.0,
        390.0,
        120.0,
        28.0,
        0,
        array[str, 1]().as_span(),
        true,
        "Nothing",
    )
    ui.tooltip(ref_of(ctx), "A tooltip", 100.0, 100.0)
    ui.tooltip_over(ref_of(ctx), types_mod.Rect(x = 0.0, y = 0.0, width = 10.0, height = 10.0), "Hover")
    ui.end(ref_of(ctx))
