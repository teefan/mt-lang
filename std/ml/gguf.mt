## GGUF metadata and tensor-info reader.
##
## GGUF is the ggml model container: a header, key/value metadata, tensor
## descriptors, then aligned tensor data.  This module reads only the metadata
## and descriptors; it never reads tensor data.  That is enough to classify a
## model, report its quantization, and find the architecture without loading
## weights.
##
## Format: https://github.com/ggerganov/ggml/blob/master/docs/gguf.md

import std.bytes as bytes
import std.fs as fs
import std.mem.heap as heap
import std.str as text
import std.string as string
import std.vec as vec

const MAGIC: uint = 0x46554747
const DEFAULT_ALIGNMENT: ulong = 32
const MAX_ALIGNMENT: ulong = 1048576
const BUFFER_BYTES: ptr_uint = 65536
const MAX_STRING_BYTES: ulong = 16777216
const MAX_KEY_BYTES: ulong = 1048576
const MAX_NAME_BYTES: ulong = 1048576
const MAX_ENTRIES: ulong = 1000000
const MAX_TENSORS: ulong = 1000000
const MAX_DIMS: uint = 8
const MAX_ARRAY_DEPTH: int = 16

public struct Error:
    code: int
    message: string.String


function gguf_error(code: int, message: str) -> Error:
    return Error(code = code, message = string.String.from_str(message))


function take_fs_error(raw: fs.Error) -> Error:
    let code = raw.code
    var message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = code, message = message)


extending Error:
    public editable function release() -> void:
        this.message.release()

public enum ValueKind: ubyte
    uint8 = 0
    int8 = 1
    uint16 = 2
    int16 = 3
    uint32 = 4
    int32 = 5
    float32 = 6
    boolean = 7
    string_ = 8
    array = 9
    uint64 = 10
    int64 = 11
    float64 = 12

public struct Value:
    kind: ValueKind
    uint_value: ulong
    int_value: long
    float_value: double
    bool_value: bool
    string_value: string.String
    array_kind: ValueKind
    array_len: ulong


function scalar_value(kind: ValueKind) -> Value:
    return Value(
        kind = kind,
        uint_value = 0,
        int_value = 0,
        float_value = 0.0,
        bool_value = false,
        string_value = string.String.create(),
        array_kind = ValueKind.uint8,
        array_len = 0,
    )


extending Value:
    public editable function release() -> void:
        this.string_value.release()

    public function as_string() -> Option[str]:
        if this.kind != ValueKind.string_:
            return Option[str].none
        return Option[str].some(value = this.string_value.as_str())

    public function as_uint() -> Option[ulong]:
        match this.kind:
            ValueKind.uint8 | ValueKind.uint16 | ValueKind.uint32 | ValueKind.uint64:
                return Option[ulong].some(value = this.uint_value)
            _:
                return Option[ulong].none

    public function as_int() -> Option[long]:
        match this.kind:
            ValueKind.int8 | ValueKind.int16 | ValueKind.int32 | ValueKind.int64:
                return Option[long].some(value = this.int_value)
            _:
                return Option[long].none

    public function as_float() -> Option[double]:
        match this.kind:
            ValueKind.float32 | ValueKind.float64:
                return Option[double].some(value = this.float_value)
            _:
                return Option[double].none

    public function as_bool() -> Option[bool]:
        if this.kind != ValueKind.boolean:
            return Option[bool].none
        return Option[bool].some(value = this.bool_value)

public struct MetadataEntry:
    key: string.String
    value: Value


extending MetadataEntry:
    public editable function release() -> void:
        this.key.release()
        this.value.release()

public struct TensorInfo:
    name: string.String
    dimensions: vec.Vec[ulong]
    tensor_type: uint
    data_offset: ulong


extending TensorInfo:
    public editable function release() -> void:
        this.name.release()
        this.dimensions.release()

public struct Header:
    version: uint
    tensor_count: ptr_uint
    metadata: vec.Vec[MetadataEntry]
    tensors: vec.Vec[TensorInfo]
    header_end: ptr_uint
    data_start: ptr_uint
    alignment: ulong
    file_size: ptr_uint


