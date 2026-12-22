## Reusable durable filesystem primitives and advisory file locks (Linux/Android).
##
## Guarantees:
## - `write_bytes_atomic` / `write_text_atomic` create an exclusive temporary
##   sibling in the target directory, write all bytes, fsync the file, check
##   close, rename atomically over the target, then fsync the parent directory.
##   A `Result.failure` means publication did not happen (the target still has
##   its old bytes; the temporary file was cleaned up on a best-effort basis).
##   A successful result with `WriteOutcome.state == replaced_uncertain` means
##   the rename completed (the target has the complete new bytes) but a
##   post-rename stage failed (parent directory fsync or an injected hook), so
##   crash durability is not confirmed.  `PublishState.durable` means all
##   steps including parent directory fsync succeeded.
## - `write_bytes_durable` / `write_text_durable` write, fsync, and check close
##   on the target path itself.  They are not atomic: a failure can leave a
##   truncated/partial target.  They do not rename or sync the parent; callers
##   needing replacement semantics use the atomic API.
## - `create_directories_durable` creates missing parents and fsyncs the
##   shallowest existing parent followed by each created directory.
## - `sync_directory` fsyncs a directory descriptor and checks close.
## - Advisory locks use Linux `flock(2)` on a lock file created O_RDWR|O_CREAT.
##   Shared locks may be held concurrently; exclusive locks exclude shared and
##   exclusive holders.  Blocking acquisition retries EINTR; nonblocking
##   acquisition returns `Ok(None)` on contention.  Handles are explicit:
##   call `FileLock.release()` or let process exit close descriptors/release
##   locks.  `flock` locks are per open file description, not reentrant; a
##   duplicated descriptor shares the lock, while a fresh open in the same
##   process contends.  Network filesystems' flock/fsync semantics are outside
##   this module's guarantees.  No whole-transaction atomicity is implied by a
##   single-file replacement or lock.
## - Windows/WASM use `durable.mt`, which reports `ErrorKind.unsupported` for
##   every operation instead of silently weakening guarantees.  Android shares
##   this Linux/POSIX implementation through the loader's Linux fallback.

import std.c.durable as raw
import std.fs as fs
import std.mem.arena as arena
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec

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
        this.held = false
        let descriptor = this.descriptor
        this.descriptor = -1
        var raw_error = zero[raw.mt_durable_error]
        let unlock_status = raw.mt_durable_unlock_fd(descriptor, raw_error)
        if unlock_status != 0:
            let mapped = take_raw_error(raw_error, ErrorKind.unlock_failed, "cannot release file lock")
            close_fd_quiet(descriptor)
            return Result[bool, Error].failure(error = mapped)
        var close_error = zero[raw.mt_durable_error]
        if raw.mt_durable_close_fd(descriptor, close_error) != 0:
            return Result[bool, Error].failure(
                error = take_raw_error(close_error, ErrorKind.close_failed, "cannot close lock file"),
            )
        return Result[bool, Error].success(value = true)


public function default_write_options() -> WriteOptions:
    return WriteOptions(create_parents = true, mode = 420, hook_context = "")


function take_owned_string(data: ptr[char]?, len: ptr_uint) -> string.String:
    if data == null:
        if len != 0:
            fatal(c"durable.take_owned_string missing storage")
        return string.String.create()
    return unsafe: string.String(
        data = ptr[ubyte]<-data,
        len = len,
        capacity = len,
        owns_storage = true,
    )


function take_raw_message(raw_error: raw.mt_durable_error, fallback: str) -> string.String:
    if raw_error.message_data != null:
        return take_owned_string(raw_error.message_data, raw_error.message_len)
    return string.String.from_str(fallback)


function take_raw_error(raw_error: raw.mt_durable_error, kind: ErrorKind, fallback: str) -> Error:
    return Error(
        kind = kind,
        code = raw_error.code,
        message = take_raw_message(raw_error, fallback),
    )


function discard_raw_error(raw_error: raw.mt_durable_error) -> void:
    if raw_error.message_data != null:
        var owned = take_owned_string(raw_error.message_data, raw_error.message_len)
        owned.release()


function make_error(kind: ErrorKind, code: int, message: str) -> Error:
    return Error(kind = kind, code = code, message = string.String.from_str(message))


function invalid_argument_error(message: str) -> Error:
    return make_error(ErrorKind.invalid_argument, -1, message)


function allow_stage(stage: Stage, path: str, context: str) -> bool:
    let _ = stage
    let _ = path
    let _ = context
    return true


