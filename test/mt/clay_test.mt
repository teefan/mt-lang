## std.clay's contract with the Clay adapter: the C ABI the generated binding
## must match, a context's lifetime, frame state transitions, capacity limits
## and recovery, text measurement (slice bounds, cache resets, callback user
## data), layout geometry (sizing, aspect ratio, floating attachments,
## scrolling, wrapping) and the renderers' diagnostics.
## examples/clay_api_smoke.mt runs the headless path as a program; each test
## here owns one context, as a program would.

import std.c.clay as c
import std.clay as ui
import std.clay.raylib as clay_raylib
import std.clay.sdl3 as clay_sdl3
import std.sdl3 as sdl

## Pixels per byte the test measure reports; the tests change it to show what
## a replaced font has to do.
var g_weight: int = 8


function measure(
    user: ptr[void],
    bytes: const_ptr[ubyte],
    length: int,
    font_id: ushort,
    font_size: ushort,
    letter_spacing: ushort,
    out_size: ptr[ui.Size],
) -> void:
    unsafe:
        read(out_size).width = float<-(length * g_weight)
        read(out_size).height = float<-font_size


## Reads its width from the pointer given to `set_measure`.
function measure_weighted(
    user: ptr[void],
    bytes: const_ptr[ubyte],
    length: int,
    font_id: ushort,
    font_size: ushort,
    letter_spacing: ushort,
    out_size: ptr[ui.Size],
) -> void:
    let weight = unsafe: read(ptr[int]<-user)
    unsafe:
        read(out_size).width = float<-(length * weight)
        read(out_size).height = float<-font_size


function make_context(width: float, height: float) -> ui.Context:
    var ctx = ui.create(ui.config(width, height)).expect("std.clay could not create its context")
    expect(ui.set_measure(ctx, measure, null) == ui.Status.MT_CLAY_OK)
    return ctx


function start_frame(ctx: ui.Context, width: float, height: float) -> void:
    expect(ui.begin_frame(ctx, ui.input(width, height)) == ui.Status.MT_CLAY_OK)


function open_box(ctx: ui.Context, id: ui.Id, style: ui.Style) -> void:
    expect(ui.open(ctx, id, style) == ui.Status.MT_CLAY_OK)
    expect(ui.close(ctx) == ui.Status.MT_CLAY_OK)


function box_of(ctx: ui.Context, id: ui.Id) -> ui.Rect:
    return ui.bounds(ctx, id).expect("the element was not in the last layout")


## True when the context is in `state`; false when the handle no longer
## names a context.
function state_is(ctx: ui.Context, state: ui.State) -> bool:
    match ui.state(ctx):
        Option.some as current:
            return current.value == state
        Option.none:
            return false


function near(actual: float, expected: float) -> bool:
    let delta = actual - expected
    return delta < 0.01 and delta > -0.01


function expect_box(box: ui.Rect, x: float, y: float, width: float, height: float) -> void:
    expect(near(box.x, x) and near(box.y, y) and near(box.width, width) and near(box.height, height))


function solid(red: float, green: float, blue: float) -> ui.Style:
    var style = ui.style()
    style.background = ui.rgba(red, green, blue)
    return style


## Lays `value` out alone on one line and returns the width the measure gave it.
function line_width(ctx: ui.Context, value: str) -> float:
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("line_root"), ui.root_style())
    ui.open(ctx, ui.id("line"), ui.style())
    var style = ui.text_style()
    style.wrap = ui.Wrap.none
    expect(ui.text(ctx, value, style) == ui.Status.MT_CLAY_OK)
    ui.close(ctx)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    return box_of(ctx, ui.id("line")).width


