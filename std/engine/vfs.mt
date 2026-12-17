## Virtual filesystem mount table for OS directories, MTAP archives, and
## owned memory blobs, with normalized `assets://`-style virtual paths.

import std.asset_pack as asset_pack
import std.bytes as bytes
import std.engine.handle as handle_mod
import std.fs as fs
import std.path as path_ops
import std.str as text_ops
import std.string as string

public const MOUNT_TAG: ubyte = 6ub
public const MAX_PATH_SEGMENTS: ptr_uint = 64

public enum MountKind: ubyte
    directory = 0
    memory = 1
    archive = 2

public enum EntryKind: ubyte
    file = 0
    directory = 1

public enum Error: int
    not_found = 1
    invalid_path = 2
    invalid_mount = 3
    already_mounted = 4
    is_directory = 5
    not_directory = 6
    invalid_utf8 = 7
    invalid_archive = 8
    read_failed = 9

public struct EntryInfo:
    kind: EntryKind
    size: ptr_uint
    modified_seconds: ptr_int
    modified_nanoseconds: ptr_int

public struct Mount:
    point: string.String
    kind: MountKind
    source: string.String
    blob: bytes.Bytes
    archive: asset_pack.Reader

public struct Vfs:
    mounts: handle_mod.SlotMap[Mount]


struct PathSegment:
    start: ptr_uint
    len: ptr_uint


function is_scheme_char(value: ubyte) -> bool:
    if value >= 65ub and value <= 90ub:
        return true
    if value >= 97ub and value <= 122ub:
        return true
    if value >= 48ub and value <= 57ub:
        return true
    return value == 43ub or value == 45ub or value == 46ub


function is_path_separator(value: ubyte) -> bool:
    return value == 47ub or value == 92ub


function mount_prefix_matches(path: str, point: str) -> bool:
    if path.len < point.len:
        return false
    var index: ptr_uint = 0
    while index < point.len:
        if path.byte_at(index) != point.byte_at(index):
            return false
        index += 1
    if path.len == point.len:
        return true
    if point.byte_at(point.len - 1) == 47ub:
        return true
    return path.byte_at(point.len) == 47ub


function relative_under_mount(path: str, point: str) -> str:
    var start = point.len
    if start < path.len and path.byte_at(start) == 47ub:
        start += 1
    return path.slice(start, path.len - start)


function release_mount(mount: ref[Mount]) -> void:
    mount.point.release()
    mount.source.release()
    mount.blob.release()
    if mount.kind == MountKind.archive:
        var archive = mount.archive
        archive.close()
        mount.archive = zero[asset_pack.Reader]


function map_archive_read_error(error: asset_pack.Error) -> Error:
    if error == asset_pack.Error.entry_not_found:
        return Error.not_found
    return Error.read_failed


public function normalize_virtual_path(path: str) -> Result[string.String, Error]:
    if path.len == 0:
        return Result[string.String, Error].failure(error = Error.invalid_path)

    var has_scheme = false
    var scheme_len: ptr_uint = 0
    var cursor: ptr_uint = 0
    while cursor < path.len:
        if (
            cursor + 2 < path.len
            and path.byte_at(cursor) == 58ub
            and is_path_separator(path.byte_at(cursor + 1))
            and is_path_separator(path.byte_at(cursor + 2))
        ):
            if cursor == 0:
                return Result[string.String, Error].failure(error = Error.invalid_path)
            has_scheme = true
            scheme_len = cursor
            break
        if not is_scheme_char(path.byte_at(cursor)):
            break
        cursor += 1

    var scheme: str = ""
    var remainder: str
    if has_scheme:
        scheme = path.slice(0, scheme_len)
        remainder = path.slice(scheme_len + 3, path.len - scheme_len - 3)
    else:
        remainder = path

    var segments: array[PathSegment, 64]
    var segment_count: ptr_uint = 0
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= remainder.len:
        if index == remainder.len or is_path_separator(remainder.byte_at(index)):
            let segment_len = index - start
            if segment_len > 0:
                let segment_text = remainder.slice(start, segment_len)
                if segment_text.equal("."):
                    pass
                else if segment_text.equal(".."):
                    if segment_count == 0:
                        return Result[string.String, Error].failure(error = Error.invalid_path)
                    segment_count -= 1
                else:
                    if segment_count >= MAX_PATH_SEGMENTS:
                        return Result[string.String, Error].failure(error = Error.invalid_path)
                    segments[segment_count] = PathSegment(start = start, len = segment_len)
                    segment_count += 1
            start = index + 1
        index += 1

    var result = string.String.with_capacity(path.len + 2)
    if has_scheme:
        result.append(scheme)
        result.append("://")
    else:
        result.push_byte(47ub)
    var segment_index: ptr_uint = 0
    while segment_index < segment_count:
        if segment_index > 0:
            result.push_byte(47ub)
        let segment = segments[segment_index]
        result.append(remainder.slice(segment.start, segment.len))
        segment_index += 1
    return Result[string.String, Error].success(value = result)