function stage_name(stage: Stage) -> str:
    match stage:
        Stage.before_temp_create:
            return "before_temp_create"
        Stage.temp_created:
            return "temp_created"
        Stage.after_write:
            return "after_write"
        Stage.after_file_sync:
            return "after_file_sync"
        Stage.before_rename:
            return "before_rename"
        Stage.after_rename:
            return "after_rename"
        Stage.before_parent_sync:
            return "before_parent_sync"
    return "unknown"


function aborted_error(stage: Stage) -> Error:
    var message = string.String.from_str("operation aborted by stage hook at ")
    message.append(stage_name(stage))
    return Error(kind = ErrorKind.aborted_by_hook, code = -1, message = message)


function close_fd_quiet(descriptor: int) -> void:
    if descriptor < 0:
        return
    var raw_error = zero[raw.mt_durable_error]
    let status = raw.mt_durable_close_fd(descriptor, raw_error)
    if status != 0:
        discard_raw_error(raw_error)


function cleanup_temp(path: str) -> void:
    match fs.remove(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function release_string_values(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe: read(item).release()
        index += 1
    values.release()


public function sync_directory(path: str) -> Result[bool, Error]:
    if path.len == 0:
        return Result[bool, Error].failure(error = invalid_argument_error("directory path cannot be empty"))
    var space = arena.create(path.len + 1)
    defer: space.release()
    var raw_error = zero[raw.mt_durable_error]
    let status = raw.mt_durable_sync_directory(space.to_cstr(path), raw_error)
    if status != 0:
        return Result[bool, Error].failure(
            error = take_raw_error(raw_error, ErrorKind.directory_sync_failed, "directory sync failed"),
        )
    return Result[bool, Error].success(value = true)


public function create_directories_durable(path: str) -> Result[bool, Error]:
    if path.len == 0:
        return Result[bool, Error].success(value = true)
    if fs.exists(path):
        if fs.is_directory(path):
            return Result[bool, Error].success(value = true)
        return Result[bool, Error].failure(
            error = make_error(
                ErrorKind.directory_create_failed,
                -1,
                "cannot create directory: path exists and is not a directory",
            ),
        )
    var missing = vec.Vec[string.String].create()
    defer: release_string_values(ref_of(missing))
    var probe = string.String.from_str(path)
    defer: probe.release()
    while probe.len > 0 and not fs.exists(probe.as_str()):
        missing.push(string.String.from_str(probe.as_str()))
        let parent = path_ops.dirname(probe.as_str())
        if parent.equal(probe.as_str()) or parent.len == 0:
            break
        probe.clear()
        probe.append(parent)
    match fs.create_directories(path):
        Result.failure as failure:
            var raw_fs_error = failure.error
            var mapped = Error(
                kind = ErrorKind.directory_create_failed,
                code = raw_fs_error.code,
                message = string.String.from_str(raw_fs_error.message.as_str()),
            )
            raw_fs_error.release()
            return Result[bool, Error].failure(error = mapped)
        Result.success:
            pass
    if missing.len() > 0:
        let shallow_entry = missing.get(missing.len() - 1) else:
            return Result[bool, Error].success(value = true)
        let shallow_path = unsafe: read(shallow_entry).as_str()
        let shallow_parent = path_ops.dirname(shallow_path)
        if shallow_parent.len > 0 and fs.exists(shallow_parent):
            match sync_directory(shallow_parent):
                Result.failure as failure:
                    return Result[bool, Error].failure(error = failure.error)
                Result.success:
                    pass
        var index = missing.len()
        while index > 0:
            index -= 1
            let entry = missing.get(index) else:
                break
            let created_path = unsafe: read(entry).as_str()
            match sync_directory(created_path):
                Result.failure as failure:
                    return Result[bool, Error].failure(error = failure.error)
                Result.success:
                    pass
    return Result[bool, Error].success(value = true)


public function write_bytes_durable(
    path: str,
    content: const_span[ubyte],
    mode: int,
) -> Result[bool, Error]:
    if path.len == 0:
        return Result[bool, Error].failure(error = invalid_argument_error("file path cannot be empty"))
    var space = arena.create(path.len + 1)
    defer: space.release()
    var descriptor: int = -1
    var raw_error = zero[raw.mt_durable_error]
    if raw.mt_durable_open_target(space.to_cstr(path), mode, descriptor, raw_error) != 0:
        return Result[bool, Error].failure(
            error = take_raw_error(raw_error, ErrorKind.open_failed, "cannot open file for durable write"),
        )
    if raw.mt_durable_write_all(descriptor, content.data, content.len, raw_error) != 0:
        let mapped = take_raw_error(raw_error, ErrorKind.write_failed, "durable write failed")
        close_fd_quiet(descriptor)
        return Result[bool, Error].failure(error = mapped)
    if raw.mt_durable_fsync_fd(descriptor, raw_error) != 0:
        let mapped = take_raw_error(raw_error, ErrorKind.sync_failed, "durable file sync failed")
        close_fd_quiet(descriptor)
        return Result[bool, Error].failure(error = mapped)
    if raw.mt_durable_close_fd(descriptor, raw_error) != 0:
        return Result[bool, Error].failure(
            error = take_raw_error(raw_error, ErrorKind.close_failed, "durable close failed"),
        )
    return Result[bool, Error].success(value = true)


public function write_text_durable_mode(path: str, content: str, mode: int) -> Result[bool, Error]:
    return write_bytes_durable(path, text_ops.as_byte_span(content), mode)


public function write_text_durable(path: str, content: str) -> Result[bool, Error]:
    return write_bytes_durable(path, text_ops.as_byte_span(content), 420)


function write_bytes_atomic_impl(
    path: str,
    content: const_span[ubyte],
    options: WriteOptions,
    hook: StageHook,
) -> Result[WriteOutcome, Error]:
    if path.len == 0:
        return Result[WriteOutcome, Error].failure(error = invalid_argument_error("file path cannot be empty"))
    let directory = path_ops.dirname(path)
    if options.create_parents:
        match create_directories_durable(directory):
            Result.failure as failure:
                return Result[WriteOutcome, Error].failure(error = failure.error)
            Result.success:
                pass
    if not hook(Stage.before_temp_create, path, options.hook_context):
        return Result[WriteOutcome, Error].failure(error = aborted_error(Stage.before_temp_create))

    var space = arena.create(directory.len + path.len + 8)
    defer: space.release()
    let directory_cstr = space.to_cstr(directory)
    let stem = path_ops.basename(path)
    let stem_cstr = space.to_cstr(stem)
    var raw_path = zero[raw.mt_durable_string]
    var descriptor: int = -1
    var raw_error = zero[raw.mt_durable_error]
    if raw.mt_durable_open_temp(
        directory_cstr,
        stem_cstr,
        options.mode,
        descriptor,
        raw_path,
        raw_error,
    ) != 0:
        return Result[WriteOutcome, Error].failure(
            error = take_raw_error(raw_error, ErrorKind.temp_create_failed, "cannot create temporary file"),
        )
    var temp_path = take_owned_string(raw_path.data, raw_path.len)
    defer: temp_path.release()

    if not hook(Stage.temp_created, path, options.hook_context):
        close_fd_quiet(descriptor)
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = aborted_error(Stage.temp_created))

    if raw.mt_durable_write_all(descriptor, content.data, content.len, raw_error) != 0:
        let mapped = take_raw_error(raw_error, ErrorKind.write_failed, "atomic write failed")
        close_fd_quiet(descriptor)
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = mapped)
    if not hook(Stage.after_write, path, options.hook_context):
        close_fd_quiet(descriptor)
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = aborted_error(Stage.after_write))

    if raw.mt_durable_fsync_fd(descriptor, raw_error) != 0:
        let mapped = take_raw_error(raw_error, ErrorKind.sync_failed, "atomic write file sync failed")
        close_fd_quiet(descriptor)
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = mapped)
    if not hook(Stage.after_file_sync, path, options.hook_context):
        close_fd_quiet(descriptor)
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = aborted_error(Stage.after_file_sync))

    if raw.mt_durable_close_fd(descriptor, raw_error) != 0:
        let mapped = take_raw_error(raw_error, ErrorKind.close_failed, "atomic write close failed")
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = mapped)
    if not hook(Stage.before_rename, path, options.hook_context):
        cleanup_temp(temp_path.as_str())
        return Result[WriteOutcome, Error].failure(error = aborted_error(Stage.before_rename))

    match fs.rename(temp_path.as_str(), path):
        Result.failure as failure:
            var rename_failure = failure.error
            let code = rename_failure.code
            var message = string.String.from_str(rename_failure.message.as_str())
            rename_failure.release()
            cleanup_temp(temp_path.as_str())
            return Result[WriteOutcome, Error].failure(
                error = Error(kind = ErrorKind.rename_failed, code = code, message = message),
            )
        Result.success:
            pass
    if not hook(Stage.after_rename, path, options.hook_context):
        return Result[WriteOutcome, Error].success(
            value = WriteOutcome(
                state = PublishState.replaced_uncertain,
                detail = string.String.from_str(
                    "atomic rename succeeded but stage hook aborted after rename; durability unconfirmed",
                ),
            ),
        )
    if not hook(Stage.before_parent_sync, path, options.hook_context):
        return Result[WriteOutcome, Error].success(
            value = WriteOutcome(
                state = PublishState.replaced_uncertain,
                detail = string.String.from_str(
                    "atomic rename succeeded but stage hook aborted before parent sync; durability unconfirmed",
                ),
            ),
        )
    match sync_directory(directory):
        Result.failure as failure:
            var sync_failure = failure.error
            var detail = string.String.from_str(
                "atomic rename succeeded but parent directory sync failed; durability unconfirmed: ",
            )
            detail.append(sync_failure.message.as_str())
            sync_failure.release()
            return Result[WriteOutcome, Error].success(
                value = WriteOutcome(state = PublishState.replaced_uncertain, detail = detail),
            )
        Result.success:
            pass
    return Result[WriteOutcome, Error].success(
        value = WriteOutcome(state = PublishState.durable, detail = string.String.create()),
    )


