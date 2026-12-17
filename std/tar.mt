import std.bytes as bytes
import std.fs as fs
import std.gzip as gzip
import std.mem.heap as heap
import std.path as path_ops
import std.str as text
import std.string as string
import std.vec as vec

const block_size: ptr_uint = 512
const file_type_flag: ubyte = 48
const directory_type_flag: ubyte = 53
const zero_byte: ubyte = 0
const slash_byte: ubyte = 47
const space_byte: ubyte = 32

public struct Error:
    message: string.String

public enum EntryKind: int
    file = 0
    directory = 1
    symlink = 2
    hardlink = 3
    other = 4

public struct Entry:
    name: string.String
    normalized_path: string.String
    kind: EntryKind
    mode: int
    size: ptr_uint
    mtime: long
    link_target: string.String
    data_offset: ptr_uint
    safety_reason: string.String
    duplicate: bool

public struct Listing:
    entries: vec.Vec[Entry]
    raw_size: ptr_uint
    has_end_markers: bool
    duplicate_count: ptr_uint

public enum ExtractStatus: int
    extracted = 0
    planned = 1
    skipped_unsafe = 2
    skipped_collision = 3
    skipped_unsupported = 4
    failed = 5

public struct ExtractEntryResult:
    name: string.String
    relative_path: string.String
    kind: EntryKind
    size: ptr_uint
    mode: int
    status: ExtractStatus
    reason: string.String

public struct ExtractReport:
    destination: string.String
    dry_run: bool
    entries: vec.Vec[ExtractEntryResult]
    extracted: ptr_uint
    skipped: ptr_uint
    unsafe_count: ptr_uint
    collision_count: ptr_uint
    failed: ptr_uint
    ok: bool


struct DirMode:
    path: string.String
    mode: int
    result_index: ptr_uint


struct UstarPath:
    prefix_start: ptr_uint
    prefix_len: ptr_uint
    name_start: ptr_uint
    name_len: ptr_uint


struct RawHeader:
    name: string.String
    kind: EntryKind
    mode: int
    size: ptr_uint
    mtime: long
    link_target: string.String
    data_offset: ptr_uint
    next_offset: ptr_uint
    type_flag: ubyte


function error_message(message: str) -> Error:
    return Error(message = string.String.from_str(message))


function take_vec_bytes(values: ref[vec.Vec[ubyte]]) -> bytes.Bytes:
    let data = values.data
    let len = values.len
    values.data = null
    values.len = 0
    values.capacity = 0

    if data == null:
        if len != 0:
            fatal(c"tar.take_vec_bytes missing storage")

        return bytes.Bytes.empty()

    return bytes.Bytes(data = data, len = len)


function take_fs_error(raw: fs.Error) -> Error:
    let message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(message = message)


function take_gzip_error(raw: gzip.Error) -> Error:
    let message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(message = message)