@[test]
function test_clay_abi_records_match_the_generated_binding() -> void:
    # Vec2
    var layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_VEC2).expect("no Vec2 record")
    expect_eq(int<-layout.field_count, 2)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayVec2))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayVec2))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayVec2, x))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayVec2, y))
    expect_eq(int<-layout.types[0], int<-c.MtClayFieldType.MT_CLAY_TYPE_FLOAT32)
    # Size
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_SIZE).expect("no Size record")
    expect_eq(int<-layout.field_count, 2)
    expect_eq(int<-layout.size, int<-size_of (c.MtClaySize))
    expect_eq(int<-layout.align, int<-align_of (c.MtClaySize))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClaySize, width))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClaySize, height))
    # Rect
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_RECT).expect("no Rect record")
    expect_eq(int<-layout.field_count, 4)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayRect))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayRect))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayRect, x))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayRect, y))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayRect, width))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayRect, height))
    # Color
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_COLOR).expect("no Color record")
    expect_eq(int<-layout.field_count, 4)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayColor))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayColor))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayColor, r))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayColor, g))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayColor, b))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayColor, a))
    # Sizing
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_SIZING).expect("no Sizing record")
    expect_eq(int<-layout.field_count, 4)
    expect_eq(int<-layout.size, int<-size_of (c.MtClaySizing))
    expect_eq(int<-layout.align, int<-align_of (c.MtClaySizing))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClaySizing, mode))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClaySizing, min))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClaySizing, max))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClaySizing, percent))
    expect_eq(int<-layout.types[0], int<-c.MtClayFieldType.MT_CLAY_TYPE_INT32)
    # Padding
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_PADDING).expect("no Padding record")
    expect_eq(int<-layout.field_count, 4)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayPadding))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayPadding))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayPadding, left))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayPadding, right))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayPadding, top))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayPadding, bottom))
    expect_eq(int<-layout.types[0], int<-c.MtClayFieldType.MT_CLAY_TYPE_UINT16)
    # Border
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_BORDER).expect("no Border record")
    expect_eq(int<-layout.field_count, 5)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayBorder))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayBorder))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayBorder, left))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayBorder, right))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayBorder, top))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayBorder, bottom))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayBorder, between_children))
    # Config
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_CONFIG).expect("no Config record")
    expect_eq(int<-layout.field_count, 6)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayConfig))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayConfig))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayConfig, width))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayConfig, height))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayConfig, max_elements))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayConfig, max_words))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayConfig, frame_bytes))
    expect_eq(int<-layout.offsets[5], int<-offset_of (c.MtClayConfig, arena_bytes))
    expect_eq(int<-layout.types[5], int<-c.MtClayFieldType.MT_CLAY_TYPE_UINT32)
    # Input
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_INPUT).expect("no Input record")
    expect_eq(int<-layout.field_count, 6)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayInput))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayInput))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayInput, viewport))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayInput, pointer))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayInput, wheel))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayInput, dt))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayInput, pointer_down))
    expect_eq(int<-layout.offsets[5], int<-offset_of (c.MtClayInput, drag_scrolling))
    expect_eq(
        int<-layout.types[0], int<-c.MtClayFieldType.MT_CLAY_TYPE_NESTED + int<-c.MtClayAbiRecord.MT_CLAY_ABI_SIZE
    )
    expect_eq(int<-layout.types[4], int<-c.MtClayFieldType.MT_CLAY_TYPE_UINT8)
    # Element
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_ELEMENT).expect("no Element record")
    expect_eq(int<-layout.field_count, 24)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayElement))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayElement))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayElement, background))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayElement, border_color))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayElement, border))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayElement, width))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayElement, height))
    expect_eq(int<-layout.offsets[5], int<-offset_of (c.MtClayElement, padding))
    expect_eq(int<-layout.offsets[6], int<-offset_of (c.MtClayElement, image_key))
    expect_eq(int<-layout.offsets[7], int<-offset_of (c.MtClayElement, user_data))
    expect_eq(int<-layout.offsets[8], int<-offset_of (c.MtClayElement, corner_radius))
    expect_eq(int<-layout.offsets[9], int<-offset_of (c.MtClayElement, child_gap))
    expect_eq(int<-layout.offsets[10], int<-offset_of (c.MtClayElement, direction))
    expect_eq(int<-layout.offsets[11], int<-offset_of (c.MtClayElement, align_x))
    expect_eq(int<-layout.offsets[12], int<-offset_of (c.MtClayElement, align_y))
    expect_eq(int<-layout.offsets[13], int<-offset_of (c.MtClayElement, clip_horizontal))
    expect_eq(int<-layout.offsets[14], int<-offset_of (c.MtClayElement, clip_vertical))
    expect_eq(int<-layout.offsets[15], int<-offset_of (c.MtClayElement, attach_to))
    expect_eq(int<-layout.offsets[16], int<-offset_of (c.MtClayElement, attach_element))
    expect_eq(int<-layout.offsets[17], int<-offset_of (c.MtClayElement, attach_parent))
    expect_eq(int<-layout.offsets[18], int<-offset_of (c.MtClayElement, pointer_passthrough))
    expect_eq(int<-layout.offsets[19], int<-offset_of (c.MtClayElement, clip_to_parent))
    expect_eq(int<-layout.offsets[20], int<-offset_of (c.MtClayElement, z_index))
    expect_eq(int<-layout.offsets[21], int<-offset_of (c.MtClayElement, attach_offset))
    expect_eq(int<-layout.offsets[22], int<-offset_of (c.MtClayElement, parent))
    expect_eq(int<-layout.offsets[23], int<-offset_of (c.MtClayElement, aspect_ratio))
    expect_eq(int<-layout.types[20], int<-c.MtClayFieldType.MT_CLAY_TYPE_INT16)
    expect_eq(int<-layout.types[22], int<-c.MtClayFieldType.MT_CLAY_TYPE_NESTED + int<-c.MtClayAbiRecord.MT_CLAY_ABI_ID)
    # TextStyle
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_TEXT_STYLE).expect("no TextStyle record")
    expect_eq(int<-layout.field_count, 8)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayTextStyle))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayTextStyle))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayTextStyle, color))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayTextStyle, user_data))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayTextStyle, font_id))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayTextStyle, font_size))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayTextStyle, letter_spacing))
    expect_eq(int<-layout.offsets[5], int<-offset_of (c.MtClayTextStyle, line_height))
    expect_eq(int<-layout.offsets[6], int<-offset_of (c.MtClayTextStyle, wrap))
    expect_eq(int<-layout.offsets[7], int<-offset_of (c.MtClayTextStyle, align))
    # Id
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_ID).expect("no Id record")
    expect_eq(int<-layout.field_count, 4)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayId))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayId))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayId, name))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayId, name_length))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayId, index))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayId, indexed))
    expect_eq(int<-layout.types[0], int<-c.MtClayFieldType.MT_CLAY_TYPE_POINTER)
    # Scroll
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_SCROLL).expect("no Scroll record")
    expect_eq(int<-layout.field_count, 5)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayScroll))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayScroll))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayScroll, position))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayScroll, container))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayScroll, content))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayScroll, horizontal))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayScroll, vertical))
    # Command
    layout = ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_COMMAND).expect("no Command record")
    expect_eq(int<-layout.field_count, 18)
    expect_eq(int<-layout.size, int<-size_of (c.MtClayCommand))
    expect_eq(int<-layout.align, int<-align_of (c.MtClayCommand))
    expect_eq(int<-layout.offsets[0], int<-offset_of (c.MtClayCommand, bounds))
    expect_eq(int<-layout.offsets[1], int<-offset_of (c.MtClayCommand, color))
    expect_eq(int<-layout.offsets[2], int<-offset_of (c.MtClayCommand, border))
    expect_eq(int<-layout.offsets[3], int<-offset_of (c.MtClayCommand, id))
    expect_eq(int<-layout.offsets[4], int<-offset_of (c.MtClayCommand, user_data))
    expect_eq(int<-layout.offsets[5], int<-offset_of (c.MtClayCommand, image_key))
    expect_eq(int<-layout.offsets[6], int<-offset_of (c.MtClayCommand, corner_radius))
    expect_eq(int<-layout.offsets[7], int<-offset_of (c.MtClayCommand, generation))
    expect_eq(int<-layout.offsets[8], int<-offset_of (c.MtClayCommand, kind))
    expect_eq(int<-layout.offsets[9], int<-offset_of (c.MtClayCommand, raw_kind))
    expect_eq(int<-layout.offsets[10], int<-offset_of (c.MtClayCommand, z_index))
    expect_eq(int<-layout.offsets[11], int<-offset_of (c.MtClayCommand, text_length))
    expect_eq(int<-layout.offsets[12], int<-offset_of (c.MtClayCommand, font_id))
    expect_eq(int<-layout.offsets[13], int<-offset_of (c.MtClayCommand, font_size))
    expect_eq(int<-layout.offsets[14], int<-offset_of (c.MtClayCommand, letter_spacing))
    expect_eq(int<-layout.offsets[15], int<-offset_of (c.MtClayCommand, line_height))
    expect_eq(int<-layout.offsets[16], int<-offset_of (c.MtClayCommand, clip_horizontal))
    expect_eq(int<-layout.offsets[17], int<-offset_of (c.MtClayCommand, clip_vertical))
    expect_eq(
        int<-layout.types[0], int<-c.MtClayFieldType.MT_CLAY_TYPE_NESTED + int<-c.MtClayAbiRecord.MT_CLAY_ABI_RECT
    )
    expect_eq(int<-layout.types[12], int<-c.MtClayFieldType.MT_CLAY_TYPE_UINT16)
    expect_eq(int<-layout.types[17], int<-c.MtClayFieldType.MT_CLAY_TYPE_UINT8)
    # The record count itself is not a record.
    expect(ui.abi_layout(c.MtClayAbiRecord.MT_CLAY_ABI_RECORD_COUNT).is_none())


