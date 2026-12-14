## Safetensors header reader.
##
## A `.safetensors` file is an 8-byte little-endian header length, that many
## bytes of JSON, then the tensor data.  This module reads only the header and
## validates it against the file size: architecture, dtype, shape, offsets and
## completeness.  It never loads tensor data.
##
## Layout and dtype names follow the safetensors specification:
## https://github.com/huggingface/safetensors

import std.binary as binary
import std.bytes as bytes
import std.fs as fs
import std.json as json
import std.mem.heap as heap
import std.string as string
import std.vec as vec

const MAX_HEADER_BYTES: ulong = 67108864
const HEADER_PREFIX_BYTES: ptr_uint = 8

public struct Error:
    code: int
    message: string.String

public enum DType: ubyte
    boolean = 0
    u8 = 1
    i8 = 2
    i16 = 3
    u16 = 4
    f16 = 5
    bf16 = 6
    i32 = 7
    u32 = 8
    f32 = 9
    f64 = 10
    i64 = 11
    u64 = 12
    f8_e4m3 = 13
    f8_e5m2 = 14

public enum Architecture: ubyte
    unknown = 0
    sd1 = 1
    sdxl = 2
    flux = 3
    qwen_image = 4
    qwen_image_2_1 = 5
    z_image = 6

public struct TensorInfo:
    name: string.String
    dtype: DType
    shape: vec.Vec[ptr_uint]
    ## Byte offset relative to the start of the data section.
    data_offset: ptr_uint
    byte_len: ptr_uint

public struct MetadataEntry:
    key: string.String
    value: string.String

public struct Header:
    header_len: ptr_uint
    data_start: ptr_uint
    file_size: ptr_uint
    tensors: vec.Vec[TensorInfo]
    metadata: vec.Vec[MetadataEntry]


## One tensor's half-open byte range in the data section, used only for the
## overlap check.
struct Interval:
    start: ptr_uint
    end: ptr_uint


function safetensors_error(code: int, message: str) -> Error:
    return Error(code = code, message = string.String.from_str(message))


function tensor_error(name: str, code: int, detail: str) -> Error:
    var message = string.String.from_str("tensor ")
    message.append(name)
    message.append(": ")
    message.append(detail)
    return Error(code = code, message = message)


function take_fs_error(raw: fs.Error) -> Error:
    let code = raw.code
    var message = string.String.from_str(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = code, message = message)


function take_json_error(raw: json.Error) -> Error:
    var message = string.String.from_str("safetensors header JSON: ")
    message.append(raw.message.as_str())
    var owned = raw
    owned.release()
    return Error(code = 6, message = message)


extending Error:
    public editable function release() -> void:
        this.message.release()


extending TensorInfo:
    public editable function release() -> void:
        this.name.release()
        this.shape.release()


extending MetadataEntry:
    public editable function release() -> void:
        this.key.release()
        this.value.release()


extending Header:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.tensors.len():
            let tensor = this.tensors.get(index) else:
                break
            unsafe:
                read(tensor).release()
            index += 1
        this.tensors.release()

        index = 0
        while index < this.metadata.len():
            let entry = this.metadata.get(index) else:
                break
            unsafe:
                read(entry).release()
            index += 1
        this.metadata.release()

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

    public function metadata_value(key: str) -> Option[str]:
        var index: ptr_uint = 0
        while index < this.metadata.len():
            let entry = this.metadata.get(index) else:
                return Option[str].none
            let current = unsafe: read(entry)
            if current.key.as_str().equal(key):
                return Option[str].some(value = current.value.as_str())
            index += 1
        return Option[str].none

    public function architecture() -> Architecture:
        var has_label_emb = false
        var has_second_encoder = false
        var has_unet = false
        var has_text_encoder_2 = false
        var has_double_blocks = false
        var has_input_blocks = false
        var has_qwen_text_norm = false
        var has_qwen_img_mod = false
        var has_qwen_img_in = false
        var has_z_cap_embedder = false
        var has_z_pad_token = false
        var has_z_local_decoder = false
        var index: ptr_uint = 0
        while index < this.tensors.len():
            let tensor = this.tensors.get(index) else:
                break
            let name = unsafe: read(tensor).name.as_str()
            if name.starts_with("model.diffusion_model.label_emb."):
                has_label_emb = true
            if name.starts_with("conditioner.embedders.1."):
                has_second_encoder = true
            if name.starts_with("unet."):
                has_unet = true
            if name.starts_with("text_encoder_2."):
                has_text_encoder_2 = true
            if (
                name.starts_with("model.diffusion_model.double_blocks.")
                or name.starts_with("double_blocks.")
            ):
                has_double_blocks = true
            if name.starts_with("model.diffusion_model.input_blocks."):
                has_input_blocks = true
            if (
                name.equal("model.diffusion_model.txt_in.text_norm.weight")
                or name.equal("diffusion_model.txt_in.text_norm.weight")
            ):
                has_qwen_text_norm = true
            if (
                name.equal("model.diffusion_model.transformer_blocks.0.img_mod.1.weight")
                or name.equal("diffusion_model.transformer_blocks.0.img_mod.1.weight")
            ):
                has_qwen_img_mod = true
            if (
                name.equal("model.diffusion_model.img_in.weight")
                or name.equal("diffusion_model.img_in.weight")
            ):
                has_qwen_img_in = true
            if (
                name.equal("model.diffusion_model.cap_embedder.0.weight")
                or name.equal("diffusion_model.cap_embedder.0.weight")
            ):
                has_z_cap_embedder = true
            if (
                name.equal("model.diffusion_model.x_pad_token")
                or name.equal("diffusion_model.x_pad_token")
            ):
                has_z_pad_token = true
            if name.contains_substring("local_decoder"):
                has_z_local_decoder = true
            index += 1

        if has_qwen_text_norm:
            return Architecture.qwen_image_2_1
        if has_z_cap_embedder and has_z_pad_token and not has_z_local_decoder:
            return Architecture.z_image
        if has_double_blocks:
            return Architecture.flux
        if has_qwen_img_mod and has_qwen_img_in:
            return Architecture.qwen_image
        if (has_label_emb and has_second_encoder) or (has_unet and has_text_encoder_2):
            return Architecture.sdxl
        if has_input_blocks:
            return Architecture.sd1
        return Architecture.unknown