function release_string_values(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value_ptr = values.get(index) else:
            fatal(c"tar.release_string_values missing value")

        unsafe:
            read(value_ptr).release()

        index += 1

    values.release()


function compare_text(left: str, right: str) -> int:
    var index: ptr_uint = 0
    var shared_len = left.len
    if right.len < shared_len:
        shared_len = right.len

    while index < shared_len:
        let left_value = left.byte_at(index)
        let right_value = right.byte_at(index)
        if left_value < right_value:
            return -1
        if left_value > right_value:
            return 1
        index += 1

    if left.len < right.len:
        return -1
    if left.len > right.len:
        return 1

    return 0


function sort_string_values(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 1
    while index < values.len():
        var current = index
        while current > 0:
            let previous_ptr = values.get(current - 1) else:
                fatal(c"tar.sort_string_values missing previous value")
            let current_ptr = values.get(current) else:
                fatal(c"tar.sort_string_values missing current value")

            var should_swap = false
            unsafe:
                should_swap = compare_text(read(previous_ptr).as_str(), read(current_ptr).as_str()) > 0
            if should_swap: values.swap(current - 1, current) else: break

            current -= 1

        index += 1


function copy_sorted_entry_names(entries: fs.Entries, include_hidden: bool) -> Result[vec.Vec[string.String], Error]:
    var values = vec.Vec[string.String].create()

    var index: ptr_uint = 0
    while index < entries.len():
        match entries.get(index):
            Option.none:
                release_string_values(ref_of(values))
                return Result[
                    vec.Vec[string.String],
                    Error
                ].failure(error = error_message("tar list entries missing name"))
            Option.some as payload:
                if include_hidden or not payload.value.starts_with("."):
                    values.push(string.String.from_str(payload.value))

        index += 1

    sort_string_values(ref_of(values))
    return Result[vec.Vec[string.String], Error].success(value = values)


function append_zero_span(output: ref[vec.Vec[ubyte]], count: ptr_uint) -> void:
    if count == 0:
        return

    var zeroes = zero[array[ubyte, 512]]
    output.append_span(span[ubyte](data = ptr_of(zeroes[0]), len = count))


function append_padding(output: ref[vec.Vec[ubyte]], size_bytes: ptr_uint) -> void:
    let remainder = size_bytes % block_size
    if remainder == 0:
        return

    append_zero_span(output, block_size - remainder)


function append_end_blocks(output: ref[vec.Vec[ubyte]]) -> void:
    append_zero_span(output, block_size)
    append_zero_span(output, block_size)


function split_ustar_path(path: str) -> Result[UstarPath, Error]:
    if path.len == 0:
        return Result[UstarPath, Error].failure(error = error_message("tar entry path cannot be empty"))
    if path.len <= 100:
        return Result[UstarPath, Error].success(value = UstarPath(
            prefix_start = 0,
            prefix_len = 0,
            name_start = 0,
            name_len = path.len,
        ))
    if path.len > 255:
        return Result[UstarPath, Error].failure(error = error_message("tar entry path exceeds ustar length limits"))

    var index = path.len
    while index > 0:
        index -= 1
        if path.byte_at(index) == slash_byte:
            let prefix_len = index
            let name_start = index + 1
            let name_len = path.len - name_start
            if prefix_len != 0 and prefix_len <= 155 and name_len <= 100:
                return Result[UstarPath, Error].success(value = UstarPath(
                    prefix_start = 0,
                    prefix_len = prefix_len,
                    name_start = name_start,
                    name_len = name_len,
                ))

    return Result[
        UstarPath,
        Error
    ].failure(error = error_message("tar entry path cannot be represented in ustar format"))


function write_path_field(buffer: ptr[ubyte], offset: ptr_uint, value: str, start: ptr_uint, len: ptr_uint) -> void:
    var index: ptr_uint = 0
    while index < len:
        unsafe:
            read(buffer + offset + index) = value.byte_at(start + index)
        index += 1


function write_octal_digits(buffer: ptr[ubyte], offset: ptr_uint, digits_len: ptr_uint, value: ptr_uint) -> bool:
    var digits = zero[array[ubyte, 32]]
    var count: ptr_uint = 0
    var remaining = value

    if remaining == 0:
        digits[0] = 48
        count = 1
    else:
        while remaining != 0:
            if count >= 32:
                return false

            let digit = remaining % 8
            digits[count] = ubyte<-(48z + digit)
            remaining /= 8
            count += 1

    if count > digits_len:
        return false

    var index: ptr_uint = 0
    while index < digits_len:
        unsafe:
            read(buffer + offset + index) = 48
        index += 1

    index = 0
    var out_index = digits_len
    while index < count:
        out_index -= 1
        unsafe:
            read(buffer + offset + out_index) = digits[index]
        index += 1

    return true


function write_octal_field(buffer: ptr[ubyte], offset: ptr_uint, field_len: ptr_uint, value: ptr_uint) -> bool:
    if field_len < 2:
        return false

    if not write_octal_digits(buffer, offset, field_len - 1, value):
        return false

    unsafe:
        read(buffer + offset + field_len - 1) = zero_byte
    return true


function write_checksum_field(buffer: ptr[ubyte], offset: ptr_uint, value: ptr_uint) -> bool:
    if not write_octal_digits(buffer, offset, 6, value):
        return false

    unsafe:
        read(buffer + offset + 6) = zero_byte
        read(buffer + offset + 7) = space_byte
    return true


function header_checksum(buffer: ptr[ubyte]) -> ptr_uint:
    var sum: ptr_uint = 0
    var index: ptr_uint = 0
    while index < block_size:
        unsafe:
            sum += ptr_uint<-read(buffer + index)
        index += 1

    return sum


function append_header(
    output: ref[vec.Vec[ubyte]],
    archive_path: str,
    kind: EntryKind,
    mode: int,
    size_bytes: ptr_uint,
) -> Result[bool, Error]:
    let parts = (try split_ustar_path(archive_path))
    var header = zero[array[ubyte, 512]]
    let header_ptr = ptr_of(header[0])

    write_path_field(header_ptr, 0, archive_path, parts.name_start, parts.name_len)
    if not write_octal_field(header_ptr, 100, 8, ptr_uint<-(mode & 4095)):
        return Result[bool, Error].failure(error = error_message("tar mode exceeds field capacity"))
    if not write_octal_field(header_ptr, 108, 8, 0):
        return Result[bool, Error].failure(error = error_message("tar uid exceeds field capacity"))
    if not write_octal_field(header_ptr, 116, 8, 0):
        return Result[bool, Error].failure(error = error_message("tar gid exceeds field capacity"))

    var stored_size: ptr_uint = 0
    if kind == EntryKind.file:
        stored_size = size_bytes

    if not write_octal_field(header_ptr, 124, 12, stored_size):
        return Result[bool, Error].failure(error = error_message("tar size exceeds field capacity"))
    if not write_octal_field(header_ptr, 136, 12, 0):
        return Result[bool, Error].failure(error = error_message("tar mtime exceeds field capacity"))

    var checksum_index: ptr_uint = 148
    while checksum_index < 156:
        header[checksum_index] = space_byte
        checksum_index += 1

    if kind == EntryKind.directory: header[156] = directory_type_flag else: header[156] = file_type_flag

    header[257] = 117
    header[258] = 115
    header[259] = 116
    header[260] = 97
    header[261] = 114
    header[263] = 48
    header[264] = 48

    if parts.prefix_len != 0:
        write_path_field(header_ptr, 345, archive_path, parts.prefix_start, parts.prefix_len)

    if not write_checksum_field(header_ptr, 148, header_checksum(header_ptr)):
        return Result[bool, Error].failure(error = error_message("tar checksum exceeds field capacity"))

    output.append_array(header)
    return Result[bool, Error].success(value = true)


function append_file_entry(source_path: str, archive_path: str, output: ref[vec.Vec[ubyte]]) -> Result[bool, Error]:
    match fs.metadata(source_path):
        Result.failure as payload:
            return Result[bool, Error].failure(error = take_fs_error(payload.error))
        Result.success as metadata_payload:
            let metadata = metadata_payload.value
            match append_header(output, archive_path, EntryKind.file, metadata.mode, metadata.size):
                Result.failure as payload:
                    return Result[bool, Error].failure(error = payload.error)
                Result.success:
                    pass

    match fs.read_bytes(source_path):
        Result.failure as payload:
            return Result[bool, Error].failure(error = take_fs_error(payload.error))
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            output.append_span(data.as_span())
            append_padding(output, data.len)
            return Result[bool, Error].success(value = true)


function append_directory_tree(
    source_path: str,
    archive_path: str,
    include_hidden: bool,
    output: ref[vec.Vec[ubyte]],
) -> Result[bool, Error]:
    if archive_path.len != 0:
        match fs.metadata(source_path):
            Result.failure as payload:
                return Result[bool, Error].failure(error = take_fs_error(payload.error))
            Result.success as payload:
                let metadata = payload.value
                match append_header(output, archive_path, EntryKind.directory, metadata.mode, 0):
                    Result.failure as header_payload:
                        return Result[bool, Error].failure(error = header_payload.error)
                    Result.success:
                        pass

    match fs.list_entries(source_path):
        Result.failure as payload:
            return Result[bool, Error].failure(error = take_fs_error(payload.error))
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()

            match copy_sorted_entry_names(entries, include_hidden):
                Result.failure as names_payload:
                    return Result[bool, Error].failure(error = names_payload.error)
                Result.success as names_payload:
                    var names = names_payload.value
                    defer: release_string_values(ref_of(names))

                    var index: ptr_uint = 0
                    while index < names.len():
                        let name_ptr = names.get(index) else:
                            return Result[bool, Error].failure(error = error_message("tar entry name missing"))

                        unsafe:
                            let child_name = read(name_ptr).as_str()
                            var child_source = path_ops.join(source_path, child_name)
                            var child_archive = string.String.create()
                            if archive_path.len == 0:
                                child_archive = string.String.from_str(child_name)
                            else:
                                child_archive = path_ops.join(archive_path, child_name)

                            if fs.is_directory(child_source.as_str()):
                                match append_directory_tree(
                                    child_source.as_str(),
                                    child_archive.as_str(),
                                    include_hidden,
                                    output,
                                ):
                                    Result.failure as child_payload:
                                        child_source.release()
                                        child_archive.release()
                                        return Result[bool, Error].failure(error = child_payload.error)
                                    Result.success:
                                        pass
                            else if fs.is_file(child_source.as_str()):
                                match append_file_entry(child_source.as_str(), child_archive.as_str(), output):
                                    Result.failure as child_payload:
                                        child_source.release()
                                        child_archive.release()
                                        return Result[bool, Error].failure(error = child_payload.error)
                                    Result.success:
                                        pass

                            child_source.release()
                            child_archive.release()

                        index += 1

    return Result[bool, Error].success(value = true)


function block_is_zero(input: span[ubyte], offset: ptr_uint) -> bool:
    var index: ptr_uint = 0
    while index < block_size:
        unsafe:
            if read(input.data + offset + index) != 0:
                return false
        index += 1

    return true


function padded_size(size_bytes: ptr_uint) -> ptr_uint:
    let remainder = size_bytes % block_size
    if remainder == 0:
        return size_bytes

    return size_bytes + (block_size - remainder)


function parse_octal_field(input: span[ubyte], offset: ptr_uint, field_len: ptr_uint) -> Result[ptr_uint, Error]:
    var index: ptr_uint = 0
    while index < field_len:
        unsafe:
            let current = read(input.data + offset + index)
            if current == zero_byte or current == space_byte:
                index += 1
                continue
            break

    var value: ptr_uint = 0
    while index < field_len:
        unsafe:
            let current = read(input.data + offset + index)
            if current == zero_byte or current == space_byte:
                break
            if current < 48 or current > 55:
                return Result[
                    ptr_uint,
                    Error
                ].failure(error = error_message("tar numeric field contains non-octal digits"))
            let digit = ptr_uint<-(current - 48ub)
            if value > (heap.ptr_uint_max - digit) / 8:
                return Result[
                    ptr_uint,
                    Error
                ].failure(error = error_message("tar numeric field exceeds ptr_uint range"))
            value = value * 8 + digit

        index += 1

    return Result[ptr_uint, Error].success(value = value)


function read_text_field(input: span[ubyte], offset: ptr_uint, field_len: ptr_uint) -> Result[string.String, Error]:
    var used: ptr_uint = 0
    while used < field_len:
        unsafe:
            if read(input.data + offset + used) == zero_byte:
                break
        used += 1

    if used == 0:
        return Result[string.String, Error].success(value = string.String.create())

    let copied = heap.must_alloc[ubyte](used)
    unsafe:
        heap.copy_bytes(copied, input.data + offset, used)

    let owned = string.String(data = copied, len = used, capacity = used, owns_storage = true)
    match text.utf8_byte_span_as_str(span[ubyte](data = copied, len = used)):
        Option.some:
            return Result[string.String, Error].success(value = owned)
        Option.none:
            var invalid = owned
            invalid.release()
            return Result[string.String, Error].failure(error = error_message("tar text field must be valid UTF-8"))


function kind_from_flag(flag: ubyte) -> EntryKind:
    if flag == 0 or flag == 48:
        return EntryKind.file
    if flag == directory_type_flag:
        return EntryKind.directory
    if flag == 50:
        return EntryKind.symlink
    if flag == 49:
        return EntryKind.hardlink
    return EntryKind.other


function normalize_relative_path(raw: str) -> Result[string.String, string.String]:
    if raw.len == 0:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("empty path")
        )
    if raw.byte_at(0) == slash_byte:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("absolute path")
        )
    var result = string.String.with_capacity(raw.len)
    var start: ptr_uint = 0
    while start <= raw.len:
        var end = raw.len
        var index = start
        while index < raw.len:
            if raw.byte_at(index) == slash_byte:
                end = index
                break
            index += 1
        let segment = raw.slice(start, end - start)
        if segment.len > 0:
            if (
                segment.len == 2
                and segment.byte_at(0) == 46
                and segment.byte_at(1) == 46
            ):
                result.release()
                return Result[string.String, string.String].failure(
                    error = string.String.from_str("path traversal (..)")
                )
            if not (segment.len == 1 and segment.byte_at(0) == 46):
                if result.len() > 0:
                    result.append("/")
                result.append(segment)
        if end >= raw.len:
            break
        start = end + 1
    if result.len() == 0:
        result.release()
        return Result[string.String, string.String].failure(
            error = string.String.from_str("empty path")
        )
    return Result[string.String, string.String].success(value = result)