@[test]
function test_clay_context_is_single_and_can_be_recreated() -> void:
    var config = ui.config(320.0, 180.0)
    let ctx = ui.create(config).expect("create failed")
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_READY))
    expect(ui.create(config).expect_error("a second context was created") == ui.Status.MT_CLAY_ERROR_ALREADY_OWNED)
    expect(ui.min_arena_bytes().expect_error("the arena size was measured while a context is live") == ui.Status.MT_CLAY_ERROR_ALREADY_OWNED)
    expect(ui.destroy(ctx) == ui.Status.MT_CLAY_OK)
    # A handle kept past its destroy no longer names a context.
    expect(ui.state(ctx).is_none())
    expect(ui.open(ctx, ui.id("stale"), ui.style()) == ui.Status.MT_CLAY_ERROR_NOT_OWNER)
    let again = ui.create(config).expect("create after destroy failed")
    expect(state_is(again, ui.State.MT_CLAY_STATE_READY))
    expect(ui.destroy(again) == ui.Status.MT_CLAY_OK)
    expect(ui.min_arena_bytes().is_success())


@[test]
function test_clay_frame_state_transitions() -> void:
    let ctx = make_context(320.0, 180.0)
    defer: ui.destroy(ctx)
    # Nothing is allowed outside a frame.
    expect(ui.open(ctx, ui.id("early"), ui.style()) == ui.Status.MT_CLAY_ERROR_WRONG_STATE)
    expect(ui.text(ctx, "early", ui.text_style()) == ui.Status.MT_CLAY_ERROR_WRONG_STATE)
    expect(ui.text(ctx, "early", ui.text_style()) != ui.Status.MT_CLAY_OK)
    expect(ui.close(ctx) == ui.Status.MT_CLAY_ERROR_WRONG_STATE)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_ERROR_WRONG_STATE)
    expect(ui.open_anonymous(ctx, ui.style()) == ui.Status.MT_CLAY_ERROR_WRONG_STATE)
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_READY))
    # While building.
    start_frame(ctx, 320.0, 180.0)
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_BUILDING))
    expect(ui.begin_frame(ctx, ui.input(320.0, 180.0)) == ui.Status.MT_CLAY_ERROR_NESTED_BEGIN)
    # Closing with nothing open would close Clay's root, so it fails the frame.
    expect(ui.close(ctx) == ui.Status.MT_CLAY_ERROR_CLOSE_UNDERFLOW)
    expect(ui.open(ctx, ui.id("outer"), ui.root_style()) == ui.Status.MT_CLAY_ERROR_FRAME_FAILED)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_ERROR_CLOSE_UNDERFLOW)
    start_frame(ctx, 320.0, 180.0)
    expect(ui.open(ctx, ui.id("outer"), ui.root_style()) == ui.Status.MT_CLAY_OK)
    expect(ui.open(ctx, ui.id("inner"), solid(0.0, 255.0, 0.0)) == ui.Status.MT_CLAY_OK)
    expect(ui.close(ctx) == ui.Status.MT_CLAY_OK)
    expect(ui.close(ctx) == ui.Status.MT_CLAY_OK)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_COMMANDS))
    # Commands are read outside frames only.
    expect(ui.command_at(ctx, 0).is_some())
    expect(ui.open(ctx, ui.id("late"), ui.style()) == ui.Status.MT_CLAY_ERROR_WRONG_STATE)
    let generation = ui.generation(ctx)
    # A NUL inside text would draw short, so it fails the frame, like every
    # other rejected declaration: nothing is drawn, and the end names it.
    start_frame(ctx, 320.0, 180.0)
    expect(ui.open(ctx, ui.id("outer"), ui.root_style()) == ui.Status.MT_CLAY_OK)
    expect(ui.text(ctx, "a\0b", ui.text_style()) == ui.Status.MT_CLAY_ERROR_TEXT_HAS_NUL)
    expect(ui.open(ctx, ui.id("inner"), ui.style()) == ui.Status.MT_CLAY_ERROR_FRAME_FAILED)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_ERROR_TEXT_HAS_NUL)
    expect(ui.command_count(ctx) == 0)
    # A failed frame is held until the next begin.
    start_frame(ctx, 320.0, 180.0)
    expect(ui.open(ctx, ui.id("dangling"), ui.root_style()) == ui.Status.MT_CLAY_OK)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_ERROR_UNCLOSED_END)
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_FAILED))
    expect(ui.open(ctx, ui.id("after"), ui.style()) == ui.Status.MT_CLAY_ERROR_FRAME_FAILED)
    expect(ui.command_count(ctx) == 0)
    expect(ui.command_at(ctx, 0).is_none())
    start_frame(ctx, 320.0, 180.0)
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_BUILDING))
    open_box(ctx, ui.id("fresh"), solid(255.0, 0.0, 0.0))
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect(ui.generation(ctx) > generation)
    expect(ui.command_count(ctx) == 1)