public function write_bytes_atomic_with(
    path: str,
    content: const_span[ubyte],
    options: WriteOptions,
    hook: StageHook,
) -> Result[WriteOutcome, Error]:
    return write_bytes_atomic_impl(path, content, options, hook)


public function write_bytes_atomic(path: str, content: const_span[ubyte]) -> Result[WriteOutcome, Error]:
    return write_bytes_atomic_impl(path, content, default_write_options(), allow_stage)


public function write_text_atomic_with(
    path: str,
    content: str,
    options: WriteOptions,
    hook: StageHook,
) -> Result[WriteOutcome, Error]:
    return write_bytes_atomic_impl(path, text_ops.as_byte_span(content), options, hook)


public function write_text_atomic(path: str, content: str) -> Result[WriteOutcome, Error]:
    return write_bytes_atomic_impl(path, text_ops.as_byte_span(content), default_write_options(), allow_stage)


function acquire_lock(
    path: str,
    kind: LockKind,
    nonblocking: bool,
) -> Result[Option[FileLock], Error]:
    if path.len == 0:
        return Result[Option[FileLock], Error].failure(
            error = invalid_argument_error("lock path cannot be empty"),
        )
    let directory = path_ops.dirname(path)
    match create_directories_durable(directory):
        Result.failure as failure:
            return Result[Option[FileLock], Error].failure(error = failure.error)
        Result.success:
            pass
    var space = arena.create(path.len + 1)
    defer: space.release()
    var descriptor: int = -1
    var raw_error = zero[raw.mt_durable_error]
    if raw.mt_durable_open_lock(space.to_cstr(path), 420, descriptor, raw_error) != 0:
        return Result[Option[FileLock], Error].failure(
            error = take_raw_error(raw_error, ErrorKind.lock_open_failed, "cannot open lock file"),
        )
    let exclusive_flag = if kind == LockKind.exclusive: 1 else: 0
    let nonblock_flag = if nonblocking: 1 else: 0
    let lock_status = raw.mt_durable_lock_fd(descriptor, exclusive_flag, nonblock_flag, raw_error)
    if lock_status == 0:
        return Result[Option[FileLock], Error].success(
            value = Option[FileLock].some(
                value = FileLock(descriptor = descriptor, kind = kind, held = true),
            ),
        )
    if lock_status == 1:
        close_fd_quiet(descriptor)
        return Result[Option[FileLock], Error].success(value = Option[FileLock].none())
    let mapped = take_raw_error(raw_error, ErrorKind.lock_failed, "cannot acquire file lock")
    close_fd_quiet(descriptor)
    return Result[Option[FileLock], Error].failure(error = mapped)