function computed_header_checksum(input: span[ubyte], offset: ptr_uint) -> ptr_uint:
    var sum: ptr_uint = 0
    var index: ptr_uint = 0
    while index < block_size:
        var value: ptr_uint = 0
        if index >= 148 and index < 156:
            value = ptr_uint<-space_byte
        else:
            unsafe:
                value = ptr_uint<-read(input.data + offset + index)
        sum += value
        index += 1
    return sum


function read_prefix_name(input: span[ubyte], offset: ptr_uint) -> Result[string.String, Error]:
    var name = (try read_text_field(input, offset + 0, 100))
    defer: name.release()

    var prefix = (try read_text_field(input, offset + 345, 155))
    defer: prefix.release()

    if name.is_empty():
        return Result[string.String, Error].failure(error = error_message("tar entry missing name"))

    if prefix.is_empty():
        return Result[string.String, Error].success(value = string.String.from_str(name.as_str()))
    var combined = string.String.with_capacity(prefix.len() + 1 + name.len())
    combined.append(prefix.as_str())
    combined.append("/")
    combined.append(name.as_str())
    return Result[string.String, Error].success(value = combined)


function parse_header(input: span[ubyte], offset: ptr_uint) -> Result[RawHeader, Error]:
    if input.len - offset < block_size:
        return Result[RawHeader, Error].failure(error = error_message("truncated tar header"))

    var stored_checksum = (try parse_octal_field(input, offset + 148, 8))
    let actual_checksum = computed_header_checksum(input, offset)
    if stored_checksum != actual_checksum:
        return Result[RawHeader, Error].failure(error = error_message("tar header checksum mismatch"))

    var full_name = (try read_prefix_name(input, offset))

    var mode_value: ptr_uint = 0
    match parse_octal_field(input, offset + 100, 8):
        Result.failure as payload:
            full_name.release()
            return Result[RawHeader, Error].failure(error = payload.error)
        Result.success as payload:
            mode_value = payload.value

    var entry_size: ptr_uint = 0
    match parse_octal_field(input, offset + 124, 12):
        Result.failure as payload:
            full_name.release()
            return Result[RawHeader, Error].failure(error = payload.error)
        Result.success as payload:
            entry_size = payload.value

    var mtime_value: ptr_uint = 0
    match parse_octal_field(input, offset + 136, 12):
        Result.failure as payload:
            full_name.release()
            return Result[RawHeader, Error].failure(error = payload.error)
        Result.success as payload:
            mtime_value = payload.value

    let data_offset = offset + block_size
    if entry_size > heap.ptr_uint_max - (block_size - 1):
        full_name.release()
        return Result[RawHeader, Error].failure(error = error_message("tar entry size overflow"))
    if entry_size > input.len - data_offset:
        full_name.release()
        return Result[RawHeader, Error].failure(error = error_message("tar entry payload exceeds archive bounds"))
    let padded = padded_size(entry_size)
    if padded > input.len - data_offset:
        full_name.release()
        return Result[RawHeader, Error].failure(error = error_message("tar entry padding exceeds archive bounds"))
    if data_offset > heap.ptr_uint_max - padded:
        full_name.release()
        return Result[RawHeader, Error].failure(error = error_message("tar archive offset overflow"))

    var type_flag: ubyte = 0
    unsafe:
        type_flag = read(input.data + offset + 156)
    let kind = kind_from_flag(type_flag)
    var link_target = string.String.create()
    if kind == EntryKind.symlink or kind == EntryKind.hardlink:
        match read_text_field(input, offset + 157, 100):
            Result.failure as payload:
                full_name.release()
                link_target.release()
                return Result[RawHeader, Error].failure(error = payload.error)
            Result.success as payload:
                link_target = payload.value

    return Result[RawHeader, Error].success(value = RawHeader(
        name = full_name,
        kind = kind,
        mode = int<-mode_value,
        size = entry_size,
        mtime = long<-mtime_value,
        link_target = link_target,
        data_offset = data_offset,
        next_offset = data_offset + padded,
        type_flag = type_flag,
    ))