@[test]
function test_clay_commands_are_readable_only_with_a_frame() -> void:
    let ctx = make_context(320.0, 180.0)
    defer: ui.destroy(ctx)
    expect(ui.command_count(ctx) == 0)
    expect(ui.command_at(ctx, 0).is_none())
    start_frame(ctx, 320.0, 180.0)
    ui.open(ctx, ui.id("root"), ui.root_style())
    open_box(ctx, ui.id("a"), solid(255.0, 0.0, 0.0))
    ui.text(ctx, "label", ui.text_style())
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    let count = ui.command_count(ctx)
    expect(count == 2)
    expect(ui.command_at(ctx, count).is_none())
    expect(ui.command_at(ctx, -1).is_none())
    expect(ui.command_at(ctx, count - 1).is_some())
    let text_command = ui.command_at(ctx, 1).expect("the second command is the text")
    expect(text_command.kind == ui.CommandKind.MT_CLAY_COMMAND_TEXT)
    expect(text_command.text_length == 5)
    expect(ui.command_text(ctx, text_command) == "label")
    expect(text_command.generation == ui.generation(ctx))
    # The next frame starts with an empty command list, and a frame that
    # declares nothing is still a frame.
    start_frame(ctx, 320.0, 180.0)
    expect(ui.command_count(ctx) == 0)
    expect(ui.command_at(ctx, 0).is_none())
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect(ui.command_count(ctx) == 0)


@[test]
function test_clay_rejects_what_it_cannot_draw_or_narrow() -> void:
    let ctx = make_context(320.0, 180.0)
    defer: ui.destroy(ctx)
    start_frame(ctx, 320.0, 180.0)
    var uneven = ui.style()
    uneven.corner_radius = 6.0
    uneven.border = ui.border_sides(1, 2, 1, 2)
    expect(ui.open(ctx, ui.id("uneven"), uneven) == ui.Status.MT_CLAY_ERROR_HOST)
    let message = ui.error(ctx)
    expect(message.code == ui.Status.MT_CLAY_ERROR_HOST)
    expect(message.text.len > 0)
    # Every later call of a failed frame reports the same frame error.  (The
    # error's text lives in scratch memory until the next call, so compare
    # what was kept.)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_ERROR_HOST)
    expect(ui.error(ctx).code == message.code)
    expect(ui.error(ctx).text.len == message.text.len)
    # A value that no longer fits after narrowing.
    start_frame(ctx, 320.0, 180.0)
    var huge = ui.style()
    huge.padding = ui.padding(70000)
    expect(ui.open(ctx, ui.id("huge"), huge) == ui.Status.MT_CLAY_ERROR_HOST)
    start_frame(ctx, 320.0, 180.0)
    var nan = ui.style()
    nan.width = ui.fixed(0.0 / 0.0)
    expect(ui.open(ctx, ui.id("nan"), nan) == ui.Status.MT_CLAY_ERROR_INVALID_ARGUMENT)
    start_frame(ctx, 320.0, 180.0)
    var no_text = ui.text_style()
    no_text.font_size = 0
    expect(ui.text(ctx, "x", no_text) == ui.Status.MT_CLAY_ERROR_HOST)
    start_frame(ctx, 320.0, 180.0)
    var orphan = ui.style()
    orphan.floating.attach_to = ui.AttachTo.element
    orphan.floating.parent = ui.id("nowhere")
    expect(ui.open(ctx, ui.id("orphan"), orphan) == ui.Status.MT_CLAY_ERROR_CLAY)
    expect(ui.error(ctx).clay_kind == ui.ErrorKind.MT_CLAY_CLAY_ERROR_FLOATING_CONTAINER_PARENT_NOT_FOUND)
    # Clay's own diagnostic for a repeated name.
    start_frame(ctx, 320.0, 180.0)
    open_box(ctx, ui.id("twin"), ui.style())
    expect(ui.open(ctx, ui.id("twin"), ui.style()) == ui.Status.MT_CLAY_ERROR_CLAY)
    expect(ui.error(ctx).clay_kind == ui.ErrorKind.MT_CLAY_CLAY_ERROR_DUPLICATE_ID)
    # A fresh frame works after each of those.
    start_frame(ctx, 320.0, 180.0)
    open_box(ctx, ui.id("fine"), ui.style())
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)


