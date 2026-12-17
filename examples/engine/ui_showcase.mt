## Full UI toolkit showcase: themed cards, layout helpers, buttons, choices,
## numeric fields, RGBA/HSV color pickers, single/multi-line text input,
## dropdowns, tabs, scrollable lists, collapsing headers, grids, plots,
## popup/modal/message boxes, tooltips, progress bars, and images.
##
## Run with:
##   mtc run examples/engine/ui_showcase.mt -I .
## Set MT_ENGINE_SMOKE_FRAMES=5 for an automated short run.

import std.engine.context as context_mod
import std.engine.gfx.text as text_mod
import std.engine.input as input_mod
import std.engine.types as types_mod
import std.engine.ui as ui_mod
import std.engine.window as window_mod
import std.env as env
import std.parse as parse
import std.stdio as stdio
import std.string as string_mod


function main() -> int:
    var config = context_mod.EngineConfig.create()
    config.title = "MilkTea Engine UI Showcase"
    config.width = 1080
    config.height = 720
    config.resizable = true

    var ctx = context_mod.EngineContext.create_windowed(config)
    defer: ctx.release()

    let assets_mount = ctx.vfs.mount_directory("assets://", "examples/raylib/resources").unwrap()
    let _ = assets_mount
    var font_data = ctx.vfs.read_bytes("assets://anonymous_pro_bold.ttf").unwrap()
    defer: font_data.release()
    let ranges = text_mod.default_ranges()
    var font = ctx.font_load_ttf(font_data.as_span(), 24.0, ranges.as_span()) else:
        fatal(c"ui_showcase: could not build TTF font")
    defer: ctx.font_release(ref_of(font))

    var ui = ui_mod.Ui.create()
    ui.set_font(font)

    var title_text = string_mod.String.from_str("Milk Tea")
    defer: title_text.release()
    var selected_tab: int = 0
    var checkbox_on = true
    var radio_index: int = 0
    var toggle_on = false
    var volume: float = 0.65
    var progress_value: float = 0.25
    var combo_index: int = 1
    var selected_row: int = 0
    var accent_color = types_mod.rgba(232ub, 178ub, 90ub, 255ub)
    var scroll = ui_mod.ScrollState.create()
    var modal_open = false
    var menu_open = false
    var menu_x = 0.0
    var menu_y = 0.0
    var replicas: int = 3
    var amount: int = 42
    var weight: float = 1.25
    var budget: float = 0.55
    var notes_open = true
    var grid_selected: int = -1
    var notes = string_mod.String.from_str("Multi-line notes wrap inside the text area.")
    defer: notes.release()
    var last_action = "Ready"

    let tabs = array[str, 3]("Controls", "List", "Settings")
    let quality_options = array[str, 3]("Balanced", "High quality", "Fast")
    let list_entries = array[str, 10](
        "Frame graph",
        "Render pass",
        "Scene tree",
        "Audio mixer",
        "Asset catalog",
        "Texture atlas",
        "Input mapping",
        "Particle pool",
        "Font metrics",
        "Shader cache",
    )

    var smoke_frames: ulong = 0
    match env.get("MT_ENGINE_SMOKE_FRAMES"):
        Option.some as payload:
            smoke_frames = ulong<-parse.parse_int(payload.value, 10)
        Option.none:
            pass

    var frames: ulong = 0
    while ctx.begin_frame(window_mod.ticks_ns()):
        if ctx.input.key_pressed(input_mod.KEY_ESCAPE) and not modal_open:
            ctx.request_quit()
        progress_value += float<-ctx.dt() * 0.08
        if progress_value > 1.0:
            progress_value = 0.0
        ctx.clear(types_mod.ColorF.from_rgba(0.062, 0.074, 0.066, 1.0))
        ui.begin(ref_of(ctx))
        let screen = ui.viewport_rect(ref_of(ctx))
        let sidebar_width = 264.0
        let gap = 10.0
        if not modal_open:
            let sidebar = ui.card(
                ref_of(ctx),
                12.0,
                12.0,
                sidebar_width,
                screen.height - 24.0,
                "WIDGET GALLERY",
                ui.theme.accent,
            )
            var cx = sidebar.x
            var cy = sidebar.y
            cy = ui.section_header(ref_of(ctx), "BUTTONS", cx, cy, sidebar.width)
            cy += 6.0
            var button_row = ui_mod.UiLayout.row(cx, cy, sidebar.width, 30.0, 6.0)
            let first_button = button_row.next(76.0, 30.0)
            if ui.button(
                ref_of(ctx),
                "Primary",
                first_button.x,
                first_button.y,
                first_button.width,
                first_button.height,
                true,
                ui_mod.ButtonKind.primary,
            ):
                last_action = "Primary button"
            let second_button = button_row.next(76.0, 30.0)
            if ui.button(
                ref_of(ctx),
                "Danger",
                second_button.x,
                second_button.y,
                second_button.width,
                second_button.height,
                true,
                ui_mod.ButtonKind.danger,
            ):
                last_action = "Danger button"
            let third_button = button_row.remaining()
            if ui.button(
                ref_of(ctx),
                "Ghost",
                third_button.x,
                third_button.y,
                third_button.width,
                third_button.height,
                true,
                ui_mod.ButtonKind.ghost,
            ):
                last_action = "Ghost button"
            ui.tooltip_over(
                ref_of(ctx),
                first_button,
                "Primary actions use the accent color",
            )
            cy += 38.0

            cy = ui.section_header(ref_of(ctx), "CHOICES", cx, cy, sidebar.width)
            cy += 6.0
            checkbox_on = ui.checkbox(ref_of(ctx), "Enable VSync", cx, cy, sidebar.width, checkbox_on)
            cy += 28.0
            if ui.radio(ref_of(ctx), "Low power", cx, cy, sidebar.width, radio_index == 0):
                radio_index = 0
            cy += 26.0
            if ui.radio(ref_of(ctx), "Balanced", cx, cy, sidebar.width, radio_index == 1):
                radio_index = 1
            cy += 26.0
            if ui.radio(ref_of(ctx), "Maximum", cx, cy, sidebar.width, radio_index == 2):
                radio_index = 2
            cy += 30.0
            toggle_on = ui.toggle(ref_of(ctx), "Mute audio", cx, cy, sidebar.width, toggle_on)
            cy += 36.0

            cy = ui.section_header(ref_of(ctx), "VALUES", cx, cy, sidebar.width)
            cy += 6.0
            let volume_label_h = ui.label(
                ref_of(ctx), "Volume", cx, cy, sidebar.width, ui.theme.small_size, ui.theme.muted
            )
            volume = ui.slider(
                ref_of(ctx),
                "volume_slider",
                cx,
                cy + volume_label_h,
                sidebar.width,
                volume,
                0.0,
                1.0,
            )
            cy += volume_label_h + ui.theme.slider_height + 4.0
            ui.progress_bar(
                ref_of(ctx),
                cx,
                cy,
                sidebar.width,
                16.0,
                progress_value,
                1.0,
                "Progress",
            )
            cy += 28.0

            cy = ui.section_header(ref_of(ctx), "TEXT & DROPDOWN", cx, cy, sidebar.width)
            cy += 6.0
            let input_result = ui.text_input(
                ref_of(ctx),
                "player_name",
                cx,
                cy,
                sidebar.width,
                32.0,
                ref_of(title_text),
                true,
                64z,
                false,
                "Enter a name",
            )
            if input_result.submitted:
                last_action = "Name submitted"
            cy += 40.0
            combo_index = ui.combo(
                ref_of(ctx),
                "quality_combo",
                cx,
                cy,
                sidebar.width,
                30.0,
                combo_index,
                quality_options.as_span(),
            )

            let modal_y = sidebar.y + sidebar.height - 34.0
            if ui.button(
                ref_of(ctx),
                "Popup Menu",
                cx,
                modal_y - 76.0,
                sidebar.width,
                30.0,
                true,
                ui_mod.ButtonKind.normal,
            ):
                menu_open = true
                menu_x = 12.0 + sidebar_width + gap + 20.0
                menu_y = 80.0
            if ui.button(
                ref_of(ctx),
                "Open Dialog",
                cx,
                modal_y,
                sidebar.width,
                30.0,
                true,
                ui_mod.ButtonKind.active,
            ):
                modal_open = true
            if ui.button(
                ref_of(ctx),
                "Quit",
                cx,
                modal_y - 38.0,
                sidebar.width,
                30.0,
                true,
                ui_mod.ButtonKind.ghost,
            ):
                ctx.request_quit()

            let main_x = 12.0 + sidebar_width + gap
            let main_width = screen.width - main_x - 12.0
            let main_content = ui.card(
                ref_of(ctx),
                main_x,
                12.0,
                main_width,
                screen.height - 24.0,
                "WORKSPACE",
                ui.theme.accent2,
            )
            var tab_x = main_content.x
            let tab_width = if main_content.width > 30.0: (main_content.width - 12.0) / 3.0 else: 0.0
            for tab_index, tab_label in tabs:
                if ui.tab(
                    ref_of(ctx),
                    tab_label,
                    tab_x,
                    main_content.y,
                    tab_width,
                    30.0,
                    selected_tab == int<-tab_index,
                ):
                    selected_tab = int<-tab_index
                tab_x += tab_width + 6.0
            let body_y = main_content.y + 42.0
            let body_height = main_content.height - 42.0
            ui.separator(ref_of(ctx), main_content.x, body_y - 4.0, main_content.width)

            if selected_tab == 0:
                var cy2 = body_y + 8.0
                cy2 = ui.section_header(
                    ref_of(ctx),
                    "COLOR PICKER",
                    main_content.x,
                    cy2,
                    main_content.width,
                )
                cy2 += 8.0
                let picker_width = if main_content.width > 280.0: 280.0 else: main_content.width
                accent_color = ui.color_picker(
                    ref_of(ctx),
                    "accent_picker",
                    main_content.x,
                    cy2,
                    picker_width,
                    96.0,
                    accent_color,
                )
                let swatch_x = main_content.x + picker_width + 16.0
                ui.swatch(ref_of(ctx), swatch_x, cy2, 54.0, 36.0, accent_color, true)
                ui.label(
                    ref_of(ctx),
                    "Selected accent",
                    swatch_x + 64.0,
                    cy2 + 10.0,
                    main_content.width - picker_width - 80.0,
                    ui.theme.small_size,
                    ui.theme.muted,
                )
                ui.swatch(
                    ref_of(ctx),
                    swatch_x,
                    cy2 + 46.0,
                    54.0,
                    36.0,
                    types_mod.rgba(142ub, 192ub, 124ub, 255ub),
                    false,
                )
                ui.label(
                    ref_of(ctx),
                    "Secondary accent",
                    swatch_x + 64.0,
                    cy2 + 56.0,
                    main_content.width - picker_width - 80.0,
                    ui.theme.small_size,
                    ui.theme.muted,
                )
                let hsv_y = cy2 + 112.0
                let picker2_width = if main_content.width > 280.0: 280.0 else: main_content.width
                accent_color = ui.color_picker_hsv(
                    ref_of(ctx),
                    "accent_hsv",
                    main_content.x,
                    hsv_y,
                    picker2_width,
                    96.0,
                    accent_color,
                )
                let side_x = main_content.x + picker2_width + 16.0
                let side_width = if main_content.width > picker2_width + 16.0: main_content.width - picker2_width - 16.0 else: 0.0
                ui.label(
                    ref_of(ctx),
                    "HSV picker: drag the saturation/value square plus hue and alpha bars.",
                    side_x,
                    hsv_y,
                    side_width,
                    ui.theme.small_size,
                    ui.theme.muted,
                    text_mod.TextAlign.left,
                    true,
                )
                let progress_width = if side_width > 240.0: 240.0 else: side_width
                ui.progress_bar(
                    ref_of(ctx),
                    side_x,
                    hsv_y + 32.0,
                    progress_width,
                    22.0,
                    volume,
                    1.0,
                    "Volume level",
                    accent_color,
                )
                var helpers_y = hsv_y + 116.0
                var helper_label = ui_mod.UiLayout.column(
                    main_content.x,
                    helpers_y,
                    main_content.width,
                    body_height - 180.0,
                    8.0,
                )
                let helper_text = helper_label.next(0.0, 24.0)
                ui.label(
                    ref_of(ctx),
                    "Click a widget, Tab between controls, and use arrows on sliders and dropdowns.",
                    helper_text.x,
                    helper_text.y,
                    helper_text.width,
                    ui.theme.font_size,
                    ui.theme.muted,
                    text_mod.TextAlign.left,
                    true,
                )
                helpers_y += 80.0
                ui.separator(ref_of(ctx), main_content.x, helpers_y, main_content.width)
                ui.label(
                    ref_of(ctx),
                    "The dialog button opens a modal panel with a backdrop scrim.",
                    main_content.x,
                    helpers_y + 12.0,
                    main_content.width,
                    ui.theme.font_size,
                    ui.theme.text,
                    text_mod.TextAlign.left,
                    true,
                )
            else if selected_tab == 1:
                let list_top = body_y + 8.0
                let list_height = body_height - 16.0
                let content = ui.scroll_begin(
                    ref_of(ctx),
                    "objects_scroll",
                    main_content.x,
                    list_top,
                    main_content.width,
                    list_height,
                    ref_of(scroll),
                    10.0 * 46.0 + 8.0,
                )
                for entry_index, entry_title in list_entries:
                    let row_y = content.y + (float<-entry_index) * 46.0
                    if ui.list_row(
                        ref_of(ctx),
                        entry_title,
                        entry_title,
                        "Scrollable object entry",
                        content.x + 2.0,
                        row_y,
                        content.width - 4.0,
                        44.0,
                        selected_row == int<-entry_index,
                        true,
                        accent_color,
                    ):
                        selected_row = int<-entry_index
                        last_action = "Selected list row"
                ui.scroll_end(ref_of(ctx))
            else:
                var settings_y = body_y + 8.0
                settings_y = ui.section_header(
                    ref_of(ctx),
                    "PROJECT SETTINGS",
                    main_content.x,
                    settings_y,
                    main_content.width,
                )
                settings_y += 8.0
                checkbox_on = ui.checkbox(
                    ref_of(ctx),
                    "Retro pixel filtering",
                    main_content.x,
                    settings_y,
                    main_content.width,
                    checkbox_on,
                )
                settings_y += 34.0
                toggle_on = ui.toggle(
                    ref_of(ctx),
                    "Stream audio assets",
                    main_content.x,
                    settings_y,
                    main_content.width,
                    toggle_on,
                )
                settings_y += 38.0
                if ui.radio(
                    ref_of(ctx),
                    "Debug overlay on",
                    main_content.x,
                    settings_y,
                    main_content.width,
                    radio_index == 2,
                ):
                    radio_index = 2
                settings_y += 30.0
                combo_index = ui.combo(
                    ref_of(ctx),
                    "settings_quality",
                    main_content.x,
                    settings_y,
                    if main_content.width > 320.0: 320.0 else: main_content.width,
                    30.0,
                    combo_index,
                    quality_options.as_span(),
                )
                settings_y += 46.0
                var number_row = ui_mod.UiLayout.row(
                    main_content.x,
                    settings_y,
                    main_content.width,
                    28.0,
                    8.0,
                )
                let spinner_rect = number_row.next(130.0, 28.0)
                replicas = ui.spinner(
                    ref_of(ctx),
                    "settings_replicas",
                    spinner_rect.x,
                    spinner_rect.y,
                    spinner_rect.width,
                    spinner_rect.height,
                    replicas,
                    1,
                    8,
                    1,
                )
                let int_rect = number_row.next(130.0, 28.0)
                amount = ui.value_box_int(
                    ref_of(ctx),
                    "settings_amount",
                    int_rect.x,
                    int_rect.y,
                    int_rect.width,
                    int_rect.height,
                    amount,
                    0,
                    999,
                )
                let float_rect = number_row.next(130.0, 28.0)
                weight = ui.value_box_float(
                    ref_of(ctx),
                    "settings_weight",
                    float_rect.x,
                    float_rect.y,
                    float_rect.width,
                    float_rect.height,
                    weight,
                    0.25,
                    8.0,
                )
                settings_y += 38.0
                var value_row = ui_mod.UiLayout.row(
                    main_content.x,
                    settings_y,
                    main_content.width,
                    28.0,
                    8.0,
                )
                let drag_rect = value_row.next(170.0, 28.0)
                weight = ui.drag_float(
                    ref_of(ctx),
                    "settings_drag",
                    drag_rect.x,
                    drag_rect.y,
                    drag_rect.width,
                    drag_rect.height,
                    weight,
                    0.25,
                    8.0,
                    true,
                    0.02,
                )
                let bar_rect = value_row.remaining()
                budget = ui.slider_bar(
                    ref_of(ctx),
                    "settings_budget",
                    bar_rect.x,
                    bar_rect.y,
                    bar_rect.width,
                    budget,
                    0.0,
                    1.0,
                    "Budget",
                    "",
                    true,
                    28.0,
                )
                settings_y += 36.0
                notes_open = ui.collapsing_header(
                    ref_of(ctx),
                    "settings_notes_header",
                    "Notes",
                    main_content.x,
                    settings_y,
                    main_content.width,
                    notes_open,
                )
                settings_y += 32.0
                if notes_open:
                    let notes_result = ui.text_area(
                        ref_of(ctx),
                        "settings_notes",
                        main_content.x,
                        settings_y,
                        main_content.width,
                        72.0,
                        ref_of(notes),
                        true,
                        256z,
                        "Type notes...",
                    )
                    if notes_result.changed:
                        last_action = "Notes edited"
                    settings_y += 80.0
                let grid_width = if main_content.width > 320.0: 320.0 else: main_content.width
                grid_selected = ui.grid(
                    ref_of(ctx),
                    "settings_grid",
                    main_content.x,
                    settings_y,
                    grid_width,
                    52.0,
                    6,
                    2,
                    grid_selected,
                    true,
                    3.0,
                )
                settings_y += 62.0
                ui.label(
                    ref_of(ctx),
                    "Settings are caller-owned values updated by the returned widget state.",
                    main_content.x,
                    settings_y,
                    main_content.width,
                    ui.theme.small_size,
                    ui.theme.dim,
                    text_mod.TextAlign.left,
                    true,
                )
        else:
            let modal_width = if screen.width > 520.0: 480.0 else: screen.width - 40.0
            let modal_height = 260.0
            let modal_x = (screen.width - modal_width) * 0.5
            let modal_y = (screen.height - modal_height) * 0.5
            let modal = ui.modal_begin(
                ref_of(ctx),
                "demo_modal",
                "About This Demo",
                modal_x,
                modal_y,
                modal_width,
                modal_height,
                true,
            )
            if modal.close_requested:
                modal_open = false
            ui.label(
                ref_of(ctx),
                "Every control is drawn by the engine UI toolkit using the sorted 2D batch. State stays explicit and headless-testable.",
                modal.content.x,
                modal.content.y,
                modal.content.width,
                ui.theme.font_size,
                ui.theme.text,
                text_mod.TextAlign.left,
                true,
            )
            ui.progress_bar(
                ref_of(ctx),
                modal.content.x,
                modal.content.y + 72.0,
                modal.content.width,
                16.0,
                progress_value,
                1.0,
                "Animated value",
                accent_color,
            )
            let close_y = modal.content.y + modal.content.height - 36.0
            if ui.button(
                ref_of(ctx),
                "Close",
                modal.content.x,
                close_y,
                110.0,
                32.0,
                true,
                ui_mod.ButtonKind.primary,
            ):
                modal_open = false
                last_action = "Dialog closed"
            if ui.button(
                ref_of(ctx),
                "Reset name",
                modal.content.x + 120.0,
                close_y,
                130.0,
                32.0,
            ):
                title_text.assign("Milk Tea")
                last_action = "Name reset"
            ui.modal_end(ref_of(ctx))
        if not modal_open and menu_open:
            let menu_result = ui.popup_menu(
                ref_of(ctx),
                "showcase_context",
                menu_x,
                menu_y,
                170.0,
                quality_options.as_span(),
            )
            if menu_result.closed:
                menu_open = false
                if menu_result.chosen >= 0:
                    combo_index = menu_result.chosen
                    last_action = "Menu selection"
        ui.end(ref_of(ctx))
        ctx.end_frame()
        frames += 1ul
        if smoke_frames > 0 and frames >= smoke_frames:
            ctx.request_quit()

    stdio.print_line(f"ui_showcase: frames=#{frames} action=#{last_action}")
    return 0