function release_raw_header(header: ref[RawHeader]) -> void:
    header.name.release()
    header.link_target.release()


function consume_archive_entry(
    data: span[ubyte],
    offset: ptr_uint,
    listing: ref[Listing],
    pending_long_name: ref[string.String],
) -> Result[ptr_uint, Error]:
    var header = (try parse_header(data, offset))
    defer: release_raw_header(ref_of(header))

    if header.type_flag == 76:
        var decoded = (try read_text_field(data, header.data_offset, header.size))
        defer: decoded.release()
        pending_long_name.assign(decoded.as_str())
        return Result[ptr_uint, Error].success(value = header.next_offset)
    if header.type_flag == 120 or header.type_flag == 103 or header.type_flag == 75:
        return Result[ptr_uint, Error].success(value = header.next_offset)

    if pending_long_name.len() > 0:
        header.name.release()
        header.name = string.String.from_str(pending_long_name.as_str())
        pending_long_name.clear()

    var normalized_path = string.String.create()
    var safety_reason = string.String.create()
    match normalize_relative_path(header.name.as_str()):
        Result.success as payload:
            normalized_path = payload.value
        Result.failure as payload:
            safety_reason = payload.error

    var duplicate = false
    if normalized_path.len() > 0:
        var scan: ptr_uint = 0
        while scan < listing.entries.len():
            let existing_ptr = listing.entries.get(scan) else:
                break
            let existing = unsafe: read(existing_ptr)
            if (
                existing.normalized_path.len() > 0
                and existing.normalized_path.as_str().equal(normalized_path.as_str())
            ):
                duplicate = true
                break
            scan += 1
        if duplicate:
            listing.duplicate_count += 1

    listing.entries.push(Entry(
        name = header.name,
        normalized_path = normalized_path,
        kind = header.kind,
        mode = header.mode,
        size = header.size,
        mtime = header.mtime,
        link_target = header.link_target,
        data_offset = header.data_offset,
        safety_reason = safety_reason,
        duplicate = duplicate,
    ))
    header.name = string.String.create()
    header.link_target = string.String.create()
    return Result[ptr_uint, Error].success(value = header.next_offset)