@[test]
function test_clay_capacity_limits_are_reported_and_recoverable() -> void:
    var config = ui.config(320.0, 180.0)
    config.max_elements = 7
    expect(ui.create(config).expect_error("an invalid limit was accepted") == ui.Status.MT_CLAY_ERROR_INVALID_ARGUMENT)
    config.max_elements = 0
    config.arena_bytes = 64
    expect(ui.create(config).expect_error("an arena below the minimum was accepted") == ui.Status.MT_CLAY_ERROR_ARENA_TOO_SMALL)
    config.arena_bytes = 0
    config.width = 0.0
    expect(ui.create(config).expect_error("an invalid limit was accepted") == ui.Status.MT_CLAY_ERROR_INVALID_ARGUMENT)
    # Clay stops accepting elements at its limit, counting internal ones
    # too; the adapter reports that instead of letting the frame limp on.
    config.width = 320.0
    config.max_elements = 8
    let ctx = ui.create(config).expect("create with eight elements failed")
    expect(ui.set_measure(ctx, measure, null) == ui.Status.MT_CLAY_OK)
    start_frame(ctx, 320.0, 180.0)
    expect(ui.open(ctx, ui.id("root"), ui.root_style()) == ui.Status.MT_CLAY_OK)
    var opened: int = 0
    var status = ui.Status.MT_CLAY_OK
    while status == ui.Status.MT_CLAY_OK and opened < 40:
        status = ui.open(ctx, ui.indexed("child", uint<-opened), ui.style())
        if status == ui.Status.MT_CLAY_OK:
            expect(ui.close(ctx) == ui.Status.MT_CLAY_OK)
            opened += 1
    expect(opened > 0)
    expect(status == ui.Status.MT_CLAY_ERROR_ELEMENTS_EXCEEDED)
    expect(state_is(ctx, ui.State.MT_CLAY_STATE_FAILED))
    expect(ui.open(ctx, ui.id("after"), ui.style()) == ui.Status.MT_CLAY_ERROR_FRAME_FAILED)
    expect(ui.command_count(ctx) == 0)
    expect(ui.destroy(ctx) == ui.Status.MT_CLAY_OK)
    # A frame store too small for the names a frame declares.
    var tiny = ui.config(320.0, 180.0)
    tiny.frame_bytes = 8
    let cramped = ui.create(tiny).expect("create with a tiny frame store failed")
    start_frame(cramped, 320.0, 180.0)
    expect(ui.open(
        cramped, ui.id("a name longer than eight bytes"), ui.style()
    ) == ui.Status.MT_CLAY_ERROR_STORAGE_FULL)
    expect(ui.destroy(cramped) == ui.Status.MT_CLAY_OK)
    # The next context starts clean.
    let fresh = make_context(320.0, 180.0)
    start_frame(fresh, 320.0, 180.0)
    open_box(fresh, ui.id("a name longer than eight bytes"), solid(255.0, 0.0, 0.0))
    expect(ui.end_frame(fresh) == ui.Status.MT_CLAY_OK)
    expect(ui.command_count(fresh) == 1)
    ui.destroy(fresh)


@[test]
function test_clay_measure_gets_exact_slices_and_caches_reset() -> void:
    let ctx = make_context(400.0, 300.0)
    defer: ui.destroy(ctx)
    g_weight = 8
    # The measure sees `length` bytes, whatever Clay keeps past them in its
    # arena: a second frame stores different bytes right after the same word.
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("first"), ui.style())
    ui.text(ctx, "ab", ui.text_style())
    ui.close(ctx)
    ui.open(ctx, ui.id("second"), ui.style())
    ui.text(ctx, "cd", ui.text_style())
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect(near(box_of(ctx, ui.id("first")).width, 16.0))
    expect(near(box_of(ctx, ui.id("second")).width, 16.0))
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("first"), ui.style())
    ui.text(ctx, "ab", ui.text_style())
    ui.close(ctx)
    ui.open(ctx, ui.id("second"), ui.style())
    ui.text(ctx, "cdefghijklmnop", ui.text_style())
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect(near(box_of(ctx, ui.id("first")).width, 16.0))
    expect(near(box_of(ctx, ui.id("second")).width, 112.0))
    # A measure that changes its mind needs the cache dropped, or Clay keeps
    # answering with the sizes it measured before.
    expect(near(line_width(ctx, "word"), 32.0))
    g_weight = 10
    expect(near(line_width(ctx, "word"), 32.0))
    expect(ui.reset_measure_cache(ctx) == ui.Status.MT_CLAY_OK)
    expect(near(line_width(ctx, "word"), 40.0))
    # Installing a measure drops the cache too.
    g_weight = 12
    expect(ui.set_measure(ctx, measure, null) == ui.Status.MT_CLAY_OK)
    expect(near(line_width(ctx, "word"), 48.0))
    # The callback's user pointer arrives as it was given.
    var weight: int = 3
    expect(ui.set_measure(ctx, measure_weighted, unsafe: ptr[void]<-ptr_of(weight)) == ui.Status.MT_CLAY_OK)
    expect(near(line_width(ctx, "word"), 12.0))
    # The C measure callback reads weight through the escaped user pointer.
    # lint: ignore(dead-assignment)
    weight = 5
    expect(near(line_width(ctx, "other"), 25.0))
    g_weight = 8
    # Empty text measures nothing and draws nothing.
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("empty"), ui.style())
    expect(ui.text(ctx, "", ui.text_style()) == ui.Status.MT_CLAY_OK)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect(near(box_of(ctx, ui.id("empty")).width, 0.0))
    expect(ui.command_count(ctx) == 0)


