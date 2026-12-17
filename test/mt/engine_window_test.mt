import std.engine.events as events_mod
import std.engine.window as window_mod
import std.mem.arena as arena
import std.sdl3 as sdl


@[test]
function test_closed_window_state() -> void:
    var window = window_mod.Window.closed()
    expect(not window.is_open())
    let (width, height) = window.size()
    expect_eq(width, 0)
    expect_eq(height, 0)
    let (pixel_width, pixel_height) = window.pixel_size()
    expect_eq(pixel_width, 0)
    expect_eq(pixel_height, 0)
    expect(window.display_scale() == 1.0)
    let ratio = window.pixel_ratio()
    expect(ratio.x == 1.0 and ratio.y == 1.0)
    let scaled = window.logical_to_pixel(vec2(x = 10.0, y = 20.0))
    expect(scaled.x == 10.0 and scaled.y == 20.0)
    let restored = window.pixel_to_logical(scaled)
    expect(restored.x == 10.0 and restored.y == 20.0)
    expect(not window.set_title("ignored"))
    expect(not window.is_fullscreen())
    window.destroy()


@[test]
function test_translate_key_event() -> void:
    var space = arena.create(1024)
    defer: space.release()
    var raw: sdl.Event = zero[sdl.Event]
    raw.type = uint<-sdl.EventType.SDL_EVENT_KEY_DOWN
    raw.key.windowID = 7u
    raw.key.key = 27u
    raw.key.scancode = sdl.Scancode.SDL_SCANCODE_ESCAPE
    raw.key.mod = 0
    raw.key.down = true
    raw.key.repeat = true

    let translated = window_mod.translate_event(raw, ref_of(space))
    match translated:
        Option.some as payload:
            match payload.value:
                events_mod.Event.key as key_payload:
                    expect_eq(key_payload.value.window_id, 7u)
                    expect_eq(key_payload.value.key, 27u)
                    expect_eq(key_payload.value.scancode, int<-sdl.Scancode.SDL_SCANCODE_ESCAPE)
                    expect_eq(key_payload.value.mods, 0u)
                    expect(key_payload.value.down)
                    expect(key_payload.value.repeat)
                _:
                    expect(false, "expected key event")
        Option.none:
            expect(false, "expected translation")


@[test]
function test_translate_mouse_events() -> void:
    var space = arena.create(1024)
    defer: space.release()

    var motion: sdl.Event = zero[sdl.Event]
    motion.type = uint<-sdl.EventType.SDL_EVENT_MOUSE_MOTION
    motion.motion.windowID = 2u
    motion.motion.x = 100.0
    motion.motion.y = 200.0
    motion.motion.xrel = -3.0
    motion.motion.yrel = 4.0
    motion.motion.state = 5u
    let motion_result = window_mod.translate_event(motion, ref_of(space))
    match motion_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.mouse_motion as mouse_motion:
                    expect_eq(mouse_motion.value.window_id, 2u)
                    expect(mouse_motion.value.x == 100.0 and mouse_motion.value.y == 200.0)
                    expect(mouse_motion.value.dx == -3.0 and mouse_motion.value.dy == 4.0)
                    expect_eq(mouse_motion.value.buttons, 5u)
                _:
                    expect(false, "expected mouse motion")
        Option.none:
            expect(false, "expected mouse motion translation")

    var button: sdl.Event = zero[sdl.Event]
    button.type = uint<-sdl.EventType.SDL_EVENT_MOUSE_BUTTON_DOWN
    button.button.windowID = 2u
    button.button.button = 1ub
    button.button.down = true
    button.button.clicks = 1ub
    button.button.x = 10.0
    button.button.y = 20.0
    let button_result = window_mod.translate_event(button, ref_of(space))
    match button_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.mouse_button as mouse_button:
                    expect_eq(mouse_button.value.window_id, 2u)
                    expect_eq(mouse_button.value.button, 1ub)
                    expect(mouse_button.value.down)
                    expect_eq(mouse_button.value.clicks, 1ub)
                    expect(mouse_button.value.x == 10.0 and mouse_button.value.y == 20.0)
                _:
                    expect(false, "expected mouse button")
        Option.none:
            expect(false, "expected mouse button translation")

    var wheel: sdl.Event = zero[sdl.Event]
    wheel.type = uint<-sdl.EventType.SDL_EVENT_MOUSE_WHEEL
    wheel.wheel.windowID = 2u
    wheel.wheel.x = 0.5
    wheel.wheel.y = -1.0
    wheel.wheel.mouse_x = 12.0
    wheel.wheel.mouse_y = 14.0
    let wheel_result = window_mod.translate_event(wheel, ref_of(space))
    match wheel_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.mouse_wheel as mouse_wheel:
                    expect(mouse_wheel.value.dx == 0.5 and mouse_wheel.value.dy == -1.0)
                    expect(mouse_wheel.value.mouse_x == 12.0 and mouse_wheel.value.mouse_y == 14.0)
                _:
                    expect(false, "expected mouse wheel")
        Option.none:
            expect(false, "expected mouse wheel translation")


