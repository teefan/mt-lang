## Virtual filesystem mount table for OS directories, archives, and owned
## memory blobs, with normalized `assets://`-style virtual paths.

import std.asset_pack as asset_pack
import std.bytes as bytes
import std.engine.handle as handle_mod
import std.fs as fs
import std.gzip as gzip
import std.path as path_ops
import std.str as text_ops
import std.string as string
import std.vec as vec

public const MOUNT_TAG: ubyte = 6ub
public const MAX_PATH_SEGMENTS: ptr_uint = 64

public enum MountKind: ubyte
    directory = 0
    memory = 1
    archive = 2
    zip = 3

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

public struct DirectoryListing:
    names: vec.Vec[string.String]


extending DirectoryListing:
    public function len() -> ptr_uint:
        return this.names.len()

    public function get(index: ptr_uint) -> Option[str]:
        let entry = this.names.get(index) else:
            return Option[str].none
        return Option[str].some(value = unsafe: read(entry).as_str())

    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.names.len():
            let entry = this.names.get(index) else:
                break
            unsafe: read(entry).release()
            index += 1
        this.names.release()

public struct ZipEntry:
    path: string.String
    method: uint
    compressed_size: ptr_uint
    uncompressed_size: ptr_uint
    data_offset: ptr_uint

public struct Mount:
    point: string.String
    kind: MountKind
    source: string.String
    blob: bytes.Bytes
    archive: asset_pack.Reader
    zip_entries: vec.Vec[ZipEntry]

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
    var entry_index: ptr_uint = 0
    while entry_index < mount.zip_entries.len():
        let entry = mount.zip_entries.get(entry_index) else:
            break
        unsafe: read(entry).path.release()
        entry_index += 1
    mount.zip_entries.release()
    if mount.kind == MountKind.archive:
        var archive = mount.archive
        archive.close()
        mount.archive = zero[asset_pack.Reader]


function map_archive_read_error(error: asset_pack.Error) -> Error:
    if error == asset_pack.Error.entry_not_found:
        return Error.not_found
    return Error.read_failed


function release_zip_entries(entries: ref[vec.Vec[ZipEntry]]) -> void:
    var index: ptr_uint = 0
    while index < entries.len():
        let entry = entries.get(index) else:
            break
        unsafe: read(entry).path.release()
        index += 1
    entries.release()


function read_zip_u16(data: span[ubyte], offset: ptr_uint) -> uint:
    let low = uint<-data[offset]
    let high = uint<-data[offset + 1]
    return low | (high << 8)


function read_zip_u32(data: span[ubyte], offset: ptr_uint) -> uint:
    let b0 = uint<-data[offset]
    let b1 = uint<-data[offset + 1]
    let b2 = uint<-data[offset + 2]
    let b3 = uint<-data[offset + 3]
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)


function zip_byte_slice(data: span[ubyte], offset: ptr_uint, length: ptr_uint) -> const_span[ubyte]:
    unsafe:
        let base = data.data + offset
        return const_span[ubyte](data = const_ptr[ubyte]<-base, len = length)


function find_zip_eocd(data: span[ubyte]) -> Option[ptr_uint]:
    if data.len < 22:
        return Option[ptr_uint].none
    var minimum: ptr_uint = 0
    if data.len > 65557:
        minimum = data.len - 65557
    var cursor = data.len - 22
    while cursor >= minimum:
        if read_zip_u32(data, cursor) == 0x06054b50u:
            return Option[ptr_uint].some(value = cursor)
        if cursor == minimum:
            break
        cursor -= 1
    return Option[ptr_uint].none