@[test]
function test_clay_sizing_padding_and_alignment() -> void:
    let ctx = make_context(400.0, 300.0)
    defer: ui.destroy(ctx)
    start_frame(ctx, 400.0, 300.0)
    var root = ui.root_style()
    root.padding = ui.padding(10)
    root.gap = 5
    ui.open(ctx, ui.id("root"), root)
    var fixed = solid(255.0, 0.0, 0.0)
    fixed.width = ui.fixed(80.0)
    fixed.height = ui.grow()
    open_box(ctx, ui.id("fixed"), fixed)
    var quarter = solid(0.0, 255.0, 0.0)
    quarter.width = ui.percent(0.25)
    quarter.height = ui.fixed(50.0)
    open_box(ctx, ui.id("quarter"), quarter)
    var rest = solid(0.0, 0.0, 255.0)
    rest.width = ui.grow()
    rest.height = ui.fit(20.0, 60.0)
    open_box(ctx, ui.id("rest"), rest)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect_box(box_of(ctx, ui.id("root")), 0.0, 0.0, 400.0, 300.0)
    # Fixed pins both bounds; the height grows to the root's inner height.
    expect_box(box_of(ctx, ui.id("fixed")), 10.0, 10.0, 80.0, 280.0)
    # A quarter of the width the padding and the gaps leave: 370 / 4.
    expect_box(box_of(ctx, ui.id("quarter")), 95.0, 10.0, 92.5, 50.0)
    # The rest: 380 - 80 - 92.5 - 10 of gap.
    expect_box(box_of(ctx, ui.id("rest")), 192.5, 10.0, 197.5, 20.0)
    # Fit wraps the content, padding and gaps included; fit clamps to its
    # minimum when there is nothing to wrap.
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("root"), ui.root_style())
    var wraps = solid(120.0, 120.0, 120.0)
    wraps.padding = ui.padding(4)
    wraps.gap = 2
    ui.open(ctx, ui.id("wraps"), wraps)
    var cell_a = solid(255.0, 0.0, 0.0)
    cell_a.width = ui.fixed(30.0)
    cell_a.height = ui.fixed(10.0)
    open_box(ctx, ui.id("cell_a"), cell_a)
    var cell_b = solid(0.0, 255.0, 0.0)
    cell_b.width = ui.fixed(20.0)
    cell_b.height = ui.fixed(10.0)
    open_box(ctx, ui.id("cell_b"), cell_b)
    ui.close(ctx)
    var tall = solid(0.0, 0.0, 255.0)
    tall.height = ui.fit(30.0, 60.0)
    open_box(ctx, ui.id("tall"), tall)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect_box(box_of(ctx, ui.id("wraps")), 0.0, 0.0, 60.0, 18.0)
    expect_box(box_of(ctx, ui.id("cell_a")), 4.0, 4.0, 30.0, 10.0)
    expect_box(box_of(ctx, ui.id("cell_b")), 36.0, 4.0, 20.0, 10.0)
    expect_box(box_of(ctx, ui.id("tall")), 60.0, 0.0, 0.0, 30.0)
    # Children align inside a larger parent.
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("root"), ui.root_style())
    var row = solid(90.0, 90.0, 90.0)
    row.width = ui.fixed(200.0)
    row.height = ui.fixed(100.0)
    row.align_x = ui.Alignment.end
    row.align_y = ui.Alignment.center
    ui.open(ctx, ui.id("row"), row)
    var cell = solid(255.0, 255.0, 0.0)
    cell.width = ui.fixed(20.0)
    cell.height = ui.fixed(20.0)
    open_box(ctx, ui.id("cell"), cell)
    ui.close(ctx)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect_box(box_of(ctx, ui.id("cell")), 180.0, 40.0, 20.0, 20.0)


