import std.engine.context as context_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.types as types_mod
import std.engine.ui as ui_mod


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
    let font = make_font()

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin()
    expect(not ui.button(ref_of(ctx), font, "OK", 0.0, 0.0, 100.0, 40.0))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin()
    expect(ui.button(ref_of(ctx), font, "OK", 0.0, 0.0, 100.0, 40.0))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin()
    expect(not ui.button(ref_of(ctx), font, "Disabled", 0.0, 0.0, 100.0, 40.0, false))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 20.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin()
    expect(not ui.button(ref_of(ctx), font, "Disabled", 0.0, 0.0, 100.0, 40.0, false))


@[test]
function test_ui_slider_drag_and_release() -> void:
    var config = context_mod.EngineConfig.create()
    var ctx = context_mod.EngineContext.create(config)
    defer: ctx.release()
    var ui = ui_mod.Ui.create()

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(50.0, 12.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin()
    let first = ui.slider(ref_of(ctx), 0.0, 0.0, 100.0, 0.0, 0.0, 10.0)
    expect(near(first, 5.0))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(75.0, 12.0)
    ctx.input.set_mouse_button(1, true)
    ui.begin()
    let dragged = ui.slider(ref_of(ctx), 0.0, 0.0, 100.0, first, 0.0, 10.0)
    expect(near(dragged, 7.5))

    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(75.0, 12.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin()
    let released = ui.slider(ref_of(ctx), 0.0, 0.0, 100.0, dragged, 0.0, 10.0)
    expect(near(released, 7.5))
    ctx.input.begin_frame(0.016)
    ctx.input.set_mouse_position(0.0, 12.0)
    ctx.input.set_mouse_button(1, false)
    ui.begin()
    let inactive = ui.slider(ref_of(ctx), 0.0, 0.0, 100.0, released, 0.0, 10.0)
    expect(near(inactive, 7.5))
    ui.panel(ref_of(ctx), 0.0, 0.0, 100.0, 40.0, types_mod.WHITE)