## Parse a ustar archive into entries with checksum validation, GNU longname
## support, path-safety classification, and duplicate detection.
public function parse_archive(data: span[ubyte]) -> Result[Listing, Error]:
    if data.len == 0:
        return Result[Listing, Error].failure(error = error_message("tar archive is empty"))
    if data.len % block_size != 0:
        return Result[
            Listing,
            Error
        ].failure(error = error_message("tar archive size must be a multiple of 512 bytes"))

    var listing = Listing(
        entries = vec.Vec[Entry].create(),
        raw_size = data.len,
        has_end_markers = false,
        duplicate_count = 0,
    )
    defer: listing.release()
    var pending_long_name = string.String.create()
    defer: pending_long_name.release()

    var offset: ptr_uint = 0
    while offset < data.len:
        if data.len - offset < block_size:
            return Result[Listing, Error].failure(error = error_message("truncated tar header"))
        if block_is_zero(data, offset):
            listing.has_end_markers = true
            break
        offset = (try consume_archive_entry(
            data,
            offset,
            ref_of(listing),
            ref_of(pending_long_name),
        ))

    return Result[Listing, Error].success(value = listing.take())


function checked_destination_path(destination_root: str, relative_path: str) -> Result[string.String, Error]:
    if relative_path.len == 0:
        return Result[string.String, Error].failure(error = error_message("tar extract path cannot be empty"))
    if path_ops.is_absolute(relative_path):
        return Result[string.String, Error].failure(error = error_message("tar extract path must be relative"))

    var destination_path = path_ops.join(destination_root, relative_path)
    match path_ops.relative_path(destination_path.as_str(), destination_root):
        Option.none:
            destination_path.release()
            return Result[
                string.String,
                Error
            ].failure(error = error_message("tar extract path escapes destination root"))
        Option.some as payload:
            var normalized = payload.value
            defer: normalized.release()
            let normalized_path = normalized.as_str()
            let escapes_parent = normalized_path.len == 2 and
                normalized_path.byte_at(0) == 46 and
                normalized_path.byte_at(1) == 46
            if escapes_parent or normalized_path.starts_with("../"):
                destination_path.release()
                return Result[
                    string.String,
                    Error
                ].failure(error = error_message("tar extract path escapes destination root"))

    return Result[string.String, Error].success(value = destination_path)


