## Pull-based unified event queue translated from SDL3.
##
## The event payloads are engine-owned value structs; text payloads are
## `str` views copied into the frame arena and remain valid only until
## `end_frame()`. Pure module: no SDL3 dependency, so the queue and event model
## can be unit-tested headlessly.

import std.vec as vec

public const DEFAULT_EVENT_CAPACITY: ptr_uint = 256

public struct KeyEvent:
    window_id: uint
    key: uint
    scancode: int
    mods: uint
    down: bool
    repeat: bool

public struct MouseMotionEvent:
    window_id: uint
    x: float
    y: float
    dx: float
    dy: float
    buttons: uint

public struct MouseButtonEvent:
    window_id: uint
    button: ubyte
    down: bool
    clicks: ubyte
    x: float
    y: float

public struct MouseWheelEvent:
    window_id: uint
    dx: float
    dy: float
    mouse_x: float
    mouse_y: float
    direction: int

public struct TextInputEvent:
    window_id: uint
    text: str

public struct WindowResizeEvent:
    window_id: uint
    width: int
    height: int

public struct WindowFocusEvent:
    window_id: uint
    gained: bool

public struct WindowCloseEvent:
    window_id: uint

public struct DropEvent:
    window_id: uint
    x: float
    y: float
    source: str
    path: str

public struct GamepadButtonEvent:
    device: uint
    slot: int
    button: ubyte
    down: bool

public struct GamepadAxisEvent:
    device: uint
    slot: int
    axis: ubyte
    value: float

public struct GamepadDeviceEvent:
    device: uint
    slot: int
    added: bool

public struct UserEvent:
    window_id: uint
    code: int
    data1: ptr[void]?
    data2: ptr[void]?

public enum AudioDeviceEventKind: ubyte
    added = 0
    removed = 1
    format_changed = 2

public struct AudioDeviceEvent:
    device: uint
    recording: bool
    kind: AudioDeviceEventKind

public variant Event:
    quit
    key(value: KeyEvent)
    mouse_motion(value: MouseMotionEvent)
    mouse_button(value: MouseButtonEvent)
    mouse_wheel(value: MouseWheelEvent)
    text_input(value: TextInputEvent)
    window_resized(value: WindowResizeEvent)
    window_focus(value: WindowFocusEvent)
    window_close(value: WindowCloseEvent)
    file_drop(value: DropEvent)
    gamepad_button(value: GamepadButtonEvent)
    gamepad_axis(value: GamepadAxisEvent)
    gamepad_device(value: GamepadDeviceEvent)
    user(value: UserEvent)
    audio_device(value: AudioDeviceEvent)

## Per-frame event queue. `clear()` is called at frame boundaries; events are
## copied on `poll_event()` so the queue retains ownership of its vector.
public struct EventQueue:
    events: vec.Vec[Event]
    cursor: ptr_uint


extending EventQueue:
    public static function create() -> EventQueue:
        return EventQueue(events = vec.Vec[Event].create(), cursor = 0)

    public static function with_capacity(capacity: ptr_uint) -> EventQueue:
        return EventQueue(events = vec.Vec[Event].with_capacity(capacity), cursor = 0)

    public editable function release() -> void:
        this.events.release()
        this.cursor = 0

    public editable function clear() -> void:
        this.events.clear()
        this.cursor = 0

    public editable function push(event_value: Event) -> void:
        this.events.push(event_value)

    public editable function poll_event() -> Option[Event]:
        if this.cursor >= this.events.len():
            return Option[Event].none
        let stored = this.events.get(this.cursor) else:
            return Option[Event].none
        let event_value = unsafe: read(stored)
        this.cursor += 1
        return Option[Event].some(value = event_value)

    public function len() -> ptr_uint:
        return this.events.len()

    public function event_at(index: ptr_uint) -> Option[Event]:
        if index >= this.events.len():
            return Option[Event].none
        let stored = this.events.get(index) else:
            return Option[Event].none
        return Option[Event].some(value = unsafe: read(stored))

    public function pending() -> ptr_uint:
        if this.cursor >= this.events.len():
            return 0
        return this.events.len() - this.cursor

    public function is_empty() -> bool:
        return this.cursor >= this.events.len()