extending Header:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.metadata.len():
            let entry = this.metadata.get(index) else:
                break
            unsafe: read(entry).release()
            index += 1
        this.metadata.release()

        index = 0
        while index < this.tensors.len():
            let tensor = this.tensors.get(index) else:
                break
            unsafe: read(tensor).release()
            index += 1
        this.tensors.release()

    public function tensor_count() -> ptr_uint:
        return this.tensors.len()

    public function find_tensor(name: str) -> ptr[TensorInfo]?:
        var index: ptr_uint = 0
        while index < this.tensors.len():
            let tensor = this.tensors.get(index) else:
                return null
            if unsafe: read(tensor).name.as_str().equal(name):
                return tensor
            index += 1
        return null

    public function find_metadata(key: str) -> ptr[MetadataEntry]?:
        var index: ptr_uint = 0
        while index < this.metadata.len():
            let entry = this.metadata.get(index) else:
                return null
            if unsafe: read(entry).key.as_str().equal(key):
                return entry
            index += 1
        return null

    function metadata_value(key: str) -> Option[Value]:
        let entry = this.find_metadata(key) else:
            return Option[Value].none
        return Option[Value].some(value = unsafe: read(entry).value)

    public function metadata_string(key: str) -> Option[str]:
        match this.metadata_value(key):
            Option.some as value:
                return value.value.as_string()
            Option.none:
                return Option[str].none

    public function metadata_uint(key: str) -> Option[ulong]:
        match this.metadata_value(key):
            Option.some as value:
                return value.value.as_uint()
            Option.none:
                return Option[ulong].none

    public function metadata_int(key: str) -> Option[long]:
        match this.metadata_value(key):
            Option.some as value:
                return value.value.as_int()
            Option.none:
                return Option[long].none

    public function metadata_float(key: str) -> Option[double]:
        match this.metadata_value(key):
            Option.some as value:
                return value.value.as_float()
            Option.none:
                return Option[double].none

    public function metadata_bool(key: str) -> Option[bool]:
        match this.metadata_value(key):
            Option.some as value:
                return value.value.as_bool()
            Option.none:
                return Option[bool].none

    public function architecture() -> Option[str]:
        return this.metadata_string("general.architecture")


struct FileReader:
    path: str
    file_size: ptr_uint
    position: ptr_uint
    buffer: bytes.Bytes
    buffer_start: ptr_uint
    buffer_len: ptr_uint
    scratch: bytes.Bytes


extending FileReader:
    public editable function release() -> void:
        this.buffer.release()
        this.scratch.release()


function empty_span() -> span[ubyte]:
    return span[ubyte](data = zero[ptr[ubyte]], len = 0)


function remaining_bytes(reader: ref[FileReader]) -> ptr_uint:
    if reader.position >= reader.file_size:
        return 0
    return reader.file_size - reader.position


function within_file(reader: ref[FileReader], count: ptr_uint) -> bool:
    return reader.position <= reader.file_size and count <= reader.file_size - reader.position


function refill(reader: ref[FileReader]) -> Result[bool, Error]:
    var want = BUFFER_BYTES
    let remaining = remaining_bytes(reader)
    if remaining < want:
        want = remaining
    if want == 0:
        return Result[bool, Error].failure(error = gguf_error(4, "unexpected end of file"))
    reader.buffer.release()
    match fs.read_range(reader.path, reader.position, want):
        Result.failure as failure:
            return Result[bool, Error].failure(error = take_fs_error(failure.error))
        Result.success as payload:
            reader.buffer = payload.value
            reader.buffer_start = reader.position
            reader.buffer_len = want
            return Result[bool, Error].success(value = true)


function read_span(reader: ref[FileReader], count: ptr_uint) -> Result[span[ubyte], Error]:
    if count == 0:
        return Result[span[ubyte], Error].success(value = empty_span())
    if not within_file(reader, count):
        return Result[span[ubyte], Error].failure(error = gguf_error(4, "unexpected end of file"))

    let buffered = reader.position >= reader.buffer_start and reader.position - reader.buffer_start <= reader.buffer_len and count <= reader.buffer_len - (reader.position - reader.buffer_start)
    if buffered:
        let offset = reader.position - reader.buffer_start
        let data = unsafe: span[ubyte](data = reader.buffer.as_span().data + offset, len = count)
        reader.position += count
        return Result[span[ubyte], Error].success(value = data)

    if count <= BUFFER_BYTES:
        (try refill(reader))
        return read_span(reader, count)

    reader.scratch.release()
    match fs.read_range(reader.path, reader.position, count):
        Result.failure as failure:
            return Result[span[ubyte], Error].failure(error = take_fs_error(failure.error))
        Result.success as payload:
            reader.scratch = payload.value
            let data = reader.scratch.as_span()
            reader.position += count
            return Result[span[ubyte], Error].success(value = data)