@[test]
function test_clay_aspect_ratio_and_floating_attachments() -> void:
    let ctx = make_context(400.0, 300.0)
    defer: ui.destroy(ctx)
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("root"), ui.root_style())
    open_box(ctx, ui.id("anchor"), solid(90.0, 90.0, 90.0))
    # aspect_ratio is width / height.
    var tall = solid(0.0, 255.0, 0.0)
    tall.width = ui.fixed(60.0)
    tall.aspect_ratio = 0.5
    open_box(ctx, ui.id("tall"), tall)
    var wide = solid(0.0, 255.0, 0.0)
    wide.width = ui.fixed(60.0)
    wide.aspect_ratio = 2.0
    open_box(ctx, ui.id("wide"), wide)
    # A floating element is lifted out of the flow and pinned to its parent.
    var below = solid(0.0, 0.0, 255.0)
    below.width = ui.fixed(40.0)
    below.height = ui.fixed(20.0)
    below.floating.attach_to = ui.AttachTo.parent
    below.floating.parent_point = ui.AttachPoint.left_bottom
    below.floating.element_point = ui.AttachPoint.left_top
    below.floating.offset = ui.point(3.0, 4.0)
    open_box(ctx, ui.id("below"), below)
    # ... or to another element, by name or by indexed name.
    var on_anchor = solid(0.0, 0.0, 255.0)
    on_anchor.width = ui.fixed(10.0)
    on_anchor.height = ui.fixed(10.0)
    on_anchor.floating.attach_to = ui.AttachTo.element
    on_anchor.floating.parent = ui.id("tall")
    on_anchor.floating.element_point = ui.AttachPoint.center_center
    on_anchor.floating.parent_point = ui.AttachPoint.right_center
    open_box(ctx, ui.id("on_anchor"), on_anchor)
    # The anchor has to be in the frame already, as Clay resolves the id
    # when the floating element is configured.
    open_box(ctx, ui.indexed("pinned", 4), solid(255.0, 255.0, 0.0))
    var on_indexed = solid(0.0, 0.0, 255.0)
    on_indexed.width = ui.fixed(10.0)
    on_indexed.height = ui.fixed(10.0)
    on_indexed.floating.attach_to = ui.AttachTo.element
    on_indexed.floating.parent = ui.indexed("pinned", 4)
    open_box(ctx, ui.id("on_indexed"), on_indexed)
    # A floating element later in the flow with z-index 1 draws over its
    # earlier siblings.
    var over = solid(255.0, 0.0, 255.0)
    over.width = ui.fixed(50.0)
    over.height = ui.fixed(50.0)
    over.floating.attach_to = ui.AttachTo.parent
    over.floating.z_index = 1
    open_box(ctx, ui.id("over"), over)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    let anchor = box_of(ctx, ui.id("anchor"))
    expect_box(anchor, 0.0, 0.0, 0.0, 0.0)
    expect_box(box_of(ctx, ui.id("tall")), 0.0, 0.0, 60.0, 120.0)
    expect_box(box_of(ctx, ui.id("wide")), 60.0, 0.0, 60.0, 30.0)
    expect_box(box_of(ctx, ui.id("below")), 3.0, 300.0 + 4.0, 40.0, 20.0)
    let tall_box = box_of(ctx, ui.id("tall"))
    expect_box(
        box_of(ctx, ui.id("on_anchor")),
        tall_box.x + tall_box.width - 5.0,
        tall_box.y + tall_box.height / 2.0 - 5.0,
        10.0,
        10.0,
    )
    expect_box(box_of(ctx, ui.indexed("pinned", 4)), 120.0, 0.0, 0.0, 0.0)
    expect_box(box_of(ctx, ui.id("on_indexed")), 120.0, 0.0, 10.0, 10.0)
    # The lifted element's command carries its z-index and comes after every
    # flat one, including one declared before it.  The element pinned below
    # the viewport (y 304) gets no command at all.
    var over_index: int = -1
    var flat_index: int = -1
    var below_commands: int = 0
    var index: int = 0
    let count = ui.command_count(ctx)
    while index < count:
        let command = ui.command_at(ctx, index).expect("a command went missing")
        if command.kind == ui.CommandKind.MT_CLAY_COMMAND_RECTANGLE:
            if near(command.bounds.width, 50.0) and near(command.bounds.height, 50.0):
                over_index = index
                expect(command.z_index == 1)
            if near(command.bounds.x, 120.0) and near(command.bounds.width, 10.0):
                flat_index = index
                expect(command.z_index == 0)
            if near(command.bounds.width, 40.0) and near(command.bounds.height, 20.0):
                below_commands += 1
        index += 1
    expect(over_index > flat_index)
    expect(flat_index > 0)
    expect_eq(below_commands, 0)


@[test]
function test_clay_scroll_containers_clip_and_wheel() -> void:
    let ctx = make_context(320.0, 180.0)
    defer: ui.destroy(ctx)
    # Ten 20 px rows in a 60 px tall vertical clip container.
    var index: int = 0
    while index < 2:
        var frame = ui.input(320.0, 180.0)
        frame.dt = 0.016
        frame.pointer = ui.point(40.0, 40.0)
        frame.wheel = ui.point(0.0, (if index == 0: 0.0 else: -1.0))
        expect(ui.begin_frame(ctx, frame) == ui.Status.MT_CLAY_OK)
        var list = ui.column()
        list.width = ui.fixed(100.0)
        list.height = ui.fixed(60.0)
        list.clip_vertical = true
        list.background = ui.rgba(90.0, 90.0, 90.0)
        ui.open(ctx, ui.id("list"), list)
        var row: int = 0
        while row < 10:
            var item = solid(200.0, 200.0, 200.0)
            item.height = ui.fixed(20.0)
            open_box(ctx, ui.indexed("row", uint<-row), item)
            row += 1
        ui.close(ctx)
        expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
        index += 1
    let scroll = ui.scroll(ctx, ui.id("list")).expect("the list has no scroll state")
    expect(scroll.vertical)
    expect(not scroll.horizontal)
    expect(near(scroll.container.height, 60.0))
    expect(near(scroll.content.height, 200.0))
    expect(near(scroll.position.y, -10.0))
    expect(near(box_of(ctx, ui.indexed("row", 0)).y, -10.0))
    expect(ui.scroll(ctx, ui.id("nowhere")).is_none())
    # Setting the position before a frame moves the content in that frame,
    # and Clay clamps it to the content.
    expect(ui.set_scroll(ctx, ui.id("list"), ui.point(0.0, -5000.0)))
    expect(not ui.set_scroll(ctx, ui.id("nowhere"), ui.point(0.0, 0.0)))
    var frame = ui.input(320.0, 180.0)
    frame.dt = 0.016
    expect(ui.begin_frame(ctx, frame) == ui.Status.MT_CLAY_OK)
    var list_again = ui.column()
    list_again.width = ui.fixed(100.0)
    list_again.height = ui.fixed(60.0)
    list_again.clip_vertical = true
    list_again.background = ui.rgba(90.0, 90.0, 90.0)
    ui.open(ctx, ui.id("list"), list_again)
    var again: int = 0
    while again < 10:
        var item = solid(200.0, 200.0, 200.0)
        item.height = ui.fixed(20.0)
        open_box(ctx, ui.indexed("row", uint<-again), item)
        again += 1
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    let clamped = ui.scroll(ctx, ui.id("list")).expect("the list lost its scroll state")
    expect(near(clamped.position.y, -140.0))
    # Rows scrolled out of the list are not drawn, those reaching into it are
    # bracketed by the scissor, and the scissor is the list's own box.
    var rows_drawn: int = 0
    var scissor_start: int = -1
    var scissor_end: int = -1
    index = 0
    let count = ui.command_count(ctx)
    while index < count:
        let command = ui.command_at(ctx, index).expect("a command went missing")
        if command.kind == ui.CommandKind.MT_CLAY_COMMAND_SCISSOR_START:
            scissor_start = index
            expect(command.clip_vertical)
            expect(not command.clip_horizontal)
            expect_box(command.bounds, 0.0, 0.0, 100.0, 60.0)
        if command.kind == ui.CommandKind.MT_CLAY_COMMAND_SCISSOR_END:
            scissor_end = index
        if command.kind == ui.CommandKind.MT_CLAY_COMMAND_RECTANGLE and near(command.bounds.height, 20.0):
            rows_drawn += 1
            expect(command.bounds.y >= -20.0 and command.bounds.y < 60.0)
            expect(index > scissor_start)
        index += 1
    expect_eq(rows_drawn, 4)
    expect(scissor_start >= 0)
    expect(scissor_end > scissor_start)