function parse_zip_entries(data: span[ubyte]) -> Result[vec.Vec[ZipEntry], Error]:
    let eocd_opt = find_zip_eocd(data)
    let eocd = eocd_opt else:
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
    let disk_number = read_zip_u16(data, eocd + 4)
    let central_disk = read_zip_u16(data, eocd + 6)
    let entries_on_disk = read_zip_u16(data, eocd + 8)
    let total_entries = read_zip_u16(data, eocd + 10)
    let central_size = read_zip_u32(data, eocd + 12)
    let central_offset = read_zip_u32(data, eocd + 16)
    let comment_len = read_zip_u16(data, eocd + 20)
    if disk_number != 0u or central_disk != 0u or entries_on_disk != total_entries:
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
    if eocd + 22u + ptr_uint<-comment_len > data.len:
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
    if total_entries == 0xFFFFu or central_size == 0xFFFFFFFFu or central_offset == 0xFFFFFFFFu:
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
    let directory_start = ptr_uint<-central_offset
    let directory_size = ptr_uint<-central_size
    if directory_start > data.len or directory_size > data.len - directory_start:
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
    let directory_end = directory_start + directory_size
    if directory_end > eocd:
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)

    var entries = vec.Vec[ZipEntry].create()
    var cursor = directory_start
    var index: ptr_uint = 0
    while index < ptr_uint<-total_entries:
        if cursor > directory_end or directory_end - cursor < 46u:
            release_zip_entries(ref_of(entries))
            return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
        if read_zip_u32(data, cursor) != 0x02014b50u:
            release_zip_entries(ref_of(entries))
            return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
        let bit_flags = read_zip_u16(data, cursor + 8)
        let method = read_zip_u16(data, cursor + 10)
        let compressed_size = read_zip_u32(data, cursor + 20)
        let uncompressed_size = read_zip_u32(data, cursor + 24)
        let name_len = read_zip_u16(data, cursor + 28)
        let extra_len = read_zip_u16(data, cursor + 30)
        let entry_comment_len = read_zip_u16(data, cursor + 32)
        let local_offset = read_zip_u32(data, cursor + 42)
        if (bit_flags & 1u) != 0u or (method != 0u and method != 8u):
            release_zip_entries(ref_of(entries))
            return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
        let record_bytes = 46u + ptr_uint<-name_len + ptr_uint<-extra_len + ptr_uint<-entry_comment_len
        if record_bytes > directory_end - cursor:
            release_zip_entries(ref_of(entries))
            return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
        let name_offset = cursor + 46u
        let name_bytes = zip_byte_slice(data, name_offset, ptr_uint<-name_len)
        let name_opt = text_ops.utf8_byte_span_as_str(name_bytes)
        let name = name_opt else:
            release_zip_entries(ref_of(entries))
            return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
        if not name.ends_with("/"):
            let local = ptr_uint<-local_offset
            if local > data.len or data.len - local < 30u:
                release_zip_entries(ref_of(entries))
                return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
            if read_zip_u32(data, local) != 0x04034b50u:
                release_zip_entries(ref_of(entries))
                return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
            let local_name_len = read_zip_u16(data, local + 26)
            let local_extra_len = read_zip_u16(data, local + 28)
            let data_offset = local + 30u + ptr_uint<-local_name_len + ptr_uint<-local_extra_len
            let compressed = ptr_uint<-compressed_size
            if data_offset > data.len or compressed > data.len - data_offset:
                release_zip_entries(ref_of(entries))
                return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
            entries.push(ZipEntry(
                path = string.String.from_str(name),
                method = method,
                compressed_size = compressed,
                uncompressed_size = ptr_uint<-uncompressed_size,
                data_offset = data_offset,
            ))
        cursor += record_bytes
        index += 1
    if cursor != directory_end:
        release_zip_entries(ref_of(entries))
        return Result[vec.Vec[ZipEntry], Error].failure(error = Error.invalid_archive)
    return Result[vec.Vec[ZipEntry], Error].success(value = entries)


function find_zip_entry(entries: vec.Vec[ZipEntry], relative_path: str) -> Option[ZipEntry]:
    var index: ptr_uint = 0
    while index < entries.len():
        let entry = entries.get(index) else:
            break
        let candidate = unsafe: read(entry)
        if candidate.path.as_str().equal(relative_path):
            return Option[ZipEntry].some(value = candidate)
        index += 1
    return Option[ZipEntry].none


function zip_has_directory_prefix(entries: vec.Vec[ZipEntry], relative_path: str) -> bool:
    if relative_path.len == 0:
        return entries.len() > 0
    var index: ptr_uint = 0
    while index < entries.len():
        let entry = entries.get(index) else:
            break
        let path_value = unsafe: read(entry).path.as_str()
        if path_value.len > relative_path.len and path_value.starts_with(relative_path):
            if path_value.byte_at(relative_path.len) == 47ub:
                return true
        index += 1
    return false