function skip_bytes(reader: ref[FileReader], count: ptr_uint) -> Result[bool, Error]:
    if not within_file(reader, count):
        return Result[bool, Error].failure(error = gguf_error(4, "unexpected end of file"))
    reader.position += count
    return Result[bool, Error].success(value = true)


function read_ubyte(reader: ref[FileReader]) -> Result[ubyte, Error]:
    let data = (try read_span(reader, 1))
    return Result[ubyte, Error].success(value = data[0])


function read_ushort(reader: ref[FileReader]) -> Result[ushort, Error]:
    let data = (try read_span(reader, 2))
    return Result[ushort, Error].success(value = (ushort<-data[1] << 8) | ushort<-data[0])


function read_uint(reader: ref[FileReader]) -> Result[uint, Error]:
    let data = (try read_span(reader, 4))
    let value = uint<-data[0] | (uint<-data[1] << 8) | (uint<-data[2] << 16) | (uint<-data[3] << 24)
    return Result[uint, Error].success(value = value)


function read_ulong(reader: ref[FileReader]) -> Result[ulong, Error]:
    let data = (try read_span(reader, 8))
    let value = (
        ulong<-data[0]
        | (ulong<-data[1] << 8)
        | (ulong<-data[2] << 16)
        | (ulong<-data[3] << 24)
        | (ulong<-data[4] << 32)
        | (ulong<-data[5] << 40)
        | (ulong<-data[6] << 48)
        | (ulong<-data[7] << 56)
    )
    return Result[ulong, Error].success(value = value)


function read_float(reader: ref[FileReader]) -> Result[float, Error]:
    let bits = (try read_uint(reader))
    return Result[float, Error].success(value = unsafe: reinterpret[float](bits))


function read_double(reader: ref[FileReader]) -> Result[double, Error]:
    let bits = (try read_ulong(reader))
    return Result[double, Error].success(value = unsafe: reinterpret[double](bits))


function read_bool(reader: ref[FileReader]) -> Result[bool, Error]:
    let value = (try read_ubyte(reader))
    if value == 0:
        return Result[bool, Error].success(value = false)
    if value == 1:
        return Result[bool, Error].success(value = true)
    return Result[bool, Error].failure(error = gguf_error(5, "invalid boolean metadata value"))


function read_string_limited(reader: ref[FileReader], limit: ulong) -> Result[string.String, Error]:
    let length = (try read_ulong(reader))
    if length > limit:
        return Result[string.String, Error].failure(error = gguf_error(7, "GGUF string exceeds the size limit"))
    if length > ulong<-remaining_bytes(reader):
        return Result[string.String, Error].failure(error = gguf_error(4, "GGUF string extends past the file"))
    let span = (try read_span(reader, ptr_uint<-length))
    match text.utf8_byte_span_as_str(span):
        Option.none:
            return Result[string.String, Error].failure(error = gguf_error(6, "GGUF string is not valid UTF-8"))
        Option.some as value:
            return Result[string.String, Error].success(value = string.String.from_str(value.value))


function skip_string(reader: ref[FileReader]) -> Result[bool, Error]:
    let length = (try read_ulong(reader))
    if length > ulong<-remaining_bytes(reader):
        return Result[bool, Error].failure(error = gguf_error(4, "GGUF string extends past the file"))
    return skip_bytes(reader, ptr_uint<-length)


function kind_from_raw(raw: uint) -> Option[ValueKind]:
    if raw == 0:
        return Option[ValueKind].some(value = ValueKind.uint8)
    if raw == 1:
        return Option[ValueKind].some(value = ValueKind.int8)
    if raw == 2:
        return Option[ValueKind].some(value = ValueKind.uint16)
    if raw == 3:
        return Option[ValueKind].some(value = ValueKind.int16)
    if raw == 4:
        return Option[ValueKind].some(value = ValueKind.uint32)
    if raw == 5:
        return Option[ValueKind].some(value = ValueKind.int32)
    if raw == 6:
        return Option[ValueKind].some(value = ValueKind.float32)
    if raw == 7:
        return Option[ValueKind].some(value = ValueKind.boolean)
    if raw == 8:
        return Option[ValueKind].some(value = ValueKind.string_)
    if raw == 9:
        return Option[ValueKind].some(value = ValueKind.array)
    if raw == 10:
        return Option[ValueKind].some(value = ValueKind.uint64)
    if raw == 11:
        return Option[ValueKind].some(value = ValueKind.int64)
    if raw == 12:
        return Option[ValueKind].some(value = ValueKind.float64)
    return Option[ValueKind].none