extending Error:
    public editable function release() -> void:
        this.message.release()


extending Entry:
    public editable function release() -> void:
        this.name.release()
        this.normalized_path.release()
        this.link_target.release()
        this.safety_reason.release()


extending Listing:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry_ptr = this.entries.get(index) else:
                break
            unsafe: read(entry_ptr).release()
            index += 1
        this.entries.release()

    public editable function take() -> Listing:
        let result = Listing(
            entries = this.entries,
            raw_size = this.raw_size,
            has_end_markers = this.has_end_markers,
            duplicate_count = this.duplicate_count,
        )
        this.entries = vec.Vec[Entry].create()
        return result


extending ExtractEntryResult:
    public editable function release() -> void:
        this.name.release()
        this.relative_path.release()
        this.reason.release()


extending ExtractReport:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry_ptr = this.entries.get(index) else:
                break
            unsafe: read(entry_ptr).release()
            index += 1
        this.entries.release()
        this.destination.release()

    public editable function take() -> ExtractReport:
        let result = ExtractReport(
            destination = this.destination,
            dry_run = this.dry_run,
            entries = this.entries,
            extracted = this.extracted,
            skipped = this.skipped,
            unsafe_count = this.unsafe_count,
            collision_count = this.collision_count,
            failed = this.failed,
            ok = this.ok,
        )
        this.entries = vec.Vec[ExtractEntryResult].create()
        this.destination = string.String.create()
        return result


public function kind_name(kind: EntryKind) -> str:
    match kind:
        EntryKind.file:
            return "file"
        EntryKind.directory:
            return "directory"
        EntryKind.symlink:
            return "symlink"
        EntryKind.hardlink:
            return "hardlink"
        EntryKind.other:
            return "other"


public function status_name(status: ExtractStatus) -> str:
    match status:
        ExtractStatus.extracted:
            return "extracted"
        ExtractStatus.planned:
            return "planned"
        ExtractStatus.skipped_unsafe:
            return "skipped_unsafe"
        ExtractStatus.skipped_collision:
            return "skipped_collision"
        ExtractStatus.skipped_unsupported:
            return "skipped_unsupported"
        ExtractStatus.failed:
            return "failed"