public function acquire_shared(path: str) -> Result[FileLock, Error]:
    match acquire_lock(path, LockKind.shared, false):
        Result.failure as failure:
            return Result[FileLock, Error].failure(error = failure.error)
        Result.success as payload:
            match payload.value:
                Option.some as lock_value:
                    return Result[FileLock, Error].success(value = lock_value.value)
                Option.none:
                    return Result[FileLock, Error].failure(
                        error = make_error(ErrorKind.lock_failed, -1, "blocking lock unexpectedly would block"),
                    )


public function acquire_exclusive(path: str) -> Result[FileLock, Error]:
    match acquire_lock(path, LockKind.exclusive, false):
        Result.failure as failure:
            return Result[FileLock, Error].failure(error = failure.error)
        Result.success as payload:
            match payload.value:
                Option.some as lock_value:
                    return Result[FileLock, Error].success(value = lock_value.value)
                Option.none:
                    return Result[FileLock, Error].failure(
                        error = make_error(ErrorKind.lock_failed, -1, "blocking lock unexpectedly would block"),
                    )


public function try_acquire_shared(path: str) -> Result[Option[FileLock], Error]:
    return acquire_lock(path, LockKind.shared, true)


public function try_acquire_exclusive(path: str) -> Result[Option[FileLock], Error]:
    return acquire_lock(path, LockKind.exclusive, true)