function scalar_byte_size(kind: ValueKind) -> Option[ptr_uint]:
    match kind:
        ValueKind.uint8 | ValueKind.int8 | ValueKind.boolean:
            return Option[ptr_uint].some(value = 1)
        ValueKind.uint16 | ValueKind.int16:
            return Option[ptr_uint].some(value = 2)
        ValueKind.uint32 | ValueKind.int32 | ValueKind.float32:
            return Option[ptr_uint].some(value = 4)
        ValueKind.uint64 | ValueKind.int64 | ValueKind.float64:
            return Option[ptr_uint].some(value = 8)
        _:
            return Option[ptr_uint].none


function skip_value(reader: ref[FileReader], kind: ValueKind, depth: int) -> Result[bool, Error]:
    if depth > MAX_ARRAY_DEPTH:
        return Result[bool, Error].failure(error = gguf_error(5, "GGUF metadata arrays are nested too deeply"))

    match scalar_byte_size(kind):
        Option.some as size:
            return skip_bytes(ref_of(reader), size.value)
        Option.none:
            pass

    if kind == ValueKind.string_:
        return skip_string(reader)

    let element_raw = (try read_uint(reader))
    let element_kind = kind_from_raw(element_raw) else:
        return Result[bool, Error].failure(error = gguf_error(5, "unknown GGUF array element type"))
    let count = (try read_ulong(reader))
    if count > MAX_ENTRIES or count > ulong<-remaining_bytes(reader):
        return Result[bool, Error].failure(error = gguf_error(7, "GGUF metadata array is too large"))

    match scalar_byte_size(element_kind):
        Option.some as size:
            let bytes_needed = ulong<-size.value * count
            if bytes_needed > ulong<-remaining_bytes(reader):
                return Result[bool, Error].failure(error = gguf_error(4, "GGUF metadata array extends past the file"))
            return skip_bytes(reader, ptr_uint<-bytes_needed)
        Option.none:
            pass

    var index: ulong = 0
    while index < count:
        (try skip_value(reader, element_kind, depth + 1))
        index += 1
    return Result[bool, Error].success(value = true)


function read_value(reader: ref[FileReader], kind: ValueKind, depth: int) -> Result[Value, Error]:
    if depth > MAX_ARRAY_DEPTH:
        return Result[Value, Error].failure(error = gguf_error(5, "GGUF metadata arrays are nested too deeply"))

    if kind == ValueKind.uint8:
        var value = scalar_value(kind)
        let raw = (try read_ubyte(reader))
        value.uint_value = ulong<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.int8:
        var value = scalar_value(kind)
        let raw = (try read_ubyte(reader))
        if raw >= 128:
            value.int_value = long<-raw - 256
        else:
            value.int_value = long<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.uint16:
        var value = scalar_value(kind)
        let raw = (try read_ushort(reader))
        value.uint_value = ulong<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.int16:
        var value = scalar_value(kind)
        let raw = (try read_ushort(reader))
        if raw >= 32768:
            value.int_value = long<-raw - 65536
        else:
            value.int_value = long<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.uint32:
        var value = scalar_value(kind)
        let raw = (try read_uint(reader))
        value.uint_value = ulong<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.int32:
        var value = scalar_value(kind)
        let raw = (try read_uint(reader))
        if raw >= 2147483648:
            value.int_value = long<-raw - 4294967296
        else:
            value.int_value = long<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.float32:
        var value = scalar_value(kind)
        let raw = (try read_float(reader))
        value.float_value = double<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.boolean:
        var value = scalar_value(kind)
        value.bool_value = (try read_bool(reader))
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.string_:
        var value = scalar_value(kind)
        value.string_value = (try read_string_limited(reader, MAX_STRING_BYTES))
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.uint64:
        var value = scalar_value(kind)
        value.uint_value = (try read_ulong(reader))
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.int64:
        var value = scalar_value(kind)
        let raw = (try read_ulong(reader))
        value.int_value = long<-raw
        return Result[Value, Error].success(value = value)
    if kind == ValueKind.float64:
        var value = scalar_value(kind)
        value.float_value = (try read_double(reader))
        return Result[Value, Error].success(value = value)

    let element_raw = (try read_uint(reader))
    let element_kind = kind_from_raw(element_raw) else:
        return Result[Value, Error].failure(error = gguf_error(5, "unknown GGUF array element type"))
    let count = (try read_ulong(reader))
    if count > MAX_ENTRIES or count > ulong<-remaining_bytes(reader):
        return Result[Value, Error].failure(error = gguf_error(7, "GGUF metadata array is too large"))

    match scalar_byte_size(element_kind):
        Option.some as size:
            let bytes_needed = ulong<-size.value * count
            if bytes_needed > ulong<-remaining_bytes(reader):
                return Result[Value, Error].failure(error = gguf_error(4, "GGUF metadata array extends past the file"))
            (try skip_bytes(reader, ptr_uint<-bytes_needed))
        Option.none:
            var index: ulong = 0
            while index < count:
                (try skip_value(reader, element_kind, depth + 1))
                index += 1

    var value = scalar_value(ValueKind.array)
    value.array_kind = element_kind
    value.array_len = count
    return Result[Value, Error].success(value = value)