public function archive_directory(
    root_path: str,
    archive_root_name: str,
    include_hidden: bool,
) -> Result[bytes.Bytes, Error]:
    if not fs.is_directory(root_path):
        return Result[
            bytes.Bytes,
            Error
        ].failure(error = error_message("tar.archive_directory requires a directory source"))
    if archive_root_name.len != 0 and path_ops.is_absolute(archive_root_name):
        return Result[bytes.Bytes, Error].failure(error = error_message("tar archive root name must be relative"))

    # Consumed by take_vec_bytes below; the flow heuristic cannot see
    # through the loop above.
    var output = vec.Vec[ubyte].create()  # lint: ignore(owning-release-leak)
    match append_directory_tree(root_path, archive_root_name, include_hidden, ref_of(output)):
        Result.failure as payload:
            output.release()
            return Result[bytes.Bytes, Error].failure(error = payload.error)
        Result.success:
            pass

    append_end_blocks(ref_of(output))
    return Result[bytes.Bytes, Error].success(value = take_vec_bytes(ref_of(output)))


public function archive_directory_gzip(
    root_path: str,
    archive_root_name: str,
    include_hidden: bool,
) -> Result[bytes.Bytes, Error]:
    match archive_directory(root_path, archive_root_name, include_hidden):
        Result.failure as payload:
            return Result[bytes.Bytes, Error].failure(error = payload.error)
        Result.success as payload:
            var archive = payload.value
            defer: archive.release()
            match gzip.compress_bytes(archive.as_span()):
                Result.failure as gzip_payload:
                    return Result[bytes.Bytes, Error].failure(error = take_gzip_error(gzip_payload.error))
                Result.success as gzip_payload:
                    return Result[bytes.Bytes, Error].success(value = gzip_payload.value)


function extract_entry_to(
    archive: span[ubyte],
    entry: Entry,
    destination_root: str,
    dry_run: bool,
    report: ref[ExtractReport],
    dir_modes: ref[vec.Vec[DirMode]],
) -> void:
    var status = ExtractStatus.extracted
    var reason = string.String.create()
    var destination_path = string.String.create()
    if entry.safety_reason.len() > 0:
        status = ExtractStatus.skipped_unsafe
        reason.assign(entry.safety_reason.as_str())
        report.unsafe_count += 1
        report.skipped += 1
    else if entry.kind != EntryKind.file and entry.kind != EntryKind.directory:
        status = ExtractStatus.skipped_unsupported
        reason.assign_format(f"unsupported entry type #{kind_name(entry.kind)}")
        report.skipped += 1
    else if entry.duplicate:
        status = ExtractStatus.skipped_collision
        reason.assign("duplicate path in archive")
        report.collision_count += 1
        report.skipped += 1
    else:
        destination_path = path_ops.join(destination_root, entry.normalized_path.as_str())
        if fs.exists(destination_path.as_str()):
            status = ExtractStatus.skipped_collision
            reason.assign("target already exists")
            report.collision_count += 1
            report.skipped += 1
        else if dry_run:
            status = ExtractStatus.planned
            report.extracted += 1
        else if entry.kind == EntryKind.directory:
            match fs.create_directories(destination_path.as_str()):
                Result.failure as failure:
                    var error = take_fs_error(failure.error)
                    reason.assign(error.message.as_str())
                    error.release()
                    status = ExtractStatus.failed
                    report.failed += 1
                Result.success:
                    status = ExtractStatus.extracted
                    report.extracted += 1
        else:
            let parent = path_ops.dirname(destination_path.as_str())
            var failed_here = false
            match fs.create_directories(parent):
                Result.failure as failure:
                    var error = take_fs_error(failure.error)
                    reason.assign(error.message.as_str())
                    error.release()
                    failed_here = true
                Result.success:
                    pass
            if not failed_here:
                let file_data = unsafe: const_span[ubyte](
                    data = const_ptr[ubyte]<-archive.data + entry.data_offset,
                    len = entry.size,
                )
                match fs.write_bytes(destination_path.as_str(), file_data):
                    Result.failure as failure:
                        var error = take_fs_error(failure.error)
                        reason.assign(error.message.as_str())
                        error.release()
                        failed_here = true
                    Result.success:
                        pass
            if not failed_here:
                match fs.set_permissions(destination_path.as_str(), entry.mode):
                    Result.failure as failure:
                        var error = take_fs_error(failure.error)
                        reason.assign(error.message.as_str())
                        error.release()
                        failed_here = true
                    Result.success:
                        pass
            if failed_here:
                status = ExtractStatus.failed
                report.failed += 1
            else:
                status = ExtractStatus.extracted
                report.extracted += 1

    let result_index = report.entries.len()
    let schedule_dir = status == ExtractStatus.extracted and entry.kind == EntryKind.directory
    report.entries.push(ExtractEntryResult(
        name = string.String.from_str(entry.name.as_str()),
        relative_path = string.String.from_str(entry.normalized_path.as_str()),
        kind = entry.kind,
        size = entry.size,
        mode = entry.mode,
        status = status,
        reason = move_value(reason),
    ))
    if schedule_dir:
        dir_modes.push(DirMode(
            path = string.String.from_str(destination_path.as_str()),
            mode = entry.mode,
            result_index = result_index,
        ))
    destination_path.release()


