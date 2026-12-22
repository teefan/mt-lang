import std.c.thread as c
import std.mem.heap as heap
import std.str as text
import std.string as string

public type NativeThreadHandle = c.mt_thread_handle

public struct Error:
    code: int
    message: string.String

public struct Thread:
    handle: ptr[NativeThreadHandle]?


struct RawStartState:
    entry: fn(arg: ptr[void]) -> void
    arg: ptr[void]


struct VoidStartState:
    run: fn() -> void


function libuv_error(code: int) -> Error:
    return Error(code = code, message = string.String.from_str(text.cstr_as_str(c.mt_thread_error_text(code))))


function thread_handle(handle: ptr[NativeThreadHandle]?) -> ptr[NativeThreadHandle]:
    let live_handle = handle else:
        fatal(c"thread handle is released")

    return live_handle


function allocate_thread_handle() -> ptr[NativeThreadHandle]:
    let raw = heap.must_alloc_zeroed_bytes(1, c.mt_thread_handle_size())
    return unsafe: ptr[NativeThreadHandle]<-raw


function release_thread_handle(handle: ptr[NativeThreadHandle]?) -> void:
    heap.release_bytes(unsafe: ptr[void]<-handle)


function thread_entry_raw(frame: ptr[void]) -> void:
    let state = unsafe: ptr[RawStartState]<-frame
    let entry = unsafe: read(state).entry
    let arg = unsafe: read(state).arg
    heap.release(state)
    entry(arg)


function thread_entry_void(frame: ptr[void]) -> void:
    let state = unsafe: ptr[VoidStartState]<-frame
    let run = unsafe: read(state).run
    heap.release(state)
    run()


public function spawn_raw(entry: fn(arg: ptr[void]) -> void, arg: ptr[void]) -> Result[Thread, Error]:
    let handle = allocate_thread_handle()
    let state = heap.must_alloc_zeroed[RawStartState](1)
    state.entry = entry
    state.arg = arg

    let status_code = c.mt_thread_create(handle, thread_entry_raw, heap.own_to_ptr(state))
    if status_code != 0:
        heap.release(unsafe: ptr[void]<-state)
        release_thread_handle(handle)
        return Result[Thread, Error].failure(error = libuv_error(status_code))

    return Result[Thread, Error].success(value = Thread(handle = handle))


public function spawn(run: fn() -> void) -> Result[Thread, Error]:
    let handle = allocate_thread_handle()
    let state = heap.must_alloc_zeroed[VoidStartState](1)
    state.run = run

    let status_code = c.mt_thread_create(handle, thread_entry_void, heap.own_to_ptr(state))
    if status_code != 0:
        heap.release(unsafe: ptr[void]<-state)
        release_thread_handle(handle)
        return Result[Thread, Error].failure(error = libuv_error(status_code))

    return Result[Thread, Error].success(value = Thread(handle = handle))


extending Error:
    public editable function release() -> void:
        this.message.release()


extending Thread:
    public editable function release() -> void:
        let handle = this.handle else:
            return

        let status_code = c.mt_thread_detach(handle)
        if status_code != 0:
            fatal(c"thread release detach failed")

        release_thread_handle(handle)
        this.handle = null

    public function joinable() -> bool:
        return this.handle != null [ptr[NativeThreadHandle]]

    public editable function join() -> Result[bool, Error]:
        let handle = this.handle else:
            return Result[bool, Error].failure(error = Error(
                code = -1,
                message = string.String.from_str("thread handle is released"),
            ))

        let status_code = c.mt_thread_join(handle)
        if status_code != 0:
            return Result[bool, Error].failure(error = libuv_error(status_code))

        release_thread_handle(handle)
        this.handle = null
        return Result[bool, Error].success(value = true)


public function sleep_ms(milliseconds: uint) -> void:
    c.mt_thread_sleep_ms(milliseconds)