function align_up(value: ulong, alignment: ulong) -> ulong:
    return value + (alignment - (value % alignment)) % alignment


## Read the metadata and tensor descriptors of `path`.  The returned `Header`
## owns copied names, keys, and dims; call `release` when done.
public function open(path: str) -> Result[Header, Error]:
    var file_metadata = zero[fs.Metadata]
    match fs.metadata(path):
        Result.failure as failure:
            return Result[Header, Error].failure(error = take_fs_error(failure.error))
        Result.success as success:
            file_metadata = success.value

    if file_metadata.kind != fs.MetadataKind.file:
        return Result[Header, Error].failure(error = gguf_error(3, "GGUF path is not a regular file"))
    if file_metadata.size < 24:
        return Result[Header, Error].failure(error = gguf_error(4, "file is too small for a GGUF header"))

    var reader = FileReader(
        path = path,
        file_size = file_metadata.size,
        position = 0,
        buffer = bytes.Bytes.empty(),
        buffer_start = 0,
        buffer_len = 0,
        scratch = bytes.Bytes.empty(),
    )
    defer: reader.release()

    let magic = (try read_uint(reader))
    if magic != MAGIC:
        return Result[Header, Error].failure(error = gguf_error(3, "not a GGUF file"))
    let version = (try read_uint(reader))
    if version < 2 or version > 3:
        return Result[Header, Error].failure(error = gguf_error(2, "unsupported GGUF version"))
    let tensor_count_value = (try read_ulong(reader))
    let metadata_count_value = (try read_ulong(reader))
    if tensor_count_value > MAX_TENSORS:
        return Result[Header, Error].failure(error = gguf_error(7, "GGUF tensor count exceeds the limit"))
    if metadata_count_value > MAX_ENTRIES:
        return Result[Header, Error].failure(error = gguf_error(7, "GGUF metadata count exceeds the limit"))
    if tensor_count_value > ulong<-file_metadata.size or metadata_count_value > ulong<-file_metadata.size:
        return Result[Header, Error].failure(error = gguf_error(4, "GGUF counts exceed the file size"))

    var header = Header(
        version = version,
        tensor_count = ptr_uint<-tensor_count_value,
        metadata = vec.Vec[MetadataEntry].create(),
        tensors = vec.Vec[TensorInfo].create(),
        header_end = 0,
        data_start = 0,
        alignment = DEFAULT_ALIGNMENT,
        file_size = file_metadata.size,
    )

    let metadata_count = ptr_uint<-metadata_count_value
    var metadata_index: ptr_uint = 0
    while metadata_index < metadata_count:
        var key = (try read_string_limited(reader, MAX_KEY_BYTES))
        let raw_kind = (try read_uint(reader))
        let kind = kind_from_raw(raw_kind) else:
            key.release()
            header.release()
            return Result[Header, Error].failure(error = gguf_error(5, "unknown GGUF metadata value type"))
        var value = Value(
            kind = kind,
            uint_value = 0,
            int_value = 0,
            float_value = 0.0,
            bool_value = false,
            string_value = string.String.create(),
            array_kind = ValueKind.uint8,
            array_len = 0,
        )
        match read_value(reader, kind, 0):
            Result.failure as failure:
                key.release()
                header.release()
                return Result[Header, Error].failure(error = failure.error)
            Result.success as parsed:
                value = parsed.value
        header.metadata.push(MetadataEntry(key = key, value = value))
        metadata_index += 1

    var tensor_index: ptr_uint = 0
    while tensor_index < header.tensor_count:
        var name = (try read_string_limited(reader, MAX_NAME_BYTES))
        let raw_dims = (try read_uint(reader))
        if raw_dims > MAX_DIMS:
            name.release()
            header.release()
            return Result[Header, Error].failure(error = gguf_error(8, "GGUF tensor rank exceeds the limit"))
        var dimensions = vec.Vec[ulong].create()
        var dim_index: uint = 0
        while dim_index < raw_dims:
            match read_ulong(reader):
                Result.failure as failure:
                    name.release()
                    dimensions.release()
                    header.release()
                    return Result[Header, Error].failure(error = failure.error)
                Result.success as dimension:
                    dimensions.push(dimension.value)
            dim_index += 1
        let tensor_type = (try read_uint(reader))
        let data_offset = (try read_ulong(reader))
        header.tensors.push(TensorInfo(
            name = name,
            dimensions = dimensions,
            tensor_type = tensor_type,
            data_offset = data_offset,
        ))
        tensor_index += 1

    header.header_end = reader.position
    var alignment = DEFAULT_ALIGNMENT
    match header.metadata_uint("general.alignment"):
        Option.some as raw_alignment:
            if raw_alignment.value < 8 or raw_alignment.value > MAX_ALIGNMENT or raw_alignment.value % 8 != 0:
                header.release()
                return Result[Header, Error].failure(error = gguf_error(9, "GGUF alignment must be a multiple of 8"))
            alignment = raw_alignment.value
        Option.none:
            pass
    header.alignment = alignment
    let data_start = align_up(ulong<-reader.position, alignment)
    header.data_start = ptr_uint<-data_start
    if header.tensor_count > 0 and data_start > ulong<-file_metadata.size:
        header.release()
        return Result[Header, Error].failure(error = gguf_error(4, "GGUF tensor data section is truncated"))

    return Result[Header, Error].success(value = header)