extending Vfs:
    public static function create() -> Vfs:
        return Vfs(mounts = handle_mod.SlotMap[Mount].create(MOUNT_TAG))

    public function mount_count() -> ptr_uint:
        return this.mounts.len()

    function has_mount_point(point: str) -> bool:
        var slot: ptr_uint = 0
        let slots = this.mounts.slot_count()
        while slot < slots:
            let occupied = this.mounts.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let item = this.mounts.items.get(slot) else:
                    break
                if unsafe: read(item).point.as_str().equal(point):
                    return true
            slot += 1
        return false

    function find_mount_slot(path: str) -> Option[ptr_uint]:
        var found = false
        var best_slot: ptr_uint = 0
        var best_length: ptr_uint = 0
        var slot: ptr_uint = 0
        let slots = this.mounts.slot_count()
        while slot < slots:
            let occupied = this.mounts.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let item = this.mounts.items.get(slot) else:
                    break
                let point = unsafe: read(item).point.as_str()
                if mount_prefix_matches(path, point):
                    if not found or point.len > best_length:
                        found = true
                        best_slot = slot
                        best_length = point.len
            slot += 1
        if found:
            return Option[ptr_uint].some(value = best_slot)
        return Option[ptr_uint].none

    function mount_at(slot: ptr_uint) -> Option[Mount]:
        let item = this.mounts.items.get(slot) else:
            return Option[Mount].none
        return Option[Mount].some(value = unsafe: read(item))

    public editable function mount_directory(
        mount_point: str,
        root_path: str,
    ) -> Result[handle_mod.Handle[Mount], Error]:
        match normalize_virtual_path(mount_point):
            Result.failure as failure:
                return Result[handle_mod.Handle[Mount], Error].failure(error = failure.error)
            Result.success as payload:
                var point = payload.value
                if this.has_mount_point(point.as_str()):
                    point.release()
                    return Result[handle_mod.Handle[Mount], Error].failure(error = Error.already_mounted)
                match fs.metadata(root_path):
                    Result.failure as metadata_failure:
                        var fs_error = metadata_failure.error
                        fs_error.release()
                        point.release()
                        return Result[handle_mod.Handle[Mount], Error].failure(error = Error.invalid_mount)
                    Result.success as metadata_payload:
                        if not metadata_payload.value.is_directory():
                            point.release()
                            return Result[handle_mod.Handle[Mount], Error].failure(error = Error.not_directory)
                let source = path_ops.normalize_separators(root_path)
                let mount = Mount(
                    point = point,
                    kind = MountKind.directory,
                    source = source,
                    blob = bytes.Bytes.empty(),
                    archive = zero[asset_pack.Reader],
                )
                return Result[handle_mod.Handle[Mount], Error].success(value = this.mounts.insert(mount))

    public editable function mount_memory(
        mount_point: str,
        data: const_span[ubyte],
    ) -> Result[handle_mod.Handle[Mount], Error]:
        match normalize_virtual_path(mount_point):
            Result.failure as failure:
                return Result[handle_mod.Handle[Mount], Error].failure(error = failure.error)
            Result.success as payload:
                var point = payload.value
                if this.has_mount_point(point.as_str()):
                    point.release()
                    return Result[handle_mod.Handle[Mount], Error].failure(error = Error.already_mounted)
                let mount = Mount(
                    point = point,
                    kind = MountKind.memory,
                    source = string.String.create(),
                    blob = bytes.Bytes.copy(data),
                    archive = zero[asset_pack.Reader],
                )
                return Result[handle_mod.Handle[Mount], Error].success(value = this.mounts.insert(mount))

    public editable function mount_archive(
        mount_point: str,
        archive_path: str,
    ) -> Result[handle_mod.Handle[Mount], Error]:
        match normalize_virtual_path(mount_point):
            Result.failure as failure:
                return Result[handle_mod.Handle[Mount], Error].failure(error = failure.error)
            Result.success as payload:
                var point = payload.value
                if this.has_mount_point(point.as_str()):
                    point.release()
                    return Result[handle_mod.Handle[Mount], Error].failure(error = Error.already_mounted)
                match asset_pack.open(archive_path):
                    Result.failure:
                        point.release()
                        return Result[handle_mod.Handle[Mount], Error].failure(error = Error.invalid_archive)
                    Result.success as archive_payload:
                        let mount = Mount(
                            point = point,
                            kind = MountKind.archive,
                            source = string.String.from_str(archive_path),
                            blob = bytes.Bytes.empty(),
                            archive = archive_payload.value,
                        )
                        return Result[handle_mod.Handle[Mount], Error].success(value = this.mounts.insert(mount))

    public editable function unmount(mount_handle: handle_mod.Handle[Mount]) -> bool:
        let removed = this.mounts.remove(mount_handle)
        match removed:
            Option.some as payload:
                var mount = payload.value
                release_mount(ref_of(mount))
                return true
            Option.none:
                return false

    public editable function release() -> void:
        var slot: ptr_uint = 0
        let slots = this.mounts.slot_count()
        while slot < slots:
            let occupied = this.mounts.occupied.get(slot) else:
                break
            if unsafe: read(occupied):
                let item = this.mounts.items.get(slot) else:
                    break
                var mount = unsafe: read(item)
                release_mount(ref_of(mount))
                unsafe: read(item) = zero[Mount]
            slot += 1
        this.mounts.release()

    function read_mounted_bytes(mount: Mount, relative_path: str) -> Result[bytes.Bytes, Error]:
        if mount.kind == MountKind.directory:
            var actual = path_ops.join(mount.source.as_str(), relative_path)
            defer: actual.release()
            match fs.metadata(actual.as_str()):
                Result.failure as metadata_failure:
                    var fs_error = metadata_failure.error
                    fs_error.release()
                    return Result[bytes.Bytes, Error].failure(error = Error.not_found)
                Result.success as metadata_payload:
                    if metadata_payload.value.is_directory():
                        return Result[bytes.Bytes, Error].failure(error = Error.is_directory)
                    if not metadata_payload.value.is_file():
                        return Result[bytes.Bytes, Error].failure(error = Error.not_found)
            match fs.read_bytes(actual.as_str()):
                Result.failure as read_failure:
                    var fs_error = read_failure.error
                    fs_error.release()
                    return Result[bytes.Bytes, Error].failure(error = Error.read_failed)
                Result.success as read_payload:
                    return Result[bytes.Bytes, Error].success(value = read_payload.value)

        if mount.kind == MountKind.memory:
            if relative_path.len != 0:
                return Result[bytes.Bytes, Error].failure(error = Error.not_found)
            return Result[bytes.Bytes, Error].success(value = bytes.Bytes.copy(mount.blob.as_span()))

        if mount.kind == MountKind.archive:
            match mount.archive.read_bytes(relative_path):
                Result.failure as archive_failure:
                    return Result[bytes.Bytes, Error].failure(error = map_archive_read_error(archive_failure.error))
                Result.success as archive_payload:
                    return Result[bytes.Bytes, Error].success(value = archive_payload.value)

        return Result[bytes.Bytes, Error].failure(error = Error.not_found)

    public function read_bytes(path: str) -> Result[bytes.Bytes, Error]:
        match normalize_virtual_path(path):
            Result.failure as failure:
                return Result[bytes.Bytes, Error].failure(error = failure.error)
            Result.success as normalized_payload:
                var normalized = normalized_payload.value
                defer: normalized.release()
                let path_text = normalized.as_str()
                let slot_opt = this.find_mount_slot(path_text)
                match slot_opt:
                    Option.none:
                        return Result[bytes.Bytes, Error].failure(error = Error.not_found)
                    Option.some as slot_payload:
                        let mount_opt = this.mount_at(slot_payload.value)
                        match mount_opt:
                            Option.none:
                                return Result[bytes.Bytes, Error].failure(error = Error.not_found)
                            Option.some as mount_payload:
                                let mount = mount_payload.value
                                let relative_path = relative_under_mount(
                                    path_text,
                                    mount.point.as_str(),
                                )
                                return this.read_mounted_bytes(mount, relative_path)

    public function read_text(path: str) -> Result[string.String, Error]:
        match this.read_bytes(path):
            Result.failure as failure:
                return Result[string.String, Error].failure(error = failure.error)
            Result.success as payload:
                var data = payload.value
                let maybe_text = data.as_str()
                match maybe_text:
                    Option.some as text_payload:
                        let owned = string.String.from_str(text_payload.value)
                        data.release()
                        return Result[string.String, Error].success(value = owned)
                    Option.none:
                        data.release()
                        return Result[string.String, Error].failure(error = Error.invalid_utf8)

    public function stat(path: str) -> Result[EntryInfo, Error]:
        match normalize_virtual_path(path):
            Result.failure as failure:
                return Result[EntryInfo, Error].failure(error = failure.error)
            Result.success as normalized_payload:
                var normalized = normalized_payload.value
                defer: normalized.release()
                let path_text = normalized.as_str()
                let slot_opt = this.find_mount_slot(path_text)
                match slot_opt:
                    Option.none:
                        return Result[EntryInfo, Error].failure(error = Error.not_found)
                    Option.some as slot_payload:
                        let mount_opt = this.mount_at(slot_payload.value)
                        match mount_opt:
                            Option.none:
                                return Result[EntryInfo, Error].failure(error = Error.not_found)
                            Option.some as mount_payload:
                                let mount = mount_payload.value
                                let relative_path = relative_under_mount(
                                    path_text,
                                    mount.point.as_str(),
                                )
                                return this.stat_mounted(mount, relative_path)

    function stat_mounted(mount: Mount, relative_path: str) -> Result[EntryInfo, Error]:
        if mount.kind == MountKind.directory:
            var actual = path_ops.join(mount.source.as_str(), relative_path)
            defer: actual.release()
            match fs.metadata(actual.as_str()):
                Result.failure as metadata_failure:
                    var fs_error = metadata_failure.error
                    fs_error.release()
                    return Result[EntryInfo, Error].failure(error = Error.not_found)
                Result.success as metadata_payload:
                    let metadata = metadata_payload.value
                    if metadata.is_file():
                        return Result[EntryInfo, Error].success(value = EntryInfo(
                            kind = EntryKind.file,
                            size = metadata.size,
                            modified_seconds = metadata.modified_seconds,
                            modified_nanoseconds = metadata.modified_nanoseconds,
                        ))
                    if metadata.is_directory():
                        return Result[EntryInfo, Error].success(value = EntryInfo(
                            kind = EntryKind.directory,
                            size = 0,
                            modified_seconds = metadata.modified_seconds,
                            modified_nanoseconds = metadata.modified_nanoseconds,
                        ))
                    return Result[EntryInfo, Error].failure(error = Error.not_found)

        if mount.kind == MountKind.memory:
            if relative_path.len != 0:
                return Result[EntryInfo, Error].failure(error = Error.not_found)
            return Result[EntryInfo, Error].success(value = EntryInfo(
                kind = EntryKind.file,
                size = mount.blob.len,
                modified_seconds = 0,
                modified_nanoseconds = 0,
            ))

        if mount.kind == MountKind.archive:
            match mount.archive.entry_size(relative_path):
                Option.some as size_payload:
                    return Result[EntryInfo, Error].success(value = EntryInfo(
                        kind = EntryKind.file,
                        size = size_payload.value,
                        modified_seconds = 0,
                        modified_nanoseconds = 0,
                    ))
                Option.none:
                    return Result[EntryInfo, Error].failure(error = Error.not_found)

        return Result[EntryInfo, Error].failure(error = Error.not_found)

    public function exists(path: str) -> bool:
        match this.stat(path):
            Result.success:
                return true
            Result.failure:
                return false
