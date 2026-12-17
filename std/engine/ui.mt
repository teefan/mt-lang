## Immediate-mode UI toolkit for the MilkTea engine.
##
## `Ui` owns interaction state (stable ids, hover/active/focus, text editing,
## popup and clip stacks, theme) while callers own their models and scroll/text
## values. Call `ui.begin(ctx)` once per frame, issue widgets in a stable
## order, and optionally call `ui.end(ctx)`. Widgets render through the 2D
## batch in screen-space layers above world rendering.

import std.color as color_mod
import std.encoding as encoding
import std.engine.context as context_mod
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.engine.input as input_mod
import std.engine.types as types_mod
import std.mem.arena as arena_mod
import std.parse as parse_mod
import std.sdl3 as sdl
import std.string as string_mod
import std.str as str_ops

public const UI_LAYER: uint = 180u
public const UI_IMAGE_LAYER: uint = 184u
public const UI_TEXT_LAYER: uint = 188u
public const UI_DETAIL_LAYER: uint = 192u
public const UI_MODAL_LAYER: uint = 196u
public const UI_POPUP_LAYER: uint = 200u
public const UI_POPUP_IMAGE_LAYER: uint = 204u
public const UI_POPUP_TEXT_LAYER: uint = 208u
public const UI_POPUP_DETAIL_LAYER: uint = 212u
public const UI_TOOLTIP_LAYER: uint = 220u
public const UI_TOOLTIP_IMAGE_LAYER: uint = 224u
public const UI_TOOLTIP_TEXT_LAYER: uint = 228u

public const UI_FONT_SIZE: float = 16.0
public const UI_SMALL_SIZE: float = 13.0
public const UI_TITLE_SIZE: float = 20.0
public const UI_SLIDER_HEIGHT: float = 24.0
public const UI_TRACK_HEIGHT: float = 10.0
public const UI_SCROLL_SPEED: float = 48.0
public const UI_CLIP_CAPACITY: ptr_uint = 32
public const UI_FOCUS_CAPACITY: ptr_uint = 128
public const UI_ID_STACK_CAPACITY: ptr_uint = 32
public const UI_LAYER_STACK_CAPACITY: ptr_uint = 16
public const UI_SCROLL_STACK_CAPACITY: ptr_uint = 8
public const UI_SCROLLBAR_WIDTH: float = 8.0

public enum ButtonKind: ubyte
    normal = 0
    primary = 1
    active = 2
    danger = 3
    ghost = 4

public struct UiTheme:
    font: text_mod.Font
    font_size: float
    small_size: float
    title_size: float
    radius: float
    padding: float
    spacing: float
    control_height: float
    slider_height: float
    track_height: float
    background: types_mod.Color
    panel: types_mod.Color
    panel_alt: types_mod.Color
    panel_hover: types_mod.Color
    panel_active: types_mod.Color
    border: types_mod.Color
    border_bright: types_mod.Color
    text: types_mod.Color
    muted: types_mod.Color
    dim: types_mod.Color
    accent: types_mod.Color
    accent_hover: types_mod.Color
    accent_text: types_mod.Color
    accent2: types_mod.Color
    good: types_mod.Color
    warn: types_mod.Color
    bad: types_mod.Color
    info: types_mod.Color
    overlay: types_mod.Color
    selection: types_mod.Color
    input_bg: types_mod.Color
    track: types_mod.Color
    handle: types_mod.Color
    disabled_bg: types_mod.Color
    disabled_text: types_mod.Color
    tooltip_bg: types_mod.Color
    tooltip_border: types_mod.Color


extending UiTheme:
    public static function dark() -> UiTheme:
        return UiTheme(
            font = zero[text_mod.Font],
            font_size = UI_FONT_SIZE,
            small_size = UI_SMALL_SIZE,
            title_size = UI_TITLE_SIZE,
            radius = 6.0,
            padding = 10.0,
            spacing = 6.0,
            control_height = 28.0,
            slider_height = UI_SLIDER_HEIGHT,
            track_height = UI_TRACK_HEIGHT,
            background = types_mod.rgba(16ub, 19ub, 17ub, 255ub),
            panel = types_mod.rgba(25ub, 30ub, 26ub, 255ub),
            panel_alt = types_mod.rgba(32ub, 38ub, 32ub, 255ub),
            panel_hover = types_mod.rgba(40ub, 47ub, 39ub, 255ub),
            panel_active = types_mod.rgba(52ub, 62ub, 50ub, 255ub),
            border = types_mod.rgba(45ub, 53ub, 45ub, 255ub),
            border_bright = types_mod.rgba(66ub, 78ub, 66ub, 255ub),
            text = types_mod.rgba(236ub, 239ub, 230ub, 255ub),
            muted = types_mod.rgba(167ub, 176ub, 162ub, 255ub),
            dim = types_mod.rgba(111ub, 122ub, 108ub, 255ub),
            accent = types_mod.rgba(232ub, 178ub, 90ub, 255ub),
            accent_hover = types_mod.rgba(244ub, 196ub, 116ub, 255ub),
            accent_text = types_mod.rgba(20ub, 20ub, 18ub, 255ub),
            accent2 = types_mod.rgba(142ub, 192ub, 124ub, 255ub),
            good = types_mod.rgba(142ub, 192ub, 124ub, 255ub),
            warn = types_mod.rgba(232ub, 178ub, 90ub, 255ub),
            bad = types_mod.rgba(217ub, 108ub, 108ub, 255ub),
            info = types_mod.rgba(127ub, 180ub, 201ub, 255ub),
            overlay = types_mod.rgba(8ub, 10ub, 9ub, 220ub),
            selection = types_mod.rgba(232ub, 178ub, 90ub, 70ub),
            input_bg = types_mod.rgba(18ub, 22ub, 19ub, 255ub),
            track = types_mod.rgba(38ub, 44ub, 48ub, 255ub),
            handle = types_mod.rgba(235ub, 240ub, 230ub, 255ub),
            disabled_bg = types_mod.rgba(28ub, 31ub, 28ub, 255ub),
            disabled_text = types_mod.rgba(96ub, 104ub, 96ub, 255ub),
            tooltip_bg = types_mod.rgba(20ub, 24ub, 21ub, 250ub),
            tooltip_border = types_mod.rgba(66ub, 78ub, 66ub, 255ub),
        )

    public static function light() -> UiTheme:
        var theme = UiTheme.dark()
        theme.background = types_mod.rgba(244ub, 242ub, 236ub, 255ub)
        theme.panel = types_mod.rgba(252ub, 250ub, 246ub, 255ub)
        theme.panel_alt = types_mod.rgba(238ub, 235ub, 228ub, 255ub)
        theme.panel_hover = types_mod.rgba(226ub, 222ub, 213ub, 255ub)
        theme.panel_active = types_mod.rgba(212ub, 208ub, 198ub, 255ub)
        theme.border = types_mod.rgba(196ub, 191ub, 180ub, 255ub)
        theme.border_bright = types_mod.rgba(146ub, 142ub, 132ub, 255ub)
        theme.text = types_mod.rgba(34ub, 32ub, 28ub, 255ub)
        theme.muted = types_mod.rgba(94ub, 90ub, 82ub, 255ub)
        theme.dim = types_mod.rgba(138ub, 133ub, 124ub, 255ub)
        theme.accent = types_mod.rgba(190ub, 128ub, 42ub, 255ub)
        theme.accent_hover = types_mod.rgba(210ub, 146ub, 54ub, 255ub)
        theme.accent_text = types_mod.rgba(255ub, 252ub, 246ub, 255ub)
        theme.accent2 = types_mod.rgba(92ub, 142ub, 78ub, 255ub)
        theme.good = types_mod.rgba(72ub, 128ub, 64ub, 255ub)
        theme.warn = types_mod.rgba(180ub, 128ub, 30ub, 255ub)
        theme.bad = types_mod.rgba(178ub, 62ub, 62ub, 255ub)
        theme.info = types_mod.rgba(64ub, 116ub, 148ub, 255ub)
        theme.overlay = types_mod.rgba(28ub, 26ub, 22ub, 160ub)
        theme.selection = types_mod.rgba(190ub, 128ub, 42ub, 70ub)
        theme.input_bg = types_mod.rgba(255ub, 253ub, 249ub, 255ub)
        theme.track = types_mod.rgba(214ub, 209ub, 198ub, 255ub)
        theme.handle = types_mod.rgba(68ub, 64ub, 56ub, 255ub)
        theme.disabled_bg = types_mod.rgba(232ub, 229ub, 222ub, 255ub)
        theme.disabled_text = types_mod.rgba(158ub, 154ub, 146ub, 255ub)
        theme.tooltip_bg = types_mod.rgba(46ub, 43ub, 38ub, 245ub)
        theme.tooltip_border = types_mod.rgba(100ub, 96ub, 88ub, 255ub)
        return theme

    public function with_font(font: text_mod.Font) -> UiTheme:
        var copy = this
        copy.font = font
        return copy

public struct UiLayout:
    x: float
    y: float
    width: float
    height: float
    cursor_x: float
    cursor_y: float
    spacing: float
    padding: float
    vertical: bool


extending UiLayout:
    public static function column(
        x: float,
        y: float,
        width: float,
        height: float,
        spacing: float = 6.0,
        padding: float = 0.0,
    ) -> UiLayout:
        return UiLayout(
            x = x,
            y = y,
            width = width,
            height = height,
            cursor_x = padding,
            cursor_y = padding,
            spacing = spacing,
            padding = padding,
            vertical = true,
        )

    public static function row(
        x: float,
        y: float,
        width: float,
        height: float,
        spacing: float = 6.0,
        padding: float = 0.0,
    ) -> UiLayout:
        return UiLayout(
            x = x,
            y = y,
            width = width,
            height = height,
            cursor_x = padding,
            cursor_y = padding,
            spacing = spacing,
            padding = padding,
            vertical = false,
        )

    public editable function next(item_width: float, item_height: float) -> types_mod.Rect:
        if this.vertical:
            let available = this.width - this.padding * 2.0
            let width = if item_width <= 0.0: available else: item_width
            let rect = types_mod.Rect(
                x = this.x + this.cursor_x,
                y = this.y + this.cursor_y,
                width = width,
                height = item_height,
            )
            this.cursor_y += item_height + this.spacing
            return rect
        let available = this.height - this.padding * 2.0
        let height = if item_height <= 0.0: available else: item_height
        let rect = types_mod.Rect(
            x = this.x + this.cursor_x,
            y = this.y + this.cursor_y,
            width = item_width,
            height = height,
        )
        this.cursor_x += item_width + this.spacing
        return rect

    public editable function skip(amount: float) -> void:
        if this.vertical:
            this.cursor_y += amount
        else:
            this.cursor_x += amount

    public function remaining() -> types_mod.Rect:
        if this.vertical:
            let used = this.cursor_y
            let height = this.height - used - this.padding
            let width = this.width - this.padding * 2.0
            return types_mod.Rect(
                x = this.x + this.padding,
                y = this.y + used,
                width = width,
                height = if height > 0.0: height else: 0.0,
            )
        let used = this.cursor_x
        let width = this.width - used - this.padding
        let height = this.height - this.padding * 2.0
        return types_mod.Rect(
            x = this.x + used,
            y = this.y + this.padding,
            width = if width > 0.0: width else: 0.0,
            height = height,
        )

    public editable function end_remaining() -> void:
        if this.vertical:
            this.cursor_y = this.height - this.padding
        else:
            this.cursor_x = this.width - this.padding

public struct ScrollState:
    offset: float


extending ScrollState:
    public static function create() -> ScrollState:
        return ScrollState(offset = 0.0)

public struct TextInputResult:
    changed: bool
    submitted: bool
    cancelled: bool
    focused: bool


extending TextInputResult:
    public static function none() -> TextInputResult:
        return TextInputResult(
            changed = false,
            submitted = false,
            cancelled = false,
            focused = false,
        )

public struct ModalFrame:
    content: types_mod.Rect
    close_requested: bool

public struct WindowBox:
    content: types_mod.Rect
    close_requested: bool

public struct MessageBoxResult:
    button_index: int
    dismissed: bool

public struct PopupMenuFrame:
    chosen: int
    closed: bool

public struct TextInputBoxResult:
    button_index: int
    submitted: bool
    dismissed: bool


struct LayerFrame:
    shape: uint
    image: uint
    text: uint
    detail: uint


struct ScrollFrame:
    viewport: types_mod.Rect
    content_height: float
    track: types_mod.Rect
    thumb: types_mod.Rect
    track_width: float


struct SelectionRange:
    start: ptr_uint
    end: ptr_uint


struct TextInsertResult:
    cursor: ptr_uint
    changed: bool

public struct Ui:
    theme: UiTheme
    hot_id: ulong
    active_id: ulong
    focus_id: ulong
    edit_id: ulong
    next_id: ulong
    id_seed: ulong
    id_stack: array[ulong, UI_ID_STACK_CAPACITY]
    id_depth: ptr_uint
    next_order: uint
    mouse: vec2
    mouse_down: bool
    mouse_pressed: bool
    mouse_released: bool
    mouse_right_down: bool
    mouse_right_pressed: bool
    mouse_right_released: bool
    wheel: float
    wheel_consumed: bool
    shift_down: bool
    ctrl_down: bool
    shape_layer: uint
    image_layer: uint
    text_layer: uint
    detail_layer: uint
    layer_stack: array[LayerFrame, UI_LAYER_STACK_CAPACITY]
    layer_depth: ptr_uint
    clip_stack: array[types_mod.Rect, UI_CLIP_CAPACITY]
    clip_depth: ptr_uint
    focus_list: array[ulong, UI_FOCUS_CAPACITY]
    focus_count: ptr_uint
    focus_previous: array[ulong, UI_FOCUS_CAPACITY]
    focus_previous_count: ptr_uint
    focus_visible: bool
    edit_cursor: ptr_uint
    edit_anchor: ptr_uint
    edit_scroll: float
    edit_scroll_y: float
    number_edit_id: ulong
    number_buffer: str_buffer[64]
    number_cursor: ptr_uint
    number_anchor: ptr_uint
    number_scroll: float
    drag_start_value: float
    drag_start_mouse: float
    hsv_id: ulong
    hsv_h: float
    hsv_s: float
    hsv_v: float
    hsv_a: float
    hsv_drag_zone: ubyte
    open_popup_id: ulong
    popup_frame_open: bool
    popup_rect: types_mod.Rect
    popup_highlight: int
    scroll_stack: array[ScrollFrame, UI_SCROLL_STACK_CAPACITY]
    scroll_depth: ptr_uint
    scroll_drag_id: ulong
    scroll_drag_offset: float
    scroll_drag_mouse: float


function clampf(value: float, low: float, high: float) -> float:
    if value < low:
        return low
    if value > high:
        return high
    return value


function minf(a: float, b: float) -> float:
    if a < b:
        return a
    return b


function mix_color(a: types_mod.Color, b: types_mod.Color, t: float) -> types_mod.Color:
    let factor = clampf(t, 0.0, 1.0)
    let r = ubyte<-(float<-a.r + (float<-b.r - float<-a.r) * factor + 0.5)
    let g = ubyte<-(float<-a.g + (float<-b.g - float<-a.g) * factor + 0.5)
    let bl = ubyte<-(float<-a.b + (float<-b.b - float<-a.b) * factor + 0.5)
    let al = ubyte<-(float<-a.a + (float<-b.a - float<-a.a) * factor + 0.5)
    return types_mod.rgba(r, g, bl, al)


function with_alpha(color: types_mod.Color, alpha: ubyte) -> types_mod.Color:
    return types_mod.rgba(color.r, color.g, color.b, alpha)


function mix_id(seed: ulong, value: str) -> ulong:
    var hash = 14695981039346656037ul ^ seed
    var index: ptr_uint = 0
    while index < value.len:
        hash = hash ^ ulong<-value.byte_at(index)
        hash = hash * 1099511628211ul
        index += 1
    if hash == 0ul:
        return 1ul
    return hash


function intersect_rect(a: types_mod.Rect, b: types_mod.Rect) -> types_mod.Rect:
    let left = if a.x > b.x: a.x else: b.x
    let top = if a.y > b.y: a.y else: b.y
    let ar = a.x + a.width
    let br = b.x + b.width
    let ab = a.y + a.height
    let bb = b.y + b.height
    let right = if ar < br: ar else: br
    let bottom = if ab < bb: ab else: bb
    if right <= left or bottom <= top:
        return types_mod.Rect(x = 0.0, y = 0.0, width = 0.001, height = 0.001)
    return types_mod.Rect(x = left, y = top, width = right - left, height = bottom - top)


