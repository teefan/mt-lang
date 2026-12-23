import std.c.fs as c
import std.bytes as bytes
import std.libc as libc
import std.mem.arena as arena
import std.mem.heap as heap
import std.path as path_ops
import std.str as text
import std.string as string
import std.vec as vec

const path_kind_none: int = 0
const path_kind_file: int = 1
const path_kind_directory: int = 2
const path_kind_other: int = 3
public struct Error:
    code: int
    message: string.String

public struct Entries:
    values: vec.Vec[string.String]
    ## Names omitted because they are not valid UTF-8.  Always zero for
    ## `list_entries`; `list_entries_lossy` counts them here.
    skipped_non_utf8: ptr_uint

public enum MetadataKind: int
    none = 0
    file = 1
    directory = 2
    other = 3

public struct Metadata:
    kind: MetadataKind
    mode: int
    size: ptr_uint
    modified_seconds: ptr_int
    modified_nanoseconds: ptr_int
    link_count: ptr_uint

## Sequential read handle returned by `fs.open`.  Callers own the descriptor
## and must close it with `release` or `close`.
public struct File:
    is_open: bool
    descriptor: int


function take_owned_string(data: ptr[char]?, len: ptr_uint) -> string.String:
    if data == null:
        if len != 0:
            fatal(c"fs.take_owned_string missing storage")

        return string.String.create()

    return unsafe: string.String(data = ptr[ubyte]<-data, len = len, capacity = len, owns_storage = true)


function take_owned_bytes(data: ptr[char]?, len: ptr_uint) -> bytes.Bytes:
    if data == null:
        if len != 0:
            fatal(c"fs.take_owned_bytes missing storage")

        return bytes.Bytes.empty()

    return unsafe: bytes.Bytes(data = own[ubyte]<-ptr[ubyte]<-data, len = len)


function take_error(raw: c.mt_fs_error, fallback: str) -> Error:
    if raw.message_data == null and raw.message_len == 0:
        return Error(code = raw.code, message = string.String.from_str(fallback))

    return Error(code = raw.code, message = take_owned_string(raw.message_data, raw.message_len))


function validate_utf8_string(text_value: string.String, error_message: str) -> Result[string.String, Error]:
    match text.utf8_byte_span_as_str(unsafe: span[ubyte](data = ptr[ubyte]<-text_value.data, len = text_value.len)):
        Option.some:
            return Result[string.String, Error].success(value = text_value)
        Option.none:
            var owned = text_value
            owned.release()
            return Result[string.String, Error].failure(error = Error(
                code = -1,
                message = string.String.from_str(error_message),
            ))


