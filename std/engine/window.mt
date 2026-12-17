## SDL3 window lifecycle: creation, HiDPI/fullscreen toggles, cursors, text
## input, gamepad slot tracking, and the event pump that translates SDL events
## into engine `std.engine.events.Event` payloads.

import std.engine.events as events_mod
import std.engine.input as input_mod
import std.mem.arena as arena_mod
import std.mem.heap as heap
import std.sdl3 as sdl
import std.str as text

const GAMEPAD_SLOTS: ptr_uint = 4

public struct Window:
    inner: sdl.Window?
    width: int
    height: int
    gamepads: array[ptr[sdl.Gamepad]?, 4]
    gamepad_ids: array[uint, 4]


extending Window:
    public static function closed() -> Window:
        return zero[Window]

    public static function create(
        title: str,
        width: int,
        height: int,
        resizable: bool = true,
        high_dpi: bool = true,
    ) -> Window:
        if width <= 0 or height <= 0:
            fatal(c"window.create requires positive dimensions")
        if not sdl.init_sub_system(sdl.INIT_VIDEO | sdl.INIT_GAMEPAD):
            fatal(f"window.create could not initialize SDL: #{sdl.get_error()}")

        var window_flags: ptr_uint = 0
        if resizable:
            window_flags = window_flags | sdl.WINDOW_RESIZABLE
        if high_dpi:
            window_flags = window_flags | sdl.WINDOW_HIGH_PIXEL_DENSITY

        let created = sdl.create_window(title, width, height, window_flags) else:
            sdl.quit()
            fatal(f"window.create could not create window: #{sdl.get_error()}")

        return Window(
            inner = created,
            width = width,
            height = height,
            gamepads = zero[array[ptr[sdl.Gamepad]?, 4]],
            gamepad_ids = zero[array[uint, 4]],
        )

    public function is_open() -> bool:
        return this.inner != null

    public editable function destroy() -> void:
        let window = this.inner else:
            return
        var slot: ptr_uint = 0
        while slot < GAMEPAD_SLOTS:
            if this.gamepads[slot] != null:
                let gamepad = this.gamepads[slot] else:
                    slot += 1
                    continue
                sdl.close_gamepad(gamepad)
                this.gamepads[slot] = null
                this.gamepad_ids[slot] = 0u
            slot += 1
        sdl.destroy_window(window)
        this.inner = null
        this.width = 0
        this.height = 0
        sdl.quit_sub_system(sdl.INIT_VIDEO | sdl.INIT_GAMEPAD)

    public function size() -> (int, int):
        return (this.width, this.height)

    public function pixel_size() -> (int, int):
        let window = this.inner else:
            return (0, 0)
        var pixel_width: int = 0
        var pixel_height: int = 0
        if not sdl.get_window_size_in_pixels(window, pixel_width, pixel_height):
            return (0, 0)
        return (pixel_width, pixel_height)

    public function display_scale() -> float:
        let window = this.inner else:
            return 1.0
        return sdl.get_window_display_scale(window)

    public function pixel_ratio() -> vec2:
        let (pixel_width, pixel_height) = this.pixel_size()
        if pixel_width <= 0 or pixel_height <= 0 or this.width <= 0 or this.height <= 0:
            return vec2(x = 1.0, y = 1.0)
        return vec2(
            x = float<-pixel_width / float<-this.width,
            y = float<-pixel_height / float<-this.height,
        )

    public function logical_to_pixel(point: vec2) -> vec2:
        let ratio = this.pixel_ratio()
        return vec2(x = point.x * ratio.x, y = point.y * ratio.y)

    public function pixel_to_logical(point: vec2) -> vec2:
        let ratio = this.pixel_ratio()
        return vec2(x = point.x / ratio.x, y = point.y / ratio.y)

    public function set_title(title: str) -> bool:
        let window = this.inner else:
            return false
        return sdl.set_window_title(window, title)

    public editable function set_size(width: int, height: int) -> bool:
        let window = this.inner else:
            return false
        if not sdl.set_window_size(window, width, height):
            return false
        this.width = width
        this.height = height
        return true

    public editable function set_resizable(resizable: bool) -> bool:
        let window = this.inner else:
            return false
        return sdl.set_window_resizable(window, resizable)

    public editable function set_fullscreen(fullscreen: bool) -> bool:
        let window = this.inner else:
            return false
        return sdl.set_window_fullscreen(window, fullscreen)

    public function is_fullscreen() -> bool:
        let window = this.inner else:
            return false
        let window_flags = sdl.get_window_flags(window)
        return (ptr_uint<-window_flags & sdl.WINDOW_FULLSCREEN) != 0

    public editable function toggle_fullscreen() -> bool:
        return this.set_fullscreen(not this.is_fullscreen())

    public function show_cursor() -> bool:
        return sdl.show_cursor()

    public function hide_cursor() -> bool:
        return sdl.hide_cursor()

    public function start_text_input() -> bool:
        let window = this.inner else:
            return false
        return sdl.start_text_input(window)

    public function stop_text_input() -> bool:
        let window = this.inner else:
            return false
        return sdl.stop_text_input(window)

    function find_gamepad_slot(device: uint) -> int:
        var slot: ptr_uint = 0
        while slot < GAMEPAD_SLOTS:
            if this.gamepads[slot] != null and this.gamepad_ids[slot] == device:
                return int<-slot
            slot += 1
        return -1

    editable function attach_gamepad(device: uint) -> int:
        var slot: ptr_uint = 0
        while slot < GAMEPAD_SLOTS:
            if this.gamepads[slot] == null:
                let opened = sdl.open_gamepad(device) else:
                    return -1
                this.gamepads[slot] = opened
                this.gamepad_ids[slot] = device
                return int<-slot
            slot += 1
        return -1

    editable function detach_gamepad(device: uint) -> int:
        let slot_index = this.find_gamepad_slot(device)
        if slot_index < 0:
            return -1
        let slot = ptr_uint<-slot_index
        let gamepad = this.gamepads[slot] else:
            return -1
        sdl.close_gamepad(gamepad)
        this.gamepads[slot] = null
        this.gamepad_ids[slot] = 0u
        return slot_index

    public editable function pump_events(
        queue: ref[events_mod.EventQueue],
        frame_arena: ref[arena_mod.Arena],
        input: ref[input_mod.FrameInput],
    ) -> bool:
        if not this.is_open():
            return false

        var quit_requested = false
        var raw: sdl.Event = zero[sdl.Event]
        while sdl.poll_event(raw):
            let event_type = int<-raw.type
            if event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_RESIZED:
                this.width = raw.window.data1
                this.height = raw.window.data2
            if (
                event_type == int<-sdl.EventType.SDL_EVENT_QUIT
                or event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_CLOSE_REQUESTED
            ):
                quit_requested = true

            if event_type == int<-sdl.EventType.SDL_EVENT_GAMEPAD_ADDED:
                let device = raw.gdevice.which
                let slot = this.attach_gamepad(device)
                let payload = events_mod.Event.gamepad_device(value = events_mod.GamepadDeviceEvent(
                    device = device,
                    slot = slot,
                    added = true,
                ))
                push_and_feed(queue, input, payload)
                continue

            if event_type == int<-sdl.EventType.SDL_EVENT_GAMEPAD_REMOVED:
                let device = raw.gdevice.which
                let slot = this.detach_gamepad(device)
                let payload = events_mod.Event.gamepad_device(value = events_mod.GamepadDeviceEvent(
                    device = device,
                    slot = slot,
                    added = false,
                ))
                push_and_feed(queue, input, payload)
                continue

            if (
                event_type == int<-sdl.EventType.SDL_EVENT_GAMEPAD_BUTTON_DOWN
                or event_type == int<-sdl.EventType.SDL_EVENT_GAMEPAD_BUTTON_UP
            ):
                let device = raw.gbutton.which
                let slot = this.find_gamepad_slot(device)
                let payload = events_mod.Event.gamepad_button(value = events_mod.GamepadButtonEvent(
                    device = device,
                    slot = slot,
                    button = raw.gbutton.button,
                    down = raw.gbutton.down,
                ))
                push_and_feed(queue, input, payload)
                continue

            if event_type == int<-sdl.EventType.SDL_EVENT_GAMEPAD_AXIS_MOTION:
                let device = raw.gaxis.which
                let slot = this.find_gamepad_slot(device)
                let normalized = float<-raw.gaxis.value / 32767.0
                let payload = events_mod.Event.gamepad_axis(value = events_mod.GamepadAxisEvent(
                    device = device,
                    slot = slot,
                    axis = raw.gaxis.axis,
                    value = normalized,
                ))
                push_and_feed(queue, input, payload)
                continue

            let translated = translate_event(raw, frame_arena)
            match translated:
                Option.some as payload:
                    push_and_feed(queue, input, payload.value)
                Option.none:
                    pass
        return quit_requested