function dtype_from_name(name: str) -> Option[DType]:
    if name.equal("BOOL"):
        return Option[DType].some(value = DType.boolean)
    if name.equal("U8"):
        return Option[DType].some(value = DType.u8)
    if name.equal("I8"):
        return Option[DType].some(value = DType.i8)
    if name.equal("I16"):
        return Option[DType].some(value = DType.i16)
    if name.equal("U16"):
        return Option[DType].some(value = DType.u16)
    if name.equal("F16"):
        return Option[DType].some(value = DType.f16)
    if name.equal("BF16"):
        return Option[DType].some(value = DType.bf16)
    if name.equal("I32"):
        return Option[DType].some(value = DType.i32)
    if name.equal("U32"):
        return Option[DType].some(value = DType.u32)
    if name.equal("F32"):
        return Option[DType].some(value = DType.f32)
    if name.equal("F64"):
        return Option[DType].some(value = DType.f64)
    if name.equal("I64"):
        return Option[DType].some(value = DType.i64)
    if name.equal("U64"):
        return Option[DType].some(value = DType.u64)
    if name.equal("F8_E4M3"):
        return Option[DType].some(value = DType.f8_e4m3)
    if name.equal("F8_E5M2"):
        return Option[DType].some(value = DType.f8_e5m2)
    return Option[DType].none


public function dtype_size(dtype: DType) -> ptr_uint:
    match dtype:
        DType.boolean | DType.u8 | DType.i8 | DType.f8_e4m3 | DType.f8_e5m2:
            return 1
        DType.i16 | DType.u16 | DType.f16 | DType.bf16:
            return 2
        DType.i32 | DType.u32 | DType.f32:
            return 4
        DType.f64 | DType.i64 | DType.u64:
            return 8


function parse_shape(name: str, array_ptr: ptr[json.Array]) -> Result[vec.Vec[ptr_uint], Error]:
    var shape = vec.Vec[ptr_uint].create()
    let values = unsafe: read(array_ptr)
    var index: ptr_uint = 0
    while index < values.len():
        let value_ptr = values.values.get(index) else:
            shape.release()
            return Result[vec.Vec[ptr_uint], Error].failure(error = tensor_error(name, 10, "shape value missing"))
        let number = unsafe: read(value_ptr).as_number() else:
            shape.release()
            return Result[vec.Vec[ptr_uint], Error].failure(error = tensor_error(
                name, 10, "shape entries must be numbers"
            ))
        if number < 0.0:
            shape.release()
            return Result[vec.Vec[ptr_uint], Error].failure(error = tensor_error(
                name, 10, "shape entries must be non-negative"
            ))
        let dimension = ptr_uint<-number
        if (double<-dimension) != number:
            shape.release()
            return Result[vec.Vec[ptr_uint], Error].failure(error = tensor_error(
                name, 10, "shape entries must be integers"
            ))
        shape.push(dimension)
        index += 1
    return Result[vec.Vec[ptr_uint], Error].success(value = shape)