extending Ui:
    public static function create() -> Ui:
        return Ui.create_with_theme(UiTheme.dark())

    public static function create_with_theme(theme: UiTheme) -> Ui:
        return Ui(
            theme = theme,
            hot_id = 0ul,
            active_id = 0ul,
            focus_id = 0ul,
            edit_id = 0ul,
            next_id = 1ul,
            id_seed = 0ul,
            id_stack = zero[array[ulong, UI_ID_STACK_CAPACITY]],
            id_depth = 0z,
            next_order = 0u,
            mouse = vec2(x = 0.0, y = 0.0),
            mouse_down = false,
            mouse_pressed = false,
            mouse_released = false,
            mouse_right_down = false,
            mouse_right_pressed = false,
            mouse_right_released = false,
            wheel = 0.0,
            wheel_consumed = false,
            shift_down = false,
            ctrl_down = false,
            shape_layer = UI_LAYER,
            image_layer = UI_IMAGE_LAYER,
            text_layer = UI_TEXT_LAYER,
            detail_layer = UI_DETAIL_LAYER,
            layer_stack = zero[array[LayerFrame, UI_LAYER_STACK_CAPACITY]],
            layer_depth = 0z,
            clip_stack = zero[array[types_mod.Rect, UI_CLIP_CAPACITY]],
            clip_depth = 0z,
            focus_list = zero[array[ulong, UI_FOCUS_CAPACITY]],
            focus_count = 0z,
            focus_previous = zero[array[ulong, UI_FOCUS_CAPACITY]],
            focus_previous_count = 0z,
            focus_visible = false,
            edit_cursor = 0z,
            edit_anchor = 0z,
            edit_scroll = 0.0,
            edit_scroll_y = 0.0,
            number_edit_id = 0ul,
            number_buffer = zero[str_buffer[64]],
            number_cursor = 0z,
            number_anchor = 0z,
            number_scroll = 0.0,
            drag_start_value = 0.0,
            drag_start_mouse = 0.0,
            hsv_id = 0ul,
            hsv_h = 0.0,
            hsv_s = 0.0,
            hsv_v = 0.0,
            hsv_a = 255.0,
            hsv_drag_zone = 0ub,
            open_popup_id = 0ul,
            popup_frame_open = false,
            popup_rect = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0),
            popup_highlight = 0,
            scroll_stack = zero[array[ScrollFrame, UI_SCROLL_STACK_CAPACITY]],
            scroll_depth = 0z,
            scroll_drag_id = 0ul,
            scroll_drag_offset = 0.0,
            scroll_drag_mouse = 0.0,
        )

    public editable function set_font(font: text_mod.Font) -> void:
        this.theme.font = font

    public editable function push_id(label: str) -> void:
        if this.id_depth < UI_ID_STACK_CAPACITY:
            this.id_stack[this.id_depth] = this.id_seed
            this.id_depth += 1z
        this.id_seed = mix_id(this.id_seed, label)

    public editable function pop_id() -> void:
        if this.id_depth > 0z:
            this.id_depth -= 1z
            this.id_seed = this.id_stack[this.id_depth]
        else:
            this.id_seed = 0ul

    editable function make_id(label: str) -> ulong:
        if label.len == 0:
            let id = this.next_id
            this.next_id += 1ul
            return id
        return mix_id(this.id_seed, label)

    editable function active_font(ctx: ref[context_mod.EngineContext]) -> text_mod.Font:
        let font = this.theme.font
        if font.texture.is_valid() or font.atlas_width > 0 or font.cell_width > 0u:
            return font
        return ctx.batch2d.default_font

    editable function register_focus(id: ulong) -> void:
        if this.focus_count < UI_FOCUS_CAPACITY:
            this.focus_list[this.focus_count] = id
            this.focus_count += 1z

    editable function use_base_layers() -> void:
        this.shape_layer = UI_LAYER
        this.image_layer = UI_IMAGE_LAYER
        this.text_layer = UI_TEXT_LAYER
        this.detail_layer = UI_DETAIL_LAYER

    editable function use_popup_layers() -> void:
        this.shape_layer = UI_POPUP_LAYER
        this.image_layer = UI_POPUP_IMAGE_LAYER
        this.text_layer = UI_POPUP_TEXT_LAYER
        this.detail_layer = UI_POPUP_DETAIL_LAYER

    editable function push_layers(shape: uint, image: uint, text: uint, detail: uint) -> void:
        if this.layer_depth < UI_LAYER_STACK_CAPACITY:
            this.layer_stack[this.layer_depth] = LayerFrame(
                shape = this.shape_layer,
                image = this.image_layer,
                text = this.text_layer,
                detail = this.detail_layer,
            )
            this.layer_depth += 1z
        this.shape_layer = shape
        this.image_layer = image
        this.text_layer = text
        this.detail_layer = detail

    editable function pop_layers() -> void:
        if this.layer_depth > 0z:
            this.layer_depth -= 1z
            let frame = this.layer_stack[this.layer_depth]
            this.shape_layer = frame.shape
            this.image_layer = frame.image
            this.text_layer = frame.text
            this.detail_layer = frame.detail

    editable function start_text_input(ctx: ref[context_mod.EngineContext]) -> void:
        if ctx.window.is_open():
            let _ = ctx.window.start_text_input()

    editable function stop_text_input(ctx: ref[context_mod.EngineContext]) -> void:
        if ctx.window.is_open():
            let _ = ctx.window.stop_text_input()

    public editable function clear_focus(ctx: ref[context_mod.EngineContext]) -> void:
        if this.edit_id != 0ul or this.number_edit_id != 0ul:
            this.stop_text_input(ctx)
        this.focus_id = 0ul
        this.edit_id = 0ul
        this.focus_visible = false

    public editable function begin(ctx: ref[context_mod.EngineContext]) -> void:
        this.mouse = ctx.mouse_position_render()
        this.mouse_down = ctx.input.mouse_button_down(input_mod.MOUSE_BUTTON_LEFT)
        this.mouse_pressed = ctx.input.mouse_button_pressed(input_mod.MOUSE_BUTTON_LEFT)
        this.mouse_released = ctx.input.mouse_button_released(input_mod.MOUSE_BUTTON_LEFT)
        this.mouse_right_down = ctx.input.mouse_button_down(input_mod.MOUSE_BUTTON_RIGHT)
        this.mouse_right_pressed = ctx.input.mouse_button_pressed(input_mod.MOUSE_BUTTON_RIGHT)
        this.mouse_right_released = ctx.input.mouse_button_released(input_mod.MOUSE_BUTTON_RIGHT)
        this.wheel = ctx.input.wheel_y_delta()
        this.wheel_consumed = false
        this.shift_down = (
            ctx.input.key_down(input_mod.KEY_LSHIFT)
            or ctx.input.key_down(input_mod.KEY_RSHIFT)
        )
        this.ctrl_down = (
            ctx.input.key_down(input_mod.KEY_LCTRL)
            or ctx.input.key_down(input_mod.KEY_RCTRL)
        )
        this.hot_id = 0ul
        this.next_id = 1ul
        this.next_order = 0u
        this.popup_frame_open = this.open_popup_id != 0ul
        this.id_depth = 0z
        this.id_seed = 0ul
        this.layer_depth = 0z
        this.clip_depth = 0z
        this.scroll_depth = 0z
        this.use_base_layers()
        ctx.clear_scissor()
        this.focus_previous_count = this.focus_count
        var copy_index: ptr_uint = 0
        while copy_index < this.focus_previous_count:
            this.focus_previous[copy_index] = this.focus_list[copy_index]
            copy_index += 1
        this.focus_count = 0z
        if ctx.input.key_pressed(input_mod.KEY_TAB) and this.focus_previous_count > 0:
            var found: int = -1
            var scan: ptr_uint = 0
            while scan < this.focus_previous_count:
                if this.focus_previous[scan] == this.focus_id:
                    found = int<-scan
                    break
                scan += 1
            let count = int<-this.focus_previous_count
            var target: int = 0
            if found < 0:
                target = if this.shift_down: count - 1 else: 0
            else if this.shift_down:
                target = (found - 1 + count) % count
            else:
                target = (found + 1) % count
            this.focus_id = this.focus_previous[target]
            this.focus_visible = true
            if this.edit_id != 0ul and this.focus_id != this.edit_id:
                this.stop_text_input(ctx)
                this.edit_id = 0ul
        if this.mouse_pressed:
            this.clear_focus(ctx)

    public editable function end(ctx: ref[context_mod.EngineContext]) -> void:
        while this.clip_depth > 0z:
            this.pop_clip(ctx)
        while this.layer_depth > 0z:
            this.pop_layers()
        this.use_base_layers()
        ctx.clear_scissor()

    editable function next_draw_order() -> uint:
        let order = this.next_order
        this.next_order += 1u
        return order

    editable function draw_rounded(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        radius: float,
        color: types_mod.Color,
    ) -> void:
        if width <= 0.0 or height <= 0.0:
            return
        var desc = batch2d_mod.RoundedRectDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = vec2(x = width, y = height)
        desc.radius = clampf(radius, 0.0, minf(width, height) * 0.5)
        desc.color = color
        desc.layer = this.shape_layer
        desc.order = this.next_draw_order()
        ctx.draw_rounded_rect(desc)

    editable function draw_rounded_at(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        radius: float,
        color: types_mod.Color,
        layer: uint,
    ) -> void:
        if width <= 0.0 or height <= 0.0:
            return
        var desc = batch2d_mod.RoundedRectDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = vec2(x = width, y = height)
        desc.radius = clampf(radius, 0.0, minf(width, height) * 0.5)
        desc.color = color
        desc.layer = layer
        desc.order = this.next_draw_order()
        ctx.draw_rounded_rect(desc)

    editable function draw_box(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        radius: float,
        fill: types_mod.Color,
        border: types_mod.Color,
        border_width: float,
    ) -> void:
        if width <= 0.0 or height <= 0.0:
            return
        if border_width > 0.0 and border.a > 0ub:
            this.draw_rounded(ctx, x, y, width, height, radius, border)
            let inset = border_width
            if width > inset * 2.0 and height > inset * 2.0:
                let inner_radius = radius - inset
                this.draw_rounded(
                    ctx,
                    x + inset,
                    y + inset,
                    width - inset * 2.0,
                    height - inset * 2.0,
                    if inner_radius > 0.0: inner_radius else: 0.0,
                    fill,
                )
        else:
            this.draw_rounded(ctx, x, y, width, height, radius, fill)

    editable function draw_rect_direct(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        color: types_mod.Color,
        layer: uint,
    ) -> void:
        if width <= 0.0 or height <= 0.0:
            return
        var desc = batch2d_mod.RectDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = vec2(x = width, y = height)
        desc.color = color
        desc.layer = layer
        desc.order = this.next_draw_order()
        ctx.draw_rect(desc)

    public editable function push_clip(
        ctx: ref[context_mod.EngineContext],
        rect: types_mod.Rect,
    ) -> void:
        var clipped = rect
        if this.clip_depth > 0z:
            clipped = intersect_rect(this.clip_stack[this.clip_depth - 1z], rect)
        if this.clip_depth < UI_CLIP_CAPACITY:
            this.clip_stack[this.clip_depth] = clipped
            this.clip_depth += 1z
        ctx.set_scissor(clipped)

    public editable function pop_clip(ctx: ref[context_mod.EngineContext]) -> void:
        if this.clip_depth > 0z:
            this.clip_depth -= 1z
        if this.clip_depth > 0z:
            ctx.set_scissor(this.clip_stack[this.clip_depth - 1z])
        else:
            ctx.clear_scissor()

    editable function clip_contains(point: vec2) -> bool:
        if this.clip_depth > 0z:
            return this.clip_stack[this.clip_depth - 1z].contains(point)
        return true

    editable function pointer_in(rect: types_mod.Rect) -> bool:
        return rect.contains(this.mouse) and this.clip_contains(this.mouse)

    editable function draw_text_raw(
        ctx: ref[context_mod.EngineContext],
        message: str,
        x: float,
        y: float,
        width: float,
        size: float,
        color: types_mod.Color,
        align: text_mod.TextAlign,
        wrap: bool,
        layer: uint,
    ) -> text_mod.TextMetrics:
        let font = this.active_font(ctx)
        if message.len == 0 or width <= 0.0:
            return text_mod.TextMetrics(width = 0.0, height = 0.0, line_count = 0u)
        var desc = batch2d_mod.TextDesc.create()
        desc.size = size
        desc.color = color
        desc.layer = layer
        desc.order = this.next_draw_order()
        var metrics = zero[text_mod.TextMetrics]
        if wrap:
            metrics = font.measure_wrapped(message, size, width)
            desc.position = vec2(x = x, y = y)
            desc.align = align
            desc.wrap_width = width
        else:
            metrics = font.measure(message, size)
            var draw_x = x
            if align == text_mod.TextAlign.center:
                draw_x = x + (width - metrics.width) * 0.5
            else if align == text_mod.TextAlign.right:
                draw_x = x + width - metrics.width
            desc.position = vec2(x = draw_x, y = y)
            desc.align = text_mod.TextAlign.left
            desc.wrap_width = 0.0
        ctx.draw_text_font(font, message, desc)
        return metrics

    editable function draw_wrapped_clipped(
        ctx: ref[context_mod.EngineContext],
        message: str,
        x: float,
        y: float,
        width: float,
        height: float,
        size: float,
        color: types_mod.Color,
        align: text_mod.TextAlign,
        wrap: bool,
    ) -> text_mod.TextMetrics:
        if message.len == 0 or width <= 0.0 or height <= 0.0:
            return text_mod.TextMetrics(width = 0.0, height = 0.0, line_count = 0u)
        let font = this.active_font(ctx)
        let clip_height = if wrap: height else: font.line_height(size)
        this.push_clip(ctx, types_mod.Rect(
            x = x,
            y = y,
            width = width,
            height = if clip_height > 0.0: clip_height else: height,
        ))
        let metrics = this.draw_text_raw(
            ctx,
            message,
            x,
            y,
            width,
            size,
            color,
            align,
            wrap,
            this.text_layer,
        )
        this.pop_clip(ctx)
        return metrics

    editable function focusable(
        ctx: ref[context_mod.EngineContext],
        id: ulong,
        rect: types_mod.Rect,
        enabled: bool,
        allow_when_popup: bool,
    ) -> bool:
        if enabled:
            this.register_focus(id)
        let mouse_allowed = enabled and (not this.popup_frame_open or allow_when_popup)
        let over = mouse_allowed and this.pointer_in(rect)
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.active_id = id
            this.focus_id = id
            this.focus_visible = false
        var clicked = false
        if this.active_id == id and this.mouse_released:
            if over:
                clicked = true
            this.active_id = 0ul
        if (
            enabled
            and not this.popup_frame_open
            and this.focus_id == id
            and this.focus_visible
        ):
            if (
                ctx.input.key_pressed(input_mod.KEY_RETURN)
                or ctx.input.key_pressed(input_mod.KEY_SPACE)
            ):
                clicked = true
        return clicked

    public editable function panel(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        color: types_mod.Color = types_mod.TRANSPARENT,
        radius: float = -1.0,
        border: types_mod.Color = types_mod.TRANSPARENT,
        border_width: float = 1.0,
    ) -> void:
        let fill = if color.a == 0ub: this.theme.panel else: color
        let corner = if radius < 0.0: this.theme.radius else: radius
        this.draw_box(ctx, x, y, width, height, corner, fill, border, border_width)

    public editable function card(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        title: str = "",
        accent: types_mod.Color = types_mod.TRANSPARENT,
    ) -> types_mod.Rect:
        let radius = this.theme.radius + 2.0
        this.draw_rounded(
            ctx,
            x + 1.0,
            y + 2.0,
            width,
            height,
            radius,
            types_mod.rgba(4ub, 6ub, 5ub, 110ub),
        )
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            radius,
            this.theme.panel,
            this.theme.border,
            1.0,
        )
        let padding = this.theme.padding + 6.0
        if title.len == 0:
            return types_mod.Rect(
                x = x + padding,
                y = y + padding,
                width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
                height = if height > padding * 2.0: height - padding * 2.0 else: 0.0,
            )
        let accent_color = if accent.a == 0ub: this.theme.accent else: accent
        let title_size = this.theme.small_size
        let header_h = title_size + 16.0
        this.draw_rect_direct(
            ctx,
            x + padding,
            y + (header_h - (title_size * 0.5 + 2.0)) * 0.5,
            3.0,
            title_size * 0.5 + 2.0,
            accent_color,
            this.shape_layer,
        )
        this.draw_wrapped_clipped(
            ctx,
            title,
            x + padding + 10.0,
            y + (header_h - title_size) * 0.5,
            if width > padding * 2.0 + 10.0: width - padding * 2.0 - 10.0 else: 0.0,
            title_size + 4.0,
            title_size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        this.draw_rect_direct(
            ctx,
            x + padding,
            y + header_h,
            if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            1.0,
            this.theme.border,
            this.detail_layer,
        )
        return types_mod.Rect(
            x = x + padding,
            y = y + header_h + 8.0,
            width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            height = if height > header_h + 8.0 + padding: height - header_h - 8.0 - padding else: 0.0,
        )

    public editable function label(
        ctx: ref[context_mod.EngineContext],
        message: str,
        x: float,
        y: float,
        width: float,
        size: float = 0.0,
        color: types_mod.Color = types_mod.TRANSPARENT,
        align: text_mod.TextAlign = text_mod.TextAlign.left,
        wrap: bool = false,
    ) -> float:
        let font_size = if size <= 0.0: this.theme.font_size else: size
        let text_color = if color.a == 0ub: this.theme.text else: color
        let font = this.active_font(ctx)
        var height = font.line_height(font_size)
        if wrap:
            let metrics = font.measure_wrapped(message, font_size, width)
            height = if metrics.height > 0.0: metrics.height else: height
        let drawn = this.draw_wrapped_clipped(
            ctx,
            message,
            x,
            y,
            width,
            height,
            font_size,
            text_color,
            align,
            wrap,
        )
        return if drawn.height > 0.0: drawn.height else: height

    public editable function separator(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        length: float,
        vertical: bool = false,
        color: types_mod.Color = types_mod.TRANSPARENT,
        thickness: float = 1.0,
    ) -> void:
        let line_color = if color.a == 0ub: this.theme.border else: color
        if vertical:
            this.draw_rect_direct(
                ctx,
                x,
                y,
                thickness,
                length,
                line_color,
                this.detail_layer,
            )
        else:
            this.draw_rect_direct(
                ctx,
                x,
                y,
                length,
                thickness,
                line_color,
                this.detail_layer,
            )

    public editable function section_header(
        ctx: ref[context_mod.EngineContext],
        title: str,
        x: float,
        y: float,
        width: float,
    ) -> float:
        let size = this.theme.small_size
        let line_y = y + size + 4.0
        this.draw_wrapped_clipped(
            ctx,
            title,
            x,
            y,
            width,
            size + 2.0,
            size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        this.draw_rect_direct(
            ctx,
            x,
            line_y,
            width,
            1.0,
            this.theme.border,
            this.detail_layer,
        )
        return line_y + 1.0

    public editable function button(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        enabled: bool = true,
        kind: ButtonKind = ButtonKind.normal,
    ) -> bool:
        let id = this.make_id(label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        let pressed = enabled and this.active_id == id
        var fill = this.theme.panel_alt
        var border = this.theme.border
        var text_color = this.theme.text
        if not enabled:
            fill = this.theme.disabled_bg
            text_color = this.theme.disabled_text
        else:
            if kind == ButtonKind.primary:
                fill = if pressed: this.theme.accent_hover else: this.theme.accent
                border = this.theme.accent
                text_color = this.theme.accent_text
            else if kind == ButtonKind.active:
                fill = mix_color(this.theme.panel_alt, this.theme.accent2, if pressed: 0.26 else: 0.18)
                border = this.theme.accent2
                text_color = this.theme.text
            else if kind == ButtonKind.danger:
                fill = mix_color(this.theme.panel_alt, this.theme.bad, if pressed: 0.34 else: 0.18)
                border = this.theme.bad
                text_color = this.theme.bad
            else if kind == ButtonKind.ghost:
                fill = if pressed: this.theme.panel_active else: if hovered: this.theme.panel_hover else: this.theme.panel
                border = types_mod.TRANSPARENT
                text_color = if hovered: this.theme.text else: this.theme.muted
            else:
                fill = if pressed: this.theme.panel_active else: if hovered: this.theme.panel_hover else: this.theme.panel_alt
                border = if hovered: this.theme.border_bright else: this.theme.border
                text_color = this.theme.text
        if this.focus_visible and this.focus_id == id and enabled:
            border = this.theme.accent
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            fill,
            border,
            if border.a == 0ub: 0.0 else: 1.0,
        )
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let metrics = font.measure(label, size)
        let text_y = y + (height - metrics.height) * 0.5
        let pad = this.theme.padding * 0.7
        this.draw_wrapped_clipped(
            ctx,
            label,
            x + pad,
            text_y,
            if width > pad * 2.0: width - pad * 2.0 else: 0.0,
            height,
            size,
            text_color,
            text_mod.TextAlign.center,
            false,
        )
        return clicked

    public editable function tab(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        active: bool,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if active:
            this.draw_box(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                this.theme.panel_alt,
                this.theme.border,
                1.0,
            )
            this.draw_rect_direct(
                ctx,
                x + 8.0,
                y + height - 3.0,
                if width > 16.0: width - 16.0 else: 0.0,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        else if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                with_alpha(this.theme.panel_alt, 150ub),
            )
        let text_color = if not enabled: this.theme.disabled_text else: if active: this.theme.text else: this.theme.muted
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let metrics = font.measure(label, size)
        this.draw_wrapped_clipped(
            ctx,
            label,
            x + 6.0,
            y + (height - metrics.height) * 0.5,
            if width > 12.0: width - 12.0 else: 0.0,
            height,
            size,
            text_color,
            text_mod.TextAlign.center,
            false,
        )
        return clicked

    public editable function checkbox(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        checked: bool,
        enabled: bool = true,
        height: float = 0.0,
    ) -> bool:
        let id = this.make_id(label)
        let row_h = if height > 0.0: height else: this.theme.control_height
        let rect = types_mod.Rect(x = x, y = y, width = width, height = row_h)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                row_h,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 150ub),
            )
        var box_size = if row_h < 24.0: row_h - 4.0 else: 18.0
        if box_size < 12.0:
            box_size = 12.0
        let box_y = y + (row_h - box_size) * 0.5
        let border = if checked and enabled: this.theme.accent else: this.theme.border_bright
        this.draw_box(
            ctx,
            x + 2.0,
            box_y,
            box_size,
            box_size,
            3.0,
            if checked and enabled: this.theme.accent else: this.theme.input_bg,
            border,
            1.0,
        )
        if checked:
            let inner = box_size * 0.42
            let inner_x = x + 2.0 + (box_size - inner) * 0.5
            let inner_y = box_y + (box_size - inner) * 0.5
            this.draw_rounded(
                ctx,
                inner_x,
                inner_y,
                inner,
                inner,
                1.5,
                if enabled: this.theme.accent_text else: this.theme.disabled_text,
            )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + row_h - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        let text_color = if not enabled: this.theme.disabled_text else: this.theme.text
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let metrics = font.measure(label, size)
        let text_x = x + 2.0 + box_size + 8.0
        this.draw_wrapped_clipped(
            ctx,
            label,
            text_x,
            y + (row_h - metrics.height) * 0.5,
            if x + width > text_x: x + width - text_x else: 0.0,
            row_h,
            size,
            text_color,
            text_mod.TextAlign.left,
            false,
        )
        if clicked and enabled:
            return not checked
        return checked

    public editable function radio(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        selected: bool,
        enabled: bool = true,
        height: float = 0.0,
    ) -> bool:
        let id = this.make_id(label)
        let row_h = if height > 0.0: height else: this.theme.control_height
        let rect = types_mod.Rect(x = x, y = y, width = width, height = row_h)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if selected:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                row_h,
                this.theme.radius,
                mix_color(this.theme.panel, this.theme.accent, 0.12),
            )
        else if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                row_h,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 160ub),
            )
        var dot_size = if row_h < 24.0: row_h - 6.0 else: 16.0
        if dot_size < 10.0:
            dot_size = 10.0
        let dot_x = x + 3.0
        let dot_y = y + (row_h - dot_size) * 0.5
        let dot_color = if not enabled: this.theme.disabled_text else: if selected: this.theme.accent else: this.theme.border_bright
        var circle = batch2d_mod.CircleDesc.create()
        circle.center = vec2(x = dot_x + dot_size * 0.5, y = dot_y + dot_size * 0.5)
        circle.radius = dot_size * 0.5
        circle.color = dot_color
        circle.layer = this.shape_layer
        circle.order = this.next_draw_order()
        ctx.draw_circle(circle)
        if selected:
            circle.radius = dot_size * 0.22
            circle.color = this.theme.accent_text
            circle.layer = this.detail_layer
            circle.order = this.next_draw_order()
            ctx.draw_circle(circle)
        let size = this.theme.font_size
        let font = this.active_font(ctx)
        let metrics = font.measure(label, size)
        let text_x = x + 3.0 + dot_size + 8.0
        let text_color = if not enabled: this.theme.disabled_text else: this.theme.text
        this.draw_wrapped_clipped(
            ctx,
            label,
            text_x,
            y + (row_h - metrics.height) * 0.5,
            if x + width > text_x: x + width - text_x else: 0.0,
            row_h,
            size,
            text_color,
            text_mod.TextAlign.left,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + row_h - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return clicked and enabled

    public editable function toggle(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        value: bool,
        enabled: bool = true,
        height: float = 0.0,
    ) -> bool:
        let id = this.make_id(label)
        let row_h = if height > 0.0: height else: this.theme.control_height
        let rect = types_mod.Rect(x = x, y = y, width = width, height = row_h)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                row_h,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 140ub),
            )
        let switch_w = if width < 44.0: 34.0 else: 38.0
        let switch_h = 20.0
        let switch_x = x + width - switch_w - 2.0
        let switch_y = y + (row_h - switch_h) * 0.5
        let track_color = if not enabled: this.theme.disabled_bg else: if value: this.theme.accent else: this.theme.track
        this.draw_box(
            ctx,
            switch_x,
            switch_y,
            switch_w,
            switch_h,
            switch_h * 0.5,
            track_color,
            if hovered and enabled: this.theme.border_bright else: types_mod.TRANSPARENT,
            1.0,
        )
        let knob = switch_h - 4.0
        let knob_x = if value: switch_x + switch_w - knob - 2.0 else: switch_x + 2.0
        var circle = batch2d_mod.CircleDesc.create()
        circle.center = vec2(x = knob_x + knob * 0.5, y = switch_y + switch_h * 0.5)
        circle.radius = knob * 0.5
        circle.color = if not enabled: this.theme.disabled_text else: if value: this.theme.accent_text else: this.theme.handle
        circle.layer = this.detail_layer
        circle.order = this.next_draw_order()
        ctx.draw_circle(circle)
        let size = this.theme.font_size
        let font = this.active_font(ctx)
        let metrics = font.measure(label, size)
        let text_color = if not enabled: this.theme.disabled_text else: this.theme.text
        this.draw_wrapped_clipped(
            ctx,
            label,
            x + 2.0,
            y + (row_h - metrics.height) * 0.5,
            if switch_x - x > 8.0: switch_x - x - 8.0 else: 0.0,
            row_h,
            size,
            text_color,
            text_mod.TextAlign.left,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + row_h - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        if clicked and enabled:
            return not value
        return value

    public editable function slider(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        value: float,
        minimum: float,
        maximum: float,
        enabled: bool = true,
    ) -> float:
        let id = this.make_id(id_label)
        let height = this.theme.slider_height
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        this.register_focus(id)
        let mouse_allowed = enabled and not this.popup_frame_open
        let over = mouse_allowed and this.pointer_in(rect)
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.active_id = id
            this.focus_id = id
            this.focus_visible = false
        if this.active_id == id and this.mouse_released:
            this.active_id = 0ul
        let span = maximum - minimum
        var result = clampf(value, minimum, maximum)
        if this.active_id == id and enabled and span > 0.0 and width > 0.0:
            let normalized = clampf((this.mouse.x - x) / width, 0.0, 1.0)
            result = minimum + span * normalized
        else if (
            enabled
            and not this.popup_frame_open
            and this.focus_id == id
            and this.focus_visible
            and span > 0.0
        ):
            let step = span * 0.05
            if ctx.input.key_pressed(input_mod.KEY_LEFT) or ctx.input.key_pressed(input_mod.KEY_DOWN):
                result = clampf(result - step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_RIGHT) or ctx.input.key_pressed(input_mod.KEY_UP):
                result = clampf(result + step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_HOME):
                result = minimum
            if ctx.input.key_pressed(input_mod.KEY_END):
                result = maximum
        else if over and enabled and span > 0.0 and not this.wheel_consumed:
            let wheel_delta = ctx.input.wheel_y_delta()
            if wheel_delta != 0.0:
                result = clampf(result + wheel_delta * span * 0.05, minimum, maximum)
                this.wheel_consumed = true
        let track_h = this.theme.track_height
        let track_y = y + (height - track_h) * 0.5
        this.draw_rounded(
            ctx,
            x,
            track_y,
            width,
            track_h,
            track_h * 0.5,
            if enabled: this.theme.track else: this.theme.disabled_bg,
        )
        let normalized = if span > 0.0: clampf((result - minimum) / span, 0.0, 1.0) else: 0.0
        let fill_w = width * normalized
        if fill_w > 0.5:
            this.draw_rounded(
                ctx,
                x,
                track_y,
                fill_w,
                track_h,
                track_h * 0.5,
                if enabled: this.theme.accent else: this.theme.disabled_text,
            )
        var handle = batch2d_mod.CircleDesc.create()
        handle.center = vec2(x = x + width * normalized, y = y + height * 0.5)
        handle.radius = if enabled and (over or this.active_id == id or this.focus_id == id): 8.5 else: 7.0
        handle.color = if not enabled: this.theme.disabled_text else: if over or this.active_id == id: this.theme.accent_hover else: this.theme.handle
        handle.layer = this.detail_layer
        handle.order = this.next_draw_order()
        ctx.draw_circle(handle)
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 3.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return result

    public editable function progress_bar(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        value: float,
        maximum: float = 1.0,
        label: str = "",
        color: types_mod.Color = types_mod.TRANSPARENT,
    ) -> void:
        let range_value = if maximum > 0.0: maximum else: 1.0
        let fraction = clampf(value / range_value, 0.0, 1.0)
        let radius = if height < 12.0: 3.0 else: this.theme.radius * 0.7
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            radius,
            this.theme.track,
            types_mod.TRANSPARENT,
            0.0,
        )
        let fill_width = width * fraction
        if fill_width > 0.5:
            let fill = if color.a == 0ub: this.theme.accent else: color
            this.draw_rounded(ctx, x, y, fill_width, height, radius, fill)
        if label.len > 0:
            let size = if height < 22.0: this.theme.small_size else: this.theme.font_size
            let font = this.active_font(ctx)
            let metrics = font.measure(label, size)
            this.draw_wrapped_clipped(
                ctx,
                label,
                x + 6.0,
                y + (height - metrics.height) * 0.5,
                if width > 12.0: width - 12.0 else: 0.0,
                height,
                size,
                this.theme.text,
                text_mod.TextAlign.center,
                false,
            )

    public editable function list_row(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        subtitle: str,
        x: float,
        y: float,
        width: float,
        height: float,
        selected: bool,
        enabled: bool = true,
        accent: types_mod.Color = types_mod.TRANSPARENT,
    ) -> bool:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        let accent_color = if accent.a == 0ub: this.theme.accent else: accent
        if selected:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                mix_color(this.theme.panel, accent_color, 0.16),
            )
            this.draw_rect_direct(
                ctx,
                x,
                y + 4.0,
                3.0,
                if height > 8.0: height - 8.0 else: 0.0,
                accent_color,
                this.detail_layer,
            )
        else if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 160ub),
            )
        let text_x = x + 10.0
        let text_width = if width > 20.0: width - 20.0 else: 0.0
        let title_color = if not enabled: this.theme.disabled_text else: if selected: this.theme.text else: this.theme.muted
        let subtitle_size = this.theme.small_size
        if subtitle.len > 0 and height >= 34.0:
            let title_size = this.theme.font_size
            this.draw_wrapped_clipped(
                ctx,
                title,
                text_x,
                y + 4.0,
                text_width,
                title_size + 4.0,
                title_size,
                title_color,
                text_mod.TextAlign.left,
                false,
            )
            this.draw_wrapped_clipped(
                ctx,
                subtitle,
                text_x,
                y + height - subtitle_size - 4.0,
                text_width,
                subtitle_size + 2.0,
                subtitle_size,
                this.theme.dim,
                text_mod.TextAlign.left,
                false,
            )
        else:
            let size = this.theme.font_size
            let font = this.active_font(ctx)
            let metrics = font.measure(title, size)
            this.draw_wrapped_clipped(
                ctx,
                title,
                text_x,
                y + (height - metrics.height) * 0.5,
                text_width,
                height,
                size,
                title_color,
                text_mod.TextAlign.left,
                false,
            )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                accent_color,
                this.detail_layer,
            )
        return clicked and enabled

    public editable function table_header(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        active: bool = false,
        descending: bool = false,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        let color = if active: this.theme.accent else: if hovered: this.theme.text else: this.theme.muted
        let font = this.active_font(ctx)
        let size = this.theme.small_size
        let metrics = font.measure(label, size)
        this.draw_wrapped_clipped(
            ctx,
            label,
            x + 6.0,
            y + (height - metrics.height) * 0.5,
            if width > 12.0: width - 12.0 else: 0.0,
            height,
            size,
            color,
            text_mod.TextAlign.left,
            false,
        )
        if active:
            let marker = if descending: "v" else: "^"
            let marker_metrics = font.measure(marker, size)
            let marker_x = x + width - marker_metrics.width - 6.0
            this.draw_wrapped_clipped(
                ctx,
                marker,
                marker_x,
                y + (height - marker_metrics.height) * 0.5,
                marker_metrics.width + 2.0,
                height,
                size,
                color,
                text_mod.TextAlign.left,
                false,
            )
        return clicked and enabled

    public editable function viewport_rect(ctx: ref[context_mod.EngineContext]) -> types_mod.Rect:
        if ctx.window.is_open():
            let (pixel_w, pixel_h) = ctx.window.pixel_size()
            if pixel_w > 0 and pixel_h > 0:
                return types_mod.Rect(
                    x = 0.0,
                    y = 0.0,
                    width = float<-pixel_w,
                    height = float<-pixel_h,
                )
        let (width, height) = ctx.window.size()
        if width > 0 and height > 0:
            return types_mod.Rect(
                x = 0.0,
                y = 0.0,
                width = float<-width,
                height = float<-height,
            )
        return types_mod.Rect(
            x = 0.0,
            y = 0.0,
            width = float<-ctx.config.width,
            height = float<-ctx.config.height,
        )

    public editable function tooltip(
        ctx: ref[context_mod.EngineContext],
        message: str,
        x: float,
        y: float,
    ) -> void:
        if message.len == 0:
            return
        let font = this.active_font(ctx)
        let size = this.theme.small_size
        let metrics = font.measure(message, size)
        let padding = 7.0
        let width = metrics.width + padding * 2.0
        let height = metrics.height + padding * 1.5
        let screen = this.viewport_rect(ctx)
        var tx = x + 14.0
        var ty = y + 18.0
        if screen.width > 0.0 and tx + width > screen.x + screen.width:
            let high = screen.x + screen.width - width
            tx = clampf(x - width - 8.0, screen.x, if high < screen.x: screen.x else: high)
        if screen.height > 0.0 and ty + height > screen.y + screen.height:
            let high_y = screen.y + screen.height - height
            ty = clampf(y - height - 8.0, screen.y, if high_y < screen.y: screen.y else: high_y)
        this.push_layers(
            UI_TOOLTIP_LAYER,
            UI_TOOLTIP_IMAGE_LAYER,
            UI_TOOLTIP_TEXT_LAYER,
            UI_TOOLTIP_LAYER + 8u,
        )
        let old_clip_depth = this.clip_depth
        if this.clip_depth > 0z:
            ctx.clear_scissor()
        this.draw_box(
            ctx,
            tx,
            ty,
            width,
            height,
            this.theme.radius,
            this.theme.tooltip_bg,
            this.theme.tooltip_border,
            1.0,
        )
        this.draw_text_raw(
            ctx,
            message,
            tx + padding,
            ty + padding * 0.75,
            width - padding * 2.0,
            size,
            this.theme.text,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        if old_clip_depth > 0z:
            ctx.set_scissor(this.clip_stack[old_clip_depth - 1z])
        this.pop_layers()

    public editable function tooltip_over(
        ctx: ref[context_mod.EngineContext],
        rect: types_mod.Rect,
        message: str,
    ) -> void:
        if (
            not this.popup_frame_open
            and rect.contains(this.mouse)
            and this.clip_contains(this.mouse)
        ):
            this.tooltip(ctx, message, this.mouse.x, this.mouse.y)

    public editable function image(
        ctx: ref[context_mod.EngineContext],
        texture: handle_mod.Handle[resources_mod.Texture],
        x: float,
        y: float,
        width: float,
        height: float,
        tint: types_mod.Color = types_mod.WHITE,
    ) -> void:
        if not texture.is_valid() or width <= 0.0 or height <= 0.0:
            return
        var desc = batch2d_mod.SpriteDesc.create()
        desc.position = vec2(x = x, y = y)
        desc.size = vec2(x = width, y = height)
        desc.color = tint
        desc.layer = this.image_layer
        desc.order = this.next_draw_order()
        ctx.draw_sprite(texture, desc)

    editable function paste_into_text(
        ctx: ref[context_mod.EngineContext],
        text: ref[string_mod.String],
        cursor: ptr_uint,
        max_len: ptr_uint,
    ) -> TextInsertResult:
        let data = sdl.get_clipboard_text() else:
            return TextInsertResult(cursor = cursor, changed = false)
        let content = str_ops.chars_as_str(data)
        let outcome = insert_filtered_text(text, content, cursor, max_len)
        sdl.free(unsafe: ptr[void]<-data)
        return outcome

    public editable function text_input(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        text: ref[string_mod.String],
        enabled: bool = true,
        max_len: ptr_uint = 0,
        password: bool = false,
        placeholder: str = "",
    ) -> TextInputResult:
        var result = TextInputResult.none()
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let mouse_allowed = enabled and not popup_blocked
        let over = mouse_allowed and this.pointer_in(rect)
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let padding = this.theme.padding * 0.75
        let inner = types_mod.Rect(
            x = x + padding,
            y = y + 2.0,
            width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            height = if height > 4.0: height - 4.0 else: height,
        )
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.focus_id = id
            this.focus_visible = false
            this.edit_id = id
            this.edit_scroll = 0.0
            this.start_text_input(ctx)
            let raw_click = text.as_str()
            let target_x = this.mouse.x - inner.x + this.edit_scroll
            let click_pos = cursor_from_x(font, raw_click, size, target_x)
            this.edit_cursor = click_pos
            this.edit_anchor = click_pos
        else if (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.edit_id != id
            and not this.mouse_pressed
        ):
            this.edit_id = id
            this.edit_cursor = text.len()
            this.edit_anchor = text.len()
            this.edit_scroll = 0.0
            this.start_text_input(ctx)
        if this.edit_cursor > text.len():
            this.edit_cursor = text.len()
        if this.edit_anchor > text.len():
            this.edit_anchor = text.len()
        var editing = enabled and not popup_blocked and this.edit_id == id
        if editing:
            let enter = ctx.input.key_pressed(input_mod.KEY_RETURN)
            let escape = ctx.input.key_pressed(input_mod.KEY_ESCAPE)
            if escape:
                result.cancelled = true
                this.clear_focus(ctx)
                editing = false
            else if enter:
                result.submitted = true
                this.clear_focus(ctx)
                editing = false
            else:
                var bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                var sel_start = bounds.start
                var sel_end = bounds.end
                if this.ctrl_down:
                    if ctx.input.key_pressed(input_mod.KEY_A):
                        this.edit_anchor = 0z
                        this.edit_cursor = text.len()
                        bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                        sel_start = bounds.start
                        sel_end = bounds.end
                    if ctx.input.key_pressed(input_mod.KEY_C) and sel_end > sel_start:
                        let chosen = text.as_str().slice(sel_start, sel_end - sel_start)
                        let cstr_value = ctx.frame_arena.to_cstr(chosen)
                        let _ = sdl.set_clipboard_text(cstr_value)
                    if ctx.input.key_pressed(input_mod.KEY_X) and sel_end > sel_start:
                        let chosen = text.as_str().slice(sel_start, sel_end - sel_start)
                        let cstr_value = ctx.frame_arena.to_cstr(chosen)
                        let _ = sdl.set_clipboard_text(cstr_value)
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                        bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                        sel_start = bounds.start
                        sel_end = bounds.end
                    if ctx.input.key_pressed(input_mod.KEY_V):
                        if sel_end > sel_start:
                            text.remove_range(sel_start, sel_end - sel_start)
                            this.edit_cursor = sel_start
                            this.edit_anchor = sel_start
                            result.changed = true
                        let pasted = this.paste_into_text(
                            ctx,
                            text,
                            this.edit_cursor,
                            max_len,
                        )
                        if pasted.changed:
                            this.edit_cursor = pasted.cursor
                            this.edit_anchor = pasted.cursor
                            result.changed = true
                        bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                        sel_start = bounds.start
                        sel_end = bounds.end
                if ctx.input.key_pressed(input_mod.KEY_BACKSPACE):
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    else if this.edit_cursor > 0z:
                        let previous = utf8_prev_boundary(text.as_str(), this.edit_cursor)
                        if previous < this.edit_cursor:
                            text.remove_range(previous, this.edit_cursor - previous)
                            this.edit_cursor = previous
                            this.edit_anchor = previous
                            result.changed = true
                if ctx.input.key_pressed(input_mod.KEY_DELETE):
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    else if this.edit_cursor < text.len():
                        let next_pos = utf8_next_boundary(text.as_str(), this.edit_cursor)
                        if next_pos > this.edit_cursor:
                            text.remove_range(this.edit_cursor, next_pos - this.edit_cursor)
                            this.edit_anchor = this.edit_cursor
                            result.changed = true
                if ctx.input.key_pressed(input_mod.KEY_LEFT):
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    if not this.shift_down and bounds.end > bounds.start:
                        this.edit_cursor = bounds.start
                        this.edit_anchor = bounds.start
                    else:
                        let previous = utf8_prev_boundary(text.as_str(), this.edit_cursor)
                        this.edit_cursor = previous
                        if not this.shift_down:
                            this.edit_anchor = previous
                if ctx.input.key_pressed(input_mod.KEY_RIGHT):
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    if not this.shift_down and bounds.end > bounds.start:
                        this.edit_cursor = bounds.end
                        this.edit_anchor = bounds.end
                    else:
                        let next_pos = utf8_next_boundary(text.as_str(), this.edit_cursor)
                        this.edit_cursor = next_pos
                        if not this.shift_down:
                            this.edit_anchor = next_pos
                if ctx.input.key_pressed(input_mod.KEY_HOME):
                    this.edit_cursor = 0z
                    if not this.shift_down:
                        this.edit_anchor = 0z
                if ctx.input.key_pressed(input_mod.KEY_END):
                    let end_pos = text.len()
                    this.edit_cursor = end_pos
                    if not this.shift_down:
                        this.edit_anchor = end_pos
                let typed = ctx.input.text_input.as_str()
                if typed.len > 0:
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    let inserted = insert_filtered_text(
                        text,
                        typed,
                        this.edit_cursor,
                        max_len,
                    )
                    if inserted.changed:
                        this.edit_cursor = inserted.cursor
                        this.edit_anchor = inserted.cursor
                        result.changed = true
        let raw = text.as_str()
        var masked: str_buffer[256]
        var display = raw
        var display_cursor = this.edit_cursor
        var display_anchor = this.edit_anchor
        if password:
            var mask_index: ptr_uint = 0
            while mask_index < raw.len:
                let first = raw.byte_at(mask_index)
                let length = encoding.utf8_codepoint_length(first)
                let step = if length == 0: 1z else: length
                if step <= raw.len - mask_index:
                    mask_index += step
                else:
                    mask_index += 1z
                if masked.len() < masked.capacity():
                    masked.append("*")
            display = masked.as_str()
            let cursor_count = utf8_count_before(raw, this.edit_cursor)
            let anchor_count = utf8_count_before(raw, this.edit_anchor)
            display_cursor = if cursor_count > masked.len(): masked.len() else: cursor_count
            display_anchor = if anchor_count > masked.len(): masked.len() else: anchor_count
        let showing_placeholder = display.len == 0 and placeholder.len > 0
        let shown = if showing_placeholder: placeholder else: display
        let shown_cursor = if showing_placeholder: 0z else: display_cursor
        let shown_anchor = if showing_placeholder: 0z else: display_anchor
        var cursor_px: float = 0.0
        var full_width: float = 0.0
        if showing_placeholder:
            full_width = font.measure(placeholder, size).width
        else if display.len > 0:
            full_width = font.measure(display, size).width
            if shown_cursor > 0:
                cursor_px = font.measure(display.slice(0, shown_cursor), size).width
        let available_width = if inner.width > 2.0: inner.width - 2.0 else: 0.0
        if editing and not showing_placeholder:
            if cursor_px - this.edit_scroll > available_width:
                this.edit_scroll = cursor_px - available_width
            if cursor_px - this.edit_scroll < 0.0:
                this.edit_scroll = cursor_px
            let maximum_scroll = if full_width > available_width: full_width - available_width else: 0.0
            if this.edit_scroll > maximum_scroll:
                this.edit_scroll = maximum_scroll
            if this.edit_scroll < 0.0:
                this.edit_scroll = 0.0
        let focused = this.edit_id == id or (this.focus_id == id and this.focus_visible)
        let hovered = enabled and this.hot_id == id
        var fill = if enabled: this.theme.input_bg else: this.theme.disabled_bg
        var border = if not enabled: this.theme.border else: if focused: this.theme.accent else: if hovered: this.theme.border_bright else: this.theme.border
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            fill,
            border,
            1.0,
        )
        if inner.width > 0.0 and inner.height > 0.0:
            this.push_clip(ctx, inner)
            if editing and not showing_placeholder:
                let bounds = selection_bounds(shown_cursor, shown_anchor)
                if bounds.end > bounds.start:
                    let first_px = font.measure(display.slice(0, bounds.start), size).width
                    let second_px = font.measure(
                        display.slice(bounds.start, bounds.end - bounds.start),
                        size,
                    ).width
                    this.draw_rect_direct(
                        ctx,
                        inner.x + first_px - this.edit_scroll,
                        y + 4.0,
                        second_px,
                        if height > 8.0: height - 8.0 else: 0.0,
                        this.theme.selection,
                        this.shape_layer,
                    )
            let text_color = if not enabled: this.theme.disabled_text else: if showing_placeholder: this.theme.dim else: this.theme.text
            let line_h = font.line_height(size)
            let text_y = y + (height - line_h) * 0.5
            let draw_width = if full_width > available_width: full_width + 8.0 else: available_width + 8.0
            this.draw_text_raw(
                ctx,
                shown,
                inner.x - this.edit_scroll,
                text_y,
                draw_width,
                size,
                text_color,
                text_mod.TextAlign.left,
                false,
                this.text_layer,
            )
            if editing:
                var caret = batch2d_mod.LineDesc.create()
                caret.from = vec2(
                    x = inner.x + cursor_px - this.edit_scroll,
                    y = y + 4.0,
                )
                caret.to = vec2(
                    x = inner.x + cursor_px - this.edit_scroll,
                    y = y + height - 4.0,
                )
                caret.thickness = 1.5
                caret.color = this.theme.accent
                caret.layer = this.detail_layer
                caret.order = this.next_draw_order()
                ctx.draw_line(caret)
            this.pop_clip(ctx)
        result.focused = editing
        return result

    public editable function combo(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        selected: int,
        options: span[str],
        enabled: bool = true,
        placeholder: str = "",
    ) -> int:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if enabled:
            this.register_focus(id)
        let count = int<-options.len
        let has_selection = selected >= 0 and selected < count
        var result = selected
        var open_now = this.open_popup_id == id
        let popup_blocked = this.popup_frame_open and not open_now
        let mouse_allowed = enabled and not popup_blocked
        let over = mouse_allowed and this.pointer_in(rect)
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.focus_id = id
            this.focus_visible = false
            if open_now:
                this.open_popup_id = 0ul
                this.popup_rect = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
                open_now = false
                this.active_id = 0ul
            else if count > 0:
                this.open_popup_id = id
                this.popup_highlight = if has_selection: selected else: 0
                open_now = true
        else if (
            open_now
            and enabled
            and this.mouse_pressed
            and not this.popup_rect.contains(this.mouse)
        ):
            this.open_popup_id = 0ul
            this.popup_rect = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
            open_now = false
        if this.active_id == id and this.mouse_released:
            this.active_id = 0ul
        if enabled and (not this.popup_frame_open or open_now):
            if open_now:
                if this.focus_id == id:
                    if ctx.input.key_pressed(input_mod.KEY_ESCAPE):
                        this.open_popup_id = 0ul
                        this.popup_rect = types_mod.Rect(
                            x = 0.0,
                            y = 0.0,
                            width = 0.0,
                            height = 0.0,
                        )
                        open_now = false
                    else:
                        if count > 0:
                            if ctx.input.key_pressed(input_mod.KEY_UP):
                                this.popup_highlight -= 1
                                if this.popup_highlight < 0:
                                    this.popup_highlight = count - 1
                            if ctx.input.key_pressed(input_mod.KEY_DOWN):
                                this.popup_highlight += 1
                                if this.popup_highlight >= count:
                                    this.popup_highlight = 0
                            if ctx.input.key_pressed(input_mod.KEY_RETURN):
                                var chosen = this.popup_highlight
                                if chosen < 0:
                                    chosen = 0
                                if chosen >= count:
                                    chosen = count - 1
                                result = chosen
                                this.open_popup_id = 0ul
                                this.popup_rect = types_mod.Rect(
                                    x = 0.0,
                                    y = 0.0,
                                    width = 0.0,
                                    height = 0.0,
                                )
                                open_now = false
            else if (
                not this.popup_frame_open
                and this.focus_id == id
                and this.focus_visible
                and count > 0
            ):
                if (
                    ctx.input.key_pressed(input_mod.KEY_RETURN)
                    or ctx.input.key_pressed(input_mod.KEY_SPACE)
                    or ctx.input.key_pressed(input_mod.KEY_UP)
                    or ctx.input.key_pressed(input_mod.KEY_DOWN)
                ):
                    this.open_popup_id = id
                    this.popup_highlight = if has_selection: selected else: 0
                    open_now = true
        let item_height = height
        let popup_padding = this.theme.padding * 0.4
        let popup_height = float<-count * item_height + popup_padding * 2.0
        var popup_x = x
        var popup_y = y + height + 2.0
        if open_now and count > 0:
            let screen = this.viewport_rect(ctx)
            if screen.height > 0.0 and popup_y + popup_height > screen.y + screen.height:
                let above = y - popup_height - 2.0
                if above >= screen.y:
                    popup_y = above
                else:
                    let high = screen.y + screen.height - popup_height
                    if high > screen.y:
                        popup_y = high
            let popup_rect = types_mod.Rect(
                x = popup_x,
                y = popup_y,
                width = width,
                height = popup_height,
            )
            this.popup_rect = popup_rect
            if enabled and popup_rect.contains(this.mouse):
                let relative_y = this.mouse.y - (popup_y + popup_padding)
                if relative_y >= 0.0:
                    let hovered_index = int<-(relative_y / item_height)
                    if hovered_index >= 0 and hovered_index < count:
                        this.popup_highlight = hovered_index
                        if this.mouse_pressed:
                            result = hovered_index
                            this.open_popup_id = 0ul
                            this.popup_rect = types_mod.Rect(
                                x = 0.0,
                                y = 0.0,
                                width = 0.0,
                                height = 0.0,
                            )
                            open_now = false
                            this.active_id = 0ul
            if open_now:
                this.push_layers(
                    UI_POPUP_LAYER,
                    UI_POPUP_IMAGE_LAYER,
                    UI_POPUP_TEXT_LAYER,
                    UI_POPUP_DETAIL_LAYER,
                )
                let old_clip_depth = this.clip_depth
                if this.clip_depth > 0z:
                    ctx.clear_scissor()
                this.draw_rounded(
                    ctx,
                    popup_x + 1.0,
                    popup_y + 2.0,
                    width,
                    popup_height,
                    this.theme.radius + 2.0,
                    types_mod.rgba(4ub, 6ub, 5ub, 110ub),
                )
                this.draw_box(
                    ctx,
                    popup_x,
                    popup_y,
                    width,
                    popup_height,
                    this.theme.radius,
                    this.theme.panel,
                    this.theme.border_bright,
                    1.0,
                )
                var option_index: ptr_uint = 0
                let font = this.active_font(ctx)
                let size = this.theme.font_size
                let pad = this.theme.padding * 0.75
                while option_index < options.len:
                    let option_text = unsafe: read(options.data + option_index)
                    let row_y = popup_y + popup_padding + float<-option_index * item_height
                    let row_rect = types_mod.Rect(
                        x = popup_x,
                        y = row_y,
                        width = width,
                        height = item_height,
                    )
                    let row_hover = row_rect.contains(this.mouse)
                    let row_selected = int<-option_index == result or int<-option_index == selected
                    if row_hover or int<-option_index == this.popup_highlight:
                        this.draw_rounded(
                            ctx,
                            popup_x + 2.0,
                            row_y + 1.0,
                            if width > 4.0: width - 4.0 else: 0.0,
                            if item_height > 2.0: item_height - 2.0 else: 0.0,
                            this.theme.radius,
                            with_alpha(this.theme.panel_hover, 180ub),
                        )
                    let text_color = if row_selected: this.theme.accent else: this.theme.text
                    let metrics = font.measure(option_text, size)
                    let text_y = row_y + (item_height - metrics.height) * 0.5
                    this.draw_text_raw(
                        ctx,
                        option_text,
                        popup_x + pad,
                        text_y,
                        if width > pad * 2.0: width - pad * 2.0 else: 0.0,
                        size,
                        text_color,
                        text_mod.TextAlign.left,
                        false,
                        this.text_layer,
                    )
                    option_index += 1z
                if old_clip_depth > 0z:
                    ctx.set_scissor(this.clip_stack[old_clip_depth - 1z])
                this.pop_layers()
        let open_for_draw = this.open_popup_id == id
        var border = this.theme.border
        var fill = this.theme.input_bg
        if not enabled:
            fill = this.theme.disabled_bg
            border = this.theme.border
        else if open_for_draw or (this.focus_id == id and this.focus_visible):
            border = this.theme.accent
        else if over or this.hot_id == id:
            border = this.theme.border_bright
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            fill,
            border,
            1.0,
        )
        var display_text = placeholder
        if has_selection:
            display_text = unsafe: read(options.data + ptr_uint<-selected)
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let pad = this.theme.padding * 0.75
        let arrow = if open_for_draw: "^" else: "v"
        let arrow_metrics = font.measure(arrow, size)
        let text_color = if not enabled: this.theme.disabled_text else: if has_selection: this.theme.text else: this.theme.muted
        let metrics = font.measure(display_text, size)
        let text_y = y + (height - metrics.height) * 0.5
        let text_width = if width > pad * 2.0 + arrow_metrics.width + 6.0: width - pad * 2.0 - arrow_metrics.width - 6.0 else: 0.0
        this.draw_wrapped_clipped(
            ctx,
            display_text,
            x + pad,
            text_y,
            text_width,
            height,
            size,
            text_color,
            text_mod.TextAlign.left,
            false,
        )
        this.draw_text_raw(
            ctx,
            arrow,
            x + width - pad - arrow_metrics.width,
            y + (height - arrow_metrics.height) * 0.5,
            arrow_metrics.width + 1.0,
            size,
            if enabled: this.theme.muted else: this.theme.disabled_text,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return result

    public editable function menu_button(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        items: span[str],
        enabled: bool = true,
    ) -> int:
        let selected = this.combo(
            ctx,
            id_label,
            x,
            y,
            width,
            height,
            -1,
            items,
            enabled,
            label,
        )
        return selected

    public editable function scroll_begin(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        state: ref[ScrollState],
        content_height: float,
    ) -> types_mod.Rect:
        let viewport = types_mod.Rect(x = x, y = y, width = width, height = height)
        let content = if content_height > 0.0: content_height else: 0.0
        let max_offset = if content > height: content - height else: 0.0
        var offset = clampf(state.offset, 0.0, max_offset)
        let popup_blocked = this.popup_frame_open
        let scrollable = content > height and height > 0.0
        let over_view = not popup_blocked and this.pointer_in(viewport)
        if (
            scrollable
            and over_view
            and not this.wheel_consumed
            and ctx.input.wheel_y_delta() != 0.0
        ):
            offset = clampf(
                offset - ctx.input.wheel_y_delta() * UI_SCROLL_SPEED,
                0.0,
                max_offset,
            )
            this.wheel_consumed = true
        let gutter = if scrollable: UI_SCROLLBAR_WIDTH + 6.0 else: 0.0
        let content_width = if width > gutter: width - gutter else: width
        let track_rect = types_mod.Rect(
            x = x + width - UI_SCROLLBAR_WIDTH - 1.0,
            y = y + 2.0,
            width = UI_SCROLLBAR_WIDTH,
            height = if height > 4.0: height - 4.0 else: 0.0,
        )
        var thumb_rect = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
        let bar_id = mix_id(mix_id(this.id_seed, id_label), "scrollbar")
        if scrollable and track_rect.height > 0.0:
            let raw_thumb = track_rect.height * (height / content)
            let thumb_height = clampf(raw_thumb, 24.0, track_rect.height)
            let travel = track_rect.height - thumb_height
            if (
                not popup_blocked
                and this.active_id == bar_id
                and this.mouse_down
                and travel > 0.0
                and max_offset > 0.0
            ):
                let moved = this.mouse.y - this.scroll_drag_mouse
                offset = clampf(
                    this.scroll_drag_offset + moved * max_offset / travel,
                    0.0,
                    max_offset,
                )
            let track_hover = (
                not popup_blocked
                and track_rect.contains(this.mouse)
                and this.clip_contains(this.mouse)
            )
            let initial_fraction = if max_offset > 0.0: offset / max_offset else: 0.0
            let initial_thumb_y = track_rect.y + travel * initial_fraction
            let initial_thumb = types_mod.Rect(
                x = track_rect.x,
                y = initial_thumb_y,
                width = track_rect.width,
                height = thumb_height,
            )
            if (
                not popup_blocked
                and this.mouse_pressed
                and track_rect.contains(this.mouse)
                and this.clip_contains(this.mouse)
            ):
                this.active_id = bar_id
                this.scroll_drag_id = bar_id
                if initial_thumb.contains(this.mouse):
                    this.scroll_drag_offset = offset
                    this.scroll_drag_mouse = this.mouse.y
                else:
                    if travel > 0.0:
                        let centered = this.mouse.y - track_rect.y - thumb_height * 0.5
                        let ratio = clampf(centered / travel, 0.0, 1.0)
                        offset = max_offset * ratio
                    this.scroll_drag_offset = offset
                    this.scroll_drag_mouse = this.mouse.y
            if not this.mouse_down and this.active_id == bar_id:
                this.active_id = 0ul
                this.scroll_drag_id = 0ul
            let final_fraction = if max_offset > 0.0: offset / max_offset else: 0.0
            let thumb_y = track_rect.y + travel * final_fraction
            thumb_rect = types_mod.Rect(
                x = track_rect.x,
                y = thumb_y,
                width = track_rect.width,
                height = thumb_height,
            )
            this.draw_rounded_at(
                ctx,
                track_rect.x,
                track_rect.y,
                track_rect.width,
                track_rect.height,
                track_rect.width * 0.5,
                this.theme.track,
                this.detail_layer,
            )
            let active_scroll = this.active_id == bar_id or track_hover or this.hot_id == bar_id
            this.draw_rounded_at(
                ctx,
                thumb_rect.x,
                thumb_rect.y,
                thumb_rect.width,
                thumb_rect.height,
                thumb_rect.width * 0.5,
                if active_scroll: this.theme.accent else: this.theme.border_bright,
                this.detail_layer,
            )
        state.offset = offset
        if this.scroll_depth < UI_SCROLL_STACK_CAPACITY:
            this.scroll_stack[this.scroll_depth] = ScrollFrame(
                viewport = viewport,
                content_height = content,
                track = track_rect,
                thumb = thumb_rect,
                track_width = gutter,
            )
            this.scroll_depth += 1z
        this.push_clip(
            ctx,
            types_mod.Rect(x = x, y = y, width = content_width, height = height),
        )
        return types_mod.Rect(
            x = x,
            y = y - offset,
            width = content_width,
            height = content,
        )

    public editable function scroll_end(ctx: ref[context_mod.EngineContext]) -> void:
        if this.scroll_depth > 0z:
            this.scroll_depth -= 1z
        this.pop_clip(ctx)

    public editable function modal_begin(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        x: float,
        y: float,
        width: float,
        height: float,
        close_on_backdrop: bool = true,
    ) -> ModalFrame:
        this.push_layers(
            UI_POPUP_LAYER,
            UI_POPUP_IMAGE_LAYER,
            UI_POPUP_TEXT_LAYER,
            UI_POPUP_DETAIL_LAYER,
        )
        let screen = this.viewport_rect(ctx)
        this.draw_rect_direct(
            ctx,
            screen.x,
            screen.y,
            screen.width,
            screen.height,
            this.theme.overlay,
            UI_MODAL_LAYER,
        )
        let content = this.card(
            ctx,
            x,
            y,
            width,
            height,
            title,
            this.theme.accent,
        )
        var close_requested = false
        let panel_rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if close_on_backdrop and this.mouse_pressed and not panel_rect.contains(this.mouse):
            if not this.popup_frame_open:
                close_requested = true
        if ctx.input.key_pressed(input_mod.KEY_ESCAPE) and not this.popup_frame_open:
            close_requested = true
        let close_size = if height > 36.0 and width > 36.0: 24.0 else: 0.0
        if close_size > 0.0:
            let button_x = x + width - close_size - this.theme.padding * 0.6
            let button_y = y + (this.theme.small_size + 16.0 - close_size) * 0.5
            this.push_id(id_label)
            let clicked = this.button(
                ctx,
                "x",
                button_x,
                button_y,
                close_size,
                close_size,
                true,
                ButtonKind.ghost,
            )
            this.pop_id()
            if clicked:
                close_requested = true
        return ModalFrame(content = content, close_requested = close_requested)

    public editable function modal_end(ctx: ref[context_mod.EngineContext]) -> void:
        let _ = ctx
        this.pop_layers()

    public editable function swatch(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        color: types_mod.Color,
        selected: bool = false,
    ) -> void:
        let border = if selected: this.theme.accent else: this.theme.border_bright
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            color,
            border,
            if selected: 2.0 else: 1.0,
        )

    public editable function color_picker(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        color: types_mod.Color,
        enabled: bool = true,
    ) -> types_mod.Color:
        let row_h = if height > 0.0: height / 4.0 else: this.theme.slider_height
        let label_w = 18.0
        let slider_w = if width > label_w: width - label_w else: 0.0
        let offset_y = if row_h > this.theme.slider_height: (row_h - this.theme.slider_height) * 0.5 else: 0.0
        let font = this.active_font(ctx)
        let size = this.theme.small_size
        let line_h = font.line_height(size)
        var red = float<-color.r
        var green = float<-color.g
        var blue = float<-color.b
        var alpha = float<-color.a
        this.push_id(id_label)
        this.draw_text_raw(
            ctx,
            "R",
            x,
            y + (row_h - line_h) * 0.5,
            label_w,
            size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        red = this.slider(
            ctx,
            "r",
            x + label_w,
            y + offset_y,
            slider_w,
            red,
            0.0,
            255.0,
            enabled,
        )
        let row2_y = y + row_h
        this.draw_text_raw(
            ctx,
            "G",
            x,
            row2_y + (row_h - line_h) * 0.5,
            label_w,
            size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        green = this.slider(
            ctx,
            "g",
            x + label_w,
            row2_y + offset_y,
            slider_w,
            green,
            0.0,
            255.0,
            enabled,
        )
        let row3_y = y + row_h * 2.0
        this.draw_text_raw(
            ctx,
            "B",
            x,
            row3_y + (row_h - line_h) * 0.5,
            label_w,
            size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        blue = this.slider(
            ctx,
            "b",
            x + label_w,
            row3_y + offset_y,
            slider_w,
            blue,
            0.0,
            255.0,
            enabled,
        )
        let row4_y = y + row_h * 3.0
        this.draw_text_raw(
            ctx,
            "A",
            x,
            row4_y + (row_h - line_h) * 0.5,
            label_w,
            size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        alpha = this.slider(
            ctx,
            "a",
            x + label_w,
            row4_y + offset_y,
            slider_w,
            alpha,
            0.0,
            255.0,
            enabled,
        )
        this.pop_id()
        return types_mod.rgba(
            ubyte<-(clampf(red, 0.0, 255.0) + 0.5),
            ubyte<-(clampf(green, 0.0, 255.0) + 0.5),
            ubyte<-(clampf(blue, 0.0, 255.0) + 0.5),
            ubyte<-(clampf(alpha, 0.0, 255.0) + 0.5),
        )

    editable function number_field(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        value: float,
        minimum: float,
        maximum: float,
        is_int: bool,
        step: float,
        enabled: bool,
    ) -> float:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let mouse_allowed = enabled and not popup_blocked
        let over = mouse_allowed and this.pointer_in(rect)
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let padding = this.theme.padding * 0.75
        let inner = types_mod.Rect(
            x = x + padding,
            y = y + 2.0,
            width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            height = if height > 4.0: height - 4.0 else: height,
        )
        if over:
            this.hot_id = id
        var result = clampf(value, minimum, maximum)
        var editing = enabled and this.number_edit_id == id
        if enabled and over and this.mouse_pressed:
            this.focus_id = id
            this.focus_visible = false
            if this.number_edit_id != id:
                this.number_edit_id = id
                this.number_scroll = 0.0
                if is_int:
                    let whole = round_int(result)
                    this.number_buffer.assign_format(f"#{whole}")
                else:
                    this.number_buffer.assign_format(f"#{result:.2}")
                this.number_cursor = this.number_buffer.len()
                this.number_anchor = this.number_cursor
                this.start_text_input(ctx)
            let target_x = this.mouse.x - inner.x + this.number_scroll
            let click_pos = cursor_from_x(
                font,
                this.number_buffer.as_str(),
                size,
                target_x,
            )
            this.number_cursor = click_pos
            this.number_anchor = click_pos
            editing = true
        else if editing and (not enabled or not mouse_allowed):
            this.number_edit_id = 0ul
            this.number_cursor = 0z
            this.number_anchor = 0z
            this.stop_text_input(ctx)
            editing = false
        else if (
            editing
            and this.focus_id != id
            and not (over and this.mouse_pressed)
        ):
            result = parse_numeric_buffer(
                this.number_buffer.as_str(),
                is_int,
                minimum,
                maximum,
                result,
            )
            this.number_edit_id = 0ul
            this.number_cursor = 0z
            this.number_anchor = 0z
            this.stop_text_input(ctx)
            editing = false
        if editing:
            if this.number_cursor > this.number_buffer.len():
                this.number_cursor = this.number_buffer.len()
            if this.number_anchor > this.number_buffer.len():
                this.number_anchor = this.number_buffer.len()
            let enter = ctx.input.key_pressed(input_mod.KEY_RETURN)
            let escape = ctx.input.key_pressed(input_mod.KEY_ESCAPE)
            if escape:
                this.number_edit_id = 0ul
                this.number_cursor = 0z
                this.number_anchor = 0z
                this.stop_text_input(ctx)
                editing = false
            else if enter:
                result = parse_numeric_buffer(
                    this.number_buffer.as_str(),
                    is_int,
                    minimum,
                    maximum,
                    result,
                )
                this.number_edit_id = 0ul
                this.number_cursor = 0z
                this.number_anchor = 0z
                this.stop_text_input(ctx)
                editing = false
            else:
                var bounds = selection_bounds(this.number_cursor, this.number_anchor)
                var sel_start = bounds.start
                var sel_end = bounds.end
                if this.ctrl_down and ctx.input.key_pressed(input_mod.KEY_A):
                    this.number_anchor = 0z
                    this.number_cursor = this.number_buffer.len()
                    bounds = selection_bounds(this.number_cursor, this.number_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                if ctx.input.key_pressed(input_mod.KEY_BACKSPACE):
                    if sel_end > sel_start:
                        buffer_remove_range(ref_of(this.number_buffer), sel_start, sel_end - sel_start)
                        this.number_cursor = sel_start
                        this.number_anchor = sel_start
                    else if this.number_cursor > 0z:
                        let previous = utf8_prev_boundary(
                            this.number_buffer.as_str(),
                            this.number_cursor,
                        )
                        if previous < this.number_cursor:
                            buffer_remove_range(
                                ref_of(this.number_buffer),
                                previous,
                                this.number_cursor - previous,
                            )
                            this.number_cursor = previous
                            this.number_anchor = previous
                if ctx.input.key_pressed(input_mod.KEY_DELETE):
                    bounds = selection_bounds(this.number_cursor, this.number_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                    if sel_end > sel_start:
                        buffer_remove_range(ref_of(this.number_buffer), sel_start, sel_end - sel_start)
                        this.number_cursor = sel_start
                        this.number_anchor = sel_start
                    else if this.number_cursor < this.number_buffer.len():
                        let next_pos = utf8_next_boundary(
                            this.number_buffer.as_str(),
                            this.number_cursor,
                        )
                        if next_pos > this.number_cursor:
                            buffer_remove_range(
                                ref_of(this.number_buffer),
                                this.number_cursor,
                                next_pos - this.number_cursor,
                            )
                            this.number_anchor = this.number_cursor
                if ctx.input.key_pressed(input_mod.KEY_LEFT):
                    bounds = selection_bounds(this.number_cursor, this.number_anchor)
                    if not this.shift_down and bounds.end > bounds.start:
                        this.number_cursor = bounds.start
                        this.number_anchor = bounds.start
                    else:
                        let previous = utf8_prev_boundary(
                            this.number_buffer.as_str(),
                            this.number_cursor,
                        )
                        this.number_cursor = previous
                        if not this.shift_down:
                            this.number_anchor = previous
                if ctx.input.key_pressed(input_mod.KEY_RIGHT):
                    bounds = selection_bounds(this.number_cursor, this.number_anchor)
                    if not this.shift_down and bounds.end > bounds.start:
                        this.number_cursor = bounds.end
                        this.number_anchor = bounds.end
                    else:
                        let next_pos = utf8_next_boundary(
                            this.number_buffer.as_str(),
                            this.number_cursor,
                        )
                        this.number_cursor = next_pos
                        if not this.shift_down:
                            this.number_anchor = next_pos
                if ctx.input.key_pressed(input_mod.KEY_HOME):
                    this.number_cursor = 0z
                    if not this.shift_down:
                        this.number_anchor = 0z
                if ctx.input.key_pressed(input_mod.KEY_END):
                    this.number_cursor = this.number_buffer.len()
                    if not this.shift_down:
                        this.number_anchor = this.number_cursor
                let typed = ctx.input.text_input.as_str()
                if typed.len > 0:
                    let current = this.number_buffer.as_str()
                    let typed_bounds = selection_bounds(this.number_cursor, this.number_anchor)
                    var accepted: str_buffer[64]
                    var typed_index: ptr_uint = 0
                    while typed_index < typed.len:
                        let decoded = encoding.decode_utf8_codepoint(typed, typed_index)
                        match decoded:
                            Option.some as payload:
                                let codepoint = payload.value
                                let length = encoding.utf8_codepoint_length(
                                    typed.byte_at(typed_index),
                                )
                                let advance = if length == 0: 1z else: length
                                if codepoint >= 48u and codepoint <= 57u:
                                    if accepted.len() < accepted.capacity():
                                        accepted.append(typed.slice(typed_index, advance))
                                else if (
                                    (codepoint == 45u or codepoint == 43u)
                                    and typed_bounds.start == 0z
                                    and not buffer_contains_sign_outside(
                                        current,
                                        typed_bounds.start,
                                        typed_bounds.end,
                                    )
                                ):
                                    if accepted.len() < accepted.capacity():
                                        accepted.append(typed.slice(typed_index, advance))
                                else if (
                                    (codepoint == 46u or codepoint == 44u)
                                    and not is_int
                                    and not buffer_contains_dot_outside(
                                        current,
                                        typed_bounds.start,
                                        typed_bounds.end,
                                    )
                                ):
                                    if accepted.len() < accepted.capacity():
                                        accepted.append(".")
                                typed_index += advance
                            Option.none:
                                typed_index += 1
                    if accepted.len() > 0:
                        if typed_bounds.end > typed_bounds.start:
                            buffer_remove_range(
                                ref_of(this.number_buffer),
                                typed_bounds.start,
                                typed_bounds.end - typed_bounds.start,
                            )
                            this.number_cursor = typed_bounds.start
                            this.number_anchor = typed_bounds.start
                        buffer_insert(
                            ref_of(this.number_buffer),
                            this.number_cursor,
                            accepted.as_str(),
                        )
                        this.number_cursor += accepted.len()
                        this.number_anchor = this.number_cursor
        else if (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.focus_visible
        ):
            if ctx.input.key_pressed(input_mod.KEY_LEFT) or ctx.input.key_pressed(input_mod.KEY_DOWN):
                result = clampf(result - step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_RIGHT) or ctx.input.key_pressed(input_mod.KEY_UP):
                result = clampf(result + step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_HOME):
                result = minimum
            if ctx.input.key_pressed(input_mod.KEY_END):
                result = maximum
            if (
                ctx.input.key_pressed(input_mod.KEY_RETURN)
                or ctx.input.key_pressed(input_mod.KEY_SPACE)
            ):
                this.number_edit_id = id
                this.number_scroll = 0.0
                if is_int:
                    let whole = round_int(result)
                    this.number_buffer.assign_format(f"#{whole}")
                else:
                    this.number_buffer.assign_format(f"#{result:.2}")
                this.number_cursor = this.number_buffer.len()
                this.number_anchor = this.number_cursor
                this.start_text_input(ctx)
                editing = true
        if (
            not editing
            and over
            and enabled
            and not this.wheel_consumed
            and ctx.input.wheel_y_delta() != 0.0
        ):
            result = clampf(
                result + ctx.input.wheel_y_delta() * step,
                minimum,
                maximum,
            )
            this.wheel_consumed = true
        var formatted: str_buffer[64]
        if is_int:
            let whole_value = round_int(result)
            formatted.assign_format(f"#{whole_value}")
        else:
            formatted.assign_format(f"#{result:.2}")
        let focused = editing or (this.focus_id == id and this.focus_visible)
        var fill = if enabled: this.theme.input_bg else: this.theme.disabled_bg
        var border = if not enabled: this.theme.border else: if focused: this.theme.accent else: if over: this.theme.border_bright else: this.theme.border
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            fill,
            border,
            1.0,
        )
        if inner.width > 0.0 and inner.height > 0.0:
            this.push_clip(ctx, inner)
            let line_h = font.line_height(size)
            let text_y = y + (height - line_h) * 0.5
            if editing:
                let display = this.number_buffer.as_str()
                let bounds = selection_bounds(this.number_cursor, this.number_anchor)
                var cursor_px: float = 0.0
                var full_width: float = 0.0
                if display.len > 0:
                    full_width = font.measure(display, size).width
                    if this.number_cursor > 0:
                        cursor_px = font.measure(
                            display.slice(0, this.number_cursor),
                            size,
                        ).width
                let available_width = if inner.width > 2.0: inner.width - 2.0 else: 0.0
                if cursor_px - this.number_scroll > available_width:
                    this.number_scroll = cursor_px - available_width
                if cursor_px - this.number_scroll < 0.0:
                    this.number_scroll = cursor_px
                let maximum_scroll = if full_width > available_width: full_width - available_width else: 0.0
                if this.number_scroll > maximum_scroll:
                    this.number_scroll = maximum_scroll
                if this.number_scroll < 0.0:
                    this.number_scroll = 0.0
                if bounds.end > bounds.start:
                    let first_px = font.measure(display.slice(0, bounds.start), size).width
                    let second_px = font.measure(
                        display.slice(bounds.start, bounds.end - bounds.start),
                        size,
                    ).width
                    this.draw_rect_direct(
                        ctx,
                        inner.x + first_px - this.number_scroll,
                        y + 4.0,
                        second_px,
                        if height > 8.0: height - 8.0 else: 0.0,
                        this.theme.selection,
                        this.shape_layer,
                    )
                let text_width = if full_width > available_width: full_width + 8.0 else: available_width + 8.0
                this.draw_text_raw(
                    ctx,
                    display,
                    inner.x - this.number_scroll,
                    text_y,
                    text_width,
                    size,
                    this.theme.text,
                    text_mod.TextAlign.left,
                    false,
                    this.text_layer,
                )
                var caret = batch2d_mod.LineDesc.create()
                caret.from = vec2(
                    x = inner.x + cursor_px - this.number_scroll,
                    y = y + 4.0,
                )
                caret.to = vec2(
                    x = inner.x + cursor_px - this.number_scroll,
                    y = y + height - 4.0,
                )
                caret.thickness = 1.5
                caret.color = this.theme.accent
                caret.layer = this.detail_layer
                caret.order = this.next_draw_order()
                ctx.draw_line(caret)
            else:
                this.draw_text_raw(
                    ctx,
                    formatted.as_str(),
                    inner.x,
                    text_y,
                    inner.width,
                    size,
                    if enabled: this.theme.text else: this.theme.disabled_text,
                    text_mod.TextAlign.center,
                    false,
                    this.text_layer,
                )
            this.pop_clip(ctx)
        if (
            this.focus_visible
            and this.focus_id == id
            and enabled
            and not editing
        ):
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return clampf(result, minimum, maximum)

    public editable function value_box_int(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        value: int,
        minimum: int,
        maximum: int,
        enabled: bool = true,
    ) -> int:
        let result = this.number_field(
            ctx,
            id_label,
            x,
            y,
            width,
            height,
            float<-value,
            float<-minimum,
            float<-maximum,
            true,
            1.0,
            enabled,
        )
        let rounded = round_int(result)
        if rounded < minimum:
            return minimum
        if rounded > maximum:
            return maximum
        return rounded

    public editable function value_box_float(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        value: float,
        minimum: float,
        maximum: float,
        enabled: bool = true,
        step: float = 0.1,
    ) -> float:
        let actual_step = if step > 0.0: step else: 0.1
        return this.number_field(
            ctx,
            id_label,
            x,
            y,
            width,
            height,
            value,
            minimum,
            maximum,
            false,
            actual_step,
            enabled,
        )

    public editable function spinner(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        value: int,
        minimum: int,
        maximum: int,
        step: int = 1,
        enabled: bool = true,
    ) -> int:
        let actual_step = if step > 0: step else: 1
        let button_w = if height > 20.0: height else: 20.0
        var result = value
        if result < minimum:
            result = minimum
        if result > maximum:
            result = maximum
        this.push_id(id_label)
        if this.button(
            ctx,
            "-",
            x,
            y,
            button_w,
            height,
            enabled,
            ButtonKind.normal,
        ):
            result = result - actual_step
            if result < minimum:
                result = minimum
        let field_x = x + button_w + 2.0
        let field_w = width - button_w * 2.0 - 4.0
        if field_w > 0.0:
            result = this.value_box_int(
                ctx,
                "value",
                field_x,
                y,
                field_w,
                height,
                result,
                minimum,
                maximum,
                enabled,
            )
        if this.button(
            ctx,
            "+",
            x + width - button_w,
            y,
            button_w,
            height,
            enabled,
            ButtonKind.normal,
        ):
            result = result + actual_step
            if result > maximum:
                result = maximum
        this.pop_id()
        return result

    public editable function drag_float(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        value: float,
        minimum: float,
        maximum: float,
        enabled: bool = true,
        speed: float = 0.1,
    ) -> float:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let over = enabled and not popup_blocked and this.pointer_in(rect)
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.active_id = id
            this.focus_id = id
            this.focus_visible = false
            this.drag_start_value = clampf(value, minimum, maximum)
            this.drag_start_mouse = this.mouse.x
        if this.active_id == id and this.mouse_released:
            this.active_id = 0ul
        var result = clampf(value, minimum, maximum)
        let actual_speed = if speed > 0.0: speed else: 0.01
        if (
            enabled
            and this.active_id == id
            and this.mouse_down
        ):
            result = clampf(
                this.drag_start_value + (this.mouse.x - this.drag_start_mouse) * actual_speed,
                minimum,
                maximum,
            )
        else if (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.focus_visible
        ):
            let keyboard_step = actual_speed * 10.0
            if ctx.input.key_pressed(input_mod.KEY_LEFT) or ctx.input.key_pressed(input_mod.KEY_DOWN):
                result = clampf(result - keyboard_step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_RIGHT) or ctx.input.key_pressed(input_mod.KEY_UP):
                result = clampf(result + keyboard_step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_HOME):
                result = minimum
            if ctx.input.key_pressed(input_mod.KEY_END):
                result = maximum
        if (
            over
            and enabled
            and not popup_blocked
            and this.active_id != id
            and not this.wheel_consumed
            and ctx.input.wheel_y_delta() != 0.0
        ):
            result = clampf(
                result + ctx.input.wheel_y_delta() * actual_speed * 10.0,
                minimum,
                maximum,
            )
            this.wheel_consumed = true
        let focused = this.active_id == id or (this.focus_id == id and this.focus_visible)
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            if enabled: this.theme.input_bg else: this.theme.disabled_bg,
            if not enabled: this.theme.border else: if focused: this.theme.accent else: if over: this.theme.border_bright else: this.theme.border,
            1.0,
        )
        var formatted: str_buffer[64]
        formatted.assign_format(f"#{result:.2}")
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let padding = this.theme.padding * 0.75
        let line_h = font.line_height(size)
        this.draw_wrapped_clipped(
            ctx,
            formatted.as_str(),
            x + padding,
            y + (height - line_h) * 0.5,
            if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            height,
            size,
            if enabled: this.theme.text else: this.theme.disabled_text,
            text_mod.TextAlign.center,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return result

    public editable function slider_int(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        value: int,
        minimum: int,
        maximum: int,
        enabled: bool = true,
    ) -> int:
        let result = this.slider(
            ctx,
            id_label,
            x,
            y,
            width,
            float<-value,
            float<-minimum,
            float<-maximum,
            enabled,
        )
        let rounded = round_int(result)
        if rounded < minimum:
            return minimum
        if rounded > maximum:
            return maximum
        return rounded

    public editable function label_button(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 150ub),
            )
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let metrics = font.measure(label, size)
        let text_color = if not enabled: this.theme.disabled_text else: if hovered: this.theme.text else: this.theme.accent
        this.draw_wrapped_clipped(
            ctx,
            label,
            x + 6.0,
            y + (height - metrics.height) * 0.5,
            if width > 12.0: width - 12.0 else: 0.0,
            height,
            size,
            text_color,
            text_mod.TextAlign.center,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x + 6.0,
                y + height - 2.0,
                if width > 12.0: width - 12.0 else: 0.0,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return clicked

    public editable function invisible_button(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return clicked

    public editable function group_box(
        ctx: ref[context_mod.EngineContext],
        title: str,
        x: float,
        y: float,
        width: float,
        height: float,
    ) -> types_mod.Rect:
        let radius = this.theme.radius + 1.0
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            radius,
            this.theme.panel,
            this.theme.border,
            1.0,
        )
        let padding = this.theme.padding
        if title.len == 0:
            return types_mod.Rect(
                x = x + padding,
                y = y + padding,
                width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
                height = if height > padding * 2.0: height - padding * 2.0 else: 0.0,
            )
        let title_size = this.theme.small_size
        let header_h = title_size + 12.0
        this.draw_wrapped_clipped(
            ctx,
            title,
            x + padding,
            y + 5.0,
            if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            title_size + 4.0,
            title_size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        this.draw_rect_direct(
            ctx,
            x + padding,
            y + header_h - 4.0,
            if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            1.0,
            this.theme.border,
            this.detail_layer,
        )
        return types_mod.Rect(
            x = x + padding,
            y = y + header_h + 2.0,
            width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            height = if height > header_h + 2.0 + padding: height - header_h - 2.0 - padding else: 0.0,
        )

    public editable function tab_bar(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        labels: span[str],
        active: int,
        enabled: bool = true,
    ) -> int:
        let count = int<-labels.len
        if count <= 0:
            return active
        var result = active
        let gap = 4.0
        let tab_width = (width - gap * float<-(count - 1)) / float<-count
        this.push_id(id_label)
        var index: ptr_uint = 0
        var tab_x = x
        while index < labels.len:
            let tab_label = unsafe: read(labels.data + index)
            if this.tab(
                ctx,
                tab_label,
                tab_x,
                y,
                tab_width,
                height,
                int<-index == active,
                enabled,
            ):
                result = int<-index
            tab_x += tab_width + gap
            index += 1z
        this.pop_id()
        return result

    public editable function status_bar(
        ctx: ref[context_mod.EngineContext],
        left: str,
        right: str,
        x: float,
        y: float,
        width: float,
        height: float = 24.0,
    ) -> void:
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            3.0,
            this.theme.panel_alt,
            this.theme.border,
            1.0,
        )
        let size = this.theme.small_size
        let font = this.active_font(ctx)
        let line_h = font.line_height(size)
        let text_y = y + (height - line_h) * 0.5
        let right_width = if width > 20.0: width * 0.42 else: width * 0.5
        let left_width = if width - right_width - 16.0 > 0.0: width - right_width - 16.0 else: 0.0
        this.draw_wrapped_clipped(
            ctx,
            left,
            x + 8.0,
            text_y,
            left_width,
            height,
            size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        if right.len > 0:
            this.draw_wrapped_clipped(
                ctx,
                right,
                x + width - right_width - 8.0,
                text_y,
                right_width,
                height,
                size,
                this.theme.muted,
                text_mod.TextAlign.right,
                false,
            )

    public editable function collapsing_header(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        x: float,
        y: float,
        width: float,
        open: bool,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(id_label)
        let height = this.theme.control_height
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 150ub),
            )
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let arrow = if open: "v" else: ">"
        let arrow_size = this.theme.small_size
        let arrow_metrics = font.measure(arrow, arrow_size)
        this.draw_text_raw(
            ctx,
            arrow,
            x + 4.0,
            y + (height - arrow_metrics.height) * 0.5,
            16.0,
            arrow_size,
            if enabled: this.theme.muted else: this.theme.disabled_text,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        let metrics = font.measure(title, size)
        this.draw_wrapped_clipped(
            ctx,
            title,
            x + 22.0,
            y + (height - metrics.height) * 0.5,
            if width > 28.0: width - 28.0 else: 0.0,
            height,
            size,
            if not enabled: this.theme.disabled_text else: if open: this.theme.text else: this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        if clicked and enabled:
            return not open
        return open

    public editable function tree_node(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        x: float,
        y: float,
        width: float,
        open: bool,
        depth: int = 0,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(id_label)
        let indent = float<-(if depth > 0: depth else: 0) * 14.0
        let height = 22.0
        let node_x = x + indent
        let node_width = if width > indent: width - indent else: 0.0
        let rect = types_mod.Rect(x = node_x, y = y, width = node_width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if hovered:
            this.draw_rounded(
                ctx,
                node_x,
                y,
                node_width,
                height,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 130ub),
            )
        let font = this.active_font(ctx)
        let arrow = if open: "v" else: ">"
        let arrow_size = this.theme.small_size
        let arrow_metrics = font.measure(arrow, arrow_size)
        this.draw_text_raw(
            ctx,
            arrow,
            node_x + 2.0,
            y + (height - arrow_metrics.height) * 0.5,
            14.0,
            arrow_size,
            this.theme.muted,
            text_mod.TextAlign.left,
            false,
            this.text_layer,
        )
        let size = this.theme.small_size
        let metrics = font.measure(title, size)
        this.draw_wrapped_clipped(
            ctx,
            title,
            node_x + 18.0,
            y + (height - metrics.height) * 0.5,
            if node_width > 24.0: node_width - 24.0 else: 0.0,
            height,
            size,
            if not enabled: this.theme.disabled_text else: if open: this.theme.text else: this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                node_x,
                y + height - 2.0,
                node_width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        if clicked and enabled:
            return not open
        return open

    public editable function list_view(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        selected: int,
        items: span[str],
        scroll: ref[ScrollState],
        enabled: bool = true,
        row_height: float = 24.0,
    ) -> int:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let count = int<-items.len
        let row_h = if row_height > 0.0: row_height else: 24.0
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let over_box = enabled and not popup_blocked and this.pointer_in(rect)
        if over_box and this.mouse_pressed:
            this.focus_id = id
            this.focus_visible = false
        var result = selected
        if result < -1:
            result = -1
        let padding = 2.0
        let scroll_height = if height > padding * 2.0: height - padding * 2.0 else: 0.0
        let scroll_width = if width > padding * 2.0: width - padding * 2.0 else: 0.0
        let visible_rows = if row_h > 0.0 and scroll_height > 0.0: int<-(scroll_height / row_h) else: 1
        let page_rows = if visible_rows > 0: visible_rows else: 1
        let keyboard_focus = (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.focus_visible
        )
        if keyboard_focus and count > 0:
            if ctx.input.key_pressed(input_mod.KEY_DOWN):
                if result < 0:
                    result = 0
                else if result + 1 < count:
                    result += 1
            if ctx.input.key_pressed(input_mod.KEY_UP):
                if result < 0:
                    result = count - 1
                else if result > 0:
                    result -= 1
            if ctx.input.key_pressed(input_mod.KEY_PAGEUP):
                result -= page_rows
            if ctx.input.key_pressed(input_mod.KEY_PAGEDOWN):
                result += page_rows
            if ctx.input.key_pressed(input_mod.KEY_HOME):
                result = 0
            if ctx.input.key_pressed(input_mod.KEY_END):
                result = count - 1
            if result >= count:
                result = count - 1
            if (
                result < 0
                and (ctx.input.key_pressed(input_mod.KEY_PAGEUP) or ctx.input.key_pressed(input_mod.KEY_PAGEDOWN))
            ):
                result = 0
        if result >= 0 and result < count and row_h > 0.0 and scroll_height > 0.0:
            let row_top = float<-result * row_h
            let row_bottom = row_top + row_h
            if row_top < scroll.offset:
                scroll.offset = row_top
            if row_bottom > scroll.offset + scroll_height:
                scroll.offset = row_bottom - scroll_height
        let content_height = float<-count * row_h + 4.0
        let maximum_offset = if content_height > scroll_height: content_height - scroll_height else: 0.0
        if scroll.offset < 0.0:
            scroll.offset = 0.0
        if scroll.offset > maximum_offset:
            scroll.offset = maximum_offset
        let focused = this.focus_id == id and this.focus_visible
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            if enabled: this.theme.input_bg else: this.theme.disabled_bg,
            if focused: this.theme.accent else: this.theme.border,
            1.0,
        )
        let content = this.scroll_begin(
            ctx,
            id_label,
            x + padding,
            y + padding,
            scroll_width,
            scroll_height,
            scroll,
            content_height,
        )
        var clicked_index: int = -1
        var index: ptr_uint = 0
        while index < items.len:
            let item_label = unsafe: read(items.data + index)
            let row_y = content.y + 2.0 + float<-index * row_h
            let row_rect = types_mod.Rect(
                x = content.x,
                y = row_y,
                width = content.width,
                height = if row_h > 1.0: row_h - 1.0 else: row_h,
            )
            let in_view = row_rect.y + row_rect.height >= y + padding and row_rect.y <= y + height - padding
            if in_view:
                let hovered = enabled and not popup_blocked and this.pointer_in(row_rect)
                if hovered and this.mouse_pressed:
                    this.focus_id = id
                    this.focus_visible = false
                    this.active_id = id
                if hovered and this.active_id == id and this.mouse_released:
                    clicked_index = int<-index
                    this.active_id = 0ul
                if int<-index == result:
                    this.draw_rounded(
                        ctx,
                        row_rect.x,
                        row_rect.y,
                        row_rect.width,
                        row_rect.height,
                        this.theme.radius,
                        mix_color(this.theme.panel, this.theme.accent, 0.18),
                    )
                    this.draw_rect_direct(
                        ctx,
                        row_rect.x,
                        row_rect.y + 3.0,
                        3.0,
                        if row_rect.height > 6.0: row_rect.height - 6.0 else: 0.0,
                        this.theme.accent,
                        this.detail_layer,
                    )
                else if hovered:
                    this.draw_rounded(
                        ctx,
                        row_rect.x,
                        row_rect.y,
                        row_rect.width,
                        row_rect.height,
                        this.theme.radius,
                        with_alpha(this.theme.panel_hover, 160ub),
                    )
                let font = this.active_font(ctx)
                let size = this.theme.font_size
                let metrics = font.measure(item_label, size)
                this.draw_wrapped_clipped(
                    ctx,
                    item_label,
                    row_rect.x + 9.0,
                    row_rect.y + (row_rect.height - metrics.height) * 0.5,
                    if row_rect.width > 18.0: row_rect.width - 18.0 else: 0.0,
                    row_rect.height,
                    size,
                    if not enabled: this.theme.disabled_text else: if int<-index == result: this.theme.text else: this.theme.muted,
                    text_mod.TextAlign.left,
                    false,
                )
            index += 1z
        if this.active_id == id and this.mouse_released:
            this.active_id = 0ul
        this.scroll_end(ctx)
        if clicked_index >= 0:
            result = clicked_index
        return result

    public editable function grid(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        columns: int,
        rows: int,
        selected: int = -1,
        enabled: bool = true,
        gap: float = 2.0,
    ) -> int:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if enabled:
            this.register_focus(id)
        if columns <= 0 or rows <= 0:
            return selected
        let actual_gap = if gap > 0.0: gap else: 0.0
        let cell_w = (width - actual_gap * float<-(columns - 1)) / float<-columns
        let cell_h = (height - actual_gap * float<-(rows - 1)) / float<-rows
        let popup_blocked = this.popup_frame_open
        let over_box = enabled and not popup_blocked and this.pointer_in(rect)
        if over_box and this.mouse_pressed and this.focus_id != id:
            this.focus_id = id
            this.focus_visible = false
        var hovered_index: int = -1
        if over_box and cell_w > 0.0 and cell_h > 0.0:
            let local_x = this.mouse.x - x
            let local_y = this.mouse.y - y
            let column = int<-(local_x / (cell_w + actual_gap))
            let row = int<-(local_y / (cell_h + actual_gap))
            if column >= 0 and column < columns and row >= 0 and row < rows:
                let within_x = local_x - float<-column * (cell_w + actual_gap)
                let within_y = local_y - float<-row * (cell_h + actual_gap)
                if within_x <= cell_w and within_y <= cell_h:
                    hovered_index = row * columns + column
        var result = selected
        let keyboard_focus = (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.focus_visible
        )
        if keyboard_focus:
            var current = if result >= 0 and result < columns * rows: result else: 0
            var column = current % columns
            var row = current / columns
            var moved = false
            if ctx.input.key_pressed(input_mod.KEY_LEFT) and column > 0:
                column -= 1
                moved = true
            if ctx.input.key_pressed(input_mod.KEY_RIGHT) and column + 1 < columns:
                column += 1
                moved = true
            if ctx.input.key_pressed(input_mod.KEY_UP) and row > 0:
                row -= 1
                moved = true
            if ctx.input.key_pressed(input_mod.KEY_DOWN) and row + 1 < rows:
                row += 1
                moved = true
            if ctx.input.key_pressed(input_mod.KEY_HOME):
                column = 0
                row = 0
                moved = true
            if ctx.input.key_pressed(input_mod.KEY_END):
                column = columns - 1
                row = rows - 1
                moved = true
            if moved:
                result = row * columns + column
        if enabled and not popup_blocked and over_box and this.mouse_pressed and hovered_index >= 0:
            this.focus_id = id
            this.focus_visible = false
            this.active_id = id
        if this.active_id == id and this.mouse_released:
            if enabled and not popup_blocked and hovered_index >= 0:
                result = hovered_index
            this.active_id = 0ul
        if cell_w > 0.0 and cell_h > 0.0:
            var row_index: int = 0
            while row_index < rows:
                var column_index: int = 0
                while column_index < columns:
                    let cell_index = row_index * columns + column_index
                    let cell_x = x + float<-column_index * (cell_w + actual_gap)
                    let cell_y = y + float<-row_index * (cell_h + actual_gap)
                    let is_selected = cell_index == result
                    let is_hover = enabled and cell_index == hovered_index
                    var fill = this.theme.panel_alt
                    if is_selected:
                        fill = mix_color(this.theme.panel_alt, this.theme.accent, 0.22)
                    else if is_hover:
                        fill = this.theme.panel_hover
                    if is_selected:
                        this.draw_box(
                            ctx,
                            cell_x,
                            cell_y,
                            cell_w,
                            cell_h,
                            this.theme.radius * 0.5,
                            fill,
                            this.theme.accent,
                            1.0,
                        )
                    else:
                        this.draw_rounded(
                            ctx,
                            cell_x,
                            cell_y,
                            cell_w,
                            cell_h,
                            this.theme.radius * 0.5,
                            if enabled: fill else: this.theme.disabled_bg,
                        )
                    column_index += 1
                row_index += 1
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return result

    public editable function plot_lines(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        values: span[float],
        minimum: float = 0.0,
        maximum: float = 1.0,
        color: types_mod.Color = types_mod.TRANSPARENT,
    ) -> void:
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            this.theme.input_bg,
            this.theme.border,
            1.0,
        )
        let plot_color = if color.a == 0ub: this.theme.accent else: color
        let range = maximum - minimum
        let span_valid = range > 0.0
        let pad = 4.0
        let inner_w = if width > pad * 2.0: width - pad * 2.0 else: 0.0
        let inner_h = if height > pad * 2.0: height - pad * 2.0 else: 0.0
        if inner_w <= 0.0 or inner_h <= 0.0 or values.len == 0:
            return
        var grid_row: int = 1
        while grid_row < 4:
            let grid_y = y + pad + inner_h * (float<-grid_row / 4.0)
            this.draw_rect_direct(
                ctx,
                x + pad,
                grid_y,
                inner_w,
                1.0,
                with_alpha(this.theme.border, 80ub),
                this.detail_layer,
            )
            grid_row += 1
        let count = int<-values.len
        var previous_x = x + pad
        var previous_y = y + pad + inner_h * 0.5
        var index: ptr_uint = 0
        while index < values.len:
            let sample = unsafe: read(values.data + index)
            let fraction = if span_valid: clampf((sample - minimum) / range, 0.0, 1.0) else: 0.0
            let point_y = y + pad + inner_h * (1.0 - fraction)
            var point_x = x + pad + inner_w * 0.5
            if count > 1:
                point_x = x + pad + inner_w * (float<-index / float<-(count - 1))
            if index > 0:
                var line = batch2d_mod.LineDesc.create()
                line.from = vec2(x = previous_x, y = previous_y)
                line.to = vec2(x = point_x, y = point_y)
                line.thickness = 2.0
                line.color = plot_color
                line.layer = this.detail_layer
                line.order = this.next_draw_order()
                ctx.draw_line(line)
            previous_x = point_x
            previous_y = point_y
            index += 1z

    public editable function plot_histogram(
        ctx: ref[context_mod.EngineContext],
        x: float,
        y: float,
        width: float,
        height: float,
        values: span[float],
        minimum: float = 0.0,
        maximum: float = 1.0,
        color: types_mod.Color = types_mod.TRANSPARENT,
    ) -> void:
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            this.theme.input_bg,
            this.theme.border,
            1.0,
        )
        let plot_color = if color.a == 0ub: this.theme.accent else: color
        let range = maximum - minimum
        let span_valid = range > 0.0
        let count = int<-values.len
        if count <= 0:
            return
        let pad = 4.0
        let inner_w = if width > pad * 2.0: width - pad * 2.0 else: 0.0
        let inner_h = if height > pad * 2.0: height - pad * 2.0 else: 0.0
        if inner_w <= 0.0 or inner_h <= 0.0:
            return
        let bar_gap = if count > 1: 1.0 else: 0.0
        let bar_width = (inner_w - bar_gap * float<-(count - 1)) / float<-count
        if bar_width <= 0.0:
            return
        var index: ptr_uint = 0
        while index < values.len:
            let sample = unsafe: read(values.data + index)
            let fraction = if span_valid: clampf((sample - minimum) / range, 0.0, 1.0) else: 0.0
            let bar_height = inner_h * fraction
            let bar_x = x + pad + float<-index * (bar_width + bar_gap)
            this.draw_rect_direct(
                ctx,
                bar_x,
                y + pad + inner_h - bar_height,
                bar_width,
                bar_height,
                plot_color,
                this.detail_layer,
            )
            index += 1z

    editable function draw_picker_dot(
        ctx: ref[context_mod.EngineContext],
        center_x: float,
        center_y: float,
        radius: float,
        color: types_mod.Color,
    ) -> void:
        var circle = batch2d_mod.CircleDesc.create()
        circle.center = vec2(x = center_x, y = center_y)
        circle.radius = radius
        circle.color = color
        circle.layer = this.detail_layer
        circle.order = this.next_draw_order()
        ctx.draw_circle(circle)

    public editable function color_picker_hsv(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        color: types_mod.Color,
        enabled: bool = true,
    ) -> types_mod.Color:
        let id = this.make_id(id_label)
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let generated = color_mod.Color.from_hsv(
            this.hsv_h,
            this.hsv_s,
            this.hsv_v,
        )
        let stored_alpha = ubyte<-(clampf(this.hsv_a, 0.0, 255.0) + 0.5)
        if (
            this.hsv_id != id
            or generated.r != color.r
            or generated.g != color.g
            or generated.b != color.b
            or stored_alpha != color.a
        ):
            let (hue, saturation, value) = color.to_hsv()
            this.hsv_id = id
            this.hsv_h = hue
            this.hsv_s = saturation
            this.hsv_v = value
            this.hsv_a = float<-color.a
            this.hsv_drag_zone = 0ub
        let bar_width = 14.0
        let bar_gap = 5.0
        let bar_count = if width >= 140.0: 2 else: if width >= 52.0: 1 else: 0
        var bars_total: float = 0.0
        if bar_count > 0:
            bars_total = float<-bar_count * bar_width + bar_gap * float<-bar_count
        let sv_width = if width > bars_total: width - bars_total else: width
        let sv_rect = types_mod.Rect(x = x, y = y, width = sv_width, height = height)
        let hue_x = x + sv_width + bar_gap
        let hue_rect = types_mod.Rect(
            x = hue_x,
            y = y,
            width = bar_width,
            height = height,
        )
        let alpha_rect = types_mod.Rect(
            x = hue_x + bar_width + bar_gap,
            y = y,
            width = bar_width,
            height = height,
        )
        let over_sv = enabled and not popup_blocked and this.pointer_in(sv_rect)
        let over_hue = enabled and not popup_blocked and bar_count >= 1 and this.pointer_in(hue_rect)
        let over_alpha = enabled and not popup_blocked and bar_count >= 2 and this.pointer_in(alpha_rect)
        let over_any = over_sv or over_hue or over_alpha
        if over_any:
            this.hot_id = id
        if over_any and this.mouse_pressed:
            this.active_id = id
            this.focus_id = id
            this.focus_visible = false
            if over_sv:
                this.hsv_drag_zone = 0ub
            else if over_hue:
                this.hsv_drag_zone = 1ub
            else:
                this.hsv_drag_zone = 2ub
        if this.active_id == id and enabled and not popup_blocked:
            if this.mouse_down:
                let zone = this.hsv_drag_zone
                if zone == 0ub and sv_rect.width > 0.0 and sv_rect.height > 0.0:
                    this.hsv_s = clampf((this.mouse.x - sv_rect.x) / sv_rect.width, 0.0, 1.0)
                    this.hsv_v = 1.0 - clampf((this.mouse.y - sv_rect.y) / sv_rect.height, 0.0, 1.0)
                else if zone == 1ub and hue_rect.height > 0.0:
                    this.hsv_h = clampf((this.mouse.y - hue_rect.y) / hue_rect.height, 0.0, 1.0) * 360.0
                else if zone == 2ub and alpha_rect.height > 0.0:
                    this.hsv_a = 255.0 * (1.0 - clampf((this.mouse.y - alpha_rect.y) / alpha_rect.height, 0.0, 1.0))
            if this.mouse_released:
                this.active_id = 0ul
        else if (
            enabled
            and not popup_blocked
            and this.active_id != id
            and this.focus_id == id
            and this.focus_visible
        ):
            if ctx.input.key_pressed(input_mod.KEY_LEFT):
                if this.shift_down:
                    this.hsv_h = this.hsv_h - 5.0
                else:
                    this.hsv_s = clampf(this.hsv_s - 0.04, 0.0, 1.0)
            if ctx.input.key_pressed(input_mod.KEY_RIGHT):
                if this.shift_down:
                    this.hsv_h = this.hsv_h + 5.0
                else:
                    this.hsv_s = clampf(this.hsv_s + 0.04, 0.0, 1.0)
            if ctx.input.key_pressed(input_mod.KEY_UP):
                this.hsv_v = clampf(this.hsv_v + 0.04, 0.0, 1.0)
            if ctx.input.key_pressed(input_mod.KEY_DOWN):
                this.hsv_v = clampf(this.hsv_v - 0.04, 0.0, 1.0)
            if this.hsv_h < 0.0:
                this.hsv_h = this.hsv_h + 360.0
            if this.hsv_h >= 360.0:
                this.hsv_h = this.hsv_h - 360.0
        let preview_color = color_mod.Color.from_hsv(
            this.hsv_h,
            this.hsv_s,
            this.hsv_v,
        )
        this.draw_box(
            ctx,
            sv_rect.x,
            sv_rect.y,
            sv_rect.width,
            sv_rect.height,
            3.0,
            this.theme.input_bg,
            this.theme.border,
            1.0,
        )
        if sv_rect.width > 2.0 and sv_rect.height > 2.0:
            let grid_cols: int = 12
            let grid_rows: int = 10
            let inner_x = sv_rect.x + 1.0
            let inner_y = sv_rect.y + 1.0
            let inner_w = sv_rect.width - 2.0
            let inner_h = sv_rect.height - 2.0
            let col_w = inner_w / float<-grid_cols
            let row_h = inner_h / float<-grid_rows
            var row_index: int = 0
            while row_index < grid_rows:
                let row_value = 1.0 - (float<-row_index + 0.5) / float<-grid_rows
                var col_index: int = 0
                while col_index < grid_cols:
                    let col_sat = (float<-col_index + 0.5) / float<-grid_cols
                    let cell_color = color_mod.Color.from_hsv(
                        this.hsv_h,
                        col_sat,
                        row_value,
                    )
                    this.draw_rect_direct(
                        ctx,
                        inner_x + float<-col_index * col_w,
                        inner_y + float<-row_index * row_h,
                        col_w + 0.5,
                        row_h + 0.5,
                        cell_color,
                        this.shape_layer,
                    )
                    col_index += 1
                row_index += 1
        if bar_count >= 1:
            this.draw_box(
                ctx,
                hue_rect.x,
                hue_rect.y,
                hue_rect.width,
                hue_rect.height,
                3.0,
                this.theme.track,
                this.theme.border,
                1.0,
            )
            if hue_rect.height > 2.0:
                let strips: int = 24
                let strip_h = (hue_rect.height - 2.0) / float<-strips
                var strip_index: int = 0
                while strip_index < strips:
                    let hue = (float<-strip_index + 0.5) / float<-strips * 360.0
                    let strip_color = color_mod.Color.from_hsv(hue, 1.0, 1.0)
                    this.draw_rect_direct(
                        ctx,
                        hue_rect.x + 1.0,
                        hue_rect.y + 1.0 + float<-strip_index * strip_h,
                        hue_rect.width - 2.0,
                        strip_h + 0.5,
                        strip_color,
                        this.shape_layer,
                    )
                    strip_index += 1
        if bar_count >= 2:
            this.draw_box(
                ctx,
                alpha_rect.x,
                alpha_rect.y,
                alpha_rect.width,
                alpha_rect.height,
                3.0,
                this.theme.panel_alt,
                this.theme.border,
                1.0,
            )
            if alpha_rect.height > 2.0:
                let alpha_strips: int = 16
                let strip_h = (alpha_rect.height - 2.0) / float<-alpha_strips
                var strip_index: int = 0
                while strip_index < alpha_strips:
                    let top_fraction = 1.0 - float<-strip_index / float<-alpha_strips
                    let alpha_value = ubyte<-(clampf(top_fraction * 255.0, 0.0, 255.0) + 0.5)
                    let strip_color = types_mod.rgba(
                        preview_color.r,
                        preview_color.g,
                        preview_color.b,
                        alpha_value,
                    )
                    this.draw_rect_direct(
                        ctx,
                        alpha_rect.x + 1.0,
                        alpha_rect.y + 1.0 + float<-strip_index * strip_h,
                        alpha_rect.width - 2.0,
                        strip_h + 0.5,
                        strip_color,
                        this.shape_layer,
                    )
                    strip_index += 1
        if sv_rect.width > 0.0 and sv_rect.height > 0.0:
            let marker_x = sv_rect.x + 1.0 + this.hsv_s * (sv_rect.width - 2.0)
            let marker_y = sv_rect.y + 1.0 + (1.0 - this.hsv_v) * (sv_rect.height - 2.0)
            this.draw_picker_dot(ctx, marker_x, marker_y, 5.0, types_mod.WHITE)
            this.draw_picker_dot(ctx, marker_x, marker_y, 3.5, types_mod.rgba(15ub, 18ub, 16ub, 255ub))
            this.draw_picker_dot(
                ctx,
                marker_x,
                marker_y,
                2.5,
                preview_color,
            )
        if bar_count >= 1 and hue_rect.height > 0.0:
            let marker_y = hue_rect.y + 1.0 + (this.hsv_h / 360.0) * (hue_rect.height - 2.0)
            this.draw_rect_direct(
                ctx,
                hue_rect.x - 1.0,
                marker_y - 1.5,
                hue_rect.width + 2.0,
                3.0,
                types_mod.WHITE,
                this.detail_layer,
            )
            this.draw_rect_direct(
                ctx,
                hue_rect.x - 1.0,
                marker_y + 1.5,
                hue_rect.width + 2.0,
                3.0,
                types_mod.WHITE,
                this.detail_layer,
            )
        if bar_count >= 2 and alpha_rect.height > 0.0:
            let marker_y = alpha_rect.y + 1.0 + (1.0 - clampf(this.hsv_a / 255.0, 0.0, 1.0)) * (alpha_rect.height - 2.0)
            this.draw_rect_direct(
                ctx,
                alpha_rect.x - 1.0,
                marker_y - 1.5,
                alpha_rect.width + 2.0,
                3.0,
                types_mod.WHITE,
                this.detail_layer,
            )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return types_mod.rgba(
            preview_color.r,
            preview_color.g,
            preview_color.b,
            ubyte<-(clampf(this.hsv_a, 0.0, 255.0) + 0.5),
        )

    editable function paste_into_text_area(
        ctx: ref[context_mod.EngineContext],
        text: ref[string_mod.String],
        cursor: ptr_uint,
        max_len: ptr_uint,
    ) -> TextInsertResult:
        let data = sdl.get_clipboard_text() else:
            return TextInsertResult(cursor = cursor, changed = false)
        let content = str_ops.chars_as_str(data)
        let outcome = insert_filtered_multiline_text(text, content, cursor, max_len)
        sdl.free(unsafe: ptr[void]<-data)
        return outcome

    public editable function text_area(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        text: ref[string_mod.String],
        enabled: bool = true,
        max_len: ptr_uint = 0,
        placeholder: str = "",
    ) -> TextInputResult:
        var result = TextInputResult.none()
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let mouse_allowed = enabled and not popup_blocked
        let over = mouse_allowed and this.pointer_in(rect)
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let padding = this.theme.padding * 0.75
        let inner = types_mod.Rect(
            x = x + padding,
            y = y + 3.0,
            width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
            height = if height > 6.0: height - 6.0 else: height,
        )
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.focus_id = id
            this.focus_visible = false
            this.edit_id = id
            this.edit_scroll_y = 0.0
            this.start_text_input(ctx)
            let click_local_x = this.mouse.x - inner.x
            let click_local_y = this.mouse.y - inner.y
            let click_pos = text_area_cursor_from_point(
                font,
                text.as_str(),
                size,
                inner.width,
                click_local_x,
                click_local_y,
            )
            this.edit_cursor = click_pos
            this.edit_anchor = click_pos
        else if (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.edit_id != id
            and not this.mouse_pressed
        ):
            this.edit_id = id
            this.edit_cursor = text.len()
            this.edit_anchor = text.len()
            this.edit_scroll_y = 0.0
            this.start_text_input(ctx)
        if this.edit_cursor > text.len():
            this.edit_cursor = text.len()
        if this.edit_anchor > text.len():
            this.edit_anchor = text.len()
        var editing = (
            enabled
            and not popup_blocked
            and this.edit_id == id
            and this.focus_id == id
        )
        if editing:
            let enter = ctx.input.key_pressed(input_mod.KEY_RETURN)
            let escape = ctx.input.key_pressed(input_mod.KEY_ESCAPE)
            if escape:
                result.cancelled = true
                this.clear_focus(ctx)
                editing = false
            else if enter and this.ctrl_down:
                result.submitted = true
                this.clear_focus(ctx)
                editing = false
            else:
                var bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                var sel_start = bounds.start
                var sel_end = bounds.end
                if this.ctrl_down:
                    if ctx.input.key_pressed(input_mod.KEY_A):
                        this.edit_anchor = 0z
                        this.edit_cursor = text.len()
                        bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                        sel_start = bounds.start
                        sel_end = bounds.end
                    if ctx.input.key_pressed(input_mod.KEY_C) and sel_end > sel_start:
                        let chosen = text.as_str().slice(sel_start, sel_end - sel_start)
                        let cstr_value = ctx.frame_arena.to_cstr(chosen)
                        let _ = sdl.set_clipboard_text(cstr_value)
                    if ctx.input.key_pressed(input_mod.KEY_X) and sel_end > sel_start:
                        let chosen = text.as_str().slice(sel_start, sel_end - sel_start)
                        let cstr_value = ctx.frame_arena.to_cstr(chosen)
                        let _ = sdl.set_clipboard_text(cstr_value)
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                        bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                        sel_start = bounds.start
                        sel_end = bounds.end
                    if ctx.input.key_pressed(input_mod.KEY_V):
                        if sel_end > sel_start:
                            text.remove_range(sel_start, sel_end - sel_start)
                            this.edit_cursor = sel_start
                            this.edit_anchor = sel_start
                            result.changed = true
                        let pasted = this.paste_into_text_area(
                            ctx,
                            text,
                            this.edit_cursor,
                            max_len,
                        )
                        if pasted.changed:
                            this.edit_cursor = pasted.cursor
                            this.edit_anchor = pasted.cursor
                            result.changed = true
                        bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                        sel_start = bounds.start
                        sel_end = bounds.end
                if ctx.input.key_pressed(input_mod.KEY_BACKSPACE):
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    else if this.edit_cursor > 0z:
                        let previous = utf8_prev_boundary(text.as_str(), this.edit_cursor)
                        if previous < this.edit_cursor:
                            text.remove_range(previous, this.edit_cursor - previous)
                            this.edit_cursor = previous
                            this.edit_anchor = previous
                            result.changed = true
                if ctx.input.key_pressed(input_mod.KEY_DELETE):
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    else if this.edit_cursor < text.len():
                        let next_pos = utf8_next_boundary(text.as_str(), this.edit_cursor)
                        if next_pos > this.edit_cursor:
                            text.remove_range(this.edit_cursor, next_pos - this.edit_cursor)
                            this.edit_anchor = this.edit_cursor
                            result.changed = true
                if ctx.input.key_pressed(input_mod.KEY_LEFT):
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    if not this.shift_down and bounds.end > bounds.start:
                        this.edit_cursor = bounds.start
                        this.edit_anchor = bounds.start
                    else:
                        let previous = utf8_prev_boundary(text.as_str(), this.edit_cursor)
                        this.edit_cursor = previous
                        if not this.shift_down:
                            this.edit_anchor = previous
                if ctx.input.key_pressed(input_mod.KEY_RIGHT):
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    if not this.shift_down and bounds.end > bounds.start:
                        this.edit_cursor = bounds.end
                        this.edit_anchor = bounds.end
                    else:
                        let next_pos = utf8_next_boundary(text.as_str(), this.edit_cursor)
                        this.edit_cursor = next_pos
                        if not this.shift_down:
                            this.edit_anchor = next_pos
                if ctx.input.key_pressed(input_mod.KEY_UP):
                    let moved = text_area_move_vertical(
                        font,
                        text.as_str(),
                        size,
                        inner.width,
                        this.edit_cursor,
                        true,
                    )
                    this.edit_cursor = moved
                    if not this.shift_down:
                        this.edit_anchor = moved
                if ctx.input.key_pressed(input_mod.KEY_DOWN):
                    let moved = text_area_move_vertical(
                        font,
                        text.as_str(),
                        size,
                        inner.width,
                        this.edit_cursor,
                        false,
                    )
                    this.edit_cursor = moved
                    if not this.shift_down:
                        this.edit_anchor = moved
                if ctx.input.key_pressed(input_mod.KEY_HOME):
                    var target_home: ptr_uint = 0
                    if not this.ctrl_down:
                        let line_bounds = text_area_line_bounds(
                            font,
                            text.as_str(),
                            this.edit_cursor,
                            size,
                            inner.width,
                        )
                        target_home = line_bounds.start
                    this.edit_cursor = target_home
                    if not this.shift_down:
                        this.edit_anchor = target_home
                if ctx.input.key_pressed(input_mod.KEY_END):
                    var target_end = text.len()
                    if not this.ctrl_down:
                        let line_bounds = text_area_line_bounds(
                            font,
                            text.as_str(),
                            this.edit_cursor,
                            size,
                            inner.width,
                        )
                        target_end = line_bounds.end
                    this.edit_cursor = target_end
                    if not this.shift_down:
                        this.edit_anchor = target_end
                if enter and not this.ctrl_down:
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    if max_len == 0z or text.len() + 1z <= max_len:
                        text.insert(this.edit_cursor, "\n")
                        this.edit_cursor += 1z
                        this.edit_anchor = this.edit_cursor
                        result.changed = true
                let typed = ctx.input.text_input.as_str()
                if typed.len > 0:
                    bounds = selection_bounds(this.edit_cursor, this.edit_anchor)
                    sel_start = bounds.start
                    sel_end = bounds.end
                    if sel_end > sel_start:
                        text.remove_range(sel_start, sel_end - sel_start)
                        this.edit_cursor = sel_start
                        this.edit_anchor = sel_start
                        result.changed = true
                    let inserted = insert_filtered_multiline_text(
                        text,
                        typed,
                        this.edit_cursor,
                        max_len,
                    )
                    if inserted.changed:
                        this.edit_cursor = inserted.cursor
                        this.edit_anchor = inserted.cursor
                        result.changed = true
        let raw = text.as_str()
        let line_h = font.line_height(size)
        let wrap_width = inner.width
        var line_count: int = 1
        var cursor_line: int = 0
        if raw.len > 0 and wrap_width > 0.0:
            line_count = 0
            let trailing_newline = raw.byte_at(raw.len - 1) == 10ub
            var scan: ptr_uint = 0
            while scan < raw.len:
                let maybe_line = font.next_line(raw, scan, size, wrap_width)
                match maybe_line:
                    Option.some as payload:
                        let line = payload.value
                        if this.edit_cursor >= line.start and this.edit_cursor < line.next_start:
                            cursor_line = line_count
                        line_count += 1
                        scan = line.next_start
                    Option.none:
                        break
            if trailing_newline:
                if this.edit_cursor == raw.len:
                    cursor_line = line_count
                line_count += 1
            else if this.edit_cursor == raw.len and line_count > 0:
                cursor_line = line_count - 1
        if (
            enabled
            and not popup_blocked
            and over
            and not this.wheel_consumed
            and ctx.input.wheel_y_delta() != 0.0
        ):
            this.edit_scroll_y -= ctx.input.wheel_y_delta() * line_h * 3.0
            this.wheel_consumed = true
        let total_height = float<-line_count * line_h
        let max_scroll = if total_height > inner.height: total_height - inner.height else: 0.0
        if editing:
            let cursor_top = float<-cursor_line * line_h
            if cursor_top < this.edit_scroll_y:
                this.edit_scroll_y = cursor_top
            if cursor_top + line_h > this.edit_scroll_y + inner.height:
                this.edit_scroll_y = cursor_top + line_h - inner.height
        if this.edit_scroll_y < 0.0:
            this.edit_scroll_y = 0.0
        if this.edit_scroll_y > max_scroll:
            this.edit_scroll_y = max_scroll
        let focused = editing or (this.focus_id == id and this.focus_visible)
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            this.theme.radius,
            if enabled: this.theme.input_bg else: this.theme.disabled_bg,
            if not enabled: this.theme.border else: if focused: this.theme.accent else: if over: this.theme.border_bright else: this.theme.border,
            1.0,
        )
        if inner.width > 0.0 and inner.height > 0.0:
            this.push_clip(ctx, inner)
            let text_color = if not enabled: this.theme.disabled_text else: this.theme.text
            if raw.len == 0:
                if placeholder.len > 0:
                    this.draw_text_raw(
                        ctx,
                        placeholder,
                        inner.x,
                        inner.y,
                        inner.width,
                        size,
                        this.theme.dim,
                        text_mod.TextAlign.left,
                        false,
                        this.text_layer,
                    )
                if editing:
                    var caret = batch2d_mod.LineDesc.create()
                    caret.from = vec2(x = inner.x, y = inner.y + 2.0)
                    caret.to = vec2(x = inner.x, y = inner.y + line_h - 2.0)
                    caret.thickness = 1.5
                    caret.color = this.theme.accent
                    caret.layer = this.detail_layer
                    caret.order = this.next_draw_order()
                    ctx.draw_line(caret)
            else:
                let selection = selection_bounds(this.edit_cursor, this.edit_anchor)
                let has_selection = editing and selection.end > selection.start
                let trailing_empty = raw.byte_at(raw.len - 1) == 10ub
                var line_index: int = 0
                var scan: ptr_uint = 0
                while scan < raw.len:
                    let maybe_line = font.next_line(raw, scan, size, wrap_width)
                    match maybe_line:
                        Option.some as payload:
                            let line = payload.value
                            let line_y = inner.y + float<-line_index * line_h - this.edit_scroll_y
                            let visible = line_y + line_h >= inner.y and line_y <= inner.y + inner.height
                            if has_selection:
                                let from = if selection.start > line.start: selection.start else: line.start
                                let to = if selection.end < line.end: selection.end else: line.end
                                if to > from:
                                    let first_px = font.measure(
                                        raw.slice(line.start, from - line.start),
                                        size,
                                    ).width
                                    let selected_px = font.measure(
                                        raw.slice(from, to - from),
                                        size,
                                    ).width
                                    this.draw_rect_direct(
                                        ctx,
                                        inner.x + first_px,
                                        line_y,
                                        selected_px,
                                        line_h,
                                        this.theme.selection,
                                        this.shape_layer,
                                    )
                            if visible:
                                this.draw_text_raw(
                                    ctx,
                                    raw.slice(line.start, line.end - line.start),
                                    inner.x,
                                    line_y,
                                    inner.width,
                                    size,
                                    text_color,
                                    text_mod.TextAlign.left,
                                    false,
                                    this.text_layer,
                                )
                                if editing and line_index == cursor_line:
                                    var caret_offset = this.edit_cursor
                                    if caret_offset < line.start:
                                        caret_offset = line.start
                                    if caret_offset > line.end:
                                        caret_offset = line.end
                                    let caret_x = inner.x + font.measure(
                                        raw.slice(
                                            line.start,
                                            caret_offset - line.start,
                                        ),
                                        size,
                                    ).width
                                    var caret = batch2d_mod.LineDesc.create()
                                    caret.from = vec2(x = caret_x, y = line_y + 2.0)
                                    caret.to = vec2(x = caret_x, y = line_y + line_h - 2.0)
                                    caret.thickness = 1.5
                                    caret.color = this.theme.accent
                                    caret.layer = this.detail_layer
                                    caret.order = this.next_draw_order()
                                    ctx.draw_line(caret)
                            line_index += 1
                            scan = line.next_start
                        Option.none:
                            break
                if trailing_empty and editing and cursor_line == line_index:
                    let caret_y = inner.y + float<-line_index * line_h - this.edit_scroll_y
                    if caret_y + line_h >= inner.y and caret_y <= inner.y + inner.height:
                        var caret = batch2d_mod.LineDesc.create()
                        caret.from = vec2(x = inner.x, y = caret_y + 2.0)
                        caret.to = vec2(x = inner.x, y = caret_y + line_h - 2.0)
                        caret.thickness = 1.5
                        caret.color = this.theme.accent
                        caret.layer = this.detail_layer
                        caret.order = this.next_draw_order()
                        ctx.draw_line(caret)
            this.pop_clip(ctx)
        if this.focus_visible and this.focus_id == id and enabled and not editing:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        result.focused = editing
        return result

    public editable function image_button(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        texture: handle_mod.Handle[resources_mod.Texture],
        x: float,
        y: float,
        width: float,
        height: float,
        enabled: bool = true,
        tint: types_mod.Color = types_mod.WHITE,
    ) -> bool:
        let id = this.make_id(id_label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        let pressed = enabled and this.active_id == id
        var fill = this.theme.panel_alt
        if not enabled:
            fill = this.theme.disabled_bg
        else if pressed:
            fill = this.theme.panel_active
        else if hovered:
            fill = this.theme.panel_hover
        let border = if not enabled: this.theme.border else: if this.focus_visible and this.focus_id == id: this.theme.accent else: if hovered: this.theme.border_bright else: this.theme.border
        this.draw_box(ctx, x, y, width, height, this.theme.radius, fill, border, 1.0)
        let inset = 3.0
        if width > inset * 2.0 and height > inset * 2.0:
            this.image(
                ctx,
                texture,
                x + inset,
                y + inset,
                width - inset * 2.0,
                height - inset * 2.0,
                if enabled: tint else: with_alpha(tint, 120ub),
            )
        return clicked

    public editable function selectable(
        ctx: ref[context_mod.EngineContext],
        label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        selected: bool = false,
        enabled: bool = true,
    ) -> bool:
        let id = this.make_id(label)
        let rect = types_mod.Rect(x = x, y = y, width = width, height = height)
        let clicked = this.focusable(ctx, id, rect, enabled, false)
        let hovered = enabled and this.hot_id == id
        if selected:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                mix_color(this.theme.panel, this.theme.accent, 0.16),
            )
        else if hovered:
            this.draw_rounded(
                ctx,
                x,
                y,
                width,
                height,
                this.theme.radius,
                with_alpha(this.theme.panel_hover, 150ub),
            )
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let metrics = font.measure(label, size)
        this.draw_wrapped_clipped(
            ctx,
            label,
            x + 6.0,
            y + (height - metrics.height) * 0.5,
            if width > 12.0: width - 12.0 else: 0.0,
            height,
            size,
            if not enabled: this.theme.disabled_text else: if selected: this.theme.text else: this.theme.muted,
            text_mod.TextAlign.left,
            false,
        )
        if this.focus_visible and this.focus_id == id and enabled:
            this.draw_rect_direct(
                ctx,
                x,
                y + height - 2.0,
                width,
                2.0,
                this.theme.accent,
                this.detail_layer,
            )
        return clicked

    public editable function toggle_group(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        labels: span[str],
        active_mask: ulong,
        enabled: bool = true,
    ) -> ulong:
        let count = int<-labels.len
        if count <= 0:
            return active_mask
        var result = active_mask
        let gap = 2.0
        let item_width = (width - gap * float<-(count - 1)) / float<-count
        this.push_id(id_label)
        var index: ptr_uint = 0
        var item_x = x
        while index < labels.len:
            let item_label = unsafe: read(labels.data + index)
            let bit = 1ul << ulong<-index
            let active = (active_mask & bit) != 0ul
            if this.button(
                ctx,
                item_label,
                item_x,
                y,
                item_width,
                height,
                enabled,
                if active: ButtonKind.active else: ButtonKind.normal,
            ):
                result = result ^ bit
            item_x += item_width + gap
            index += 1z
        this.pop_id()
        return result

    public editable function slider_bar(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        value: float,
        minimum: float,
        maximum: float,
        left_label: str = "",
        right_label: str = "",
        enabled: bool = true,
        height: float = 0.0,
    ) -> float:
        let id = this.make_id(id_label)
        let bar_height = if height > 0.0: height else: this.theme.slider_height
        let rect = types_mod.Rect(x = x, y = y, width = width, height = bar_height)
        if enabled:
            this.register_focus(id)
        let popup_blocked = this.popup_frame_open
        let over = enabled and not popup_blocked and this.pointer_in(rect)
        if over:
            this.hot_id = id
        if over and this.mouse_pressed:
            this.active_id = id
            this.focus_id = id
            this.focus_visible = false
        if this.active_id == id and this.mouse_released:
            this.active_id = 0ul
        let span = maximum - minimum
        var result = clampf(value, minimum, maximum)
        if this.active_id == id and enabled and span > 0.0 and width > 0.0:
            let normalized = clampf((this.mouse.x - x) / width, 0.0, 1.0)
            result = minimum + span * normalized
        else if (
            enabled
            and not popup_blocked
            and this.focus_id == id
            and this.focus_visible
            and span > 0.0
        ):
            let step = span * 0.05
            if ctx.input.key_pressed(input_mod.KEY_LEFT) or ctx.input.key_pressed(input_mod.KEY_DOWN):
                result = clampf(result - step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_RIGHT) or ctx.input.key_pressed(input_mod.KEY_UP):
                result = clampf(result + step, minimum, maximum)
            if ctx.input.key_pressed(input_mod.KEY_HOME):
                result = minimum
            if ctx.input.key_pressed(input_mod.KEY_END):
                result = maximum
        else if over and enabled and not this.wheel_consumed and span > 0.0:
            let wheel_delta = ctx.input.wheel_y_delta()
            if wheel_delta != 0.0:
                result = clampf(result + wheel_delta * span * 0.05, minimum, maximum)
                this.wheel_consumed = true
        let normalized = if span > 0.0: clampf((result - minimum) / span, 0.0, 1.0) else: 0.0
        let radius = if bar_height < 12.0: 3.0 else: this.theme.radius
        this.draw_box(
            ctx,
            x,
            y,
            width,
            bar_height,
            radius,
            if enabled: this.theme.input_bg else: this.theme.disabled_bg,
            if this.focus_visible and this.focus_id == id and enabled: this.theme.accent else: this.theme.border,
            1.0,
        )
        let fill_width = width * normalized
        if fill_width > 0.5:
            this.draw_rounded(
                ctx,
                x + 1.0,
                y + 1.0,
                if width * normalized - 2.0 > 0.0: width * normalized - 2.0 else: 0.0,
                if bar_height - 2.0 > 0.0: bar_height - 2.0 else: 0.0,
                if radius - 1.0 > 0.0: radius - 1.0 else: 0.0,
                if enabled: mix_color(this.theme.panel_alt, this.theme.accent, 0.42) else: this.theme.disabled_bg,
            )
        let font = this.active_font(ctx)
        let size = this.theme.small_size
        let line_h = font.line_height(size)
        let text_y = y + (bar_height - line_h) * 0.5
        if left_label.len > 0:
            this.draw_wrapped_clipped(
                ctx,
                left_label,
                x + 8.0,
                text_y,
                if width > 16.0: width - 16.0 else: 0.0,
                bar_height,
                size,
                if enabled: this.theme.text else: this.theme.disabled_text,
                text_mod.TextAlign.left,
                false,
            )
        if right_label.len > 0:
            this.draw_wrapped_clipped(
                ctx,
                right_label,
                x + 8.0,
                text_y,
                if width > 16.0: width - 16.0 else: 0.0,
                bar_height,
                size,
                if enabled: this.theme.text else: this.theme.disabled_text,
                text_mod.TextAlign.right,
                false,
            )
        var handle = batch2d_mod.CircleDesc.create()
        handle.center = vec2(x = x + width * normalized, y = y + bar_height * 0.5)
        handle.radius = 6.0
        handle.color = if enabled: this.theme.accent_hover else: this.theme.disabled_text
        handle.layer = this.detail_layer
        handle.order = this.next_draw_order()
        ctx.draw_circle(handle)
        return result

    public editable function window_box(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        x: float,
        y: float,
        width: float,
        height: float,
        show_close: bool = true,
    ) -> WindowBox:
        let radius = this.theme.radius + 2.0
        this.draw_rounded(
            ctx,
            x + 1.0,
            y + 2.0,
            width,
            height,
            radius,
            types_mod.rgba(4ub, 6ub, 5ub, 110ub),
        )
        this.draw_box(
            ctx,
            x,
            y,
            width,
            height,
            radius,
            this.theme.panel,
            this.theme.border,
            1.0,
        )
        let title_h = this.theme.control_height
        if width > 2.0 and height > 2.0:
            this.draw_rounded(
                ctx,
                x + 1.0,
                y + 1.0,
                width - 2.0,
                if title_h < height - 2.0: title_h else: height - 2.0,
                if radius - 1.0 > 0.0: radius - 1.0 else: 0.0,
                this.theme.panel_alt,
            )
        let font = this.active_font(ctx)
        let size = this.theme.font_size
        let padding = this.theme.padding
        let close_size = if show_close and title_h > 20.0: title_h - 8.0 else: 0.0
        let title_width = if width > padding * 2.0 + close_size + 8.0: width - padding * 2.0 - close_size - 8.0 else: 0.0
        this.draw_wrapped_clipped(
            ctx,
            title,
            x + 10.0,
            y + (title_h - font.measure(title, size).height) * 0.5,
            title_width,
            title_h,
            size,
            this.theme.text,
            text_mod.TextAlign.left,
            false,
        )
        var close_requested = false
        if close_size > 0.0:
            let button_x = x + width - close_size - 4.0
            let button_y = y + (title_h - close_size) * 0.5
            this.push_id(id_label)
            close_requested = this.button(
                ctx,
                "x",
                button_x,
                button_y,
                close_size,
                close_size,
                true,
                ButtonKind.ghost,
            )
            this.pop_id()
        this.draw_rect_direct(
            ctx,
            x + 1.0,
            y + title_h,
            if width > 2.0: width - 2.0 else: 0.0,
            1.0,
            this.theme.border,
            this.detail_layer,
        )
        return WindowBox(
            content = types_mod.Rect(
                x = x + padding,
                y = y + title_h + padding,
                width = if width > padding * 2.0: width - padding * 2.0 else: 0.0,
                height = if height > title_h + padding * 2.0: height - title_h - padding * 2.0 else: 0.0,
            ),
            close_requested = close_requested,
        )

    public editable function message_box(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        message: str,
        x: float,
        y: float,
        width: float,
        height: float,
        buttons: span[str],
    ) -> MessageBoxResult:
        let modal = this.modal_begin(
            ctx,
            id_label,
            title,
            x,
            y,
            width,
            height,
            true,
        )
        var dismissed = modal.close_requested
        var chosen: int = -1
        let count = int<-buttons.len
        let button_h = 30.0
        let message_height = if modal.content.height > button_h + 12.0: modal.content.height - button_h - 12.0 else: modal.content.height
        this.draw_wrapped_clipped(
            ctx,
            message,
            modal.content.x,
            modal.content.y,
            modal.content.width,
            message_height,
            this.theme.font_size,
            this.theme.text,
            text_mod.TextAlign.left,
            true,
        )
        if count > 0 and modal.content.width > 0.0 and modal.content.height >= button_h:
            let gap = 6.0
            var button_width = (modal.content.width - gap * float<-(count - 1)) / float<-count
            if button_width > 140.0:
                button_width = 140.0
            let total_width = button_width * float<-count + gap * float<-(count - 1)
            var button_x = modal.content.x + (modal.content.width - total_width) * 0.5
            let button_y = modal.content.y + modal.content.height - button_h
            this.push_id(id_label)
            var index: ptr_uint = 0
            while index < buttons.len:
                let label = unsafe: read(buttons.data + index)
                if this.button(
                    ctx,
                    label,
                    button_x,
                    button_y,
                    button_width,
                    button_h,
                    true,
                    if index == 0z: ButtonKind.primary else: ButtonKind.normal,
                ):
                    chosen = int<-index
                    dismissed = true
                button_x += button_width + gap
                index += 1z
            this.pop_id()
        this.modal_end(ctx)
        return MessageBoxResult(button_index = chosen, dismissed = dismissed)

    public editable function popup_menu(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        items: span[str],
        enabled: bool = true,
        checked_mask: ulong = 0ul,
        disabled_mask: ulong = 0ul,
    ) -> PopupMenuFrame:
        let id = this.make_id(id_label)
        let count = int<-items.len
        if count <= 0:
            if this.open_popup_id == id:
                this.open_popup_id = 0ul
                this.popup_rect = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
            return PopupMenuFrame(chosen = -1, closed = true)
        let opening = this.open_popup_id != id
        if opening:
            this.open_popup_id = id
            this.popup_highlight = popup_first_enabled(count, disabled_mask)
            this.focus_id = id
            this.focus_visible = true
        let item_height = this.theme.control_height
        let padding = this.theme.padding * 0.5
        let popup_height = float<-count * item_height + padding * 2.0
        let screen = this.viewport_rect(ctx)
        var popup_x = x
        var popup_y = y
        if screen.width > 0.0 and popup_x + width > screen.x + screen.width:
            let high_x = screen.x + screen.width - width
            popup_x = clampf(popup_x, screen.x, if high_x < screen.x: screen.x else: high_x)
        if screen.height > 0.0 and popup_y + popup_height > screen.y + screen.height:
            let high_y = screen.y + screen.height - popup_height
            popup_y = clampf(popup_y, screen.y, if high_y < screen.y: screen.y else: high_y)
        let popup_rect = types_mod.Rect(
            x = popup_x,
            y = popup_y,
            width = width,
            height = popup_height,
        )
        this.popup_rect = popup_rect
        var chosen: int = -1
        var closed = false
        let mouse_inside = popup_rect.contains(this.mouse)
        var hovered_index: int = -1
        if enabled and mouse_inside:
            let relative_y = this.mouse.y - (popup_y + padding)
            if relative_y >= 0.0:
                let candidate = int<-(relative_y / item_height)
                if candidate >= 0 and candidate < count:
                    let bit = bit64(ptr_uint<-candidate)
                    if (disabled_mask & bit) == 0ul:
                        hovered_index = candidate
                        this.popup_highlight = candidate
        if enabled:
            if (
                not opening
                and (this.mouse_pressed or this.mouse_right_pressed)
                and not mouse_inside
            ):
                closed = true
            if mouse_inside and this.mouse_pressed and hovered_index >= 0:
                if (disabled_mask & bit64(ptr_uint<-hovered_index)) == 0ul:
                    chosen = hovered_index
                    closed = true
            if ctx.input.key_pressed(input_mod.KEY_ESCAPE):
                closed = true
            if ctx.input.key_pressed(input_mod.KEY_UP):
                let target = popup_next_enabled(
                    count,
                    this.popup_highlight,
                    -1,
                    disabled_mask,
                )
                if target >= 0:
                    this.popup_highlight = target
            if ctx.input.key_pressed(input_mod.KEY_DOWN):
                let target = popup_next_enabled(
                    count,
                    this.popup_highlight,
                    1,
                    disabled_mask,
                )
                if target >= 0:
                    this.popup_highlight = target
            if ctx.input.key_pressed(input_mod.KEY_RETURN):
                if (
                    this.popup_highlight >= 0
                    and this.popup_highlight < count
                    and (disabled_mask & bit64(ptr_uint<-this.popup_highlight)) == 0ul
                ):
                    chosen = this.popup_highlight
                    closed = true
        if closed:
            this.open_popup_id = 0ul
            this.popup_rect = types_mod.Rect(x = 0.0, y = 0.0, width = 0.0, height = 0.0)
            this.popup_highlight = 0
            if this.focus_id == id:
                this.focus_id = 0ul
                this.focus_visible = false
        else:
            this.push_layers(
                UI_POPUP_LAYER,
                UI_POPUP_IMAGE_LAYER,
                UI_POPUP_TEXT_LAYER,
                UI_POPUP_DETAIL_LAYER,
            )
            let old_clip_depth = this.clip_depth
            if this.clip_depth > 0z:
                ctx.clear_scissor()
            this.draw_rounded(
                ctx,
                popup_x + 1.0,
                popup_y + 2.0,
                width,
                popup_height,
                this.theme.radius + 2.0,
                types_mod.rgba(4ub, 6ub, 5ub, 110ub),
            )
            this.draw_box(
                ctx,
                popup_x,
                popup_y,
                width,
                popup_height,
                this.theme.radius,
                this.theme.panel,
                this.theme.border_bright,
                1.0,
            )
            let font = this.active_font(ctx)
            let size = this.theme.font_size
            let pad = this.theme.padding * 0.75
            let check_column = checked_mask != 0ul
            var index: ptr_uint = 0
            while index < items.len:
                let item_label = unsafe: read(items.data + index)
                let row_y = popup_y + padding + float<-index * item_height
                let item_bit = bit64(index)
                let item_disabled = (disabled_mask & item_bit) != 0ul
                let item_checked = (checked_mask & item_bit) != 0ul
                let row_hover = (
                    enabled
                    and not item_disabled
                    and mouse_inside
                    and int<-index == hovered_index
                )
                if (
                    not item_disabled
                    and (int<-index == this.popup_highlight or row_hover)
                ):
                    this.draw_rounded(
                        ctx,
                        popup_x + 2.0,
                        row_y + 1.0,
                        if width > 4.0: width - 4.0 else: 0.0,
                        if item_height > 2.0: item_height - 2.0 else: 0.0,
                        this.theme.radius,
                        with_alpha(this.theme.panel_hover, 180ub),
                    )
                if item_checked and not item_disabled:
                    this.draw_picker_dot(
                        ctx,
                        popup_x + pad + 3.0,
                        row_y + item_height * 0.5,
                        3.0,
                        this.theme.accent,
                    )
                let metrics = font.measure(item_label, size)
                let text_x = popup_x + pad + (if check_column: 12.0 else: 0.0)
                let available = if popup_x + width > text_x + pad: width - pad * 2.0 - (if check_column: 12.0 else: 0.0) else: 0.0
                this.draw_text_raw(
                    ctx,
                    item_label,
                    text_x,
                    row_y + (item_height - metrics.height) * 0.5,
                    available,
                    size,
                    if not enabled or item_disabled: this.theme.disabled_text else: if int<-index == this.popup_highlight: this.theme.accent else: this.theme.text,
                    text_mod.TextAlign.left,
                    false,
                    this.text_layer,
                )
                index += 1z
            if old_clip_depth > 0z:
                ctx.set_scissor(this.clip_stack[old_clip_depth - 1z])
            this.pop_layers()
        return PopupMenuFrame(chosen = chosen, closed = closed)

    public editable function table_header_bar(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        x: float,
        y: float,
        width: float,
        height: float,
        labels: span[str],
        sort_column: int,
        descending: bool = false,
        enabled: bool = true,
    ) -> int:
        let count = int<-labels.len
        if count <= 0 or width <= 0.0:
            return -1
        let column_width = width / float<-count
        var clicked_column: int = -1
        this.push_id(id_label)
        var index: ptr_uint = 0
        var column_x = x
        while index < labels.len:
            let label = unsafe: read(labels.data + index)
            if this.table_header(
                ctx,
                label,
                column_x,
                y,
                column_width,
                height,
                int<-index == sort_column,
                descending,
                enabled,
            ):
                clicked_column = int<-index
            column_x += column_width
            index += 1z
        this.pop_id()
        return clicked_column

    public editable function text_input_box(
        ctx: ref[context_mod.EngineContext],
        id_label: str,
        title: str,
        message: str,
        x: float,
        y: float,
        width: float,
        height: float,
        text: ref[string_mod.String],
        buttons: span[str],
        max_len: ptr_uint = 0,
        password: bool = false,
    ) -> TextInputBoxResult:
        let modal = this.modal_begin(
            ctx,
            id_label,
            title,
            x,
            y,
            width,
            height,
            true,
        )
        var dismissed = modal.close_requested
        var submitted = false
        var chosen: int = -1
        let count = int<-buttons.len
        let button_h = 30.0
        let input_h = 32.0
        let spacing = 8.0
        let button_y = modal.content.y + modal.content.height - button_h
        let input_y = button_y - input_h - spacing
        let message_height = if input_y > modal.content.y + 4.0: input_y - modal.content.y - spacing else: 0.0
        if message.len > 0 and message_height > 0.0 and modal.content.width > 0.0:
            this.draw_wrapped_clipped(
                ctx,
                message,
                modal.content.x,
                modal.content.y,
                modal.content.width,
                message_height,
                this.theme.font_size,
                this.theme.text,
                text_mod.TextAlign.left,
                true,
            )
        this.push_id(id_label)
        if modal.content.width > 0.0 and input_h > 0.0 and input_y >= modal.content.y:
            let input_result = this.text_input(
                ctx,
                "input",
                modal.content.x,
                input_y,
                modal.content.width,
                input_h,
                text,
                true,
                max_len,
                password,
            )
            if input_result.submitted:
                submitted = true
                dismissed = true
        if count > 0 and modal.content.width > 0.0 and modal.content.height >= button_h:
            let gap = 6.0
            var button_width = (modal.content.width - gap * float<-(count - 1)) / float<-count
            if button_width > 140.0:
                button_width = 140.0
            let total_width = button_width * float<-count + gap * float<-(count - 1)
            var button_x = modal.content.x + (modal.content.width - total_width) * 0.5
            var index: ptr_uint = 0
            while index < buttons.len:
                let label = unsafe: read(buttons.data + index)
                if this.button(
                    ctx,
                    label,
                    button_x,
                    button_y,
                    button_width,
                    button_h,
                    true,
                    if index == 0z: ButtonKind.primary else: ButtonKind.normal,
                ):
                    chosen = int<-index
                    dismissed = true
                button_x += button_width + gap
                index += 1z
        this.pop_id()
        this.modal_end(ctx)
        return TextInputBoxResult(
            button_index = chosen,
            submitted = submitted,
            dismissed = dismissed,
        )


function selection_bounds(cursor: ptr_uint, anchor: ptr_uint) -> SelectionRange:
    if anchor < cursor:
        return SelectionRange(start = anchor, end = cursor)
    return SelectionRange(start = cursor, end = anchor)


function utf8_prev_boundary(text: str, index: ptr_uint) -> ptr_uint:
    var position = index
    if position > text.len:
        position = text.len
    while position > 0:
        position -= 1
        let value = text.byte_at(position)
        if (value & 0xC0) != 0x80:
            return position
    return 0


function utf8_next_boundary(text: str, index: ptr_uint) -> ptr_uint:
    if index >= text.len:
        return text.len
    let length = encoding.utf8_codepoint_length(text.byte_at(index))
    let step = if length == 0: 1z else: length
    let next = index + step
    if next > text.len:
        return text.len
    return next


function utf8_count_before(text: str, byte_index: ptr_uint) -> ptr_uint:
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len and index < byte_index:
        let next = utf8_next_boundary(text, index)
        if next <= index:
            break
        index = next
        count += 1
    return count


function cursor_from_x(
    font: text_mod.Font,
    text: str,
    size: float,
    target_x: float,
) -> ptr_uint:
    if text.len == 0 or target_x <= 0.0:
        return 0z
    var best: ptr_uint = 0
    var best_distance = target_x
    var index: ptr_uint = 0
    while index < text.len:
        let next = utf8_next_boundary(text, index)
        if next <= index:
            break
        let width = font.measure(text.slice(0, next), size).width
        let difference = width - target_x
        let distance = if difference < 0.0: -difference else: difference
        if distance <= best_distance:
            best_distance = distance
            best = next
        if width > target_x:
            break
        index = next
    return best


function insert_filtered_text(
    text: ref[string_mod.String],
    value: str,
    cursor: ptr_uint,
    max_len: ptr_uint,
) -> TextInsertResult:
    var position = cursor
    if position > text.len():
        position = text.len()
    var changed = false
    var index: ptr_uint = 0
    while index < value.len:
        let decoded = encoding.decode_utf8_codepoint(value, index)
        match decoded:
            Option.some as payload:
                let codepoint = payload.value
                let length = encoding.utf8_codepoint_length(value.byte_at(index))
                let step = if length == 0: 1z else: length
                if codepoint >= 32u and codepoint != 127u:
                    if max_len == 0z or text.len() + step <= max_len:
                        let chunk = value.slice(index, step)
                        text.insert(position, chunk)
                        position += step
                        changed = true
                index += step
            Option.none:
                index += 1
    return TextInsertResult(cursor = position, changed = changed)


function round_int(value: float) -> int:
    if value >= 0.0:
        return int<-(value + 0.5)
    return -int<-(-value + 0.5)


function buffer_insert(target: ref[str_buffer[64]], cursor: ptr_uint, value: str) -> void:
    if value.len == 0:
        return
    let current = target.as_str()
    var offset = cursor
    if offset > current.len:
        offset = current.len
    if current.len + value.len > target.capacity():
        return
    var rebuilt: str_buffer[64]
    rebuilt.append(current.slice(0, offset))
    rebuilt.append(value)
    rebuilt.append(current.slice(offset, current.len - offset))
    target.assign(rebuilt.as_str())


function buffer_remove_range(
    target: ref[str_buffer[64]],
    start: ptr_uint,
    count: ptr_uint,
) -> void:
    if count == 0z:
        return
    let current = target.as_str()
    if start >= current.len:
        return
    var actual = count
    if actual > current.len - start:
        actual = current.len - start
    var rebuilt: str_buffer[64]
    rebuilt.append(current.slice(0, start))
    if start + actual < current.len:
        rebuilt.append(current.slice(start + actual, current.len - start - actual))
    target.assign(rebuilt.as_str())


function buffer_contains_sign_outside(
    text: str,
    skip_start: ptr_uint,
    skip_end: ptr_uint,
) -> bool:
    var index: ptr_uint = 0
    while index < text.len:
        if index >= skip_start and index < skip_end:
            index += 1
            continue
        let value = text.byte_at(index)
        if value == 45ub or value == 43ub:
            return true
        index += 1
    return false


function buffer_contains_dot_outside(
    text: str,
    skip_start: ptr_uint,
    skip_end: ptr_uint,
) -> bool:
    var index: ptr_uint = 0
    while index < text.len:
        if index >= skip_start and index < skip_end:
            index += 1
            continue
        let value = text.byte_at(index)
        if value == 46ub or value == 44ub:
            return true
        index += 1
    return false


function parse_numeric_buffer(
    buffer: str,
    is_int: bool,
    minimum: float,
    maximum: float,
    fallback: float,
) -> float:
    if buffer.len == 0:
        return clampf(fallback, minimum, maximum)
    if is_int:
        if buffer.equal("-") or buffer.equal("+"):
            return clampf(fallback, minimum, maximum)
        let parsed = parse_mod.parse_int(buffer, 10)
        return clampf(float<-parsed, minimum, maximum)
    if (
        buffer.equal(".")
        or buffer.equal("-")
        or buffer.equal("+")
        or buffer.equal("-.")
        or buffer.equal("+.")
    ):
        return clampf(fallback, minimum, maximum)
    let parsed = parse_mod.parse_float(buffer)
    return clampf(parsed, minimum, maximum)


function insert_filtered_multiline_text(
    text: ref[string_mod.String],
    value: str,
    cursor: ptr_uint,
    max_len: ptr_uint,
) -> TextInsertResult:
    var position = cursor
    if position > text.len():
        position = text.len()
    var changed = false
    var index: ptr_uint = 0
    while index < value.len:
        let decoded = encoding.decode_utf8_codepoint(value, index)
        match decoded:
            Option.some as payload:
                let codepoint = payload.value
                let length = encoding.utf8_codepoint_length(value.byte_at(index))
                let step = if length == 0: 1z else: length
                if codepoint == 13u:
                    index += step
                    continue
                let allowed = codepoint >= 32u and codepoint != 127u or codepoint == 10u
                if allowed:
                    if max_len == 0z or text.len() + step <= max_len:
                        let chunk = value.slice(index, step)
                        text.insert(position, chunk)
                        position += step
                        changed = true
                index += step
            Option.none:
                index += 1
    return TextInsertResult(cursor = position, changed = changed)


function text_area_line_bounds(
    font: text_mod.Font,
    text: str,
    cursor: ptr_uint,
    size: float,
    wrap_width: float,
) -> SelectionRange:
    if text.len == 0:
        return SelectionRange(start = 0z, end = 0z)
    let trailing_newline = text.byte_at(text.len - 1) == 10ub
    var scan: ptr_uint = 0
    var line_count: int = 0
    var last_start: ptr_uint = 0
    var last_end: ptr_uint = 0
    while scan < text.len:
        let maybe_line = font.next_line(text, scan, size, wrap_width)
        match maybe_line:
            Option.some as payload:
                let line = payload.value
                last_start = line.start
                last_end = line.end
                if cursor >= line.start and cursor < line.next_start:
                    return SelectionRange(start = line.start, end = line.end)
                line_count += 1
                scan = line.next_start
            Option.none:
                break
    if trailing_newline and cursor >= text.len:
        return SelectionRange(start = text.len, end = text.len)
    if line_count > 0:
        return SelectionRange(start = last_start, end = last_end)
    return SelectionRange(start = text.len, end = text.len)


function text_area_cursor_from_point(
    font: text_mod.Font,
    text: str,
    size: float,
    wrap_width: float,
    local_x: float,
    local_y: float,
) -> ptr_uint:
    if text.len == 0 or wrap_width <= 0.0:
        return 0z
    let line_h = font.line_height(size)
    var target_line: int = 0
    if local_y > 0.0:
        target_line = int<-(local_y / line_h)
    if target_line < 0:
        target_line = 0
    var line_index: int = 0
    var scan: ptr_uint = 0
    while scan < text.len:
        let maybe_line = font.next_line(text, scan, size, wrap_width)
        match maybe_line:
            Option.some as payload:
                let line = payload.value
                if line_index == target_line:
                    var best = line.start
                    var best_distance = if local_x >= 0.0: local_x else: -local_x
                    var position = line.start
                    while position < line.end:
                        let next_pos = utf8_next_boundary(text, position)
                        if next_pos <= position:
                            break
                        let width = font.measure(
                            text.slice(line.start, next_pos - line.start),
                            size,
                        ).width
                        let difference = width - local_x
                        let distance = if difference < 0.0: -difference else: difference
                        if distance <= best_distance:
                            best_distance = distance
                            best = next_pos
                        if width > local_x:
                            break
                        position = next_pos
                    return best
                line_index += 1
                scan = line.next_start
            Option.none:
                break
    return text.len


function text_area_move_vertical(
    font: text_mod.Font,
    text: str,
    size: float,
    wrap_width: float,
    cursor: ptr_uint,
    up: bool,
) -> ptr_uint:
    if text.len == 0 or wrap_width <= 0.0:
        return cursor
    let current = text_area_line_bounds(font, text, cursor, size, wrap_width)
    var target_x: float = 0.0
    if cursor > current.start:
        target_x = font.measure(
            text.slice(current.start, cursor - current.start),
            size,
        ).width
    let trailing_newline = text.byte_at(text.len - 1) == 10ub
    var line_count: int = 0
    var current_index: int = -1
    var scan: ptr_uint = 0
    while scan < text.len:
        let maybe_line = font.next_line(text, scan, size, wrap_width)
        match maybe_line:
            Option.some as payload:
                let line = payload.value
                if line.start == current.start:
                    current_index = line_count
                line_count += 1
                scan = line.next_start
            Option.none:
                break
    if trailing_newline and current.start == text.len:
        current_index = line_count
    if current_index < 0:
        if trailing_newline:
            current_index = line_count
        else:
            current_index = if line_count > 0: line_count - 1 else: 0
    let target_index = current_index + (if up: -1 else: 1)
    if target_index < 0:
        return current.start
    if target_index > line_count:
        return text.len
    if trailing_newline:
        if target_index == line_count:
            return text.len
    else if target_index >= line_count:
        return text.len
    scan = 0
    var index: int = 0
    while scan < text.len:
        let maybe_line = font.next_line(text, scan, size, wrap_width)
        match maybe_line:
            Option.some as payload:
                let line = payload.value
                if index == target_index:
                    var best = line.start
                    var best_distance = target_x
                    var position = line.start
                    while position < line.end:
                        let next_pos = utf8_next_boundary(text, position)
                        if next_pos <= position:
                            break
                        let width = font.measure(
                            text.slice(line.start, next_pos - line.start),
                            size,
                        ).width
                        let difference = width - target_x
                        let distance = if difference < 0.0: -difference else: difference
                        if distance <= best_distance:
                            best_distance = distance
                            best = next_pos
                        if width > target_x:
                            break
                        position = next_pos
                    return best
                index += 1
                scan = line.next_start
            Option.none:
                break
    return text.len


function bit64(index: ptr_uint) -> ulong:
    if index >= 64z:
        return 0ul
    return 1ul << ulong<-index


function popup_first_enabled(count: int, disabled_mask: ulong) -> int:
    var index: int = 0
    while index < count:
        if (disabled_mask & bit64(ptr_uint<-index)) == 0ul:
            return index
        index += 1
    return -1


function popup_next_enabled(
    count: int,
    current: int,
    delta: int,
    disabled_mask: ulong,
) -> int:
    if count <= 0:
        return -1
    var candidate = current
    if candidate < 0:
        candidate = if delta < 0: count else: -1
    var steps: int = 0
    while steps < count:
        candidate += delta
        if candidate >= count:
            candidate = 0
        if candidate < 0:
            candidate = count - 1
        if (disabled_mask & bit64(ptr_uint<-candidate)) == 0ul:
            return candidate
        steps += 1
    return -1