function push_and_feed(
    queue: ref[events_mod.EventQueue],
    input: ref[input_mod.FrameInput],
    event_value: events_mod.Event,
) -> void:
    queue.push(event_value)
    input.apply_event(event_value)


function copy_cstr(frame_arena: ref[arena_mod.Arena], value: cstr) -> str:
    var ptr_opt: ptr[char]?= null
    unsafe:
        ptr_opt = ptr[char]<-value
    let data = ptr_opt else:
        return ""
    let content = text.chars_as_str(data)
    if content.len == 0:
        return ""
    let memory = frame_arena.alloc_bytes(content.len) else:
        return ""
    unsafe:
        heap.copy_bytes(memory, ptr[ubyte]<-content.data, content.len)
    return unsafe: str(data = ptr[char]<-memory, len = content.len)


## Translate one SDL event into the engine event model. Gamepad add/remove and
## button/axis events are handled by `Window.pump_events`, which owns the
## open-gamepad slot mapping; this function covers the stateless events.
public function translate_event(raw: sdl.Event, frame_arena: ref[arena_mod.Arena]) -> Option[events_mod.Event]:
    let event_type = int<-raw.type
    if event_type == int<-sdl.EventType.SDL_EVENT_QUIT:
        return Option[events_mod.Event].some(value = events_mod.Event.quit)

    if (
        event_type == int<-sdl.EventType.SDL_EVENT_KEY_DOWN
        or event_type == int<-sdl.EventType.SDL_EVENT_KEY_UP
    ):
        let payload = raw.key
        return Option[events_mod.Event].some(value = events_mod.Event.key(value = events_mod.KeyEvent(
            window_id = payload.windowID,
            key = payload.key,
            scancode = int<-payload.scancode,
            mods = uint<-payload.mod,
            down = payload.down,
            repeat = payload.repeat,
        )))

    if event_type == int<-sdl.EventType.SDL_EVENT_MOUSE_MOTION:
        let payload = raw.motion
        return Option[events_mod.Event].some(value = events_mod.Event.mouse_motion(
            value = events_mod.MouseMotionEvent(
                window_id = payload.windowID,
                x = payload.x,
                y = payload.y,
                dx = payload.xrel,
                dy = payload.yrel,
                buttons = payload.state,
            ),
        ))

    if (
        event_type == int<-sdl.EventType.SDL_EVENT_MOUSE_BUTTON_DOWN
        or event_type == int<-sdl.EventType.SDL_EVENT_MOUSE_BUTTON_UP
    ):
        let payload = raw.button
        return Option[events_mod.Event].some(value = events_mod.Event.mouse_button(
            value = events_mod.MouseButtonEvent(
                window_id = payload.windowID,
                button = payload.button,
                down = payload.down,
                clicks = payload.clicks,
                x = payload.x,
                y = payload.y,
            ),
        ))

    if event_type == int<-sdl.EventType.SDL_EVENT_MOUSE_WHEEL:
        let payload = raw.wheel
        return Option[events_mod.Event].some(value = events_mod.Event.mouse_wheel(
            value = events_mod.MouseWheelEvent(
                window_id = payload.windowID,
                dx = payload.x,
                dy = payload.y,
                mouse_x = payload.mouse_x,
                mouse_y = payload.mouse_y,
                direction = int<-payload.direction,
            ),
        ))

    if event_type == int<-sdl.EventType.SDL_EVENT_TEXT_INPUT:
        let payload = raw.text
        return Option[events_mod.Event].some(value = events_mod.Event.text_input(
            value = events_mod.TextInputEvent(
                window_id = payload.windowID,
                text = copy_cstr(frame_arena, payload.text),
            ),
        ))

    if event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_RESIZED:
        let payload = raw.window
        return Option[events_mod.Event].some(value = events_mod.Event.window_resized(
            value = events_mod.WindowResizeEvent(
                window_id = payload.windowID,
                width = payload.data1,
                height = payload.data2,
            ),
        ))

    if (
        event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_FOCUS_GAINED
        or event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_FOCUS_LOST
    ):
        let payload = raw.window
        return Option[events_mod.Event].some(value = events_mod.Event.window_focus(
            value = events_mod.WindowFocusEvent(
                window_id = payload.windowID,
                gained = event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_FOCUS_GAINED,
            ),
        ))

    if event_type == int<-sdl.EventType.SDL_EVENT_WINDOW_CLOSE_REQUESTED:
        let payload = raw.window
        return Option[events_mod.Event].some(value = events_mod.Event.window_close(
            value = events_mod.WindowCloseEvent(window_id = payload.windowID)
        ))

    if event_type == int<-sdl.EventType.SDL_EVENT_DROP_FILE:
        let payload = raw.drop
        return Option[events_mod.Event].some(value = events_mod.Event.file_drop(
            value = events_mod.DropEvent(
                window_id = payload.windowID,
                x = payload.x,
                y = payload.y,
                source = copy_cstr(frame_arena, payload.source),
                path = copy_cstr(frame_arena, payload.data),
            ),
        ))

    if (
        event_type == int<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_ADDED
        or event_type == int<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_REMOVED
        or event_type == int<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_FORMAT_CHANGED
    ):
        let payload = raw.adevice
        var kind = events_mod.AudioDeviceEventKind.format_changed
        if event_type == int<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_ADDED:
            kind = events_mod.AudioDeviceEventKind.added
        else:
            if event_type == int<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_REMOVED:
                kind = events_mod.AudioDeviceEventKind.removed
        return Option[events_mod.Event].some(value = events_mod.Event.audio_device(
            value = events_mod.AudioDeviceEvent(
                device = payload.which,
                recording = payload.recording,
                kind = kind,
            ),
        ))

    if (
        event_type >= int<-sdl.EventType.SDL_EVENT_USER
        and event_type <= int<-sdl.EventType.SDL_EVENT_LAST
    ):
        let payload = raw.user
        var data1: ptr[void]?= null
        var data2: ptr[void]?= null
        data1 = payload.data1
        data2 = payload.data2
        return Option[events_mod.Event].some(value = events_mod.Event.user(
            value = events_mod.UserEvent(
                window_id = payload.windowID,
                code = payload.code,
                data1 = data1,
                data2 = data2,
            ),
        ))

    return Option[events_mod.Event].none


public function ticks_ns() -> ulong:
    return ulong<-sdl.get_ticks_ns()
