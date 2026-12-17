## Immediate-mode UI helpers for screen-space panels, labels, buttons, and
## sliders drawn through the 2D batch. Widgets use sequential per-frame ids;
## call `Ui.begin()` once per frame before issuing widgets.

import std.engine.context as context_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.text as text_mod
import std.engine.input as input_mod
import std.engine.types as types_mod

public const UI_LAYER: uint = 180u
public const UI_TEXT_LAYER: uint = 200u
public const UI_FONT_SIZE: float = 18.0
public const UI_SLIDER_HEIGHT: float = 24.0
public const UI_TRACK_HEIGHT: float = 12.0

public struct Ui:
    hot_id: ulong
    active_id: ulong
    next_id: ulong


function point_in_rect(point: vec2, x: float, y: float, width: float, height: float) -> bool:
    return (
        point.x >= x
        and point.x <= x + width
        and point.y >= y
        and point.y <= y + height
    )


function clamp_unit(value: float) -> float:
    if value < 0.0:
        return 0.0
    if value > 1.0:
        return 1.0
    return value


extending Ui:
    public static function create() -> Ui:
        return Ui(hot_id = 0ul, active_id = 0ul, next_id = 1ul)

    public editable function begin() -> void:
        this.hot_id = 0ul
        this.next_id = 1ul

    editable function take_id() -> ulong:
        let id = this.next_id
        this.next_id += 1ul
        return id

    public editable function panel(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        color: types_mod.Color,
        radius: float = 8.0,
    ) -> void:
        var desc = batch2d_mod.RoundedRectDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = vec2(x = width, y = height)
        desc.radius = radius
        desc.color = color
        desc.layer = UI_LAYER
        ctx.draw_rounded_rect(desc)

    public editable function label(
        ctx: ref[context_mod.EngineContext],
        font: text_mod.Font,
        message: str,
        x: float,
        y: float,
        width: float,
        size: float,
        color: types_mod.Color,
        align: text_mod.TextAlign = text_mod.TextAlign.left,
    ) -> void:
        var desc = batch2d_mod.TextDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = size
        desc.color = color
        desc.layer = UI_TEXT_LAYER
        desc.align = align
        desc.wrap_width = width
        ctx.draw_text_font(font, message, desc)

    public editable function button(
        ctx: ref[context_mod.EngineContext],
        font: text_mod.Font,
        message: str,
        x: float,
        y: float,
        width: float,
        height: float,
        enabled: bool = true,
    ) -> bool:
        let id = this.take_id()
        let mouse = ctx.mouse_position_render()
        let over = enabled and point_in_rect(mouse, x, y, width, height)
        if over:
            this.hot_id = id
        if over and ctx.input.mouse_button_pressed(input_mod.MOUSE_BUTTON_LEFT):
            this.active_id = id
        var clicked = false
        if this.active_id == id and ctx.input.mouse_button_released(input_mod.MOUSE_BUTTON_LEFT):
            if over:
                clicked = true
            this.active_id = 0ul
        var color = types_mod.rgba(52ub, 62ub, 82ub, 255ub)
        if not enabled:
            color = types_mod.rgba(32ub, 34ub, 40ub, 255ub)
        else if this.active_id == id:
            color = types_mod.rgba(96ub, 130ub, 196ub, 255ub)
        else if over:
            color = types_mod.rgba(72ub, 90ub, 124ub, 255ub)
        this.panel(ctx, x, y, width, height, color, 8.0)
        let text_color = if enabled: types_mod.WHITE else: types_mod.rgba(110ub, 115ub, 125ub, 255ub)
        let metrics = font.measure(message, UI_FONT_SIZE)
        let text_y = y + (height - metrics.height) * 0.5
        this.label(
            ctx,
            font,
            message,
            x,
            text_y,
            width,
            UI_FONT_SIZE,
            text_color,
            text_mod.TextAlign.center,
        )
        return clicked

    public editable function slider(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        value: float,
        minimum: float,
        maximum: float,
        enabled: bool = true,
    ) -> float:
        let id = this.take_id()
        let mouse = ctx.mouse_position_render()
        let over = enabled and point_in_rect(mouse, x, y, width, UI_SLIDER_HEIGHT)
        if over:
            this.hot_id = id
        if over and ctx.input.mouse_button_pressed(input_mod.MOUSE_BUTTON_LEFT):
            this.active_id = id
        let span = maximum - minimum
        var result = value
        if result < minimum:
            result = minimum
        if result > maximum:
            result = maximum
        if this.active_id == id and enabled:
            let norm = clamp_unit((mouse.x - x) / width)
            if span > 0.0:
                result = minimum + span * norm
            if ctx.input.mouse_button_released(input_mod.MOUSE_BUTTON_LEFT):
                this.active_id = 0ul
        let track_y = y + (UI_SLIDER_HEIGHT - UI_TRACK_HEIGHT) * 0.5
        var track = batch2d_mod.RoundedRectDesc.create()
        track.position = vec2(x = x, y = track_y)
        track.size = vec2(x = width, y = UI_TRACK_HEIGHT)
        track.radius = UI_TRACK_HEIGHT * 0.5
        track.color = if enabled: types_mod.rgba(38ub, 44ub, 58ub, 255ub) else: types_mod.rgba(28ub, 30ub, 35ub, 255ub)
        track.layer = UI_LAYER
        ctx.draw_rounded_rect(track)
        var normalized = if span > 0.0: clamp_unit((result - minimum) / span) else: 0.0
        if normalized > 0.0:
            var fill = batch2d_mod.RoundedRectDesc.create()
            fill.position = vec2(x = x, y = track_y)
            fill.size = vec2(x = width * normalized, y = UI_TRACK_HEIGHT)
            fill.radius = UI_TRACK_HEIGHT * 0.5
            fill.color = if enabled: types_mod.rgba(
                96ub, 150ub, 220ub, 255ub
            ) else: types_mod.rgba(70ub, 78ub, 92ub, 255ub)
            fill.layer = UI_LAYER
            ctx.draw_rounded_rect(fill)
        var handle = batch2d_mod.CircleDesc.create()
        handle.center = vec2(x = x + width * normalized, y = y + UI_SLIDER_HEIGHT * 0.5)
        handle.radius = 8.0
        handle.color = if enabled: types_mod.rgba(
            235ub, 240ub, 250ub, 255ub
        ) else: types_mod.rgba(130ub, 135ub, 145ub, 255ub)
        handle.layer = UI_LAYER + 1u
        ctx.draw_circle(handle)
        return result