@[test]
function test_translate_text_and_window_events() -> void:
    var space = arena.create(1024)
    defer: space.release()

    var text_event: sdl.Event = zero[sdl.Event]
    text_event.type = uint<-sdl.EventType.SDL_EVENT_TEXT_INPUT
    text_event.text.windowID = 4u
    text_event.text.text = c"hello"
    let text_result = window_mod.translate_event(text_event, ref_of(space))
    match text_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.text_input as text_input:
                    expect_eq(text_input.value.window_id, 4u)
                    expect(text_input.value.text == "hello")
                _:
                    expect(false, "expected text input")
        Option.none:
            expect(false, "expected text input translation")
    expect(space.offset > 0)

    var resize: sdl.Event = zero[sdl.Event]
    resize.type = uint<-sdl.EventType.SDL_EVENT_WINDOW_RESIZED
    resize.window.windowID = 4u
    resize.window.data1 = 800
    resize.window.data2 = 600
    let resize_result = window_mod.translate_event(resize, ref_of(space))
    match resize_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.window_resized as resized:
                    expect_eq(resized.value.window_id, 4u)
                    expect_eq(resized.value.width, 800)
                    expect_eq(resized.value.height, 600)
                _:
                    expect(false, "expected window resize")
        Option.none:
            expect(false, "expected window resize translation")

    var focus: sdl.Event = zero[sdl.Event]
    focus.type = uint<-sdl.EventType.SDL_EVENT_WINDOW_FOCUS_LOST
    focus.window.windowID = 4u
    let focus_result = window_mod.translate_event(focus, ref_of(space))
    match focus_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.window_focus as window_focus:
                    expect_eq(window_focus.value.window_id, 4u)
                    expect(not window_focus.value.gained)
                _:
                    expect(false, "expected window focus")
        Option.none:
            expect(false, "expected window focus translation")

    var close: sdl.Event = zero[sdl.Event]
    close.type = uint<-sdl.EventType.SDL_EVENT_WINDOW_CLOSE_REQUESTED
    close.window.windowID = 4u
    let close_result = window_mod.translate_event(close, ref_of(space))
    match close_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.window_close as window_close:
                    expect_eq(window_close.value.window_id, 4u)
                _:
                    expect(false, "expected window close")
        Option.none:
            expect(false, "expected window close translation")

    var quit: sdl.Event = zero[sdl.Event]
    quit.type = uint<-sdl.EventType.SDL_EVENT_QUIT
    let quit_result = window_mod.translate_event(quit, ref_of(space))
    match quit_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.quit:
                    pass
                _:
                    expect(false, "expected quit")
        Option.none:
            expect(false, "expected quit translation")


@[test]
function test_translate_drop_and_user_events() -> void:
    var space = arena.create(2048)
    defer: space.release()

    var drop: sdl.Event = zero[sdl.Event]
    drop.type = uint<-sdl.EventType.SDL_EVENT_DROP_FILE
    drop.drop.windowID = 6u
    drop.drop.x = 11.0
    drop.drop.y = 22.0
    drop.drop.source = c"test-app"
    drop.drop.data = c"/tmp/file.txt"
    let drop_result = window_mod.translate_event(drop, ref_of(space))
    match drop_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.file_drop as file_drop:
                    expect_eq(file_drop.value.window_id, 6u)
                    expect(file_drop.value.x == 11.0 and file_drop.value.y == 22.0)
                    expect(file_drop.value.source == "test-app")
                    expect(file_drop.value.path == "/tmp/file.txt")
                _:
                    expect(false, "expected file drop")
        Option.none:
            expect(false, "expected file drop translation")

    var user: sdl.Event = zero[sdl.Event]
    user.type = uint<-sdl.EventType.SDL_EVENT_USER
    user.user.windowID = 6u
    user.user.code = 42
    let user_result = window_mod.translate_event(user, ref_of(space))
    match user_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.user as user_event:
                    expect_eq(user_event.value.window_id, 6u)
                    expect_eq(user_event.value.code, 42)
                _:
                    expect(false, "expected user event")
        Option.none:
            expect(false, "expected user event translation")

    var unknown: sdl.Event = zero[sdl.Event]
    unknown.type = uint<-sdl.EventType.SDL_EVENT_MOUSE_ADDED
    expect(window_mod.translate_event(unknown, ref_of(space)).is_none())


@[test]
function test_translate_audio_device_events() -> void:
    var space = arena.create(256)
    defer: space.release()

    var added: sdl.Event = zero[sdl.Event]
    added.type = uint<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_ADDED
    added.adevice.which = 9u
    added.adevice.recording = false
    let added_result = window_mod.translate_event(added, ref_of(space))
    match added_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.audio_device as audio:
                    expect_eq(audio.value.device, 9u)
                    expect(not audio.value.recording)
                    expect(audio.value.kind == events_mod.AudioDeviceEventKind.added)
                _:
                    expect(false, "expected audio device added")
        Option.none:
            expect(false, "expected audio device translation")

    var changed: sdl.Event = zero[sdl.Event]
    changed.type = uint<-sdl.EventType.SDL_EVENT_AUDIO_DEVICE_FORMAT_CHANGED
    changed.adevice.which = 11u
    changed.adevice.recording = true
    let changed_result = window_mod.translate_event(changed, ref_of(space))
    match changed_result:
        Option.some as payload:
            match payload.value:
                events_mod.Event.audio_device as audio:
                    expect_eq(audio.value.device, 11u)
                    expect(audio.value.recording)
                    expect(audio.value.kind == events_mod.AudioDeviceEventKind.format_changed)
                _:
                    expect(false, "expected audio format change")
        Option.none:
            expect(false, "expected audio device translation")
