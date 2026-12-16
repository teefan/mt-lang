import std.engine.events as events


@[test]
function test_event_queue_push_poll_order() -> void:
    var queue = events.EventQueue.create()
    defer: queue.release()

    expect(queue.is_empty())
    expect_eq(queue.len(), 0)
    expect_eq(queue.pending(), 0)

    queue.push(events.Event.quit)
    queue.push(events.Event.key(value = events.KeyEvent(
        window_id = 1u,
        key = 27u,
        scancode = 41,
        mods = 0u,
        down = true,
        repeat = false,
    )))
    expect_eq(queue.len(), 2)
    expect_eq(queue.pending(), 2)
    expect(not queue.is_empty())

    let first = queue.poll_event() else:
        expect(false, "expected quit event")
        return
    match first:
        events.Event.quit:
            pass
        _:
            expect(false, "expected quit variant")

    expect_eq(queue.pending(), 1)
    let second = queue.poll_event() else:
        expect(false, "expected key event")
        return
    match second:
        events.Event.key as payload:
            expect_eq(payload.value.window_id, 1u)
            expect_eq(payload.value.key, 27u)
            expect_eq(payload.value.scancode, 41)
            expect(payload.value.down)
            expect(not payload.value.repeat)
        _:
            expect(false, "expected key variant")

    expect(queue.poll_event().is_none())
    expect(queue.is_empty())


@[test]
function test_event_queue_clear_and_capacity() -> void:
    var queue = events.EventQueue.with_capacity(8)
    defer: queue.release()

    queue.push(events.Event.quit)
    let _ = queue.poll_event()
    queue.push(events.Event.window_close(value = events.WindowCloseEvent(window_id = 3u)))
    queue.clear()
    expect(queue.is_empty())
    expect_eq(queue.len(), 0)
    expect_eq(queue.pending(), 0)

    queue.push(events.Event.window_resized(value = events.WindowResizeEvent(
        window_id = 3u,
        width = 800,
        height = 600,
    )))
    let next = queue.poll_event() else:
        expect(false, "expected resize event")
        return
    match next:
        events.Event.window_resized as payload:
            expect_eq(payload.value.width, 800)
            expect_eq(payload.value.height, 600)
        _:
            expect(false, "expected resize variant")


@[test]
function test_event_queue_event_at_is_non_consuming() -> void:
    var queue = events.EventQueue.with_capacity(4)
    defer: queue.release()
    queue.push(events.Event.audio_device(value = events.AudioDeviceEvent(
        device = 9u,
        recording = false,
        kind = events.AudioDeviceEventKind.format_changed,
    )))
    queue.push(events.Event.quit)

    let first = queue.event_at(0) else:
        expect(false, "expected first event")
        return
    match first:
        events.Event.audio_device as payload:
            expect_eq(payload.value.device, 9u)
            expect(not payload.value.recording)
            expect(payload.value.kind == events.AudioDeviceEventKind.format_changed)
        _:
            expect(false, "expected audio device event")
    let second = queue.event_at(1) else:
        expect(false, "expected second event")
        return
    match second:
        events.Event.quit:
            pass
        _:
            expect(false, "expected quit event")
    expect(queue.event_at(2).is_none())
    expect_eq(queue.pending(), 2)
    let polled = queue.poll_event() else:
        expect(false, "expected first polled event")
        return
    match polled:
        events.Event.audio_device:
            pass
        _:
            expect(false, "expected audio device event on poll")
    expect_eq(queue.pending(), 1)