@[test]
function test_clay_text_wraps_into_line_commands() -> void:
    let ctx = make_context(400.0, 300.0)
    defer: ui.destroy(ctx)
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("root"), ui.root_style())
    var box = ui.style()
    box.width = ui.fixed(100.0)
    ui.open(ctx, ui.id("box"), box)
    var style = ui.text_style()
    style.font_size = 10
    expect(ui.text(ctx, "aaaa bbbb cccc dddd", style) == ui.Status.MT_CLAY_OK)
    ui.close(ctx)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    # Two 72 px lines of 10 px, in a box that wraps to them.
    expect_box(box_of(ctx, ui.id("box")), 0.0, 0.0, 100.0, 20.0)
    var lines: int = 0
    var index: int = 0
    let count = ui.command_count(ctx)
    while index < count:
        let command = ui.command_at(ctx, index).expect("a command went missing")
        if command.kind == ui.CommandKind.MT_CLAY_COMMAND_TEXT:
            expect(command.font_size == 10)
            expect(near(command.bounds.width, 72.0))
            expect(near(command.bounds.y, float<-lines * 10))
            lines += 1
        index += 1
    expect_eq(lines, 2)
    # Newlines are honoured only where the wrap mode asks for them.
    start_frame(ctx, 400.0, 300.0)
    ui.open(ctx, ui.id("root"), ui.root_style())
    var multi = ui.text_style()
    multi.wrap = ui.Wrap.newlines
    ui.open(ctx, ui.id("multi"), ui.style())
    expect(ui.text(ctx, "ab\ncd", multi) == ui.Status.MT_CLAY_OK)
    ui.close(ctx)
    ui.close(ctx)
    expect(ui.end_frame(ctx) == ui.Status.MT_CLAY_OK)
    expect_box(box_of(ctx, ui.id("multi")), 0.0, 0.0, 16.0, 32.0)


@[test]
function test_clay_renderers_name_what_they_cannot_draw() -> void:
    let stale = ui.Command(
        index = 7,
        kind = ui.CommandKind.MT_CLAY_COMMAND_OVERLAY_START,
        raw_kind = 7,
        id = 0,
        z_index = 1,
        user_data = 0,
        generation = 0,
        bounds = ui.rect(0.0, 0.0, 1.0, 1.0),
        color = ui.transparent(),
        border = ui.border(0),
        corner_radius = 0.0,
        image_key = 0,
        text_length = 0,
        font_id = 0,
        font_size = 0,
        letter_spacing = 0,
        line_height = 0,
        clip_horizontal = false,
        clip_vertical = false,
    )
    var raylib_renderer = clay_raylib.renderer()
    defer: raylib_renderer.release()
    expect(raylib_renderer.diagnostics().len == 0)
    raylib_renderer.describe_unsupported(stale)
    expect(raylib_renderer.diagnostics().contains_substring("command 7: unsupported colour overlay start"))
    expect(raylib_renderer.diagnostics().contains_substring("(Clay command 7)"))
    var sdl_renderer = clay_sdl3.renderer(zero[sdl.Renderer])
    defer: sdl_renderer.release()
    sdl_renderer.describe_unsupported(stale)
    expect(sdl_renderer.diagnostics().contains_substring("command 7: unsupported colour overlay start"))
    expect(sdl_renderer.diagnostics().contains_substring("(Clay command 7)"))
    let custom = ui.Command(
        index = 0,
        kind = ui.CommandKind.MT_CLAY_COMMAND_CUSTOM,
        raw_kind = 8,
        id = 0,
        z_index = 0,
        user_data = 0,
        generation = 0,
        bounds = ui.rect(0.0, 0.0, 1.0, 1.0),
        color = ui.transparent(),
        border = ui.border(0),
        corner_radius = 0.0,
        image_key = 0,
        text_length = 0,
        font_id = 0,
        font_size = 0,
        letter_spacing = 0,
        line_height = 0,
        clip_horizontal = false,
        clip_vertical = false,
    )
    sdl_renderer.describe_unsupported(custom)
    expect(sdl_renderer.diagnostics().contains_substring("command 0: unsupported custom command (Clay command 8)"))