function release_string_values(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value_ptr = values.get(index) else:
            fatal(c"fs.release_string_values missing value")

        unsafe:
            read(value_ptr).release()

        index += 1

    values.release()


function path_kind(path: str) -> int:
    var storage = arena.create(path.len + 1)
    defer: storage.release()
    return c.mt_fs_path_kind(storage.to_cstr(path))


function metadata_kind(raw_kind: int) -> MetadataKind:
    if raw_kind == path_kind_file:
        return MetadataKind.file

    if raw_kind == path_kind_directory:
        return MetadataKind.directory

    if raw_kind == path_kind_other:
        return MetadataKind.other

    return MetadataKind.none


extending Error:
    public editable function release() -> void:
        this.message.release()


extending Entries:
    public function len() -> ptr_uint:
        return this.values.len()

    public function get(index: ptr_uint) -> Option[str]:
        let value_ptr = this.values.get(index) else:
            return Option[str].none

        unsafe:
            return Option[str].some(value = read(value_ptr).as_str())

    public function contains(name: str) -> bool:
        var index: ptr_uint = 0
        while index < this.values.len():
            let value_ptr = this.values.get(index) else:
                fatal(c"fs.Entries.contains missing value")

            unsafe:
                if read(value_ptr).as_str().equal(name):
                    return true

            index += 1

        return false

    public editable function release() -> void:
        release_string_values(ref_of(this.values))


extending Metadata:
    public function is_file() -> bool:
        return this.kind == MetadataKind.file

    public function is_directory() -> bool:
        return this.kind == MetadataKind.directory

    public function is_other() -> bool:
        return this.kind == MetadataKind.other


extending File:
    ## Read up to `buffer.len` bytes at the current offset.  A zero return
    ## means end of file; an empty buffer performs no read.
    public editable function read_into(buffer: span[ubyte]) -> Result[ptr_uint, Error]:
        if not this.is_open:
            return Result[ptr_uint, Error].failure(error = Error(
                code = -1,
                message = string.String.from_str("fs file is closed"),
            ))

        var data: ptr[ubyte]?= null
        if buffer.len != 0:
            data = buffer.data

        var raw_read: ptr_uint = 0
        var raw_error = zero[c.mt_fs_error]
        let status_code = c.mt_fs_file_read(
            this.descriptor,
            data,
            buffer.len,
            raw_read,
            raw_error,
        )
        if status_code != 0:
            return Result[ptr_uint, Error].failure(error = take_error(raw_error, "fs read failed"))

        return Result[ptr_uint, Error].success(value = raw_read)

    public editable function close() -> Result[bool, Error]:
        if not this.is_open:
            return Result[bool, Error].success(value = true)

        this.is_open = false
        var raw_error = zero[c.mt_fs_error]
        let status_code = c.mt_fs_file_close(this.descriptor, raw_error)
        if status_code != 0:
            return Result[bool, Error].failure(error = take_error(raw_error, "fs close failed"))

        return Result[bool, Error].success(value = true)

    public editable function release() -> void:
        match this.close():
            Result.failure as failure:
                var error = failure.error
                error.release()
            Result.success:
                pass


public function exists(path: str) -> bool:
    return path_kind(path) != path_kind_none


public function is_file(path: str) -> bool:
    return path_kind(path) == path_kind_file


public function is_directory(path: str) -> bool:
    return path_kind(path) == path_kind_directory


public function read_text(path: str) -> Result[string.String, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_text = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_read_text(storage.to_cstr(path), raw_text, raw_error)
    if status_code != 0:
        return Result[string.String, Error].failure(error = take_error(raw_error, "fs read failed"))

    return validate_utf8_string(take_owned_string(raw_text.data, raw_text.len), "fs.read_text requires UTF-8 text")


public function read_lines(path: str) -> Result[Entries, Error]:
    match read_text(path):
        Result.failure as payload:
            return Result[Entries, Error].failure(error = payload.error)
        Result.success as payload:
            var content = payload.value
            defer: content.release()

            var values = vec.Vec[string.String].create()
            let content_text = content.as_str()
            var start: ptr_uint = 0
            var index: ptr_uint = 0
            while index < content_text.len:
                if content_text.byte_at(index) == 10:
                    var stop = index
                    if stop > start and content_text.byte_at(stop - 1) == 13:
                        stop -= 1

                    values.push(string.String.from_str(content_text.slice(start, stop - start)))
                    start = index + 1

                index += 1

            if start < content_text.len:
                var stop = content_text.len
                if stop > start and content_text.byte_at(stop - 1) == 13:
                    stop -= 1

                values.push(string.String.from_str(content_text.slice(start, stop - start)))

            return Result[Entries, Error].success(value = Entries(values = values, skipped_non_utf8 = 0))


public function read_bytes(path: str) -> Result[bytes.Bytes, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_bytes = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_read_bytes(storage.to_cstr(path), raw_bytes, raw_error)
    if status_code != 0:
        return Result[bytes.Bytes, Error].failure(error = take_error(raw_error, "fs read bytes failed"))

    return Result[bytes.Bytes, Error].success(value = take_owned_bytes(raw_bytes.data, raw_bytes.len))


public function read_range(path: str, offset: ptr_uint, length: ptr_uint) -> Result[bytes.Bytes, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_bytes = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_read_range(storage.to_cstr(path), offset, length, raw_bytes, raw_error)
    if status_code != 0:
        return Result[bytes.Bytes, Error].failure(error = take_error(raw_error, "fs read range failed"))

    return Result[bytes.Bytes, Error].success(value = take_owned_bytes(raw_bytes.data, raw_bytes.len))


public function read_prefix(path: str, max_bytes: ptr_uint) -> Result[bytes.Bytes, Error]:
    match metadata(path):
        Result.failure as failure:
            return Result[bytes.Bytes, Error].failure(error = failure.error)
        Result.success as payload:
            if payload.value.kind != MetadataKind.file:
                return Result[bytes.Bytes, Error].failure(error = Error(
                    code = -1,
                    message = string.String.from_str("fs.read_prefix requires a regular file"),
                ))

            let length = if payload.value.size < max_bytes: payload.value.size else: max_bytes
            return read_range(path, 0, length)


## Open a regular file for sequential chunked reads.
public function open(path: str) -> Result[File, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var descriptor: int = -1
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_open(storage.to_cstr(path), descriptor, raw_error)
    if status_code != 0:
        return Result[File, Error].failure(error = take_error(raw_error, "fs open failed"))

    return Result[File, Error].success(value = File(is_open = true, descriptor = descriptor))


public function metadata(path: str) -> Result[Metadata, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_metadata = zero[c.mt_fs_metadata]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_get_metadata(storage.to_cstr(path), raw_metadata, raw_error)
    if status_code != 0:
        return Result[Metadata, Error].failure(error = take_error(raw_error, "fs metadata failed"))

    return Result[Metadata, Error].success(value = Metadata(
        kind = metadata_kind(raw_metadata.kind),
        mode = raw_metadata.mode,
        size = raw_metadata.size,
        modified_seconds = raw_metadata.modified_seconds,
        modified_nanoseconds = raw_metadata.modified_nanoseconds,
        link_count = raw_metadata.link_count,
    ))


public function write_text(path: str, content: str) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_write_text(storage.to_cstr(path), content.data, content.len, raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs write failed"))

    return Result[bool, Error].success(value = true)


public function create_text_exclusive(path: str, content: str) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_create_text_exclusive(storage.to_cstr(path), content.data, content.len, raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs exclusive create failed"))

    return Result[bool, Error].success(value = true)


public function write_bytes(path: str, content: const_span[ubyte]) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_write_bytes(storage.to_cstr(path), content.data, content.len, raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs write bytes failed"))

    return Result[bool, Error].success(value = true)


public function append_text(path: str, content: str) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_append_text(storage.to_cstr(path), content.data, content.len, raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs append text failed"))

    return Result[bool, Error].success(value = true)


public function append_bytes(path: str, content: const_span[ubyte]) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_append_bytes(storage.to_cstr(path), content.data, content.len, raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs append bytes failed"))

    return Result[bool, Error].success(value = true)


public function set_permissions(path: str, mode: int) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_set_permissions(storage.to_cstr(path), mode, raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs set permissions failed"))

    return Result[bool, Error].success(value = true)


public function create_directories(path: str) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_create_directories(storage.to_cstr(path), raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs create directories failed"))

    return Result[bool, Error].success(value = true)


public function copy_entry(source_path: str, target_path: str) -> Result[bool, Error]:
    if is_file(source_path):
        match create_directories(path_ops.dirname(target_path)):
            Result.failure as payload:
                return Result[bool, Error].failure(error = payload.error)
            Result.success:
                pass

        match read_bytes(source_path):
            Result.failure as payload:
                return Result[bool, Error].failure(error = payload.error)
            Result.success as payload:
                var data = payload.value
                defer: data.release()
                return write_bytes(target_path, data.as_span())

    if is_directory(source_path):
        match create_directories(target_path):
            Result.failure as payload:
                return Result[bool, Error].failure(error = payload.error)
            Result.success:
                pass

        match list_entries(source_path):
            Result.failure as payload:
                return Result[bool, Error].failure(error = payload.error)
            Result.success as payload:
                var entries = payload.value
                defer: entries.release()

                var index: ptr_uint = 0
                while index < entries.len():
                    match entries.get(index):
                        Option.none:
                            return Result[
                                bool,
                                Error
                            ].failure(error = static_error("fs copy entry missing source entry"))
                        Option.some as entry_payload:
                            var child_source = path_ops.join(source_path, entry_payload.value)
                            var child_target = path_ops.join(target_path, entry_payload.value)
                            match copy_entry(child_source.as_str(), child_target.as_str()):
                                Result.failure as child_payload:
                                    child_source.release()
                                    child_target.release()
                                    return Result[bool, Error].failure(error = child_payload.error)
                                Result.success:
                                    pass
                            child_source.release()
                            child_target.release()
                    index += 1

                return Result[bool, Error].success(value = true)

    if exists(source_path):
        return Result[
            bool,
            Error
        ].failure(error = static_error("fs.copy_entry supports only regular files and directories"))

    return Result[bool, Error].failure(error = static_error("fs.copy_entry source does not exist"))


public function remove(path: str) -> Result[bool, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_remove(storage.to_cstr(path), raw_error)
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs remove failed"))

    return Result[bool, Error].success(value = true)


public function remove_tree(path: str) -> Result[bool, Error]:
    if is_directory(path):
        match list_entries(path):
            Result.failure as payload:
                return Result[bool, Error].failure(error = payload.error)
            Result.success as payload:
                var entries = payload.value
                defer: entries.release()

                var index: ptr_uint = 0
                while index < entries.len():
                    match entries.get(index):
                        Option.none:
                            return Result[bool, Error].failure(error = static_error("fs remove tree missing entry"))
                        Option.some as entry_payload:
                            var child_path = path_ops.join(path, entry_payload.value)
                            match remove_tree(child_path.as_str()):
                                Result.failure as child_payload:
                                    child_path.release()
                                    return Result[bool, Error].failure(error = child_payload.error)
                                Result.success:
                                    pass
                            child_path.release()
                    index += 1

        return remove(path)

    if exists(path):
        return remove(path)

    return Result[bool, Error].success(value = true)


public function rename(source_path: str, target_path: str) -> Result[bool, Error]:
    var source_storage = arena.create(source_path.len + 1)
    defer: source_storage.release()
    var target_storage = arena.create(target_path.len + 1)
    defer: target_storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_rename(
        source_storage.to_cstr(source_path),
        target_storage.to_cstr(target_path),
        raw_error,
    )
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs rename failed"))

    return Result[bool, Error].success(value = true)


## Create `target_path` as a hard link to `source_path`.  Fails when the two
## paths are on different filesystems or the target exists; callers fall back
## to a copy.
public function hardlink(source_path: str, target_path: str) -> Result[bool, Error]:
    var source_storage = arena.create(source_path.len + 1)
    defer: source_storage.release()
    var target_storage = arena.create(target_path.len + 1)
    defer: target_storage.release()

    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_hardlink(
        source_storage.to_cstr(source_path),
        target_storage.to_cstr(target_path),
        raw_error,
    )
    if status_code != 0:
        return Result[bool, Error].failure(error = take_error(raw_error, "fs hardlink failed"))

    return Result[bool, Error].success(value = true)


public function current_directory() -> Result[string.String, Error]:
    var raw_text = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_current_directory(raw_text, raw_error)
    if status_code != 0:
        return Result[string.String, Error].failure(error = take_error(raw_error, "fs current directory failed"))

    return validate_utf8_string(
        take_owned_string(raw_text.data, raw_text.len),
        "fs.current_directory requires UTF-8 text",
    )


public function find_ancestor_containing(path: str, entry_name: str) -> Option[string.String]:
    var current = path_ops.normalize_separators(path_ops.dirname(path))
    if is_directory(path):
        current.release()
        current = path_ops.normalize_separators(path)

    while true:
        var candidate = path_ops.join(current.as_str(), entry_name)
        let found = exists(candidate.as_str())
        candidate.release()
        if found:
            return Option[string.String].some(value = current)

        let parent_text = path_ops.dirname(current.as_str())
        if parent_text == current.as_str():
            current.release()
            return Option[string.String].none

        let parent = string.String.from_str(parent_text)
        current.release()
        current = parent


function static_error(message: str) -> Error:
    return Error(code = -1, message = string.String.from_str(message))


public function temporary_directory() -> string.String:
    var raw_text = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_temporary_directory(raw_text, raw_error)
    if status_code == 0:
        match validate_utf8_string(
            take_owned_string(raw_text.data, raw_text.len),
            "fs.temporary_directory requires UTF-8 text",
        ):
            Result.success as payload:
                return payload.value
            Result.failure as payload:
                payload.error.release()

    if raw_error.message_data != null or raw_error.message_len != 0:
        var ignored_error = take_error(raw_error, "fs temporary directory failed")
        ignored_error.release()

    let configured_tmpdir = libc.get_environment_variable("TMPDIR")
    if configured_tmpdir != null:
        let configured_path = text.cstr_as_str(configured_tmpdir)
        if configured_path.len != 0:
            return string.String.from_str(configured_path)

    let configured_temp = libc.get_environment_variable("TEMP")
    if configured_temp != null:
        let configured_path = text.cstr_as_str(configured_temp)
        if configured_path.len != 0:
            return string.String.from_str(configured_path)

    let configured_tmp = libc.get_environment_variable("TMP")
    if configured_tmp != null:
        let configured_path = text.cstr_as_str(configured_tmp)
        if configured_path.len != 0:
            return string.String.from_str(configured_path)

    let configured_local_app_data = libc.get_environment_variable("LOCALAPPDATA")
    if configured_local_app_data != null:
        let configured_path = text.cstr_as_str(configured_local_app_data)
        if configured_path.len != 0:
            return string.String.from_str(configured_path)

    return string.String.from_str(text.cstr_as_str(c.mt_fs_default_temporary_directory()))


public function canonicalize(path: str) -> Result[string.String, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_text = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_canonicalize(storage.to_cstr(path), raw_text, raw_error)
    if status_code != 0:
        return Result[string.String, Error].failure(error = take_error(raw_error, "fs canonicalize failed"))

    return validate_utf8_string(take_owned_string(raw_text.data, raw_text.len), "fs.canonicalize requires UTF-8 text")


public function create_temporary_directory(parent_dir: str, prefix: str) -> Result[string.String, Error]:
    if prefix.len == 0:
        return Result[
            string.String,
            Error
        ].failure(error = static_error("fs.create_temporary_directory requires a non-empty prefix"))

    var storage = arena.create(parent_dir.len + prefix.len + 2)
    defer: storage.release()

    var raw_text = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_create_temporary_directory(
        storage.to_cstr(parent_dir),
        storage.to_cstr(prefix),
        raw_text,
        raw_error,
    )
    if status_code != 0:
        return Result[string.String, Error].failure(error = take_error(
            raw_error,
            "fs create temporary directory failed",
        ))

    return validate_utf8_string(
        take_owned_string(raw_text.data, raw_text.len),
        "fs.create_temporary_directory requires UTF-8 text",
    )


public function create_temporary_directory_in_system_temp(prefix: str) -> Result[string.String, Error]:
    var root = temporary_directory()
    defer: root.release()
    return create_temporary_directory(root.as_str(), prefix)


public function create_temporary_file(parent_dir: str, prefix: str, suffix: str) -> Result[string.String, Error]:
    if prefix.len == 0:
        return Result[
            string.String,
            Error
        ].failure(error = static_error("fs.create_temporary_file requires a non-empty prefix"))

    var storage = arena.create(parent_dir.len + prefix.len + suffix.len + 3)
    defer: storage.release()

    var raw_text = zero[c.mt_fs_string]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_create_temporary_file(
        storage.to_cstr(parent_dir),
        storage.to_cstr(prefix),
        storage.to_cstr(suffix),
        raw_text,
        raw_error,
    )
    if status_code != 0:
        return Result[string.String, Error].failure(error = take_error(raw_error, "fs create temporary file failed"))

    return validate_utf8_string(
        take_owned_string(raw_text.data, raw_text.len),
        "fs.create_temporary_file requires UTF-8 text",
    )


public function create_temporary_file_in_system_temp(prefix: str, suffix: str) -> Result[string.String, Error]:
    var root = temporary_directory()
    defer: root.release()
    return create_temporary_file(root.as_str(), prefix, suffix)


## List a directory's entry names.  A name that is not valid UTF-8 fails the
## whole listing; use `list_entries_lossy` when the caller can continue without
## the invalid names.
public function list_entries(path: str) -> Result[Entries, Error]:
    return list_entries_impl(path, false)


## Like `list_entries`, but names that are not valid UTF-8 are skipped and
## counted in `Entries.skipped_non_utf8` instead of failing the directory.
public function list_entries_lossy(path: str) -> Result[Entries, Error]:
    return list_entries_impl(path, true)


function list_entries_impl(path: str, lossy: bool) -> Result[Entries, Error]:
    var storage = arena.create(path.len + 1)
    defer: storage.release()

    var raw_entries = zero[c.mt_fs_entries]
    var raw_error = zero[c.mt_fs_error]
    let status_code = c.mt_fs_list_entries(storage.to_cstr(path), raw_entries, raw_error)
    if status_code != 0:
        return Result[Entries, Error].failure(error = take_error(raw_error, "fs list entries failed"))

    var values = vec.Vec[string.String].with_capacity(raw_entries.count)
    var skipped: ptr_uint = 0
    var index: ptr_uint = 0
    if raw_entries.count != 0 and (raw_entries.data == null or raw_entries.lengths == null):
        fatal(c"fs.list_entries missing storage")

    unsafe:
        let data_ptr = ptr[ptr[char]]<-raw_entries.data
        let length_ptr = ptr[ptr_uint]<-raw_entries.lengths
        while index < raw_entries.count:
            let owned = take_owned_string(read(data_ptr + index), read(length_ptr + index))
            match validate_utf8_string(owned, "fs.list_entries requires UTF-8 entry names"):
                Result.failure as payload:
                    if lossy:
                        var invalid_error = payload.error
                        invalid_error.release()
                        skipped += 1
                    else:
                        var remaining = index + 1
                        while remaining < raw_entries.count:
                            heap.release(read(data_ptr + remaining))
                            remaining += 1
                        heap.release(raw_entries.data)
                        heap.release(raw_entries.lengths)
                        release_string_values(ref_of(values))
                        return Result[Entries, Error].failure(error = payload.error)
                Result.success as validated_payload:
                    values.push(validated_payload.value)

            index += 1

    heap.release(raw_entries.data)
    heap.release(raw_entries.lengths)
    return Result[Entries, Error].success(value = Entries(
        values = values,
        skipped_non_utf8 = skipped,
    ))


public function list_files_recursive(path: str) -> Result[Entries, Error]:
    if is_file(path):
        var values = vec.Vec[string.String].create()
        values.push(string.String.from_str(path))
        return Result[Entries, Error].success(value = Entries(values = values, skipped_non_utf8 = 0))

    if not is_directory(path):
        if exists(path):
            return Result[
                Entries,
                Error
            ].failure(error = static_error("fs.list_files_recursive supports only regular files and directories"))

        return Result[Entries, Error].failure(error = static_error("fs.list_files_recursive path does not exist"))

    var values = vec.Vec[string.String].create()
    match collect_files_recursive(path, ref_of(values)):
        Result.failure as payload:
            release_string_values(ref_of(values))
            return Result[Entries, Error].failure(error = payload.error)
        Result.success:
            return Result[Entries, Error].success(value = Entries(values = values, skipped_non_utf8 = 0))


function collect_files_recursive(path: str, output: ref[vec.Vec[string.String]]) -> Result[bool, Error]:
    if is_file(path):
        insert_sorted_string(output, string.String.from_str(path))
        return Result[bool, Error].success(value = true)

    if not is_directory(path):
        return Result[bool, Error].success(value = true)

    match list_entries(path):
        Result.failure as payload:
            return Result[bool, Error].failure(error = payload.error)
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()

            var index: ptr_uint = 0
            while index < entries.len():
                match entries.get(index):
                    Option.none:
                        return Result[
                            bool, Error
                        ].failure(error = static_error("fs.list_files_recursive missing entry"))
                    Option.some as entry_payload:
                        var child_path = path_ops.join(path, entry_payload.value)
                        match collect_files_recursive(child_path.as_str(), output):
                            Result.failure as child_payload:
                                child_path.release()
                                return Result[bool, Error].failure(error = child_payload.error)
                            Result.success:
                                pass
                        child_path.release()
                index += 1

            return Result[bool, Error].success(value = true)


function insert_sorted_string(values: ref[vec.Vec[string.String]], value: string.String) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let existing_ptr = values.get(index) else:
            fatal(c"fs.insert_sorted_string missing value")

        unsafe:
            if string_less(value.as_str(), read(existing_ptr).as_str()):
                break

        index += 1

    if not values.insert(index, value):
        fatal(c"fs.insert_sorted_string insert failed")


function string_less(left: str, right: str) -> bool:
    var index: ptr_uint = 0
    let shared_len = if left.len < right.len: left.len else: right.len
    while index < shared_len:
        let left_value = left.byte_at(index)
        let right_value = right.byte_at(index)
        if left_value < right_value:
            return true
        if left_value > right_value:
            return false
        index += 1

    return left.len < right.len