function read_zip_mounted_bytes(mount: Mount, relative_path: str) -> Result[bytes.Bytes, Error]:
    let entry_opt = find_zip_entry(mount.zip_entries, relative_path)
    let entry = entry_opt else:
        if zip_has_directory_prefix(mount.zip_entries, relative_path):
            return Result[bytes.Bytes, Error].failure(error = Error.is_directory)
        return Result[bytes.Bytes, Error].failure(error = Error.not_found)
    let data = mount.blob.as_span()
    if entry.data_offset > data.len or entry.compressed_size > data.len - entry.data_offset:
        return Result[bytes.Bytes, Error].failure(error = Error.invalid_archive)
    let compressed = zip_byte_slice(data, entry.data_offset, entry.compressed_size)
    if entry.method == 0u:
        return Result[bytes.Bytes, Error].success(value = bytes.Bytes.copy(compressed))
    if entry.method == 8u:
        match gzip.decompress_raw_bytes(unsafe: span[ubyte](data = ptr[ubyte]<-compressed.data, len = compressed.len)):
            Result.failure as failure:
                var error = failure.error
                error.release()
                return Result[bytes.Bytes, Error].failure(error = Error.invalid_archive)
            Result.success as payload:
                if payload.value.len != entry.uncompressed_size:
                    payload.value.release()
                    return Result[bytes.Bytes, Error].failure(error = Error.invalid_archive)
                return Result[bytes.Bytes, Error].success(value = payload.value)
    return Result[bytes.Bytes, Error].failure(error = Error.invalid_archive)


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
                    zip_entries = vec.Vec[ZipEntry].create(),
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
                    zip_entries = vec.Vec[ZipEntry].create(),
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
                            zip_entries = vec.Vec[ZipEntry].create(),
                        )
                        return Result[handle_mod.Handle[Mount], Error].success(value = this.mounts.insert(mount))

    public editable function mount_zip(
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
                match fs.read_bytes(archive_path):
                    Result.failure as read_failure:
                        var fs_error = read_failure.error
                        fs_error.release()
                        point.release()
                        return Result[handle_mod.Handle[Mount], Error].failure(error = Error.invalid_archive)
                    Result.success as archive_payload:
                        var archive_bytes = archive_payload.value
                        match parse_zip_entries(archive_bytes.as_span()):
                            Result.failure as parse_failure:
                                archive_bytes.release()
                                point.release()
                                return Result[handle_mod.Handle[Mount], Error].failure(error = parse_failure.error)
                            Result.success as entries_payload:
                                let mount = Mount(
                                    point = point,
                                    kind = MountKind.zip,
                                    source = string.String.from_str(archive_path),
                                    blob = archive_bytes,
                                    archive = zero[asset_pack.Reader],
                                    zip_entries = entries_payload.value,
                                )
                                return Result[handle_mod.Handle[Mount], Error].success(
                                    value = this.mounts.insert(mount)
                                )

    public function resolve_os_path(path: str) -> Option[string.String]:
        match normalize_virtual_path(path):
            Result.failure:
                return Option[string.String].none
            Result.success as normalized_payload:
                var normalized = normalized_payload.value
                defer: normalized.release()
                let path_text = normalized.as_str()
                let slot_opt = this.find_mount_slot(path_text)
                match slot_opt:
                    Option.none:
                        return Option[string.String].none
                    Option.some as slot_payload:
                        let mount_opt = this.mount_at(slot_payload.value)
                        match mount_opt:
                            Option.none:
                                return Option[string.String].none
                            Option.some as mount_payload:
                                let mount = mount_payload.value
                                if mount.kind != MountKind.directory:
                                    return Option[string.String].none
                                let relative_path = relative_under_mount(
                                    path_text,
                                    mount.point.as_str(),
                                )
                                let actual = path_ops.join(mount.source.as_str(), relative_path)
                                return Option[string.String].some(value = actual)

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

        if mount.kind == MountKind.zip:
            return read_zip_mounted_bytes(mount, relative_path)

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

        if mount.kind == MountKind.zip:
            match find_zip_entry(mount.zip_entries, relative_path):
                Option.some as entry_payload:
                    return Result[EntryInfo, Error].success(value = EntryInfo(
                        kind = EntryKind.file,
                        size = entry_payload.value.uncompressed_size,
                        modified_seconds = 0,
                        modified_nanoseconds = 0,
                    ))
                Option.none:
                    if zip_has_directory_prefix(mount.zip_entries, relative_path):
                        return Result[EntryInfo, Error].success(value = EntryInfo(
                            kind = EntryKind.directory,
                            size = 0,
                            modified_seconds = 0,
                            modified_nanoseconds = 0,
                        ))
                    return Result[EntryInfo, Error].failure(error = Error.not_found)

        return Result[EntryInfo, Error].failure(error = Error.not_found)

    public function exists(path: str) -> bool:
        match this.stat(path):
            Result.success:
                return true
            Result.failure:
                return false

    public function list_directory(path: str) -> Result[DirectoryListing, Error]:
        match normalize_virtual_path(path):
            Result.failure as failure:
                return Result[DirectoryListing, Error].failure(error = failure.error)
            Result.success as normalized_payload:
                var normalized = normalized_payload.value
                defer: normalized.release()
                let path_text = normalized.as_str()
                let slot_opt = this.find_mount_slot(path_text)
                match slot_opt:
                    Option.none:
                        return Result[DirectoryListing, Error].failure(error = Error.not_found)
                    Option.some as slot_payload:
                        let mount_opt = this.mount_at(slot_payload.value)
                        match mount_opt:
                            Option.none:
                                return Result[DirectoryListing, Error].failure(error = Error.not_found)
                            Option.some as mount_payload:
                                let mount = mount_payload.value
                                let relative_path = relative_under_mount(
                                    path_text,
                                    mount.point.as_str(),
                                )
                                return this.list_mounted(mount, relative_path)

    function list_mounted(
        mount: Mount,
        relative_path: str,
    ) -> Result[DirectoryListing, Error]:
        var listing = DirectoryListing(names = vec.Vec[string.String].create())
        if mount.kind == MountKind.directory:
            var actual = path_ops.join(mount.source.as_str(), relative_path)
            defer: actual.release()
            match fs.metadata(actual.as_str()):
                Result.failure as metadata_failure:
                    var fs_error = metadata_failure.error
                    fs_error.release()
                    listing.release()
                    return Result[DirectoryListing, Error].failure(error = Error.not_found)
                Result.success as metadata_payload:
                    if not metadata_payload.value.is_directory():
                        listing.release()
                        return Result[DirectoryListing, Error].failure(error = Error.not_directory)
            match fs.list_entries(actual.as_str()):
                Result.failure as entry_failure:
                    var fs_error = entry_failure.error
                    fs_error.release()
                    listing.release()
                    return Result[DirectoryListing, Error].failure(error = Error.read_failed)
                Result.success as entries_payload:
                    var entries = entries_payload.value
                    defer: entries.release()
                    var index: ptr_uint = 0
                    while index < entries.len():
                        match entries.get(index):
                            Option.some as name_payload:
                                listing.names.push(string.String.from_str(name_payload.value))
                            Option.none:
                                pass
                        index += 1
                    return Result[DirectoryListing, Error].success(value = listing)

        if mount.kind == MountKind.memory:
            listing.release()
            return Result[DirectoryListing, Error].failure(error = Error.not_directory)

        if mount.kind == MountKind.archive:
            var paths = mount.archive.list_paths()
            add_listed_paths(ref_of(listing), relative_path, ref_of(paths))
            return Result[DirectoryListing, Error].success(value = listing)

        if mount.kind == MountKind.zip:
            add_listed_zip_entries(ref_of(listing), relative_path, mount)
            return Result[DirectoryListing, Error].success(value = listing)

        listing.release()
        return Result[DirectoryListing, Error].failure(error = Error.not_found)


function add_unique_listing_name(listing: ref[DirectoryListing], name: str) -> void:
    if name.len == 0:
        return
    var index: ptr_uint = 0
    while index < listing.names.len():
        let entry = listing.names.get(index) else:
            break
        if unsafe: read(entry).as_str().equal(name):
            return
        index += 1
    listing.names.push(string.String.from_str(name))


function child_name_under(entry_path: str, relative_path: str) -> Option[str]:
    var start: ptr_uint = 0
    if relative_path.len > 0:
        if entry_path.len <= relative_path.len:
            return Option[str].none
        var index: ptr_uint = 0
        while index < relative_path.len:
            if entry_path.byte_at(index) != relative_path.byte_at(index):
                return Option[str].none
            index += 1
        if entry_path.byte_at(relative_path.len) != 47ub:
            return Option[str].none
        start = relative_path.len + 1
    if start >= entry_path.len:
        return Option[str].none
    var end = start
    while end < entry_path.len and entry_path.byte_at(end) != 47ub:
        end += 1
    if end == start:
        return Option[str].none
    return Option[str].some(value = entry_path.slice(start, end - start))


function add_listed_paths(
    listing: ref[DirectoryListing],
    relative_path: str,
    paths: ref[vec.Vec[string.String]],
) -> void:
    var index: ptr_uint = 0
    while index < paths.len():
        let entry = paths.get(index) else:
            break
        let child_opt = child_name_under(unsafe: read(entry).as_str(), relative_path)
        match child_opt:
            Option.some as payload:
                add_unique_listing_name(listing, payload.value)
            Option.none:
                pass
        index += 1
    var release_index: ptr_uint = 0
    while release_index < paths.len():
        let entry = paths.get(release_index) else:
            break
        unsafe: read(entry).release()
        release_index += 1
    paths.release()


function add_listed_zip_entries(
    listing: ref[DirectoryListing],
    relative_path: str,
    mount: Mount,
) -> void:
    var index: ptr_uint = 0
    while index < mount.zip_entries.len():
        let entry = mount.zip_entries.get(index) else:
            break
        let child_opt = child_name_under(unsafe: read(entry).path.as_str(), relative_path)
        match child_opt:
            Option.some as payload:
                add_unique_listing_name(listing, payload.value)
            Option.none:
                pass
        index += 1
