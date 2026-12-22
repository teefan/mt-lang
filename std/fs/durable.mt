## Reusable durable filesystem primitives and advisory file locks.
##
## This is the fallback implementation for targets without a verified durable
## backend (Windows and WASM).  Every operation fails explicitly with
## `ErrorKind.unsupported` so callers never silently downgrade to a
## non-durable or non-atomic path.  Linux and Android use `durable.linux.mt`.

import std.string as string

public enum ErrorKind: int
    unsupported = 0
    invalid_argument = 1
    open_failed = 2
    write_failed = 3
    sync_failed = 4
    close_failed = 5
    temp_create_failed = 6
    rename_failed = 7
    directory_create_failed = 8
    directory_sync_failed = 9
    lock_open_failed = 10
    lock_failed = 11
    unlock_failed = 12
    aborted_by_hook = 13

public struct Error:
    kind: ErrorKind
    code: int
    message: string.String


extending Error:
    public editable function release() -> void:
        this.message.release()

public enum PublishState: int
    durable = 0
    replaced_uncertain = 1

public struct WriteOutcome:
    state: PublishState
    detail: string.String


extending WriteOutcome:
    public function is_durable() -> bool:
        return this.state == PublishState.durable

    public function is_uncertain() -> bool:
        return this.state == PublishState.replaced_uncertain

    public editable function release() -> void:
        this.detail.release()

public struct WriteOptions:
    create_parents: bool
    mode: int
    ## Borrowed context forwarded to StageHook (empty when unused).
    hook_context: str

public enum Stage: int
    before_temp_create = 0
    temp_created = 1
    after_write = 2
    after_file_sync = 3
    before_rename = 4
    after_rename = 5
    before_parent_sync = 6

public type StageHook = proc(stage: Stage, path: str, context: str) -> bool

public enum LockKind: int
    shared = 0
    exclusive = 1

public struct FileLock:
    descriptor: int
    kind: LockKind
    held: bool


extending FileLock:
    public function is_held() -> bool:
        return this.held

    public editable function release() -> Result[bool, Error]:
        if not this.held:
            return Result[bool, Error].success(value = true)
        return unsupported_bool()


public function default_write_options() -> WriteOptions:
    return WriteOptions(create_parents = true, mode = 420, hook_context = "")


function unsupported_error(operation: str) -> Error:
    return Error(
        kind = ErrorKind.unsupported,
        code = -95,
        message = string.String.from_str(operation),
    )


function unsupported_bool() -> Result[bool, Error]:
    return Result[bool, Error].failure(error = unsupported_error("durable fs primitive is unsupported on this target"))


function unsupported_outcome() -> Result[WriteOutcome, Error]:
    return Result[WriteOutcome, Error].failure(
        error = unsupported_error("durable atomic replacement is unsupported on this target"),
    )


function unsupported_lock() -> Result[FileLock, Error]:
    return Result[FileLock, Error].failure(error = unsupported_error("file locking is unsupported on this target"))


function unsupported_try_lock() -> Result[Option[FileLock], Error]:
    return Result[Option[FileLock], Error].failure(
        error = unsupported_error("file locking is unsupported on this target"),
    )


public function write_bytes_atomic(path: str, content: const_span[ubyte]) -> Result[WriteOutcome, Error]:
    let _ = path
    let _ = content
    return unsupported_outcome()


public function write_bytes_atomic_with(
    path: str,
    content: const_span[ubyte],
    options: WriteOptions,
    hook: StageHook,
) -> Result[WriteOutcome, Error]:
    let _ = path
    let _ = content
    let _ = options
    let _ = hook
    return unsupported_outcome()


public function write_text_atomic(path: str, content: str) -> Result[WriteOutcome, Error]:
    let _ = path
    let _ = content
    return unsupported_outcome()


public function write_text_atomic_with(
    path: str,
    content: str,
    options: WriteOptions,
    hook: StageHook,
) -> Result[WriteOutcome, Error]:
    let _ = path
    let _ = content
    let _ = options
    let _ = hook
    return unsupported_outcome()


public function write_bytes_durable(path: str, content: const_span[ubyte], mode: int) -> Result[bool, Error]:
    let _ = path
    let _ = content
    let _ = mode
    return unsupported_bool()


public function write_text_durable(path: str, content: str) -> Result[bool, Error]:
    let _ = path
    let _ = content
    return unsupported_bool()


public function write_text_durable_mode(path: str, content: str, mode: int) -> Result[bool, Error]:
    let _ = path
    let _ = content
    let _ = mode
    return unsupported_bool()


public function sync_directory(path: str) -> Result[bool, Error]:
    let _ = path
    return unsupported_bool()


public function create_directories_durable(path: str) -> Result[bool, Error]:
    let _ = path
    return unsupported_bool()


public function acquire_shared(path: str) -> Result[FileLock, Error]:
    let _ = path
    return unsupported_lock()


public function acquire_exclusive(path: str) -> Result[FileLock, Error]:
    let _ = path
    return unsupported_lock()


public function try_acquire_shared(path: str) -> Result[Option[FileLock], Error]:
    let _ = path
    return unsupported_try_lock()


public function try_acquire_exclusive(path: str) -> Result[Option[FileLock], Error]:
    let _ = path
    return unsupported_try_lock()