function parse_offsets(name: str, array_ptr: ptr[json.Array]) -> Result[Interval, Error]:
    let values = unsafe: read(array_ptr)
    if values.len() != 2:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets must have two entries"))

    let start_ptr = values.values.get(0) else:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets start missing"))
    let end_ptr = values.values.get(1) else:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets end missing"))

    let start_number = unsafe: read(start_ptr).as_number() else:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets must be numbers"))
    let end_number = unsafe: read(end_ptr).as_number() else:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets must be numbers"))
    if start_number < 0.0 or end_number < 0.0:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets must be non-negative"))

    let start = ptr_uint<-start_number
    let end = ptr_uint<-end_number
    if (double<-start) != start_number or (double<-end) != end_number:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets must be integers"))
    if start > end:
        return Result[Interval, Error].failure(error = tensor_error(name, 11, "data_offsets start is after end"))
    return Result[Interval, Error].success(value = Interval(start = start, end = end))


function parse_tensor(name: str, value: json.Value, data_size: ptr_uint) -> Result[TensorInfo, Error]:
    let object_ptr = value.as_object() else:
        return Result[TensorInfo, Error].failure(error = tensor_error(name, 8, "entry must be an object"))
    let tensor_object = unsafe: read(object_ptr)

    let dtype_name = tensor_object.get_string("dtype") else:
        return Result[TensorInfo, Error].failure(error = tensor_error(name, 9, "missing dtype"))
    let dtype = dtype_from_name(dtype_name) else:
        var detail = string.String.from_str("unknown dtype ")
        detail.append(dtype_name)
        let code = 9
        let message = detail
        return Result[TensorInfo, Error].failure(error = Error(code = code, message = message))

    let shape_ptr = tensor_object.get_array("shape") else:
        return Result[TensorInfo, Error].failure(error = tensor_error(name, 10, "missing shape"))
    var shape = (try parse_shape(name, shape_ptr))

    let offsets_ptr = tensor_object.get_array("data_offsets") else:
        shape.release()
        return Result[TensorInfo, Error].failure(error = tensor_error(name, 11, "missing data_offsets"))
    var offsets = Interval(start = 0, end = 0)
    match parse_offsets(name, offsets_ptr):
        Result.failure as failure:
            shape.release()
            return Result[TensorInfo, Error].failure(error = failure.error)
        Result.success as success:
            offsets = success.value

    if offsets.end > data_size:
        shape.release()
        return Result[TensorInfo, Error].failure(error = tensor_error(name, 11, "data_offsets exceed the data section"))

    let byte_len = offsets.end - offsets.start
    let max_value = ulong<-heap.ptr_uint_max
    var expected: ulong = ulong<-dtype_size(dtype)
    var index: ptr_uint = 0
    while index < shape.len():
        let dimension_ptr = shape.get(index) else:
            shape.release()
            return Result[TensorInfo, Error].failure(error = tensor_error(name, 10, "shape dimension missing"))
        let dimension = ulong<-unsafe: read(dimension_ptr)
        if dimension != 0 and expected > max_value / dimension:
            shape.release()
            return Result[TensorInfo, Error].failure(error = tensor_error(name, 10, "shape is too large"))
        expected *= dimension
        index += 1

    if expected != ulong<-byte_len:
        shape.release()
        return Result[TensorInfo, Error].failure(error = tensor_error(
            name, 12, "shape and dtype do not match data_offsets"
        ))

    return Result[TensorInfo, Error].success(value = TensorInfo(
        name = string.String.from_str(name),
        dtype = dtype,
        shape = shape,
        data_offset = offsets.start,
        byte_len = byte_len,
    ))


function interval_compare(left: ptr[Interval], right: ptr[Interval]) -> int:
    let left_start = unsafe: read(left).start
    let right_start = unsafe: read(right).start
    if left_start < right_start:
        return -1
    if left_start > right_start:
        return 1
    return 0