## The ggml tensor type name for a GGUF tensor type value.
public function tensor_type_name(kind: uint) -> str:
    if kind == 0:
        return "F32"
    if kind == 1:
        return "F16"
    if kind == 2:
        return "Q4_0"
    if kind == 3:
        return "Q4_1"
    if kind == 6:
        return "Q5_0"
    if kind == 7:
        return "Q5_1"
    if kind == 8:
        return "Q8_0"
    if kind == 9:
        return "Q8_1"
    if kind == 10:
        return "Q2_K"
    if kind == 11:
        return "Q3_K"
    if kind == 12:
        return "Q4_K"
    if kind == 13:
        return "Q5_K"
    if kind == 14:
        return "Q6_K"
    if kind == 15:
        return "Q8_K"
    if kind == 16:
        return "IQ2_XXS"
    if kind == 17:
        return "IQ2_XS"
    if kind == 18:
        return "IQ3_XXS"
    if kind == 19:
        return "IQ1_S"
    if kind == 20:
        return "IQ4_NL"
    if kind == 21:
        return "IQ3_S"
    if kind == 22:
        return "IQ2_S"
    if kind == 23:
        return "IQ4_XS"
    if kind == 24:
        return "I8"
    if kind == 25:
        return "I16"
    if kind == 26:
        return "I32"
    if kind == 27:
        return "I64"
    if kind == 28:
        return "F64"
    if kind == 29:
        return "IQ1_M"
    if kind == 30:
        return "BF16"
    if kind == 34:
        return "TQ1_0"
    if kind == 35:
        return "TQ2_0"
    if kind == 39:
        return "MXFP4"
    if kind == 40:
        return "NVFP4"
    if kind == 41:
        return "Q1_0"
    if kind == 42:
        return "Q2_0"
    if kind == 43:
        return "F8_E4M3"
    return "unknown"