function release_dir_modes(modes: ref[vec.Vec[DirMode]]) -> void:
    var index: ptr_uint = 0
    while index < modes.len():
        let item = modes.get(index) else:
            break
        unsafe: read(item).path.release()
        index += 1
    modes.release()


## Safety-first extraction with dry-run, path-traversal refusal, collision
## reporting, duplicate detection, and deferred directory permissions.
public function extract_report(
    archive: span[ubyte],
    destination_root: str,
    dry_run: bool,
) -> Result[ExtractReport, Error]:
    if destination_root.len == 0:
        return Result[ExtractReport, Error].failure(
            error = error_message("destination directory cannot be empty")
        )
    var listing = (try parse_archive(archive))
    defer: listing.release()
    if not dry_run:
        (try fs.create_directories(destination_root).map_error(take_fs_error))

    var report = ExtractReport(
        destination = string.String.from_str(destination_root),
        dry_run = dry_run,
        entries = vec.Vec[ExtractEntryResult].create(),
        extracted = 0,
        skipped = 0,
        unsafe_count = 0,
        collision_count = 0,
        failed = 0,
        ok = false,
    )
    defer: report.release()
    var dir_modes = vec.Vec[DirMode].create()
    defer: release_dir_modes(ref_of(dir_modes))

    var index: ptr_uint = 0
    while index < listing.entries.len():
        let entry_ptr = listing.entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        extract_entry_to(archive, entry, destination_root, dry_run, ref_of(report), ref_of(dir_modes))
        index += 1

    var dir_index = dir_modes.len()
    while dir_index > 0:
        dir_index -= 1
        let mode_ptr = dir_modes.get(dir_index) else:
            break
        let item = unsafe: read(mode_ptr)
        match fs.set_permissions(item.path.as_str(), item.mode):
            Result.failure as failure:
                var error = take_fs_error(failure.error)
                let result_ptr = report.entries.get(item.result_index) else:
                    error.release()
                    continue
                unsafe:
                    read(result_ptr).status = ExtractStatus.failed
                    read(result_ptr).reason.assign(error.message.as_str())
                error.release()
                if report.extracted > 0:
                    report.extracted -= 1
                report.failed += 1
            Result.success:
                pass

    report.ok = report.skipped == 0 and report.failed == 0
    return Result[ExtractReport, Error].success(value = report.take())


public function extract(archive: span[ubyte], destination_root: str) -> Result[bool, Error]:
    var listing = (try parse_archive(archive))
    defer: listing.release()
    (try fs.create_directories(destination_root).map_error(take_fs_error))

    var index: ptr_uint = 0
    while index < listing.entries.len():
        let entry_ptr = listing.entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        if entry.kind != EntryKind.file and entry.kind != EntryKind.directory:
            return Result[bool, Error].failure(error = error_message("tar entry type is not supported"))
        var destination_path = (try checked_destination_path(destination_root, entry.name.as_str()))
        if entry.kind == EntryKind.directory:
            match fs.create_directories(destination_path.as_str()):
                Result.failure as failure:
                    destination_path.release()
                    return Result[bool, Error].failure(error = take_fs_error(failure.error))
                Result.success:
                    pass
            match fs.set_permissions(destination_path.as_str(), entry.mode):
                Result.failure as failure:
                    destination_path.release()
                    return Result[bool, Error].failure(error = take_fs_error(failure.error))
                Result.success:
                    pass
        else:
            let parent = path_ops.dirname(destination_path.as_str())
            match fs.create_directories(parent):
                Result.failure as failure:
                    destination_path.release()
                    return Result[bool, Error].failure(error = take_fs_error(failure.error))
                Result.success:
                    pass
            let file_data = unsafe: span[ubyte](
                data = archive.data + entry.data_offset,
                len = entry.size,
            )
            match fs.write_bytes(destination_path.as_str(), file_data):
                Result.failure as failure:
                    destination_path.release()
                    return Result[bool, Error].failure(error = take_fs_error(failure.error))
                Result.success:
                    pass
            match fs.set_permissions(destination_path.as_str(), entry.mode):
                Result.failure as failure:
                    destination_path.release()
                    return Result[bool, Error].failure(error = take_fs_error(failure.error))
                Result.success:
                    pass
        destination_path.release()
        index += 1

    return Result[bool, Error].success(value = true)


public function extract_gzip(archive: span[ubyte], destination_root: str) -> Result[bool, Error]:
    var decoded = (try gzip.decompress_bytes(archive).map_error(take_gzip_error))
    defer: decoded.release()
    return extract(decoded.as_span(), destination_root)