## Read and validate the header of `path`.  The returned `Header` owns copied
## strings and shapes; call `release` when done.
public function open(path: str) -> Result[Header, Error]:
    var file_metadata = zero[fs.Metadata]
    match fs.metadata(path):
        Result.failure as failure:
            return Result[Header, Error].failure(error = take_fs_error(failure.error))
        Result.success as success:
            file_metadata = success.value

    if file_metadata.kind != fs.MetadataKind.file:
        return Result[Header, Error].failure(error = safetensors_error(3, "safetensors path is not a regular file"))
    if file_metadata.size < HEADER_PREFIX_BYTES:
        return Result[Header, Error].failure(error = safetensors_error(4, "file is too small for a safetensors header"))

    var prefix = bytes.Bytes.empty()
    match fs.read_range(path, 0, HEADER_PREFIX_BYTES):
        Result.failure as failure:
            return Result[Header, Error].failure(error = take_fs_error(failure.error))
        Result.success as success:
            prefix = success.value
    defer: prefix.release()

    var reader = binary.reader(prefix.as_span())
    var header_len_value: ulong = 0
    match reader.read_ulong():
        Result.failure:
            return Result[Header, Error].failure(error = safetensors_error(4, "cannot read the header length"))
        Result.success as success:
            header_len_value = success.value
    if header_len_value < 2:
        return Result[Header, Error].failure(error = safetensors_error(4, "header length must be at least 2 bytes"))
    if header_len_value > MAX_HEADER_BYTES:
        return Result[Header, Error].failure(error = safetensors_error(4, "header length exceeds the 64 MiB limit"))

    let header_len = ptr_uint<-header_len_value
    let data_start = HEADER_PREFIX_BYTES + header_len
    if file_metadata.size < data_start:
        return Result[Header, Error].failure(error = safetensors_error(4, "header extends past the end of the file"))
    let data_size = file_metadata.size - data_start

    var header_bytes = bytes.Bytes.empty()
    match fs.read_range(path, HEADER_PREFIX_BYTES, header_len):
        Result.failure as failure:
            return Result[Header, Error].failure(error = take_fs_error(failure.error))
        Result.success as success:
            header_bytes = success.value
    defer: header_bytes.release()

    var header_text: str = ""
    match header_bytes.as_str():
        Option.some as value:
            header_text = value.value
        Option.none:
            return Result[Header, Error].failure(error = safetensors_error(5, "header is not valid UTF-8"))

    var root = json.null_value()
    match json.parse(header_text):
        Result.failure as failure:
            return Result[Header, Error].failure(error = take_json_error(failure.error))
        Result.success as success:
            root = success.value
    defer: json.release_value(root)

    let root_object_ptr = root.as_object() else:
        return Result[Header, Error].failure(error = safetensors_error(7, "header must be a JSON object"))
    let root_object = unsafe: read(root_object_ptr)

    var header = Header(
        header_len = header_len,
        data_start = data_start,
        file_size = file_metadata.size,
        tensors = vec.Vec[TensorInfo].create(),
        metadata = vec.Vec[MetadataEntry].create(),
    )
    var intervals = vec.Vec[Interval].create()
    defer: intervals.release()

    let metadata_ptr = root_object.get("__metadata__")
    if metadata_ptr != null:
        let metadata_value = unsafe: read(metadata_ptr)
        let metadata_object_ptr = metadata_value.as_object() else:
            header.release()
            return Result[Header, Error].failure(error = safetensors_error(7, "__metadata__ must be an object"))
        let metadata_object = unsafe: read(metadata_object_ptr)
        var metadata_index: ptr_uint = 0
        while metadata_index < metadata_object.len():
            let entry_ptr = metadata_object.entries.get(metadata_index) else:
                header.release()
                return Result[Header, Error].failure(error = safetensors_error(7, "metadata entry missing"))
            let entry = unsafe: read(entry_ptr)
            let value = entry.value.as_string() else:
                header.release()
                return Result[Header, Error].failure(error = safetensors_error(7, "metadata values must be strings"))
            header.metadata.push(MetadataEntry(
                key = string.String.from_str(entry.key.as_str()),
                value = string.String.from_str(value),
            ))
            metadata_index += 1

    var index: ptr_uint = 0
    while index < root_object.len():
        let entry_ptr = root_object.entries.get(index) else:
            header.release()
            return Result[Header, Error].failure(error = safetensors_error(8, "header entry missing"))
        let entry = unsafe: read(entry_ptr)
        let name = entry.key.as_str()
        if not name.equal("__metadata__"):
            var tensor = TensorInfo(
                name = string.String.create(),
                dtype = DType.boolean,
                shape = vec.Vec[ptr_uint].create(),
                data_offset = 0,
                byte_len = 0,
            )
            match parse_tensor(name, entry.value, data_size):
                Result.failure as failure:
                    header.release()
                    return Result[Header, Error].failure(error = failure.error)
                Result.success as success:
                    tensor = success.value
            let start = tensor.data_offset
            let end = tensor.data_offset + tensor.byte_len
            header.tensors.push(tensor)
            if tensor.byte_len > 0:
                intervals.push(Interval(start = start, end = end))
        index += 1

    intervals.sort_by(interval_compare)
    var interval_index: ptr_uint = 1
    while interval_index < intervals.len():
        let previous = intervals.get(interval_index - 1) else:
            break
        let current = intervals.get(interval_index) else:
            break
        if unsafe: read(current).start < unsafe: read(previous).end:
            header.release()
            return Result[Header, Error].failure(error = safetensors_error(13, "tensor data ranges overlap"))
        interval_index += 1

    return Result[Header, Error].success(value = header)
